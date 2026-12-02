#include "openvr.h"
#include "klvr_platform_null.h"
#include "klvr_point_teleport.h"
#include <cmath>
#include <cstdio>
#include <cstdlib>
static unsigned checks,failures;
#define CHECK(x) do{checks++;if(!(x)){failures++;if(failures<20)std::fprintf(stderr,"FAIL %d: %s\n",__LINE__,#x);}}while(0)
static bool ready=true;
static uint64_t world_epoch=10,world_revision=20;
static int registration(double,uint64_t *epoch,uint64_t *revision) {
    *epoch=world_epoch;*revision=world_revision;return ready;
}
int main(int argc,char **argv) {
    if(argc!=2)return 2;
    setenv("KL_ALYX_HANDS_ONLY","1",1);klvr_null.fixed_now=100;klvr_null.quiet=1;
    vr::EVRInitError error;vr::VR_InitInternal2(&error,vr::VRApplication_Scene,nullptr);
    auto *input=(vr::IVRInput*)vr::VR_GetGenericInterface(vr::IVRInput_Version,&error);if(!input)return 2;
    CHECK(input->SetActionManifestPath(argv[1])==vr::VRInputError_None);
    vr::VRActionHandle_t poses[2],teleport,grip,curl;
    input->GetActionHandle("/actions/default/in/HandPoseLeft",&poses[0]);
    input->GetActionHandle("/actions/default/in/HandPoseRight",&poses[1]);
    input->GetActionHandle("/actions/move/in/Teleport",&teleport);
    // Owned Touch bindings route grip to Use and HandCurl; UseGrip belongs to
    // other controller profiles and is not a valid carry assertion here.
    input->GetActionHandle("/actions/interact/in/Use",&grip);
    input->GetActionHandle("/actions/default/in/HandCurl",&curl);
    vr::VRActiveActionSet_t sets[3]{};
    input->GetActionSetHandle("/actions/default",&sets[0].ulActionSet);
    input->GetActionSetHandle("/actions/move",&sets[1].ulActionSet);
    input->GetActionSetHandle("/actions/interact",&sets[2].ulActionSet);
    for(int h=0;h<2;h++) {
        klvr_null.ctl[h].connected=1;klvr_null.hand[h].valid=klvr_null.hand[h].motion_known=1;
        klvr_null.hand[h].pose={{h?.2f:-.2f,1.2f,-.4f},{0,0,0,1}};
        klvr_null.hand[h].vel[0]=.3f;klvr_null.hand[h].ang[1]=.2f;
    }
    auto tick=[&]{klvr_null.fixed_now+=.02;CHECK(input->UpdateActionState(sets,sizeof sets[0],3)==vr::VRInputError_None);};
    auto digital=[&](vr::VRActionHandle_t action,uint64_t restrict=0){vr::InputDigitalActionData_t value{};CHECK(input->GetDigitalActionData(action,&value,sizeof value,restrict)==vr::VRInputError_None);return value;};
    auto pose=[&](int hand){vr::InputPoseActionData_t value{};CHECK(input->GetPoseActionDataRelativeToNow(poses[hand],vr::TrackingUniverseStanding,0,&value,sizeof value,0)==vr::VRInputError_None);return value.pose;};
    auto falling=[&]{auto value=digital(teleport);return value.bActive&&value.bChanged&&!value.bState;};
    tick();
    uint64_t epoch=0;
    for(int weapon=0;weapon<2;weapon++) {
        for(int h=0;h<2;h++){klvr_null.ctl[h].grip=0;klvr_null.ctl[h].buttons=0;}
        input->SetDominantHand(weapon?vr::TrackedControllerRole_RightHand:vr::TrackedControllerRole_LeftHand);tick();
        for(int h=0;h<2;h++){klvr_null.ctl[h].grip=1;klvr_null.ctl[h].buttons=KLVR_BTN_GRIP;}tick();
        int hand=1-weapon;ready=true;world_epoch++;world_revision++;
        klvr_point_teleport_set_pose_route(registration);CHECK(klvr_point_teleport_separate_pose());
        auto baseline0=pose(0),baseline1=pose(1);
        auto unchanged=[&] {
            for(int h=0;h<2;h++) {
                auto current=pose(h);const auto &before=h?baseline1:baseline0;
                for(int i=0;i<3;i++)for(int j=0;j<4;j++)CHECK(current.mDeviceToAbsoluteTracking.m[i][j]==before.mDeviceToAbsoluteTracking.m[i][j]);
                for(int i=0;i<3;i++){CHECK(current.vVelocity.v[i]==before.vVelocity.v[i]);CHECK(current.vAngularVelocity.v[i]==before.vAngularVelocity.v[i]);}
                auto held=digital(grip,uint64_t(h+1));CHECK(held.bActive&&held.bState);
                vr::InputAnalogActionData_t value{};
                CHECK(input->GetAnalogActionData(curl,&value,sizeof value,uint64_t(h+1))==vr::VRInputError_None);
                CHECK(value.bActive && value.x==1);
            }
        };
        float aim[7]={.9f,1.3f,-2,0,.70710678f,0,.70710678f};
        auto publish=[&](int phase){klvr_point_teleport_publish_aim(1,hand,epoch,phase,klvr_null.fixed_now,aim);};
        auto begin=[&]{++epoch;publish(1);tick();auto d=digital(teleport);CHECK(d.bActive&&d.bState);};
        auto sample=[&]{klvr_point_aim_sample s{};CHECK(klvr_point_teleport_copy_sample(hand,klvr_null.fixed_now,&s));return s;};
        auto drained=[&]{CHECK(klvr_point_teleport_take_engine_cancel());CHECK(!klvr_point_teleport_take_engine_cancel());};
        (void)klvr_point_teleport_take_engine_cancel();
        // Every abort must reach the original game's aim cleanup, including
        // an ordinary neutral sample and a stall between action and pose reads.
        begin();publish(0);tick();CHECK(!falling());drained();
        begin();publish(3);tick();CHECK(!falling());drained();
        begin();auto expired=sample();klvr_null.fixed_now+=.11;
        CHECK(!klvr_point_teleport_sample_current(&expired,klvr_null.fixed_now));drained();tick();
        begin();klvr_point_teleport_publish(0,hand,0,0,klvr_null.fixed_now);tick();
        CHECK(!falling());drained();
        begin();publish(2);tick();CHECK(falling());CHECK(!klvr_point_teleport_take_engine_cancel());
        publish(0);tick();CHECK(!klvr_point_teleport_take_engine_cancel());
        ++epoch;klvr_point_teleport_publish(1,hand,epoch,1,klvr_null.fixed_now);tick();
        CHECK(!digital(teleport).bState&&klvr_point_teleport_interrupted(epoch));
        begin();unchanged();auto first=sample();CHECK(first.world_epoch==world_epoch&&first.world_revision==world_revision&&!first.release_frame);
        CHECK(first.pose[0]==aim[0]&&first.pose[2]==aim[2]);CHECK(klvr_point_teleport_sample_current(&first,klvr_null.fixed_now));
        auto corrupt=first;corrupt.pose[0]+=.25f;CHECK(!klvr_point_teleport_sample_current(&corrupt,klvr_null.fixed_now));
        aim[0]+=.1f;publish(1);tick();auto second=sample();CHECK(second.serial!=first.serial);
        CHECK(!klvr_point_teleport_sample_current(&first,klvr_null.fixed_now));klvr_point_teleport_cancel_sample(&first);
        CHECK(klvr_point_teleport_sample_current(&second,klvr_null.fixed_now));unchanged();
        publish(2);tick();CHECK(falling());auto release=sample();CHECK(release.release_frame);
        klvr_point_teleport_cancel_sample(&second);CHECK(klvr_point_teleport_sample_current(&release,klvr_null.fixed_now));
        klvr_point_teleport_cancel_sample(&release);CHECK(!klvr_point_teleport_interrupted(epoch));tick();CHECK(!falling());
        begin();auto old=sample();world_revision++;
        CHECK(!klvr_point_teleport_sample_current(&old,klvr_null.fixed_now));klvr_point_teleport_cancel_sample(&old);
        CHECK(klvr_point_teleport_interrupted(epoch));publish(2);tick();CHECK(!falling());
        CHECK(!digital(teleport).bChanged);unchanged();
        begin();publish(2);ready=false;tick();CHECK(!falling()&&klvr_point_teleport_interrupted(epoch));
        CHECK(!digital(teleport).bChanged);
        ready=true;publish(1);tick();CHECK(!digital(teleport).bState);begin();unchanged();
        old=sample();world_epoch++;publish(2);tick();CHECK(!falling());
        begin();old=sample();klvr_null.fixed_now+=.11;CHECK(!klvr_point_teleport_sample_current(&old,klvr_null.fixed_now));
        klvr_point_teleport_cancel_sample(&old);tick();CHECK(!falling());begin();
        klvr_point_teleport_set_pose_route(nullptr);CHECK(!klvr_point_teleport_separate_pose());tick();CHECK(!falling());unchanged();
        CHECK(!klvr_point_teleport_take_engine_cancel());
        klvr_point_teleport_set_pose_route(registration);drained();
        klvr_point_teleport_publish(0,hand,0,0,klvr_null.fixed_now);tick();
    }
    std::printf("%u separate-teleport pose/action checks, %u failures. Synthetic owned-action interface; no game/physical acceptance.\n",checks,failures);
    return failures?1:0;
}
