// Consume packets projected by the actual native OVRP/platform reader and
// evaluate owned bindings through real IVRInput. No game physics is executed.
#include "openvr.h"
#include "klvr_platform_null.h"
#include "klvr_room_area.h"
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
    std::ifstream rows(argv[2]);int mode,hand,kind,stage,connected,valid,known,records=0;unsigned buttons;float trigger,grip;
    while(rows>>mode>>hand>>kind>>stage>>connected>>buttons>>trigger>>grip>>valid>>known) {
        CHECK(mode>=0&&mode<2&&hand>=0&&hand<2&&kind>=0&&kind<5&&stage>=0&&stage<8);
        if(mode<0||mode>1||hand<0||hand>1||kind<0||kind>4||stage<0||stage>7)return 2;
        records++;
        #ifndef LEGACY_PROXIMITY
        if(stage==2)klvr_optical_proximity_update(1);
        if(stage==5)klvr_optical_proximity_update(0);
        #endif
        if(stage==0) {for(int h=0;h<2;h++){klvr_null.ctl[h]={};klvr_null.hand[h]={};}CHECK(in->SetDominantHand(hand?vr::TrackedControllerRole_RightHand:vr::TrackedControllerRole_LeftHand)==vr::VRInputError_None);}
        auto &c=klvr_null.ctl[hand];c={};c.connected=connected;c.buttons=buttons;c.trigger=trigger;c.grip=grip;
        klvr_null.hand[hand].valid=valid;klvr_null.hand[hand].motion_known=known;klvr_null.skeleton_state[hand]=valid?1:-1;
        CHECK(connected&&valid&&known); // tracking never failed in this scenario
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
    printf("%d proximity-action checks; %d failures; %d active release edges during proximity interruption; %d projected packets; betweenTicks=%d. No game/headset.\n",checks,failures,activeReleases,records,betweenTicks);
    return failures?1:0;
}
