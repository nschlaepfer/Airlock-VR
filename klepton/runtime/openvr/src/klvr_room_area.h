#pragma once
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
// Column-major rigid transform in the same physical tracking origin as HMD
// poses. configured=0 restores legacy behavior; configured=1 plus NULL marks
// saved calibration unavailable. Never substitute a fabricated tracked area.
__attribute__((visibility("default"))) int klvr_room_area_update(int configured, const float *world_from_area, float side);
// Opt in to an independent optical-input tracking gate. The current Swift
// session owns this publication; readiness does not depend on room preferences.
// A changed context or lost tracking invalidates held input even if recovery
// occurs between game ticks. This never changes chaperone geometry.
__attribute__((visibility("default"))) void klvr_optical_tracking_update(int ready, uint64_t context);
// Proximity can inhibit input while head/hands and the room are still tracked.
// Publish before neutral controls. Keep poses and chaperone geometry intact.
__attribute__((visibility("default"))) void klvr_optical_proximity_update(int blocked);
// Coherent input state (1 blocked, otherwise the room state) and interruption
// serial. The serial preserves losses that recover between game input ticks.
__attribute__((visibility("default"))) int klvr_room_input_state(uint64_t *interruption);
#ifdef __cplusplus
}
#endif
