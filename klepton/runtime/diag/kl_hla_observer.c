#include "kl_hla_observer.h"
#include "kl_hla_observer_profile.h"
#include "kl_hla_observer_unwind.h"
#include "kl_hla_aim.h"
#include "klepton.h"
#include "kl_env.h"
#include <CommonCrypto/CommonDigest.h>
#include <mach-o/loader.h>
#include <stdatomic.h>
#include <pthread.h>
#include <fcntl.h>
#include <unistd.h>
#include <sys/stat.h>
#include <stdio.h>
#include <string.h>
#include <errno.h>

/* Descriptors are retained for process lifetime: the signed cell allocator also
 * retains them. Each image attempt gets unique names, never an old image target.
 * A finite pool prevents unbounded growth on repeated unload/reload/failures. */
#define INSTANCE_LIMIT 32
struct instance;
typedef struct {
    const char *name;                  /* trace-cell descriptor layout */
    void *real;
    struct instance *owner;
    _Atomic uint64_t calls;
    char name_storage[64];
} route;
typedef struct instance {
    void *base;
    uintptr_t *slots[KL_HLA_OBSERVER_ROUTES];
    uintptr_t stubs[KL_HLA_OBSERVER_ROUTES];
    route routes[KL_HLA_OBSERVER_ROUTES];
    _Atomic uint64_t slide_gate_returns[3][4];
    _Atomic int active;
    int attached;
    int unwind_owned;
} instance;
static instance instances[INSTANCE_LIMIT];
static unsigned used, refused;
static pthread_mutex_t observer_mu=PTHREAD_MUTEX_INITIALIZER;
extern void kl_hla_observer_tramp(void),kl_hla_observer_slide_tramp(void);

/* Hot path: only a lock-free counter. No clocks, allocation, file I/O, entity
 * reads, floating point or input publication. Arguments are restored in .S. */
_Static_assert(ATOMIC_LLONG_LOCK_FREE==2,"observer counters must be lock-free");
void kl_hla_observer_record(void *descriptor, void *self) {
    (void)self;
    route *r=descriptor;
    if (atomic_load_explicit(&r->owner->active,memory_order_relaxed))
        atomic_fetch_add_explicit(&r->calls,1,memory_order_relaxed);
#ifdef KL_HLA_OBSERVER_TESTING
    /* Force the forwarding test to exercise restoration, even when this small
     * counter currently happens not to touch every argument/result register. */
    __asm__ volatile("mov x0,#1\n mov x1,#2\n mov x2,#3\n mov x3,#4\n"
                     "mov x4,#5\n mov x5,#6\n mov x6,#7\n mov x7,#8\n"
                     "mov x8,#0x1234\n mov x16,#0x5678\n"
                     "movi v0.16b,#0\n movi v1.16b,#0\n movi v2.16b,#0\n movi v3.16b,#0\n"
                     "movi v4.16b,#0\n movi v5.16b,#0\n movi v6.16b,#0\n movi v7.16b,#0"
                     :::"x0","x1","x2","x3","x4","x5","x6","x7","x8","x16",
                        "v0","v1","v2","v3","v4","v5","v6","v7");
#endif
}

/* Post-call only. The wrapper supplies scalar copies of the original w3 and
 * returned w0. No receiver/query pointer is read or passed to this function.
 * One cell is incremented per returned gate call while the image is active. */
void kl_hla_observer_record_slide(void *descriptor,uint32_t raw_return,uint32_t hand_id) {
    route *r=descriptor;
    if(atomic_load_explicit(&r->owner->active,memory_order_relaxed))
        atomic_fetch_add_explicit(&r->owner->slide_gate_returns[hand_id<2?hand_id:2][raw_return<3?raw_return:3],
                                  1,memory_order_relaxed);
}

static int has_image(void *base) {
    for(unsigned i=0;i<used;i++)
        if(instances[i].base==base && atomic_load(&instances[i].active))return 1;
    return 0;
}
static int refusal(const char *why) {
    pthread_mutex_lock(&observer_mu);refused++;pthread_mutex_unlock(&observer_mu);
    fprintf(stderr,"[hla-observer] disabled for this image: %s\n",why);
    return -1;
}
static int digest_matches(const void *p,size_t n,const unsigned char expected[32]) {
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    if(n>UINT32_MAX)return 0;
    CC_SHA256(p,(CC_LONG)n,digest);
    return memcmp(digest,expected,sizeof digest)==0;
}
/* Hash immutable file content, normalizing only signature allocation lengths.
 * Header/linkage changes still fail; CMS acceptance belongs to dyld/AMFI. */
static int file_matches(const char *path) {
    int fd=open(path,O_RDONLY);if(fd<0)return 0;
    struct stat st;int ok=fstat(fd,&st)==0 && S_ISREG(st.st_mode)
        && st.st_size>(off_t)HLA_FILE_PREFIX && st.st_size<(off_t)HLA_FILE_PREFIX+32*1024*1024;
    CC_SHA256_CTX ctx;CC_SHA256_Init(&ctx);
    unsigned char buf[16384];size_t pos=0;
    while(ok && pos<HLA_FILE_PREFIX) {
        size_t n=HLA_FILE_PREFIX-pos;if(n>sizeof buf)n=sizeof buf;
        ssize_t got=pread(fd,buf,n,(off_t)pos);
        if(got<0 && errno==EINTR)continue;
        if(got!=(ssize_t)n){ok=0;break;}
        for(unsigned i=0;i<3;i++)for(size_t j=0;j<hla_normalize[i][1];j++) {
            size_t byte=hla_normalize[i][0]+j;
            if(byte>=pos && byte-pos<n)buf[byte-pos]=0;
        }
        CC_SHA256_Update(&ctx,buf,(CC_LONG)n);pos+=n;
    }
    unsigned char digest[32];CC_SHA256_Final(digest,&ctx);close(fd);
    return ok && memcmp(digest,hla_file_digest,32)==0;
}
static int segments_match(const struct mach_header_64 *mh,void *base,size_t span) {
    if(!mh || mh->magic!=MH_MAGIC_64 || mh->cputype!=CPU_TYPE_ARM64
       || mh->filetype!=MH_DYLIB || mh->sizeofcmds>HLA_TEXT_START-sizeof *mh
       || mh->ncmds>64 || (uintptr_t)base!=(uintptr_t)mh+HLA_ELF_BASE
       || span!=HLA_GUEST_SPAN)return 0;
    const unsigned char *p=(const unsigned char *)(mh+1),*end=p+mh->sizeofcmds;
    int text=0,data=0;
    for(unsigned n=0;n<mh->ncmds;n++) {
        if((size_t)(end-p)<sizeof(struct load_command))return 0;
        const struct load_command *lc=(const void *)p;
        if(lc->cmdsize<sizeof *lc || lc->cmdsize%8 || lc->cmdsize>(size_t)(end-p))return 0;
        if(lc->cmd==LC_SEGMENT_64) {
            if(lc->cmdsize<sizeof(struct segment_command_64))return 0;
            const struct segment_command_64 *s=(const void *)p;
            if(!strncmp(s->segname,"__TEXT",16)) {
                if(text++ || s->vmaddr!=0 || s->vmsize!=HLA_TEXT_END || s->fileoff!=0
                   || s->filesize!=HLA_TEXT_END || s->maxprot!=5 || s->initprot!=5)return 0;
            } else if(!strncmp(s->segname,"__DATA",16)) {
                if(data++ || s->vmaddr!=HLA_DATA_START || s->vmsize!=HLA_DATA_VM_SIZE
                   || s->filesize!=HLA_DATA_FILE_SIZE || s->fileoff!=HLA_DATA_FILE_OFFSET
                   || s->maxprot!=3 || s->initprot!=3)return 0;
            }
        }
        p+=lc->cmdsize;
    }
    return p==end && text==1 && data==1;
}
int kl_hla_observer_prepare(const char *path,const struct mach_header_64 *mh,
                            void *base,size_t span,kl_hla_observer_plan *out) {
    if(!out)return -1;
    memset(out,0,sizeof *out);
    pthread_mutex_lock(&observer_mu);int duplicate=has_image(base);pthread_mutex_unlock(&observer_mu);
    if(duplicate)return -2;
    /* Existing Documents/alyx-env.txt overrides bundled defaults wholesale.
     * Follow the existing hands-only mode without rewriting that user file;
     * an explicit observer=0 still disables this diagnostic. */
    if(!path || !kl_env_on("KL_HLA_POSE_OBSERVER",kl_env_on("KL_ALYX_HANDS_ONLY",0)))return 0;
    const char *name=strrchr(path,'/');name=name?name+1:path;
    if(strcmp(name,"libserver") && strcmp(name,"libserver.dylib"))return 0;
    if(access(path,R_OK)!=0)return refusal("prepared file unavailable");
    int aim_profile=0;
    if(!file_matches(path)) {
        aim_profile=kl_hla_aim_profile_matches(mh,base,span);
        if(!aim_profile)return refusal("unrecognized prepared build");
    }
    if(!aim_profile && !segments_match(mh,base,span))return refusal("loaded layout differs");
    const unsigned char *mapped=(const void *)mh;
    if(!aim_profile && (!digest_matches(mapped+HLA_TEXT_START,HLA_TEXT_END-HLA_TEXT_START,hla_text_digest)
       || !digest_matches(mapped+HLA_DATA_START,HLA_DATA_FILE_SIZE,hla_data_digest)))
        return refusal("loaded content differs before relocation");
    /* The complete read-only relocation table is in the hashed text above.
     * Profile generation also requires exactly one RELATIVE entry for each slot.
     * Recheck all four semantic tuples before returning a complete plan. */
    kl_hla_observer_plan p={.image_base=base,.qualified=1};
    for(unsigned i=0;i<KL_HLA_OBSERVER_ROUTES;i++) {
        uint64_t rel[3],value;
        memcpy(rel,(unsigned char *)base+hla_sites[i].relocation,24);
        memcpy(&value,(unsigned char *)base+hla_sites[i].slot,8);
        if(rel[0]!=hla_sites[i].slot || rel[1]!=1027 || rel[2]!=hla_sites[i].target
           || value!=hla_sites[i].target)return refusal("required prebind site differs");
        if(i==3 && memcmp((unsigned char *)base+hla_sites[i].target,hla_slide_gate_prefix,
                         sizeof hla_slide_gate_prefix)!=0)return refusal("slide gate prefix differs");
        p.slots[i]=(uintptr_t *)((unsigned char *)base+hla_sites[i].slot);
        p.targets[i]=(uintptr_t)base+hla_sites[i].target;
    }
    *out=p;return 1;
}

typedef void *(*cell_allocator)(const char *,void *,void *);
static int attach(const kl_hla_observer_plan *p,cell_allocator allocate) {
    if(!p || !p->qualified || !p->image_base || !allocate)return 0;
    pthread_mutex_lock(&observer_mu);
    if(has_image(p->image_base) || used==INSTANCE_LIMIT)goto decline;
    for(unsigned i=0;i<KL_HLA_OBSERVER_ROUTES;i++) {
        if(!p->slots[i] || (uintptr_t)p->slots[i]%8 || !p->targets[i]
           || __atomic_load_n(p->slots[i],__ATOMIC_ACQUIRE)!=p->targets[i])goto decline;
        for(unsigned j=0;j<i;j++)if(p->slots[i]==p->slots[j])goto decline;
    }
    instance *s=&instances[used++];s->base=p->image_base;
    for(unsigned i=0;i<KL_HLA_OBSERVER_ROUTES;i++) {
        s->slots[i]=p->slots[i];route *r=&s->routes[i];
        snprintf(r->name_storage,sizeof r->name_storage,"hla-observer-%u-%u",used,i);
        r->name=r->name_storage;r->real=(void *)p->targets[i];r->owner=s;
        s->stubs[i]=(uintptr_t)allocate(r->name,r,i==3?(void *)kl_hla_observer_slide_tramp:(void *)kl_hla_observer_tramp);
        if(!s->stubs[i])goto decline;
    }
    /* Recheck after allocations; none of the slots has been changed yet. */
    for(unsigned i=0;i<KL_HLA_OBSERVER_ROUTES;i++)
        if(__atomic_load_n(s->slots[i],__ATOMIC_ACQUIRE)!=p->targets[i])goto decline;
    // A normal-return observer keeps a native frame around the guest call.
    // Its GNU unwind entry must exist before exposing any of these routes.
    if(!kl_hla_observer_unwind_acquire()) {
        fprintf(stderr,"[hla-slide-gate] unavailable=unwind_registration\n");
        goto decline;
    }
    s->unwind_owned=1;
    // Registration can take a provider lock. Preserve the same all-or-nothing
    // prebind check across that interval, balancing the acquired unwind ref.
    for(unsigned i=0;i<KL_HLA_OBSERVER_ROUTES;i++) {
        if(__atomic_load_n(s->slots[i],__ATOMIC_ACQUIRE)!=p->targets[i]) {
            s->unwind_owned=0;
            if(!kl_hla_observer_unwind_release())
                fprintf(stderr,"[hla-slide-gate] unwind_registration_retained=1\n");
            goto decline;
        }
    }
    atomic_store(&s->active,1);s->attached=1;
    for(unsigned i=0;i<KL_HLA_OBSERVER_ROUTES;i++)__atomic_store_n(s->slots[i],s->stubs[i],__ATOMIC_RELEASE);
    pthread_mutex_unlock(&observer_mu);return 1;
decline:
    refused++;pthread_mutex_unlock(&observer_mu);return 0;
}
int kl_hla_observer_attach(const kl_hla_observer_plan *plan) {
    int ok=attach(plan,kl_trace_stub);
    fprintf(stderr,"[hla-observer] %s\n",ok?"three entry counters attached; no pose/input changes":"attachment refused; no observer slots written");
    if(ok)fprintf(stderr,"[hla-slide-gate] qualified return counters attached; raw hand IDs and return codes only\n");
    return ok;
}
void kl_hla_observer_detach(void *base) {
    pthread_mutex_lock(&observer_mu);
    for(unsigned n=0;n<used;n++) {
        instance *s=&instances[n];if(s->base!=base || !atomic_load(&s->active))continue;
        /* Caller has stopped guest execution before unloading. Do not clobber
         * a different interposer which might have replaced a slot afterwards. */
        atomic_store(&s->active,0);
        for(unsigned i=0;i<KL_HLA_OBSERVER_ROUTES;i++) {
            uintptr_t expected=s->stubs[i];
            __atomic_compare_exchange_n(s->slots[i],&expected,(uintptr_t)s->routes[i].real,
                                         0,__ATOMIC_RELEASE,__ATOMIC_RELAXED);
        }
        if(s->unwind_owned) {
            s->unwind_owned=0;
            if(!kl_hla_observer_unwind_release())
                fprintf(stderr,"[hla-slide-gate] unwind_registration_retained=1\n");
        }
    }
    pthread_mutex_unlock(&observer_mu);
}
void kl_hla_observer_read(kl_hla_observer_stats *out) {
    if(!out)return;
    memset(out,0,sizeof *out);pthread_mutex_lock(&observer_mu);
    for(unsigned n=0;n<used;n++) {
        instance *s=&instances[n];out->active_images+=atomic_load(&s->active)!=0;
        out->attached_images+=s->attached;
        out->teleport_controller_calls+=atomic_load(&s->routes[0].calls);
        out->player_move_calls+=atomic_load(&s->routes[1].calls);
        out->hand_use_calls+=atomic_load(&s->routes[2].calls);
        for(unsigned hand=0;hand<3;hand++)for(unsigned value=0;value<4;value++)
            out->slide_gate_returns[hand][value]+=atomic_load_explicit(&s->slide_gate_returns[hand][value],memory_order_relaxed);
    }
    out->refused_images=refused;pthread_mutex_unlock(&observer_mu);
}
#ifdef KL_HLA_OBSERVER_TESTING
int kl_hla_observer_test_attach(const kl_hla_observer_plan *p,cell_allocator allocate) {
    return attach(p,allocate);
}
#endif
