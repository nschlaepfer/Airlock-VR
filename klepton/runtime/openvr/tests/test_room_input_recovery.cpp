#include "openvr.h"
#include "klvr_platform_null.h"
#include "klvr_room_area.h"
#include <cstdio>
#include <cstdlib>
static int checks,failures;
#define CHECK(x) do{checks++;if(!(x)){failures++;if(failures<=12)fprintf(stderr,"FAIL %d: %s\n",__LINE__,#x);}}while(0)
int main(int argc,char**argv){
    if(argc!=2)return 2;setenv("KL_ALYX_HANDS_ONLY","1",1);klvr_null.quiet=1;klvr_null.fixed_now=100;
    vr::EVRInitError e;vr::VR_InitInternal2(&e,vr::VRApplication_Scene,nullptr);
    auto*in=(vr::IVRInput*)vr::VR_GetGenericInterface(vr::IVRInput_Version,&e);if(!in)return 2;
    CHECK(in->SetActionManifestPath(argv[1])==vr::VRInputError_None);
    const char*names[]={"/actions/weapon/in/Fire","/actions/interact/in/Use","/actions/weapon/in/Reload","/actions/weapon/in/EjectClip","/actions/weapon/in/ShowInventory"};
    vr::VRActionHandle_t actions[5];for(int i=0;i<5;i++)CHECK(in->GetActionHandle(names[i],&actions[i])==vr::VRInputError_None);
    vr::VRActiveActionSet_t sets[2]{};in->GetActionSetHandle("/actions/weapon",&sets[0].ulActionSet);in->GetActionSetHandle("/actions/interact",&sets[1].ulActionSet);
    vr::VRInputValueHandle_t hands[2];in->GetInputSourceHandle("/user/hand/left",&hands[0]);in->GetInputSourceHandle("/user/hand/right",&hands[1]);
    auto tick=[&]{klvr_null.fixed_now+=.02;CHECK(in->UpdateActionState(sets,sizeof sets[0],2)==vr::VRInputError_None);};
    auto data=[&](int i,int h){vr::InputDigitalActionData_t d{};CHECK(in->GetDigitalActionData(actions[i],&d,sizeof d,hands[h])==vr::VRInputError_None);return d;};
    float area[16]={1,0,0,0,0,1,0,0,0,0,1,0,0,0,0,1};
    for(int mode=0;mode<2;mode++) {for(int hand=0;hand<2;hand++) {for(int kind=0;kind<5;kind++) {for(int fault=0;fault<3;fault++) {
        CHECK(klvr_room_area_update(1,area,3));
        for(int h=0;h<2;h++){klvr_null.ctl[h]={};klvr_null.ctl[h].connected=1;klvr_null.ctl[h].buttons=mode?KLVR_BTN_OPTICAL_FIRE_MODE:0;klvr_null.hand[h].valid=1;klvr_null.skeleton_state[h]=1;}
        CHECK(in->SetDominantHand(hand?vr::TrackedControllerRole_RightHand:vr::TrackedControllerRole_LeftHand)==vr::VRInputError_None);tick();tick();
        auto &c=klvr_null.ctl[hand];auto press=[&]{if(kind==0){if(mode)c.buttons|=KLVR_BTN_OPTICAL_FIRE;else c.trigger=1;}else if(kind==1)c.grip=1;else c.buttons|=kind==2?KLVR_BTN_FACE_UPPER:kind==3?KLVR_BTN_FACE_LOWER:KLVR_BTN_STICK;};
        press();tick();CHECK(data(kind,hand).bState);
        // An ordinary map refinement must preserve a held interaction.
        area[12]+=.001f;CHECK(klvr_room_area_update(1,area,3));tick();CHECK(data(kind,hand).bState);
        if(fault==2){area[0]=2;CHECK(!klvr_room_area_update(1,area,3));area[0]=1;}
        else klvr_room_area_update(1,nullptr,3);
        if(fault!=1){tick();auto d=data(kind,hand);CHECK(!d.bActive && !d.bState);}
        // The tracker may recover before the game samples its unavailable state.
        CHECK(klvr_room_area_update(1,area,3));
        for(int i=0;i<3;i++){tick();auto d=data(kind,hand);CHECK(!d.bActive && !d.bState);}
        c.buttons=mode?KLVR_BTN_OPTICAL_FIRE_MODE:0;c.trigger=c.grip=0;tick();
        press();tick();auto d=data(kind,hand);CHECK(d.bActive && d.bState && d.bChanged);
        // A session-only opt-out stays usable after release, as does the
        // original physical controller path without the optical mode marker.
        c.buttons=mode?KLVR_BTN_OPTICAL_FIRE_MODE:0;c.trigger=c.grip=0;klvr_room_area_update(0,nullptr,0);tick();press();tick();CHECK(data(kind,hand).bState);
        klvr_null.skeleton_state[hand]=0;c.buttons&=~(KLVR_BTN_OPTICAL_FIRE_MODE|KLVR_BTN_OPTICAL_FIRE);if(kind==0)c.trigger=1;
        klvr_room_area_update(1,nullptr,3);tick();CHECK(data(kind,hand).bState);
    }}}}
    printf("%d native room-input recovery checks; %d failures. Asynchronous callback fault injection, no game/headset.\n",checks,failures);return failures?1:0;
}
