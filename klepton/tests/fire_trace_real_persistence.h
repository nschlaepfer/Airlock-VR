#define KLVR_FIRE_TRACE_TESTING 1
#include "../runtime/openvr/src/klvr_fire_trace.h"
#include "../runtime/openvr/src/klvr_fire_build.h"
int real_fire_setup(const char *manifest);
int real_fire_tick(double now,int weapon);
int real_fire_query(int hand,int *active,int *state,int *changed);
void real_fire_commit_hook(void (*hook)(void));
unsigned real_fire_transport_calls(void);
void real_fire_packet(int hand,kl_ovrp_input_packet *packet);
void real_fire_direct_publish(int hand,uint32_t buttons,uint32_t touches,float trigger,float grip,float x,float y);
