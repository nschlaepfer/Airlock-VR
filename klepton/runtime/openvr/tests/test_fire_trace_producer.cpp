#include "klvr_fire_trace.h"
// Include after trace header: the transport guard must not hide C linkage.
#include "../../xr/kl_ovrp.h"
#include <atomic>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <initializer_list>
#include <thread>

static unsigned checks;
#define CHECK(x) do {++checks;if(!(x)){std::fprintf(stderr,"line%d: %s\n",__LINE__,#x);std::abort();}} while(0)
static std::atomic<int> paused{0},resume{0};
static void delay() {paused.store(1);while(!resume.load())std::this_thread::yield();}
static klvr_input_operation_tag tag(uint64_t e,uint64_t op,uint32_t hand,uint32_t kind) {
    return {e,op,hand,kind};
}
static kl_ovrp_input_operation_tag transport_tag(klvr_input_operation_tag t) {
    return {t.capture_epoch,t.operation_sequence,t.hand,t.kind};
}
static klvr_fire_trace_producer_context context(uint64_t e,uint32_t hand=1) {
    klvr_fire_trace_producer_context c{};
    c.schema=KLVR_FIRE_TRACE_SCHEMA;c.bytes=sizeof c;c.stage=KLVR_FIRE_PRODUCER_FINAL_PUBLISH;
    c.frame_ordinal=7;c.source_kind=KLVR_INPUT_SOURCE_OPTICAL;
    c.attempted_mask=1u<<KLVR_FIRE_REF_UPDATE;
    c.refs[KLVR_FIRE_REF_UPDATE]={tag(e,31,hand,KL_OVRP_INPUT_OPERATION_UPDATE),KLVR_FIRE_REF_SUPPLIED};
    c.primary=c.refs[KLVR_FIRE_REF_UPDATE];
    c.early_policy_known_mask=KLVR_FIRE_POLICY_OPTICAL_FIRE|KLVR_FIRE_POLICY_INVALIDATE_HISTORY;
    c.early_policy_value_mask=KLVR_FIRE_POLICY_OPTICAL_FIRE;
    c.final_policy_known_mask=c.early_policy_known_mask;
    c.final_policy_value_mask=KLVR_FIRE_POLICY_INVALIDATE_HISTORY;
    c.observation_known_mask=KLVR_FIRE_OBS_SOURCE_FRESH|KLVR_FIRE_OBS_HAS_CURRENT_POSE;
    c.observation_value_mask=KLVR_FIRE_OBS_SOURCE_FRESH; // pose known false; anchor unknown
    return c;
}
static kl_ovrp_input_packet packet(const klvr_fire_trace_producer_context &c,uint64_t revision=7) {
    kl_ovrp_input_packet p{};
    p.hand=1;p.packet_revision=revision;p.fire_press_sequence=5;p.edge_origin_revision=3;
    p.controls.buttons=0xffc08103u;p.controls.touches=0x80302010u;p.controls.neartouches=0xf0000001u;
    const uint32_t bits[]={0x80000000u,0x7fc12345u,0x7f800000u,1u};
    std::memcpy(&p.controls.index_trigger,&bits[0],4);std::memcpy(&p.controls.hand_trigger,&bits[1],4);
    std::memcpy(&p.controls.stick_x,&bits[2],4);std::memcpy(&p.controls.stick_y,&bits[3],4);
    const uint64_t time_bits=0x7ff8000012345678ull;std::memcpy(&p.fire_press_time,&time_bits,8);
    p.publication_tag=transport_tag(c.primary.tag);p.edge_origin_tag=p.publication_tag;
    p.mutation_kind=c.stage==KLVR_FIRE_PRODUCER_FINAL_PUBLISH?KL_OVRP_INPUT_MUTATION_PUBLISH:KL_OVRP_INPUT_MUTATION_INVALIDATE;
    p.provenance_flags=KL_OVRP_INPUT_REVISION_AVAILABLE|KL_OVRP_INPUT_EDGE_REVISION_AVAILABLE;
    p.publication_tag_status=p.edge_tag_status=KL_OVRP_INPUT_TAG_SUPPLIED;
    return p;
}
static klvr_fire_trace_status status(uint64_t e) {
    klvr_fire_trace_status s{};CHECK(klvr_fire_trace_get_status(e,&s));return s;
}
static klvr_fire_trace_event read(uint64_t e) {
    klvr_fire_trace_event v{};CHECK(klvr_fire_trace_read(e,&v));
    CHECK(v.kind==KLVR_FIRE_TRACE_PRODUCER_MUTATION && v.epoch==e && v.id);
    CHECK(v.schema==KLVR_FIRE_TRACE_SCHEMA && v.bytes==sizeof v && v.config_generation==0);
    CHECK(v.flags&KLVR_FIRE_TRACE_NO_COMPLETE_IDENTITY);return v;
}
static void finish(uint64_t e) {
    CHECK(klvr_fire_trace_stop(e));klvr_fire_trace_event v{};while(klvr_fire_trace_read(e,&v)){}
    CHECK(status(e).drained);CHECK(klvr_fire_trace_close(e));
}
int main() {
    // The C stub also checks that the new header has not changed transport linkage.
    CHECK(kl_ovrp_set_controller_input_traced(0,0,0,0,0,0,0,nullptr,nullptr)==73);
    auto c=context(1);auto p=packet(c);auto before_p=p;auto before_c=c;
    CHECK(klvr_fire_trace_append_producer(1,&p,&c)==KLVR_FIRE_PRODUCER_NOT_RESERVED);
    CHECK(!std::memcmp(&p,&before_p,sizeof p) && !std::memcmp(&c,&before_c,sizeof c));
    uint64_t e=0;CHECK(klvr_fire_trace_arm(&e));c=context(e);p=packet(c);
    CHECK(klvr_fire_trace_append_producer(0,&p,&c)==KLVR_FIRE_PRODUCER_NOT_RESERVED);
    CHECK(klvr_fire_trace_append_producer(e,&p,&c)==KLVR_FIRE_PRODUCER_RESERVED);
    auto v=read(e);CHECK(!std::memcmp(&v.data.producer.committed,&p,sizeof p));
    CHECK(!std::memcmp(&v.data.producer.context,&c,sizeof c));
    CHECK(v.data.producer.supplied_mask==4 && v.data.producer.absent_mask==11 && !v.data.producer.not_accepted_mask);
    CHECK(v.data.producer.context.early_policy_value_mask!=v.data.producer.context.final_policy_value_mask);
    CHECK(v.data.producer.context.observation_known_mask&KLVR_FIRE_OBS_HAS_CURRENT_POSE);
    CHECK(!(v.data.producer.context.observation_value_mask&KLVR_FIRE_OBS_HAS_CURRENT_POSE));
    CHECK(!(v.data.producer.context.observation_known_mask&KLVR_FIRE_OBS_ANCHOR_TRACKED));
    // Explicit failed acceptance of the later override never falls back to update.
    c.attempted_mask|=8;c.refs[3].status=KLVR_FIRE_REF_NOT_ACCEPTED;c.primary={{},KLVR_FIRE_REF_NOT_ACCEPTED};
    p.publication_tag={};p.publication_tag_status=KL_OVRP_INPUT_TAG_ABSENT;
    CHECK(klvr_fire_trace_append_producer(e,&p,&c)==1);v=read(e);
    CHECK(v.data.producer.not_accepted_mask==8 && v.data.producer.supplied_mask==4);
    CHECK(v.data.producer.context.primary.status==KLVR_FIRE_REF_NOT_ACCEPTED && !v.data.producer.context.primary.tag.operation_sequence);
    // All references absent is valid diagnostic evidence, never manufactured ownership.
    c=context(e);c.attempted_mask=0;for(auto &r:c.refs)r={};c.primary={};
    CHECK(klvr_fire_trace_append_producer(e,&p,&c)==1);v=read(e);CHECK(v.data.producer.absent_mask==15 && !v.data.producer.supplied_mask);
    // An old edge is historical, not the current publication or primary basis.
    c=context(e);p=packet(c);p.edge_origin_tag.capture_epoch=e+100;
    CHECK(klvr_fire_trace_append_producer(e,&p,&c)==1);v=read(e);
    CHECK(v.data.producer.edge_reference_status==KLVR_FIRE_PACKET_REF_NONCURRENT);
    CHECK(!std::memcmp(&v.data.producer.committed.edge_origin_tag,&p.edge_origin_tag,sizeof p.edge_origin_tag));
    const auto before_refusal=status(e);auto reserved=before_refusal.reserved;
    // A supplied publication cannot contradict missing/failed explicit primary.
    c=context(e);p=packet(c);c.primary={};
    CHECK(klvr_fire_trace_append_producer(e,&p,&c)==KLVR_FIRE_PRODUCER_REFUSED_REFERENCE);
    c.primary.status=KLVR_FIRE_REF_NOT_ACCEPTED;
    CHECK(klvr_fire_trace_append_producer(e,&p,&c)==KLVR_FIRE_PRODUCER_REFUSED_REFERENCE);
    // Nor can supplied primary attach to absent, rejected or unavailable publication.
    for(uint32_t missing:{(uint32_t)KL_OVRP_INPUT_TAG_ABSENT,(uint32_t)KL_OVRP_INPUT_TAG_REJECTED,(uint32_t)KL_OVRP_INPUT_TAG_UNAVAILABLE}) {
        c=context(e);p=packet(c);p.publication_tag={};p.publication_tag_status=missing;
        CHECK(klvr_fire_trace_append_producer(e,&p,&c)==KLVR_FIRE_PRODUCER_REFUSED_REFERENCE);
    }
    c=context(e);p=packet(c);
    p.publication_tag.capture_epoch=e+100;
    CHECK(klvr_fire_trace_append_producer(e,&p,&c)==KLVR_FIRE_PRODUCER_REFUSED_REFERENCE);
    p=packet(c);c.refs[2].tag.capture_epoch=e+100;c.primary={};
    CHECK(klvr_fire_trace_append_producer(e,&p,&c)==KLVR_FIRE_PRODUCER_REFUSED_REFERENCE);
    c=context(e);p=packet(c);p.publication_tag.operation_sequence++;
    CHECK(klvr_fire_trace_append_producer(e,&p,&c)==KLVR_FIRE_PRODUCER_REFUSED_REFERENCE);
    p=packet(c);c.refs[2].tag.hand=0;
    CHECK(klvr_fire_trace_append_producer(e,&p,&c)==KLVR_FIRE_PRODUCER_REFUSED_REFERENCE);
    c=context(e);c.refs[2].tag.kind=KL_OVRP_INPUT_OPERATION_RESET;
    CHECK(klvr_fire_trace_append_producer(e,&p,&c)==KLVR_FIRE_PRODUCER_REFUSED_REFERENCE);
    c=context(e);c.primary.tag.operation_sequence++;
    CHECK(klvr_fire_trace_append_producer(e,&p,&c)==KLVR_FIRE_PRODUCER_REFUSED_REFERENCE);
    c=context(e);c.refs[0].status=KLVR_FIRE_REF_NOT_ACCEPTED; // attempted bit absent
    CHECK(klvr_fire_trace_append_producer(e,&p,&c)==KLVR_FIRE_PRODUCER_INVALID_CONTEXT);
    c=context(e);c.final_policy_known_mask=0; // unknown is not a supplied true decision
    CHECK(klvr_fire_trace_append_producer(e,&p,&c)==KLVR_FIRE_PRODUCER_INVALID_CONTEXT);
    c=context(e);c.observation_known_mask=0;
    CHECK(klvr_fire_trace_append_producer(e,&p,&c)==KLVR_FIRE_PRODUCER_INVALID_CONTEXT);
    c=context(e);p=packet(c);p.packet_revision=0;
    CHECK(klvr_fire_trace_append_producer(e,&p,&c)==KLVR_FIRE_PRODUCER_INVALID_PACKET);
    p=packet(c);c.stage=KLVR_FIRE_PRODUCER_EARLY_INVALIDATE;
    CHECK(klvr_fire_trace_append_producer(e,&p,&c)==KLVR_FIRE_PRODUCER_INVALID_CONTEXT);
    const auto after_refusal=status(e);
    CHECK(after_refusal.reserved==reserved && after_refusal.dropped==before_refusal.dropped &&
          after_refusal.accepted==before_refusal.accepted &&
          after_refusal.reservation_dropped==before_refusal.reservation_dropped &&
          after_refusal.inflight==before_refusal.inflight); // refusals never enter queue accounting
    // The invalid chronology diagnosis itself is retained, not repaired or hidden.
    c=context(e);p=packet(c);c.flags=KLVR_FIRE_PRODUCER_CHRONOLOGY_INVALID;
    CHECK(klvr_fire_trace_append_producer(e,&p,&c)==1);v=read(e);
    CHECK(v.data.producer.context.flags==KLVR_FIRE_PRODUCER_CHRONOLOGY_INVALID);
    // Arrival order differs from actual committed revision and accepted operation order.
    auto early=context(e);early.stage=KLVR_FIRE_PRODUCER_EARLY_INVALIDATE;
    early.attempted_mask=3;early.refs[2]={};early.final_policy_known_mask=early.final_policy_value_mask=0;
    early.refs[0]={tag(e,11,1,KL_OVRP_INPUT_OPERATION_RESET),KLVR_FIRE_REF_SUPPLIED};
    early.refs[1]={tag(e,12,1,KL_OVRP_INPUT_OPERATION_RESET),KLVR_FIRE_REF_SUPPLIED};early.primary=early.refs[1];
    auto early_p=packet(early,100);auto final=early;final.stage=KLVR_FIRE_PRODUCER_FINAL_PUBLISH;
    final.attempted_mask=15;final.refs[2]={tag(e,13,1,KL_OVRP_INPUT_OPERATION_UPDATE),KLVR_FIRE_REF_SUPPLIED};
    final.refs[3]={tag(e,14,1,KL_OVRP_INPUT_OPERATION_RESET),KLVR_FIRE_REF_SUPPLIED};final.primary=final.refs[3];
    auto final_p=packet(final,102);auto invalid=final;invalid.stage=KLVR_FIRE_PRODUCER_FINAL_INVALIDATE;
    auto invalid_p=packet(invalid,101);
    CHECK(klvr_fire_trace_append_producer(e,&final_p,&final)==1);
    CHECK(klvr_fire_trace_append_producer(e,&early_p,&early)==1);
    CHECK(klvr_fire_trace_append_producer(e,&invalid_p,&invalid)==1);
    auto a=read(e),b=read(e),d=read(e);CHECK(a.id<b.id && b.id<d.id);
    CHECK(a.data.producer.committed.packet_revision==102 && b.data.producer.committed.packet_revision==100 && d.data.producer.committed.packet_revision==101);
    CHECK(b.data.producer.context.refs[3].status==KLVR_FIRE_REF_ABSENT && b.data.producer.context.primary.tag.operation_sequence==12);
    CHECK(!b.data.producer.context.final_policy_known_mask && !b.data.producer.context.final_policy_value_mask);
    finish(e);
    // Old append delayed before its lease cannot migrate into the next epoch.
    CHECK(klvr_fire_trace_arm(&e));c=context(e);p=packet(c);int result=99;
    paused.store(0);resume.store(0);klvr_fire_trace_test_before_lease(delay);
    std::thread slow([&]{result=klvr_fire_trace_append_producer(e,&p,&c);});
    while(!paused.load())std::this_thread::yield();const uint64_t old=e;finish(old);CHECK(klvr_fire_trace_arm(&e));
    resume.store(1);slow.join();klvr_fire_trace_test_before_lease(nullptr);
    CHECK(result==0 && !status(e).reserved && !status(e).inflight);
    CHECK(klvr_fire_trace_append_producer(old,&p,&c)==0);
    CHECK(klvr_fire_trace_append_producer(e,&p,&c)==KLVR_FIRE_PRODUCER_REFUSED_REFERENCE);
    finish(e);
    // Once reserved, the old epoch cannot close/rearm until the packet is finished.
    CHECK(klvr_fire_trace_arm(&e));c=context(e);p=packet(c);paused.store(0);resume.store(0);
    klvr_fire_trace_test_after_producer_reserve(delay);
    std::thread accepted([&]{result=klvr_fire_trace_append_producer(e,&p,&c);});
    while(!paused.load())std::this_thread::yield();CHECK(klvr_fire_trace_stop(e));
    CHECK(status(e).inflight==1 && !status(e).quiescent);uint64_t next=0;
    CHECK(!klvr_fire_trace_close(e) && !klvr_fire_trace_arm(&next));
    resume.store(1);accepted.join();klvr_fire_trace_test_after_producer_reserve(nullptr);
    CHECK(result==1);v=read(e);CHECK(!std::memcmp(&v.data.producer.committed,&p,sizeof p));
    CHECK(status(e).drained);CHECK(klvr_fire_trace_close(e));
    before_p=p;before_c=c;CHECK(klvr_fire_trace_append_producer(e,&p,&c)==0);
    CHECK(!std::memcmp(&p,&before_p,sizeof p) && !std::memcmp(&c,&before_c,sizeof c));
    // Success means reserved only. Bounded contention/full loss stays truthful.
    CHECK(klvr_fire_trace_arm(&e));c=context(e);p=packet(c);klvr_fire_trace_test_hold_queue(1);
    CHECK(klvr_fire_trace_append_producer(e,&p,&c)==1);klvr_fire_trace_test_hold_queue(0);
    CHECK(status(e).dropped==0 && status(e).accepted==1);
    for(unsigned i=0;i<KLVR_FIRE_TRACE_CAPACITY+2;i++)CHECK(klvr_fire_trace_append_producer(e,&p,&c)==1);
    auto s=status(e);CHECK(s.accepted==KLVR_FIRE_TRACE_CAPACITY && s.dropped==3 && s.reserved==KLVR_FIRE_TRACE_CAPACITY+3 && !s.inflight);
    finish(e);
    // Stop is a privacy/duration boundary even while reader/queue is unavailable.
    CHECK(klvr_fire_trace_arm(&e));c=context(e);p=packet(c);
    klvr_fire_trace_test_hold_queue(1);
    CHECK(klvr_fire_trace_stop(e));CHECK(klvr_fire_trace_stop(e));
    CHECK(klvr_fire_trace_append_producer(e,&p,&c)==KLVR_FIRE_PRODUCER_NOT_RESERVED);
    CHECK(!klvr_fire_trace_reserve(e).epoch);
    klvr_fire_trace_test_hold_queue(0);
    CHECK(status(e).drained && !status(e).reserved);CHECK(klvr_fire_trace_close(e));
    CHECK(!klvr_fire_trace_stop(e));const uint64_t stopped=e;CHECK(klvr_fire_trace_arm(&e));
    klvr_fire_trace_test_hold_queue(1);CHECK(!klvr_fire_trace_stop(stopped));
    klvr_fire_trace_test_hold_queue(0);CHECK(status(e).active);finish(e);
    // Transport rejects UINT64_MAX tags: native epochs must never issue it.
    klvr_fire_trace_test_seed_epoch(UINT64_MAX-2);CHECK(klvr_fire_trace_arm(&e));
    CHECK(e==UINT64_MAX-1);c=context(e);p=packet(c);
    CHECK(klvr_fire_trace_append_producer(e,&p,&c)==1);v=read(e);
    CHECK(v.epoch==UINT64_MAX-1);finish(e);next=123;
    CHECK(!klvr_fire_trace_arm(&next) && next==123);
    klvr_fire_trace_test_seed_epoch(UINT64_MAX-1);CHECK(!klvr_fire_trace_arm(&next));
    klvr_fire_trace_test_seed_epoch(UINT64_MAX);CHECK(!klvr_fire_trace_arm(&next));
    std::printf("%u producer checks; no game/device/transport execution.\n",checks);
}
