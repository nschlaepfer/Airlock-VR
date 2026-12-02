# Prior art: games on Vision Pro, October 2026

Written 2026-10-21 against commit `3d176bc` (branch `airlock/build-93`). It reads alongside `docs/ANY_GAME.md` (the
milestones M0 to M10, MT, M4a, M5b and the decisions D1 and D2) and `docs/FALLOUT4VR.md` (the Fallout 4 VR steps).

How this was made: a sweep of about 90 public projects, then a deep read of the 13 most useful ones, each checked a
second time against its own files, licences, commits and issues. The second pass found real errors in the first, and
this page uses the checked version. Nothing was built, run, cloned or installed, and no file other than this one was
changed. The web-search budget ran out early, so almost everything comes from GitHub (files, issues, releases, the
API) and a few blogs. Videos, Discord and forum posts were not searched.

"On Vision Pro" in the tables means:
- **Yes**: shown running on the headset by someone other than its author, or shipping there;
- **Claimed**: only the author (or one tester) reports it, with no outside confirmation;
- **No**: it runs on a Mac, iPhone, PC or Quest, not on the headset;
- **n/a**: a library, document or tool that does not run on its own.

---

## 1. Headline

By October 2026 people run Windows x86 games on Vision Pro the way Airlock plans to: Wine built for ARM64EC inside
one app process, FEX translating the x86 code, DXMT drawing Direct3D 11 on Metal, and a debugger on the headset
(StikDebug or Apparition) preparing JIT memory at every launch. Flat games run as iPad-compatible apps (Madeira and
its forks). PC VR games run in a full immersive space in one young project, WineVision VR. Nobody has run Fallout 4
VR, nobody has hand tracking in a Windows VR game, and nobody has a Steam session on the headset that fits Airlock's
rules.

### 1.1 What runs on the headset today

| Kind | Project | What runs | Headset and OS | Evidence |
|---|---|---|---|---|
| Flat Windows game, iPad-compatible window | [Madeira](https://github.com/willfaust/Madeira) 0.1.3 | Hollow Knight: Silksong with a DualSense | M2, visionOS 27.0.1 | **Yes**: one user report, [#336](https://github.com/willfaust/Madeira/issues/336) |
| Same | Madeira with unmerged fixes | Slay the Spire (64-bit, bundled Java), gameplay on 3 of 5 launches | M5, visionOS 27.2 beta | **Yes**: a comment on [#123](https://github.com/willfaust/Madeira/issues/123) by Apparition's author |
| Same | [BCD](https://github.com/thebcd69/bcd-games) (a Madeira fork) | Shadow of Mordor (x64, D3D11 through DXMT), about 97 fps uncapped | M5, visionOS 27.0.1 | **Yes**: user report, [#9](https://github.com/thebcd69/bcd-games/issues/9), 2026-10-22 (UTC). Every few minutes the system kills the app and restarts its UI (see 5.2) |
| PC VR, full immersive | [WineVision VR](https://github.com/HudsonMCox/WineVisionVR) | Moss: Book II at 24–29 new game frames per second at 1888×1792 per eye, reprojected to 90 Hz | M2, visionOS 27.2 | **Claimed** (author, README of 2026-10-14) |
| Same | WineVision fork [xatophilip/WineVisionVR](https://github.com/xatophilip/WineVisionVR) (branch `codex/local-build-and-benchmarks`), build r19 | Space Pirate Trainer, Tilt Brush (about 43 fps in one window), Windlands, Job Simulator reported as passes. **The Lab fails**, BONEWORKS fails, Fantastic Contraption stalls | M2, visionOS 27.2 | **Claimed** (one tester, 2026-10-19) |
| Quest/Android VR | [AVP Play](https://github.com/myMartek/avp-play) with a [Klepton fork](https://github.com/myMartek/Klepton/tree/avp-play) | Beat Saber, Moss, Batman: Arkham Shadow, Counter-Strike through CSVR and others | Vision Pro | **Yes**: author and several users in its issues |
| Linux ARM64 VR | Airlock, [Glovebox](https://github.com/glovebox-vr/glovebox), AVP Play | Half-Life: Alyx | M2 | **Yes** |
| Emulators with on-device JIT | [Apparition](https://github.com/illixion/Apparition) with UTM and ARMSX2 | Alpine Linux in UTM; GTA San Andreas in ARMSX2 (video) | M5 (inference from the author's device) | **Claimed** (author) |
| Native ports and recompiles | Twilight Princess VR, SHAR VR, LambdaVision (Half-Life 1), QuakeAVP, vkQuake/Quake3e/openQ4, GoldenEye 007 (static recompilation), Minecraft Java with Vivecraft (compiled ahead of time) | Full games | Vision Pro | **Claimed** (authors) |

### 1.2 What nobody has done

- **Fallout 4 VR** on any Apple device. The only Fallout 4 plus Vision Pro item is the flat game streamed from a Mac.
- **Hand tracking in a Windows VR game** on the headset. WineVision VR reads PS VR2 Sense controllers only. Airlock's
  hands layer has no equivalent anywhere.
- **A Steam session on the headset that fits Airlock's rules**, for games wrapped in SteamStub. Every project that
  runs DRM'd Windows games on Apple devices either drives Valve's Windows Steam client (Madeira Dock, BCD Dock,
  WineVision through Madeira Dock) or uses a Steam emulator with SteamStub stripped (Playport). `ROADMAP.md:40` and
  `ANY_GAME.md` section 5 ban both.
- **A general JIT-free route** for x86 PC games. Static recompilation works per title (GoldenEye on the headset,
  Bloodborne on macOS), not as a runtime.
- **A native visionOS build of Madeira.** The #336 reporter asked for one; there is no answer yet.
- **A reproducible WineVision build.** Its README says the working runtime plugin was a prebuilt with binary
  patches; a full build needs about 60 GB.

### 1.3 What it means for Airlock

- **The direction of `ANY_GAME.md` is right.** Every working Windows-on-Vision-Pro project uses the stack it planned
  (Wine ARM64EC + FEX + DXMT + debugger JIT). Nobody found a cheaper route.
- **M1 will probably pass** (inference). JIT inside a full immersive app on an M2 with visionOS 27.2 is reported by
  WineVision, and StikDebug JIT on an M2 with 27.0.1 by Madeira #336. Both are single reports. Keep M1, but spend it
  on the numbers that matter for Fallout 4 VR: pool size and placement, signal cost with the debugger attached, the
  helper surviving behind a Full Space, memory.
- **The biggest saving depends on D1.** Much of what `ANY_GAME.md` calls "Madeira's GPL code" is LGPL or MIT when you
  look file by file and date by date (section 4.2): Madeira's Wine fork, the iOS Wine files that carry Wine's LGPL
  header (including the x18 patcher), and Madeira's FEX and DXMT changes made before 2026-08-28.
- **The graphics hand-off for VR (M5) has been solved twice already**: WineVision's DXMT frame bridge on the headset,
  and MacVapoR's use of DXMT's existing shared textures on the Mac.
- **The Steam session (D2) is now the long pole for Fallout 4 VR,** and prior art offers no in-rules answer. Prove
  the runtime first with a title that starts with Steam closed (5.3).
- **Airlock's own edge:** hands, the native Alyx path, and an MIT OpenVR shim. Others route OpenVR games through
  OpenComposite or xrizer, both GPL.

---

## 2. The projects that save Airlock the most time

Savings are inferences against the estimates in `ANY_GAME.md` and `FALLOUT4VR.md`. Several overlap (for example
WineVision and utmapp both port DXMT to visionOS), so they do not add up.

| Rank | Project | Saves (inference) | Plan items | Licence of the parts to take | Main risk |
|---|---|---|---|---|---|
| 1 | **Madeira** (Wine fork, iOS Wine files, early FEX and DXMT forks) | M4 from 22–30 to about 10–15 weeks if D1 allows the LGPL files; 6–9 weeks saved from ideas alone | M4 (Wine in one process, x18 patcher, display driver, FEX, DXMT, audio) | LGPL-2.1+ (Wine fork; LGPL-headed iOS files), MIT (FEX and DXMT changes before 2026-08-28) | Contradictory licence notices; needs written confirmation from the author; iPad-compatible proof only |
| 2 | **WineVision VR** (MIT and LGPL parts only) | 8–14 weeks across M4, M5 and M9 | DXMT visionOS port, VR frame bridge, Windows OpenXR DLL, test scene, many lessons | MIT (own code, except 6 GPL files), LGPL-2.1+ (modern DXMT patches) | One author plus one tester; self-reported; mostly AI-written; GPL files mixed in |
| 3 | **FEX** upstream + Madeira's MIT-era FEX snapshot + MacNeutron's FEX patches | 3–5 weeks of M4, plus M10's code cache | FEX in the JIT pool; FEX's side of the x18 work; faster starts | MIT | A private fork forever (FEX refuses AI-written patches); monthly rebases |
| 4 | **utmapp/dxmt** + UTM's build script | 2–4 weeks | DXMT port, LLVM 15 for visionOS, D3D11 tests on the headset | LGPL-2.1+ (DXMT), Apache-2.0 (UTM script, LLVM patch) | Never shown running a game on the headset |
| 5 | **Apparition** + **idevice** | 3–6 weeks across M1, M4 and M8 | JIT helper on the headset now; an Airlock-owned helper later | MIT | One author; Wine mode not shown on a headset; no Developer Disk Image mounting |
| 6 | **MacVapoR** + NotProton's `wineopenxr` patch | 4–8 weeks across MT, M5 and M9 | DXMT-to-Metal hand-off with no DXMT fork; Windows OpenXR bridge; Metal swapchains for `kl_openxr`; hand joints | MIT (MacVapoR), BSD-3 (the patch, per its author) | Mac only; uses private Mach-port and Metal calls that need replacing on visionOS |
| 7 | **StikDebug** (stock, or the visionOS fork) | Days: the M1 product path exists already | JIT helper, used as a separate app | AGPL-3.0: separate app only | 36-bit address bug; 120-second cap in the fork |
| 8 | **Proton** `experimental_11.0` / `proton_11.0` | 1–2 weeks | vrclient bridge for ARM64EC; Valve's FEX settings | BSD-3 (vrclient, top level) | Its D3D11 submit path only speaks DXVK |
| 9 | **VeRantyx** (VXRuntime) | Days now (census tools); possibly much more later | M2 census; a possible alternative runtime | MIT | Mac only, 10 days old, never on the headset |
| 10 | **myMartek's Klepton fork** (AVP Play) | 1–2 weeks of Alyx polish; a lead for D2 | Alyx eye fix and foveation; Linux process runtime `kl_lx` | MIT | Coarse history; `kl_lx` lacks what Wine or Steam would need |
| 11 | **Playport**'s KosmicKrisp and DXVK patches | Weeks, but only if a Vulkan route is chosen later | DXVK fallback for D3D11 | MIT (Mesa patches), zlib (DXVK patches) | Geometry shaders and stream output never run on a GPU; DXVK cost 29% more GPU time than DXMT |
| 12 | **Hands**: Meta's Unreal-HandGameplay, HandEmu, ALVR visionOS client | 3–5 days of design and tuning | Throw assist, pose filter, gesture latching, Sense buttons | MIT | Constants tuned for Quest; must be re-measured on ARKit |

### 2.1 Madeira ([willfaust/Madeira](https://github.com/willfaust/Madeira))
- **What it is:** Wine 11.4 as ARM64EC in one iOS process, wineserver as a thread, FEX, DXMT, Steam downloads.
  2,687 stars, v0.1.3 (2026-10-03), last push 2026-10-14. No VR at all.
- **Take, if D1 allows (section 4.2 has the pins):**
  - the Wine fork, branch [`madeira-lgpl`](https://github.com/willfaust/wine/tree/madeira-lgpl): wine-11.4 plus
    130 commits (ARM64EC import binding, EC exception dispatch, thread suspend through Mach, TLS slots, the exported
    `ios_teb_tsd_offset`, x64 setjmp unwinding). LGPL-2.1+. The repo's default branch, `ios-build`, is the GPL one;
  - the LGPL-headed iOS Wine files under `build/`: `ntdll-unix/virtual_ios.c` (the ARM64EC x18 patcher
    `ios_jit_patch_x18` and the JIT-pool image copies), `signal_arm64_ios.c` (completes writes to executable pages
    through the writable alias), `process_ios.c`, `loader_ios.c`, `thread_ios.c`, `server_ios.c`, and
    `win32u-unix/driver_ios.c`, `d3dkmt_ios.c`, `sysparams_ios.c`;
  - FEX at [`ac555dd8`](https://github.com/willfaust/FEX/commit/ac555dd8) and DXMT `ios-port` up to `59c1739` (both
    MIT; section 2.3 and 4.2).
- **Study only (GPL):** `app/Madeira/madeira-jit.js` (debugger script), `JITAllocator.c` (no-footprint pool, the
  reservation at `0x140000000`), `IOSDisplayShim.m` (gives DXMT a `CAMetalLayer` per window by exporting
  `macdrv_functions`), `audio_null_ios.c` (WASAPI on a RemoteIO ring), `docs/WOW64.md` (32-bit games without low
  memory).
- **Risk:** the licence notices contradict each other; Release builds crash the guest (it ships Debug); the only
  headset proof is an iPad-compatible window.

### 2.2 WineVision VR ([HudsonMCox/WineVisionVR](https://github.com/HudsonMCox/WineVisionVR))
- **What it is:** a native immersive visionOS app. OpenVR games go through OpenComposite (GPL) to its own Windows
  OpenXR runtime `wvr_openxr.dll`, then through a private DXMT COM extension to a Compositor Services scene that
  reprojects cached frames to 90 Hz. Wine and FEX come from Madeira at `48f9764`, whose Wine is the LGPL branch.
  Created 2026-10-15, 10 stars, no issues or releases. The newest results are in the
  [xatophilip fork](https://github.com/xatophilip/WineVisionVR).
- **Take (MIT):** `windows-vr-openxr/src/WindowsVROpenXR.cpp` (the OpenXR DLL, for M9); the compositor bridge
  `windows-vr-native/include/WindowsVRCompositorBridge.h` and `Sources/WindowsVRCompositorBridge.mm` (take the
  fork's version: upstream's 3-slot queue drops unfinished frames, the fork keeps up to 6); the D3D11 OpenVR test
  scene `visionos-windows-vr/Examples/vr-smoke/main.c`; `JITCoordinator.swift`; `windows-vr-tools/prepare_llvm.sh`
  and the bundle and import verifiers.
- **Take (LGPL, patches against upstream 3Shain/dxmt `e94c312`):** `windows-vr-openxr/patches/0003` and `0005`–`0009`
  (visionOS port, xros metallib target, AIR checks, SDK metadata, and a fix for a visionOS Metal fragment-compiler
  crash on duplicated discard branches); `0004` (the D3D11 VR frame bridge); `0010`–`0013`, `0015`–`0017`,
  `0020`–`0023`, `0027`, `0041` (query, event and flush freezes, including the one that froze Moss). The fork's
  headset builds carried patches only up to `0026`; `0027`–`0042` never ran on a headset.
- **Do not take:** `0001` and `0018-dxmt-legacy-wvr-wow64-pointers` (they patch Madeira's GPL-era DXMT changes);
  `windows-vr-native/shader-compiler/*`, `Sources/WindowsVRMetalDiagnostics.mm` and
  `windows-vr-tools/reemit_captured_air.cpp` (SPDX GPL-3.0-or-later; the AIR writer is what makes its foveation
  work); `windows-runtime-plugin/` (links Madeira's GPL bridges); the Steam code; the OpenComposite patches.
- **Lessons, worth days each:** the increased-memory-limit entitlement is required (otherwise about 5 GB); one game
  session per app process; the visionOS StikDebug port stops any script after 120 s; ignoring only `EXC_BAD_ACCESS`
  and `EXC_BAD_INSTRUCTION` in the debugger still left a 54-second startup pause, gone only once `EXC_SOFTWARE` was
  ignored too (one run); a 640 MiB pool that never frees memory filled up in Fantastic Contraption; OpenVR methods
  that return structures differ between MSVC and mingw builds; The Lab died on a 32-bit haptic-duration overflow and
  also uses quad overlays; BONEWORKS "hung" on an invisible Wine error dialog.
- **Risk:** single author, AI-written, self-reported. Its README build steps produce the legacy (GPL-tree) DXMT
  profile unless `AVPPLAY_ENABLE_D3D12=1` is set; the headset-tested builds used the modern one.

### 2.3 FEX ([FEX-Emu/FEX](https://github.com/FEX-Emu/FEX)) and its Apple ports
- **Upstream** (MIT, monthly releases, Valve ships it in Proton 11 ARM64): no Apple support at all. CMake accepts
  only Linux and Windows hosts, the JIT uses read-write-execute memory, the code uses x18, pages are fixed at 4 KB.
  The maintainers closed "Mac Support" as not planned ([#5046](https://github.com/FEX-Emu/FEX/issues/5046)).
  FEX-2609/2610 added a disk cache that works under Wine (`%APPDATA%`, 1 GB cap, pruning).
- **Madeira's fork at [`ac555dd8`](https://github.com/willfaust/FEX/commit/ac555dd8)** (2026-08-25, 55 commits on
  FEX-2607, MIT by the author's own licence file): Darwin build, x18 out of register allocation, TEB reads moved to
  `TPIDRRO_EL0` plus a TSD slot in generated code (`1587b008`), writes into the JIT through a writable alias,
  an instruction-cache fix for other cores (`6084de07`), JIT-pool alias tables (`IosJitAlias.cpp`), lock
  replacements, a 50 MB per-thread lookup layout. FEX's own hand-written `Module.S` still relies on Wine's x18
  patcher.
- **[MacNeutron](https://github.com/chadouming/MacNeutron)** (MIT, macOS 27, upstream FEX `741e146f`, newer than
  2610): patch `0005` writes JIT code through a separate read-write view and covers the disk cache's load path;
  patch `0001` is a FEX unixlib for Darwin. Its x18 and 4 KB-page fixes use macOS-only APIs (see 5.2, M1).
- **Valve's settings** (Proton 11 `FEX_Config.json`): `TSOEnabled=1`, `HalfBarrierTSOEnabled=1`, `VectorTSO=0`,
  `MemcpySetTSO=0`, `X87ReducedPrecision=1`, `Multiblock=1`, `MaxInst=500`.
- **Risk:** a permanent private fork; on visionOS the memory-ordering emulation is all in software.

### 2.4 utmapp/dxmt ([utmapp/dxmt](https://github.com/utmapp/dxmt)) and UTM's build script
- **What it is:** osy's DXMT fork. It cross-builds headless for visionOS (xros AIR triple and metallib header,
  Managed storage mapped to Shared, a sandbox-safe shader cache, no private-symbol imports for App Store checks),
  has a 177-check offscreen D3D11 test suite, and has game fixes (skip draws with a missing pipeline, integer
  render-target retries, an occlusion-query hang, `UpdateSubresource` into STAGING). It ships inside UTM v5.0.8's
  visionOS IPA.
- **Take:** use commit `8b9d334` or later. The IPA shipped `66e27f3`, which compiled logic ops out, and osy's own
  commits say that makes Windows' D3D11 runtime reject the adapter. UTM's
  [`scripts/build_dependencies.sh`](https://github.com/utmapp/UTM/blob/main/scripts/build_dependencies.sh) and
  `patches/llvm-project-15.0.7.src.patch` (Apache-2.0) build LLVM 15 and DXMT for visionOS.
- **Gaps:** its Wine-mode unix side builds for macOS only (take WineVision's `0003` or Madeira's MIT-era
  `ios-port` for that); no eye-texture export; 241 commits behind upstream.

### 2.5 Apparition ([illixion/Apparition](https://github.com/illixion/Apparition)) and idevice ([jkcoxson/idevice](https://github.com/jkcoxson/idevice))
- **Apparition** (MIT): an on-headset sideloader whose `core/src/jit.rs` (524 lines, Rust) is a complete JIT26 server:
  `brk #0xf00d` prepare and detach, UTM's `brk #0x69`, the Wine-safe stop policy (ignore access faults before
  attaching, forward signals, turn faults into signals, kill after 8 repeats). It stays attached for the whole
  session, so the app can ask for more memory later. `Probe/JITKeepAlive.swift` plays silent audio so the helper is
  not suspended behind an immersive space (untested on a headset). It answers `stikdebug://` links, and its Mac CLI
  `apparition jit <bundle> --attach` serves JIT from a computer. 305 MiB prepared in about 2 s on the headset
  (author).
- **idevice** (MIT, Rust): pairing, the RemotePairing tunnel, a user-space TCP stack, service discovery, app launch
  (suspended), the debugger connection. It is the base of StikDebug and Apparition, and the base for an
  Airlock-owned helper later. Use the Rust crate: the C header appends libplist's LGPL `plist.h`.
- **Risk:** one author, 1 star, created 2026-10-13. Apparition's Wine mode has no headset run shown. It does not
  mount the Developer Disk Image, which may be needed after a reboot. A process cannot debug itself, so any helper is
  a second app or extension.

### 2.6 MacVapoR ([fayep/MacVapoR](https://github.com/fayep/MacVapoR)) and NotProton's wineopenxr
- **What it is:** Windows PC VR games on a Mac under NotProton (CrossOver Preview's ARM64 FEX runner), streamed to
  ALVR. Streaming is ruled out for Airlock, but the Windows-to-Metal seam is reusable.
- **Take:**
  - `wineopenxr/crossover.patch` in [fayep/NotProton](https://github.com/fayep/NotProton) branch `vr-runtimes`
    (BSD-3 per the author's own NOTICE; confirm with her): Proton's `wineopenxr` made to work on a Wine without
    Proton's winevulkan hooks, plus "D3D11 on DXMT through a Metal session". Each swapchain image is a D3D11
    keyed-mutex shared texture on the game's own DXMT device; the native side opens it and its `MTLSharedEvent` and
    blits it. This uses DXMT's existing shared-resource API: **no DXMT fork**;
  - from `src/runtime.m` (MIT): `XR_KHR_metal_enable` and Metal swapchains (a template for `kl_openxr`, which has
    Vulkan and GLES only), and on the `compositor` branch `XR_EXT_hand_tracking` built from 26 SteamVR-order joints;
  - `tests/dxmt-share/` (MIT): a two-part test that a DXMT shared texture can be read natively;
  - `tools/vaporprobe/` (MIT): an x86 stack sampler under Wine/FEX that names Mono methods;
  - `src/server.m` (MIT): a 40 ms least-squares velocity fit, because visionOS reports PS VR2 Sense velocities
    damped to a third or less.
- **Risk:** DXMT publishes shared textures by Mach bootstrap name (`bootstrap_register2`, private) and the patch
  opens them with private Metal initialisers; in one visionOS process Airlock should pass the `MTLTexture` and
  `MTLSharedEvent` directly. One blit per eye. Single author, AI-written.

### 2.7 Smaller but direct wins
- **StikDebug** ([StikDebug/StikDebug](https://github.com/StikDebug/StikDebug), AGPL; visionOS port
  [rebelancap/StikDebug-visionos](https://github.com/rebelancap/StikDebug-visionos), AGPL): the JIT helper players
  can install today. Facts that change M1 are in 5.2.
- **Proton** ([experimental_11.0](https://github.com/ValveSoftware/Proton/tree/experimental_11.0)): builds `vrclient_x64`
  and `wineopenxr` for ARM64EC with upstream FEX as `xtajit64`. Its D3D11 submit needs DXVK's interop interface, so
  on DXMT it needs one of the hand-offs above.
- **VeRantyx** ([Ag3497120/VeRantyx](https://github.com/Ag3497120/VeRantyx), MIT): `VXRuntime/src/dxbc.c` translates
  D3D11 shaders (DXBC) to Metal source with libc only; `VXRuntime/tools/dxbcscan.m` finds and test-compiles every
  shader in a file; `tools/vxrt_doctor.py` lists a PE's imports VXRuntime lacks. Its own runtime reached Elite
  Dangerous character creation on the Mac (D3D11 + OpenVR), but it is Mac-only and 10 days old.
- **myMartek's Klepton fork**: `runtime/gfx/kl_vk_eyefix.c` fixes Alyx's eye flash in all six `vr_eyeball` shaders
  by shape (Airlock patches one, SHA-1 `47da31f1`); `kl_mtl_foveate.m` and `kl_reproject.h` refine foveation;
  `visionos/SteamCloudKit` carries cloud-save robustness fixes on the same Glovebox code Airlock uses.

---

## 3. Everything found, by area

### 3.1 Windows runtimes (Wine and others)

| Project | Link | Licence | On Vision Pro | Use for Airlock |
|---|---|---|---|---|
| Madeira | [willfaust/Madeira](https://github.com/willfaust/Madeira) | GPL-3.0+ main repo; Wine fork LGPL; FEX/DXMT forks MIT before 2026-08-28 | Yes (iPad window) | Wine fork, LGPL iOS files, early FEX/DXMT, ideas (2.1) |
| Madeira's Wine fork | [willfaust/wine `madeira-lgpl`](https://github.com/willfaust/wine/tree/madeira-lgpl) | LGPL-2.1+ | Yes (inside Madeira) | Base for M4's Wine |
| WineVision VR | [HudsonMCox/WineVisionVR](https://github.com/HudsonMCox/WineVisionVR) | MIT own code, LGPL DXMT patches, some GPL | Claimed | DXMT port, VR bridge, OpenXR DLL, lessons (2.2) |
| BCD | [thebcd69/bcd-games](https://github.com/thebcd69/bcd-games) | GPL-3.0 | Yes (user report, M5) | Performance data point; frame watchdog lesson |
| Playport | [playportdev/playport](https://github.com/playportdev/playport) | GPL-3.0+; patch series keep their own licences | No (iPhone) | KosmicKrisp/DXVK patches; JIT pool facts |
| Winvoy | [Dhinesh0906/Winvoy](https://github.com/Dhinesh0906/Winvoy) | GPL-3.0+ | No | Ideas: inline split-lock atomics, `WaitOnAddress` re-check, DXMT zero-size buffers |
| Porthole | [tylerkaska112/Porthole](https://github.com/tylerkaska112/Porthole) | GPL-3.0 | No | Downloads the VC++ redist and checks its hash instead of shipping it |
| Iridium, madeira-next, WinePhone, driftwood | [intraducine/iridium](https://github.com/intraducine/iridium) and others | AGPL/GPL | No | None |
| MacNeutron | [chadouming/MacNeutron](https://github.com/chadouming/MacNeutron) | MIT | No (macOS 27) | MIT FEX patches for Darwin; a free ARM64 Wine for the Mac track |
| MacVapoR | [fayep/MacVapoR](https://github.com/fayep/MacVapoR) | MIT | No (Mac, streams) | DXMT hand-off, Metal swapchains, hand joints, profiler (2.6) |
| NotProton (fayep fork) | [fayep/NotProton `vr-runtimes`](https://github.com/fayep/NotProton) | GPL-3.0 repo; `crossover.patch` BSD-3 per NOTICE | No | `wineopenxr` for a non-Proton Wine |
| NotProton (upstream) | [NotProtonNot/NotProton](https://github.com/NotProtonNot/NotProton) | GPL-3.0 | No | Read only: how `lsteamclient` was ported to Darwin |
| oxrsys-winebridge | [anoshmisiosdev/oxrsys-winebridge](https://github.com/anoshmisiosdev/oxrsys-winebridge) | None | No | Proof the OpenVR → OpenXR → DXMT chain works; no reuse |
| VeRantyx (VXRuntime) | [Ag3497120/VeRantyx](https://github.com/Ag3497120/VeRantyx) | MIT | No (Mac, streams) | DXBC→Metal translator, census tools, alternative runtime design |
| Mitten (VeRantyx `standalone` branch) | [VeRantyx `standalone`](https://github.com/Ag3497120/VeRantyx/tree/standalone) | MIT (Glovebox contributors) | Claimed | A sibling Glovebox fork with Joy-Con and bare-hand input for Alyx |
| Valve Proton 11 | [ValveSoftware/Proton](https://github.com/ValveSoftware/Proton/tree/experimental_11.0) | BSD-3 top level; parts vary | No (runs on Steam Frame) | vrclient for ARM64EC, FEX settings, prefix layout |
| CrossOver Preview ARM64 | [wine-devel post](https://list.winehq.org/hyperkitty/list/wine-devel@list.winehq.org/thread/CKG5CEN2BE5VRXZ7O7NX4YUSBH3247WH/) | Wine LGPL; CrossOver source due 2027 | No | A hardware-TSO probe idea (5.2, M1); watch the source release |
| Hangover | [AndreRH/hangover](https://github.com/AndreRH/hangover) | LGPL-2.1 | No | Reference integration of Wine with FEX/Box64 |
| BoxedVN | [125hz/BoxedVN](https://github.com/125hz/BoxedVN) | GPL-2.0 | No | None for 64-bit games |
| Box64 for iOS | [cloverfield11/box64-ios-library](https://github.com/cloverfield11/box64-ios-library) | MIT | No | None (interpreter only, too slow) |
| SogenIOS | [JackTYM/SogenIOS](https://github.com/JackTYM/SogenIOS) | None | No | None |
| WineGlass, Claw | [Contonion/WineGlass](https://github.com/Contonion/WineGlass) | None | No | None |
| FallVision | [escojoncio/FallVision](https://github.com/escojoncio/FallVision) | None | No | Same plan as Airlock's (Titanfall 2 VR), nothing built |
| llvm-mingw | [mstorsjo/llvm-mingw](https://github.com/mstorsjo/llvm-mingw) | Permissive mix | n/a (Mac tool) | ARM64EC toolchain; avoid `-mcpu=apple-m1` (crashes its SEH unwind emitter, per MacNeutron) |
| Apple GPTK / D3DMetal | [developer.apple.com](https://developer.apple.com/games/game-porting-toolkit/) | Apple, no modification | No | Mac triage only |
| d3dmetal-native | [utmapp/d3dmetal-native](https://github.com/utmapp/d3dmetal-native) | MIT (D3DMetal not included) | No | None |

### 3.2 CPU translation, JIT and JIT helpers

| Project | Link | Licence | On Vision Pro | Use for Airlock |
|---|---|---|---|---|
| FEX | [FEX-Emu/FEX](https://github.com/FEX-Emu/FEX) | MIT | No (forks: yes) | The translator; disk cache; offline compiler (2.3) |
| Madeira's FEX fork | [willfaust/FEX](https://github.com/willfaust/FEX) | MIT up to 2026-08-28, then GPL | Yes (inside Madeira) | MIT snapshot `ac555dd8` |
| MacNeutron FEX patches | [MacNeutron `wine-arm64/patches/fex`](https://github.com/chadouming/MacNeutron) | MIT | No | Read-write view for JIT writes; Darwin unixlib |
| Apparition | [illixion/Apparition](https://github.com/illixion/Apparition) | MIT | Claimed | JIT helper now; `jit.rs` for an Airlock helper (2.5) |
| StikDebug | [StikDebug/StikDebug](https://github.com/StikDebug/StikDebug) | AGPL-3.0 | Yes (iPad window, #336) | JIT helper, separate app only |
| StikDebug for visionOS | [rebelancap/StikDebug-visionos](https://github.com/rebelancap/StikDebug-visionos) | AGPL-3.0 | Claimed | Native helper; 64-bit address fix; idle since 2026-08-27 |
| StikJIT | [StikDebug/StikJIT](https://github.com/StikDebug/StikJIT) | MPL-2.0 (bundles AGPL scripts) | No (helper not found on visionOS, #336) | `INTEGRATION.md` is the JIT26 protocol spec |
| idevice | [jkcoxson/idevice](https://github.com/jkcoxson/idevice) | MIT | Yes (inside StikDebug, Apparition) | Base for an Airlock-owned helper |
| LocalDevVPN | [jkcoxson/LocalDevVPN](https://github.com/jkcoxson/LocalDevVPN) | Not stated | Yes (#336) | Needed at every launch unless a computer relays |
| iloader + isideload | [nab138/iloader](https://github.com/nab138/iloader) | MIT | n/a (desktop) | PR #565 (open): wireless Vision Pro pairing with the 6-digit code |
| fredchu's pairing gist | [gist](https://gist.github.com/fredchu/7529719e1f79345a4f0d4bb55462e48d) | None | Yes (used in #336) | How to make the pairing file on a Mac; rewrite, don't copy |
| ARMSX2 | [ARMSX2/ARMSX2](https://github.com/ARMSX2/ARMSX2) | GPL-3.0 | Claimed | Pattern: one large region at start, interpreter fallback |
| PPSSPP | [hrydgard/ppsspp](https://github.com/hrydgard/ppsspp) | GPL-2.0+ | Claimed (JIT26 build) | Confirms the old `mprotect` flip fails on visionOS 27 |
| JitStreamer-EB, SideJITServer | [jkcoxson/JitStreamer-EB](https://github.com/jkcoxson/JitStreamer-EB) | NOASSERTION / GPL-3.0 | No | Obsolete on TXM chips |
| bloodborne-recomp | [bloodborne-native/bloodborne-recomp](https://github.com/bloodborne-native/bloodborne-recomp) | GPL-2.0 | No (macOS) | Method only: x86-64 game code recompiled ahead of time |
| xboxrecomp | [sp00nznet/xboxrecomp](https://github.com/sp00nznet/xboxrecomp) | MIT | No | 32-bit x86 to C pipeline; "If M1 fails" research |
| GoldenEye-Recomp-ios | [rebelancap/GoldenEye-Recomp-ios](https://github.com/rebelancap/GoldenEye-Recomp-ios) | Unlicense | Claimed | Shows a recompiled game running well on the headset |
| Dolphin, Delta, RetroArch | [dolphinios.com](https://dolphinios.com/) | GPL/AGPL | Delta, RetroArch: Yes (flat, no JIT) | None |

### 3.3 Graphics

| Project | Link | Licence | On Vision Pro | Use for Airlock |
|---|---|---|---|---|
| DXMT upstream | [3Shain/dxmt](https://github.com/3Shain/dxmt) | LGPL-2.1+ since 2026-04-25; v0.80 and earlier MIT | No (macOS) | The base D3D11 layer; v0.80 already has shared textures |
| utmapp/dxmt | [utmapp/dxmt](https://github.com/utmapp/dxmt) | LGPL-2.1+ | No game shown (ships in UTM's visionOS IPA) | visionOS build, tests, fixes (2.4) |
| Madeira's DXMT fork | [willfaust/dxmt `ios-port`](https://github.com/willfaust/dxmt/tree/ios-port) | MIT to `59c1739`; then GPL; D3D9 part LGPL | Yes (inside Madeira) | Wine-mode iOS build, headless monitor, BC decode, present pacing |
| WineVision DXMT patches | [`windows-vr-openxr/patches`](https://github.com/HudsonMCox/WineVisionVR/tree/main/windows-vr-openxr/patches) | LGPL (modern), GPL (legacy `0001`, `0018-legacy`) | Claimed | visionOS shader target, VR frame bridge, freeze fixes |
| monofunc wineopenxr + DXMT interop | [monofunc/wineopenxr](https://github.com/monofunc/wineopenxr) | LGPL-2.1+ | No | `IMTLD3D11InteropDevice` (upstream PR #213, closed unmerged) |
| directx-native | [osy/directx-native](https://github.com/osy/directx-native) | Apache-2.0 | No game shown (in UTM IPA) | Model for the backend/embedder seam (events, shared memory) |
| UTM | [utmapp/UTM](https://github.com/utmapp/UTM) | Apache-2.0 | Yes (DirectX path untested there) | Build recipe for LLVM 15, DXMT, KosmicKrisp, MoltenVK, ANGLE on visionOS |
| Mesa KosmicKrisp | [mesa `src/kosmickrisp`](https://gitlab.freedesktop.org/mesa/mesa/-/tree/main/src/kosmickrisp) | MIT | No game shown (in UTM IPA) | Vulkan 1.4 on Metal 4; possible MoltenVK replacement |
| Playport's Mesa patches | [`patches/mesa`](https://github.com/playportdev/playport/tree/main/patches/mesa) | MIT per its docs (confirm) | No (iPhone) | KosmicKrisp on iOS with what DXVK needs (unproven on a GPU) |
| utmapp/MoltenVK | [utmapp/MoltenVK](https://github.com/utmapp/MoltenVK) | Apache-2.0 | No game shown (in UTM IPA) | Geometry shaders and transform feedback on MoltenVK |
| MoltenVK upstream | [KhronosGroup/MoltenVK](https://github.com/KhronosGroup/MoltenVK) | Apache-2.0 | Yes (Airlock's Alyx) | Already used; #2849 (device lost after a background refusal) matters for immersive backgrounding |
| DXVK | [doitsujin/dxvk](https://github.com/doitsujin/dxvk) | zlib | No (iPhone via Playport) | Fallback D3D11 layer on KosmicKrisp |
| DXVK-macOS | [Gcenx/DXVK-macOS](https://github.com/Gcenx/DXVK-macOS) | zlib | No | Mostly superseded |
| vkd3d-proton | [HansKristian-Work/vkd3d-proton](https://github.com/HansKristian-Work/vkd3d-proton) | LGPL-2.1 | No (iPhone) | Only for D3D12 games; none of yours |
| madeira-d3d12, Alloy, Metal Shader Converter | [Alloy](https://github.com/jayeshpaluru/d3d12-metal) | GPL / LGPL / Apple | No | None (D3D12 only) |
| WebKit ANGLE | [WebKit ANGLE](https://github.com/WebKit/WebKit/tree/main/Source/ThirdParty/ANGLE) | BSD-3 | Yes (Safari, UTM) | Already needed for APK targets |
| Apple Compositor Services samples, metal-by-example | [spatial-rendering](https://github.com/metal-by-example/spatial-rendering) | Apple sample / Apache-2.0 | Yes | Reference frame loop |

### 3.4 VR runtimes and bridges

| Project | Link | Licence | On Vision Pro | Use for Airlock |
|---|---|---|---|---|
| Proton `vrclient_x64` | [Proton `vrclient_x64`](https://github.com/ValveSoftware/Proton/tree/proton_11.0/vrclient_x64) | BSD-3 | No | The planned OpenVR bridge (M5) |
| OpenComposite | [znixian/OpenOVR](https://gitlab.com/znixian/OpenOVR), [fayep fork](https://github.com/fayep/OpenOVR) | GPL-3.0 | Claimed (inside WineVision) | Excluded; its wiki rates Fallout 4 VR "Compatible" |
| xrizer | [Supreeeme/xrizer](https://github.com/Supreeeme/xrizer) | GPL-3.0 | Yes (AVP Play's Alyx, user report) | Excluded; its issues list Fallout 4 VR quirks (#96, #221, #365, PR #430) |
| Klepton upstream | [shinyquagsire23/Klepton](https://github.com/shinyquagsire23/Klepton) | MIT | Yes | Airlock's base; PR #9 adds foveation of Vulkan eye passes, measured on Alyx (merged 2026-10-22 UTC) |
| myMartek's Klepton fork + AVP Play | [myMartek/Klepton](https://github.com/myMartek/Klepton/tree/avp-play) | MIT | Yes (Quest titles); Alyx by user report | Eye fix, foveation, SteamCloudKit fixes, `kl_lx` |
| rebelancap's Klepton fork | [rebelancap/Klepton](https://github.com/rebelancap/Klepton) | MIT | Claimed | x18 veneers for very large libraries, pthread, audio, pose pacing |
| Godot visionOS XR module | [godot `modules/visionos_xr`](https://github.com/godotengine/godot/tree/master/modules/visionos_xr) | MIT | Yes | `XR_EXT_hand_tracking` and Sense mapping reference for `kl_openxr` |
| Clancey's Godot branch | [Clancey/godot `visionos_master_pr`](https://github.com/Clancey/godot/tree/visionos_master_pr) | MIT | Yes (TestFlight game) | `hand_interaction_ext` thresholds |
| WiiCompiled / TPVR OpenXR provider | [iChris4/Wiicompiled_VR](https://github.com/iChris4/Wiicompiled_VR/tree/vision-pro/runtime/src/vr/visionos), [edgytoast/tpvr-visionos](https://github.com/edgytoast/tpvr-visionos) | GPL-3.0+ | Claimed | Read only: drop frames without a drawable, stop to IDLE on Crown dismiss |
| vision-openxr-sdk | [1runeberg/vision-openxr-sdk](https://github.com/1runeberg/vision-openxr-sdk) | Apache-2.0 (prebuilt) | Claimed | Comparison only |
| OpenXRKit | [warrenm/OpenXRKit](https://github.com/warrenm/OpenXRKit) | None | No | None |
| OXRSys | [demonixis/oxrsys](https://github.com/demonixis/oxrsys) | MPL-2.0 | No (streams; compile-only) | `XR_EXT_hand_tracking` from Vision Pro joints; hysteresis numbers |
| Monado | [monado](https://gitlab.freedesktop.org/monado/monado) | BSL-1.0 | No | None (no Apple port) |
| ALVR visionOS client | [alvr-org/alvr-visionos](https://github.com/alvr-org/alvr-visionos) | MIT | Yes (App Store) | PS button on visionOS 27; gaze-pinch pointer; skeleton cross-check |
| Glovebox | [glovebox-vr/glovebox](https://github.com/glovebox-vr/glovebox) | MIT | Yes | Airlock's base |
| Apple's engine plugins | [apple/unityplugins](https://github.com/apple/unityplugins) | Apache-2.0 / MIT | Yes | Sense controller tracking and haptics reference |
| Unity PolySpatial, Unreal visionOS | [Unity docs](https://docs.unity3d.com/Packages/com.unity.polyspatial.visionos@latest) | Proprietary | Yes | None (needs game source) |

### 3.5 Ports, emulators and other apps on the headset

| Project | Link | Licence | On Vision Pro | Use for Airlock |
|---|---|---|---|---|
| AVP Ports Index | [edgytoast/avp-ports-index](https://github.com/edgytoast/avp-ports-index) | MIT / CC0 | n/a | Feed of new native ports; Glovebox is listed |
| vkQuake/Quake3e/openQ4 ports | [rebelancap/vkQuake-ios](https://github.com/rebelancap/vkQuake-ios) | GPL-2.0/3.0 | Claimed | Read only: frames without timing are never shown; depth must be written; Sense setup order |
| QuakeAVP | [Ywach404/QuakeAVP](https://github.com/Ywach404/QuakeAVP) | GPL-2.0 | Claimed | Bare-hands FPS design: gun follows the forearm, wrist weapon wheel |
| LambdaVision (Half-Life 1) | [illixion/halflife-visionos](https://github.com/illixion/halflife-visionos) | GPL-3.0 | Claimed | Hand-tracked weapons and locomotion at 120 fps |
| SHAR VR | [edgytoast/shar-visionos](https://github.com/edgytoast/shar-visionos) | MIT | Claimed | Sense-to-Touch mapping; a documented bare-hand scheme |
| vivecraft-visionos | [rebelancap/vivecraft-visionos](https://github.com/rebelancap/vivecraft-visionos) | MIT (port) | Claimed | Bare-hand-to-Touch numbers on Klepton's OpenXR |
| Cascade Countdown | [ibrews/godot-avp-cascade](https://github.com/ibrews/godot-avp-cascade) | MIT | Yes (TestFlight) | Pinch-grab and throw feel; One Euro filtering |
| UTM | [utmapp/UTM](https://github.com/utmapp/UTM) | Apache-2.0 | Yes | Build recipes (3.3) |

### 3.6 Hands

| Project | Link | Licence | On Vision Pro | Use for Airlock |
|---|---|---|---|---|
| Meta Unreal-HandGameplay | [oculus-samples/Unreal-HandGameplay](https://github.com/oculus-samples/Unreal-HandGameplay) | MIT | No (Quest) | Throw direction term, tracking-loss fallback, bad-frame filter (5.2) |
| Meta "Adding Hand Tracking to First Steps" | [blog](https://developers.meta.com/horizon/blog/adding-hand-tracking-to-first-steps/) | Blog text | n/a | Catch: stretch the grab volume along the object's velocity; drop rules |
| HandEmu | [NiseMonox/HandEmu](https://github.com/NiseMonox/HandEmu) | MIT | No (PC driver, Vision Pro hand data) | Gesture latching; partial values capped at 0.45; ring-pinch stick |
| ALVR `hand_gestures.rs` | [ALVR](https://github.com/alvr-org/ALVR/blob/master/alvr/server_core/src/hand_gestures.rs) | MIT | Yes (in Airlock) | Already adapted; nothing new upstream |
| RAVEEngine | [illixion/RAVEEngine](https://github.com/illixion/RAVEEngine) | MIT | Claimed | Pinch engage 2.5 cm, release 4.5 cm, fist rules |
| OpenXR Toolkit hand2controller | [mbucchia/OpenXR-Toolkit](https://github.com/mbucchia/OpenXR-Toolkit/blob/main/XR_APILAYER_MBUCCHIA_toolkit/hand2controller.cpp) | MIT | No | Finger-gun trigger; wrist and palm taps as buttons |
| driver_leap, Leapify | [SDraw/driver_leap](https://github.com/SDraw/driver_leap) | MIT | No | Virtual buttons on the back of the hand |
| Monado ht_ctrl_emu | [ht_ctrl_emu.cpp](https://gitlab.freedesktop.org/monado/monado/-/blob/main/src/xrt/drivers/ht_ctrl_emu/ht_ctrl_emu.cpp) | BSL-1.0 | No | Shoulder-anchored aim ray for menus and teleport |
| Ultraleap UnityPlugin | [ultraleap/UnityPlugin](https://github.com/ultraleap/UnityPlugin) | Apache-2.0 | No | Regrab cooldown and collision ignore after a throw |
| OpenGloves | [LucidVR/opengloves-driver](https://github.com/LucidVR/opengloves-driver) | MIT | No | Index finger-curl component layout |
| HandVector | [XanderXu/HandVector](https://github.com/XanderXu/HandVector) | MIT | Yes | Recorded static poses; Simulator hand input |
| HandGesture, ARUnderstanding | [johnhaney/HandGesture](https://github.com/johnhaney/HandGesture) | MIT | Yes | Finger-gun gesture; replay of real hand anchors on the Mac |
| OneEuroFilter | [casiez/OneEuroFilter](https://github.com/casiez/OneEuroFilter) | BSD-3 | n/a | Baseline filter to compare with Airlock's |
| Godot XR Tools | [GodotVR/godot-xr-tools](https://github.com/GodotVR/godot-xr-tools) | MIT | No | Climbing fling and velocity averaging |
| Meta microgestures | [Meta docs](https://developers.meta.com/horizon/documentation/native/android/mobile-openxr-hand-tracking-microgestures/) | Spec | No | Thumb swipes as a D-pad; no open code |
| Throwing research | [Yamac et al.](https://edepositireland.ie/handle/2262/96402) | Papers | n/a | Detect release from wrist motion, not finger opening |
| VisionProTeleop | [Improbable-AI/VisionProTeleop](https://github.com/Improbable-AI/VisionProTeleop) | MIT | Yes (App Store) | Bulk hand recordings, if ever needed |

---

## 4. Licence rules for reuse in Airlock

Airlock is MIT. This is a reading of licence texts, not legal advice.

### 4.1 What each licence allows

| Class | Examples from this page | What Airlock may do |
|---|---|---|
| Permissive (MIT, BSD, Apache-2.0, zlib, BSL-1.0, ISC) | FEX; Madeira's FEX and DXMT changes before 2026-08-28; DXMT v0.80; Apparition; idevice (Rust crate); MacVapoR; VeRantyx; Klepton and its forks; Proton `vrclient_x64`; WineVision's MIT files; MacNeutron; UTM's build script; utmapp/MoltenVK; Meta HandGameplay; HandEmu; Godot module | Copy and change. Keep the copyright line: add a row to `THIRD_PARTY_NOTICES.md` and the text under `licenses/`, as done for ALVR |
| LGPL-2.1+ | Wine; Madeira's `madeira-lgpl` Wine fork; LGPL-headed Madeira iOS files (with D1); DXMT after v0.80; utmapp/dxmt; WineVision's modern DXMT patches; vkd3d-proton | Use and change. Keep them in separate, relinkable libraries; publish the modified source with any build you give out (`ANY_GAME.md` section 5). Code linked into the LGPL library itself becomes LGPL |
| MPL-2.0 | StikJIT, OXRSys | File-level: changed MPL files stay MPL and their source is published; the rest of Airlock stays MIT |
| AGPL-3.0 | StikDebug, StikDebug-visionos | Separate app only, through its URL scheme. No code, no script copies |
| GPL-2.0/3.0 | Madeira's `app/` and explicit-GPL files; Madeira's later fork changes; Madeira Dock; OpenComposite; xrizer; NotProton's scripts; Playport's own code; BCD; WineVision's GPL files; the TPVR OpenXR provider; QuakeAVP | Read for ideas, then write your own code from the idea. Copying any of it makes the whole Airlock app GPL-3 |
| No licence | fredchu's gist, oxrsys-winebridge, OpenXRKit, SogenIOS, FallVision | Read only |
| Vendor terms | GPTK/D3DMetal, Metal Shader Converter (Apple); `lsteamclient` (Steamworks SDK licence) | Mac-side tool only (Apple); `lsteamclient` is part of D2's ruling |

### 4.2 Madeira, file by file and date by date

Madeira's own notices disagree: `docs/LICENSING.md` and `app/Madeira/licenses/THIRD-PARTY-NOTICES.txt` say its Wine
changes are LGPL, while the top-level `THIRD-PARTY-NOTICES.md` and `app/Madeira/legal/THIRD-PARTY-NOTICES.md` say GPL.
The top-level notice also says a file's own header governs it. Treat a file as usable only when its header and its
history both allow it, and get Will Faust's written confirmation before shipping.

| Part | Licence | How Airlock can use it |
|---|---|---|
| `app/` (bridges, `madeira-jit.js`, `JITAllocator.c`, `StikJITHelper.swift`, `IOSDisplayShim.m`) | GPL-3.0+ with the Madeira Converter Exception | Ideas only |
| `build/*-unix` files with Wine's LGPL header (`virtual_ios.c`, `signal_arm64_ios.c`, `loader_ios.c`, `process_ios.c`, `thread_ios.c`, `server_ios.c`, `driver_ios.c`, `d3dkmt_ios.c`, `sysparams_ios.c` and others: 28 of 76 files) | LGPL-2.1+ by header | Only with D1, pinned before other contributors arrived (their later commits came in under GPL terms): `ntdll-unix`, `wineserver` and `crypto-unix` at `8c050d0` (2026-09-25); `win32u-unix` at `c8f6f27` (2026-09-24), because 125hz patched it earlier on 2026-09-25 |
| Files marked GPL: `nsi_ndis_ios.c`, `shims/net/route.h`, `wineserver/hidpad_ios.c`, `storage_device_ios.c`, `storage_device_ios.h` | GPL-3.0+ | Ideas only |
| 43 files with no header (`wineserver/main_ios.c`, `audio_null_ios.c`, `wg_parser*`, `wineios.c` and others) | Unclear: treat as GPL | Rewrite (`main_ios.c` is about 60 lines) |
| Wine fork `willfaust/wine`, branch `madeira-lgpl` (wine-11.4 + 130 commits) | LGPL-2.1+ (its `LICENSE-MADEIRA.md` lists every contributor) | Usable. Select the branch: the default `ios-build` was converted to GPL |
| FEX fork: commits before 2026-08-28 (snapshot `ac555dd8`, 2026-08-25; an older public pin is `04cbb90`) | MIT by the author's licence file ("that grant cannot be revoked") | Usable; ask the author to confirm. Later commits are GPL, except `IosMonoBridge.*` and `IosTeb.h`, which carry MIT headers |
| DXMT fork `ios-port` up to `59c1739` (2026-08-25) | MIT (branched before upstream became LGPL) | Usable; later commits GPL; the imported D3D9 frontend is LGPL |
| Madeira Dock, `madeira-d3d12` | GPL-3.0+ | No (and Madeira Dock drives Valve's Windows client, which `ROADMAP.md:40` bans) |
| Pre-rename "Mythic" snapshots | No licence on Madeira's own files | Read only |

### 4.3 Other traps

- **WineVision VR:** its top-level licence is MIT for its own code, but six of its own files carry SPDX
  GPL-3.0-or-later (listed in 2.2), its runtime plugin only works linked with Madeira's GPL bridges, its Steam client
  is GPL, and each patch follows the licence of what it patches. Its `THIRD-PARTY.md` calls upstream DXMT "MIT",
  which is wrong for its pin.
- **idevice:** its C FFI header appends libplist's LGPL `plist.h`, and its C++ bindings pull in LGPL code. Use the
  Rust crate behind Airlock's own small C interface.
- **StikJIT:** the source is MPL-2.0, but its prebuilt framework bundles StikDebug's AGPL `universal.js` and
  `legacy.js`. Do not ship the prebuilt framework.
- **StikDebug scripts:** do not send a modified `universal.js` through `script-data`; that distributes an AGPL
  derivative. Pass `script-name=universal.js` (StikDebug runs its own copy) or send a script written from the
  protocol (StikJIT's `INTEGRATION.md`).
- **MacVapoR:** `patches/opencomposite-double-press.patch` is GPL-derived despite the repo's MIT licence. Skip it.
  `crossover.patch` lives in a GPL repo; its author's NOTICE says BSD-3; ask her before copying it verbatim.
- **Playport:** its 2026-09-30 ownership audit reads Playport's own lines in the Mesa, Wine and vkd3d series as GPL;
  its later `LICENSING.md` and decisions 0040 and 0061 offer them under the upstream licences. Keep that evidence or
  ask before copying.
- **"Private fork" does not mean "secret":** FEX and DXMT refuse AI-written contributions, so Airlock's changes cannot
  go upstream. But an LGPL fork (DXMT, Wine) still has to be published with any build given to others. The wording
  in `ANY_GAME.md` section 5 and `FALLOUT4VR.md` risk 13 should say "not upstreamed", not "private".
- **idevice's AI policy:** pull-request descriptions and review replies must be written by a person.

---

## 5. Changes to the plan this suggests

These are proposals. `ANY_GAME.md`, `FALLOUT4VR.md` and `ROADMAP.md` were not edited.

### 5.1 Facts in the plans that prior art corrects

| Where | The plan says | Prior art shows |
|---|---|---|
| `ANY_GAME.md:451` (M4, x18 patcher) | "Madeira's equivalent is GPL" | `ios_jit_patch_x18` sits in `build/ntdll-unix/virtual_ios.c`, which carries Wine's LGPL header (written by Will Faust, 2026-03-17) |
| `ANY_GAME.md:452` (M4, display driver) | "Madeira had to write `wineios-drv` (GPL)" | `wineios.c` is a 688-byte stub; the display work is `IOSDisplayShim.m` (GPL, about 11 KB, easy to rewrite) plus `win32u-unix/driver_ios.c` (LGPL header) |
| `ANY_GAME.md:929-936` (section 5) | Madeira's Wine fork "saves little by itself" | `madeira-lgpl` is wine-11.4 plus 130 LGPL commits covering the ARM64EC-on-Darwin loader work |
| `ANY_GAME.md:937-938` | WineVision's runtime is Madeira's (GPL) | Its pinned Wine is the LGPL branch; the GPL part is Madeira's `app/` bridges that its plugin links |
| `ANY_GAME.md:975-977` | No transform feedback on MoltenVK, "so DXVK 3.x and vkd3d-proton are out" | utmapp/MoltenVK (Apache-2.0) adds geometry shaders and transform feedback and ships in UTM's visionOS IPA; KosmicKrisp with Playport's patches runs current DXVK and vkd3d-proton on iPhone. Not out, just later |
| `ANY_GAME.md:450` (M4, FEX) | Upstream FEX is not for Darwin "(inference)" | Confirmed: CMake refuses other hosts and #5046 was closed as not planned. MIT Darwin ports exist (`ac555dd8`, MacNeutron) |
| `ANY_GAME.md:316-320` (M1 pool floor 640 MiB) | 640 MiB is the provisional floor | WineVision's 640 MiB never-freed pool filled up in Fantastic Contraption; Madeira uses 896 MB; Playport fits Witcher 3 in 512 MiB by not copying pure x64 images |
| `FALLOUT4VR.md:248-253` (step 7) | DXVK-macOS first, because Proton's bridge needs DXVK | Two DXMT hand-offs exist (2.2, 2.6), one already on the headset; the DXVK-macOS detour can be skipped |
| `FALLOUT4VR.md:301` (memory, FEX row) | 0.3–0.8 GB | The pool also holds Wine's ARM64EC modules (Madeira copies them in), and pages the debugger prepared probably count against the memory limit (inference; Madeira marks them "no footprint" to avoid that) |
| `FALLOUT4VR.md:116` (evidence table) | Only Moss II on the headset | Add: WineVision fork's four Unity titles on M2 (claimed), and BCD's Shadow of Mordor at about 97 fps on M5 (flat, user report). M5 is a much faster chip than the user's M2 |

### 5.2 Changes by milestone

| Milestone | Change | Source | Effect (inference) |
|---|---|---|---|
| **M1** | Use the helpers that exist instead of building the dev path first: Apparition v0.2.0 (MIT) or stock StikDebug as the product path, and `apparition jit <bundle> --attach` from the Mac instead of the strap plus `jit26_lldb.py`. Keep the strap as a fallback | Apparition, StikDebug | Saves 2–3 days of tooling |
| M1 | **Keep the pool below `0x1000000000` (64 GiB) and below 2^40.** Stock StikDebug 3.1.15 and StikJIT write page addresses with 9 hex digits, so a pool above 64 GiB is silently never made executable (`KERN_CODESIGN_ERROR`). Airlock's builds have extended virtual addressing, so the system may place a pool that high. `universal.js` handles only 40-bit addresses. Only the visionOS fork and Apparition write full 64-bit addresses | StikDebug-visionos commit `af8f697` | Avoids a multi-day hunt |
| M1 | In the URL, always pass `pid` (or the app is not brought back to the front) and `script-name=universal.js`. Install exactly one StikDebug variant: stock and the visionOS fork register the same `stikdebug://` and `stikjit://` schemes. Turn off "Confirm JIT Links" (the prompt can appear behind the app on visionOS). On visionOS 26, turn on "Always Run Scripts" (the TXM check misreads the headset) | StikDebug source | Setup checklist for players |
| M1 | Plan for the visionOS StikDebug port's 120-second script cap: the whole pool must be prepared and the debugger detached within 120 s, or use Apparition, which stays attached | WineVision patch notes | Decides helper choice |
| M1 | Measure the debugger stop cost with Wine's signal traffic: ignore `EXC_BAD_ACCESS`, `EXC_BAD_INSTRUCTION` and `EXC_SOFTWARE` before attaching (separated by pipe characters, sent before `vAttach`); debugserver has no `QPassSignals`, so each remaining signal is a round trip | WineVision, Apparition, Madeira | Prevents 54 s startup pauses and watchdog kills |
| M1 | Test Apparition's keep-alive (silent audio) behind a Full Space, and whether `debugproxy` is reachable after a headset reboot without Xcode mounting the Developer Disk Image | Apparition, StikDebug-visionos | Two open questions nobody has answered |
| M1 | Add a five-line probe: call `thread_set_x86_64_compat(1)` on the headset. The visionOS 27 SDK declares it with no availability marking (`mach/mach_traps.h:305`), while the x18 and 4 KB-page APIs are marked unavailable (`os/arch/arm64.h:122,139,183`). Expect a refusal; if it works, FEX gets hardware memory ordering, a large CPU win | CrossOver ARM64 preview notes; checked in the local SDK | Cheap; settles a big performance question |
| M1 | Set the pool target for Fallout 4 VR at 1 GiB or more, with memory returned when freed, and measure its effect on the 8 GB limit | WineVision, Madeira, Playport | Feeds `FALLOUT4VR.md` 5.1 |
| **M2** | Add VeRantyx's `dxbcscan` and `vxrt_doctor.py` (MIT, built on the Mac) to `tools/win_census.py`: they list Fallout 4 VR's imports and test-compile its shaders to Metal. The shaders sit in `.ba2` archives inside depot 611661 and may need extracting first | VeRantyx | Shader and API coverage evidence in 1–3 days |
| **MT** | Use an ARM64 Wine on the Mac (MacNeutron, MIT and free, or CrossOver Preview ARM64) instead of CrossOver 26.3 under Rosetta. Its unix side is arm64, so klvr loads natively and the unproven 1–2 week x86_64 klvr spike disappears (MacVapoR builds its `wineopenxr.so` this way). Mac FEX speed is still optimistic: macOS gives it hardware memory ordering and 4 KB pages | MacNeutron, MacVapoR | Saves 1–2 weeks; closer to the headset stack |
| **M4** | Ask D1 now with a concrete list: the `madeira-lgpl` Wine fork; the LGPL-headed `build/*-unix` files at the pins in 4.2; FEX `ac555dd8`; DXMT `ios-port` to `59c1739`. Amend `ROADMAP.md:40` from "Madeira's code (GPL)" to "Madeira's GPL code" if you agree | Section 4.2 | M4 from 22–30 to about 10–15 weeks |
| M4 | FEX: rebase onto upstream FEX-2610 or later, carrying MacNeutron's MIT patches `0005` (read-write view, including the cache load path) and `0001` (Darwin unixlib) and Madeira's MIT-era commits (`1587b008`, `6084de07`, `d21da240`, `IosJitAlias.cpp`). Start from Valve's `FEX_Config.json` | FEX, MacNeutron, Proton | FEX items 3–4 weeks to 1–2 |
| M4 | DXMT: start from utmapp/dxmt `8b9d334` or later, add WineVision's LGPL `0003` and `0005`–`0009` and its freeze fixes. Build LLVM 15 with UTM's recipe and patch. Run utmapp's 177-check suite on the headset early: DXMT needs no JIT, so this can run before M4's Wine work | utmapp, WineVision, UTM | DXMT port 3–4 weeks to about 1–1.5 |
| M4 | Do not pick VXRuntime as the runtime now (Mac only, 10 days old, fault-driven calls, no low memory on visionOS). Re-check it at M4a; its Elite Dangerous progress makes it a credible second option for D3D11 + OpenVR | VeRantyx | Keeps an option open |
| **M5** | Skip DXVK-macOS. First light: copy the eye texture inside `vrclient`'s D3D11 Submit into a keyed-mutex shared texture on the game's DXMT device and hand its `MTLTexture` and `MTLSharedEvent` to klvr in-process (MacVapoR's method, no DXMT change). Performance: WineVision's `0004` frame bridge (LGPL) with its MIT headers and the fork's 6-ticket queue | MacVapoR, WineVision | M5 4–6 weeks to about 2–4 |
| M5 | Start the test scene from WineVision's `vr-smoke/main.c` (MIT D3D11 OpenVR cube) | WineVision | Days |
| M5 | **Keep presenting frames when the game stalls.** BCD #9 reports `backboardd` killing an app whose Compositor Services layer has submitted no frame for more than 2.0 s (the system UI restarts with it). Check that Airlock's compositor re-presents the last frame during loads and FEX or DXMT shader stalls | BCD #9 | Avoids crashes on loading screens |
| M5 | OpenVR checks from WineVision's OpenComposite patches: MSVC and mingw return structures from OpenVR methods differently; D3D11 eye bounds can be inverted; haptic durations can overflow 32 bits; capture Wine's modal error dialogs in the log (BONEWORKS "hung" on one) | WineVision | Avoids known failures |
| **M5b / M7** | The Lab: add quad-overlay support and the haptic-duration fix before trying it; WineVision's run failed on both | WineVision fork | The Lab ready sooner |
| **M6 / M6-F4** | The four Unity titles reported by the WineVision fork are the first evidence that Unity games run through FEX on the headset (whether Mono or IL2CPP is not recorded). Keep the Mono benchmark gate for The Forest | WineVision fork | Lower M6 risk |
| **M9** | Two references for the Windows OpenXR DLL: WineVision's `wvr_openxr.dll` (MIT), or Proton's `wineopenxr` with `crossover.patch` (BSD-3) talking to `kl_openxr` after `kl_openxr` gains `XR_KHR_metal_enable` (template: MacVapoR's `runtime.m`) | WineVision, MacVapoR | 2–4 weeks off M9 |
| **M10** | Ship FEX's disk cache per game; its load path needs MacNeutron's read-write view. Pre-built caches must come from Airlock's own FEX build | FEX-2610, MacNeutron | Design done |
| **M3 and FALLOUT4VR step 9 (hands)** | Throw assist: add a gaze-alignment term and a tracking-loss fallback from Meta's ThrowAssist; do not copy its speed scoring (it saturates at 2 m/s and would pick below-peak samples) | Meta HandGameplay | Better grenades and throws |
| Hands | Pose filter: on tracking loss, hold or damp, then blend back over 0.1 s instead of snapping (today `KleptonHandPoseFilter` snaps after a gap over 150 ms or a jump over 25 cm) | Meta HandGameplay | Fewer jumps when the wrist turns for the Pip-Boy |
| Hands | Gesture latching: whichever of pinch or fist starts first holds until released; cap partial analog values at 0.45 so only a real pinch or fist crosses a click threshold | HandEmu | Fits "never trade a false shot for a faster one" |
| Hands | Sense controllers: A/B test MacVapoR's 40 ms least-squares velocity fit against Airlock's absolute throw speed (not the 28% timing ratio, which damping would not change). Read the PS button on visionOS 27 the way the ALVR client does, as a spare Pip-Boy or pause button | MacVapoR, ALVR client | Controller throws; one more button |
| Hands | Optional for Fallout 4 VR rifles: a "virtual stock" profile assist that aims the weapon hand along the line to the off hand when the off hand is near the barrel. Input-layer only, no game patch | Meta's two-handed aiming design | Steadier aim; needs on-headset testing |
| Hands | Alyx catch (HANDS_GOAL): stretch the catch window along the object's velocity, through the Lua observers if they can | Meta blog | Toward the 70% catch target |
| **Alyx, K1 or a winlab build** | Take the eye-flash fix for all six `vr_eyeball` shaders, and Klepton PR #9 foveation with myMartek's refinements. Both touch pinned files (`kl_vulkan.c`, `kl_reproject.h`), so they wait for a kit rebuild | myMartek fork, Klepton upstream | Fixes flashes in later chapters; GPU headroom |
| Alyx, launcher | Backport SteamCloudKit's fixes (`localSettled`, busy-upload restart, `batchLedger`, retry on "too many pending"); launcher files are not pinned | myMartek fork | More robust cloud saves |
| **If M1 fails** | The research option gains references: VeRantyx's `TRANSLATOR.md` design, xboxrecomp (MIT), bloodborne-recomp (GPL, method only), GoldenEye-Recomp-ios (Unlicense, on the headset) | Section 3.2 | Better-informed costing |

### 5.3 Fallout 4 VR in particular

- **Nothing in prior art solves the Steam session within the rules.** Every iOS project that runs SteamStub games
  either drives Valve's Windows client or strips SteamStub. So D2 decides whether Fallout 4 VR happens at all, and it
  is the decision to make first.
- **One new lead for D2 option C (inference):** myMartek's `kl_lx` (MIT, about 88 Linux syscalls) runs a Linux
  ARM64 program with its own `ld.so` and glibc on the headset; it is the closest existing base for running Valve's
  Linux ARM64 `steamclient.so` in-process. It refuses fork and exec and does not deliver cross-thread signals, which a
  Steam client may need. NotProton's Darwin port of `lsteamclient` (GPL, read only) shows the loader changes option C
  would need.
- **Prove the runtime with a game that starts with Steam closed,** then add Fallout 4 VR once D2 exists. Candidates:
  The Forest (DRM-free per PCGW) or Borderlands 2 VR if the census finds no SteamStub (`FALLOUT4VR.md` section 9).
  This keeps M4, M5 and the shim work useful even if D2 stalls.
- **Keyboard:** OpenComposite's compatibility sheet confirms that naming the character needs the SteamVR keyboard.
  Shim pack item 1 stays a hard blocker.
- **HMD identity:** xrizer PR #430 (open) is still the only public recipe for getting the Touch scheme; nothing newer
  was found.
- **Performance anchors:** M2 headset, D3D11 VR: 24–29 fps (Moss II) and about 43 fps in one Tilt Brush window. M5
  headset, flat D3D11 open world (Shadow of Mordor, 2014): about 97 fps uncapped. Fallout 4 VR is heavier on the CPU
  than either. The planning numbers in `FALLOUT4VR.md` 3.2 stand; the TSO probe in M1 could move them a lot.
- **Shader stalls under FEX and DXMT can exceed 2 s** on first play (inference from the M5 watchdog report); the
  compositor must keep presenting, and the DXMT shader cache and FEX disk cache should persist between launches.

### 5.4 Revised Fallout 4 VR timeline (inference, low confidence)

| Step (from `FALLOUT4VR.md` 4.1) | Plan today | If D1 = yes | If D1 = no |
|---|---|---|---|
| M1 | 1–2 weeks | 1–2 weeks | 1–2 weeks |
| M4a + M4 | 24–34 weeks | about 12–19 weeks | about 17–24 weeks |
| D2, Steam session | 8–16 weeks | 8–16 weeks (no prior art helps) | 8–16 weeks |
| M5 | 4–6 weeks | about 2–4 weeks | about 2–4 weeks |
| Shim pack | 3–6 weeks | about 3–5 weeks | about 3–5 weeks |
| M6-F4 | 6–10 weeks | 6–10 weeks | 6–10 weeks |
| **Critical path** | **46–74 weeks (11–17 months)** | **about 32–56 weeks (8–13 months)** | **about 37–61 weeks (9–14 months)** |

The M4 figures with D1 assume: Wine in one process 4–5 weeks to about 1.5; x18 patcher 2–3 to under 1; FEX 3–4 to
1–2; display driver 3–4 to about 1.5; DXMT 3–4 to about 1–1.5; audio 2–3 to about 1–1.5 (design known, code
rewritten); toolchain and tests to about 1. Without D1, only the FEX, DXMT, toolchain and audio savings apply. If D2
cannot be done within the rules, Fallout 4 VR stops regardless (`FALLOUT4VR.md` risk 2).

### 5.5 Decisions this puts in front of you

1. **D1, now concrete:** may Airlock use the `madeira-lgpl` Wine fork, the LGPL-headed iOS Wine files at the pins in
   4.2, and Madeira's FEX and DXMT changes from before 2026-08-28, after Will Faust confirms in writing? If yes,
   `ROADMAP.md:40` would ban "Madeira's GPL code" instead of "Madeira's code".
2. **D2, unchanged but more urgent:** prior art adds no in-rules option. Decide it before M4 starts, and decide
   whether the first runtime title is The Forest or Borderlands 2 VR rather than Fallout 4 VR.
3. **Default JIT helper:** Apparition (MIT, stays attached, can grow the pool, one author) or StikDebug (AGPL, many
   users, detaches, the visionOS port caps scripts at 120 s and is idle).
4. **A test run of someone else's app (optional, needs disk):** installing WineVision VR or Madeira as separate apps on
   the headset would give real numbers before M4, without copying code. WineVision needs about 60 GB to build; this
   Mac has about 17–22 GiB free. Madeira's IPA would run only as a flat iPad app, and DRM'd games there go through
   Madeira Dock (Valve's Windows client), which needs your ruling even as a test.
5. **Later, Vulkan route:** keep DXVK on KosmicKrisp (Playport's patches) as a fallback only, or not at all.

---

## 6. What to watch

| What | Where | Why it matters |
|---|---|---|
| A native visionOS Madeira build; a reply to #336 | [Madeira #336](https://github.com/willfaust/Madeira/issues/336) | Would show Wine + FEX + DXMT as a native xros app, and Madeira's view on its licences |
| Will Faust's answer on licences | Madeira repo | Settles D1's legal side |
| WineVision r20 results (The Lab haptic fix), new titles, any Fallout 4 VR attempt | [xatophilip fork](https://github.com/xatophilip/WineVisionVR) `docs/windows-vr-status.md` | The only immersive PC VR evidence on the headset |
| FEX monthly releases (2611 and on); the Darwin stance | [FEX releases](https://github.com/FEX-Emu/FEX/releases) | Rebase cost; disk cache changes |
| MacNeutron's FEX patches | [chadouming/MacNeutron](https://github.com/chadouming/MacNeutron) | The freshest MIT Darwin FEX work |
| CrossOver 27 source release (early 2027) | CodeWeavers | A maintained Darwin FEX |
| DXMT upstream: interop interfaces, DXIL converter | [3Shain/dxmt](https://github.com/3Shain/dxmt) | Could replace Airlock's frame-bridge patch |
| utmapp/dxmt on a real headset | [utmapp/dxmt](https://github.com/utmapp/dxmt), UTM releases | First visionOS DXMT game run |
| KosmicKrisp geometry shaders (Mesa MR !44786), iOS support; MoltenVK PRs #2786 and #2812 | Mesa, MoltenVK | Whether a Vulkan route (DXVK) becomes practical |
| StikDebug: the 36-bit address fix upstream, on-device pairing (#470), Bonjour port discovery in a release | [StikDebug](https://github.com/StikDebug/StikDebug) | Player setup and pool placement |
| Apparition: Wine mode on a headset; keep-alive; Developer Disk Image mounting | [Apparition](https://github.com/illixion/Apparition) | Default helper choice |
| iloader PR #565 (wireless Vision Pro pairing) | [nab138/iloader](https://github.com/nab138/iloader/pull/565) | Pairing without Xcode |
| VeRantyx: ARM64 build, Elite Dangerous, any visionOS work | [Ag3497120/VeRantyx](https://github.com/Ag3497120/VeRantyx) | A possible non-Wine runtime |
| Klepton PRs #10–#22; rebelancap's branches | [Klepton](https://github.com/shinyquagsire23/Klepton/pulls) | x18 veneers and pacing fixes that apply to Airlock's base |
| AVP Play and `kl_lx` | [myMartek/avp-play](https://github.com/myMartek/avp-play) | Linux runtime work relevant to D2 option C |
| Steam Frame: a rating for 611660; Proton ARM64 OpenXR crash ([#10211](https://github.com/ValveSoftware/Proton/issues/10211)) | Steam, Proton | Valve's own ARM evidence for Fallout 4 VR |
| BCD's frame watchdog report | [bcd-games #9](https://github.com/thebcd69/bcd-games/issues/9) | Confirms or refutes the 2 s rule |
| visionOS 27.x updates; Apple sign-in changes (the 2026-10-12 -80045 break) | Apple | Any of these can break the JIT or signing path overnight |
| New native ports | [AVP Ports Index](https://github.com/edgytoast/avp-ports-index) | Techniques and listing |
| Phasmophobia's Unity 6 update (November 2026) | Steam news | Census re-run (M2, M9) |
