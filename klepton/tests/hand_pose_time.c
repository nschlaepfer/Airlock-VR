// Actual native pose transport/prediction, with independent hand/display clocks.
// No headset or game execution. Historical tracking is not simulated as measured.
#include <stdio.h>
#include <stdlib.h>
#include <math.h>
#include <pthread.h>
#include <stdatomic.h>
#include "../runtime/xr/kl_ovrp.c"
#include "../runtime/xr/kl_hand_frame.h"
#include "../runtime/openvr/src/klvr_platform.h"
const char *kl_driver_target_name(void) {return "alyx";}
void kl_xash_console_cmd(const char *command) {(void)command;}
// The step API's optional caller logger has no guest image in this host test.
const char *kl_addr_image(const void *addr,size_t *offset) {(void)addr;if(offset)*offset=0;return NULL;}
static unsigned checks,failures;
#define CHECK(c,why) do {checks++;if(!(c)){failures++;if(failures<15)fprintf(stderr,"FAIL: %s\n",why);}}while(0)
static void publish(int hand,double when,float position,float velocity,float angular) {
 kl_ovrp_set_hand_motion_at(hand,when,position,1.2f,-0.4f,0,0,0,1,velocity,0,0,0,angular,0);
}
static void fresh(int hand) {float joints[26*7]={0};joints[13]=1;kl_hand_frame_publish(hand,klvr_plat_now(),2,joints);}
static klovrp_pose pattern(int phase) {
 float v=phase?2:1;klovrp_pose p={v,v+1,v+2,0,0,0,1,v*3,v*4,v*5,v*6,v*7,v*8,phase};p.sample_time=100+phase;return p;
}
static int same(klovrp_pose a,klovrp_pose b) {
 return a.px==b.px&&a.py==b.py&&a.pz==b.pz&&a.qx==b.qx&&a.qy==b.qy&&a.qz==b.qz&&a.qw==b.qw
  &&a.vx==b.vx&&a.vy==b.vy&&a.vz==b.vz&&a.avx==b.avx&&a.avy==b.avy&&a.avz==b.avz
  &&a.motion_valid==b.motion_valid&&a.sample_time==b.sample_time;
}
static atomic_int start,ready;
static void rendezvous(void) {atomic_fetch_add(&ready,1);while(!atomic_load(&start))sched_yield();}
static void *writer(void *unused) {
 (void)unused;rendezvous();
 for(int i=0;i<300000;i++){klovrp_pose p=pattern(i&1);klovrp_pose_write(&g_hand_pose[0],&p);}
 return NULL;
}
struct read_result {unsigned reads,mixed;};
static void *reader(void *opaque) {
 struct read_result *r=opaque;klovrp_pose a=pattern(0),b=pattern(1);rendezvous();
 for(int i=0;i<150000;i++){klovrp_pose p=klovrp_hand(0);r->reads++;if(!same(p,a)&&!same(p,b))r->mixed++;}
 return NULL;
}
static void *latcher(void *unused) {
 (void)unused;rendezvous();for(int i=0;i<30000;i++)kl_ovrp_frame_latch();return NULL;
}
static void stress(int pinned) {
 __atomic_store_n(&g_frame_latched,0,__ATOMIC_RELEASE);klovrp_pose p=pattern(0);klovrp_pose_write(&g_hand_pose[0],&p);
 if(pinned)kl_ovrp_frame_latch();
 atomic_store(&start,0);atomic_store(&ready,0);pthread_t w,rs[3],l;struct read_result result[3]={{0}};
 CHECK(pthread_create(&w,NULL,writer,NULL)==0,"stress writer started");
 for(int i=0;i<3;i++)CHECK(pthread_create(&rs[i],NULL,reader,&result[i])==0,"stress reader started");
 if(pinned)CHECK(pthread_create(&l,NULL,latcher,NULL)==0,"stress latcher started");
 while(atomic_load(&ready)!=(pinned?5:4))sched_yield();atomic_store(&start,1);pthread_join(w,NULL);
 if(pinned)pthread_join(l,NULL);
 unsigned reads=0,mixed=0;for(int i=0;i<3;i++){pthread_join(rs[i],NULL);reads+=result[i].reads;mixed+=result[i].mixed;}
 printf("%s concurrent pose/time/validity: %u reads, %u mixed packets\n",pinned?"pinned":"live",reads,mixed);
 CHECK(mixed==0,"concurrent reads preserve one pose/time/motion-valid packet");
}
int main(void) {
 setenv("KLVR_HOST","0",1);setenv("KL_XR_GRIP_PITCH","0",1);unsetenv("KL_OVRP_POKE");g_poke_n=0;
 double base=klvr_plat_now()+0.008;
 for(int hand=0;hand<2;hand++)for(int gap=0;gap<3;gap++)for(int speed=0;speed<3;speed++)for(int sign=-1;sign<=1;sign+=2) {
  float v=sign*(speed==0?0.2f:speed==1?1:3),w=sign*0.7f;
  double display=base+(gap==0?0:gap==1?0.008:0.020);kl_ovrp_set_predicted_display_time(display);fresh(hand);publish(hand,base,0.1f,v,w);
  for(int sample=0;sample<3;sample++) {
   double t=base+(sample==0?0:sample==1?0.01:-0.01);klvr_tracked p;klvr_plat_hand(hand,t,&p);float dt=sample==2 ? 0:(float)(t-base);
   CHECK(p.valid&&p.motion_known==(sample!=2),"missing earlier history freezes the first sample with unknown motion");
   CHECK(fabsf(p.pose.p[0]-(0.1f+v*dt))<0.00001f,"prediction uses hand target time independently of display target");
   CHECK(fabsf(p.pose.q[1]-sinf(w*dt/2))<0.00001f&&fabsf(p.pose.q[3]-cosf(w*dt/2))<0.00001f,"angular prediction uses the same hand target time");
  }
 }
 for(int hand=0;hand<2;hand++) {
  double stamp;int known;float p[3];fresh(hand);
  publish(hand,base,0.1f,1,0);kl_ovrp_frame_latch();
  publish(hand,base+0.01,0.11f,2,0);kl_ovrp_set_predicted_display_time(base+0.05);
  CHECK(kl_ovrp_hand_motion_sample(hand,p,NULL,NULL,NULL,&stamp,&known)&&p[0]==0.1f&&stamp==base&&known,"frame latch retains pose time and motion state together");
  klvr_tracked pose;klvr_plat_hand(hand,base,&pose);
  CHECK(pose.valid&&fabsf(pose.pose.p[0]-0.1f)<0.00001f,"live display and pose updates cannot move a pinned sample at its own time");
  kl_ovrp_frame_latch();
  CHECK(kl_ovrp_hand_motion_sample(hand,p,NULL,NULL,NULL,&stamp,&known)&&p[0]==0.11f&&stamp==base+0.01,"next frame adopts the new pose and its own time");
  // Pose-only publisher clears timed metadata. After a long derivative gap,
  // pin an unknown-motion sample, then publish valid live motion behind it.
  g_hand_hist[hand].have=0;kl_ovrp_set_hand_pose(hand,5,1.2f,-0.4f,0,0,0,1);kl_ovrp_frame_latch();
  publish(hand,base+0.02,6,2,0);
  CHECK(kl_ovrp_hand_motion_sample(hand,p,NULL,NULL,NULL,&stamp,&known)&&p[0]==5&&stamp==0&&!known,"untimed unknown-motion sample remains coherent while live source changes");
  CHECK(!kl_ovrp_hand_motion_known(hand),"legacy motion-known query agrees with pinned pose");
  __atomic_store_n(&g_frame_latched,0,__ATOMIC_RELEASE);
  kl_ovrp_set_hand_motion(hand,0.1f,1.2f,-0.4f,0,0,0,1,1,0,0,0,0,0);kl_ovrp_set_predicted_display_time(base+0.02);
  CHECK(kl_ovrp_hand_motion_sample(hand,p,NULL,NULL,NULL,&stamp,&known)&&stamp==0&&known,"untimed measured publisher clears prior timed metadata");
  klvr_plat_hand(hand,base+0.03,&pose);
  CHECK(pose.valid&&fabsf(pose.pose.p[0]-0.11f)<0.00001f,"legacy publisher retains display-time fallback");
  for(int invalid=0;invalid<4;invalid++) {
   double t=invalid==0?NAN:invalid==1?INFINITY:invalid==2?-1:0;
   publish(hand,t,9,8,0);klvr_plat_hand(hand,base,&pose);
   CHECK(!pose.valid&&!pose.motion_known,"invalid timed publication cannot use controller grace or legacy fallback");
  }
  publish(hand,base+0.04,2,0,0);fresh(hand);klvr_plat_hand(hand,base+0.04,&pose);
  CHECK(pose.valid&&pose.pose.p[0]==2,"valid neutral-motion sample recovers without the invalid sample's motion");
  publish(hand,base+0.04,3,0,0);klvr_plat_hand(hand,base+0.04,&pose);
  CHECK(pose.valid&&pose.pose.p[0]==3,"same-time correction uses its current pose");
  kl_hand_frame_publish(hand,klvr_plat_now(),0,NULL);klvr_plat_hand(hand,base+0.04,&pose);
  CHECK(!pose.valid,"optical tracking loss still overrides timed pose and grace");fresh(hand);
  for(int invalid=0;invalid<3;invalid++){klvr_plat_hand(hand,invalid==0?NAN:invalid==1?INFINITY:-1,&pose);CHECK(!pose.valid,"invalid target time produces no tracked pose");}
 }
 // Both OVR render/physics step copies retain the added metadata. Each step
 // deliberately keeps its own sample while the publisher advances.
 publish(0,base,1,0,0);klovrp_Update2(KLOVRP_STEP_RENDER,1,0);
 publish(0,base+0.01,2,0,0);klovrp_Update2(0,1,0);
 klovrp_pose a=klovrp_locked_read(&g_step_hand[0][0],&g_step_mu),b=klovrp_locked_read(&g_step_hand[1][0],&g_step_mu);
 CHECK(a.px==1&&a.sample_time==base&&b.px==2&&b.sample_time==base+0.01,"render and physics samples carry independent hand timestamps");
 stress(0);stress(1);
 printf("%u hand-time checks; %u failures. Scripted native transport only; physical timing and pose history remain unverified.\n",checks,failures);
 return failures?1:0;
}
