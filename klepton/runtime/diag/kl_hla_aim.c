#include "kl_hla_aim.h"
#include "kl_hla_aim_profile.h"
#include "../kl_env.h"
#include "../xr/kl_game_space.h"
#include "../openvr/src/klvr_point_teleport.h"
#include <CommonCrypto/CommonDigest.h>
#include <mach-o/loader.h>
#include <math.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <string.h>

__attribute__((weak)) const kl_hla_aim_input *kl_hla_aim_get_input(void) {return NULL;}
extern void kl_hla_aim_tramp(void);

typedef struct {float m[3][4];} matrix34;
typedef struct {
    unsigned char *base;
    const kl_hla_aim_input *input;
    uintptr_t *binding;
    void *(*player)(void *);
    void *(*anchor)(void *);
    const float *(*matrix)(void *);
    void (*angles)(const matrix34 *,float *);
    void (*cleanup)(void *);
    _Atomic int active;
    _Atomic int controller_ready;
    _Atomic uint64_t callbacks,overrides[2],rejected;
} instance;
/* Context storage is never reused or freed while a stub could reference it. */
static instance instances[32];
static unsigned used;
static pthread_mutex_t registry=PTHREAD_MUTEX_INITIALIZER;
static _Thread_local int in_callback;
static pthread_mutex_t mode_mu=PTHREAD_MUTEX_INITIALIZER;
static struct {instance *owner;uint64_t source,epoch;double at;int mode;} movement;

static int mode_for_frame(double now,const kl_game_space_frame *frame) {
    pthread_mutex_lock(&mode_mu);
    int mode=movement.owner && atomic_load(&movement.owner->active)
        && movement.source==frame->source && movement.epoch==frame->epoch
        && isfinite(now) && now>=movement.at && now-movement.at<=.35 ? movement.mode:0;
    pthread_mutex_unlock(&mode_mu);return mode;
}
int kl_hla_aim_movement_mode(double now) {
    kl_game_space_frame frame;
    return kl_game_space_read(now,&frame)?mode_for_frame(now,&frame):0;
}
static void observe_mode(instance *s,void *player,double now) {
    kl_game_space_frame frame={0};int mode=0;
    if(player && kl_game_space_read(now,&frame)) {
        uintptr_t table,rtti;intptr_t top;memcpy(&table,player,8);
        if(table==(uintptr_t)s->base+0x20730c0) {
            memcpy(&rtti,(void *)(table-8),8);memcpy(&top,(void *)(table-16),8);
            if(!top && rtti==(uintptr_t)s->base+0x206dc28) {
                unsigned raw=((unsigned char *)player)[0x234];
                if(raw>=12 && raw<=15)mode=(int)raw-11;
            }
        }
    }
    pthread_mutex_lock(&mode_mu);
    int changed=movement.owner==s && movement.mode &&
        (mode!=movement.mode || movement.source!=frame.source || movement.epoch!=frame.epoch);
    if(mode) {movement.owner=s;movement.source=frame.source;movement.epoch=frame.epoch;movement.at=now;movement.mode=mode;}
    else if(movement.owner==s)movement.mode=0;
    pthread_mutex_unlock(&mode_mu);
    if(changed)s->input->invalidate();
}
#ifdef KL_HLA_AIM_TESTING
void kl_hla_aim_test_mode(void *owner,void *player,double now) {observe_mode(owner,player,now);}
#endif

static int read_registration(double now,uint64_t *epoch,uint64_t *revision) {
    kl_game_space_frame f;int ok=kl_game_space_read(now,&f);
    int mode=ok?mode_for_frame(now,&f):0;
    *epoch=f.epoch;*revision=f.revision;return ok && (mode==1 || mode==2);
}
static void to_game(const kl_game_space_frame *space,const float *p,matrix34 *out) {
    const float x=p[3],y=p[4],z=p[5],w=p[6];
    const float r[3][3]={{1-2*(y*y+z*z),2*(x*y-w*z),2*(x*z+w*y)},
        {2*(x*y+w*z),1-2*(x*x+z*z),2*(y*z-w*x)},
        {2*(x*z-w*y),2*(y*z+w*x),1-2*(x*x+y*y)}};
    const float b[3][3]={{0,0,-1},{-1,0,0},{0,1,0}};
    float converted[3][3]={0};
    for(int i=0;i<3;i++)for(int j=0;j<3;j++)for(int k=0;k<3;k++)for(int l=0;l<3;l++)
        converted[i][j]+=b[i][k]*r[k][l]*b[j][l];
    const float v[3]={-p[2],-p[0],p[1]},scale=39.370079040527344f;
    for(int i=0;i<3;i++) {
        for(int j=0;j<3;j++) {out->m[i][j]=0;for(int k=0;k<3;k++)out->m[i][j]+=space->world_from_anchor[i*4+k]*converted[k][j];}
        out->m[i][3]=space->world_from_anchor[i*4+3];
        for(int k=0;k<3;k++)out->m[i][3]+=space->world_from_anchor[i*4+k]*v[k]*scale;
    }
}
#ifdef KL_HLA_AIM_TESTING
void kl_hla_aim_test_transform(const float *world,const float *pose,float *out) {
    kl_game_space_frame space={0};matrix34 result;
    memcpy(space.world_from_anchor,world,48);to_game(&space,pose,&result);memcpy(out,&result,48);
}
#endif
void kl_hla_aim_dispatch(void *opaque,unsigned route,void *hand,matrix34 *result,void *controller);
static int controller_matches(instance *s,void *controller) {
    if(!controller)return 0;uintptr_t table,rtti;intptr_t top;
    memcpy(&table,controller,8);if(table!=(uintptr_t)s->base+0x2045388)return 0;
    memcpy(&top,(void *)(table-16),8);memcpy(&rtti,(void *)(table-8),8);
    return !top && rtti==(uintptr_t)s->base+0x2042830;
}
static void drain_cancel(instance *s,void *controller) {
    if(controller_matches(s,controller) && s->input->take_cancel())s->cleanup(controller);
}
void kl_hla_aim_dispatch(void *opaque,unsigned route,void *hand,matrix34 *result,void *controller) {
    instance *s=opaque;
    if(!s || !atomic_load_explicit(&s->active,memory_order_acquire) || route>1 || !hand || !result || in_callback)return;
    in_callback=1;
    atomic_fetch_add(&s->callbacks,1);
    if(route==0 && controller_matches(s,controller)) {
        if(!atomic_exchange(&s->controller_ready,1))s->input->set_route(read_registration);
        drain_cancel(s,controller);
    }
    const double now=s->input->now();
    klvr_point_aim_sample aim;
    /* Read the mode even before the frontend enables a gesture. The native
     * getter and player layout are restricted to this exact qualified build. */
    void *player=NULL;
    uintptr_t observed_table,observed_target,observed_rtti;intptr_t observed_top;
    memcpy(&observed_table,hand,8);
    if(observed_table==(uintptr_t)s->base+0x2043868) {
        memcpy(&observed_target,(void *)(observed_table+0x8e8),8);
        memcpy(&observed_rtti,(void *)(observed_table-8),8);memcpy(&observed_top,(void *)(observed_table-16),8);
        if(!observed_top && observed_rtti==(uintptr_t)s->base+0x2042868 && observed_target==(uintptr_t)s->player)
            player=s->player(hand);
    }
    observe_mode(s,player,now);
    if(!s->input->copy_sample(0,now,&aim) && !s->input->copy_sample(1,now,&aim))goto done;
    uintptr_t table;memcpy(&table,hand,8);
    if(table!=(uintptr_t)s->base+0x2043868)goto cancel;
    uintptr_t rtti,target;intptr_t top;
    memcpy(&top,(void *)(table-16),8);memcpy(&rtti,(void *)(table-8),8);memcpy(&target,(void *)(table+0x8e8),8);
    if(top || rtti!=(uintptr_t)s->base+0x2042868 || target!=(uintptr_t)s->player)goto cancel;
    int32_t id,literal;memcpy(&id,(unsigned char *)hand+0xa14,4);memcpy(&literal,(unsigned char *)hand+0xbf4,4);
    if(id!=aim.hand || literal!=1-id)goto cancel;
    kl_game_space_frame space;
    if(!kl_game_space_read(now,&space) || space.epoch!=aim.world_epoch || space.revision!=aim.world_revision
       || space.literal_for_hand[id]!=literal)goto cancel;
    void *anchor=player?s->anchor(player):NULL,*node=NULL;
    if(anchor)memcpy(&node,(unsigned char *)anchor+0x1a0,8);
    matrix34 live;
    if(!node) {kl_game_space_confirm(now,&space,NULL);goto cancel;}
    const float *current=s->matrix(anchor);
    if(!current) {kl_game_space_confirm(now,&space,NULL);goto cancel;}
    memcpy(&live,current,sizeof live);
    if(!kl_game_space_confirm(now,&space,&live.m[0][0]))goto cancel;
    matrix34 mapped;to_game(&space,aim.pose,&mapped);
    if(route==1) {
        /* The original engine conversion gives both paths identical Euler
         * conventions, including its gimbal branch. Only temporary data changes. */
        float angles[3];s->angles(&mapped,angles);memcpy(mapped.m[0],angles,sizeof angles);
    }
    if(s->input->sample_current(&aim,s->input->now())) {
        *result=mapped;atomic_fetch_add(&s->overrides[route],1);
    }
    goto done;
cancel:
    atomic_fetch_add(&s->rejected,1);
    s->input->cancel_sample(&aim);
    if(route==0)drain_cancel(s,controller);
done:
    /* Copy/final validation can revoke the sample after the entry drain.
     * Clear engine aim before its caller can interpret false input as travel. */
    if(route==0)drain_cancel(s,controller);
    in_callback=0;
}
static int digest(const void *data,size_t size,const unsigned char *expected) {
    unsigned char actual[32];if(size>UINT32_MAX)return 0;
    CC_SHA256(data,(CC_LONG)size,actual);return !memcmp(actual,expected,32);
}
static int qualify(const struct mach_header_64 *mh,void *base,size_t span,kl_hla_aim_plan *out,int policy) {
    if(!out)return -1;memset(out,0,sizeof *out);
    if(!mh || mh->magic!=MH_MAGIC_64 || mh->cputype!=CPU_TYPE_ARM64 || mh->cpusubtype!=CPU_SUBTYPE_ARM64_ALL || mh->filetype!=MH_DYLIB
       || mh->sizeofcmds>0x4000-sizeof *mh || mh->ncmds>64)return 0;
    int text=0,data=0,code=0,cell=0,elf=0;
    const unsigned char *p=(const unsigned char *)(mh+1),*end=p+mh->sizeofcmds;
    for(unsigned i=0;i<mh->ncmds;i++) {
        if((size_t)(end-p)<8)return -1;
        const struct load_command *lc=(const void *)p;
        if(lc->cmdsize<8 || lc->cmdsize%8 || lc->cmdsize>(size_t)(end-p))return -1;
        if(lc->cmd==LC_SEGMENT_64) {
            if(lc->cmdsize<sizeof(struct segment_command_64))return -1;
            const struct segment_command_64 *g=(const void *)p;
            if(g->nsects>(lc->cmdsize-sizeof *g)/sizeof(struct section_64))return -1;
            if(strncmp(g->segname,"__TEXT",16) && strncmp(g->segname,"__DATA",16) && strncmp(g->segname,"__LINKEDIT",16))return 0;
            if(!strncmp(g->segname,"__TEXT",16))text+=(g->vmaddr==0 && g->vmsize==KLA_TEXT_END && g->fileoff==0 && g->filesize==KLA_TEXT_END && g->initprot==5 && g->maxprot==5)?1:100;
            if(!strncmp(g->segname,"__DATA",16))data+=(g->vmaddr==KLA_DATA_START && g->vmsize==KLA_DATA_VM && g->fileoff==KLA_DATA_OFFSET && g->filesize==KLA_DATA_FILE && g->initprot==3 && g->maxprot==3)?1:100;
            const struct section_64 *sec=(const void *)(g+1);
            for(unsigned j=0;j<g->nsects;j++) {
                if(!strncmp(sec[j].sectname,"__klaimcode",16))code+=(!strncmp(g->segname,"__TEXT",16) && sec[j].addr==KLA_STUB_START && sec[j].size==512 && sec[j].offset==KLA_STUB_START)?1:100;
                if(!strncmp(sec[j].sectname,"__klaim",16))cell+=(!strncmp(g->segname,"__DATA",16) && sec[j].addr==KLA_BINDING && sec[j].size==16 && (sec[j].flags&SECTION_TYPE)==S_ZEROFILL)?1:100;
                if(!strncmp(sec[j].sectname,"__klelf",16))elf+=(!strncmp(g->segname,"__TEXT",16) && sec[j].addr==KLA_ELF_BASE)?1:100;
            }
        }
        p+=lc->cmdsize;
    }
    if(!code && !cell)return 0;
    if(policy && !kl_env_on("KL_ALYX_HANDS_ONLY",0))return 0;
    if(p!=end || text!=1 || data!=1 || code!=1 || cell!=1 || elf!=1 || span!=KLA_GUEST_SPAN
       || (unsigned char *)base!=(const unsigned char *)mh+KLA_ELF_BASE)return -1;
    if(policy) {
        pthread_mutex_lock(&registry);int active=0;
        for(unsigned i=0;i<used;i++)active|=atomic_load(&instances[i].active);
        pthread_mutex_unlock(&registry);if(active)return -2;
    }
    if(!digest((const unsigned char *)mh+0x4000,KLA_TEXT_END-0x4000,kla_text_digest)
       || !digest((const unsigned char *)mh+KLA_DATA_START,KLA_DATA_FILE,kla_data_digest))return -1;
    uintptr_t *binding=(void *)((unsigned char *)mh+KLA_BINDING);
    if(binding[0] || binding[1])return -1;
    *out=(kl_hla_aim_plan){base,binding,1};return 1;
}
int kl_hla_aim_prepare(const struct mach_header_64 *mh,void *base,size_t span,kl_hla_aim_plan *out) {
    return qualify(mh,base,span,out,1);
}
int kl_hla_aim_profile_matches(const struct mach_header_64 *mh,void *base,size_t span) {
    kl_hla_aim_plan plan;return qualify(mh,base,span,&plan,0)==1;
}
int kl_hla_aim_attach(const kl_hla_aim_plan *plan) {
    const kl_hla_aim_input *input=kl_hla_aim_get_input();
    if(!plan || !plan->qualified || !input || !input->now || !input->set_route
       || !input->copy_sample || !input->sample_current || !input->cancel_sample || !input->take_cancel || !input->invalidate)return 0;
    if(!plan->base || !plan->binding || (uintptr_t)plan->binding!=(uintptr_t)plan->base-KLA_ELF_BASE+KLA_BINDING)return -1;
    pthread_mutex_lock(&registry);
    if(used==32 || plan->binding[0] || plan->binding[1]) {pthread_mutex_unlock(&registry);return -1;}
    for(unsigned i=0;i<used;i++)if(atomic_load(&instances[i].active)) {pthread_mutex_unlock(&registry);return -1;}
    uintptr_t base=(uintptr_t)plan->base,player,rtti;intptr_t top;
    memcpy(&player,(void *)(base+0x2043868+0x8e8),8);
    memcpy(&rtti,(void *)(base+0x2043868-8),8);memcpy(&top,(void *)(base+0x2043868-16),8);
    if(top || player!=base+0x1a70a90 || rtti!=base+0x2042868) {pthread_mutex_unlock(&registry);return -1;}
    instance *s=&instances[used++];s->base=plan->base;s->binding=plan->binding;s->input=input;
    s->player=(void*(*)(void*))(s->base+0x1a70a90);s->anchor=(void*(*)(void*))(s->base+0x1a1d240);
    s->matrix=(const float*(*)(void*))(s->base+0x11332b0);s->angles=(void(*)(const matrix34*,float*))(s->base+0x1e50400);
    s->cleanup=(void(*)(void*))(s->base+0x129ccc0);
    s->binding[1]=(uintptr_t)s;atomic_store_explicit(&s->active,1,memory_order_release);
    __atomic_store_n(s->binding,(uintptr_t)kl_hla_aim_tramp,__ATOMIC_RELEASE);
    pthread_mutex_unlock(&registry);
    fprintf(stderr,"[hla-aim] separate pose adapter attached; awaiting qualified game controller\n");return 1;
}
void kl_hla_aim_detach(void *base) {
    pthread_mutex_lock(&registry);
    for(unsigned i=0;i<used;i++) {
        instance *s=&instances[i];if(s->base!=base || !atomic_load(&s->active))continue;
        s->input->set_route(NULL);
        atomic_store_explicit(&s->active,0,memory_order_release);
        uintptr_t expected=(uintptr_t)kl_hla_aim_tramp;
        __atomic_compare_exchange_n(s->binding,&expected,0,0,__ATOMIC_RELEASE,__ATOMIC_RELAXED);
        kl_game_space_frame f;double now=s->input->now();kl_game_space_read(now,&f);
        kl_game_space_stop(f.source,f.epoch,now);
    }
    pthread_mutex_unlock(&registry);
}
void kl_hla_aim_read(kl_hla_aim_stats *out) {
    if(!out)return;memset(out,0,sizeof *out);pthread_mutex_lock(&registry);
    for(unsigned i=0;i<used;i++) {
        out->active_images+=atomic_load(&instances[i].active)!=0;
        out->callbacks+=atomic_load(&instances[i].callbacks);
        out->overrides[0]+=atomic_load(&instances[i].overrides[0]);
        out->overrides[1]+=atomic_load(&instances[i].overrides[1]);
        out->rejected+=atomic_load(&instances[i].rejected);
    }
    pthread_mutex_unlock(&registry);
}
