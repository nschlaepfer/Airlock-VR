/* Only the exact native slide observer frame is registered with the guest GNU
 * unwinder. No native personality/LSDA or unrelated frame is registered. */
#include "kl_hla_observer_unwind.h"
#include "klepton.h"
#include <dlfcn.h>
#include <limits.h>
#include <mach-o/getsect.h>
#include <mach-o/loader.h>
#include <pthread.h>
#include <stdint.h>
#include <string.h>

extern const unsigned char kl_hla_observer_slide_tramp[];
extern const unsigned char kl_hla_observer_slide_tramp_end[];
#ifndef KL_HLA_OBSERVER_UNWIND_TESTING
typedef struct { void *tbase, *dbase, *func; } kl_hla_observer_unwind_bases;
#endif
typedef struct {
    void *base;
    void (*reg)(const void *);
    void (*dereg)(const void *);
    const void *(*find)(void *, kl_hla_observer_unwind_bases *);
} provider;
enum { FRAME_BYTES=76, SECTION_LIMIT=1024*1024, REF_LIMIT=256 };
static pthread_mutex_t mu=PTHREAD_MUTEX_INITIALIZER;
static _Alignas(16) unsigned char owned[FRAME_BYTES];
static provider active;
static unsigned refs;
static int registered, poisoned;

static uint32_t u32(const void *p) { uint32_t x;memcpy(&x,p,4);return x; }
static uint64_t u64(const void *p) { uint64_t x;memcpy(&x,p,8);return x; }
static void put32(void *p,uint32_t x) { memcpy(p,&x,4); }
static void put64(void *p,uint64_t x) { memcpy(p,&x,8); }
static int relative(uintptr_t address,uint64_t encoded,uintptr_t *result) {
    int64_t delta;memcpy(&delta,&encoded,8);
    if(delta>=0) { if((uint64_t)delta>UINTPTR_MAX-address)return 0;*result=address+(uintptr_t)delta; }
    else { uint64_t magnitude=~(uint64_t)delta+1;if(magnitude>address)return 0;*result=address-(uintptr_t)magnitude; }
    return 1;
}
static int record_boundary(const unsigned char *section,size_t size,size_t wanted) {
    size_t at=0;
    while(at<wanted) {
        if(size-at<4)return 0;
        uint32_t length=u32(section+at);
        if(!length) { at+=4;continue; }
        if(length==UINT32_MAX || length<4 || length>size-at-4)return 0;
        at+=(size_t)length+4;
    }
    return at==wanted;
}

/* We inspect record lengths and supported zR CIE headers to locate our FDE.
 * Other augmentations (including personalities/LSDA) are skipped, never
 * followed. These exact rules describe the three-instruction prologue and
 * matching epilogue in kl_hla_observer_tramp.S. Copy emitted rules, not a second
 * independently generated unwind program. Changed compiler/assembly layouts
 * fail closed and need a new ABI regression. */
static int copy_frame(const unsigned char *section,size_t size,uintptr_t vm,
                      uintptr_t start,uintptr_t end,unsigned char *out,size_t cap) {
    static const unsigned char cie[20]={16,0,0,0,0,0,0,0,1,'z','R',0,1,0x78,30,1,0x10,0x0c,31,0};
    static const unsigned char before_delta[]={0,0x44,0x0e,0xc0,6,0x44,0x9d,0x68,0x9e,0x67,0x44,0x0d,29,3};
    static const unsigned char after_delta[]={0x0c,31,0xc0,6,0x44,0xdd,0xde,0x44,0x0e,0,0,0};
    if(!section || !out || size<20 || size>SECTION_LIMIT || cap<FRAME_BYTES
       || vm>UINTPTR_MAX-size || end<=start || end-start<24 || end-start>4096)return 0;
    size_t found=SIZE_MAX,cie_at=0;
    for(size_t at=0;at<size;) {
        if(size-at<4)return 0;
        uint32_t length=u32(section+at);
        if(!length) { at+=4;continue; }
        if(length==UINT32_MAX || length<4 || length>size-at-4)return 0;
        uint32_t backward=u32(section+at+4);
        if(backward && backward<=at+4) {
            size_t c=at+4-backward;
            // A CIE must precede the FDE and fit wholly before it.
            if(c<=at && at-c>=20 && !memcmp(section+c,cie,sizeof cie) && length>=24) {
                uintptr_t pc;
                if(!relative(vm+at+8,u64(section+at+8),&pc))return 0;
                if(pc==start) {
                    if(found!=SIZE_MAX || length!=48 || u64(section+at+16)!=end-start
                       || memcmp(section+at+24,before_delta,sizeof before_delta)
                       || memcmp(section+at+40,after_delta,sizeof after_delta))return 0;
                    // Validate the referenced CIE as a real record boundary,
                    // only for our matching FDE. At most one extra bounded
                    // walk; no cap on unrelated CIEs in a large linked image.
                    if(!record_boundary(section,size,c))return 0;
                    uint16_t advance;memcpy(&advance,section+at+38,2);
                    if(advance!=end-start-24)return 0;
                    found=at;cie_at=c;
                }
            }
        }
        at+=(size_t)length+4;
    }
    if(found==SIZE_MAX)return 0;
    unsigned char frame[FRAME_BYTES]={0};
    memcpy(frame,section+cie_at,20);memcpy(frame+20,section+found,52);
    frame[16]=0;                       // DW_EH_PE_absptr; native-width is 8.
    put32(frame+24,24);                // copied FDE back-reference to its CIE
    put64(frame+28,start);             // no borrowed PC-relative source address
    memcpy(out,frame,sizeof frame);    // explicit zero-length terminator at72
    return 1;
}

static int native_frame(unsigned char *out) {
    Dl_info info={0};
    if(!dladdr(kl_hla_observer_slide_tramp,&info) || !info.dli_fbase)return 0;
    const struct mach_header_64 *mh=info.dli_fbase;
    if(mh->magic!=MH_MAGIC_64 || mh->cputype!=CPU_TYPE_ARM64
       || mh->ncmds>1024 || mh->sizeofcmds>SECTION_LIMIT)return 0;
    unsigned long size=0;
    const unsigned char *section=getsectiondata(mh,"__TEXT","__eh_frame",&size);
    if(!section || !size || size>SECTION_LIMIT)return 0;
    return copy_frame(section,(size_t)size,(uintptr_t)section,
                      (uintptr_t)kl_hla_observer_slide_tramp,
                      (uintptr_t)kl_hla_observer_slide_tramp_end,out,FRAME_BYTES);
}

typedef struct { uint32_t type,flags;uint64_t offset,vaddr,paddr,filesz,memsz,align; } phdr;
static int in_exec(kl_image *image,const void *function) {
    uintptr_t base=(uintptr_t)kl_base(image),pc=(uintptr_t)function;
    size_t span=kl_span(image);unsigned count=0;const phdr *ph=kl_phdrs(image,&count);
    if(!pc || pc<base || pc-base>=span || !ph || count>128)return 0;
    for(unsigned i=0;i<count;i++)
        if(ph[i].type==1 && (ph[i].flags&1) && ph[i].vaddr<=span
           && ph[i].filesz<=span-ph[i].vaddr && pc-base>=ph[i].vaddr
           && pc-base-ph[i].vaddr<ph[i].filesz)return 1;
    return 0;
}
static int provider_id(kl_image *image) {
    // Locally qualified steamrt4 GCC14.2.0-19 libgcc_s. Build ID is an identity
    // check, not a cryptographic attestation; immutable provider hashes are also
    // checked by packaging. Runtime relocations preclude hashing all live bytes.
    static const unsigned char id[20]={0x3c,0xc7,0xba,0x55,0xe9,0x4c,0xd9,0xfd,0x48,0x97,0x31,0x53,0xfd,0xec,0x04,0x4d,0x36,0x9f,0xbc,0xb0};
    unsigned count=0;const phdr *ph=kl_phdrs(image,&count);
    const unsigned char *base=kl_base(image);size_t span=kl_span(image);
    if(!base || !span || !ph || count>128)return 0;
    int matches=0;
    for(unsigned i=0;i<count;i++)if(ph[i].type==4) {
        if(ph[i].vaddr>span || ph[i].filesz>span-ph[i].vaddr || ph[i].filesz>65536)return 0;
        const unsigned char *p=base+ph[i].vaddr;size_t n=(size_t)ph[i].filesz;
        for(size_t at=0;at<n;) {
            if(n-at<12)return 0;
            uint32_t ns=u32(p+at),ds=u32(p+at+4),type=u32(p+at+8);
            size_t names=((size_t)ns+3)&~(size_t)3,desc=((size_t)ds+3)&~(size_t)3;
            if(names>n-at-12 || desc>n-at-12-names)return 0;
            if(type==3 && ns==4 && !memcmp(p+at+12,"GNU",4)) {
                if(ds!=sizeof id || memcmp(p+at+12+names,id,sizeof id))return 0;
                matches++;
            }
            at+=12+names+desc;
        }
    }
    return matches==1;
}

#ifdef KL_HLA_OBSERVER_UNWIND_TESTING
static kl_hla_observer_unwind_test_provider injected;
#endif
static int resolve(provider *p) {
#ifdef KL_HLA_OBSERVER_UNWIND_TESTING
    if(injected.provider_base) {
        *p=(provider){injected.provider_base,injected.register_frame,injected.deregister_frame,injected.find_fde};
        return p->reg && p->dereg && p->find;
    }
#endif
    kl_image *image=kl_find_image("libgcc_s.so.1");
    if(!image || !provider_id(image))return 0;
    void *r=kl_sym(image,"__register_frame"),*d=kl_sym(image,"__deregister_frame"),*f=kl_sym(image,"_Unwind_Find_FDE");
    if(!in_exec(image,r) || !in_exec(image,d) || !in_exec(image,f))return 0;
    *p=(provider){kl_base(image),(void(*)(const void*))r,(void(*)(const void*))d,
                 (const void *(*)(void*,kl_hla_observer_unwind_bases*))f};
    return 1;
}
static int owns_fde(provider p) {
    kl_hla_observer_unwind_bases bases={0};
    const void *fde=p.find((void*)(kl_hla_observer_slide_tramp+24),&bases);
    return fde==owned+20 && bases.func==(void*)kl_hla_observer_slide_tramp;
}
static int remove_frame(void) {
    active.dereg(owned);
    kl_hla_observer_unwind_bases bases={0};
    uintptr_t found=(uintptr_t)active.find((void*)(kl_hla_observer_slide_tramp+24),&bases);
    if(found>=(uintptr_t)owned && found-(uintptr_t)owned<sizeof owned) {
        poisoned=1;return 0;           // retain metadata/provider on failed removal
    }
    registered=0;active=(provider){0};memset(owned,0,sizeof owned);return 1;
}
int kl_hla_observer_unwind_acquire(void) {
    pthread_mutex_lock(&mu);provider p={0};int ok=0;
    if(poisoned || refs==REF_LIMIT || !resolve(&p))goto done;
    if(registered) {
        if(p.base!=active.base || p.reg!=active.reg || p.dereg!=active.dereg || p.find!=active.find
           || !owns_fde(active))goto done;
        refs++;ok=1;goto done;
    }
    if(!native_frame(owned))goto done;
    // Refuse ambiguous existing registration; ownership must be exact.
    kl_hla_observer_unwind_bases bases={0};
    if(p.find((void*)(kl_hla_observer_slide_tramp+24),&bases))goto done;
    active=p;p.reg(owned);registered=1;
    if(!owns_fde(active)) { remove_frame();goto done; }
    refs=1;ok=1;
done:pthread_mutex_unlock(&mu);return ok;
}
int kl_hla_observer_unwind_release(void) {
    pthread_mutex_lock(&mu);int ok=0;
    if(refs && registered && !poisoned) { refs--;ok=refs?1:remove_frame(); }
    pthread_mutex_unlock(&mu);return ok;
}
int kl_hla_observer_unwind_provider_unloading(void *base) {
    pthread_mutex_lock(&mu);int ok=!(registered && active.base==base);
    pthread_mutex_unlock(&mu);return ok;
}

#ifdef KL_HLA_OBSERVER_UNWIND_TESTING
int kl_hla_observer_unwind_test_set_provider(const kl_hla_observer_unwind_test_provider *p) {
    pthread_mutex_lock(&mu);int ok=!registered && !refs && !poisoned;
    if(ok)injected=p?*p:(kl_hla_observer_unwind_test_provider){0};
    pthread_mutex_unlock(&mu);return ok;
}
static const unsigned char *mock_frame;
static void mock_register(const void *p) { mock_frame=p; }
static void mock_deregister(const void *p) { if(mock_frame==p)mock_frame=NULL; }
static const void *mock_find(void *pc,kl_hla_observer_unwind_bases *b) {
    if(!mock_frame)return NULL;uintptr_t start=(uintptr_t)u64(mock_frame+28),address=(uintptr_t)pc;
    if(address<start || address-start>=u64(mock_frame+36))return NULL;
    *b=(kl_hla_observer_unwind_bases){0,0,(void*)start};return mock_frame+20;
}
int kl_hla_observer_unwind_test_use_mock_provider(void *base) {
    kl_hla_observer_unwind_test_provider p={base,mock_register,mock_deregister,mock_find};
    return base && kl_hla_observer_unwind_test_set_provider(&p);
}
int kl_hla_observer_unwind_test_copy(const void *p,size_t n,size_t vm,size_t begin,
                                    size_t end,void *out,size_t cap) {
    return copy_frame(p,n,vm,begin,end,out,cap);
}
#endif
