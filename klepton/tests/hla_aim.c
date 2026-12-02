#include "../runtime/diag/kl_hla_aim.h"
#include "../runtime/diag/kl_hla_aim_profile.h"
#include "../runtime/xr/kl_game_space.h"
#include "../runtime/openvr/src/klvr_point_teleport.h"
#include <mach-o/loader.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
static unsigned checks,failures;
#define CHECK(x) do{checks++;if(!(x)){failures++;fprintf(stderr,"FAIL %d: %s\n",__LINE__,#x);}}while(0)
static klvr_point_registration_reader reader;
static unsigned invalidations;
static double test_now=100;
void kl_hla_aim_dispatch(void *,unsigned,void *,void *,void *);
double klvr_plat_now(void){return test_now;}
void klvr_point_teleport_set_pose_route(klvr_point_registration_reader value){reader=value;}
int klvr_point_teleport_copy_sample(int h,double t,klvr_point_aim_sample *out){(void)h;(void)t;memset(out,0,sizeof *out);return 0;}
int klvr_point_teleport_sample_current(const klvr_point_aim_sample *s,double t){(void)s;(void)t;return 0;}
void klvr_point_teleport_cancel_sample(const klvr_point_aim_sample *s){(void)s;}
int klvr_point_teleport_take_engine_cancel(void){return 0;}
void klvr_point_teleport_invalidate(void){invalidations++;}

const kl_hla_aim_input *kl_hla_aim_get_input(void) {
    static const kl_hla_aim_input api={klvr_plat_now,klvr_point_teleport_set_pose_route,
        klvr_point_teleport_copy_sample,klvr_point_teleport_sample_current,
        klvr_point_teleport_cancel_sample,klvr_point_teleport_take_engine_cancel,klvr_point_teleport_invalidate};
    return &api;
}

static unsigned char *file;
static size_t file_size;
static void fresh(unsigned char *map) {
    memset(map,0,KLA_BINDING+16384);
    memcpy(map,file,KLA_TEXT_END);
    memcpy(map+KLA_DATA_START,file+KLA_DATA_OFFSET,KLA_DATA_FILE);
}
int main(int argc,char **argv) {
    if(argc!=2)return 2;setenv("KL_ALYX_HANDS_ONLY","1",1);
    FILE *f=fopen(argv[1],"rb");if(!f)return 2;fseek(f,0,SEEK_END);file_size=(size_t)ftell(f);rewind(f);
    file=malloc(file_size);CHECK(file && fread(file,1,file_size,f)==file_size);fclose(f);
    CHECK(file_size>KLA_DATA_OFFSET+KLA_DATA_FILE);
    unsigned char *map=malloc(KLA_BINDING+16384);CHECK(map!=NULL);if(!map)return 2;
    fresh(map);kl_hla_aim_plan plan;void *base=map+KLA_ELF_BASE;
    CHECK(kl_hla_aim_prepare((void*)map,base,KLA_GUEST_SPAN,&plan)==1);
    CHECK(plan.qualified && plan.binding==(uintptr_t*)(map+KLA_BINDING));
    for(int which=0;which<8;which++) {
        fresh(map);struct mach_header_64 *mh=(void*)map;
        void *test_base=base;size_t span=KLA_GUEST_SPAN;
        if(which==0)map[KLA_STUB_START]^=1;
        if(which==1)map[KLA_DATA_START+32]^=1;
        if(which==2)span--;
        if(which==3)test_base=(unsigned char*)base+16;
        if(which==4)((uintptr_t*)(map+KLA_BINDING))[0]=1;
        if(which==5)((uintptr_t*)(map+KLA_BINDING))[1]=1;
        if(which==6)mh->sizeofcmds=0x4000;
        if(which==7)((struct segment_command_64 *)(mh+1))->initprot=7;
        uintptr_t saved[2];memcpy(saved,map+KLA_BINDING,16);
        memset(&plan,0xff,sizeof plan);
        CHECK(kl_hla_aim_prepare(mh,test_base,span,&plan)!=1);
        CHECK(!plan.qualified);
        CHECK(!memcmp(saved,map+KLA_BINDING,16));
    }
    fresh(map);CHECK(kl_hla_aim_prepare((void*)map,base,KLA_GUEST_SPAN,&plan)==1);
    CHECK(kl_hla_aim_attach(&plan)<0 && reader==NULL); // Not relocated yet.
    uintptr_t target=(uintptr_t)base+0x1a70a90,rtti=(uintptr_t)base+0x2042868;
    memcpy((unsigned char*)base+0x2043868+0x8e8,&target,8);
    memcpy((unsigned char*)base+0x2043868-8,&rtti,8);
    CHECK(kl_hla_aim_attach(&plan)==1 && reader==NULL);
    CHECK(plan.binding[0]!=0 && plan.binding[1]!=0);
    unsigned char controller[0xb00]={0},hand[0xc40]={0};float inactive_result[12]={0};
    uintptr_t controller_table=(uintptr_t)base+0x2045388,controller_rtti=(uintptr_t)base+0x2042830;
    memcpy((unsigned char*)base+0x2045388-8,&controller_rtti,8);memcpy(controller,&controller_table,8);
    kl_hla_aim_dispatch((void*)plan.binding[1],0,hand,inactive_result,controller);
    CHECK(reader!=NULL);
    uintptr_t saved[2];memcpy(saved,plan.binding,16);
    CHECK(kl_hla_aim_prepare((void*)map,base,KLA_GUEST_SPAN,&plan)==-2);
    CHECK(!memcmp(saved,map+KLA_BINDING,16));
    float world[12]={1,0,0,100,0,1,0,200,0,0,1,300};int32_t hands[4]={0,1,1,0};
    uint64_t source=kl_game_space_new_source(),epoch=kl_game_space_activate(source,100),e=0,rev=0;
    CHECK(kl_game_space_publish(source,epoch,100,world,hands));CHECK(!reader(100,&e,&rev));
    unsigned char player[0x300]={0};uintptr_t player_table=(uintptr_t)base+0x20730c0,player_rtti=(uintptr_t)base+0x206dc28;
    memcpy(player,&player_table,8);memcpy((void *)(player_table-8),&player_rtti,8);
    CHECK(kl_hla_aim_movement_mode(100)==0);
    for(int mode=1;mode<=4;mode++) {
        player[0x234]=(unsigned char)(mode+11);
        kl_hla_aim_test_mode((void*)saved[1],player,100);
        CHECK(kl_hla_aim_movement_mode(100)==mode);
        CHECK(reader(100,&e,&rev)==(mode<=2));CHECK(e==epoch&&rev);
        CHECK(invalidations==(unsigned)(mode-1));
    }
    player[0x234]=99;kl_hla_aim_test_mode((void*)saved[1],player,100);
    CHECK(kl_hla_aim_movement_mode(100)==0 && !reader(100,&e,&rev));CHECK(invalidations==4);
    player[0x234]=12;kl_hla_aim_test_mode((void*)saved[1],player,100);
    CHECK(kl_hla_aim_movement_mode(100)==1);
    CHECK(kl_game_space_publish(source,epoch,100.3,world,hands));
    CHECK(kl_hla_aim_movement_mode(100.36)==0); // Fresh room registration cannot extend the mode lease.
    kl_hla_aim_test_mode((void*)saved[1],player,100.37);CHECK(kl_hla_aim_movement_mode(100.37)==1);
    uint64_t replacement=kl_game_space_activate(source,100.38);
    CHECK(kl_game_space_publish(source,replacement,100.38,world,hands));
    CHECK(!reader(100.38,&e,&rev)); // A previous world's mode cannot certify a new world.
    kl_hla_aim_test_mode((void*)saved[1],player,100.39);CHECK(reader(100.39,&e,&rev));
    player[0]=0;kl_hla_aim_test_mode((void*)saved[1],player,100.4);
    CHECK(kl_hla_aim_movement_mode(100.4)==0); // Unqualified metadata withdraws readiness.
    test_now=100.5;
    kl_hla_aim_detach(base);CHECK(reader==NULL && ((uintptr_t*)(map+KLA_BINDING))[0]==0);
    kl_game_space_frame frame;CHECK(!kl_game_space_read(100,&frame));
    typedef void(*callback)(void*,unsigned,void*,float*);
    float output[12]={0};((callback)saved[0])((void*)saved[1],0,NULL,output);
    for(int i=0;i<12;i++)CHECK(output[i]==0); // Retired descriptor remains safe.
    // Independent basis/scale cases, including a game-world yaw and a tilted ray.
    const float scale=39.370079040527344f;
    for(int step=0;step<360;step++) {
        float yaw=step*.017453292519943f,c=cosf(yaw),s=sinf(yaw);
        float anchor[12]={c,-s,0,100,s,c,0,200,0,0,1,300};
        float p[7]={.2f,1.2f,-.5f,0,0,0,1},m[12];
        kl_hla_aim_test_transform(anchor,p,m);
        CHECK(fabsf(m[3]-(100+scale*(.5f*c+.2f*s)))<.0001f);
        CHECK(fabsf(m[7]-(200+scale*(.5f*s-.2f*c)))<.0001f);
        CHECK(fabsf(m[11]-(300+scale*1.2f))<.0001f);
        for(int i=0;i<3;i++)for(int j=0;j<3;j++)CHECK(fabsf(m[i*4+j]-anchor[i*4+j])<.00001f);
        const float pitch=-.35f,cp=cosf(pitch),sp=sinf(pitch);
        p[3]=sinf(pitch/2);p[6]=cosf(pitch/2);
        kl_hla_aim_test_transform(anchor,p,m);
        const float expected[3][3]={{c*cp,-s,-c*sp},{s*cp,c,-s*sp},{sp,0,cp}};
        for(int i=0;i<3;i++)for(int j=0;j<3;j++)CHECK(fabsf(m[i*4+j]-expected[i][j])<.00001f);
    }
    free(map);free(file);
    printf("%u aim bridge qualification/lifetime/transform checks, %u failures. Data-only fixture; no game execution.\n",checks,failures);
    return failures?1:0;
}
