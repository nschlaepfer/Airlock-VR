# Airlock roadmap

## Sign-in and setup (lessons from the Halo MCC iPhone project)

The October 2026 iPhone prototype’s Steam sign-in comes from Madeira (GPL-3.0), so only
the ideas carry over, never its code. Airlock's own Steam client (`launcher/Sources/SteamLauncherKit`) already speaks
Steam's protocol directly, with real ownership checks, depot downloads and cloud saves.

In priority order:

1. **Play offline (M).** Open the library from the Keychain token, `airlock-library.json` and `.launcher-install.json`
   when Steam can't be reached, and keep logging on in the background. Allow offline Play only after a successful
   online ownership check on this headset (store its date). Today any logon failure drops back to sign-in
   (`LauncherModel.finishSignIn`).
2. **Save the token safely (S).** `Keychain.save` deletes and re-adds with no status check, which can lose the token.
   Update in place, check the status, read it back, mark the Steam Guard item this-device-only, and save only after
   logon succeeds.
3. **Notice an expired sign-in up front (S).** `SteamAuth` already reads the token's expiry; check it in
   `LauncherModel.start()` and say "Your Steam sign-in expired" instead of failing online.
4. **Steam Guard: a deadline and one set of messages (S).** Give the approval wait a 5-minute deadline. Move error
   wording into SteamLauncherKit, covering results 9, 17, 18, 27 and 87, and give email confirmation (type 5) its
   own text instead of the phone-approval text.
5. **Survive dropped connections during sign-in (M).** Reconnect and keep polling the same auth session until the
   deadline, and resume it when the app returns to the front (the headset may sleep while the player finds their
   phone).
6. **One "what's blocking Play" answer (S-M).** A single check in SteamLauncherKit, in order: not signed in, not
   owned, no Airlock package, needs download/update, not enough space, input (controllers/hands), ready. The library's
   featured band and the sign-in screen both show it.
7. **Games as data (L).** Make `packages/<game>/package.json` the only description of a game: build `GameProfile`
   from it (include/skip/placeholder patterns instead of code), keep install state and folders per game, record
   tested build/device/OS status, and read shared content and companion apps (e.g. Steamworks redistributables) from
   Steam's app info. `Compatibility` in `AirlockShell.swift` then comes from the packages, not a hardcoded app ID.
8. **A stable app identity (S).** The bundle ID must never change on an installed headset (a new ID means a new,
   empty app: a ~70 GB download and a fresh sign-in). Remember the first signing team and warn before switching;
   never uninstall to upgrade.
9. **First launch needs Apple's check server (S).** A freshly installed developer-signed app won't open until the
   headset reaches Apple over Wi-Fi. The install flow should recognize "installed but won't open" and point at the
   network.

**Never copy:** Madeira's code (GPL); driving Valve's Windows client or passing tokens through files; moving Steam
login data between devices (each device signs in itself); launchers that skip Steam's launch path; copying game files
from another machine instead of downloading the owned depots. Demo screens fake an owned library, so they only run in
the simulator (`DemoState.current`).

## Library

- An on-demand **ARM64 check** for Candidate games: fetch a Linux/Android depot's manifest (owners only) and look for
  ARM64 binaries, so "Candidate" can become "Has an ARM64 build".
- The second package after Alyx, chosen from the Candidates on the account.

## Controllers

- Room awareness for controller play (today it rides on the hand system and is off with controllers).
- On-headset checks still pending for controller mode: trigger thresholds (75%/72%, following the game's bindings),
  B double-press for burst fire, and throw speed (hand velocity now includes spin).
