// Owned Alyx action contract and physical-pose transport on the null platform.
// This is not a headset boundary, collision, or teleport-completion test.
#include "openvr.h"
#include "klvr_platform_null.h"
#include <cmath>
#include <cstdio>
#include <cstdlib>

static int passed, failed;
#define CHECK(c) do { if(c) ++passed; else { ++failed; std::fprintf(stderr,"FAIL %d: %s\n",__LINE__,#c); } } while(0)
int main(int argc,char **argv) {
    if(argc!=2) return 2;
    setenv("KL_ALYX_HANDS_ONLY","1",1);
    setenv("KLVR_WALK","0",1); // Physical steps must never become stick locomotion.
    setenv("KLVR_PLAY_AREA_M","1.524",1); // Requested dimensions, not surveyed bounds.
    klvr_null.fixed_now=1;
    vr::EVRInitError err;
    vr::VR_InitInternal2(&err,vr::VRApplication_Scene,nullptr);
    CHECK(err==vr::VRInitError_None);
    auto *sys=(vr::IVRSystem*)vr::VR_GetGenericInterface(vr::IVRSystem_Version,&err);
    auto *in=(vr::IVRInput*)vr::VR_GetGenericInterface(vr::IVRInput_Version,&err);
    auto *ch=(vr::IVRChaperone*)vr::VR_GetGenericInterface(vr::IVRChaperone_Version,&err);
    if(!sys||!in||!ch) return 3;
    float x=0,z=0;
    CHECK(ch->GetPlayAreaSize(&x,&z));
    CHECK(std::fabs(x-1.524f)<1e-6f && std::fabs(z-1.524f)<1e-6f);
    vr::HmdQuad_t rect{};CHECK(ch->GetPlayAreaRect(&rect));
    for(auto &p:rect.vCorners) CHECK(std::fabs(std::fabs(p.v[0])-.762f)<1e-6f && p.v[1]==0 && std::fabs(std::fabs(p.v[2])-.762f)<1e-6f);
    CHECK(in->SetActionManifestPath(argv[1])==vr::VRInputError_None);
    vr::VRActiveActionSet_t sets[2]{};
    in->GetActionSetHandle("/actions/move",&sets[0].ulActionSet);
    in->GetActionSetHandle("/actions/weapon",&sets[1].ulActionSet);
    vr::VRActionHandle_t teleport{},fire{};
    in->GetActionHandle("/actions/move/in/Teleport",&teleport);
    in->GetActionHandle("/actions/weapon/in/Fire",&fire);
    vr::VRInputValueHandle_t hands[2]{};
    in->GetInputSourceHandle("/user/hand/left",&hands[0]);
    in->GetInputSourceHandle("/user/hand/right",&hands[1]);
    auto neutral=[&] {for(int h=0;h<2;h++){klvr_null.ctl[h]={};klvr_null.ctl[h].connected=1;klvr_null.hand[h].valid=1;}};
    auto tick=[&] {klvr_null.fixed_now+=.02;CHECK(in->UpdateActionState(sets,sizeof sets[0],2)==vr::VRInputError_None);};
    auto data=[&](vr::VRActionHandle_t a) {vr::InputDigitalActionData_t d{};CHECK(in->GetDigitalActionData(a,&d,sizeof d,0)==vr::VRInputError_None);return d;};
    neutral();tick();
    klvr_null.head.valid=1;klvr_null.head.pose={{0,1.6f,0},{0,0,0,1}};
    vr::TrackedDevicePose_t before[3]{},after[3]{};
    sys->GetDeviceToAbsoluteTrackingPose(vr::TrackingUniverseStanding,0,before,3);
    // A 25 cm sidestep, 15 cm crouch, 30 cm forward step reaches the game 1:1.
    klvr_null.head.pose.p[0]=.25f;klvr_null.head.pose.p[1]=1.45f;klvr_null.head.pose.p[2]=-.30f;
    sys->GetDeviceToAbsoluteTrackingPose(vr::TrackingUniverseStanding,0,after,3);
    const float expected[3]={.25f,-.15f,-.30f};
    for(int k=0;k<3;k++) CHECK(std::fabs(after[0].mDeviceToAbsoluteTracking.m[k][3]-before[0].mDeviceToAbsoluteTracking.m[k][3]-expected[k])<1e-5f);
    tick();CHECK(!data(teleport).bState && !data(fire).bState);
    for(int weapon=0;weapon<2;weapon++) {
        neutral();tick();
        CHECK(in->SetDominantHand(weapon ? vr::TrackedControllerRole_RightHand : vr::TrackedControllerRole_LeftHand)==vr::VRInputError_None);
        tick();const int other=1-weapon;
        klvr_null.ctl[other].touches=KLVR_TOUCH_STICK;klvr_null.ctl[other].stick[1]=1;tick();
        auto d=data(teleport);CHECK(d.bState && d.bChanged && d.activeOrigin==hands[other]);
        CHECK(!data(fire).bState);
        tick();d=data(teleport);CHECK(d.bState && !d.bChanged);
        neutral();tick();d=data(teleport);CHECK(!d.bState && d.bChanged);
        // Both intentional release and disappearance produce the same action
        // edge. A new gesture MUST resolve cancellation before shipping.
        klvr_null.ctl[other].touches=KLVR_TOUCH_STICK;klvr_null.ctl[other].stick[1]=1;tick();
        CHECK(data(teleport).bState);
        neutral();klvr_null.hand[other].valid=0;tick();
        CHECK(!data(teleport).bState && data(teleport).bChanged);
    }
    std::fprintf(stderr,"%d locomotion-contract checks passed, %d failed; no physical boundary or teleport outcome verified\n",passed,failed);
    return failed?1:0;
}
