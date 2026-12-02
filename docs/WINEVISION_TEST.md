# Fallout 4 VR on an M2 Apple Vision Pro

On October 23, 2026, a separate WineVision VR test build ran the Steam version of Fallout 4 VR on an M2 Apple Vision Pro with visionOS 27.2. The Windows game, Steam client, and graphics runtime ran on the headset. The sessions used PS VR2 Sense controllers. The headset build was based on the [WineVision VR benchmark fork](https://github.com/xatophilip/WineVisionVR/tree/13acc454126447647c8c0591c544924f7eb9d115) of [WineVision VR](https://github.com/HudsonMCox/WineVisionVR).

| Session | Observed on the headset |
| --- | --- |
| Run 10 | A new game loaded into Sanctuary Hills. An autosave and a quicksave were recorded. The menu ran at about 60–65 fps. After loading, the game started near 30 fps and later fell to 15 fps. Audio was missing. |
| Run 11a | About 20 minutes of play, from pre-war Sanctuary through Vault 111 to the cryo exit, with saves along the way. XAudio2 restored sound. Gameplay ran at roughly 20–30 fps and memory peaked at 6.9 GB. |

In run 11a, the display refresh rate fell from 90 Hz to 45 Hz after about ten minutes. The reduced render resolution was visible in the headset. WineVision reported zero controller velocity, which prevented baton swings from registering.

Airlock’s own Fallout work provides a Windows OpenVR runtime for Mac-side development and a proposed bare-hand mapping. Testing that mapping in Fallout on a headset remains open. [Airlock runtime](../klepton/runtime/openvr/README.md) · [Fallout hand profile and proposed controls](../packages/fallout4vr/PROPOSALS.md)
