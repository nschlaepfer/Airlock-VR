// Actual bridge implementation, real Darwin mutexes/condition variables. The
// stubs only disable unrelated target logging and provide Linux errno values.
// Build with -Wl,-dead_strip so unused guest-thread/bootstrap paths are omitted.
#include <pthread.h>
#include <stdatomic.h>
static _Atomic int forced_destroy_error;
static int test_host_mutex_destroy(pthread_mutex_t *mutex);
#define pthread_mutex_destroy test_host_mutex_destroy
#include "../runtime/libc/kl_pthread.c"
#undef pthread_mutex_destroy
#include <assert.h>
static int test_host_mutex_destroy(pthread_mutex_t *mutex) {
    int error=atomic_load(&forced_destroy_error);
    return error?error:pthread_mutex_destroy(mutex);
}
int kl_env_on(const char *n,int d){(void)n;return d;}
int kl_env_int(const char *n,int d){(void)n;return d;}
unsigned kl_env_uint(const char *n,unsigned d){(void)n;return d;}
const char *kl_env_str(const char *n,const char *d){(void)n;return d;}
const char *kl_driver_target_name(void){return "alyx";}
const char *kl_addr_image(const void *p,size_t *o){(void)p;if(o)*o=0;return NULL;}
int kl_errno_to_linux(int e){if(e==ETIMEDOUT)return 110;if(e==EAGAIN)return 11;if(e==EDEADLK)return 35;return e;}
static _Atomic unsigned checks;
#define CHECK(v) do{atomic_fetch_add(&checks,1);if(!(v)){fprintf(stderr,"FAIL line%d: %s\n",__LINE__,#v);exit(1);}}while(0)
static void *a,*b,*c;
static int contention;
static void *try_b(void *unused){(void)unused;contention=klb_pthread_mutex_trylock(b);if(!contention)klb_pthread_mutex_unlock(b);return NULL;}
static int contender(void){pthread_t t;CHECK(!pthread_create(&t,NULL,try_b,NULL));CHECK(!pthread_join(t,NULL));return contention;}
static void reset_map(void){memset(g_mtx_map,0,sizeof g_mtx_map);}
static void *collisions(void){
    const size_t n=65537,step=64;char *storage=calloc(n,step);CHECK(storage!=NULL);
    void *first[32768]={0},*second[32768]={0};
    for(size_t i=0;i<n;i++){
        void *g=storage+i*step;unsigned h=mtx_hash((uintptr_t)g);CHECK(h<32768);
        if(second[h]){a=first[h];b=second[h];c=g;return storage;}
        if(first[h])second[h]=g;else first[h]=g;
    }
    CHECK(0);return NULL;
}
static _Atomic int churn_start;
static void *churn(void *unused){
    (void)unused;while(!atomic_load(&churn_start))sched_yield();
    for(int i=0;i<1000;i++){
        CHECK(!klb_pthread_mutex_destroy(a));CHECK(!klb_pthread_mutex_init(c,NULL));
        CHECK(!klb_pthread_mutex_lock(c));CHECK(!klb_pthread_mutex_unlock(c));
        CHECK(!klb_pthread_mutex_destroy(c));CHECK(!klb_pthread_mutex_init(a,NULL));
    }
    return NULL;
}
static pthread_mutex_t *expected_b;
static void *contend_during_churn(void *unused){
    (void)unused;while(!atomic_load(&churn_start))sched_yield();
    for(int i=0;i<10000;i++){
        CHECK(mtx_host(mtx_entry_for(b))==expected_b);
        CHECK(klb_pthread_mutex_trylock(b)==EBUSY);
    }
    return NULL;
}
static _Atomic int insert_start;
static pthread_mutex_t *insert_results[8];
static void *insert_same(void *value){
    size_t index=(size_t)value;while(!atomic_load(&insert_start))sched_yield();
    insert_results[index]=mtx_host(mtx_entry_for(c));return NULL;
}
static uint64_t guest_cond[6];
static _Atomic int predicate,waiting;
static int untimed_wait;
static int wait_result,wait_unlock;
static pthread_mutex_t *wait_before,*wait_after;
static void *cv_waiter(void *unused){
    (void)unused;CHECK(!klb_pthread_mutex_lock(b));wait_before=mtx_host(mtx_entry_for(b));
    atomic_store(&waiting,1);
    struct timespec deadline;clock_gettime(CLOCK_REALTIME,&deadline);deadline.tv_sec+=2;
    wait_result=0;
    while(!atomic_load(&predicate) && !wait_result)
        wait_result=untimed_wait?klb_pthread_cond_wait(guest_cond,b):klb_pthread_cond_timedwait(guest_cond,b,&deadline);
    wait_after=mtx_host(mtx_entry_for(b));wait_unlock=klb_pthread_mutex_unlock(b);return NULL;
}
static void exercise_cv(int erase_collision){
    atomic_store(&predicate,0);atomic_store(&waiting,0);wait_result=wait_unlock=-1;
    CHECK(!klb_pthread_cond_init(guest_cond,NULL));pthread_t t;CHECK(!pthread_create(&t,NULL,cv_waiter,NULL));
    while(!atomic_load(&waiting))sched_yield();
    cnd_entry *condition=cnd_entry_for(guest_cond);
    while(!atomic_load(&condition->waiters))sched_yield();
    if(erase_collision)CHECK(!klb_pthread_mutex_destroy(a));
    CHECK(!klb_pthread_mutex_lock(b));atomic_store(&predicate,1);
    CHECK(!klb_pthread_cond_signal(guest_cond));CHECK(!klb_pthread_mutex_unlock(b));
    CHECK(!pthread_join(t,NULL));CHECK(wait_result==0 && wait_unlock==0);
    CHECK(wait_before==wait_after);
    if(untimed_wait)CHECK(condition->last_mutex==wait_after);
    CHECK(!klb_pthread_cond_destroy(guest_cond));
}
int main(void){
    alarm(15);void *storage=collisions();
    CHECK(a!=b && b!=c && mtx_hash((uintptr_t)a)==mtx_hash((uintptr_t)b) && mtx_hash((uintptr_t)b)==mtx_hash((uintptr_t)c));
    CHECK(!klb_pthread_mutex_init(a,NULL));CHECK(!klb_pthread_mutex_init(b,NULL));
    mtx_entry *b_entry=mtx_entry_for(b);pthread_mutex_t *b_host=mtx_host(b_entry);
    CHECK(!klb_pthread_mutex_lock(b));CHECK(contender()==EBUSY);
    CHECK(klb_pthread_mutex_destroy(b)==EBUSY);CHECK(mtx_find(b)==b_entry && mtx_host(b_entry)==b_host);
    CHECK(!klb_pthread_mutex_lock(b)); // existing recursive backing remains recursive
    CHECK(klb_pthread_mutex_destroy(b)==EBUSY);CHECK(!klb_pthread_mutex_unlock(b));
    CHECK(contender()==EBUSY);CHECK(mtx_host(mtx_entry_for(b))==b_host);
    CHECK(!klb_pthread_mutex_destroy(a));CHECK(mtx_find(b)==b_entry);CHECK(mtx_host(mtx_entry_for(b))==b_host);
    CHECK(contender()==EBUSY);CHECK(!klb_pthread_mutex_unlock(b));
    CHECK(!klb_pthread_mutex_init(c,NULL));CHECK(mtx_entry_for(c)!=b_entry);CHECK(mtx_host(mtx_entry_for(c))!=b_host);
    CHECK(mtx_host(mtx_entry_for(b))==b_host);CHECK(!klb_pthread_mutex_destroy(c));
    CHECK(!klb_pthread_mutex_init(c,NULL));mtx_entry *c_entry=mtx_entry_for(c);
    atomic_store(&forced_destroy_error,EINVAL); // host error injection, no invalid pthread use
    CHECK(klb_pthread_mutex_destroy(c)==EINVAL);CHECK(mtx_find(c)==c_entry);
    atomic_store(&forced_destroy_error,0);CHECK(!klb_pthread_mutex_destroy(c));
    // Re-initializing an existing logical address keeps its pairing unchanged.
    CHECK(!klb_pthread_mutex_init(b,NULL));CHECK(mtx_host(mtx_entry_for(b))==b_host);
    CHECK(!klb_pthread_mutex_init(a,NULL));expected_b=b_host;CHECK(!klb_pthread_mutex_lock(b));
    pthread_t change,reader;CHECK(!pthread_create(&change,NULL,churn,NULL));CHECK(!pthread_create(&reader,NULL,contend_during_churn,NULL));
    atomic_store(&churn_start,1);CHECK(!pthread_join(change,NULL));CHECK(!pthread_join(reader,NULL));CHECK(!klb_pthread_mutex_unlock(b));
    CHECK(mtx_entry_for(b)==b_entry && mtx_host(b_entry)==b_host);
    // Simultaneous first lookups of a static mutex must publish one host object.
    CHECK(!klb_pthread_mutex_destroy(c));pthread_t workers[8];
    for(size_t i=0;i<8;i++)CHECK(!pthread_create(&workers[i],NULL,insert_same,(void *)i));
    atomic_store(&insert_start,1);for(unsigned i=0;i<8;i++)CHECK(!pthread_join(workers[i],NULL));
    for(unsigned i=0;i<8;i++)CHECK(insert_results[i]==insert_results[0] && insert_results[i]!=NULL);
    untimed_wait=1;exercise_cv(1);
    // Legal complete destruction/reuse of the pair must still signal correctly.
    CHECK(!klb_pthread_mutex_destroy(b));CHECK(!klb_pthread_mutex_init(b,NULL));untimed_wait=0;exercise_cv(0);
    CHECK(!klb_pthread_mutex_lock(b));struct timespec expired;clock_gettime(CLOCK_REALTIME,&expired);expired.tv_sec--;
    CHECK(klb_pthread_cond_timedwait(guest_cond,b,&expired)==110);CHECK(!klb_pthread_mutex_unlock(b));
    // Isolated table-state fixtures below have no live callers. They exercise
    // bounded misses and tombstone reuse without allocating262144 host objects.
    reset_map();for(unsigned i=0;i<MTX_MAP_SIZE;i++)atomic_store(&g_mtx_map[i].key,MTX_TOMBSTONE);
    CHECK(mtx_find(a)==NULL);mtx_entry *only=mtx_entry_for(a);CHECK(only!=&g_mtx_overflow && mtx_find(a)==only);
    CHECK(!klb_pthread_mutex_destroy(a));CHECK(mtx_find(a)==NULL);
    for(unsigned i=0;i<MTX_MAP_SIZE;i++)atomic_store(&g_mtx_map[i].key,(uintptr_t)0x10000000+i*64);
    CHECK(mtx_find(a)==NULL);CHECK(mtx_entry_for(a)==&g_mtx_overflow);
    unsigned hole=MTX_MAP_SIZE-1;atomic_store(&g_mtx_map[hole].key,MTX_TOMBSTONE);
    CHECK(mtx_entry_for(a)==&g_mtx_map[hole]);CHECK(mtx_find(a)==&g_mtx_map[hole]);
    CHECK(!klb_pthread_mutex_destroy(a));CHECK(mtx_entry_for(b)==&g_mtx_map[hole]);
    // A live colliding entry after the end-of-array wrap remains discoverable.
    reset_map();for(unsigned i=0;i<MTX_MAP_SIZE;i++)atomic_store(&g_mtx_map[i].key,MTX_TOMBSTONE);
    unsigned home=mtx_hash((uintptr_t)b)&(MTX_MAP_SIZE-1);unsigned location=(home+MTX_MAP_SIZE-1)&(MTX_MAP_SIZE-1);
    atomic_store(&g_mtx_map[location].key,(uintptr_t)b);atomic_store(&g_mtx_map[location].m,b_host);
    CHECK(mtx_find(b)==&g_mtx_map[location]);CHECK(mtx_entry_for(b)==&g_mtx_map[location]);
    CHECK(mtx_find(NULL)==NULL && mtx_find((void *)MTX_TOMBSTONE)==NULL);
    CHECK(!klb_pthread_mutex_destroy(NULL));
    printf("%u mutex lifecycle checks passed: collision deletion/reuse, CV pairing, concurrent lookup/lifecycle, full table and tombstone bounds. Host synchronization only; physical freeze causality unverified.\n",atomic_load(&checks));
    free(storage);return 0;
}
