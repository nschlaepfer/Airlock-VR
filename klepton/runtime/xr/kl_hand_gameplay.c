#include "kl_hand_gameplay.h"
#include <math.h>
#include <pthread.h>
#include <string.h>

static pthread_mutex_t lock=PTHREAD_MUTEX_INITIALIZER;
static uint64_t next_source;
static kl_hand_gameplay_frame frame;
static kl_hand_gameplay_context context;
static int active,exhausted;
static const double lease=0.35;

uint64_t kl_hand_gameplay_new_source(void) {
    pthread_mutex_lock(&lock);
    // Exactly representable as a Lua number; never wrap and reuse an old owner.
    uint64_t result=next_source<9007199254740991ULL ? ++next_source:0;
    pthread_mutex_unlock(&lock);return result;
}
static void clear_history(void) {
    context.present_events=0;context.grab_state=KLHG_GRAB_UNKNOWN;
    context.magazine_inserted=(kl_hand_gameplay_event_stamp){0};
    context.round_chambered=(kl_hand_gameplay_event_stamp){0};
    context.chamber_empty=(kl_hand_gameplay_event_stamp){0};
    context.grab_started=(kl_hand_gameplay_event_stamp){0};
    context.grab_ended=(kl_hand_gameplay_event_stamp){0};
}
static void fail_closed(void) {
    exhausted=1;active=0;frame.event=0;frame.event_time=0;clear_history();
}
static int forget_context(void) {
    clear_history();
    if(context.generation==UINT64_MAX) {fail_closed();return 0;}
    context.generation++;return 1;
}
static int forget_event(void) {
    frame.event=0;frame.event_time=0;
    if(frame.generation==UINT64_MAX || !forget_context()) {fail_closed();return 0;}
    frame.generation++;return 1;
}
static void remember(int event,double now) {
    const kl_hand_gameplay_event_stamp stamp={++context.sequence,now};
    switch(event) {
    case KLHG_MAGAZINE_INSERTED:context.magazine_inserted=stamp;context.present_events|=KLHG_CONTEXT_INSERTED;break;
    case KLHG_ROUND_CHAMBERED:context.round_chambered=stamp;context.present_events|=KLHG_CONTEXT_CHAMBERED;break;
    case KLHG_CHAMBER_EMPTY:context.chamber_empty=stamp;context.present_events|=KLHG_CONTEXT_EMPTY;break;
    case KLHG_TWO_HAND_PISTOL_GRAB_START:
        context.grab_started=stamp;context.present_events|=KLHG_CONTEXT_GRAB_STARTED;context.grab_state=KLHG_GRAB_STARTED;break;
    case KLHG_TWO_HAND_PISTOL_GRAB_END:
        context.grab_ended=stamp;context.present_events|=KLHG_CONTEXT_GRAB_ENDED;context.grab_state=KLHG_GRAB_ENDED;break;
    }
}
int kl_hand_gameplay_publish(uint64_t source,int event,double now) {
    if(!source || event<KLHG_ACTIVATE || event>KLHG_TWO_HAND_PISTOL_GRAB_END) return 0;
    pthread_mutex_lock(&lock);
    int accepted=0;
    if(exhausted || source>next_source) goto done;
    if(!isfinite(now) || now<0) {
        // Only a current producer can invalidate its own additive history.
        // Malformed/late reads or an old VM cannot erase a newer source.
        if(source==frame.source) (void)forget_context();
        goto done;
    }
    if(event==KLHG_ACTIVATE) {
        // A late callback from an older VM/chunk cannot reclaim the live source.
        if(source<frame.source) goto done;
        if(source==frame.source && now<frame.heartbeat_time) {(void)forget_context();goto done;}
        frame.source=source;frame.heartbeat_time=now;active=1;
        if(forget_event()) accepted=1;
        goto done;
    }
    if(source!=frame.source) goto done;
    if(now<frame.heartbeat_time) {(void)forget_context();goto done;}
    if((!active || now-frame.heartbeat_time>lease) && !forget_event()) goto done;
    const int old_event=event>=KLHG_MAGAZINE_INSERTED && event<=KLHG_CHAMBER_EMPTY;
    const int context_event=old_event || event==KLHG_TWO_HAND_PISTOL_GRAB_START || event==KLHG_TWO_HAND_PISTOL_GRAB_END;
    if(context_event && (context.sequence==UINT64_MAX || (old_event && frame.sequence==UINT64_MAX))) {
        fail_closed();goto done;
    }
    frame.heartbeat_time=now;active=1;
    if(event==KLHG_CLEAR) {if(!forget_event()) goto done;}
    else if(context_event) {
        remember(event,now);
        // The old HUD continues to see only insertion/chamber/empty cues.
        // Grab callbacks preserve its event, time, sequence and generation.
        if(old_event) {frame.event=event;frame.event_time=now;frame.sequence++;}
    }
    accepted=1;
done:
    pthread_mutex_unlock(&lock);return accepted;
}
static int readable(double now) {
    const double age=now-frame.heartbeat_time;
    const int valid=active && !exhausted && now>=frame.heartbeat_time-0.02 && age<=lease;
    // A renderer may have captured its clock before a newer server callback.
    // Reject that read without erasing newer evidence. Only a forward expiry
    // invalidates context; repeated failed reads cannot repeatedly advance it.
    if(!valid && active && age>lease) {active=0;(void)forget_event();}
    return valid;
}
int kl_hand_gameplay_read(double now,kl_hand_gameplay_frame *out) {
    if(!out) return 0;
    memset(out,0,sizeof *out);
    if(!isfinite(now)) return 0;
    pthread_mutex_lock(&lock);
    const int valid=readable(now);
    if(valid) *out=frame;
    pthread_mutex_unlock(&lock);return valid;
}
int kl_hand_gameplay_context_read(double now,kl_hand_gameplay_context *out) {
    if(!out) return 0;
    memset(out,0,sizeof *out);
    if(!isfinite(now)) return 0;
    pthread_mutex_lock(&lock);
    const int valid=readable(now);
    if(valid) {
        *out=context;out->schema=KLHG_CONTEXT_SCHEMA;out->bytes=sizeof *out;
        out->source=frame.source;out->heartbeat_time=frame.heartbeat_time;
        out->heartbeat_age=now-frame.heartbeat_time;out->read_time=now;
    }
    pthread_mutex_unlock(&lock);return valid;
}
