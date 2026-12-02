/* Host only: staged bytes are copied into non-executable memory. Only controlled
 * native fixture functions run. No Alyx constructors, methods or imports run. */
#include "kl_hla_observer.h"
#include "kl_hla_observer_unwind.h"
#include "kl_hla_observer_profile.h"
#include "kl_hla_aim_profile.h"
#include "klepton.h"
#include <mach-o/loader.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <errno.h>
#include <time.h>
#include <sys/mman.h>
#include <unistd.h>
extern int kl_hla_observer_test_attach(const kl_hla_observer_plan *,void *(*)(const char *,void *,void *));
static unsigned checks,failed;
// This data-only fixture has no GNU guest image. Its explicit provider SPI
// still exercises one-frame admission/refcounts without a production bypass.
kl_image *kl_find_image(const char *name) {(void)name;return NULL;}
#define CHECK(v) do { checks++;if(!(v)){failed++;if(failed<16)fprintf(stderr,"FAIL %d: %s\n",__LINE__,#v);} }while(0)
static unsigned char *read_bytes(const char *path,size_t *n) {
    FILE *f=fopen(path,"rb");if(!f)return NULL;fseek(f,0,SEEK_END);long end=ftell(f);rewind(f);
    if(end<0){fclose(f);return NULL;}unsigned char *b=malloc((size_t)end);if(!b){fclose(f);return NULL;}
    if(fread(b,1,(size_t)end,f)!=(size_t)end){free(b);fclose(f);return NULL;}fclose(f);*n=(size_t)end;return b;
}

/* The engine gate has no fabricated typed prototype. This machine fixture
 * records its incoming argument registers, returns seeded register state, and
 * is invoked through the actual signed trace-cell allocator. No engine runs. */
typedef struct {
    uint64_t input_x[9];
    _Alignas(16) uint64_t input_q[32][2];
    uint64_t callee_seed[10],requested_fpcr,requested_fpsr;
    uint64_t post_x[30];
    _Alignas(16) uint64_t post_q[32][2];
    uint64_t expected_sp,after_sp,expected_fp,x18_before,post_fpcr,post_fpsr,post_nzcv,effective_output;
    uint32_t stack_point[3];
    uint64_t stack_before,stack_after;
} slide_call;
_Static_assert(offsetof(slide_call,input_q)==80 && offsetof(slide_call,callee_seed)==592,"input layout");
_Static_assert(offsetof(slide_call,requested_fpcr)==672 && offsetof(slide_call,post_x)==688,"GP layout");
_Static_assert(offsetof(slide_call,post_q)==928 && offsetof(slide_call,expected_sp)==1440,"SIMD layout");
_Static_assert(offsetof(slide_call,stack_before)==1520 && sizeof(slide_call)==1536,"frame layout");
extern const unsigned char obs_test_original[];
extern void obs_test_call(slide_call *,const void *);
uint64_t obs_test_original_calls,obs_test_original_alignment,obs_test_original_fpcr,obs_test_original_nzcv;
uint64_t obs_test_original_x[9],obs_test_return_x[18];
_Alignas(16) uint64_t obs_test_original_q[8][2],obs_test_return_q[32][2];
uint64_t obs_test_nested_stub,obs_test_nesting;
const uint64_t obs_test_guard_magic=UINT64_C(0xa7a7a7a7a7a7a7a7);
static uint64_t read_fpcr(void){uint64_t v;__asm__ volatile("mrs %0, fpcr":"=r"(v));return v;}
static uint64_t seed(uint64_t n){n^=n<<13;n^=n>>7;n^=n<<17;return n^UINT64_C(0x1234abcef091a275);}
__asm__(
".p2align 2\n"
".globl _obs_test_original\n"
"_obs_test_original:\n"
" stp x29, x30, [sp, #-32]!\n"
" mov x29, sp\n"
" adrp x9, _obs_test_original_calls@PAGE\n"
" ldr x10, [x9, _obs_test_original_calls@PAGEOFF]\n"
" add x10, x10, #1\n"
" str x10, [x9, _obs_test_original_calls@PAGEOFF]\n"
" adrp x9, _obs_test_original_x@PAGE\n"
" add x9, x9, _obs_test_original_x@PAGEOFF\n"
" stp x0, x1, [x9, #0]\n"
" stp x2, x3, [x9, #16]\n"
" stp x4, x5, [x9, #32]\n"
" stp x6, x7, [x9, #48]\n"
" str x8, [x9, #64]\n"
" adrp x9, _obs_test_original_q@PAGE\n"
" add x9, x9, _obs_test_original_q@PAGEOFF\n"
" stp q0, q1, [x9, #0]\n"
" stp q2, q3, [x9, #32]\n"
" stp q4, q5, [x9, #64]\n"
" stp q6, q7, [x9, #96]\n"
" mov x10, sp\n"
" and x10, x10, #15\n"
" adrp x9, _obs_test_original_alignment@PAGE\n"
" str x10, [x9, _obs_test_original_alignment@PAGEOFF]\n"
" mrs x10, nzcv\n"
" adrp x9, _obs_test_original_nzcv@PAGE\n"
" str x10, [x9, _obs_test_original_nzcv@PAGEOFF]\n"
" mrs x10, fpcr\n"
" str x10, [sp, #16]\n"
" adrp x9, _obs_test_original_fpcr@PAGE\n"
" str x10, [x9, _obs_test_original_fpcr@PAGEOFF]\n"
" adrp x9, _obs_test_nesting@PAGE\n"
" ldr x10, [x9, _obs_test_nesting@PAGEOFF]\n"
" cbz x10, L_obs_test_return\n"
" str xzr, [x9, _obs_test_nesting@PAGEOFF]\n"
" adrp x16, _obs_test_nested_stub@PAGE\n"
" ldr x16, [x16, _obs_test_nested_stub@PAGEOFF]\n"
" mov w3, #1\n"
" blr x16\n"
"L_obs_test_return:\n"
" adrp x9, _obs_test_return_q@PAGE\n"
" add x9, x9, _obs_test_return_q@PAGEOFF\n"
" ldp q0, q1, [x9, #0]\n"
" ldp q2, q3, [x9, #32]\n"
" ldp q4, q5, [x9, #64]\n"
" ldp q6, q7, [x9, #96]\n"
" ldp q16, q17, [x9, #256]\n"
" ldp q18, q19, [x9, #288]\n"
" ldp q20, q21, [x9, #320]\n"
" ldp q22, q23, [x9, #352]\n"
" ldp q24, q25, [x9, #384]\n"
" ldp q26, q27, [x9, #416]\n"
" ldp q28, q29, [x9, #448]\n"
" ldp q30, q31, [x9, #480]\n"
" ldr x10, [x9, #136]\n"
" ins v8.d[1], x10\n"
" ldr x10, [x9, #152]\n"
" ins v9.d[1], x10\n"
" ldr x10, [x9, #168]\n"
" ins v10.d[1], x10\n"
" ldr x10, [x9, #184]\n"
" ins v11.d[1], x10\n"
" ldr x10, [x9, #200]\n"
" ins v12.d[1], x10\n"
" ldr x10, [x9, #216]\n"
" ins v13.d[1], x10\n"
" ldr x10, [x9, #232]\n"
" ins v14.d[1], x10\n"
" ldr x10, [x9, #248]\n"
" ins v15.d[1], x10\n"
" ldr x10, [sp, #16]\n"
" eor x10, x10, #0x400000\n"
" msr fpcr, x10\n"
" mov x9, #0x10\n"
" msr fpsr, x9\n"
" mov x9, #0xa0000000\n"
" msr nzcv, x9\n"
" adrp x17, _obs_test_return_x@PAGE\n"
" add x17, x17, _obs_test_return_x@PAGEOFF\n"
" ldp x0, x1, [x17, #0]\n"
" ldp x2, x3, [x17, #16]\n"
" ldp x4, x5, [x17, #32]\n"
" ldp x6, x7, [x17, #48]\n"
" ldp x8, x9, [x17, #64]\n"
" ldp x10, x11, [x17, #80]\n"
" ldp x12, x13, [x17, #96]\n"
" ldp x14, x15, [x17, #112]\n"
" ldr x16, [x17, #128]\n"
" ldr x17, [x17, #136]\n"
" ldp x29, x30, [sp], #32\n"
" ret\n"
".p2align 2\n"
".globl _obs_test_call\n"
"_obs_test_call:\n"
" sub sp, sp, #320\n"
" stp x29, x30, [sp]\n"
" mov x29, sp\n"
" stp x19, x20, [sp, #16]\n"
" stp x21, x22, [sp, #32]\n"
" stp x23, x24, [sp, #48]\n"
" stp x25, x26, [sp, #64]\n"
" stp x27, x28, [sp, #80]\n"
" stp q8, q9, [sp, #96]\n"
" stp q10, q11, [sp, #128]\n"
" stp q12, q13, [sp, #160]\n"
" stp q14, q15, [sp, #192]\n"
" stp x0, x1, [sp, #224]\n"
" mrs x9, fpcr\n"
" str x9, [sp, #256]\n"
" mrs x9, fpsr\n"
" str x9, [sp, #264]\n"
" mrs x9, nzcv\n"
" str x9, [sp, #272]\n"
" mov x9, sp\n"
" str x9, [x0, #1440]\n"
" str x29, [x0, #1456]\n"
" str x18, [x0, #1464]\n"
" adrp x9, _obs_test_guard_magic@PAGE\n"
" ldr x9, [x9, _obs_test_guard_magic@PAGEOFF]\n"
" stp x9, x9, [sp, #280]\n"
" stp x9, x9, [sp, #296]\n"
" mov x17, x0\n"
" ldr x9, [x17, #672]\n"
" msr fpcr, x9\n"
" ldr x9, [x17, #680]\n"
" msr fpsr, x9\n"
" ldp q0, q1, [x17, #80]\n"
" ldp q2, q3, [x17, #112]\n"
" ldp q4, q5, [x17, #144]\n"
" ldp q6, q7, [x17, #176]\n"
" ldp q8, q9, [x17, #208]\n"
" ldp q10, q11, [x17, #240]\n"
" ldp q12, q13, [x17, #272]\n"
" ldp q14, q15, [x17, #304]\n"
" ldp q16, q17, [x17, #336]\n"
" ldp q18, q19, [x17, #368]\n"
" ldp q20, q21, [x17, #400]\n"
" ldp q22, q23, [x17, #432]\n"
" ldp q24, q25, [x17, #464]\n"
" ldp q26, q27, [x17, #496]\n"
" ldp q28, q29, [x17, #528]\n"
" ldp q30, q31, [x17, #560]\n"
" add x9, x17, #592\n"
" ldp x19, x20, [x9, #0]\n"
" ldp x21, x22, [x9, #16]\n"
" ldp x23, x24, [x9, #32]\n"
" ldp x25, x26, [x9, #48]\n"
" ldp x27, x28, [x9, #64]\n"
" ldp x0, x1, [x17, #0]\n"
" ldp x2, x3, [x17, #16]\n"
" ldp x4, x5, [x17, #32]\n"
" ldp x6, x7, [x17, #48]\n"
" ldr x8, [x17, #64]\n"
" cmn x1, #1\n"
" b.ne L_external_output\n"
" add x1, sp, #288\n"
"L_external_output:\n"
" str x1, [x17, #1496]\n"
" ldr x16, [sp, #232]\n"
" blr x16\n"
" stp x16, x17, [sp, #240]\n"
" ldr x16, [sp, #224]\n"
" add x17, x16, #688\n"
" stp x0, x1, [x17, #0]\n"
" stp x2, x3, [x17, #16]\n"
" stp x4, x5, [x17, #32]\n"
" stp x6, x7, [x17, #48]\n"
" stp x8, x9, [x17, #64]\n"
" stp x10, x11, [x17, #80]\n"
" stp x12, x13, [x17, #96]\n"
" stp x14, x15, [x17, #112]\n"
" ldp x9, x10, [sp, #240]\n"
" stp x9, x10, [x17, #128]\n"
" stp x18, x19, [x17, #144]\n"
" stp x20, x21, [x17, #160]\n"
" stp x22, x23, [x17, #176]\n"
" stp x24, x25, [x17, #192]\n"
" stp x26, x27, [x17, #208]\n"
" stp x28, x29, [x17, #224]\n"
" add x17, x16, #928\n"
" stp q0, q1, [x17, #0]\n"
" stp q2, q3, [x17, #32]\n"
" stp q4, q5, [x17, #64]\n"
" stp q6, q7, [x17, #96]\n"
" stp q8, q9, [x17, #128]\n"
" stp q10, q11, [x17, #160]\n"
" stp q12, q13, [x17, #192]\n"
" stp q14, q15, [x17, #224]\n"
" stp q16, q17, [x17, #256]\n"
" stp q18, q19, [x17, #288]\n"
" stp q20, q21, [x17, #320]\n"
" stp q22, q23, [x17, #352]\n"
" stp q24, q25, [x17, #384]\n"
" stp q26, q27, [x17, #416]\n"
" stp q28, q29, [x17, #448]\n"
" stp q30, q31, [x17, #480]\n"
" mov x9, sp\n"
" str x9, [x16, #1448]\n"
" mrs x9, fpcr\n"
" str x9, [x16, #1472]\n"
" mrs x9, fpsr\n"
" str x9, [x16, #1480]\n"
" mrs x9, nzcv\n"
" str x9, [x16, #1488]\n"
" ldr x9, [sp, #280]\n"
" str x9, [x16, #1520]\n"
" ldr x9, [sp, #304]\n"
" str x9, [x16, #1528]\n"
" ldr x9, [sp, #288]\n"
" str x9, [x16, #1504]\n"
" ldr w9, [sp, #296]\n"
" str w9, [x16, #1512]\n"
" ldr x9, [sp, #256]\n"
" msr fpcr, x9\n"
" ldr x9, [sp, #264]\n"
" msr fpsr, x9\n"
" ldr x9, [sp, #272]\n"
" msr nzcv, x9\n"
" ldp q8, q9, [sp, #96]\n"
" ldp q10, q11, [sp, #128]\n"
" ldp q12, q13, [sp, #160]\n"
" ldp q14, q15, [sp, #192]\n"
" ldp x19, x20, [sp, #16]\n"
" ldp x21, x22, [sp, #32]\n"
" ldp x23, x24, [sp, #48]\n"
" ldp x25, x26, [sp, #64]\n"
" ldp x27, x28, [sp, #80]\n"
" ldp x29, x30, [sp]\n"
" add sp, sp, #320\n"
" ret\n"
);

static _Atomic unsigned actual_calls,thread_errors;
static long mixed(long a,long b,long c,long d,long e,long f,long g,long h,
                  double i,double j,double k,double l,double m,double n,double o,double p,
                  long q,long r,long s) {
    atomic_fetch_add(&actual_calls,1);
    return a+2*b+3*c+4*d+5*e+6*f+7*g+8*h+(long)(i+2*j+3*k+4*l+5*m+6*n+7*o+8*p)*1000+q*100000+r*200000+s*300000;
}
typedef long (*mixed_fn)(long,long,long,long,long,long,long,long,double,double,double,double,double,double,double,double,long,long,long);
#define ARGS 1,2,3,4,5,6,7,8,1.25,2.25,3.25,4.25,5.25,6.25,7.25,8.25,9,10,11
typedef struct {float m[16];} matrix;
static matrix matrix_fn(const matrix *m,float scale) {matrix r;for(int i=0;i<16;i++)r.m[i]=m->m[i]*scale;return r;}
typedef matrix (*matrix_call)(const matrix *,float);
static uintptr_t nested_matrix;
static long nested(long n) {matrix a={{1,2,3,4}},b=((matrix_call)nested_matrix)(&a,3);return n+(long)b.m[3];}
static long alternate(long n) {return n+999;}
static int fail_at,allocated;
static void *fail_allocate(const char *name,void *desc,void *tramp) {
    if(++allocated==fail_at)return NULL;
    return kl_trace_stub(name,desc,tramp);
}
static uintptr_t *change_slot;
static void *changing_allocate(const char *name,void *desc,void *tramp) {
    void *p=kl_trace_stub(name,desc,tramp);if(++allocated==KL_HLA_OBSERVER_ROUTES)*change_slot=(uintptr_t)alternate;return p;
}
/* Inject a provider whose successful registration changes a slot before
 * attach resumes. This models the provider-lock interval independently of
 * the earlier allocator-mutation test and verifies the acquired ref balances. */
static const unsigned char *mutation_frame;
static unsigned mutation_registers,mutation_deregisters;
static uintptr_t *registration_change_slot;
static void mutation_register(const void *frame) {
    mutation_frame=frame;mutation_registers++;
    __atomic_store_n(registration_change_slot,(uintptr_t)alternate,__ATOMIC_RELEASE);
}
static void mutation_deregister(const void *frame) {
    mutation_deregisters++;
    if(mutation_frame==frame)mutation_frame=NULL;
}
static const void *mutation_find(void *pc,kl_hla_observer_unwind_bases *bases) {
    if(!mutation_frame)return NULL;
    uint64_t start,length;memcpy(&start,mutation_frame+28,8);memcpy(&length,mutation_frame+36,8);
    uintptr_t address=(uintptr_t)pc;
    if(address<start || address-start>=length)return NULL;
    *bases=(kl_hla_observer_unwind_bases){0,0,(void *)(uintptr_t)start};
    return mutation_frame+20;
}
static kl_hla_observer_plan synthetic_plan(uintptr_t slots[KL_HLA_OBSERVER_ROUTES],void *base) {
    slots[0]=(uintptr_t)mixed;slots[1]=(uintptr_t)matrix_fn;slots[2]=(uintptr_t)nested;slots[3]=(uintptr_t)obs_test_original;
    kl_hla_observer_plan p={.image_base=base,.qualified=1};
    for(int i=0;i<KL_HLA_OBSERVER_ROUTES;i++){p.slots[i]=&slots[i];p.targets[i]=slots[i];}return p;
}
struct thread_args {mixed_fn f;long expected;};
static void *repeat(void *arg) {
    struct thread_args *a=arg;
    for(int i=0;i<5000;i++)if(a->f(ARGS)!=a->expected)atomic_fetch_add(&thread_errors,1);
    return NULL;
}
static unsigned slide_cases;
static void check_machine(const slide_call *c) {
    for(unsigned i=0;i<9;i++)CHECK(obs_test_original_x[i]==c->input_x[i]);
    for(unsigned i=0;i<8;i++)for(unsigned j=0;j<2;j++)CHECK(obs_test_original_q[i][j]==c->input_q[i][j]);
    CHECK(obs_test_original_alignment==0 && obs_test_original_fpcr==c->requested_fpcr);
    CHECK(c->expected_sp==c->after_sp && !(c->after_sp&15));
    CHECK(c->post_x[29]==c->expected_fp && c->post_x[18]==c->x18_before);
    for(unsigned i=19;i<29;i++)CHECK(c->post_x[i]==c->callee_seed[i-19]);
    for(unsigned i=8;i<16;i++)CHECK(c->post_q[i][0]==c->input_q[i][0]);
    CHECK(c->post_fpcr==(c->requested_fpcr^UINT64_C(0x400000)));
    CHECK(c->post_fpsr==0x10 && c->post_nzcv==UINT64_C(0xa0000000));
    CHECK(c->stack_before==obs_test_guard_magic && c->stack_after==obs_test_guard_magic);
}
static void check_slide(uintptr_t stub) {
    size_t page=(size_t)sysconf(_SC_PAGESIZE);
    void *unreadable=mmap(NULL,page,PROT_NONE,MAP_PRIVATE|MAP_ANON,-1,0);
    CHECK(unreadable!=MAP_FAILED);if(unreadable==MAP_FAILED)return;
    const uint32_t hands[]={0,1,2,UINT32_MAX},returns[]={0,1,2,3,UINT32_MAX};
    const uint64_t initial_fpcr=read_fpcr();
    kl_hla_observer_stats before,after;kl_hla_observer_read(&before);
    uint64_t expected[3][4];memcpy(expected,before.slide_gate_returns,sizeof expected);
    slide_call direct={0},wrapped={0};
    for(unsigned n=0;n<64;n++)for(unsigned h=0;h<4;h++)for(unsigned r=0;r<5;r++) {
        memset(&direct,0,sizeof direct);
        for(unsigned i=0;i<9;i++)direct.input_x[i]=seed(n*100+i);
        /* Opaque pointer arguments deliberately address unreadable memory.
         * Only the controlled original fixture stores their integer values. */
        direct.input_x[0]=(uintptr_t)unreadable;direct.input_x[1]=(uintptr_t)unreadable;direct.input_x[2]=(uintptr_t)unreadable;
        direct.input_x[3]=(seed(n*10+3)&UINT64_C(0xffffffff00000000))|hands[h];
        for(unsigned i=0;i<32;i++)for(unsigned j=0;j<2;j++)direct.input_q[i][j]=seed(n*1000+i*2+j);
        for(unsigned i=0;i<10;i++)direct.callee_seed[i]=seed(n*2000+i+100);
        direct.requested_fpcr=(initial_fpcr&~UINT64_C(0xc00000))|((uint64_t)(n%4)<<22);
        direct.requested_fpsr=0;wrapped=direct;
        for(unsigned i=0;i<18;i++)obs_test_return_x[i]=seed(n*3000+i+200);
        obs_test_return_x[0]=(obs_test_return_x[0]&UINT64_C(0xffffffff00000000))|returns[r];
        for(unsigned i=0;i<32;i++)for(unsigned j=0;j<2;j++)obs_test_return_q[i][j]=seed(n*4000+i*2+j+300);
        uint64_t calls=obs_test_original_calls;
        obs_test_call(&direct,obs_test_original);check_machine(&direct);
        uint64_t original_flags=obs_test_original_nzcv;
        CHECK(obs_test_original_calls==calls+1);
        obs_test_call(&wrapped,(void *)stub);check_machine(&wrapped);
        CHECK(obs_test_original_calls==calls+2); // no observer reinvocation
        CHECK(obs_test_original_nzcv==original_flags); // no pre-call flag changes
        for(unsigned i=0;i<18;i++)CHECK(direct.post_x[i]==wrapped.post_x[i]);
        for(unsigned i=0;i<32;i++)for(unsigned j=0;j<2;j++)CHECK(direct.post_q[i][j]==wrapped.post_q[i][j]);
        CHECK(read_fpcr()==initial_fpcr);
        expected[h<2?h:2][r<3?r:3]++;slide_cases++;
    }
    kl_hla_observer_read(&after);
    CHECK(memcmp(expected,after.slide_gate_returns,sizeof expected)==0);
    CHECK(after.teleport_controller_calls==before.teleport_controller_calls);
    CHECK(after.player_move_calls==before.player_move_calls && after.hand_use_calls==before.hand_use_calls);
    /* Outer ID0 and nested ID1 use independent saved descriptors/hand IDs.
     * The original result and FP state must remain identical on outer return. */
    wrapped=direct;wrapped.input_x[3]=0;obs_test_return_x[0]=2;
    obs_test_nested_stub=stub;obs_test_nesting=1;
    uint64_t calls=obs_test_original_calls;
    obs_test_call(&wrapped,(void *)stub);
    CHECK(obs_test_original_calls==calls+2 && obs_test_nesting==0);
    CHECK(wrapped.post_x[0]==2 && wrapped.post_fpsr==0x10 && wrapped.post_nzcv==UINT64_C(0xa0000000));
    CHECK(wrapped.post_fpcr==(wrapped.requested_fpcr^UINT64_C(0x400000)));
    expected[0][2]++;expected[1][2]++;kl_hla_observer_read(&after);
    CHECK(memcmp(expected,after.slide_gate_returns,sizeof expected)==0);
    CHECK(read_fpcr()==initial_fpcr && !munmap(unreadable,page));
}
int main(int argc,char **argv) {
    static int unwind_provider;
    CHECK(kl_hla_observer_unwind_test_use_mock_provider(&unwind_provider));
    CHECK(argc==3);if(argc!=3)return 2;
    size_t size=0;unsigned char *mapped=read_bytes(argv[2],&size);CHECK(mapped!=NULL);if(!mapped)return 2;
    CHECK(size==HLA_DATA_START+HLA_DATA_VM_SIZE || size==KLA_DATA_START+KLA_DATA_VM);
    void *base=mapped+HLA_ELF_BASE;struct mach_header_64 *mh=(void *)mapped;
    kl_hla_observer_plan p;setenv("KL_HLA_POSE_OBSERVER","0",1);
    CHECK(kl_hla_observer_prepare(argv[1],mh,base,HLA_GUEST_SPAN,&p)==0&&!p.qualified);
    unsetenv("KL_HLA_POSE_OBSERVER");setenv("KL_ALYX_HANDS_ONLY","0",1);
    CHECK(kl_hla_observer_prepare(argv[1],mh,base,HLA_GUEST_SPAN,&p)==0);
    setenv("KL_ALYX_HANDS_ONLY","1",1);
    CHECK(kl_hla_observer_prepare(argv[1],mh,base,HLA_GUEST_SPAN,&p)==1);
    setenv("KL_HLA_POSE_OBSERVER","0",1);
    CHECK(kl_hla_observer_prepare(argv[1],mh,base,HLA_GUEST_SPAN,&p)==0);
    setenv("KL_HLA_POSE_OBSERVER","1",1);
    CHECK(kl_hla_observer_prepare("/not/a/game",mh,base,HLA_GUEST_SPAN,&p)==0);
    clock_t begin=clock();
    CHECK(kl_hla_observer_prepare(argv[1],mh,base,HLA_GUEST_SPAN,&p)==1);
    double qualify_ms=1000.*(clock()-begin)/CLOCKS_PER_SEC;
    CHECK(p.qualified&&p.image_base==base);
    for(int i=0;i<KL_HLA_OBSERVER_ROUTES;i++)CHECK(p.slots[i]==(uintptr_t *)((char *)base+hla_sites[i].slot));
    /* Unchanged disk is not enough: compare actual loaded text and data. */
    for(int i=0;i<2;i++) {
        size_t pos=i?HLA_DATA_START+128:HLA_TEXT_START+128;mapped[pos]^=1;
        CHECK(kl_hla_observer_prepare(argv[1],mh,base,HLA_GUEST_SPAN,&p)==-1&&!p.qualified);mapped[pos]^=1;
    }
    CHECK(kl_hla_observer_prepare(argv[1],mh,(char *)base+4096,HLA_GUEST_SPAN,&p)==-1&&!p.qualified);
    CHECK(kl_hla_observer_prepare(argv[1],mh,base,HLA_GUEST_SPAN-8,&p)==-1&&!p.qualified);
    CHECK(kl_hla_observer_prepare("/no/such/libserver",mh,base,HLA_GUEST_SPAN,&p)==-1&&!p.qualified);
    CHECK(kl_hla_observer_prepare(argv[1],mh,base,HLA_GUEST_SPAN,&p)==1);
    /* Every fourth-site component remains inside full-image qualification.
     * A refusal must leave the whole plan empty, not retain three old routes. */
    size_t faults[]={HLA_ELF_BASE+hla_sites[3].relocation,
                     HLA_ELF_BASE+hla_sites[3].relocation+8,
                     HLA_ELF_BASE+hla_sites[3].relocation+16,
                     HLA_ELF_BASE+hla_sites[3].slot,
                     HLA_ELF_BASE+hla_sites[3].target};
    for(unsigned f=0;f<sizeof faults/sizeof faults[0];f++) {
        mapped[faults[f]]^=1;
        CHECK(kl_hla_observer_prepare(argv[1],mh,base,HLA_GUEST_SPAN,&p)==-1&&!p.qualified);
        for(unsigned i=0;i<KL_HLA_OBSERVER_ROUTES;i++)CHECK(p.slots[i]==NULL&&p.targets[i]==0);
        mapped[faults[f]]^=1;
    }
    CHECK(kl_hla_observer_prepare(argv[1],mh,base,HLA_GUEST_SPAN,&p)==1);
    CHECK(memcmp((char *)base+hla_sites[3].target,hla_slide_gate_prefix,sizeof hla_slide_gate_prefix)==0);
    /* Simulate only the four ordinary RELATIVE writes. Never execute targets. */
    for(int i=0;i<KL_HLA_OBSERVER_ROUTES;i++)*p.slots[i]=p.targets[i];
    *p.slots[1]+=4;
    CHECK(!kl_hla_observer_test_attach(&p,kl_trace_stub));
    CHECK(*p.slots[0]==p.targets[0]&&*p.slots[1]==p.targets[1]+4&&*p.slots[2]==p.targets[2]);
    *p.slots[1]=p.targets[1];*p.slots[3]+=4;
    CHECK(!kl_hla_observer_test_attach(&p,kl_trace_stub));
    for(unsigned i=0;i<KL_HLA_OBSERVER_ROUTES;i++)CHECK(*p.slots[i]==p.targets[i]+(i==3?4:0));
    *p.slots[3]=p.targets[3];CHECK(kl_hla_observer_test_attach(&p,kl_trace_stub));
    for(int i=0;i<KL_HLA_OBSERVER_ROUTES;i++)CHECK(*p.slots[i]!=p.targets[i]);
    kl_hla_observer_plan duplicate;setenv("KL_HLA_POSE_OBSERVER","0",1);
    CHECK(kl_hla_observer_prepare(argv[1],mh,base,HLA_GUEST_SPAN,&duplicate)==-2);
    kl_hla_observer_detach(base);for(int i=0;i<KL_HLA_OBSERVER_ROUTES;i++)CHECK(*p.slots[i]==p.targets[i]);free(mapped);
    /* Allocation failures must leave every slot at its original target. */
    int token;uintptr_t slots[KL_HLA_OBSERVER_ROUTES];
    for(int n=1;n<=KL_HLA_OBSERVER_ROUTES;n++) {
        p=synthetic_plan(slots,&token);allocated=0;fail_at=n;
        CHECK(!kl_hla_observer_test_attach(&p,fail_allocate));
        for(int i=0;i<KL_HLA_OBSERVER_ROUTES;i++)CHECK(slots[i]==p.targets[i]);
    }
    p=synthetic_plan(slots,&token);allocated=0;change_slot=&slots[2];
    CHECK(!kl_hla_observer_test_attach(&p,changing_allocate));
    CHECK(slots[0]==p.targets[0]&&slots[1]==p.targets[1]&&slots[2]==(uintptr_t)alternate);
    static int mutation_provider;
    const kl_hla_observer_unwind_test_provider injected={&mutation_provider,mutation_register,mutation_deregister,mutation_find};
    for(unsigned changed=0;changed<KL_HLA_OBSERVER_ROUTES;changed++) {
        p=synthetic_plan(slots,&token);registration_change_slot=&slots[changed];
        mutation_frame=NULL;mutation_registers=mutation_deregisters=0;
        kl_hla_observer_stats mutation_before,mutation_after;kl_hla_observer_read(&mutation_before);
        CHECK(kl_hla_observer_unwind_test_set_provider(&injected));
        CHECK(!kl_hla_observer_test_attach(&p,kl_trace_stub));
        /* The external slot change remains; none of the other three slots may
         * contain a cell or be rebound as a side effect of the refusal. */
        for(unsigned i=0;i<KL_HLA_OBSERVER_ROUTES;i++)
            CHECK(slots[i]==(i==changed?(uintptr_t)alternate:p.targets[i]));
        CHECK(mutation_registers==1 && mutation_deregisters==1 && mutation_frame==NULL);
        CHECK(kl_hla_observer_unwind_provider_unloading(&mutation_provider));
        kl_hla_observer_read(&mutation_after);
        CHECK(mutation_after.active_images==mutation_before.active_images);
        CHECK(mutation_after.attached_images==mutation_before.attached_images);
        CHECK(mutation_after.refused_images==mutation_before.refused_images+1);
        /* Normally no-op. Keep a deliberately broken implementation bounded
         * in the negative control before attempting another provider setup. */
        kl_hla_observer_detach(&token);
        CHECK(kl_hla_observer_unwind_test_set_provider(NULL));
    }
    CHECK(kl_hla_observer_unwind_test_use_mock_provider(&unwind_provider));
    p=synthetic_plan(slots,&token);p.slots[2]=p.slots[0];p.targets[2]=p.targets[0];CHECK(!kl_hla_observer_test_attach(&p,kl_trace_stub));
    p=synthetic_plan(slots,&token);CHECK(kl_hla_observer_test_attach(&p,kl_trace_stub));
    uintptr_t old_stubs[KL_HLA_OBSERVER_ROUTES];memcpy(old_stubs,slots,sizeof slots);nested_matrix=slots[1];
    long expected=mixed(ARGS);kl_hla_observer_stats before,after;kl_hla_observer_read(&before);
    errno=E2BIG;CHECK(((mixed_fn)slots[0])(ARGS)==expected);CHECK(errno==E2BIG);
    matrix a;for(int i=0;i<16;i++)a.m[i]=(float)i;
    matrix direct=matrix_fn(&a,1.25f),through=((matrix_call)slots[1])(&a,1.25f);
    CHECK(memcmp(&direct,&through,sizeof direct)==0);CHECK(((long(*)(long))slots[2])(17)==29);
    kl_hla_observer_read(&after);
    CHECK(after.teleport_controller_calls==before.teleport_controller_calls+1);
    CHECK(after.player_move_calls==before.player_move_calls+2);
    CHECK(after.hand_use_calls==before.hand_use_calls+1);
    check_slide(slots[3]);
    pthread_t threads[4];struct thread_args args={(mixed_fn)slots[0],expected};
    for(int i=0;i<4;i++)CHECK(pthread_create(&threads[i],NULL,repeat,&args)==0);
    for(int i=0;i<1000;i++){kl_hla_observer_read(&after);CHECK(after.active_images==1);}
    for(int i=0;i<4;i++)CHECK(pthread_join(threads[i],NULL)==0);
    CHECK(atomic_load(&thread_errors)==0);kl_hla_observer_read(&after);
    CHECK(after.teleport_controller_calls==before.teleport_controller_calls+20001);
    kl_hla_observer_detach(&token);for(int i=0;i<KL_HLA_OBSERVER_ROUTES;i++)CHECK(slots[i]==p.targets[i]);
    /* A retained cell forwards to the same live synthetic target after detach,
     * but no longer increments the retired image's counters. */
    kl_hla_observer_read(&before);
    slide_call retired={0};retired.requested_fpcr=read_fpcr();
    retired.input_x[3]=1;obs_test_return_x[0]=1;
    uint64_t retired_calls=obs_test_original_calls;
    obs_test_call(&retired,(void *)old_stubs[3]);kl_hla_observer_read(&after);
    CHECK(obs_test_original_calls==retired_calls+1 && retired.post_x[0]==1);
    CHECK(memcmp(before.slide_gate_returns,after.slide_gate_returns,sizeof before.slide_gate_returns)==0);
    /* Reuse the same image address with a different original target. New cells
     * must not deduplicate onto the retired instance's function pointers. */
    p=synthetic_plan(slots,&token);slots[2]=p.targets[2]=(uintptr_t)alternate;
    CHECK(kl_hla_observer_test_attach(&p,kl_trace_stub));for(int i=0;i<KL_HLA_OBSERVER_ROUTES;i++)CHECK(slots[i]!=old_stubs[i]);
    CHECK(((long(*)(long))slots[2])(1)==1000);
    /* Simulate another interposer taking one slot before quiescent teardown. */
    slots[1]=(uintptr_t)alternate;kl_hla_observer_detach(&token);
    CHECK(slots[0]==p.targets[0]&&slots[1]==(uintptr_t)alternate&&slots[2]==p.targets[2]);
    unsigned reloads=0;
    for(;reloads<40;reloads++) {
        p=synthetic_plan(slots,&token);
        if(!kl_hla_observer_test_attach(&p,kl_trace_stub))break;
        for(int i=0;i<KL_HLA_OBSERVER_ROUTES;i++)CHECK(slots[i]!=p.targets[i]);
        kl_hla_observer_detach(&token);for(int i=0;i<KL_HLA_OBSERVER_ROUTES;i++)CHECK(slots[i]==p.targets[i]);
    }
    CHECK(reloads>0&&reloads<40);for(int i=0;i<KL_HLA_OBSERVER_ROUTES;i++)CHECK(slots[i]==p.targets[i]);
    kl_hla_observer_read(&after);CHECK(after.active_images==0);CHECK(after.attached_images>=2);
    printf("{\"checks\":%u,\"failed\":%u,\"concurrent_calls\":20000,\"qualified_real_prepared_image\":true,\"qualify_cpu_ms\":%.3f,\"bounded_reload_attempts\":%u,\"slide_machine_cases\":%u,\"registration_mutations\":4,\"game_executed\":false}\n",checks,failed,qualify_ms,reloads,slide_cases);
    return failed?1:0;
}
