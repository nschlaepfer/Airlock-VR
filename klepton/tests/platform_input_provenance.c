#include <stdatomic.h>
#include <pthread.h>
#include <stdint.h>
#include <time.h>
#include <string.h>
static _Atomic uint64_t fixture_time_bits;
static atomic_uint clock_reads,packet_reads;
int platform_fixture_clock(clockid_t clock,struct timespec *out){
 (void)clock;uint64_t bits=atomic_load(&fixture_time_bits);double t;memcpy(&t,&bits,8);
 out->tv_sec=(time_t)t;out->tv_nsec=(long)((t-out->tv_sec)*1e9);atomic_fetch_add(&clock_reads,1);return 0;
}
#define clock_gettime platform_fixture_clock
#include "../runtime/xr/kl_ovrp.c"
#undef clock_gettime
#include "../runtime/xr/kl_hand_frame.h"
#include "../runtime/openvr/src/klvr_platform.h"
const char *kl_driver_target_name(void){return "alyx";}
void kl_xash_console_cmd(const char *s){(void)s;}
void platform_fixture_fake_tick(void);
void platform_fixture_set_grace(int,double);
static atomic_int inject_loss;
static double now=100;static unsigned checks;
static float joints[26*7];
#define CHECK(x) do{checks++;if(!(x)){fprintf(stderr,"line%d: %s\n",__LINE__,#x);exit(1);}}while(0)
static uint64_t bits64(double v){uint64_t x;memcpy(&x,&v,8);return x;}
static void time_at(double t){now=t;atomic_store(&fixture_time_bits,bits64(t));}
static void after_read(int hand){if(atomic_exchange(&inject_loss,0))kl_hand_frame_publish(hand,now,0,NULL);}
int platform_fixture_packet_read(int hand,kl_ovrp_input_snapshot *out){atomic_fetch_add(&packet_reads,1);int r=kl_ovrp_controller_input_snapshot(hand,out);after_read(hand);return r;}
int platform_fixture_legacy_read(int hand,uint32_t *b,uint32_t *t,float *i,float *g,float *x,float *y,uint64_t *seq,double *age){atomic_fetch_add(&packet_reads,1);int r=kl_ovrp_controller_input_with_fire_history(hand,b,t,i,g,x,y,seq,age);after_read(hand);return r;}
static kl_ovrp_input_operation_tag tag(int h,uint64_t seq){return (kl_ovrp_input_operation_tag){1000u+(unsigned)h,seq,(unsigned)h,KL_OVRP_INPUT_OPERATION_UPDATE};}
static void pose(int hand){kl_ovrp_set_hand_motion_context_at(hand,now,1,1,0,1,0,0,0,0,1,0,0,0,0,0,0);}
static void tracked(int hand){pose(hand);kl_hand_frame_publish(hand,now,2,joints);}
static void clear(void){
 time_at(100);g_poke_n=0;
 for(int h=0;h<2;h++){pthread_mutex_lock(&g_input_mu[h]);g_input[h]=(klovrp_input_state){0};pthread_mutex_unlock(&g_input_mu[h]);kl_hand_frame_reset(h);platform_fixture_set_grace(h,0);}
 atomic_store(&packet_reads,0);atomic_store(&clock_reads,0);
}
static kl_ovrp_input_packet publish(int h,uint32_t b,uint64_t op){kl_ovrp_input_packet p;kl_ovrp_input_operation_tag t=tag(h,op);CHECK(kl_ovrp_set_controller_input_traced(h,b,0,.25f,.75f,.125f,-.125f,&t,&p));return p;}
static void snapshot(int h,klvr_controller *c){atomic_store(&packet_reads,0);klvr_plat_controller(h,c);}
static void basic(void){
 clear();const uint32_t mode=KL_OVRP_RAW_OPTICAL_FIRE_MODE,fire=KL_OVRP_RAW_OPTICAL_FIRE;
 for(int h=0;h<2;h++){
  tracked(h);kl_ovrp_input_packet edge=publish(h,mode|fire,1);time_at(now+.011);kl_ovrp_input_packet release=publish(h,mode,2);
  klvr_controller c;snapshot(h,&c);CHECK(atomic_load(&packet_reads)==1 && c.connected && c.optical_source);
  CHECK(c.input_provenance.packet_revision==release.packet_revision && c.input_provenance.edge_origin_revision==edge.packet_revision);
  CHECK(c.input_provenance.publication_tag.operation_sequence==2 && c.input_provenance.edge_origin_tag.operation_sequence==1);
  CHECK(c.input_provenance.fire_press_time_bits==bits64(edge.fire_press_time));CHECK(c.input_provenance.sampled_press_age_bits==bits64(c.optical_fire_press_age));
  CHECK(c.optical_fire_press_sequence==edge.fire_press_sequence && !(c.buttons&KLVR_BTN_OPTICAL_FIRE));
  CHECK(c.input_provenance.attribution_flags==3 && c.input_provenance.sample_flags==KLVR_INPUT_PACKET_SAMPLED);
  kl_ovrp_input_operation_tag reset=tag(h,3);reset.kind=KL_OVRP_INPUT_OPERATION_RESET;kl_ovrp_input_packet invalid;
  CHECK(kl_ovrp_invalidate_optical_fire_traced(h,&reset,&invalid));snapshot(h,&c);CHECK(c.input_provenance.packet_revision==invalid.packet_revision && c.input_provenance.mutation_kind==KL_OVRP_INPUT_MUTATION_INVALIDATE);CHECK(isnan(c.optical_fire_press_age));CHECK(c.input_provenance.edge_origin_revision==edge.packet_revision);
  // Early loss/staleness never takes a transport snapshot.
  kl_hand_frame_publish(h,now-1,2,joints);snapshot(h,&c);CHECK(atomic_load(&packet_reads)==0);CHECK(c.input_provenance.sample_flags==KLVR_INPUT_TRACKING_GATE_BEFORE && !c.input_provenance.packet_revision);CHECK(!c.connected && !c.buttons && c.optical_fire_press_age==0);
  tracked(h);publish(h,mode|fire,4);atomic_store(&inject_loss,1);snapshot(h,&c);
  CHECK(atomic_load(&packet_reads)==1 && !c.connected && !c.buttons && c.optical_fire_press_sequence==0 && c.optical_fire_press_age==0);
  CHECK(c.input_provenance.sample_flags==(KLVR_INPUT_PACKET_SAMPLED|KLVR_INPUT_TRACKING_GATE_AFTER));CHECK(c.input_provenance.publication_tag.operation_sequence==4 && (c.input_provenance.effective_raw.buttons&fire));
  CHECK(c.input_provenance.sampled_fire_press_sequence>0);
  // Controller-only packets keep supplied IDs but never attribute them to optics.
  kl_hand_frame_reset(h);pose(h);snapshot(h,&c);CHECK(c.input_provenance.source_kind==KLVR_INPUT_SOURCE_CONTROLLER_UNATTRIBUTED && !c.input_provenance.attribution_flags);CHECK(c.input_provenance.publication_tag.operation_sequence==4);
  __atomic_store_n(&g_hand_set[h],0,__ATOMIC_RELEASE);platform_fixture_set_grace(h,now-.1);snapshot(h,&c);CHECK(c.connected && !c.buttons && c.trigger==0 && c.grip==0);CHECK(c.input_provenance.sample_flags==(KLVR_INPUT_PACKET_SAMPLED|KLVR_INPUT_GRACE_NEUTRALIZED));CHECK(c.optical_fire_press_sequence && c.input_provenance.packet_revision);
  platform_fixture_set_grace(h,0);snapshot(h,&c);CHECK(!c.connected && (c.input_provenance.sample_flags&KLVR_INPUT_DISCONNECTED));CHECK(c.buttons&KLVR_BTN_OPTICAL_FIRE);
 }
}
static void script(void){
 clear();tracked(1);publish(1,KL_OVRP_RAW_OPTICAL_FIRE_MODE,7);setenv("KL_OVRP_POKE","f0:A+RTRIG",1);g_poke_n=-1;__atomic_store_n(&g_vk_frame,0,__ATOMIC_RELAXED);
 klvr_controller c;snapshot(1,&c);CHECK(c.input_provenance.script_flags&KL_OVRP_INPUT_SCRIPT_MATCHED);CHECK(c.input_provenance.script_overlay_changed_mask && !c.input_provenance.attribution_flags);CHECK(c.input_provenance.publication_tag.operation_sequence==7);
 klvr_raw_input_controls same=c.input_provenance.effective_raw;kl_ovrp_input_operation_tag t=tag(1,8);
 kl_ovrp_set_controller_input_traced(1,same.buttons,same.touches,same.index_trigger,same.hand_trigger,same.stick_x,same.stick_y,&t,NULL);
 snapshot(1,&c);CHECK(c.input_provenance.script_overlay_changed_mask==0 && (c.input_provenance.script_flags&KL_OVRP_INPUT_SCRIPT_MATCHED));CHECK(!c.input_provenance.attribution_flags && c.input_provenance.publication_tag.operation_sequence==8);
 g_poke_n=0;unsetenv("KL_OVRP_POKE");
}
static atomic_int ready,start;
static void gate(void){atomic_fetch_add(&ready,1);while(!atomic_load(&start))sched_yield();}
static void step(int h,uint64_t n){kl_ovrp_input_operation_tag t=tag(h,n);float v=(float)n;
 if(n%4==0){t.kind=2;kl_ovrp_invalidate_optical_fire_traced(h,&t,NULL);}
 else kl_ovrp_set_controller_input_traced(h,KL_OVRP_RAW_OPTICAL_FIRE_MODE|((n%4<3)?KL_OVRP_RAW_OPTICAL_FIRE:0),0,v,v+.25f,-v,v+.5f,&t,NULL);
}
static void *writer(void *p){(void)p;gate();for(uint64_t n=5;n<=100004;n++)for(int h=0;h<2;h++)step(h,n);return NULL;}
typedef struct{unsigned reads,mixed;} result;
static void *reader(void *p){result *r=p;gate();for(unsigned i=0;i<50000;i++){
 int h=i&1;klvr_controller c;klvr_plat_controller(h,&c);klvr_input_provenance v=c.input_provenance;uint64_t n=v.packet_revision,origin=n-((n-1)%4),data=n%4?n:n-1;float f=(float)data;
 int bad=!c.connected || v.publication_tag.operation_sequence!=n || v.publication_tag.capture_epoch!=1000u+(unsigned)h || v.edge_origin_revision!=origin || v.edge_origin_tag.operation_sequence!=origin || v.packet_hand!=(unsigned)h || v.sample_flags!=KLVR_INPUT_PACKET_SAMPLED || v.attribution_flags!=3 || c.trigger!=f || c.grip!=f+.25f || c.stick[0]!=-f || c.stick[1]!=f+.5f || v.effective_raw.index_trigger!=f || v.published_raw.index_trigger!=f || ((c.buttons&KLVR_BTN_OPTICAL_FIRE)!=0)!=(n%4==1 || n%4==2) || c.optical_fire_press_sequence!=(n+3)/4;
 bad|=v.sampled_fire_press_sequence!=c.optical_fire_press_sequence;
 bad|=n%4?(c.optical_fire_press_age!=0):!isnan(c.optical_fire_press_age);r->reads++;r->mixed+=bad!=0;
 }return NULL;}
static void concurrency(void){
 clear();time_at(512);for(int h=0;h<2;h++){tracked(h);for(uint64_t n=1;n<=4;n++)step(h,n);}
 pthread_t w,rs[4];result results[4]={0};CHECK(!pthread_create(&w,NULL,writer,NULL));for(unsigned i=0;i<4;i++)CHECK(!pthread_create(&rs[i],NULL,reader,&results[i]));while(atomic_load(&ready)!=5)sched_yield();atomic_store(&start,1);CHECK(!pthread_join(w,NULL));unsigned reads=0,mixed=0;for(unsigned i=0;i<4;i++){CHECK(!pthread_join(rs[i],NULL));reads+=results[i].reads;mixed+=results[i].mixed;}CHECK(reads==200000 && !mixed);printf("{\"platform_reads\":%u,\"mixed\":%u}\n",reads,mixed);
}
int main(int argc,char **argv){
 setenv("KLVR_HOST",argc>1&&!strcmp(argv[1],"host")?"1":"0",1);unsetenv("KL_OVRP_POKE");unsetenv("KLVR_TRACE_POSE");joints[13]=1;clear();
 if(argc>1&&!strcmp(argv[1],"host")){tracked(0);publish(0,KL_OVRP_RAW_OPTICAL_FIRE_MODE|KL_OVRP_RAW_OPTICAL_FIRE,1);klvr_controller c;snapshot(0,&c);CHECK(atomic_load(&packet_reads)==0 && c.connected && !c.buttons && !c.optical_source);CHECK(c.input_provenance.source_kind==KLVR_INPUT_SOURCE_HOST_UNATTRIBUTED && !c.input_provenance.sample_flags && !c.input_provenance.attribution_flags);}
 else if(argc>2&&!strcmp(argv[1],"fake")){setenv("KLVR_FAKE_INPUT",argv[2],1);platform_fixture_fake_tick();tracked(0);publish(0,KL_OVRP_RAW_OPTICAL_FIRE_MODE|KL_OVRP_RAW_OPTICAL_FIRE,1);klvr_controller c;snapshot(0,&c);CHECK(c.input_provenance.source_kind==KLVR_INPUT_SOURCE_FAKE_PUBLISHER_UNATTRIBUTED && !c.input_provenance.attribution_flags);CHECK(c.input_provenance.publication_tag.operation_sequence==1 && (c.input_provenance.sample_flags&KLVR_INPUT_PACKET_SAMPLED));}
 else{basic();script();concurrency();}
 printf("{\"checks\":%u,\"failures\":0}\n",checks);return 0;
}
