# Goal: bare hands as good as controllers

**Hands-only Half-Life: Alyx on Vision Pro should play as well as PS VR2 Sense controllers do.** Not "works": matches
them on the things a player does most. The controllers are the reference: every number below comes from real
controller sessions on this headset, and every hands build is measured against them.

Set 2026-10-18. Owner: the Airlock repo; progress is tracked in this file. Its companion,
[GAMEPLAY_GAPS.md](GAMEPLAY_GAPS.md), lists every game action a controller has and whether hands can do it yet.

## How we learn from controller logs

A controller session records, with no special setup, what a player actually does and when: every grab and release
with the hand's speed history (`[throw]`), every action's first use, and the game's own events (`KLPLAY` in the
game's console: shots, gravity-glove pulls and catches, reloads, teleports). That is ground truth for the timing and
motion of each action. Hands have to reach the same outcomes from cameras alone.

1. Play a session with controllers now and then (new areas, new weapons): it refreshes the baseline.
2. Play hands sessions on each new build.
3. Score the session: `python3 tools/session_scorecard.py --pull --bundle-id YOUR_BUNDLE_ID` copies the logs off the headset into
   `sessions/<time>/` (not committed) and prints the scorecard beside the controller baseline. A folder already pulled:
   `python3 tools/session_scorecard.py sessions/<folder>`.
4. Turn the biggest gap into the next fix; prove it on host tests and replays before the headset; ship; measure again.

Note when reading the console by hand: the playtest observer runs in two script environments, so every `KLPLAY`
line appears twice, and it stops logging an event after 64. The scorecard counts with the observer's own `count=`
field and marks capped counts "≥".

## Targets

| Action | Controller baseline (Build 92, 2026-10-17, 17 min) | Hands target | Hands now (Build 97, 2026-10-21, 7 min) |
|---|---|---|---|
| Gravity-glove catch | 74% of pulls caught (25 / 34) | ≥ 70% | **45% (14 / 31)**. A catch needs a fresh press as the object arrives; hands close about 110 ms later than controllers (catch median 0.67 s after the pull against 0.56 s) and every late close missed. Build 100 adds a catch assist (estimate 52–61%). Note: 25 of the 31 pulls were fist locks, which the `[flick]` probe does not count |
| Throw speed | released at 28% of peak, 100 ms after it (41 swings peaking ≥ 1.2 m/s, as the scorecard counts) | game gets ≥ 80% of peak | 100% with the assist on the releases logged, but about 26 of the 36 `[throw]` lines were gravity-glove pull releases, not throws; real throws need re-measuring |
| Follow-up shot | median 0.96 s, fastest 0.49 s between shots | fire again ≤ 0.5 s after the last | median 1.20 s, fastest 0.49 s (6 game shots) |
| Shot delay | a button: immediate | finger-curl start to shot ≤ 120 ms | **22 ms median** (19 pulls) |
| Aim during the pull | a button doesn't move the gun | ≤ 2° aim change, curl start to shot | gun turned 0.6° median; 15 of 19 within 2° |
| False shots | 0 | ≤ 1 per 10 minutes | none seen: the 13 pulls the game didn't count came in deliberate bursts (an empty gun) |
| Pistol reload | eject → insert 4.2 s, insert → chambered 1.3 s (1 cycle) | ≤ 1.5× controller | insert → chambered 2.1 s (1.6×) |
| Weapon selector | 8 opens in the first third of the session | used in play, no misopens | **works**: 15 weapon switches |
| Shotgun / SMG | 8 shells loaded, both weapons usable | complete reload cycles | not supported yet |
| Off-hand load | 73% of grabs/releases with the left hand | off-hand gestures as reliable as the gun hand | |
| Teleport | 128 in 17 min (one per ~8 s) | comfortable at that rate, no misfires | off: Airlock forced continuous movement over the saved Blink choice (fixed in Build 98) |
| Frame rate | 33 fps at Glovebox's settings; 45 Hz display after ~11 min (heat) | 45 fps held, 90 Hz display after 15 min | Balanced: 44.8 fps median, 90 Hz for all 6 min, heat "fair" |

Why the display drops to 45 Hz: in the Build 92 controller session visionOS itself switched the app from 90 to 45 Hz
("DISPLAY RATE CHANGED 90 -> 45 Hz", 18:12) about three minutes after the heat state reached "fair", with no missed
deadlines just before and the game's GPU work at 27 ms a frame. It is the system's response to sustained GPU load, so
the lever is the game's GPU cost (the presets), not the compositor.

## Workstreams, in order

1. **Trigger pull** (Build 95, awaiting a hands session): hold the gun's aim from the moment the index finger starts to
   curl until the shot is out (`KleptonAimPull` + `KleptonHandPoseFilter`); fire earlier on a fast, deliberate curl
   (`KleptonPewPew` fast pull; one-frame tracking pops excluded); one `[shot]` line per hands shot in
   `klepton-boot.log` with curl-to-shot time, how far the hand turned, and how far the gun turned.
2. **Gravity-glove pull and catch:** first measure (Build 97 logs each lock's peak speed, spin, timing and tracking
   loss as `[flick]`, controllers and hands alike); then fix what the numbers show: a weak flick (boost), a late one
   (hold the peak so the game's slower frame catches it), or one lost to tracking. Then a forgiving catch when an
   object arrives at an open hand. The Build 97 logs showed the flicks reach the game and the catch is the gap: the game
   catches on a fresh press, and the hands' fresh close came about 110 ms later than the controllers'. **Build 100's
   catch assist** (`assists.catch` in `packages/alyx/hands.json`, off hand only): for 0.8 s after a glove lock is let
   go (a fist held at most 0.7 s, or an index pinch held at most 1 s, with the hand at 1.4 m/s or faster in the lock's
   last 0.4 s and moving toward the head or up), the grip also presses on a looser close (0.55 after 15 ms instead of
   0.75 after 60 ms), once, after the hand has opened again and only while the close is still moving (3 curl/s) or
   already at 0.75, so a hand hovering part-closed while the object flies does not press early; it then holds at least
   0.15 s and releases like any grip, and letting go of it never opens another window or hands the game a throw.
   Each window logs one `[catch]` line (with the hold's length and the peak's direction), each short lock let go
   without one a near miss, and the scorecard sets them beside the game's catch rate with the false-grab proxies
   (windows with no pull near them, early presses, holds dropped at once); judge the build on those too. For an A/B
   session, `airlock.catchAssist` false plays without it. The logs suggested about 52–61% from this alone, short of
   the 70% target; that assumes the detector opens a window for the real pulls, which only a session can show (the
   Build 97 pinch pulls mostly peaked early in long pinches, which the stricter pinch rule no longer takes).
3. **Pistol reload end-to-end:** the observed wrist pair (Build 90) in the reload/slide intent, with game-confirmed
   slide ownership.
4. **Shotgun and SMG:** gesture design (docs/HANDS_SHOTGUN_SMG.md, planned), then bindings and tests.
5. **Measure every build:** the session scorecard, compared with the controller baseline.

## Rules

- Never trade a false shot for a faster one: a shot the player didn't intend is worse than a late one.
- Every change needs a host test or replay first, and on-headset numbers after.
- Keep Codex's existing hand tests green (klepton/runtime/openvr/tests, klepton/tests).
