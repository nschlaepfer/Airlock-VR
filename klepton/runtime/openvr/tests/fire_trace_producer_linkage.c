#include "klvr_fire_trace.h"
#include "../../xr/kl_ovrp.h"
// C linkage smoke stub only. The producer fixture never invokes real transport.
int kl_ovrp_set_controller_input_traced(int hand,uint32_t buttons,uint32_t touches,
    float trigger,float grip,float x,float y,const kl_ovrp_input_operation_tag *tag,
    kl_ovrp_input_packet *packet) {
    (void)hand;(void)buttons;(void)touches;(void)trigger;(void)grip;
    (void)x;(void)y;(void)tag;(void)packet;return 73;
}
