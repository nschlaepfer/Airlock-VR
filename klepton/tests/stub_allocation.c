/* Fault injection is confined to a separately compiled kl_image.c object.
 * Tests execute controlled native functions through production signed cells.
 * No original game binary, app, or headset is loaded. */
#include "klepton.h"
#include "kl_hla_observer.h"
#include "kl_hla_observer_unwind.h"
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <stdio.h>
#include <signal.h>
#include <pthread.h>
#include <stdatomic.h>
#include <unistd.h>
static int fail_realloc,fail_strdup;
kl_image *kl_find_image(const char *name) {(void)name;return NULL;}
static unsigned live_names,realloc_calls,checks,failures;
static void *owned_names[512];
void *kl_stub_test_realloc(void *p,size_t n) {
    realloc_calls++;
    if(fail_realloc){fail_realloc=0;return NULL;}
    return realloc(p,n);
}
char *kl_stub_test_strdup(const char *s) {
    if(fail_strdup){fail_strdup=0;return NULL;}
    char *p=strdup(s);
    if(p){for(unsigned i=0;i<512;i++)if(!owned_names[i]){owned_names[i]=p;live_names++;break;}}
    return p;
}
void kl_stub_test_free(void *p) {
    for(unsigned i=0;i<512;i++)if(owned_names[i]==p&&p){owned_names[i]=NULL;live_names--;break;}
    free(p);
}
static void fallback(void) {}
void *kl_shim_lookup(const char *name) {return !strcmp(name,"__klepton_unresolved")?(void *)fallback:NULL;}
static _Atomic unsigned logged;
void kl_gl_trace_log(const char *name){if(name&&*name)atomic_fetch_add(&logged,1);}
extern void kl_gl_trace_tramp(void);
extern unsigned char kl_stub_trace_cells[],kl_stub_named_cells[];
extern void *kl_stub_trace_slots[2048],*kl_stub_named_slots[32768];
extern int kl_hla_observer_test_attach(const kl_hla_observer_plan *,void *(*)(const char *,void *,void *));
typedef struct {const char *name;void *real;} descriptor;
static long real(long n){return n*7+13;}
static long left(long n){return n+10;}
static long right(long n){return n+20;}
static long held(long n){return n+30;}
static long named(const char *name){return !strcmp(name,"named-retry")?123:0;}
#define CHECK(v) do{checks++;if(!(v)){failures++;fprintf(stderr,"FAIL %d: %s\n",__LINE__,#v);}}while(0)
/* Prevent crash-report/core files during the deliberate pre-fix reproduction. */
static void crashed(int sig){(void)sig;const char msg[]="controlled allocator crash\n";(void)write(2,msg,sizeof msg-1);_Exit(101);}
static void trace_failure(unsigned existing,int fail_name) {
    static descriptor d[66];static char names[66][32];void *stubs[66]={0};
    for(unsigned i=0;i<existing;i++) {
        snprintf(names[i],sizeof names[i],"existing-%u",i);d[i]=(descriptor){names[i],real};
        stubs[i]=kl_trace_stub(names[i],&d[i],kl_gl_trace_tramp);
        CHECK(stubs[i]==kl_stub_trace_cells+i*8);
        CHECK(((long(*)(long))stubs[i])(i)==real(i));
    }
    void *before[2048];memcpy(before,kl_stub_trace_slots,sizeof before);
    unsigned char text_before[8192];memcpy(text_before,kl_stub_trace_cells,sizeof text_before);
    unsigned live_before=live_names;
    unsigned i=existing;snprintf(names[i],sizeof names[i],"trace-retry");d[i]=(descriptor){names[i],real};
    if(fail_name)fail_strdup=1;else fail_realloc=1;
    CHECK(kl_trace_stub(names[i],&d[i],kl_gl_trace_tramp)==NULL);
    CHECK(memcmp(before,kl_stub_trace_slots,sizeof before)==0);
    CHECK(memcmp(text_before,kl_stub_trace_cells,sizeof text_before)==0);
    CHECK(live_names==live_before);
    for(unsigned k=0;k<existing;k++) {
        CHECK(kl_trace_stub(names[k],&d[k],kl_gl_trace_tramp)==stubs[k]);
        CHECK(((long(*)(long))stubs[k])(k)==real(k));
    }
    stubs[i]=kl_trace_stub(names[i],&d[i],kl_gl_trace_tramp);
    CHECK(stubs[i]==kl_stub_trace_cells+i*8);
    CHECK(((long(*)(long))stubs[i])(99)==real(99));
    CHECK(kl_trace_stub(names[i],&d[i],kl_gl_trace_tramp)==stubs[i]);
    CHECK(live_names==live_before+1);
}
static void named_failure(void) {
    void *before[32768];memcpy(before,kl_stub_named_slots,sizeof before);
    fail_realloc=1;CHECK(kl_named_stub("named-retry",named)==(void *)fallback);
    CHECK(memcmp(before,kl_stub_named_slots,sizeof before)==0);CHECK(live_names==0);
    void *stub=kl_named_stub("named-retry",named);CHECK(stub==kl_stub_named_cells);
    CHECK(((long(*)(void))stub)()==123);CHECK(kl_named_stub("named-retry",named)==stub);
}
static void observer_failure(void) {
    static int unwind_provider;
    CHECK(kl_hla_observer_unwind_test_use_mock_provider(&unwind_provider));
    int token;uintptr_t slots[4]={(uintptr_t)left,(uintptr_t)right,(uintptr_t)held,(uintptr_t)held};
    kl_hla_observer_plan p={.image_base=&token,.qualified=1};
    for(int i=0;i<4;i++){p.slots[i]=&slots[i];p.targets[i]=slots[i];}
    fail_realloc=1;CHECK(!kl_hla_observer_test_attach(&p,kl_trace_stub));
    for(int i=0;i<4;i++)CHECK(slots[i]==p.targets[i]);CHECK(live_names==0);
    kl_hla_observer_stats s;kl_hla_observer_read(&s);CHECK(s.active_images==0);
    CHECK(kl_hla_observer_test_attach(&p,kl_trace_stub));
    for(int i=0;i<3;i++)CHECK(((long(*)(long))slots[i])(5)==5+10*(i+1));
    kl_hla_observer_read(&s);CHECK(s.teleport_controller_calls==1&&s.player_move_calls==1&&s.hand_use_calls==1);
    kl_hla_observer_detach(&token);for(int i=0;i<4;i++)CHECK(slots[i]==p.targets[i]);
}
static descriptor concurrent_desc[192];
static char concurrent_names[192][32];
static void *concurrent_stubs[192];
static _Atomic unsigned registration_errors,declines;
static void *register_batch(void *arg) {
    unsigned start=64+(unsigned)(uintptr_t)arg*32;
    for(unsigned i=start;i<start+32;i++) {
        void *s=kl_trace_stub(concurrent_names[i],&concurrent_desc[i],kl_gl_trace_tramp);
        if(!s){atomic_fetch_add(&declines,1);s=kl_trace_stub(concurrent_names[i],&concurrent_desc[i],kl_gl_trace_tramp);}
        concurrent_stubs[i]=s;
        if(!s || ((long(*)(long))s)(i)!=real(i))atomic_fetch_add(&registration_errors,1);
    }
    return NULL;
}
static void concurrent_failure(void) {
    for(unsigned i=0;i<192;i++) {
        snprintf(concurrent_names[i],32,"parallel-%u",i);
        concurrent_desc[i]=(descriptor){concurrent_names[i],real};
        if(i<64){concurrent_stubs[i]=kl_trace_stub(concurrent_names[i],&concurrent_desc[i],kl_gl_trace_tramp);CHECK(concurrent_stubs[i]!=NULL);}
    }
    fail_realloc=1;pthread_t threads[4];
    for(unsigned i=0;i<4;i++)CHECK(pthread_create(&threads[i],NULL,register_batch,(void *)(uintptr_t)i)==0);
    for(unsigned i=0;i<4;i++)CHECK(pthread_join(threads[i],NULL)==0);
    CHECK(atomic_load(&registration_errors)==0);CHECK(atomic_load(&declines)==1);CHECK(live_names==192);
    unsigned char seen[192]={0};
    for(unsigned i=0;i<192;i++) {
        uintptr_t offset=(uintptr_t)concurrent_stubs[i]-(uintptr_t)kl_stub_trace_cells;
        CHECK(offset%8==0&&offset/8<192);if(offset%8||offset/8>=192)continue;
        CHECK(!seen[offset/8]);seen[offset/8]=1;
        CHECK(kl_trace_stub(concurrent_names[i],&concurrent_desc[i],kl_gl_trace_tramp)==concurrent_stubs[i]);
        CHECK(((long(*)(long))concurrent_stubs[i])(i)==real(i));
    }
}
int main(int argc,char **argv) {
    signal(SIGSEGV,crashed);signal(SIGBUS,crashed);
    if(argc!=2)return 2;
    if(!strcmp(argv[1],"first"))trace_failure(0,0);
    else if(!strcmp(argv[1],"growth"))trace_failure(64,0);
    else if(!strcmp(argv[1],"name"))trace_failure(0,1);
    else if(!strcmp(argv[1],"named"))named_failure();
    else if(!strcmp(argv[1],"observer"))observer_failure();
    else if(!strcmp(argv[1],"concurrent"))concurrent_failure();
    else return 2;
    printf("{\"mode\":\"%s\",\"checks\":%u,\"failed\":%u,\"live_names\":%u,\"realloc_calls\":%u,\"game_executed\":false}\n",argv[1],checks,failures,live_names,realloc_calls);
    return failures?1:0;
}
