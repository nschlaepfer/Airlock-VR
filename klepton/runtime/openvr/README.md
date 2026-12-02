# OpenVR shim (libopenvr_api replacement)

Half-Life: Alyx's Linux ARM64 build talks to the headset through OpenVR: its
`libvr.so` calls `VR_InitInternal2` and `VR_GetGenericInterface` on the
`libopenvr_api.so` it ships. On Linux that library finds SteamVR. On Vision Pro
there is no SteamVR, so Klepton replaces the library with this one (the same
move it makes for `libOVRPlugin.so` and the OpenXR loader) and the game gets
head tracking, frames and PSVR2 Sense input from visionOS instead.

```
 Alyx (libvr.so, libclient.so ...)           Linux ARM64, relinked by klepton-ld
        |  VR_GetGenericInterface("IVRSystem_0xx") -> C++ vtable calls
        v
 this shim   src/        IVRSystem  IVRCompositor  IVRInput  (+ chaperone, settings, render models)
        |  klvr_platform.h (plain C seam)
        v
 platform/klvr_platform_klepton.c   ->  kl_ovrp_* (poses, buttons, haptics, frame records)
                                        kl_vulkan_* (eye images, frame fence)
        v
 Klepton's visionOS frontend: CompositorServices, ARKit, GameController (Sense)
```

## What each part does

- **Vtables for every OpenVR version.** We cannot see which interface
  versions Alyx asks for until it boots, so `tools/gen_vtables.py` walks all
  64 tagged OpenVR SDK releases and builds all 123 interface versions from
  Valve's own `openvr_api.json`, cross-checked against `openvr.h`. A method we
  implement lands in its slot in every version that has it. A method we do not
  implement lands on a stub that logs `NOT IMPLEMENTED: IVRxxx::Name` once and
  returns zero, or an error code when the method returns one.
  `KLVR_STRICT=1` aborts on the first one instead.
- **IVRSystem** (`klvr_system.cpp`): render target size, projection, eye
  offsets and IPD from CompositorServices' view geometry; device classes and
  properties; poses in the standing and seated universes; events; the legacy
  controller-state API.
- **IVRCompositor** (`klvr_compositor.cpp`, `klvr_vk_submit.cpp`):
  `WaitGetPoses` blocks on Klepton's frame pacer and pins the head pose for
  the frame. `Submit` blits each eye from the game's `VkImage` into Klepton's
  eye image on the game's own queue, which handles side-by-side bounds, flips
  and format changes. The second eye closes the frame with the pose it was
  rendered from, so reprojection corrects against the real pose.
- **IVRInput** (`klvr_input.cpp`): reads the game's action manifest and the
  binding file it ships for our controller type, then evaluates those bindings
  against the Sense controllers every `UpdateActionState`. This covers
  boolean, vector1/2, pose, skeleton and vibration actions, the `button`,
  `trigger`, `joystick`, `dpad`, `grab`, `toggle_button` and `scalar_constant`
  modes, action sets and device restriction. Chords and `complex_button` are
  logged, not served.
- **Hand skeleton** (`klvr_skeleton.cpp`): the 31-bone SteamVR hand. The
  reference poses are Valve's own data, from the BSD-licensed SteamVR Unity
  plugin (`tools/gen_hand_poses.py`), because a skeleton that is off by one
  axis puts the fingers through the palm. Live poses blend Valve's open hand
  and fist per finger, using curls estimated from Sense contact: the thumb on
  the buttons or stick, the index finger on the trigger, the middle finger on
  the grip.
- **Haptics:** `TriggerHapticVibrationAction` and the legacy pulse go to the
  Sense controllers through Klepton's CoreHaptics path.

## Choices that may need revisiting on device

| Choice | Why | Knob |
|---|---|---|
| Controllers present as **Oculus Touch** | Alyx ships Touch bindings, and Sense has the same layout: a stick, two face buttons, a trigger, a grip and capacitive touch | `KLVR_CONTROLLER_TYPE`, `KLVR_BINDING_FILE` |
| Sense pose -> OpenXR grip: Klepton's pose pitched +37 deg about X | Klepton stores the Sense pose pitched -37 deg for OVRPlugin guests; kl_openxr undoes it the same way | `KL_XR_GRIP_PITCH` |
| Controller "raw" pose = SteamVR's Touch device origin | From the "openxr_grip" component of SteamVR's Quest 2 controller render models: the grip sits at (-/+0.007, -0.0018, 0.102) m, pitched 20.6 deg up, in the device's frame | `KLVR_RAW_FROM_GRIP="x,y,z,pitch"` |
| "Grip limit" skeleton pose = 80% of the fist | Valve's plugin does not ship that pose | `KLVR_GRIP_LIMIT` |
| No eye-tracked foveation | visionOS does not give apps gaze, so `GetEyeTrackedFoveationCenter` returns false and the game falls back to its fixed path. The foveation thread owns what replaces it | none |
| Render size = the platform's per-eye size | Taken from `kl_ovrp_eye_texture_size` | `KLVR_RENDER_SCALE` |
| No render models, no settings store, 2 m play area | Alyx draws its own hands, and visionOS draws its own boundary | `KLVR_PLAY_AREA_M` |
| Vulkan only | Source 2 on Linux renders with Vulkan. The Windows build's null display takes any texture type and drops it (below) | none |

## The Linux-to-Darwin ABI

The game is a Linux (AAPCS64) caller, and this shim is compiled for Apple's
arm64 ABI. The two differ on arguments narrower than 32 bits. Apple's ABI has
the caller zero- or sign-extend them and lets the callee rely on that, while
AAPCS64 leaves the upper bits undefined. Every OpenVR method with a `bool`,
`uint16_t` or similar argument (30 of them, such as `TriggerHapticPulse` and
`FadeToColor`) is therefore reached through a generated thunk that takes the
argument as `uint32_t` and truncates it explicitly. `tests/` calls one of
these slots with junk in the upper bits to prove it.

Struct layouts match: `openvr.h` packs the same way on `__linux__` and
`__APPLE__`. The interfaces have no virtual destructors, so slot N is the
Nth method on both sides.

## Building and testing (host)

```
make test VULKAN_INCLUDE=<Vulkan-Headers>/include
```

The test drives the shim through `VR_GetGenericInterface` and Valve's own C++
interface classes, so a slot out of place or an implementation that fell
through to its stub fails it. The platform in this build is
`platform/klvr_platform_null.c`, which a test can script: poses, buttons, fake
Vulkan entry points. It checks 302 things, including binding evaluation, action
sets, pose actions, the skeleton, compressed bone data, haptics routing, eye
blits with bounds and flips, and the narrow-argument thunk.

`make test` also runs the Fallout 4 VR shim pack's tests (below):
`test_defaults` (with no knob set, 352 answers equal to the shim before the
pack, from `tests/fixtures/defaults_golden.txt`), `test_fo4vr_pack` once per
knob mode, and `test_threads`, plain and, where the compiler has it, under
ThreadSanitizer (`make test-threads` alone).

`make regen OPENVR_REPO=... STEAMVR_UNITY_REPO=...` regenerates
`src/generated/`, which is checked in so normal builds need neither clone.

## The Fallout 4 VR shim pack (off by default)

`docs/FALLOUT4VR.md`, step 10. Every item is behind its own knob, which a
per-game profile sets; with none set the shim answers Alyx exactly as before
(`tests/test_defaults.cpp`). Each knob is read once, on first use.

| Knob | What it does |
|---|---|
| `KLVR_KEYBOARD=1` | `ShowKeyboard`/`ShowKeyboardForOverlay` (every version) succeed and hand the request to the platform's text entry (`klvr_plat_text_begin/poll/end`); its answer becomes `VREvent_KeyboardCharInput` typed key by key, as SteamVR's keyboard sends it ("\b" per removed character, then one event per character of the new text), `VREvent_KeyboardDone` and `VREvent_KeyboardClosed`; a game on the flag-taking `ShowKeyboard` (`IVROverlay_024` on) also gets `VREvent_KeyboardOpened_Global`/`KeyboardClosed_Global`. An edit goes into the event queues only while they hold fewer than 32 events, so a long one never pushes out its own first keys or other events. `GetKeyboardText` and `HideKeyboard` work. A platform without text entry (Klepton's, today) is answered as `default` is. A game whose SDK predates `IVRSystem_011`/`IVROverlay_010` polls with no size: with this knob (or `KLVR_FOCUS_EVENTS`) those polls work and copy the event header plus 16 bytes of data, which every SDK's `VREvent_t` holds; with neither they stay stubs |
| `KLVR_KEYBOARD=default` | Every request is answered at once with the game's own text: `KeyboardDone`, `KeyboardClosed`, so a name screen passes with its default name |
| `KLVR_HMD_IDENTITY=oculus_rift` or `oculus_touch` | The HMD says `oculus` / `Oculus` / `Oculus Quest2` with serial `WMHD315M3010GV` (the strings both xrizer configurations that got Fallout 4 VR's Touch scheme reported), and the controllers are its Touch controllers (Joystick axis 0); the preset names the HMD's own `ControllerType`, `rift` or `oculus_touch`, the one string the two differ in |
| `KLVR_FOCUS_EVENTS=1` | The platform's focus (`klvr_plat_app_focus`: on Klepton the GPU gate, closed while visionOS has the user elsewhere) drives `ShouldApplicationPause`, `IsInputAvailable` (and `IsInputFocusCapturedByAnotherProcess`, `CaptureInputFocus`, `IsDashboardVisible`) and posts `VREvent_InputFocusCaptured`/`DashboardActivated`, `DashboardDeactivated`/`InputFocusReleased` and `VREvent_Quit`; `AcknowledgeQuit_Exiting` reaches `klvr_plat_quit_acknowledged`; `AcknowledgeQuit_UserPrompt` (the game asks the user first) takes the dashboard down, gives the game its input back while the platform still says quit, and reaches `klvr_plat_quit_prompting` |
| `KLVR_REPORT_GAME_HZ_MIN=<Hz>` | The floor under the reported display rate (`KLVR_REPORT_GAME_HZ`), 20 by default; 0 is no floor |
| `KLVR_APP_KEY=<key>` | `GetApplicationKeyByProcessId` answers this (e.g. `steam.app.611660`) instead of `steam.app.546560` |
| `KLVR_HAPTIC_HOLD_MS=<ms>` | Each legacy `TriggerHapticPulse` plays for at least this long, or until the next pulse, so pulses re-fired every frame at a low frame rate join up. 0 by default |

Threads: legacy controller state, `TriggerHapticPulse`, `Submit` and event
polling may be called from any of the game's threads at once (Fallout 4 VR
polls on its own OpenVR thread and submits from a loading-screen thread);
`WaitGetPoses` from one thread at a time.

## The Windows build: `vrclient_x64.dll` with a null display (Airlock)

For a Windows game in the Mac's CrossOver bottle (`docs/FALLOUT4VR.md`,
section 4, steps 2 and 5). The game's own `openvr_api.dll` reads the runtime
folder from `openvrpaths.vrpath`, loads `<runtime>\bin\vrclient_x64.dll`
(`bin\`, not `bin\win64\`, in every SDK's `openvr_api_public.cpp`; Wine's
`+loaddll` showed the game loading `SteamVR\bin\vrclient_x64.dll`) and talks
to it through `VRClientCoreFactory("IVRClientCore_003")`. This build is that
DLL: the shim's sources, `platform/klvr_vrclient_win32.cpp` (the factory and
IVRClientCore_003's seven methods, served by the shim's own `VR_*` entry
points) and `platform/klvr_platform_win32.c`, a platform that shows nothing
and stays inside the game's process (SteamVR's compositor cannot start under
CrossOver: it needs cross-process shared D3D11 resources):

- frames on a timer at 90 Hz; the head fixed; two Touch-style controllers
  connected and still, nothing pressed; the headset's own geometry as the shim
  reported it on device (2304x1824 per eye, left eye tan L 1.732 R 1.000
  U 1.000 D 1.192, 68.6 mm IPD);
- `Submit` accepts every eye texture, D3D11 or any other type, and drops it
  without touching the GPU (`klvr_compositor.cpp` takes non-Vulkan textures
  only in this build); the texture's own description (`GetDesc`) is logged at
  first and on every change;
- a log line per event and a status line every 5 s from Init to Cleanup
  (WaitGetPoses calls, submits per eye, frames, haptic pulses, NOT
  IMPLEMENTED count, whether the game's window has the focus, the last
  error), on stderr (CrossOver's `--cx-log` puts it in `wine.log`) and in a
  file; a line repeated more than 20 times is counted instead of written;
- Steam's own client loads whichever runtime is registered too, as
  `VRApplication_SteamWatchdog`. Its Init is refused with
  `VRInitError_Init_WatchdogDisabledInSettings`, as SteamVR refuses a
  watchdog it has disabled, and openvr_api unloads the DLL from Steam.
  Accepted, Steam took the null display for a running headset and asked for
  `IVRSteamPrivate_031` down to `_001` hundreds of times a second.

```
brew install mingw-w64                       # GCC 16.2, binutils 2.47
make win64 VULKAN_INCLUDE=<Vulkan-Headers>/include
make win64-test VULKAN_INCLUDE=... WINE="<CrossOver>/bin/wine --bottle Steam"
```

`make win64` writes `build/win64/vrclient_x64.dll` (linked statically: it
imports only `KERNEL32`, `USER32` and the UCRT, and exports only
`VRClientCoreFactory`, `platform/vrclient_x64.def`) and
`build/win64/test_win_vrclient.exe`, which loads the DLL as `openvr_api` does
and calls the interfaces Fallout 4 VR asks for through raw vtable slots, the
way MSVC makes the call (271 checks: struct results, narrow arguments, 90 Hz
pacing, D3D11 submits, a scripted press, the refused Steam watchdog, the
control channel's parser, queue, waits and timing against a made-up clock, and
the channel end to end through the DLL: presses, sticks, the head and hand
poses, the SteamVR keyboard's answers across mode changes, and a control file
cut short or replaced, from lines written while it runs; sixteen threads in
`FlushProcessWriteBuffers` at once under `KLVR_WIN_SERIAL_FLUSH`; the
struct-result and frame-loop slots are checked both through `IVRSystem_017` /
`IVRCompositor_021`, the versions `openvr_api.dll` names, and through
`IVRSystem_019` / `IVRCompositor_022`, the ones the game asks for). The DLL
keeps its debug info for symbolising a crash address, with build paths
remapped (`-ffile-prefix-map`): the source tree reads as `.` and the Vulkan
headers as `vulkan-include`, so it carries no home-directory paths.

Installing it (from the Airlock repo, `tools/f4vr_mac_triage.sh`):
`runtime airlock` copies the DLL to the bottle's
`C:\AirlockVR\bin\vrclient_x64.dll` (and `bin\win64\`), saves
`C:\users\crossover\AppData\Local\openvr\openvrpaths.vrpath` once as
`openvrpaths.vrpath.steamvr-backup` and points its `runtime` at
`C:\AirlockVR`; `runtime steamvr` puts the saved file back; `runtime` says
which is registered. Nothing goes into the game's folder.

Two ABI points, both Windows-only:

- **Struct results.** MSVC returns a struct from a C++ method through a
  hidden pointer passed after `this` (and hands it back in RAX), whatever its
  size; a plain function such as a vtable slot here takes that pointer first.
  `tools/gen_vtables.py` therefore emits an `aggret_` thunk for each of the 15
  methods that return a struct (`GetProjectionMatrix`, `GetEyeToHeadTransform`,
  `GetCurrentFadeColor`, ...) and routes their slots through
  `KLVR_AGGRET(...)`, which is the slot itself everywhere but `_WIN32`.
- **No weak symbols.** The mingw-w64 assembler in use resolves several weak
  definitions in one PE/COFF object to the wrong functions (a four-function
  test came out calling f1, f4, f1 and f3; LLVM's assembler on the same
  assembly gets it right). The weak stubs are how every unimplemented method
  gets its NOT IMPLEMENTED line, so this build compiles
  `build/win64/klvr_registry_win.cpp` in place of `klvr_registry.cpp`: the
  same vtables without the stubs of the methods the other objects define
  (`tools/win_stubs.py`, from their `nm` output), the rest plain definitions.

Knobs of this platform (the shim's own, such as `KLVR_HMD_IDENTITY`, work as
everywhere):

| Knob | What it does |
|---|---|
| `KLVR_HOST_INPUT="<at s>:<for s>:<hand l\|r>:<control>,..."` | Scripted presses, timed from Init: `a`, `b`, `trigger`, `grip`, `stick`, `menu`, `system`, or `up`/`down`/`left`/`right` on the stick. Each is logged as it starts, with whether the game's window had the focus (the status line says so too). `40:0.4:r:b,55:0.4:r:b,70:0.4:r:b` gets Fallout 4 VR from "Press any button to start" to its main menu, where B does nothing; repeat a press, since one can be missed (a single trigger press at 40 s once left the title screen up) |
| `KLVR_HOST_CONTROL=<Windows path>` | A live control channel: from Init to Cleanup a thread reads the file every 20 ms and runs each line appended to it (lines already there at Init run first, as a script). One command a line: `press <hand> <button> [<s>]` (0.2 s by default), `hold`, `release <hand> <button\|all>` or `release all`, `touch`, `stick <hand> <x> <y> [<s>]`, `trigger`/`grip <hand> <value> [<s>]`, `head [yaw\|pitch\|roll <deg>] [pos <x> <y> <z>]` (or `dyaw`... `dpos` to change it by that much, `head reset`), `hand <hand> ...` (the controller's grip pose relative to the head, the same parts), `text <answer>` (the SteamVR keyboard's answer under `KLVR_KEYBOARD=1`: the open keyboard waits for it), `text-cancel`, `keyboard off\|default\|1\|launch` (`KLVR_KEYBOARD` from now on), `wait <s>`, `reset`, `mark <text>`; a hand is `l`, `r` or `both`, a button `a b x y trigger grip stick menu system`; a line starting with `!` runs at once even during a wait, and `!clear` drops what is queued. Each line run, each line not understood (`error:`) and each timed control that ends is logged with its frame (WaitGetPoses calls so far) and the time since Init. The full grammar is at the top of `platform/klvr_control_win32.c`; `tools/f4vr_mac_triage.sh --control` and its `control` mode write the file. Windows build only. Every `ShowKeyboard`, `GetKeyboardText` and `HideKeyboard` call is logged with its arguments and flags in this build, whatever `KLVR_KEYBOARD` says |
| `KLVR_WIN_SERIAL_FLUSH=1` | A CrossOver workaround: at Init, ntdll's `NtFlushProcessWriteBuffers` (kernel32's and kernelbase's `FlushProcessWriteBuffers` forward to it) becomes a jump to a wrapper that lets one caller in at a time and runs a copy of Wine's 32-byte syscall stub (anything else is left alone); the DLL is pinned. Under CrossOver 26.3 on the Mac, four or more threads flushing at once deadlock for good, and Microsoft's Concurrency Runtime (msvcr110, which Fallout 4 VR's NEW game needs) does that in the game's first load. Off by default; the status line counts the calls |
| `KLVR_LOG_FILE=<Windows path>` | Where the log file goes (forward slashes work; `0` for none); default `klvr.log` beside the DLL |
| `KLVR_EYE_SIZE="W,H"`, `KLVR_TAN="L,R,U,D"`, `KLVR_IPD_M` | The display's geometry (left eye; the right one mirrored) |
| `KLVR_HOST_HEAD="x,y,z,yaw_deg"`, `KLVR_HOST_HANDS=0` | Where the fixed head is (default 0,1.6,0,0); no controllers |
| `KLVR_HOST_FPS=N` | Frames paced at N per second while the display reports 90 Hz |
| `KLVR_WIN_TEXTURE_DESC=0` | Log a submitted texture's type only, without asking it for its description |

First contact (2026-10-22, CrossOver 26.3, D3DMetal, Fallout 4 VR build
2772164 started with Steam's own variables): the game loads the DLL, asks for
`IVRSystem_019`, `IVRCompositor_022` and `IVRRenderModels_005` (not the
`_017`/`_021` its `openvr_api.dll` also names), submits a 4608x1824
`R8G8B8A8_UNORM` D3D11 texture per eye (each eye a half) at 90 Hz, hits no
NOT IMPLEMENTED method, shows "Press any button to start", and with one
scripted trigger press its main menu (New, Load, Settings, Crew, Quit),
under D3DMetal and under DXMT alike. At the menu the game's resident memory
is about 1.4-1.5 GB and its physical footprint (which counts its Metal
allocations) about 3.7-3.9 GB (`sessions/f4vr-mac/` in the Airlock repo).

## Integrating into Klepton

The Klepton fork belongs to the "Boot Alyx engine via Klepton" thread, so the
fork change ships here as a patch for that series:
`klepton/0009-m_alyx-bind-libopenvr_api.so-to-the-OpenVR-shim.patch`. It
applies on top of that thread's patches 0001 to 0008 and does three things:

1. **Build.** The Makefile compiles `src/*.cpp` and
   `platform/klvr_platform_klepton.c` into `m_alyx` when `KLVR_DIR` (default
   `runtime/openvr`) points at this directory. Without it the build is as
   before.
2. **Imports.** `m_alyx` treats `libopenvr_api.so` as served, so the game's
   copy is never mapped, and resolves `VR_*` names through
   `klvr_klepton_lookup` ahead of the glibc personality. `--gap` shows them
   resolved.
3. **Frame clock.** Nothing on the Mac installs a pacer, so the shim runs in
   host mode (below). The visionOS app will install
   `klvr_klepton_set_frame_pacer(guest_pace_wait)` where it installs the
   OpenXR one, once Alyx runs there.

On the Mac:

```
cd ~/alyx-depot/klepton
git am <project repo>/shim/openvr/klepton/0009-*.patch
ln -s <project repo>/shim/openvr runtime/openvr
make build/m_alyx
./build/m_alyx ~/alyx-depot/linux/game ~/alyx-depot/sysroot --run -console ...   # no -novr
```

**Host mode.** With no headset frontend, the shim keeps the game on its VR
path without pretending to show anything: frames run on a timer at the
display rate, the head is fixed (`KLVR_HOST_HEAD="x,y,z,yaw_deg"`, default
`0,1.6,0,0`), both controllers are connected and held still in front of the
body (`KLVR_HOST_HANDS=0` disconnects them), and `Submit` accepts each eye
without copying it. The game's own companion window is the picture.
`KLVR_HOST=0/1` overrides the automatic choice.

Optional, for better finger curls on device: have `KleptonControllers.swift`
publish the Sense controllers' capacitive trigger and stick touches in the
`touches` word. The shim infers them from the analog values until then.

## Not done yet

- **First contact (2026-09-27, Mac, host mode):** Alyx accepts the shim as
  SteamVR ("SteamVR initialized!", Apple Vision Pro, 72 Hz, zero-copy
  multiview) and binds `bindings_touch.json` (45 actions, 6 sets). It needs
  `-vr` on the command line. The run stalled at the first level load, which
  the next run checks against these fixes:
  - `FadeGrid` / `GetCurrentGridAlpha` now fade over time. The grid alpha was
    stuck at 0, and Source 2 fades to the grid before it starts a level load.
  - `IVRMailbox_001` is served for real. Its four slots are Register,
    Unregister, Send and Read, and it posts the `{"type":"ready"}` message the
    game waits for.
  - `VRControlPanel()` is exported, with slot 15 (dashboard toggle) and slot
    26 (external web root) answered.
  - IVROverlay has a real registry. `FindOverlay` returns `UnknownOverlay`
    for keys nobody created.
  - `IXrProto_001` returns InterfaceNotFound, as public SteamVR does.
  - When the platform has published no eye geometry, the IPD falls back to
    63 mm (`KLVR_IPD_M` changes it).
  - The HMD reports `HasDriverDirectModeComponent`.
- **Chapter 1 loads in VR mode (2026-09-28, Mac).** Serving
  `IVRIPCResourceManagerClient_004` switches libvr to "zero copy
  presentation", and then no frame reaches `Submit`. It is withheld
  (`KLVR_IPC_PROBE=1` serves the probe again), so libvr logs "Using copies!"
  and submits every frame. `IVRInputInternal_002` is still a logging probe.
- **On the headset (2026-09-28):** Chapter 1 starts on Vision Pro in
  device mode. `GetProjectionRaw` follows SteamVR's convention: "top" is
  minus the *down* tangent and "bottom" the *up* one, which is what makes
  `ComposeProjection` span the real frustum (OpenComposite measured it against
  SteamVR; a 04:28 change had it the other way, mirroring each eye's frustum
  vertically, and was reverted). Also, the first display
  query waits up to 5 s for CompositorServices' real per-eye frustums
  (`kl_ovrp_eye_frustum_ready`, weak), because Alyx reads the projection once
  at VR init.
- Debugging aids: `KLVR_TRACE_CALLS=1` counts calls per interface slot and
  prints them every 5 s (Apple arm64 only). `KLVR_TRACE_MAILBOX=1` logs
  mailbox reads. `KLVR_TRACE_FRAMES=1` prints, every 5 s, where frame time goes:
  blocked in `WaitGetPoses`, game work before the first `Submit`, between the
  eyes, and after the second `Submit`. `KLVR_TRACE_POSE=1` prints, once a
  second, the platform's head, eye geometry and controller state beside the
  poses the game receives. Every change in what `Submit` is handed (size,
  format, MSAA, bounds, layer) is logged.
- Submits with a pose (`Submit_TextureWithPose`, which Alyx uses) close the
  frame with the pose the game says it rendered from (`KLVR_SUBMIT_POSE=0`
  uses the handed-out one), and a depth projection attached to the submit is
  read back as tangents and logged beside the platform's ("MISMATCH" if the
  game rendered a different field of view). The frame is then closed with the
  frustum the game rendered with, so the compositor places the picture as it
  was drawn (`KLVR_RENDERED_FOV=0` always uses the platform's).
- Mac-side stand-ins for the headset: `KLVR_TAN="L,R,U,D"` hands the game
  that left-eye frustum (the right eye mirrored) in place of the platform's,
  and `KLVR_HOST_FPS=N` paces host frames at N per second while the display
  keeps reporting its own rate.
- `KLVR_ASYNC_FRAMES=1` (off by default, not yet run on device): the second
  `Submit` returns at once and a worker publishes the frame when the shim's
  copies finish, with `KL_VK_FRAME_SYNC=0` so Klepton does not also idle the
  game's queue. Without it a frame costs CPU + GPU time back to back.
- The platform follows the frontend's display clock (logged once as
  "clock: ..."), because Darwin's CLOCK_MONOTONIC and CACurrentMediaTime part
  ways after the device first sleeps.
- `GetFrameTiming` reports how many display intervals each frame took
  (`m_nNumFramePresents`, `m_nNumDroppedFrames`), for a game that advances its
  clock by the display period.
- Overlays are tracked, not drawn. If Alyx shows its loading screen or menus
  through one, `SetOverlayTexture` is where drawing starts.
- The Mac run renders nothing to a headset (host mode). The device path,
  Klepton's `kl_app.c` installing the frame pacer, comes with the visionOS
  target.
