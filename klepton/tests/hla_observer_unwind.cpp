/* Native host regression only: the local C++ fixture has an ordinary known
 * prototype. It is NOT a recovered engine signature or GNU guest unwind test. */
extern "C" {
#include "kl_hla_observer.h"
#include "kl_hla_observer_unwind.h"
#include "klepton.h"
kl_image *kl_find_image(const char *) {return nullptr;}
int kl_hla_observer_test_attach(const kl_hla_observer_plan *,void *(*)(const char *,void *,void *));
}
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <initializer_list>
#include <sys/wait.h>
#include <sys/resource.h>
#include <unistd.h>
struct failure {uint64_t tag;};
static unsigned entered,destroyed;
static unsigned depth;
using local_call=uint64_t(*)(uint64_t,uint64_t,uint64_t,uint32_t);
static local_call next_call;
struct scoped {~scoped(){destroyed++;}};
__attribute__((noinline)) static uint64_t original(uint64_t tag,uint64_t b,uint64_t c,uint32_t hand) {
    entered++;scoped guard;
    if(b!=(tag^UINT64_C(0xfedcba9876543210)) || c!=~tag || hand!=1)_exit(10);
    if(--depth)return next_call(tag,b,c,hand);
    throw failure{tag};
}
__attribute__((noinline)) static void invoke(local_call f,uint64_t tag) {
    scoped guard;f(tag,tag^UINT64_C(0xfedcba9876543210),~tag,1);
}
static int child(bool wrapped) {
    alarm(4);struct rlimit limit={0,0};setrlimit(RLIMIT_CORE,&limit);
    static int unwind_provider;
    if(wrapped && !kl_hla_observer_unwind_test_use_mock_provider(&unwind_provider))return 14;
    uintptr_t slots[KL_HLA_OBSERVER_ROUTES];int token;
    kl_hla_observer_plan p={};p.image_base=&token;p.qualified=1;
    for(unsigned i=0;i<KL_HLA_OBSERVER_ROUTES;i++){slots[i]=(uintptr_t)original;p.slots[i]=&slots[i];p.targets[i]=slots[i];}
    if(wrapped && !kl_hla_observer_test_attach(&p,kl_trace_stub))return 11;
    next_call=wrapped?(local_call)slots[3]:original;
    for(unsigned n=0;n<32;n++)for(unsigned layers: {1u,2u,4u}) {
        depth=layers;unsigned e=entered,d=destroyed;bool caught=false;
        uint64_t tag=UINT64_C(0x123456789abcdef0)+n;
        try {invoke(next_call,tag);} catch(const failure &v) {caught=v.tag==tag;}
        if(!caught || entered!=e+layers || destroyed!=d+layers+1)return 12;
    }
    kl_hla_observer_stats stats;kl_hla_observer_read(&stats);
    for(auto &row:stats.slide_gate_returns)for(uint64_t v:row)if(v)return 13;
    if(wrapped)kl_hla_observer_detach(&token);
    return 0;
}
static int run(bool wrapped) {
    pid_t pid=fork();if(pid<0)return -2;
    if(pid==0)_exit(child(wrapped));
    int status=0;if(waitpid(pid,&status,0)!=pid)return -3;
    return WIFEXITED(status)?WEXITSTATUS(status):-WTERMSIG(status);
}
int main() {
    int direct=run(false),wrapped=run(true);
    std::printf("{\"direct_status\":%d,\"wrapped_status\":%d,\"cases_per_child\":96,\"original_calls_per_successful_child\":224,\"native_cpp_only\":true,\"gnu_guest_unwind_verified\":false,\"game_executed\":false}\n",direct,wrapped);
    return direct==0 && wrapped==0?0:1;
}
