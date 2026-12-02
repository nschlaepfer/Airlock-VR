// Production native reader over scripted published control poses. These are
// recorded control samples, not raw ARKit joints or a physical playtest.
#include <stdio.h>
#include <stdlib.h>
#include <math.h>
#include <pthread.h>
#include <stdatomic.h>
#ifndef KL_OVRP_SOURCE
#define KL_OVRP_SOURCE "../runtime/xr/kl_ovrp.c"
#endif
#include KL_OVRP_SOURCE
#include "../runtime/xr/kl_hand_frame.h"
#include "../runtime/openvr/src/klvr_platform.h"
const char *kl_driver_target_name(void) {return "alyx";}
void kl_xash_console_cmd(const char *command) {(void)command;}
static unsigned checks,failures;
#define CHECK(c,why) do {checks++;if(!(c)){failures++;if(failures<16)fprintf(stderr,"FAIL: %s\n",why);}}while(0)
static void reset(int hand) {
#ifndef BASELINE_HAND_HISTORY
 kl_ovrp_reset_hand_motion_history(hand);
#else
 (void)hand;
#endif
}
static void publish(int hand,double when,uint64_t context,float x,float yaw,float v,float w,int sign) {
#ifndef BASELINE_HAND_HISTORY
 kl_ovrp_set_hand_motion_context_at(hand,when,context,1,x,1.2f,-0.4f,0,sign*sinf(yaw/2),0,sign*cosf(yaw/2),v,0,0,0,w,0);
#else
 (void)context;kl_ovrp_set_hand_motion_at(hand,when,x,1.2f,-0.4f,0,sign*sinf(yaw/2),0,sign*cosf(yaw/2),v,0,0,0,w,0);
#endif
}
static void fresh(int hand){float joints[26*7]={0};joints[13]=1;kl_hand_frame_reset(hand);kl_hand_frame_publish(hand,klvr_plat_now(),2,joints);}
static klvr_tracked query(int hand,double when){klvr_tracked p;klvr_plat_hand(hand,when,&p);return p;}
static void unpin(void){__atomic_store_n(&g_frame_latched,0,__ATOMIC_RELEASE);}
static float curve(double t){return (float)(0.1+0.2*t+0.4*t*t);}
static float angle(double t){return (float)(0.5*t+0.9*t*t);}
#ifndef BASELINE_HAND_HISTORY
static atomic_int ready,start;
static _Atomic double latest;
static void rendezvous(void){atomic_fetch_add(&ready,1);while(!atomic_load(&start))sched_yield();}
static void *writer(void *unused){(void)unused;rendezvous();for(int i=1;i<=100000;i++){double t=1000+i*0.001;publish(0,t,991,(float)(t-1000),0,1,0,1);atomic_store(&latest,t);}return NULL;}
struct read_result {unsigned reads,invalid,bad;};
static void *reader(void *opaque){struct read_result *r=opaque;rendezvous();for(int i=0;i<100000;i++){
 double t=atomic_load(&latest)-0.05,stamp;float p[3],q[4],v[3],a[3];int known;
 int valid=kl_ovrp_hand_motion_at(0,t,p,q,v,a,&stamp,&known);r->reads++;
 if(!valid){r->invalid++;continue;}
 if(!isfinite(stamp)||fabs(p[0]-(stamp-1000))>0.0001||fabsf(q[3]-1)>0.00001f||p[1]!=1.2f||p[2]!=-0.4f||v[0]!=(known?1:0))r->bad++;
 }return NULL;}
static void stress(void){unpin();reset(0);publish(0,1000,991,0,0,1,0,1);atomic_store(&latest,1000);atomic_store(&ready,0);atomic_store(&start,0);pthread_t w,rr[3];struct read_result rs[3]={{0}};
 CHECK(pthread_create(&w,NULL,writer,NULL)==0,"history stress writer created");for(int i=0;i<3;i++)CHECK(pthread_create(&rr[i],NULL,reader,&rs[i])==0,"history reader created");while(atomic_load(&ready)!=4)sched_yield();atomic_store(&start,1);pthread_join(w,NULL);
 unsigned reads=0,invalid=0,bad=0;for(int i=0;i<3;i++){pthread_join(rr[i],NULL);reads+=rs[i].reads;invalid+=rs[i].invalid;bad+=rs[i].bad;}
 printf("concurrent published-history lookup: %u reads, %u invalid, %u incoherent results\n",reads,invalid,bad);CHECK(bad==0&&invalid==0,"history lookup stays coherent during bounded-ring rollover");}
#endif
int main(void){setenv("KLVR_HOST","0",1);setenv("KL_XR_GRIP_PITCH","0",1);unsetenv("KL_OVRP_POKE");g_poke_n=0;
 for(int hand=0;hand<2;hand++)for(int hz=60;hz<=120;hz+=30){unpin();reset(hand);fresh(hand);double base=10,last=base;
  for(int i=0;i<=hz/5;i++){double dt=(double)i/hz;last=base+dt;publish(hand,last,11,curve(dt),angle(dt),(float)(0.2+0.8*dt),(float)(0.5+1.8*dt),i&1?-1:1);}
  kl_ovrp_frame_latch();
  for(int k=0;k<10;k++){double target=last-k*0.011,dt=target-base,lo=floor(dt*hz+1e-9)/hz,hi=lo+1.0/hz,u=(dt-lo)*hz;float x=(float)((1-u)*curve(lo)+u*curve(hi)),yaw=(float)((1-u)*angle(lo)+u*angle(hi));klvr_tracked p=query(hand,target);
   CHECK(p.valid,"current tracked historical query valid");CHECK(fabsf(p.pose.p[0]-x)<0.000003f,"past position follows recorded nonlinear trajectory, not latest-velocity extrapolation");
   CHECK(fabsf(fabsf(p.pose.q[1]*sinf(yaw/2)+p.pose.q[3]*cosf(yaw/2))-1)<0.000002f,"past orientation interpolates shortest arc despite alternating quaternion signs");
   CHECK(p.motion_known&&fabsf(p.vel[0]-(float)(0.2+0.8*dt))<0.00001f,"past measured velocity comes from bracketing control samples");
  }
 }
 for(int hand=0;hand<2;hand++){unpin();reset(hand);fresh(hand);publish(hand,20,3,0,0,1,0,1);publish(hand,20.05,3,0.1f,0,1,0,1);kl_ovrp_frame_latch();
  klvr_tracked p=query(hand,20.025);CHECK(p.valid&&fabsf(p.pose.p[0]-0.05f)<0.00001f,"midpoint interpolation has correct position");
  publish(hand,20.1,3,0.24f,0,2,0,1);p=query(hand,20.025);CHECK(p.valid&&fabsf(p.pose.p[0]-0.05f)<0.00001f,"new publications cannot alter a pinned frame's historical range");
  p=query(hand,20.075);CHECK(p.valid&&fabsf(p.pose.p[0]-0.125f)<0.00001f,"future query predicts from pinned endpoint, never newer publisher history");
  unpin();reset(hand);publish(hand,21,3,0,0,1,0,1);publish(hand,21.05,3,0.1f,0,1,0,1);kl_ovrp_frame_latch();publish(hand,21.05,3,0.1f,0,1,0,-1);
  p=query(hand,21.025);CHECK(p.valid&&fabsf(p.pose.p[0]-0.05f)<0.00001f,"equivalent duplicate quaternion preserves history");
  publish(hand,21.05,3,0.11f,0,0,0,1);CHECK(!query(hand,21.025).valid,"same-time correction invalidates stale pinned history");kl_ovrp_frame_latch();p=query(hand,21.025);
  CHECK(p.valid&&!p.motion_known&&p.pose.p[0]==0.11f,"corrected baseline cannot invent earlier motion");
  for(int interruption=0;interruption<5;interruption++){unpin();reset(hand);publish(hand,30,7,0,0,1,0,1);publish(hand,30.05,7,0.05f,0,1,0,1);kl_ovrp_frame_latch();double stamp=30.06;float x=0.06f;uint64_t context=7;
   switch(interruption){case 0:reset(hand);break;case 1:context=8;break;case 2:stamp=30.3;break;case 3:stamp=29.9;break;default:x=1;break;}
   publish(hand,stamp,context,x,0,0,0,1);CHECK(!query(hand,30.025).valid,"loss/context/clock/jump replacement cannot reuse pinned old-epoch history");kl_ovrp_frame_latch();p=query(hand,stamp-0.03);
   CHECK(p.valid&&p.pose.p[0]==x&&!p.motion_known,"pre-recovery requests freeze at first new pose without extrapolating unseen motion");publish(hand,stamp+0.02,context,x+0.01f,0,0.5f,0,1);kl_ovrp_frame_latch();p=query(hand,stamp+0.01);
   CHECK(p.valid&&fabsf(p.pose.p[0]-(x+0.005f))<0.00001f,"new continuous history recovers after interruption");
  }
  unpin();reset(hand);publish(hand,40,2,0.1f,0,1,0,1);publish(hand,40.02,2,NAN,0,1,0,1);CHECK(!query(hand,40.01).valid,"invalid geometry cannot enter history");publish(hand,40.04,2,0.3f,0,0,0,1);p=query(hand,40.01);CHECK(p.valid&&p.pose.p[0]==0.3f&&!p.motion_known,"valid recovery does not reuse data before invalid geometry");
  // Ring retention cannot rewrite a slow frame or lend it future samples.
  unpin();reset(hand);publish(hand,50,2,0,0,1,0,1);publish(hand,50.01,2,0.01f,0,1,0,1);kl_ovrp_frame_latch();
  for(int i=2;i<200;i++)publish(hand,50+i*0.002,2,(float)(i*0.002),0,1,0,1);
  p=query(hand,50.005);CHECK(!p.valid,"backward first rollover publication invalidates the earlier epoch");
  unpin();reset(hand);publish(hand,60,2,0,0,1,0,1);publish(hand,60.002,2,0.002f,0,1,0,1);kl_ovrp_frame_latch();for(int i=2;i<200;i++)publish(hand,60+i*0.002,2,(float)(i*0.002),0,1,0,1);
  p=query(hand,60.001);CHECK(p.valid&&p.pose.p[0]==0.002f&&!p.motion_known,"evicted history freezes the pinned pose, without reading newer samples");
  kl_ovrp_frame_latch();p=query(hand,60.35);CHECK(p.valid&&fabsf(p.pose.p[0]-0.35f)<0.00001f,"recent history remains accurate after capacity rollover");
 }

 unpin();reset(0);reset(1);fresh(0);fresh(1);
 for(int hand=0;hand<2;hand++){publish(hand,70,10+hand,(float)hand,0,1,0,1);publish(hand,70.02,10+hand,(float)hand+0.02f,0,1,0,1);}
 kl_ovrp_frame_latch();reset(0);publish(0,70.03,10,0.03f,0,0,0,1);
 klvr_tracked other=query(1,70.01);CHECK(other.valid&&fabsf(other.pose.p[0]-1.01f)<0.00001f,"left recovery cannot clear right hand history");
 CHECK(!query(0,70.01).valid,"reset hand cannot use its old pinned epoch");
 kl_ovrp_frame_latch();other=query(1,70.01);CHECK(other.valid&&fabsf(other.pose.p[0]-1.01f)<0.00001f,"independent right history survives next frame latch");
#ifndef BASELINE_HAND_HISTORY
 unpin();reset(0);kl_ovrp_set_hand_motion_context_at(0,80,33,0,0,1.2f,-0.4f,0,0,0,1,NAN,0,0,0,NAN,0);
 publish(0,80.02,33,0.02f,0,1,0,1);kl_ovrp_frame_latch();klvr_tracked unknown=query(0,80.01);
 CHECK(unknown.valid&&!unknown.motion_known&&fabsf(unknown.pose.p[0]-0.01f)<0.00001f&&unknown.vel[0]==0,"interpolation across unknown derivative retains position without invented velocity");
#endif

#ifndef BASELINE_HAND_HISTORY
 stress();
#endif
 printf("%u published hand-history checks; %u failures. No game execution or physical quality claimed.\n",checks,failures);return failures?1:0;
}
