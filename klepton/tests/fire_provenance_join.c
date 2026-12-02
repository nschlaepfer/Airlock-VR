// Test-only adapter around actual production input transport. No guest code.
#include <time.h>
static double test_now=100;
static int test_clock(clockid_t id,struct timespec *out) {
    (void)id;out->tv_sec=(time_t)test_now;
    out->tv_nsec=(long)((test_now-(double)out->tv_sec)*1e9);return 0;
}
#define clock_gettime test_clock
#include "../runtime/xr/kl_ovrp.c"
#undef clock_gettime
const char *kl_driver_target_name(void){return "alyx";}
void kl_xash_console_cmd(const char *command){(void)command;}
int kl_env_int(const char *name,int fallback){(void)name;return fallback;}
void test_provenance_join_reset(void) {
    test_now=100;g_poke_n=0;
    for(int h=0;h<2;h++) {
        pthread_mutex_lock(&g_input_mu[h]);memset(&g_input[h],0,sizeof(g_input[h]));pthread_mutex_unlock(&g_input_mu[h]);
        __atomic_store_n(&g_hand_set[h],1,__ATOMIC_RELEASE);
    }
}
void test_provenance_join_clock(double time){test_now=time;}
