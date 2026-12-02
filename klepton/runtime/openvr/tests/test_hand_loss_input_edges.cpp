// Consume packets projected by the actual native OVRP/platform reader and
// evaluate owned bindings through real IVRInput. No game physics is executed.
#include "openvr.h"
#include "klvr_platform_null.h"
#include "klvr_room_area.h"
#include "klvr_point_teleport.h"
#include <cstdio>
#include <cstdlib>
#include <fstream>
static int checks,failures,activeReleases;
#define CHECK(x) do{checks++;if(!(x)){failures++;if(failures<=12)fprintf(stderr,"FAIL %d: %s\n",__LINE__,#x);}}while(0)
int main(int argc,char **argv) {
    if(argc!=4)return 2;const bool betweenTicks=std::atoi(argv[3])!=0;
    setenv("KL_ALYX_HANDS_ONLY","1",1);klvr_null.quiet=1;klvr_null.fixed_now=100;
    vr::EVRInitError e;vr::VR_InitInternal2(&e,vr::VRApplication_Scene,nullptr);
    auto *in=(vr::IVRInput*)vr::VR_GetGenericInterface(vr::IVRInput_Version,&e);if(!in)return 2;
    CHECK(in->SetActionManifestPath(argv[1])==vr::VRInputError_None);
    const char *names[]={"/actions/interact/in/Use","/actions/weapon/in/Fire","/actions/weapon/in/ReleaseSlide","/actions/weapon/in/EjectClip","/actions/weapon/in/ShowInventory"};
    vr::VRActionHandle_t actions[5];for(int i=0;i<5;i++)CHECK(in->GetActionHandle(names[i],&actions[i])==vr::VRInputError_None);
    vr::VRActiveActionSet_t sets[2]{};in->GetActionSetHandle("/actions/interact",&sets[0].ulActionSet);in->GetActionSetHandle("/actions/weapon",&sets[1].ulActionSet);
    vr::VRInputValueHandle_t hands[2];in->GetInputSourceHandle("/user/hand/left",&hands[0]);in->GetInputSourceHandle("/user/hand/right",&hands[1]);
    float area[16]={1,0,0,0,0,1,0,0,0,0,1,0,0,0,0,1};CHECK(klvr_room_area_update(1,area,3));
    auto tick=[&]{klvr_null.fixed_now+=.02;CHECK(in->UpdateActionState(sets,sizeof sets[0],2)==vr::VRInputError_None);};
    std::ifstream rows(argv[2]);int mode,hand,kind,stage,connected,valid,known,records=0;unsigned buttons;int optical;unsigned long long interruption;float trigger,grip;
    while(rows>>mode>>hand>>kind>>stage>>connected>>buttons>>trigger>>grip>>valid>>known>>optical>>interruption) {
        CHECK(mode>=0&&mode<2&&hand>=0&&hand<2&&kind>=0&&kind<5&&stage>=0&&stage<8);
        if(mode<0||mode>1||hand<0||hand>1||kind<0||kind>4||stage<0||stage>7)return 2;
        records++;
        if(stage==0) {for(int h=0;h<2;h++){klvr_null.ctl[h]={};klvr_null.hand[h]={};}CHECK(in->SetDominantHand(hand?vr::TrackedControllerRole_RightHand:vr::TrackedControllerRole_LeftHand)==vr::VRInputError_None);}
        auto &c=klvr_null.ctl[hand];c={};c.connected=connected;c.buttons=buttons;c.trigger=trigger;c.grip=grip;
        klvr_null.hand[hand].valid=valid;klvr_null.hand[hand].motion_known=known;klvr_null.skeleton_state[hand]=valid?1:-1;
#ifndef LEGACY_HAND_INTERRUPTION
        c.optical_source=optical;c.optical_interruption=interruption;
#endif
        CHECK((stage>=2&&stage<=4)?(!connected&&!valid):(connected&&valid));
        if(betweenTicks&&stage>=2&&stage<=4)continue;
        tick();if(stage==0)tick();
        vr::InputDigitalActionData_t d{};CHECK(in->GetDigitalActionData(actions[kind],&d,sizeof d,hands[hand])==vr::VRInputError_None);
        if(stage>=2&&stage<=5) {
            if(d.bActive&&d.bChanged&&!d.bState)activeReleases++;
            if(stage<5||betweenTicks)CHECK(!d.bActive&&!d.bState);
            else CHECK(d.bActive&&!d.bState&&!d.bChanged);
            if(stage==5&&betweenTicks) {
                // One inactive input update records the interruption before
                // neutral can reopen input. No active release on either tick.
                tick();CHECK(in->GetDigitalActionData(actions[kind],&d,sizeof d,hands[hand])==vr::VRInputError_None);
                CHECK(d.bActive&&!d.bState&&!d.bChanged);
            }
        } else {
            CHECK(connected&&valid);
            const bool pressed=stage==1||stage==6;CHECK(d.bActive&&d.bState==pressed);
            if(stage==1||stage==6||stage==7)CHECK(d.bChanged);
        }
    }
    CHECK(rows.eof());CHECK(records==160);CHECK(activeReleases==0);
#ifndef LEGACY_HAND_INTERRUPTION
    auto data=[&](vr::VRActionHandle_t action,int h){vr::InputDigitalActionData_t d{};CHECK(in->GetDigitalActionData(action,&d,sizeof d,hands[h])==vr::VRInputError_None);return d;};
    // Interrupted and unaffected hands have independent recovery. Reappearing
    // while still closed cannot manufacture a new grab/fire after the gap.
    for(int lost=0;lost<2;lost++) {
        for(int h=0;h<2;h++){klvr_null.ctl[h]={};auto &c=klvr_null.ctl[h];c.connected=1;c.optical_source=1;c.optical_interruption=1000+lost;klvr_null.skeleton_state[h]=1;klvr_null.hand[h].valid=1;}
        tick();tick();
        for(int h=0;h<2;h++)klvr_null.ctl[h].grip=1;
        tick();CHECK(data(actions[0],0).bState&&data(actions[0],1).bState);
        klvr_null.ctl[lost].optical_interruption++;
        for(int i=0;i<4;i++){tick();auto d=data(actions[0],lost);CHECK(!d.bActive&&!d.bState);CHECK(data(actions[0],1-lost).bState);}
        klvr_null.ctl[lost].grip=0;tick();auto d=data(actions[0],lost);CHECK(d.bActive&&!d.bState&&!d.bChanged);
        klvr_null.ctl[lost].grip=1;tick();d=data(actions[0],lost);CHECK(d.bActive&&d.bState&&d.bChanged);
        klvr_null.ctl[lost].grip=0;tick();d=data(actions[0],lost);CHECK(d.bActive&&!d.bState&&d.bChanged);
        // Physical controllers do not inherit optical interruption counters.
        auto &c=klvr_null.ctl[lost];c.optical_source=0;c.optical_interruption++;c.grip=1;klvr_null.skeleton_state[lost]=0;
        tick();CHECK(data(actions[0],lost).bState);
    }
    vr::VRActionHandle_t teleport{};CHECK(in->GetActionHandle("/actions/move/in/Teleport",&teleport)==vr::VRInputError_None);
    CHECK(in->GetActionSetHandle("/actions/move",&sets[0].ulActionSet)==vr::VRInputError_None);
    uint64_t epoch=100;
    for(int offhand=0;offhand<2;offhand++) {
        for(int h=0;h<2;h++){klvr_null.ctl[h]={};auto &c=klvr_null.ctl[h];c.connected=1;c.optical_source=1;c.optical_interruption=2000+offhand;klvr_null.skeleton_state[h]=1;klvr_null.hand[h].valid=1;}
        CHECK(in->SetDominantHand(offhand?vr::TrackedControllerRole_LeftHand:vr::TrackedControllerRole_RightHand)==vr::VRInputError_None);tick();tick();
        auto publish=[&](int phase){klvr_point_teleport_publish(1,offhand,epoch,phase,klvr_null.fixed_now);};
        ++epoch;publish(1);tick();CHECK(data(teleport,offhand).bState);
        // A commit arriving with a missed hand interruption must cancel.
        klvr_null.ctl[offhand].optical_interruption++;publish(2);tick();
        auto d=data(teleport,offhand);CHECK(!d.bActive&&!d.bState);
        for(int i=0;i<3;i++){tick();d=data(teleport,offhand);CHECK(!(d.bActive&&d.bChanged&&!d.bState));}
        // A fresh deliberate gesture after recovery must still work.
        ++epoch;publish(1);tick();CHECK(data(teleport,offhand).bState);
        publish(2);tick();d=data(teleport,offhand);CHECK(d.bActive&&d.bChanged&&!d.bState);
        publish(0);tick();
    }
#endif
    printf("%d hand-loss-action checks; %d failures; %d active release edges during hand-tracking interruption; %d projected packets; betweenTicks=%d. No game/headset.\n",checks,failures,activeReleases,records,betweenTicks);
    return failures?1:0;
}
