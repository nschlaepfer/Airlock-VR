// Actual transport, including-source for bounded fixture state only. No game,
// recorder, device or production test hook is enabled by running this binary.
#define KL_OVRP_INPUT_PROVENANCE_TESTING 1
#include <stdatomic.h>
#include <stdint.h>
#include <pthread.h>
#include "../runtime/xr/kl_ovrp.c"
const char *kl_driver_target_name(void){return "alyx";}
void kl_xash_console_cmd(const char *s){(void)s;}
static unsigned checks;
#define CHECK(x) do {checks++;if(!(x)){fprintf(stderr,"line%d: %s\n",__LINE__,#x);exit(1);}}while(0)
static const uint32_t mode=KL_OVRP_RAW_OPTICAL_FIRE_MODE,fire=KL_OVRP_RAW_OPTICAL_FIRE;
static kl_ovrp_input_operation_tag tag(int h,uint64_t seq){return (kl_ovrp_input_operation_tag){77u+(uint64_t)h,seq,(uint32_t)h,KL_OVRP_INPUT_OPERATION_UPDATE};}
static void clear(void){for(int h=0;h<2;h++){pthread_mutex_lock(&g_input_mu[h]);g_input[h]=(klovrp_input_state){0};pthread_mutex_unlock(&g_input_mu[h]);__atomic_store_n(&g_hand_set[h],0,__ATOMIC_RELEASE);}g_poke_n=0;kl_ovrp_input_test_set_clock(1,100);}
static kl_ovrp_input_packet pub(int h,uint32_t b,const kl_ovrp_input_operation_tag *t){kl_ovrp_input_packet p;CHECK(kl_ovrp_set_controller_input_traced(h,b,123,0.75f,0.625f,-0.25f,0.5f,t,&p));return p;}
static int same_controls(kl_ovrp_input_controls a,kl_ovrp_input_controls b){return a.buttons==b.buttons && a.touches==b.touches && a.neartouches==b.neartouches && !memcmp(&a.index_trigger,&b.index_trigger,4) && !memcmp(&a.hand_trigger,&b.hand_trigger,4) && !memcmp(&a.stick_x,&b.stick_x,4) && !memcmp(&a.stick_y,&b.stick_y,4);}
static void basic(void){
 clear();kl_ovrp_input_snapshot s={0};
 for(int h=0;h<2;h++){
  CHECK(!kl_ovrp_controller_input_snapshot(h,&s));CHECK(s.published.hand==(unsigned)h);CHECK(s.published.packet_revision==0);CHECK(s.published.mutation_kind==0);CHECK(s.published.provenance_flags==0);CHECK(isnan(s.fire_press_age));
  kl_ovrp_input_operation_tag t=tag(h,1);kl_ovrp_input_packet press=pub(h,mode|fire,&t);
  CHECK(press.packet_revision==1 && press.edge_origin_revision==1 && press.fire_press_sequence==1);CHECK(press.publication_tag_status==1 && press.edge_tag_status==1);CHECK(press.fire_press_time==100);
  t.operation_sequence=2;kl_ovrp_input_test_set_clock(1,100.005);kl_ovrp_input_packet held=pub(h,mode|fire,&t);
  CHECK(held.packet_revision==2 && held.edge_origin_revision==1);CHECK(held.edge_origin_tag.operation_sequence==1 && held.publication_tag.operation_sequence==2);CHECK(held.fire_press_sequence==1 && held.fire_press_time==100);
  t.operation_sequence=3;kl_ovrp_input_test_set_clock(1,100.011);kl_ovrp_input_packet released=pub(h,mode,&t);
  CHECK(released.packet_revision==3 && released.edge_origin_revision==1 && released.edge_origin_tag.operation_sequence==1);
  kl_ovrp_input_test_set_clock(1,100.040);kl_ovrp_controller_input_snapshot(h,&s);
  CHECK(s.published.packet_revision==3 && s.published.edge_origin_revision==1);CHECK(s.fire_press_age==100.040-100);CHECK(!s.source_flags && same_controls(s.published.controls,s.effective));
  uint32_t buttons,touches;float trigger,grip,x,y;uint64_t serial;double age;
  CHECK(!kl_ovrp_controller_input_with_fire_history(h,&buttons,&touches,&trigger,&grip,&x,&y,&serial,&age));CHECK(buttons==s.effective.buttons && touches==s.effective.touches && trigger==s.effective.index_trigger && grip==s.effective.hand_trigger && x==s.effective.stick_x && y==s.effective.stick_y && serial==s.published.fire_press_sequence && age==s.fire_press_age);
  t.operation_sequence=4;t.kind=KL_OVRP_INPUT_OPERATION_RESET;kl_ovrp_input_packet cancelled;
  CHECK(kl_ovrp_invalidate_optical_fire_traced(h,&t,&cancelled));CHECK(cancelled.packet_revision==4 && cancelled.mutation_kind==KL_OVRP_INPUT_MUTATION_INVALIDATE);CHECK(cancelled.fire_press_sequence==1 && isnan(cancelled.fire_press_time));CHECK(cancelled.edge_origin_revision==1 && cancelled.edge_origin_tag.operation_sequence==1);CHECK(cancelled.publication_tag.kind==KL_OVRP_INPUT_OPERATION_RESET);
  kl_ovrp_controller_input_snapshot(h,&s);CHECK(s.published.packet_revision==4 && isnan(s.fire_press_age));CHECK(s.effective.hand_trigger==0.625f);
  __atomic_store_n(&g_hand_set[h],1,__ATOMIC_RELEASE);CHECK(kl_ovrp_controller_input_snapshot(h,&s) && s.connected==1);
  kl_ovrp_set_controller_input(h,mode|fire,0,0,0,0,0);kl_ovrp_controller_input_snapshot(h,&s);CHECK(s.published.packet_revision==5 && s.published.edge_origin_revision==5);CHECK(s.published.publication_tag_status==KL_OVRP_INPUT_TAG_ABSENT && s.published.edge_tag_status==KL_OVRP_INPUT_TAG_ABSENT);
  kl_ovrp_invalidate_optical_fire(h);kl_ovrp_controller_input_snapshot(h,&s);CHECK(s.published.packet_revision==6 && isnan(s.fire_press_age));
  kl_ovrp_input_test_set_clock(1,100);
 }
 kl_ovrp_input_packet out;memset(&out,0x5a,sizeof out);kl_ovrp_input_packet saved=out;CHECK(!kl_ovrp_set_controller_input_traced(-1,0,0,0,0,0,0,NULL,&out));CHECK(!memcmp(&out,&saved,sizeof out));CHECK(!kl_ovrp_invalidate_optical_fire_traced(2,NULL,&out));CHECK(!memcmp(&out,&saved,sizeof out));CHECK(!kl_ovrp_controller_input_snapshot(2,&s));CHECK(!kl_ovrp_controller_input_snapshot(0,NULL));
 clear();kl_ovrp_input_operation_tag valid=tag(0,1),bad[6];for(unsigned i=0;i<6;i++)bad[i]=valid;bad[0].capture_epoch=0;bad[1].capture_epoch=UINT64_MAX;bad[2].operation_sequence=0;bad[3].operation_sequence=UINT64_MAX;bad[4].hand=1;bad[5].kind=99;
 for(unsigned i=0;i<6;i++){pub(0,mode,NULL);kl_ovrp_input_packet p=pub(0,mode|fire,&bad[i]);CHECK(p.publication_tag_status==KL_OVRP_INPUT_TAG_REJECTED && p.edge_tag_status==KL_OVRP_INPUT_TAG_REJECTED);CHECK(!p.publication_tag.capture_epoch && !p.edge_origin_tag.operation_sequence);CHECK((p.controls.buttons&fire)!=0);}
}
static void saturation(void){
 clear();kl_ovrp_input_operation_tag t=tag(0,1);CHECK(kl_ovrp_input_test_seed_counters(0,UINT64_MAX-2,UINT64_MAX-2,50));
 kl_ovrp_input_packet p=pub(0,mode|fire,&t);CHECK(p.packet_revision==UINT64_MAX-1 && p.fire_press_sequence==UINT64_MAX-1 && p.edge_origin_revision==UINT64_MAX-1);
 kl_ovrp_input_test_set_clock(1,101);p=pub(0,mode|fire,&t);CHECK(p.packet_revision==UINT64_MAX && p.publication_tag_status==KL_OVRP_INPUT_TAG_UNAVAILABLE);CHECK(!(p.provenance_flags&KL_OVRP_INPUT_REVISION_AVAILABLE));CHECK((p.provenance_flags&KL_OVRP_INPUT_REVISION_SATURATED)!=0);CHECK(p.edge_origin_revision==UINT64_MAX-1 && p.fire_press_time==100);
 pub(0,mode,&t);p=pub(0,mode|fire,&t);CHECK(p.fire_press_sequence==UINT64_MAX && p.fire_press_time==101);CHECK(p.edge_origin_revision==0 && p.edge_tag_status==KL_OVRP_INPUT_TAG_UNAVAILABLE && !p.edge_origin_tag.capture_epoch);CHECK(p.provenance_flags&KL_OVRP_INPUT_FIRE_SERIAL_SATURATED);
 kl_ovrp_input_test_set_clock(1,102);pub(0,mode,&t);p=pub(0,mode|fire,&t);CHECK(p.fire_press_sequence==UINT64_MAX && p.fire_press_time==102 && p.controls.buttons==(mode|fire));
}
static void scripted(void){
 clear();kl_ovrp_input_operation_tag t=tag(1,9);kl_ovrp_input_packet p;
 CHECK(kl_ovrp_set_controller_input_traced(1,KL_OVRP_RAW_A,KL_OVRP_RAW_A,1,0,0,1,&t,&p));
 setenv("KL_OVRP_POKE","f0:A+RTRIG+LGRIP+UP",1);g_poke_n=-1;__atomic_store_n(&g_vk_frame,0,__ATOMIC_RELAXED);
 kl_ovrp_input_snapshot s;kl_ovrp_controller_input_snapshot(1,&s);CHECK(s.source_flags==(KL_OVRP_INPUT_SCRIPT_CONFIGURED|KL_OVRP_INPUT_SCRIPT_MATCHED));CHECK(s.script_overlay_changed_mask!=0);
 kl_ovrp_input_controls equal=s.effective;t.operation_sequence=10;
 CHECK(kl_ovrp_set_controller_input_traced(1,equal.buttons,equal.touches,equal.index_trigger,equal.hand_trigger,equal.stick_x,equal.stick_y,&t,&p));
 kl_ovrp_controller_input_snapshot(1,&s);CHECK(s.source_flags==(KL_OVRP_INPUT_SCRIPT_CONFIGURED|KL_OVRP_INPUT_SCRIPT_MATCHED));CHECK(s.script_overlay_changed_mask==0);CHECK(s.published.publication_tag.operation_sequence==10);
 kl_ovrp_controller_input_snapshot(0,&s);CHECK(s.source_flags&KL_OVRP_INPUT_SCRIPT_MATCHED);CHECK(s.script_overlay_changed_mask==(KL_OVRP_INPUT_CHANGED_BUTTONS|KL_OVRP_INPUT_CHANGED_TOUCHES|KL_OVRP_INPUT_CHANGED_NEARTOUCHES|KL_OVRP_INPUT_CHANGED_GRIP));CHECK(s.published.controls.hand_trigger==0 && s.effective.hand_trigger==1);
 __atomic_store_n(&g_vk_frame,100000,__ATOMIC_RELAXED);kl_ovrp_controller_input_snapshot(1,&s);CHECK(s.source_flags==KL_OVRP_INPUT_SCRIPT_CONFIGURED && !s.script_overlay_changed_mask);
 g_poke_n=0;unsetenv("KL_OVRP_POKE");
}
static atomic_int ready,start;
static void gate(void){atomic_fetch_add(&ready,1);while(!atomic_load(&start))sched_yield();}
static void step(unsigned hand,uint64_t seq){
 kl_ovrp_input_operation_tag t=tag((int)hand,seq);unsigned phase=(unsigned)(seq%4);
 if(!phase){t.kind=KL_OVRP_INPUT_OPERATION_RESET;kl_ovrp_invalidate_optical_fire_traced((int)hand,&t,NULL);}
 else {float v=(float)seq;kl_ovrp_set_controller_input_traced((int)hand,mode|((phase==1 || phase==2)?fire:0),1000000*hand+(uint32_t)seq,v,v+0.25f,-v,v+0.5f,&t,NULL);}
}
static void *writer(void *unused){(void)unused;gate();for(uint64_t i=5;i<=200004;i++)for(unsigned h=0;h<2;h++)step(h,i);return NULL;}
typedef struct {unsigned reads,mixed;} result;
static void *reader(void *arg){result *r=arg;gate();for(unsigned i=0;i<100000;i++){
 unsigned h=i&1;kl_ovrp_input_snapshot s;kl_ovrp_controller_input_snapshot((int)h,&s);kl_ovrp_input_packet p=s.published;uint64_t n=p.packet_revision,origin=n-((n-1)%4),published=n%4?n:n-1;unsigned phase=(unsigned)(n%4);float v=(float)published;
 int bad=p.hand!=h || p.publication_tag.operation_sequence!=n || p.publication_tag.capture_epoch!=77+h || p.publication_tag.hand!=h || p.publication_tag_status!=KL_OVRP_INPUT_TAG_SUPPLIED || p.edge_origin_revision!=origin || p.edge_origin_tag.operation_sequence!=origin || p.edge_origin_tag.capture_epoch!=77+h || p.edge_tag_status!=KL_OVRP_INPUT_TAG_SUPPLIED || p.fire_press_sequence!=(n+3)/4 || p.mutation_kind!=(phase?KL_OVRP_INPUT_MUTATION_PUBLISH:KL_OVRP_INPUT_MUTATION_INVALIDATE) || p.publication_tag.kind!=(phase?KL_OVRP_INPUT_OPERATION_UPDATE:KL_OVRP_INPUT_OPERATION_RESET) || p.controls.buttons!=(mode|((phase==1 || phase==2)?fire:0)) || p.controls.touches!=1000000*h+published || p.controls.neartouches!=p.controls.touches || p.controls.index_trigger!=v || p.controls.hand_trigger!=v+0.25f || p.controls.stick_x!=-v || p.controls.stick_y!=v+0.5f || !same_controls(p.controls,s.effective) || s.source_flags || s.script_overlay_changed_mask;
 bad|=phase?(p.fire_press_time!=512 || s.fire_press_age!=0):(!isnan(p.fire_press_time) || !isnan(s.fire_press_age));r->reads++;r->mixed+=bad!=0;
 }return NULL;}
static void concurrent(void){
 clear();kl_ovrp_input_test_set_clock(1,512);for(uint64_t i=1;i<=4;i++)for(unsigned h=0;h<2;h++)step(h,i);
 pthread_t w,rs[4];result r[4]={0};CHECK(!pthread_create(&w,NULL,writer,NULL));for(unsigned i=0;i<4;i++)CHECK(!pthread_create(&rs[i],NULL,reader,&r[i]));while(atomic_load(&ready)!=5)sched_yield();atomic_store(&start,1);CHECK(!pthread_join(w,NULL));unsigned total=0,mixed=0;for(unsigned i=0;i<4;i++){CHECK(!pthread_join(rs[i],NULL));total+=r[i].reads;mixed+=r[i].mixed;}CHECK(total==400000 && mixed==0);printf("{\"concurrent_reads\":%u,\"mixed_packets\":%u}\n",total,mixed);
}
int main(void){unsetenv("KL_OVRP_POKE");basic();saturation();scripted();concurrent();printf("{\"checks\":%u,\"failures\":0}\n",checks);return 0;}
