#pragma once
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
// Opt-in native Alyx teleport action transport. Phases: neutral=0, aim=1,
// deliberate release=2, cancel=3. Terminal commands survive render/game rate
// differences. Invalid/stale state never becomes an active falling edge.
__attribute__((visibility("default"))) void klvr_point_teleport_publish(int enabled,int hand,uint64_t epoch,int phase,double time);
// Pose is position xyz + unit quaternion xyzw in physical tracking space.
// Aim/release require a valid pose; neutral/cancel can pass NULL. The action
// pose remains frozen through the sampled release, never the physical head.
__attribute__((visibility("default"))) void klvr_point_teleport_publish_aim(int enabled,int hand,uint64_t epoch,int phase,double time,const float *pose);
// Current-epoch cancellation receipt, including an unconsumed/expired release.
// It never reports destination validity or arrival. Read without consuming;
// the frontend deduplicates and ignores an attempt it already cancelled.
__attribute__((visibility("default"))) int klvr_point_teleport_interrupted(uint64_t epoch);
// Called immediately by room/tracking/recenter invalidation, independently of
// render-frame gesture processing, so a queued release cannot outrun it.
__attribute__((visibility("default"))) void klvr_point_teleport_invalidate(void);
__attribute__((visibility("default"))) int klvr_input_weapon_hand(void);
// Read-only action availability plus interruption epoch for hand gestures.
// A true result does not identify equipment or user intent.
__attribute__((visibility("default"))) int klvr_input_release_slide_available(int hand, uint64_t *epoch);
// Diagnostic-only Fire routing readiness. Fresh runtime/room/optical context
// is required; trigger neutral, a recognized press and slide availability are
// deliberately not required. Does not authorize any gameplay action.
__attribute__((visibility("default"))) int klvr_input_fire_capture_ready(int hand);
// A qualified game adapter may consume aim separately from shared hand poses.
// Its registration reader is native process-lifetime code, never a guest or
// short-lived closure; it must not call back into the point-input API.
typedef int (*klvr_point_registration_reader)(double now,uint64_t *epoch,uint64_t *revision);
__attribute__((visibility("default"))) void klvr_point_teleport_set_pose_route(klvr_point_registration_reader reader);
__attribute__((visibility("default"))) int klvr_point_teleport_separate_pose(void);
typedef struct {
    uint64_t epoch,serial,world_epoch,world_revision;
    double observed_at;
    int32_t hand,release_frame;
    float pose[7]; // sampled standing-universe meters and quaternion xyzw
} klvr_point_aim_sample;
__attribute__((visibility("default"))) int klvr_point_teleport_copy_sample(int hand,double now,klvr_point_aim_sample *out);
__attribute__((visibility("default"))) int klvr_point_teleport_sample_current(const klvr_point_aim_sample *sample,double now);
// Reject only this still-current sample; an older callback cannot cancel a
// newer gesture/sample. An already-dispatched release is not labelled cancelled.
__attribute__((visibility("default"))) void klvr_point_teleport_cancel_sample(const klvr_point_aim_sample *sample);
// The engine derives its own release edge from state, so an adapter must also
// drain a cancellation into its existing teleport cleanup on the game thread.
__attribute__((visibility("default"))) int klvr_point_teleport_take_engine_cancel(void);
#ifdef __cplusplus
}
#endif
