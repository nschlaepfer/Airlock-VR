# A real Steam session on the headset: the D2a spike plan

Written 2026-10-21 against commit `8a6fabc` (branch `airlock/build-93`). Line numbers refer to that commit. It reads
alongside `docs/ANY_GAME.md` (D2, question 3), `docs/FALLOUT4VR.md` (steps 2, 4 and 8, risk 2, section 8) and
`docs/PRIOR_ART.md` (1.2, 5.3). The options A, B and C are the ones ANY_GAME §8 question 3 defines.

Revised 2026-10-22 after a source check. The Mac bridge probe (5.2) and the option A spike (5.4) are dropped, the
`lsteamclient` chain now includes Valve's `legacycompat` files, and Steam Frame claims are marked as inference.

How this was made: Valve's Steamworks pages, Proton's source at tag `proton_11.0`, the Steam Runtime's compat-tool
documentation, Valve's public Linux ARM64 client manifest (a small text file), the Steam Subscriber Agreement, and the
READMEs of Madeira Dock, BCD, WineVision VR and OpenSteamClient, plus Airlock's own `launcher/`, `klepton/` and the
lab's `upstream.lock.json`. On this Mac, the installed Steam app's `steamclient.dylib` was inspected read-only with
`lipo` and `nm`. No Steam credential or config file was opened. Nothing was built, run, cloned or installed, and no
binary was downloaded. Code claims give a file and line; outside claims give a URL (section 8). Inferences say so.

**The rules this plan works under** (`docs/ROADMAP.md:40-42`, `docs/ANY_GAME.md:1227-1229`): games run on the
headset; real Steam sign-in only, done on the headset itself; no DRM bypass of any kind (no SteamStub unpacking, no
Steam emulators, no patched game files); no Madeira code; no driving Valve's Windows client; no tokens passed
through files; no launcher that skips Steam's launch path; the existing Alyx install keeps its bundle ID.

This page describes what SteamStub expects from a running Steam only at the level of Valve's own documentation and
Valve's own open-source compatibility code. It does not describe how the stub works inside, and it describes no way to
get past it. Where a source goes further, this page does not repeat it.

---

## 1. Verdict

- **Fallout 4 VR cannot start without a signed-in Steam client answering on the headset.** Valve's own page says the
  wrapper "verifies game ownership" and starts Steam before the game. No option that answers for Steam with Airlock's
  own code fits your rules for a SteamStub game.
- **Option C is the only one that keeps Valve's code answering and runs without JIT.** It uses Valve's Linux ARM64 client
  library, in Airlock's process, as ARM64 code that `klepton-ld` translates ahead of time. Valve very likely runs the
  same stack on Steam Frame (inference): Valve's Steam Frame page says Windows games run there via Proton and FEX,
  Proton 11 has an aarch64 path whose `lsteamclient` loads `~/.steam/sdkarm64/steamclient.so`, and Valve's CDN serves
  `linuxarm64` client packages. Valve does not say which client build Frame runs (3.2). The unknowns are whether that
  library can host a session with no Steam UI and no child processes, and whether you and Valve's terms allow it
  (section 7).
- **Option C still has to drive Valve's client through interfaces Valve has not published.** Valve's public header says
  `ConnectToGlobalUser` connects to an existing user "used by the game to coordinate with the steamUI". No public call
  creates and signs in that user. So the process that hosts the client (normally Steam's own UI) has to make internal
  calls. Madeira Dock does exactly this with the Windows client. Whether that counts as "driving Valve's client" for the
  Linux client is your call (question 2).
- **Option B is reported to work elsewhere but is banned, and on the headset it would need JIT.** Madeira Dock, BCD
  Dock and WineVision report starting Steam-DRM games this way on iPhone, iPad and Vision Pro (their READMEs; whether
  a SteamStub title was among them is not shown). The client is x86-64 code, so it runs under FEX, which on the
  headset needs the JIT helper and M4's Wine. It can only be a Mac-side reference.
- **Option A does not fit Fallout 4 VR.** A replacement `steamclient` that answers the game, even with real ownership
  data, is what a Steam emulator is. For a SteamStub game it would also have to answer the stub's own undocumented
  requests. This page agrees with `docs/FALLOUT4VR.md` step 8 on option A and recommends dropping A for SteamStub
  titles. That step's `steam_helper` bullet ("D2b does all of these in-process") needs correcting (section 6).
- **Recommendation (inference):** run the D2a spike as option C, as planned. Do weeks 1 to 3 on this Mac in Klepton's
  host mode and week 4 as a lab build on the headset, which you install. Drop the Mac bridge probe (5.2): Proton 11's
  loader cannot load the Mac client's library, the Mac has no `legacycompat` files, and the probe would start the game
  outside Steam's launch path (`ROADMAP.md:41`). Keep B as a Mac-only reference behind ruling 3. Do not plan A.

Passing D2a proves a real Valve session in Airlock's process on the headset. It does not prove that `Fallout4VR.exe`
starts. That needs D2b (section 6), which follows M4.

---

## 2. What SteamStub needs at run time (public sources only)

### 2.1 What Valve says

From [Steamworks: Steam DRM](https://partner.steamgames.com/doc/features/drm) (high confidence):
- The wrapper "verifies game ownership and ensures that Steamworks features work properly by launching Steam before
  launching the game". It protects against "extremely casual piracy (i.e. copying all game files to another computer)".
- Developers apply it on Valve's servers (`drm_wrap ... drmtoolp [flags]`). The flags are 0 for a normal wrap (most
  protection), 6 for compatibility mode (no obfuscation), 32 to skip the debugger check, and 38 for both. **So a normal
  wrap includes a debugger check.** Fallout 4 VR's flags are unknown. Reading them means decoding the stub header,
  which is ruling 7 in `docs/FALLOUT4VR.md` (default no). This is the same risk as FALLOUT4VR risk 3, the JIT helper
  being a debugger, seen from Valve's side. If the check fires on the headset, the title stops; there is no workaround.
- .NET games cannot be wrapped and use `SteamAPI_RestartAppIfNecessary` instead.

From [User Authentication and Ownership](https://partner.steamgames.com/doc/features/auth): ownership is a property of
the signed-in account's licences, checked by Steam, and session tickets "verify ownership of the current AppID".

### 2.2 What Valve's own open code shows a running client provides

Proton is how Valve runs SteamStub games on Linux, and very likely on Steam Frame (inference: Valve's Steam Frame page
says Windows games run there via Proton and FEX). Its open parts show what the game process expects to find.
Everything below was read in Proton `proton_11.0`.

1. **A running client the game can find.** Proton's `steam.exe` (`steam_helper`, `steam_helper/steam.c`, BSD-3; its
   source header calls it "a stub steam.exe implementation for use inside Proton", `:31`) writes Steam's
   `ActiveProcess` pid (`:65-70`). It creates Steam's named events and hidden Steam windows, sets `SteamPath` and
   `ValvePlatformMutex` (`:930-961`), and writes Steam's config and library files (`setup_steam_files`, `:750`). On
   Windows, Valve's own client does all of this. This page always means Proton's `steam.exe` (`steam_helper`), never
   the Windows client's `steam.exe`, which is banned.
2. **A signed-in user behind that client.** Under Proton the chain has four parts:
   - the game's `steam_api64.dll` loads `steamclient64.dll` from the prefix's Steam folder. That file is Valve's, not
     Proton's: when it builds a prefix, `proton:1114-1124` copies `steamclient.dll`, `steamclient64.dll`, `Steam.dll`,
     `GameOverlayRenderer64.dll` and `SteamService.exe` (renamed `steam.exe`) from the native Steam client's
     `legacycompat/` folder. Proton's own build makes no `steamclient64.dll` (a second copy step, `proton:1126-1132`,
     looks for one in Proton's own folder, but no build rule creates it), and `lsteamclient`'s comments call that
     file the "native Windows steamclient.dll" (`lsteamclient/steamclient_main.c:218-219`). (A DLL override,
     `proton:1515`, makes Wine run Proton's built-in `steam.exe` instead of the copied file.)
   - Valve's `steamclient64.dll` hands off to Proton's `lsteamclient.dll` (`lsteamclient/Makefile.in:1`,
     `MODULE = lsteamclient.dll`). How it does so is inside Valve's file; Proton's source shows only `lsteamclient`'s
     side.
   - `lsteamclient` translates calls to the native library: its Unix side `dlopen`s Valve's native client library,
     and it carries hand-written code (`steam_networking_manual.c`, `steam_input_manual.c`) and converts callbacks and
     structs. Its loader, `steamclient_init` (`lsteamclient/unixlib.cpp:738-802`), looks on ARM64 Linux for
     `~/.steam/sdkarm64/steamclient.so` (`:764-770`); an `__APPLE__` branch looks for `steamclient.dylib` from
     `STEAM_COMPAT_CLIENT_INSTALL_PATH` (`:750-758`), but Proton's `Makefile.in` has no Darwin or Apple target, so no
     shipping build uses it. The loader needs seven functions from the native library and gives up at the first one
     missing (`:786-799`).
   - The native client holds the signed-in user. Separately, Proton's `steam.exe` calls `lsteamclient`'s
     `steamclient_init_registry` (`steam.c:206-221`), which connects to the global user to fill in Steam's registry
     keys (`unixlib.cpp:706-727`). If no global user exists it logs "Failed to connect to Steam" and skips that step
     (`:711-716`).
3. **A launch that came from Steam.** Steam starts a Proton game through `reaper`, `steam-launch-wrapper` and the compat
   tool's `waitforexitandrun` verb ([compat tool interface](https://gitlab.steamos.cloud/steamrt/steam-runtime-tools/-/raw/main/docs/steam-compat-tool-interface.md)).
   It passes `SteamAppId`, `SteamGameId` and `STEAM_COMPAT_CLIENT_INSTALL_PATH` (Proton `proton:325-328, 944, 1290`).
   `steam_helper` sets up the game process only when `SteamGameId` is set (`steam.c:931`). It also runs a small
   start-up handshake on behalf of the client (`steam_drm_thread`, `steam.c:863-900`). This page does not describe
   that handshake. Only Proton's unmodified `steam.exe` (`steam_helper`) may do these duties. No Airlock version of
   them may exist, because one would be Airlock code answering the stub's handshake, which 2.3 forbids (section 6).
4. **Ownership.** The client decides from the account's licences, against Valve's servers.

Madeira Dock's README says the same from the other side. It hosts Valve's client library, which "handles the DRM
wrapper", and the game's DRM runs "against the running client" while the host answers nothing itself.

### 2.3 What this means for Airlock

On the headset, for `Fallout4VR.exe` to start, Valve's code must provide items 1 to 4. Airlock's code may only
**start** Valve's client and Proton's unmodified `steam.exe` (which announces the client, item 1) and **sign** the
client **in** with the user's own sign-in. It may never **answer** an ownership or launch question itself. If an
option needs Airlock code to answer the stub, it breaks the rules, whatever data it uses.

### 2.4 What stays unknown, and how to learn it without decoding anything

- Whether the stub insists on a relaunch through Steam when started directly. `docs/FALLOUT4VR.md` step 2 records it on
  the Mac with Valve's Windows client, which needs ruling 3; otherwise D2b records it. (The dropped probe 5.2 would
  have learned it only by starting the game outside Steam's launch path.)
- Whether the stub needs the client's launch record (the app "running" in the client) or only a signed-in client with
  the licence. This decides how much of the client's launch path D2b must use (section 6). Learn it from the Mac
  triage (`FALLOUT4VR.md` step 2, ruling 3) or from D2b. Never learn it by reading the stub.
- The debugger-check flag (2.1). Learn it on the headset in M4 or D2b with the JIT helper attached, where the stub
  either runs or exits.

---

## 3. What Airlock and its peers already have

### 3.1 SteamLauncherKit (`launcher/Sources/SteamLauncherKit`, about 4,000 lines of Swift)

| Area | What it does | Where |
|---|---|---|
| Sign-in | QR, or password with Steam Guard, through Steam's Authentication service; never stores the password | `Auth/SteamAuth.swift:75-157` |
| Session | CM logon with a refresh token, machine ID, heartbeat; anonymous logon for tests | `CM/CMClient.swift:299-345` |
| Licences | Reads the licence list Steam sends after logon | `CM/CMClient.swift:351-357` |
| Ownership | Matches licences to packages that grant the app (PICS), the way Steam does | `Apps/SteamApps.swift:85-110`, `Game/SteamLauncher.swift:97-100` |
| Depots | Depot keys, manifest request codes, content servers, chunk download and decode | `Apps/SteamApps.swift:111-131`, `Content/` |
| Cloud | Steam Cloud save sync | `Cloud/SteamCloud.swift` |

**What it lacks for a game session:** the message list (`Proto/Messages.swift:8-24`) has no game-playing notice, no app
ownership or encrypted app tickets, no auth-session tickets, no stats or achievements. It has no `steamclient`
interface at all, so a game cannot talk to it. That is by design: it is a launcher and downloader, not a client. It
proves that Airlock can sign in on the headset and check ownership. It cannot answer a game.

### 3.2 Klepton and the lab

- Alyx today runs with Steam closed. Valve's `libsteam_api` reports "did not locate a running instance of Steam". It
  tries `~/.steam/sdkarm64/steamclient.so`, which fails because no translated library exists (`KL_DYLIB_ONLY`;
  `sessions/20261021-1849/klepton-boot.log:304-307`; `klepton/runtime/kl_image.c:902-908`).
- Klepton serves Steam networking loopback in-process (`klepton/runtime/linux/kl_steamnet.cpp:1-16`) and inert
  placeholders for `SteamClient0*`, `SteamUser0*` and `SteamUtils0*` only (`kl_steamnet.cpp:380-419`). Every other
  interface request goes to Valve's `libsteam_api` (`klepton/runtime/linux/kl_glibc.c:889-913`). Nothing concerns
  ownership. Four overrides do this: `SteamInternal_FindOrCreateUserInterface`, `SteamInternal_ContextInit`,
  `SteamInternal_CreateInterface` and `SteamInternal_FindOrCreateGameServerInterface` (`kl_glibc.c:984-987`).
  `KL_NO_STEAMNET` drops only the two `FindOrCreate` ones (`kl_glibc.c:1330`): `ContextInit` still runs `fill` before
  `SteamAPI_Init`, and `CreateInterface` still returns placeholders (`kl_glibc.c:957-972`).
- Klepton's glibc layer refuses `execlp`, `execvp` and `execvpe`, and `posix_spawn` and `posix_spawnp`, with ENOSYS
  (`kl_glibc.c:1049, 1110`). `execl` and `execv` also return ENOSYS and `system` returns 127
  (`klepton/runtime/libc/kl_libc.c:2320-2328`, `klepton/runtime/libc/kl_shim.c:1851-1857`). `fork`, `vfork`, `execve`
  and `popen` have no handler, so they show up as unresolved imports, not as ENOSYS. SysV `shmget` and `shmat` return
  ENOSYS (`kl_glibc.c:1050`). Klepton emulates `futex` in-process with a table keyed by address
  (`kl_libc.c:2335-2380`). `build_run_host.sh --gap` maps and relocates a guest on the Mac and lists every unresolved
  import by name (`klepton/build_run_host.sh:1-20`).
- The lab pins Valve's Linux ARM64 SDK client (`alyx-vision-pro-lab/upstream.lock.json:330-370`):
  - package `bins_sdk_linuxarm64_linuxarm64`, 15.8 MB, from manifest version 1788652215 (2026-09-05);
  - `linuxarm64/steamclient.so`, 45,949,840 bytes, AArch64;
  - it needs only `libc`, `libdl`, `librt`, `libm`, `libpthread` and `ld-linux-aarch64`, so its crypto and TLS are built
    in (inference);
  - 161,518 relative relocations, 9 TLSDESC, and an INIT_ARRAY of 780 initialisers.
- The live manifest read on 2026-10-21 is version 1792618285 (2026-10-21 21:31 UTC). **The pins are already six weeks
  old**, which shows how often a translated client would need refreshing.
- The live manifest also lists the **full** ARM64 client, in two parallel sets of packages. It does not say which set
  an installed client uses; both carry the same fields (week 0 finds out, 5.1):
  - `bins_sdk_linuxarm64` (35,626,968 bytes) beside `bins_sdk_linuxarm64_linuxarm64` (15,911,385 bytes; the lab pins
    this one);
  - `bins_linuxarm64` (76 MB) beside `bins_linuxarm64_linuxarm64` (110,383,070 bytes);
  - the CEF web helper `webkit_linuxarm64` (125 MB) beside `webkit_linuxarm64_linuxarm64` (111,396,433 bytes);
  - Steam Runtime packages, among them `bins_steamrt_linuxarm64` (110 MB);
  - `bins_androidarm64_linuxarm64` (18 MB), likely Lepton-related (inference).

  So Valve ships a whole desktop-class ARM64 client, not only the SDK library. Which client build Steam Frame runs is
  not published: Valve's [Steam Frame page](https://partner.steamgames.com/doc/steamframe/compatibility) says only that
  Windows games run via Proton and FEX, Android games via Lepton, and x86 code via FEX. That Frame runs this client is
  inference. The client has also shipped on ARM Linux beyond Frame:
  [itsfoss](https://itsfoss.com/news/arm64-steam-snap-goes-stable.md) (2026-06-04) calls the native ARM64 client
  "already out there, but quietly" and reports that ROCKNIX, a general ARM Linux distribution, ships it. Ubuntu's
  arm64 snap still runs the x86 client under FEX and plans to move to the native one (same article).

### 3.3 How others start Steam-DRM games on Apple devices

| Project | How | Fits your rules? |
|---|---|---|
| [Madeira Dock](https://github.com/125hz/madeira-dock) (GPL-3.0+ with exception) | A headless Windows host, about 2,000 lines of C. It loads Valve's unmodified `steamclient64.dll` under Wine and calls `Steam_CreateGlobalUser`. Through the client's **internal** `IClientEngine`, `IClientUser` and `IClientAppManager` (method-table slots, checked per client build by SHA-256; two builds supported) it hands over the user's token (`SetLoginToken`, `LogOn`), reads `GetSubscribedApps`, writes `ActiveProcess`, and starts the game with `LaunchApp`. It pumps callbacks while the game runs. The token reaches it through a one-use file | No: it is Valve's Windows client (`ROADMAP.md:40`), the token goes through a file, and the code is GPL. The design is the closest model for option C's host role, so read it for ideas only |
| [BCD](https://github.com/thebcd69/bcd-games) Dock | Madeira Dock, renamed, in a Madeira fork | Same as Madeira Dock |
| [WineVision VR](https://github.com/HudsonMCox/WineVisionVR) | "Prepare Valve client" plus Madeira Dock; Wine starts the Steam helper, which starts Steam, which starts the game | Same; its Steam part is GPL (`PRIOR_ART.md` 2.2) |
| Playport | A Steam emulator with SteamStub stripped | No, banned outright |
| [OpenSteamClient](https://github.com/OpenSteamClient/OpenSteamClient) (MIT; dormant since May 2025) | A Linux and Windows front end that loads Valve's own `steamclient` and replaces Steam's UI, through internal interfaces ([OpenSteamworks](https://github.com/OpenSteamClient/OpenSteamworks), no licence file, so read only). The master README says "Deprecated and unsupported"; the `c#-remake` README says "still in heavy development". Last commits: `c#-remake` 2025-05-01, master 2024-05-20 | It shows nothing yet: its README lists "No web technology" and "Most games should work" as criteria for a full release, most of them not done. It marks `steamwebhelper` support as done, for store pages. Headless play is a goal there, not a demonstrated result |
| Valve's `steamcmd` | Valve's own command-line client signs in and downloads with no Steam UI | A possible precedent for Valve's client library signing in with no UI (x86 only, no game launch; inference, verify) |

The pattern in Madeira Dock and the projects built on it is the same: Valve's client library makes every decision, and
a small host signs it in and asks it to launch, through interfaces Valve has not published. They report starting
Steam-DRM games this way (their READMEs; whether a SteamStub title was among them is not shown). Nobody has done it
with the Linux ARM64 library, and nobody has done it in one process together with the game.

---

## 4. The options

### 4.1 Option A: Airlock's own in-process client, built on SteamLauncherKit

- **What it is:** a `steamclient` written by Airlock, serving the Steamworks interfaces from SteamLauncherKit's real
  session: real licences, and real tickets from Valve's servers once added.
- **Fit with the rules:** a library that replaces `steamclient` and answers the game is what a Steam emulator is, even
  when every answer comes from Valve's servers. `ANY_GAME.md:1489` calls A "fully within current rules", and
  `FALLOUT4VR.md` step 8 reads it as an emulator for SteamStub games. This page goes further (inference): **the
  "no Steam emulators" rule probably covers A for every game, not only SteamStub ones.** For a SteamStub game, Airlock
  would also have to learn and answer the stub's own undocumented requests, which comes close to bypass work and is
  out under any reading.
- **Effort:** a narrow Steamworks subset for Linux ARM64 games is about 6–10 weeks (inference). Broad coverage, meaning
  dozens of interface versions, callbacks, stats, networking and UGC, is XL and never finished.
- **Risks:** every new interface version is Airlock's to write; a ban risk for the account if Valve sees it as a
  client impersonation (inference); it never helps Fallout 4 VR.
- **What it would prove:** only that Airlock can fetch Valve-signed tickets and serve Steamworks to a non-DRM Linux
  ARM64 game. Nothing about SteamStub.

### 4.2 Option B: Valve's Windows client under Wine

- **What it is:** Valve's `steamclient64.dll` (x86-64) under Wine and FEX, hosted headless, Madeira Dock-style. The
  Windows client's full `steam.exe` with `steamwebhelper` (CEF, many processes, about 2 GB idle per
  [borncity](https://borncity.com/news/madeira-fuer-iphone-windows-spiele-laufen-ohne-jailbreak-auf-ios/)) cannot run on
  visionOS, which allows no child processes.
- **Fit with the rules:** banned by `ROADMAP.md:40` ("driving Valve's Windows client"). A host needs the same
  unpublished interfaces as C, and Madeira Dock's code is GPL, so Airlock would write its own.
- **What it would take:**
  - your ruling to lift the ban;
  - M1 (JIT) and M4 (Wine and FEX in one process) before anything runs on the headset;
  - an Airlock-written host, signing in from memory and never from a file;
  - Wine's service manager for Valve's `SteamService.exe` if a title needs it (Madeira Dock's `src/scm.c` notes; not
    expected for Fallout 4 VR, which uses SteamStub, not CEG, per its census row);
  - FEX running all of the client's x86 code under JIT, next to the game's.
- **Effort (inference):** 8–14 weeks after M4 for a host, plus a memory pass. It cannot finish before M4.
- **Risks:** JIT and exception load from a second large x86 image; memory (FEX code cache plus the client); the
  stub's debugger check; Valve client updates breaking the host's method table (Madeira Dock supports two builds and
  refuses others); and the ban itself.
- **What it would prove:** the stub accepts a Valve client running under Wine and FEX. That is the most "native"
  outcome, at the highest runtime cost.

### 4.3 Option C: Valve's Linux ARM64 client, through Klepton and Proton's `lsteamclient`

**What it is:** Valve's `steamclient.so` for `linuxarm64`, translated on your Mac by `klepton-ld` into a signed
framework and run in Airlock's process. A small Airlock host signs it in and keeps it running. For Windows games in
D2b, the chain is the one Proton runs on Linux (and, by inference, on Steam Frame): the game's `steam_api64.dll` loads
Valve's `legacycompat` `steamclient64.dll`, which hands off to Proton's `lsteamclient.dll`, which loads the native
client; Proton's `steam.exe` (`steam_helper`) does the client's start-up duties (2.2). So D2b also depends on
Valve-supplied Windows PE files that ship with the native client, not only on Proton.

**What it needs on a single-process visionOS app** (inference throughout, except where a source is given):

| Normally a separate process on Linux | In Airlock |
|---|---|
| `steam` bootstrapper and self-updater | None. The client build is pinned and signed into the app; a new Valve build means re-translating and re-signing on the Mac (as Madeira Dock re-verifies per build) |
| The Steam client process: `steamclient.so` plus `steamui.so` | `steamclient.so` as threads in Airlock. Airlock's SwiftUI replaces `steamui.so`, and the host calls the client's sign-in and launch functions |
| `steamwebhelper` (CEF, many processes) | None. The spike checks that sign-in, licences and launch do not need it. No one has shown this yet: OpenSteamClient lists it only as a goal, and `steamcmd` suggests sign-in alone does not need it (inference, 3.3) |
| `reaper`, `steam-launch-wrapper`, pressure-vessel, Proton (for each game) | D2b turns the client's spawn of the compat tool into an in-process start of the Windows runtime |
| `steamerrorreporter`, driver-query helpers | Refused; must fail cleanly. `execlp`/`execvp`/`execvpe` and `posix_spawn` return ENOSYS (`kl_glibc.c:1049, 1110`), `execl`/`execv` ENOSYS and `system` 127 (`kl_libc.c:2320-2328`, `kl_shim.c:1851-1857`). `fork`, `vfork`, `execve` and `popen` have no handler and appear in the `--gap` list as unresolved imports |

**IPC.** A game talks to Steam over a "Steam pipe". Across processes on Linux this appears to use POSIX shared memory
and named sync objects (inference; pressure-vessel's own set-up binds the host's whole `/dev`, `/dev/shm` included,
into the container with `--dev-bind /dev /dev` in `pv_bwrap_add_api_filesystems`, `pressure-vessel/bwrap.c:397-400`).
In one process there are two outcomes:
- the library serves the pipe in-process, as it does for its own host (Madeira Dock creates a pipe in the host and calls
  through it); or
- it maps the same shared-memory object twice. Then Klepton's futex table, keyed by address, would miss wake-ups
  between the two mappings (`kl_libc.c:2340-2380`).

On visionOS, `shm_open` names may be limited by the sandbox (inference; Klepton already uses `shm_open` for anonymous
files, `kl_libc_slink.c:1267-1276`). SysV shared memory is not available at all: `shmget` and `shmat` return ENOSYS
(`kl_glibc.c:1050`). Week 1 logs any use of either; week 3 measures both outcomes.

**Signing in.** No public call creates or signs in the global user (the `ISteamClient` header shipped in
`lsteamclient/steamworks_sdk_165`). The library exports flat functions such as `Steam_CreateGlobalUser`,
`Steam_LogOn` and `Steam_BLoggedOn`; the Mac client's `steamclient.dylib` exports these three, checked with `nm` on
both slices (the ARM64 Linux library is still to be checked). The Mac library does not export
`Steam_IsKnownInterface` or `Steam_NotifyMissingInterface`, two of the seven `lsteamclient`'s loader requires (5.2).
Signing in also needs the internal user interface. There are two ways,
both within "each device signs in itself":
- **(a) Valve's client signs in by itself:** its own QR or password flow, shown in Airlock's UI from the client's
  callbacks;
- **(b) SteamLauncherKit's refresh token is handed over in memory**, never through a file.

(a) keeps Airlock out of the client's credentials; (b) avoids a second sign-in. You choose (question 3).

**Session conflicts.** SteamLauncherKit's own CM session and Valve's client would be two logons of the same account
from one device. Madeira closes its own connection before Dock signs in. The spike measures whether both can stay
online (downloads and cloud versus play).

**`lsteamclient` on visionOS.** `lsteamclient`'s `unixlib.cpp` has an `__APPLE__` branch that looks for
`steamclient.dylib` (`:750-758`), but Proton's `Makefile.in` has no Darwin or Apple target, so it is leftover code that
no shipping build uses. Airlock needs the ARM64 Linux branch's behaviour (`:764-770`), but loading the
Klepton-translated framework through Klepton's ELF loader. That is a loader change in Proton's file
(`ANY_GAME.md:1494-1500`), which needs your yes (question 4). NotProton's GPL Darwin port shows the shape (read only).
The bridge also needs Valve's `legacycompat` Windows files (`steamclient.dll`, `steamclient64.dll`, `Steam.dll`,
`GameOverlayRenderer64.dll`, `SteamService.exe`; `proton:1114-1124`) as a D2b input. Whether any `linuxarm64`
package carries `legacycompat/` is unchecked; week 0 finds out (5.1).

**Licences and terms** (a reading, not legal advice):
- The Steam Subscriber Agreement (revised 2026-09-10) has three clauses that matter here. Read them in full at the
  [agreement](https://store.steampowered.com/subscriber_agreement/english/); the wording below is quoted only in short
  parts.
  - The use restriction opens with a carve-out: "Except as otherwise permitted under this Agreement" (including any
    Subscription Terms or Rules of Use), "or under applicable law notwithstanding these restrictions". It then bars
    copying, reproducing, publishing, distributing, translating, reverse engineering, deriving source code from,
    modifying, disassembling, decompiling or creating derivative works of the Content and Services or "any software
    accessed via Steam without the prior consent, in writing, of Valve".
  - Under "Cheating", unauthorized third-party software may not be used "in interacting with or controlling the
    processes or user interface of Steam Content and Services", except to the degree expressly permitted.
  - The same part says you will not "tamper with the execution of Steam" unless Valve authorizes it.
- `klepton-ld` rewrites the client binary: it patches every use of x18 and rebinds imports (`klepton/README.md:31`,
  `klepton/tools/klepton_ld.c`). So option C runs a modified Valve binary. The host also calls interfaces learned from
  someone's inspection of the client. A plain reading puts both inside those clauses unless Valve consents or the
  applicable-law carve-out applies, which is a legal question this page cannot settle. The same clauses already touch
  SteamLauncherKit as a third-party client, and Madeira Dock and OpenSteamClient operate in the open under them. Your
  own rule "no patched game files" may also reach a patched Valve client; that is a separate ruling (question 4).
- `lsteamclient` is under the Steamworks SDK licence, whose stated purpose is developing "a game or application
  software designed to take advantage of the Steamworks Services". Whether Airlock is that is unclear.
- `steam_helper` is BSD-3 under `LICENSE.proton`.
- Nothing of Valve's would be in Airlock's repository or kit. Your Mac downloads the client from Valve's public CDN,
  checks pinned hashes, translates it and signs it into your own app build, as with game files.

**Effort (inference):** D2a 3–4 weeks (section 5.1); D2b 12–26 weeks after it (`FALLOUT4VR.md` step 8).

**Risks:**
- unpublished interfaces that change with every client build;
- Valve's servers rejecting an old client build (inference), which forces a re-translate cadence; the lab pin is
  already six weeks behind;
- the library needing a child process or cross-process behaviour for core sign-in;
- the same-process IPC (above);
- memory (0.2 / 0.4 / 1.0+ GB in `FALLOUT4VR.md` section 5.1);
- cross-thread signals, which Klepton's Linux layer does not deliver (myMartek's `kl_lx` has the same limit,
  `PRIOR_ART.md` 5.3);
- the terms above.

**What it proves:** D2a proves a real, signed-in Valve session in Airlock's process on the headset, without JIT, and
real Steamworks for Linux ARM64 games such as Alyx (inference: achievements and cloud could then work in Alyx). D2b
then proves the stub.

### 4.4 Side by side

| | A: own client | B: Windows client | C: Linux ARM64 client |
|---|---|---|---|
| Who answers the game and the stub | Airlock | Valve | Valve |
| Within your rules today | Probably not (emulator); not for SteamStub | No (`ROADMAP.md:40`) | Needs your rulings on driving the client, on running a patched Valve client, on `lsteamclient` and its loader change, and on the terms |
| Unpublished Valve interfaces | Must re-create them (the stub's too) | Calls them (host) | Calls them (host) |
| Needs JIT on the headset | No | Yes (FEX) | No for the client; yes for the Windows game anyway |
| Needs M4 first | No (but useless for Fallout 4 VR) | Yes | D2a no; D2b yes |
| Shown elsewhere | No | Reported by peer READMEs on iPhone, iPad and Vision Pro (Madeira Dock, WineVision); a SteamStub title is not shown | Inferred on Steam Frame (multi-process; inference, 3.2); never shown in one process |
| Effort | 6–10 wk subset, XL full | 8–14 wk after M4 | 3–4 wk D2a + 12–26 wk D2b |
| Can start Fallout 4 VR | No | Yes, if allowed | Yes, if D2a and D2b pass |

---

## 5. The spikes

Each spike lasts 3–4 weeks, starts on this Mac, and ships nothing. All of them need the rulings in section 7 first,
and free disk. The Mac had well under 1 GB free on 2026-10-21; C needs about 300 MB of working space, B about 30 GB.
Every spike deletes its own downloads and build output at the end. No headset step is run by an agent: you install the
lab build and run it.

### 5.1 D2a as option C (recommended): Valve's ARM64 client in Airlock's process

**Week 0 (2 days): rulings and inputs.**
- Get your yes on questions 1–5 (section 7).
- Find out which package set an installed `linuxarm64` client actually uses, `bins_sdk_linuxarm64` or
  `bins_sdk_linuxarm64_linuxarm64` and their siblings (3.2), before choosing what to download. The manifest does not
  say, so read it from the bootstrapper package (`steam_linuxarm64`, marked `IsBootstrapperPackage`) or from a
  published listing of an installed client, by file names only, without unpacking or running anything.
- Find out which `linuxarm64` package, if any, contains `legacycompat/` (the Windows files D2b needs, 4.3). Nobody has
  checked whether the 16 MB SDK zip's 6 entries include it. Read archive listings only.
- Refresh the lab pin from the live manifest. Download only the SDK package of the set the client uses (about 16 MB
  for `bins_sdk_linuxarm64_linuxarm64`, 36 MB for `bins_sdk_linuxarm64`) from Valve's CDN and check it against the new
  hash. Fetch the full client package of that set (76 or 110 MB) only if week 1 shows the SDK library lacks the host
  role.
- Record the library's exported symbols and compare them with the Mac client's flat exports (section 4.3). Check that
  all seven functions `lsteamclient`'s loader requires are present (`unixlib.cpp:793-799`); the Mac library lacks two.

**Week 1 (Mac, Klepton host mode): load it.**
- Translate `steamclient.so` with `klepton-ld` and run the probe harness under `KL_DYLIB_ONLY=1`. The harness is a
  small new program in a lab worktree that loads the library through Klepton's loader and calls its exports by name,
  the way `kl_glibc.c:896-899` reaches `libsteam_api`.
- Run `build_run_host.sh --gap` first and turn the unresolved imports into a shim list.
- Log every file the library opens (`~/.steam/...`, `/proc/...`, machine ID), every `exec` or `posix_spawn` it tries,
  every `shm_open` name, every SysV `shmget` or `shmat` (ENOSYS today), and every signal it installs or sends to
  another thread. Expect `fork` and `execve` in the `--gap` list as unresolved imports, since Klepton has no handler
  for them (3.2).
- **Gate G1:** INIT_ARRAY completes; `CreateInterface` returns a `SteamClient0NN` interface; a pipe and a global user
  can be created and released. **Fail** if initialisation needs a child process or another process, or an import
  cannot be provided without changing Valve's code.

**Week 2 (Mac): sign in and check ownership.**
- The host signs the client in with your account, by (a) or (b) per question 3. Nothing is written to a file, and
  the client's own session cache stays inside the probe's private home folder.
- Through the public `ISteamClient`, `CreateSteamPipe` plus `ConnectToGlobalUser`, then `ISteamUser` and `ISteamApps`.
- **Gate G2:** the client reports logged on and connected; `ISteamUser::GetSteamID` is your account;
  `BIsSubscribedApp(611660)` and `BIsSubscribedApp(546560)` are true; a paid app you do not own is false (negative
  control). Record time to signed-in, peak memory and threads. **Fail** if sign-in needs the CEF web helper, or a
  second process, or if no path works within your ruling on question 3.

**Week 3 (Mac): the game side in the same process.**
- Run Alyx in Klepton host mode with `~/.steam/sdkarm64/steamclient.so` pointing at the translated client. For this
  run only, turn off all four `SteamInternal_*` overrides (`kl_glibc.c:984-987`), so Valve's `libsteam_api` reaches
  the real client. No such switch exists today: `KL_NO_STEAMNET` drops only the two `FindOrCreate` overrides, while
  `ContextInit` and `CreateInterface` keep answering (3.2). Add a new switch in the lab worktree. Unless all four are
  off, G3 tests Klepton's shims, not Valve's client.
- Check that Alyx's own `SteamAPI_Init` succeeds and that `SteamUser()->GetSteamID()` matches.
- Pump callbacks for 30 minutes of play: no stalls, and no missed futex wake-ups (Klepton's futex counters,
  `kl_libc.c:2477`).
- Drop and restore the network, and record that the client reconnects.
- Keep SteamLauncherKit's session online at the same time, and record any "logged in elsewhere" result.
- Log whether the pipe is served in-process or through shared memory.
- **Gate G3:** all of the above. **Fail** if the same-process pipe cannot work without changing Valve's code, or if
  the game side needs a second process.

**Week 4 (headset lab build, installed and run by you).**
- The same as G2 and G3 on device: threads only, no JIT helper, Wi-Fi only, bundle ID unchanged, lab build not
  shipped.
- **Gate G4:** signed in on the headset itself; ownership true for 611660; Alyx's `SteamAPI_Init` true; peak extra
  memory **≤ 400 MB** (inference, from FALLOUT4VR 5.1's middle case); no jetsam in 30 minutes; any `shm_open` and
  signal behaviour that differs from the Mac is recorded.

**Pass:** G1–G4 hold and your rulings stay yes. **No-go** (Fallout 4 VR then stops before any M4 spend on it,
`FALLOUT4VR.md` risk 2): any gate fails as described; memory goes over 1 GB; or a ruling or a reply from Valve says no.

**Outputs:**
- a one-page result with numbers and the gap list;
- the shim changes, kept in the lab worktree;
- an updated pin.

Nothing of Valve's is committed.

### 5.2 Mac bridge probe: dropped

An earlier draft planned a probe of D2b's central assumption on this Mac: the real Mac Steam app, signed in by you,
answering `Fallout4VR.exe` through Proton's `lsteamclient` and Proton's `steam.exe` (`steam_helper`) under a Mac Wine.
It cannot run as planned, and part of it breaks a rule:
- **The loader fails before the probe starts.** Proton 11's `steamclient_init` loads seven functions from the native
  library and gives up at the first one missing; it logs "unable to load Steam_IsKnownInterface" and returns -1
  (`unixlib.cpp:786-799`). The installed Mac client's `steamclient.dylib` (52,628,544 bytes, universal x86_64 and
  arm64, dated 2026-10-21 16:15) has 38 exports in each slice. It exports five of the seven (`CreateInterface`,
  `Steam_BGetCallback`, `Steam_GetAPICallResult`, `Steam_FreeLastCallback`, `Steam_ReleaseThreadLocalMemory`) and
  lacks `Steam_IsKnownInterface` and `Steam_NotifyMissingInterface` (`nm -gU`, both slices, read-only). So the probe
  cannot run with Proton 11's `lsteamclient` unchanged; it would need a change to the loader, which only you can
  allow (question 8).
- **No supported Apple path.** The `__APPLE__` branch (`unixlib.cpp:750-758`) is leftover code: Proton's
  `Makefile.in` has no Darwin or Apple target.
- **No Windows-side files.** The game reaches `lsteamclient` through Valve's `legacycompat` `steamclient64.dll`
  (2.2), which ships with the native Linux client. The Mac Steam app has no `legacycompat` folder, so the probe has no
  source for these files on the Mac.
- **It would start the game outside Steam's launch path.** The Mac client cannot start a Windows-only app (611660)
  through a compat tool, so Steam would not start `Fallout4VR.exe`. The tester would start Proton's `steam.exe` and the
  game under Wine by hand, setting `SteamGameId` and `SteamAppId` themselves. `steam_helper` sets up the game process
  only when `SteamGameId` is set (`steam.c:931`), so that hand-set variable is what would make the probe work. That is
  a start that skips Steam's launch path, which `ROADMAP.md:41` bans. Recording "whether a direct start relaunches
  through Steam" is the same kind of start.

What it was meant to learn comes from elsewhere: the relaunch behaviour from `FALLOUT4VR.md` step 2 (ruling 3) or
from D2b. Question 8 lists what reviving it would take.

### 5.3 Option B on the Mac (only if you lift `ROADMAP.md:40` for the spike; 3 weeks)

- **Week 1:** a CrossOver bottle, Valve's Windows Steam, and you sign in. Start `Fallout4VR.exe` from Steam. This is
  `FALLOUT4VR.md` step 2's baseline. Record the processes, peak memory and loaded DLLs, and whether the stub passes.
- **Week 2:** the least client that still works. With the Windows client's `steam.exe` running, record whether the game
  still starts when `steamwebhelper` is not running. Record what `SteamService.exe` does for this title.
- **Week 3:** an Airlock-written headless host in the bottle (Madeira Dock's design read for ideas, none of its code).
  It signs in from memory, checks ownership with the client, writes `ActiveProcess` and calls the client's launch.
- **Pass:** the stub passes with only Valve's client library and the host, at **≤ 1 GB** extra on the Mac
  (inference). **Fail:** it needs CEF, the Windows client's `steam.exe` itself, or more than one extra process.
- **What it cannot prove:** anything on the headset. That waits for M1 and M4, with FEX running the client's x86 code.

### 5.4 Option A: not planned

Not planned: it would be a Steam emulator under your rules (4.1). A stays in this page only as the reason it was
rejected.

---

## 6. What D2a leaves for D2b (option C, after M4)

- Valve's `legacycompat` files in the prefix (`steamclient.dll`, `steamclient64.dll`, `Steam.dll`,
  `GameOverlayRenderer64.dll`, `SteamService.exe`), from whichever `linuxarm64` package carries them (D2a week 0). The
  game's `steamclient64.dll` is Valve's file; it hands off to Proton's `lsteamclient.dll` (2.2, item 2).
- Proton's `lsteamclient.dll`, its loader pointed at the translated framework. That is a change to Proton's loader and
  needs your ruling (question 4).
- Proton's `steam.exe` (`steam_helper`), unmodified, doing its duties inside M4's one-process Wine (2.2, items 1 and
  3). `ActiveProcess` holds whatever pid Wine assigns to `steam.exe` (`GetCurrentProcessId()`, `steam.c:65-70`); it
  equals Airlock's pid only if M4's Wine reports the host pid, which is unverified. Only Proton's unmodified
  `steam_helper` may run. No Airlock version of its duties may exist: a rewrite would have to include
  `steam_drm_thread` (`steam.c:863-900`), which acknowledges the stub's start-up handshake, and that would be Airlock
  code answering the stub (2.3).
- **`docs/FALLOUT4VR.md` step 8 needs correcting.** Its `steam_helper` bullet says "D2b does all of these in-process,
  with `ActiveProcess` set to the app's own pid". That reads as an Airlock rewrite of `steam_helper`, which this page
  rules out, and assumes a pid match that depends on M4. It should say that Proton's unmodified `steam.exe` does them.
- **The launch path.** Valve's client starts a Proton game by spawning the compat tool. Klepton has to turn that spawn
  into an in-process start of the Windows runtime with the same arguments and environment. The game must still be
  started by Valve's client and never by Airlock directly, to honour "no launcher that skips Steam's launch path"
  (`ROADMAP.md:41`).
- The debugger-check outcome with the JIT helper attached (2.1).
- **Effort:** 12–26 weeks (inference), unbounded until D2a passes.

---

## 7. Questions only you can answer

1. **Option A.** Is an Airlock-written `steamclient`, answering from your real account, a "Steam emulator" under your
   rules? This page reads yes for SteamStub games and probably for all games (4.1). If yes, A leaves the plan, and
   `ANY_GAME.md:1489` changes.
2. **Driving the client.** `ROADMAP.md:40` bans driving Valve's **Windows** client. Does an in-process host that signs
   Valve's **Linux ARM64** client in and asks it to launch, through interfaces Valve has not published, count as
   driving it? D2a cannot start without a yes for the spike at least.
3. **Who signs the client in:** (a) Valve's client does its own QR or password flow on the headset, or (b) Airlock
   hands SteamLauncherKit's refresh token to it in memory? Either keeps "each device signs in itself" and "no tokens
   through files".
4. **Licences, terms and patched files.**
   - Does your rule "no patched game files" also cover a `klepton-ld` translation of Valve's client? Option C runs a
     modified Valve binary: `klepton-ld` patches every use of x18 and rebinds imports (`klepton/README.md:31`). If the
     rule covers it, option C leaves the plan.
   - Do you accept the plain-reading risk under the Subscriber Agreement (4.3, including its applicable-law
     carve-out)? `klepton-ld` translates and patches Valve's client binary, and the host relies on interfaces learned
     by inspecting the client.
   - Do you accept using `lsteamclient` under the Steamworks SDK licence, and changing its loader so it loads the
     Klepton-translated framework (4.3, section 6)? Only you rule on modifying `lsteamclient`.
   - Do you want to ask Valve for written consent first? The agreement names written consent as the way to do this,
     and the Steamworks partner channel is the obvious route. Only you can decide whether to contact Valve, and as
     whom.
5. **Valve's files on your Mac.** May your Mac download Valve's public Linux ARM64 client packages from Valve's CDN,
   check them against pinned hashes, translate them and sign them into your own app build? Nothing would be
   redistributed. If yes, do you accept that each Valve client update needs a re-translate on the Mac, and that
   Airlock refuses unknown builds until then?
6. **One account, two logons.** If the spike shows SteamLauncherKit's session and Valve's client cannot both stay
   online, which wins while a game runs? Another of your devices playing at the same time may also block a launch;
   that is Valve's rule, and Airlock would only report it.
7. **Option B for the Mac only** (same as `FALLOUT4VR.md` ruling 3): may Valve's Windows client run in CrossOver for
   triage, and may the spike in 5.3 write a headless host there? Nothing from it ships.
8. **The Mac bridge probe (5.2) is dropped.** Reviving it would take more than time and disk: two rulings from you
   and a missing input.
   - an explicit exception to `ROADMAP.md:41`, because the probe starts `Fallout4VR.exe` outside Steam's launch path,
     with `SteamGameId` and `SteamAppId` set by hand;
   - a change to `lsteamclient`'s loader, because the Mac library lacks two of the seven functions it requires;
   - a source for Valve's `legacycompat` Windows files, which the Mac Steam app does not have.

   It would also need about 27 GB for the depots and possibly 60 GB of Wine toolchain on an external drive. The default
   is that it stays dropped and the relaunch question waits for `FALLOUT4VR.md` step 2 (ruling 3) or D2b.
9. **The debugger check.** If Fallout 4 VR's stub was wrapped with its debugger check and exits with the JIT helper
   attached, the title stops. There is no workaround. Confirm that this stays the rule (FALLOUT4VR risk 3).
10. **Disk.** Free space on this Mac before any spike: about 300 MB for 5.1 and 30 GB for 5.3 (5.2 would need about
    90 GB with a Wine build if you revive it).

---

## 8. Sources

**Valve documentation**
- [Steamworks: Steam DRM](https://partner.steamgames.com/doc/features/drm): wrapper purpose, `drm_wrap` flags,
  debugger check.
- [Steamworks: User Authentication and Ownership](https://partner.steamgames.com/doc/features/auth).
- [Steamworks: What games can run standalone on Steam Frame](https://partner.steamgames.com/doc/steamframe/compatibility):
  Windows via Proton and FEX, Android via Lepton, x86 via FEX; no word on which client build Frame runs.

**Proton source** (`proton_11.0`, read on 2026-10-21 and rechecked on 2026-10-22)
- [lsteamclient/unixlib.cpp](https://github.com/ValveSoftware/Proton/blob/proton_11.0/lsteamclient/unixlib.cpp):
  `:322-328, 700-803` (`steamclient_init_registry` `:706-727`, `steamclient_init` `:738-802`, `LOAD_FUNC` `:786-799`).
- [lsteamclient/Makefile.in](https://github.com/ValveSoftware/Proton/blob/proton_11.0/lsteamclient/Makefile.in):
  `:1` (`MODULE = lsteamclient.dll`).
- [lsteamclient/steamclient_main.c](https://github.com/ValveSoftware/Proton/blob/proton_11.0/lsteamclient/steamclient_main.c):
  `:218-219`.
- [Makefile.in](https://github.com/ValveSoftware/Proton/blob/proton_11.0/Makefile.in): no Darwin or Apple target.
- [steam_helper/steam.c](https://github.com/ValveSoftware/Proton/blob/proton_11.0/steam_helper/steam.c):
  `:31, 65-70, 205-221, 750, 863-1000`.
- [proton](https://github.com/ValveSoftware/Proton/blob/proton_11.0/proton): `:325-328, 574-581, 944, 1114-1124, 1290,
  1515`.
- [lsteamclient/LICENSE](https://github.com/ValveSoftware/Proton/blob/proton_11.0/lsteamclient/LICENSE).
- [LICENSE.proton](https://github.com/ValveSoftware/Proton/blob/proton_11.0/LICENSE.proton).
- `lsteamclient/steamworks_sdk_165/isteamclient.h`: the `ConnectToGlobalUser` and `CreateLocalUser` comments.

**Steam Runtime**
- [steam-compat-tool-interface.md](https://gitlab.steamos.cloud/steamrt/steam-runtime-tools/-/raw/main/docs/steam-compat-tool-interface.md).
- [pressure-vessel bwrap.c](https://gitlab.steamos.cloud/steamrt/steam-runtime-tools/-/raw/main/pressure-vessel/bwrap.c)
  `:397-400` (`pv_bwrap_add_api_filesystems`, `--dev-bind /dev /dev`).

**Valve's client and terms**
- Valve's Linux ARM64 client manifest:
  [steam_client_linuxarm64](https://cdn.cloudflare.steamstatic.com/client/steam_client_linuxarm64), version 1792618285
  on 2026-10-21 (rechecked 2026-10-22; both package sets listed in 3.2).
- [Steam Subscriber Agreement](https://store.steampowered.com/subscriber_agreement/english/), revised 2026-09-10.

**Peers**
- [Madeira Dock README](https://github.com/125hz/madeira-dock).
- [BCD README](https://github.com/thebcd69/bcd-games).
- [WineVision VR README](https://github.com/HudsonMCox/WineVisionVR).
- [OpenSteamClient](https://github.com/OpenSteamClient/OpenSteamClient) (master and `c#-remake` READMEs) and
  [OpenSteamworks](https://github.com/OpenSteamClient/OpenSteamworks).

**Context**
- [Steam's native Apple Silicon client](https://www.neowin.net/news/steam-finally-has-a-native-app-for-apple-silicon-macs/)
  (June 2025 beta).
- [Ubuntu's arm64 Steam snap](https://itsfoss.com/news/arm64-steam-snap-goes-stable.md) (itsfoss, 2026-06-04; does not
  mention Steam Frame).
- [borncity on Madeira](https://borncity.com/news/madeira-fuer-iphone-windows-spiele-laufen-ohne-jailbreak-auf-ios/).

**Local**
- `launcher/Sources/SteamLauncherKit` (3.1).
- `klepton/runtime/kl_image.c`, `klepton/runtime/linux/kl_glibc.c`, `klepton/runtime/linux/kl_steamnet.cpp`,
  `klepton/runtime/libc/kl_libc.c`, `klepton/runtime/libc/kl_shim.c`, `klepton/build_run_host.sh`,
  `klepton/README.md`, `klepton/tools/klepton_ld.c`.
- `sessions/20261021-1849/klepton-boot.log`.
- The lab's `upstream.lock.json:330-370`.
- The installed Mac Steam's `steamclient.dylib`: 52,628,544 bytes, dated 2026-10-21 16:15, universal; `lipo`, and
  `nm -gU` on both slices (38 exports each; no `Steam_IsKnownInterface` or `Steam_NotifyMissingInterface`). The Mac
  Steam app has no `legacycompat` folder.
