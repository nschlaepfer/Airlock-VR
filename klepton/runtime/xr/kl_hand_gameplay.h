#ifndef KL_HAND_GAMEPLAY_H
#define KL_HAND_GAMEPLAY_H
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
// Read-only game feedback. No entity IDs, positions, item names or control writes.
enum { KLHG_ACTIVATE=0, KLHG_HEARTBEAT=1, KLHG_MAGAZINE_INSERTED=2,
       KLHG_ROUND_CHAMBERED=3, KLHG_CHAMBER_EMPTY=4, KLHG_CLEAR=5,
       KLHG_TWO_HAND_PISTOL_GRAB_START=6, KLHG_TWO_HAND_PISTOL_GRAB_END=7 };
typedef struct {
    uint64_t source, generation, sequence;
    double heartbeat_time, event_time;
    int32_t event;
} kl_hand_gameplay_frame;
uint64_t kl_hand_gameplay_new_source(void);
int kl_hand_gameplay_publish(uint64_t source,int event,double now);
int kl_hand_gameplay_read(double now,kl_hand_gameplay_frame *out);

// Additive read-only history. The legacy frame above and its event sequence
// retain their original ABI/semantics; grab events never become legacy cues.
// Present stamps mean observed in this context generation, NOT fresh enough
// for an action or evidence of item/hand ownership. Consumers qualify each
// timestamp and actual start/end order; duplicate starts are not new attempts.
enum { KLHG_CONTEXT_SCHEMA=1, KLHG_CONTEXT_INSERTED=1u, KLHG_CONTEXT_CHAMBERED=2u,
       KLHG_CONTEXT_EMPTY=4u, KLHG_CONTEXT_GRAB_STARTED=8u, KLHG_CONTEXT_GRAB_ENDED=16u };
enum { KLHG_GRAB_UNKNOWN=0, KLHG_GRAB_STARTED=1, KLHG_GRAB_ENDED=2 };
typedef struct { uint64_t sequence; double time; } kl_hand_gameplay_event_stamp;
typedef struct {
    uint32_t schema,bytes;
    uint64_t source,generation,sequence;
    double heartbeat_time,heartbeat_age,read_time;
    uint32_t present_events;
    int32_t grab_state;
    kl_hand_gameplay_event_stamp magazine_inserted,round_chambered,chamber_empty;
    kl_hand_gameplay_event_stamp grab_started,grab_ended;
} kl_hand_gameplay_context;
// Context generation is independent of legacy generation: a rejected current
// publisher clock can invalidate this history without changing old HUD output.
// Event sequence never resets across generations/sources. All histories clear
// together on activation, clear, source replacement or forward lease expiry.
// A tolerated future heartbeat retains its signed negative age; no clock is
// sampled here and no heartbeat is renewed by a read. Invalid reads zero out.
int kl_hand_gameplay_context_read(double now,kl_hand_gameplay_context *out);
#ifdef __cplusplus
}
#endif
#endif
