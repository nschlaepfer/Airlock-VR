#!/usr/bin/env python3
"""Bounded recipe/getter tests. No native-kit, app, game or device build."""
import copy
import importlib.util
import json
import os
from pathlib import Path
import shutil
import struct
import subprocess
import tempfile
import unittest

REPO = Path(__file__).resolve().parents[2]
MODULE = REPO / "klepton/tools/fire_trace_build_identity.py"
spec = importlib.util.spec_from_file_location("fire_trace_build_identity", MODULE)
identity = importlib.util.module_from_spec(spec)
spec.loader.exec_module(identity)


def provenance():
    # Deliberately synthetic. Never label this fixture a real kit identity.
    return {"target": "test-only-unknown", "tools": [
        {"role": role, "path": "/synthetic/" + role, "sha256": "1" * 64, "version": "fixture-only"}
        for role in ("cc", "cxx", "ld", "ar")],
        "sdk": {"name": "fixture", "version": "1", "build": "test", "settings_sha256": "2" * 64},
        "commands": [{"name": "compile-fixture", "tool": "cxx", "arguments": ["-O1", "-c", "fixture.cpp"]}],
        "dependencies": [{"name": "fixture-headers", "kind": "tree", "sha256": "3" * 64}],
        "external_recipes": [{"name": "test-only-build-wrapper", "sha256": "4" * 64}]}


class RecipeTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="fire-build-identity-")
        self.root = Path(self.temp.name) / "source"
        for name in identity.REQUIRED_FILES:
            self.put(name, "fixture for " + name)
        self.put("klepton/runtime/gfx/fixture.m", "objc")
        self.put("klepton/runtime/xr/fixture.S", "assembly")
        self.put("klepton/runtime/openvr/src/generated/fixture.inc", "generated")
        self.put("klepton/runtime/data/fixture.ttf", "embedded data")
        self.recipe = identity.make_recipe(identity.collect_source_manifest(self.root), provenance())

    def tearDown(self):
        self.temp.cleanup()

    def put(self, name, contents):
        p = self.root / name
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text(contents)
        return p

    def test_deterministic_and_detached(self):
        reordered = dict(reversed(list(provenance().items())))
        original = identity.collect_source_manifest(self.root)
        result = identity.make_recipe(original, reordered)
        self.assertEqual(result, self.recipe)
        identity.validate_recipe(result)
        original[0]["bytes"] += 1
        reordered["tools"][0]["version"] = "mutated caller"
        self.assertEqual(result, self.recipe)
        clone = Path(self.temp.name) / "clone"
        shutil.copytree(self.root, clone)
        self.assertEqual(identity.collect_source_manifest(clone), self.recipe["sources"])

    def test_runtime_source_and_data_closure(self):
        for name in ("klepton/runtime/gfx/fixture.m", "klepton/runtime/xr/fixture.S",
                     "klepton/runtime/openvr/src/generated/fixture.inc", "klepton/runtime/data/fixture.ttf"):
            path = self.root / name
            original = path.read_bytes()
            path.write_bytes(original + b"changed")
            with self.assertRaises(identity.IdentityError):
                identity.verify_recipe(self.root, self.recipe)
            changed = identity.make_recipe(identity.collect_source_manifest(self.root), provenance())
            self.assertNotEqual(changed["source_sha256"], self.recipe["source_sha256"])
            self.assertEqual(changed["provenance_sha256"], self.recipe["provenance_sha256"])
            path.write_bytes(original)

    def test_add_remove_rename_inventory(self):
        added = self.put("klepton/runtime/extra.h", "new input")
        with self.assertRaises(identity.IdentityError):
            identity.verify_recipe(self.root, self.recipe)
        added.unlink()
        old = self.root / "klepton/runtime/gfx/fixture.m"
        old.rename(old.with_name("renamed.m"))
        with self.assertRaises(identity.IdentityError):
            identity.verify_recipe(self.root, self.recipe)
        old.with_name("renamed.m").unlink()
        with self.assertRaises(identity.IdentityError):
            identity.verify_recipe(self.root, self.recipe)

    def test_outputs_tests_and_generated_stamp_excluded(self):
        for name in ("klepton/runtime/build/a.h", "klepton/runtime/tests/test.c", "klepton/tools/__pycache__/x.pyc",
                     "klepton/runtime/openvr/src/klvr_fire_build_stamp.h", "klepton/runtime/out/receipt.json"):
            self.put(name, "not input")
        identity.verify_recipe(self.root, self.recipe)

    def test_missing_required_and_symlink_refusal(self):
        required = self.root / identity.REQUIRED_FILES[0]
        required.unlink()
        with self.assertRaises(identity.IdentityError):
            identity.collect_source_manifest(self.root)
        required.write_text("restored")
        (self.root / "klepton/runtime/link.h").symlink_to(required)
        with self.assertRaises(identity.IdentityError):
            identity.collect_source_manifest(self.root)

    def test_provenance_inputs_and_argument_order(self):
        changes = [
            lambda p: p.update(target="different-target"),
            lambda p: p["tools"][0].update(version="different-compiler"),
            lambda p: p["tools"][0].update(sha256="5" * 64),
            lambda p: p["sdk"].update(build="different-sdk"),
            lambda p: p["commands"][0]["arguments"].reverse(),
            lambda p: p["dependencies"][0].update(sha256="6" * 64),
            lambda p: p["external_recipes"][0].update(sha256="7" * 64),
        ]
        for change in changes:
            p = provenance(); change(p)
            result = identity.make_recipe(self.recipe["sources"], p)
            self.assertEqual(result["source_sha256"], self.recipe["source_sha256"])
            self.assertNotEqual(result["provenance_sha256"], self.recipe["provenance_sha256"])
            self.assertNotEqual(result["build_sha256"], self.recipe["build_sha256"])

    def test_validation_rejects_malformed_and_tampered(self):
        changes = [lambda r: r.update(schema=True), lambda r: r.update(extra=1),
                   lambda r: r.update(build_sha256="0" * 64),
                   lambda r: r["provenance"]["tools"].pop(),
                   lambda r: r["provenance"]["tools"][0].update(sha256="A" * 64),
                   lambda r: r["provenance"]["sdk"].pop("build"),
                   lambda r: r["provenance"]["commands"][0].update(tool="unknown"),
                   lambda r: r["provenance"]["commands"][0].update(arguments=["bad\0arg"]),
                   lambda r: r["sources"][0].update(path="../outside.c"),
                   lambda r: r["sources"].reverse(), lambda r: r["sources"].pop()]
        for change in changes:
            r = copy.deepcopy(self.recipe); change(r)
            with self.assertRaises(identity.IdentityError):
                identity.validate_recipe(r)

    def test_generate_and_verify_without_self_reference(self):
        out = Path(self.temp.name) / "output"
        header, record = out / identity.STAMP_NAME, out / "recipe.json"
        generated = identity.generate_stamp(self.root, provenance(), header, record)
        self.assertEqual(generated, self.recipe)
        self.assertEqual(json.loads(record.read_text()), generated)
        self.assertEqual(header.read_text(), identity.render_stamp(generated))
        identity.verify_recipe(self.root, generated)
        with self.assertRaises(identity.IdentityError):
            identity.generate_stamp(self.root, provenance(), self.root / "klepton/runtime" / identity.STAMP_NAME, record)
        with self.assertRaises(identity.IdentityError):
            identity.generate_stamp(self.root, provenance(), header, self.root / "klepton/Makefile")

    def test_dependency_tree_fingerprints_paths_and_bytes(self):
        tree = Path(self.temp.name) / "dependency"
        tree.mkdir(); (tree / "a.h").write_text("same bytes")
        first = identity.fingerprint_tree(tree)
        (tree / "a.h").rename(tree / "b.h")
        self.assertNotEqual(first, identity.fingerprint_tree(tree))
        (tree / "b.h").write_text("different")
        self.assertNotEqual(first, identity.fingerprint_tree(tree))
        (tree / "link").symlink_to(tree / "b.h")
        with self.assertRaises(identity.IdentityError):
            identity.fingerprint_tree(tree)

    def test_compiled_getter_explicit_stamp_and_c_linkage(self):
        # Tiny source-only host builds: no runtime/kit/app is built.
        out = Path(self.temp.name) / "getter"; out.mkdir()
        cpp = REPO / "klepton/runtime/openvr/src/klvr_fire_build.cpp"
        include = cpp.parent
        consumer = out / "consumer.c"
        consumer.write_text(r'''
#include "klvr_fire_build.h"
#include <assert.h>
#include <stdlib.h>
#include <string.h>
int main(int argc, char **argv) {
    assert(argc == 5);
    klvr_fire_build_identity value;
    memset(&value, 0xaa, sizeof(value));
    assert(klvr_fire_build_identity_get(0) == 0);
    int available = atoi(argv[1]);
    assert(klvr_fire_build_identity_get(&value) == available);
    assert(value.schema == KLVR_FIRE_BUILD_SCHEMA && value.bytes == sizeof(value));
    assert(value.available == (unsigned)available);
    assert(strcmp(value.source_sha256, argv[2]) == 0);
    assert(strcmp(value.provenance_sha256, argv[3]) == 0);
    assert(strcmp(value.build_sha256, argv[4]) == 0);
    assert(available ? value.source_count > 0 : value.source_count == 0);
    return 0;
}
''')
        def run(args):
            result = subprocess.run(args, capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, str(args) + "\n" + result.stdout + result.stderr)
        cc = os.environ.get("CC", "clang"); cxx = os.environ.get("CXX", "clang++")
        run([cc, "-std=c11", "-Wall", "-Wextra", "-Werror", "-I" + str(include), "-c", str(consumer), "-o", str(out / "consumer.o")])
        valid = identity.render_stamp(self.recipe)
        # A plausible stamp on the include search path is ignored without opt-in.
        (out / identity.STAMP_NAME).write_text(valid)
        variants = {"absent": None, "valid": valid,
                    "zero": valid.replace(self.recipe["source_sha256"], "0" * 64),
                    "partial": "#define KLVR_FIRE_BUILD_STAMP_SCHEMA 1u\n",
                    "schema": valid.replace("STAMP_SCHEMA 1u", "STAMP_SCHEMA 2u"),
                    "count": valid.replace(f"STAMP_SOURCE_COUNT {len(self.recipe['sources'])}u", "STAMP_SOURCE_COUNT 0u"),
                    "short": valid.replace(self.recipe["source_sha256"], "1"),
                    "upper": valid.replace(self.recipe["source_sha256"], "A" * 64)}
        for label, stamp in variants.items():
            flags = []
            if stamp is not None:
                path = out / (label + ".h"); path.write_text(stamp)
                flags = ['-DKLVR_FIRE_BUILD_STAMP_HEADER="' + str(path) + '"']
            obj, exe = out / (label + ".o"), out / label
            run([cxx, "-std=c++17", "-O1", "-Wall", "-Wextra", "-Werror", "-fvisibility=hidden", "-I" + str(out), *flags, "-c", str(cpp), "-o", str(obj)])
            run([cxx, str(obj), str(out / "consumer.o"), "-o", str(exe)])
            expected = [self.recipe[k] for k in ("source_sha256", "provenance_sha256", "build_sha256")] if label == "valid" else ["", "", ""]
            run([str(exe), "1" if label == "valid" else "0", *expected])
            compiled = identity.read_compiled_identity(obj)
            self.assertEqual(compiled["identity"]["available"], label == "valid")
            self.assertEqual(compiled["symbol"], "_klvr_fire_build_identity_blob")
            if label == "valid":
                identity.verify_compiled_identity(obj, self.recipe)
                identity.verify_compiled_identity(exe, self.recipe)
            else:
                with self.assertRaises(identity.IdentityError):
                    identity.verify_compiled_identity(obj, self.recipe)
        archive = out / "libfixture.a"
        run([os.environ.get("AR", "ar"), "rcs", str(archive), str(out / "valid.o")])
        artifact = identity.verify_compiled_identity(archive, self.recipe)
        self.assertEqual(artifact["member"], "valid.o")
        original = (out / "valid.o").read_bytes()
        commands, cursor = struct.unpack_from("<I", original, 16)[0], 32
        segment = None
        for _ in range(commands):
            command, size = struct.unpack_from("<II", original, cursor)
            if command == 0x19:
                segment = cursor;break
            cursor += size
        self.assertIsNotNone(segment)
        for label, offset, fmt, value in (("segment-filesize", segment+48, "<Q", 0),
                                          ("segment-vmsize", segment+32, "<Q", 0),
                                          ("segment-fileoff", segment+40, "<Q", len(original)+1),
                                          ("macho-filetype", 12, "<I", 0)):
            data=bytearray(original);struct.pack_into(fmt,data,offset,value)
            path=out/(label+".o");path.write_bytes(data)
            with self.assertRaises(identity.IdentityError):
                identity.verify_compiled_identity(path,self.recipe)
        def ar_member(name,data):
            encoded=(name+"/").encode("ascii")
            self.assertLessEqual(len(encoded),16)
            result=encoded.ljust(16)+b"0".ljust(12)+b"0".ljust(6)+b"0".ljust(6)+b"644".ljust(8)+str(len(data)).encode().ljust(10)+b"`\n"+data
            return result+(b"\n" if len(data)&1 else b"")
        # A universal Mach-O member is unsupported, even if a separate thin
        # member provides a valid stamp. Never silently hide its definition.
        fat=struct.pack(">IIiiIII",0xcafebabe,1,16777228,0,32,len(original),3)+bytes(4)+original
        for label,payload in (("fat",fat),("unknown",b"unsupported object bytes")):
            path=out/(label+".a")
            path.write_bytes(b"!<arch>\n"+ar_member("valid.o",original)+ar_member("second.o",payload))
            with self.assertRaises(identity.IdentityError):
                identity.verify_compiled_identity(path,self.recipe)
        # Real ar output above includes the Apple symbol index. Also admit a
        # GNU-style directory table without treating it as a linkable object.
        index_header=b"/".ljust(16)+b"0".ljust(12)+b"0".ljust(6)+b"0".ljust(6)+b"644".ljust(8)+b"4".ljust(10)+b"`\n"
        index_archive=out/"index.a";index_archive.write_bytes(b"!<arch>\n"+index_header+bytes(4)+ar_member("valid.o",original))
        identity.verify_compiled_identity(index_archive,self.recipe)
        bad_recipe = identity.make_recipe(self.recipe["sources"], dict(provenance(), target="different"))
        with self.assertRaises(identity.IdentityError):
            identity.verify_compiled_identity(archive, bad_recipe)
        shutil.copyfile(out / "valid.o", out / "duplicate.o")
        run([os.environ.get("AR", "ar"), "rcs", str(archive), str(out / "duplicate.o")])
        with self.assertRaises(identity.IdentityError):
            identity.read_compiled_identity(archive)
        # A damaged symbol-bound record is rejected, not replaced by hash text
        # found elsewhere in the artifact.
        damaged = bytearray((out / "valid.o").read_bytes())
        location = identity.read_compiled_identity(out / "valid.o")["symbol_file_offset"]
        damaged[location+16] = ord("z")
        (out / "damaged.o").write_bytes(damaged)
        with self.assertRaises(identity.IdentityError):
            identity.read_compiled_identity(out / "damaged.o")
        with self.assertRaises(identity.IdentityError):
            identity.read_compiled_identity(consumer)
        missing = subprocess.run([cxx, "-std=c++17", '-DKLVR_FIRE_BUILD_STAMP_HEADER="/nonexistent/fire-build-stamp.h"', "-c", str(cpp), "-o", str(out / "missing.o")], capture_output=True)
        self.assertNotEqual(missing.returncode, 0)


if __name__ == "__main__":
    unittest.main()
