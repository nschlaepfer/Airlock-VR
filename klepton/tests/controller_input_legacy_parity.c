// Compile once with frozen baseline source and once with current source. Compare
// exact old controls/serial/time/age bits, including invalidation and saturation.
#include <time.h>
#include <stdint.h>
static double now=100;
static int fixture_clock(clockid_t which,struct timespec *out){(void)which;out->tv_sec=(time_t)now;out->tv_nsec=(long)((now-out->tv_sec)*1e9);return 0;}
#define clock_gettime fixture_clock
#ifndef INPUT_SOURCE
#define INPUT_SOURCE "../runtime/xr/kl_ovrp.c"
#endif
#include INPUT_SOURCE
#undef clock_gettime
const char *kl_driver_target_name(void){return "alyx";}
void kl_xash_console_cmd(const char *s){(void)s;}
static uint64_t d64(double d){uint64_t x;memcpy(&x,&d,8);return x;}
static uint32_t f32(float f){uint32_t x;memcpy(&x,&f,4);return x;}
int main(void){
 g_poke_n=0;uint32_t random=0x1234ab;
 for(unsigned i=0;i<12000;i++){
  int hand=i&1;random=random*1664525u+1013904223u;now=100+(double)i/1024;
  if(i==11000){g_input[0].optical_fire_press_sequence=UINT64_MAX-1;g_input[1].optical_fire_press_sequence=UINT64_MAX-1;}
  if(random%5==0)kl_ovrp_invalidate_optical_fire(hand);
  else {uint32_t bits=(random&1?KL_OVRP_RAW_OPTICAL_FIRE_MODE:0)|(random&2?KL_OVRP_RAW_OPTICAL_FIRE:0)|(random&4?KL_OVRP_RAW_A:0);float v=(float)(random%256)/256;kl_ovrp_set_controller_input(hand,bits,random,v,1-v,-v,v/2);}
  uint32_t b,t;float index,grip,x,y;uint64_t seq;double age;
  kl_ovrp_controller_input_with_fire_history(hand,&b,&t,&index,&grip,&x,&y,&seq,&age);
  printf("%u %u %u %u %u %u %u %llu %llu %llu\n",i,b,t,f32(index),f32(grip),f32(x),f32(y),(unsigned long long)seq,(unsigned long long)d64(g_input[hand].optical_fire_press_time),(unsigned long long)d64(age));
 }return 0;
}
