#!/usr/bin/env python3
"""Tiny real Mach-O/ar package fixtures, not a runtime kit/app/device build."""
import ast
import copy
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

REPO = Path(__file__).resolve().parents[2]
MODULE = REPO / "klepton/tools/fire_trace_package_identity.py"
spec = importlib.util.spec_from_file_location("fire_trace_package_identity", MODULE)
package = importlib.util.module_from_spec(spec)
spec.loader.exec_module(package)
identity = package.build_identity


def provenance():
    return {"target": "synthetic-arm64-host-package-fixture", "tools": [
        {"role": role, "path": "/fixture/"+role, "sha256": "1"*64, "version": "synthetic"}
        for role in ("cc", "cxx", "ld", "ar")],
        "sdk": {"name": "fixture", "version": "1", "build": "test", "settings_sha256": "2"*64},
        "commands": [{"name": "compile-fixture", "tool": "cxx", "arguments": ["fixture.cpp"]}],
        "dependencies": [], "external_recipes": []}


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


class FirePackageTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.shared = tempfile.TemporaryDirectory(prefix="fire-package-template-")
        cls.template = Path(cls.shared.name)
        repo, kit, work = (cls.template / x for x in ("repo", "kit", "work"))
        work.mkdir(); kit.mkdir()
        for name in identity.REQUIRED_FILES:
            p = repo / name; p.parent.mkdir(parents=True, exist_ok=True)
            p.write_text("synthetic fixture source for "+name)
        for name in ("klvr_fire_build.cpp", "klvr_fire_build.h"):
            shutil.copyfile(REPO / "klepton/runtime/openvr/src" / name, repo / "klepton/runtime/openvr/src" / name)
        shutil.copyfile(REPO / "klepton/visionos/gen_xcodeproj.py", repo / "klepton/visionos/gen_xcodeproj.py")
        core = repo / "klepton/runtime/core_fixture.c"
        core.write_text("int package_fixture_core(void){return 7;}\n")
        cls.recipe = identity.make_recipe(identity.collect_source_manifest(repo), provenance())
        (kit / package.RECIPE_NAME).write_text(json.dumps(cls.recipe))
        stamp = work / identity.STAMP_NAME; stamp.write_text(identity.render_stamp(cls.recipe))
        commands = [
            ["xcrun", "clang", "-arch", "arm64", "-c", str(core), "-o", str(work / "core.o")],
            ["xcrun", "clang++", "-arch", "arm64", "-std=c++17", "-I"+str(repo / "klepton/runtime/openvr/src"),
             '-DKLVR_FIRE_BUILD_STAMP_HEADER="'+str(stamp)+'"', "-c", str(repo / "klepton/runtime/openvr/src/klvr_fire_build.cpp"), "-o", str(work / "stamp.o")],
        ]
        for command in commands: subprocess.run(command, check=True, capture_output=True)
        for (role, relative), obj in zip(package.ARCHIVES, ("core.o", "stamp.o")):
            archive = kit / relative; archive.parent.mkdir(parents=True, exist_ok=True)
            subprocess.run(["xcrun", "ar", "rcs", str(archive), str(work / obj)], check=True, capture_output=True)
        receipt = {"kit_sha256": {name: sha(kit / name) for _, name in package.ARCHIVES}}
        (kit / package.RECEIPT_NAME).write_text(json.dumps(receipt))
        for (_, relative), staged in zip(package.ARCHIVES, package.STAGED):
            destination = repo / staged; destination.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(kit / relative, destination)
        consumer = work / "consumer.c"
        consumer.write_text('#include "klvr_fire_build.h"\nint package_fixture_core(void);\nint main(void){klvr_fire_build_identity v;return klvr_fire_build_identity_get(&v) && package_fixture_core()==7 ? 0:1;}\n')
        subprocess.run(["xcrun", "clang", "-arch", "arm64", "-I"+str(repo / "klepton/runtime/openvr/src"), "-c", str(consumer), "-o", str(work / "consumer.o")], check=True, capture_output=True)
        subprocess.run(["xcrun", "clang++", "-arch", "arm64", str(work / "consumer.o"), *[str(kit / x) for _, x in package.ARCHIVES], "-o", str(work / "final-executable")], check=True, capture_output=True)
        cls.native_block = cls.generator_block()

    @classmethod
    def tearDownClass(cls):
        cls.shared.cleanup()

    @staticmethod
    def generator_block():
        tree = ast.parse((REPO / "klepton/visionos/gen_xcodeproj.py").read_text())
        for node in ast.walk(tree):
            body = getattr(node, "body", None)
            if not isinstance(body, list): continue
            for index, statement in enumerate(body):
                if isinstance(statement, ast.ImportFrom) and statement.module == "fire_trace_package_identity":
                    return compile(ast.fix_missing_locations(ast.Module(body=body[index:], type_ignores=[])), "actual-generator-native-block", "exec")
        raise AssertionError("actual generator native metadata wiring missing")

    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="fire-package-case-")
        self.root = Path(self.temp.name)
        shutil.copytree(self.template, self.root, dirs_exist_ok=True)
        self.repo, self.kit, self.work = (self.root / x for x in ("repo", "kit", "work"))
        self.before = package.verify_kit(self.repo, self.kit, required=True)
        self.info = package.plist_values(self.before)
        self.executable = self.work / "final-executable"

    def tearDown(self):
        self.temp.cleanup()

    def verify(self):
        return package.verify_package(self.repo, self.kit, self.before, self.info, self.executable)

    def refresh_receipt(self):
        p = self.kit / package.RECEIPT_NAME; value = json.loads(p.read_text())
        value["kit_sha256"] = {name: sha(self.kit / name) for _, name in package.ARCHIVES}
        p.write_text(json.dumps(value))

    def generator(self, kit):
        base = dict(self.info, unrelated="keep")
        namespace = {"_base": base, "HERE": str(self.repo / "klepton/visionos"),
                     "os": os, "sys": sys, "pathlib": __import__("pathlib")}
        with patch.dict(sys.modules, {"fire_trace_package_identity": package}), patch.dict(os.environ, {}, clear=False):
            if kit is None: os.environ.pop("GLOVEBOX_FIRE_NATIVE_KIT", None)
            else: os.environ["GLOVEBOX_FIRE_NATIVE_KIT"] = str(kit)
            exec(self.native_block, namespace)
        return base

    def test_real_archive_and_final_executable_integration(self):
        result = self.verify()
        self.assertTrue(result["source_kit_staged_plist_executable_verified"])
        self.assertEqual(result["final_executable_stamp"]["mach_file_type"], 2)
        self.assertEqual(result["identity"], self.before.as_dict())
        self.assertEqual(len(self.info), 5)
        self.assertIs(type(self.info["KleptonFireNativeSourceCount"]), int)
        serialized = plistlib.dumps(self.info)
        self.assertEqual(plistlib.loads(serialized), self.info)
        self.assertEqual(self.generator(self.kit), dict(self.info, unrelated="keep"))

    def test_immutable_snapshot_and_domain_are_exact(self):
        with self.assertRaises(AttributeError): self.before.kit_sha256 = "0"*64
        expected = hashlib.sha256(package.KIT_DOMAIN + identity.canonical([r.as_dict() for r in self.before.archives])).hexdigest()
        self.assertEqual(expected, self.before.kit_sha256)
        self.assertEqual([r.role for r in self.before.archives], ["core", "addon"])
        copy_root = self.root / "relocated"; shutil.copytree(self.kit, copy_root)
        self.assertEqual(package.verify_kit(self.repo, copy_root, required=True), self.before)
        (self.kit / "KIT.json").write_text('{"irrelevant":"metadata"}')
        record = self.kit / package.RECEIPT_NAME
        value = json.loads(record.read_text()); value["extra_receipt_metadata"] = "changed"
        record.write_text(json.dumps(value))
        self.assertEqual(package.verify_kit(self.repo, self.kit, required=True).kit_sha256, expected)

    def test_core_and_addon_change_cannot_hide(self):
        for _, relative in package.ARCHIVES:
            archive = self.kit / relative; original = archive.read_bytes()
            archive.write_bytes(original + b"tampered")
            with self.assertRaises(ValueError): package.verify_kit(self.repo, self.kit, required=True)
            archive.write_bytes(original)

    def test_valid_but_changed_core_updates_hash_and_refuses_old_before(self):
        core = self.kit / package.ARCHIVES[0][1]
        extra = self.work / "different.c"; extra.write_text("int package_added_function(void){return 1;}\n")
        obj = self.work / "different.o"
        subprocess.run(["xcrun", "clang", "-arch", "arm64", "-c", str(extra), "-o", str(obj)], check=True, capture_output=True)
        subprocess.run(["xcrun", "ar", "rcs", str(core), str(obj)], check=True, capture_output=True)
        with self.assertRaises(ValueError): package.verify_kit(self.repo, self.kit, required=True)
        self.refresh_receipt()
        after = package.verify_kit(self.repo, self.kit, required=True)
        self.assertNotEqual(after.kit_sha256, self.before.kit_sha256)
        self.assertEqual(after.build_sha256, self.before.build_sha256)
        with self.assertRaisesRegex(ValueError, "changed during"): self.verify()

    def test_staged_core_and_addon_must_match_external_kit(self):
        for relative in package.STAGED:
            path = self.repo / relative; original = path.read_bytes(); path.write_bytes(original + b"bad")
            with self.assertRaises(ValueError): package.generator_values(self.repo, self.kit)
            with self.assertRaises(ValueError): self.verify()
            path.write_bytes(original)

    def test_stale_or_added_source_rejected(self):
        path = self.repo / "klepton/runtime/core_fixture.c"; original = path.read_bytes()
        path.write_bytes(original+b"changed")
        with self.assertRaisesRegex(ValueError, "changed"): package.verify_kit(self.repo, self.kit, required=True)
        path.write_bytes(original)
        path.with_name("extra.c").write_text("new inventory")
        with self.assertRaises(ValueError): self.verify()

    def test_malformed_recipe_and_receipt_rejected(self):
        for relative in [package.RECIPE_NAME, package.RECEIPT_NAME]:
            path = self.kit / relative; original = path.read_text()
            for bad in ["[]", '{"schema":1,"schema":1}', '{"x":NaN}', "{}", '{"kit_sha256":true}']:
                path.write_text(bad)
                with self.assertRaises((ValueError, TypeError, KeyError)): package.verify_kit(self.repo, self.kit, required=True)
            path.write_text(original)
        recipe = json.loads((self.kit / package.RECIPE_NAME).read_text()); recipe["source_sha256"] = "a"*64
        (self.kit / package.RECIPE_NAME).write_text(json.dumps(recipe))
        with self.assertRaises(ValueError): self.verify()

    def test_missing_or_wrong_receipt_archive_hash_rejected(self):
        path = self.kit / package.RECEIPT_NAME; original = path.read_text()
        for _, archive in package.ARCHIVES:
            for value in [None, True, 3, "A"*64, "0"*64]:
                record = json.loads(original)
                if value is None: record["kit_sha256"].pop(archive)
                else: record["kit_sha256"][archive] = value
                path.write_text(json.dumps(record))
                with self.assertRaises(ValueError): package.verify_kit(self.repo, self.kit, required=True)
        path.write_text(original)

    def test_unstamped_or_differently_stamped_addon_rejected(self):
        cpp = self.repo / "klepton/runtime/openvr/src/klvr_fire_build.cpp"
        obj = self.work / "wrong.o"; addon = self.kit / package.ARCHIVES[1][1]
        for stamped in [False, True]:
            flags = []
            if stamped:
                other = provenance(); other["sdk"]["build"] = "different"
                recipe = identity.make_recipe(identity.collect_source_manifest(self.repo), other)
                header = self.work / "other.h"; header.write_text(identity.render_stamp(recipe))
                flags = ['-DKLVR_FIRE_BUILD_STAMP_HEADER="'+str(header)+'"']
            subprocess.run(["xcrun", "clang++", "-arch", "arm64", "-std=c++17", *flags, "-c", str(cpp), "-o", str(obj)], check=True, capture_output=True)
            addon.unlink(); subprocess.run(["xcrun", "ar", "rcs", str(addon), str(obj)], check=True, capture_output=True)
            self.refresh_receipt()
            with self.assertRaises(ValueError): package.verify_kit(self.repo, self.kit, required=True)

    def test_duplicate_stamp_in_core_rejected(self):
        core = self.kit / package.ARCHIVES[0][1]
        subprocess.run(["xcrun", "ar", "rcs", str(core), str(self.work / "stamp.o")], check=True, capture_output=True)
        self.refresh_receipt()
        with self.assertRaisesRegex(ValueError, "membership"): package.verify_kit(self.repo, self.kit, required=True)

    def test_final_plist_mismatch_and_bool_count_rejected(self):
        for key in package.PLIST_KEYS:
            old = self.info[key]
            for value in [None, True, "wrong"]:
                if value is None: self.info.pop(key)
                else: self.info[key] = value
                with self.assertRaisesRegex(ValueError, "Info.plist"): self.verify()
                self.info[key] = old

    def test_final_executable_identity_required(self):
        self.executable.write_bytes(b"not a Mach-O")
        with self.assertRaises(ValueError): self.verify()
        self.executable = self.kit / package.ARCHIVES[1][1]
        with self.assertRaisesRegex(ValueError, "final native stamp"): self.verify()
        # Valid linked executable and available stamp, but a different build
        # recipe. Archive/plist checks alone cannot detect this final mismatch.
        other = provenance(); other["sdk"]["build"] = "wrong-final-build"
        recipe = identity.make_recipe(identity.collect_source_manifest(self.repo), other)
        header = self.work / "wrong-final-stamp.h"; header.write_text(identity.render_stamp(recipe))
        obj = self.work / "wrong-final.o"
        subprocess.run(["xcrun", "clang++", "-arch", "arm64", "-std=c++17",
                        '-DKLVR_FIRE_BUILD_STAMP_HEADER="'+str(header)+'"', "-c",
                        str(self.repo / "klepton/runtime/openvr/src/klvr_fire_build.cpp"), "-o", str(obj)], check=True, capture_output=True)
        self.executable = self.work / "wrong-final-executable"
        subprocess.run(["xcrun", "clang++", "-arch", "arm64", str(self.work / "consumer.o"),
                        str(self.kit / package.ARCHIVES[0][1]), str(obj), "-o", str(self.executable)], check=True, capture_output=True)
        with self.assertRaisesRegex(ValueError, "differs from recipe"): self.verify()

    def test_symlink_inputs_rejected(self):
        for relative in [package.RECIPE_NAME, package.RECEIPT_NAME, *[x for _, x in package.ARCHIVES]]:
            p = self.kit / relative; saved = p.with_suffix(p.suffix+".original"); p.rename(saved); p.symlink_to(saved)
            with self.assertRaises(ValueError): package.verify_kit(self.repo, self.kit, required=True)
            p.unlink(); saved.rename(p)

    def test_optional_legacy_and_required_main_behavior(self):
        (self.kit / package.RECIPE_NAME).unlink()
        self.assertIsNone(package.verify_kit(self.repo, self.kit))
        self.assertEqual(package.generator_values(self.repo, None), {})
        self.assertEqual(self.generator(None), {"unrelated": "keep"})
        with self.assertRaises(ValueError): package.verify_kit(self.repo, self.kit, required=True)
        with self.assertRaises(SystemExit): self.generator(self.kit)
        self.assertIsNone(package.verify_package(self.repo, None, None, {}, self.executable))
        with self.assertRaises(ValueError): package.verify_package(self.repo, None, None, self.info, self.executable)
        marker = self.repo / "klepton/visionos/Sources/KleptonFireTraceIntegration.swift"
        marker.parent.mkdir(parents=True, exist_ok=True); marker.write_text("factory fixture")
        self.assertTrue(package.requires_stamped_kit(self.repo))
        with self.assertRaises(ValueError): package.verify_package(self.repo, None, None, {}, self.executable)

    def test_forged_snapshot_does_not_bypass_field_types_or_archive_set(self):
        for changed in [self.before._replace(source_count=True), self.before._replace(archives=self.before.archives[:1]),
                        self.before._replace(kit_sha256="a"*64), self.before._replace(recipe_json=b"{}")]:
            with self.assertRaises(ValueError): package.plist_values(changed)


if __name__ == "__main__":
    unittest.main(verbosity=2)
