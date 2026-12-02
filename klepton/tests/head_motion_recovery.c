// Native head derivative/latch behavior. Scripted poses, no ARKit/game run.
#include <stdio.h>
#include <stdlib.h>
#include <math.h>
#ifndef KLOVRP_TEST_SOURCE
#define KLOVRP_TEST_SOURCE "../runtime/xr/kl_ovrp.c"
#endif
#include KLOVRP_TEST_SOURCE
#include "../runtime/openvr/src/klvr_platform.h"
#ifdef HEAD_RESET_BASELINE
// The old frontend had no reset operation on loss/recenter.
static void kl_ovrp_reset_head_motion_history(void) {}
#endif
const char *kl_driver_target_name(void) {return "alyx";}
void kl_xash_console_cmd(const char *command) {(void)command;}
const char *kl_addr_image(const void *addr,size_t *offset) {(void)addr;if(offset)*offset=0;return NULL;}
static unsigned checks,failures;
#define CHECK(c,why) do {checks++;if(!(c)){failures++;if(failures<20)fprintf(stderr,"FAIL: %s\n",why);}}while(0)
static void pose(double t,float x,float yaw) {
 kl_ovrp_set_head_pose_time(t);kl_ovrp_set_head_pose(x,1.6f,-0.2f,0,sinf(yaw/2),0,cosf(yaw/2));
}
static void unknown(const char *why) {
 float v[3],w[3];int known=kl_ovrp_head_motion(v,w);
 CHECK(!known,why);CHECK(v[0]==0&&v[1]==0&&v[2]==0&&w[0]==0&&w[1]==0&&w[2]==0,"unknown head motion contains no residual derivative");
}
int main(void) {
 setenv("KLVR_HOST","0",1);setenv("KL_OVRP_DERIVE_VELOCITY","1",1);
 const double gaps[]={0.011,0.025,0.1,0.4,0.75};
 for(unsigned g=0;g<sizeof gaps/sizeof *gaps;g++)for(int rotation=0;rotation<2;rotation++)for(int sign=-1;sign<=1;sign+=2) {
  __atomic_store_n(&g_frame_latched,0,__ATOMIC_RELEASE);g_head_hist.have=0;
  double base=100+checks;float v[3],w[3];pose(base,0,0);pose(base+0.01f,0.01f,0.005f);
  CHECK(kl_ovrp_head_motion(v,w)&&fabsf(v[0]-1)<0.0001f&&fabsf(w[1]-0.5f)<0.0001f,"consecutive physical samples retain their derivative");
  float before[3];kl_ovrp_get_head_pose(before,before+1,before+2,NULL,NULL,NULL,NULL);
  kl_ovrp_reset_head_motion_history();unknown("loss immediately revokes live velocity");
  float held[3];kl_ovrp_get_head_pose(held,held+1,held+2,NULL,NULL,NULL,NULL);
  CHECK(held[0]==before[0]&&held[1]==before[1]&&held[2]==before[2],"reset preserves held pose rather than moving it to origin");
  kl_ovrp_reset_head_motion_history();unknown("repeated loss reset remains unknown");
  double resume=base+0.01+gaps[g];float x=rotation?0.01f:sign*2.f,yaw=rotation?sign*1.2f:0.005f;
  pose(resume,x,yaw);unknown("first recovered sample cannot treat origin change as physical movement");
  klvr_tracked h;klvr_plat_head(resume,&h);
  CHECK(h.valid&&!h.motion_known&&fabsf(h.pose.p[0]-x)<0.00001f,"native OpenVR adapter carries unknown motion with recovered pose");
  pose(resume+0.01,x+0.002f,yaw+0.003f);
  CHECK(kl_ovrp_head_motion(v,w)&&fabsf(v[0]-0.2f)<0.0001f&&fabsf(w[1]-0.3f)<0.0001f,"second recovered sample measures only new-frame movement");
 }
 // Reset must not mutate a sample already given to an in-flight guest frame.
 __atomic_store_n(&g_frame_latched,0,__ATOMIC_RELEASE);g_head_hist.have=0;
 pose(1000,0,0);pose(1000.01,0.01f,0);kl_ovrp_frame_latch();
 kl_ovrp_reset_head_motion_history();float v[3];
 CHECK(kl_ovrp_head_motion(v,NULL)&&fabsf(v[0]-1)<0.0001f,"current guest frame retains coherent pinned derivative");
 kl_ovrp_frame_latch();unknown("next guest frame sees held pose with unknown velocity");
 pose(1000.03,3,1);kl_ovrp_frame_latch();unknown("first new-origin frame cannot inherit old velocity");
 pose(1000.04,3.002f,1);kl_ovrp_frame_latch();
 CHECK(kl_ovrp_head_motion(v,NULL)&&fabsf(v[0]-0.2f)<0.0001f,"normal latching resumes measured motion");
 // OVR render and physics steps likewise pin the sample they were given.
 __atomic_store_n(&g_frame_latched,0,__ATOMIC_RELEASE);g_head_hist.have=0;
 pose(2000,0,0);pose(2000.01,0.01f,0);klovrp_Update2(KLOVRP_STEP_RENDER,1,0);
 kl_ovrp_reset_head_motion_history();klovrp_Update2(0,1,0);
 klovrp_pose render=klovrp_locked_read(&g_step_head[0],&g_step_mu),physics=klovrp_locked_read(&g_step_head[1],&g_step_mu);
 CHECK(render.motion_valid&&!physics.motion_valid&&physics.px==render.px,"step copies preserve their own coherent known/unknown samples");
 printf("%u head-recovery checks; %u failures. Native scripted transport only.\n",checks,failures);
 return failures?1:0;
}
