#include "openvr.h"
#include "klvr_platform_null.h"
#include "klvr_room_area.h"
#include <cstdio>
#include <cstdlib>
#include <cmath>
#include <chrono>
#ifdef KL_TEST_SLIDE_LOCK
extern "C" int klvr_test_slide_read_while_input_locked(int hand,uint64_t *epoch);
#endif
static int available(int hand) { return klvr_input_release_slide_available(hand,nullptr); }
static int checks,failures;
#define CHECK(x) do{checks++;if(!(x)){failures++;fprintf(stderr,"FAIL line%d %s\n",__LINE__,#x);}}while(0)
int main(int argc,char **argv) {
 if(argc!=2)return 2;setenv("KL_ALYX_HANDS_ONLY","1",1);klvr_null.quiet=1;klvr_null.fixed_now=100;
 vr::EVRInitError e;vr::VR_InitInternal2(&e,vr::VRApplication_Scene,nullptr);
 auto *in=(vr::IVRInput*)vr::VR_GetGenericInterface(vr::IVRInput_Version,&e);if(!in)return 2;
 CHECK(in->SetActionManifestPath(argv[1])==vr::VRInputError_None);
 vr::VRActiveActionSet_t sets[2]{};in->GetActionSetHandle("/actions/weapon",&sets[0].ulActionSet);in->GetActionSetHandle("/actions/interact",&sets[1].ulActionSet);
 vr::VRInputValueHandle_t hands[2];in->GetInputSourceHandle("/user/hand/left",&hands[0]);in->GetInputSourceHandle("/user/hand/right",&hands[1]);
 auto tick=[&](double dt=.02,bool weapon=true){klvr_null.fixed_now+=dt;CHECK(in->UpdateActionState(weapon?sets:sets+1,sizeof sets[0],weapon?2:1)==vr::VRInputError_None);};
 auto reset=[&](int hand){for(int h=0;h<2;h++){klvr_null.ctl[h]={};klvr_null.ctl[h].connected=1;klvr_null.ctl[h].buttons=KLVR_BTN_OPTICAL_FIRE_MODE;klvr_null.ctl[h].optical_source=1;klvr_null.ctl[h].optical_interruption=1;klvr_null.hand[h].valid=1;}
   CHECK(in->SetDominantHand(hand?vr::TrackedControllerRole_RightHand:vr::TrackedControllerRole_LeftHand)==vr::VRInputError_None);tick();tick();tick();};
 CHECK(!available(1));
 for(int hand=0;hand<2;hand++) {
  reset(hand);
  CHECK(available(hand));CHECK(!available(1-hand));
  uint64_t initial_epoch=0,resumed_epoch=0;
  CHECK(klvr_input_release_slide_available(hand,&initial_epoch)==1 && initial_epoch>0);
  tick(.02,false);tick();
  CHECK(klvr_input_release_slide_available(hand,&resumed_epoch)==1 && resumed_epoch>initial_epoch);
  initial_epoch=resumed_epoch;
  klvr_optical_proximity_update(1);klvr_optical_proximity_update(0);
  CHECK(!available(hand));tick();tick();
  CHECK(klvr_input_release_slide_available(hand,&resumed_epoch)==1 && resumed_epoch>initial_epoch);
  // Crucial limit: a neutral controller and active action set suffice. This
  // context is authoritative availability, NOT equipped pistol evidence.
  CHECK(klvr_null.ctl[hand].grip==0 && available(hand));
  tick(.02,false);CHECK(!available(hand));tick();CHECK(available(hand));
  sets[0].ulRestrictedToDevice=hands[1-hand];tick();CHECK(!available(hand));sets[0].ulRestrictedToDevice=0;tick();CHECK(available(hand));
  klvr_null.ctl[hand].connected=0;CHECK(!available(hand));tick();klvr_null.ctl[hand].connected=1;tick();tick();CHECK(available(hand));
  klvr_null.ctl[hand].optical_interruption++;CHECK(!available(hand));tick();tick();CHECK(available(hand));
  klvr_optical_proximity_update(1);CHECK(!available(hand));tick();klvr_optical_proximity_update(0);CHECK(!available(hand));tick();tick();CHECK(available(hand));
  auto now=klvr_null.fixed_now;klvr_null.fixed_now+=.21;CHECK(!available(hand));tick();tick();CHECK(available(hand));
  klvr_null.fixed_now-=1;CHECK(!available(hand));tick();tick();CHECK(available(hand));
  now=klvr_null.fixed_now;klvr_null.fixed_now=NAN;CHECK(!available(hand));klvr_null.fixed_now=now;
  CHECK(in->SetDominantHand(hand?vr::TrackedControllerRole_LeftHand:vr::TrackedControllerRole_RightHand)==vr::VRInputError_None);CHECK(!available(hand));
  reset(hand);CHECK(in->SetActionManifestPath(argv[1])==vr::VRInputError_None);CHECK(!available(hand));tick();tick();CHECK(available(hand));
 }
 reset(1);uint64_t runtime_epoch=0,new_runtime_epoch=0;
 CHECK(klvr_input_release_slide_available(1,&runtime_epoch));
 vr::VR_ShutdownInternal();CHECK(!available(1));
 vr::VR_InitInternal2(&e,vr::VRApplication_Scene,nullptr);CHECK(!available(1));tick();tick();
 CHECK(klvr_input_release_slide_available(1,&new_runtime_epoch) && new_runtime_epoch>runtime_epoch);
#ifdef KL_TEST_SLIDE_LOCK
 CHECK(klvr_test_slide_read_while_input_locked(1,&new_runtime_epoch)==1);
#endif
 auto started=std::chrono::steady_clock::now();
 for(int i=0;i<20000;i++)CHECK(available(1));
 auto micros=std::chrono::duration_cast<std::chrono::microseconds>(std::chrono::steady_clock::now()-started).count();
 printf("20000 host/null availability reads: %lld us total; no M2 performance claim.\n",(long long)micros);
 uint64_t invalid_epoch=999;
 CHECK(!klvr_input_release_slide_available(-1,&invalid_epoch) && invalid_epoch==0);
 CHECK(!available(2));
 printf("%d ReleaseSlide availability/epoch checks; %d failures. Action availability is not equipment or intent.\n",checks,failures);return failures?1:0;
}
