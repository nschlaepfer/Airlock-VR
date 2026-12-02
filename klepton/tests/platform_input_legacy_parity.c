// Exact old public controller fields and clock/read counts, before/after seam.
#define main platform_provenance_checks_main
#include "platform_input_provenance.c"
#undef main
static uint32_t bits32(float v){uint32_t x;memcpy(&x,&v,4);return x;}
static void emit(unsigned step,int hand){
 klvr_controller c;unsigned c0=atomic_load(&clock_reads),r0=atomic_load(&packet_reads);klvr_plat_controller(hand,&c);
 printf("%u %d %d %u %u %u %u %u %u %d %llu %llu %llu %u %u\n",step,hand,c.connected,c.buttons,c.touches,bits32(c.trigger),bits32(c.grip),bits32(c.stick[0]),bits32(c.stick[1]),c.optical_source,(unsigned long long)c.optical_interruption,(unsigned long long)c.optical_fire_press_sequence,(unsigned long long)bits64(c.optical_fire_press_age),atomic_load(&clock_reads)-c0,atomic_load(&packet_reads)-r0);
}
int main(int argc,char **argv){
 setenv("KLVR_HOST",argc>1&&!strcmp(argv[1],"host")?"1":"0",1);unsetenv("KLVR_TRACE_POSE");unsetenv("KL_OVRP_POKE");joints[13]=1;clear();
 if(argc>2&&!strcmp(argv[1],"fake")){setenv("KLVR_FAKE_INPUT",argv[2],1);platform_fixture_fake_tick();}
 unsigned n=0;
 for(unsigned mode=0;mode<2;mode++)for(int hand=0;hand<2;hand++)for(unsigned phase=0;phase<8;phase++){
  time_at(100+(double)n/64);kl_hand_frame_reset(hand);platform_fixture_set_grace(hand,0);pose(hand);
  if(mode)kl_hand_frame_publish(hand,now,2,joints);
  uint32_t raw=KL_OVRP_RAW_OPTICAL_FIRE_MODE|(phase&1?KL_OVRP_RAW_OPTICAL_FIRE:0)|(hand?KL_OVRP_RAW_A:KL_OVRP_RAW_X);
  kl_ovrp_set_controller_input(hand,raw,raw,(float)phase/8,(float)(7-phase)/8,.25f,-.5f);
  if(phase==2)kl_ovrp_invalidate_optical_fire(hand);
  if(phase==3 && mode)kl_hand_frame_publish(hand,now-1,2,joints);
  if(phase==4 && mode)kl_hand_frame_publish(hand,now,0,NULL);
  if(phase==5 && mode)atomic_store(&inject_loss,1);
  if(phase==6){__atomic_store_n(&g_hand_set[hand],0,__ATOMIC_RELEASE);platform_fixture_set_grace(hand,now-.1);}
  if(phase==7)__atomic_store_n(&g_hand_set[hand],0,__ATOMIC_RELEASE);
  emit(n++,hand);
 }
 return 0;
}
