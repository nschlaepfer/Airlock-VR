// make build/test_optical_fire_pulses; run with the owned action manifest.
// FIRE_HISTORY is omitted only when reproducing the pre-fix source baseline.
#include "openvr.h"
#include "klvr_platform_null.h"
#include "klvr_room_area.h"
#include <cstdio>
#include <cstdlib>
#include <cmath>
static int checks,failed;
#define CHECK(c) do{checks++;if(!(c)){failed++;if(failed<30)std::fprintf(stderr,"FAIL %d: %s\n",__LINE__,#c);}}while(0)
int main(int argc,char **argv) {
 if(argc!=2)return 2;
 setenv("KL_ALYX_HANDS_ONLY","1",1);klvr_null.quiet=1;klvr_null.fixed_now=100;
 vr::EVRInitError error;vr::VR_InitInternal2(&error,vr::VRApplication_Scene,nullptr);
 auto *in=(vr::IVRInput*)vr::VR_GetGenericInterface(vr::IVRInput_Version,&error);if(!in)return 2;
 CHECK(in->SetActionManifestPath(argv[1])==vr::VRInputError_None);
 vr::VRActiveActionSet_t sets[3]{};
 in->GetActionSetHandle("/actions/weapon",&sets[0].ulActionSet);in->GetActionSetHandle("/actions/default",&sets[1].ulActionSet);in->GetActionSetHandle("/actions/interact",&sets[2].ulActionSet);
 vr::VRActionHandle_t fire,trigger,use;
 in->GetActionHandle("/actions/weapon/in/Fire",&fire);in->GetActionHandle("/actions/default/in/TriggerPull",&trigger);in->GetActionHandle("/actions/interact/in/Use",&use);
 vr::VRInputValueHandle_t hands[2];in->GetInputSourceHandle("/user/hand/left",&hands[0]);in->GetInputSourceHandle("/user/hand/right",&hands[1]);
 auto packet=[&](int h,bool down,uint64_t sequence,double age){auto &c=klvr_null.ctl[h];c.buttons=KLVR_BTN_OPTICAL_FIRE_MODE|(down?KLVR_BTN_OPTICAL_FIRE:0);c.trigger=0;
#ifdef FIRE_HISTORY
 c.optical_fire_press_sequence=sequence;c.optical_fire_press_age=age;
#else
 (void)sequence;(void)age;
#endif
 };
 auto tick=[&](bool weapon=true,double dt=.02){klvr_null.fixed_now+=dt;CHECK(in->UpdateActionState(weapon?sets:sets+1,sizeof sets[0],weapon?3:2)==vr::VRInputError_None);};
 auto digital=[&](vr::VRActionHandle_t a,int h){vr::InputDigitalActionData_t d{};CHECK(in->GetDigitalActionData(a,&d,sizeof d,hands[h])==vr::VRInputError_None);return d;};
 auto analog=[&](int h){vr::InputAnalogActionData_t d{};CHECK(in->GetAnalogActionData(trigger,&d,sizeof d,hands[h])==vr::VRInputError_None);return d;};
 for(int hand=0;hand<2;hand++) {
  klvr_optical_tracking_update(1,200+hand);klvr_optical_proximity_update(0);
  for(int h=0;h<2;h++){klvr_null.ctl[h]={};klvr_null.ctl[h].connected=1;klvr_null.ctl[h].optical_source=1;klvr_null.ctl[h].optical_interruption=1;klvr_null.hand[h].valid=1;packet(h,false,0,0);}
  in->SetDominantHand(hand?vr::TrackedControllerRole_RightHand:vr::TrackedControllerRole_LeftHand);tick();tick();tick();
  // Actual producer reproduction supplies a neutral latest packet after a23ms tap.
  packet(hand,false,1,.023);tick();auto tap=digital(fire,hand);
  CHECK(tap.bActive&&tap.bState&&tap.bChanged);CHECK(analog(hand).x==1);CHECK(!digital(use,hand).bState);
  CHECK(digital(fire,hand).bState); // repeated reads share one evaluated action state
  tick();auto up=digital(fire,hand);CHECK(up.bActive&&!up.bState&&up.bChanged);
  for(int i=0;i<4;i++){tick();CHECK(!digital(fire,hand).bState);}
#ifdef FIRE_HISTORY
  uint64_t seq=1;
  // A held trigger retains ordinary automatic-fire level semantics.
  packet(hand,true,++seq,0);tick();CHECK(digital(fire,hand).bState);
  for(int i=0;i<8;i++){tick();CHECK(digital(fire,hand).bState&&!digital(fire,hand).bChanged);}
  // A release/repress completed between game reads still separates two presses.
  packet(hand,true,++seq,.01);tick();CHECK(!digital(fire,hand).bState);
  tick();CHECK(digital(fire,hand).bState&&digital(fire,hand).bChanged);
  packet(hand,false,seq,.06);tick();CHECK(!digital(fire,hand).bState);
  // Ordinary posture release retains one admitted recent edge for a delayed
  // consumer. It never repeats that edge or keeps the released level held.
  packet(hand,false,++seq,.011);tick();CHECK(digital(fire,hand).bState);
  tick();CHECK(!digital(fire,hand).bState);
  tick();CHECK(!digital(fire,hand).bState);
  packet(hand,true,++seq,0);tick();CHECK(digital(fire,hand).bState);
  packet(hand,false,seq,.011);tick();CHECK(!digital(fire,hand).bState);
  tick();CHECK(!digital(fire,hand).bState);
  // A short second pull needs a separating release update. Controller age
  // may be sampled 5ms after UpdateActionState captures its frame time. At the
  // next poll the edge is still 98ms old; an earlier game-clock deadline must
  // not discard it. The actual-transport timing probe supplies both clocks.
  packet(hand,true,++seq,0);tick(true,.01);CHECK(digital(fire,hand).bState);
  packet(hand,false,++seq,.080);tick(true,.095);CHECK(!digital(fire,hand).bState);
  packet(hand,false,seq,.098);tick(true,.023);CHECK(digital(fire,hand).bState);
  packet(hand,false,seq,.118);tick();CHECK(!digital(fire,hand).bState);
  // Explicit hard cancellation invalidates even a queued undelivered press
  // while the wrist stays tracked (for example, a competing reload action).
  packet(hand,true,++seq,0);tick();CHECK(digital(fire,hand).bState);
  packet(hand,true,++seq,.01);tick();CHECK(!digital(fire,hand).bState);
  packet(hand,false,seq,NAN);tick();CHECK(!digital(fire,hand).bState);
  // Old taps, unavailable contexts, tracking changes and pauses never replay.
  packet(hand,false,++seq,.3);tick();CHECK(!digital(fire,hand).bState);
  packet(hand,false,++seq,NAN);tick();CHECK(!digital(fire,hand).bState);
  packet(hand,false,++seq,-.01);tick();CHECK(!digital(fire,hand).bState);
  packet(hand,false,++seq,.02);tick(false);tick();tick();CHECK(!digital(fire,hand).bState);
  packet(hand,false,++seq,.02);tick(true,.4);tick();tick();CHECK(!digital(fire,hand).bState);
  packet(hand,false,++seq,.02);klvr_null.ctl[hand].optical_interruption++;tick();tick();tick();CHECK(!digital(fire,hand).bState);
  packet(hand,false,++seq,.02);klvr_null.ctl[hand].connected=0;tick();klvr_null.ctl[hand].connected=1;tick();tick();CHECK(!digital(fire,hand).bState);
  packet(hand,false,++seq,.02);klvr_optical_proximity_update(1);tick();klvr_optical_proximity_update(0);tick();tick();CHECK(!digital(fire,hand).bState);
  packet(hand,false,++seq,.02);klvr_optical_tracking_update(0,200+hand);klvr_optical_tracking_update(1,200+hand);tick();tick();tick();CHECK(!digital(fire,hand).bState);
  const double oldTime=klvr_null.fixed_now;packet(hand,false,++seq,.02);klvr_null.fixed_now=NAN;tick();klvr_null.fixed_now=oldTime+.02;tick();tick();CHECK(!digital(fire,hand).bState);
  // Rearm is still required after a menu. A held gesture cannot shoot on resume.
  packet(hand,true,++seq,.02);tick(false);tick();tick();CHECK(!digital(fire,hand).bState);
  packet(hand,false,seq,.05);tick();packet(hand,false,++seq,.023);tick();CHECK(digital(fire,hand).bState);
  tick();CHECK(!digital(fire,hand).bState);
  // Optical pulses belong only to the weapon hand; physical trigger remains independent.
  packet(1-hand,false,77,.02);tick();CHECK(!digital(fire,1-hand).bState);
  klvr_null.ctl[hand].buttons=KLVR_BTN_TRIGGER;klvr_null.ctl[hand].trigger=1;tick();CHECK(digital(fire,hand).bState);
  klvr_null.ctl[hand].buttons=0;klvr_null.ctl[hand].trigger=0;tick();CHECK(!digital(fire,hand).bState);
#endif
 }
 std::printf("%d optical pulse/action checks; %d failures. No physical acceptance.\n",checks,failed);return failed?1:0;
}
