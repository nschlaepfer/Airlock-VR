// Unpredicted wrist observations, separate from display/control-pose history.
#ifndef KL_HAND_OBSERVED_PAIR_H
#define KL_HAND_OBSERVED_PAIR_H
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
enum { KL_OBSERVED_PAIR_HISTORY=32 };
enum { KL_OBSERVED_PAIR_NONE=0, KL_OBSERVED_PAIR_READY=1,
       KL_OBSERVED_PAIR_UNAVAILABLE=-1, KL_OBSERVED_PAIR_STALE=-2,
       KL_OBSERVED_PAIR_BUSY=-3, KL_OBSERVED_PAIR_WAITING=-4,
       KL_OBSERVED_PAIR_CLOCK=-5, KL_OBSERVED_PAIR_RECOVERY=-6 };
typedef struct {uint64_t session,generation,input_revision,origin_revision;} kl_observed_pair_context;
typedef struct {double time;uint64_t identity;uint32_t valid,tracked;float pose[7];} kl_observed_wrist;
typedef struct {
 kl_observed_pair_context context;double received_at,minimum_observation_time;
 uint32_t allowed;kl_observed_wrist hand[2];
} kl_observed_pair_publication;
typedef struct {double time;uint64_t sequence,identity;float pose[7];} kl_observed_pair_endpoint;
typedef struct {
 int status;uint32_t interpolated_mask;
 uint64_t owner,epoch,publication;
 kl_observed_pair_context context;
 double time,published_at,minimum_observation_time;
 float pose[2][7];
 kl_observed_pair_endpoint before[2],after[2];
} kl_observed_pair_snapshot;
// A new owner supersedes the old publisher. Retired/old owners cannot publish
// or clear a replacement. Older received_at publications are ignored without
// changing newer data. Zero is never a valid owner.
uint64_t kl_hand_observed_pair_begin(void);
int kl_hand_observed_pair_publish(uint64_t owner,const kl_observed_pair_publication *);
void kl_hand_observed_pair_retire(uint64_t owner);
// now uses the same frontend monotonic domain as received_at and anchor times.
// publication is a publication count, not a new-observation counter.
// Nonblocking. Success is a same-time estimate from tracked observation
// endpoints, never extrapolation. It is NOT an atomic ARKit observation or
// action/contact authority. Endpoint spans/age/origin keys remain explicit.
// Failure returns metadata only; pose/endpoint geometry is zero.
int kl_hand_observed_pair_read(double now,kl_observed_pair_snapshot *);
#ifdef KL_OBSERVED_PAIR_TESTING
void kl_hand_observed_pair_test_reset(void);
int kl_hand_observed_pair_test_lock(void);
void kl_hand_observed_pair_test_unlock(void);
#endif
#ifdef __cplusplus
}
#endif
#endif
