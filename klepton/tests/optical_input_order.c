// Force reader interleavings between the actual native publication calls used
// by the Swift frontend. Device mode is selected; no game or headset is run.
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include "../runtime/xr/kl_ovrp.c"
#include "../runtime/xr/kl_hand_frame.h"
#include "../runtime/openvr/src/klvr_platform.h"
const char *kl_driver_target_name(void) { return "alyx"; }
void kl_xash_console_cmd(const char *command) { (void)command; }
static unsigned checks,failures;
#define CHECK(ok,why) do {checks++;if(!(ok)){failures++;fprintf(stderr,"FAIL: %s\n",why);}}while(0)
static void released(int hand,const char *why) {
    klvr_controller c;klvr_plat_controller(hand,&c);
    CHECK(!(c.buttons & ~KLVR_BTN_OPTICAL_FIRE_MODE) && c.trigger==0 && c.grip==0 && c.stick[0]==0 && c.stick[1]==0,why);
}
int main(void) {
    setenv("KLVR_HOST","0",1);unsetenv("KL_OVRP_POKE");unsetenv("KLVR_TRACE_POSE");g_poke_n=0;
    float joints[26*7]={0};joints[13]=1;
    for (int hand=0;hand<2;hand++) {
        kl_hand_frame_reset(hand);
        kl_ovrp_set_hand_motion(hand,0,1,0,0,0,0,1,0,0,0,0,0,0);
        const uint32_t neutral=KL_OVRP_RAW_OPTICAL_FIRE_MODE;
        const uint32_t bits=(hand?KL_OVRP_RAW_A:KL_OVRP_RAW_X)|neutral|KL_OVRP_RAW_OPTICAL_FIRE;
        kl_ovrp_set_controller_input(hand,bits,0,1,1,0.5f,-0.5f);
        double now=klvr_plat_now();
        kl_hand_frame_publish(hand,now,2,joints);
        klvr_controller c;klvr_plat_controller(hand,&c);
        CHECK(c.connected && c.grip==1 && c.trigger==1,"established optical press fixture");
        // A suspended frontend has left its last controls behind. The optical
        // age gate already releases them, without changing the input packet.
        kl_hand_frame_publish(hand,now-1,2,joints);
        released(hand,"stale pose gates held controls");
        now=klvr_plat_now();
        #if BASELINE_OPTICAL_ORDER
        kl_hand_frame_publish(hand,now,2,joints);
        released(hand,"freshness must not revive controls before the new neutral input arrives");
        kl_ovrp_set_controller_input(hand,neutral,0,0,0,0,0);
        #else
        kl_ovrp_set_controller_input(hand,neutral,0,0,0,0,0);
        released(hand,"neutral publication during stale tracking cannot press anything");
        kl_hand_frame_publish(hand,now,2,joints);
        #endif
        released(hand,"completed neutral recovery releases all controls");
        klvr_plat_controller(hand,&c);CHECK(c.connected,"completed recovery reconnects the hand");
        // Explicit tracking loss must keep its early invalidation. Fresh poses
        // commit last; invalid poses must never be renewed by a later write.
        kl_ovrp_set_controller_input(hand,bits,0,1,1,0.5f,-0.5f);
        kl_hand_frame_publish(hand,klvr_plat_now(),0,NULL);
        released(hand,"explicit loss gates controls before their release packet arrives");
        kl_ovrp_set_controller_input(hand,neutral,0,0,0,0,0);
        released(hand,"completed loss remains released");
    }
    printf("%u optical handoff checks; %u failures. Actual native reader, forced publication interleaving.\n",checks,failures);
    return failures?1:0;
}
