# Goal: no gameplay gaps

**Everything a PS VR2 Sense controller can do in Half-Life: Alyx, bare hands can do too.** A row is finished
when it has been used in real hands play and the log shows it (`KLPLAY` game events, the shim's first-press lines,
`[shot]`/`[throw]`), not when a host test passes. This is the "what" beside [HANDS_GOAL.md](HANDS_GOAL.md)'s "how
well".

Set 2026-10-19. Owner: the Airlock repo; progress is tracked in this file.

## Where the list comes from

- **The game's own action list** (`hlvr/cfg/actions.json`, 46 actions) and its Oculus Touch bindings
  (`bindings_touch.json`, which the shim loads because it presents the controllers as Touch). Every gameplay action
  appears below once. Dev, menu-scrolling, pose and haptic actions are omitted.
- **The controller session log** (Build 92, 2026-10-17, `[input]` button transitions; the log keeps only the first
  400, about the first third of the session). Press counts below come from it.
- **The hand gesture mapper** (`KleptonHandGestures.swift`) and the hands-only binding test
  (`runtime/openvr/tests/test_hand_bindings.cpp`, run against the real action files).

Status words: **works** (used in hands play and seen in a log), **built** (a hands path exists and host tests pass,
not yet confirmed in play), **hard** (a path exists but players can't do it reliably), **missing** (no hands path).

## The list

| What the player does | Game action (Touch input) | Controller presses | Hands today | Status |
|---|---|---|---|---|
| Fire | Fire (R trigger) | 44 | Index-finger curl in the gun posture (Pew); aim hold and early fire in Build 95 | **works** (Build 97: 22 ms curl to shot) |
| **Open the weapon selector** (weapons, multitool) | ShowInventory (R stick click) | **8** | Right thumb–little pinch, hold, move, let go (Build 96) | **works** (Build 97: 15 switches) |
| Reload / release slide | Reload, ReleaseSlide (B) | 2 | Gun-hand thumb–middle pinch | works (Build 85) |
| Eject magazine / open chamber | EjectClip, OpenChamber (A) | 0 in window | Gun-hand thumb–ring pinch | works (Build 85) |
| Shotgun grenade launcher | AltFire (B) | – | Thumb–middle pinch, as Reload | built, unverified |
| SMG burst mode | ToggleBurstFire (B double-click) | – | Two thumb–middle pinches whose presses land within 0.3 s (the shim's double-click window); tight with the 60 ms pinch dwell | unverified |
| Laser sight | ToggleLaserSight (A / X) | – | Thumb–ring pinch | built, unverified |
| Grab, use, gravity-glove lock | Use, GGLock, HandCurl (trigger, grip) | 38 L triggers, 31 L + 20 R grips | Pinch / three-finger grab | works |
| Gravity-glove pull and catch | Use + flick | (74% caught) | Pinch to lock + flick; Build 97 logs every lock's flick (`[flick]`) on both paths | built; measuring (HANDS_GOAL workstream 2) |
| Throw | grip release | 30 throws | Release assist (Build 93) | works; speed to measure |
| Health syringe | HealthPen (X / A) | – | Thumb–ring pinch on the hand holding it | built, unverified |
| Grenades | ArmGrenade, ArmXenGrenade, SqueezeXenGrenade (A / X) | – | Thumb–ring pinch on the hand holding it | built, unverified |
| Teleport | Teleport, TeleportTurn (L stick) | 36 L-stick moves | Off-hand point-to-teleport, in the game's Blink or Shift movement | **broken by Airlock** in Builds 92–97 (forced continuous movement); fixed in Build 98 |
| Snap and smooth turn | TurnLeft, TurnRight, ContinuousTurn (R stick) | 12 | Gun-hand fist, thumb on the curled index (virtual stick) | built, unverified in play |
| Step back, dash, jump | MoveBack, ShiftDashJump (R stick down) | 5 | Virtual stick back | built, unverified |
| Mantle / climb | WalkMantle (R stick up) | 4 | Virtual stick forward | built, unverified |
| Walk, adjust height | Walk, AdjustHeight (L stick click) | 2 | Left thumb to open palm | **hard** (same palm problem as the old selector) |
| Game menu | ToggleMenu (Y) | – | Left thumb–little pinch | opens; **the pause menu can hang the game** (native bug since Codex's Build 76, see below) |
| Pistol reload, end to end | EjectClip + backpack + insert + ReleaseSlide | 1 cycle, 4.2 s | Chambering observed (Build 85) | built; HANDS_GOAL workstream 3 |
| Shotgun reload (shells) | OpenChamber (A), shells by hand, close (B or a flick) | 8 shells | The pistol's gestures should cover it: gun-hand thumb–ring opens, the off hand loads, thumb–middle closes. Nothing gates them to the pistol | unverified |
| SMG reload (capsules) | EjectClip (A), capsules by hand, ReleaseSlide (B) | yes | As the pistol | unverified |
| Backpack and wrist pockets | grip over the shoulder / at the wrist | many | Grab | unverified |
| Two-handed pistol | off-hand grip on the gun | yes | Grab | **works** (Build 97: 3 grips) |

## What's left, in order

1. **Teleport** (Build 98): confirm hand teleport is back with the game in Blink movement.
2. **Pause menu freeze:** native investigation (below). It is the one thing that loses a session.
3. **Gravity-glove catch:** 45% against 74% on controllers, with the flicks reaching the game; make catching
   forgiving (HANDS_GOAL workstream 2).
4. **Walk / adjust height:** the same fix as the selector, on the off hand. The left little pinch is taken (Menu), so
   this needs a free gesture or a two-step one; design first.
5. **Shotgun and SMG:** a hands session that reaches them. The pistol's gestures map to the same game actions and
   nothing in the mapper restricts them to the pistol, so this may already work; if loading or closing fails in
   play, design the missing step then (`docs/HANDS_SHOTGUN_SMG.md`).
6. **Unverified rows:** turning, mantling, grenades, health, laser, burst, backpack: one session aimed at each.
7. **Measure every build:** `tools/session_scorecard.py` lists which of these rows a session used (from the shim's
   first-press lines) next to the game's events.

## Known: the pause menu can freeze the game

Opening the game's pause menu sometimes freezes the game for good (Build 97, 2026-10-21, after "paused the game" at
18:47:14; Codex's Build 76 run on 2026-10-13 ended the same way; Build 80 paused and resumed 12 times fine). The stall
dump shows the game's main thread inside the menu (Panorama) loading a resource and waiting on the render system's
lock (renderer + 0x318), a render worker waiting on the same lock, and nothing holding it. The lock word reads
0xc00fffff, which looks like a reader count gone below zero. It is not Airlock's input, Resume or GPU gate (no thread
is in them). Fixing it is native work: identify the lock's implementation in the game's tier0 and what unbalances it,
then change the runtime and rebuild the kit. Until then, pausing by leaving the app with the Digital Crown avoids the
menu; Resume should bring the game back (fixed in Build 96, not yet confirmed in play).

## Rules

- A gesture needs to be doable **from where the hand already is** in play (the gun grip, a held object), not
  only from an open hand on a test bench. The old selector failed exactly this way.
- New gestures go where nothing is mapped yet (the right little pinch was free); never move a gesture that works.
- Every row gets a host test (`klepton/tests/hand_gestures.swift`, `runtime/openvr/tests/test_hand_bindings.cpp`) and
  then a log line in play.
