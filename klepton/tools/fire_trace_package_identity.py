#!/usr/bin/env python3
"""Fail-closed native firing identity for package inputs and final outputs.

The post-build hand-runtime-receipt.json supplies expected archive hashes; it is
not authenticated here and remains the trusted build owner's responsibility.
KitSHA256 = SHA256(b'org.glovebox.fire-package/kit-archives/v1\\0' + canonical
JSON of ordered role/path/bytes/sha256 records for core and addon). It includes
BOTH static archives and excludes KIT.json, receipt, recipe and Info.plist,
so no receipt/self/plist hash cycle exists. This identifies selected linker
inputs, not all renderer dependencies or proof of native code execution.
"""
from __future__ import annotations

import hashlib
import importlib.util
import json
from pathlib import Path
import plistlib
import struct
from typing import NamedTuple

_spec = importlib.util.spec_from_file_location(
    "_fire_package_build_identity", Path(__file__).with_name("fire_trace_build_identity.py"))
build_identity = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(build_identity)

RECIPE_NAME = "fire-native-recipe.json"
RECEIPT_NAME = "hand-runtime-receipt.json"
ARCHIVES = (
    ("core", "Klepton.xcframework/xros-arm64/libklepton.a"),
    ("addon", "Frameworks/KleptonAlyx.xcframework/xros-arm64/libKleptonAlyx.a"),
)
STAGED = (
    "klepton/build/Klepton.xcframework/xros-arm64/libklepton.a",
    "klepton/visionos/Frameworks/KleptonAlyx.xcframework/xros-arm64/libKleptonAlyx.a",
)
PLIST_KEYS = (
    "KleptonFireNativeSourceSHA256", "KleptonFireNativeProvenanceSHA256",
    "KleptonFireNativeBuildSHA256", "KleptonFireNativeKitSHA256", "KleptonFireNativeSourceCount",
)
KIT_DOMAIN = b"org.glovebox.fire-package/kit-archives/v1\0"


class PackageIdentityError(ValueError):
    pass


class ArchiveIdentity(NamedTuple):
    role: str
    path: str
    bytes: int
    sha256: str

    def as_dict(self):
        return self._asdict()


class NativeKitIdentity(NamedTuple):
    source_count: int
    source_sha256: str
    provenance_sha256: str
    build_sha256: str
    kit_sha256: str
    recipe_sha256: str
    recipe_json: bytes
    archives: tuple[ArchiveIdentity, ...]

    def as_dict(self):
        return {"schema": 1, "source_count": self.source_count,
                "source_sha256": self.source_sha256, "provenance_sha256": self.provenance_sha256,
                "build_sha256": self.build_sha256, "kit_sha256": self.kit_sha256,
                "recipe_sha256": self.recipe_sha256, "kit_domain": KIT_DOMAIN[:-1].decode("ascii"),
                "archives": [record.as_dict() for record in self.archives]}


def requires_stamped_kit(repo: Path | str) -> bool:
    """Archived pre-companion apps remain buildable; shipping factory requires identity."""
    return (Path(repo) / "klepton/visionos/Sources/KleptonFireTraceIntegration.swift").exists()


def _regular(root: Path, relative: str) -> Path:
    path = root
    for part in Path(relative).parts:
        path = path / part
        if path.is_symlink():
            raise PackageIdentityError("symlink package input: " + relative)
    if not path.is_file():
        raise PackageIdentityError("missing regular package input: " + relative)
    return path


def _json(path: Path):
    def pairs(items):
        result = {}
        for key, value in items:
            if key in result:
                raise PackageIdentityError("duplicate JSON key in " + path.name)
            result[key] = value
        return result
    def constant(value):
        raise PackageIdentityError("nonfinite JSON constant in " + path.name)
    if path.stat().st_size > 32 * 1024 * 1024:
        raise PackageIdentityError("package metadata exceeds bounded size")
    return json.loads(path.read_text(encoding="utf-8"), object_pairs_hook=pairs, parse_constant=constant)


def _archive(root: Path, role: str, relative: str) -> ArchiveIdentity:
    path = _regular(root, relative)
    before = path.stat()
    data = path.read_bytes()
    after = path.stat()
    if (before.st_ino, before.st_size, before.st_mtime_ns) != (after.st_ino, after.st_size, after.st_mtime_ns):
        raise PackageIdentityError("archive changed during verification: " + relative)
    if not data.startswith(b"!<arch>\n"):
        raise PackageIdentityError("expected static ar archive: " + relative)
    objects, definitions = 0, 0
    for name, member in build_identity._archive_members(data):
        if name in {"/", "//", "/SYM64/", "__.SYMDEF", "__.SYMDEF SORTED", "__.SYMDEF_64", "__.SYMDEF_64 SORTED"}:
            continue
        if len(member) < 32 or member[:4] != b"\xcf\xfa\xed\xfe":
            raise PackageIdentityError("unsupported native archive member: " + name)
        _, cpu, _, kind = struct.unpack_from("<IiiI", member)
        if cpu != 0x0100000c or kind != 1:
            raise PackageIdentityError("archive member must be arm64 Mach-O object: " + name)
        definitions += len(build_identity._macho_identities(member))
        objects += 1
    if objects == 0 or definitions != (1 if role == "addon" else 0):
        raise PackageIdentityError("unexpected identity/object membership: " + relative)
    return ArchiveIdentity(role, relative, len(data), hashlib.sha256(data).hexdigest())


def _kit_hash(records: tuple[ArchiveIdentity, ...]) -> str:
    return hashlib.sha256(KIT_DOMAIN + build_identity.canonical([r.as_dict() for r in records])).hexdigest()


def verify_kit(repo: Path | str, kit: Path | str | None, *, required: bool = False) -> NativeKitIdentity | None:
    """Revalidate source inventory, receipt archives and exact addon stamp; no execution."""
    if kit is None:
        if required:
            raise PackageIdentityError("native firing recorder requires an explicit stamped kit")
        return None
    root = Path(kit).resolve(strict=True)
    if not root.is_dir():
        raise PackageIdentityError("native kit must be a directory")
    if not (root / RECIPE_NAME).exists():
        if required:
            raise PackageIdentityError("native kit has no " + RECIPE_NAME)
        return None
    recipe_path = _regular(root, RECIPE_NAME)
    recipe = _json(recipe_path)
    build_identity.verify_recipe(repo, recipe)
    record = _json(_regular(root, RECEIPT_NAME))
    expected = record.get("kit_sha256") if isinstance(record, dict) else None
    if not isinstance(expected, dict):
        raise PackageIdentityError("runtime receipt has no archive hash inventory")
    archives = tuple(_archive(root, role, path) for role, path in ARCHIVES)
    for archive in archives:
        if type(expected.get(archive.path)) is not str or expected[archive.path] != archive.sha256:
            raise PackageIdentityError("runtime receipt archive differs: " + archive.path)
    stamp = build_identity.verify_compiled_identity(root / ARCHIVES[1][1], recipe)
    if stamp["artifact_sha256"] != archives[1].sha256:
        raise PackageIdentityError("addon changed between archive and stamp verification")
    encoded = build_identity.canonical(recipe)
    return NativeKitIdentity(len(recipe["sources"]), recipe["source_sha256"], recipe["provenance_sha256"],
                             recipe["build_sha256"], _kit_hash(archives), hashlib.sha256(encoded).hexdigest(), encoded, archives)


def _validate_snapshot(snapshot: NativeKitIdentity):
    if not isinstance(snapshot, NativeKitIdentity) or type(snapshot.source_count) is not int:
        raise PackageIdentityError("invalid immutable native identity snapshot")
    recipe = json.loads(snapshot.recipe_json)
    build_identity.validate_recipe(recipe)
    if snapshot.recipe_json != build_identity.canonical(recipe):
        raise PackageIdentityError("noncanonical recipe in snapshot")
    if (snapshot.source_count != len(recipe["sources"]) or
            any(getattr(snapshot, key) != recipe[key] for key in ("source_sha256", "provenance_sha256", "build_sha256")) or
            snapshot.recipe_sha256 != hashlib.sha256(snapshot.recipe_json).hexdigest()):
        raise PackageIdentityError("snapshot identity differs from recipe")
    if len(snapshot.archives) != 2:
        raise PackageIdentityError("snapshot requires core and addon")
    for row, (role, path) in zip(snapshot.archives, ARCHIVES):
        if not isinstance(row, ArchiveIdentity) or (row.role, row.path) != (role, path) or type(row.bytes) is not int or row.bytes <= 8:
            raise PackageIdentityError("invalid snapshot archive row")
        build_identity._hash(row.sha256, "archive.sha256")
    if snapshot.kit_sha256 != _kit_hash(snapshot.archives):
        raise PackageIdentityError("snapshot KitSHA256 differs from archives")
    return recipe


def plist_values(snapshot: NativeKitIdentity | None) -> dict:
    if snapshot is None:
        return {}
    _validate_snapshot(snapshot)
    return dict(zip(PLIST_KEYS, (snapshot.source_sha256, snapshot.provenance_sha256,
                                snapshot.build_sha256, snapshot.kit_sha256, snapshot.source_count)))


def verify_staged(repo: Path | str, snapshot: NativeKitIdentity) -> None:
    """Verify the actual archive paths referenced by the generated Xcode project."""
    _validate_snapshot(snapshot)
    root = Path(repo).resolve(strict=True)
    for expected, staged in zip(snapshot.archives, STAGED):
        actual = _archive(root, expected.role, staged)
        if (actual.bytes, actual.sha256) != (expected.bytes, expected.sha256):
            raise PackageIdentityError("staged linker archive differs from verified kit: " + staged)


def generator_values(repo: Path | str, kit: Path | str | None) -> dict:
    """No explicit kit means no claim; an explicitly selected invalid kit is fatal."""
    if kit is None:
        return {}
    snapshot = verify_kit(repo, kit, required=True)
    verify_staged(repo, snapshot)
    return plist_values(snapshot)


def verify_package(repo: Path | str, kit: Path | str | None, before: NativeKitIdentity | None,
                   info: dict, executable: Path | str) -> dict | None:
    """Post-build source/kit/staged/plist/executable validation. Does not sign anything."""
    if before is None:
        if requires_stamped_kit(repo) or any(key in info for key in PLIST_KEYS):
            raise PackageIdentityError("unstamped package cannot claim native firing identity")
        return None
    recipe = _validate_snapshot(before)
    after = verify_kit(repo, kit, required=True)
    if after != before:
        raise PackageIdentityError("native source/recipe/archive identity changed during app build")
    verify_staged(repo, after)
    for key, expected in plist_values(after).items():
        if type(info.get(key)) is not type(expected) or info[key] != expected:
            raise PackageIdentityError("final Info.plist native identity mismatch: " + key)
    stamp = build_identity.verify_compiled_identity(executable, recipe)
    if stamp["cpu_type"] != 0x0100000c or stamp["mach_file_type"] != 2 or "member" in stamp:
        raise PackageIdentityError("final native stamp must be in the arm64 executable")
    return {"identity": after.as_dict(), "final_executable_stamp": stamp,
            "source_kit_staged_plist_executable_verified": True}
