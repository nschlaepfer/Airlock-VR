"""Bounded source/settings identity checks. Args: trusted repo, evidence folder."""
import importlib.util
import json
from pathlib import Path
import shutil
import sys
import tempfile

repo, evidence = map(Path, sys.argv[1:3])
spec = importlib.util.spec_from_file_location("identity_v2", repo / "klepton/tools/pew_trace_identity.py")
identity = importlib.util.module_from_spec(spec)
spec.loader.exec_module(identity)
checks = 0

def check(condition):
    global checks
    checks += 1
    assert condition

with tempfile.TemporaryDirectory(prefix="identity-fixture-", dir=evidence) as folder:
    private = Path(folder)
    for name in identity.SOURCE_PATHS:
        target = private / name
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(repo / name, target)
    initial, components = identity.source_identity(private)
    check(initial == identity.source_identity(private)[0])
    for name in identity.SOURCE_PATHS:
        target = private / name
        before = target.read_bytes()
        target.write_bytes(before + b"\n// synthetic source identity mutation\n")
        check(identity.source_identity(private)[0] != initial)
        target.write_bytes(before)
    check(identity.source_identity(private) == (initial, components))
    yes, setting = identity.settings_identity(True)
    no, disabled = identity.settings_identity(False)
    check(yes != no and disabled["enabled"] is False)
    check(setting["schema"] == 3)
    check(setting["input_schema"] == "klepton_hand_sample_support_chain_and_orientation_v3")
    check("klepton/visionos/Sources/KleptonTrackedHand.swift" in identity.SOURCE_PATHS)
    for name in ["BuildConfiguration", "Collector", "Frame", "Integration", "Native", "Session"]:
        check("klepton/visionos/Sources/KleptonFireTrace" + name + ".swift" in identity.SOURCE_PATHS)
    check('static let inputSchema="' + setting["input_schema"] + '"' in
          (private / "klepton/visionos/Sources/KleptonPewTrace.swift").read_text())
    check('klepton-pew-trace-v3\\n' in
          (private / "klepton/tools/pew_trace_identity.py").read_text())
print(json.dumps({"checks": checks, "scope": "private source identity mutation fixture; no recording enabled"}))
