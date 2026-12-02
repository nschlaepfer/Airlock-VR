#include "kl_game_space.h"
#include <math.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
static unsigned checks,failures;
static void check(int ok,const char *why) {checks++;if(!ok){failures++;fprintf(stderr,"FAIL %s\n",why);}}
static float pose[12]={1,0,0,934.651f,0,1,0,435.716f,0,0,1,336.884f};
static int32_t hands[4]={0,1,1,0};
static uint64_t source,epoch;
static _Atomic unsigned mixed,reads;
static void *writer(void *unused) {
    (void)unused;
    for(int i=1;i<=100000;i++) {
        float x=(float)(i%257),m[12]={1,0,0,x,0,1,0,2*x,0,0,1,-x};
        if(!kl_game_space_publish(source,epoch,1000+i*0.000001,m,hands))atomic_fetch_add(&mixed,1);
    }
    return NULL;
}
static void *reader(void *unused) {
    (void)unused;
    for(int i=0;i<100000;i++) {
        kl_game_space_frame f;int ok=kl_game_space_read(1000.2,&f);float x=f.world_from_anchor[3];
        if(!ok || f.source!=source || f.epoch!=epoch || f.world_from_anchor[7]!=2*x
           || f.world_from_anchor[11]!=-x || f.literal_for_hand[0]!=1 || f.literal_for_hand[1]!=0)
            atomic_fetch_add(&mixed,1);
        if(ok) {
            /* A publisher may replace the revision after the read. Confirming
             * the old snapshot must never erase its newer registration. */
            (void)kl_game_space_confirm(1000.2,&f,f.world_from_anchor);
            if(!kl_game_space_read(1000.2,&f))atomic_fetch_add(&mixed,1);
        }
        atomic_fetch_add(&reads,1);
    }
    return NULL;
}
int main(void) {
    kl_game_space_frame a,b;
    check(!kl_game_space_read(1,&a),"no fabricated startup space");
    source=kl_game_space_new_source();check(source!=0,"allocate source");
    check(!kl_game_space_activate(source+1,10),"unallocated source refused");
    epoch=kl_game_space_activate(source,10);check(epoch!=0,"activate world");
    check(!kl_game_space_read(10,&a),"activation alone does not register a pose");
    check(kl_game_space_publish(source,epoch,10.01,pose,hands),"publish game registration");
    check(kl_game_space_read(10.02,&a),"fresh read");
    check(a.literal_for_hand[0]==1 && a.literal_for_hand[1]==0,"physical hand mapping");
    int32_t swapped[4]={1,0,0,1};
    check(kl_game_space_publish(source,epoch,10.01,pose,swapped),"enumeration order independent");
    check(kl_game_space_read(10.02,&b) && b.revision==a.revision && b.sequence==a.sequence,"duplicate packet idempotent");
    float equal[12];memcpy(equal,pose,sizeof pose);equal[1]=-0.0f;
    check(kl_game_space_publish(source,epoch,10.01,equal,hands),"negative zero accepted");
    check(kl_game_space_read(10.02,&b) && b.revision==a.revision && b.sequence==a.sequence,"equivalent negative zero cannot invalidate a movement epoch");
    float moved[12];memcpy(moved,pose,sizeof pose);moved[3]+=5;
    check(kl_game_space_publish(source,epoch,10.01,moved,hands),"same-time corrected game anchor accepted");
    check(kl_game_space_read(10.02,&b) && b.revision>a.revision,"same-time anchor correction creates new revision");a=b;
    check(!kl_game_space_publish(source,epoch,10,pose,hands),"old observation refused");
    check(!kl_game_space_read(9.5,&b),"old reader cannot use future geometry");
    check(kl_game_space_read(10.02,&b) && b.revision==a.revision,"old reader does not erase a newer publication");
    check(kl_game_space_publish(source,epoch,10.2,pose,hands),"later observation accepted");
    check(kl_game_space_read(10.21,&a),"fresh baseline");
    check(!kl_game_space_read(10.56,&b) && b.revision>a.revision,"expiry invalidates revision");
    check(b.world_from_anchor[0]==0 && b.literal_for_hand[0]==-1,"unavailable read contains no stale geometry");
    a=b;check(kl_game_space_publish(source,epoch,10.6,pose,hands),"publication can recover a live activation");
    check(kl_game_space_read(10.61,&b) && b.revision>a.revision,"recovery cannot resume old intent revision");a=b;
    check(kl_game_space_publish(source,epoch,11,pose,hands),"unread publication gap accepted");
    check(kl_game_space_read(11.01,&b) && b.revision>a.revision,"unread lease gap still changes revision");
    for(int bad=0;bad<6;bad++) {
        float m[12];memcpy(m,pose,sizeof m);int32_t h[4];memcpy(h,hands,sizeof h);
        if(bad==0)m[0]=NAN;
        if(bad==1)m[0]=-1;
        if(bad==2)m[0]=2;
        if(bad==3)m[3]=INFINITY;
        if(bad==4)h[2]=h[0];
        if(bad==5)h[1]=0;
        double t=12+bad;
        check(kl_game_space_publish(source,epoch,t,m,h),"current invalid observation accepted as loss");
        check(!kl_game_space_read(t,&a),"invalid rigid pose or hand mapping unavailable");
        check(kl_game_space_publish(source,epoch,t+.1,pose,hands),"recover after malformed observation");
        check(kl_game_space_read(t+.1,&a),"recovered geometry usable under new revision");
    }
    check(kl_game_space_publish(source,epoch,20,NULL,NULL),"explicit unavailable frame");
    check(!kl_game_space_read(20,&a),"explicit loss unavailable");
    check(kl_game_space_publish(source,epoch,20.1,pose,hands),"missing-geometry recovery");
    uint64_t old_epoch=epoch;epoch=kl_game_space_activate(source,21);
    check(epoch && epoch!=old_epoch,"reactivation returns a new world token");
    check(!kl_game_space_publish(source,old_epoch,21.1,pose,hands),"late old-world callback refused");
    check(!kl_game_space_stop(source,old_epoch,21.2),"late old-world stop cannot stop new world");
    check(kl_game_space_publish(source,epoch,21.1,pose,hands),"new world publishes");
    check(kl_game_space_stop(source,epoch,21.2),"current world stops");
    check(!kl_game_space_publish(source,epoch,21.3,pose,hands),"stopped token cannot revive itself");
    uint64_t old_source=source;source=kl_game_space_new_source();epoch=kl_game_space_activate(source,22);
    check(epoch!=0,"new VM owns context");
    check(!kl_game_space_activate(old_source,23),"retired VM cannot reclaim ownership");
    check(!kl_game_space_publish(source,epoch,NAN,pose,hands),"bad clock refused");
    check(!kl_game_space_read(NAN,&a),"bad reader clock refused");
    old_epoch=epoch;epoch=kl_game_space_activate(source,0.25);
    check(epoch && epoch!=old_epoch,"explicit activation starts a corrected clock domain");
    check(!kl_game_space_publish(source,old_epoch,23,pose,hands),"old clock-domain callback cannot overwrite corrected world");
    check(kl_game_space_publish(source,epoch,0.3,pose,hands),"fresh corrected-clock publication accepted");
    check(kl_game_space_read(0.31,&a),"corrected clock does not wait for old time to catch up");
    check(kl_game_space_confirm(0.31,&a,pose),"current engine matrix confirms the borrowed registration");
    b=a;b.world_from_anchor[3]+=1;
    check(!kl_game_space_confirm(0.31,&b,moved),"corrupted borrowed geometry refused");
    check(kl_game_space_read(0.31,&b) && b.revision==a.revision,"corrupt caller cannot invalidate current registration");
    check(kl_game_space_confirm(0.31,&a,equal),"signed zero matches current engine geometry");
    check(!kl_game_space_confirm(0.31,&a,moved),"changed live anchor rejects still-fresh periodic registration");
    check(!kl_game_space_read(0.31,&b) && b.revision>a.revision,"query-time mismatch invalidates the old revision immediately");
    check(kl_game_space_publish(source,epoch,0.32,moved,hands),"publisher catches up with changed live anchor");
    check(kl_game_space_read(0.33,&b),"changed anchor becomes available again");
    check(!kl_game_space_confirm(0.33,&a,NULL),"old callback cannot certify an old revision");
    check(kl_game_space_confirm(0.33,&b,moved),"old callback cannot erase a newer revision");
    check(!kl_game_space_confirm(0.1,&b,NULL),"old clock cannot invalidate newer engine geometry");
    check(kl_game_space_confirm(0.33,&b,moved),"new registration survives old-clock callback");
    check(!kl_game_space_confirm(0.33,&b,NULL),"missing current engine anchor rejects registration");
    check(!kl_game_space_read(0.33,&a),"missing current anchor does not retain old geometry");
    check(kl_game_space_publish(source,epoch,0.4,pose,hands),"registration resumes after current-anchor loss");
    check(kl_game_space_read(0.41,&a),"fresh confirmation baseline");
    check(!kl_game_space_confirm(0.76,&a,pose),"expired registration cannot be certified by matching geometry alone");
    epoch=kl_game_space_activate(source,1000);float zero[12]={1,0,0,0,0,1,0,0,0,0,1,0};
    check(kl_game_space_publish(source,epoch,1000,zero,hands),"concurrent baseline");
    pthread_t threads[3];check(pthread_create(&threads[0],NULL,writer,NULL)==0,"writer starts");
    check(pthread_create(&threads[1],NULL,reader,NULL)==0,"reader one starts");
    check(pthread_create(&threads[2],NULL,reader,NULL)==0,"reader two starts");
    for(int i=0;i<3;i++)pthread_join(threads[i],NULL);
    check(!atomic_load(&mixed),"coherent owner/epoch/matrix/hand snapshots");
    printf("%u game-space checks, %u failures; %u concurrent reads, %u incoherent/failed operations. No physical acceptance.\n",checks,failures,atomic_load(&reads),atomic_load(&mixed));
    return failures!=0;
}
