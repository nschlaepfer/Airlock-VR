"""CLI format-boundary tests; arguments: legacy binary, Pew binary, synthetic Pew fixture."""
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

LEGACY, PEW, FIXTURE = map(Path, sys.argv[1:4])


class HandTraceFormatTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="trace-format-test-", dir=FIXTURE.parent)
        self.directory = Path(self.temp.name)

    def tearDown(self):
        self.temp.cleanup()

    def pew(self, path, source="1" * 64, settings="2" * 64):
        # These are the declared synthetic fixture identities, not identity
        # values copied out of the trace to manufacture a passing comparison.
        result = subprocess.run([str(PEW), str(path), source, settings, "host_cli_test"], capture_output=True, text=True)
        return result.returncode, json.loads(result.stdout)

    def test_pew_exact_and_source_settings_mismatch(self):
        code, result = self.pew(FIXTURE)
        self.assertEqual(code, 0)
        self.assertTrue(result["complete"] and result["parity"])
        self.assertEqual(result["declaredOrigin"], "synthetic_fixture")
        self.assertGreater(result["operations"], 0)
        for source, settings in [("3" * 64, "2" * 64), ("1" * 64, "4" * 64)]:
            code, result = self.pew(FIXTURE, source, settings)
            self.assertEqual(code, 2)
            self.assertFalse(result["complete"] or result["parity"])

    def test_unfinalized_and_truncated_files(self):
        for name, payload in [("test.pew.partial", FIXTURE.read_bytes()),
                              ("test.pew.incomplete.jsonl", FIXTURE.read_bytes()),
                              ("truncated.jsonl", FIXTURE.read_bytes()[:-1])]:
            path = self.directory / name
            path.write_bytes(payload)
            code, result = self.pew(path)
            self.assertEqual(code, 2)
            self.assertFalse(result["complete"] or result["parity"])

    def legacy_fixture(self, schema):
        joints = [0.0] * 182
        joints[13] = 1.0
        rows = [{"kind": "session", "schema": schema, "representation": "wrist-relative-metres-xyzw", "source": "synthetic_fixture"},
                {"kind": "frame", "time": 0.0, "hand": 0, "tracked": 2, "joints": joints},
                {"kind": "end", "frames": 1, "complete": True}]
        if schema == 2:
            rows[1]["valid"] = 2
        path = self.directory / f"legacy-{schema}.jsonl"
        path.write_text("".join(json.dumps(row) + "\n" for row in rows))
        return path

    def test_legacy_schema_one_and_two_remain_explicit_baselines(self):
        for schema in (1, 2):
            result = subprocess.run([str(LEGACY), str(self.legacy_fixture(schema))], capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            rows = [json.loads(line) for line in result.stdout.splitlines()]
            self.assertEqual(rows[0]["scope"], "wrist_relative_basic_mapper_baseline")
            self.assertFalse(rows[0]["faithful_original_decision_parity"])
            self.assertFalse(rows[0]["game_execution"])
            self.assertEqual(rows[0]["clock_policy"], "observation_time_reused_as_processing_time")
            self.assertEqual(len(rows), 2)

    def test_legacy_cli_refuses_new_and_unknown_headers(self):
        unknown = self.directory / "unknown.jsonl"
        unknown.write_text('{"kind":"foreign","schema":1}\n')
        for path in [FIXTURE, unknown, self.legacy_fixture(3)]:
            result = subprocess.run([str(LEGACY), str(path)], capture_output=True, text=True)
            self.assertEqual(result.returncode, 2)
            self.assertEqual(result.stdout, "")


if __name__ == "__main__":
    unittest.main(argv=[sys.argv[0]], verbosity=2)
