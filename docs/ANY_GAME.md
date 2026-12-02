# Running any Steam VR game on the headset

Plan written 2026-10-21 against Airlock Build 98 (branch `airlock/build-93`, commit `722015b`). Line numbers refer to
that commit. A later commit, `8784dac` (2026-10-21 21:53), adds three lines to `KleptonControllers.swift` around
`:2012`, which moves that file's later lines down by up to three; the numbers here are `722015b`'s. Nothing was
built and nothing was run on the headset to write this. The only command that compiled anything was one read-only
typecheck of the visionOS Swift sources (section 2). Code claims give a file and line; outside claims give a URL;
inferences and second-hand reports say so.

The October 2026 design below uses the Alyx runtime as the starting point for Windows VR games. The lab references describe a separate development checkout. [Fallout project status](FALLOUT4VR.md) · [Recorded headset results](WINEVISION_TEST.md)

---

## 1. Verdict

Half-Life: Alyx is the only game in the original sample that runs on the headset today, because Valve ships ARM64 binaries
for it. The other eight games are Windows x86 only. There is no known way today to run Windows x86 code on visionOS at
a playable speed without a JIT (code generated while the game runs), and the headset allows a JIT only in memory that
a debugger has prepared. The plan:

1. Build a game-independent hands layer now (Swift only, no kit rebuild). It can be exercised only inside Alyx until
   the M5 test scene runs, and in a second game at M6-F4 (or M6 if you approve a proving title).
2. Spend the first two to three weeks (M1, FALLOUT4VR.md step 3) measuring whether that JIT works inside an immersive
   app on your M2 headset, with the memory prepared on the headset itself. A cable is never part of playing, but every
   Windows launch needs a network connection for the JIT helper (section 5).
3. At the same time, run a 3–4 week go/no-go spike (D2a) on whether Airlock can hold a real Steam session on the
   headset. Fallout 4 VR cannot start without one (below).
4. If the JIT works, build an Airlock Windows Runtime (Wine + FEX + DXMT) in a separate lab app, built from its own git
   worktree. Windows OpenVR games reach Airlock's OpenVR shim and OpenXR games reach `kl_openxr`, so they get the same
   generic hands layer as Alyx (Touch emulation, skeleton, pose filter, throw assist). Alyx's game-specific helpers do
   not carry over. **Fallout 4 VR is the first Windows title** (your choice, 2026-10-21; its plan is
   `docs/FALLOUT4VR.md`): by default the runtime is brought up on it. `docs/PRIOR_ART.md` 5.3 proposes proving the
   runtime first on a title that starts with Steam closed; that needs your yes (question 3), and otherwise those
   titles serve only as a fallback if D2a fails (FALLOUT4VR.md step 4). A Mac-side track develops the VR bridge on the
   Mac at the same time: on Fallout 4 VR if you allow Valve's Windows Steam client in CrossOver for triage (question
   14), otherwise on a DRM-free title.

Apple's Game Porting Toolkit cannot run on the headset: D3DMetal is an x86_64 macOS framework, and its licence forbids
modifying it. It is useful only as a Mac-side triage tool. Streaming from a PC (Steam Link VR, ALVR, cloud) is ruled
out and plays no part in this plan.

### What choosing Fallout 4 VR changes

- **It needs a real Steam session on the headset first.** `Fallout4VR.exe` is wrapped in SteamStub: its code is
  encrypted on disk and decrypts only while a signed-in Steam client is running (`docs/FALLOUT4VR.md` section 2, DRM
  row). Under your rules (real Steam sign-in, no DRM bypass) it cannot start until D2 is decided and built, and no
  public project has an answer that fits those rules (`docs/PRIOR_ART.md` 1.2). So the Steam session moves from M9 to
  the front: D2a, a 3–4 week spike with Valve's ARM64 Linux client and no Wine, runs beside M1 (FALLOUT4VR.md step
  4); D2b, the session for the Windows game, follows M4 (about 12–26 weeks, inference; step 8).
- **It needs more memory.** The central estimate is about 8.2 GB against a 7.2 GB budget ceiling under the 8.2 GB
  process limit. A memory tier is therefore costed work (3–6 weeks), and the game's peak memory on the Mac is a hard
  gate before any M4 spend on this title (FALLOUT4VR.md 5.1, steps 5 and 7).
- **It needs more CPU.** The game is CPU-heavy, and under FEX the CPU limits first. The planning numbers are about 20
  new game frames per second in Vault 111, 14 in the open world and 10 in Diamond City, reprojected to 90 Hz (low
  confidence, FALLOUT4VR.md 3.2). Question 5's proposed 24 fps bar is at real risk outdoors, and the compositor needs
  30 and 22.5 fps cadences.
- **Smaller additions:** a SteamVR keyboard for the character-name screen and an Oculus HMD identity in the shim, and a
  WMA decoder for the xWMA dialogue unless you allow Microsoft's `xaudio2_7` (FALLOUT4VR.md steps 6 and 10;
  question 17).
- **It takes longer.** If M1 and D2a pass: about 13 to 23 months of calendar time, counted from today with M1
  included, when agents or a second person carry the side tracks, or about 18 to 32 months of one developer's total
  effort (FALLOUT4VR.md 4.1, inference). D2 stays unbounded until D2a passes. The Forest's estimate is 7 to 12 months,
  counted the same way. These totals use the original estimates, built from upstream and before any of
  PRIOR_ART.md's savings: M4a + M4 at 24–34 weeks (M4 gives about 12–19 with D1, about 17–24 without it) and M5 at
  4–6 (M5 gives about 2–4 from the DXMT hand-offs). PRIOR_ART.md 5.4's lower Fallout 4 VR totals (8–13 or 9–14
  months) assumed D2 at 8–16 weeks, before FALLOUT4VR.md step 8 set D2b at 12–26, so they are not used here
  (inference).
- **What it saves:** native C++ (no Mono under FEX), 64-bit only (no low-memory WoW64 problem), legacy input that
  matches the shim's Touch layout, and an exe frozen since 2018 (FALLOUT4VR.md section 1).

**Proposal: prove the runtime on another title first (only with your yes, question 3).** `docs/PRIOR_ART.md` 5.3 and
5.5 item 2 propose it; by default it does not happen, and Fallout 4 VR goes first. The argument: the Steam session is
now the long pole for Fallout 4 VR, and prior art offers no answer within your rules (PRIOR_ART.md 1.3, 5.3). If M4,
M5 and the shim work are first proven on a title that starts with Steam closed, they stay useful even if D2 stalls.
Runtime bugs are also found before Steam-session bugs can mix with them (inference). The proving title would be
whichever of these the census shows starting with Steam closed:
- **The Forest VR:** DRM-free per PCGW, but probably Unity Mono, so it keeps M4's Mono benchmark gate.
- **Borderlands 2 VR:** Unreal Engine 3 (native code), a third to a half of Fallout 4 VR's GPU minimum (inference from
  public spec sheets), and playable on a gamepad. Whether it carries SteamStub is unknown until the census
  (FALLOUT4VR.md section 9).

It would cost Fallout 4 VR little: the proving title's M5 and M6 work can overlap D2b, which is on Fallout 4 VR's
critical path anyway (FALLOUT4VR.md 4.1; inference). Without your yes, these two titles are only the fallback if D2a
fails (FALLOUT4VR.md step 4), and otherwise come after Fallout 4 VR. If neither starts with Steam closed, every Windows
title waits for D2b.

**For the games in the original sample:**
- Today: 1 of 9 (Alyx).
- If the JIT gate passes, Fallout 4 VR first: about 13 to 23 months (calendar time, with help) or 18 to 32 months (one
  developer), counted from today, if M1 and D2a pass (M6-F4). It stops if no Steam session fits your rules
  (FALLOUT4VR.md section 7, risk 2).
- The proving title, only if you approve one (question 3): The Forest in roughly 7 to 12 months, counted the same way.
  That is the sum of the estimates in section 3 for The Forest; Borderlands 2 VR has no estimate of its own and needs
  no Mono benchmark. For comparison, Madeira (Wine + FEX on iPhone, no VR) took about 7 months to reach v0.1.3.
  Without your yes, The Forest comes after Fallout 4 VR, with M6's work list.
- Borderlands 2 VR: the proving title if you approve one and the census finds no SteamStub; otherwise after D2b,
  following Fallout 4 VR.
- Deadly Hunter VR and The Lab follow, either if they start without a Steam client or once D2b exists.
- Phasmophobia is a stretch goal. Fields of Battle is unlikely. SNOW is out on every route.
- **The frame rate is unknown** for every Windows title. The only comparable measurement is WineVision VR's Moss: Book
  II at 24 to 29 new game frames per second, reprojected to 90 Hz, on the same headset model. M6-F4 (and M6, if it
  runs) therefore ends on a measured frame-time and heat gate, not on a promised number.
- If the JIT gate fails, there is no known way today to run the eight Windows games on this headset with this OS. The
  plan then falls back to the native lane and keeps one costed research option open ("If M1 fails" in section 3).

### Words used in this plan

| Word | Meaning here |
|---|---|
| JIT | Code generated while a program runs: FEX translating x86 code, or Mono compiling C#. |
| JIT26 | The request protocol StikDebug defined: the app executes `brk #0xf00d` with a size, and an attached debugger prepares that much executable memory. |
| TXM | The hardware-backed code-signing check on A15, M2 and later chips. Because of it, only memory a debugger prepared can run generated code ([Apparition blog](https://blog.illixion.com/2026/10/building-apparition/)). |
| `CS_DEBUGGED` | The code-signing flag a process gets once a debugger has attached. |
| jetsam | visionOS killing an app that uses too much memory. |
| ARM64EC | Windows' ARM64 calling convention that can mix native ARM64 code and emulated x64 code in one process. Wine's ARM64 build uses it, with FEX running the x64 parts. |
| WoW64 | The Windows layer (also in Wine) that runs 32-bit exes on a 64-bit system. |
| TEB | Thread Environment Block, Windows' per-thread structure. ARM64EC code finds it through register x18. |
| unixlib | The part of a Wine DLL that runs as native host code (here, signed ARM64 visionOS code) instead of Windows code. |
| FnTable | An OpenVR request for an interface as a plain C function table instead of a C++ object. |
| SteamStub | Valve's DRM wrapper on exes (a `.bind` section). It needs a running Steam client. |
| PICS | Steam's product-info service: an app's depots, launch entries, cloud rules and VR flags, fetched with your sign-in. |
| PCGW | PCGamingWiki, a community wiki of per-game technical facts (save paths, graphics APIs, DRM). |
| `ufs`, Auto-Cloud | The PICS section with a game's Steam Cloud quota and its Auto-Cloud rules. An Auto-Cloud rule (a root token such as `WinAppDataLocalLow`, a path and a file pattern) lets Steam sync files without the game's help. Games without rules sync through the Steam API from inside the game. |
| Mono, IL2CPP | Unity's two ways to run C#. Mono compiles it while the game runs (a JIT); IL2CPP compiles it ahead of time into `GameAssembly.dll`. |
| klvr, the shim | Airlock's OpenVR implementation (`klepton/runtime/openvr`), which games load in place of SteamVR. |
| door | One of the three VR APIs Airlock offers games: OpenVR (klvr), OpenXR (`kl_openxr`) and OVRPlugin (`kl_ovrp`). |
| Touch emulation | Presenting each hand to the game as an Oculus Touch controller, so the game's own bindings decide what a gesture does. |
| Pew | Airlock's gun-curl recognizer (`KleptonPewPew.swift`). |
| KLPLAY | Log lines that Alyx's Lua observers write for game events (shots, catches, reloads); the scorecard reads them. |
| kit, kit pin, kit rebuild | The kit is the prebuilt native runtime every Airlock build links. The pin is the list of 242 source files whose hashes must match it. Changing a pinned file needs a new kit: a kit rebuild. |
| K1, K2, K3 | The planned kit rebuilds of the Alyx app: K1 in M8, K2 in M9, K3 for the later APK/OpenXR hands track. |
| winlab | The separate lab app, built from its own git worktree, where Windows games are developed before they reach the Alyx app. |
| M4a, M5b, MT | M4a is the first step of M4. M5b runs alongside M5. MT is the Mac-side track. |
| D2a, D2b, M6-F4 | D2a is the Steam session spike beside M1; D2b is the Steam session for Windows games after M4; M6-F4 is Fallout 4 VR playable with hands. The names come from `docs/FALLOUT4VR.md` 4.1 (steps 4, 8 and 12). |

---

## 2. What exists today

**A correction first.** Airlock does not translate x86 code. `klepton-ld` relinks ARM64 Linux libraries into signed
Mach-O frameworks and leaves the instructions alone, apart from patching the TLS register and uses of x18. It refuses
anything that is not AArch64 (`klepton/tools/klepton_ld.c:200`; `klepton/runtime/kl_image.c:736`).

Alyx works because Valve put ARM64 binaries for the Steam Frame into Alyx's Linux depot 546564. That depot is mixed:
the cached manifest lists 127 x86-64 files and 86 ARM64 files. Airlock uses only the ARM64 ones
(`klepton/runtime/linux/kl_alyx.c:57-60`; `launcher/Sources/SteamLauncherKit/Game/GameProfile.swift:54`).

On the headset, every guest library must have been translated and signed on the Mac beforehand (`KL_DYLIB_ONLY`,
`kl_image.c:902-908`). New native game code therefore always means a Mac rebuild and a reinstall.

| Path | What works | Evidence | Status |
|---|---|---|---|
| **Native Linux ARM64** (Alyx) | ELF loader, glibc layer, Vulkan to MoltenVK, Fossilize pipeline warm-up, a no-JIT LuaJIT, V8 in `--jitless` mode | `sessions/20261021-1849/klepton-boot.log`; `docs/HANDS_GOAL.md:30-43` | **Proven on device** for Alyx only. Build 98 is installed (lab receipt `out/device-receipts/game-update-98/status.json`, 2026-10-21 20:02) but not yet played, so its teleport fix is unconfirmed. |
| **OpenVR shim** (`klepton/runtime/openvr`) | All 123 interface versions (`openvr/README.md:27`). IVRInput evaluates any game's own action manifest and binding file. 31-bone skeleton retargeted from ARKit joints. Legacy `GetControllerState`. | Host `test_shim`: 302 passed when run from `tests/`; no `NOT IMPLEMENTED` line in any session log | **Proven on device** for Alyx only. Gaps below. |
| **OpenXR runtime** (`klepton/runtime/xr/kl_openxr.c`) | Instances, sessions, actions, Vulkan and GLES swapchains; the Touch, Valve Frame and Pico controller profiles | Compiled into the kit; host tests `t_xrinput`/`t_xrspace` passed on this Mac | **Implemented and host-tested, never run on device in this fork** (upstream claims runs). |
| **Android/Quest APK doors** | Guest drivers for Unity, UE4, NativeActivity and OVRPlugin, plus `kl_ovrp.c` (OVRPlugin) and `kl_ovrplat.c` (Meta platform) | Linked into the kit (checked with `nm`); upstream README lists 14 titles | **Never run in this fork.** Needs ANGLE (below). |
| **Windows x86 games** | Nothing in the repo: no Wine, FEX, DXMT, DXVK or PE loader | grep over the repo | **Not built.** Outside reports below. |
| **Apple GPTK / D3DMetal** | Installed on this Mac: CrossOver 26.3 ships D3DMetal 4.0b2, GPTK.app 3.0 ships D3DMetal 3.0 | `lipo` and `otool` show x86_64, macOS platform, AppKit-linked | **Mac only.** It cannot run on visionOS (no Rosetta), and its licence forbids retargeting it (below). |
| **Steam on the headset** | Swift Steam client: real sign-in, ownership checks, depot download with resume, cloud saves (download only) | `launcher/Sources/SteamLauncherKit/*` | **Proven on device** for downloads. No Steam client inside games (below). |
| **Hands, generic layer** | ALVR-derived pinch, grip and stick mapper; adaptive pose filter; velocity from pose; throw-release assist; flick probe. All of it outside the Alyx compile guard. | `KleptonHandGestures.swift:11-768`; `KleptonControllers.swift:2202-2235` | **Proven on device** (inside Alyx). |
| **Hands, Alyx layer** | Curl-to-fire, aim hold, point-teleport, slide/reload priority, pistol support, Lua observers | `#if KL_ALYX_LAUNCHER` in `KleptonControllers.swift`; Alyx action names in `klvr_input.cpp`; hooks pinned to one libserver SHA (`kl_hla_*`) | **Proven on device** (Alyx only). The non-Alyx build is broken at `722015b` (below). |
| **Library UI** | Lists every VR game on the account | `SteamLibrary.swift:31-83` | Labels can mislead (below). |

**Gaps, by path:**
- **Native Linux ARM64.** Every boot value is hard-wired to Alyx (`kl_driver.c:421-447`, `kl_alyx.c:52-107`,
  `engine/gb/build.py:195,329-341,515`).
- **OpenVR shim.**
  - Only Alyx's boot can reach it (`kl_alyx.c:21-53`), and the app key is hard-coded to Alyx (`klvr_misc.cpp:174`).
  - Submit accepts only Vulkan textures (`klvr_compositor.cpp:457-460`). FnTable requests are refused
    (`klvr_core.cpp:477-483`).
  - Coverage: 221 of 630 method signatures have a definition, per a grep of `src/` against the generated vtables.
    "Defined" is not "implemented": some definitions are stubs.
  - Gaps that Unity titles will hit: overlays are kept but never drawn (`klvr_overlay.cpp:1-8`); `SetSkyboxOverride`
    does nothing (`klvr_compositor.cpp:764-766`); render models always answer InvalidModel (`klvr_misc.cpp:131-169`);
    `ShouldApplicationPause` is always false (`klvr_system.cpp:426`); only two event types are ever sent
    (`klvr_core.cpp:418-420`, `klvr_system.cpp:129`).
- **OpenXR runtime.** No `XR_EXT_hand_tracking` (extension table `kl_openxr.c:812-909`; hand properties left unwritten
  at `:1326-1329`).
- **Android/Quest APK doors.** Any non-Linux target needs ANGLE (`gen_xcodeproj.py:137`; it refuses to generate the
  project without it at `:813-818`). ANGLE is not on this Mac and needs about 20 GiB to build.
- **Windows x86 games.** Outside reports, not reproduced:
  - Madeira (Wine ARM64EC + FEX + DXMT) ran Hollow Knight: Silksong on an M2 Vision Pro as an iPad-compatible app
    ([Madeira #336](https://github.com/willfaust/Madeira/issues/336)).
  - [WineVision VR](https://github.com/HudsonMCox/WineVisionVR) reports Moss: Book II at 24 to 29 new game fps,
    reprojected to 90 Hz, as a native immersive app on an M2 with visionOS 27.2; its README names Madeira's runtime as
    its foundation. Its Wine is Madeira's LGPL branch; the GPL part is Madeira's `app/` bridges, which its runtime
    plugin links (`docs/PRIOR_ART.md` 2.2, 5.1).
  - Both need a debugger-prepared JIT on every launch.
  - `docs/PRIOR_ART.md` 1.1 lists the other reports, for example a WineVision fork's Unity titles on an M2 (one tester)
    and Shadow of Mordor at about 97 fps on an M5 headset (flat, one user).
- **Apple GPTK / D3DMetal.** The licence allows use only to develop, test or evaluate games (section 2A(i)) and
  forbids modifying the software or making derivative works (section 2D). Checked against a copy of the agreement
  (`License.rtf`) that a D3DMetal 4.0b2 redistributable repository ships, fetched while planning; the bundles
  installed on this Mac carry no licence file. Apple's own copy comes with the download from
  [developer.apple.com/games/game-porting-toolkit](https://developer.apple.com/games/game-porting-toolkit/).
- **Steam on the headset.**
  - Inside games there is no Steam client: Valve's `libsteam_api` answers as if Steam were closed
    (`kl_glibc.c:889-912`). The boot log shows `SteamAPI_Init` failing (`klepton-boot.log:304-336`).
  - Cloud root tokens: `tokenName` (`SteamCloud.swift:460-462`) only fixes the letter case of six names (`GameInstall`,
    `WinMyDocuments`, `WinAppDataRoaming`, `WinAppDataLocal`, `MacAppSupport`, `LinuxHome`) and returns any other
    name, such as `WinAppDataLocalLow`, unchanged. Each game maps tokens to folders in `GameProfile.cloudRoots`; Alyx
    maps only `gameinstall` (`GameProfile.swift:62`). `{64BitSteamID}` in a rule's path is not substituted (no match
    in `launcher/Sources`).
  - Cloud uploads are off (`static var cloudUploads = false`, `launcher/App/AlyxLauncher/LauncherModel.swift:406`).
- **Hands, Alyx layer.** At `722015b` the non-Alyx build is broken, verified: a typecheck of
  `klepton/visionos/Sources/*.swift` without `KL_ALYX_LAUNCHER` (the `swiftcheck` command, `klepton/Makefile:843-847`,
  run on 2026-10-21 with a scratch module cache) reports exactly one error,
  `KleptonControllers.swift:2012:57: cannot find 'weaponHand' in scope`. `weaponHand` is declared only at `:1920`,
  inside the `#if`. The line came in with Build 96 (`8994d1e`). Commit `8784dac` (next paragraph) hides this
  error.
- **Library UI.** Only Alyx can be **Ready** (`AirlockShell.swift:13`). **Candidate** means any game whose oslist says
  "linux" or "android" (`AirlockShell.swift:14-15`). That misleads, because most Linux builds are probably x86-64
  (inference; Alyx's own Linux depot is mixed). `docs/ROADMAP.md:47-48` already plans an ARM64 check.

After `722015b`, commit `8784dac` (2026-10-21 21:53, first an uncommitted edit while this plan was written) wraps
`KleptonControllers.swift:2012` in `#if KL_ALYX_LAUNCHER` (three lines). That silences the error, but outside Alyx it
then never sets the selector pinch per weapon hand. M0's fix (declare `weaponHand` before the `#if`) is still the one
this plan assumes; it replaces that wrap.

**Constraints on all of the above:**
- **Kit pin.** The native kit pins 242 source files (lab `out/airlock-kit/build-93/kit-airlock93/hand-runtime-receipt.json`):
  every source file under `klepton/runtime/` (including `openvr/` and `xr/`, but not their `tests/` folders), all of
  `klepton/tools/`, `klepton/Makefile`, `klepton/runtime/openvr/Makefile`, `engine/gb/build.py`,
  `klepton/visionos/gen_xcodeproj.py` and a few build scripts. Changing any of them needs a kit rebuild:
  `build_glovebox_hands.py:94-97` refuses to build when a pinned file's hash differs from the kit's receipt. A build
  also needs at least 8 GiB free (lab `scripts/prepare_glovebox.py:42-43`) and a clean checkout whose head is the
  commit the build came from (lab `scripts/stage_airlock_candidate.py:9`). Not pinned: Swift files and `kl_app.c` in
  `klepton/visionos/Sources`, `klepton/visionos/targets.py`, `klepton/tests/`, `klepton/spikes/`, the launcher,
  `packages/`, and the top-level `tools/`. The Swift file list itself lives in the pinned `gen_xcodeproj.py:288`, so
  adding a new file to `klepton/visionos/Sources` does need a kit rebuild.
- **Bundle identity.** Reuse the installed Alyx bundle ID to keep its game data and saves. Windows runtime experiments use a separate bundle ID.

---

## 3. Roadmap

| # | What you get | Effort (one developer) | Alyx kit rebuild | Needs |
|---|---|---|---|---|
| M0 | Alyx Build 99: hands driven by a profile, teleport confirmed, a measured "helper value" table | 1–2 wk | No | Free disk (section 2: at least 8 GiB for a lab build) |
| M1 | A measured yes or no: can JIT code run inside an immersive app on your headset, prepared on the headset. The first answer can come from an existing app's own measurements (see M1) | 1–2 wk + 2–4 days tooling (+ 2–3 days exception test for Fallout 4 VR), in parallel | No (probe app) | An Apple ID signed in to Xcode; free disk (section 2) |
| D2a | A go/no-go on a Steam session on the headset: Valve's ARM64 Linux client runs in-process, signs in and confirms you own Fallout 4 VR | 3–4 wk, beside M1 (inference) | No (lab build, not shipped) | Your D2 choice, with option C allowed for the spike; free disk (section 2: at least 8 GiB for a lab build) |
| M2 | Honest library labels and a census of the eight Windows games, Fallout 4 VR's exe first | 1–3 wk, in parallel | No | Your Steam sign-in; for Fallout 4 VR's Mac triage, question 14 and about 30 GB on an external drive |
| M3 | Hands 2: one hands path for every game, per-game hand settings | 3–4 wk | No | M0 |
| MT | Mac-side track: Fallout 4 VR's own exe (or a DRM-free title) on the Mac with Airlock's VR bridge | 4–7 wk (includes a 1–2 wk spike for an unproven x86_64 build), in parallel, Mac only | No | A full download on the Mac: Fallout 4 VR (about 27 GB, with Valve's Windows client in CrossOver, question 14), or a fallback: Deadly Hunter VR (about 2.65 GB) if the census finds no SteamStub, otherwise The Forest (app 242760, about 6 GB); `steamctl fetch` without `--include` for those two |
| M4a | Lab app shell (`winlab`), built from its own worktree | 2–4 wk | No | M1 passes; for spend on Fallout 4 VR, also D2a passes and MT's peak-memory gate is met (FALLOUT4VR.md steps 4–6) |
| M4 | Windows runtime runs x86 test programs on the headset (lab app) | 22–30 wk (about 10–15 with D1, `docs/PRIOR_ART.md` 5.2; inference), plus 2–4 wk of WMA decoding for Fallout 4 VR | No | M4a, toolchain and disk |
| M5 | A Windows VR test scene driven by your own hands | 4–6 wk (about 2–4 with the existing DXMT hand-offs, PRIOR_ART.md 5.2) | No | M4 |
| M5b | OpenVR shim gaps that Unity titles hit | 2–4 wk, overlaps M5 | No (winlab runtime) | M4a |
| M6 | Runtime proving title (optional, if you approve it): The Forest VR or Borderlands 2 VR, behind a measured gate. Skipped otherwise, unless D2a fails and one of them becomes the fallback title | 4–8 wk | No | Your yes (question 3) or a failed D2a; M5, M5b, Mono benchmark (The Forest only) |
| D2b | The Steam session for Windows games: SteamStub and Steamworks get real answers from Valve's code on the headset | 12–26 wk (inference); can start inside M4 once Wine runs in one process | No (winlab) | D2a, M4 |
| M6-F4 | **Fallout 4 VR playable with hands**: the first planned Windows title, behind a measured gate | 6–12 wk, after its memory tier, shim pack and hands steps (`docs/FALLOUT4VR.md` 4.1) | No | M5, D2b, FALLOUT4VR.md steps 5, 7, 10, 11 |
| M7 | Deadly Hunter VR and The Lab | 4–8 wk | No | The first Windows title (M6-F4, or M6 if it runs), M2 census, maybe D2b |
| M8 | One Airlock app; winlab's runtime changes land | 3–5 wk | **Yes: K1** | M6-F4 (FALLOUT4VR.md step 13), M3; question 7 |
| M9 | Phasmophobia (stretch), on D2b's Steam session | 8–16 wk | **Yes: K2**, a second one after K1 | D2b, M8 |
| M10 | Faster first launches, fewer hitches | 2–4 wk | No | The first Windows title (M6-F4, or M6 if it runs) |

"Alyx kit rebuild: No" for M4a to M7, D2a, D2b and M6-F4 means the Alyx app's kit is untouched. The winlab app builds
its own runtime in its own worktree, so it may change pinned files there (see M4a). The Alyx app gets exactly two
planned kit rebuilds in this roadmap: K1 in M8 and K2 in M9. The later APK/OpenXR hands track would be K3.

Milestone names: M4a is the first step of M4, M5b runs alongside M5, and MT is the Mac-side track. D2a, D2b and M6-F4
are steps 4, 8 and 12 of `docs/FALLOUT4VR.md` 4.1. That table also holds Fallout 4 VR's own steps that this table
leaves out: the exe-only census, the Mac triage, the memory tier, the shim pack and its hands. Its critical path is
M1 → M4a + M4 → D2b → M5 → M6-F4. M6 runs only if you approve a proving title (question 3), or for a fallback
title if D2a fails; otherwise it is skipped and M5 leads straight to M6-F4 (FALLOUT4VR.md 4.1).

`docs/PRIOR_ART.md` 5.2 has further proposals per milestone that are not folded in here: census tools for M2, M10's
cache and the hands proposals. Others are only partly folded in: MT names the ARM64 Wine on the Mac only as a
fallback, not adopted yet; M9 takes WineVision's `wvr_openxr.dll` but not the second OpenXR reference (Proton's
`wineopenxr` with `crossover.patch`); M4's FEX and DXMT starting points appear only as the basis of the D1 estimate;
and M5's frame watchdog appears only as an M6-F4 risk. They stay open.

M0, M1, M2 and D2a start together, once the disk has space (section 2; D2a also once you allow option C for the
spike, question 3). M4a and M4 begin only if M1 passes. Before they are spent on Fallout 4 VR, D2a must also pass and
MT's peak-memory gate on the Mac must be met (FALLOUT4VR.md steps 4–6); if D2a fails, they go ahead for a fallback
title instead (FALLOUT4VR.md step 4). MT can start once its game is fully downloaded on the Mac (the M2 census
fetches only exe, dll and small text files, which is not enough to run it). If M1 then fails, MT's work is lost, so
start it when M1's first results look good, or accept that risk.

**Before M4 can start (calendar items, owner: you unless noted).** Do these during M1 so M4 can start the day M1
passes.

| Item | Why | Owner |
|---|---|---|
| Free about 60 GB, or attach an external SSD | The Wine/LLVM toolchain needs about 60 GB (WineVision README). The disk is full: 999 MiB free at 23:10 on 2026-10-21, most likely after macOS staged an OS update into the Preboot volume (section 2, Disk). Fallout 4 VR's Mac triage and MT take about 30 GB more for the game and its CrossOver bottle, needed before the triage in M2 (`docs/FALLOUT4VR.md` step 2, risk 12); a fallback title's download about 6 GB (The Forest) or less. An external SSD with at least 150 GB free covers all of it (FALLOUT4VR.md section 8, item 4) | You |
| A second worktree (winlab) and its own kit build | The worktree is created at the start of MT, or at M4a if MT is skipped. Its kit build comes in M4a and needs about 8 GiB more (inference from the kit rebuild figure). With an Alyx kit rebuild as well, two kit builds would have left about 6 GiB of the space free at 21:45, before MT's download | Developer |
| llvm-mingw for the Windows side | Wine's PE side and DXMT need a mingw cross-compiler; WineVision pins llvm-mingw 20260421 ([release](https://github.com/mstorsjo/llvm-mingw/releases/tag/20260421)) | Developer |
| LLVM 15 built for arm64 visionOS | DXMT needs exactly LLVM major 15 to compile shaders on the device ([DXMT docs/DEVELOPMENT.md](https://github.com/3Shain/dxmt/blob/main/docs/DEVELOPMENT.md)) | Developer |

**What happens to the HANDS_GOAL work.** `docs/HANDS_GOAL.md` still has open gaps: the gravity-glove catch is at 45%
against a 70% target (`:32`), the pistol reload takes 1.6 times the controller time against a 1.5 target (`:38`), and
shotgun and SMG reloads are not supported (`:40`). M0 does **not** pause that work. The catch work lives mostly in the
Swift flick and throw regions and in Alyx's Lua observers (`packages/alyx/defaults/hand-*.lua`), so it can proceed in
parallel on its own branch. Two rules keep the two apart:
- Build 99 is a parity build: Session A must match Build 97 (section 6). Catch changes therefore ship in Build 100,
  right after Build 99 proves the profile refactor.
- Any value the catch work adds goes into the `.alyx` profile, not a new literal. Any change it needs in a pinned
  `kl_hla_*` hook waits for K1 (M8).

### M0. Hands base, shipped as Alyx Build 99
- **You get:** Alyx as today, now with point-teleport confirmed working on the headset (it has been off since Build
  92). Build 98, installed on 2026-10-21 but not yet played, already carries the fix; if you play it before Build 99,
  that session can confirm it sooner. The same tuned hands, now coming from a profile file. A measured table of how
  much the Alyx-only helpers are worth, which is a lower bound (see the risks).
- **Work:** specified in section 6.
- **Effort:** 1–2 weeks. **Kit rebuild:** no; Build 99 reuses kit-airlock93, as Builds 94 to 98 did.
- **Risks:**
  - Refactoring the tuned code could shift Alyx's numbers, so a parity test and a scored session gate the release.
  - `klepton/tools/pew_trace_identity.py` (kit-pinned) hashes 19 Swift files in `Sources` plus itself
    (`:7-26`), including both files M0 edits. Every M0 edit invalidates identity-checked Pew replays, and the script
    cannot be changed without a kit rebuild. The parity test compares outputs directly instead, and the headset
    sessions record fresh traces.
  - The helper-value table is a lower bound, not a measurement of plain Touch emulation. Session B keeps
    `KL_ALYX_HANDS_ONLY` set, so the pinned C readers stay active: `kl_hla_aim.c:204`, the pose observer
    (`kl_hla_observer.c:150`), Lua's hand logic (`kl_lua.c:185`) and the shim's hands-only fire policy
    (`klvr_input.cpp:1329`). Hands in a game with no helpers at all cannot be measured on device before M5.

### M1. The JIT gate (decision point)
- **You get:** a measured yes or no on your headset (M2 Vision Pro, RealityDevice14,1, visionOS 27.2): can generated
  ARM64 code run from a pool prepared on the headset while a Compositor Services immersive space holds 90 Hz, at
  Alyx-level memory, for 30 minutes, either after the debugger detaches or with the helper staying attached? Nothing
  about Windows yet.
- **Status, evening of 2026-10-21:** an attempt that evening to build Airlock's own JIT probe did not produce a usable
  probe. It lives only on the unpushed branch `airlock/jit-probe` (worktree `../Airlock-jit` next to the main checkout, commit
  `fad5954`), where it was numbered P13 before anyone noticed P13 is taken (it would become P14 below). Reviewers
  confirmed it has protocol errors (wrong register convention, region set up in the wrong order), and the session that
  went to fix them stopped at a safety check while rewriting the debugger JIT request code, so it was never fixed or
  merged. The main checkout is untouched: `klepton/spikes/device-probe` there is unchanged since 2026-10-10. Do not run
  that branch's P13 as it is. Two things follow.
  - **M1 can be answered first by running an app that already does this on Vision Pro.** WineVision VR is open source
    and reports JIT code running in a full immersive space on an M2 with visionOS 27.2, with its pool prepared on the
    headset by the visionOS StikDebug fork (`docs/PRIOR_ART.md` 1.1, 2.2). Build both, install them on the headset as
    separate apps (nothing is copied into Airlock; PRIOR_ART.md 5.5 item 4), run a 30-minute session and read
    WineVision's own measurements: whether the pool was prepared on the headset and how large it was, frame rate and
    frame intervals, memory, and whether the session held. Which of these it logs is unknown until it runs
    (inference); its diagnosis note already reports frame rate, CPU and memory for Moss: Book II (M6 risks).
    - Workload: its MIT D3D11 OpenVR test scene (`visionos-windows-vr/Examples/vr-smoke/main.c`) or a DRM-free game
      you own. Its route for DRM'd games is Madeira Dock, which drives Valve's Windows client and needs your ruling
      even as a test (PRIOR_ART.md 1.2, 5.5 item 4).
    - Limits: its README says the working runtime plugin was a prebuilt with binary patches, so a build from source
      may not reproduce its results (PRIOR_ART.md 1.2). Its README steps build the legacy (GPL-tree) DXMT profile
      unless `AVPPLAY_ENABLE_D3D12=1` is set, while the headset-tested builds used the modern one (PRIOR_ART.md 2.2).
      A full build needs about 60 GB (its README), which this Mac does not have now (section 2, Disk). The visionOS
      StikDebug fork stops any script after 120 s (below).
    - It cannot answer what depends on Airlock's own process: P6 and P11, memory below 4 GB, where the pool lands in
      Airlock's address space, the memory-ordering probe and exception throughput with Airlock's runtime
      (`docs/FALLOUT4VR.md` step 3). Airlock's own probe still answers those, by M4a at the latest, with an existing
      helper on the debugger side (below).
    - Question 12 asks whether to do this.
  - **Device builds need an Apple ID signed in to Xcode** (Xcode Settings, Accounts). That holds for WineVision,
    StikDebug and a probe under a new bundle id alike.
- **What already exists, so M1 starts fast:**
  - Build 98 is signed with `get-task-allow = true`, extended virtual addressing and the increased memory limit on the local signing team (`codesign -d --entitlements` on lab
    `out/glovebox-build/candidates/hand-build-98/KleptonAlyx.app`). A debugger can attach to apps this team signs.
    The app map notes that free teams get no extended virtual addressing and at most three apps, so this is a paid
    team (inference).
  - Two probe apps exist, and they are different apps:
    - The lab's **AlyxProbe**, `<installed probe bundle ID>`, is installed and has run on the headset (lab
      `README.md:69`). It is built from the lab's own `project.yml` (`:1`, `:20`) by lab `scripts/build_probe.py`.
    - Klepton's **KleptonProbe** in `klepton/spikes/device-probe` has its own unpinned project generator, which takes
      the bundle id from `KLEPTON_BUNDLE_ID` and defaults to `dev.klepton.probe` (`gen_xcodeproj.py:6-7`).
  - M1 uses KleptonProbe under a new bundle id of its own, for example `com.example.airlock.jitprobe`, with its own
    development profile that includes `get-task-allow` and the increased-memory-limit entitlement. It is not the
    existing lab probe: installing KleptonProbe under `<installed probe bundle ID>` would replace AlyxProbe and the
    receipts tied to it. Whether the existing probe's profile has the increased-memory-limit entitlement is not known.
    Never use `<installed Alyx bundle ID>`.
- **Work:**
  - Add probe P14 to `klepton/spikes/device-probe`. P1 to P13 exist; P13 is the ANGLE probe ("vtool'd ANGLE under
    AMFI, and the Metal interop primitive", `Sources/KleptonProbeApp.swift:97`, `Sources/probes.c:415`,
    `Sources/probes.h:9`). P14 checks `CS_DEBUGGED` and requests JIT26 regions of 64, 256 and 640 MiB (the StikJIT
    `brk #0xf00d` protocol). It writes a generated function through the writable view, flushes
    the instruction cache, runs it and checksums the result. It also times a JIT loop against the same loop compiled
    ahead of time, and reads TXM presence from `IODeviceTree:/chosen/memory-map`.
  - Add an "Immersive soak" mode: an ImmersiveSpace with a cleared Compositor Services layer, plus four threads that
    keep regenerating and running JIT code. It records the frame-interval histogram and `os_proc_available_memory`,
    once with the helper attached and once after the debugger detaches. The probe gets the increased-memory-limit
    entitlement.
  - Prepare the pool two ways:
    - **Development only:** Xcode LLDB over the developer strap, with a small `jit26_lldb.py` handler for
      `brk #0xf00d`. The strap is a USB tether meant for development; it never counts toward the pass. Prior art has a
      shorter route that needs no handler of Airlock's own: Apparition's Mac command `apparition jit <bundle> --attach`
      (MIT), with the strap kept as a fallback (PRIOR_ART.md 5.2; saves 2–3 days). After the stopped attempt (above),
      use it first.
    - **The product path, on the headset:** [Apparition](https://github.com/illixion/Apparition) v0.2.0 (MIT), stock
      [StikDebug](https://github.com/StikDebug/StikDebug), or its visionOS port
      ([rebelancap/StikDebug-visionos](https://github.com/rebelancap/StikDebug-visionos)) (both AGPL-3.0), using
      LocalDevVPN (or Apparition's companion on a computer) and a pairing file made on the Mac (PRIOR_ART.md 5.2, M1
      row). Stock StikDebug needs the pool below `0x1000000000` (pool placement, below). All are used as separate apps
      only: the probe and `jit26_lldb.py` reimplement the JIT26 `brk #0xf00d` protocol from its documentation and copy
      no StikDebug code.
    - A user report in Madeira's tracker ([#336](https://github.com/willfaust/Madeira/issues/336), unreproduced; an
      IPA re-signed with a free Apple ID, paired from a Mac) says that on visionOS Madeira's built-in StikJIT and
      in-app pairing do not work, while StikDebug does.
    - **Helper facts from prior art** (PRIOR_ART.md 5.2, M1 rows):
      - **Pool placement: keep the pool below `0x1000000000` (64 GiB), and below 2^40.** Stock StikDebug 3.1.15 and
        StikJIT write page addresses with 9 hex digits, so a pool above 64 GiB is silently never made executable
        (`KERN_CODESIGN_ERROR`), and StikDebug's `universal.js` handles only 40-bit addresses. Airlock's builds have
        extended virtual addressing, so the system may place a pool that high. Only the visionOS fork and Apparition
        write full 64-bit addresses (StikDebug-visionos commit `af8f697`). P14 records the pool's address with each
        request.
      - The visionOS StikDebug fork stops any script after 120 s: the whole pool must be prepared and the debugger
        detached within that time, or use Apparition, which stays attached.
      - Ignore `EXC_BAD_ACCESS`, `EXC_BAD_INSTRUCTION` and `EXC_SOFTWARE` before attaching. Two reports describe
        stalls of about 54 s with a debugger attached, with different fixes. WineVision (PRIOR_ART.md 2.2, one run)
        saw a 54-second startup pause until it ignored `EXC_SOFTWARE` too, before `vAttach`. Madeira
        (FALLOUT4VR.md step 3) measured whole-task stalls of about 54 s with StikDebug alive and fixed them by having
        the runtime take its own thread- and task-level exception ports (an idea only, since that code is GPL).
        WineVision runs on Madeira's runtime, so this may be one problem (inference). The exception test below tries
        both fixes.
      - The setup checklist for players (URL parameters, exactly one StikDebug variant installed, the JIT-link prompt)
        is in PRIOR_ART.md 5.2.
  - Re-run probes P6 and P11 on this headset. The old probe note says "W^X is NOT enforced"
    (`klepton/spikes/device-probe/README.md:63-65`, from a different device), while the runtime treats unsigned pages
    as fatal (`kl_libc.c:2762-2800`). This settles which is true here.
  - Measure seven more things:
    - **Pool timing:** request the pool at launch, before the immersive space opens, and separately mid-session, after
      it opens. Record whether both work. Madeira notes that a debugger flow which detaches before the pool exists
      leaves the app without one ([Madeira docs/JIT.md](https://github.com/willfaust/Madeira/blob/main/docs/JIT.md)).
    - **Tooling setup time:** building and signing StikDebug or Apparition, mounting the Developer Disk Image, making
      the pairing file, installing LocalDevVPN. Write down the hours; every player pays them once.
    - **Memory below 4 GB, for 32-bit games:** Build 98's binary has a 4 GiB `__PAGEZERO` (`otool -l`), so nothing
      can be mapped below 4 GB in that app. WoW64, which runs 32-bit Windows exes, needs mappings below 4 GB
      (inference from how WoW64 works). Link the probe with a small `-pagezero_size` and try a low `mmap`. Only
      32-bit exes need this (Fields of Battle might be one).
    - **Memory cost of the pool:** `os_proc_available_memory` before and after each request.
    - **Network at launch:** launch with Wi-Fi on, with Wi-Fi off and LocalDevVPN already connected, and with no
      network at all. Madeira's docs say LocalDevVPN cannot connect without a network, so the JIT request times out,
      while an already-connected LocalDevVPN keeps working
      ([Madeira docs/JIT.md](https://github.com/willfaust/Madeira/blob/main/docs/JIT.md), "Known gap: no network at
      all").
    - **Exception throughput, for Fallout 4 VR** (`docs/FALLOUT4VR.md` step 3, 2–3 days): thousands of in-process
      SIGSEGV and `brk` traps per second, with the helper attached and after it detaches; record latency and
      correctness. With a debugger attached, host exceptions reach it first, and SteamStub decrypting 46 MB in place
      may be exception-heavy (inference). Try both fixes for the 54-second stalls (above): ignoring `EXC_SOFTWARE`
      before attaching, and the runtime taking its own thread- and task-level exception ports. If the attached mode
      is still slow, "pool prepared, then detach" becomes the required mode for Windows titles.
    - **Hardware memory ordering:** a five-line probe calls `thread_set_x86_64_compat(1)`. The visionOS 27 SDK
      declares it with no availability marking (`mach/mach_traps.h:305`). Expect a refusal; if it works, FEX gets
      hardware x86 memory ordering, a large CPU win for a CPU-bound title like Fallout 4 VR (PRIOR_ART.md 5.2, 5.3).
- **Pass:**
  - checksums pass inside the immersive space for 30 minutes, with the pool prepared on the headset;
  - p95 frame interval near 11.1 ms; no jetsam;
  - code keeps running either after the debugger detaches or with the helper attached for the whole 30 minutes.
    Apparition stays the app's debugger until the app closes
    ([Apparition README](https://github.com/illixion/Apparition)), so detaching is not required. Record which of the
    two held, and the memory and frame cost of each;
  - preparation time on device written down. Apparition reports 305 MiB in about 2 s on device (its README). Its
    author measured 211 s for 320 MiB through LLDB over Wi-Fi
    ([Apparition blog](https://blog.illixion.com/2026/10/building-apparition/));
  - the largest pool obtained is recorded. The provisional floor is 640 MiB, WineVision's size, but WineVision's
    README says that figure comes from a binary patch that cannot be rebuilt from source. The real floor is the
    Wine + FEX + Mono footprint M4 measures: Wine's own ARM64EC PE modules execute from the pool too (Madeira's loader
    runs them through aliases inside its JIT pool, `build/ntdll-unix/loader_ios.c` around lines 2200-2250), on top of
    FEX's translation cache and Mono's generated code. Re-check M1's number against that before M6-F4 (or M6). Prior
    art: WineVision's 640 MiB pool never frees memory and filled up in Fantastic Contraption; Madeira uses 896 MB;
    Playport fits The Witcher 3 in 512 MiB by not copying pure x64 images (PRIOR_ART.md 5.1). For Fallout 4 VR, aim
    for 1 GiB or more, with memory returned when freed, and record what it costs against the process limit of about
    8.2 GB (budgeted to a 7.2 GB ceiling, FALLOUT4VR.md 5.1; PRIOR_ART.md 5.2). Debugger-prepared pages probably count
    against that limit (inference; Madeira marks them "no footprint" to avoid it, PRIOR_ART.md 5.1);
  - when M1 is first answered from WineVision's measurements, the same list applies to them; what they cannot show
    (above) stays open until Airlock's own probe runs.
- **Effort:** 1–2 weeks, plus about 2–4 days of tooling setup (inference), plus 2–3 days for the exception test
  (FALLOUT4VR.md step 3). **Kit rebuild:** no.
- **Risks:** Madeira's Vision Pro proof was an iPad-compatible windowed app. WineVision's immersive result is a single
  report nobody has reproduced. The on-headset path depends on third-party tools that a visionOS update could break.

### D2a. A Steam session spike, beside M1 (for Fallout 4 VR)
- **You get:** a go/no-go answer, within 3–4 weeks, on whether Airlock can hold a real Steam session on the headset
  within your rules. Fallout 4 VR cannot start without one (section 1).
- **Work** (`docs/FALLOUT4VR.md` step 4): run Valve's ARM64 Linux Steam client as threads in a lab build, through
  Klepton's ARM64 Linux path, with no Wine. Alyx's own `libsteam_api` already looks for a client: it reports that no
  Steam is running and tries to `dlopen` `~/.steam/sdkarm64/steamclient.so`, which fails only because no translated
  library and no running client exist (`sessions/20261021-1849/klepton-boot.log:304-307`; `KL_DYLIB_ONLY`). The lab
  already pins the SDK client's hashes, but its service and session environment needs a visionOS adaptation (lab
  `README.md:166-170`).
- **Prior art:** nothing fits your rules (`docs/PRIOR_ART.md` 1.2, 5.3). One lead (inference): myMartek's `kl_lx`
  (MIT, about 88 Linux syscalls) runs a Linux ARM64 program with its own `ld.so` and glibc on the headset, the closest
  existing base for running `steamclient.so` in-process. It refuses fork and exec and does not deliver cross-thread
  signals, which a Steam client may need. NotProton's Darwin port of `lsteamclient` (GPL, read only) shows the loader
  changes option C needs.
- **Pass:** Valve's ARM64 client runs as threads in Airlock's process, signs in on the headset, answers
  `BIsSubscribedApp(611660)`, and Alyx's own `SteamAPI_Init` succeeds.
- **Effort:** 3–4 weeks, go/no-go (inference). **Alyx kit rebuild:** no; a lab build that ships nothing.
- **Needs:** your D2 choice, with option C allowed for the spike (question 3).
- **If it fails:** Fallout 4 VR stops before any M4 spend on it (FALLOUT4VR.md section 7, risk 2). The runtime goes on
  with a fallback title: The Forest, or Borderlands 2 VR if the census finds no SteamStub (FALLOUT4VR.md step 4).

### M2. Library truth and the Windows title census
- **You get:** library labels backed by evidence: Ready, Native ARM64, Android ARM64, Windows (with engine, VR API,
  bitness and Steam DRM shown), or Blocked. No game is labelled "Candidate" just because its oslist says Linux. This
  is the ARM64 check `ROADMAP.md:47-48` already asks for. You also get a written census of the eight Windows games.
- **Work:**
  - New `launcher/Sources/SteamLauncherKit/Apps/BuildScan.swift`. It classifies each depot by the file paths in its
    decrypted manifest. Classify by path because depot 546564 is mixed, so a depot-level osarch check would miss Alyx.
  - New `steamctl vrscan` command, next to `vrinfo` (`launcher/Sources/steamctl/main.swift:67`). It is owner-only and
    fetches manifests, never chunks (`SteamApps.swift:111,119`).
  - Change `Compatibility` in `AirlockShell.swift:7-17` to carry the evidence.
  - Census of the Windows titles: add `--list` to `launcher/Sources/steamctl/Fetch.swift`. Then, with your sign-in,
    run `fetch --include` for only the exe and dll files plus the small text files (`actions.json`,
    `bindings_*.json`). This is not enough to run a game; MT needs its game's full download. A new top-level
    `tools/win_census.py` writes `docs/WINDOWS_TITLES.md` with, per title:
    - **each exe's bitness, read from its PE header.** This is not known today for `TheForestVR.exe` (PICS marks only
      `TheForest32.exe` as 32-bit; the VR entry has no osarch) or for Fields of Battle's `FOB.exe` (PICS osarch empty,
      PCGW "unknown");
    - Mono (`Managed/Assembly-CSharp.dll`) or IL2CPP (`GameAssembly.dll`);
    - `openvr_api.dll` or `openxr_loader.dll`, and the version;
    - which Direct3D the game uses (`d3d11.dll` imports and Unity's player settings), because Fields of Battle's D3D11
      is inferred from its store requirements only;
    - `steam_api64.dll`, and whether there is a SteamStub `.bind` section;
    - whether the depot ships an action manifest (`actions.json`) with skeleton actions, and Touch or Knuckles binding
      files. This settles two inferences: that Deadly Hunter VR uses legacy input (PICS lists no action manifest for
      it), and that The Forest and The Lab read finger tracking. The Lab's Steam-listed bindings are Workshop URLs,
      which the shim cannot fetch;
    - whether any part of The Lab ships as a separate exe (Robot Repair is a separate Source 2 engine per PCGW);
    - the Steam Cloud rules each title uses (PICS `ufs`), for the saves work in M6-F4, M6, M7 and M9;
    - the PICS Steam Frame rating.
  - Re-run the census for Phasmophobia after its Unity 6 update, scheduled for November 2026
    ([patch notes v0.19.1.0, 2026-10-07](https://store.steampowered.com/news/app/739630)). Unity 6 could change its
    graphics API or scripting backend.
  - **Fallout 4 VR and Borderlands 2 VR first.** Fallout 4 VR gets the exe-only slice in `docs/FALLOUT4VR.md` step 1
    (2–4 days on top of M2): all of depot 611662 (the exe, 66 MB), the DLLs and small text files from 611661, and the
    manifests of the redist depots 228984 and 228990. It records the exe's SHA-256 against the public packed hash
    (which confirms SteamStub's `.bind` section without decoding anything), whether the PE header allows relocation
    (if not, Wine must map the image at exactly `0x140000000`), the imports, the `IVR*` interface strings and
    `openvr_api.dll`'s version. For Borderlands 2 VR (app 991260) it answers the two questions that decide whether it
    could be the proving title, if you approve one, or must wait for D2b: SteamStub or not, and action manifest or
    legacy input (FALLOUT4VR.md section 9).
  - Triage on the Mac with tools you already have (GPTK and CrossOver are used here as tools only):
    - **Fallout 4 VR first** (FALLOUT4VR.md step 2): the game in CrossOver 26.3 with Valve's Windows Steam client in
      the bottle. It records whether the stub decrypts under Wine, whether it insists on a relaunch through Steam,
      network calls, DLLs, and audio with GStreamer disabled. It waits for your answer to question 14 and needs about
      30 GB on an external drive, the same full download as MT.
    - **The Forest second, as the fallback:** its flat exe under CrossOver 26.3 with DXMT and Steam closed. This shows
      whether it starts without Steam and whether D3D11 on Metal renders correctly. It needs The Forest's full download
      (about 6 GB).
- **Effort:** 1–3 weeks. **Kit rebuild:** no (launcher files are globbed at `gen_xcodeproj.py:307-310`;
  SteamLauncherKit is a local package).
- **Risks:** retired apps (Fields of Battle, SNOW) may not hand out manifest codes any more. The census downloads
  executables from your own account, which needs a few GB of disk; Fallout 4 VR's triage adds about 30 GB on an
  external drive, and The Forest's fallback download about 6 GB.

### M3. Hands 2: one hands path for every game (Swift only)
- **You get:** in any game, hands and PS VR2 Sense controllers can be mixed per hand. The launcher gets per-game hand
  settings (handedness, trigger source, assists on or off) and a gesture cheat sheet generated from the profile and the
  game's own action names.
- **Work:** see sections 4.2 and 4.5.
  - Today hands-only mode returns before Sense buttons are polled (`KleptonControllers.swift:2403-2406`), so the
    controllers are ignored. The other path gives hands only a grip and a pinch trigger, with zero velocity.
  - Fold Sense merging into `updateBareHands`.
  - Publish joints whenever a hand is hand-driven, and call `kl_hand_frame_reset` (never publish nil) when a controller
    takes over that hand. An invalid published frame zeroes that hand's controls in the shim: it returns early when
    the frame state is below zero (`klvr_platform_klepton.c:692`).
  - Add a generic point-and-pinch locomotion mode (hold stick north, using the index ray as aim).
  - Add the action-coverage report for any game.
- **Effort:** 3–4 weeks. **Kit rebuild:** no.
- **Risks:** the virtual-stick fist collides with a full-fist grab in grab-heavy games, so it needs a per-profile off
  switch.

### MT. Mac-side track: Fallout 4 VR on the Mac with Airlock's VR bridge (FALLOUT4VR.md step 5; parallel)
- **You get:** `Fallout4VR.exe` running on the Mac under Wine, with Valve's Windows Steam client in the bottle, talking
  to Airlock's OpenVR shim through the vrclient bridge, months before the headset runtime exists. It moves the bridge
  and interface-coverage risks of M5 and M6-F4 off the critical path (inference), and it measures what this title
  needs: the name-screen keyboard, the controller scheme by function, input per UI mode, haptics, time scaling at low
  frame rates, and peak memory, which is a hard gate before any M4 spend on this title (`docs/FALLOUT4VR.md` step 5).
- **Which game:** Fallout 4 VR, if you allow Valve's Windows Steam client in the CrossOver bottle for triage
  (question 14). If you say no, MT runs on a DRM-free title instead, in this order: Deadly Hunter VR, probably a
  legacy-input title like Fallout 4 VR (inferred, M7), if the census finds no SteamStub on it (FALLOUT4VR.md step 2);
  otherwise The Forest. Fallout 4 VR's own triage then waits until D2a passes.
- **Needs:** a full download on the Mac: Fallout 4 VR (27.2 GB, on an external drive, FALLOUT4VR.md step 2), or for a
  fallback Deadly Hunter VR (about 2.65 GB) or The Forest (app 242760, about 6 GB), both with `steamctl fetch` without
  `--include`. The M2 census files are not enough.
- **Work:**
  - Use CrossOver 26.3 with DXMT, already on this Mac. Its Wine is x86_64 under Rosetta, so the bridge's unix side
    and klvr have to load into an x86_64 process. [monofunc/wineopenxr](https://github.com/monofunc/wineopenxr) uses
    that shape for OpenXR on CrossOver: a PE half in Wine and an x86_64 host half under Rosetta (licence not checked).
  - Run klvr in its host mode: the head is fixed, both controllers are connected and held still, and Submit copies
    nothing (`klvr_platform_klepton.c:34-45`). That mode has run Alyx on the Mac many times, but only inside the full
    Klepton host build (`m_alyx`; 83 logs in lab `out/host-engine-replay-20261012/logs`).
  - **First, a spike (1–2 weeks): an x86_64 build of klvr's host mode. It is unproven.** Host mode is in
    `klvr_platform_klepton.c`, which includes `kl_ovrp.h`, `kl_hand_frame.h`, `kl_vulkan.h` and
    `diag/kl_hla_aim.h` (`:21-24`). It needs `kl_hand_frame.c`, `kl_ovrp.c` and `kl_env.c`, the same set
    `klepton/Makefile:399-415` compiles for the `t_hand_pose_*` host tests. MT builds that set, plus klvr, for x86_64.
    The existing `libklvr_openvr_null.dylib` cannot stand in: it links the null test platform
    (`klepton/runtime/openvr/Makefile:1-3, 26, 39-47`), has no host mode, and is arm64 only (`lipo -archs`).
    `klepton/BUILDING.md:3-4` says Klepton has no x86_64 path, and `kl_ovrp` comes with ARM64 assembly
    (`runtime/xr/kl_ovrp_sret.S`), so the build may need stubs.
  - If the spike fails, two fallbacks (both inferences): a small IPC hop, where the x86_64 unix side forwards each
    call over a socket or shared memory to an ARM64 process running klvr's host mode; or an ARM64 Wine on the Mac
    (MacNeutron, MIT and free, or CrossOver Preview ARM64; ARM64EC with FEX, no Rosetta). PRIOR_ART.md 5.2 proposes
    that ARM64 Wine from the start, in place of CrossOver 26.3: its unix side is arm64, so klvr loads natively, the
    x86_64 spike disappears and MT saves 1–2 weeks. Not adopted yet. Re-estimate MT if the spike fails.
  - Set up the prefix the way M5 will: `openvrpaths.vrpath` and `C:\vrclient` (see M5).
  - Record which IVR interfaces and methods the game asks for (FnTable requests, `NOT IMPLEMENTED` lines); what it does
    at level loads given the shim gaps (M5b); and the D3D11 texture hand-off, checked with a debug readback because host
    mode copies nothing. For Fallout 4 VR, add FALLOUT4VR.md step 5's list (above). For a fallback title, also record
    whether it starts with Steam closed and whether its action manifest and Touch binding load.
- **Limits:** no real hand input on the Mac (host mode holds the controllers still); Mac frame rates say nothing about
  the headset; CrossOver is a tool here and nothing from it ships.
- **Effort:** 4–7 weeks: 3–5 weeks for the track plus the 1–2 week x86_64 spike (inference). **Kit rebuild:** no; it
  lives in the winlab worktree (create the worktree at the start of this track; its kit build still waits for M4a).

### M4a. Lab app shell, in its own worktree (only if M1 passes)
- **You get:** an empty immersive lab app, for example `com.example.airlock.winlab`, with Airlock's compositor,
  controllers, the whole hands stack and the `kl_app` lifecycle, built from a separate git worktree that compiles its
  own runtime.
- **Why it is needed:** the pinned `gen_xcodeproj.py` compiles the Airlock launcher only for Linux targets
  (`:298-299`), drops ANGLE only for Linux (`:136-137`), and refuses to generate without ANGLE (`:813-818`). The
  runtime target table `kl_target_table.h` is pinned and has no PE row. The lab app still needs `KleptonCompositor`,
  `KleptonControllers` and the hands stack, because hands travel through `kl_ovrp` and `kl_hand_frame` inside the app.
- **Why its own worktree:** the Alyx build checks pins only in the checkout named in the lab's lock (`REPO`, which is
  the main checkout; `build_glovebox_hands.py:21, 94-97`). A worktree at another path can change pinned files
  (klvr's app key, `KLVR_REPORT_GAME_HZ`, overlays, events) and build its own runtime without touching the Alyx build.
  M5 to M7 are then free of the Alyx-only shim behaviour, and M8 becomes a merge.
- **Work:** a lab row in the unpinned `klepton/visionos/targets.py`, which generates `kl_target_table.h` (in the
  worktree that file may change), or a hand-written Xcode project; a lab branch in the unpinned
  `klepton/visionos/Sources/kl_app.c`; its own bundle id; its own kit build.
- **Effort:** 2–4 weeks. **Alyx kit rebuild:** no.
- **Open question to settle here:** can translated frameworks sit in subfolders of `Frameworks/` (for example
  `Frameworks/<target>/libmain.framework`) and still pass code signing and installd? Nobody has checked. Test it in the
  probe app. If it fails, the fallback is prefix-mangled framework names, which needs a change to the pinned
  `kl_image.c` (it resolves translated libraries by basename in one `KL_DYLIB_DIR`, `kl_image.c:852-882`).

### M4. Airlock Windows Runtime runs x86 code on the headset (only if M1 passes)
- **You get:** the winlab app runs three test programs under the JIT gate:
  - x64 CoreMark against native arm64 CoreMark, which gives the real translation slowdown on this headset;
  - an x64 Mono C# benchmark, which tests the Unity-Mono case The Forest most likely depends on (Mono is inferred
    until the M2 census reads its files). **M6 with The Forest cannot start until it passes;**
  - a D3D11 spinning cube through DXMT, and through DXVK-macOS only as a check of the fallback (M5).
- **For Fallout 4 VR** (`docs/FALLOUT4VR.md` step 6): an x64 multithreaded C++ test under FEX's memory-ordering modes
  in place of the Mono gate, an AVX/AVX2 check, a tessellation pass in the cube (DXMT v0.74 or later), WMA decoding for
  its xWMA dialogue (row below), a check that FEX's code cache covers the stub-decrypted `.text`, and a no-op desktop
  mirror Present.
- **Work items:**

| Item | What | Why | Estimate |
|---|---|---|---|
| Sources and toolchains | A new top-level `windows/` folder with a `sources.lock.json` for Wine, FEX, DXMT and llvm-mingw; LLVM 15 for visionOS | Outside the kit pin; DXMT needs LLVM 15 exactly | 1 wk |
| Wine in one process | Wine built for ARM64EC with WoW64. wineserver runs as a thread; CreateProcess starts a thread instead of a process | visionOS apps cannot start processes | 4–5 wk |
| Wine system processes and the prefix | `services`, `winedevice` and `explorer` run as pseudo-process threads. Create the prefix (`wineboot`) on the device, or build it on the Mac and ship it as data | Wine expects these processes; the prefix holds the registry and the user folders | 1–2 wk |
| Unix-side packaging | `ntdll.so`, `win32u.so`, DXMT's unix side and vrclient's unixlib become signed frameworks or are linked statically. Replace Proton's `dlopen` of `libvulkan.so.1` and `vrclient.so` with direct links to `kl_vulkan` and klvr | visionOS cannot load unsigned `.so` files. Proton's unixlib opens both by path ([Proton](https://github.com/ValveSoftware/Proton/blob/proton_11.0/vrclient_x64/unixlib.cpp) `vrclient_x64/unixlib.cpp:29-30, :303, :316-317`) | 2–3 wk |
| FEX in the JIT pool | FEX (MIT) from upstream in Airlock's own fork (never upstreamed). Its code buffer and Wine's executable allocations come from the JIT26 pool | Upstream FEX accepts only Linux and Windows hosts: its CMake refuses others, and the maintainers closed Mac support as not planned ([#5046](https://github.com/FEX-Emu/FEX/issues/5046)). MIT Darwin ports exist: Madeira's fork at `ac555dd8` (before 2026-08-28) and MacNeutron's patches (`docs/PRIOR_ART.md` 2.3, 5.1) | 3–4 wk |
| ARM64EC x18 patcher | A new load-time patcher for ARM64EC PE code as it is mapped into the pool: Wine's DLLs, FEX's PE build, the PE sides of DXMT and vrclient, and FEX's generated code. TEB reads move off x18 onto TPIDRRO_EL0 | ARM64EC uses x18 as the TEB pointer and Darwin clears x18 (`docs/HOW-IT-WORKS.md:13`). `kl_x18` is an offline relinker for ELF and cannot do this. Madeira's equivalent, `ios_jit_patch_x18` in `build/ntdll-unix/virtual_ios.c`, carries Wine's LGPL header, so it is usable with D1 (PRIOR_ART.md 4.2, 5.1) | 2–3 wk |
| A visionOS display driver | A Wine display driver that gives DXMT a surface on visionOS | `winemac.drv` is AppKit-only, and DXMT needs APIs from `winemac.so` ([DXMT wiki](https://github.com/3Shain/dxmt/wiki/Device-System-Runtime-Specifications)). Madeira's `wineios.c` is only a 688-byte stub; its display work is `IOSDisplayShim.m` (GPL, about 11 KB, to be rewritten) plus `win32u-unix/driver_ios.c` (LGPL header, usable with D1) (PRIOR_ART.md 5.1) | 3–4 wk |
| DXMT port | DXMT (LGPL) in Airlock's own fork for visionOS (never upstreamed). It carries LLVM 15 to compile DXBC shaders to Metal on the device; that output is GPU code, not CPU code | Upstream supports macOS 14+ only | 3–4 wk |
| Audio output | A Wine audio unixlib (mmdevapi) on Klepton's existing audio path (`runtime/media/kl_audio.c`, `KleptonAudio.swift`) | The visionOS 27.0 SDK's CoreAudio framework has no `AudioHardware.h` (checked in `XROS27.0.sdk`), so `winecoreaudio`'s device code cannot build unchanged (inference). Madeira's iOS build ships `audio_null_ios.c` | 2–3 wk |
| WMA decoding (Fallout 4 VR) | An LGPL decoder object on FFmpeg's `wmav2` under the CLSID Wine's XAudio2 asks for, or a port of GStreamer's iOS release with `gst-libav` | Wine's builtin XAudio2 decodes xWMA through winegstreamer, which a one-process visionOS Wine lacks, so dialogue would be silent (inference). A yes to question 17 removes this row (`docs/FALLOUT4VR.md` section 2, Audio; step 6) | 2–4 wk |
| Test programs | CoreMark x64 and arm64, the Mono benchmark, the D3D11 cube | The measurements above | 1 wk |

- Use the visionOS Simulator for the development loop (it has no code-signing enforcement) and the device for JIT,
  performance and memory.
- **Effort:** about 22–30 weeks built from upstream, plus 2–4 weeks of WMA decoding for Fallout 4 VR. Madeira needed
  about 7 months (repo created 2026-03-07, v0.1.3 on 2026-10-03) for the non-VR iPhone and iPad case. **Alyx kit
  rebuild:** no.
- **The D1 saving, now read file by file** (`docs/PRIOR_ART.md` 4.2, 5.2, 5.4; inference, low confidence). D1 would
  allow Madeira's `madeira-lgpl` Wine fork, its LGPL-headed iOS Wine files at the pinned commits, and its FEX and DXMT
  changes from before 2026-08-28 (section 5). With D1, M4a + M4 drop from 24–34 weeks to about 12–19 (M4 alone to
  about 10–15). Without D1, M4a + M4 take about 17–24 weeks, because FEX, DXMT, the toolchain and audio still have
  non-Madeira starting points: upstream FEX-2610 or later with MacNeutron's MIT patches, utmapp/dxmt `8b9d334` or
  later with WineVision's LGPL patches, and UTM's LLVM 15 recipe (PRIOR_ART.md 5.2, M4 rows).
- **Risks:**
  - This is the biggest milestone, and the item estimates are inferences.
  - WineVision's immersive result runs on Madeira's runtime (its README credits Madeira as the foundation). Its Wine is
    Madeira's LGPL branch; the GPL part is Madeira's `app/` bridges, which its runtime plugin links (PRIOR_ART.md 2.2,
    5.1). So it shows the stack can work, its plugin is not reusable, and its MIT and LGPL parts (the DXMT patches,
    the VR frame bridge, the OpenXR DLL, the test scene) are.
  - FEX and DXMT refuse AI-written contributions, so Airlock carries its own forks permanently. They are never
    upstreamed, but they are not secret: an LGPL fork (Wine, DXMT) is published with any build given to others
    (PRIOR_ART.md 4.3).
  - Mono running inside FEX may hit the store-to-generated-code fault that is still open for Madeira
    ([#123](https://github.com/willfaust/Madeira/issues/123): Unity/Mono games die on the first write into RWX
    memory). If the Mono benchmark fails, the Unity Mono titles wait for a fix.
  - Disk: about 60 GB of toolchain against a full disk (999 MiB free at 23:10 on 2026-10-21; section 2, Disk).

### M5. Hands in a Windows VR test scene
- **You get:** a small MIT-licensed x64 D3D11 VR app running on the headset. It draws your 31-bone hands and shows
  trigger, grip, A/B, stick and haptics. That proves the whole chain: x86 code, Wine, D3D11 on Metal, OpenVR, Airlock
  hands. It also measures game frame time and gesture-to-action delay against Alyx's 22 ms.
- **Prior art: the graphics hand-off is already solved twice** (`docs/PRIOR_ART.md` 1.3, 2.2, 2.6, 5.2). WineVision
  VR moves D3D11 eye frames from DXMT into a Compositor Services scene on the headset, and MacVapoR hands DXMT's
  existing shared textures to native code on the Mac without changing DXMT. The hand-off bullets below now start from
  those; the effort drops from 4–6 weeks to about 2–4 (inference, PRIOR_ART.md 5.2).
- **Work:**
  - Start the test scene from WineVision's `visionos-windows-vr/Examples/vr-smoke/main.c`, an MIT D3D11 OpenVR cube
    (PRIOR_ART.md 2.2, 5.2).
  - Fork Proton's `vrclient_x64` (Valve, BSD-3). Its Windows side runs as x64 under FEX first, ARM64EC later. It
    already handles FnTable requests, which the shim refuses.
  - Prefix setup, as Proton's launch script does it ([`proton`](https://github.com/ValveSoftware/Proton/blob/proton_11.0/proton),
    fetched copy: `setup_openvr_paths` at `:357-398` and the copy at `:1151`): put `vrclient_x64.dll` in `C:\vrclient\bin`, and write `openvrpaths.vrpath` under the prefix user's
    `AppData\Local\openvr\` with `C:\vrclient\` as the runtime. `openvr_api.dll` finds its runtime through that file,
    and Unity's VR startup checks for a runtime before it calls `VR_Init` (inference).
  - **Graphics hand-off, first light: MacVapoR's method, no DXMT change.** Inside `vrclient`'s D3D11 Submit, copy the
    eye texture into a keyed-mutex shared texture on the game's own DXMT device, and hand its `MTLTexture` and
    `MTLSharedEvent` to klvr in the same process (PRIOR_ART.md 2.6, 5.2). MacVapoR publishes them by a private Mach
    bootstrap name and opens them with private Metal initialisers; in one visionOS process Airlock passes the objects
    directly instead. It costs one blit per eye. The patch it builds on, NotProton's `crossover.patch`, is BSD-3 per
    its author's NOTICE in a GPL repo; ask her before copying it verbatim (PRIOR_ART.md 4.3).
  - **Graphics hand-off, performance path:** replace Proton's DXVK hand-off with a DXMT interface that returns the eye
    `MTLTexture` and an `MTLSharedEvent`. Upstream DXMT closed a similar PR (#213) under its AI policy, so this lives in
    the fork. Start from WineVision's D3D11 VR frame bridge, patch `0004` (LGPL), with its MIT headers and the
    xatophilip fork's 6-slot queue (upstream's 3-slot queue drops unfinished frames; PRIOR_ART.md 2.2, 5.2). The unix
    side imports the `MTLTexture` as a `VkImage` through `VK_EXT_metal_objects` (which `kl_vulkan` already uses,
    `kl_vulkan.c:910`) and submits it as Vulkan.
  - **Graphics hand-off, fallback only: DXVK-macOS 1.10.x on MoltenVK.** It was planned as first light; with the two
    DXMT hand-offs above, PRIOR_ART.md 5.1 and 5.2 propose skipping it. Keep it only if neither works. For Fallout 4
    VR too, first light is the MacVapoR-style DXMT hand-off above. This replaces `docs/FALLOUT4VR.md` step 9 and its
    section 1 item 3, which still name DXVK-macOS as first light, per PRIOR_ART.md 5.1 (row `FALLOUT4VR.md:248-253`).
    FALLOUT4VR.md still needs that edit.
    - For: Proton's vrclient D3D11 submit path uses `IDXGIVkInteropSurface` unchanged (`vrclient_x64/vrcompositor_manual.c:67`),
      and DXVK produces Vulkan images, the only texture type the shim's Submit accepts (`klvr_compositor.cpp:457-460`).
      That avoids the DXMT interop fork, the `MTLTexture`-to-`VkImage` import and LLVM 15 on the device. DXVK is zlib
      licensed. [DXVK-macOS v1.10.3](https://github.com/Gcenx/DXVK-macOS/releases) needs only a Vulkan 1.1 driver,
      unlike DXVK 3.x ([DXVK wiki, Driver support](https://github.com/doitsujin/dxvk/wiki/Driver-support), "DXVK
      1.10.3" section).
    - Against: upstream MoltenVK has no geometry shaders or stream-out (utmapp/MoltenVK adds them, PRIOR_ART.md 5.1);
      DXVK-macOS is an old branch (last release May 2023, repacked July 2024); and it is likely slower (inference).
      VeRantyx measured Alyx at about 30 fps under Wine with DXVK on MoltenVK on an M1 Max, against 60 fps with its own direct D3D11-to-Metal translator (not DXMT;
      [VeRantyx README](https://github.com/Ag3497120/VeRantyx)). That path also replaces Wine with VeRantyx's own
      runtime, so the gap is not DXVK's alone. DXMT is also a direct path, so it stays the performance path
      (inference).
  - The unix side is an adapter over klvr's exported `VR_InitInternal2` and `VR_GetGenericInterface`.
  - Budget for the wiring: the lab app links `libklalyx.a` together with `kl_ovrp`, `kl_vulkan` and the frame clock,
    and creates its Vulkan device through `kl_vulkan`. Run with `KLVR_REPORT_GAME_HZ=0`, or change that default in
    winlab's own runtime.
- **Effort:** 4–6 weeks; about 2–4 starting from the hand-offs above (inference, PRIOR_ART.md 5.2). **Alyx kit
  rebuild:** no.
- **Risks:** the DXMT texture hand-off costs one GPU copy. Both prior hand-offs come from single authors and are
  largely AI-written; WineVision's runs on the headset are self-reported (PRIOR_ART.md 2.2, 2.6).

### M5b. OpenVR shim gaps that Unity titles hit (in the winlab worktree)
- **Why:** the SteamVR Unity plugin's level loading and fade code uses the skybox override, overlays and compositor
  events. With today's shim (gaps listed in section 2), The Lab and The Forest would likely show frozen or black frames
  during loads, and controller models may be invisible (inference; MT checks it on the Mac first if it falls back to
  The Forest).
- **Work:** draw the skybox override during loads; draw overlays used as loading screens; a real event queue and the
  pause signals; `IVRSettings` answers; render models only if a game needs them.
- **Effort:** 2–4 weeks (inference), overlapping M5. **Alyx kit rebuild:** no. These are pinned klvr files, so they
  reach the shipping app only with K1 (M8). Until then the shipping app cannot promise them.
- Fallout 4 VR's own gaps (SteamVR keyboard, HMD identity, reported display rate, slower cadences, haptic hold) are its
  shim pack, `docs/FALLOUT4VR.md` step 10, built the same way in winlab. The Lab also needs quad overlays and a fix
  for a 32-bit haptic-duration overflow, on which WineVision's run of it failed (`docs/PRIOR_ART.md` 2.2, 5.2).

### M6. Runtime proving title (optional, if you approve it): The Forest VR or Borderlands 2 VR
- **Only with your yes** (question 3; `docs/PRIOR_ART.md` 5.3, 5.5 item 2). If you do not approve a proving title, M6
  is skipped and M5 leads straight to M6-F4 (FALLOUT4VR.md 4.1). The work below then serves a fallback title if D2a
  fails (FALLOUT4VR.md step 4), and otherwise The Forest after Fallout 4 VR (section 1).
- **Which title** (section 1): The Forest VR, as written below, if it starts with Steam closed; or Borderlands 2 VR
  (app 991260), if the census finds no SteamStub on it and it starts with Steam closed. For Borderlands 2 VR the Mono
  precondition and the Mono work drop out, and its controls come from Touch emulation against its own bindings or
  legacy state, because its Knuckles binding is a Workshop URL the shim cannot fetch (`docs/FALLOUT4VR.md` section 9).
  Fallout 4 VR, the first planned Windows title, has its own milestone, M6-F4, below.
- **You get:** `TheForestVR.exe` (app 242760, about 6 GB) downloads on the headset from your account and runs
  single-player with Steam closed (PCGW lists the Steam copy as DRM-free). Hands drive the game's own Touch bindings,
  real finger tracking reaches its skeletal input if it has one (likely, since V1.12 added Index controller support;
  the census checks), and audio plays. **The frame rate is unknown until measured;** expect translation stutter the
  first time you play. Every launch needs the JIT helper on the headset.
- **Precondition:** M4's x64 Mono benchmark passes (correct results, no fault like Madeira #123) and its slowdown is
  recorded.
- **Work:**
  - A GameProfile for 242760. Windows PE files are data here, so Steam updates need no Mac retranslation.
  - Handle Mono's code generation under FEX: stores into guest code pages must invalidate FEX's translation cache.
  - **Saves and Cloud.** The Forest syncs its cloud saves through the Steam API: PICS has no Auto-Cloud rules for it
    (its `ufs` holds only a file count and a 1 GB quota), and PCGW lists its Steam saves under
    `userdata\<uid>\242760\remote`. With Steam closed, its saves stay in the prefix under `LocalLow\SKS\TheForest`
    (PCGW) and are protected only by the backup rule below. Two options:
    - accept local-only saves plus the backup (the default);
    - download the app's cloud files with SteamLauncherKit and place them where the game reads them. That needs a test
      of which copy the game prefers when Steam is closed (inference), and it is download only: cloud uploads are off
      today (`LauncherModel.swift:406`).
    Syncing them back to the cloud needs a Steam session in the game (D2). The root-token work belongs to Deadly Hunter
    VR (M7) and Phasmophobia (M9), not The Forest.
  - **Backup.** Keep the prefix's save folders in the device's iCloud backup. Today `backupKeeps` lists only Alyx paths
    (`launcher/App/AlyxLauncher/LauncherModel.swift:127-131`), so everything else in Documents is excluded.
  - Performance pass: render size, per-title FEX settings, a persisted DXMT shader cache, Alyx's foveation and
    reprojection.
  - `packages/theforest/hands.json`.
  - Make the scorecard read klvr action and frame logs.
- **Exit, a measured gate:**
  - a 20-minute session that includes chopping, building, a fight, the inventory and the journal;
  - game frame time median and p95, the display rate, the heat state and memory, all logged. The display must not drop
    from 90 to 45 Hz during the 20 minutes (the boot log's "DISPLAY RATE CHANGED" line); no jetsam;
  - a scorecard compared against a Sense-controller session of the same game;
  - the frame-rate bar you set in question 5. If The Forest misses it, it stays in the lab app.
- **Effort:** 4–8 weeks. **Alyx kit rebuild:** no.
- **Risks:**
  - Performance is the biggest unknown. The only on-headset result for translated x86 VR is WineVision's Moss: Book
    II at 24 to 29 new game fps at 1888×1792 per eye ([WineVision README](https://github.com/HudsonMCox/WineVisionVR)).
    Its diagnosis note gives about 24.4 game frames per second at that size, 440 to 480% CPU and about 4.3 GB of memory
    ([docs/windows-vr-input-quality-diagnosis.md](https://github.com/HudsonMCox/WineVisionVR/blob/main/docs/windows-vr-input-quality-diagnosis.md)).
    The Forest is probably Unity Mono (inferred until the census), so FEX would also translate Mono's own JIT output.
    Valve rated The Lab and Phasmophobia Unsupported for graphics performance on Steam Frame (PICS), a different GPU.
    That is weak evidence about GPU load and none about CPU translation on the M2. Native Alyx manages 44.8 fps
    median at Balanced (`HANDS_GOAL.md:43`), and visionOS dropped a GPU-heavy controller session to 45 Hz after about
    11 minutes (`HANDS_GOAL.md:45-48`).
  - Memory: about 8.2 GB (budgeted to a 7.2 GB ceiling, FALLOUT4VR.md 5.1) has to fit Wine, the JIT pool, Mono and
    the game.

### D2b. The Steam session for Windows games (after M4; Fallout 4 VR first)
- **You get:** SteamStub and Steamworks get real answers from Valve's own code on the headset, so `Fallout4VR.exe`
  decrypts and starts. Titles parked for want of Steam (M7) and Phasmophobia (M9) reuse it.
- **Work** (`docs/FALLOUT4VR.md` step 8, option C): Proton's `lsteamclient` as the game's `steamclient64.dll`, bridged
  to the in-process Linux client from D2a; `steam_helper`'s duties done in-process (Steam's registry keys with the
  app's own pid, the shared-memory lock and IPC events, hidden Steam windows, config files); and the client's
  app-launch path turned from a process spawn, which visionOS forbids, into an in-process start of the Windows runtime.
- **Effort:** about 12–26 weeks after D2a (inference), and unbounded until D2a passes. It needs Wine in one process, so
  it can start inside M4. **Alyx kit rebuild:** no (winlab).
- **Risks:** making the in-process client believe it launched 611660 may itself need undocumented client interfaces,
  the same objection FALLOUT4VR.md raises against option A. `lsteamclient` is under the Steamworks SDK licence
  (section 5). If no option works within your rules, Fallout 4 VR stops here (FALLOUT4VR.md section 7, risk 2).

### M6-F4. Fallout 4 VR playable with hands (the first planned Windows title)
- **You get:** `Fallout4VR.exe` (app 611660, about 27 GB) downloaded on the headset from your account, started through
  D2b's Steam session, and played with hands driving its legacy Touch input. The game reads buttons and sticks, no
  finger data, so "Alyx-quality hands" here means Alyx-quality gestures, not Alyx's responsiveness at 10–20 game fps
  (`docs/FALLOUT4VR.md` section 1, Hands). The plan is `docs/FALLOUT4VR.md`.
- **Before it** (FALLOUT4VR.md 4.1): the exe-only census (M2); the Mac triage and MT on this title, with its
  peak-memory gate (steps 2 and 5); M1's exception test; D2a; M4 with WMA decoding; the memory tier (step 7, 3–6
  weeks); D2b; M5; the Fallout 4 VR shim pack (step 10: SteamVR keyboard, HMD identity, events, the reported display
  rate and its floor, 30 and 22.5 fps cadences, haptic hold; 3–7 weeks, shipping with K1); and its hands (step 11, 4–6
  weeks, any time after M0 and M3).
- **Exit:** FALLOUT4VR.md step 12's measured gate: one 20-minute session from naming a new character to a save and
  reload, logged per benchmark scene on a first and a second run (median, p95, p99, maximum, stalls over 100 ms, game
  time against wall time, display rate, heat, peak memory, gesture latency, no jetsam), scored against a Sense session,
  and held to your bar from question 5. If it misses, it stays in the winlab app.
- **Effort:** 6–12 weeks for this step; about 13 to 23 months of calendar time in all, or 18 to 32 months of one
  developer's effort, counted from today with M1 included, if M1 and D2a pass (FALLOUT4VR.md 4.1, inference; the
  basis is in section 1). **Alyx kit rebuild:** no; the shim pack reaches the shipping app with K1.
- **Risks:** FALLOUT4VR.md section 7. The largest are the Steam session, memory, CPU speed and heat. Shader stalls under
  FEX and DXMT may also exceed 2 s on first play, and one user report says the system kills an app whose immersive
  layer shows no new frame for over 2 s, so the compositor must keep presenting during stalls (PRIOR_ART.md 5.2, 5.3;
  inference).

### M7. Deadly Hunter VR and The Lab
- **You get:** the two free OpenVR titles running with hands, if the census shows no SteamStub and they start with Steam
  closed. Otherwise they wait for D2b.
- **Work:**
  - Deadly Hunter VR probably uses legacy input (inferred: PICS lists no action manifest for it, while it does for
    The Forest; the M2 census looks for `actions.json` or SteamVR binding files in its depot). If so, it gets the shim's
    Touch-layout `GetControllerState`: buttons only, no fingers.
  - Deadly Hunter VR's saves use Auto-Cloud: PICS rules with the roots `WinAppDataLocalLow` and `WinAppDataLocal` and
    the path `Xiamen Leiting/Deadly Hunter/{64BitSteamID}`. Map both root tokens into the Wine prefix's user folders
    through `GameProfile.cloudRoots` (`GameProfile.swift:12-14`), and add `{64BitSteamID}` substitution to cloud rule
    paths; SteamLauncherKit does neither today (section 2). Cloud uploads stay off until you turn them on
    (`LauncherModel.swift:406`).
  - The Lab (`TheLab/win64/TheLab.exe` per PICS): use the binding files shipped in the depot (a Linux user report
    mentions `TheLab_Data/StreamingAssets/SteamVR/bindings_rift.json`). Its saves live under
    `AppData\LocalLow\Valve\TheLab` and it has no Steam Cloud (PCGW), so only the backup rule applies.
  - Robot Repair (Source 2) is a separate exe (inference from PCGW's engine split: Unity for the hub and Secret Shop,
    Source 2 for Robot Repair). It would run as a Wine thread, since the app cannot start processes. Whether any other
    part is a separate exe is checked in the M2 census file list.
- **Effort:** 4–8 weeks, plus D2b for any title that needs Steam running. **Alyx kit rebuild:** no.
- **Risks:** both titles list Steam DRM. Valve rated The Lab Unsupported for graphics performance on Steam Frame (PICS),
  a different GPU. That is weak evidence about GPU load and none about CPU translation on the M2. That Steam Frame runs
  x86 Proton through FEX is an inference; PICS names only a runtime (`proton-experimental-arm64` for The Lab).

### M8. Kit rebuild K1: one app, and the runtime changes your games need
- **You get:** one Airlock app. Windows titles show as "Windows (needs JIT helper)". Alyx launches exactly as before
  and never needs JIT. The klvr changes proven in winlab land in the shipping app.
- **Work, batched into one kit rebuild (what the games in the original sample need, plus two legal/hygiene items and two Alyx fixes):**
  - a `KL_GUEST_PE` row in the target table, and `gen_xcodeproj.py` embeds the Windows runtime;
  - a per-target `KL_DYLIB_DIR` subfolder (in the unpinned `kl_app.c:473`), subject to the nested-framework question in
    M4a. The per-target `android-files` root (`kl_app.c:276`) moves to the APK/OpenXR hands track, since none of your
    games needs it;
  - Swift sets `KL_TARGET` before `kl_app_configure`, and the Alyx prewarm is skipped unless Alyx is chosen
    (`KleptonAlyxLauncher.swift:184-199`; configure runs once per process, so switching games means a relaunch);
  - per-game install roots, backup lists and lab checkpoint scopes;
  - the OpenVR hands items from section 4.5: the routes table, the app key from the game, a synthesized minimal Touch
    binding, trigger and grip touch;
  - M5b's skybox, overlay, event and render-model work;
  - the Fallout 4 VR shim pack proven in winlab (`docs/FALLOUT4VR.md` step 10), a required K1 item: K1 follows M6-F4
    (FALLOUT4VR.md step 13). If Fallout 4 VR stops at D2 (FALLOUT4VR.md risk 2), K1 follows the fallback title's M6
    instead and leaves the pack out. Question 7 asks whether K1 should come sooner, after an approved proving title;
  - hygiene (legal): `kl_ovrplat`'s entitlement answer fails closed (`kl_ovrplat.c:72-83, 539-543`);
  - hygiene (legal): remove the `glovebox-reports.vercel.app` endpoint that `engine/gb/build.py:318` writes;
  - **Alyx fixes from AVP Play's Klepton fork (MIT)** (`docs/PRIOR_ART.md` 2.7, 5.2): myMartek's
    `runtime/gfx/kl_vk_eyefix.c`, which fixes Alyx's eye flash in all six `vr_eyeball` shaders by shape (Airlock
    patches one, SHA-1 `47da31f1`), and the foveation of Vulkan eye passes from Klepton upstream PR #9 with myMartek's
    `kl_mtl_foveate.m` and `kl_reproject.h` refinements. Both touch pinned files (`kl_vulkan.c`, `kl_reproject.h`), so
    they go into the next Alyx kit rebuild, which in this roadmap is K1; if an Alyx kit rebuild happens earlier, they
    go into that one. Keep the MIT notice rows (`THIRD_PARTY_NOTICES.md`, `licenses/`; PRIOR_ART.md 4.1). The same
    fork's SteamCloudKit fixes (`localSettled`, busy-upload restart, `batchLedger`, retry on "too many pending") touch
    only the unpinned launcher, so they can be backported in any build.
- **Not in K1:** `XR_EXT_hand_tracking`, the extra OpenXR controller profiles, the OVRPlugin touch fixes, the
  per-target `android-files` root and the xash/hl1 gating. None of the games in the original sample needs them: Phasmophobia uses
  OpenXR, probably without hand tracking (inferred; PICS shows only `openxrsupport`), The Forest and The Lab most
  likely use OpenVR skeletal input (inferred; the census checks), Fallout 4 VR uses OpenVR legacy input
  (FALLOUT4VR.md section 2), Borderlands 2 VR uses OpenVR, and no Quest/OVRPlugin title is in the original sample. They
  move to the later "APK/OpenXR hands" track (K3).
- **Effort:** 3–5 weeks. **Kit rebuild:** yes, K1. Keep the `GLOVEBOX_BUNDLE_ID` override so the bundle id never
  changes.
- **Risks:** any packaging mistake endangers the container that holds 72 GB and your saves. The lab's preservation
  receipts are mandatory.

### M9. Phasmophobia (stretch), on D2b's Steam session
- **You get:** Phasmophobia (OpenXR, 44.7 GB) reaching its lobby and a single-player investigation, with emulated-Touch
  hands and voice. Titles parked in M7 come back once D2b exists.
- **Work:**
  - Decision D2. The Steam session itself is now built earlier, in D2a and D2b, for Fallout 4 VR; M9 reuses it. The
    effort below stays, because most of it was Phasmophobia, OpenXR, microphone and Photon work
    (`docs/FALLOUT4VR.md` step 8).
  - A Windows OpenXR runtime DLL that forwards to `kl_openxr`. WineVision's MIT `wvr_openxr.dll` is a
    licence-compatible reference (PRIOR_ART.md 5.2).
  - Register it as the prefix's active OpenXR runtime: `HKLM\Software\Khronos\OpenXR\1` value `ActiveRuntime` pointing
    at the runtime's JSON manifest ([OpenXR loader spec](https://registry.khronos.org/OpenXR/specs/1.0/loader.html)).
    Proton copies its `wineopenxr64.json` into `C:\openxr` (`proton:1160`) for the same purpose.
  - `kl_openxr` changes Phasmophobia needs, in winlab first: a first-true log line per action for the scorecard, and a
    real aim ray for menus.
  - Saves: Phasmophobia's Auto-Cloud rules use the root `WinAppDataLocalLow` and the path `Kinetic Games\Phasmophobia`
    (PICS). Map that root into the Wine prefix through `GameProfile.cloudRoots`, as M7 does for Deadly Hunter VR.
  - Microphone capture through a Wine capture unixlib on Klepton's microphone path (`KleptonMic.swift`).
  - Photon networking.
  - Re-check the census after the Unity 6 update.
- **Effort:** 8–16 weeks. **Kit rebuild:** yes, K2: a second Alyx-app kit rebuild after K1, which lands the
  `kl_openxr` changes above in the shipping app.
- **Risks:** Valve's Deck test says single-player needs internet. The game also needs Photon and Steam authentication.
  Valve rated it Unsupported for graphics performance on Steam Frame (PICS, recommended runtime `proton-stable`), a
  different GPU; that says little about the M2. Saves live under `AppData\LocalLow\Kinetic Games\Phasmophobia`
  (PCGW).

### M10. Faster starts, fewer hitches
- Keep FEX's disk cache per game, keyed by PE hash. Compile recorded code maps offline with FEXOfflineCompiler in an
  arm64 Linux VM on the Mac. Pre-warm DXMT pipelines from a recorded session, the way Alyx replays `demo.foz`. This
  still needs JIT memory: FEX patches relocations into cached code when it loads it (FEXCore `CodeCache.cpp`,
  `LoadCache` and `ApplyCodeRelocations`).

### Side tracks (whenever they pay off)
- **Alyx Workshop campaigns.** Gate this on the Mac first: run `m_alyx --run` with an addon under `game/hlvr_addons` and
  `ISteamUGC` NULL, and check that the Addons menu mounts it. SteamLauncherKit has no Workshop code today, so this needs
  new PublishedFile calls. About 2–4 weeks, no kit rebuild if the gate passes.
- **APK/OpenXR hands track** (after K1; only when a title that needs it is added). `XR_EXT_hand_tracking` (opt-in),
  `hand_interaction_ext` with its `*_ready_ext` inputs, `XR_FB_hand_tracking_aim`, `valve/index_controller` and
  `khr/simple_controller` decode rows, the OVRPlugin touch and near-touch fix, OVRPlugin hand structures, a per-target
  `android-files` root (`kl_app.c:276`), and gating the xash/hl1 console hooks by target. Details in section 4.5. Needs
  a kit rebuild of its own (K3).
- **Steam Android depots.** Only if you own or buy a VR game whose Steam build includes an Android depot. Needs ANGLE
  (about 20 GiB) and a kit rebuild. No Android Steamworks layer exists, and the one Steam Frame APK upstream tried
  (VRChat) was abandoned. Open Brush (Apache-2.0, a GitHub release, not Steam) could serve as a `kl_openxr` test bench
  in a separate app, if you accept it as an exception to LEGAL.md.
- **A generic Linux ARM64 lane** (games as data, boot spec, `m_linux`). Worth building only when a real ARM64 Linux
  SteamVR game appears; none is known besides Alyx.

### If M1 fails
Say it plainly: there is no known way today to run the eight Windows games on this headset with this OS. Switch to the
native lane:
- games as data (`packages/<id>/package.json` plus `hands.json`);
- Alyx Workshop content;
- Steam Android depots if you choose to buy;
- the generic Linux lane once a candidate exists.

Re-run the M1 probe on each new visionOS release.

**The research option, costed.** An ahead-of-time translator that turns a game's x86 code into signed ARM64 code on
the Mac, the way `klepton-ld` turns ARM64 Linux libraries into signed frameworks. It is unsolved, not impossible:
- FEXOfflineCompiler can target ARM64EC since [FEX-2607](https://github.com/FEX-Emu/FEX/releases/tag/FEX-2607), but
  FEX's cache loader patches relocations into the code bytes when it loads them (FEXCore `CodeCache.cpp`, `LoadCache`
  and `ApplyCodeRelocations`). Signed code cannot be patched, so the cache would need position-fixed code or an
  indirection table.
- Code the translator did not see ahead of time needs an interpreter fallback.
- Wine's own ARM64EC PE modules also run from JIT memory today. Without a JIT they would have to become signed Mach-O
  frameworks too, a PE counterpart of `klepton-ld` (inference).
- IL2CPP titles come first, because their code is all in `GameAssembly.dll`. Mono titles (The Forest probably is one;
  the census confirms) generate code while running, so that code would go through an x86 interpreter, which is slow
  (inference). The M2 census says
  which of your games are IL2CPP.
- For scale: VeRantyx's own JIT-based x86 translator reached 1.3 to 3.1 times Rosetta's time on its kernels
  ([VXRuntime/TRANSLATOR.md](https://github.com/Ag3497120/VeRantyx/blob/main/VXRuntime/TRANSLATOR.md)). VeRantyx is
  a Mac-and-streaming project, cited here only for that measurement. An AOT translator is harder.
- Cost: months to a research prototype for one IL2CPP title, and plausibly years to something general (inference).

---

## 4. Hand tracking in every game

### 4.1 The idea
Every game Airlock can run already reads a controller, and Airlock already presents one controller to all three game
APIs through a single path. Swift publishes Oculus Touch buttons, analog values, pose and velocity into `kl_ovrp`
(`KleptonControllers.swift:2231, 2323-2325`):
- OVRPlugin guests read that state directly.
- `kl_openxr` decodes it for the Touch, Valve Frame and Pico profiles (`kl_openxr.c:2950-3118`).
- The OpenVR shim turns it into controller components and evaluates the game's own bindings against them
  (`klvr_platform_klepton.c:684-750`, `klvr_input.cpp:1298-1336`).

Separately, ARKit joints go into `kl_hand_frame`, and the shim already turns them into SteamVR's 31-bone hand.

So the design has four parts:
- **Real fingers wherever an API can carry them.** OpenVR skeletal input is on by default, because it is additive and
  games that do not read it ignore it. OpenXR hand tracking comes later and is opt-in per game, because advertising it
  can switch a game into a hands-only mode that has no buttons.
- **Touch emulation as the fallback that is always present.** Each game's own bindings decide what a gesture does, so
  no per-game code is needed.
- **Tuning as data.** Thresholds, the gesture table, assists, grip and aim offsets and API modes move into
  `packages/<id>/hands.json`. Alyx becomes profile #1, with its behaviour unchanged.
- **Measurement.** Each game is scored against a Sense-controller session of the same game.

Much of what makes Alyx feel good is already generic code that runs on this path: the pose filter, velocities, the
throw assist (100% of peak in Build 97, against 19% for the bare hand) and the curl trigger. The gun-curl recognizer
(22 ms from curl to shot) and the aim hold (0.6° median gun turn) contain no game logic; only their wiring is Alyx-only.
Those two figures were measured in Alyx with the optical-fire and aim helpers on (the optical-fire bits,
`KleptonHandGestures.swift:84-85`; the hands-only fire policy; the `kl_hla_aim` hook into the game's aim,
`kl_hla_aim.c:204`; Build 97 hands session, `HANDS_GOAL.md:35-36`). What a plain trigger delivers in another game is
unknown until Session B (a lower bound) and M5.

### 4.2 Layers

| Layer | What it is | Where | Pinned? |
|---|---|---|---|
| L0 Sense | ARKit HandTrackingProvider; 25 joints written into SteamVR bone slots 1–25 | `KleptonCompositor.swift:444-449`, `KleptonTrackedHand.swift` | No |
| L1 Recognize | Pinches, grip latch, virtual stick, Pew gun curl, aim hold, pose filter, motion, throw assist, flick, teleport point | `KleptonHandGestures.swift`, `KleptonPewPew.swift`, `KleptonHandPoseFilter.swift`, `KleptonTeleportGesture.swift` | No |
| L2 Compose | One Touch controller per hand, built by applying the active profile to the recognizers | `KleptonControllers.updateBareHands` | No |
| L3 Transport | `kl_ovrp_set_controller_input`, `kl_ovrp_set_hand_motion_context_at`, `kl_hand_frame_publish_reference` | `runtime/xr/kl_ovrp.c`, `kl_hand_frame.c` | Yes (changes go to winlab first, ship in K1) |
| L4 Doors | OpenVR shim (proven on device in Alyx); OpenXR runtime (implemented and host-tested with `t_xrinput` and `t_xrspace`) and OVRPlugin (implemented); neither of those two has run on device in this fork | `runtime/openvr`, `runtime/xr` | Yes |
| L5 Helpers | Alyx-only code: optical fire, native point-teleport, slide priority, pistol support, Lua observers. Opt-in by name in a profile. | `#if KL_ALYX_LAUNCHER` blocks, `klvr_input.cpp` Alyx action names, `kl_hla_*`, `packages/alyx/defaults/hand-*.lua` | Mixed |
| L6 Profiles and scorecard | `packages/<id>/hands.json`, generated Swift, `tools/session_scorecard.py` | unpinned | No |

### 4.3 Default gesture set (the `_default` profile)

| Gesture | Maps to | Notes |
|---|---|---|
| Thumb–index pinch (25 mm closed, 50 mm open, 60 ms dwell, must reopen to re-arm) | Index trigger, both hands | Proven in Alyx (use, glove lock, grab). visionOS reserves the palm-up index pinch for its own menu, and the app can neither block nor detect it (`KleptonHandGestures.swift:108-112`). |
| Gun curl (gun posture, index curls) | Index trigger on the weapon hand, as an ordinary trigger, with aim hold on the published pose | **Off** in `_default`, on in shooter profiles. Alyx: 22 ms curl to shot, 0.6° turn, no false shots. Weapon hand = the game's `SetDominantHand` on OpenVR when available, otherwise your handedness setting. |
| Middle, ring and little fingers curled (80 ms grace for a hidden finger) | Grip | Release feeds the throw assist: the fastest velocity of the last 200 ms, held for 100 ms, when the peak is at least 1.2 m/s. On by default; profiles turn it off for climbing or rhythm games. |
| Thumb–ring pinch | A (right) / X (left) | Proven in Alyx (eject, health). |
| Thumb–middle pinch | B (right) / Y (left) | Proven in Alyx (reload). Slide priority is the Alyx helper. |
| Left thumb–little pinch | Menu | Opens Alyx's menu. |
| Right thumb–little pinch, held (150 ms grace) | Right stick click | Alyx's weapon selector (15 switches in Build 97). Other games use whatever their Touch binding puts there. |
| Fist with the thumb on the curled index; thumb slides | Thumbstick plus stick touch (2.5 cm full deflection, 20% deadzone, 100 ms arming) | Built, not yet verified in play. Profiles can turn it off per hand. |
| Thumb to open palm | Stick click | Hard for the cameras to see; kept as a fallback only. |
| Off-hand point plus thumb–middle pinch | Generic: hold the stick north, with the index ray as aim. Alyx: native point-teleport helper | Generic mode arrives in M3. The Alyx version needs hooks pinned to one libserver build. |
| Hand pose | Grip pose (middle metacarpal frame, 4 cm along the hilt, filtered), aim pose, linear and angular velocity | Grip rotation and offset and the aim pitch are per-profile values, because each game's controller model differs. |
| Finger joints | OpenVR skeletal input (exists); OpenXR `XR_EXT_hand_tracking` (later APK/OpenXR hands track, opt-in) | Real fingers for skeletal-input games such as The Forest and The Lab (inferred; untested). |
| Index resting, thumb hovering | Capacitive touch and near-touch | **Off** until each API's encoding is fixed: OpenVR trigger and grip touch in K1, OVRPlugin in the later track. See 4.5. |
| None | System button | visionOS owns it; the Digital Crown leaves the app and Resume returns. |

### 4.4 Per-game profiles as data
**Format:** JSON, `schema: 1`, layered: `_default`, then the package profile, then a developer override, then your
launcher choices.

```json
{
  "schema": 1, "id": "theforest", "base": "_default",
  "match": { "steamApp": [242760] },
  "doors": { "openvr": { "controllerType": "oculus_touch", "bindingFile": null, "skeleton": "full", "reportGameHz": false },
             "openxr": { "hands": "off", "gripPitchDeg": null, "aimPitchDeg": null } },
  "weaponHand": "game",
  "hands": { "right": { "trigger": ["pinch"], "stick": "thumbOnIndex" }, "left": { "trigger": ["pinch"] } },
  "thresholds": { "pinchClosedMm": 25, "pinchOpenMm": 50, "dwellMs": 60, "stickRangeM": 0.025, "deadzone": 0.2 },
  "assists": { "throw": { "windowS": 0.2, "holdS": 0.1, "minPeak": 1.2 }, "aimHold": false, "derivedTouches": false },
  "helpers": [],
  "routes": null,
  "scorecard": { "rows": {}, "baseline": null },
  "evidence": "coverage report + session ids that set each value"
}
```

What each field means:
- `schema`: the format version. `id`: the profile's name. `base`: the profile it builds on.
- `match`: which games use it (Steam app ids).
- `doors.openvr`: how klvr presents the hands to an OpenVR game: the controller type, an optional binding file, how
  much skeleton to send, and whether to report the game's own frame rate.
- `doors.openxr`: for OpenXR games: whether hand tracking is offered, and grip and aim pitch offsets in degrees.
- `weaponHand`: which hand holds the gun. `"game"` asks the game (OpenVR `SetDominantHand`); otherwise the profile's
  value or your handedness setting.
- `hands`: per hand, which gestures press the trigger and whether the virtual stick is on.
- `thresholds`: pinch distances (closed and open), dwell time, the virtual stick's range and deadzone.
- `assists`: the throw assist's window, hold time and minimum peak speed; aim hold; derived capacitive touches.
- `helpers`: named game-specific helpers to turn on (empty for most games).
- `routes`: an optional table that sends gestures to named game actions (OpenVR, K1).
- `scorecard`: which rows to score and which controller session is the baseline.
- `evidence`: where each value came from.

- **Where it lives:** `packages/<id>/hands.json` is the source. The top-level `tools/gen_hands_profiles.py` compiles it
  into `launcher/App/AlyxLauncher/HandsProfiles.generated.swift`. That folder is globbed into the app
  (`gen_xcodeproj.py:307-310`), so no kit rebuild is needed. Wrap the generated file in `#if KL_ALYX_LAUNCHER`, because
  the same folder also builds the standalone preview app (`launcher/App/project.yml:17`), which does not have the
  profile type. The `KleptonHandsProfile` type goes inside the existing `KleptonHandGestures.swift`, because a new
  Sources file would edit the pinned Swift list.
- **When it applies:** two hooks, both after `kl_app_configure` and before `kl_app_boot` (`KleptonApp.swift:840`,
  inside its `#if KL_ALYX_LAUNCHER` block):
  - A new per-game hook next to `AirlockInput.applyToGame`, which always runs, in controller sessions too. It sets the
    profile and the door settings the runtime already reads (`KLVR_CONTROLLER_TYPE`, `KLVR_BINDING_FILE`,
    `KLVR_REPORT_GAME_HZ`, `KL_XR_GRIP_PITCH`, `KL_XR_AIM_PITCH`), then logs
    `[hands] profile=<id> sha=<hash> helpers=<list>`. These settings matter with controllers as well.
  - The existing `AirlockInput.applyToGame` (`Controllers.swift:74`) keeps the hands-only switches (`KL_HAND_ROT_*`,
    `KL_HAND_POS_*`, helper names) behind its existing guard: it returns at once unless hands are available and the
    input choice is committed (`Controllers.swift:75`).
  - Both run only in launcher builds; targets without the launcher will need their own delivery path later.
- **Constraint: nothing may read the hand tuning before Play.** `KLHandTune.shared` (`KleptonControllers.swift:208`) is
  a Swift static, initialized lazily on first use, and it reads `KL_HAND_ROT` and `KL_HAND_POS` once. Its first use is
  `tuned` (`:767`), called from `gripPose` (`:857`, `:909`), which runs only from the per-frame hand updates
  (`:2206`, `:2429`). That is why setting those variables in `applyToGame` works today. Any new code path that touches
  `KLHandTune` before Play would freeze the old values for the whole session.
- **Developer override:** `Documents/hand-profiles/<id>.json` allows A/B testing between sessions without a rebuild.
- **Who writes it:** tools write a draft and a person finishes it.
  - For OpenVR games, a coverage report runs every gesture against the game's own `actions.json` and bindings. It lists
    the actions each gesture reaches, the actions no gesture can reach, and whether skeleton actions exist.
  - For OpenXR games, a probe log shows which interaction profiles the game suggests.
  - If nothing is unreachable, the game ships with `_default` and no file.
  - A file appears only to fix a gap the scorecard measured: retune thresholds first, and add a helper only as a last
    resort, with a written reason.
  - You change only the launcher's short list: handedness, trigger source, assists, virtual stick.

### 4.5 How each path gets hands

**OpenVR shim** (Alyx now; Windows OpenVR titles through the M5 bridge)
- Skeleton is on by default. Buttons come from Touch emulation evaluated against the game's own manifest and default
  binding (fallback order at `klvr_input.cpp:1300-1327`). Legacy-input games get the Touch-layout `GetControllerState`.
- Changes to pinned files, developed in the winlab worktree and shipped in K1 (M8):
  - a **routes table** (`KLVR_HAND_ROUTES`, read from the profile) replaces the hard-coded Alyx action names
    (`klvr_input.cpp:475, 516, 604-612, 831-836, 851, 918, 956-969, 1329-1336`); Alyx's profile ships today's routes as
    data;
  - the app key comes from the game (`klvr_misc.cpp:174`);
  - a minimal Touch binding is synthesized from the manifest when no controller type matches, so hands are never dead;
  - trigger and grip touch are mapped into `KLVR_TOUCH_TRIGGER/GRIP`; today only face and stick touches are mapped
    (`klvr_platform_klepton.c:729-731`);
  - the shim logs time spent at Partial versus Full skeleton tracking.
- The coverage report is built by extending `klepton/runtime/openvr/tests/test_hand_bindings.cpp` in place (the tests
  folder is not pinned). Today it takes two arguments, an `actions.json` and a gesture TSV that
  `klepton/tests/hand_gestures.swift` writes, and hard-codes Alyx's action names (`test_hand_bindings.cpp:15, 45-56,
  75`). The change replaces that hard-coded map with one read from the profile or bindings. Its build rule in the
  pinned `openvr/Makefile:52` stays as it is.

**OpenXR runtime** (Phasmophobia through the M9 bridge; APK guests later)
- Touch, Valve Frame and Pico profiles are implemented and host-tested (`t_xrinput`, `t_xrspace`), but have never run
  on device in this fork.
- For Phasmophobia, in M9: a first-true log line per action for the scorecard, and a real aim ray for menus.
- In the later APK/OpenXR hands track:
  - `valve/index_controller` and `khr/simple_controller` decode rows;
  - `XR_EXT_hand_tracking`, opt-in through `KL_XR_HANDS=off|joints|joints+profile`;
  - `hand_interaction_ext`, including its `*_ready_ext` inputs so a resting hand does not fire, and
    `XR_FB_hand_tracking_aim`.
- How the joints are built for `XR_EXT_hand_tracking`:
  - `kl_hand_frame` slots 1–25 already match `XrHandJointEXT` 1–25: SteamVR bone order, wrist, thumb, then four
    fingers (`kl_hand_frame.h:1-3`). Derive PALM (joint 0) at the middle metacarpal.
  - `kl_hand_frame` already carries a floor-space position and an XYZW quaternion per joint (`kl_hand_frame.h:3,
    10-11`). Apply a separate ARKit-to-OpenXR joint basis conversion to those world-space quaternions, then express the
    result in the requested `XrSpace`.
  - Do **not** reuse `klvr_skeleton.cpp`'s retarget: it produces SteamVR bone-local (parent-relative) frames in
    SteamVR's own axis convention, which is not what `XR_EXT_hand_tracking` reports. Do not derive orientations from
    positions either.
  - Extrapolate to the requested time from `kl_hand_frame`'s own timestamped history, not from the filtered,
    aim-held, throw-assisted grip velocity.
  - Check every axis convention against the
    [Khronos text for XR_EXT_hand_tracking](https://registry.khronos.org/OpenXR/specs/1.0/html/xrspec.html#XR_EXT_hand_tracking).
- Host gate: a new `tests/t_xrhands.c` in the style of `t_xrinput`.

**OVRPlugin** (Quest Unity/UE4 guests; none in the original sample)
- Touch emulation stays; in principle every Swift improvement reaches these guests with no native change. The
  OVRPlugin path has never run on device in this fork, and a non-Linux target cannot be generated without ANGLE
  (section 2).
- In the later APK/OpenXR hands track:
  - Capacitive bits are wrong today: Klepton's button-layout touch word is copied into `Touches` and `NearTouches`
    (`kl_ovrp.c:3293, 4036-4048`). OVRPlugin's own RawTouch and RawNearTouch layouts appear to differ (inferred).
    Verify against guest metadata (`klepton/tools/ovrp_abi.py`, `klepton/tools/vrc_metadata.py`) before encoding derived
    touches.
  - Gate the xash/hl1 console hooks on the shared input path (`kl_ovrp.c:3315-3361`) by target.
  - Hand-tracking structures (`GetHandState2`, `GetSkeleton2/3`, refused at `kl_ovrp.c:6787-6868`) come last, per
    title. Their layouts would come from each title's IL2CPP metadata, or from Meta's SDK after a licence check.

**Windows titles**
- They need no new hand code. OpenVR titles reach the shim through the vrclient bridge; Phasmophobia reaches
  `kl_openxr` through the M9 OpenXR DLL. They get the generic layer, not Alyx's helpers.
- Do not use OpenComposite or xrizer (both GPL); klvr already fills that role.

**Native work batching:** the pinned hands items your games need (routes table, app key, minimal binding, trigger and
grip touch) are developed in the winlab worktree from M4a onwards, proven there with real Windows games, and land in
the shipping app with K1 (M8). Do not merge them into the Alyx build branch earlier, or `build_glovebox_hands.py` will
refuse to build. Items that help none of the games in the original sample wait for the APK/OpenXR hands track (K3).

### 4.6 The scorecard
`tools/session_scorecard.py` works the way it does now (`HANDS_GOAL.md`): one controller session of a game sets that
game's baseline, and every hands session is scored against it. Changes:
- **Header:** profile id and hash, helpers, input mode, preset. It refuses to compare sessions from different profile
  hashes.
- **Generic section for any game:**
  - presses and holds per component and hand, from a new periodic uncapped `[hands] summary` line (the `[input]` log
    stops after 400 transitions);
  - trigger edges and reasons;
  - `[shot]` curl-to-shot and gun turn (the log line moves out of the `#if`);
  - `[throw]` handed speed against raw peak; `[flick]`; tracking-loss frames;
  - skeleton Full versus Partial.
- **False-press proxies:** presses shorter than 60 ms, and presses within 150 ms of a tracking interruption.
- **Action coverage:** OpenVR from the shim's first-press lines (`klvr_input.cpp:978`); OpenXR from the new first-true
  lines; OVRPlugin by component only.
- **Game events:** Alyx keeps its KLPLAY adapter; other games start without one.
- **Frame and heat lines** for the M6-F4 and M6 gates: game frame time, display rate changes, heat state.
- **Rows** come from the profile's `rows` instead of the hard-coded Alyx list (`session_scorecard.py:30-48`).
- **Acceptance:** a profile change ships only if no row regresses and the false-press proxies do not rise. Never trade
  a false shot for a faster one.

---

## 5. Legal and platform constraints

**Legal** (a reading of public terms, not legal advice)
- Every game file comes from your own Steam account (`docs/LEGAL.md`). Never copy game files from another machine
  (`docs/ROADMAP.md:40-42`).
- No DRM bypass: no SteamStub unpacking, no Steam emulators, no patched game DLLs. SNOW's archive.org DLL "fix" is
  therefore excluded.
- `ROADMAP.md:40-41` also bans Madeira's code, driving Valve's Windows Steam client, and "launchers that skip Steam's
  launch path". Questions 2 (D1), 3 (D2) and 4 in section 8 ask how each applies here.
- Quest builds from Meta's store are out. `kl_ovrplat.c` answers Meta's entitlement check with "yes" and checks nothing;
  K1 (M8) makes it fail closed.
- GPTK and D3DMetal: use only to develop, test or evaluate games (2A(i)), no modification or derivative works (2D),
  x86_64 macOS only (section 2 says where the licence text was checked). They are used only as Mac-side tools.
- Licences:
  - **Can be used:** Wine (LGPL-2.1+); DXMT (LGPL-2.1+ after v0.80, which was the last MIT release,
    [v0.80 notes](https://github.com/3Shain/dxmt/releases/tag/v0.80)); DXVK-macOS (zlib); FEX (MIT); Proton
    `vrclient_x64` (BSD-3); WineVision VR's own code (MIT; its Steam client part is GPL and stays out, and six of its
    own files carry SPDX GPL-3.0-or-later, `docs/PRIOR_ART.md` 2.2, 4.3); Apparition (MIT).
  - **Usable only with D1:** Madeira's `madeira-lgpl` Wine fork (LGPL-2.1+), only if D1 is yes (question 2) and the
    author confirms in writing; see "Madeira, file by file" below. Until then `ROADMAP.md:40` bans it with the rest of
    Madeira's code.
  - **Used as a separate app only:** StikDebug and its visionOS port StikDebug-visionos
    ([AGPL-3.0](https://github.com/rebelancap/StikDebug-visionos)). Reimplement the JIT26 `brk #0xf00d` protocol from
    its documentation; do not copy its code or its JIT script into the probe or `jit26_lldb.py`.
  - **Cannot be copied:** Madeira's `app/` folder (GPL-3.0+ with the Madeira Converter Exception); its `build/` files
    marked GPL or carrying no header (treat those as GPL); its FEX and DXMT fork changes made after 2026-08-28; Madeira
    Dock and `madeira-d3d12`; OpenComposite and xrizer (GPL). This corrects the earlier "everything under `build/`" and
    "its FEX and DXMT fork changes" (PRIOR_ART.md 4.2, 5.1).
  - **Madeira, file by file** (PRIOR_ART.md 4.2, 5.1). Madeira's own notices contradict each other (two say its Wine
    changes are LGPL, two say GPL), so a file is usable only when its header and its history both allow it, and only
    after Will Faust confirms in writing. That is question D1, now with a concrete list:
    - **The Wine fork**, [willfaust/wine](https://github.com/willfaust/wine) branch
      [`madeira-lgpl`](https://github.com/willfaust/wine/tree/madeira-lgpl), is LGPL-2.1+ by Madeira's own licence
      table ([README, Licensing](https://github.com/willfaust/Madeira#licensing)). This page first said it "saves
      little by itself"; in fact it is wine-11.4 plus 130 commits that cover the ARM64EC-on-Darwin loader work (import
      binding, EC exception dispatch, thread suspend through Mach, TLS slots, x64 setjmp unwinding). Select that
      branch: the default branch, `ios-build`, was converted to GPL.
    - **28 of the 76 `build/*-unix` files** in the GPL main repo carry Wine's LGPL header, among them
      `ntdll-unix/virtual_ios.c` (the ARM64EC x18 patcher `ios_jit_patch_x18`), `signal_arm64_ios.c`, `loader_ios.c`,
      `process_ios.c`, `thread_ios.c`, `server_ios.c` and `win32u-unix/driver_ios.c`
      ([listing](https://github.com/willfaust/Madeira/tree/main/build)). With D1 they are usable only at commits
      pinned before other contributors arrived: `ntdll-unix`, `wineserver` and `crypto-unix` at `8c050d0`
      (2026-09-25), `win32u-unix` at `c8f6f27` (2026-09-24). `audio_null_ios.c` and `wineserver/main_ios.c` have no
      header and count as GPL.
    - **FEX and DXMT forks:** FEX commits before 2026-08-28 (snapshot `ac555dd8`) are MIT by the author's licence
      file; DXMT `ios-port` up to `59c1739` is MIT, branched before upstream DXMT became LGPL. Later commits are GPL.
  - WineVision's immersive runtime is Madeira's, fetched at build time. Its Wine is Madeira's LGPL branch (at
    `48f9764`); the GPL part is Madeira's `app/` bridges, which its runtime plugin links. So its plugin cannot be
    reused, while its MIT files and LGPL DXMT patches can (M4, M5, M9; PRIOR_ART.md 2.2, 5.1).
  - Proton's `lsteamclient` (D2 option C) is under Valve's Steamworks SDK licence, not an open-source licence: it
    allows use only to develop software for Steamworks
    ([lsteamclient/LICENSE](https://github.com/ValveSoftware/Proton/blob/proton_11.0/lsteamclient/LICENSE)). Whether
    Airlock may use it is part of D2 option C.
  - LGPL parts (Wine, DXMT) must ship so that they can be relinked. Players do not build Airlock from source: they get
    a prebuilt runtime kit, and their Mac only translates their game and signs (`engine/kit/build-kit.sh:2-5`). The kit
    is already linked on the player's Mac, so ship the LGPL libraries as separate objects or archives together with
    their source, or build them on the player's Mac. This is a reading, not legal advice.
- FEX and DXMT refuse AI-written contributions ([FEX CONTRIBUTING.md](https://github.com/FEX-Emu/FEX/blob/main/CONTRIBUTING.md),
  [DXMT CONTRIBUTING.md](https://github.com/3Shain/dxmt/blob/main/CONTRIBUTING.md)), so Airlock's changes to them live
  in its own forks and are never upstreamed. That does not make them secret: an LGPL fork (Wine, DXMT) is still
  published with any build given to others (`docs/PRIOR_ART.md` 4.3).
- Remove the Glovebox report endpoint (`engine/gb/build.py:318`) to keep the rule that nothing is sent to Glovebox
  servers.
- Nobody has checked whether Valve's or developers' terms allow running a Steam Frame Android build on other hardware.
  Check before shipping any Android depot title.

**Platform**
- visionOS runs only code signed into the app. Debugger-prepared JIT26 regions are the one exception: a debugger
  prepares them before use, and with Apparition attached the app can ask for more while it runs
  ([Apparition README](https://github.com/illixion/Apparition)).
  Airlock is already developer-signed through Xcode by each player, so this changes nothing about distribution. What
  it adds is a JIT helper on the headset at every launch of a Windows game. The helper runs on the headset (StikDebug
  or Apparition); a cable is never part of playing. Alyx must never depend on it.
- Every Windows launch needs LocalDevVPN connected, or Apparition's companion running on a computer it can reach.
  LocalDevVPN cannot connect without a network, though one that is already connected keeps working
  ([Madeira docs/JIT.md](https://github.com/willfaust/Madeira/blob/main/docs/JIT.md)). In practice that means Wi-Fi
  at launch; a launch with no network at all, and LocalDevVPN not already connected, fails. This is not streaming,
  but Windows games cannot be started fully offline. M1 measures it.
- There is no Rosetta, and no hardware x86 memory-ordering mode is available to apps (inference), so ordering must be
  emulated in software.
- Apps cannot start other processes. Wine, its system processes and any child exe (such as The Lab's Robot Repair,
  probably) all run as threads.
- The app's address space starts with a 4 GiB `__PAGEZERO` (Build 98, `otool -l`). 32-bit Windows exes need memory
  below 4 GB, so they need M1's low-memory check to pass.
- The visionOS SDK has no CoreAudio HAL header (`AudioHardware.h` is absent from `XROS27.0.sdk`), so Wine's macOS audio
  driver cannot be used as is; audio is its own M4 item.
- MoltenVK v1.4.2 lacks `VK_EXT_transform_feedback` and `VK_EXT_depth_clip_enable`, so DXVK 3.x and vkd3d-proton are
  out for now, not for good: utmapp/MoltenVK (Apache-2.0) adds geometry shaders and transform feedback and ships in
  UTM's visionOS IPA, and Mesa's KosmicKrisp with Playport's patches runs current DXVK and vkd3d-proton on iPhone,
  though its geometry shaders and stream output have never run on a GPU (`docs/PRIOR_ART.md` 2, 3.3, 5.1). A Vulkan
  route is a later option, not a current one. DXVK-macOS 1.10.x needs only a Vulkan 1.1 driver
  ([DXVK wiki, Driver support](https://github.com/doitsujin/dxvk/wiki/Driver-support), "DXVK 1.10.3" section) and
  stays possible as a fallback (M5). DXMT (D3D11 on Metal) is the main layer. Seven of the eight Windows games are
  known D3D11 (PCGW), Fallout 4 VR and Borderlands 2 VR among them. Fields of Battle is inferred from its store
  requirements only. The Forest also has a D3D9 path (`-force-d3d9`, PCGW); keep it on D3D11 for DXMT. The M2 census
  confirms, and Phasmophobia's Unity 6 move may change its API.
- Memory is about 8.2 GB under the increased-memory-limit entitlement (budgeted to a 7.2 GB ceiling, FALLOUT4VR.md
  5.1). The GPU is the M2's. Heat throttles the display to
  45 Hz in longer GPU-heavy sessions.
- One target per process (configure runs once); switching games means a relaunch. Translated libraries are found by
  basename in a single folder (`kl_image.c:852-882`), so several engines in one app need per-target subfolders, which
  is an open question (M4a).
- Any non-Linux target needs ANGLE to build (`gen_xcodeproj.py:137, 813-818`).
- Bundle id fixed. Kit pin of 242 files. The disk is full (999 MiB free at 23:10 on 2026-10-21, most likely after
  macOS staged an OS update; section 2, Disk), so no lab build runs until space is freed, and the external SSD or a
  cleanup is needed before Fallout 4 VR's Mac triage in M2 (FALLOUT4VR.md step 2, risk 12), and in any case before MT
  and M4.

---

## 6. First milestone (M0), concretely

**Goal:** the full gesture set builds without Alyx, Alyx's hands come from a profile with identical behaviour, a generic
gun-curl trigger exists, and Build 99 proves all of it on the headset. No pinned file changes.

**Files and behaviour**
1. `klepton/visionos/Sources/KleptonHandGestures.swift`
   - **Why:** the gesture thresholds are literals today; they become profile values so each game can have its own.
   - Add `struct KleptonHandsProfile: Codable` (schema 1) with `static var current`, `.alyx` and `.default`. It covers
     the gesture-to-Touch table, thresholds, trigger sources, assists (throw, aim hold, pose filter), grip and aim pose,
     API modes, weapon hand and helper names. It goes in this existing file so the pinned Swift list stays unchanged.
   - Replace the literals with profile reads: `rawButtons`/`rawTouches` (`:76-91`), trigger mode (`:100`), inventory
     grace (`:194`), proximities and latch (`:327, :344, :445`), stick (`:425-429`). `.alyx` must reproduce today's
     values exactly.
   - **Keep the extracted regions self-contained.** `klepton/tests/throw_assist_tests.swift` and
     `flick_probe_tests.swift` compile only the text between the "Throw release assist (begin)/(end)" marks
     (`KleptonHandGestures.swift:607-672`) and the "Flick probe (begin)/(end)" marks (`:674-721`) (see the commands at
     `throw_assist_tests.swift:1-5` and `flick_probe_tests.swift:1-5`). So `KleptonThrowAssist` keeps its fields and
     defaults inside its region (`:615-625`), as does the flick probe, and the profile holds values of those types from
     outside. If a region ever has to name `KleptonHandsProfile`, update both extraction commands in the same change.
2. `klepton/visionos/Sources/KleptonControllers.swift`
   - **Why:** this is where hands become a Touch controller; it must build without Alyx and switch Alyx's helpers by
     profile instead of by compile flag alone.
   - `:1799`: `handsOnly` is true when `KL_HANDS_FULL` or `KL_ALYX_HANDS_ONLY` is set. Do **not** reuse `KL_HANDS`,
     which already means "add the ARKit hand provider" (`KleptonCompositor.swift:449`). The pinned C readers keep the
     old name (`klvr_input.cpp:1329`, `kl_lua.c:185`, `kl_hla_aim.c:204`, `kl_hla_observer.c:150`), so the Alyx
     launcher keeps setting both.
   - `:1920` / `:2012`: declare `var weaponHand` before the `#if`. Inside it, assign `klvr_input_weapon_hand()` when the
     profile says `"game"`. Otherwise take it from the profile or your handedness setting. This fixes the one
     `swiftcheck` error (section 2).
   - Gate the existing `#if KL_ALYX_LAUNCHER` blocks in `updateBareHands` (about lines 1870–2400) on the profile's
     helper names as well as the compile flag.
   - Generic gun curl: when the weapon hand's trigger sources include `gunCurl` and the `alyx.opticalFire` helper is
     off, run Pew and `KleptonFireDeliveryPolicy` as now. Publish an admitted press as `trigger = 1` plus the raw trigger
     bit, with no 0x400000/0x800000 optical bits, and keep the aim hold on the pose. Move the `[shot]` log line out of
     the `#if`.
   - Log `[hands] profile id=… rev=… helpers=…` once, plus a periodic uncapped `[hands] summary`.
   - Do not touch `KLHandTune` (`:197-208`) from any path that can run before Play (section 4.4).
3. Profiles:
   - **Why:** the tuning lives as data, and Alyx's profile must reproduce Build 98 exactly.
   - `packages/_default/hands.json`: no helpers, gun curl off.
   - `packages/_default-shooter/hands.json`: `_default` plus gun curl on the weapon hand.
   - `packages/alyx/hands.json`: base `_default-shooter`, with helpers `alyx.opticalFire`, `alyx.pointTeleport`,
     `alyx.slidePriority`, `alyx.pistolSupport`, `alyx.observers`, which is exactly Build 98's behaviour.
4. Top-level `tools/gen_hands_profiles.py` writes `launcher/App/AlyxLauncher/HandsProfiles.generated.swift`, wrapped in
   `#if KL_ALYX_LAUNCHER`.
   - **Why:** the app reads the profiles compiled in, with no new Sources file (which would need a kit rebuild).
5. `launcher/App/AlyxLauncher/Controllers.swift`, next to `applyToGame` (`:74`), and its call site
   (`KleptonApp.swift:840`):
   - **Why:** the profile has to be chosen at Play, before anything reads it, in controller sessions as well as hands
     sessions.
   - add a per-game hook that always runs: pick the profile by app id; honour `Documents/hand-profiles/<id>.json`;
     set the door settings listed in 4.4; log the profile line;
   - keep the hands-only switches inside `applyToGame`, behind its existing guard (`:75`);
   - add a hidden developer toggle, "Hands profile: Alyx tuned / Generic shooter".
6. `tools/session_scorecard.py`: profile header, the generic section, false-press proxies, and refusal to compare
   different profile hashes. KLPLAY stays as the Alyx adapter.
   - **Why:** every profile change is judged by the scorecard, so it must know which profile it is scoring.
7. `klepton/runtime/openvr/tests/test_hand_bindings.cpp`:
   - **Why:** this test becomes the coverage report that tells which game actions a gesture can reach.
   - Today it takes two arguments, an owned `actions.json` and a gesture TSV written by
     `klepton/tests/hand_gestures.swift`; it exits with code 2 otherwise, and hard-codes Alyx's action names
     (`:15`, `:45-56`, `:75` checks 20 records).
   - Replace the hard-coded Alyx action map with a mapping read from the profile or the bindings. Today's two-argument
     call with Alyx's files must still produce the same 20 rows.
8. New `klepton/tests/hand_profile.swift`:
   - **Why:** proves the profile code before any headset session.
   - decoding and layer merging;
   - `.alyx` equals the legacy constants;
   - gun curl composes into the trigger;
   - a competing pinch cancels the fire.
9. **New test runner, `tools/run_hand_tests.sh` (top-level `tools/`, unpinned).** **Why:** today nothing runs the
   Swift host tests: they are run by hand, and no Makefile or CI workflow mentions them. `klepton/Makefile` and
   `klepton/tools/` are kit-pinned, so the runner cannot live there. It builds and runs each Swift suite the way its
   header comment says (for suites without one, from the Sources files it uses, listed once in the script), then the
   openvr tests through their existing Makefile rules from `tests/`.
10. `docs/FAQ.md:21` still says "hand tracking alone isn't supported". That has been wrong since Build 91 ("controllers
    or hands at Play", `aaf020f`). Fix it in the Build 99 change; it is an unpinned doc.

**Tests on the Mac**
- `make -C klepton swiftcheck` (`Makefile:843`) typechecks the Sources without `KL_ALYX_LAUNCHER`.
  At `722015b` it fails with exactly one error, at `KleptonControllers.swift:2012` (verified 2026-10-21); commit
  `8784dac` hides this error. It must pass afterwards, with the M0 fix in place of that wrap.
- `tools/run_hand_tests.sh` runs all existing suites green and unchanged: `klepton/tests/hand_gestures.swift`,
  `hand_curl_trigger.swift`, `throw_assist_tests.swift`, `aim_hold_tests.swift`, `flick_probe_tests.swift`,
  `hand_pose_filter.swift`, `pew_*.swift`, `teleport_*.swift`, `hand_trace_replay.swift`, the new
  `hand_profile.swift`, and the openvr tests.
- **Parity:** replay recorded hand captures through the old constants and through `.alyx`, and require identical
  gesture outputs, poses and velocities. Identity-checked Pew replays will refuse old traces, because
  `klepton/tools/pew_trace_identity.py` (pinned) hashes 19 Sources files including both edited ones (`:7-26`). The
  parity test therefore compares outputs directly, and the headset sessions record fresh traces.

**On the headset**
1. Build 99 through the lab: `scripts/build_glovebox_hands.py`, then `stage_airlock_candidate.py`, then
   `install_glovebox_update.py`. No pinned file changes, so kit-airlock93 is reused, the bundle id stays the same, and
   the preservation receipt is written.
2. **Session A** (profile `alyx`, 7 minutes, Blink movement). It must match Build 97:
   - curl to shot ≤ about 30 ms median;
   - gun turn ≤ 2° on most pulls;
   - throws ≥ 80% of peak;
   - weapon switches present;
   - zero false shots;
   - **Teleports > 0**, which confirms Build 98's fix on device, unless a Build 98 session already has.
3. **Session B** (profile `_default-shooter`, same save). The Swift helpers are off, gun curl is a plain trigger, and
   the left stick teleports through Alyx's own Touch binding. `KL_ALYX_HANDS_ONLY` stays set so KLPLAY events keep
   flowing, which means the shim's menu injection, the hands-only fire policy, the Lua observers and the `kl_hla` hooks
   still run. The scorecard header must say so.
4. Write a **helper value** table (session A minus session B, per row) into `docs/HANDS_GOAL.md`, labelled as a lower
   bound: Session B still has the pinned Alyx helpers listed above, so it is not plain Touch emulation.

**Done when:** `swiftcheck` passes; `run_hand_tests.sh` is green; parity is identical; the boot log shows the profile
line; session A is within noise of Build 97 with teleports seen; the helper table is written; `FAQ.md` is fixed.

---

## 8. Questions only you can answer

**Decide D2 (question 3) first.** It is the first decision for Fallout 4 VR: the game cannot start without a Steam
session, and the D2a spike cannot start beside M1 until you allow option C for it. Questions 13 to 20 come from
`docs/FALLOUT4VR.md` section 8. Its items that repeat a question here are merged into that question instead: its item
1 into question 3, item 4 into 6, item 5 into 1 and item 9 into 5.

1. **JIT for Windows games.** Will you accept a JIT helper at every launch of a Windows game, run on the headset
   (StikDebug or Apparition with LocalDevVPN)? Xcode over the strap is for development only; a cable is never part of
   playing. Every Windows launch needs LocalDevVPN connected (in practice, Wi-Fi at launch) or Apparition's companion
   on a computer, so Windows games cannot be started fully offline (section 5; M1 measures it). It reverses the
   "nothing runs that wasn't signed into the app" rule (`docs/HOW-IT-WORKS.md:12`) for an opt-in tier. Alyx stays
   JIT-free.
   - M1's exception test decides whether the helper may stay attached for a whole session or must detach once the
     pool is prepared (`docs/FALLOUT4VR.md` step 3).
   - Which helper by default: Apparition (MIT, stays attached, can grow the pool, one author) or StikDebug (AGPL, many
     users, detaches; its visionOS port caps scripts at 120 s and has been idle since 2026-08-27)? (`docs/PRIOR_ART.md`
     3.2, 5.5 item 3.)
2. **D1, Madeira's code.** The file-by-file reading is now done (section 5, "Madeira, file by file"; PRIOR_ART.md 4.2).
   May Airlock use the `madeira-lgpl` Wine fork, the LGPL-headed iOS Wine files at the pinned commits, and Madeira's
   FEX and DXMT changes from before 2026-08-28, once Will Faust confirms in writing? If yes, amend `ROADMAP.md:40` to
   ban "Madeira's GPL code" instead of "Madeira's code". With D1, M4a + M4 drop from 24–34 weeks to about 12–19;
   without it, to about 17–24 (inference, PRIOR_ART.md 5.4, 5.5 item 1).
3. **D2, Steam session.** For games that need Steam running, pick one:
   - **A. Airlock's own in-process Steam client**, implementing the Steamworks client interfaces over SteamLauncherKit.
     XL effort; fully within current rules (but see the SteamStub reading below).
   - **B. Valve's Windows Steam client under Wine.** In practice this means a headless `steamclient64` host like Madeira
     Dock, which is GPL and cannot be copied; the full client's CEF `steamwebhelper` is multi-process and cannot run on
     visionOS. Large effort, and banned by `ROADMAP.md:40` today.
   - **C. Valve's official Linux ARM64 Steam client packages**, run through Klepton's existing ARM64 Linux path, with
     Proton's `lsteamclient` bridging the game's `steam_api64.dll` to it.
     - On Linux ARM64, Proton loads `~/.steam/sdkarm64/steamclient.so`
       ([`lsteamclient/unixlib.cpp`](https://github.com/ValveSoftware/Proton/blob/proton_11.0/lsteamclient/unixlib.cpp)
       `:759-780`). On Apple targets the same function takes its `__APPLE__` branch (`:750-758`) and looks for
       `steamclient.dylib`. A Linux ELF `steamclient.so` cannot be `dlopen`ed on visionOS either: it would have to be
       translated by `klepton-ld` on the Mac into a signed framework (`KL_DYLIB_ONLY`, `kl_image.c:902-908`). So option
       C also needs `lsteamclient`'s loader changed to load that framework through Klepton's ELF path.
     - The packages are public, and the lab already pins the smaller SDK client's hashes, but its service and session
       environment still needs a real visionOS adaptation (lab `README.md:166-170`).
     - `lsteamclient` is under the Steamworks SDK licence, which limits use to developing Steamworks software
       (section 5). Whether Airlock may use it is part of this choice.
     - L–XL effort, including the loader change; whether it can hold a session without the full client is unknown
       (inference). It is not the Windows client, but you decide whether it counts as "driving Valve's client".
   - **For Fallout 4 VR, D2 is now required and comes first** (`docs/FALLOUT4VR.md` section 8, item 1):
     - `docs/FALLOUT4VR.md` step 8 reads option A, for a SteamStub game, as the Steam emulator section 5 bans: the
       stub's own checks run in an encrypted DLL inside the stub and talk to Steam's undocumented internal client
       interfaces, so answering them from Airlock's code looks like emulation even though Airlock really checks
       ownership. This page called A "fully within current rules". Settle which reading holds.
     - Say whether option C's in-process Linux client counts as "driving Valve's client".
     - Allow option C for the D2a spike, so it can start beside M1.
     - Prior art adds no option within your rules (PRIOR_ART.md 1.2, 5.3, 5.5 item 2). Decide before M4 starts.
     - Say whether to prove the runtime on a title that starts with Steam closed before Fallout 4 VR (PRIOR_ART.md
       5.3, 5.5 item 2; section 1). Default: no; Fallout 4 VR goes first. If yes, say which: The Forest or
       Borderlands 2 VR.
4. **The Steam launch path.** `ROADMAP.md:41` bans "launchers that skip Steam's launch path". Airlock already starts
   Alyx this way: it checks ownership with your sign-in, downloads your own depots and runs the game binary without a
   Steam client. The plan reads that as Airlock's launcher being the launch path, not skipping it, as long as nothing is
   patched or unpacked and the exe is one the game's own Steam launch entry names. Running a DRM-free exe such as
   `TheForestVR.exe` with Steam closed would follow the same reading. Is that your reading too?
5. **Quality bar.** The only comparable result is 24–29 new game fps reprojected to 90 Hz (WineVision, Moss: Book II).
   What bar makes a translated game "playable" for you? Proposal for the first Windows title's gate (M6-F4, or M6 if
   you approve a proving title): median of at least 24 new game frames per second, the display held at 90 Hz for 20
   minutes, no jetsam.
   - For Fallout 4 VR (`docs/FALLOUT4VR.md` section 8, item 9): is that the bar in Vault 111 only, or in every scene?
     Would you accept about 10 fps in Diamond City (the planning number, section 1), or what is the floor there?
   - A title that misses your bar stays in the lab app: Fallout 4 VR, and The Forest if it runs.
6. **Disk and toolchain.** Will you free about 60 GB or attach an external SSD before M1 ends? The disk is full now:
   999 MiB free at 23:10 on 2026-10-21, most likely after macOS staged an OS update into the Preboot volume (28.8 GB;
   section 2, Disk), so no lab build runs until space is freed.
   - Fallout 4 VR (FALLOUT4VR.md section 8, item 4): under 1 GB for its census (inference); about 30 GB on an external
     drive for the Mac triage download and CrossOver bottle, needed before that triage in M2 (FALLOUT4VR.md risk 12);
     about 60 GB for the Wine/LLVM toolchain (WineVision's build for M1 needs about as much); about 8 GiB per kit
     build, so the winlab kit build plus an Alyx kit rebuild need about 16 GiB. An external SSD with at least 150 GB
     free covers it. On the headset it needs about 27 GB plus the prefix and redistributables, next to Alyx's 72 GB;
     check the headset's free space.
   - If MT falls back to The Forest, its download needs about 6 GB more.
7. **One app or two.** Should Windows games eventually merge into `<installed Alyx bundle ID>` (M8), or stay permanently
   in the separate winlab app so the Alyx container is never at risk? By default K1 waits for M6-F4, so it carries
   Fallout 4 VR's shim pack (FALLOUT4VR.md step 13). If you approve a proving title, say whether K1 should follow it
   sooner instead, with the shim pack waiting in winlab for a later kit rebuild.
8. **HANDS_GOAL work during M0.** The plan keeps the gravity-glove catch, pistol reload and shotgun/SMG work going in
   parallel, ships catch changes in Build 100 after Build 99's parity check, and puts any pinned hook change into K1.
   Do you agree, or should that work pause until M3?
9. **Content outside your list.** Is Open Brush from GitHub acceptable as an exception to LEGAL.md, for use as a test
   bench? Would you buy Steam VR titles that ship Android depots?
10. **Drop list.** Confirm that SNOW is dropped, and that Fields of Battle gets tried only if it starts offline.
11. **Workshop.** Are Alyx Workshop campaigns worth 2–4 weeks as content to play while the Windows runtime is built?
12. **Someone else's app as M1's first answer.** May M1 start by building WineVision VR and the visionOS StikDebug fork
    and installing them as separate apps on the headset, to read WineVision's own measurements (M1, Status)? Nothing
    is copied into Airlock (`docs/PRIOR_ART.md` 5.5 item 4). It needs about 60 GB free and an Apple ID signed in to
    Xcode, and it runs WineVision's own test scene or a DRM-free game, never a DRM'd game through Madeira Dock (Valve's
    Windows client) unless you rule that in for a test.

**Fallout 4 VR** (from `docs/FALLOUT4VR.md` section 8; D2, the first decision, is question 3)

13. **Steam sign-in for the exe-only census** (item 2; FALLOUT4VR.md step 1). On the Mac, with your account: depot
    611662 (the exe, 65,969,872 bytes), the DLLs and small text files from 611661, and the manifests of 228984 and
    228990. No game data. It runs once M2's `--list` exists. The same run reads Borderlands 2 VR's exe for SteamStub
    and its input type.
14. **Valve's Windows Steam client inside CrossOver on the Mac, for triage only** (item 3; steps 2 and 5)? Nothing from
    it ships, and it is the only way past the stub on the Mac. If no, MT runs on a DRM-free title instead (Deadly
    Hunter VR if the census finds no SteamStub, otherwise The Forest) and Fallout 4 VR's triage waits for D2a.
15. **Mods** (item 6). May Airlock load F4SEVR (and FRIK, ROCK) in memory for fingers and physics hands, with you
    downloading F4SEVR yourself? Default: no; vanilla buttons-only hands.
16. **SteamStub header** (item 7). May the census decode the stub's header to read its option flags, as Steamless
    does, read only and with no unpacking? Default: no; learn its behaviour from the Mac triage and M4 instead.
17. **Audio** (item 8). May Airlock use Microsoft's `xaudio2_7.dll` from the DirectX redistributable that Steam
    installs from your own account? It decodes xWMA itself, so a yes removes M4's WMA decoding row (2–4 weeks); Wine's
    builtin XAudio2 will very likely leave dialogue silent on the headset.
18. **Settings** (item 10): Direct Movement or teleport; Projected or wrist Pip-Boy; handedness (the game's left-handed
    mode must match); Realistic Sneak; base game only (no DLC); Medium or Low textures; god rays off; FXAA instead of
    TAA; and whether Airlock may write these into the prefix's `My Games/Fallout4VR` INI files or only show a checklist.
19. **Later** (item 11): one PS VR2 Sense session of Fallout 4 VR as the scorecard baseline, once it runs.
20. **Optional** (item 12): do you own flat Fallout 4 (377160)? Not needed; it would only be a non-VR stress test for
    DXMT and the CPU on a virtual screen, with the same SteamStub question.
