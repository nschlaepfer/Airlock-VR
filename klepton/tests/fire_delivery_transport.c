// Host test adapter: actual production transport, deterministic monotonic time.
// Only unrelated configuration/console hooks are stubbed. No game/device calls.
#include <time.h>
static double test_now;
static int test_clock(clockid_t clock, struct timespec *out) {
    (void)clock;
    out->tv_sec = (time_t)test_now;
    out->tv_nsec = (long)((test_now - out->tv_sec) * 1e9);
    return 0;
}
#define clock_gettime test_clock
#include "../runtime/xr/kl_ovrp.c"
#undef clock_gettime

const char *kl_driver_target_name(void) { return "alyx"; }
void kl_xash_console_cmd(const char *command) { (void)command; }
int kl_env_int(const char *name, int fallback) { (void)name; return fallback; }

void test_fire_transport_reset(void) {
    test_now = 100;
    for (int hand = 0; hand < 2; ++hand) {
        pthread_mutex_lock(&g_input_mu[hand]);
        g_input[hand] = (klovrp_input_state){0};
        pthread_mutex_unlock(&g_input_mu[hand]);
    }
    g_poke_n = 0; // Ignore any environment-provided scripted input in this test.
}
void test_fire_publish(double time, int hand, uint32_t buttons, int invalidate) {
    test_now = 100 + time;
    if (invalidate) kl_ovrp_invalidate_optical_fire(hand);
    kl_ovrp_set_controller_input(hand, buttons, 0, 0, 0, 0, 0);
}
void test_fire_read(double time, int hand, uint64_t *sequence, double *age, int *down) {
    test_now = 100 + time;
    uint32_t buttons = 0;
    kl_ovrp_controller_input_with_fire_history(hand, &buttons, NULL, NULL, NULL,
                                             NULL, NULL, sequence, age);
    *down = (buttons & KL_OVRP_RAW_OPTICAL_FIRE) != 0;
}
uint64_t test_fire_sequence(double time, int hand) {
    uint64_t sequence; double age; int down;
    test_fire_read(time, hand, &sequence, &age, &down);
    return sequence;
}
