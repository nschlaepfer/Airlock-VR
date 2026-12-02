// Execute the frontend's native publication sequence with deterministic
// synthetic controls. The ARKit frontend and game are not run on the Mac.
#include <stdio.h>
#include <stdlib.h>
#include "../runtime/xr/kl_ovrp.c"
#include "../runtime/xr/kl_hand_frame.h"
#include "../runtime/openvr/src/klvr_platform.h"
const char *kl_driver_target_name(void){return "alyx";}
void kl_xash_console_cmd(const char *command){(void)command;}
static float joints[26*7];
static void pose(int hand,int known) {
    kl_ovrp_set_hand_motion_context_at(hand,klvr_plat_now(),1,known,
        0,1,-.3f,0,0,0,1,known?2:0,0,0,0,0,0);
}
static void emit(int mode,int hand,int kind,int stage) {
    klvr_controller c;klvr_tracked h;
    klvr_plat_controller(hand,&c);klvr_plat_hand(hand,klvr_plat_now(),&h);
    printf("%d %d %d %d %d %u %.4f %.4f %d %d ",mode,hand,kind,stage,c.connected,c.buttons,c.trigger,c.grip,h.valid,h.motion_known);
#ifndef LEGACY_HAND_INTERRUPTION
    printf("%d %llu\n",c.optical_source,(unsigned long long)c.optical_interruption);
#else
    printf("0 0\n");
#endif
}
int main(void) {
    setenv("KLVR_HOST","0",1);unsetenv("KL_OVRP_POKE");unsetenv("KLVR_TRACE_POSE");g_poke_n=0;joints[13]=1;
    for(int mode=0;mode<2;mode++)for(int hand=0;hand<2;hand++)for(int kind=0;kind<5;kind++) {
        kl_hand_frame_reset(hand);
        const uint32_t neutral=mode?KL_OVRP_RAW_OPTICAL_FIRE_MODE:0;
        uint32_t held=neutral;float trigger=0,grip=0;
        switch(kind) {
        case 0:grip=1;held|=hand?KL_OVRP_RAW_RHAND_TRIGGER:KL_OVRP_RAW_LHAND_TRIGGER;break;
        case 1:if(mode)held|=KL_OVRP_RAW_OPTICAL_FIRE;else {trigger=1;held|=hand?KL_OVRP_RAW_RINDEX_TRIGGER:KL_OVRP_RAW_LINDEX_TRIGGER;}break;
        case 2:held|=hand?KL_OVRP_RAW_B:KL_OVRP_RAW_Y;break;
        case 3:held|=hand?KL_OVRP_RAW_A:KL_OVRP_RAW_X;break;
        default:held|=hand?KL_OVRP_RAW_RTHUMBSTICK:KL_OVRP_RAW_LTHUMBSTICK;break;
        }
        pose(hand,1);kl_ovrp_set_controller_input(hand,neutral,0,0,0,0,0);
        kl_hand_frame_publish(hand,klvr_plat_now(),2,joints);emit(mode,hand,kind,0);
        kl_ovrp_set_controller_input(hand,held,0,trigger,grip,0,0);emit(mode,hand,kind,1);
        // The frontend publishes loss before neutral controls, then reopens
        // optical tracking only after publishing recovered neutral controls.
        kl_hand_frame_publish(hand,klvr_plat_now(),0,NULL);
        pose(hand,0);kl_ovrp_set_controller_input(hand,neutral,0,0,0,0,0);emit(mode,hand,kind,2);
        kl_hand_frame_publish(hand,klvr_plat_now(),0,NULL);emit(mode,hand,kind,3);
        kl_ovrp_set_controller_input(hand,neutral,0,0,0,0,0);emit(mode,hand,kind,4);
        pose(hand,1);kl_hand_frame_publish(hand,klvr_plat_now(),2,joints);emit(mode,hand,kind,5);
        pose(hand,1);kl_ovrp_set_controller_input(hand,held,0,trigger,grip,0,0);emit(mode,hand,kind,6);
        kl_ovrp_set_controller_input(hand,neutral,0,0,0,0,0);emit(mode,hand,kind,7);
    }
    return 0;
}
