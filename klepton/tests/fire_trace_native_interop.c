#include "fire_trace_native_interop.h"
#include <string.h>
// C ABI fixtures only; never linked into an application or real OVR transport.
static kl_ovrp_input_packet packets[2];
static unsigned calls,kinds[128],tagged[128],corrupt;
static void (*hook)(void);
void fire_native_test_reset(void) {memset(packets,0,sizeof packets);calls=corrupt=0;hook=0;}
unsigned fire_native_test_calls(void) {return calls;}
unsigned fire_native_test_kind(unsigned i) {return i<128?kinds[i]:0;}
unsigned fire_native_test_tagged(unsigned i) {return i<128?tagged[i]:0;}
void fire_native_test_packet(int hand,kl_ovrp_input_packet *out) {if(hand>=0 && hand<2 && out)*out=packets[hand];}
void fire_native_test_hook(void (*h)(void)) {hook=h;}
void fire_native_test_corrupt_next_tag(void) {corrupt=1;}
static int commit(int hand,unsigned kind,const kl_ovrp_input_operation_tag *tag,kl_ovrp_input_packet *out) {
    unsigned n=calls++;if(n<128){kinds[n]=kind;tagged[n]=tag!=0;}
    if(hand<0 || hand>1)return 0;
    kl_ovrp_input_packet *p=&packets[hand];p->hand=(uint32_t)hand;p->packet_revision++;
    p->mutation_kind=kind;p->provenance_flags=KL_OVRP_INPUT_REVISION_AVAILABLE|KL_OVRP_INPUT_EDGE_REVISION_AVAILABLE;
    p->publication_tag=tag?*tag:(kl_ovrp_input_operation_tag){0};
    p->publication_tag_status=tag?KL_OVRP_INPUT_TAG_SUPPLIED:KL_OVRP_INPUT_TAG_ABSENT;
    if(corrupt && tag){p->publication_tag.operation_sequence++;corrupt=0;}
    if(kind==KL_OVRP_INPUT_MUTATION_PUBLISH) {
        p->fire_press_sequence++;p->edge_origin_revision=p->packet_revision;
        p->edge_origin_tag=p->publication_tag;p->edge_tag_status=p->publication_tag_status;
    }
    const uint64_t bits=kind==KL_OVRP_INPUT_MUTATION_INVALIDATE?0x7ff8000012345678ull:0x3ff0123456789abcull;
    memcpy(&p->fire_press_time,&bits,8);
    if(out)memcpy(out,p,sizeof *out);
    if(hook)hook();return 1;
}
int kl_ovrp_set_controller_input_traced(int hand,uint32_t buttons,uint32_t touches,
    float trigger,float grip,float x,float y,const kl_ovrp_input_operation_tag *tag,kl_ovrp_input_packet *out) {
    if(hand>=0 && hand<2) {
        packets[hand].controls=(kl_ovrp_input_controls){buttons,touches,0x12345678u,trigger,grip,x,y};
    }
    return commit(hand,KL_OVRP_INPUT_MUTATION_PUBLISH,tag,out);
}
int kl_ovrp_invalidate_optical_fire_traced(int hand,const kl_ovrp_input_operation_tag *tag,kl_ovrp_input_packet *out) {
    if(hand>=0 && hand<2)packets[hand].controls.buttons &= ~(1u<<23);
    return commit(hand,KL_OVRP_INPUT_MUTATION_INVALIDATE,tag,out);
}
void fire_native_test_event(unsigned kind,klvr_fire_trace_event *e) {
    memset(e,0,sizeof *e);e->schema=KLVR_FIRE_TRACE_SCHEMA;e->bytes=sizeof *e;e->kind=kind;
    e->flags=KLVR_FIRE_TRACE_NO_COMPLETE_IDENTITY;e->epoch=8;e->id=9;e->config_generation=10;
    if(kind==KLVR_FIRE_TRACE_EVALUATION) {
        e->data.evaluation.now_bits=0x7ff8000012345678ull;e->data.evaluation.runtime_token=4;
        e->data.evaluation.hand[1].sampled.input_provenance.packet_revision=UINT64_MAX-1;
        e->data.evaluation.hand[1].pending_after.supplied_tag.operation_sequence=UINT64_MAX-2;
        e->data.evaluation.cache[2].update_time_bits=0x8000000000000000ull;
    } else if(kind==KLVR_FIRE_TRACE_QUERY) {
        e->data.query.evaluation_epoch=7;e->data.query.evaluation_id=UINT64_MAX-3;
        e->data.query.update_time_bits=0x80000000u;e->data.query.restriction_kind=3;
    } else if(kind==KLVR_FIRE_TRACE_CONFIG) {
        klvr_fire_trace_config *c=&e->data.config;c->schema=KLVR_FIRE_TRACE_SCHEMA;c->bytes=sizeof *c;
        c->flags=KLVR_FIRE_TRACE_NO_COMPLETE_IDENTITY;c->generation=10;c->binding_count=1;c->binding_total=1;
        c->bindings[0].sampled_bits[2]=0x7fc54321u;c->last_evaluation_epoch=8;c->last_evaluation_id=7;c->last_evaluation_reference_status=2;
        c->runtime_initialized=1;c->identity.schema=KLVR_FIRE_IDENTITY_SCHEMA;c->identity.bytes=sizeof c->identity;
        c->identity.status=KLVR_FIRE_IDENTITY_READY;c->identity.flags=KLVR_FIRE_IDENTITY_MANIFEST_HASH|KLVR_FIRE_IDENTITY_BINDING_NONE|KLVR_FIRE_IDENTITY_ROUTES_HASH;
        c->identity.generation=10;c->identity.manifest_bytes=UINT64_MAX-1;
        for(unsigned i=0;i<32;i++){c->identity.manifest_sha256[i]=(uint8_t)i;c->identity.static_fire_routes_sha256[i]=(uint8_t)(255-i);}
    }
}
// Identity/order internals are independently tested by their owner. This stub
// only verifies the Swift facade calls the real ABI and handles its reserved ID.
uint64_t klvr_input_fire_trace_snapshot(uint64_t epoch) {
    klvr_fire_trace_ticket t=klvr_fire_trace_reserve(epoch);if(!t.epoch)return 0;
    klvr_fire_trace_event e;fire_native_test_event(KLVR_FIRE_TRACE_CONFIG,&e);
    e.data.config.last_evaluation_epoch=epoch;klvr_fire_trace_finish(t,&e);return t.id;
}
