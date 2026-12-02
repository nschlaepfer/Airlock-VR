/* Bounded metadata/lifecycle checks. Actual GNU transit is a separate fixture. */
#include "kl_hla_observer_unwind.h"
#include "klepton.h"
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <pthread.h>
#include <sys/resource.h>
#include <sys/wait.h>
#include <unistd.h>
static unsigned checks;
#define CHECK(x) do { checks++;if(!(x)){fprintf(stderr,"line %d: %s\n",__LINE__,#x);exit(1);} } while(0)
/* No actual guest provider in this unit binary. The real probe uses kl_image. */
kl_image *kl_find_image(const char *n){(void)n;return NULL;}
void *kl_base(kl_image *p){(void)p;return NULL;}
size_t kl_span(kl_image *p){(void)p;return 0;}
const void *kl_phdrs(kl_image *p,unsigned *n){(void)p;*n=0;return NULL;}
void *kl_sym(kl_image *p,const char *n){(void)p;(void)n;return NULL;}
void kl_hla_observer_record(void *a,void *b){(void)a;(void)b;}
void kl_hla_observer_record_slide(void *a,unsigned b,unsigned c){(void)a;(void)b;(void)c;}
extern const unsigned char kl_hla_observer_slide_tramp[],kl_hla_observer_slide_tramp_end[];
static uint64_t read64(const void *p){uint64_t n;memcpy(&n,p,8);return n;}
static void write64(void *p,uint64_t n){memcpy(p,&n,8);}
static const unsigned char emitted[72]={
 0x10,0,0,0,0,0,0,0,1,0x7a,0x52,0,1,0x78,0x1e,1,0x10,0x0c,0x1f,0,
 0x30,0,0,0,0x18,0,0,0,0,0,0,0,0,0,0,0,0x54,1,0,0,0,0,0,0,
 0,0x44,0x0e,0xc0,6,0x44,0x9d,0x68,0x9e,0x67,0x44,0x0d,0x1d,3,0x3c,1,
 0x0c,0x1f,0xc0,6,0x44,0xdd,0xde,0x44,0x0e,0,0,0};
static int parse(const void *p,size_t n,void *out){return kl_hla_observer_unwind_test_copy(p,n,0x1000,0x3000,0x3154,out,76);}
static void metadata(void){
 unsigned char data[144],out[80],prior[80];memcpy(data,emitted,72);write64(data+28,0x3000-(0x1000+28));
 memset(out,0xa5,sizeof out);CHECK(parse(data,72,out));CHECK(out[16]==0);CHECK(read64(out+28)==0x3000);CHECK(read64(out+36)==340);
 CHECK(!memcmp(out+72,"\0\0\0\0",4));CHECK(out[76]==0xa5);
 // Every truncation fails without touching the caller output.
 memset(out,0xa5,sizeof out);memcpy(prior,out,sizeof out);
 for(size_t n=0;n<72;n++){CHECK(!parse(data,n,out));CHECK(!memcmp(out,prior,sizeof out));}
 // Unsupported CIEs, malformed bounds/back-reference, wrong CFA program and
 // wrong function range all fail. Function pointer mutation is tested below.
 for(size_t i=0;i<72;i++)if(i<28 || i>=36){unsigned char save=data[i];data[i]^=0x80;CHECK(!parse(data,72,out));CHECK(!memcmp(out,prior,sizeof out));data[i]=save;}
 write64(data+28,0x4000-(0x1000+28));CHECK(!parse(data,72,out));write64(data+28,0x3000-(0x1000+28));
 CHECK(!kl_hla_observer_unwind_test_copy(data,72,UINTPTR_MAX-20,0x3000,0x3154,out,76));
 CHECK(!kl_hla_observer_unwind_test_copy(data,72,0x1000,0x3000,0x3154,out,75));
 CHECK(!kl_hla_observer_unwind_test_copy(NULL,72,0x1000,0x3000,0x3154,out,76));
 // Duplicate exact target FDE, with its correct second CIE-relative pointer.
 memcpy(data+72,data,72);write64(data+100,0x3000-(0x1000+100));CHECK(!parse(data,144,out));
 // Negative relative target supported without integer-wrap acceptance.
 memcpy(data,emitted,72);write64(data+28,(uint64_t)(int64_t)(0x800-(0x1000+28)));
 CHECK(kl_hla_observer_unwind_test_copy(data,72,0x1000,0x800,0x954,out,76));
 write64(data+28,INT64_MIN);CHECK(!parse(data,72,out));
 // Deterministic corruption sweep never emits partial records.
 uint32_t rng=0x82d43u;unsigned rejected=0;
 for(unsigned i=0;i<4096;i++){
   memcpy(data,emitted,72);write64(data+28,0x3000-(0x1000+28));
   rng=rng*1664525u+1013904223u;size_t at=rng%72;data[at]^=(unsigned char)(1u<<(rng>>16)%8);
   memset(out,0xa5,sizeof out);int ok=parse(data,72,out);CHECK(!ok);CHECK(!memcmp(out,prior,sizeof out));rejected+=!ok;
 }CHECK(rejected==4096);
 // The linked xrOS app has53 supported CIEs; the observer uses the52nd.
 // Unrelated CIE count is not a limit on admitting this one exact FDE.
 unsigned char many[53*20+52];
 for(unsigned i=0;i<52;i++)memcpy(many+i*20,emitted,20);
 memcpy(many+52*20,emitted+20,52);write64(many+52*20+8,0x3000-(0x1000+52*20+8));
 memcpy(many+52*20+52,emitted,20);
 CHECK(parse(many,sizeof many,out));CHECK(read64(out+28)==0x3000);
 // An exact-looking CIE inside another record is not a valid referenced CIE.
 unsigned char forged[92]={0};forged[0]=36;memcpy(forged+20,emitted,20);memcpy(forged+40,emitted+20,52);
 write64(forged+48,0x3000-(0x1000+48));memset(out,0xa5,sizeof out);
 CHECK(!parse(forged,sizeof forged,out));CHECK(!memcmp(out,prior,sizeof out));
}
static const unsigned char *record;static unsigned regs,deregs;static int no_register,no_deregister,wrong_fde;
static void reg(const void *p){regs++;if(!no_register)record=p;}
static void dereg(const void *p){deregs++;if(!no_deregister && record==p)record=NULL;}
static const void *find(void *pc,kl_hla_observer_unwind_bases *b){
 if(!record)return NULL;uintptr_t start=(uintptr_t)read64(record+28),p=(uintptr_t)pc;
 if(p<start || p-start>=read64(record+36))return NULL;
 *b=(kl_hla_observer_unwind_bases){0,0,(void*)start};return record+20+(wrong_fde?1:0);
}
static void lifecycle(void){
 int a,b;CHECK(!kl_hla_observer_unwind_acquire());CHECK(!kl_hla_observer_unwind_release());
 kl_hla_observer_unwind_test_provider p={&a,reg,dereg,find};CHECK(kl_hla_observer_unwind_test_set_provider(&p));
 no_register=1;CHECK(!kl_hla_observer_unwind_acquire());CHECK(regs==1 && deregs==1);CHECK(kl_hla_observer_unwind_provider_unloading(&a));no_register=0;
 wrong_fde=1;CHECK(!kl_hla_observer_unwind_acquire());CHECK(!record);wrong_fde=0;
 for(unsigned cycle=0;cycle<8;cycle++){
   unsigned r=regs,d=deregs;CHECK(kl_hla_observer_unwind_acquire());CHECK(record && record[16]==0);CHECK(read64(record+28)==(uintptr_t)kl_hla_observer_slide_tramp);
   CHECK(read64(record+36)==(uintptr_t)kl_hla_observer_slide_tramp_end-(uintptr_t)kl_hla_observer_slide_tramp);
   CHECK(!memcmp(record+72,"\0\0\0\0",4));CHECK(!kl_hla_observer_unwind_provider_unloading(&a));CHECK(kl_hla_observer_unwind_provider_unloading(&b));
   CHECK(!kl_hla_observer_unwind_test_use_mock_provider(&b));
   for(unsigned i=1;i<256;i++)CHECK(kl_hla_observer_unwind_acquire());
   CHECK(!kl_hla_observer_unwind_acquire());CHECK(regs==r+1 && deregs==d);
   for(unsigned i=1;i<256;i++)CHECK(kl_hla_observer_unwind_release());
   CHECK(record && !kl_hla_observer_unwind_provider_unloading(&a));CHECK(kl_hla_observer_unwind_release());CHECK(!record);
   CHECK(regs==r+1 && deregs==d+1);CHECK(kl_hla_observer_unwind_provider_unloading(&a));CHECK(!kl_hla_observer_unwind_release());
 }
 CHECK(kl_hla_observer_unwind_test_use_mock_provider(&b));CHECK(kl_hla_observer_unwind_acquire());CHECK(kl_hla_observer_unwind_release());
 CHECK(kl_hla_observer_unwind_test_set_provider(NULL));CHECK(!kl_hla_observer_unwind_acquire());
}
static void retained_failure(void){
 pid_t pid=fork();CHECK(pid>=0);if(!pid){
   int token;kl_hla_observer_unwind_test_provider p={&token,reg,dereg,find};
   if(!kl_hla_observer_unwind_test_set_provider(&p) || !kl_hla_observer_unwind_acquire())_exit(2);
   no_deregister=1;
   if(kl_hla_observer_unwind_release() || kl_hla_observer_unwind_provider_unloading(&token)
      || kl_hla_observer_unwind_acquire() || kl_hla_observer_unwind_test_set_provider(NULL))_exit(3);
   _exit(0);
 }int status=0;CHECK(waitpid(pid,&status,0)==pid);CHECK(WIFEXITED(status) && WEXITSTATUS(status)==0);
}
static void *worker(void *opaque){
 unsigned *failed=opaque;for(unsigned i=0;i<128;i++)
   if(!kl_hla_observer_unwind_acquire() || !kl_hla_observer_unwind_release())(*failed)++;
 return NULL;
}
static void concurrent_refs(void){
 int token;CHECK(kl_hla_observer_unwind_test_use_mock_provider(&token));CHECK(kl_hla_observer_unwind_acquire());
 pthread_t threads[8];unsigned failures[8]={0};
 for(unsigned i=0;i<8;i++)CHECK(pthread_create(&threads[i],NULL,worker,&failures[i])==0);
 for(unsigned i=0;i<8;i++){CHECK(pthread_join(threads[i],NULL)==0);CHECK(!failures[i]);}
 CHECK(!kl_hla_observer_unwind_provider_unloading(&token));CHECK(kl_hla_observer_unwind_release());
 CHECK(kl_hla_observer_unwind_provider_unloading(&token));CHECK(kl_hla_observer_unwind_test_set_provider(NULL));
}
int main(void){struct rlimit no_core={0,0};setrlimit(RLIMIT_CORE,&no_core);alarm(10);metadata();lifecycle();retained_failure();concurrent_refs();printf("{\"checks\":%u,\"concurrent_reference_pairs\":1024,\"failures\":0,\"production_provider_executed\":false}\n",checks);return 0;}
