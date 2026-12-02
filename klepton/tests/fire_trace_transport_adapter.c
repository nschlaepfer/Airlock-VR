#include <time.h>
#include <stdint.h>
#include <string.h>
static double test_time=100;
static uint64_t clock_reads,transport_reads,native_clock_reads;
int fire_test_clock(clockid_t clock,struct timespec *out) {(void)clock;++clock_reads;out->tv_sec=(time_t)test_time;out->tv_nsec=(long)((test_time-out->tv_sec)*1e9);return 0;}
#define clock_gettime fire_test_clock
#include "../runtime/xr/kl_ovrp.c"
#undef clock_gettime
#include "../runtime/xr/kl_hand_frame.h"
#include "../runtime/openvr/src/klvr_platform.h"
const char *kl_driver_target_name(void){return "alyx";}
void kl_xash_console_cmd(const char *s){(void)s;}
int fire_test_snapshot(int hand,kl_ovrp_input_snapshot *out) {++transport_reads;return kl_ovrp_controller_input_snapshot(hand,out);}
void fire_test_time(double now) {test_time=now;}
void fire_test_counts(uint64_t *a,uint64_t *b,uint64_t *c) {*a=clock_reads;*b=transport_reads;*c=native_clock_reads;}
double fire_test_native_now(void) {++native_clock_reads;return test_time;}
void fire_test_track(int h,int tracked) {float joints[26*7]={0};joints[13]=1;kl_ovrp_set_hand_motion_context_at(h,test_time,1,1,0,1,0,0,0,0,1,0,0,0,0,0,0);kl_hand_frame_publish(h,test_time,tracked?2:0,tracked?joints:NULL);}
void fire_test_publish(int h,int down,uint64_t epoch,uint64_t op,int invalidate) {
 kl_ovrp_input_operation_tag tag={epoch,op,(uint32_t)h,invalidate?KL_OVRP_INPUT_OPERATION_RESET:KL_OVRP_INPUT_OPERATION_UPDATE};
 if(invalidate)kl_ovrp_invalidate_optical_fire_traced(h,&tag,NULL);
 else kl_ovrp_set_controller_input_traced(h,KL_OVRP_RAW_OPTICAL_FIRE_MODE|(down?KL_OVRP_RAW_OPTICAL_FIRE:0),0,0,0,0,0,&tag,NULL);
}
