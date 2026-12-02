#!/usr/bin/env python3
"""Score one Airlock play session from its logs: what the player did, how hands did it, and how the game ran.

    python3 tools/session_scorecard.py --pull --bundle-id YOUR_BUNDLE_ID  # copy the logs off the headset into sessions/<time>/, score
    python3 tools/session_scorecard.py <folder>          # score a folder already pulled
    python3 tools/session_scorecard.py <folder> --boot klepton-boot.prev.log   # a different run in that folder
    python3 tools/session_scorecard.py <folder> --baseline <folder>   # side by side with another session

A folder holds what the game writes to its Documents: klepton-boot.log (Airlock and the runtime), console.log (the
game's console with the playtest observer's KLPLAY lines) and perf.txt. The scorecard is printed and saved beside them
as scorecard.md. Each number is set against the controller baseline in docs/HANDS_GOAL.md, and the list of game
actions used is the evidence docs/GAMEPLAY_GAPS.md asks for. Read-only on the device: --pull only copies files.

From Build 99 the header names the hands profile the session played (the `[hands] profile` line: id, revision, hash,
helpers), and a generic section any game gets reads the periodic `[hands] summary` lines: presses and holds per Touch
component and hand, and the false-press proxies (presses shorter than 60 ms, presses within 150 ms of a tracking loss).
--baseline compares two sessions and refuses when both name a profile and what ran differs: the profile's hash, the
helpers the build had, the player's Fire (gun curl) and point-teleport switches, the catch assist, or the trigger mode
(--allow-profile-mismatch for an A/B of them, such as the helper-value table); a session from before Build 99 names
none and is compared.

From Build 100 the catch assist logs one `[catch]` line per window it opened after a gravity-glove pull (what opened
it, whether and how the grip closed in it, how long after it opened). The scorecard reports them beside the game's
catch rate, and places the game's KLPLAY pulls and catches on the boot log's clock to say which pulls had which kind
of window and which were caught. For an A/B, play one session with `airlock.catchAssist` false and compare it with
--baseline --allow-profile-mismatch.
"""
import argparse
import bisect
import os
import datetime
import re
import statistics
import subprocess
import sys
from pathlib import Path

def default_device() -> str:
    """The headset to pull from: $AIRLOCK_DEVICE, else the one connected Apple Vision Pro devicectl lists."""
    if os.environ.get("AIRLOCK_DEVICE"):
        return os.environ["AIRLOCK_DEVICE"]
    r = subprocess.run(["xcrun", "devicectl", "list", "devices"], capture_output=True, text=True)
    for line in r.stdout.splitlines():
        if "Vision Pro" in line and " connected " in f" {line} ":
            m = re.search(r"\b([0-9A-F]{8}-[0-9A-F]{16})\b", line)
            if m:
                return m.group(1)
    sys.exit("No connected Apple Vision Pro found: wake and unlock it, or set AIRLOCK_DEVICE / --device.")


PULL = {"klepton-boot.log": "klepton-boot.log", "klepton-boot.prev.log": "klepton-boot.prev.log",
        "klfz/perf.txt": "perf.txt", "alyx/assets/hlvr/console.log": "console.log"}

# Controller reference, Build 92, 2026-10-17 (docs/HANDS_GOAL.md).
BASELINE = {"catch": 0.74, "followup_median": 0.96, "followup_fastest": 0.49, "eject_insert": 4.2,
            "insert_chamber": 1.3, "teleport_per_min": 7.5}

# Game actions (the shim's first-press lines) and the GAMEPLAY_GAPS.md row each one evidences.
ROWS = [
    ("Fire", ["weapon/in/fire"]),
    ("Weapon selector", ["weapon/in/showinventory"]),
    ("Reload / release slide", ["weapon/in/reload", "weapon/in/releaseslide"]),
    ("Eject / open chamber", ["weapon/in/ejectclip", "weapon/in/openchamber"]),
    ("Shotgun grenade launcher", ["weapon/in/altfire"]),
    ("SMG burst mode", ["weapon/in/toggleburstfire"]),
    ("Laser sight", ["interact/in/togglelasersight"]),
    ("Grab / use / glove lock", ["interact/in/use", "interact/in/gglock"]),
    ("Health syringe", ["interact/in/healthpen"]),
    ("Grenades", ["interact/in/armgrenade", "interact/in/armxengrenade", "interact/in/squeezexengrenade"]),
    ("Teleport", ["move/in/teleport"]),
    ("Turn", ["move/in/turnleft", "move/in/turnright"]),
    ("Step back / dash", ["move/in/moveback", "move/in/shiftdashjump"]),
    ("Mantle / climb", ["move/in/walkmantle"]),
    ("Walk / adjust height", ["move/in/walk", "move/in/adjustheight"]),
    ("Game menu", ["dev/in/togglemenu"]),
]


def pull(dest: Path, device: str, bundle_id: str) -> None:
    dest.mkdir(parents=True, exist_ok=True)
    for source, name in PULL.items():
        r = subprocess.run(["xcrun", "devicectl", "device", "copy", "from", "--device", device,
                            "--domain-type", "appDataContainer", "--domain-identifier", bundle_id,
                            "--source", "Documents/" + source, "--destination", str(dest / name)],
                           capture_output=True, text=True)
        print(f"{'copied' if r.returncode == 0 else 'missing'} {source}", file=sys.stderr)


def stamp(line: str):
    m = re.match(r"(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d\.\d+)", line)
    return datetime.datetime.strptime(m.group(1), "%Y-%m-%d %H:%M:%S.%f") if m else None


def median(xs):
    return statistics.median(xs) if xs else None


def fmt(x, unit="", digits=2):
    return "–" if x is None else f"{x:.{digits}f}{unit}"


def parse_profile(line: str):
    """`[hands] profile id=alyx rev=1 sha=... helpers=a,b weapon=game triggers=... source=packaged [unavailable=...]`."""
    m = re.search(r"\[hands\] profile (id=.*)", line)
    if not m:
        return None
    fields = dict(kv.split("=", 1) for kv in m.group(1).split() if "=" in kv)
    if "id" not in fields:
        return None
    fields["helpers"] = [] if fields.get("helpers", "none") == "none" else fields["helpers"].split(",")
    fields["unavailable"] = fields["unavailable"].split(",") if fields.get("unavailable") else []
    return fields


SUMMARY_COMPONENTS = ["trigger", "grip", "a", "b", "menu", "stickclick", "stick", "curl"]
COMPONENT_NAMES = {"trigger": "Trigger", "grip": "Grip", "a": "A / X", "b": "B / Y", "menu": "Menu",
                   "stickclick": "Stick click", "stick": "Stick (touched / thumb on index)",
                   "curl": "Gun curl handed to the game"}


def add_summary(acc: dict, line: str) -> None:
    """One `[hands] summary` line (KleptonHandsSummary): per hand and input path, each component is
    presses,held seconds,presses shorter than 60 ms,presses within 150 ms of a tracking loss."""
    m = re.search(r"\[hands\] summary (.*)", line)
    if not m:
        return
    fields = dict(kv.split("=", 1) for kv in m.group(1).split() if "=" in kv)
    hand, path = fields.get("hand"), fields.get("input", "hands")
    if hand not in ("L", "R"):
        return
    row = acc.setdefault(path, {}).setdefault(hand, {"span": 0.0, "frames": 0, "lost": 0, "lines": 0,
                                                     "c": {k: [0, 0.0, 0, 0] for k in SUMMARY_COMPONENTS}})
    try:
        row["span"] += float(fields.get("span_s", 0))
        row["frames"] += int(fields.get("frames", 0))
        row["lost"] += int(fields.get("lost_frames", 0))
        for k in SUMMARY_COMPONENTS:
            if k in fields:
                p, h, short, near = fields[k].split(",")
                c = row["c"][k]
                c[0] += int(p); c[1] += float(h); c[2] += int(short); c[3] += int(near)
    except ValueError:
        return
    row["lines"] += 1


# KleptonCatchWindow.logLine: what opened the window (from the Build 100 review, with the peak's direction: its share
# toward the head, `?` without a head pose, and up), then the grip (assisted or stock, seconds after the window opened,
# the curl that pressed, and for an assisted press how long it was held and when the stock one would have come), or why
# there was none; then how long before the line the window opened, which places it on the boot log's clock.
# KleptonCatchAssist.Miss.logLine: a short lock let go that opened no window, and why (slow, long, direction).
CATCH_LOCK = (r"\[catch\] ([LR]) (fist|pinch) lock ([\d.]+) s, peak ([\d.]+) m/s"
              r"(?: \(head ([+-][\d.]+|\?), up ([+-][\d.]+)\))?: ")
CATCH_LINE = re.compile(
    CATCH_LOCK + r"(?:(assisted|stock) grip \+([\d.]+) s \(curl ([\d.]+)\)(?: held ([\d.]+)(\+?) s)?"
    r"(?:, stock (?:\+([\d.]+) s|(never|unknown)))?"
    r"|no grip, (expired|replaced|cancelled)(?: \((\w+)\))?(?: \+([\d.]+) s)?); opened ([\d.]+) s ago")
CATCH_MISS = re.compile(CATCH_LOCK + r"no window \((\w+)\)")


def parse_catch(line: str, t):
    """One `[catch]` line as a dict (None if it is not one); `opened` is the window's moment on the boot log's clock. A
    near miss (no window) has `end` "miss", `why` its reason, and `opened` the line's own moment."""
    m = CATCH_LINE.search(line)
    f = lambda i: float(m.group(i)) if m.group(i) and m.group(i) != "?" else None
    if not m:
        m = CATCH_MISS.search(line)
        if not m:
            return None
        return {"hand": m.group(1), "source": m.group(2), "lock": f(3), "peak": f(4), "toward": f(5), "up": f(6),
                "end": "miss", "why": m.group(7), "opened": t}
    return {"hand": m.group(1), "source": m.group(2), "lock": f(3), "peak": f(4), "toward": f(5), "up": f(6),
            "end": m.group(7) or m.group(14), "why": m.group(15), "grip": f(8), "curl": f(9), "held": f(10),
            "held_capped": m.group(11) == "+", "stock": f(12), "stock_note": m.group(13), "ended": f(16),
            "opened": t - datetime.timedelta(seconds=f(17)) if t else None}


def score_boot(text: str) -> dict:
    s = {"first": None, "last": None, "actions": set(), "shots": [], "throws": [], "flicks": [], "lifecycle": [],
         "controllers": False, "hands": False, "presses": {}, "input_lines": 0, "eye": None, "preset": None,
         "profile": None, "profile_note": None, "summary": {}, "trigger_mode": None, "windows": [], "misses": []}
    for line in text.splitlines():
        t = stamp(line)
        if t:
            s["first"] = s["first"] or t
            s["last"] = t
        if "[ctrl] attached L=true" in line or "R=true (" in line and "[ctrl] attached" in line:
            s["controllers"] = True
        if "[hands] trigger mode=" in line:
            s["hands"] = True
            mode = line.split("[hands] trigger mode=", 1)[1].split()
            if s["trigger_mode"] is None and mode:
                s["trigger_mode"] = mode[0]
        if "[hands] profile " in line:
            parsed = parse_profile(line)
            if parsed and not s["profile"]:
                s["profile"] = parsed
            elif "[hands] profile note: " in line:
                s["profile_note"] = line.split("[hands] profile note: ", 1)[1].strip()
        if "[hands] summary " in line:
            add_summary(s["summary"], line)
        m = re.search(r"action /actions/(\S+) pressed for the first time", line)
        if m:
            s["actions"].add(m.group(1).lower())
        m = re.search(r"\[shot\] ([LR]) curl to shot (\d+) ms; hand turned ([\d.]+)° and moved ([\d.]+) cm, "
                      r"gun turned ([\d.]+)°", line)
        if m:
            s["shots"].append({"ms": float(m.group(2)), "hand": float(m.group(3)), "cm": float(m.group(4)),
                               "gun": float(m.group(5))})
        elif "[shot]" in line and "no curl seen" in line:
            s["shots"].append({"ms": None, "hand": None, "cm": None, "gun": None})
        m = re.search(r"\[throw\] ([LR]) \w+ opened: speed ([\d.]+) m/s,? \(?fastest ([\d.]+) m/s,? (\d+) ms before"
                      r"(?:.*?handed the game ([\d.]+) m/s)?", line)
        if m:
            speed, peak = float(m.group(2)), float(m.group(3))
            handed = float(m.group(5)) if m.group(5) else speed
            s["throws"].append({"speed": speed, "peak": peak, "late_ms": float(m.group(4)), "handed": handed})
        m = re.search(r"\[flick\] ([LR]) (\w+) lock ([\d.]+) s: fastest ([\d.]+) m/s, spin ([\d.]+) rad/s, "
                      r"([\d.]+) s in; tracking lost (\d+) of (\d+) frames", line)
        if m:
            s["flicks"].append({"held": float(m.group(3)), "fastest": float(m.group(4)), "spin": float(m.group(5)),
                                "after": float(m.group(6)), "lost": int(m.group(7)), "frames": int(m.group(8))})
        if "[catch] " in line:
            window = parse_catch(line, t)
            if window:
                s["misses" if window["end"] == "miss" else "windows"].append(window)
        if "[airlock]" in line and any(k in line for k in ("left the app", "back in the app", "Resume:",
                                                           "showing again", "layer went", "quit from")):
            s["lifecycle"].append((t, line.split("[airlock] ", 1)[1].strip()))
        if "the guest thread has ended" in line:
            s["lifecycle"].append((t, "FAILED: the game's thread had ended; the headset showed its last picture"))
        elif "lifecycle_begin failed" in line:
            s["lifecycle"].append((t, "FAILED: the new layer tried to start the game again"))
        if "reattaching to the kept game" in line:
            s["lifecycle"].append((t, "reattached to the kept game"))
        m = re.search(r"\[input\] hand (\d) buttons (0x[0-9a-f]+|0) -> (0x[0-9a-f]+|0)", line)
        if m:
            s["input_lines"] += 1
            h, a, b = int(m.group(1)), int(m.group(2), 16), int(m.group(3), 16)
            for bit in range(32):
                v = 1 << bit
                if b & v and not a & v:
                    s["presses"][(h, v)] = s["presses"].get((h, v), 0) + 1
        m = re.search(r"display [\d.]+ Hz, eye (\d+x\d+)", line)
        if m and not s["eye"]:
            s["eye"] = m.group(1)
        m = re.search(r"graphics for this session: (\w+)", line) or re.search(r"airlock   : input \S+; graphics (\w+)", line)
        if m:
            s["preset"] = m.group(1)
        m = re.search(r"airlock   : input (\S+);", line)
        if m:
            s["input"] = m.group(1)
    return s


def score_console(text: str) -> dict:
    """Per game event: how many (from the observer's own running count), when (distinct moments), and whether the
    observer stopped logging it (it logs the first 64 of each). The observer runs in two script environments, so
    every line comes twice, and the game itself fires some events twice at the same moment (a shell load); a map load
    restarts the counts."""
    ev = {}
    for line in text.splitlines():
        m = re.search(r"KLPLAY limited=(\w+)", line)
        if m:
            ev.setdefault(m.group(1), {"count": 0, "times": [], "limited": False, "seg": 0, "last": None})["limited"] = True
            continue
        m = re.search(r"KLPLAY event=(\w+) count=(\d+) time=([\d.]+)", line)
        if not m:
            continue
        name, count, t = m.group(1), int(m.group(2)), float(m.group(3))
        e = ev.setdefault(name, {"count": 0, "times": [], "limited": False, "seg": 0, "last": None})
        if e["last"] is not None and count == 1 and t - e["last"] > 0.5 and e["seg"] > 1:
            e["count"] += e["seg"]
            e["seg"] = 0
        e["seg"] = max(e["seg"], count)
        e["last"] = t
        if not e["times"] or all(abs(t - x) >= 0.05 for x in e["times"][-4:]):
            e["times"].append(t)
    for e in ev.values():
        e["count"] += e["seg"]
        e["times"].sort()
    return ev


FIT_WIDTH = 0.05           # s: console_walls stops narrowing the offset here (or at twice it, past FIT_REACH)
FIT_REACH = 10             # s
CONSOLE_STAMP = re.compile(r"^(\d\d)/(\d\d) (\d\d):(\d\d):(\d\d) ")


def console_walls(text: str, year) -> dict:
    """Each KLPLAY event's moments on the boot log's clock, by event. The console stamps a line to the second and the
    event carries the game's own clock (time=). Game time keeps pace with the wall clock except while it stops (menus,
    loads, a hitch, a new map), so the offset between the two is fit near each line. A line stamped s with game time g
    puts the offset in [s - g, s + 1 - g) (a stamp is the start of its second). The fit narrows that interval with the
    lines nearest in time first (within a minute, and only those whose offset agrees to the second), stopping once it is
    FIT_WIDTH wide (twice that once the next line is more than FIT_REACH away) or at the first line it cannot share an
    offset with (a hitch between them), and places the event at the interval's middle: within 25 ms when the lines are
    many, within half the interval when they are few. Stopping early keeps far lines out: a hitch smaller than the
    interval cannot be seen in the stamps, and only distance keeps lines across it from pulling the fit. The observer
    logs the first 64 of each event."""
    if not year:
        return {}
    epoch = datetime.datetime(year, 1, 1)
    rows = []
    for line in text.splitlines():
        m = re.search(r"KLPLAY event=(\w+) count=\d+ time=([\d.]+)", line)
        w = CONSOLE_STAMP.match(line)
        if not (m and w):
            continue
        try:
            stamp = datetime.datetime(year, int(w.group(1)), int(w.group(2)), int(w.group(3)), int(w.group(4)),
                                      int(w.group(5)))
        except ValueError:
            continue
        sec, game = (stamp - epoch).total_seconds(), float(m.group(2))
        rows.append((sec, m.group(1), game, sec - game))
    rows.sort(key=lambda r: r[0])
    secs = [r[0] for r in rows]
    out = {}
    for sec, name, game, d in rows:
        lo, hi = d, d + 1
        near = range(bisect.bisect_left(secs, sec - 60), bisect.bisect_right(secs, sec + 60))
        for j in sorted(near, key=lambda j: abs(secs[j] - sec)):
            if hi - lo <= FIT_WIDTH or (hi - lo <= 2 * FIT_WIDTH and abs(secs[j] - sec) > FIT_REACH):
                break
            dj = rows[j][3]
            if abs(dj - d) >= 1:
                continue        # another stretch of game time (a load, a new map)
            if max(lo, dj) >= min(hi, dj + 1):
                break           # a hitch between this line and that one
            lo, hi = max(lo, dj), min(hi, dj + 1)
        wall = epoch + datetime.timedelta(seconds=game + (lo + hi) / 2)
        times = out.setdefault(name, [])
        if all(abs((wall - x).total_seconds()) >= 0.05 for x in times[-4:]):
            times.append(wall)
    for times in out.values():
        times.sort()
    return out


# A window opens when the pull's lock is let go: 0.08-0.16 s after the pull for fists (Build 97), later for pinches.
WINDOW_AFTER_PULL = (-0.3, 0.8)
CATCH_AFTER_PULL = 1.5      # s: the latest catch either session saw came 0.79 s after its pull
CATCH_ON_PRESS = 0.15       # s: the game's catch lands on the press; the clocks agree to a few hundredths of a second
EARLY_PRESS = 0.2           # s: an assisted press this far ahead of the stock one came before the object, not at it
SHORT_HOLD = 0.15           # s: an assisted hold shorter than KleptonCatchWindow.minAssistedHold was dropped, not held


def catch_assist(b: dict, ev: dict, walls: dict) -> dict:
    """The `[catch]` windows against the game's pulls and catches: counts by how each window ended, the assisted holds
    that look like false grabs (dropped under SHORT_HOLD, or pressed more than EARLY_PRESS ahead of the stock press),
    the near misses, and, with the console on the boot log's clock, each pull's window (the one opened nearest 0.1 s
    after it) and whether it was caught (each catch credited to the latest pull before it), the windows with no pull
    near them, and the assisted presses with no catch on them."""
    w = b["windows"]
    by = lambda *ends: [x for x in w if x["end"] in ends]
    assisted, stock = by("assisted"), by("stock")
    misses = b.get("misses", [])
    out = {"windows": len(w), "fist": sum(1 for x in w if x["source"] == "fist"), "assisted": assisted, "stock": stock,
           "expired": len(by("expired")), "replaced": len(by("replaced")), "cancelled": len(by("cancelled")),
           "sooner": [x["stock"] - x["grip"] for x in assisted if x["stock"] is not None],
           "never": sum(1 for x in assisted if x["stock_note"] == "never"),
           "unknown": sum(1 for x in assisted if x["stock_note"] == "unknown"),
           "short": sum(1 for x in assisted if x.get("held") is not None and not x.get("held_capped")
                        and x["held"] < SHORT_HOLD),
           "ahead": sum(1 for x in assisted if x["stock"] is not None and x["stock"] - x["grip"] > EARLY_PRESS),
           "misses": {why: sum(1 for x in misses if x["why"] == why) for why in ("slow", "long", "direction")},
           "pulls": None, "on_press": None, "unmatched": None, "early": None}
    pulls, catches = walls.get("grabbity_glove_pull", []), walls.get("grabbity_glove_catch", [])
    opened = [x for x in w if x["opened"]]
    if pulls and opened:
        caught = set()
        for c in catches:
            before = [i for i, p in enumerate(pulls) if 0 < (c - p).total_seconds() <= CATCH_AFTER_PULL]
            if before:
                caught.add(max(before, key=lambda i: pulls[i]))
        near_pull = lambda x, p: WINDOW_AFTER_PULL[0] <= (x["opened"] - p).total_seconds() <= WINDOW_AFTER_PULL[1]
        rows = {k: [0, 0] for k in ("assisted", "stock", "no grip", "no window")}
        for i, p in enumerate(pulls):
            near = [x for x in opened if near_pull(x, p)]
            x = min(near, key=lambda x: abs((x["opened"] - p).total_seconds() - 0.1)) if near else None
            key = "no window" if x is None else x["end"] if x["end"] in ("assisted", "stock") else "no grip"
            rows[key][0] += i in caught
            rows[key][1] += 1
        out["pulls"] = rows
        out["unmatched"] = (sum(1 for x in opened if not any(near_pull(x, p) for p in pulls)), len(opened))
        timed = [x for x in assisted if x["opened"]]
        on = [x for x in timed if any(abs((c - x["opened"] - datetime.timedelta(seconds=x["grip"])).total_seconds())
                                      <= CATCH_ON_PRESS for c in catches)]
        out["on_press"] = (len(on), len(timed))
        on_ids = {id(x) for x in on}
        out["early"] = (sum(1 for x in timed if id(x) not in on_ids or (x["stock"] is not None
                                                                       and x["stock"] - x["grip"] > EARLY_PRESS)),
                        len(timed))
    return out


def catch_lines(b: dict, ev: dict, ca: dict) -> list:
    """The Hands-quality lines for the catch assist, or none when the session neither ran it nor logged a window."""
    ran = (b.get("profile") or {}).get("catch")
    m = ca["misses"]
    missed = (f"- Near misses (short locks let go with no window): {sum(m.values())} ({m['slow']} too slow, "
              f"{m['long']} pinches held too long, {m['direction']} not toward the head or up).") if sum(m.values()) else None
    if not ca["windows"]:
        return ([f"- Catch assist on, but no `[catch]` window opened (no gravity-glove pull was let go on the hand it "
                 f"serves)."] + ([missed] if missed else [])) if ran == "on" else []
    a, s = ca["assisted"], ca["stock"]
    pulls = ev.get("grabbity_glove_pull", {}).get("count", 0)
    out = [f"- Catch assist (`[catch]`, one line per window): {ca['windows']} windows ({ca['fist']} after fist locks, "
           f"{ca['windows'] - ca['fist']} after pinch locks) for {pulls} pulls. The grip closed in {len(a) + len(s)} of "
           f"them: in {len(a)} by the looser close (median {fmt(median([x['grip'] for x in a]), ' s')} after the window "
           f"opened, curl {fmt(median([x['curl'] for x in a]))}), in {len(s)} by the stock press (median "
           f"{fmt(median([x['grip'] for x in s]), ' s')}); {ca['expired']} expired, {ca['replaced']} were replaced by "
           f"the next pull, {ca['cancelled']} were cancelled.",
           f"- Of the looser grips, {len(ca['sooner'])} came ahead of a stock press in the same hold (median "
           f"{fmt(median(ca['sooner']) * 1000 if ca['sooner'] else None, ' ms', 0)} sooner), {ca['never']} where the "
           f"stock press never came, {ca['unknown']} unknown (cancelled first). Held under {SHORT_HOLD:.2f} s: "
           f"{ca['short']}; more than {EARLY_PRESS:.1f} s ahead of the stock press: {ca['ahead']}."]
    toward = [x["toward"] for x in b["windows"] if x.get("toward") is not None]
    up = [x["up"] for x in b["windows"] if x.get("up") is not None]
    if up:
        out.append(f"- The windows' peaks: toward the head median {fmt(median(toward))}, up median {fmt(median(up))} "
                   f"(shares of the speed, -1 to 1).")
    if missed:
        out.append(missed)
    if ca["pulls"]:
        r = ca["pulls"]
        part = lambda k, what: f"{r[k][0]} of {r[k][1]} {what}"
        on, of = ca["on_press"]
        early, timed = ca["early"]
        unmatched, opened = ca["unmatched"]
        out.append(f"- Pulls caught, by their window (the console placed on the boot log's clock; each catch credited "
                   f"to the latest pull before it): {part('assisted', 'with an assisted grip')}, "
                   f"{part('stock', 'with a stock grip')}, {part('no grip', 'with no grip in the window')}, "
                   f"{part('no window', 'with no window')}. Catches within {CATCH_ON_PRESS:.2f} s of an assisted press: "
                   f"{on} of {of}.")
        out.append(f"- False-grab proxies (judge the catch assist on these beside the catch rate): {unmatched} of "
                   f"{opened} windows had no pull near them; {early} of {timed} assisted presses were early (no catch "
                   f"within {CATCH_ON_PRESS:.2f} s of the press, or more than {EARLY_PRESS:.1f} s ahead of the stock "
                   f"press).")
    return out


def score_perf(text: str) -> list:
    runs, run, prev = [], [], None
    for line in text.splitlines():
        f = line.split()
        if len(f) < 6:
            continue
        try:
            row = [float(x) for x in f[:6]]
        except ValueError:
            continue
        if prev is not None and row[0] < prev:
            runs.append(run)
            run = []
        run.append(row)
        prev = row[0]
    if run:
        runs.append(run)
    return runs


def gaps(times, limit=None):
    out = [b - a for a, b in zip(times, times[1:])]
    return [g for g in out if limit is None or g <= limit]


def pairs(starts, ends, window):
    """For each start, the first end within `window` seconds after it."""
    out, j = [], 0
    for s in starts:
        while j < len(ends) and ends[j] < s:
            j += 1
        if j < len(ends) and ends[j] - s <= window:
            out.append(ends[j] - s)
            j += 1
    return out


BITS = {0x1: "A (R ring pinch)", 0x2: "B (R middle pinch)", 0x4: "R stick click (selector)", 0x100: "X (L ring pinch)",
        0x200: "Y (L middle pinch)", 0x400: "L stick click", 0x100000: "Menu", 0x4000000: "R trigger",
        0x8000000: "R grip", 0x10000000: "L trigger", 0x20000000: "L grip"}


ALYX_HELPERS = ["alyx.opticalFire", "alyx.pointTeleport", "alyx.slidePriority", "alyx.pistolSupport", "alyx.observers"]


def profile_lines(b: dict, ev: dict) -> list:
    """The header's hands-profile line (Build 99 on), and what still runs natively when a profile turns helpers off."""
    p = b.get("profile")
    if not p:
        return ["- Hands profile: not logged (a build before 99)"]
    helpers = ", ".join(p["helpers"]) or "none"
    out = [f"- Hands profile: **{p['id']}** rev {p.get('rev', '?')} (sha {p.get('sha', '?')}), helpers: {helpers}; "
           f"weapon hand {p.get('weapon', '?')}; triggers {p.get('triggers', '?')}; from {p.get('source', '?')}"
           + (f"; gun curl {p['gunCurl']}, point teleport {p.get('teleport', '?')}" if "gunCurl" in p else "")
           + (f", catch assist {p['catch']}" if "catch" in p else "")]
    if p["unavailable"]:
        out.append(f"- Helpers the profile names that this build lacks: {', '.join(p['unavailable'])}")
    missing = [h for h in ALYX_HELPERS if h not in p["helpers"]]
    if missing and ev:
        # KL_ALYX_HANDS_ONLY stays set for KLPLAY's sake, and the kit-pinned native side keys on it, not the profile.
        out.append("- Native Alyx helpers still ran (KL_ALYX_HANDS_ONLY is set: the shim's menu injection, the Lua "
                   "observers, the kl_hla hooks). Only the Swift helpers were off: " + ", ".join(missing) + ".")
    if b.get("profile_note"):
        out.append(f"- Profile note: {b['profile_note']}")
    return out


def summary_section(b: dict, minutes) -> list:
    """The generic, any-game section: presses and holds per component and hand from the `[hands] summary` lines."""
    out = ["", "## Hands and controllers per component (any game)", ""]
    if not b["summary"]:
        out.append("- No `[hands] summary` lines (a build before 99, or nothing was pressed).")
        return out
    short_total = near_total = presses_total = 0
    for path in sorted(b["summary"]):
        for hand in ("L", "R"):
            row = b["summary"][path].get(hand)
            if not row:
                continue
            # A minute of the session, not of the summaries: a window with nothing pressed logs no line.
            per_min = minutes or row["span"] / 60
            lost = f"{row['lost'] / row['frames'] * 100:.1f}%" if row["frames"] else "–"
            out += [f"**{path}, {'left' if hand == 'L' else 'right'} hand** ({row['lines']} summaries over "
                    f"{row['span'] / 60:.1f} min; tracking lost in {lost} of {row['frames']} frames)", "",
                    "| Component | Presses | A minute | Held | Shorter than 60 ms | Within 150 ms of a tracking loss |",
                    "|---|---|---|---|---|---|"]
            for k in SUMMARY_COMPONENTS:
                pr, held, short, near = row["c"][k]
                if not pr and not held:
                    continue
                presses_total += pr; short_total += short; near_total += near
                out.append(f"| {COMPONENT_NAMES[k]} | {pr} | {fmt(pr / per_min if per_min else None, '', 1)} | "
                           f"{held:.1f} s | {short} | {near} |")
            out.append("")
    out.append(f"- False-press proxies: {short_total} of {presses_total} presses were shorter than 60 ms, "
               f"{near_total} started within 150 ms of the hand coming back from a tracking loss. A profile change "
               "ships only if these do not rise.")
    return out


def session_metrics(folder: Path, boot_name: str) -> dict:
    """The numbers a comparison sets side by side: (label, value, unit, digits) by key."""
    boot = folder / boot_name
    b = score_boot(boot.read_text(errors="replace")) if boot.exists() else score_boot("")
    console = folder / "console.log"
    console_text = console.read_text(errors="replace") if console.exists() else ""
    ev = score_console(console_text)
    perf = folder / "perf.txt"
    runs = score_perf(perf.read_text(errors="replace")) if perf.exists() else []
    minutes = (b["last"] - b["first"]).total_seconds() / 60 if b["first"] and b["last"] else None
    n = lambda k: ev.get(k, {}).get("count", 0)
    at = lambda k: ev.get(k, {}).get("times", [])
    rate = lambda k: n(k) / minutes if minutes else None
    real = [x for x in b["shots"] if x["ms"] is not None]
    assisted = sum(1 for x in b["windows"] if x["end"] == "assisted")
    ca = catch_assist(b, ev, console_walls(console_text, b["first"].year if b["first"] else None))
    throws = [t for t in b["throws"] if t["peak"] >= 1.2]
    m = {
        "minutes": ("Minutes played", minutes, "", 1),
        "shots": ("Shots a minute", rate("player_shoot_weapon"), "", 2),
        "followup": ("Follow-up shot median", median(gaps(at("player_shoot_weapon"), 3.0)), " s", 2),
        "catch": ("Gravity-glove catches", n("grabbity_glove_catch") / n("grabbity_glove_pull") * 100
                  if n("grabbity_glove_pull") else None, "%", 0),
        # Build 100: none before it, or with the assist off (a session with it on and no window logs 0).
        "catch_assisted": ("Catch-assist presses, per pull", assisted / n("grabbity_glove_pull") * 100
                           if n("grabbity_glove_pull") and (b["windows"] or (b["profile"] or {}).get("catch") == "on")
                           else None, "%", 0),
        # Build 100 review: the share of assisted presses with no catch on them or well ahead of the stock press.
        "catch_early": ("Catch-assist early presses, per assisted press", ca["early"][0] / ca["early"][1] * 100
                        if ca["early"] and ca["early"][1] else None, "%", 0),
        "eject_insert": ("Eject to insert", median(pairs(at("player_eject_clip"), at("player_pistol_clip_inserted"), 30)),
                         " s", 1),
        "insert_chamber": ("Insert to chambered", median(pairs(at("player_pistol_clip_inserted"),
                                                               at("player_pistol_chambered_round"), 15)), " s", 1),
        # The observer logs weapon_switch from Build 96; before that it is unknown, not zero.
        "switches": ("Weapon switches a minute", rate("weapon_switch") if "weapon_switch" in ev else None, "", 2),
        "teleports": ("Teleports a minute", rate("player_teleport_finish"), "", 2),
        "curl_ms": ("Curl to shot median", median([x["ms"] for x in real]), " ms", 0),
        "gun_turn": ("Gun turned median", median([x["gun"] for x in real]), "°", 1),
        "throw_given": ("Throws: share of peak handed to the game", median([t["handed"] / t["peak"] for t in throws]) * 100
                        if throws else None, "%", 0),
        "flick": ("Fastest flick median", median([f["fastest"] for f in b["flicks"]]), " m/s", 2),
    }
    fps = [r[1] for r in runs[-1] if r[1] > 5] if runs else []
    m["fps"] = ("Game fps median", median(fps), "", 1)
    for path in sorted(b["summary"]):
        for hand in ("L", "R"):
            row = b["summary"][path].get(hand)
            per_min = minutes or (row["span"] / 60 if row and row["span"] else None)
            if not row or not per_min:
                continue
            for k in SUMMARY_COMPONENTS:
                pr, _, short, near = row["c"][k]
                m[f"{path}.{hand}.{k}"] = (f"{COMPONENT_NAMES[k]} presses a minute ({path}, {hand})", pr / per_min, "", 1)
            m[f"{path}.{hand}.short"] = (f"Presses shorter than 60 ms ({path}, {hand})",
                                         sum(c[2] for c in row["c"].values()), "", 0)
            m[f"{path}.{hand}.near"] = (f"Presses near a tracking loss ({path}, {hand})",
                                        sum(c[3] for c in row["c"].values()), "", 0)
    return {"profile": b["profile"], "setup": setup(b), "metrics": m}


def setup(b: dict) -> dict:
    """What a session's hands actually ran, past the profile's hash: the helpers this build had (a build without the
    launcher logs the same sha with none of them), the player's Fire and point-teleport switches (Build 99's
    `gunCurl=`/`teleport=` on the profile line) and the trigger mode. None where the session did not log it."""
    p = b.get("profile")
    if not p:
        return {}
    return {"profile": f"{p['id']} (sha {p.get('sha')})", "helpers": ",".join(p["helpers"]) or "none",
            "helpers unavailable": ",".join(p["unavailable"]) or "none", "gun curl": p.get("gunCurl"),
            "point teleport": p.get("teleport"), "catch assist": p.get("catch"), "trigger mode": b.get("trigger_mode")}


def setup_differences(this: dict, base: dict) -> list:
    """`key: here vs there` for each part both sessions logged and that differs. A session from before Build 99 has
    no setup, and is compared."""
    if not this or not base:
        return []
    return [f"{k}: {this[k]} vs {base[k]}" for k in this
            if this[k] is not None and base.get(k) is not None and this[k] != base[k]]


def comparison_section(name: str, this: dict, base: dict, base_name: str) -> list:
    tp, bp = this["profile"], base["profile"]
    out = ["", f"## Compared with {base_name}", ""]
    differ = setup_differences(this["setup"], base["setup"])
    if differ:
        out.append(f"- **Different hands set-ups** (here vs there): {'; '.join(differ)}. Compared because "
                   "--allow-profile-mismatch was given.")
    elif not tp or not bp:
        out.append(f"- {'This session' if not tp else base_name} logged no hands profile (a build before 99); "
                   "the profiles could not be checked.")
    else:
        known = [f"{k} {v}" for k, v in this["setup"].items() if k != "profile" and v is not None]
        out.append(f"- Same hands set-up: {tp['id']} (sha {tp.get('sha')}); {', '.join(known)}.")
    out += ["", f"| | {name} | {base_name} | Difference |", "|---|---|---|---|"]
    keys = list(this["metrics"]) + [k for k in base["metrics"] if k not in this["metrics"]]
    for k in keys:
        label, v, unit, digits = this["metrics"].get(k) or base["metrics"][k]
        w = base["metrics"].get(k, (None, None))[1]
        v = this["metrics"].get(k, (None, None))[1]
        if v is None and w is None:
            continue
        diff = fmt(v - w, unit, digits) if v is not None and w is not None else "–"
        if diff != "–" and not diff.startswith("-"):
            diff = "+" + diff
        out.append(f"| {label} | {fmt(v, unit, digits)} | {fmt(w, unit, digits)} | {diff} |")
    return out


def report(folder: Path, boot_name: str, baseline=None) -> str:
    boot = folder / boot_name
    b = score_boot(boot.read_text(errors="replace")) if boot.exists() else score_boot("")
    console = folder / "console.log"
    console_text = console.read_text(errors="replace") if console.exists() else ""
    ev = score_console(console_text)
    ca = catch_assist(b, ev, console_walls(console_text, b["first"].year if b["first"] else None))
    perf = folder / "perf.txt"
    runs = score_perf(perf.read_text(errors="replace")) if perf.exists() else []
    n = lambda k: ev.get(k, {}).get("count", 0)
    at = lambda k: ev.get(k, {}).get("times", [])
    def c(k):
        e = ev.get(k)
        return "0" if not e else f"≥{e['count']}" if e["limited"] else str(e["count"])
    mode = b.get("input") or ("controllers" if b["controllers"] else "hands" if b["hands"] else "unknown")
    minutes = (b["last"] - b["first"]).total_seconds() / 60 if b["first"] and b["last"] else None
    out = [f"# Session scorecard: {folder.name}", "",
           f"- Run: `{boot_name}`, {b['first']:%Y-%m-%d %H:%M} for {minutes:.0f} min" if minutes is not None
           else f"- Run: `{boot_name}` (no timestamps)",
           f"- Input: **{mode}**; eye size {b['eye'] or '–'}; graphics {b['preset'] or 'not logged'}",
           *profile_lines(b, ev),
           "", "## Gameplay (game events; controller baseline in brackets)", "",
           "| | Count | Measure |", "|---|---|---|"]
    shots = at("player_shoot_weapon")
    follow = gaps(shots, 3.0)
    out.append(f"| Shots | {c('player_shoot_weapon')} | follow-up median {fmt(median(follow), ' s')}, fastest "
               f"{fmt(min(follow) if follow else None, ' s')} [{BASELINE['followup_median']} s, "
               f"{BASELINE['followup_fastest']} s] |")
    pulls, catches = n("grabbity_glove_pull"), n("grabbity_glove_catch")
    assist = f"; catch assist: {ca['windows']} windows, the looser grip in {len(ca['assisted'])}" if ca["windows"] else ""
    out.append(f"| Gravity-glove pulls / catches | {c('grabbity_glove_pull')} / {c('grabbity_glove_catch')} | caught "
               f"{fmt(catches / pulls * 100 if pulls else None, '%', 0)} [{BASELINE['catch'] * 100:.0f}%]{assist} |")
    ei = pairs(at("player_eject_clip"), at("player_pistol_clip_inserted"), 30)
    ic = pairs(at("player_pistol_clip_inserted"), at("player_pistol_chambered_round"), 15)
    out.append(f"| Pistol reloads | {len(ei)} | eject→insert {fmt(median(ei), ' s', 1)} "
               f"[{BASELINE['eject_insert']} s], insert→chambered {fmt(median(ic), ' s', 1)} "
               f"[{BASELINE['insert_chamber']} s] |")
    out.append(f"| Shotgun shells loaded / ready to fire | {c('player_shotgun_shell_loaded')} / "
               f"{c('player_shotgun_is_ready')} | |")
    out.append(f"| SMG capsules (magazine / chamber) | {c('player_rapidfire_inserted_capsule_in_magazine')} / "
               f"{c('player_rapidfire_inserted_capsule_in_chamber')} | |")
    out.append(f"| Weapon switches | {c('weapon_switch')} | {'' if 'weapon_switch' in ev else 'logged from Build 96'} |")
    tele = n("player_teleport_finish")
    out.append(f"| Teleports | {c('player_teleport_finish')} | "
               f"{fmt(tele / minutes if minutes else None, ' a minute', 1)} [{BASELINE['teleport_per_min']} a minute] |")
    out.append(f"| Quick turns | {c('player_quick_turned')} | |")
    out.append(f"| Pickups / releases | {c('item_pickup')} / {c('item_released')} | |")
    out.append(f"| Backpack: ammo taken / stored | {c('player_retrieved_backpack_clip')} / "
               f"{c('player_drop_ammo_in_backpack')} | |")
    out.append(f"| Two-handed pistol grips | {c('two_hand_pistol_grab_start')} | |")

    out += ["", "## Hands quality", ""]
    real = [s for s in b["shots"] if s["ms"] is not None]
    if b["shots"]:
        held = sum(1 for s in real if s["gun"] <= 2.0)
        out.append(f"- Hands fire presses: {len(b['shots'])}; the game counted {c('player_shoot_weapon')} shots. Presses the game "
                   f"didn't count hit an empty or holstered gun, or weren't meant: worth a look when the gap is large.")
        out.append(f"- Shots logged: {len(b['shots'])} ({len(b['shots']) - len(real)} with no curl seen). "
                   f"Curl to shot median {fmt(median([s['ms'] for s in real]), ' ms', 0)} [target ≤ 120 ms]; "
                   f"hand turned median {fmt(median([s['hand'] for s in real]), '°', 1)}, gun turned median "
                   f"{fmt(median([s['gun'] for s in real]), '°', 1)}; {held}/{len(real)} shots within 2° [target all].")
    else:
        out.append("- No `[shot]` lines (controllers, no hands shots, or a build before 95).")
    # Real throws only: a swing that peaked at 1.2 m/s or more (the release assist's own threshold); the rest of the
    # [throw] lines are set-downs and drops.
    throws = [t for t in b["throws"] if t["peak"] >= 1.2]
    if throws:
        raw = [t["speed"] / t["peak"] for t in throws]
        given = [t["handed"] / t["peak"] for t in throws]
        out.append(f"- Throws: {len(throws)} (of {len(b['throws'])} releases). Hand speed at release "
                   f"{fmt(median(raw) * 100, '%', 0)} of peak, {fmt(median([t['late_ms'] for t in throws]), ' ms', 0)} "
                   f"after it; the game got {fmt(median(given) * 100, '%', 0)} of peak [target ≥ 80%; controllers "
                   f"before the assist: 28%].")
    if b["flicks"]:
        f = b["flicks"]
        weak = sum(1 for x in f if x["fastest"] < 1.0)
        lost = sum(1 for x in f if x["lost"] > 0)
        out.append(f"- Gravity-glove locks (trigger or index pinch held, no grip): {len(f)}. Fastest flick median "
                   f"{fmt(median([x['fastest'] for x in f]), ' m/s')}, spin {fmt(median([x['spin'] for x in f]), ' rad/s', 1)}, "
                   f"{fmt(median([x['after'] for x in f]), ' s')} into the lock; {weak} never reached 1 m/s; "
                   f"tracking dropped during {lost}. Pulls the game counted: {c('grabbity_glove_pull')}.")
    out += catch_lines(b, ev, ca)
    used = b["actions"]
    out += ["", "## Game actions whose input was pressed (first press of each)", "",
            "Several actions share a button (B is Reload, ReleaseSlide and AltFire; A is EjectClip, OpenChamber, laser, "
            "health and grenades), so one press lights every row on it: this shows a row's input was reached, not "
            "that the game used it. The game events above say what happened.", "",
            "| Row in GAMEPLAY_GAPS.md | Pressed |", "|---|---|"]
    for row, actions in ROWS:
        hit = [a for a in actions if a in used]
        out.append(f"| {row} | {'yes (' + ', '.join(a.split('/')[-1] for a in hit) + ')' if hit else '–'} |")
    if b["presses"]:
        capped = " (the log keeps the first 400 transitions)" if b["input_lines"] >= 400 else ""
        out += ["", f"Button presses{capped}: " + ", ".join(
            f"{BITS[v]} {k}" for (h, v), k in
            sorted(b["presses"].items(), key=lambda x: -x[1]) if v in BITS)]

    out += ["", "## Leaving and Resume", ""]
    if b["lifecycle"]:
        for t, what in b["lifecycle"]:
            out.append(f"- {t:%H:%M:%S} {what}" if t else f"- {what}")
        if any(w.startswith("FAILED") for _, w in b["lifecycle"]):
            out.append("- **Resume failed in this run.**")
    else:
        out.append("- The app was not left mid-game.")

    out += summary_section(b, minutes)

    out += ["", "## Performance (perf.txt, this run)", ""]
    if runs:
        run = runs[-1]
        fps = [r[1] for r in run if r[1] > 5]
        throttled = next((r[0] for r in run if r[2] < 60), None)
        out.append(f"- {len(run)} minutes sampled. Game fps median {fmt(median(fps), '', 1)}, lowest "
                   f"{fmt(min(fps) if fps else None, '', 1)} [target 45]. Display "
                   f"{'stayed at 90 Hz' if throttled is None else f'dropped below 60 Hz at {throttled / 60:.0f} min'}; "
                   f"thermal state up to {max(r[3] for r in run):.0f} (2 = serious). Memory left at least "
                   f"{min(r[4] for r in run):.0f} MB.")
    else:
        out.append("- No perf.txt.")
    if baseline is not None:
        base_folder, base_boot, allow = baseline
        out += comparison_section(folder.name, session_metrics(folder, boot_name),
                                  session_metrics(base_folder, base_boot), base_folder.name)
    return "\n".join(out) + "\n"


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("folder", nargs="?", type=Path)
    p.add_argument("--pull", action="store_true", help="copy the logs from the headset first")
    p.add_argument("--device", help="headset UDID (default: $AIRLOCK_DEVICE or the connected Vision Pro)")
    p.add_argument("--bundle-id", default=os.environ.get("GLOVEBOX_BUNDLE_ID"),
                   help="installed app bundle identifier for --pull (default: $GLOVEBOX_BUNDLE_ID)")
    p.add_argument("--boot", default="klepton-boot.log", help="which boot log in the folder to score")
    p.add_argument("--baseline", type=Path, help="another session's folder to compare with, side by side")
    p.add_argument("--baseline-boot", default="klepton-boot.log", help="which boot log in the baseline folder")
    p.add_argument("--allow-profile-mismatch", action="store_true",
                   help="compare even when the two sessions' hands set-ups differ (profile, helpers, Fire or "
                        "point-teleport switch, trigger mode): an A/B of them")
    a = p.parse_args()
    folder = a.folder
    if a.pull:
        if not a.bundle_id:
            p.error("--pull needs --bundle-id or GLOVEBOX_BUNDLE_ID for the installed app")
        folder = folder or Path(__file__).resolve().parents[1] / "sessions" / datetime.datetime.now().strftime("%Y%m%d-%H%M")
        pull(folder, a.device or default_device(), a.bundle_id)
    if not folder or not folder.is_dir():
        p.error("give a folder of pulled logs, or --pull")
    baseline = None
    if a.baseline:
        if not a.baseline.is_dir():
            p.error(f"--baseline {a.baseline}: not a folder")
        this = session_metrics(folder, a.boot)["setup"]
        base = session_metrics(a.baseline, a.baseline_boot)["setup"]
        differ = setup_differences(this, base)
        if differ and not a.allow_profile_mismatch:
            print(f"session_scorecard: refusing to compare: {folder.name} and {a.baseline.name} played different "
                  f"hands set-ups ({'; '.join(differ)}). A change of profile, helpers or switches is a change of what "
                  "is measured; pass --allow-profile-mismatch for an A/B of them.", file=sys.stderr)
            sys.exit(2)
        baseline = (a.baseline, a.baseline_boot, a.allow_profile_mismatch)
    text = report(folder, a.boot, baseline)
    (folder / ("scorecard.md" if a.boot == "klepton-boot.log" else f"scorecard-{Path(a.boot).stem}.md")).write_text(text)
    print(text)


if __name__ == "__main__":
    main()
