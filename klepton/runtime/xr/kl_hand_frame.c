#include "kl_hand_frame.h"
#include <math.h>
#include <pthread.h>
#include <string.h>

static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static kl_hand_frame frames[2];
static int enabled[2];
static uint64_t interruptions[2];

void kl_hand_frame_publish(int hand, double time, uint32_t tracked, const float *poses) {
    kl_hand_frame_publish_confidence(hand,time,tracked,tracked,poses);
}

void kl_hand_frame_publish_confidence(int hand, double time, uint32_t valid_mask, uint32_t tracked, const float *poses) {
    kl_hand_frame_publish_reference(hand,time,valid_mask,tracked,poses,NULL);
}

void kl_hand_frame_publish_reference(int hand, double time, uint32_t valid_mask, uint32_t tracked,
                                      const float *poses, const float *grip_reference) {
    if ((unsigned)hand > 1) return;
    kl_hand_frame frame = {0};
    frame.time = isfinite(time) ? time : 0;
    if (poses && isfinite(time)) {
        for (int i = 1; i < KL_HAND_JOINTS; i++) {
            if (!(valid_mask & (1u << i))) continue;
            const float *p = poses + i * 7;
            int valid = 1;
            for (int j = 0; j < 7; j++) if (!isfinite(p[j])) valid = 0;
            float n = p[3]*p[3] + p[4]*p[4] + p[5]*p[5] + p[6]*p[6];
            if (!valid || !isfinite(n) || n < 0.25f || n > 4.0f
                || fabsf(p[0])>10000 || fabsf(p[1])>10000 || fabsf(p[2])>10000) continue;
            memcpy(frame.joints[i].p, p, sizeof(float) * 3);
            for (int j = 0; j < 4; j++) frame.joints[i].q[j] = p[3+j] / sqrtf(n);
            frame.valid |= 1u << i;
        }
        if(frame.valid & 2u) for(int i=2;i<KL_HAND_JOINTS;i++) {
            float d=0;
            for(int j=0;j<3;j++) {float v=frame.joints[i].p[j]-frame.joints[1].p[j];d+=v*v;}
            if(!isfinite(d) || d>0.25f) frame.valid &= ~(1u<<i);
        }
        if(!(frame.valid&2u)) frame.valid=0;
        frame.tracked=tracked&frame.valid;
        for(int i=1;i<KL_HAND_JOINTS;i++) if(!(frame.valid&(1u<<i)))
            memset(&frame.joints[i],0,sizeof frame.joints[i]);
    }
    if (grip_reference && frame.valid) {
        const float *p=grip_reference;int valid=1;
        for(int i=0;i<7;i++) if(!isfinite(p[i])) valid=0;
        float n=p[3]*p[3]+p[4]*p[4]+p[5]*p[5]+p[6]*p[6],distance=0;
        for(int i=0;i<3;i++){float d=p[i]-frame.joints[1].p[i];distance+=d*d;}
        if (!valid || !isfinite(n) || n<0.25f || n>4 || !isfinite(distance) || distance>0.25f) {
            frame.valid=frame.tracked=0;
            memset(frame.joints,0,sizeof frame.joints);
        } else {
            frame.has_grip_reference=1;
            memcpy(frame.grip_reference.p,p,sizeof(float)*3);
            for(int i=0;i<4;i++)frame.grip_reference.q[i]=p[3+i]/sqrtf(n);
        }
    }
    pthread_mutex_lock(&lock);
    if (!enabled[hand] || ((frames[hand].valid & 2u) && !(frame.valid & 2u)))
        interruptions[hand]++;
    frame.interruption = interruptions[hand];
    frames[hand] = frame;
    enabled[hand] = 1;
    pthread_mutex_unlock(&lock);
}

int kl_hand_frame_read(int hand, double now, kl_hand_frame *out) {
    if (out) memset(out, 0, sizeof *out);
    if ((unsigned)hand > 1 || !out || !isfinite(now)) return -1;
    pthread_mutex_lock(&lock);
    int present = enabled[hand];
    *out = frames[hand];
    pthread_mutex_unlock(&lock);
    if (!present) return 0;
    // The frontend predicts to trackable anchor time, which may be just ahead of
    // now. Bound both directions; a wrong clock must not make a pose immortal.
    double age = now - out->time;
    if (!(out->valid & (1u << 1)) || age < -0.10 || age > 0.15) return -1;
    return 1;
}

void kl_hand_frame_reset(int hand) {
    if ((unsigned)hand > 1) return;
    pthread_mutex_lock(&lock);
    memset(&frames[hand], 0, sizeof frames[hand]);
    enabled[hand] = 0;
    pthread_mutex_unlock(&lock);
}
