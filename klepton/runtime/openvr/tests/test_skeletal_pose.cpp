// Valve documents querying a skeletal action's pose to place its model-space
// bones. Verify that path with owned Alyx actions, including teleport isolation.
#include "openvr.h"
#include "klvr_platform_null.h"
#include "klvr_point_teleport.h"
#include <cmath>
#include <cstdio>
#include <cstdlib>
static int checks,failures;
#define CHECK(x) do{checks++;if(!(x)){failures++;if(failures<=12)fprintf(stderr,"FAIL %d: %s\n",__LINE__,#x);}}while(0)
int main(int argc,char**argv){
    if(argc!=2)return 2;setenv("KLVR_RAW_FROM_GRIP",".1,0,0,0",1);
    klvr_null.fixed_now=100;klvr_null.quiet=1;
    vr::EVRInitError e;vr::VR_InitInternal2(&e,vr::VRApplication_Scene,nullptr);
    auto *in=(vr::IVRInput*)vr::VR_GetGenericInterface(vr::IVRInput_Version,&e);
    auto *compositor=(vr::IVRCompositor*)vr::VR_GetGenericInterface(vr::IVRCompositor_Version,&e);if(!in||!compositor)return 2;
    CHECK(in->SetActionManifestPath(argv[1])==vr::VRInputError_None);
    vr::VRActionHandle_t skeleton[2],pose[2],fire;
    in->GetActionHandle("/actions/default/in/HandSkeletonLeft",&skeleton[0]);in->GetActionHandle("/actions/default/in/HandSkeletonRight",&skeleton[1]);
    in->GetActionHandle("/actions/default/in/HandPoseLeft",&pose[0]);in->GetActionHandle("/actions/default/in/HandPoseRight",&pose[1]);in->GetActionHandle("/actions/weapon/in/Fire",&fire);
    vr::VRActiveActionSet_t sets[2]{};in->GetActionSetHandle("/actions/default",&sets[0].ulActionSet);in->GetActionSetHandle("/actions/move",&sets[1].ulActionSet);
    klvr_null.head.valid=1;klvr_null.head.pose={{0,1.6f,0},{0,0,0,1}};
    const float angle=.4f,c=std::cos(angle),s=std::sin(angle);
    for(int h=0;h<2;h++){
        klvr_null.ctl[h].connected=1;klvr_null.hand[h].valid=1;klvr_null.hand[h].pose={{h?.3f:-.3f,1.2f,-.4f},{0,std::sin(angle/2),0,std::cos(angle/2)}};
        auto &sample=klvr_null.skeleton[h];sample.time=100;sample.valid=sample.tracked=0x03fffffeu;klvr_null.skeleton_state[h]=1;
        vr::VRBoneTransform_t reference[31];CHECK(in->GetSkeletalReferenceTransforms(skeleton[h],vr::VRSkeletalTransformSpace_Model,vr::VRSkeletalReferencePose_OpenHand,reference,31)==vr::VRInputError_None);
        for(int i=1;i<26;i++){const auto&p=reference[i].position;sample.joint[i]={{c*p.v[0]+s*p.v[2]+klvr_null.hand[h].pose.p[0],p.v[1]+1.2f,-s*p.v[0]+c*p.v[2]-.4f},{0,0,0,1}};}
    }
    auto tick=[&]{klvr_null.fixed_now+=.02;for(int h=0;h<2;h++)klvr_null.skeleton[h].time=klvr_null.fixed_now;compositor->WaitGetPoses(nullptr,0,nullptr,0);CHECK(in->UpdateActionState(sets,sizeof sets[0],2)==vr::VRInputError_None);};
    auto verify=[&](int h){
        vr::VRBoneTransform_t bones[31];CHECK(in->GetSkeletalBoneData(skeleton[h],vr::VRSkeletalTransformSpace_Model,vr::VRSkeletalMotionRange_WithoutController,bones,31)==vr::VRInputError_None);
        for(auto universe:{vr::TrackingUniverseStanding,vr::TrackingUniverseSeated})for(int next=0;next<2;next++){
            vr::InputPoseActionData_t root{};
            auto error=next?in->GetPoseActionDataForNextFrame(skeleton[h],universe,&root,sizeof root,0):in->GetPoseActionDataRelativeToNow(skeleton[h],universe,0,&root,sizeof root,0);
            CHECK(error==vr::VRInputError_None);if(error!=vr::VRInputError_None)continue;
            CHECK(root.bActive && root.pose.bPoseIsValid && root.activeOrigin==uint64_t(h+1));
            for(int i=1;i<26;i++)for(int k=0;k<3;k++){
                const auto &m=root.pose.mDeviceToAbsoluteTracking.m;float world=m[k][3];for(int j=0;j<3;j++)world+=m[k][j]*bones[i].position.v[j];
                float expected=klvr_null.skeleton[h].joint[i].p[k]-(universe==vr::TrackingUniverseSeated && k==1?1.6f:0);
                CHECK(std::fabs(world-expected)<.0001f);
            }
        }
    };
    tick();verify(0);verify(1);
    uint64_t epoch=0;
    for(int weapon=0;weapon<2;weapon++){
        CHECK(in->SetDominantHand(weapon?vr::TrackedControllerRole_RightHand:vr::TrackedControllerRole_LeftHand)==vr::VRInputError_None);tick();int other=1-weapon;
        float aim[7]={.9f,1.5f,-1.3f,0,.70710678f,0,.70710678f};
        klvr_point_teleport_publish_aim(1,other,++epoch,1,klvr_null.fixed_now,aim);tick();verify(0);verify(1);
        vr::InputPoseActionData_t aimed{};CHECK(in->GetPoseActionDataRelativeToNow(pose[other],vr::TrackingUniverseStanding,0,&aimed,sizeof aimed,0)==vr::VRInputError_None);
        for(int k=0;k<3;k++)CHECK(std::fabs(aimed.pose.mDeviceToAbsoluteTracking.m[k][3]-aim[k])<.00001f);
        klvr_point_teleport_publish_aim(1,other,epoch,2,klvr_null.fixed_now,aim);tick();verify(0);verify(1);
        klvr_point_teleport_publish(0,0,0,0,klvr_null.fixed_now);tick();
    }
    for(int h=0;h<2;h++){
        klvr_null.ctl[h].connected=0;klvr_null.hand[h].valid=0;klvr_null.skeleton_state[h]=-1;tick();vr::InputPoseActionData_t p{};
        CHECK(in->GetPoseActionDataForNextFrame(skeleton[h],vr::TrackingUniverseStanding,&p,sizeof p,0)==vr::VRInputError_None);CHECK(!p.bActive && !p.pose.bPoseIsValid);
    }
    vr::InputPoseActionData_t bad{};CHECK(in->GetPoseActionDataForNextFrame(fire,vr::TrackingUniverseStanding,&bad,sizeof bad,0)==vr::VRInputError_WrongType);
    printf("%d skeletal-pose interface checks; %d failures. Owned action manifest, synthetic poses; no game/headset.\n",checks,failures);return failures?1:0;
}
