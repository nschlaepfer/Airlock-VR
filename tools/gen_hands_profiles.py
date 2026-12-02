#!/usr/bin/env python3
"""gen_hands_profiles.py: the hands profiles (packages/<id>/hands.json) compiled into the launcher.

  gen_hands_profiles.py              write launcher/App/AlyxLauncher/HandsProfiles.generated.swift
  gen_hands_profiles.py --check      exit 1 when that file is not what a write would make
  gen_hands_profiles.py --json ID    print profile ID layered on its bases, as JSON (tests, the coverage report)
  gen_hands_profiles.py --list       print each profile's id, base and Steam apps

Airlock (Build 99). Each file is layered on its "base" (objects merge key by key; anything else, arrays and null
included, replaces: the rule KleptonHandsProfile.layered follows), checked against schema 1, and written as Swift values
in the type's own field order, so a typo fails here instead of becoming a profile that quietly does nothing. The output
is deterministic: profiles in id order, numbers as written, no dates. The Swift type is KleptonHandsProfile in
klepton/visionos/Sources/KleptonHandGestures.swift; klepton/tests/hand_profile.swift checks that what this writes equals
what the JSON says, and that the alyx profile equals Build 98's constants.
"""
import argparse
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PACKAGES = ROOT / "packages"
OUT = ROOT / "launcher/App/AlyxLauncher/HandsProfiles.generated.swift"
SCHEMA_VERSION = 1

# Profiles whose mapping is still being worked out elsewhere. They get a placeholder in the generated file and nothing
# else: no guessed values.
PENDING = {}

HELPERS = ["alyx.opticalFire", "alyx.pointTeleport", "alyx.slidePriority", "alyx.pistolSupport", "alyx.observers"]
PINCH = ["none", "trigger", "primary", "secondary", "menu", "stickClick", "selector"]
GESTURE_MAP = ("struct", [
    ("indexPinch", ("enum", PINCH)), ("middlePinch", ("enum", PINCH)), ("ringPinch", ("enum", PINCH)),
    ("littlePinch", ("enum", PINCH)), ("thumbToPalm", ("enum", ["none", "primary", "secondary", "menu", "stickClick"])),
    ("fingersCurl", ("enum", ["none", "grip"])), ("thumbOnIndex", ("enum", ["none", "stick"])),
])
SOURCES = ("list", ("enum", ["pinch", "gunCurl"]))
PER_HAND = ("struct?", [("left", ("list?", "float")), ("right", ("list?", "float"))])

# KleptonHandsProfile's stored properties, in declaration order (the memberwise initializer's argument order).
SCHEMA = ("struct", [
    ("schema", "int"),
    ("id", "string"),
    ("rev", "int"),
    ("base", "string?"),
    ("match", ("struct", [("steamApp", ("list", "int"))])),
    ("weaponHand", ("enum", ["game", "left", "right"])),
    ("gestures", ("struct", [("left", GESTURE_MAP), ("right", GESTURE_MAP)])),
    ("triggers", ("struct", [("weapon", SOURCES), ("offhand", SOURCES)])),
    ("thresholds", ("struct", [
        ("pinchClosedMm", "float"), ("pinchOpenMm", "float"), ("curlClosedMm", "float"), ("curlOpenMm", "float"),
        ("dwellMs", "float"), ("gripGraceMs", "float"), ("stickArmMs", "float"), ("stickRangeMm", "float"),
        ("deadzone", "float"), ("inventoryGraceMs", "float"),
    ])),
    ("assists", ("struct", [
        ("throw", ("struct?", [("windowS", "float"), ("holdS", "float"), ("minPeak", "float"), ("minGain", "float")])),
        ("aimHold", "bool"), ("poseFilter", "bool"),
        # Airlock (Build 100): KleptonCatchAssist; null is off.
        ("catch", ("struct?", [
            ("windowS", "float"), ("closeCurl", "float"), ("twoFingerCurl", "float"), ("dwellMs", "float"),
            ("minPeak", "float"), ("maxFistS", "float"), ("minPinchPeak", "float"), ("maxPinchS", "float"),
            ("hands", ("enum", ["offhand", "both"])),
        ])),
    ])),
    ("helpers", ("list", ("choice", HELPERS))),
    ("pose", ("struct", [("gripRotDeg", PER_HAND), ("gripPosM", PER_HAND)])),
    ("doors", ("struct", [
        ("openvr", ("struct", [("controllerType", "string?"), ("bindingFile", "string?"), ("skeleton", "string"),
                               ("reportGameHz", "bool?")])),
        ("openxr", ("struct", [("hands", ("choice", ["off", "joints", "joints+profile"])), ("gripPitchDeg", "float?"),
                               ("aimPitchDeg", "float?")])),
    ])),
])
# Documentation only: neither checked against the type nor compiled.
FREE_TEXT = {"evidence"}


class ProfileError(Exception):
    pass


def layered(top, base):
    """`top` over `base`: objects merge key by key, anything else replaces."""
    out = dict(base)
    for key, value in top.items():
        if isinstance(value, dict) and isinstance(out.get(key), dict):
            out[key] = layered(value, out[key])
        else:
            out[key] = value
    return out


def load_sources(packages=PACKAGES):
    sources = {}
    for path in sorted(packages.glob("*/hands.json")):
        try:
            data = json.loads(path.read_text())
        except json.JSONDecodeError as e:
            raise ProfileError(f"{path.relative_to(ROOT)}: {e}") from None
        if not isinstance(data, dict):
            raise ProfileError(f"{path.relative_to(ROOT)}: not a JSON object")
        if data.get("id") != path.parent.name:
            raise ProfileError(f"{path.relative_to(ROOT)}: id {data.get('id')!r} is not the folder's name")
        sources[data["id"]] = (path, data)
    return sources


def resolve(sources):
    """Every profile layered on its bases, by id."""
    done = {}

    def build(pid, chain):
        if pid in done:
            return done[pid]
        if pid in chain:
            raise ProfileError("base cycle: " + " -> ".join(chain + [pid]))
        if pid not in sources:
            raise ProfileError(f"{chain[-1]}: unknown base {pid!r}")
        _, data = sources[pid]
        base = data.get("base")
        merged = layered(data, build(base, chain + [pid])) if base is not None else dict(data)
        done[pid] = merged
        return merged

    for pid in sorted(sources):
        build(pid, [])
    return done


def check(value, kind, where):
    """Validate one value against its schema kind; raises ProfileError with the key path."""
    if isinstance(kind, str) and kind.endswith("?"):
        if value is None:
            return
        kind = kind[:-1]
    if isinstance(kind, tuple) and kind[0].endswith("?"):
        if value is None:
            return
        kind = (kind[0][:-1],) + kind[1:]
    if kind == "int":
        if not isinstance(value, int) or isinstance(value, bool):
            raise ProfileError(f"{where}: want an integer, got {value!r}")
    elif kind == "float":
        if not isinstance(value, (int, float)) or isinstance(value, bool):
            raise ProfileError(f"{where}: want a number, got {value!r}")
    elif kind == "bool":
        if not isinstance(value, bool):
            raise ProfileError(f"{where}: want true or false, got {value!r}")
    elif kind == "string":
        if not isinstance(value, str):
            raise ProfileError(f"{where}: want a string, got {value!r}")
    elif kind[0] in ("enum", "choice"):
        if value not in kind[1]:
            raise ProfileError(f"{where}: {value!r} is not one of {', '.join(kind[1])}")
    elif kind[0] == "list":
        if not isinstance(value, list):
            raise ProfileError(f"{where}: want a list, got {value!r}")
        for i, item in enumerate(value):
            check(item, kind[1], f"{where}[{i}]")
    elif kind[0] == "struct":
        if not isinstance(value, dict):
            raise ProfileError(f"{where}: want an object, got {value!r}")
        names = [name for name, _ in kind[1]]
        extra = sorted(set(value) - set(names) - (FREE_TEXT if where == "" else set()))
        if extra:
            raise ProfileError(f"{where or 'profile'}: unknown key(s) {', '.join(extra)}")
        for name, sub in kind[1]:
            if name not in value:
                raise ProfileError(f"{where or 'profile'}: missing {name!r}")
            check(value[name], sub, f"{where}.{name}" if where else name)
    else:
        raise AssertionError(kind)


def validate(pid, p):
    where = f"profile {pid}"
    try:
        check(p, SCHEMA, "")
    except ProfileError as e:
        raise ProfileError(f"{where}: {e}") from None
    if p["schema"] != SCHEMA_VERSION:
        raise ProfileError(f"{where}: schema {p['schema']}, this generator writes {SCHEMA_VERSION}")
    t = p["thresholds"]
    if not 0 < t["pinchClosedMm"] < t["pinchOpenMm"]:
        raise ProfileError(f"{where}: pinchClosedMm must be positive and below pinchOpenMm")
    if not 0 < t["curlClosedMm"] < t["curlOpenMm"]:
        raise ProfileError(f"{where}: curlClosedMm must be positive and below curlOpenMm")
    if not 0 <= t["deadzone"] < 1:
        raise ProfileError(f"{where}: deadzone is a fraction of the stick's range, 0 to below 1")
    for key in ("dwellMs", "gripGraceMs", "stickArmMs", "stickRangeMm", "inventoryGraceMs"):
        if t[key] < 0 or (key == "stickRangeMm" and t[key] == 0):
            raise ProfileError(f"{where}: {key} must be positive")
    # The catch assist (KleptonHandsProfile.validate's same limits): a press at or under the grip's release threshold
    # (0.35) would fire on the open hand that arms it.
    c = p["assists"]["catch"]
    if c is not None:
        if not 0 < c["windowS"] <= 2:
            raise ProfileError(f"{where}: assists.catch.windowS must be above 0 and at most 2 s")
        for key in ("closeCurl", "twoFingerCurl"):
            if not 0.35 < c[key] <= 1:
                raise ProfileError(f"{where}: assists.catch.{key} must be above the grip's release (0.35) and at most 1")
        for key in ("dwellMs", "minPeak", "minPinchPeak"):
            if c[key] < 0:
                raise ProfileError(f"{where}: assists.catch.{key} must be positive")
        for key in ("maxFistS", "maxPinchS"):
            if c[key] <= 0:
                raise ProfileError(f"{where}: assists.catch.{key} must be positive")
    for role in ("weapon", "offhand"):
        sources = p["triggers"][role]
        if len(set(sources)) != len(sources):
            raise ProfileError(f"{where}: triggers.{role} names a source twice")
    if len(set(p["helpers"])) != len(p["helpers"]):
        raise ProfileError(f"{where}: a helper is named twice")
    for name in ("gripRotDeg", "gripPosM"):
        for side in ("left", "right"):
            v = (p["pose"][name] or {}).get(side)
            if v is not None and len(v) != 3:
                raise ProfileError(f"{where}: pose.{name}.{side} is x,y,z")


def profiles(packages=PACKAGES):
    sources = load_sources(packages)
    merged = resolve(sources)
    for pid, p in merged.items():
        validate(pid, p)
    # One profile per Steam app. match is layered like any key, so a profile based on a game's inherits its app ids, and
    # AirlockInput.applyHandsProfile takes the first match in id order: '_alyx-experiment' on base alyx would quietly
    # take every Alyx session. A profile that shares a game's base says "match": {"steamApp": []} unless it replaces it.
    owner = {}
    for pid in sorted(merged):
        for app in merged[pid]["match"]["steamApp"]:
            if app in owner:
                heirs = [q for q in (owner[app], pid) if "match" not in sources[q][1]]
                raise ProfileError(f"profiles {owner[app]} and {pid} both claim Steam app {app}"
                                   + (f" ({heirs[0]} inherits match from its base; give it its own)" if heirs else ""))
            owner[app] = pid
    return merged


def swift_string(s):
    out = s.replace("\\", "\\\\").replace("\"", "\\\"").replace("\n", "\\n")
    return f'"{out}"'


def swift_number(v):
    return repr(v) if isinstance(v, float) else str(v)


def swift_value(value, kind, indent, lead=0):
    """`value` as a Swift expression of its schema kind. `lead` is how much of the line precedes it (indent included),
    so a struct that would pass 118 columns is spread one argument per line instead."""
    if value is None:
        return "nil"
    if isinstance(kind, str):
        base = kind.rstrip("?")
        if base == "string":
            return swift_string(value)
        if base == "bool":
            return "true" if value else "false"
        return swift_number(value)
    tag = kind[0].rstrip("?")
    if tag == "enum":
        return "." + value
    if tag == "choice":
        return swift_string(value)
    if tag == "list":
        flat = "[" + ", ".join(swift_value(v, kind[1], indent) for v in value) + "]"
        if lead + len(flat) + 1 <= 118:
            return flat
        pad = " " * (indent + 4)
        return "[\n" + ",\n".join(pad + swift_value(v, kind[1], indent + 4) for v in value) + "]"
    if tag == "struct":
        flat = ".init(" + ", ".join(f"{name}: {swift_value(value[name], sub, indent)}" for name, sub in kind[1]) + ")"
        if lead + len(flat) + 1 <= 118 and "\n" not in flat:
            return flat
        pad = indent + 4
        args = [f"{name}: {swift_value(value[name], sub, pad, pad + len(name) + 2)}" for name, sub in kind[1]]
        return ".init(\n" + ",\n".join(" " * pad + a for a in args) + ")"
    raise AssertionError(kind)


def identifier(pid):
    words = [w for w in pid.replace("-", "_").split("_") if w]
    return "packaged" + "".join(w[:1].upper() + w[1:] for w in words)


def comment(text, indent, prefix="/// "):
    words, lines, line = text.split(), [], ""
    for w in words:
        if line and len(line) + 1 + len(w) + indent + len(prefix) > 120:
            lines.append(line)
            line = w
        else:
            line = f"{line} {w}" if line else w
    if line:
        lines.append(line)
    return "\n".join(" " * indent + prefix + l for l in lines)


def generate(merged, sources):
    out = [
        "// Generated by tools/gen_hands_profiles.py from packages/*/hands.json: do not edit. Change the JSON and run",
        "// `python3 tools/gen_hands_profiles.py` (`--check` says whether this file is current).",
        "// Airlock (Build 99). Wrapped in KL_ALYX_LAUNCHER because this folder also builds the standalone launcher",
        "// preview (launcher/App/project.yml), which has no KleptonHandsProfile.",
        "#if KL_ALYX_LAUNCHER",
        "extension KleptonHandsProfile {",
        "    /// Every package's profile, layered on its base, by id. AirlockInput.applyToGame picks one by Steam app id",
        "    /// (`match.steamApp`); a game no profile matches plays `_default-shooter` for now.",
        "    static let packaged: [String: KleptonHandsProfile] = [",
    ]
    for pid in sorted(merged):
        out.append(f"        {swift_string(pid)}: {identifier(pid)},")
    out.append("    ]")
    for pid in sorted(merged):
        path, data = sources[pid]
        p = merged[pid]
        out.append("")
        note = f"{path.relative_to(ROOT)}" + (f", on {p['base']}" if p["base"] else "") + "."
        if isinstance(data.get("evidence"), str):
            note += " " + data["evidence"]
        out.append(comment(note, 4))
        fields = [f"{name}: {swift_value(p[name], kind, 8, 8 + len(name) + 2)}" for name, kind in SCHEMA[1]]
        out.append(f"    static let {identifier(pid)} = KleptonHandsProfile(")
        out.append(",\n".join("        " + f for f in fields) + ")")
    for pid in sorted(PENDING):
        if pid in merged:
            continue
        out.append("")
        out.append(f"    // {pid}: placeholder, no profile yet.")
        out.append(comment(PENDING[pid], 4, "// "))
    out += ["}", "#endif", ""]
    return "\n".join(out)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--check", action="store_true", help="exit 1 when the generated file is not current")
    ap.add_argument("--json", metavar="ID", help="print one profile, layered, as JSON")
    ap.add_argument("--list", action="store_true", help="list the profiles")
    ap.add_argument("--packages", type=Path, default=PACKAGES, help=argparse.SUPPRESS)
    ap.add_argument("--out", type=Path, default=OUT, help=argparse.SUPPRESS)
    a = ap.parse_args()
    try:
        sources = load_sources(a.packages)
        merged = profiles(a.packages)
    except ProfileError as e:
        print(f"gen_hands_profiles: {e}", file=sys.stderr)
        return 2
    if a.json:
        if a.json not in merged:
            print(f"gen_hands_profiles: no profile {a.json!r} (have {', '.join(sorted(merged))})", file=sys.stderr)
            return 2
        print(json.dumps(merged[a.json], indent=2, sort_keys=True))
        return 0
    if a.list:
        for pid in sorted(merged):
            p = merged[pid]
            print(f"{pid}\tbase={p['base'] or '-'}\tsteamApp={','.join(map(str, p['match']['steamApp'])) or '-'}"
                  f"\thelpers={','.join(p['helpers']) or '-'}")
        return 0
    text = generate(merged, sources)
    if a.check:
        current = a.out.read_text() if a.out.exists() else ""
        if current != text:
            print(f"gen_hands_profiles: {a.out.relative_to(ROOT)} is stale; run tools/gen_hands_profiles.py",
                  file=sys.stderr)
            return 1
        print(f"gen_hands_profiles: {a.out.relative_to(ROOT)} is current ({len(merged)} profiles)")
        return 0
    a.out.write_text(text)
    print(f"gen_hands_profiles: wrote {a.out.relative_to(ROOT)} ({len(merged)} profiles: {', '.join(sorted(merged))})")
    return 0


if __name__ == "__main__":
    sys.exit(main())
