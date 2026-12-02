#include "../runtime/xr/kl_hand_gameplay.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <string.h>
uint64_t baseline_new_source(void);
int baseline_publish(uint64_t,int,double);
int baseline_read(double,kl_hand_gameplay_frame *);
static unsigned checks;
static void same_read(double time) {
    kl_hand_gameplay_frame a,b;int old=baseline_read(time,&a),current=kl_hand_gameplay_read(time,&b);
    assert(old==current && memcmp(&a,&b,sizeof a)==0);checks++;
}
int main(void) {
    double now=1;uint64_t source=0,previous=0;
    for(unsigned i=0;i<20000;i++) {
        if(i%137==0) {previous=source;source=kl_hand_gameplay_new_source();assert(source==baseline_new_source());checks++;}
        now+=0.001;
        int event=i%17==0?KLHG_ACTIVATE:(int)(i%6);
        uint64_t owner=i%23==0?previous:source;
        double publish_time=i%43==0?NAN:i%37==0?now-0.1:now;
        assert(baseline_publish(owner,event,publish_time)==kl_hand_gameplay_publish(owner,event,publish_time));checks++;
        same_read(i%31==0?NAN:i%29==0?now-0.04:now);
        if(i%149==0) {same_read(now+0.4);now+=0.5;}
        // Preserve the original arithmetic at the tolerated future boundary.
        if(i%113==0) {same_read(now-0.02);same_read(nextafter(now-0.02,-INFINITY));}
    }
    printf("%u exact legacy publication/read/layout comparisons passed against frozen preimage.\n",checks);return 0;
}
