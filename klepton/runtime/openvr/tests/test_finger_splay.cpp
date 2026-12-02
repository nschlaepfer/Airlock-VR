// Analytic articulated hands through actual IVRInput vtables. Synthetic
// geometry verifies the transport, not Alyx rendering or physical tracking.
#include "openvr.h"
#include "klvr_platform_null.h"
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <string>
#include <unistd.h>
static int checks,failures;
#define CHECK(x) do{checks++;if(!(x)){failures++;if(failures<=14)fprintf(stderr,"FAIL %d: %s\n",__LINE__,#x);}}while(0)
static const int starts[5]={2,6,11,16,21};
int main(){
    setenv("KLVR_RAW_FROM_GRIP","0,0,0,0",1);klvr_null.fixed_now=100;klvr_null.quiet=1;
    vr::EVRInitError error;vr::VR_InitInternal2(&error,vr::VRApplication_Scene,nullptr);
    auto *input=(vr::IVRInput*)vr::VR_GetGenericInterface(vr::IVRInput_Version,&error);
    auto *compositor=(vr::IVRCompositor*)vr::VR_GetGenericInterface(vr::IVRCompositor_Version,&error);
    if(!input||!compositor)return 2;
    char cwd[2048];if(!getcwd(cwd,sizeof cwd))return 2;
    CHECK(input->SetActionManifestPath((std::string(cwd)+"/fixtures/actions.json").c_str())==vr::VRInputError_None);
    for(int hand=0;hand<2;hand++) {for(float scale:{0.7f,1.0f,1.4f}) {for(float worldAngle:{0.0f,0.73f,1.7f}) {
        vr::VRActionHandle_t action;CHECK(input->GetActionHandle(hand?"/actions/default/in/SkeletonRight":"/actions/default/in/SkeletonLeft",&action)==vr::VRInputError_None);
        auto &sample=klvr_null.skeleton[hand];klvr_null.skeleton_state[hand]=1;klvr_null.ctl[hand].connected=1;klvr_null.hand[hand].valid=1;
        const float c=std::cos(worldAngle),s=std::sin(worldAngle),mirror=hand?1.0f:-1.0f;
        const float pitch=worldAngle*.61f,cp=std::cos(pitch),sp=std::sin(pitch);
        const float q[4]={std::cos(worldAngle/2)*std::sin(pitch/2),std::sin(worldAngle/2)*std::sin(pitch/2),std::sin(worldAngle/2)*std::cos(pitch/2),std::cos(worldAngle/2)*std::cos(pitch/2)};
        klvr_null.hand[hand].pose={{.4f,1.2f,-.7f},{q[0],q[1],q[2],q[3]}};
        float local[26][3]{};
        auto publish=[&](const float yaw[4],const float bend[4],uint32_t mask=0x03fffffeu){
            sample.valid=sample.tracked=mask;sample.time=klvr_null.fixed_now+=.02;
            for(int i=2;i<=5;i++){local[i][0]=-.035f-.018f*(i-2);local[i][1]=.025f+.018f*(i-2);local[i][2]=0;}
            const float x[4]={-.028f,-.008f,.013f,.031f};
            for(int f=0;f<4;f++) {
                int b=starts[f+1];float mcp[3]={x[f],.075f,0};
                for(int k=0;k<3;k++){local[b][k]=mcp[k]*.4f;local[b+1][k]=mcp[k];}
                const float direction[3]={std::sin(yaw[f])*std::cos(bend[f]),std::cos(yaw[f])*std::cos(bend[f]),-std::sin(bend[f])};
                for(int joint=b+2;joint<=b+4;joint++)for(int k=0;k<3;k++)local[joint][k]=mcp[k]+direction[k]*.025f*(joint-b-1);
            }
            for(int i=1;i<26;i++){
                float x=local[i][0]*mirror*scale,y=local[i][1]*scale,z=local[i][2]*scale;
                float tiltedY=cp*y-sp*z,tiltedZ=sp*y+cp*z;
                sample.joint[i]={{c*x-s*tiltedY+.4f,s*x+c*tiltedY+1.2f,tiltedZ-.7f},{q[0],q[1],q[2],q[3]}};
            }
            compositor->WaitGetPoses(nullptr,0,nullptr,0);
        };
        auto read=[&]{vr::VRSkeletalSummaryData_t out{};CHECK(input->GetSkeletalSummaryData(action,vr::VRSummaryType_FromDevice,&out)==vr::VRInputError_None);return out;};
        const float zero[4]={};publish(zero,zero);const auto parallel=read();
        for(int pair=1;pair<4;pair++)CHECK(parallel.flFingerSplay[pair]<.002f);
        for(int pair=0;pair<3;pair++) {
            float yaw[4]={},bend[4]={};yaw[pair]=-.2f;yaw[pair+1]=.2f;
            publish(yaw,bend);auto spread=read();
            CHECK(std::fabs(spread.flFingerSplay[pair+1]-(.4f/.6f))<.002f);
            CHECK(spread.flFingerSplay[pair+1]>parallel.flFingerSplay[pair+1]+.3f);
            CHECK(std::fabs(spread.flFingerSplay[0]-parallel.flFingerSplay[0])<.002f); // Existing thumb channel preserved.
            // Flexion toward the palm must not masquerade as lateral spread.
            bend[pair]=1.0f;publish(yaw,bend);auto curled=read();
            CHECK(std::fabs(curled.flFingerSplay[pair+1]-spread.flFingerSplay[pair+1])<.002f);
            CHECK(curled.flFingerCurl[pair+1]>spread.flFingerCurl[pair+1]);
            // Full bone positions retain the measured spread and bend.
            vr::VRBoneTransform_t bones[31];CHECK(input->GetSkeletalBoneData(action,vr::VRSkeletalTransformSpace_Model,vr::VRSkeletalMotionRange_WithoutController,bones,31)==vr::VRInputError_None);
            for(int j=1;j<26;j++)for(int k=0;k<3;k++)CHECK(std::fabs(bones[j].position.v[k]-local[j][k]*scale*(k==0?mirror:1))<.0001f);
            const int base=starts[pair+1];
            publish(yaw,bend,0x03fffffeu&~(1u<<(base+4)));CHECK(std::fabs(read().flFingerSplay[pair+1]-spread.flFingerSplay[pair+1])<.002f);
            publish(yaw,bend,0x03fffffeu&~(1u<<(base+2)));CHECK(std::fabs(read().flFingerSplay[pair+1]-.2f)<.00001f);
            // A perpendicular proximal bone has no measurable lateral heading.
            bend[pair]=1.57079632679f;publish(yaw,bend);CHECK(std::fabs(read().flFingerSplay[pair+1]-.2f)<.00001f);
        }
        publish(zero,zero,2u);auto lost=read();for(float v:lost.flFingerSplay)CHECK(v==.2f);
    }}}
    printf("%d finger-splay interface checks; %d failures. Synthetic articulation; no game/headset.\n",checks,failures);return failures?1:0;
}
