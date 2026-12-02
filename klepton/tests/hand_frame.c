#include "kl_hand_frame.h"
#include <assert.h>
#include <math.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>

static atomic_int finished;
static void *writer(void *unused) {
    (void)unused;
    float pose[26*7]={0};
    for(int i=1;i<26;i++) pose[i*7+6]=1;
    for(int k=1;k<=20000;k++) {
        for(int i=1;i<26;i++) pose[i*7]=(float)k*0.001f;
        float reference[7]={pose[7]+0.03f,0.02f,-0.01f,0,0,0,2};
        if(k%100==0) kl_hand_frame_publish(1,100,0,NULL);
        kl_hand_frame_publish_reference(1,100,0x03fffffeu,0x03fffffeu,pose,reference);
    }
    atomic_store(&finished,1);return NULL;
}
int main(void) {
    kl_hand_frame f;
    assert(kl_hand_frame_read(0,100,&f)==0);
    float pose[26*7]={0};for(int i=1;i<26;i++) pose[i*7+6]=1;
    kl_hand_frame_publish(0,100,0x03fffffeu,pose);
    assert(kl_hand_frame_read(0,100.1,&f)==1 && f.tracked==0x03fffffeu);
    uint64_t initial=f.interruption;
    assert(initial>0);
    kl_hand_frame_publish(0,100,0,NULL);
    kl_hand_frame_publish(0,100,0,NULL);
    kl_hand_frame_publish(0,100,0x03fffffeu,pose);
    assert(kl_hand_frame_read(0,100,&f)==1 && f.interruption==initial+1);
    kl_hand_frame_reset(0);
    kl_hand_frame_publish(0,100,0x03fffffeu,pose);
    assert(kl_hand_frame_read(0,100,&f)==1 && f.interruption==initial+2);
    assert(kl_hand_frame_read(0,99.95,&f)==1);
    assert(kl_hand_frame_read(0,99.8,&f)==-1);
    assert(kl_hand_frame_read(0,100.2,&f)==-1);
    kl_hand_frame_publish_confidence(0,100,0x03fffffeu,2u,pose);
    assert(kl_hand_frame_read(0,100,&f)==1 && f.valid==0x03fffffeu && f.tracked==2u);
    kl_hand_frame_publish_confidence(0,100,2u,0x03fffffeu,pose);
    assert(kl_hand_frame_read(0,100,&f)==1 && f.valid==2u && f.tracked==2u);
    kl_hand_frame_publish_confidence(0,100,0x03fffffcu,0x03fffffeu,pose);
    assert(kl_hand_frame_read(0,100,&f)==-1 && f.valid==0 && f.tracked==0);
    pose[8*7]=NAN;kl_hand_frame_publish(0,100,0x03fffffeu,pose);
    assert(kl_hand_frame_read(0,100,&f)==1 && !(f.tracked&(1u<<8)));
    pose[1*7]=INFINITY;kl_hand_frame_publish(0,100,0x03fffffeu,pose);
    assert(kl_hand_frame_read(0,100,&f)==-1);
    pose[1*7]=0;pose[8*7]=0;pose[2*7]=1;
    kl_hand_frame_publish(0,100,0x03fffffeu,pose);
    assert(kl_hand_frame_read(0,100,&f)==1 && !(f.tracked&(1u<<2)));
    pose[2*7]=0;
    float reference[7]={0.03f,0.02f,-0.01f,0,0,0,2};
    kl_hand_frame_publish_reference(0,100,0x03fffffeu,2u,pose,reference);
    assert(kl_hand_frame_read(0,100,&f)==1 && f.has_grip_reference && f.grip_reference.q[3]==1 && f.tracked==2u);
    assert(fabsf(f.grip_reference.p[0]-f.joints[1].p[0]-0.03f)<0.000001f);
    for(int bad=0;bad<4;bad++) {
        float invalid[7]={0.03f,0.02f,-0.01f,0,0,0,1};
        if(bad==0)invalid[0]=NAN;
        if(bad==1)invalid[6]=0;
        if(bad==2)invalid[6]=3;
        if(bad==3)invalid[0]=1;
        kl_hand_frame_publish_reference(0,100,0x03fffffeu,0x03fffffeu,pose,invalid);
        assert(kl_hand_frame_read(0,100,&f)==-1 && f.valid==0 && f.tracked==0 && !f.has_grip_reference);
    }
    kl_hand_frame_publish_confidence(0,100,0x03fffffeu,0x03fffffeu,pose);
    assert(kl_hand_frame_read(0,100,&f)==1 && !f.has_grip_reference && f.grip_reference.q[3]==0);
    kl_hand_frame_publish(0,100,0,NULL);assert(kl_hand_frame_read(0,100,&f)==-1);
    kl_hand_frame_reset(0);assert(kl_hand_frame_read(0,100,&f)==0);
    assert(kl_hand_frame_read(-1,100,&f)==-1 && kl_hand_frame_read(0,100,NULL)==-1);
    pthread_t t;assert(pthread_create(&t,NULL,writer,NULL)==0);
    unsigned reads=0;
    while(!atomic_load(&finished)) if(kl_hand_frame_read(1,100,&f)==1) {
        for(int i=2;i<26;i++) assert(f.joints[i].p[0]==f.joints[1].p[0]);
        assert(f.has_grip_reference && f.grip_reference.q[3]==1);
        assert(fabsf(f.grip_reference.p[0]-f.joints[1].p[0]-0.03f)<0.000002f);
        assert(f.interruption==1+(uint64_t)lroundf(f.joints[1].p[0]*1000)/100);
        reads++;
    }
    pthread_join(t,NULL);assert(reads>0);
    printf("Optical frame: freshness, invalid-data rejection, paired grip reference, reset and %u coherent concurrent reads passed.\n",reads);
}
