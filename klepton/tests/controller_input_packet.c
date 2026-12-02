// Exercise the shipping controller publication/read path, including its private
// near-touch channel. Link with dead_strip so this host gate needs no game,
// renderer or device. Only the unrelated Xash console sink is substituted.
#include <stdatomic.h>
#include <stdint.h>
#include <pthread.h>
#include <time.h>
#include "../runtime/xr/kl_ovrp.c"

static unsigned console_commands;
const char *kl_driver_target_name(void) { return "hl1"; }
void kl_xash_console_cmd(const char *command) {
    if (!strcmp(command, "escape\n") || !strcmp(command, "changelevel c1a0\n"))
        console_commands++;
}
static unsigned passed, failed;
#define CHECK(c, label) do { if (c) passed++; else { failed++; fprintf(stderr, "FAIL: %s\n", label); } } while (0)

static klovrp_input_state pattern(int hand, int phase) {
    const float v = (float)(1 + 4 * hand + phase);
    return (klovrp_input_state) {
        .buttons = phase ? 0x00800000u : 0x00400000u,
        .touches = (uint32_t)(100 + 10 * hand + phase),
        .neartouches = (uint32_t)(100 + 10 * hand + phase),
        .index_trigger = v / 8, .hand_trigger = (v + 1) / 8,
        .stick_x = v / 8, .stick_y = -v / 8
    };
}
static int equal(klovrp_input_state a, klovrp_input_state b) {
    return a.buttons == b.buttons && a.touches == b.touches &&
        a.neartouches == b.neartouches && a.index_trigger == b.index_trigger &&
        a.hand_trigger == b.hand_trigger && a.stick_x == b.stick_x && a.stick_y == b.stick_y;
}
static void publish(int hand, klovrp_input_state v) {
    kl_ovrp_set_controller_input(hand, v.buttons, v.touches,
        v.index_trigger, v.hand_trigger, v.stick_x, v.stick_y);
}
static atomic_int ready, start;
static void rendezvous(void) {
    atomic_fetch_add(&ready, 1);
    while (!atomic_load(&start)) sched_yield();
}
static void *writer(void *unused) {
    (void)unused; rendezvous();
    for (int i = 0; i < 500000; ++i)
        for (int hand = 0; hand < 2; ++hand) publish(hand, pattern(hand, i & 1));
    return NULL;
}
struct reader_result { unsigned reads, mixed; };
static void *reader(void *opaque) {
    struct reader_result *result = opaque; rendezvous();
    for (unsigned i = 0; i < 250000; ++i) {
        int hand = i & 1;
        klovrp_input_state v;
        if (i & 2) {
            v = (klovrp_input_state){0};
            kl_ovrp_controller_input(hand, &v.buttons, &v.touches,
                &v.index_trigger, &v.hand_trigger, &v.stick_x, &v.stick_y);
            v.neartouches = v.touches;
        } else v = klovrp_input(hand);
        result->reads++;
        if (!equal(v, pattern(hand, 0)) && !equal(v, pattern(hand, 1))) result->mixed++;
    }
    return NULL;
}
int main(void) {
    unsetenv("KL_OVRP_POKE"); unsetenv("KL_XASH_GRIP_CMD"); unsetenv("KL_XASH_MENU_CMD");
    // Initialize the optional single-consumer diagnostic script before the
    // concurrent packet test. Script state is not the transport under test.
    g_poke_n = 0;
    for (int hand = 0; hand < 2; ++hand) {
        CHECK(equal(klovrp_input(hand), (klovrp_input_state){0}), "default neutral packet");
        publish(hand, pattern(hand, 0));
        CHECK(equal(klovrp_input(hand), pattern(hand, 0)), "all channels copied");
        CHECK(!kl_ovrp_controller_input(hand, NULL, NULL, NULL, NULL, NULL, NULL), "input alone does not invent tracked presence");
        __atomic_store_n(&g_hand_set[hand], 1, __ATOMIC_RELEASE);
        CHECK(kl_ovrp_controller_input(hand, NULL, NULL, NULL, NULL, NULL, NULL), "pose presence contract retained");
    }
    publish(-1, pattern(0, 1)); publish(2, pattern(0, 1));
    CHECK(!kl_ovrp_controller_input(-1, NULL,NULL,NULL,NULL,NULL,NULL), "negative hand rejected");
    CHECK(!kl_ovrp_controller_input(2, NULL,NULL,NULL,NULL,NULL,NULL), "out-of-range hand rejected");
    CHECK(equal(klovrp_input(0), pattern(0, 0)) && equal(klovrp_input(1), pattern(1, 0)), "invalid publications preserve both hands");

    pthread_t w, r[4]; struct reader_result results[4] = {0};
    int err = pthread_create(&w, NULL, writer, NULL); if (err) return 2;
    for (int i=0;i<4;i++) if (pthread_create(&r[i],NULL,reader,&results[i])) return 2;
    while (atomic_load(&ready)!=5) sched_yield();
    atomic_store(&start,1);
    pthread_join(w,NULL);
    unsigned total=0,mixed=0;
    for (int i=0;i<4;i++) { pthread_join(r[i],NULL); total+=results[i].reads; mixed+=results[i].mixed; }
    printf("Concurrent snapshots: %u, mixed packets: %u\n",total,mixed);
    CHECK(total==1000000, "concurrent fixture completed");
    CHECK(mixed==0, "each read belongs to one whole publication");

    // The script merges onto a local snapshot and cannot mutate the published
    // controls. Exercise both hand overrides and repeat reads.
    setenv("KL_OVRP_POKE","f0:A+RTRIG+LGRIP+UP",1);
    for(int h=0;h<2;h++) publish(h,(klovrp_input_state){0});
    g_poke_n=-1;
    klovrp_input_state right=klovrp_input(1), left=klovrp_input(0);
    CHECK((right.buttons & KL_OVRP_RAW_A) && right.index_trigger==1 && right.stick_y==1, "scripted right override retained");
    CHECK(left.hand_trigger==1 && left.index_trigger==0, "scripted left grip remains separate");
    g_poke_n=0;
    CHECK(equal(klovrp_input(0),(klovrp_input_state){0}) && equal(klovrp_input(1),(klovrp_input_state){0}), "script never overwrites frontend state");
    for(int h=0;h<2;h++) {
        uint32_t bit=h?KL_OVRP_RAW_BACK:KL_OVRP_RAW_START;
        kl_ovrp_set_controller_input(h,bit,0,0,0,0,0);
        kl_ovrp_set_controller_input(h,bit,0,0,0,0,0);
        kl_ovrp_set_controller_input(h,0,0,0,0,0,0);
    }
    CHECK(console_commands==2, "legacy menu/options remain rising-edge only");
    printf("controller input packet: %u passed, %u failed\n",passed,failed);
    return failed?1:0;
}
