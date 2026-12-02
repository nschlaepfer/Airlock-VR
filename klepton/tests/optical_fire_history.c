// Shipping packet publication and history reads, including concurrent readers.
// No game, renderer or headset; only the unrelated console sink is substituted.
#include <stdatomic.h>
#include <stdint.h>
#include <pthread.h>
#include <unistd.h>
#include "../runtime/xr/kl_ovrp.c"
const char *kl_driver_target_name(void){return "alyx";}
void kl_xash_console_cmd(const char *s){(void)s;}
static unsigned checks,failures;
#define CHECK(c) do{checks++;if(!(c)){failures++;fprintf(stderr,"FAIL line%d: %s\n",__LINE__,#c);}}while(0)
static atomic_int start;
static void publish(int h,int down,uint32_t tag){kl_ovrp_set_controller_input(h,KL_OVRP_RAW_OPTICAL_FIRE_MODE|(down?KL_OVRP_RAW_OPTICAL_FIRE:0),tag,0,0,0,0);}
static void *writer(void *unused){(void)unused;while(!atomic_load(&start))sched_yield();for(uint32_t i=1;i<=100000;i++)for(int h=0;h<2;h++)publish(h,i&1,i);return NULL;}
struct result {unsigned reads,mixed;};
static void *reader(void *arg){struct result*r=arg;while(!atomic_load(&start))sched_yield();for(unsigned i=0;i<100000;i++){int h=i&1;uint32_t b,t;uint64_t sequence;double age;kl_ovrp_controller_input_with_fire_history(h,&b,&t,NULL,NULL,NULL,NULL,&sequence,&age);r->reads++;if(t && (sequence!=(t+1)/2 || !!(b&KL_OVRP_RAW_OPTICAL_FIRE)!=(t&1) || !isfinite(age) || age<0))r->mixed++;}return NULL;}
int main(void){
 g_poke_n=0;unsetenv("KL_OVRP_POKE");
 for(int h=0;h<2;h++) {
  uint64_t seq=99;double age=0;uint32_t b=99;
  CHECK(!kl_ovrp_controller_input_with_fire_history(h,&b,NULL,NULL,NULL,NULL,NULL,&seq,&age));CHECK(seq==0&&isnan(age)&&b==0);
  publish(h,0,0);publish(h,1,0);
  kl_ovrp_controller_input_with_fire_history(h,&b,NULL,NULL,NULL,NULL,NULL,&seq,&age);CHECK(seq==1&&isfinite(age)&&age>=0&&(b&KL_OVRP_RAW_OPTICAL_FIRE));
  for(int i=0;i<5;i++)publish(h,1,0);
  publish(h,0,0);usleep(23000);
  kl_ovrp_controller_input_with_fire_history(h,&b,NULL,NULL,NULL,NULL,NULL,&seq,&age);CHECK(seq==1&&isfinite(age)&&age>=.023&&!(b&KL_OVRP_RAW_OPTICAL_FIRE));
  uint64_t again;double againAge;kl_ovrp_controller_input_with_fire_history(h,NULL,NULL,NULL,NULL,NULL,NULL,&again,&againAge);CHECK(again==seq&&againAge>=age);
  publish(h,1,0);kl_ovrp_controller_input_with_fire_history(h,NULL,NULL,NULL,NULL,NULL,NULL,&seq,&age);CHECK(seq==2);
  kl_ovrp_invalidate_optical_fire(h);
  kl_ovrp_controller_input_with_fire_history(h,&b,NULL,NULL,NULL,NULL,NULL,&seq,&age);CHECK(seq==2&&isnan(age)&&!(b&KL_OVRP_RAW_OPTICAL_FIRE));
  publish(h,0,0);kl_ovrp_controller_input_with_fire_history(h,NULL,NULL,NULL,NULL,NULL,NULL,&seq,&age);CHECK(seq==2&&isnan(age));
  kl_ovrp_set_controller_input(h,KL_OVRP_RAW_OPTICAL_FIRE,0,0,0,0,0);kl_ovrp_controller_input_with_fire_history(h,NULL,NULL,NULL,NULL,NULL,NULL,&seq,&age);CHECK(seq==2);
  pthread_mutex_lock(&g_input_mu[h]);g_input[h]=(klovrp_input_state){0};pthread_mutex_unlock(&g_input_mu[h]);publish(h,0,0);
 }
 CHECK(!kl_ovrp_controller_input_with_fire_history(-1,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL));
 pthread_t w,r[4];struct result results[4]={0};CHECK(pthread_create(&w,NULL,writer,NULL)==0);for(int i=0;i<4;i++)CHECK(pthread_create(&r[i],NULL,reader,&results[i])==0);atomic_store(&start,1);pthread_join(w,NULL);unsigned total=0,mixed=0;for(int i=0;i<4;i++){pthread_join(r[i],NULL);total+=results[i].reads;mixed+=results[i].mixed;}
 CHECK(total==400000&&mixed==0);
 printf("%u optical fire history checks; %u failures; %u concurrent reads, %u mixed packets.\n",checks,failures,total,mixed);return failures?1:0;
}
