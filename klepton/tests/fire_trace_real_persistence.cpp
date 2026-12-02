#include "openvr.h"
#include "klvr_platform_null.h"
#include "klvr_room_area.h"
#include <cstdlib>
extern "C" void fire_test_time(double);
extern "C" void fire_test_track(int,int);
extern "C" int real_fire_setup(const char *);
extern "C" int real_fire_tick(double,int);
extern "C" int real_fire_query(int,int *,int *,int *);
static vr::IVRInput *input;
static vr::VRActionHandle_t fire;
static vr::VRActiveActionSet_t sets[2];
extern "C" int real_fire_setup(const char *manifest){
 setenv("KLVR_HOST","0",1);setenv("KL_ALYX_HANDS_ONLY","1",1);unsetenv("KL_OVRP_POKE");
 klvr_null.quiet=1;fire_test_time(100);
 vr::EVRInitError err;vr::VR_InitInternal2(&err,vr::VRApplication_Scene,nullptr);
 input=(vr::IVRInput*)vr::VR_GetGenericInterface(vr::IVRInput_Version,&err);
 if(!input || input->SetActionManifestPath(manifest)!=0)return 0;
 if(input->GetActionHandle("/actions/weapon/in/fire",&fire)!=0)return 0;
 if(input->GetActionSetHandle("/actions/weapon",&sets[0].ulActionSet)!=0)return 0;
 if(input->GetActionSetHandle("/actions/interact",&sets[1].ulActionSet)!=0)return 0;
 input->SetDominantHand(vr::TrackedControllerRole_RightHand);
 klvr_optical_tracking_update(1,1);klvr_optical_proximity_update(0);
 return 1;
}
extern "C" int real_fire_tick(double now,int weapon){
 fire_test_time(now);for(int hand=0;hand<2;hand++)fire_test_track(hand,1);
 return input->UpdateActionState(weapon?sets:sets+1,sizeof sets[0],weapon?2:1);
}
extern "C" int real_fire_query(int hand,int *active,int *state,int *changed){
 vr::InputDigitalActionData_t data{};int rc=input->GetDigitalActionData(fire,&data,sizeof data,(uint64_t)(hand+1));
 *active=data.bActive;*state=data.bState;*changed=data.bChanged;return rc;
}
