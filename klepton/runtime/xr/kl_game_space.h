#ifndef KL_GAME_SPACE_H
#define KL_GAME_SPACE_H
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
/* Read-only game registration, separate from the physical room map. The rigid
 * matrix is the game's HMD anchor in game units (row-major 3x4). It maps the
 * Source basis, not ARKit's axes or meters; consumers must convert explicitly.
 * No destination validity, held-object state or gameplay input is inferred. */
typedef struct {
    uint64_t source, epoch, revision, sequence;
    double observed_at;
    float world_from_anchor[12];
    int32_t literal_for_hand[2];
} kl_game_space_frame;
uint64_t kl_game_space_new_source(void);
/* New activation returns a fresh token and observation clock baseline. Old VM
 * sources and old world tokens cannot publish into the new world, including
 * after a clock correction. Zero means activation was refused. */
uint64_t kl_game_space_activate(uint64_t source,double now);
/* hand_pairs contains (hand ID,literal type) for both observed game hands.
 * NULL matrix/pairs means temporarily unavailable, preserving only ownership.
 * Return 1 for accepted publication, 0 for a rejected source/token/clock. */
int kl_game_space_publish(uint64_t source,uint64_t epoch,double now,
                          const float *matrix,const int32_t *hand_pairs);
int kl_game_space_stop(uint64_t source,uint64_t epoch,double now);
/* Returns 1 only for a fresh rigid registration. Unavailable reads expose only
 * ownership/revision/time metadata, never a stale matrix or hand mapping.
 * Revision changes on activation, pose/mapping change, loss and recovery. */
int kl_game_space_read(double now,kl_game_space_frame *out);
/* Confirm a borrowed registration against a current engine transform read on
 * the game query thread. A changed/missing current transform invalidates only
 * that still-current revision. An older callback cannot invalidate a newer
 * world or registration; a corrupted borrowed snapshot is simply refused.
 * Equality is component-wise (including equivalent signed zero), not a
 * gameplay distance/angle threshold. This is not destination validation. */
int kl_game_space_confirm(double now,const kl_game_space_frame *snapshot,
                          const float *current_matrix);
#ifdef __cplusplus
}
#endif
#endif
