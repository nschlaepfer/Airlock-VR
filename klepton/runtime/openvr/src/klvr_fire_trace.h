// Opt-in, data-only native Fire observations. No file writer or replay identity.
#pragma once
#include <stdint.h>
#include "klvr_platform.h"
#include "klvr_fire_identity.h"
#ifdef __cplusplus
extern "C" {
#endif
// Exact immutable transaction returned by the existing traced transport API.
// Including its C declarations here also keeps this header standalone in C++.
#include "../../xr/kl_ovrp.h"
#define KLVR_FIRE_TRACE_SCHEMA 1u
#define KLVR_FIRE_TRACE_CAPACITY 128u
#define KLVR_FIRE_TRACE_MAX_RECORDS 1000000u
#define KLVR_FIRE_TRACE_BINDINGS 32u
#define KLVR_FIRE_TRACE_API __attribute__((visibility("default")))
enum { KLVR_FIRE_TRACE_EVALUATION=1, KLVR_FIRE_TRACE_QUERY=2, KLVR_FIRE_TRACE_CONFIG=3,
       KLVR_FIRE_TRACE_PRODUCER_MUTATION=4 };
enum { KLVR_FIRE_TRACE_NO_COMPLETE_IDENTITY=1u, KLVR_FIRE_TRACE_CONFIG_TRUNCATED=2u, KLVR_FIRE_TRACE_GENERATION_EXHAUSTED=4u };
enum { KLVR_FIRE_GATE_ROOM_ZEROED=1u, KLVR_FIRE_GATE_REBIND_ZEROED=2u,
       KLVR_FIRE_GATE_HAND_INTERRUPTED=4u, KLVR_FIRE_GATE_ALLOWED=8u,
       KLVR_FIRE_GATE_CLOCK_INTERRUPTED=16u, KLVR_FIRE_GATE_ELIGIBLE=32u };
enum { KLVR_FIRE_DELIVERY_REJECTED=1, KLVR_FIRE_DELIVERY_LEVEL=2,
       KLVR_FIRE_DELIVERY_HELD=3, KLVR_FIRE_DELIVERY_SEPARATING_RELEASE=4,
       KLVR_FIRE_DELIVERY_EMITTED=5, KLVR_FIRE_DELIVERY_IDLE=6 };
// A sequence reference may predate capture. SUPPLIED IDs never prove that a
// recognizer record persisted, optical ownership, game acceptance, or a shot.
typedef struct {
    uint64_t sequence, packet_revision, press_time_bits;
    klvr_input_operation_tag supplied_tag;
    uint32_t transport_flags, tag_status, attribution_flags, known;
} klvr_fire_trace_edge;
typedef struct { uint64_t seen, delivered, pending; uint32_t held; } klvr_fire_trace_delivery;
typedef struct {
    uint32_t active, state, changed, selected_hand_plus_one, selected_component;
    uint64_t retained_origin, update_time_bits;
} klvr_fire_trace_cache;
typedef struct {
    klvr_controller sampled; // before room/rebind zeroing; includes platform gates
    klvr_fire_trace_delivery before, after;
    klvr_fire_trace_edge sampled_edge, delivered_before, pending_before, delivered_after, pending_after;
    uint32_t gates, ready_before, ready_after, room_wait_before, room_wait_after;
    uint32_t rebind_wait_before, rebind_wait_after, delivery_result, delivery_class;
} klvr_fire_trace_hand;
typedef struct {
    uint64_t now_bits, previous_update_bits, room_epoch;
    uint32_t runtime_token, room_state, room_epoch_changed, weapon_hand, weapon_hands;
    uint32_t dominant, pending_dominant, supports_dominant;
    klvr_fire_trace_hand hand[2];
    klvr_fire_trace_cache cache[3]; // any, left, right; retained origin != selected source
} klvr_fire_trace_evaluation;
typedef struct {
    uint64_t evaluation_epoch, evaluation_id, restrict_to, retained_origin, now_bits;
    uint32_t runtime_token, restriction_kind, restriction_accepted, clock_sampled;
    uint32_t evaluation_reference_status; //0 never evaluated/reset;1 unrecorded/pre-capture;2 same epoch
    uint32_t return_code, active, state, changed, update_time_bits;
} klvr_fire_trace_query;
typedef struct {
    uint32_t logical_hand, physical_hand, component, sub, dpad_click, fixed_hand;
    uint32_t constant_bits, on_bits, off_bits, latch, prev, double_held;
    uint32_t sampled_active, awaits_release, sampled_bits[3];
    uint64_t last_press_bits;
} klvr_fire_trace_binding;
typedef struct {
    uint32_t schema, bytes, flags, runtime_token;
    uint64_t generation;
    uint32_t fire_type, fire_set_plus_one, binding_count, binding_total;
    uint32_t supports_dominant, dominant, pending_dominant, hands_only_applied;
    // Restriction cache becomes known only when existing code first reads it.
    uint32_t gamepad_any_known, gamepad_any;
    klvr_fire_trace_binding bindings[KLVR_FIRE_TRACE_BINDINGS];
    klvr_fire_trace_cache cache[3];
    uint64_t last_evaluation_epoch, last_evaluation_id;
    uint32_t last_evaluation_reference_status; //0 never/reset,1 pre-capture,2 same requested epoch
    uint32_t runtime_initialized;
    klvr_fire_runtime_identity identity;
} klvr_fire_trace_config;
enum { KLVR_FIRE_PRODUCER_EARLY_INVALIDATE=1, KLVR_FIRE_PRODUCER_FINAL_INVALIDATE=2,
       KLVR_FIRE_PRODUCER_FINAL_PUBLISH=3 };
enum { KLVR_FIRE_REF_INPUT_REVISION_RESET=0, KLVR_FIRE_REF_WEAPON_ROLE_RESET=1,
       KLVR_FIRE_REF_UPDATE=2, KLVR_FIRE_REF_OVERRIDE_RESET=3,
       KLVR_FIRE_PRODUCER_REF_COUNT=4 };
// NOT_ACCEPTED means an operation was attempted/executed but capture did not
// accept it. It must never fall back to an older accepted operation.
enum { KLVR_FIRE_REF_ABSENT=0, KLVR_FIRE_REF_NOT_ACCEPTED=1, KLVR_FIRE_REF_SUPPLIED=2 };
typedef struct {
    klvr_input_operation_tag tag;
    uint32_t status;
} klvr_fire_trace_producer_ref;
enum { KLVR_FIRE_POLICY_ENABLED=1u, KLVR_FIRE_POLICY_POSE_READY=2u,
       KLVR_FIRE_POLICY_BLOCKED=4u, KLVR_FIRE_POLICY_RESERVED=8u,
       KLVR_FIRE_POLICY_INTERRUPTED=16u, KLVR_FIRE_POLICY_COMPETING=32u,
       KLVR_FIRE_POLICY_OPTICAL_FIRE=64u, KLVR_FIRE_POLICY_INVALIDATE_HISTORY=128u };
enum { KLVR_FIRE_PRODUCER_SCRIPTED=1u, KLVR_FIRE_PRODUCER_SYNTHETIC=2u };
enum { KLVR_FIRE_PRODUCER_CHRONOLOGY_INVALID=1u };
enum { KLVR_FIRE_OBS_SOURCE_FRESH=1u, KLVR_FIRE_OBS_HAS_CURRENT_POSE=2u,
       KLVR_FIRE_OBS_ANCHOR_TRACKED=4u, KLVR_FIRE_OBS_INPUT_REVISION_CHANGED=8u,
       KLVR_FIRE_OBS_WEAPON_ROLE_CHANGED=16u };
typedef struct {
    uint32_t schema, bytes, stage, attempted_mask;
    // Caller-supplied grouping only, scoped by epoch+producer owner; 0 absent.
    uint64_t frame_ordinal;
    uint32_t source_kind, source_flags;
    // Caller values only. Unknown is not false; final is unknown at an early
    // invalidation. Preserve both decisions even when early did not invalidate.
    uint32_t early_policy_known_mask, early_policy_value_mask;
    uint32_t final_policy_known_mask, final_policy_value_mask;
    uint32_t observation_known_mask, observation_value_mask;
    uint32_t flags; // CHRONOLOGY_INVALID preserves the diagnosis; never repairs refs
    klvr_fire_trace_producer_ref refs[KLVR_FIRE_PRODUCER_REF_COUNT];
    // Explicit last executed basis, including NOT_ACCEPTED/ABSENT. Never
    // inferred from packet tags or from the numerically latest supplied ID.
    klvr_fire_trace_producer_ref primary;
} klvr_fire_trace_producer_context;
enum { KLVR_FIRE_PACKET_REF_ABSENT=0, KLVR_FIRE_PACKET_REF_CURRENT=1,
       KLVR_FIRE_PACKET_REF_NONCURRENT=2, KLVR_FIRE_PACKET_REF_REJECTED=3,
       KLVR_FIRE_PACKET_REF_UNAVAILABLE=4 };
typedef struct {
    kl_ovrp_input_packet committed;
    klvr_fire_trace_producer_context context;
    uint32_t absent_mask, not_accepted_mask, supplied_mask;
    uint32_t publication_reference_status, edge_reference_status;
} klvr_fire_trace_producer;
typedef struct {
    uint32_t schema, bytes, kind, flags;
    uint64_t epoch, id, config_generation;
    union { klvr_fire_trace_evaluation evaluation; klvr_fire_trace_query query;
            klvr_fire_trace_config config; klvr_fire_trace_producer producer; } data;
} klvr_fire_trace_event;
typedef struct { uint64_t epoch, id; } klvr_fire_trace_ticket;
typedef struct {
    uint32_t schema, bytes, active, quiescent, drained, closed;
    uint64_t epoch, reserved, accepted, dropped, reservation_dropped, inflight, queued, counter_limit;
} klvr_fire_trace_status;
// Administrative calls are nonblocking. Return0 for busy/wrong epoch/state.
// arm requires the old session explicitly closed; epochs never reused (last
// issuable epoch UINT64_MAX-1, matching transport tag validity). No
// producer can publish after quiescent stop. Queue arrival is NOT ID order.
KLVR_FIRE_TRACE_API int klvr_fire_trace_arm(uint64_t *epoch);
// Stop never takes the queue gate. Exact-epoch CAS disables new reservations;
// repeated stop of the same open inactive epoch succeeds; closed/wrong epoch returns0.
KLVR_FIRE_TRACE_API int klvr_fire_trace_stop(uint64_t epoch);
KLVR_FIRE_TRACE_API int klvr_fire_trace_read(uint64_t epoch, klvr_fire_trace_event *out);
KLVR_FIRE_TRACE_API int klvr_fire_trace_get_status(uint64_t epoch, klvr_fire_trace_status *out);
KLVR_FIRE_TRACE_API int klvr_fire_trace_close(uint64_t epoch);
// Only atomics in reserve; allowed under existing input mutex. finish MUST run
// after unlocking. Every nonzero ticket must be finished exactly once.
klvr_fire_trace_ticket klvr_fire_trace_reserve(uint64_t expected_epoch); //0 accepts current
void klvr_fire_trace_finish(klvr_fire_trace_ticket ticket, klvr_fire_trace_event *event);
KLVR_FIRE_TRACE_API int klvr_fire_trace_append_config(uint64_t epoch,const klvr_fire_trace_config *config);
enum { KLVR_FIRE_PRODUCER_NOT_RESERVED=0, KLVR_FIRE_PRODUCER_RESERVED=1,
       KLVR_FIRE_PRODUCER_INVALID_PACKET=-1, KLVR_FIRE_PRODUCER_INVALID_CONTEXT=-2,
       KLVR_FIRE_PRODUCER_REFUSED_REFERENCE=-3 };
// Call only AFTER the transport input mutex is released, using the exact
// committed_out transaction and an immutable context captured BEFORE any later
// reset. Both pointers remain immutable for this call. Explicit nonzero epoch
// only, bound to this producer frame before its mutation; never substitute an
// epoch looked up later. Untagged packets cannot authenticate that caller mapping.
// Foreign supplied frame/publication refs are
// refused, while a historical edge may be retained as NONCURRENT.
// Supplied publication and supplied explicit primary must both be present and
// identical. Absent/unaccepted primary requires a NULL transport tag at commit,
// even when another slot has an older accepted tag. No fallback is permitted.
// RESERVED means an ID was reserved, NOT enqueue or persistence. Existing
// dropped/status counters report queue loss. Other results reserve no ID.
// The collector must mark the companion incomplete and count refusals
// separately; they are not queue ID gaps and do not increment queue drops.
// This data-only append never reads controls, clocks, files or game state;
// config_generation is 0 (not sampled). Every record keeps incomplete identity.
KLVR_FIRE_TRACE_API int klvr_fire_trace_append_producer(uint64_t epoch,
    const kl_ovrp_input_packet *committed,const klvr_fire_trace_producer_context *context);
// Copies current configuration and already computed runtime identity under
// g_mu. No file reads/hashing or extra tracker/clock samples. No epoch is
// supplied here, so cached evaluation references are at most pre-capture.
KLVR_FIRE_TRACE_API int klvr_input_fire_trace_config(klvr_fire_trace_config *out);
// Ordered administrative cut: reserves the config event ID under g_mu with
// copied values and cached-evaluation refs, then enqueues after unlocking.
// Returns reserved ID, not proof of enqueue/persistence; 0 means not reserved.
// Does not arm/reset controls; identity readiness is not replay completeness.
KLVR_FIRE_TRACE_API uint64_t klvr_input_fire_trace_snapshot(uint64_t epoch);
#ifdef KLVR_FIRE_TRACE_TESTING
void klvr_fire_trace_test_hold_queue(int hold);
void klvr_fire_trace_test_seed_counter(uint64_t n);
void klvr_fire_trace_test_seed_epoch(uint64_t n);
void klvr_fire_trace_test_before_lease(void (*hook)(void));
void klvr_fire_trace_test_after_producer_reserve(void (*hook)(void));
void klvr_fire_trace_test_after_slot_claim(void (*hook)(void));
void klvr_fire_trace_test_after_accept(void (*hook)(void));
#endif
#ifdef __cplusplus
}
#endif
