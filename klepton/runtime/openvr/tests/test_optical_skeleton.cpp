// Exercise actual OpenVR vtables. The null platform supplies optical samples;
// the oracle is Valve's reference rig transformed into a different world frame.
#include "openvr.h"
#include "klvr_platform_null.h"
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <string>
#include <unistd.h>
static unsigned checks=0;
#define CHECK(x) do {++checks;if(!(x)){fprintf(stderr,"FAIL line %d: %s\n",__LINE__,#x);return 1;}}while(0)
static double distance(const vr::HmdVector4_t&a,const vr::HmdVector4_t&b){double d=0;for(int i=0;i<3;i++)d+=(a.v[i]-b.v[i])*(a.v[i]-b.v[i]);return std::sqrt(d);}

int main() {
    setenv("KLVR_RAW_FROM_GRIP","0,0,0,0",1);
    klvr_null.fixed_now=100;klvr_null.quiet=1;
    vr::EVRInitError e;vr::VR_InitInternal2(&e,vr::VRApplication_Scene,nullptr);CHECK(e==vr::VRInitError_None);
    auto*input=(vr::IVRInput*)vr::VR_GetGenericInterface(vr::IVRInput_Version,&e);CHECK(input);
    auto*compositor=(vr::IVRCompositor*)vr::VR_GetGenericInterface(vr::IVRCompositor_Version,&e);CHECK(compositor);
    char cwd[2048];CHECK(getcwd(cwd,sizeof cwd));
    CHECK(input->SetActionManifestPath((std::string(cwd)+"/fixtures/actions.json").c_str())==vr::VRInputError_None);
    const double angle=0.73,c=cos(angle),s=sin(angle);
    for(int hand=0;hand<2;hand++) {
        vr::VRActionHandle_t action;
        CHECK(input->GetActionHandle(hand?"/actions/default/in/SkeletonRight":"/actions/default/in/SkeletonLeft",&action)==vr::VRInputError_None);
        klvr_null.ctl[hand].connected=1;klvr_null.hand[hand].valid=1;
        klvr_null.hand[hand].pose={{0.4f,1.2f,-0.7f},{0,(float)sin(angle/2),0,(float)cos(angle/2)}};
        vr::VRBoneTransform_t reference[31],result[31];
        CHECK(input->GetSkeletalReferenceTransforms(action,vr::VRSkeletalTransformSpace_Model,vr::VRSkeletalReferencePose_OpenHand,reference,31)==vr::VRInputError_None);
        auto&sample=klvr_null.skeleton[hand];sample.time=100;sample.valid=sample.tracked=0x03fffffeu;
        auto publish=[&](const vr::VRBoneTransform_t *model){
            sample.time=klvr_null.fixed_now;
            for(int i=1;i<26;i++){
                auto p=model[i].position;
                sample.joint[i]={{(float)(c*p.v[0]+s*p.v[2]+0.4),p.v[1]+1.2f,(float)(-s*p.v[0]+c*p.v[2]-0.7)},{0,0,0,1}};
            }
            klvr_null.skeleton_state[hand]=1;
            compositor->WaitGetPoses(nullptr,0,nullptr,0);
        };
        publish(reference);
        CHECK(input->GetSkeletalBoneData(action,vr::VRSkeletalTransformSpace_Model,vr::VRSkeletalMotionRange_WithoutController,result,31)==vr::VRInputError_None);
        for(int i=1;i<31;i++) {
            CHECK(distance(reference[i].position,result[i].position)<0.0001);
            auto a=reference[i].orientation,b=result[i].orientation;
            CHECK(std::fabs(a.w*b.w+a.x*b.x+a.y*b.y+a.z*b.z)>0.999);
        }
        vr::EVRSkeletalTrackingLevel level;
        CHECK(input->GetSkeletalTrackingLevel(action,&level)==vr::VRInputError_None && level==vr::VRSkeletalTracking_Partial);
        // A plausible open pose with reduced confidence cannot establish
        // orientation calibration or promote tracking to Full.
        sample.tracked=2;
        for(int n=0;n<6;n++) {
            klvr_null.fixed_now+=0.1;publish(reference);
            CHECK(input->GetSkeletalBoneData(action,vr::VRSkeletalTransformSpace_Model,vr::VRSkeletalMotionRange_WithoutController,result,31)==vr::VRInputError_None);
            CHECK(input->GetSkeletalTrackingLevel(action,&level)==vr::VRInputError_None && level==vr::VRSkeletalTracking_Partial);
        }
        sample.tracked=sample.valid;
        for(int n=0;n<5;n++) {
            klvr_null.fixed_now+=0.08;publish(reference);
            CHECK(input->GetSkeletalBoneData(action,vr::VRSkeletalTransformSpace_Model,vr::VRSkeletalMotionRange_WithoutController,result,31)==vr::VRInputError_None);
        }
        CHECK(input->GetSkeletalTrackingLevel(action,&level)==vr::VRInputError_None && level==vr::VRSkeletalTracking_Full);
        // An observed twist with unchanged joint positions must survive the
        // source/target basis conversion after calibration.
        auto before=result[19].orientation;
        auto a=sample.joint[19],b=sample.joint[20];float axis[3];float length=0;
        for(int k=0;k<3;k++){axis[k]=b.p[k]-a.p[k];length+=axis[k]*axis[k];}length=std::sqrt(length);
        for(int i=19;i<=20;i++){for(int k=0;k<3;k++)sample.joint[i].q[k]=axis[k]/length*std::sin(0.125f);sample.joint[i].q[3]=std::cos(0.125f);}
        compositor->WaitGetPoses(nullptr,0,nullptr,0);
        CHECK(input->GetSkeletalBoneData(action,vr::VRSkeletalTransformSpace_Model,vr::VRSkeletalMotionRange_WithoutController,result,31)==vr::VRInputError_None);
        auto after=result[19].orientation;
        CHECK(std::fabs(std::fabs(before.w*after.w+before.x*after.x+before.y*after.y+before.z*after.z)-std::cos(0.125))<0.001);
        // Move only the ring finger beyond its knuckle. Other fingers must not
        // follow the shared grip channel, even when that channel is fully held.
        vr::VRBoneTransform_t bent[31];for(int i=0;i<31;i++)bent[i]=reference[i];
        for(int i=18;i<=20;i++) bent[i].position.v[2]-=0.012f*(i-17);
        klvr_null.ctl[hand].grip=1;publish(bent);
        CHECK(input->GetSkeletalBoneData(action,vr::VRSkeletalTransformSpace_Model,vr::VRSkeletalMotionRange_WithController,result,31)==vr::VRInputError_None);
        for(int i=1;i<26;i++) CHECK(distance(bent[i].position,result[i].position)<0.0001);
        vr::VRSkeletalSummaryData_t summary;
        CHECK(input->GetSkeletalSummaryData(action,vr::VRSummaryType_FromDevice,&summary)==vr::VRInputError_None);
        CHECK(summary.flFingerCurl[2]<0.5f && summary.flFingerCurl[4]<0.5f);
        // One missing joint gives partial tracking while independent tracked
        // fingers remain measured. A whole lost hand never serves stale bones.
        sample.tracked &= ~(1u<<19);sample.valid &= ~(1u<<19);compositor->WaitGetPoses(nullptr,0,nullptr,0);
        CHECK(input->GetSkeletalTrackingLevel(action,&level)==vr::VRInputError_None && level==vr::VRSkeletalTracking_Partial);
        CHECK(input->GetSkeletalBoneData(action,vr::VRSkeletalTransformSpace_Model,vr::VRSkeletalMotionRange_WithoutController,result,31)==vr::VRInputError_None);
        for(int i=2;i<=15;i++) CHECK(distance(reference[i].position,result[i].position)<0.0001);
        CHECK(distance(bent[20].position,result[20].position)<0.0001);
        CHECK(distance(bent[19].position,result[19].position)<0.0001);
        // Losing a palm landmark must not erase all other measured fingers.
        klvr_null.fixed_now+=0.2;sample.time=klvr_null.fixed_now;
        sample.tracked &= ~(1u<<22);sample.valid &= ~(1u<<22);compositor->WaitGetPoses(nullptr,0,nullptr,0);
        CHECK(input->GetSkeletalBoneData(action,vr::VRSkeletalTransformSpace_Model,vr::VRSkeletalMotionRange_WithoutController,result,31)==vr::VRInputError_None);
        for(int i=1;i<26;i++) if(sample.tracked&(1u<<i)) CHECK(distance(bent[i].position,result[i].position)<0.0001);
        klvr_null.fixed_now+=0.2;sample.time=klvr_null.fixed_now;
        sample.tracked &= ~((1u<<7)|(1u<<12)|(1u<<17));sample.valid &= ~((1u<<7)|(1u<<12)|(1u<<17));compositor->WaitGetPoses(nullptr,0,nullptr,0);
        CHECK(input->GetSkeletalBoneData(action,vr::VRSkeletalTransformSpace_Model,vr::VRSkeletalMotionRange_WithoutController,result,31)==vr::VRInputError_None);
        for(int i=1;i<26;i++) if(sample.tracked&(1u<<i)) CHECK(distance(bent[i].position,result[i].position)<0.0001);
        // ARKit's inferred positions remain live beyond the brief history hold,
        // but cannot claim Full tracking. The ring finger continues to move.
        sample.valid=0x03fffffeu;sample.tracked=sample.valid&~(1u<<19);
        klvr_null.fixed_now+=0.2;bent[19].position.v[2]-=0.02f;publish(bent);
        CHECK(input->GetSkeletalBoneData(action,vr::VRSkeletalTransformSpace_Model,vr::VRSkeletalMotionRange_WithoutController,result,31)==vr::VRInputError_None);
        CHECK(distance(bent[19].position,result[19].position)<0.0001);
        CHECK(input->GetSkeletalTrackingLevel(action,&level)==vr::VRInputError_None && level==vr::VRSkeletalTracking_Partial);
        // A plausible wrist may also have reduced tracking confidence.
        sample.tracked&=~2u;compositor->WaitGetPoses(nullptr,0,nullptr,0);
        CHECK(input->GetSkeletalBoneData(action,vr::VRSkeletalTransformSpace_Model,vr::VRSkeletalMotionRange_WithoutController,result,31)==vr::VRInputError_None);
        CHECK(distance(bent[1].position,result[1].position)<0.0001);
        klvr_null.skeleton_state[hand]=-1;compositor->WaitGetPoses(nullptr,0,nullptr,0);
        CHECK(input->GetSkeletalBoneData(action,vr::VRSkeletalTransformSpace_Model,vr::VRSkeletalMotionRange_WithoutController,result,31)==vr::VRInputError_NoData);
        klvr_null.skeleton_state[hand]=0;klvr_null.ctl[hand].grip=0;
    }
    printf("%u optical skeleton interface checks passed.\n",checks);
}
