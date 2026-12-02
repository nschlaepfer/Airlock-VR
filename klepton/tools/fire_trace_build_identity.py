#!/usr/bin/env python3
"""Deterministic native build-input identity; no build, install or runtime IO.

Root is the Glovebox checkout (the parent of klepton/). The source policy is a
conservative superset, not compiler dependency discovery. External include trees,
libraries and lab build wrappers must be supplied in provenance by the build
owner. The owner must freeze/verify inputs before and after compilation and
record actual archive hashes separately. A generated stamp is never evidence
that those archives were rebuilt, linked, installed or executed.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path, PurePosixPath
import re
import struct
import tempfile

SCHEMA = 1
POLICY = "klepton-native-inputs-v1"
STAMP_NAME = "klvr_fire_build_stamp.h"
EXCLUDED_DIRS = frozenset({".git", ".svn", "__pycache__", "build", "builds", "out",
                          "outputs", "test", "tests", "DerivedData", ".cache"})
REQUIRED_FILES = (
    "klepton/Makefile", "klepton/runtime/xr/kl_ovrp.c",
    "klepton/runtime/openvr/Makefile", "klepton/runtime/openvr/src/klvr_input.cpp",
    "klepton/runtime/openvr/src/klvr_fire_build.h", "klepton/runtime/openvr/src/klvr_fire_build.cpp",
    "klepton/tools/fire_trace_build_identity.py", "engine/kit/build-kit.sh",
    "engine/gb/build.py", "klepton/visionos/gen_xcodeproj.py",
    "klepton/visionos/mkguest_alyx.sh", "klepton/visionos/mkmvk.sh",
)
TREE_ROOTS = ("klepton/runtime", "klepton/tools", "engine/kit")
SCRIPT_SUFFIXES = frozenset({".py", ".sh", ".c", ".cpp", ".h", ".inc", ".mk"})
_HEX = re.compile(r"[0-9a-f]{64}\Z")


class IdentityError(ValueError):
    pass


def canonical(value) -> bytes:
    """Stable bytes: dictionary ordering ignored, array ordering preserved."""
    try:
        return json.dumps(value, sort_keys=True, separators=(",", ":"),
                          ensure_ascii=True, allow_nan=False).encode("ascii")
    except (TypeError, ValueError) as exc:
        raise IdentityError("not canonical JSON") from exc


def _digest(domain: str, value) -> str:
    return hashlib.sha256(("org.glovebox.fire-build/" + domain + "/v1\0").encode("ascii") + canonical(value)).hexdigest()


def fingerprint_file(path: Path | str) -> str:
    """Exact bytes. A symlink leaf is refused; resolve tool symlinks explicitly."""
    p = Path(path)
    if p.is_symlink() or not p.is_file():
        raise IdentityError(f"not a regular file: {p}")
    h = hashlib.sha256()
    with p.open("rb") as f:
        for block in iter(lambda: f.read(1024 * 1024), b""):
            h.update(block)
    return h.hexdigest()


def _regular_files(root: Path, excluded: frozenset[str]):
    if root.is_symlink() or not root.is_dir():
        raise IdentityError(f"not a regular directory: {root}")
    for directory, dirs, files in os.walk(root, followlinks=False):
        dirs[:] = sorted(d for d in dirs if d not in excluded)
        for name in dirs + sorted(files):
            p = Path(directory) / name
            if p.is_symlink():
                raise IdentityError(f"symlink input requires explicit materialization: {p}")
        for name in sorted(files):
            p = Path(directory) / name
            if not p.is_file():
                raise IdentityError(f"not a regular input: {p}")
            yield p


def fingerprint_tree(path: Path | str) -> str:
    """Hash all tree bytes, including filenames; no implicit dependency exclusions.

    Use a prepared exact include/dependency tree, not a repository containing
    output caches. Symlinks are refused so hidden external inputs cannot enter.
    """
    root = Path(path)
    rows = [_file_row(p, p.relative_to(root).as_posix()) for p in _regular_files(root, frozenset())]
    if not rows:
        raise IdentityError("empty dependency tree")
    return _digest("dependency-tree", sorted(rows, key=lambda x: x["path"]))


def _file_row(path: Path, relative: str) -> dict:
    # Detect ordinary mid-read mutation; caller's post-build verification is
    # still required. This is not an atomic filesystem snapshot.
    before = path.stat()
    sha = fingerprint_file(path)
    after = path.stat()
    if (before.st_size, before.st_mtime_ns, before.st_ino) != (after.st_size, after.st_mtime_ns, after.st_ino):
        raise IdentityError(f"input changed while hashing: {relative}")
    return {"path": relative, "bytes": after.st_size, "sha256": sha}


def collect_source_manifest(repo: Path | str) -> list[dict]:
    """Include runtime data/assembly/generated headers plus generator recipes.

    Test/output trees and the generated stamp are excluded; other runtime files
    are conservatively included, including static data incbinned by assembly.
    No suffix-limited C-only manifest that misses ObjC/assembly/ttf/inc inputs.
    """
    root = Path(repo)
    selected: dict[str, Path] = {}
    for name in REQUIRED_FILES:
        path = root / name
        if path.is_symlink() or not path.is_file():
            raise IdentityError(f"missing required native recipe/source: {name}")
        selected[name] = path
    for name in TREE_ROOTS:
        for path in _regular_files(root / name, EXCLUDED_DIRS):
            rel = path.relative_to(root).as_posix()
            if path.name == STAMP_NAME or path.suffix in {".pyc", ".o", ".a", ".dylib", ".so", ".d"}:
                continue
            if name != "klepton/runtime" and path.suffix not in SCRIPT_SUFFIXES and path.name != "Makefile":
                continue
            selected[rel] = path
    return [_file_row(path, rel) for rel, path in sorted(selected.items())]


def _keys(value, keys: set[str], what: str):
    if not isinstance(value, dict) or set(value) != keys:
        raise IdentityError(f"{what}: expected exactly {sorted(keys)}")


def _string(value, what: str, maximum: int = 65536):
    if not isinstance(value, str) or not value or len(value) > maximum or "\0" in value:
        raise IdentityError(f"{what}: invalid nonempty string")


def _hash(value, what: str):
    if not isinstance(value, str) or not _HEX.fullmatch(value) or value == "0" * 64:
        raise IdentityError(f"{what}: expected nonzero lowercase SHA-256")


def _list(value, what: str, minimum: int = 0, maximum: int = 100000):
    if not isinstance(value, list) or not minimum <= len(value) <= maximum:
        raise IdentityError(f"{what}: invalid bounded list")


def _validate_manifest(rows):
    _list(rows, "sources", 1)
    previous = ""
    for row in rows:
        _keys(row, {"path", "bytes", "sha256"}, "source")
        path = row["path"]
        _string(path, "source.path", 4096)
        pure = PurePosixPath(path)
        if (pure.is_absolute() or str(pure) != path or ".." in pure.parts or "\\" in path
                or path <= previous or pure.name == STAMP_NAME
                or any(part in EXCLUDED_DIRS for part in pure.parts)):
            raise IdentityError("sources must be unique, sorted, relative and within source policy")
        if type(row["bytes"]) is not int or not 0 <= row["bytes"] <= (1 << 63)-1:
            raise IdentityError("source.bytes: invalid size")
        _hash(row["sha256"], "source.sha256")
        previous = path
    if not set(REQUIRED_FILES).issubset({row["path"] for row in rows}):
        raise IdentityError("source manifest omits required native inputs")


def validate_provenance(value) -> None:
    """Pure shape validation, not verification of caller-provided tool facts."""
    _keys(value, {"target", "tools", "sdk", "commands", "dependencies", "external_recipes"}, "provenance")
    _string(value["target"], "target", 256)
    _list(value["tools"], "tools", 4, 64)
    roles = set()
    for tool in value["tools"]:
        _keys(tool, {"role", "path", "sha256", "version"}, "tool")
        for key in ("role", "path", "version"):
            _string(tool[key], "tool." + key)
        _hash(tool["sha256"], "tool.sha256")
        if tool["role"] in roles:
            raise IdentityError("duplicate tool role")
        roles.add(tool["role"])
    if not {"cc", "cxx", "ld", "ar"}.issubset(roles):
        raise IdentityError("missing cc/cxx/ld/ar provenance")
    _keys(value["sdk"], {"name", "version", "build", "settings_sha256"}, "sdk")
    for key in ("name", "version", "build"):
        _string(value["sdk"][key], "sdk." + key, 1024)
    _hash(value["sdk"]["settings_sha256"], "sdk.settings_sha256")
    _list(value["commands"], "commands", 1, 100000)
    names = set()
    for command in value["commands"]:
        _keys(command, {"name", "tool", "arguments"}, "command")
        _string(command["name"], "command.name", 4096)
        _string(command["tool"], "command.tool", 1024)
        if command["name"] in names or command["tool"] not in roles:
            raise IdentityError("duplicate command name or unknown tool role")
        names.add(command["name"])
        _list(command["arguments"], "command.arguments", 1, 100000)
        for arg in command["arguments"]:
            _string(arg, "command.argument")
    for key in ("dependencies", "external_recipes"):
        _list(value[key], key, 0, 100000)
        names = set()
        for item in value[key]:
            fields = {"name", "sha256", "kind"} if key == "dependencies" else {"name", "sha256"}
            _keys(item, fields, key)
            _string(item["name"], key + ".name", 4096)
            if item["name"] in names:
                raise IdentityError("duplicate " + key + " name")
            names.add(item["name"])
            _hash(item["sha256"], key + ".sha256")
            if key == "dependencies" and item["kind"] not in ("file", "tree"):
                raise IdentityError("dependency.kind must be file or tree")


def make_recipe(sources: list[dict], provenance: dict) -> dict:
    _validate_manifest(sources)
    validate_provenance(provenance)
    # JSON roundtrip makes this result an independent snapshot of mutable input.
    sources, provenance = json.loads(canonical([sources, provenance]))
    source_sha = _digest("sources", {"policy": POLICY, "sources": sources})
    provenance_sha = _digest("provenance", provenance)
    return {"schema": SCHEMA, "source_policy": POLICY, "sources": sources, "provenance": provenance,
            "source_sha256": source_sha, "provenance_sha256": provenance_sha,
            "build_sha256": _digest("build", {"source_sha256": source_sha, "provenance_sha256": provenance_sha})}


def validate_recipe(recipe: dict) -> None:
    """Pure exact recipe consistency validation. Raises IdentityError on refusal."""
    _keys(recipe, {"schema", "source_policy", "sources", "provenance", "source_sha256", "provenance_sha256", "build_sha256"}, "recipe")
    if type(recipe["schema"]) is not int or recipe["schema"] != SCHEMA or recipe["source_policy"] != POLICY:
        raise IdentityError("unsupported recipe schema/policy")
    expected = make_recipe(recipe["sources"], recipe["provenance"])
    if canonical(recipe) != canonical(expected):
        raise IdentityError("recipe digest does not match its inputs")


def verify_recipe(repo: Path | str, recipe: dict) -> None:
    """Compare current source inventory AND bytes; external provenance is caller-owned."""
    validate_recipe(recipe)
    if collect_source_manifest(repo) != recipe["sources"]:
        raise IdentityError("native input inventory/bytes changed since stamp generation")


def render_stamp(recipe: dict) -> str:
    validate_recipe(recipe)
    return ("// Generated build inputs; do not edit or place in source directories.\n#pragma once\n"
            f"#define KLVR_FIRE_BUILD_STAMP_SCHEMA {SCHEMA}u\n"
            f"#define KLVR_FIRE_BUILD_STAMP_SOURCE_COUNT {len(recipe['sources'])}u\n"
            f'#define KLVR_FIRE_BUILD_STAMP_SOURCE_SHA256 "{recipe["source_sha256"]}"\n'
            f'#define KLVR_FIRE_BUILD_STAMP_PROVENANCE_SHA256 "{recipe["provenance_sha256"]}"\n'
            f'#define KLVR_FIRE_BUILD_STAMP_BUILD_SHA256 "{recipe["build_sha256"]}"\n')


def _decode_blob(blob: bytes) -> dict:
    if len(blob) != 212:
        raise IdentityError("unexpected compiled identity size")
    schema, size, available, count = struct.unpack_from("<IIII", blob)
    if schema != SCHEMA or size != 212 or available not in (0, 1):
        raise IdentityError("unsupported/malformed compiled identity header")
    result = {"schema": schema, "bytes": size, "available": bool(available), "source_count": count}
    if available and not 1 <= count <= 100000:
        raise IdentityError("invalid compiled source count")
    if not available and count != 0:
        raise IdentityError("unavailable stamp retains a source count")
    for name, start in (("source_sha256", 16), ("provenance_sha256", 81), ("build_sha256", 146)):
        raw = blob[start:start+65]
        if not available:
            if raw != bytes(65):
                raise IdentityError("unavailable stamp retains digest bytes")
            result[name] = ""
        else:
            if raw[-1:] != b"\0":
                raise IdentityError("compiled digest is not terminated")
            try:
                result[name] = raw[:-1].decode("ascii")
            except UnicodeError as exc:
                raise IdentityError("compiled digest is not ASCII") from exc
            _hash(result[name], name)
    return result


def _macho_identities(data: bytes) -> list[dict]:
    """Resolve exact exported N_SECT symbol; never scan arbitrary hash strings."""
    if data[:4] != b"\xcf\xfa\xed\xfe":
        return []
    if len(data) < 32:
        raise IdentityError("truncated Mach-O header")
    _, cpu, subtype, filetype, ncmds, cmdbytes, _, _ = struct.unpack_from("<IiiIIIII", data)
    if filetype not in (1, 2, 6):  # MH_OBJECT, MH_EXECUTE, MH_DYLIB only.
        raise IdentityError("unsupported Mach-O file type")
    if ncmds > 65536 or 32 + cmdbytes > len(data):
        raise IdentityError("invalid Mach-O load commands")
    position, end = 32, 32 + cmdbytes
    sections, symtab = [], None
    for _ in range(ncmds):
        if position + 8 > end:
            raise IdentityError("truncated Mach-O load command")
        cmd, size = struct.unpack_from("<II", data, position)
        if size < 8 or position + size > end:
            raise IdentityError("invalid Mach-O load command size")
        if cmd == 0x19:  # LC_SEGMENT_64
            if size < 72:
                raise IdentityError("truncated segment command")
            vmaddr, vmsize, segment_fileoff, filesize = struct.unpack_from("<QQQQ", data, position + 24)
            if vmaddr + vmsize > 1 << 64 or segment_fileoff + filesize > len(data):
                raise IdentityError("segment extent exceeds virtual/file bounds")
            segment_name = data[position+8:position+24].rstrip(b"\0").decode("ascii", "strict")
            nsects = struct.unpack_from("<I", data, position + 64)[0]
            if nsects > 65536 or 72 + nsects * 80 > size:
                raise IdentityError("invalid section table")
            for i in range(nsects):
                offset = position + 72 + i * 80
                section, segment, addr, length, fileoff, _, _, _, flags, _, _, _ = struct.unpack_from("<16s16sQQIIIIIIII", data, offset)
                sections.append({"section": section.rstrip(b"\0").decode("ascii", "strict"),
                                 "segment": segment.rstrip(b"\0").decode("ascii", "strict"),
                                 "address": addr, "size": length, "offset": fileoff, "flags": flags,
                                 "container_vmaddr": vmaddr, "container_vmsize": vmsize,
                                 "container_fileoff": segment_fileoff,
                                 "container_filesize": filesize, "container_name": segment_name})
        elif cmd == 2:  # LC_SYMTAB
            if size < 24 or symtab is not None:
                raise IdentityError("invalid/multiple symbol table")
            symtab = struct.unpack_from("<IIII", data, position + 8)
        position += size
    if position != end:
        raise IdentityError("load command byte count differs")
    if symtab is None:
        return []
    symoff, count, stroff, strsize = symtab
    if symoff + count * 16 > len(data) or stroff + strsize > len(data):
        raise IdentityError("symbol/string table outside object")
    found = []
    for i in range(count):
        strx, kind, sect, _, value = struct.unpack_from("<IBBHQ", data, symoff + i * 16)
        if kind & 0xe0 or kind & 0x0e != 0x0e or not kind & 1:
            continue  # Only external section definitions, not references/debug.
        if strx >= strsize:
            raise IdentityError("invalid symbol name offset")
        name_end = data.find(b"\0", stroff + strx, stroff + strsize)
        if name_end < 0:
            raise IdentityError("unterminated symbol name")
        if data[stroff+strx:name_end] != b"_klvr_fire_build_identity_blob":
            continue
        if not 1 <= sect <= len(sections):
            raise IdentityError("identity symbol has invalid section")
        section = sections[sect-1]
        delta = value - section["address"]
        if (section["segment"], section["section"]) != ("__TEXT", "__klfirebuild"):
            raise IdentityError("identity definition is outside its dedicated constant section")
        if section["flags"] & 0xff != 0 or delta < 0 or delta + 212 > section["size"]:
            raise IdentityError("identity definition exceeds file-backed constant section")
        if (section["address"] < section["container_vmaddr"] or
                section["address"] + section["size"] > section["container_vmaddr"] + section["container_vmsize"] or
                section["offset"] < section["container_fileoff"] or
                section["offset"] + section["size"] > section["container_fileoff"] + section["container_filesize"] or
                (section["container_name"] and section["container_name"] != section["segment"])):
            raise IdentityError("identity section is outside its declared containing segment")
        offset = section["offset"] + delta
        if offset + 212 > len(data):
            raise IdentityError("identity bytes outside object")
        found.append({"identity": _decode_blob(data[offset:offset+212]), "symbol": "_klvr_fire_build_identity_blob",
                      "segment": section["segment"], "section": section["section"],
                      "symbol_file_offset": offset, "cpu_type": cpu, "cpu_subtype": subtype,
                      "mach_file_type": filetype})
    return found


def _archive_members(data: bytes):
    position = 8
    long_names = b""
    while position < len(data):
        if position + 60 > len(data) or data[position+58:position+60] != b"`\n":
            raise IdentityError("invalid/truncated archive member")
        header = data[position:position+60]
        try:
            size = int(header[48:58].strip())
            name = header[:16].rstrip().decode("ascii")
        except (ValueError, UnicodeError) as exc:
            raise IdentityError("invalid archive member header") from exc
        start, stop = position + 60, position + 60 + size
        if size < 0 or stop > len(data):
            raise IdentityError("archive member exceeds input")
        if name.startswith("#1/"):  # BSD extended filename is part of member.
            try:
                name_size = int(name[3:])
            except ValueError as exc:
                raise IdentityError("invalid BSD archive name length") from exc
            if not 0 <= name_size <= size:
                raise IdentityError("BSD archive name exceeds member")
            name = data[start:start+name_size].rstrip(b"\0").decode("utf-8", "strict")
            start += name_size
        elif name == "//":
            long_names = data[start:stop]
        elif name.startswith("/") and name[1:].isdigit():
            index = int(name[1:])
            end = long_names.find(b"/\n", index)
            if index >= len(long_names) or end < 0:
                raise IdentityError("invalid GNU archive extended filename")
            name = long_names[index:end].decode("utf-8", "strict")
        elif name not in {"/", "/SYM64/"}:
            name = name.rstrip("/")
        yield name, data[start:stop]
        position = stop + (size & 1)
    if position != len(data):
        raise IdentityError("truncated archive alignment byte")


def read_compiled_identity(path: Path | str) -> dict:
    """Inspect one exact symbol in a thin64-bit LE Mach-O or ar archive.

    No target code executes. Fat/stripped/missing/duplicate definitions fail
    closed. Returned archive/member hashes describe actual artifact bytes and
    remain outside the embedded build identity (no circular/self hash).
    """
    file = Path(path)
    if file.is_symlink() or not file.is_file():
        raise IdentityError("compiled input must be a regular file")
    data = file.read_bytes()
    matches = []
    if data.startswith(b"!<arch>\n"):
        for name, member in _archive_members(data):
            # These are archive directory/name tables, not linkable objects.
            # Refuse every other unsupported payload (including fat Mach-O or
            # bitcode), so it cannot silently hide another definition.
            if name in {"/", "//", "/SYM64/", "__.SYMDEF", "__.SYMDEF SORTED", "__.SYMDEF_64", "__.SYMDEF_64 SORTED"}:
                continue
            if member[:4] != b"\xcf\xfa\xed\xfe":
                raise IdentityError("unsupported non-Mach-O archive member: " + name)
            for result in _macho_identities(member):
                result.update(member=name, member_sha256=hashlib.sha256(member).hexdigest())
                matches.append(result)
    elif data[:4] == b"\xcf\xfa\xed\xfe":
        matches = _macho_identities(data)
    else:
        raise IdentityError("expected thin64-bit little-endian Mach-O or ar archive")
    if len(matches) != 1:
        raise IdentityError(f"expected exactly one compiled identity definition, found {len(matches)}")
    result = matches[0]
    result["artifact_sha256"] = hashlib.sha256(data).hexdigest()
    result["artifact_bytes"] = len(data)
    return result


def verify_compiled_identity(path: Path | str, recipe: dict) -> dict:
    validate_recipe(recipe)
    result = read_compiled_identity(path)
    actual = result["identity"]
    if not actual["available"] or actual["source_count"] != len(recipe["sources"]):
        raise IdentityError("compiled identity unavailable or source count differs")
    if any(actual[key] != recipe[key] for key in ("source_sha256", "provenance_sha256", "build_sha256")):
        raise IdentityError("compiled native identity differs from recipe")
    return result


def _atomic_write(path: Path, text: str):
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, temp = tempfile.mkstemp(prefix="." + path.name + ".", dir=path.parent)
    try:
        with os.fdopen(fd, "w", encoding="utf-8", newline="\n") as f:
            f.write(text)
        os.replace(temp, path)
    finally:
        if os.path.exists(temp):
            os.unlink(temp)


def generate_stamp(repo: Path | str, provenance: dict, output_header: Path | str, receipt: Path | str) -> dict:
    root, header, record = Path(repo).resolve(), Path(output_header).resolve(), Path(receipt).resolve()
    if header.name != STAMP_NAME or header == record:
        raise IdentityError("use the dedicated stamp filename and a separate recipe receipt")
    for path in (header, record):
        if path.is_relative_to(root) and not any(
                part in {"build", "out", "outputs"} for part in path.relative_to(root).parts[:-1]):
            raise IdentityError("in-checkout generated outputs require an explicit build/out/outputs directory")
        for source in TREE_ROOTS:
            if path.is_relative_to(root / source):
                raise IdentityError("generated outputs must be outside input source trees")
    recipe = make_recipe(collect_source_manifest(root), provenance)
    _atomic_write(record, json.dumps(recipe, indent=2, sort_keys=True) + "\n")
    _atomic_write(header, render_stamp(recipe))
    # The later build-owner verification is mandatory too; this catches only
    # edits occurring during generation, not edits during subsequent compile.
    verify_recipe(root, recipe)
    return recipe


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="command", required=True)
    generate = sub.add_parser("generate")
    generate.add_argument("--repo", required=True, type=Path)
    generate.add_argument("--provenance", required=True, type=Path)
    generate.add_argument("--header", required=True, type=Path)
    generate.add_argument("--receipt", required=True, type=Path)
    verify = sub.add_parser("verify")
    verify.add_argument("--repo", required=True, type=Path)
    verify.add_argument("--receipt", required=True, type=Path)
    artifact = sub.add_parser("verify-artifact")
    artifact.add_argument("--artifact", required=True, type=Path)
    artifact.add_argument("--receipt", required=True, type=Path)
    args = parser.parse_args()
    try:
        if args.command == "generate":
            recipe = generate_stamp(args.repo, json.loads(args.provenance.read_text()), args.header, args.receipt)
        elif args.command == "verify":
            recipe = json.loads(args.receipt.read_text())
            verify_recipe(args.repo, recipe)
        else:
            result = verify_compiled_identity(args.artifact, json.loads(args.receipt.read_text()))
            print(json.dumps(result, sort_keys=True))
            return
        print(json.dumps({"source_count": len(recipe["sources"]), "source_sha256": recipe["source_sha256"],
                          "provenance_sha256": recipe["provenance_sha256"], "build_sha256": recipe["build_sha256"]}, sort_keys=True))
    except (IdentityError, OSError, json.JSONDecodeError) as exc:
        parser.exit(1, f"fire build identity refused: {exc}\n")


if __name__ == "__main__":
    main()
