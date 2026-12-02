#include "../runtime/xr/kl_hand_gameplay.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>
static int checks;
#define CHECK(x) do {checks++;assert(x);} while(0)
int main(void) {
    kl_hand_gameplay_frame f;
    CHECK(!kl_hand_gameplay_read(1,&f));
    uint64_t first=kl_hand_gameplay_new_source(),second=kl_hand_gameplay_new_source();
    CHECK(first && second>first);
    CHECK(!kl_hand_gameplay_publish(first,KLHG_MAGAZINE_INSERTED,1));
    CHECK(kl_hand_gameplay_publish(first,KLHG_ACTIVATE,1));
    CHECK(kl_hand_gameplay_read(1,&f) && f.event==0);
    CHECK(kl_hand_gameplay_publish(first,KLHG_MAGAZINE_INSERTED,1.1));
    CHECK(kl_hand_gameplay_read(1.11,&f) && f.event==KLHG_MAGAZINE_INSERTED && f.event_time==1.1);
    uint64_t serial=f.sequence;
    CHECK(kl_hand_gameplay_publish(first,KLHG_HEARTBEAT,1.2));
    CHECK(kl_hand_gameplay_read(1.21,&f) && f.event_time==1.1 && f.sequence==serial);
    CHECK(!kl_hand_gameplay_publish(first,KLHG_ROUND_CHAMBERED,1.15));
    CHECK(kl_hand_gameplay_publish(first,KLHG_ROUND_CHAMBERED,1.3));
    CHECK(kl_hand_gameplay_read(1.31,&f) && f.event==KLHG_ROUND_CHAMBERED);
    CHECK(kl_hand_gameplay_publish(first,KLHG_CLEAR,1.4));
    CHECK(kl_hand_gameplay_read(1.41,&f) && !f.event);
    CHECK(kl_hand_gameplay_publish(first,KLHG_CHAMBER_EMPTY,1.5));
    CHECK(!kl_hand_gameplay_read(2,&f) && !f.event);
    CHECK(kl_hand_gameplay_publish(first,KLHG_HEARTBEAT,2.1));
    CHECK(kl_hand_gameplay_read(2.11,&f) && !f.event); // Heartbeats never revive stale cues.
    CHECK(kl_hand_gameplay_publish(second,KLHG_ACTIVATE,3));
    CHECK(!kl_hand_gameplay_publish(first,KLHG_ACTIVATE,3.1));
    CHECK(!kl_hand_gameplay_publish(first,KLHG_ROUND_CHAMBERED,3.1));
    CHECK(kl_hand_gameplay_read(3.1,&f) && f.source==second && !f.event);
    CHECK(!kl_hand_gameplay_publish(second,99,3.2));
    CHECK(!kl_hand_gameplay_publish(second,KLHG_ROUND_CHAMBERED,NAN));
    CHECK(!kl_hand_gameplay_publish(second+100,KLHG_ACTIVATE,3.2));
    CHECK(kl_hand_gameplay_publish(second,KLHG_MAGAZINE_INSERTED,3.2));
    CHECK(!kl_hand_gameplay_read(NAN,&f) && !f.event);
    CHECK(!kl_hand_gameplay_read(3.0,&f) && !f.event);
    CHECK(kl_hand_gameplay_publish(second,KLHG_HEARTBEAT,3.3));
    CHECK(kl_hand_gameplay_read(3.31,&f) && f.event==KLHG_MAGAZINE_INSERTED); // An old read cannot clear a newer publisher.
    CHECK(!kl_hand_gameplay_read(3.3,NULL));
    puts("Hand gameplay transport passed: source ownership, lease expiry, clear/reset, clocks and event freshness.");
    printf("%d checks; no gameplay control is written.\n",checks);
    return 0;
}
