// Real native optical transport and grip convention, with a control frame
// pinned before the renderer publishes newer joints and their own reference.
#include <stdio.h>
#include <stdlib.h>
#include <math.h>
#include "../runtime/xr/kl_ovrp.c"
#include "../runtime/xr/kl_hand_frame.h"
#include "../runtime/openvr/src/klvr_platform.h"
const char *kl_driver_target_name(void){return "alyx";}
void kl_xash_console_cmd(const char *command){(void)command;}
static unsigned checks,failures;
#define CHECK(c,why) do {checks++;if(!(c)){failures++;fprintf(stderr,"FAIL: %s\n",why);}}while(0)
int main(void){setenv("KLVR_HOST","0",1);setenv("KL_XR_GRIP_PITCH","37",1);unsetenv("KL_OVRP_POKE");g_poke_n=0;
 for(int hand=0;hand<2;hand++){
  __atomic_store_n(&g_frame_latched,0,__ATOMIC_RELEASE);kl_ovrp_reset_hand_motion_history(hand);kl_hand_frame_reset(hand);
  double time=klvr_plat_now()+0.006;
  kl_ovrp_set_hand_motion_context_at(hand,time,7,1,0,1.2f,-0.4f,0,0,0,1,0,0,0,0,0,0);kl_ovrp_frame_latch();
  kl_ovrp_set_hand_motion_context_at(hand,time+0.01,7,1,0.02f,1.2f,-0.4f,0,0,0,1,0,0,0,0,0,0);
  float joints[26*7]={0};joints[7]=0.02f;joints[8]=1.2f;joints[9]=-0.4f;joints[13]=1;
  float reference[7]={0.05f,1.2f,-0.4f,0,0,0,2};
  kl_hand_frame_publish_reference(hand,time+0.01,2,2,joints,reference);
  klvr_hand_skeleton skeleton;CHECK(klvr_plat_hand_skeleton(hand,time,&skeleton)==1,"current optical sample readable");
  CHECK(skeleton.has_grip_reference&&skeleton.time==time+0.01,"reference belongs to the joint packet timestamp");
  CHECK(skeleton.grip_reference.p[0]==0.05f&&skeleton.joint[1].p[0]==0.02f,"unfiltered reference is paired with its own joints");
  CHECK(fabsf(skeleton.grip_reference.q[0]-sinf(37*3.14159265f/360))<0.00001f&&fabsf(skeleton.grip_reference.q[3]-cosf(37*3.14159265f/360))<0.00001f,"reference converts from frontend grip to OpenXR convention");
  klvr_tracked control;klvr_plat_hand(hand,time,&control);
  CHECK(control.valid&&control.pose.p[0]==0,"reference publication cannot replace pinned control placement");
  CHECK(fabsf(control.pose.q[0]-skeleton.grip_reference.q[0])<0.00001f&&fabsf(control.pose.q[3]-skeleton.grip_reference.q[3])<0.00001f,"control/reference share the same grip-pitch conversion");
  reference[0]=0.20f;joints[7]=0.17f;kl_hand_frame_publish_reference(hand,time+0.02,2,0,joints,reference);
  CHECK(klvr_plat_hand_skeleton(hand,time,&skeleton)==1&&skeleton.tracked==0&&skeleton.has_grip_reference,"inferred wrist retains paired reference without claiming tracking confidence");
  CHECK(skeleton.grip_reference.p[0]==0.20f&&skeleton.joint[1].p[0]==0.17f,"subsequent packet contains both updated values");
  klvr_plat_hand(hand,time,&control);CHECK(control.valid&&control.pose.p[0]==0,"second joint packet still cannot move the pinned control");
  reference[6]=NAN;kl_hand_frame_publish_reference(hand,time,2,2,joints,reference);
  CHECK(klvr_plat_hand_skeleton(hand,time,&skeleton)==-1,"invalid supplied reference invalidates optical tracking");
  klvr_plat_hand(hand,time,&control);CHECK(!control.valid,"invalid optical reference cannot ride through old controller grace");
  kl_hand_frame_publish_confidence(hand,time,2,2,joints);
  CHECK(klvr_plat_hand_skeleton(hand,time,&skeleton)==1&&!skeleton.has_grip_reference,"legacy publication never inherits a reference");
  kl_hand_frame_publish(hand,time,0,NULL);CHECK(klvr_plat_hand_skeleton(hand,time,&skeleton)==-1&&!skeleton.has_grip_reference,"explicit loss clears reference");
  kl_hand_frame_reset(hand);CHECK(klvr_plat_hand_skeleton(hand,time,&skeleton)==0&&!skeleton.has_grip_reference,"reset clears optical source and reference together");
 }
 printf("%u native joint/reference transport checks; %u failures. No device execution.\n",checks,failures);return failures?1:0;}
