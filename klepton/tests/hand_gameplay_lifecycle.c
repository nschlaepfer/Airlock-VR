#include "../runtime/xr/kl_hand_gameplay.h"
#include <math.h>
#include <stdio.h>
static unsigned checks,failures;
#define CHECK(ok,msg) do {checks++;if(!(ok)){failures++;fprintf(stderr,"FAIL: %s\n",msg);}}while(0)
int main(void) {
    kl_hand_gameplay_frame before, stale, after;
    for (int event=KLHG_MAGAZINE_INSERTED;event<=KLHG_CHAMBER_EMPTY;event++) {
        uint64_t source=kl_hand_gameplay_new_source();
        double captured=10.0*event;
        CHECK(kl_hand_gameplay_publish(source,KLHG_ACTIVATE,captured),"source activated");
        // The renderer captures its frame clock, then a server callback
        // publishes while it processes hands. Reading the old clock must not
        // erase a newer event for subsequent readers.
        CHECK(kl_hand_gameplay_publish(source,event,captured+0.04),"new event accepted");
        CHECK(kl_hand_gameplay_read(captured+0.04,&before),"new event visible");
        CHECK(!kl_hand_gameplay_read(captured,&stale) && stale.event==0,"old reader cannot consume future event");
        CHECK(kl_hand_gameplay_read(captured+0.05,&after),"old reader cannot deactivate current source");
        CHECK(after.event==event && after.sequence==before.sequence && after.generation==before.generation,"old read cannot mutate newer publication");
        CHECK(!kl_hand_gameplay_read(NAN,&stale) && !stale.event,"invalid read is empty");
        CHECK(kl_hand_gameplay_read(captured+0.06,&after) && after.event==event,"invalid read cannot erase valid publisher state");
        CHECK(kl_hand_gameplay_publish(source,KLHG_HEARTBEAT,captured+0.1),"heartbeat accepted");
        CHECK(kl_hand_gameplay_read(captured+0.1,&after) && after.event_time==captured+0.04,"heartbeat preserves original observation time");
        CHECK(!kl_hand_gameplay_read(captured+0.5,&after),"actual lease expiry still clears context");
        CHECK(kl_hand_gameplay_publish(source,KLHG_HEARTBEAT,captured+0.6),"new heartbeat accepted after suspension");
        CHECK(kl_hand_gameplay_read(captured+0.6,&after) && !after.event,"expired event cannot return on heartbeat");
        CHECK(!kl_hand_gameplay_publish(source,event,captured+0.2),"out-of-order publisher remains rejected");
    }
    printf("%u gameplay lifecycle checks; %u failures. Host transport only.\n",checks,failures);
    return failures?1:0;
}
