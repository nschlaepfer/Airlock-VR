// One coherent, timestamped optical-hand sample. No game or platform headers.
// Joint slots use SteamVR bone indices 1...25 (wrist, thumb, then four fingers).
// Slot 0 is unused. Poses are in tracking/floor space, metres and XYZW quaternions.
#ifndef KL_HAND_FRAME_H
#define KL_HAND_FRAME_H
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
enum { KL_HAND_JOINTS = 26 };
typedef struct { float p[3], q[4]; } kl_hand_joint;
typedef struct {
    double time;
    // Persists across invalid samples and publisher resets. Consumers can
    // notice a loss/recovery pair even when neither polls the missing frame.
    uint64_t interruption;
    uint32_t valid;       // Plausible positions, including ARKit inferred joints.
    uint32_t tracked;
    kl_hand_joint joints[KL_HAND_JOINTS];
    // Optional unfiltered grip reference from the same anchor as the joints,
    // in the frontend's OVR grip convention. It is part of this atomic sample.
    int has_grip_reference;
    kl_hand_joint grip_reference;
} kl_hand_frame;

// A NULL pose array or a zero mask explicitly reports loss of tracking.
// Publishing opts this hand into optical tracking until reset; stale data must
// never silently fall back to an old controller pose.
void kl_hand_frame_publish(int hand, double time, uint32_t tracked, const float *poses);
// Tracking confidence is a subset of valid positions. Whole-hand loss must
// still publish valid=0; no position is inferred by this transport.
void kl_hand_frame_publish_confidence(int hand, double time, uint32_t valid, uint32_t tracked, const float *poses);
// Passing a reference requires a valid seven-float pose. A malformed supplied
// reference invalidates the sample instead of mixing it with another pose.
void kl_hand_frame_publish_reference(int hand, double time, uint32_t valid, uint32_t tracked,
                                      const float *poses, const float *grip_reference);
// 0: no optical publisher, -1: lost/stale/invalid, 1: current tracked wrist.
int kl_hand_frame_read(int hand, double now, kl_hand_frame *out);
void kl_hand_frame_reset(int hand);
#ifdef __cplusplus
}
#endif
#endif
