#include "kl_hand_observed_pair.h"
#include <math.h>
#include <pthread.h>
#include <string.h>
#if defined(__FAST_MATH__) || (defined(__FINITE_MATH_ONLY__) && __FINITE_MATH_ONLY__ > 0)
#error "Observed pair validation requires strict finite semantics"
#endif
// Match the frontend's existing observation freshness and future-clock bounds.
#define MAX_AGE .10
#define FUTURE_TOLERANCE .02
#define MAX_JUMP_SQUARED (.25*.25)
static pthread_mutex_t pair_lock=PTHREAD_MUTEX_INITIALIZER;
typedef struct {kl_observed_pair_endpoint data[KL_OBSERVED_PAIR_HISTORY];unsigned count;} history;
static struct {
 uint64_t owner,epoch,publication,sample_sequence[2],identity[2];
 kl_observed_pair_context context;int has_context,recovering;
 double last_received,minimum_observation_time,cutoff[2],last_seen[2];history histories[2];
 kl_observed_pair_snapshot latest;
} state;
static uint64_t next_owner;
static int clock_ok(double t){return isfinite(t)&&t>=0&&t<=0x1p32;}
static int context_equal(const kl_observed_pair_context*a,const kl_observed_pair_context*b){return a->session==b->session&&a->generation==b->generation&&a->input_revision==b->input_revision&&a->origin_revision==b->origin_revision;}
static void metadata(int status,double published){
 memset(&state.latest,0,sizeof(state.latest));state.latest.status=status;
 state.latest.owner=state.owner;state.latest.epoch=state.epoch;state.latest.publication=state.publication;
 state.latest.context=state.context;state.latest.published_at=published;state.latest.minimum_observation_time=state.minimum_observation_time;
}
static int reset_history(int force,int status,double cutoff){
 if(force||!state.recovering){if(state.epoch==UINT64_MAX){state.owner=0;metadata(KL_OBSERVED_PAIR_NONE,0);return 0;}state.epoch++;}
 for(int h=0;h<2;h++){state.histories[h].count=0;state.cutoff[h]=fmax(state.cutoff[h],fmax(state.last_seen[h],cutoff));}
 state.recovering=1;metadata(status,state.last_received);return 1;
}
uint64_t kl_hand_observed_pair_begin(void){
 pthread_mutex_lock(&pair_lock);uint64_t owner=0;
 if(next_owner!=UINT64_MAX){owner=++next_owner;memset(&state,0,sizeof(state));state.owner=owner;state.epoch=1;state.cutoff[0]=state.cutoff[1]=-1;metadata(KL_OBSERVED_PAIR_WAITING,0);}
 pthread_mutex_unlock(&pair_lock);return owner;
}
void kl_hand_observed_pair_retire(uint64_t owner){pthread_mutex_lock(&pair_lock);if(owner&&state.owner==owner){memset(&state,0,sizeof(state));}pthread_mutex_unlock(&pair_lock);}
static int normalize(const kl_observed_wrist*in,kl_observed_pair_endpoint*out){
 if(in->valid!=1||in->tracked!=1||!in->identity||!clock_ok(in->time))return 0;
 double n=0;for(int j=0;j<7;j++)if(!isfinite(in->pose[j]))return 0;
 for(int j=0;j<3;j++)if(fabs((double)in->pose[j])>10000)return 0;
 for(int j=3;j<7;j++)n+=(double)in->pose[j]*in->pose[j];if(n<.25||n>4||!isfinite(n))return 0;
 memset(out,0,sizeof(*out));out->time=in->time;out->identity=in->identity;
 for(int j=0;j<3;j++)out->pose[j]=in->pose[j];n=sqrt(n);
 for(int j=3;j<7;j++)out->pose[j]=(float)(in->pose[j]/n);return 1;
}
static int same_pose(const float*a,const float*b){
 for(int j=0;j<3;j++)if(a[j]!=b[j])return 0;
 int same=1,opposite=1;for(int j=3;j<7;j++){same&=a[j]==b[j];opposite&=a[j]==-b[j];}return same||opposite;
}
static int append(int h,kl_observed_pair_endpoint sample){
 history*r=&state.histories[h];
 if(r->count&&r->data[r->count-1].time==sample.time)return 1;
 if(state.sample_sequence[h]==UINT64_MAX){state.owner=0;metadata(KL_OBSERVED_PAIR_NONE,0);return 0;}
 sample.sequence=++state.sample_sequence[h];
 if(r->count==KL_OBSERVED_PAIR_HISTORY){memmove(r->data,r->data+1,(r->count-1)*sizeof(r->data[0]));r->count--;}
 r->data[r->count++]=sample;state.last_seen[h]=sample.time;return 1;
}
static int interpolate(const kl_observed_pair_endpoint*a,const kl_observed_pair_endpoint*b,double t,float out[7]){
 if(a->time==b->time){memcpy(out,a->pose,28);return 1;}
 double dt=b->time-a->time;if(dt<=0||dt>MAX_AGE||t<a->time||t>b->time)return 0;double f=(t-a->time)/dt;
 for(int j=0;j<3;j++)out[j]=(float)((double)a->pose[j]+f*((double)b->pose[j]-a->pose[j]));
 double q0[4],q1[4],dot=0;for(int j=0;j<4;j++){q0[j]=a->pose[j+3];q1[j]=b->pose[j+3];dot+=q0[j]*q1[j];}
 if(dot<0){dot=-dot;for(int j=0;j<4;j++)q1[j]=-q1[j];}dot=fmin(1,fmax(0,dot));double wa=1-f,wb=f;
 if(dot<.9995){double angle=acos(dot),denom=sin(angle);wa=sin((1-f)*angle)/denom;wb=sin(f*angle)/denom;}
 double n=0,q[4];for(int j=0;j<4;j++){q[j]=wa*q0[j]+wb*q1[j];n+=q[j]*q[j];}if(!isfinite(n)||n<.25)return 0;n=sqrt(n);
 for(int j=0;j<4;j++)out[j+3]=(float)(q[j]/n);return 1;
}
static int align(double now){
 int last[2]={-1,-1};
 for(int h=0;h<2;h++)for(unsigned i=0;i<state.histories[h].count;i++)if(state.histories[h].data[i].time<=now)last[h]=(int)i;
 if(last[0]<0||last[1]<0)return 0;
 double t=fmin(state.histories[0].data[last[0]].time,state.histories[1].data[last[1]].time);if(now-t>MAX_AGE)return 0;
 kl_observed_pair_snapshot out=state.latest;out.time=t;out.status=KL_OBSERVED_PAIR_READY;
 for(int h=0;h<2;h++){
  const kl_observed_pair_endpoint*a=NULL,*b=NULL;history*r=&state.histories[h];
  for(int i=0;i<=last[h];i++){const kl_observed_pair_endpoint*s=&r->data[i];if(s->time<=t)a=s;if(s->time>=t){b=s;break;}}
  if(!a||!b||a->identity!=b->identity||!interpolate(a,b,t,out.pose[h]))return 0;
  out.before[h]=*a;out.after[h]=*b;if(a->time!=b->time)out.interpolated_mask|=1u<<h;
 }
 state.latest=out;return 1;
}
int kl_hand_observed_pair_publish(uint64_t owner,const kl_observed_pair_publication*p){
 if(!p||!owner)return 0;pthread_mutex_lock(&pair_lock);
 if(state.owner!=owner){pthread_mutex_unlock(&pair_lock);return 0;}
 // An older callback cannot clear a newer, still-current publication.
 if(clock_ok(p->received_at)&&p->received_at<state.last_received){pthread_mutex_unlock(&pair_lock);return 0;}
 if(state.publication==UINT64_MAX){state.owner=0;metadata(KL_OBSERVED_PAIR_NONE,0);pthread_mutex_unlock(&pair_lock);return 0;}
 state.publication++;
 if(!clock_ok(p->received_at)){reset_history(0,KL_OBSERVED_PAIR_CLOCK,state.last_received);pthread_mutex_unlock(&pair_lock);return 1;}
 state.last_received=p->received_at;
 if(!state.has_context){state.context=p->context;state.has_context=1;}
 else if(!context_equal(&state.context,&p->context)){state.context=p->context;state.minimum_observation_time=0;if(!reset_history(1,KL_OBSERVED_PAIR_RECOVERY,-1)){pthread_mutex_unlock(&pair_lock);return 1;}}
 metadata(KL_OBSERVED_PAIR_WAITING,p->received_at);
 if(!p->context.session||p->allowed!=1||!clock_ok(p->minimum_observation_time)||p->minimum_observation_time>p->received_at){reset_history(0,KL_OBSERVED_PAIR_UNAVAILABLE,p->received_at);pthread_mutex_unlock(&pair_lock);return 1;}
 if(p->minimum_observation_time<state.minimum_observation_time){reset_history(0,KL_OBSERVED_PAIR_CLOCK,p->received_at);pthread_mutex_unlock(&pair_lock);return 1;}
 if(p->minimum_observation_time>state.minimum_observation_time){state.minimum_observation_time=p->minimum_observation_time;if(!reset_history(1,KL_OBSERVED_PAIR_RECOVERY,-1)){pthread_mutex_unlock(&pair_lock);return 1;}}
 kl_observed_pair_endpoint samples[2];
 for(int h=0;h<2;h++){
  if(!normalize(&p->hand[h],&samples[h])||p->received_at-samples[h].time>MAX_AGE||samples[h].time-p->received_at>FUTURE_TOLERANCE||samples[h].time<p->minimum_observation_time){reset_history(0,KL_OBSERVED_PAIR_UNAVAILABLE,p->received_at);pthread_mutex_unlock(&pair_lock);return 1;}
 }
 int discontinuity=0,correction=0;
 for(int h=0;h<2;h++){
  history*r=&state.histories[h];if(state.identity[h]&&state.identity[h]!=samples[h].identity)discontinuity=1;
  if(r->count){const kl_observed_pair_endpoint*last=&r->data[r->count-1];double dt=samples[h].time-last->time,d2=0;for(int j=0;j<3;j++){double d=(double)samples[h].pose[j]-last->pose[j];d2+=d*d;}
   if(dt<0||(dt==0&&!same_pose(samples[h].pose,last->pose)))correction=1;
   if(dt>MAX_AGE||d2>=MAX_JUMP_SQUARED)discontinuity=1;
  }
 }
 if(correction){reset_history(0,KL_OBSERVED_PAIR_RECOVERY,p->received_at);pthread_mutex_unlock(&pair_lock);return 1;}
 if(discontinuity&&!reset_history(1,KL_OBSERVED_PAIR_RECOVERY,-1)){pthread_mutex_unlock(&pair_lock);return 1;}
 for(int h=0;h<2;h++)if(samples[h].time<=state.cutoff[h]){metadata(KL_OBSERVED_PAIR_RECOVERY,p->received_at);pthread_mutex_unlock(&pair_lock);return 1;}
 for(int h=0;h<2;h++){state.identity[h]=samples[h].identity;if(!append(h,samples[h])){pthread_mutex_unlock(&pair_lock);return 1;}}
 state.recovering=0;metadata(KL_OBSERVED_PAIR_WAITING,p->received_at);align(p->received_at);pthread_mutex_unlock(&pair_lock);return 1;
}
int kl_hand_observed_pair_read(double now,kl_observed_pair_snapshot*out){
 if(!out)return KL_OBSERVED_PAIR_UNAVAILABLE;memset(out,0,sizeof(*out));
 if(!clock_ok(now)){out->status=KL_OBSERVED_PAIR_CLOCK;return out->status;}
 if(pthread_mutex_trylock(&pair_lock)){out->status=KL_OBSERVED_PAIR_BUSY;return out->status;}
 *out=state.latest;pthread_mutex_unlock(&pair_lock);
 if(out->status==KL_OBSERVED_PAIR_READY&&(now<out->time||now-out->time>MAX_AGE||now<out->published_at)){
  memset(out->pose,0,sizeof(out->pose));memset(out->before,0,sizeof(out->before));memset(out->after,0,sizeof(out->after));out->time=0;out->interpolated_mask=0;out->status=KL_OBSERVED_PAIR_STALE;
 }
 return out->status;
}
#ifdef KL_OBSERVED_PAIR_TESTING
void kl_hand_observed_pair_test_reset(void){pthread_mutex_lock(&pair_lock);memset(&state,0,sizeof(state));next_owner=0;pthread_mutex_unlock(&pair_lock);}
int kl_hand_observed_pair_test_lock(void){return pthread_mutex_trylock(&pair_lock)==0;}
void kl_hand_observed_pair_test_unlock(void){pthread_mutex_unlock(&pair_lock);}
#endif
