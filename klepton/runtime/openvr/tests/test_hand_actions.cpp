// Actual owned Alyx bindings through the real IVRInput vtable. Scripted input;
// this verifies delivery semantics, never physical usability or gameplay.
#include "openvr.h"
#include "klvr_platform_null.h"
#include <cstdio>
#include <cstdlib>
#include <cmath>
static int passed,failed;
#define CHECK(x) do {if(x)++passed;else{++failed;fprintf(stderr,"FAIL %d: %s\n",__LINE__,#x);}}while(0)
int main(int argc,char **argv) {
    if(argc!=2)return 2;
    setenv("KL_ALYX_HANDS_ONLY","1",1);
    setenv("KLVR_RAW_FROM_GRIP","0.1,0,0,0",1);
    klvr_null.quiet=1;klvr_null.fixed_now=100;
    vr::EVRInitError e;vr::VR_InitInternal2(&e,vr::VRApplication_Scene,nullptr);
    auto *in=(vr::IVRInput*)vr::VR_GetGenericInterface(vr::IVRInput_Version,&e);if(!in)return 2;
    CHECK(in->SetActionManifestPath(argv[1])==vr::VRInputError_None);
    vr::VRInputValueHandle_t hands[2];
    in->GetInputSourceHandle("/user/hand/left",&hands[0]);in->GetInputSourceHandle("/user/hand/right",&hands[1]);
    auto action=[&](const char *s){vr::VRActionHandle_t h{};CHECK(in->GetActionHandle(s,&h)==vr::VRInputError_None);return h;};
    auto select=action("/actions/dev/in/MenuInteract"),dismiss=action("/actions/dev/in/MenuDismiss");
    auto menu=action("/actions/dev/in/ToggleMenu"),fire=action("/actions/weapon/in/Fire");
    auto reload=action("/actions/weapon/in/Reload"),burst=action("/actions/weapon/in/ToggleBurstFire");
    auto slide=action("/actions/weapon/in/ReleaseSlide"),chamber=action("/actions/weapon/in/OpenChamber"),eject=action("/actions/weapon/in/EjectClip");
    auto triggerPull=action("/actions/default/in/TriggerPull");
    auto leftPose=action("/actions/default/in/HandPoseLeft"),rightPose=action("/actions/default/in/HandPoseRight");
    vr::VRActiveActionSet_t sets[3]{};
    in->GetActionSetHandle("/actions/dev",&sets[0].ulActionSet);
    in->GetActionSetHandle("/actions/weapon",&sets[1].ulActionSet);
    in->GetActionSetHandle("/actions/default",&sets[2].ulActionSet);
    auto neutral=[&]{for(int h=0;h<2;h++){klvr_null.ctl[h]={};klvr_null.ctl[h].connected=1;klvr_null.hand[h].valid=1;klvr_null.hand[h].pose={{h?.2f:-.2f,1.2f,-.3f},{0,0,0,1}};}};
    auto tick=[&](double dt=.02){klvr_null.fixed_now+=dt;CHECK(in->UpdateActionState(sets,sizeof sets[0],3)==vr::VRInputError_None);};
    auto inactiveWeaponTick=[&](double dt=.02){klvr_null.fixed_now+=dt;vr::VRActiveActionSet_t active[]={sets[0],sets[2]};CHECK(in->UpdateActionState(active,sizeof active[0],2)==vr::VRInputError_None);};
    auto data=[&](vr::VRActionHandle_t a,vr::VRInputValueHandle_t hand=0){vr::InputDigitalActionData_t d{};CHECK(in->GetDigitalActionData(a,&d,sizeof d,hand)==vr::VRInputError_None);return d;};
    neutral();tick();
    for(int h=0;h<2;h++) {
        klvr_null.ctl[h].trigger=.8f;tick();auto d=data(select,hands[h]);
        CHECK(d.bActive && d.bState && d.bChanged && d.activeOrigin==hands[h]);CHECK(data(dismiss,hands[h]).bState);
        tick();CHECK(data(select,hands[h]).bState && !data(select,hands[h]).bChanged);
        klvr_null.ctl[h].trigger=.73f;tick();CHECK(data(select,hands[h]).bState);
        klvr_null.ctl[h].trigger=.71f;tick();CHECK(!data(select,hands[h]).bState && data(select,hands[h]).bChanged);
        neutral();tick();
    }
    klvr_null.ctl[1].buttons=KLVR_BTN_FACE_UPPER;tick();
    CHECK(data(reload).bState);CHECK(!data(burst).bState);
    CHECK(data(slide,hands[1]).bActive && data(slide,hands[1]).bState);
    CHECK(data(slide).activeOrigin==hands[1] && !data(fire).bState);
    neutral();tick(.08);klvr_null.ctl[1].buttons=KLVR_BTN_FACE_UPPER;tick(.08);
    CHECK(data(burst).bState && data(burst).bChanged);CHECK(data(burst,hands[1]).bState);
    tick();CHECK(data(burst).bState && !data(burst).bChanged);
    neutral();tick();CHECK(!data(burst).bState);
    klvr_null.ctl[1].buttons=KLVR_BTN_FACE_UPPER;tick(.5);CHECK(!data(burst).bState);
    neutral();tick(.5);
    CHECK(!data(slide).bState);
    klvr_null.ctl[1].buttons=KLVR_BTN_FACE_LOWER;tick();
    CHECK(data(chamber,hands[1]).bActive && data(chamber,hands[1]).bState);
    CHECK(data(eject,hands[1]).bState && !data(slide).bState && !data(fire).bState);
    neutral();tick(.5);CHECK(!data(chamber).bState && !data(eject).bState);
    vr::ETrackedControllerRole role;
    CHECK(in->SetDominantHand(vr::TrackedControllerRole_LeftHand)==vr::VRInputError_None);
    CHECK(in->GetDominantHand(&role)==vr::VRInputError_None && role==vr::TrackedControllerRole_RightHand);
    tick();CHECK(in->GetDominantHand(&role)==vr::VRInputError_None && role==vr::TrackedControllerRole_LeftHand);
    klvr_null.ctl[0].trigger=1;tick();
    CHECK(data(fire,hands[0]).bState && data(fire).activeOrigin==hands[0]);CHECK(!data(fire,hands[1]).bState);
    neutral();klvr_null.ctl[1].trigger=1;tick();CHECK(!data(fire).bState);
    neutral();tick();klvr_null.ctl[0].buttons=KLVR_BTN_FACE_UPPER;tick();CHECK(data(reload,hands[0]).bState);
    CHECK(data(slide,hands[0]).bState && data(slide).activeOrigin==hands[0] && !data(fire).bState);
    neutral();tick();klvr_null.ctl[1].buttons=KLVR_BTN_FACE_UPPER;tick();CHECK(data(menu,hands[1]).bState);
    CHECK(!data(slide).bState);
    neutral();tick(.5);klvr_null.ctl[0].buttons=KLVR_BTN_FACE_LOWER;tick();
    CHECK(data(chamber,hands[0]).bState && data(chamber).activeOrigin==hands[0]);
    CHECK(data(eject,hands[0]).bState && !data(fire).bState);
    neutral();tick();CHECK(!data(chamber).bState && !data(eject).bState);
    neutral();tick();klvr_null.ctl[0].buttons=KLVR_BTN_MENU;tick();CHECK(data(menu,hands[0]).bState && !data(reload).bState);
    for(int h=0;h<2;h++) {
        vr::InputPoseActionData_t d{};
        CHECK(in->GetPoseActionDataForNextFrame(h?rightPose:leftPose,vr::TrackingUniverseStanding,&d,sizeof d,hands[h])==vr::VRInputError_None);
        CHECK(d.activeOrigin==hands[h]);CHECK(h?d.pose.mDeviceToAbsoluteTracking.m[0][3]>0:d.pose.mDeviceToAbsoluteTracking.m[0][3]<0);
    }
    vr::VRInputValueHandle_t origins[4]{};CHECK(in->GetActionOrigins(sets[1].ulActionSet,fire,origins,4)==vr::VRInputError_None);
    CHECK(origins[0]==hands[0] && origins[1]==0);
    neutral();klvr_null.ctl[1].trigger=1;tick();
    CHECK(in->SetDominantHand(vr::TrackedControllerRole_RightHand)==vr::VRInputError_None);tick();
    CHECK(!data(fire).bState);tick();CHECK(!data(fire).bState);
    neutral();tick();klvr_null.ctl[1].trigger=1;tick();CHECK(data(fire).bState);
    CHECK(in->SetDominantHand(vr::TrackedControllerRole_Invalid)==vr::VRInputError_InvalidParam);
    // The velocity of an offset controller origin must match the derivative
    // of that origin's reported position, including rotation about the wrist.
    auto &motion=klvr_null.hand[1];motion.motion_known=1;
    motion.pose={{.2f,1.2f,-.3f},{0,0,0,1}};motion.vel[0]=1;motion.vel[1]=motion.vel[2]=0;
    motion.ang[0]=motion.ang[1]=0;motion.ang[2]=2;
    vr::InputPoseActionData_t first{},second{};
    CHECK(in->GetPoseActionDataForNextFrame(rightPose,vr::TrackingUniverseStanding,&first,sizeof first,hands[1])==vr::VRInputError_None);
    const float dt=.0001f;motion.pose.p[0]+=dt;motion.pose.q[2]=std::sin(dt);motion.pose.q[3]=std::cos(dt);
    CHECK(in->GetPoseActionDataForNextFrame(rightPose,vr::TrackingUniverseStanding,&second,sizeof second,hands[1])==vr::VRInputError_None);
    for(int k=0;k<3;k++) CHECK(std::fabs((second.pose.mDeviceToAbsoluteTracking.m[k][3]-first.pose.mDeviceToAbsoluteTracking.m[k][3])/dt-first.pose.vVelocity.v[k])<.002f);
    motion.motion_known=0;
    CHECK(in->GetPoseActionDataForNextFrame(rightPose,vr::TrackingUniverseStanding,&second,sizeof second,hands[1])==vr::VRInputError_None);
    for(int k=0;k<3;k++) CHECK(second.pose.vVelocity.v[k]==0 && second.pose.vAngularVelocity.v[k]==0);
    // Gun-specific optical intent does not reuse menu/object-use trigger input.
    neutral();tick();klvr_null.ctl[1].buttons=KLVR_BTN_OPTICAL_FIRE_MODE;klvr_null.ctl[1].trigger=1;tick();
    CHECK(data(select,hands[1]).bState && !data(fire).bState);
    vr::InputAnalogActionData_t pull{};
    CHECK(in->GetAnalogActionData(triggerPull,&pull,sizeof pull,hands[1])==vr::VRInputError_None && pull.x==0);
    klvr_null.ctl[1].trigger=0;
    for(int i=0;i<12;i++) {
        klvr_null.ctl[1].buttons=KLVR_BTN_OPTICAL_FIRE_MODE|KLVR_BTN_OPTICAL_FIRE;tick(.012);
        CHECK(data(fire).bState && data(fire).bChanged && !data(select).bState && !data(reload).bState);
        CHECK(in->GetAnalogActionData(triggerPull,&pull,sizeof pull,hands[1])==vr::VRInputError_None && pull.x==1);
        klvr_null.ctl[1].buttons=KLVR_BTN_OPTICAL_FIRE_MODE;tick(.012);
        CHECK(!data(fire).bState && data(fire).bChanged);
    }
    klvr_null.ctl[0].buttons=KLVR_BTN_OPTICAL_FIRE_MODE|KLVR_BTN_OPTICAL_FIRE;
    CHECK(in->SetDominantHand(vr::TrackedControllerRole_LeftHand)==vr::VRInputError_None);tick();
    CHECK(!data(fire).bState);tick();CHECK(!data(fire).bState);
    klvr_null.ctl[0].buttons=KLVR_BTN_OPTICAL_FIRE_MODE;tick();
    klvr_null.ctl[0].buttons|=KLVR_BTN_OPTICAL_FIRE;tick();
    CHECK(data(fire,hands[0]).bState && data(fire).activeOrigin==hands[0]);
    klvr_null.ctl[0].connected=0;tick();CHECK(!data(fire).bState && !data(fire).bActive);
    neutral();tick();klvr_null.ctl[0].trigger=1;tick();CHECK(data(fire).bState);
    // A gesture held while the weapon action set is inactive must not fire
    // as a fresh action when that set resumes. Menu/use input stays independent.
    for(int weaponHand=0;weaponHand<2;weaponHand++) {
        neutral();tick();
        CHECK(in->SetDominantHand(weaponHand==0?vr::TrackedControllerRole_LeftHand:vr::TrackedControllerRole_RightHand)==vr::VRInputError_None);
        tick();
        auto weaponSet=sets[1];
        klvr_null.ctl[weaponHand].buttons=KLVR_BTN_OPTICAL_FIRE_MODE;tick();
        klvr_null.ctl[weaponHand].buttons|=KLVR_BTN_OPTICAL_FIRE;tick();CHECK(data(fire).bState);
        inactiveWeaponTick();CHECK(!data(fire).bActive && !data(fire).bState);
        CHECK(in->GetAnalogActionData(triggerPull,&pull,sizeof pull,hands[weaponHand])==vr::VRInputError_None && pull.x==0);
        sets[1]=weaponSet;tick();
        CHECK(data(fire).bActive && !data(fire).bState);tick();CHECK(!data(fire).bState);
        klvr_null.ctl[weaponHand].trigger=1;klvr_null.ctl[weaponHand].grip=.8f;tick();
        CHECK(data(select,hands[weaponHand]).bState && !data(fire).bState);
        CHECK(in->GetAnalogActionData(triggerPull,&pull,sizeof pull,hands[weaponHand])==vr::VRInputError_None && pull.x==0);
        // Release just the firing finger: no need to drop a held weapon.
        klvr_null.ctl[weaponHand].buttons=KLVR_BTN_OPTICAL_FIRE_MODE;tick();
        klvr_null.ctl[weaponHand].buttons|=KLVR_BTN_OPTICAL_FIRE;tick();
        CHECK(data(fire).bState && data(fire).bChanged);
        CHECK(in->GetAnalogActionData(triggerPull,&pull,sizeof pull,hands[weaponHand])==vr::VRInputError_None && pull.x==1);
        // Restricting the weapon set to the other hand is also loss of context.
        sets[1].ulRestrictedToDevice=hands[1-weaponHand];tick();CHECK(!data(fire).bState);
        sets[1]=weaponSet;tick();CHECK(!data(fire).bState);
        klvr_null.ctl[weaponHand].buttons=KLVR_BTN_OPTICAL_FIRE_MODE;tick();
        klvr_null.ctl[weaponHand].buttons|=KLVR_BTN_OPTICAL_FIRE;tick();CHECK(data(fire).bState);
        klvr_null.ctl[weaponHand].connected=0;tick();
        klvr_null.ctl[weaponHand].connected=1;tick();CHECK(!data(fire).bState);
        klvr_null.ctl[weaponHand].buttons=KLVR_BTN_OPTICAL_FIRE_MODE;tick();
        klvr_null.ctl[weaponHand].buttons|=KLVR_BTN_OPTICAL_FIRE;tick();CHECK(data(fire).bState);
        tick(.4);CHECK(!data(fire).bState);
        klvr_null.ctl[weaponHand].buttons=KLVR_BTN_OPTICAL_FIRE_MODE;tick();
        klvr_null.ctl[weaponHand].buttons|=KLVR_BTN_OPTICAL_FIRE;tick();CHECK(data(fire).bState);
        CHECK(in->SetActionManifestPath(argv[1])==vr::VRInputError_None);tick();CHECK(!data(fire).bState);
        klvr_null.ctl[weaponHand].buttons=KLVR_BTN_OPTICAL_FIRE_MODE;tick();
        klvr_null.ctl[weaponHand].buttons|=KLVR_BTN_OPTICAL_FIRE;tick();CHECK(data(fire).bState);
        klvr_null.fixed_now-=1;tick();CHECK(!data(fire).bState);
        klvr_null.ctl[weaponHand].buttons=KLVR_BTN_OPTICAL_FIRE_MODE;tick();
        klvr_null.ctl[weaponHand].buttons|=KLVR_BTN_OPTICAL_FIRE;tick();CHECK(data(fire).bState);
        // Ordinary controller/legacy mode retains the public OpenVR contract.
        neutral();klvr_null.ctl[weaponHand].trigger=1;inactiveWeaponTick();
        sets[1]=weaponSet;tick();CHECK(data(fire).bState);
    }
    fprintf(stderr,"%d owned-action checks passed, %d failed (no game execution)\n",passed,failed);
    return failed?1:0;
}
