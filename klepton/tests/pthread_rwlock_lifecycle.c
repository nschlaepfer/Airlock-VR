// Real bridge, real Darwin rwlocks, valid guest object lifetimes. Host failure
// injection and an isolated allocator-budget fixture do not misuse live locks.
#include <pthread.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <stdint.h>
static void *test_malloc(size_t size);
static void test_free(void *value);
static int test_rwlock_init(pthread_rwlock_t *lock,const pthread_rwlockattr_t *attr);
static int test_rwlock_destroy(pthread_rwlock_t *lock);
#define malloc test_malloc
#define free test_free
#define pthread_rwlock_init test_rwlock_init
#define pthread_rwlock_destroy test_rwlock_destroy
#include "../runtime/libc/kl_pthread.c"
#undef malloc
#undef free
#undef pthread_rwlock_init
#undef pthread_rwlock_destroy

static _Atomic unsigned allocated,released,initialized,destroyed,checks;
static _Atomic int fail_allocation,init_error,destroy_error;
static void *test_malloc(size_t size) {
    if(atomic_load(&fail_allocation))return NULL;
    void *p=malloc(size);if(p)atomic_fetch_add(&allocated,1);return p;
}
static void test_free(void *p){if(p)atomic_fetch_add(&released,1);free(p);}
static int test_rwlock_init(pthread_rwlock_t *p,const pthread_rwlockattr_t *a) {
    int e=atomic_load(&init_error);if(e)return e;
    e=pthread_rwlock_init(p,a);if(!e)atomic_fetch_add(&initialized,1);return e;
}
static int test_rwlock_destroy(pthread_rwlock_t *p) {
    int e=atomic_load(&destroy_error);if(e)return e;
    e=pthread_rwlock_destroy(p);if(!e)atomic_fetch_add(&destroyed,1);return e;
}
int kl_env_on(const char *n,int d){(void)n;return d;}
int kl_env_int(const char *n,int d){(void)n;return d;}
unsigned kl_env_uint(const char *n,unsigned d){(void)n;return d;}
const char *kl_env_str(const char *n,const char *d){(void)n;return d;}
const char *kl_driver_target_name(void){return "alyx";}
const char *kl_addr_image(const void *p,size_t *o){(void)p;if(o)*o=0;return NULL;}
int kl_errno_to_linux(int e){if(e==ETIMEDOUT)return 110;if(e==EAGAIN)return 11;if(e==EDEADLK)return 35;return e;}
#define CHECK(value) do{atomic_fetch_add(&checks,1);if(!(value)){fprintf(stderr,"FAIL line%d: %s\n",__LINE__,#value);exit(1);}}while(0)
static _Atomic uint32_t live[14],fresh[14],shared_static[14];
static pthread_rwlock_t *host(void *p){return g_rwl[atomic_load((_Atomic uint32_t *)p)];}
static int contention;
static void *try_live(void *unused){(void)unused;contention=klb_pthread_rwlock_trywrlock(live);if(!contention)CHECK(!klb_pthread_rwlock_unlock(live));return NULL;}
static int contender(void){pthread_t t;CHECK(!pthread_create(&t,NULL,try_live,NULL));CHECK(!pthread_join(t,NULL));return contention;}
static void paint(_Atomic uint32_t *p,uint32_t first){for(int i=0;i<14;i++)atomic_store(&p[i],0xa5a5a5a5);atomic_store(p,first);}
static _Atomic int start;
static pthread_rwlock_t *static_hosts[12];
static void *static_reader(void *arg){
    unsigned i=(unsigned)(uintptr_t)arg;while(!atomic_load(&start))sched_yield();
    CHECK(!klb_pthread_rwlock_rdlock(shared_static));static_hosts[i]=host(shared_static);
    CHECK(!klb_pthread_rwlock_unlock(shared_static));return NULL;
}
static pthread_rwlock_t *stable_host;
static void *churn(void *unused){
    (void)unused;_Atomic uint32_t local[14]={0};while(!atomic_load(&start))sched_yield();
    for(unsigned i=0;i<1200;i++){
        // Each thread owns a distinct guest object; every destroy is idle.
        paint(local,i%2 ? atomic_load(live):0);
        CHECK(!klb_pthread_rwlock_init(local,NULL));CHECK(host(local)!=stable_host);
        CHECK(!klb_pthread_rwlock_wrlock(local));CHECK(!klb_pthread_rwlock_unlock(local));
        CHECK(!klb_pthread_rwlock_destroy(local));CHECK(atomic_load(local)==0);
    }
    return NULL;
}
static void *contend_churn(void *unused){
    (void)unused;while(!atomic_load(&start))sched_yield();
    for(unsigned i=0;i<10000;i++) {CHECK(host(live)==stable_host);CHECK(klb_pthread_rwlock_trywrlock(live)==EBUSY);}
    return NULL;
}
int main(void){
    alarm(30);
    CHECK(!klb_pthread_rwlock_init(live,NULL));pthread_rwlock_t *original=host(live);
    CHECK(!klb_pthread_rwlock_wrlock(live));int before=contender();CHECK(before==EBUSY);
    uint32_t original_index=atomic_load(live);paint(fresh,original_index);
    CHECK(!klb_pthread_rwlock_init(fresh,NULL));int after=contender();
    printf("dirty_storage_identity_unchanged=%d contender_before=%d contender_after=%d\n",host(live)==original,before,after);fflush(stdout);
    CHECK(host(live)==original && host(fresh)!=original && atomic_load(fresh)!=original_index && after==EBUSY);
    CHECK(!klb_pthread_rwlock_wrlock(fresh));CHECK(!klb_pthread_rwlock_unlock(fresh));
    CHECK(!klb_pthread_rwlock_destroy(fresh));CHECK(!klb_pthread_rwlock_unlock(live));CHECK(!klb_pthread_rwlock_destroy(live));
    CHECK(atomic_load(&allocated)==atomic_load(&released));

    unsigned allocation_before=atomic_load(&allocated),slots_before=atomic_load(&g_rwl_n);
    pthread_t readers[12];atomic_store(&start,0);
    for(unsigned i=0;i<12;i++)CHECK(!pthread_create(&readers[i],NULL,static_reader,(void *)(uintptr_t)i));
    atomic_store(&start,1);for(unsigned i=0;i<12;i++)CHECK(!pthread_join(readers[i],NULL));
    for(unsigned i=0;i<12;i++)CHECK(static_hosts[i]==static_hosts[0] && static_hosts[i]!=NULL);
    CHECK(atomic_load(&allocated)==allocation_before+1);CHECK(atomic_load(&g_rwl_n)<=slots_before+1);
    uint32_t reused=atomic_load(shared_static);CHECK(!klb_pthread_rwlock_destroy(shared_static));
    paint(fresh,UINT32_MAX);CHECK(!klb_pthread_rwlock_init(fresh,NULL));CHECK(atomic_load(fresh)==reused);
    CHECK(!klb_pthread_rwlock_destroy(fresh));CHECK(atomic_load(&allocated)==atomic_load(&released));

    CHECK(!klb_pthread_rwlock_init(live,NULL));stable_host=host(live);CHECK(!klb_pthread_rwlock_wrlock(live));
    // An already-published object must not need the lifecycle mutex.
    CHECK(!pthread_mutex_lock(&g_rwl_registry_lock));CHECK(contender()==EBUSY);CHECK(!pthread_mutex_unlock(&g_rwl_registry_lock));
    pthread_t workers[7];atomic_store(&start,0);
    for(unsigned i=0;i<6;i++)CHECK(!pthread_create(&workers[i],NULL,churn,NULL));
    CHECK(!pthread_create(&workers[6],NULL,contend_churn,NULL));atomic_store(&start,1);
    for(unsigned i=0;i<7;i++)CHECK(!pthread_join(workers[i],NULL));
    CHECK(host(live)==stable_host);CHECK(!klb_pthread_rwlock_unlock(live));CHECK(!klb_pthread_rwlock_destroy(live));
    CHECK(atomic_load(&allocated)==atomic_load(&released));CHECK(atomic_load(&initialized)==atomic_load(&destroyed));

    // Explicit failures must neither consume a slot nor discard a live object.
    uint32_t next=atomic_load(&g_rwl_n),nfree=atomic_load(&g_rwl_nfree);
    atomic_store(&fail_allocation,1);paint(fresh,3);CHECK(klb_pthread_rwlock_init(fresh,NULL)==ENOMEM);
    CHECK(atomic_load(fresh)==0 && atomic_load(&g_rwl_n)==next && atomic_load(&g_rwl_nfree)==nfree);
    atomic_store(&fail_allocation,0);atomic_store(&init_error,EAGAIN);
    CHECK(klb_pthread_rwlock_init(fresh,NULL)==11);CHECK(atomic_load(fresh)==0);
    CHECK(atomic_load(&g_rwl_n)==next && atomic_load(&g_rwl_nfree)==nfree);
    atomic_store(&init_error,0);CHECK(!klb_pthread_rwlock_init(fresh,NULL));
    original=host(fresh);original_index=atomic_load(fresh);atomic_store(&destroy_error,EINVAL);
    CHECK(klb_pthread_rwlock_destroy(fresh)==EINVAL);CHECK(host(fresh)==original && atomic_load(fresh)==original_index);
    atomic_store(&destroy_error,0);CHECK(!klb_pthread_rwlock_rdlock(fresh));CHECK(!klb_pthread_rwlock_unlock(fresh));CHECK(!klb_pthread_rwlock_destroy(fresh));
    CHECK(atomic_load(&allocated)==atomic_load(&released));

    // Isolated capacity fixture: no live locks/callers, reserve the allocator
    // budget without constructing65535 Darwin objects merely to hit its limit.
    next=atomic_load(&g_rwl_n);nfree=atomic_load(&g_rwl_nfree);allocation_before=atomic_load(&allocated);
    atomic_store(&g_rwl_n,KL_MAX_SYNC);atomic_store(&g_rwl_nfree,0);paint(fresh,7);
    CHECK(klb_pthread_rwlock_init(fresh,NULL)==11);CHECK(atomic_load(fresh)==0 && atomic_load(&allocated)==allocation_before);
    _Atomic uint32_t budget_static[14]={0}; // separate valid static initializer
    CHECK(klb_pthread_rwlock_trywrlock(budget_static)==11);CHECK(atomic_load(budget_static)==0);
    atomic_store(&g_rwl_n,next);atomic_store(&g_rwl_nfree,nfree);
    CHECK(!klb_pthread_rwlock_destroy(budget_static));
    CHECK(!klb_pthread_rwlock_init(fresh,NULL));CHECK(!klb_pthread_rwlock_destroy(fresh));
    CHECK(atomic_load(&allocated)==atomic_load(&released));CHECK(atomic_load(&initialized)==atomic_load(&destroyed));
    printf("%u rwlock lifecycle checks passed; %u host allocations reclaimed, %u host locks destroyed. Dirty initialization, static race,7200 concurrent lifetimes, stable exclusion, slot reuse and resource failures verified; physical freeze causality unverified.\n",atomic_load(&checks),atomic_load(&released),atomic_load(&destroyed));
    return 0;
}
