"""Cache lifecycle/failure tests. Tool fixture writes bytes; no guest executes."""
import importlib.util
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

spec = importlib.util.spec_from_file_location("guest_cache", Path(__file__).parents[1] / "tools/klepton_guest_cache.py")
cache = importlib.util.module_from_spec(spec)
spec.loader.exec_module(cache)


class GuestCacheTests(unittest.TestCase):
    def setUp(self):
        self.folder = tempfile.TemporaryDirectory(prefix="guest cache test ")
        self.addCleanup(self.folder.cleanup)
        root = Path(self.folder.name)
        self.source, self.output, self.state = root / "source", root / "image", root / "state/cache.json"
        self.tool, self.count = root / "tool.py", root / "count"
        self.source.write_bytes(b"source-a")
        self.tool.write_text('''import os,sys
from pathlib import Path
source,output,count=map(Path,sys.argv[1:4])
mode=sys.argv[4]
count.write_text(str(int(count.read_text())+1) if count.exists() else "1")
output.write_bytes(source.read_bytes()+os.environ.get("GUEST_CACHE_TEST_PROFILE", "unset").encode())
output.chmod(0o755)
if mode=="fail":
 output.write_bytes(b"incomplete")
 sys.exit(17)
if mode=="mutate": source.write_bytes(b"changed while building")
if mode=="debug": Path(str(output)+".debug").write_bytes(b"debug evidence")
if mode=="location": output.write_text(str(output.parent.parent))
''')
        previous = os.environ.pop("GUEST_CACHE_TEST_PROFILE", None)
        def restore_environment():
            if previous is None: os.environ.pop("GUEST_CACHE_TEST_PROFILE", None)
            else: os.environ["GUEST_CACHE_TEST_PROFILE"] = previous
        self.addCleanup(restore_environment)

    def build(self, mode="ok", context=(), force=False):
        return cache.ensure(self.source, self.output, self.state, [self.tool, sys.executable],
                            ["GUEST_CACHE_TEST_PROFILE"], context,
                            [sys.executable, str(self.tool), str(self.source), "{output}", str(self.count), mode],
                            [".debug"] if mode == "debug" else [], force)

    def test_unchanged_and_profile_transitions(self):
        self.assertTrue(self.build())
        self.assertFalse(self.build())
        for value in ["", "0", "enabled"]:
            os.environ["GUEST_CACHE_TEST_PROFILE"] = value
            self.assertTrue(self.build())
            self.assertEqual(self.output.read_bytes(), b"source-a" + value.encode())
            self.assertFalse(self.build())
        del os.environ["GUEST_CACHE_TEST_PROFILE"]
        self.assertTrue(self.build())
        self.assertEqual(self.count.read_text(), "5")

    def test_input_content_with_preserved_mtime(self):
        self.build(); stamp = self.source.stat().st_mtime_ns
        self.source.write_bytes(b"source-b")
        os.utime(self.source, ns=(stamp, stamp))
        self.assertTrue(self.build())
        self.assertEqual(self.output.read_bytes(), b"source-bunset")

    def test_tool_content_with_preserved_mtime(self):
        self.build(); stamp = self.tool.stat().st_mtime_ns
        self.tool.write_text(self.tool.read_text() + "\n# changed translator\n")
        os.utime(self.tool, ns=(stamp, stamp))
        self.assertTrue(self.build())

    def test_corrupt_output_and_mode(self):
        self.build(); expected = self.output.read_bytes()
        self.output.write_bytes(b"corrupt")
        self.assertTrue(self.build())
        self.assertEqual(self.output.read_bytes(), expected)
        self.output.chmod(0o644)
        self.assertTrue(self.build())
        self.assertEqual(self.output.stat().st_mode & 0o777, 0o755)

    def test_failure_retains_previous_artifact_and_receipt(self):
        self.build(); output, state = self.output.read_bytes(), self.state.read_bytes()
        with self.assertRaises(subprocess.CalledProcessError): self.build("fail")
        self.assertEqual(self.output.read_bytes(), output)
        self.assertEqual(self.state.read_bytes(), state)
        self.assertFalse(self.build())

    def test_inputs_changed_during_command_are_not_published(self):
        self.build(); output, state = self.output.read_bytes(), self.state.read_bytes()
        with self.assertRaisesRegex(RuntimeError, "inputs changed"): self.build("mutate")
        self.assertEqual(self.output.read_bytes(), output)
        self.assertEqual(self.state.read_bytes(), state)

    def test_context_and_debug_artifacts(self):
        self.assertTrue(self.build("debug", ["sdk-a"]))
        self.assertFalse(self.build("debug", ["sdk-a"]))
        self.assertTrue(self.build("debug", ["sdk-b"]))
        Path(str(self.output) + ".debug").unlink()
        self.assertTrue(self.build("debug", ["sdk-b"]))

    def test_missing_or_invalid_state_cannot_reuse_legacy_output(self):
        self.build()
        for value in [None, "{broken", "[]", "null", json.dumps({"profile": {}})]:
            if value is None: self.state.unlink()
            else: self.state.write_text(value)
            self.assertTrue(self.build())

    def test_input_cannot_be_used_as_output(self):
        with self.assertRaises(ValueError):
            cache.ensure(self.source, self.source, self.state, [self.tool], [], [], ["tool", "{output}"])
        self.assertEqual(self.source.read_bytes(), b"source-a")

    def test_scratch_stays_outside_packaged_output_directory(self):
        self.build("location")
        self.assertEqual(Path(self.output.read_text()), self.state.parent.resolve())
        self.assertFalse(list(self.output.parent.glob(".*-build-*")))

    def test_requested_side_effect_can_bypass_cache(self):
        self.assertTrue(self.build())
        self.assertFalse(self.build())
        self.assertTrue(self.build(force=True))
        self.assertEqual(self.count.read_text(), "2")
        self.assertFalse(self.build())


if __name__ == "__main__":
    unittest.main()
