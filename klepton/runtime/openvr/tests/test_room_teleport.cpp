#include "openvr.h"
#include "klvr_platform_null.h"
#include "klvr_room_area.h"
#include "klvr_point_teleport.h"
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <limits>
#include <thread>
#include <atomic>

static int passed,failed;
#define CHECK(c) do {if(c)++passed;else{++failed;std::fprintf(stderr,"FAIL %d: %s\n",__LINE__,#c);}}while(0)
int main(int argc,char **argv) {
    if(argc!=2)return 2;
    setenv("KL_ALYX_HANDS_ONLY","1",1);klvr_null.fixed_now=1;klvr_null.quiet=1;
    vr::EVRInitError error;vr::VR_InitInternal2(&error,vr::VRApplication_Scene,nullptr);
    auto *in=(vr::IVRInput*)vr::VR_GetGenericInterface(vr::IVRInput_Version,&error);
    auto *ch=(vr::IVRChaperone*)vr::VR_GetGenericInterface(vr::IVRChaperone_Version,&error);
    CHECK(in&&ch);if(!in||!ch)return 2;
    float width=0,length=0;CHECK(ch->GetPlayAreaSize(&width,&length));CHECK(width==2&&length==2);
    float m[16]={0,0,-1,0,0,1,0,0,1,0,0,0,2,.05f,-3,1};
    CHECK(klvr_room_area_update(1,m,1.524f)==1);CHECK(ch->GetPlayAreaSize(&width,&length));
    CHECK(std::fabs(width-1.524f)<1e-6f&&width==length);
    vr::HmdQuad_t rect{};CHECK(ch->GetPlayAreaRect(&rect));
    for(int i=0;i<4;i++) {
        const auto &a=rect.vCorners[i],&b=rect.vCorners[(i+1)%4];
        CHECK(std::fabs(std::hypot(a.v[0]-b.v[0],a.v[2]-b.v[2])-1.524f)<1e-5f);
        CHECK(std::fabs(a.v[1]-.05f)<1e-6f);
    }
    CHECK(std::fabs(rect.vCorners[0].v[0]-(2-.762f))<1e-5f);
    klvr_room_area_update(1,nullptr,1.524f);CHECK(!ch->GetPlayAreaSize(&width,&length));CHECK(width==0&&length==0);
    CHECK(ch->GetCalibrationState()==vr::ChaperoneCalibrationState_Error_PlayAreaInvalid);
    m[0]=std::numeric_limits<float>::quiet_NaN();CHECK(!klvr_room_area_update(1,m,1.524f));CHECK(!ch->GetPlayAreaRect(&rect));
    m[0]=0;m[2]=-2;CHECK(!klvr_room_area_update(1,m,1.524f));m[2]=1;CHECK(!klvr_room_area_update(1,m,1.524f));m[2]=-1;
    CHECK(klvr_room_area_update(1,m,1.524f));
    std::atomic<bool> done{false};
    std::thread writer([&]{for(int i=0;i<2000;i++){m[12]=i%2?2:-2;klvr_room_area_update(1,m,1.524f);}done=true;});
    int read=0;
    while(!done||read<1000) {
        CHECK(ch->GetPlayAreaRect(&rect));float centre=0;for(auto &c:rect.vCorners)centre+=c.v[0]/4;
        CHECK(std::fabs(std::fabs(centre)-2)<1e-5f);++read;
    }
    writer.join();klvr_room_area_update(0,nullptr,0);CHECK(ch->GetPlayAreaSize(&width,&length)&&width==2);

    CHECK(in->SetActionManifestPath(argv[1])==vr::VRInputError_None);
    vr::VRActionHandle_t teleport{},fire{};in->GetActionHandle("/actions/move/in/Teleport",&teleport);in->GetActionHandle("/actions/weapon/in/Fire",&fire);
    vr::VRActiveActionSet_t sets[2]{};in->GetActionSetHandle("/actions/move",&sets[0].ulActionSet);in->GetActionSetHandle("/actions/weapon",&sets[1].ulActionSet);
    for(int h=0;h<2;h++){klvr_null.ctl[h]={};klvr_null.ctl[h].connected=1;klvr_null.hand[h].valid=1;}
    auto tick=[&](bool active=true){klvr_null.fixed_now+=.02;CHECK(in->UpdateActionState(active?sets:nullptr,sizeof sets[0],active?2:0)==vr::VRInputError_None);};
    auto data=[&](vr::VRActionHandle_t handle){vr::InputDigitalActionData_t d{};CHECK(in->GetDigitalActionData(handle,&d,sizeof d,0)==vr::VRInputError_None);return d;};
    auto falling=[](const vr::InputDigitalActionData_t &d){return d.bActive&&d.bChanged&&!d.bState;};
    uint64_t epoch=0;int hand=0;
    auto publish=[&](int phase){klvr_point_teleport_publish(1,hand,epoch,phase,klvr_null.fixed_now);};
    auto begin=[&]{++epoch;publish(1);tick();auto d=data(teleport);CHECK(d.bActive&&d.bState&&d.bChanged);CHECK(!data(fire).bState);};
    tick();begin();publish(2);publish(0);tick();CHECK(falling(data(teleport)));CHECK(falling(data(teleport)));
    tick();CHECK(!falling(data(teleport)));
    // Neutral heartbeats must not extend the lifetime of an old release.
    begin();publish(2);klvr_null.fixed_now+=.09;publish(0);klvr_null.fixed_now+=.02;tick();
    CHECK(!falling(data(teleport)));
    // A delayed command from a previous gesture must not alter a fresh aim.
    begin();klvr_point_teleport_publish(1,hand,epoch-1,2,klvr_null.fixed_now);tick();
    CHECK(data(teleport).bActive&&data(teleport).bState);
    publish(3);tick();
    begin();publish(3);publish(0);tick();CHECK(!data(teleport).bActive&&!falling(data(teleport)));
    begin();publish(2);publish(3);publish(0);tick();CHECK(!falling(data(teleport)));
    // A room/recenter callback can revoke release before another display frame.
    begin();publish(2);klvr_point_teleport_invalidate();publish(0);tick();CHECK(!falling(data(teleport)));
    publish(2);tick();CHECK(!falling(data(teleport)));
    begin();publish(2);klvr_point_teleport_publish(0,0,0,0,0);
    klvr_point_teleport_publish(0,0,0,0,0);tick();CHECK(!falling(data(teleport)));
    tick();CHECK(!falling(data(teleport)));
    begin();klvr_null.fixed_now+=.2;tick();CHECK(!data(teleport).bActive&&!falling(data(teleport)));
    publish(2);tick();CHECK(!falling(data(teleport)));
    ++epoch;publish(1);publish(2);publish(0);tick();CHECK(!falling(data(teleport)));
    begin();publish(0);tick();CHECK(!falling(data(teleport)));
    begin();tick(false);CHECK(!falling(data(teleport)));publish(1);tick();CHECK(!data(teleport).bState);
    begin();klvr_point_teleport_publish(0,0,0,0,0);tick();CHECK(!falling(data(teleport)));tick();CHECK(!falling(data(teleport)));
    begin();klvr_null.ctl[0].connected=0;publish(2);tick();CHECK(!falling(data(teleport)));klvr_null.ctl[0].connected=1;
    CHECK(in->SetDominantHand(vr::TrackedControllerRole_LeftHand)==vr::VRInputError_None);tick();CHECK(klvr_input_weapon_hand()==0);
    hand=1;begin();CHECK(data(teleport).activeOrigin==2);publish(2);tick();CHECK(falling(data(teleport)));
    klvr_null.ctl[0].trigger=1;tick();CHECK(data(fire).bState);klvr_null.ctl[0].trigger=0;
    klvr_point_teleport_publish(0,0,0,0,0);tick();
    // Finger aim is sampled with the action, persists through its release, and
    // never moves the standing HMD or the weapon-hand pose.
    for(int weapon=0;weapon<2;weapon++) {
        auto *sys=(vr::IVRSystem*)vr::VR_GetGenericInterface(vr::IVRSystem_Version,&error);
        vr::TrackedDevicePose_t headBefore[1]{},headAfter[1]{};
        klvr_null.head.valid=1;klvr_null.head.pose={{.2f,1.6f,-.1f},{0,0,0,1}};
        sys->GetDeviceToAbsoluteTrackingPose(vr::TrackingUniverseStanding,0,headBefore,1);
        in->SetDominantHand(weapon?vr::TrackedControllerRole_RightHand:vr::TrackedControllerRole_LeftHand);tick();
        hand=1-weapon;++epoch;
        vr::VRActionHandle_t poseAction{},weaponPose{};
        in->GetActionHandle(hand?"/actions/default/in/HandPoseRight":"/actions/default/in/HandPoseLeft",&poseAction);
        in->GetActionHandle(weapon?"/actions/default/in/HandPoseRight":"/actions/default/in/HandPoseLeft",&weaponPose);
        float aim[7]={.25f,1.2f,-.6f,0,.70710678f,0,.70710678f};
        auto readPose=[&](vr::VRActionHandle_t a){vr::InputPoseActionData_t p{};CHECK(in->GetPoseActionDataRelativeToNow(a,vr::TrackingUniverseStanding,0,&p,sizeof p,0)==vr::VRInputError_None);return p;};
        const auto ordinary=readPose(weaponPose).pose.mDeviceToAbsoluteTracking;
        klvr_point_teleport_publish_aim(1,hand,epoch,1,klvr_null.fixed_now,aim);tick();
        auto aimed=readPose(poseAction);CHECK(aimed.bActive&&aimed.pose.bPoseIsValid);
        for(int k=0;k<3;k++)CHECK(std::fabs(aimed.pose.mDeviceToAbsoluteTracking.m[k][3]-aim[k])<1e-5f);
        CHECK(std::fabs(aimed.pose.mDeviceToAbsoluteTracking.m[0][2]-1)<1e-5f);
        sys->GetDeviceToAbsoluteTrackingPose(vr::TrackingUniverseStanding,0,headAfter,1);
        for(int k=0;k<3;k++)for(int j=0;j<4;j++)CHECK(headAfter[0].mDeviceToAbsoluteTracking.m[k][j]==headBefore[0].mDeviceToAbsoluteTracking.m[k][j]);
        auto untouched=readPose(weaponPose).pose.mDeviceToAbsoluteTracking;
        for(int k=0;k<3;k++)for(int j=0;j<4;j++)CHECK(untouched.m[k][j]==ordinary.m[k][j]);
        klvr_point_teleport_publish_aim(1,hand,epoch,2,klvr_null.fixed_now,aim);publish(0);tick();
        CHECK(falling(data(teleport)));CHECK(std::fabs(readPose(poseAction).pose.mDeviceToAbsoluteTracking.m[0][3]-.25f)<1e-5f);
        tick();CHECK(std::fabs(readPose(poseAction).pose.mDeviceToAbsoluteTracking.m[0][3]-.25f)>.01f);
        ++epoch;klvr_point_teleport_publish_aim(1,hand,epoch,1,klvr_null.fixed_now,aim);tick();
        aim[3]=std::numeric_limits<float>::quiet_NaN();
        klvr_point_teleport_publish_aim(1,hand,epoch,2,klvr_null.fixed_now,aim);tick();CHECK(!falling(data(teleport)));
    }
    std::fprintf(stderr,"%d room/teleport bridge checks passed, %d failed; %d coherent room reads; no game execution\n",passed,failed,read);
    return failed?1:0;
}
