# Contributing to Airlock

Airlock welcomes compatibility reports, new game proposals, input mappings, runtime fixes, and documentation. You can contribute a report even if a game stops before its first frame.

## Report a game or a bug

Search the issue tracker for the game or symptom. If a matching issue exists, add your result there. Otherwise, open an issue with the game title and the problem or milestone in the title. For a proposed game, a store link or Steam app ID helps people identify the exact edition. [Airlock issues](https://github.com/nschlaepfer/Airlock-VR/issues)

If you tried the game, these details help someone else reproduce your result.

- The Airlock commit or build, headset model and visionOS version, and whether you used hands or controllers. For a Mac-side experiment, include the Mac, macOS version, and runtime you used.
- The steps you took, what you expected, and what happened. Name the furthest point you reached, such as installation, the main menu, or a particular playable scene.
- A short, relevant log excerpt if you have one. Remove account and device identifiers, signing details, tokens, and personal paths before posting. Game files and saves stay on your device.

## Send a patch

1. Fork Airlock and create a branch from `main`. You can send a small fix directly. A public issue is useful for discussing a larger runtime change or coordinating work on a new title. [Fork Airlock](https://github.com/nschlaepfer/Airlock-VR/fork)
2. Make the change in your fork. For hand controls, edit the source profile under `packages/`. If it changes the generated launcher profiles, regenerate them with `python3 tools/gen_hands_profiles.py` and include the result in the same patch.
3. Open a pull request against `nschlaepfer/Airlock-VR:main`. On the comparison page, choose **compare across forks** and select your branch. Explain what changed, how you checked it, and whether you tried it on the headset. Link a related issue when there is one. [Open the Airlock comparison page](https://github.com/nschlaepfer/Airlock-VR/compare)

Pull requests use the repository’s existing CI checks for publishable files, license notices, and Python syntax. For third-party code, credit its source and retain its license. [CI workflow](.github/workflows/ci.yml) · [Third-party notices](THIRD_PARTY_NOTICES.md)

## Where to work

| Area | Starting point |
| --- | --- |
| Game packages and hand profiles | [Game packages](packages/) · [Alyx profile](packages/alyx/hands.json) · [Fallout 4 VR profile](packages/fallout4vr/hands.json) |
| Hand tracking and gesture behavior | [Gesture mapper](klepton/visionos/Sources/KleptonHandGestures.swift) · [Alyx action coverage](docs/GAMEPLAY_GAPS.md) |
| Headset launcher and Steam support | [Launcher source and overview](launcher/) |
| OpenVR support and Windows compatibility | [OpenVR runtime](klepton/runtime/openvr/README.md) · [Fallout headset observations](docs/WINEVISION_TEST.md) |
