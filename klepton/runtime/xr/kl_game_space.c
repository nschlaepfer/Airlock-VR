#include "kl_game_space.h"
#include <math.h>
#include <pthread.h>
#include <string.h>

static pthread_mutex_t mutex=PTHREAD_MUTEX_INITIALIZER;
static uint64_t next_source,next_epoch;
static kl_game_space_frame frame;
static int valid;
static const double lease=0.35;
/* Sources and activation tokens pass through Lua numbers without rounding. */
static const uint64_t max_token=9007199254740991ULL;

static int clock_ok(double now) {return isfinite(now) && now>=0;}
static int advance(void) {
    if(frame.revision==UINT64_MAX) {valid=0;frame.epoch=0;return 0;}
    frame.revision++;return 1;
}
static void lose(void) {if(valid) {valid=0;advance();}}
uint64_t kl_game_space_new_source(void) {
    pthread_mutex_lock(&mutex);
    uint64_t result=next_source<max_token?++next_source:0;
    pthread_mutex_unlock(&mutex);return result;
}
uint64_t kl_game_space_activate(uint64_t source,double now) {
    if(!source || !clock_ok(now))return 0;
    pthread_mutex_lock(&mutex);uint64_t result=0;
    /* Explicit activation fences the previous clock domain as well as world.
     * A frontend clock-offset correction may move the native clock backwards;
     * only a fresh activation token may restart its observation timeline. */
    if(source>next_source || source<frame.source || next_epoch==max_token)goto done;
    if(!advance())goto done;
    valid=0;frame.source=source;frame.epoch=++next_epoch;frame.observed_at=now;
    result=frame.epoch;
done:
    pthread_mutex_unlock(&mutex);return result;
}
static int rigid(const float *m) {
    if(!m)return 0;
    for(int i=0;i<12;i++)if(!isfinite(m[i]))return 0;
    for(int row=0;row<3;row++)if(fabsf(m[row*4+3])>10000000)return 0;
    for(int a=0;a<3;a++)for(int b=a;b<3;b++) {
        double dot=0;for(int row=0;row<3;row++)dot+=(double)m[row*4+a]*m[row*4+b];
        if(fabs(dot-(a==b?1:0))>0.01)return 0;
    }
    double det=(double)m[0]*(m[5]*m[10]-m[6]*m[9])
              -(double)m[1]*(m[4]*m[10]-m[6]*m[8])
              +(double)m[2]*(m[4]*m[9]-m[5]*m[8]);
    return det>0.99 && det<1.01;
}
static int hands(const int32_t *pairs,int32_t literal[2]) {
    if(!pairs || pairs[0]<0 || pairs[0]>1 || pairs[2]<0 || pairs[2]>1
       || pairs[0]==pairs[2] || pairs[1]!=1-pairs[0] || pairs[3]!=1-pairs[2])return 0;
    literal[pairs[0]]=pairs[1];literal[pairs[2]]=pairs[3];return 1;
}
int kl_game_space_publish(uint64_t source,uint64_t epoch,double now,
                          const float *matrix,const int32_t *pairs) {
    if(!source || !epoch || !clock_ok(now))return 0;
    int32_t literal[2];int usable=rigid(matrix) && hands(pairs,literal);
    float canonical[12];
    if(usable) {
        /* Signed zero is an equivalent pose, not a coordinate-frame change. */
        for(int i=0;i<12;i++)canonical[i]=matrix[i]==0?0.0f:matrix[i];
        matrix=canonical;
    }
    pthread_mutex_lock(&mutex);int accepted=0;
    if(source!=frame.source || epoch!=frame.epoch || now<frame.observed_at)goto done;
    if(!usable) {lose();frame.observed_at=now;accepted=1;goto done;}
    /* Even if nobody read during a gap, an identical resumed pose is a new
     * registration revision. It must not renew an earlier movement intent. */
    int changed=!valid || now-frame.observed_at>lease
        || memcmp(matrix,frame.world_from_anchor,sizeof frame.world_from_anchor)
        || memcmp(literal,frame.literal_for_hand,sizeof literal);
    if(changed && !advance())goto done;
    if(frame.sequence==UINT64_MAX) {lose();frame.epoch=0;goto done;}
    if(changed || now!=frame.observed_at)frame.sequence++;
    memcpy(frame.world_from_anchor,matrix,sizeof frame.world_from_anchor);
    memcpy(frame.literal_for_hand,literal,sizeof literal);
    frame.observed_at=now;valid=1;accepted=1;
done:
    pthread_mutex_unlock(&mutex);return accepted;
}
int kl_game_space_stop(uint64_t source,uint64_t epoch,double now) {
    if(!source || !epoch || !clock_ok(now))return 0;
    pthread_mutex_lock(&mutex);int accepted=0;
    if(source==frame.source && epoch==frame.epoch && now>=frame.observed_at) {
        valid=0;advance();frame.epoch=0;frame.observed_at=now;accepted=1;
    }
    pthread_mutex_unlock(&mutex);return accepted;
}
int kl_game_space_read(double now,kl_game_space_frame *out) {
    if(!out)return 0;
    memset(out,0,sizeof *out);
    if(!clock_ok(now))return 0;
    pthread_mutex_lock(&mutex);
    if(valid && now-frame.observed_at>lease)lose();
    int ready=valid && frame.epoch && now-frame.observed_at>=-0.02;
    if(ready)*out=frame;
    else {
        out->source=frame.source;out->epoch=frame.epoch;out->revision=frame.revision;
        out->sequence=frame.sequence;out->observed_at=frame.observed_at;
        out->literal_for_hand[0]=out->literal_for_hand[1]=-1;
    }
    pthread_mutex_unlock(&mutex);return ready;
}
static int same_matrix(const float *a,const float *b) {
    for(int i=0;i<12;i++)if(a[i]!=b[i])return 0;
    return 1;
}
int kl_game_space_confirm(double now,const kl_game_space_frame *snapshot,
                          const float *current_matrix) {
    if(!snapshot || !clock_ok(now))return 0;
    int usable=rigid(current_matrix);
    pthread_mutex_lock(&mutex);int accepted=0;
    if(!valid || !frame.epoch || snapshot->source!=frame.source
       || snapshot->epoch!=frame.epoch || snapshot->revision!=frame.revision)goto done;
    /* Do not interpret a caller's damaged copy as new engine evidence. */
    if(!same_matrix(snapshot->world_from_anchor,frame.world_from_anchor)
       || memcmp(snapshot->literal_for_hand,frame.literal_for_hand,sizeof frame.literal_for_hand))goto done;
    if(now-frame.observed_at<-.02)goto done;
    if(now-frame.observed_at>lease || !usable
       || !same_matrix(current_matrix,frame.world_from_anchor)) {lose();goto done;}
    accepted=1;
done:
    pthread_mutex_unlock(&mutex);return accepted;
}
