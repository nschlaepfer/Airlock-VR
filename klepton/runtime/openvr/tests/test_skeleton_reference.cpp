// Actual IVRInput calls with scripted source/control roots. Model-space finger
// geometry must not absorb their time/filter difference as anatomical motion.
#include "openvr.h"
#include "klvr_platform_null.h"
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <string>
#include <unistd.h>
static unsigned checks,failures;
#define CHECK(x) do {checks++;if(!(x)){failures++;if(failures<12)fprintf(stderr,"FAIL line %d: %s\n",__LINE__,#x);}}while(0)
static vr::HmdVector4_t world(const vr::HmdMatrix34_t&m,const vr::HmdVector4_t&p){vr::HmdVector4_t o={{0,0,0,1}};for(int r=0;r<3;r++)o.v[r]=m.m[r][3]+m.m[r][0]*p.v[0]+m.m[r][1]*p.v[1]+m.m[r][2]*p.v[2];return o;}
static float distance(const vr::HmdVector4_t&a,const vr::HmdVector4_t&b){float d=0;for(int i=0;i<3;i++){float x=a.v[i]-b.v[i];d+=x*x;}return sqrtf(d);}
int main(int argc,char**){setenv("KLVR_RAW_FROM_GRIP",argc>1?"0.01,0.02,-0.03,12":"0,0,0,0",1);klvr_null.fixed_now=100;klvr_null.quiet=1;
 vr::EVRInitError error;vr::VR_InitInternal2(&error,vr::VRApplication_Scene,nullptr);CHECK(error==vr::VRInitError_None);auto*in=(vr::IVRInput*)vr::VR_GetGenericInterface(vr::IVRInput_Version,&error);auto*comp=(vr::IVRCompositor*)vr::VR_GetGenericInterface(vr::IVRCompositor_Version,&error);if(!in||!comp)return 2;
 char cwd[2048];if(!getcwd(cwd,sizeof cwd))return 2;CHECK(in->SetActionManifestPath((std::string(cwd)+"/fixtures/actions.json").c_str())==vr::VRInputError_None);
 for(int hand=0;hand<2;hand++){vr::VRActionHandle_t action;CHECK(in->GetActionHandle(hand?"/actions/default/in/SkeletonRight":"/actions/default/in/SkeletonLeft",&action)==vr::VRInputError_None);klvr_null.ctl[hand].connected=1;klvr_null.ctl[hand].grip=1;
  vr::VRBoneTransform_t reference[31],bones[31];CHECK(in->GetSkeletalReferenceTransforms(action,vr::VRSkeletalTransformSpace_Model,vr::VRSkeletalReferencePose_OpenHand,reference,31)==vr::VRInputError_None);
  for(int pose=0;pose<4;pose++)for(int control=0;control<3;control++){
   klvr_null.fixed_now+=0.02;float angle=pose*0.4f;klvr_pose source={{0.2f*pose,1.2f,-0.4f},{0,sinf(angle/2),0,cosf(angle/2)}};klvr_null.hand[hand].valid=1;klvr_null.hand[hand].pose=source;
   vr::InputPoseActionData_t root{};CHECK(in->GetPoseActionDataRelativeToNow(action,vr::TrackingUniverseStanding,0,&root,sizeof root,0)==vr::VRInputError_None&&root.pose.bPoseIsValid);
   klvr_hand_skeleton sample{};sample.time=klvr_null.fixed_now;sample.valid=sample.tracked=0x03fffffeu;sample.has_grip_reference=1;sample.grip_reference=source;
   for(int i=1;i<26;i++){auto p=world(root.pose.mDeviceToAbsoluteTracking,reference[i].position);sample.joint[i]={{p.v[0],p.v[1],p.v[2]},{source.q[0],source.q[1],source.q[2],source.q[3]}};}
   klvr_null.skeleton[hand]=sample;klvr_null.skeleton_state[hand]=1;
   // Independent control root: smooth/predict it or latch an older frame.
   klvr_null.hand[hand].pose.p[0]+=control==0?0:control==1?0.025f:-0.08f;
   float other=angle+(control==2?0.3f:0);klvr_null.hand[hand].pose.q[1]=sinf(other/2);klvr_null.hand[hand].pose.q[3]=cosf(other/2);
   comp->WaitGetPoses(nullptr,0,nullptr,0);
   for(auto range:{vr::VRSkeletalMotionRange_WithController,vr::VRSkeletalMotionRange_WithoutController}){
    CHECK(in->GetSkeletalBoneData(action,vr::VRSkeletalTransformSpace_Model,range,bones,31)==vr::VRInputError_None);
    for(int i=1;i<26;i++)CHECK(distance(bones[i].position,reference[i].position)<0.0001f);
   }
   // The renderer can publish another complete optical packet before the game
   // finishes this frame. The cached reference and its joints must stay paired.
   for(int i=1;i<26;i++)klvr_null.skeleton[hand].joint[i].p[0]+=0.2f;
   klvr_null.skeleton[hand].grip_reference.p[0]+=0.2f;
   CHECK(in->GetSkeletalBoneData(action,vr::VRSkeletalTransformSpace_Model,vr::VRSkeletalMotionRange_WithoutController,bones,31)==vr::VRInputError_None);
   for(int i=1;i<26;i++)CHECK(distance(bones[i].position,reference[i].position)<0.0001f);
   klvr_null.hand[hand].valid=0;
   CHECK(in->GetSkeletalBoneData(action,vr::VRSkeletalTransformSpace_Model,vr::VRSkeletalMotionRange_WithoutController,bones,31)==vr::VRInputError_NoData);
   klvr_null.hand[hand].valid=1;
   // Publishers without a reference keep their existing controller-compatible
   // conversion. Here their sample and control root deliberately agree.
   klvr_null.hand[hand].pose=source;sample.has_grip_reference=0;klvr_null.skeleton[hand]=sample;comp->WaitGetPoses(nullptr,0,nullptr,0);
   CHECK(in->GetSkeletalBoneData(action,vr::VRSkeletalTransformSpace_Model,vr::VRSkeletalMotionRange_WithoutController,bones,31)==vr::VRInputError_None);
   for(int i=1;i<26;i++)CHECK(distance(bones[i].position,reference[i].position)<0.0001f);
  }
 }
 printf("%u skeleton-reference interface checks; %u failures; offset=%d. Scripted sample roots only.\n",checks,failures,argc>1);return failures?1:0;}
