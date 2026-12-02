// Owned binding evaluation with scripted hand packets. No game is executed.
#include "openvr.h"
#include "klvr_platform_null.h"
#include <cstdio>
#include <cstdlib>
#include <cmath>
static int checks,failures;
#define CHECK(x) do {checks++;if(!(x)){failures++;if(failures<=16)fprintf(stderr,"FAIL %d: %s\n",__LINE__,#x);}}while(0)
int main(int argc,char **argv) {
    if(argc!=2)return 2;
    setenv("KL_ALYX_HANDS_ONLY","1",1);klvr_null.quiet=1;klvr_null.fixed_now=100;
    vr::EVRInitError e;vr::VR_InitInternal2(&e,vr::VRApplication_Scene,nullptr);
    auto *in=(vr::IVRInput*)vr::VR_GetGenericInterface(vr::IVRInput_Version,&e);if(!in)return 2;
    CHECK(in->SetActionManifestPath(argv[1])==vr::VRInputError_None);
    const char *names[]={"/actions/weapon/in/Reload","/actions/weapon/in/ReleaseSlide",
        "/actions/weapon/in/EjectClip","/actions/weapon/in/OpenChamber","/actions/weapon/in/ShowInventory",
        "/actions/weapon/in/ToggleBurstFire","/actions/interact/in/Use"};
    vr::VRActionHandle_t actions[7];
    for(int i=0;i<7;i++)CHECK(in->GetActionHandle(names[i],&actions[i])==vr::VRInputError_None);
    vr::VRActiveActionSet_t sets[2]{};
    in->GetActionSetHandle("/actions/weapon",&sets[0].ulActionSet);
    in->GetActionSetHandle("/actions/interact",&sets[1].ulActionSet);
    vr::VRInputValueHandle_t hands[2];in->GetInputSourceHandle("/user/hand/left",&hands[0]);in->GetInputSourceHandle("/user/hand/right",&hands[1]);
    auto tick=[&](double dt=.02,bool weapon=true){klvr_null.fixed_now+=dt;CHECK(in->UpdateActionState(weapon?sets:sets+1,sizeof sets[0],weapon?2:1)==vr::VRInputError_None);};
    auto data=[&](int index,int h){vr::InputDigitalActionData_t d{};CHECK(in->GetDigitalActionData(actions[index],&d,sizeof d,hands[h])==vr::VRInputError_None);return d;};
    for(int hand=0;hand<2;hand++) {for(int kind=0;kind<3;kind++) {for(int fault=0;fault<7;fault++) {
        for(int h=0;h<2;h++){klvr_null.ctl[h]={};klvr_null.ctl[h].connected=1;klvr_null.ctl[h].buttons=KLVR_BTN_OPTICAL_FIRE_MODE;klvr_null.hand[h].valid=1;}
        CHECK(in->SetDominantHand(hand?vr::TrackedControllerRole_RightHand:vr::TrackedControllerRole_LeftHand)==vr::VRInputError_None);tick();tick();
        auto &c=klvr_null.ctl[hand];c.grip=.8f;
        const unsigned button=kind==0?KLVR_BTN_FACE_UPPER:kind==1?KLVR_BTN_FACE_LOWER:KLVR_BTN_STICK;
        const int action=kind*2;
        c.buttons|=button;tick();CHECK(data(action,hand).bState);
        const double time=klvr_null.fixed_now;
        switch(fault) {
        case 0:tick(.02,false);break;
        case 1:sets[0].ulRestrictedToDevice=hands[1-hand];tick();sets[0].ulRestrictedToDevice=0;break;
        case 2:c.connected=0;tick();c.connected=1;break;
        case 3:tick(.4);break;
        case 4:tick(-1);break;
        case 5:klvr_null.fixed_now=NAN;tick();klvr_null.fixed_now=time+.02;break;
        default:CHECK(in->SetActionManifestPath(argv[1])==vr::VRInputError_None);break;
        }
        for(int i=0;i<3;i++){tick();auto d=data(action,hand);CHECK(d.bActive && !d.bState);CHECK(data(6,hand).bState);}
        // Rearming a reload gesture must not require opening a carrying grip.
        c.buttons=KLVR_BTN_OPTICAL_FIRE_MODE;tick();CHECK(data(6,hand).bState);
        c.buttons|=button;tick();auto d=data(action,hand);CHECK(d.bState && d.bChanged && d.activeOrigin==hands[hand]);
        if(kind<2)CHECK(data(action+1,hand).bState);
        if(kind==0){CHECK(!data(5,hand).bState);c.buttons=KLVR_BTN_OPTICAL_FIRE_MODE;tick();c.buttons|=button;tick();CHECK(data(5,hand).bState);}
        c.buttons=KLVR_BTN_OPTICAL_FIRE_MODE;tick();CHECK(!data(action,hand).bState);
        // Ordinary controller mode retains held-button activation semantics.
        c.buttons=button;tick(.02,false);tick();CHECK(data(action,hand).bState);
    }}}
    printf("%d optical weapon-context checks; %d failures. Scripted owned bindings; no game/headset.\n",checks,failures);
    return failures?1:0;
}
