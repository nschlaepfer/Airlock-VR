# Fallout 4 VR hands: proposals beyond M0's schema 1

`hands.json` in this folder holds only what M0's schema 1 supports (`tools/gen_hands_profiles.py`, which rejects any
other key, and `KleptonHandsProfile`). This file lists every other key in the draft in `docs/FALLOUT4VR.md` §6.5, with
what the code needs before it can become a real key and which step delivers it. "Step N" means the steps in
`docs/FALLOUT4VR.md` §4.1. M3 and M8 are ANY_GAME milestones. Where no document names the step that delivers a key,
the row says so, and "proposed for" marks an inference.

**Landing a key.** Nothing here is in the schema yet. A key lands in one change that touches all of these:
- the generator's `SCHEMA` (`tools/gen_hands_profiles.py:41`) and the Swift it emits;
- the Swift type (`KleptonHandsProfile` in `KleptonHandGestures.swift`), its `validate()` and `decode`;
- `KleptonHandsProfile.schemaKeys()` (`KleptonHandGestures.swift:1068-1077`), which builds the key list that developer
  overrides are checked against. It must set the new key to a non-nil value, or an override that uses the key is
  refused as an unknown key;
- for a door knob, a `setDoorKnobs` entry (`launcher/App/AlyxLauncher/Controllers.swift:145-163`);
- a host test in `klepton/tests/hand_profile.swift`, and `rev` bumped in this package's `hands.json` once it uses the
  key.

**Versioning.** New keys keep `schema: 1`. ANY_GAME §4.4's schema 1 already names `routes`, `scorecard` and
`assists.derivedTouches`, and M0 implements a subset of it, so adding keys completes schema 1 rather than starting a
schema 2. Each new key is optional, and leaving it out means today's behaviour. Swift's encoder leaves out a nil, so
every existing profile's hash stays the same (alyx's `7823a377ab5f` included). Bumping `SCHEMA_VERSION` changes the
`schema` field of every profile and with it every hash, and the scorecard refuses to compare sessions whose hashes
differ. So the bump is kept for a change to what an existing key means.

## What hands.json takes from the draft

| Draft | In hands.json |
|---|---|
| `base: "_default-shooter"`, `match.steamApp: [611660]` | As written |
| `hands.right.trigger: ["gunCurl", "pinch"]`, `hands.left.trigger: [..., "pinch"]` | `triggers.weapon: ["pinch", "gunCurl"]`, `triggers.offhand: ["pinch"]`, the base's order (only `contains` reads them; order changes only the hash and the log line) |
| `pinch.ring: "A"` / `"X"`, `left.pinch.little: "menu"`, `grip.source: "fist"`, `stick.mode: "thumbOnIndex"` | Already the base's `gestures` (ringPinch primary, left littlePinch menu, fingersCurl grip, thumbOnIndex stick) |
| `thresholds` pinch 25/50 mm, dwell 60 ms, deadzone 0.2 | As written |
| `thresholds.stickRangeM: 0.025` | `stickRangeMm: 25` (schema 1 tunes in millimetres) |
| `assists.throw` 0.2 s / 0.1 s / 1.2, `aimHold: true` | As written; `minGain` 1.25 from the base |
| `doors.openvr` `controllerType: "oculus_touch"`, `bindingFile: null`, `skeleton: "off"`, `reportGameHz: null` | As written. `oculus_touch` is the shim's default, so `KLVR_CONTROLLER_TYPE` changes nothing today; `skeleton` is data only until M8 |
| `doors.openxr.hands: "off"`, `helpers: []` | As written |
| `weaponHand: "launcher"` | `"right"` (see below) |

## Interim choices (until the proposals below land)

- **Weapon hand right.** A legacy-input game never calls `SetDominantHand`, so `"game"` would also mean right
  (`klvr_input.cpp:1129-1132`, §6.3). `"right"` says so in the file. A player in the game's left-handed mode gets the
  wrong hand until `weaponHand: "launcher"` exists.
- **Middle pinches press B/Y** (the base's table). VATS is right B, so until the cross-hand button route lands it is the
  right thumb–middle pinch, which the draft gives to the reload pulse. Reload (tap R GRAB) is then a short right fist;
  the left middle pinch presses Y (pause menu, unverified, §6.2).
- **Right little pinch is the selector** (stick click on the weapon hand, held through `inventoryGraceMs`): it opens
  favourites but cannot choose by angle, and sheathe has no gesture.
- **Left trigger is the left index pinch**, so the Pip-Boy (LT) works only with that pinch, not the wrist tap.

What is host-tested of these: `klepton/tests/hand_profile.swift` checks that the gun curl is on the right hand only
(by role, as `KleptonControllers` resolves the weapon hand) and that each pinch of the table publishes its control's
raw bits (index, middle, ring, little: right RT, B, A, stick click; left LT, Y, X, Menu). `klepton/runtime/openvr/tests/test_shim.cpp`
(`test_legacy_touch_layout`) checks what legacy `GetControllerState` reports for each of those controls: B and Y as
ApplicationMenu, the stick click as Axis0, the trigger as Axis1, the grip as Grip and Axis2. The pinned step between
them, raw bits to `KLVR_BTN_*` (`klvr_platform_klepton.c:718-736`), has no host test here, and nothing has run in the
game: step 5's log is the first check of what each button does.

## Proposed keys

| Draft key and value | What the code needs | Delivered by |
|---|---|---|
| `match.exe: "Fallout4VR.exe"` | `Match` gains an optional `exe`: selection by executable for games without a Steam app id, or as a cross-check of the app id. No caller exists until Windows titles launch | Step 12, whose GameProfile for 611660 is the only documented caller. A launcher-wide match by executable is proposed for M8 (inference: ANY_GAME's M8 work list does not name it) |
| `doors.openvr.legacyInput: true` | The shim knob exists: `KLVR_LEGACY_INPUT=1` keeps legacy `GetControllerState` output after a game has set an action manifest (`klvr_input.cpp:1091-1099`, read once by `env_on("KLVR_LEGACY_INPUT", false)` at :1098). The key needs only an optional `OpenVRDoor` field (`KleptonHandGestures.swift:926`), a `setDoorKnobs` entry (`Controllers.swift:145-163`) and the generator, all unpinned Swift and Python; no klvr change. It does nothing for Fallout 4 VR, which never sets a manifest (§6.1), so the shim already serves it legacy state. Alyx must leave it unset: Alyx sets a manifest and still polls legacy state, and its A/X turned the player before the shim stopped reporting them (the comment at `klvr_input.cpp:1086-1091`) | Any build can land it; no step 10 or K1 dependency. No FALLOUT4VR.md step needs it. Step 5 confirms the game never sets a manifest |
| `doors.openvr.hmdIdentity: "oculus_rift"` | `KLVR_HMD_IDENTITY` in `klvr_system.cpp:203-216` (Oculus manufacturer, model, ControllerType `rift` or `oculus_touch`, Oculus-format serial); Alyx keeps today's values. Then a door field and `setDoorKnobs` entry | Step 10 item 2 (pinned klvr, ships with K1); which property the game keys on is step 5's function test (§7 risk 8) |
| `doors.openvr.haptics: "sense-only"` | Nothing yet. "sense-only" is today's behaviour: `TriggerHapticPulse` reaches `kl_ovrp`, bare hands feel nothing and Sense controllers buzz (§4.2 step 10). The key is data only until some other policy is wanted, and that needs a policy knob | No step in FALLOUT4VR.md delivers a policy knob. Related work, not this key: step 5 logs the haptic calls, which the scorecard's shot proxy needs (§6.6); step 10 item 10 is the haptic hold (each pulse held until the next game frame), which changes how a pulse feels, not who feels it |
| `doors.openvr.reportGameHz` value | Already in the schema; stays `null` until step 5 measures game time against wall time. A per-profile floor below 20 Hz is a new key | Step 5 (measure), step 10 item 4 (floor knob) |
| `weaponHand: "launcher"` | A `WeaponHand` case read from the launcher's handedness setting, kept equal to the game's left-handed mode (`leftHandMode` below) | M3 (per-game handedness in the launcher); step 11 for this game |
| `gameSettings` (`directMovement`, `pipBoy: "projected"`, `realisticSneak: "launcher"`, `activationHelpers`, `leftHandMode: "matchWeaponHand"`) | A launcher-side block that writes, or shows as a checklist, the game's INI options in the prefix's `My Games/Fallout4VR`. Not hands data: it may belong in the GameProfile rather than here | Your §8 item 10 ruling (write the INIs or only show a checklist); step 12 |
| `hands.right.pinch.middle: {out: "grip", pulseFrames: 3, minPulseMs: 120}` (reload) | Per-finger outputs beyond schema 1's `Control` list: a pinch driving the grip, and a pulse output sized in game frames from the measured rate (§6.4 item 3). Needs the grenade hold threshold from step 5 so the pulse stays shorter | Step 11 (§6.4 item 3), with step 5's frame rate and grip thresholds |
| `hands.right.pinch.little: {hold: "stickClick", selector: "handToStick", selectorRangeM: 0.06, longHoldMs: 1000}` (favourites, sheathe) | The hand-to-stick selector: while the pinch is held, hand displacement becomes axis 0 with touch (§6.4 item 5); a long-hold output for sheathe; `selectorRangeM` as a threshold. Builds on the Alyx weapon selector (§6.3) | Step 11 (§6.4 item 5); the sheathe binding is unverified until step 5's per-mode log |
| `hands.left.pinch.middle: {route: "right.B"}` (VATS) | A cross-hand button route: a left gesture presses a right-hand button (§6.4 item 4). The mapper publishes per hand today, so the route sits where both hands' outputs meet (KleptonControllers). This is the per-finger form of `buttonRoutes` (see `routes` below), not ANY_GAME's `routes` | Step 11 (§6.4 item 4) |
| `hands.left.trigger: ["pipBoyTap", ...]` and `thresholds.pipBoyTapRadiusM: 0.035` | A new trigger source: right index tip within about 3.5 cm of a point on the left forearm, in the left grip frame, presses LT while touching (§6.4 item 1). Must avoid the visionOS wrist-menu pose (§6.8) | Step 11 (§6.4 item 1); a host test and a replay first; the wrist conflict is a headset question |
| `hands.*.grip: {maskInGunPosture: true, maskWhileStick: true}` | Grip masks: grip 0 in gun posture and while the stick is latched, re-armed by a fresh open-then-close (§6.4 item 2), without breaking the loose-curl stick case (§6.2's correction) | Step 11 (§6.4 item 2) |
| `hands.right.stick.suppressAboveSpeedMps: 0.8` | A speed gate on the right stick so melee swings do not jump, turn or toggle sneak (§6.4 item 7), from pose velocity | Step 11 (§6.4 item 7) |
| `hands.left.stick.clickOnFullDeflect: {min: 0.95, dwellMs: 250, holdWhileAbove: 0.8}` (sprint) | Stick click from a held full deflection, with hysteresis (§6.4 item 6) | Step 11 (§6.4 item 6) |
| `hands.left.teleport: {mode: "pointPinch", active: "whenDirectMovementOff", owns: ["middle"]}` | The generic point-and-pinch locomotion mode, gated by the game's movement setting, owning the middle pinch while active | M3 (generic mode, ANY_GAME); step 11 wires it; your §8 item 10 movement choice |
| `pose.gripRotDeg`, `pose.gripPosM` | Already in the schema (null). Values come from retuning so the barrel follows the index in gun posture (§6.3) | Step 11, measured in the game (needs step 9's first light and step 12's sessions) |
| `pose.aimPitchDeg` | An OpenVR aim pitch per profile; schema 1 has an aim pitch only for OpenXR (`doors.openxr.aimPitchDeg`). A legacy game reads one controller pose, so for this game it may fold into `pose.gripRotDeg` (inference) | Step 11 decides, from the retuning (§6.3). A separate shim knob would be pinned klvr work shipped with K1 (inference: step 10 does not list it) |
| `fingers: "none"` | A fingers mode (none, FRIK fallback curl, real articulation, physics hands, §6.7). `none` is today's behaviour and needs nothing. Every other mode is in-memory game patching: the F4SEVR loader rewrites the exe's import table in memory (`f4se_steam_loader/main.cpp:65`) and the mods hook game code, which ANY_GAME §5 ("no patched game DLLs") does not clearly allow (§6.7). They also need derived touched bits (next row) | Default no. Only with your §8 item 6 ruling; then step 11 (Swift) and an Airlock F4SEVR plugin |
| `assists.derivedTouches: false` | Already named in ANY_GAME §4.4's schema 1; M0 did not implement it. Touched bits for A, B/Y and the stick derived from thumb proximity, which FRIK's fallback curl reads (§6.7). Off matches today. Only the FRIK modes need it, so the `fingers` row's caveat applies: in-memory game patching | Only with a yes on §8 item 6; then step 11 |
| `routes: null` | Keeps ANY_GAME's meaning: "an optional table that sends gestures to named game actions (OpenVR, K1)" (§4.4), which the shim reads as `KLVR_HAND_ROUTES` in place of the hard-coded Alyx action names (§4.5); M8 (K1) lists the routes table among its OpenVR items. A legacy-input game has no named actions, so for Fallout 4 VR it stays null. The cross-hand routing this game needs (left middle pinch to right B, §6.4 item 4) is a different thing: legacy Touch buttons, routed in Swift where both hands' outputs meet (KleptonControllers), and checked against each UI mode step 5 logs (§6.2). It gets its own proposed key, `buttonRoutes`, rather than a second meaning for `routes` | `routes`: M8 (K1), not needed by this game. `buttonRoutes`: step 11 (§6.4 item 4), from step 5's per-mode log |
| `scorecard.rows` (shot, reload, grenade, vats, activate, favourites, pipboy, sprint, jump, falsePress) and `scorecard.baseline` | Already named in ANY_GAME §4.4's schema 1, and §4.6 has the scorecard read its rows from the profile. `tools/session_scorecard.py` rows read from shim logs, since this game has no KLPLAY: legacy button edges per hand, and haptic bursts matched to trigger edges inside a window sized from the measured frame time (§6.6). Latency in game frames. Baseline: one PS VR2 Sense session of 611660 on the same build | Step 5 (check the haptic proxy), step 12 (rows and exit gate); baseline is your §8 item 11 |

## Not keys

- `hands.right.pinch.ring: "A"`, `hands.left.pinch.ring: "X"`, `hands.left.pinch.little: "menu"`, `grip.source: "fist"`
  and `stick.mode: "thumbOnIndex"` are the base table already; a per-finger `pinch` object would replace `gestures`
  only when the outputs above need it.
- `evidence` is free text and is kept.
