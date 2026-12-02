#include "openvr.h"
#include "klvr_platform_null.h"
#include "klvr_point_teleport.h"
#include <cstdlib>
static vr::IVRInput *input;
static vr::VRActiveActionSet_t sets[2];
static vr::VRActionHandle_t teleport;
extern "C" int kl_feedback_test_init(const char *manifest) {
    setenv("KL_ALYX_HANDS_ONLY","1",1);klvr_null.fixed_now=10;klvr_null.quiet=1;
    vr::EVRInitError error;vr::VR_InitInternal2(&error,vr::VRApplication_Scene,nullptr);
    input=(vr::IVRInput*)vr::VR_GetGenericInterface(vr::IVRInput_Version,&error);
    if(!input || input->SetActionManifestPath(manifest)!=vr::VRInputError_None)return 0;
    input->GetActionSetHandle("/actions/move",&sets[0].ulActionSet);
    input->GetActionSetHandle("/actions/weapon",&sets[1].ulActionSet);
    input->GetActionHandle("/actions/move/in/Teleport",&teleport);
    for(int h=0;h<2;h++){klvr_null.ctl[h]={};klvr_null.ctl[h].connected=1;klvr_null.hand[h].valid=1;}
    return 1;
}
extern "C" void kl_feedback_test_publish(double t,uint64_t epoch,int phase) {
    klvr_null.fixed_now=t;klvr_point_teleport_publish(1,0,epoch,phase,t);
}
extern "C" int kl_feedback_test_tick(double t,int active,int connected) {
    klvr_null.fixed_now=t;klvr_null.ctl[0].connected=connected;
    if(input->UpdateActionState(active?sets:nullptr,sizeof sets[0],active?2:0)!=vr::VRInputError_None)return -1;
    vr::InputDigitalActionData_t data{};
    if(input->GetDigitalActionData(teleport,&data,sizeof data,0)!=vr::VRInputError_None)return -1;
    return int(data.bActive)|(int(data.bState)<<1)|(int(data.bChanged)<<2);
}
extern "C" int kl_feedback_test_interrupted(uint64_t epoch) {
#ifdef ENGINE_ACK
    return klvr_point_teleport_interrupted(epoch);
#else
    (void)epoch;return 0;
#endif
}
