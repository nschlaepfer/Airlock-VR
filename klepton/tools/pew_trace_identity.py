"""Identity shared by the app generator and the local firing replay builder."""
from pathlib import Path
import hashlib
import json

SOURCE_PATHS = (
    "klepton/visionos/Sources/KleptonPewPew.swift",
    "klepton/visionos/Sources/KleptonPewRearm.swift",
    "klepton/visionos/Sources/KleptonHandGestures.swift",
    "klepton/visionos/Sources/KleptonHandJoints.swift",
    "klepton/visionos/Sources/KleptonTrackedHand.swift",
    "klepton/visionos/Sources/KleptonObservedHandPair.swift",
    "klepton/visionos/Sources/KleptonPewTrace.swift",
    "klepton/visionos/Sources/KleptonPewTraceCapture.swift",
    "klepton/visionos/Sources/KleptonPewTraceConfiguration.swift",
    "klepton/visionos/Sources/KleptonFireTraceBuildConfiguration.swift",
    "klepton/visionos/Sources/KleptonFireTraceCollector.swift",
    "klepton/visionos/Sources/KleptonFireTraceFrame.swift",
    "klepton/visionos/Sources/KleptonFireTraceIntegration.swift",
    "klepton/visionos/Sources/KleptonFireTraceNative.swift",
    "klepton/visionos/Sources/KleptonFireTraceSession.swift",
    "klepton/visionos/Sources/KleptonFireDeliveryPolicy.swift",
    "klepton/visionos/Sources/KleptonReloadContext.swift",
    "klepton/visionos/Sources/KleptonPistolSupportContext.swift",
    "klepton/visionos/Sources/KleptonControllers.swift",
    "klepton/tools/pew_trace_identity.py",
)


def source_identity(repo: Path):
    files = {name: hashlib.sha256((repo / name).read_bytes()).hexdigest()
             for name in sorted(SOURCE_PATHS)}
    canonical = "klepton-pew-trace-v3\n" + "".join(
        f"{name}\0{digest}\n" for name, digest in files.items())
    return hashlib.sha256(canonical.encode("utf-8")).hexdigest(), files


def settings_identity(enabled: bool):
    # Side, scale, context, timestamps and reset calls are operation inputs.
    # Other gameplay settings are outside this recognizer-only replay scope.
    settings = {"enabled": enabled, "scope": "pew_recognizer_only", "schema": 3,
                "input_schema": "klepton_hand_sample_support_chain_and_orientation_v3"}
    encoded = json.dumps(settings, sort_keys=True, separators=(",", ":")).encode()
    return hashlib.sha256(encoded).hexdigest(), settings
