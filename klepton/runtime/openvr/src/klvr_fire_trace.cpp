#include "klvr_fire_trace.h"
#include <atomic>
#include <cstring>
#include <type_traits>
namespace {
static_assert(std::is_trivially_copyable<klvr_fire_trace_event>::value,"POD only");
static_assert(std::is_trivially_copyable<kl_ovrp_input_packet>::value,"packet is data only");
static_assert(sizeof(klvr_fire_trace_producer)<=sizeof(klvr_fire_trace_config),
              "additive producer event must not enlarge the existing event ABI");
static_assert(std::atomic<uint64_t>::is_always_lock_free,"no hidden capture lock");
static_assert(std::atomic<bool>::is_always_lock_free,"stop must not acquire a hidden lock");
std::atomic<uint64_t> active{0}, current{0}, inflight{0}, reserved{0}, dropped{0}, reservation_dropped{0}, limit{0};
std::atomic_flag gate=ATOMIC_FLAG_INIT;
// Fixed storage with exclusive slot ownership. Producers never
// acquire the administrative reader/status gate. EMPTY->WRITING grants one
// producer storage; READY release publishes its immutable payload to the reader.
enum : uint32_t { EMPTY=0, WRITING=1, READY=2 };
static_assert(std::atomic<uint32_t>::is_always_lock_free,"no hidden slot lock");
struct Slot { std::atomic<uint32_t> state{EMPTY}; uint64_t ordinal=0; klvr_fire_trace_event event; };
Slot ring[KLVR_FIRE_TRACE_CAPACITY];
std::atomic<uint64_t> accepted{0};
uint64_t next_epoch=0, consumed=0; // administrative gate only
std::atomic<bool> closed{true}; // stop reads this without the queue gate
bool enter() {return !gate.test_and_set(std::memory_order_acquire);}
void leave() {gate.clear(std::memory_order_release);}
#ifdef KLVR_FIRE_TRACE_TESTING
void (*before_lease)()=nullptr;
void (*after_producer_reserve)()=nullptr;
void (*after_slot_claim)()=nullptr;
void (*after_accept)()=nullptr;
#endif
bool tag_absent(const klvr_input_operation_tag &t) {
    return !t.capture_epoch && !t.operation_sequence && !t.hand && !t.kind;
}
bool tag_valid(const klvr_input_operation_tag &t,uint32_t hand) {
    return t.capture_epoch && t.capture_epoch!=UINT64_MAX && t.operation_sequence &&
        t.operation_sequence!=UINT64_MAX && t.hand==hand &&
        (t.kind==KL_OVRP_INPUT_OPERATION_UPDATE || t.kind==KL_OVRP_INPUT_OPERATION_RESET);
}
bool tag_equal(const klvr_input_operation_tag &a,const klvr_input_operation_tag &b) {
    return a.capture_epoch==b.capture_epoch && a.operation_sequence==b.operation_sequence &&
        a.hand==b.hand && a.kind==b.kind;
}
klvr_input_operation_tag trace_tag(const kl_ovrp_input_operation_tag &t) {
    return {t.capture_epoch,t.operation_sequence,t.hand,t.kind};
}
int packet_reference(const kl_ovrp_input_operation_tag &tag,uint32_t status,
                     uint32_t hand,uint64_t epoch) {
    const auto t=trace_tag(tag);
    if(status==KL_OVRP_INPUT_TAG_SUPPLIED) {
        if(!tag_valid(t,hand))return -1;
        return t.capture_epoch==epoch ? KLVR_FIRE_PACKET_REF_CURRENT:KLVR_FIRE_PACKET_REF_NONCURRENT;
    }
    if(!tag_absent(t))return -1;
    switch(status) {
    case KL_OVRP_INPUT_TAG_ABSENT:return KLVR_FIRE_PACKET_REF_ABSENT;
    case KL_OVRP_INPUT_TAG_REJECTED:return KLVR_FIRE_PACKET_REF_REJECTED;
    case KL_OVRP_INPUT_TAG_UNAVAILABLE:return KLVR_FIRE_PACKET_REF_UNAVAILABLE;
    default:return -1;
    }
}
}
extern "C" int klvr_fire_trace_arm(uint64_t *epoch) {
    if(!epoch || !enter())return 0;
    // Match transport/accepted-operation tags: 0 and UINT64_MAX are unavailable.
    if(!closed || inflight.load() || next_epoch>=UINT64_MAX-1) {leave();return 0;}
    const auto e=++next_epoch;
    // No accepted lease can still access storage: close required inactive,
    // zero inflight and drained, and the SC epoch handshake refuses old leases.
    for(auto &slot:ring)slot.state.store(EMPTY,std::memory_order_relaxed);
    consumed=0;accepted.store(0);reserved.store(0);dropped.store(0);reservation_dropped.store(0);limit.store(0);
    current.store(e);closed=false;active.store(e);
    *epoch=e;leave();return 1;
}
extern "C" int klvr_fire_trace_stop(uint64_t epoch) {
    if(!epoch || current.load()!=epoch || closed.load())return 0;
    // User stop cannot depend on the queue/reader gate. Exact-epoch SC CAS
    // cannot stop a later arm even if close/rearm races the checks above.
    uint64_t expected=epoch;
    if(active.compare_exchange_strong(expected,0))return 1;
    // Preserve idempotent acknowledgement for this open, already stopped epoch.
    return expected==0 && current.load()==epoch && !closed.load();
}
extern "C" klvr_fire_trace_ticket klvr_fire_trace_reserve(uint64_t expected) {
    const uint64_t e=active.load();
    if(!e || (expected && expected!=e))return {};
#ifdef KLVR_FIRE_TRACE_TESTING
    if(before_lease)before_lease();
#endif
    // SC across active+inflight is essential: with only acquire/release, the
    // reader and stopper may both observe stale values on separate atomics.
    // In the SC order, a lease passing recheck precedes stop; its increment
    // therefore precedes the stop/close inflight read until finish decrements.
    // A producer delayed before this increment cannot pass the epoch recheck
    // after stop/rearm; no storage is reset while an accepted lease exists.
    inflight.fetch_add(1);
    if(active.load()!=e) {inflight.fetch_sub(1);return {};}
    uint64_t n=reserved.load(std::memory_order_relaxed);
    for(int attempt=0;attempt<8;attempt++) {
        if(n>=KLVR_FIRE_TRACE_MAX_RECORDS) {
            limit.store(1);uint64_t want=e;active.compare_exchange_strong(want,0);
            dropped.fetch_add(1);reservation_dropped.fetch_add(1);inflight.fetch_sub(1);return {};
        }
        if(reserved.compare_exchange_weak(n,n+1,std::memory_order_relaxed))return {e,n+1};
    }
    dropped.fetch_add(1);reservation_dropped.fetch_add(1);inflight.fetch_sub(1);return {};
}
extern "C" void klvr_fire_trace_finish(klvr_fire_trace_ticket t,klvr_fire_trace_event *event) {
    if(!t.epoch || !t.id)return;
    bool saved=false;
    if(event && !closed.load() && current.load()==t.epoch) {
        // One bounded scan, no allocation or wait. Ticket-derived
        // starting positions spread concurrent producers across fixed storage.
        const uint32_t first=(uint32_t)((t.id-1)%KLVR_FIRE_TRACE_CAPACITY);
        for(uint32_t offset=0;offset<KLVR_FIRE_TRACE_CAPACITY;offset++) {
            auto &slot=ring[(first+offset)%KLVR_FIRE_TRACE_CAPACITY];
            uint32_t expected=EMPTY;
            if(!slot.state.compare_exchange_strong(expected,WRITING,
                    std::memory_order_acquire,std::memory_order_relaxed))continue;
#ifdef KLVR_FIRE_TRACE_TESTING
            if(after_slot_claim)after_slot_claim();
#endif
            event->schema=KLVR_FIRE_TRACE_SCHEMA;event->bytes=sizeof *event;
            event->flags|=KLVR_FIRE_TRACE_NO_COMPLETE_IDENTITY;event->epoch=t.epoch;event->id=t.id;
            slot.event=*event;
            // Count before READY so a reader can never consume an uncounted
            // record. During publication queued may include WRITING; inflight
            // remains nonzero until READY, so quiescent status stays exact.
            slot.ordinal=accepted.fetch_add(1)+1;
#ifdef KLVR_FIRE_TRACE_TESTING
            if(after_accept)after_accept();
#endif
            slot.state.store(READY,std::memory_order_release);saved=true;break;
        }
    }
    if(!saved)dropped.fetch_add(1);
    inflight.fetch_sub(1);
}
extern "C" int klvr_fire_trace_read(uint64_t epoch,klvr_fire_trace_event *out) {
    if(!out || !epoch || !enter())return 0;
    if(closed || current.load()!=epoch) {leave();return 0;}
    Slot *selected=nullptr;
    // Admin gate serializes consumers. A READY slot stays immutable until this
    // reader releases EMPTY; selecting the minimum available publication ordinal preserves
    // sequential finish order without changing reservation IDs or waiting for
    // a different producer still WRITING. Overlapping publications can reorder.
    for(auto &slot:ring) {
        if(slot.state.load(std::memory_order_acquire)==READY &&
           (!selected || slot.ordinal<selected->ordinal))selected=&slot;
    }
    if(!selected) {leave();return 0;}
    *out=selected->event;++consumed;
    selected->state.store(EMPTY,std::memory_order_release);leave();return 1;
}
extern "C" int klvr_fire_trace_get_status(uint64_t epoch,klvr_fire_trace_status *out) {
    if(!out || !epoch || !enter())return 0;
    if(current.load()!=epoch) {leave();return 0;}
    *out={};out->schema=KLVR_FIRE_TRACE_SCHEMA;out->bytes=sizeof *out;out->epoch=epoch;
    out->active=active.load()!=0;out->inflight=inflight.load();
    out->quiescent=!out->active && !out->inflight;
    out->accepted=accepted.load();out->queued=out->accepted-consumed;
    out->drained=out->quiescent && !out->queued;out->closed=closed;
    out->reserved=reserved.load();out->dropped=dropped.load();out->reservation_dropped=reservation_dropped.load();out->counter_limit=limit.load();
    leave();return 1;
}
extern "C" int klvr_fire_trace_close(uint64_t epoch) {
    if(!epoch || !enter())return 0;
    if(closed || current.load()!=epoch || active.load() || inflight.load() || accepted.load()!=consumed) {leave();return 0;}
    closed=true;leave();return 1;
}
extern "C" int klvr_fire_trace_append_config(uint64_t epoch,const klvr_fire_trace_config *config) {
    if(!epoch || !config || config->schema!=KLVR_FIRE_TRACE_SCHEMA || config->bytes!=sizeof *config)return 0;
    auto ticket=klvr_fire_trace_reserve(epoch);if(!ticket.epoch)return 0;
    klvr_fire_trace_event event{};event.kind=KLVR_FIRE_TRACE_CONFIG;event.config_generation=config->generation;
    event.data.config=*config;event.data.config.flags|=KLVR_FIRE_TRACE_NO_COMPLETE_IDENTITY;klvr_fire_trace_finish(ticket,&event);
    return 1; // reserved, not proof of enqueue or persistence; status carries drops
}
extern "C" int klvr_fire_trace_append_producer(uint64_t epoch,
    const kl_ovrp_input_packet *packet,const klvr_fire_trace_producer_context *context) {
    // Off/stale is a read-only fast path, including before dereferencing input.
    // reserve(epoch) repeats this check as part of the SC lease handshake.
    if(!epoch || active.load()!=epoch)return KLVR_FIRE_PRODUCER_NOT_RESERVED;
    if(!packet || packet->hand>1 || !packet->packet_revision ||
       (packet->mutation_kind!=KL_OVRP_INPUT_MUTATION_PUBLISH &&
        packet->mutation_kind!=KL_OVRP_INPUT_MUTATION_INVALIDATE))return KLVR_FIRE_PRODUCER_INVALID_PACKET;
    if(!context || context->schema!=KLVR_FIRE_TRACE_SCHEMA || context->bytes!=sizeof *context ||
       context->stage<KLVR_FIRE_PRODUCER_EARLY_INVALIDATE || context->stage>KLVR_FIRE_PRODUCER_FINAL_PUBLISH ||
       context->attempted_mask&~15u || context->source_kind>KLVR_INPUT_SOURCE_FAKE_PUBLISHER_UNATTRIBUTED ||
       context->source_flags&~3u || context->flags&~KLVR_FIRE_PRODUCER_CHRONOLOGY_INVALID ||
       context->early_policy_known_mask&~255u || context->early_policy_value_mask&~context->early_policy_known_mask ||
       context->final_policy_known_mask&~255u || context->final_policy_value_mask&~context->final_policy_known_mask ||
       context->observation_known_mask&~31u || context->observation_value_mask&~context->observation_known_mask)
        return KLVR_FIRE_PRODUCER_INVALID_CONTEXT;
    if((context->stage==KLVR_FIRE_PRODUCER_FINAL_PUBLISH)!=
       (packet->mutation_kind==KL_OVRP_INPUT_MUTATION_PUBLISH))return KLVR_FIRE_PRODUCER_INVALID_CONTEXT;
    uint32_t absent=0,not_accepted=0,supplied=0;
    for(uint32_t i=0;i<KLVR_FIRE_PRODUCER_REF_COUNT;i++) {
        const auto &r=context->refs[i];const uint32_t bit=1u<<i;
        if(r.status==KLVR_FIRE_REF_ABSENT) {
            if(context->attempted_mask&bit || !tag_absent(r.tag))return KLVR_FIRE_PRODUCER_INVALID_CONTEXT;
            absent|=bit;
        } else if(r.status==KLVR_FIRE_REF_NOT_ACCEPTED) {
            if(!(context->attempted_mask&bit) || !tag_absent(r.tag))return KLVR_FIRE_PRODUCER_INVALID_CONTEXT;
            not_accepted|=bit;
        } else if(r.status==KLVR_FIRE_REF_SUPPLIED) {
            if(!(context->attempted_mask&bit))return KLVR_FIRE_PRODUCER_INVALID_CONTEXT;
            const uint32_t kind=i==KLVR_FIRE_REF_UPDATE?KL_OVRP_INPUT_OPERATION_UPDATE:KL_OVRP_INPUT_OPERATION_RESET;
            if(!tag_valid(r.tag,packet->hand) || r.tag.capture_epoch!=epoch || r.tag.kind!=kind)
                return KLVR_FIRE_PRODUCER_REFUSED_REFERENCE;
            supplied|=bit;
        } else return KLVR_FIRE_PRODUCER_INVALID_CONTEXT;
    }
    const auto &primary=context->primary;
    if(primary.status==KLVR_FIRE_REF_SUPPLIED) {
        if(!tag_valid(primary.tag,packet->hand) || primary.tag.capture_epoch!=epoch)
            return KLVR_FIRE_PRODUCER_REFUSED_REFERENCE;
        bool found=false;
        for(uint32_t i=0;i<KLVR_FIRE_PRODUCER_REF_COUNT;i++)
            found|=(supplied&(1u<<i)) && tag_equal(primary.tag,context->refs[i].tag);
        if(!found)return KLVR_FIRE_PRODUCER_REFUSED_REFERENCE;
    } else if(primary.status>KLVR_FIRE_REF_NOT_ACCEPTED || !tag_absent(primary.tag))
        return KLVR_FIRE_PRODUCER_INVALID_CONTEXT;
    const int publication=packet_reference(packet->publication_tag,packet->publication_tag_status,packet->hand,epoch);
    const int edge=packet_reference(packet->edge_origin_tag,packet->edge_tag_status,packet->hand,epoch);
    if(publication<0 || edge<0)return KLVR_FIRE_PRODUCER_INVALID_PACKET;
    if(publication==KLVR_FIRE_PACKET_REF_NONCURRENT ||
       ((publication==KLVR_FIRE_PACKET_REF_CURRENT)!=(primary.status==KLVR_FIRE_REF_SUPPLIED)) ||
       (publication==KLVR_FIRE_PACKET_REF_CURRENT &&
        !tag_equal(trace_tag(packet->publication_tag),primary.tag)))return KLVR_FIRE_PRODUCER_REFUSED_REFERENCE;
    auto ticket=klvr_fire_trace_reserve(epoch);
    if(!ticket.epoch)return KLVR_FIRE_PRODUCER_NOT_RESERVED;
#ifdef KLVR_FIRE_TRACE_TESTING
    if(after_producer_reserve)after_producer_reserve();
#endif
    klvr_fire_trace_event event{};event.kind=KLVR_FIRE_TRACE_PRODUCER_MUTATION;
    auto &p=event.data.producer;
    // memcpy preserves the committed floating-point bit patterns, including
    // NaNs and signed zeros, without a transport reread or clock sample.
    std::memcpy(&p.committed,packet,sizeof *packet);
    std::memcpy(&p.context,context,sizeof *context);
    p.absent_mask=absent;p.not_accepted_mask=not_accepted;p.supplied_mask=supplied;
    p.publication_reference_status=(uint32_t)publication;p.edge_reference_status=(uint32_t)edge;
    klvr_fire_trace_finish(ticket,&event);
    return KLVR_FIRE_PRODUCER_RESERVED; // enqueue may drop; never persistence
}
#ifdef KLVR_FIRE_TRACE_TESTING
extern "C" void klvr_fire_trace_test_hold_queue(int hold) {if(hold)gate.test_and_set();else gate.clear();}
extern "C" void klvr_fire_trace_test_seed_counter(uint64_t n) {reserved.store(n);}
extern "C" void klvr_fire_trace_test_seed_epoch(uint64_t n) {if(closed)next_epoch=n;}
extern "C" void klvr_fire_trace_test_after_slot_claim(void (*hook)()) {after_slot_claim=hook;}
extern "C" void klvr_fire_trace_test_after_accept(void (*hook)()) {after_accept=hook;}
extern "C" void klvr_fire_trace_test_before_lease(void (*hook)()) {before_lease=hook;}
extern "C" void klvr_fire_trace_test_after_producer_reserve(void (*hook)()) {after_producer_reserve=hook;}
#endif
