// Include the unchanged production implementation in this test translation
// unit solely to seed unreachable counter limits; no test hooks enter the ABI.
#include "../runtime/xr/kl_hand_gameplay.c"
#include <assert.h>
#include <stddef.h>
#include <stdatomic.h>
#include <stdio.h>
static unsigned checks;
#define CHECK(x) do {checks++;assert(x);} while(0)
_Static_assert(sizeof(kl_hand_gameplay_frame)==48,"legacy ARM64 ABI");
_Static_assert(offsetof(kl_hand_gameplay_frame,event)==40,"legacy event ABI");
_Static_assert(sizeof(kl_hand_gameplay_event_stamp)==16,"stamp layout");
_Static_assert(sizeof(kl_hand_gameplay_context)==144,"additive snapshot layout");
static void reset_fixture(void) {
    pthread_mutex_lock(&lock);next_source=0;memset(&frame,0,sizeof frame);memset(&context,0,sizeof context);active=exhausted=0;pthread_mutex_unlock(&lock);
}
static kl_hand_gameplay_context snapshot(double now) {
    kl_hand_gameplay_context result;CHECK(kl_hand_gameplay_context_read(now,&result));
    CHECK(result.schema==1 && result.bytes==sizeof result);return result;
}
static int empty_stamps(kl_hand_gameplay_context f) {
    return !f.present_events && !f.grab_state && !f.magazine_inserted.sequence && !f.round_chambered.sequence
        && !f.chamber_empty.sequence && !f.grab_started.sequence && !f.grab_ended.sequence;
}
static void lifecycle(void) {
    reset_fixture();kl_hand_gameplay_context c,old;kl_hand_gameplay_frame legacy;
    memset(&c,0xff,sizeof c);CHECK(!kl_hand_gameplay_context_read(1,&c) && !c.schema && !c.source);
    uint64_t source=kl_hand_gameplay_new_source();CHECK(source==1);
    CHECK(kl_hand_gameplay_publish(source,KLHG_ACTIVATE,1));c=snapshot(1);CHECK(empty_stamps(c));
    CHECK(kl_hand_gameplay_publish(source,KLHG_MAGAZINE_INSERTED,1.01));c=snapshot(1.01);
    const kl_hand_gameplay_event_stamp inserted=c.magazine_inserted;const uint64_t generation=c.generation;
    CHECK(inserted.sequence==1 && inserted.time==1.01 && c.present_events==KLHG_CONTEXT_INSERTED);
    CHECK(kl_hand_gameplay_read(1.01,&legacy));const kl_hand_gameplay_frame before=legacy;
    CHECK(kl_hand_gameplay_publish(source,KLHG_TWO_HAND_PISTOL_GRAB_START,1.02));c=snapshot(1.02);
    CHECK(c.grab_state==KLHG_GRAB_STARTED && c.grab_started.sequence==2 && c.grab_started.time==1.02);
    CHECK(kl_hand_gameplay_publish(source,KLHG_TWO_HAND_PISTOL_GRAB_END,1.03));c=snapshot(1.03);
    CHECK(c.grab_state==KLHG_GRAB_ENDED && c.grab_ended.sequence==3);
    CHECK(kl_hand_gameplay_publish(source,KLHG_TWO_HAND_PISTOL_GRAB_START,1.04));c=snapshot(1.04);
    CHECK(c.grab_started.sequence==4 && c.grab_ended.sequence==3 && c.grab_state==KLHG_GRAB_STARTED);
    CHECK(c.magazine_inserted.sequence==inserted.sequence && c.magazine_inserted.time==inserted.time && c.generation==generation);
    CHECK(kl_hand_gameplay_read(1.04,&legacy));CHECK(legacy.event==before.event && legacy.sequence==before.sequence && legacy.event_time==before.event_time && legacy.generation==before.generation);
    // Repeated starts/ends remain actual event observations, not fabricated
    // cycles or repeated failed attempts. No cycle/attempt counter is exposed.
    CHECK(kl_hand_gameplay_publish(source,KLHG_TWO_HAND_PISTOL_GRAB_START,1.04));c=snapshot(1.04);
    CHECK(c.grab_started.sequence==5 && c.grab_ended.sequence==3 && c.grab_state==KLHG_GRAB_STARTED);
    CHECK(kl_hand_gameplay_publish(source,KLHG_TWO_HAND_PISTOL_GRAB_END,1.05));
    CHECK(kl_hand_gameplay_publish(source,KLHG_TWO_HAND_PISTOL_GRAB_END,1.05));c=snapshot(1.05);
    CHECK(c.grab_started.sequence==5 && c.grab_ended.sequence==7 && c.grab_state==KLHG_GRAB_ENDED);
    CHECK(kl_hand_gameplay_publish(source,KLHG_ROUND_CHAMBERED,1.06));
    CHECK(kl_hand_gameplay_publish(source,KLHG_CHAMBER_EMPTY,1.07));c=snapshot(1.07);
    CHECK(c.present_events==31 && c.magazine_inserted.sequence==1 && c.round_chambered.sequence==8 && c.chamber_empty.sequence==9);
    CHECK(c.round_chambered.time==1.06 && c.chamber_empty.time==1.07 && c.grab_ended.time==1.05);
    CHECK(kl_hand_gameplay_publish(source,KLHG_HEARTBEAT,1.1));old=snapshot(1.09);
    CHECK(old.heartbeat_age<0 && old.read_time==1.09 && old.heartbeat_time==1.1 && old.magazine_inserted.time==1.01);
    CHECK(!kl_hand_gameplay_context_read(1.05,&c));c=snapshot(1.11);CHECK(c.sequence==old.sequence && c.generation==old.generation);
    CHECK(!kl_hand_gameplay_context_read(NAN,&c));CHECK(snapshot(1.11).magazine_inserted.sequence==1);
    CHECK(!kl_hand_gameplay_context_read(INFINITY,&c));CHECK(!kl_hand_gameplay_context_read(1.11,NULL));
    // The legacy HUD stays unchanged on rejected publisher clocks; new history
    // clears independently and cannot be resurrected by a heartbeat.
    kl_hand_gameplay_frame old_legacy;CHECK(kl_hand_gameplay_read(1.11,&old_legacy));

    CHECK(!kl_hand_gameplay_publish(source,KLHG_ROUND_CHAMBERED,1.05));c=snapshot(1.11);
    CHECK(empty_stamps(c) && c.generation>old.generation && c.sequence==old.sequence);
    CHECK(kl_hand_gameplay_read(1.11,&legacy) && !memcmp(&legacy,&old_legacy,sizeof legacy));
    CHECK(kl_hand_gameplay_publish(source,KLHG_HEARTBEAT,1.12));CHECK(empty_stamps(snapshot(1.12)));
    CHECK(kl_hand_gameplay_publish(source,KLHG_MAGAZINE_INSERTED,1.13));old=snapshot(1.13);
    CHECK(old.magazine_inserted.sequence==10);
    CHECK(!kl_hand_gameplay_publish(source,99,1.14));CHECK(snapshot(1.14).generation==old.generation);
    CHECK(!kl_hand_gameplay_publish(source,KLHG_HEARTBEAT,NAN));c=snapshot(1.14);CHECK(empty_stamps(c) && c.generation>old.generation);
    CHECK(kl_hand_gameplay_publish(source,KLHG_ACTIVATE,1.15));c=snapshot(1.15);CHECK(empty_stamps(c) && c.sequence==10);
    CHECK(kl_hand_gameplay_publish(source,KLHG_TWO_HAND_PISTOL_GRAB_END,1.16));c=snapshot(1.16);
    CHECK(c.grab_state==KLHG_GRAB_ENDED && !c.grab_started.sequence && c.grab_ended.sequence==11);
    CHECK(kl_hand_gameplay_publish(source,KLHG_CLEAR,1.17));CHECK(empty_stamps(snapshot(1.17)));
    CHECK(kl_hand_gameplay_publish(source,KLHG_MAGAZINE_INSERTED,1.18));old=snapshot(1.18);
    CHECK(!kl_hand_gameplay_context_read(1.7,&c) && !c.source);
    CHECK(!kl_hand_gameplay_context_read(1.7,&c));CHECK(!kl_hand_gameplay_read(1.7,&legacy));
    CHECK(kl_hand_gameplay_publish(source,KLHG_HEARTBEAT,1.71));c=snapshot(1.71);
    CHECK(empty_stamps(c) && c.generation>old.generation && c.sequence==old.sequence);
    CHECK(kl_hand_gameplay_publish(source,KLHG_TWO_HAND_PISTOL_GRAB_START,1.72));old=snapshot(1.72);
    uint64_t newer=kl_hand_gameplay_new_source();CHECK(kl_hand_gameplay_publish(newer,KLHG_ACTIVATE,1.73));c=snapshot(1.73);
    CHECK(c.source==newer && c.generation>old.generation && c.sequence==old.sequence && empty_stamps(c));
    CHECK(kl_hand_gameplay_publish(newer,KLHG_MAGAZINE_INSERTED,1.74));old=snapshot(1.74);
    CHECK(!kl_hand_gameplay_publish(source,KLHG_ACTIVATE,1.75));CHECK(!kl_hand_gameplay_publish(source,KLHG_TWO_HAND_PISTOL_GRAB_START,1.75));
    CHECK(!kl_hand_gameplay_publish(source,KLHG_HEARTBEAT,NAN));c=snapshot(1.75);
    CHECK(c.source==newer && c.generation==old.generation && c.magazine_inserted.sequence==old.magazine_inserted.sequence);
    CHECK(!kl_hand_gameplay_publish(newer+100,KLHG_ACTIVATE,1.75));CHECK(!kl_hand_gameplay_publish(0,KLHG_CLEAR,1.75));
    CHECK(!kl_hand_gameplay_publish(newer,-1,1.75));CHECK(snapshot(1.75).generation==old.generation);
    CHECK(!kl_hand_gameplay_publish(newer,KLHG_HEARTBEAT,-1));CHECK(empty_stamps(snapshot(1.75)));
}
static void counters(void) {
    for(int which=0;which<3;which++) {
        reset_fixture();uint64_t source=kl_hand_gameplay_new_source();CHECK(kl_hand_gameplay_publish(source,KLHG_ACTIVATE,1));
        if(which==0) {context.sequence=UINT64_MAX-1;CHECK(kl_hand_gameplay_publish(source,KLHG_TWO_HAND_PISTOL_GRAB_START,1.1));CHECK(snapshot(1.1).sequence==UINT64_MAX);}
        if(which==1) context.generation=UINT64_MAX;
        if(which==2) frame.generation=UINT64_MAX;
        CHECK(!kl_hand_gameplay_publish(source,which==0?KLHG_TWO_HAND_PISTOL_GRAB_END:KLHG_CLEAR,1.2));
        kl_hand_gameplay_context c;kl_hand_gameplay_frame f;
        CHECK(!kl_hand_gameplay_context_read(1.2,&c) && !c.source);CHECK(!kl_hand_gameplay_read(1.2,&f));
        CHECK(!kl_hand_gameplay_publish(source,KLHG_ACTIVATE,1.3));CHECK(exhausted);
    }
    reset_fixture();uint64_t source=kl_hand_gameplay_new_source();CHECK(kl_hand_gameplay_publish(source,KLHG_ACTIVATE,1));
    frame.sequence=UINT64_MAX;CHECK(kl_hand_gameplay_publish(source,KLHG_TWO_HAND_PISTOL_GRAB_START,1.1));
    CHECK(!kl_hand_gameplay_publish(source,KLHG_MAGAZINE_INSERTED,1.2) && exhausted);
    reset_fixture();next_source=9007199254740990ULL;CHECK(kl_hand_gameplay_new_source()==9007199254740991ULL);CHECK(kl_hand_gameplay_new_source()==0);
}
static atomic_int failures,finished;
static uint64_t live_source;
static void *grabs(void *unused) {
    (void)unused;
    for(int i=0;i<3000;i++) {
        if(!kl_hand_gameplay_publish(live_source,KLHG_TWO_HAND_PISTOL_GRAB_START,100.1)) atomic_fetch_add(&failures,1);
        if(!kl_hand_gameplay_publish(live_source,KLHG_TWO_HAND_PISTOL_GRAB_END,100.1)) atomic_fetch_add(&failures,1);
    }
    atomic_fetch_add(&finished,1);return NULL;
}
static void *reloads(void *unused) {
    (void)unused;
    for(int i=0;i<3000;i++) for(int event=2;event<=4;event++) if(!kl_hand_gameplay_publish(live_source,event,100.1)) atomic_fetch_add(&failures,1);
    atomic_fetch_add(&finished,1);return NULL;
}
static void *reader(void *unused) {
    (void)unused;uint64_t last=0;
    do {
        kl_hand_gameplay_context c;
        if(!kl_hand_gameplay_context_read(100.1,&c)) {atomic_fetch_add(&failures,1);continue;}
        if(c.schema!=1 || c.bytes!=sizeof c || c.source!=live_source || c.sequence<last || c.generation!=1) atomic_fetch_add(&failures,1);
        const kl_hand_gameplay_event_stamp stamps[]={c.magazine_inserted,c.round_chambered,c.chamber_empty,c.grab_started,c.grab_ended};
        for(int i=0;i<5;i++) if(stamps[i].sequence>c.sequence || (stamps[i].sequence && stamps[i].time!=100.1)) atomic_fetch_add(&failures,1);
        if(c.grab_state==KLHG_GRAB_STARTED && c.grab_started.sequence<=c.grab_ended.sequence) atomic_fetch_add(&failures,1);
        if(c.grab_state==KLHG_GRAB_ENDED && c.grab_ended.sequence<=c.grab_started.sequence) atomic_fetch_add(&failures,1);
        last=c.sequence;
    } while(atomic_load(&finished)<2);
    return NULL;
}
static void concurrent(void) {
    reset_fixture();live_source=kl_hand_gameplay_new_source();CHECK(kl_hand_gameplay_publish(live_source,KLHG_ACTIVATE,100));
    pthread_t a,b,c;CHECK(!pthread_create(&a,NULL,grabs,NULL));CHECK(!pthread_create(&b,NULL,reloads,NULL));CHECK(!pthread_create(&c,NULL,reader,NULL));
    CHECK(!pthread_join(a,NULL));CHECK(!pthread_join(b,NULL));CHECK(!pthread_join(c,NULL));CHECK(atomic_load(&failures)==0);
    kl_hand_gameplay_context f=snapshot(100.1);CHECK(f.sequence==15000 && f.present_events==31);
    kl_hand_gameplay_frame old;CHECK(kl_hand_gameplay_read(100.1,&old) && old.sequence==9000);
}
int main(void){lifecycle();counters();concurrent();printf("%u context checks; 15000 concurrent accepted events; legacy ABI unchanged. Host transport only.\n",checks);return 0;}
