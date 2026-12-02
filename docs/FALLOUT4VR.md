# Fallout 4 VR on the headset

**Project status.** The Windows OpenVR shim and the game’s experimental hand profile are included in this repository. Later headset sessions used WineVision VR. [Headset results](WINEVISION_TEST.md) · [Windows runtime](../klepton/runtime/openvr/README.md)

Historical bring-up plan written 2026-10-21 against commit `3d176bc` (branch `airlock/build-93`). Line numbers refer to that
commit. It builds on `docs/ANY_GAME.md`: the milestones (M0 to M10, MT, M4a, M5b), the decisions D1 and D2 and the
questions in its section 8 are used as defined there. Revised the same day after a review: the corrections are folded
in, and the steps in section 4 are renumbered so that each one follows what it needs.

Nothing was built, nothing was run on the headset, nobody signed in to Steam and nothing was downloaded from a depot.
Every outside fact comes from a public source (PICS through the public mirror at api.steamcmd.net, the Steam store and
news APIs, PCGamingWiki, ProtonDB, GitHub, Valve and Bethesda pages, forums, videos). Code claims give a file and line;
outside claims give a URL; each claim carries a confidence (high, medium, low), and inferences say so.

Fallout 4 VR (Steam app 611660) is the game you chose next; `docs/ANY_GAME.md` now lists it as the lead Windows title. This plan makes it the **first Windows title**: wherever ANY_GAME names The Forest for MT and
M6, read Fallout 4 VR, with the differences below. Streaming of any kind plays no part in this plan.

---

## 1. Verdict

**Can it run on the headset?** Not today, and not soon. It can run only if all of these become true, in this order:

1. **The JIT gate passes (M1).** Fallout 4 VR is x86-64 Windows only, so every instruction goes through FEX, which needs
   debugger-prepared JIT26 memory on the headset. For this title M1 also tests exception throughput with the helper
   attached (section 4, step 3).
2. **Airlock has a real Steam session on the headset (D2).** `Fallout4VR.exe` is wrapped in SteamStub, Valve's DRM: its
   code is encrypted on disk and decrypts only while a signed-in Steam client is running (section 2). Under your rules
   (real Steam auth, no DRM bypass) the game cannot start until D2 is decided and built. This is the big difference from
   The Forest, which PCGW lists as DRM-free. My reading (inference) is that only D2 option C, Valve's own Linux ARM64 client
   answering through Proton's `lsteamclient`, keeps Valve's code answering the DRM check (section 4, steps 4 and 8).
   D2 is the likeliest way for this title to die, so a 3–4 week go/no-go spike (D2a, step 4) runs beside M1, before
   any runtime spend on this title.
3. **The Windows runtime and the VR bridge exist (M4, M5):** Wine in one process, FEX, DXMT (first light through the shared-texture hand-off that
   `docs/PRIOR_ART.md` section 5 describes, with no DXVK-macOS detour), WMA decoding for the game's xWMA dialogue, and Proton's `vrclient` bridge into Airlock's OpenVR shim.
4. **Four shim gaps are closed** (section 4, step 10). The SteamVR keyboard matters most: the game asks for your
   character's name at the start, and that screen blocks progress unless some text entry reaches the game. Reports
   differ on whether a physical keyboard works there, and Steam Frame players got past it with a Skyrim VR keyboard
   mod (section 2), so cheap fallbacks exist, but Airlock must still close the gap.
5. **It fits under the process limit** (about 8.2 GB, budgeted to a 7.2 GB ceiling) at reduced settings. The central
   estimate does not fit without a memory tier (section 5.1). The Mac measures peak memory first, as a hard gate before
   any M4 spend on this title.

**What quality to expect, honestly** (inference, low confidence; section 3 explains the numbers):
- It will probably start and render once the runtime exists: flat Fallout 4 runs on Apple silicon through DXMT and
  D3DMetal, Fallout 4 VR is ProtonDB Gold on x86 Linux, and Steam Frame (Snapdragon, FEX) runs it standalone.
- The CPU, not the GPU, will set the frame rate. Expect playable-feeling interiors and rough outdoors: on the order of
  15 to 30 new game frames per second in interiors, and lower in the open world and in Boston and Diamond City,
  reprojected to 90 Hz. Head turns stay smooth; the world, enemies and your own hands visibly judder below about
  30 fps. ANY_GAME's proposed bar of 24 fps (question 5) is at real risk outdoors.
- Memory is the second wall: the game alone was specced for 8 GB of RAM plus an 8 GB graphics card, and here
  everything shares about 8.2 GB. Medium or low textures will be required, and the central estimate still needs a
  memory tier (section 5.1).
- Heat: expect visionOS to drop the display to 45 Hz in long sessions, as it already does for Alyx.

**Hands.** The game reads Oculus Touch buttons and sticks through OpenVR's old "legacy" input. It reads no finger data
(high). So "Alyx-quality hands" here means Alyx-quality gestures: the same reliability, the throw assist, no false
shots, and the recognizer's own speed (22 ms curl-to-shot in Alyx). It cannot mean Alyx's responsiveness: at 10–20 game
fps the game samples input only every 50–100 ms, so the game, not the recognizer, sets end-to-end latency. Below about
30 fps, "Alyx quality" can only mean gesture reliability (section 6.6). The game will show controller models, not your
fingers. Visible fingers and physics hands exist only as community mods (FRIK, ROCK on the F4SEVR script extender),
which patch the game in memory. That needs your ruling (section 8).

**How long** (inference; section 4.1 shows both sums): if M1 and the D2a spike pass, about **13 to 23 months of
calendar time** when agents or a second person carry the side tracks (the critical path, plus allowances for keeping
the private forks rebased and for visionOS updates), and about **18 to 32 months of one developer's total effort**.
D2 stays unbounded until the spike passes. The Forest's estimate in ANY_GAME was 7 to 12 months. Fallout 4 VR adds the
Steam session, xWMA audio, a memory tier and a harder performance pass; it saves the Mono-under-FEX risk.

**Why it is still a reasonable first title:** native C++ (no Mono JIT running under FEX), 64-bit only (no low-memory
WoW64 problem), legacy input that matches the shim's Touch layout, a frozen exe (the public branch was set to build
2772164 on 2018-05-16 UTC and has not moved), and proof that it tolerates non-SteamVR runtimes (OpenComposite marks it
Compatible; Proton runs it).

**Cheap evidence first.** An exe-only census (days) and a Mac-side triage with CrossOver (weeks) can confirm or kill
several of the risks above (the stub under Wine, interface versions, controller scheme, keyboard, memory as a proxy)
before the large runtime spend. They cannot retire the JIT gate, a Steam session on the headset, FEX's real cost, the
attached-helper risk or the xWMA audio gap; section 4.1 maps each risk to the step that retires it. The D2a spike,
beside M1, is the cheap test for the Steam session.

---

## 2. The game, technically

| Topic | Fact | Source | Conf. | What it means for Airlock |
|---|---|---|---|---|
| Launch | One launch entry: `Fallout4VR.exe`, type `vr`, osarch 64, oslist windows, install folder `Fallout 4 VR`. No ARM, Linux or macOS build | [PICS mirror](https://api.steamcmd.net/v1/info/611660) `config.launch`; [store API](https://store.steampowered.com/api/appdetails?appids=611660) | High | Windows lane only; not the Alyx path. The exe Steam names is the exe Airlock runs (ANY_GAME §8 question 4) |
| Build | Public build 2772164. PICS shows the beta branch set to it on 2018-05-15 03:04 UTC and the public branch on 2018-05-16 15:02 UTC (when the branch was set, not when the build was made). Last patch notes: 1.2.66.0 (2018-04-27); runtime today is 1.2.72 (exe file version 1.2.72.2) | PICS `branches` (`timeupdated`); [Steam news API](https://api.steampowered.com/ISteamNews/GetNewsForApp/v2/?appid=611660); [F4SE](https://f4se.silverlock.org/) | High | Frozen target: offsets, mods and measurements stay valid |
| Engine | Creation Engine (Bethesda with Escalation Studios); internally the flat game's runtime 1.10.138 | [PCGW](https://www.pcgamingwiki.com/wiki/Fallout_4_VR); [exe profile](https://raw.githubusercontent.com/1001Bits/Pointer-Handle-Limit-Fix/HEAD/Fallout/artifacts/vr_work/vr_1_2_72_profile.json) | Medium | Native C++; Papyrus scripts are interpreted, not JIT-compiled (inference) |
| Size | Depots 611661 (27,082,297,300 B, game data), 611662 (65,969,872 B, which is exactly the exe), 748772 (68,642,955 B): 25.35 GiB. Nine language depots are optional. Shared redist depots 228984, 228990 from app 228980 | PICS `depots` | High (names of 228984/228990 as VC++ 2012 and DirectX June 2010: inference) | About 27 GB on the headset. The exe alone is one 66 MB depot, which makes an exe-only census cheap |
| DLC | None. The VR edition ships without the flat game's DLC | [PCGW](https://www.pcgamingwiki.com/wiki/Fallout_4_VR); [fo4vr-modlist §2.3](https://github.com/fwdekker/fo4vr-modlist) | High | Scope is the base game |
| DRM | SteamStub: the on-disk exe has a `.bind` section (175,824 B) and an encrypted `.text` (46.4 MB); image base `0x140000000`; packed exe SHA-256 `680de0e1…` | exe profile (`packed_disk_image`); [Steamless README](https://github.com/atom0s/Steamless) quoting Steamworks | High | Needs a running, signed-in Steam (D2). No unpacking, ever. The census can compare your exe's hash with the public profile. That profile was produced from a Steamless-unpacked exe (its `profile_byte_basis` and `unpacked_image` fields; the 1.10.138 runtime figure and its RVAs come from the unpacked image). Airlock uses only its `packed_disk_image` hash and section sizes, as public data, and never its unpacked bytes or patch offsets |
| Steam API | `steam_api64.dll` next to the exe | [achievements-enabler README](https://github.com/napalm00/FO4VRAchievementsEnabler) | High | Steamworks calls also need the D2 session |
| CRT and redists | Imports MSVCR110 (VS 2012 CRT) | F4SEVR source mirror [`f4se_steam_loader/main.cpp:55-66`](https://github.com/Neanka/f4sevr); Steam [launch-failure thread](https://steamcommunity.com/app/611660/discussions/0/4354494864107637796) | High | Wine's builtin `msvcr110`, or the VC++ 2012 redist from your own shared depot |
| Graphics | Direct3D 11 only; FXAA or TAA; mirrored desktop window. God rays use hardware tessellation. Feature level not documented; one forum reply says it needs 11.1 or later | [PCGW](https://www.pcgamingwiki.com/wiki/Fallout_4_VR); [GamersNexus](https://gamersnexus.net/game-bench/2180-fallout-4-volumetric-lighting-benchmark-and-disable); launch-failure thread above | Medium (feature level: low) | DXMT has had tessellation since at least v0.40; v0.70 replaced it with a pipeline built on Metal mesh shaders, and v0.74 fixes it further, so use v0.74 or later ([releases](https://github.com/3Shain/dxmt/releases)). The mesh-shader path needs Metal mesh shaders, which the M2 supports (inference). Turn god rays off anyway (Mac users see white squares under DXMT). The game presents its desktop mirror window every frame; in winlab that Present should be a no-op or a 1×1 copy, measured, since it costs CPU on a CPU-bound title (inference) |
| CPU features | Minimum CPUs i5-4590 and FX-8350 both have AVX; the FX-8350 lacks AVX2 | [store API](https://store.steampowered.com/api/appdetails?appids=611660) | Medium (that the exe uses AVX: inference) | FEX must cover AVX on the M2's 128-bit NEON; checked when the game first runs (the `.text` is encrypted, so it cannot be scanned) |
| VR API | OpenVR only (`openvrsupport`, `onlyvrsupport`); `openvr_api.dll` next to the exe | PICS `common`; [openvr_fsr README](https://github.com/fholger/openvr_fsr) | High | Reaches the shim through the M5 bridge |
| Interface versions | Most likely `IVRSystem_019`, `IVRCompositor_022`, and if the SDK is 1.0.12–1.0.15 also `IVROverlay_018`, `IVRRenderModels_005` | mod hooks at vtable slots 34/35 ([F4VR-CommonFramework](https://github.com/ArthurHub/F4VR-CommonFramework) `src/vrcf/VRControllersSuppressor.cpp:43-48`); [OpenVR tags](https://github.com/ValveSoftware/openvr) | Medium (inference) | The shim has all of these tables. The census reads the real strings |
| Input | Legacy only: `IVRSystem::GetControllerState`/`WithPose` polled on its own OpenVR polling thread, haptics through `TriggerHapticPulse`. No action manifest, no binding files | F4VR-CommonFramework `src/vrcf/README.md`; PICS (no `openvr_controller_bindings`); [xrizer #365](https://github.com/Supreeeme/xrizer/issues/365) | High | The shim's Touch-layout legacy path fits (`klvr_input.cpp:1092-1117`). It must be thread-safe |
| Controller scheme | Chosen once at start from device identity strings. Unknown identities give a reduced scheme (A/X and stick clicks dead), while the in-game Help still shows Touch prompts. Reporting `oculus` as tracking system and Joystick for axis 0 gives the Touch scheme; the xrizer fix also set the HMD's manufacturer, an Oculus-format serial number and ControllerType `oculus_touch` | [f4ovr_improvements](https://github.com/fholger/f4ovr_improvements) `src/vrcommon/WrappedIVRSystem.h:113-115,134-135`; [xrizer #365](https://github.com/Supreeeme/xrizer/issues/365) (root-cause comment, 2026-08-19); [xrizer PR #430](https://github.com/Supreeeme/xrizer/pull/430) (open, unmerged) | High (which property it keys on: medium) | The shim's HMD says `klepton` (`klvr_system.cpp:207`); fix it per profile |
| Keyboard | Uses the SteamVR keyboard to name the character at the start; that screen blocks progress unless some text entry reaches the game. A 2018 reply says the game accepts physical keyboard input for text fields (contested in the same thread; a 2026 Frame user says a normal keyboard did not work). Frame users got past it with a Skyrim VR keyboard mod. A gamepad can drive the menus | [UploadVR](https://www.uploadvr.com/fallout-4-vr-oculus-rift-how-to/); Steam threads [2018](https://steamcommunity.com/app/611660/discussions/0/2828702373002194491/) (reply #1), [2026 Frame](https://steamcommunity.com/app/611660/discussions/0/583935003344586120/) (replies #3, #8); [ProtonDB](https://www.protondb.com/app/611660) | Medium | The shim's `ShowKeyboard` is a stub returning error 1 (`generated/klvr_vtables.inc:431-437`). Must be built; cheap fallbacks are tested in step 5 |
| Render models | Draws SteamVR controller models (patch 1.1.31.0 fixed their rendering) | Steam news API | Medium | The shim answers InvalidModel (`klvr_misc.cpp:131-136`); check the fallback |
| Frame submission | `Submit` on the game thread during play, on a loading-screen thread during loads. Both eyes in one double-wide D3D11 texture with bounds. Format unknown | F4VR-CommonFramework `src/render/README.md`, `src/render/SubmitHook.cpp:381` | Medium | The shim accepts only Vulkan (`klvr_compositor.cpp:457-461`); the M5 bridge converts |
| Audio | XAudio2 2.7 and X3DAudio 1.7. Older Proton reports needed Microsoft's own `xaudio2_7` for dialogue; the newest (Proton 10.0-3) runs with no overrides. Voice is xWMA inside `.fuz` files (with LIP data; my knowledge of the game, not re-fetched). Wine's builtin `xaudio2_7` decodes xWMA through its bundled FAudio, which creates `CLSID_CWMADecMediaObject`; that decoder is winegstreamer's `wma_decoder.c`, whose unix side needs GStreamer | [ProtonDB](https://www.protondb.com/app/611660); [FAudio](https://github.com/FNA-XNA/FAudio) `CMakeLists.txt:17-18`; [modlist §4.1](https://github.com/fwdekker/fo4vr-modlist); Wine master [`libs/faudio/Makefile.in`](https://gitlab.winehq.org/wine/wine/-/blob/master/libs/faudio/Makefile.in) (`-DHAVE_WMADEC`), [`FAudio_platform_win32_wmadec.c:17`](https://gitlab.winehq.org/wine/wine/-/blob/master/libs/faudio/src/FAudio_platform_win32_wmadec.c), [`dlls/winegstreamer/Makefile.in`](https://gitlab.winehq.org/wine/wine/-/blob/master/dlls/winegstreamer/Makefile.in) | Medium (the headset outcome: inference) | A one-process visionOS Wine has no GStreamer, so dialogue is likely silent on the headset while it plays on the Mac (CrossOver bundles `winegstreamer.so` and `libgstreamer-1.0.dylib`). Budgeted as a WMA decode item in M4 (step 6); ruling 8 would remove it |
| Video, physics | Bink (version disputed: 1.992e per PCGW, Bink 2 in the flat game); Havok; NVIDIA Flex (NVIDIA GPUs only); Scaleform UI | [PCGW](https://www.pcgamingwiki.com/wiki/Fallout_4_VR) | Medium | Plain x86 code under FEX; keep Flex effects off. Check that the videos in the opening sequence play (step 5) and what Bink decoding costs under FEX; the intro can be skipped through the INI (`sIntroSequence`, inference). Never report an NVIDIA vendor ID for 611660, so the game does not try Flex or CUDA ([WineVision](https://github.com/HudsonMCox/WineVisionVR) carries an NGX overlay for DXMT, which shows the temptation) |
| Saves, config | Auto-Cloud: `WinMyDocuments` + `My Games/Fallout4VR/Saves`, `*.fos`. INIs in `Documents\My Games\Fallout4VR`; load order in `%LOCALAPPDATA%\Fallout4VR` | PICS `ufs`; PCGW (Documents paths only); [fo4vr-modlist](https://github.com/fwdekker/fo4vr-modlist) (a modding source, for `AppData\Local\Fallout4VR`) | High (load-order path: medium) | `tokenName` already knows `WinMyDocuments` (`SteamCloud.swift:460-462`); map it into the prefix's Documents |
| Requirements | Min: i5-4590 / FX-8350, 8 GB RAM, GTX 1070 / RX Vega 56, 30 GB. Rec: i7-6700K / Ryzen 5 1600X, 16 GB, GTX 1080 / Vega 64. Roomscale 2 × 1.5 m | [store API](https://store.steampowered.com/api/appdetails?appids=611660); PICS `playareavr` | High | A GTX 1070 is about 6.5 TFLOPS; the M2 GPU about 3.6 (inference from public specs) |
| CPU profile | Described as CPU-heavy in VR; one user at 100% CPU and about 45 fps with reprojection (below-spec CPU); game logic, Papyrus and Submit share the main thread | [Steam thread](https://steamcommunity.com/app/611660/discussions/0/1729827777354804730); [2xvr blog](http://2xvr.blogspot.com/2019/02/my-adventures-in-performance-tuning.html); F4VR-CommonFramework | Low (anecdotes) | Under FEX the CPU binds first (inference) |
| Accounts, network | No third-party account notice (`ext_user_account_notice` and `drm_notice` both null); 50 achievements. Creation Club and the Mods menu are absent in the VR edition (my knowledge of the game, to confirm in the menu). Whether the exe makes HTTPS or Bethesda.net calls at start-up: unknown | [store API](https://store.steampowered.com/api/appdetails?appids=611660) | Medium | Achievements need the D2 session. Step 2 logs network attempts; if there are any, the one-process Wine needs a TLS stack (GnuTLS or Security.framework) and must fail cleanly when offline |
| Elsewhere | ProtonDB Gold (17 reports, moderate); OpenComposite rates it Compatible; Steam Deck Unsupported (no VR on SteamOS); no Steam Frame rating | [ProtonDB summary](https://www.protondb.com/api/v1/reports/summaries/611660.json); [OpenOVR wiki](https://gitlab.com/znixian/OpenOVR); [store page](https://store.steampowered.com/app/611660/) | High | Runs on non-SteamVR runtimes; Valve has not reviewed it for Frame |

---

## 3. Evidence from ARM and Apple hardware

Nobody has publicly run Fallout 4 VR on any Apple-silicon device (medium; the only Vision Pro plus Fallout 4 item is a
flat game streamed from a Mac, [MacProTips](https://www.youtube.com/watch?v=KCsre__V730), which is out of scope).

### 3.1 What is known

| Platform | Stack | Result | Source | Conf. |
|---|---|---|---|---|
| **Fallout 4 VR, Steam Frame** (Snapdragon 8 Gen 3, 16 GB) | Proton + FEX, on the headset | Vault stable; open world needed lower settings; he calls it a positive result: it runs locally and stayed playable after adjusting. No fps numbers | [Edd Saavedra, 2026-09-29](https://www.youtube.com/watch?v=r0AZ497lKuY) | Medium |
| Same | Same | It barely runs, and lowering quality did not help (Spanish, paraphrased). Skyrim VR ran very well | [Packo Jacko, 2026-10-02](https://www.realovirtual.com/foro/topic/68358/testeando-steam-frame-e-dia-4) | Medium |
| Fallout 4 VR, Steam Frame, mostly PCVR or mode unstated | Keyboard thread: at least partly the Frame as a PCVR headset; controls thread: mode unstated | Players stuck at the name field with no on-screen keyboard. One reply says someone got past it in standalone mode instead of PCVR, one user mentions the keyboard on the host PC, and two got past it with a Skyrim VR keyboard mod. The controls thread reports a regression (it played with default settings two days earlier; then only Select and Back responded) and says nothing about device identity | Steam threads [keyboard](https://steamcommunity.com/app/611660/discussions/0/583935003344586120/) (replies #3, #7, #8), [controls](https://steamcommunity.com/app/611660/discussions/0/583936001036094449/) (opening post) | Low |
| Valve's Frame rating for 611660 | — | None (`frame_resolved_category` null); flat Fallout 4, Skyrim VR and Alyx also unrated. Verified VR needs at least 72 fps at 1728×1728 | [store page](https://store.steampowered.com/app/611660/); [Valve's rules](https://partner.steamgames.com/doc/steamhardware/steamframe/compat); [Mixed-News](https://mixed-news.com/en/steam-frame-standalone-verified-143-games-fewer-than-half-vr/) | High |
| Flat Fallout 4, Steam Frame | Proton + FEX, 720p default | 40–60 fps with no tuning, plus a severe regular hitch | [Blunty, 2026-09-29](https://www.youtube.com/watch?v=NxKTEd9Ue1c) | Medium |
| Steam Frame, later | FEX code cache enabled in Proton Experimental | Griffais expects better 1%-low frame times | [PC Guide, 2026-09-28](https://www.pcguide.com/news/valve-upgrades-steam-frame-performance-on-proton-experimental-fewer-stutters-with-improved-1-lows/) | Medium |
| Flat Fallout 4, M2 base Mac | CrossOver 25, D3DMetal | Medium, 1440×900, 60 fps (the game's own cap) with few frame drops | [MacGamingDB](https://macgamingdb.app/games/fallout-4) | Medium |
| Flat Fallout 4, M2 base Mac, 8 GB | CrossOver 26, DXVK | Medium, 60 fps; needed the DirectX June 2010 runtime for sound | MacGamingDB | Medium |
| Flat Fallout 4, M4 / M4 Pro Macs | CrossOver 26 preview, DXMT 0.72, 60 fps cap removed, modded | M4 base 1080p High >70 fps; M4 Pro 1440p Ultra >90 fps (estimates; god rays off). The tester found D3DMetal and DXMT about equal | [Truwa MacGameTest](https://www.youtube.com/watch?v=CJu-pP8Lpj4) | Medium |
| Flat Fallout 4, Macs | CrossOver / Whisky | Open issues: VATS hit chance near 0–1%, lighting glitches, audio failing in long sessions. Whisky 2.2.3 on an M2 Pro: acceptable frame rate, lighting issues (the entry's fps field reads 0, likely left blank). Its fix for silent audio and voices under Wine is native overrides for `xaudio2_6`/`xaudio2_7` and `x3daudio1_6`/`x3daudio1_7` (supports risk 9) | [AppleGamingWiki](https://www.applegamingwiki.com/wiki/Fallout_4) | Medium |
| Flat Fallout 4, Android | Winlator / GameHub (Box64 or FEX, Turnip) | 8 Gen 2: about 30–40 fps at 720p (2024). 8 Elite: 60 indoors, 30–50 outdoors, 20–25 in towns, then heat throttling | [Tom's Hardware](https://www.tomshardware.com/video-games/handheld-gaming/windows-translator-makes-pc-run-on-android-fallout-4-demoed-at-30-fps-using-winlator-ap); videos [1](https://www.youtube.com/watch?v=U92SRAKOAr0), [2](https://www.youtube.com/watch?v=XLGH5daR9Vw) | Medium |
| iPhone | Madeira (Wine + FEX + DXMT in one process) | Flat Fallout 4 among the demos, no numbers. RDR2 about 30 fps at about 720p using about 7.6 GB with a swap mechanism (news report). Madeira's own RDR2 notes say the game still reached the 8 GB limit a minute into play, and list its swap settings | [borncity, 2026-10-03](https://borncity.com/news/madeira-fuer-iphone-windows-spiele-laufen-ohne-jailbreak-auf-ios/) (secondary source) for the figures and the Fallout 4 demo; [Madeira](https://github.com/willfaust/Madeira) `app/Madeira/GameRecommendations.swift:91-161` for the 8 GB limit and swap settings only | Medium |
| **Vision Pro M2** (same stack class) | WineVision: Madeira runtime, FEX, DXMT | Moss: Book II at 24–29 new game fps at 1888×1792 per eye, 440–480% CPU, about 4.3 GB | [WineVision README](https://github.com/HudsonMCox/WineVisionVR) (frame rate, resolution); `docs/windows-vr-input-quality-diagnosis.md:20` in the same repo (CPU, memory) | Medium |
| Steam Frame, same title | — | Moss: Book II is Frame **Verified** (at least 72 fps at 1728×1728) | [store page 2059670](https://store.steampowered.com/app/2059670/) | High |
| x86 Linux | Proton | Gold. The name screen can freeze unless the SteamVR keyboard is used; one RTX 3060 report of 20 fps was the flat mirror under mods; the low-end reports used GPUs below the minimum | [ProtonDB](https://www.protondb.com/app/611660) | High |
| Native Alyx, this headset | Airlock | 44.8 fps median at Balanced (that is the 45 fps half-rate target being met, not headroom); 33 fps at Glovebox's settings; display dropped to 45 Hz after about 11 minutes of heat | `docs/HANDS_GOAL.md:43-48`; `docs/HOW-IT-WORKS.md:41` | High |

### 3.2 What it adds up to (inference)

Two anchors give a range. The Frame anchor says Fallout 4 VR runs, roughly, on ARM with FEX. The WineVision
anchor says today's visionOS stack ran one title (Moss: Book II) at about a third of what Frame manages with it (24–29
fps against Verified, at least 72). Which builds each side ran is unknown, so the gap may shrink with Airlock's own
runtime and FEX's newer defaults.

| Scene (used later as the benchmark scenes) | If Airlock matches Steam Frame | If the WineVision gap holds | Planning number |
|---|---|---|---|
| Vault 111 (interior) | 25–40 fps | 10–18 fps | about 20 |
| Sanctuary and Concord (open world) | 18–30 fps | 8–14 fps | about 14 |
| Diamond City and Boston (dense) | 12–22 fps | 6–10 fps | about 10 |

All numbers are new game frames per second, reprojected to 90 Hz, at low settings and about 1,500 px per eye. They are
guesses (low confidence), not measurements. The first real numbers come from M4 (x64 CoreMark against arm64 CoreMark on
the headset, which gives the true translation cost) and from the Mac triage (CPU frame time per scene, section 4).

Why the CPU and not the GPU (inference): Packo Jacko saw no gain from lower settings; the PC community calls the game
CPU-heavy; FEX must emulate x86 memory ordering in software because visionOS gives apps no hardware ordering mode
(inference, ANY_GAME §5). Since [FEX-2406](https://github.com/FEX-Emu/FEX/releases) vector and memcpy ordering are off
by default and scalar ordering stays on. MSVC's volatile metadata needs compiler support (Visual Studio 2019 or later)
that the 2018 exe very likely lacks (inference), but [FEX-2510](https://github.com/FEX-Emu/FEX/releases/tag/FEX-2510)'s
Extended Volatile Metadata (EVMD) exists for exactly such binaries: the user names code ranges where TSO emulation can
be turned off, for example `FEX_EXTENDEDVOLATILEMETADATA=iw4sp.exe\;0xe9da0-0xe9ec7` (high). That is a real lever for
this CPU-bound title, and the frozen 1.2.72 exe keeps such offsets stable. The release notes describe it for Linux;
whether it carries over to Airlock's Wine/visionOS build is inference (steps 6 and 12).

### 3.3 What is unknown

- Any measured frame rate for Fallout 4 VR on any ARM device (the Frame reports are qualitative).
- The real RAM and VRAM working set of Fallout 4 VR at low settings (no public measurement).
- Whether the game draws each eye with separate draw calls, which would roughly double the translated CPU work over the
  flat game (inference; it submits one double-wide texture, which says nothing about how it draws it).
- Valve's per-app FEX settings for 611660, if any (needs PICS with a sign-in).
- How SteamStub and the runtime behave with the JIT helper attached as a debugger: detection, and exception throughput
  (section 7, risk 3).
- Whether FEX's code cache covers code that SteamStub decrypts in place (section 4, step 6).

---

## 4. The path

### 4.1 Steps, in order

| # | Step | What it proves | Effort (one developer) | Needs | Alyx kit rebuild |
|---|---|---|---|---|---|
| 0 | Your decisions (section 8) | Which routes are allowed | — | You | No |
| 1 | **Census, exe only** (part of M2) | SteamStub on your copy, PE header and relocations, imports, interface strings, OpenVR DLL version, redist depot names | 2–4 days on top of M2 (with step 2, about 1–2 wk) | Your Steam sign-in; M2's `--list`; under 1 GB (inference) | No |
| 2 | **Mac triage A**: the game in CrossOver 26.3 with Steam running | The stub decrypts under Wine; whether it insists on a relaunch through Steam; network calls; what happens without a VR runtime; DLLs it loads; audio with and without GStreamer | 2–4 days plus the download | Ruling 3 (Steam in CrossOver); about 30 GB on an external drive | No |
| 3 | **M1, the JIT gate**, plus an exception-throughput test (in parallel from day one) | JIT code runs in an immersive app on your headset for 30 min; exceptions stay fast with the helper attached and after it detaches | 2–3 wk (1–2 wk, 2–4 days tooling, 2–3 days for the exception test) | — | No (probe app) |
| 4 | **D2a, a Steam session spike** (beside M1, no Wine) | Valve's ARM64 Linux client runs as threads in-process, signs in on the headset and answers `BIsSubscribedApp(611660)`; Alyx's own `SteamAPI_Init` succeeds | 3–4 wk, go/no-go (inference) | Your D2 choice (option C allowed for the spike) | No (lab build, not shipped) |
| 5 | **MT on Fallout 4 VR**: the game on the Mac talking to Airlock's shim | Interface versions, keyboard and fallbacks, fades, texture hand-off, controller scheme by function, input per UI mode, haptics, time scaling, peak memory (a hard gate before any M4 spend on this title) | 4–7 wk | Step 2; the x86_64 klvr host-mode spike from ANY_GAME MT | No (winlab worktree) |
| 6 | **M4a + M4**: winlab shell and the Windows runtime, plus WMA decode | x86 code, Wine and D3D11 run on the headset; real FEX cost; dialogue plays | 26–38 wk (ANY_GAME's 24–34, plus 2–4 for WMA decode) | M1 and D2a pass; step 5's memory gate; toolchain and disk | No |
| 7 | **Memory tier** | A VRAM cap, a swap tier for GPU images and a bounded JIT pool keep the game under the ceiling | 3–6 wk (inference) | M4 | No |
| 8 | **D2b, the Steam session for the Windows game** | `lsteamclient`, the `steam_helper` duties and the client's app-launch path work in-process; the stub and Steamworks get real answers from Valve's code on the headset | About 12–26 wk (inference); unbounded until D2a passes | D2a; Wine in one process from M4 | No (winlab) |
| 9 | **M5**: the `vrclient` bridge and a test scene | D3D11 eye texture reaches the compositor; hands reach a Windows app | 4–6 wk | M4 | No |
| 10 | **Fallout 4 VR shim pack** (this title's M5b) | Keyboard, HMD identity, events, frame-rate report and floor, slower cadences, haptic hold | 3–7 wk | winlab worktree; step 5's results | No (ships with K1) |
| 11 | **Hands for Fallout 4 VR** (Swift, on top of M0 and M3) | The gesture table in section 6, built per UI mode, host-tested and replayed | 4–6 wk, any time after M0 | M0, M3; step 5's per-mode log | No |
| 12 | **M6-F4**: playable with hands, behind a measured gate | Section 5's budget holds; the exit gate below | 6–12 wk | Steps 6–11 | No |
| 13 | **M8 (K1)**, or keep it in winlab (ANY_GAME question 7) | One app | 3–5 wk | Step 12 | **Yes, K1** |

**Two numbers** (inference), both assuming M1 and D2a pass; D2b is unbounded until D2a does.
- **Calendar time, if agents or a second person carry the side tracks.** The critical path is M1 (2–3) → M4a + M4
  (26–38) → D2b (12–26) → M5 (4–6) → M6-F4 (6–12): 50 to 85 weeks. Add 10% for keeping the private Wine, FEX, DXMT and
  DXVK forks rebased (they are permanent, `docs/ANY_GAME.md:466`) and 2–4 weeks for visionOS updates that break the JIT
  helper: 57 to 98 weeks, **about 13 to 23 months**. Steps 1, 2, 4, 5, 7, 10 and 11 run beside the critical path in this
  model, and D2b could start inside M4 once Wine runs in one process. Headset sessions, signing and the single device
  still serialize some of that work, even with agents.
- **One developer's total effort, strictly serial.** Steps 1 to 13 add up to 71 to 122 weeks. With the same fork and
  visionOS allowances: 80 to 138 weeks, **about 18 to 32 months** (M8 included; about 3–5 weeks less if the game stays
  in winlab).

Which step retires which risk (numbers from section 7). The Mac steps run x86 Wine under Rosetta, with a separate
Windows Steam client, GStreamer, macOS memory accounting and no JIT26, so they only approximate several of these.

| Risk | Retired by | How | What the Mac steps can show |
|---|---|---|---|
| 1 JIT | Step 3 (M1) | 30 minutes of JIT code in an immersive app on the headset | Nothing |
| 2 Steam session | Step 4 (D2a), then step 8 | Valve's ARM64 client signs in in-process; then the stub decrypts on the headset | Only that the stub decrypts under Wine with Valve's Windows client |
| 3 Debugger | Step 3 (exception test), then step 6 | Exception throughput with the helper attached and detached; the stub run on the headset | Detection, roughly (lldb on the Mac is a different mechanism) |
| 4 Memory | Step 5 (gate), then step 6 | Mac peak at Low; the headset footprint under FEX | An approximation (Rosetta, macOS accounting, several processes) |
| 5 CPU speed | Step 6 | x64 CoreMark against arm64 CoreMark on the headset | Relative CPU frame times only. An earlier FEX-cost number can come from running M4's x64 test programs under FEX in an arm64 Linux VM on this Mac (inference: it measures FEX, not visionOS) |
| 7 Keyboard | Step 5, then step 10 | The name screen with the stub, `KeyboardDone` and keyboard events; visionOS text entry over the immersive space | Everything except the immersive-space keyboard |
| 8 Input scheme | Step 5 | The function test with and without the Oculus identity | All of it |
| 9 Audio | Step 2 (GStreamer off), then step 6 | The voice format and silence; WMA decode on the headset | Only with winegstreamer disabled |
| 10 AVX | Step 6 | A VEX test under FEX | Nothing (Rosetta, not FEX) |
| 11 Rendering | Steps 2 and 6 | DXMT in the main menu; DXMT on the headset | Most of it |
| 14 Stutter | Step 12 | p99, maximum and stalls on a first and a second run | Little (no FEX, no headset caches) |
| 15 Slow motion | Step 5 | Game time against wall time at 10, 15 and 22.5 fps | All of it |

### 4.2 Step details

**Step 1. Census, exe only (M2 slice).** It runs with your sign-in. M2 adds `--list` to `steamctl fetch`
(`launcher/Sources/steamctl/Fetch.swift`). `--include` already exists, as a path-prefix filter rather than a glob
(`Fetch.swift:10, 53, 74`), so the census lists depot 611661 first and then passes the exact `.dll` and small text-file
paths it found to `--include`. It fetches all of depot 611662 (the exe, 66 MB), those files from 611661, and the
manifests of 228984 and 228990. `tools/win_census.py` (new, M2) records:
- the exe's SHA-256. If it equals the public profile's packed hash (`680de0e1…`), the profile's section table applies
  to your copy, which confirms the `.bind` section without decoding anything;
- the PE header's `DllCharacteristics` (is `DYNAMIC_BASE` set?), the relocation directory's size and `SizeOfImage`.
  All sit in the unencrypted PE header; none needs the stub's own header decoded. The image base is `0x140000000` and
  `.bind` ends at RVA `0x6E5EED0` (exe profile), so the image spans about 110 MB. If the exe has no relocations, Wine
  must map it at exactly `0x140000000`–`0x146E5F000`, so winlab reserves that range at process start. That range lies
  in the app's usable address space, where the app binary and early heaps also land (inference);
- the PE import table (imports are readable even though `.text` is encrypted, inference): `d3d11`, `dxgi`, `xaudio2_7`,
  `x3daudio1_7`, `MSVCR110`, `steam_api64`, `openvr_api`, Bink;
- `openvr_api.dll`'s file version, and the `IVR*_0xx` strings in the exe's `.rdata` (inference that they sit there);
- the names of the files in the redist depots, which settles the VC++ 2012 / DirectX June 2010 inference;
- whether `bink2w64.dll` and the NVIDIA Flex DLLs ship (settles the Bink dispute).
It cannot read: AVX use, the D3D feature level or SteamStub's option flags (all inside encrypted code or an obfuscated
header; reading the header would mean decoding it the way Steamless does, which needs your ruling, section 8).

**Step 2. Mac triage A.** On this Mac, CrossOver 26.3 (ships DXMT and D3DMetal 4.0b2) and Game Porting Toolkit 3.0 are
installed (ANY_GAME §2). Steps:
- Install Valve's Windows Steam client in a CrossOver bottle and sign in yourself. This is a Mac-side tool use, like
  GPTK; nothing from it ships. `docs/ROADMAP.md:40` bans driving Valve's Windows client in Airlock, so this needs your
  explicit yes (section 8).
- Put the Steam library on the external drive (27.2 GB). This Mac had 17 GiB free at 22:26 on 2026-10-21, 12 GiB by
  about 22:45, and under 1 GiB from about 22:53, when the disk filled (`df`).
- `tools/f4vr_mac_triage.sh` runs the launches below and writes each one's Wine log, memory samples and a summary to
  `sessions/f4vr-mac/` (`check` first; then `steam`, `direct`, and the `--net` and `--no-gstreamer` variants).
- Launch `Fallout4VR.exe` from Steam with `WINEDEBUG=+loaddll`. Record whether the stub decrypts (the game gets as far as
  its own VR start-up; flat Fallout 4 runs this way on Macs, so expect yes), the VR start-up error with no runtime, the
  DLLs loaded, and memory at that point.
- Launch it a second time directly, with Steam running, and record whether the stub insists on a relaunch through Steam
  (this decides how much of the client's launch path D2b must reproduce, step 8).
- Run once with `WINEDEBUG=+winhttp,+wininet,+secur32` and once with the network blocked; record any HTTPS or
  Bethesda.net attempts and whether the game still starts.
- Reproduce the headset's audio case: `WINEDLLOVERRIDES=winegstreamer=d` with `WINEDEBUG=+xaudio2`. Confirm that the
  voice format is `WAVE_FORMAT_WMAUDIO2` (0x0161) and whether dialogue goes silent. With GStreamer present, CrossOver
  will play dialogue normally and hide the gap.
- Compare DXMT and D3DMetal (GPTK 3.0) in the main menu if the game shows one without VR (inference; it may exit
  first).
- Launch once more with CrossOver's Wine started under `lldb`. This is a rough proxy for detection only: lldb on the Mac
  is a different mechanism from the headset's JIT helper and says little about exception throughput (step 3, section 7).
- If you say no to ruling 3, nothing gets Fallout 4 VR past the stub on the Mac. Then MT runs on a DRM-free
  legacy-input title instead (Deadly Hunter VR, if the census finds no SteamStub on it), and Fallout 4 VR's triage
  waits until D2a passes.

**Results so far (2026-10-22, first launch, CrossOver 26.3, D3DMetal, no VR runtime):**
- **The stub decrypts under Wine (high).** Launched through Steam (signed in), `Fallout4VR.exe` started in its `.bind`
  section (the stub; entry point `0x146E34310`), loaded `steamclient64.dll` 0.9 s in, and 3 s in crashed inside
  `.text` (`0x140D8DF78`), the game code that is encrypted on disk. Execution only reaches `.text` after the stub has
  decrypted it and handed over.
- **It then crashes because no VR runtime is installed (confirmed).** With file tracing, the game reads its data
  (`.esm` plugins and `.ba2` archives), then `openvr_api.dll` starts up and opens
  `C:\users\crossover\AppData\Local\openvr\openvrpaths.vrpath`, OpenVR's pointer to the installed runtime. Wine
  answers not found (`c000003a`), and the next event, 6 ms later, is an unhandled null-pointer read on the main thread
  at `0x140D8DF78` (`EXCEPTION_ACCESS_VIOLATION`, read of address 0), with no error message. The game does not check
  that OpenVR failed to start. So the triage cannot reach the main menu, audio or memory figures until something
  answers OpenVR through that file: step 5's shim, or a minimal stand-in runtime first. This also confirms step 5's
  route: `openvrpaths.vrpath` is where the game looks, so pointing it at Airlock's runtime is enough to be found.
- Static imports, loaded before any game code: `steam_api64.dll` and `openvr_api.dll` from the game folder,
  `X3DAudio1_7`, `msvcr110`, `d3d11`, `dxgi` (Wine builtins). Peak physical footprint before the crash: 246 MB.
- Practical: Steam asks for the game's licence on the first launch, and only one Steam client per account can be
  online. Starting the Mac's own Steam app replaced the CrossOver session ("Session Replaced"), and the launch then
  stopped at a failed cloud sync. Keep the Mac Steam app closed during these runs. Steam's windows in CrossOver are
  also invisible to Claude's screen control (a helper process it cannot be granted), so licence and other dialogs are
  yours to click.
- **Started directly (with Steam running), the game hands itself to Steam:** it loads `steamclient64.dll`, looks for
  `steam_appid.txt`, and 0.36 s later runs `steam://run/611660//`, so Steam starts a fresh copy. With the variables Steam
  itself sets for a game it launches (`SteamAppId` and `SteamGameId` = 611660, as F4SEVR's loader does), it runs in
  place and Steam counts it as a game process; ownership is still checked against the running client. For D2b (step
  8) this means the in-process client must also answer the relaunch request, or Airlock sets those variables.
- The script's `--steam-env` sets those variables for `direct` runs; with the bottle's
  `HKCU\Software\Wine\WineDbg\ShowCrashDialog` set to 0 (done 2026-10-22), crashes go to the log without a dialog.
- **SteamVR's null headset does not get it further (2026-10-22).** SteamVR (build 25998080) installed in the bottle,
  registered in `openvrpaths.vrpath`, with `driver_null` forced (`steamvr.vrsettings`). The game finds the runtime and
  starts `vrserver`, which loads the null headset, but SteamVR's compositor fails at start-up under both D3DMetal and
  DXMT (`winemetal.dll` confirmed): its D3D11 device is created, then "Failed to create shared frame info constant
  buffer", `VRInitError_Compositor_CreateSharedFrameInfoConstantBuffer`. Neither CrossOver 26.3 backend supports the
  cross-process shared D3D11 resources SteamVR is built on. The game's client waits 5 s for `VR_CompositorPipe`, gives
  up, and the game crashes at the same address. So stock SteamVR cannot be the Mac stand-in; the runtime has to keep
  everything in the game's process, as Airlock's does (step 5). This matches the texture hand-off risk in step 9.
- **Main menu reached with Airlock's own runtime (2026-10-22, high).** Airlock's OpenVR shim built for Windows as
  `vrclient_x64.dll` with a null display (branch `airlock/winlab`: `make win64`; it accepts each submitted frame and
  drops it, paces `WaitGetPoses` at 90 Hz, and reports a fixed head pose and two Touch controllers), installed at
  `C:\AirlockVR\bin\` in the bottle and registered in `openvrpaths.vrpath` (SteamVR's entry kept as
  `openvrpaths.vrpath.steamvr-backup`; `tools/f4vr_mac_triage.sh runtime steamvr|airlock` switches). The game loads it,
  passes the title screen on a scripted controller press, and sits at its main menu (NEW, LOAD, SETTINGS, CREW, QUIT)
  for as long as it is left there (tested to 180 s), under both D3DMetal and DXMT, confirmed by an independent rerun
  with a window capture. Nothing past the menu has been tried yet.
  - OpenVR as used: `IVRClientCore_003` through `VRClientCoreFactory`, then `IVRSystem_019`, `IVRCompositor_022` and
    `IVRRenderModels_005` (not the `_017`/`_021` named inside `openvr_api.dll`); no unimplemented call. The runtime
    path is `<runtime>\bin\vrclient_x64.dll`, not `bin\win64`.
  - Frames: one double-wide D3D11 texture per frame, 4608x1824 `R8G8B8A8_UNORM`, one sample, submitted for each eye
    with bounds u 0-0.5 and 0.5-1, steadily at 90 per second (null display at the headset's 2304x1824 per eye).
  - Memory at the menu (a floor, not the gate): game resident 1.42-1.49 GB, game plus Wine's processes 1.70-1.95 GB,
    game physical footprint 3.7-3.9 GB (macOS counts its Metal allocations there). Step 5's gate needs the gameplay
    scenes at Low and Medium textures.
  - Knobs: `KLVR_HMD_IDENTITY=oculus_rift`, `KLVR_APP_KEY=steam.app.611660`, and the Windows platform's
    `KLVR_HOST_INPUT` (scripted presses; repeated B presses at 40-85 s reliably pass the title screen, one trigger
    press was once missed), passed with the script's `--env`.
  - Side findings: CrossOver Steam's own client loads the registered runtime as its watchdog; the Windows build refuses
    it. This mingw-w64 (GNU as 2.47 snapshot) bound several weak definitions in one COFF object to the wrong
    functions, so the Windows build generates its stubs instead of using weak symbols. A long-running bottle once
    filled a run's log with CrossOver `msync: node memory pool exhausted` lines (6.2 GB); restarting the bottle cleared
    it.
- **Gameplay reached on the Mac (2026-10-22, run `steer-c`), then paused by your choice to focus on the headset.**
  A live control channel (`KLVR_HOST_CONTROL`, Windows build; `tools/f4vr_mac_triage.sh --control`, `control`,
  `capture`, `scenes`) steered a NEW game into the pre-war house, which autosaved. Not reached: the name screen at the
  Vault-Tec representative, and Vault 111.
  - Memory in the pre-war house at default settings and the headset's eye size: game resident about 3.0 GB, game plus
    Wine 3.3 GB, physical footprint 6.9-7.8 GB (Rosetta and macOS accounting, Metal allocations included). Already
    above section 5.1's 7.2 GB ceiling in a small interior, so Low textures and the memory tier are needed (inference:
    the headset figure under FEX will differ).
  - A NEW game needs Microsoft's `msvcr110.dll` (the bottle has it from the game's install script): Wine's lacks the
    Concurrency Runtime calls it makes and the game aborts 16 s into the load (`--native-crt`), and Microsoft's then
    needs `KLVR_WIN_SERIAL_FLUSH=1` to avoid a CrossOver deadlock in the first load. Voice and sound need Microsoft's
    `XAudio2_7.dll` (`--native-xaudio`), since CrossOver's GStreamer does not decode the game's xWMA. Both matter for
    M4's runtime on the headset.
  - The game drew Vive wands, so it chose the wand control scheme even with `KLVR_HMD_IDENTITY=oculus_rift` (to check
    in step 5: which property it keys on).
- Not yet run: the `--net` and `--no-gstreamer` variants; they need the game past OpenVR start-up first.

**Step 3. M1** as in ANY_GAME, plus an exception-throughput test. On Darwin a debugger holds the task's exception
ports, so with the JIT helper attached, every host exception the runtime does not take on its own ports reaches the
helper first: SIGSEGV from FEX's self-modifying-code tracking, Wine's guard pages and write-watches, and any `brk` FEX
raises (for a guest `int3`, and inline for its own suspend checks). Madeira measured whole-task stalls of about 54 s
with StikDebug alive and fixed them by taking the thread- and task-level exception ports itself (Madeira
`build/ntdll-unix/signal_arm64_ios.c:6406-6476`; GPL, so only the idea, rewritten). SteamStub decrypts 46 MB of `.text`
in place, and stubs of this kind are commonly exception-heavy (inference). The test: thousands of in-process SIGSEGV
per second, plus guest `int3` under FEX, with the helper attached and after it detaches; record latency and
correctness. If the attached mode is slow, "pool prepared, then detach" becomes the required mode for Windows titles.
M1 as planned only tests generating and running JIT code, not exception throughput.

**Step 4. D2a, a Steam session spike (3–4 weeks, beside M1, no Wine).** Most of option C (step 8) does not need Wine.
It needs Valve's ARM64 Linux client running in-process through Klepton, signing in on the headset and confirming
ownership. Klepton already runs ARM64 Linux code on the device, and Alyx's own `libsteam_api` already looks for a
client: it logs `SteamAPI_IsSteamRunning() did not locate a running instance of Steam` and tries to `dlopen`
`~/.steam/sdkarm64/steamclient.so`, which fails only because no translated library and no running client exist
(`KL_DYLIB_ONLY`; `sessions/20261021-1849/klepton-boot.log:304-307`). The lab already pins the SDK client's hashes, but
its service and session environment needs a visionOS adaptation (`docs/ANY_GAME.md:1150-1151`). Pass means: Valve's
ARM64 client runs as threads in Airlock's process, signs in on the headset, answers `BIsSubscribedApp(611660)`, and
Alyx's own `SteamAPI_Init` succeeds. It runs in a lab build and ships nothing. If it fails, choose another first Windows
title (The Forest, or Borderlands 2 VR if the census finds no SteamStub) before any M4 spend on Fallout 4 VR.

**Step 5. MT on Fallout 4 VR.** ANY_GAME's MT, with Fallout 4 VR in place of The Forest: the x86_64 klvr host-mode
spike (1–2 weeks, unproven), the prefix's `openvrpaths.vrpath` and `C:\vrclient`, and Proton's `vrclient_x64` on the
Mac. Fallout 4 VR needs Steam running in the bottle (step 2). Record:
- which `IVR*` versions and methods it calls, and every `NOT IMPLEMENTED` line;
- what it does at the name screen with today's `ShowKeyboard` stub, then with a test build that posts `KeyboardDone`
  with the game's default text, then with typed keys reaching Wine as keyboard events (on the headset that would be a
  Bluetooth keyboard paired to it; inference);
- the controller scheme, tested by function, not by the Help screen (the xrizer #365 root-cause comment says Help shows
  Touch prompts even in the reduced scheme): press A/X on an activator, click the right stick to open favourites, click
  the left stick to sprint, and switch Pip-Boy tabs, with and without the Oculus identity, logging the game's response;
- every legacy button and axis edge per UI mode (world, Pip-Boy, Workshop, VATS, dialogue, container or barter,
  lockpick, terminal, character creation), which step 11 needs to build section 6.2 per mode;
- every `TriggerHapticPulse` call (hand, length, timing against trigger edges and game frames), to check the scorecard's
  haptic proxy (section 6.6) before relying on it;
- `FadeToColor`, `SetSkyboxOverride` and overlay calls during loads;
- the submitted texture: type, DXGI format, size and bounds (debug readback, since host mode copies nothing);
- the requested D3D feature levels (DXMT's log);
- whether the opening sequence's videos (Bink) play, and what the mirror window's Present costs;
- game time against wall time at 10, 15 and 22.5 fps, with `KLVR_REPORT_GAME_HZ` on and off and with the 20 Hz floor
  lowered, plus whether Havok's `fMaxTime` behaves at the reported rate (decides the profile's `reportGameHz` and its
  floor; shim pack item 4);
- **peak** memory, not steady, summed over the game and Wine's system processes and excluding the Windows Steam client,
  in Vault 111, Sanctuary and Diamond City at Low and Medium textures. This is a hard gate before any M4 spend on this
  title: above about 5.5 GB peak at Low in Diamond City, stop, or cost the memory tier first (section 5.1). It is a
  proxy: Rosetta, not FEX, and macOS, not visionOS;
- CPU frame time per scene, for the same reason only as a relative guide.
Limits: no real hand input on the Mac; Mac frame rates say nothing absolute about the headset; CrossOver's GStreamer
hides the xWMA gap unless it is disabled (step 2).

**Step 6. M4a + M4** as in ANY_GAME, with these changes for this title:
- The Mono benchmark no longer gates the first game (it still gates The Forest). Add an x64 multithreaded C++ test
  (lock-free queue plus a job system) run under FEX's ordering modes (scalar on with vector off, the post-2406
  default; all on; all off), to see which modes are both correct and fast. Run it once more with FEX-2510's EVMD
  ranges declared over its copy loops, to check that EVMD works in the Wine/visionOS build at all (inference).
- Check that FEX runs AVX and AVX2 code correctly on the M2 (no SVE): a small x64 test with VEX-encoded instructions.
- The D3D11 test scene gets a tessellation pass (god rays are tessellated). DXMT has had tessellation since at least
  v0.40; v0.70 replaced it with a mesh-shader pipeline; use v0.74 or later.
- **WMA decode for XAudio2** (2–4 wk, inference; section 2, Audio). Options: an LGPL decoder object (DMO or MFT) built
  on FFmpeg's `wmav2` under the same CLSID, or a port of GStreamer's iOS release plus `gst-libav`. Madeira prelinks
  GStreamer's iOS release, with FFmpeg's libav, into its executable as winegstreamer's unix side (Madeira
  `build/stages/gstreamer.sh`, `build/ntdll-unix/winegstreamer_unixlib_ios.c`); its integration is GPL, so only the
  idea carries over. A yes on ruling 8 removes this item.
- Early on, check whether FEX actually caches `Fallout4VR.exe`'s code. FEX's Windows code cache keys an image by its
  section file path (FEX `Source/Windows/ARM64EC/Module.cpp`, `HandleImageMap`) and validates cached blocks against
  guest code (`FEXCore/Source/Interface/Core/CodeCache.cpp`, `Validate`), but SteamStub decrypts `.text` in place, so
  the bytes executed differ from the file's (the exe profile: `.text` does not match between packed and unpacked). The
  cache may therefore miss the 46 MB that matter (inference). If it does, budget a fix in the fork. Log every FEX
  code-buffer flush: a full pool makes FEX flush and retranslate, which stalls frames (inference).
- The winlab display driver makes the mirror window's Present a no-op or a 1×1 copy, and measures it. The profile never
  reports an NVIDIA vendor ID for 611660.

**Step 7. Memory tier** (3–6 wk, inference). Section 5.1's central estimate is above the ceiling, so the Madeira-style
budget becomes costed work, written from scratch (Madeira's code is GPL): a VRAM cap for DXMT, a swap tier for GPU
images, and a bounded JIT pool sized for FEX's code plus Wine's ARM64EC PE modules. Drop it only if step 5's Mac peak
and M4's headset numbers land under the ceiling.

**Step 8. D2b, the Steam session for the Windows game.** It needs Wine in one process, so it follows M4. ANY_GAME §8
question 3 lists three options. For a SteamStub title (inference throughout):
- **Option A** (Airlock's own Steamworks client) would have to answer the stub's own checks, which run in an encrypted
  DLL embedded in the stub ([Steamless](https://github.com/atom0s/Steamless) `Steamless.Unpacker.Variant31.x64`) and
  talk to Steam's internal client interfaces, which are not documented. Answering those from Airlock's code looks like
  the "Steam emulator" ANY_GAME §5 bans, even though Airlock really checks ownership. ANY_GAME §8 question 3 calls A
  "fully within current rules" (`docs/ANY_GAME.md:1138`); this plan reads it differently for SteamStub titles only. You
  settle which reading holds (section 8, item 1). My reading: A does not fit Fallout 4 VR.
- **Option B** (Valve's Windows client under Wine) is banned by `docs/ROADMAP.md:40`.
- **Option C** (Valve's official Linux ARM64 client, run through Klepton's ARM64 Linux path, with Proton's
  `lsteamclient` as the game's `steamclient64.dll`) keeps Valve's own code answering. Proton runs SteamStub games this
  way every day on x86, and Steam Frame does it on ARM64 (inference from Frame running the game). Open problems: the
  client must run as threads in Airlock's process (no child processes on visionOS), its `steamclient.so` must be
  translated by `klepton-ld`, it must sign in by itself on the headset (no tokens through files), it costs memory
  (section 5), and `lsteamclient` is under the Steamworks SDK licence (ANY_GAME §5). D2a (step 4) settles the first
  four before any of this is built.
- **The `steam_helper` duties.** On x86, Proton gets SteamStub past its checks through `steam.exe` (`steam_helper`), not
  `lsteamclient` alone. `steam_helper` writes `HKCU\Software\Valve\Steam\ActiveProcess` `pid`, creates the
  `Steam3Master_SharedMemLock` and `Global\Valve_SteamIPC_Class` events and hidden Steam windows, sets `SteamPath` and
  `ValvePlatformMutex`, runs `steamclient_init_registry`, and writes Steam's config and library files
  ([`steam_helper/steam.c`](https://github.com/ValveSoftware/Proton/blob/proton_10.0/steam_helper/steam.c)
  `:65-70, 207-221, 644-680, 830-852`). D2b does all of these in-process, with `ActiveProcess` set to the app's own pid.
- **The client's app-launch path.** Valve's Linux client launches a game by spawning a compatibility-tool process,
  which visionOS forbids. Klepton has to turn that spawn into an in-process start of the Windows runtime. Making the
  in-process client believe it launched 611660 may itself need undocumented client interfaces, the same objection this
  plan raises against option A. Step 2 records whether the stub insists on a relaunch through Steam.
- Effort: about 12–26 weeks after D2a's 3–4 (inference), and unbounded until D2a passes. The earlier 8–16 weeks was
  borrowed from M9, most of which is Phasmophobia, OpenXR, microphone and Photon work (`docs/ANY_GAME.md:611-628`).
- If no option works within your rules, Fallout 4 VR stops here (section 7).

**Step 9. M5** as in ANY_GAME. Superseded by `docs/PRIOR_ART.md` section 5 (row M5): skip the DXVK-macOS detour and
take first light from DXMT by copying the eye texture inside `vrclient`'s D3D11 Submit into a keyed-mutex shared texture
on the game's DXMT device and handing its `MTLTexture` and `MTLSharedEvent` to klvr in-process (MacVapoR's method, no
DXMT change). The reasoning below is kept for reference. Earlier this plan said: for first light use DXVK-macOS, since
Proton's bridge hands D3D11 textures over only through DXVK's `IDXGIVkInteropSurface` ([`vrcompositor_manual.c`](https://github.com/ValveSoftware/Proton/blob/proton_10.0/vrclient_x64/vrcompositor_manual.c)),
and the shim accepts only Vulkan textures (`klvr_compositor.cpp:457-461`), so that path fits both today. DXMT stays the
performance path and needs its own hand-off in the fork. The double-wide eye texture with bounds is already handled
by the shim's Vulkan blit (`klvr_vk_submit.cpp`). OpenComposite (which WineVision uses) is GPL and stays out (ANY_GAME
§4.5).

**Step 10. Fallout 4 VR shim pack.** All in pinned klvr files, so developed in the winlab worktree and shipped only with
K1 (ANY_GAME M8).

| # | Gap | Today | Work | Effort |
|---|---|---|---|---|
| 1 | **SteamVR keyboard** | `ShowKeyboard` (all versions) is a weak stub returning error 1; `GetKeyboardText` is a stub returning 0 (`generated/klvr_vtables.inc:305, 431-437`); no keyboard events can be sent (`push_event` only at `klvr_core.cpp:418-420`, `klvr_system.cpp:129`) | `ShowKeyboard` succeeds and opens visionOS text entry; `KeyboardCharInput`, `KeyboardDone`, `KeyboardClosed` events; `GetKeyboardText`; `HideKeyboard`. A first version may post `KeyboardDone` with the game's default text. Whether visionOS can show its keyboard over a Compositor Services full immersive space is unverified, so probe it early (the M1 probe app or M4a). While the keyboard is up, visionOS takes hand input for typing, so Airlock suspends gesture publishing until text entry closes. Fallbacks: `KeyboardDone` with the default name, then an in-scene keyboard | M (1–3 wk) |
| 2 | **HMD identity** | HMD says `klepton` / `Apple Vision Pro` / `Apple` / `AVP-KLEPTON-0`, and has no `Prop_ControllerType_String` (`klvr_system.cpp:203-216`) | A per-profile knob (proposed `KLVR_HMD_IDENTITY=oculus_rift`): `oculus`, `Oculus`, `Oculus Quest2`, ControllerType `rift`, as in xrizer PR #430, plus an Oculus-format `SerialNumber_String` and ControllerType `oculus_touch`, as in the xrizer #365 root-cause comment. Which property the game keys on is unknown (`rift` against `oculus_touch`); step 5 tests both, by function. Alyx keeps today's values | S |
| 3 | Events and pause | `ShouldApplicationPause` always false, `IsInputAvailable` always true (`klvr_system.cpp:424-428`); no Quit or focus events | Quit, input-focus and dashboard events tied to visionOS backgrounding (Digital Crown) | M |
| 4 | Reported display rate | `Prop_DisplayFrequency` reports the game's rate, clamped to 20 Hz minimum, on by default (`klvr_compositor.cpp:815-839`). The code's comment records that Alyx steps its clock by one display period per frame | Below 20 fps the report stays at 20. If Fallout 4 VR steps its clock the same way, at the planning rates (14 fps outdoors, 10 in Diamond City) the world runs at about 50–70% speed (inference). Make the floor a per-profile value, set with `reportGameHz` from step 5's measurement at 10, 15 and 22.5 fps | S |
| 5 | Threads | The game polls controller state on its own OpenVR thread and submits from a loading-screen thread | Review `legacy_controller_state` and Submit for thread safety (they were exercised by Alyx's threads only) | S–M |
| 6 | App key | Hard-wired to `steam.app.546560` (`klvr_misc.cpp:174`) | From the game (ANY_GAME §4.5, K1 item) | S |
| 7 | Render models | Always InvalidModel (`klvr_misc.cpp:131-136`) for the very names the shim reports (`oculus_quest2_controller_left/right`, `klvr_system.cpp:227-229`) | Check the game's fallback in step 5; serve a simple Touch model only if needed | S–M |
| 8 | Fades | `FadeToColor` recorded, never drawn (`klvr_compositor.cpp:117-136, 740-797`) | Composite the fade colour, if step 5 shows the game uses it | S–M |
| 9 | Slower cadences | Pacing assumes half rate, 45 fps at 90 Hz (`docs/HOW-IT-WORKS.md:41`) | Stable 1-in-3 (30 fps) and 1-in-4 (22.5 fps) cadences, and graceful handling below that without breaking hand-pose timing | M |
| 10 | Haptic hold | Each `TriggerHapticPulse` plays as a buzz exactly as long as the pulse (`klvr_input.cpp:1119-1124`), at most about 4 ms | Hold each pulse until the next game frame (extend the buzz across one frame interval), if step 5's haptic log shows the game re-firing pulses for longer buzzes | S |

Haptics are wired: `TriggerHapticPulse` reaches `kl_ovrp` (`klvr_input.cpp:1119-1124`,
`platform/klvr_platform_klepton.c:755-760`); bare hands feel nothing, Sense controllers do. Low frame rates will make
them choppy (inference). The legacy API gives a one-shot pulse of at most about 4 ms, re-fired every frame for longer
buzzes ([F4VR-CommonFramework](https://github.com/ArthurHub/F4VR-CommonFramework) `src/vrcf/README.md`, about mods; that
the vanilla game does the same is inference). At 15–22 game fps the gaps between re-fires are 45–66 ms, so sustained
rumble feels like separate ticks; item 10 fixes that.

**Step 11. Hands for Fallout 4 VR** as in section 6, built per UI mode from step 5's log.

**Step 12. M6-F4, playable with hands.**
- A GameProfile for 611660: depots 611661, 611662, 748772 and the two redist depots; the prefix layout; English only.
- Saves: map `WinMyDocuments` to the prefix's Documents in `GameProfile.cloudRoots` (`GameProfile.swift:14`); add the
  prefix's `My Games/Fallout4VR` to the backup list (today `backupKeeps` lists only Alyx paths,
  `LauncherModel.swift:131`). Cloud uploads stay off until you turn them on (`LauncherModel.swift:406`).
- The performance pass of section 5: render size, INI profile, FEX ordering mode, FEX disk cache kept between launches
  ([FEX-2609/2610](https://github.com/FEX-Emu/FEX/releases): works under Wine, stored in `%APPDATA%`, 1 GB cap; whether
  it covers the stub-decrypted `.text` is checked in step 6), a persistent DXMT shader cache, and a scripted warm-up
  route.
- An EVMD pass: profile hot memcpy and copy loops at run time (the `.text` is encrypted on disk, so the offsets come
  from the running image), then declare per-exe ranges with FEX-2510's EVMD. The frozen 1.2.72 exe keeps those offsets
  stable. Each range is checked for correctness, since a wrong range breaks memory ordering (inference).
- `packages/fallout4vr/hands.json`: rev 1 already holds the schema-1 subset of section 6.5's draft; bring it up to date
  with the keys step 11 lands (listed in `packages/fallout4vr/PROPOSALS.md`), and add the scorecard rows.
- **Exit gate:** one 20-minute session that names a new character, leaves Vault 111, fights, uses VATS, throws a
  grenade, uses favourites, switches Pip-Boy tabs, loots with Take All, picks a dialogue option, picks one lock, hacks
  one terminal, builds and scraps one Workshop object, saves and reloads. Logged, in each benchmark scene, on a first
  run and a second run: game frame time median, p95, p99 and maximum, and the number of stalls over 100 ms per minute;
  game time against wall time (drift); display rate changes, heat, peak memory; recognizer latency and end-to-end
  gesture-to-game-action latency in game frames; no jetsam; scorecard against a Sense-controller session. If it misses
  your bar (section 8), it stays in the winlab app.

---

## 5. Memory and performance budget

### 5.1 Memory

The process limit is about 8.2 GB: memory in use plus memory left comes to 8,191 MB in the boot logs (`[hb]
foot=5475M avail=2716M`, `sessions/20261021-1849/klepton-boot.log:20936`; `foot=6559M avail=1632M` in build 92's log,
`sessions/20261017-build92-controllers/klepton-boot.log:35439`), and boot logs report 8021 to 8073 MB available at start
(for example `sessions/20261021-1849/klepton-boot.log:4`). This plan budgets to a ceiling of about 7.2 GB, which leaves
about 1 GB for load spikes, shader-compile peaks and a temporarily larger FEX pool. Native Alyx alone uses 6 to 8 GB
(`docs/HOW-IT-WORKS.md:45`).

| Part | Low | Central | High | Basis |
|---|---|---|---|---|
| Game heap (CPU side) | 3.5 GB | 4.5 GB | 5.5 GB | Flat Fallout 4 users report 4–6 GB on Windows ([thread](https://steamcommunity.com/app/377160/discussions/0/3183345176717727792/), reply #6); OpenComposite's struck-through Fallout 4 VR note mentions the game using over 4 GB, sometimes 6 or 7 ([OpenOVR wiki](https://gitlab.com/znixian/OpenOVR), compatibility page). Both are Windows and probably modded, so low settings may land lower (inference); medium confidence |
| Textures and buffers (GPU side) | 1.0 | 1.3 | 1.5 | Medium textures; Ultra would add about 1–1.5 GB (inference from flat-game VRAM reports) |
| Eye targets, G-buffer, shadows, TAA | 0.4 | 0.5 | 0.6 | Two eyes at 1,500–2,300 px; inference |
| FEX translated code and metadata, plus Wine's ARM64EC PE modules | 0.4 | 0.6 | 0.9 | The exe's `.text` is 46 MB of x86 code; Wine's ARM64EC PE modules execute from the same pool (`docs/ANY_GAME.md:317-320`). WineVision reserves a 640 MB pool (README); Madeira's pool is 896 MB (`build/ntdll-unix/signal_arm64_ios.c:1442`, "the whole 896MB RW alias") |
| Wine | 0.15 | 0.2 | 0.3 | Inference |
| DXMT with LLVM 15 and shader cache | 0.15 | 0.2 | 0.3 | Inference |
| Airlock shell, compositor, ARKit hands | 0.3 | 0.4 | 0.5 | Inference |
| Audio, Bink | 0.1 | 0.1 | 0.1 | Inference |
| Steam session (D2 option C, in-process) | 0.2 | 0.4 | 1.0+ | Unknown; the full Windows client idles near 2 GB ([borncity](https://borncity.com/news/madeira-fuer-iphone-windows-spiele-laufen-ohne-jailbreak-auf-ios/)), the headless part is smaller (inference) |
| **Total** | **about 6.2 GB** | **about 8.2 GB** | **about 10.7 GB** | Against a 7.2 GB ceiling (8.2 GB limit) |

Rules that follow (inference until step 5 measures):
- Medium or Low textures; no high-resolution texture pack; default `uGrids`; the UI render targets at default.
- Measure on the Mac (step 5) before any M4 spend on this title: peak, not steady, summed over the game and Wine's
  system processes, excluding the Windows Steam client. If the game plus Wine peaks above about 5.5 GB in Diamond City
  at Low textures (the 7.2 GB ceiling less the other rows' central 1.7 GB), stop, or build the memory tier first
  (section 7, risk 4).
- The central total is above the ceiling, so the Madeira-style budget (a VRAM cap, a swap tier for GPU images, a
  bounded JIT pool) is costed work: step 7, 3–6 weeks (inference), written from scratch, since Madeira's code is GPL
  and cannot be copied.

### 5.2 Frame time

At 90 Hz the compositor shows each game frame for a whole number of refreshes and re-aims it to your head.

| Game rate | Frame budget | Cadence | In the compositor today |
|---|---|---|---|
| 45 fps | 22.2 ms | every 2nd refresh | Yes (`docs/HOW-IT-WORKS.md:41`) |
| 30 fps | 33.3 ms | every 3rd refresh | No (shim pack item 9) |
| 22.5 fps | 44.4 ms | every 4th refresh | No (item 9) |
| below 22.5 fps | irregular | reproject whatever arrived last | Must not break hand-pose timing |

Where the time goes (inference): the main thread runs game logic, Papyrus (`fUpdateBudgetMS`, 1.2 ms by default) and
render submission, all translated by FEX; the GPU cost follows render size, shadows and post effects. Expect the CPU to
bind first, so render-size cuts help less than in Alyx. Heat is the second limit: if the display drops to 45 Hz, the
game runs at most 22.5 fps. Stutter is a third (inference): DXMT compiles DXBC with LLVM on the same CPU cores FEX
saturates, FEX's code cache may not cover the stub-decrypted `.text` (step 6), and a full JIT pool makes FEX flush and
retranslate. Median and p95 hide those hitches, so the exit gate also records p99, the maximum and stalls over 100 ms
(step 12).

### 5.3 Starting settings

Set through the launcher's checklist, or written by Airlock into the prefix's `My Games/Fallout4VR` INI files if you
allow it (section 8). These are your own config files, not game files.

| Setting | Start value | Why | Source |
|---|---|---|---|
| Render size | Shim recommends about 1,500 px per eye (today 2304×1824, boot log `:435`); `[VRDisplay] fRenderTargetSizeMultiplier=1.0` | The game scales the runtime's recommended size by this value (inference) | [patch notes 1.0.33.0](https://api.steampowered.com/ISteamNews/GetNewsForApp/v2/?appid=611660) |
| God rays | Off (`bVolumetricLightingEnable=0`) | Tessellation cost; DXMT draws white squares | [GamersNexus](https://gamersnexus.net/game-bench/2180-fallout-4-volumetric-lighting-benchmark-and-disable); MacGamingDB. That the key works in VR is inference |
| Anti-aliasing | FXAA (TAA off) | ProtonDB: large gain and scopes work | [ProtonDB](https://www.protondb.com/app/611660) |
| Shadows | `fDirShadowDistance=3000`, `iShadowMapResolution=2048` | Main FPS cost in the flat game | [fo4vr-modlist §3](https://github.com/fwdekker/fo4vr-modlist); flat-game guides |
| Textures | Medium (or Low) | Memory, section 5.1 | Inference |
| Character lighting, weapon debris (Flex) | Off | GPU cost; Flex is NVIDIA-only | PCGW |
| Physics step `[HAVOK] fMaxTime` | Leave default first; test matching the delivered frame time, and check its behaviour at the reported display rate in step 5's time-scaling test | Flat-game advice; whether VR needs it is unknown | Inference |
| Performance mods | None that replace `dxgi.dll` or `openvr_api.dll` (vrperfkit, openvr_fsr, fo4vr_improvements) | They would replace Airlock's own DLLs; the shim already reports Touch | [vrperfkit](https://github.com/fholger/vrperfkit), [f4ovr_improvements](https://github.com/fholger/f4ovr_improvements) |

Upscaling, if needed, belongs in Airlock's compositor (MetalFX), not in the game (inference).

---

## 6. Hands in Fallout 4 VR

### 6.1 What the game reads

- Per hand: buttons A (A/X), ApplicationMenu (B/Y), Grip, System; axis 0 the stick (touch and click), axis 1 the
  trigger, axis 2 the grip; touched bits; the controller pose. All through `GetControllerState`/`WithPose`.
- The shim already reports exactly this Touch layout (`klvr_input.cpp:1092-1117`): face buttons from Swift's A/X and
  B/Y bits, trigger pressed at 0.95 or on the button bit, grip pressed at 0.95, trigger and grip touched whenever their
  value is above 0, stick touch from the virtual stick. Supported buttons and axis types are Touch-shaped
  (`klvr_system.cpp:280-305`). It returns nothing once a game sets an action manifest; this game never does.
- No fingers, no skeletal input. Haptics are `TriggerHapticPulse` only.
- The game treats the Touch stick partly like a Vive trackpad (finger position plus touch) in menus and the favourites
  ring ([Steam thread](https://steamcommunity.com/app/611660/discussions/0/1618346571419241154/)). That suits the
  thumb-slides-on-index virtual stick.

### 6.2 Control mapping

"Touch input" is what the game's own in-game Help screens show for Touch (three screenshots attached to
[xrizer #365](https://github.com/Supreeeme/xrizer/issues/365)), plus Bethesda's
[launch tips](https://bethesda.net/en-US/news/fallout-4-vr-launch-details). "Hands" is the proposal. "Status" says
whether the gesture exists today in `KleptonHandGestures.swift` / `KleptonControllers.swift`.

| Game action | Touch input | Hands gesture | Status |
|---|---|---|---|
| Fire | RT | Right gun curl (Pew, with aim hold) or right thumb–index pinch | Pew exists but is wired only under `#if KL_ALYX_LAUNCHER`: its per-frame update sits inside the block that opens at `KleptonControllers.swift:2031` (`:2031-2044`), with further gates at `:1915, 2107, 2205`; M0 publishes it as a plain trigger |
| Power attack | Hold RT + swing | Hold the right pinch or curl + swing | Exists (pose velocity) |
| Melee, weapon bash | Swing weapon | Swing | Exists; check the pose filter does not damp fast swings |
| Aim down sights | Raise weapon to eye | Pose | Exists; grip and aim offsets per profile |
| Block | Weapon held horizontally | Pose | Exists |
| Reload | Tap R GRAB | Right thumb–middle pinch emits a grip pulse of at least 3 game frames | New output type (pulse); must stay shorter than the grenade hold (threshold unknown) |
| Grenade | Hold R GRAB, release to throw | Ball fist held (not gun posture, thumb off the index), open to throw; throw assist | Grip and throw assist exist; grip mask in gun posture is new |
| Activate, talk; hold to pick up | A or X | Right / left thumb–ring pinch | Exists (Alyx A/X) |
| VATS | B | Left thumb–middle pinch, routed to right B | Cross-hand route is new |
| Favourites | R stick click; choose by stick angle | Right thumb–little pinch held opens it; moving the hand while pinching drives the right stick (with touch) | Selector exists, Alyx-gated; hand-to-stick is new |
| Sheathe weapon | R stick click + a second, unclear icon | Right thumb–little held at least 1 s without moving | Binding unverified |
| Jump | R stick up | Right virtual stick up, suppressed during fast swings and gun posture | Stick exists; speed gate is new |
| Sneak toggle | R stick down | Right virtual stick down, or crouch for real (Realistic Sneak option) | Exists |
| Turn | R stick left/right (World Rotation options) | Right virtual stick, or turn your body | Exists |
| Move (Direct Movement) | L stick | Left virtual stick, grip masked while it is in use | Stick exists; mask is new |
| Sprint | L stick click | Hold the left virtual stick at full deflection | New |
| Teleport | L stick and point | Generic point + pinch (ANY_GAME M3), active only when Direct Movement is off | M3 |
| See the Pip-Boy | Raise and turn the left wrist | Same | Exists (pose) |
| Pip-Boy activate | LT | Right index fingertip taps the left wrist where the Pip-Boy sits (presses LT while touching); or use the Projected Pip-Boy | New |
| Pip-Boy light | Hold L GRAB | Left fist held, thumb not on the index | Exists |
| Menus: select / scroll / back | L stick up/down; R stick up/down; GRAB | Virtual sticks; either fist | Exists |
| Menu confirm | RT (inference) | Right pinch | Exists |
| Swim | LT + RT + swing | Both thumb–index pinches + arm swing | Exists |
| Pause menu | Y or Menu (unverified) | Left thumb–little (Alyx's menu gesture) | Exists |
| Name the character | SteamVR keyboard | visionOS text entry (shim pack item 1) | New |
| System | — | Digital Crown | visionOS |

The table covers the three Help screens, which list world controls only. Not yet mapped, per mode: Workshop and
settlement building (Bethesda's tips: scroll the building pieces with one controller, move items with the other, scrap
the same way; the main quest needs it to build the Signal Interceptor, my knowledge of the game, inference); Pip-Boy
tab and section navigation (A/X and stick clicks, per the xrizer #365 report); Pip-Boy item actions (equip, drop,
favourite, inspect), the map and fast travel; container Take All, transfers and bartering; dialogue choices;
lockpicking; terminal hacking; companion commands (hold activate); character creation (the mirror, face editing, the
S.P.E.C.I.A.L. book); and what happens inside VATS. Step 5 logs every legacy button and axis edge per UI mode. Step 11
then builds this table per mode (world, Pip-Boy, Workshop, VATS, dialogue, container or barter, lockpick, terminal,
character creation), adds gestures or confirms that the generic menu gestures cover each one, and adds each to the
scorecard rows. On the wrist Pip-Boy, X and A pinches made while looking at the left wrist also overlap the visionOS
hand-menu pose (6.8), so the projected Pip-Boy stays the default until that conflict is measured.

One correction to the study's draft: the grip is not published "whenever" the virtual stick is in use. It is published
during stick use only once the other fingers close past 0.75 (or stay above 0.35 after latching)
(`KleptonHandGestures.swift:147-175, 333-346, 436-444`). A loose 0.5–0.75 curl drives the stick with grip 0. The grip
mask is still worth having (a full fist on the stick is common), but it must not break the loose-curl case.

### 6.3 Alyx helpers

| Helper | Carries over? | Notes |
|---|---|---|
| Pew gun curl + aim hold | Yes | No game logic inside; un-gate it from `KL_ALYX_LAUNCHER` and publish as a plain trigger (M0). Its 22 ms and 0.6° were measured in Alyx only, at about 45 fps (`docs/HANDS_GOAL.md:35-36`); at this title's frame rates the game, not the recognizer, sets shot latency (6.6) |
| Throw assist | Yes | Works from pose velocity; Alyx: 100% of peak against 19% for the bare hand. Fallout 4 VR throws on grip release |
| Weapon selector | Adapted | Becomes the favourites ring (hand displacement to stick angle) |
| Pose filter, grip and aim offsets | Yes | Offsets retuned so the barrel follows the index in gun posture |
| Gravity-glove flick | No | No such mechanic |
| Native point-teleport (`kl_hla` hooks) | No | Generic M3 mode instead |
| Slide priority, pistol support | No | Alyx weapons only |
| Lua observers, KLPLAY | No | The scorecard reads shim logs instead (6.6) |
| Optical-fire bits `0x00400000`/`0x00800000` | No | Only the Alyx fire route reads them (`KleptonHandGestures.swift:84-85`); the legacy path ignores them |
| Weapon hand from `SetDominantHand` | No | A legacy game never calls it, so `klvr_input_weapon_hand()` stays "right" (`klvr_input.cpp:1129-1132`). Take it from the launcher and match the game's left-handed mode |

### 6.4 New recognizers and outputs

All Swift, unpinned; each needs a host test and a replay before the headset (`HANDS_GOAL.md` rules).
1. **Pip-Boy tap:** right index tip within about 3.5 cm of a point on the left forearm, in the left grip frame, presses
   LT while touching.
2. **Grip masks:** grip outputs 0 in gun posture and while the stick is latched, and needs a fresh open-then-close to
   re-arm.
3. **Pulse output:** a press sized in game frames from the measured game rate (reload tap).
4. **Cross-hand routes:** a left-hand gesture can press a right-hand button (VATS).
5. **Hand-to-stick selector:** while a pinch is held, hand displacement becomes axis 0 with touch (favourites ring).
6. **Click on full deflection:** sprint, because the virtual stick ends before a stick click is possible.
7. **Speed gate on the right stick:** melee swings must not jump, turn or toggle sneak.

### 6.5 Draft `packages/fallout4vr/hands.json`

This is the draft for step 11. The schema-1 subset is in `packages/fallout4vr/hands.json` (rev 1); the rest is tracked
in `packages/fallout4vr/PROPOSALS.md`. `base: "_default-shooter"` is one of the profiles M0 creates. Keys and values
outside ANY_GAME's schema 1 (§4.4) are proposals: `match.exe`, `doors.openvr.legacyInput`, `hmdIdentity`, `haptics`,
`weaponHand: "launcher"`, `gameSettings`, the per-finger `pinch` table, `grip`, the stick options, `teleport`, `pose`,
`fingers` and `pipBoyTapRadiusM`. `reportGameHz` stays `null` until step 5 measures it.
`pipBoyTapRadiusM`, `selectorRangeM`, `suppressAboveSpeedMps` and the deflection numbers are starting guesses to tune.

```json
{
  "schema": 1,
  "id": "fallout4vr",
  "base": "_default-shooter",
  "match": { "steamApp": [611660], "exe": "Fallout4VR.exe" },
  "doors": {
    "openvr": {
      "controllerType": "oculus_touch",
      "bindingFile": null,
      "legacyInput": true,
      "hmdIdentity": "oculus_rift",
      "skeleton": "off",
      "reportGameHz": null,
      "haptics": "sense-only"
    },
    "openxr": { "hands": "off" }
  },
  "weaponHand": "launcher",
  "gameSettings": {
    "directMovement": true,
    "pipBoy": "projected",
    "realisticSneak": "launcher",
    "activationHelpers": true,
    "leftHandMode": "matchWeaponHand"
  },
  "hands": {
    "right": {
      "trigger": ["gunCurl", "pinch"],
      "pinch": {
        "ring": "A",
        "middle": { "out": "grip", "pulseFrames": 3, "minPulseMs": 120 },
        "little": { "hold": "stickClick", "selector": "handToStick", "selectorRangeM": 0.06, "longHoldMs": 1000 }
      },
      "grip": { "source": "fist", "maskInGunPosture": true, "maskWhileStick": true },
      "stick": { "mode": "thumbOnIndex", "suppressAboveSpeedMps": 0.8 }
    },
    "left": {
      "trigger": ["pipBoyTap", "pinch"],
      "pinch": { "ring": "X", "middle": { "route": "right.B" }, "little": "menu" },
      "grip": { "source": "fist", "maskWhileStick": true },
      "stick": {
        "mode": "thumbOnIndex",
        "clickOnFullDeflect": { "min": 0.95, "dwellMs": 250, "holdWhileAbove": 0.8 }
      },
      "teleport": { "mode": "pointPinch", "active": "whenDirectMovementOff", "owns": ["middle"] }
    }
  },
  "thresholds": {
    "pinchClosedMm": 25, "pinchOpenMm": 50, "dwellMs": 60,
    "stickRangeM": 0.025, "deadzone": 0.2, "pipBoyTapRadiusM": 0.035
  },
  "assists": { "throw": { "windowS": 0.2, "holdS": 0.1, "minPeak": 1.2 }, "aimHold": true, "derivedTouches": false },
  "pose": { "gripRotDeg": null, "gripPosM": null, "aimPitchDeg": null },
  "fingers": "none",
  "helpers": [],
  "routes": null,
  "scorecard": {
    "rows": {
      "shot": "recognizer ms; curl-to-game-shot in game frames (haptic proxy, frame-sized window); gun turn deg",
      "reload": "right grip pulses",
      "grenade": "handed speed / peak",
      "vats": "right B presses",
      "activate": "A/X presses",
      "favourites": "right stick-click opens and selections",
      "pipboy": "LT via wrist tap",
      "sprint": "seconds of left stick click",
      "jump": "right stick up",
      "falsePress": "presses under 60 ms or within 150 ms of tracking loss"
    },
    "baseline": "one PS VR2 Sense session of 611660 on the same build"
  },
  "evidence": "Help screens in xrizer#365; bethesda.net launch tips; HANDS_GOAL Build 97; this plan section 6"
}
```

### 6.6 Scorecard without game hooks

Fallout 4 VR has no KLPLAY. Game-confirmed events come from shim logs: legacy button edges per hand, plus
`TriggerHapticPulse` bursts on the weapon hand matched to a trigger edge as a proxy for "the game fired" (inference:
assumes the game vibrates on each shot; PCGW lists haptics; step 5 logs the haptic calls to check the proxy before it is
relied on). The match window is sized from the measured frame time (for example twice the frame time plus the submit
interval), or the match is made by game frame index. A fixed 50 ms window would be shorter than one planned game frame
(50–100 ms at 10–20 fps) and would mark most real shots unconfirmed.

Two latencies are reported: recognizer latency (target at most 30 ms, near the Alyx figure of 22 ms,
`docs/HANDS_GOAL.md:35`) and end-to-end gesture-to-game-action latency, measured in game frames. Below about 30 fps,
"Alyx quality" can only mean gesture reliability, not responsiveness; the scorecard says so rather than implying
Alyx's feel. The Sense baseline needs the HMD identity fix too, since controllers also go through the shim.

### 6.7 Fingers: options

| Option | What you see | What it needs | Effort | Policy |
|---|---|---|---|---|
| None (default) | Controller models; gestures drive buttons | Nothing | — | Fine |
| FRIK fallback curl | Full body; fingers curl from trigger, grip and capacitive touches | F4SEVR + [FRIK](https://github.com/rollingrock/Fallout-4-VR-Body) (API v2.4, GPLv3); the shim must derive touched bits for A, B/Y and the stick from thumb proximity (FRIK repo, `src/skeleton/HandPose.cpp:30-80`) | S–M (Swift) | In-memory game patching; your ruling |
| Real finger articulation | Your finger poses on the game's hands | A small, open-source Airlock F4SEVR plugin reading the shim's 31-bone skeleton and calling FRIK's `setHandPoseCustomLocalTransforms` (15 bones per hand, FRIK repo `docs/frik-api-v2.md:200-222`) | M–L | Same ruling; F4SEVR plugins must publish source; FRIK licence check |
| Physics hands | Hand collision, grabbing, two-handed weapons | [ROCK](https://github.com/brunocatani/ROCK) on FRIK 0.79+ | — (a mod) | Same ruling |

How the mods would load (inference): F4SEVR's loader normally starts the game suspended and injects
`f4sevr_steam_loader.dll`; in a one-process Wine, Airlock would load that DLL before the exe's CRT starts. The stub
still runs normally (no DRM bypass), but the loader rewrites the exe's import table in memory
(`f4se_steam_loader/main.cpp:65`) and the mods hook game code, which ANY_GAME §5 ("no patched game DLLs") does not
clearly allow. F4SEVR may not be redistributed, so you would download it yourself from
[silverlock.org](https://f4se.silverlock.org/), and it is not from your Steam account.

### 6.8 visionOS conflicts

- Looking at your left wrist and pinching there is the pose visionOS reserves for its own hand menu, which Airlock can
  neither block nor detect (`KleptonHandGestures.swift:107-110`). Whether that menu appears inside Airlock's full
  immersive space is a headset question. Hence the right-fingertip wrist tap and the Projected Pip-Boy as default.
- Whether ARKit keeps tracking a raised, turned left wrist well enough for the wrist Pip-Boy is unverified.

---

## 7. Risks and what would make us stop

| # | Risk | Likelihood (inference) | What we would see | Stop or adapt |
|---|---|---|---|---|
| 1 | M1 fails | Unknown | No JIT memory in an immersive app | **Stop** all Windows titles (ANY_GAME "If M1 fails") |
| 2 | No in-rules Steam session on the headset (D2) | Medium–high | Option C cannot run in-process, cannot sign in, or does not fit in memory (D2a); or the stub still fails under D2b | **Stop Fallout 4 VR.** D2a decides most of it in 3–4 weeks, beside M1, before any M4 spend on this title. The runtime can continue with a DRM-free title (The Forest), or Borderlands 2 VR if the census finds no SteamStub |
| 3 | The JIT helper's debugger: SteamStub notices it, or exceptions routed through it stall or hang the game | Detection: low–medium. Stalls: medium (inference; Madeira saw about 54 s whole-task stalls with StikDebug alive) | The stub exits or shows an error only when the helper is attached; or long stalls or a hang while it is attached | Detection: **Stop**; no workaround is allowed. Wine reports only Windows debuggers to Windows code, so the host debugger is probably invisible (inference). Stalls: the runtime takes its own exception ports, or "pool prepared, then detach" becomes the required mode. Exception test in M1 (step 3), real test in step 6; step 2's lldb run is a rough detection proxy only |
| 4 | Memory | Medium–high | Mac peak (game + Wine) above about 5.5 GB in Diamond City at Low textures; jetsam on the headset | **Stop before any M4 spend on this title** (step 5's gate), or build the memory tier first (step 7) |
| 5 | CPU speed | High | M4's CoreMark shows FEX on M2 at less than about a third of native, and step 5's CPU frame times are high | Adapt: 30 or 22.5 fps cadence, lower settings. **Park** (stay in winlab) if Vault 111 cannot hold your bar at the lowest settings |
| 6 | Heat | High | Display drops to 45 Hz within 10–15 minutes | Adapt: cap at 22.5 or 30 fps, lower render size |
| 7 | Keyboard | Low (it is buildable, and fallbacks exist) | The name screen blocks progress until text reaches the game; or visionOS cannot show its keyboard over the immersive space | Must be fixed before M6. Fallbacks tested in step 5: `KeyboardDone` with the default name, keyboard events from a Bluetooth keyboard; then an in-scene keyboard. No save-file workaround |
| 8 | Input scheme | Low–medium | Reduced scheme (A/X, stick clicks dead) even with the Oculus HMD identity | Try ControllerType `rift` and `oculus_touch` plus an Oculus-format `SerialNumber_String` (step 5), tested by function, not by the Help screen |
| 9 | Audio | High without the WMA decode item (inference) | Silent dialogue on the headset while the Mac plays it (CrossOver bundles GStreamer) | The WMA decode item in M4 (step 6); reproduce on the Mac with winegstreamer disabled (step 2). Microsoft's `xaudio2_7` from your own redist depot only with your yes (ruling 8), which removes the item. AppleGamingWiki's fix for silent voices under Wine is native `xaudio2`/`x3daudio` overrides |
| 10 | AVX under FEX | Low–medium | Illegal-instruction crash at start | FEX fix in the private fork; check in step 6 |
| 11 | Rendering bugs under DXMT | Medium | White squares with god rays on (MacGamingDB); VATS hit chance near 0–1% and lighting glitches on Macs ([AppleGamingWiki](https://www.applegamingwiki.com/wiki/Fallout_4)) | Settings; DXMT fork fixes |
| 12 | Disk | Certain without action | The Mac's disk filled on 2026-10-21 (17 GiB free at 22:26, under 1 GiB from about 22:53, `df`) | Free space, then an external SSD before step 2 |
| 13 | Upstream policy | Certain | FEX and DXMT refuse AI-written changes | Private forks (ANY_GAME §5), with a 10% maintenance allowance (section 4.1) |
| 14 | Stutter | Medium (inference) | Hitches above p95: DXMT shader compiles, FEX code-buffer flushes, an uncached stub-decrypted `.text` | Adapt: warm-up route, persistent DXMT cache, FEX cache fix in the fork; the exit gate records p99, maximum and stalls (step 12) |
| 15 | Slow motion | Medium (inference) | Game time runs at 50–70% of wall time below the 20 Hz report floor | A per-profile floor from step 5's test (shim pack item 4) |
| 16 | visionOS updates | Likely over the period | The JIT helper or its protocol breaks after an update | 2–4 weeks budgeted (section 4.1); re-run M1's probe after each update |

---

## 8. What you need to do

1. **D2 (now required for this game).** Choose how Airlock gets a Steam session on the headset. ANY_GAME §8 question 3
   calls option A "fully within current rules"; this plan reads A as a Steam emulator for a SteamStub game (step 8).
   Settle which reading holds. Also say whether option C's in-process Linux client counts as "driving Valve's client".
   The D2a spike (step 4) can start as soon as you allow option C for it. Without D2, Fallout 4 VR cannot start.
2. **Steam sign-in for the exe-only census** (step 1). On the Mac, with your account: depot 611662 (the exe, 65,969,872
   bytes), the DLLs and small text files from 611661, and the manifests of 228984 and 228990. No game data. When M2's
   `--list` exists.
3. **Allow Valve's Windows Steam client inside CrossOver on the Mac**, for triage only (steps 2 and 5)? **Yes (your
   answer, 2026-10-22):** you sign in to Steam in the CrossOver "Steam" bottle and download the game there. Nothing from it
   ships; it is the only way to get past the stub on the Mac. If no, MT runs on a DRM-free title instead and Fallout 4
   VR's triage waits for D2a (step 2).
4. **Disk.** The Mac's disk was full from about 22:53 on 2026-10-21 (17 GiB free at 22:26 and 12 GiB by about 22:45,
   `df`); free space first. Needs: under 1 GB for the census (inference),
   about 30 GB for the triage download and CrossOver bottle, about 60 GB for the Wine/LLVM toolchain, about 8 GiB per
   kit build. An external SSD with at least 150 GB free covers it. On the headset: about 27 GB for the game, plus the
   prefix and redistributables, next to Alyx's 72 GB; check the headset's free space.
5. **Accept the JIT helper** (ANY_GAME question 1): StikDebug or Apparition on the headset at every launch, LocalDevVPN
   connected (Wi-Fi at launch in practice). M1's exception test (step 3) decides whether it may stay attached for the
   session or must detach once the pool is prepared. Alyx never needs it.
6. **Mods ruling.** May Airlock load F4SEVR (and FRIK, ROCK) in memory for fingers and physics hands, with you
   downloading F4SEVR yourself? Default: no; vanilla buttons-only hands.
7. **SteamStub header ruling.** May the census decode the stub's header to read its option flags (as Steamless does,
   read only, no unpacking)? Default: no; learn its behaviour from steps 2 and 6 instead.
8. **Audio ruling, now.** May Airlock use Microsoft's `xaudio2_7.dll` from the DirectX redistributable that Steam
   installs from your own account? It decodes xWMA itself, so a yes removes the WMA decode item (2–4 weeks) from M4;
   Wine's builtin XAudio2 will very likely leave dialogue silent on the headset (section 2, Audio).
9. **Quality bar for this game.** ANY_GAME proposes a median of at least 24 new game fps, 90 Hz held for 20 minutes, no
   jetsam. For Fallout 4 VR, is that the bar in Vault 111 only, or in every scene? Would you accept about 10 fps in
   Diamond City (the planning number in section 3.2; 12–22 fps if Airlock matches Steam Frame)?
10. **Settings choices:** Direct Movement or teleport; Projected or wrist Pip-Boy; handedness (the game's left-handed
    mode must match); Realistic Sneak; base game only (no DLC); Medium or Low textures; god rays off; FXAA instead of
    TAA; and whether Airlock may write these into the prefix's `My Games/Fallout4VR` INI files or only show a checklist.
11. **Later:** one PS VR2 Sense session of Fallout 4 VR as the scorecard baseline, once it runs.
12. **Optional:** do you own flat Fallout 4 (377160)? Not needed; it would only be a non-VR stress test for DXMT and the
    CPU on a virtual screen, with the same SteamStub question.

---

## 9. Borderlands 2 VR in brief

| Topic | Fact | Source | Conf. |
|---|---|---|---|
| Launch | `Binaries\Win64\Borderlands2VR.exe`, 64-bit Windows | [PICS mirror](https://api.steamcmd.net/v1/info/991260) | High |
| Engine, graphics | Unreal Engine 3, Direct3D 11; PhysX, Wwise/OpenAL, Bink | [PCGW](https://www.pcgamingwiki.com/wiki/Borderlands_2_VR) | High |
| Size | About 5.15 GB base; free DLC depots add 5.12 and 1.36 GB | PICS | High |
| VR and input | OpenVR; controllers `oculus`, `steamvr`, `xinput`; full gamepad support; a Knuckles binding `vr-input-workshop://1983039560` (29 Jan 2020 patch, the last build, 4614005). Action manifest or legacy input: unknown | PICS; [UploadVR](https://www.uploadvr.com/borderlands-2-index-support/) | Medium |
| Requirements | i5-4590 / FX 8370, 8 GB RAM, GTX 1050 Ti / RX 470 | store | High |
| DRM | PCGW says every version needs Steam DRM. SteamStub or not: unknown | PCGW | Medium |
| Elsewhere | ProtonDB Gold (8 reports, low confidence) | [ProtonDB summary](https://www.protondb.com/api/v1/reports/summaries/991260.json) | Medium |

Why it is the natural next candidate (inference): a lighter engine and a third to a half of Fallout 4 VR's GPU minimum
(GTX 1050 Ti about 2.1 TFLOPS against about 6.5 for a GTX 1070; RX 470 about 4.9 against about 10.5 for an RX Vega 56;
public spec sheets), a fifth of the disk, and playable on a gamepad, which makes hands a bonus rather than a
requirement. The same census (about the same cost) answers its two open questions. If it has no SteamStub and starts with Steam closed, it could
run before D2 is built, which would make it a lower-risk way to prove the runtime if D2 stalls. The Workshop binding
URL cannot be fetched by the shim, so its controls would come from Touch emulation against its own bindings or legacy
state, as for Fallout 4 VR.
