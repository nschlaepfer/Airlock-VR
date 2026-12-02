# Airlock

Airlock is an open-source compatibility layer for VR games on Apple Vision Pro. Think of how CrossOver lets you run Windows apps on a Mac. Airlock aims to let you pick a VR game you already own and play it directly on visionOS. Its runtime connects the graphics, headset tracking, and input a game expects to the headset’s display, sensors, and controls.

**Half-Life: Alyx is the first playable game.** Fallout 4 VR is the first Windows VR title under development. The aim is to support VR games across engines and runtimes, so work on one title can help the next. Have another game in mind? [Propose a game or report a compatibility result](https://github.com/nschlaepfer/Airlock-VR/issues).

## Half-Life: Alyx with hand tracking

A Mac prepares the ARM64 Linux build from your Steam copy of Alyx and signs it for visionOS. The headset renders the game and reads your hands or a pair of PS VR2 Sense controllers.

In a hand-enabled build, choose **Hands**, **Controllers**, or **Auto** before pressing **Play**. Auto uses Sense controllers when both are connected and falls back to hands. That choice lasts for the session.

| To do this in Alyx | Use this gesture |
| --- | --- |
| Fire the pistol | Aim in the gun pose and curl your index finger. |
| Grab an object | Close your fingers around it. The throw assist uses the recent speed of your hand at release. |
| Switch weapons or select the multitool | Hold the thumb-to-little-finger pinch on the weapon hand, move to the item, then release. |
| Reload or release the slide | Pinch thumb and middle finger on the gun hand. |

Gravity-glove catches are still harder with hands. In the recorded sessions, players caught 14 of 31 pulls with hands and 25 of 34 with controllers. Build 100 adds an assist for the closing gesture after a pull. Its effect on the in-game catch rate still needs a headset measurement. [Gesture coverage](docs/GAMEPLAY_GAPS.md) · [Session measurements](docs/HANDS_GOAL.md) · [Alyx input profile](packages/alyx/hands.json)

## Fallout 4 VR

Fallout 4 VR uses a Windows x86-64 executable. This repository includes Airlock’s Windows OpenVR runtime, a CrossOver tool for driving the game on a Mac, and an experimental hand profile. The Mac runtime accepts frames with a null display so developers can exercise controller input, menus, and game startup. The Airlock launcher currently installs Alyx only. [OpenVR runtime](klepton/runtime/openvr/README.md) · [Fallout input profile](packages/fallout4vr/hands.json)

A separate WineVision VR experiment on an M2 Vision Pro recorded about 20 minutes of play with sound, from Sanctuary through Vault 111, at roughly 20–30 game frames per second. That session used Sense controllers. Fallout hand tracking still needs an in-game test. [Headset session notes](docs/WINEVISION_TEST.md)

## Building Alyx from source

You need an Apple silicon Mac, Xcode with the visionOS SDK and a signing team, CMake for the runtime kit, a paired Vision Pro in Developer Mode, and a Steam account that owns Alyx. From the repository root, point the build at the Steam game directory containing the ARM64 libraries and the core and HLVR shader packs.

```sh
zsh engine/kit/build-kit.sh glovebox-kit
export GLOVEBOX_GAME="/path/to/your/steam/depot/game"
GLOVEBOX_HANDS_ONLY=1 python3 engine/glovebox.py build
python3 engine/glovebox.py install
```

The historically named `GLOVEBOX_HANDS_ONLY` switch includes hand tracking in the build. You can still choose controllers at Play. The headset launcher signs in to Steam for the rest of the game content and Steam Cloud saves. [Build engine](engine/glovebox.py) · [Steam client and launcher](launcher/README.md) · [How the runtime works](docs/HOW-IT-WORKS.md)

## Contributing

Players can help by reporting how far a game gets. Reaching the menu, finding a gesture that fails, or confirming that a save reloads are all useful results. Include the game, the Airlock revision, what you played on, and what happened. [Open an Airlock issue](https://github.com/nschlaepfer/Airlock-VR/issues/new)

Code and documentation changes are welcome through pull requests from a fork to `main`. The guide points to the game profiles, launcher, and VR runtime and explains what to include with a patch. [Contributing to Airlock](CONTRIBUTING.md)

## Credits and licensing

Airlock builds on [Glovebox](https://github.com/glovebox-vr/glovebox) and Max Thomas’s [Klepton](https://github.com/shinyquagsire23/Klepton). The hand gesture mapper incorporates work from ALVR. Airlock’s code is MIT-licensed. Third-party components retain their own licenses. Game files come from each player’s Steam account. [MIT license](LICENSE) · [Third-party notices](THIRD_PARTY_NOTICES.md)
