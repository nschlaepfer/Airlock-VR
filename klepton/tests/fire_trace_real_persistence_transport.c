// Host fixture only: the production transport/platform use the existing fixed
// clock and synthetic tracking adapters. Pause AFTER the actual transport
// mutation to exercise the real Swift producer fence; never fake a packet.
#define kl_ovrp_set_controller_input_traced real_fire_actual_publish
#define kl_ovrp_invalidate_optical_fire_traced real_fire_actual_invalidate
#include "fire_trace_transport_adapter.c"
#undef kl_ovrp_set_controller_input_traced
#undef kl_ovrp_invalidate_optical_fire_traced
#include "fire_trace_real_persistence.h"
static void (*commit_hook)(void);
static unsigned transport_calls;
void real_fire_commit_hook(void (*hook)(void)){commit_hook=hook;}
unsigned real_fire_transport_calls(void){return transport_calls;}
void real_fire_packet(int hand,kl_ovrp_input_packet *out){kl_ovrp_input_snapshot snapshot={0};if(out && hand>=0 && hand<2){(void)kl_ovrp_controller_input_snapshot(hand,&snapshot);*out=snapshot.published;}}
int kl_ovrp_set_controller_input_traced(int hand,uint32_t buttons,uint32_t touches,
 float trigger,float grip,float x,float y,const kl_ovrp_input_operation_tag *tag,kl_ovrp_input_packet *out){
 ++transport_calls;int ok=real_fire_actual_publish(hand,buttons,touches,trigger,grip,x,y,tag,out);
 if(commit_hook)commit_hook();return ok;
}
int kl_ovrp_invalidate_optical_fire_traced(int hand,const kl_ovrp_input_operation_tag *tag,kl_ovrp_input_packet *out){
 ++transport_calls;int ok=real_fire_actual_invalidate(hand,tag,out);
 if(commit_hook)commit_hook();return ok;
}
void real_fire_direct_publish(int hand,uint32_t buttons,uint32_t touches,float trigger,float grip,float x,float y){
 real_fire_actual_publish(hand,buttons,touches,trigger,grip,x,y,0,0);
}
