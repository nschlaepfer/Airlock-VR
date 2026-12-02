// Read-only diagnostic admission, not weapon ownership or a trigger detector.
// Actual native action evaluation on scripted null-platform observations. The
// same file builds against frozen86 without HAVE_CAPTURE_READY for action parity.
#include "openvr.h"
#include "klvr_platform_null.h"
#include "klvr_room_area.h"
#include <cstdio>
#include <cstdlib>
#include <cmath>
#include <cstring>
#include <fstream>
#include <string>
#ifdef HAVE_CAPTURE_READY
extern "C" int capture_test_read_locked(int hand);
extern "C" int capture_test_read_busy(int hand);
#endif
extern "C" unsigned capture_test_controller_reads(void);
static int checks,failures;
#define CHECK(v) do{checks++;if(!(v)){failures++;std::fprintf(stderr,"FAIL line%d: %s\n",__LINE__,#v);}}while(0)
static int ready(int hand) {
#ifdef HAVE_CAPTURE_READY
    return klvr_input_fire_capture_ready(hand);
#else
    (void)hand;return -1;
#endif
}
static void expect_impl(int hand,int value,int line) {
#ifdef HAVE_CAPTURE_READY
    const int actual=ready(hand);
    if(actual!=value)std::fprintf(stderr,"readiness line%d hand%d expected%d actual%d time%.17g\n",line,hand,value,actual,klvr_null.fixed_now);
    CHECK(actual==value);
#else
    (void)hand;(void)value;(void)line;
#endif
}
#define expect(hand,value) expect_impl(hand,value,__LINE__)
static uint32_t bits(float value){uint32_t n;std::memcpy(&n,&value,sizeof n);return n;}
static uint64_t bits(double value){uint64_t n;std::memcpy(&n,&value,sizeof n);return n;}
int main(int argc,char **argv) {
    if(argc!=5)return 2;
    setenv("KL_ALYX_HANDS_ONLY","1",1);setenv("KLVR_WALK","0",1);
    unsetenv("KLVR_BINDING_FILE");setenv("KLVR_CONTROLLER_TYPE","oculus_touch",1);
    klvr_null.quiet=1;klvr_null.fixed_now=100;
    std::ofstream actions(argv[3]),timeline(argv[4]);CHECK(actions.good()&&timeline.good());
    vr::EVRInitError e;vr::VR_InitInternal2(&e,vr::VRApplication_Scene,nullptr);
    auto *in=(vr::IVRInput*)vr::VR_GetGenericInterface(vr::IVRInput_Version,&e);CHECK(in&&e==vr::VRInitError_None);if(!in)return 2;
    expect(0,0);expect(1,0);expect(-1,0);expect(2,0);
    CHECK(in->SetActionManifestPath(argv[1])==0);
    vr::VRActiveActionSet_t sets[2]{};
    CHECK(in->GetActionSetHandle("/actions/weapon",&sets[0].ulActionSet)==0);
    CHECK(in->GetActionSetHandle("/actions/interact",&sets[1].ulActionSet)==0);
    vr::VRActionHandle_t fire{},slide{};
    CHECK(in->GetActionHandle("/actions/weapon/in/fire",&fire)==0);
    CHECK(in->GetActionHandle("/actions/weapon/in/releaseslide",&slide)==0);
    auto tick=[&](double dt=.02,bool active=true) {
        klvr_null.fixed_now+=dt;
        CHECK(in->UpdateActionState(active?sets:sets+1,sizeof sets[0],active?2:1)==0);
    };
    auto data=[&](vr::VRActionHandle_t action,int hand) {
        vr::InputDigitalActionData_t out{};
        CHECK(in->GetDigitalActionData(action,&out,sizeof out,hand<0?0:(uint64_t)(hand+1))==0);
        return out;
    };
    auto record=[&](const char *label) {
        actions<<"{\"label\":\""<<label<<"\",\"now_bits\":"<<bits(klvr_null.fixed_now)<<",\"actions\":[";
        bool first=true;
        for(auto action:{fire,slide})for(int h=-1;h<2;h++) {
            const auto d=data(action,h);
            if(!first)actions<<",";first=false;
            actions<<"["<<d.bActive<<","<<d.bState<<","<<d.bChanged<<","<<d.activeOrigin<<","<<bits(d.fUpdateTime)<<"]";
        }
        uint64_t a=0,b=0;int sa=klvr_input_release_slide_available(0,&a),sb=klvr_input_release_slide_available(1,&b);
        actions<<"],\"slide_available\":["<<sa<<","<<sb<<"],\"slide_epoch\":["<<a<<","<<b<<"]}\n";
        const auto f=data(fire,-1);
        timeline<<"{\"label\":\""<<label<<"\",\"ready\":["<<ready(0)<<","<<ready(1)
            <<"],\"fire_active\":"<<f.bActive<<",\"fire_state\":"<<f.bState
            <<",\"slide_available\":["<<sa<<","<<sb<<"]}\n";
    };
    uint64_t source=1;
    auto raw=[&](bool closed) {
        ++source;
        for(int h=0;h<2;h++) {
            klvr_null.ctl[h]={};auto &c=klvr_null.ctl[h];c.connected=1;c.optical_source=1;c.optical_interruption=source;
            c.buttons=KLVR_BTN_OPTICAL_FIRE_MODE|(closed?KLVR_BTN_OPTICAL_FIRE:0);klvr_null.hand[h].valid=1;
        }
    };
    klvr_optical_tracking_update(1,1);klvr_optical_proximity_update(0);
    raw(true);tick(.02,false);expect(0,0);expect(1,0);record("loading_inactive_set");
    tick();expect(1,1);expect(0,0);CHECK(!data(fire,1).bState);record("initial_closed_recovery");
    for(int hand=0;hand<2;hand++) {
        raw(true);
        CHECK(in->SetDominantHand(hand?vr::TrackedControllerRole_RightHand:vr::TrackedControllerRole_LeftHand)==0);
        expect(0,0);expect(1,0);record("role_changed_before_tick");
        tick();tick();expect(hand,1);expect(1-hand,0);
        CHECK(!data(fire,hand).bState);CHECK(!klvr_input_release_slide_available(hand,nullptr));record("closed_role_recovery");
        auto &c=klvr_null.ctl[hand];
        c.buttons=KLVR_BTN_OPTICAL_FIRE_MODE;tick();tick();expect(hand,1);
        CHECK(!data(fire,hand).bState);record("neutral_ready");
        c.buttons|=KLVR_BTN_OPTICAL_FIRE;tick();expect(hand,1);CHECK(data(fire,hand).bState);record("recognized_held_fire");
        tick(.02,false);expect(hand,0);record("inactive_weapon_set");
        tick();tick();expect(hand,1);CHECK(!data(fire,hand).bState);record("closed_fire_rearm_stall");
        c.grip=1;tick();expect(hand,1);CHECK(!data(fire,hand).bState);record("closed_gripping_rearm_stall");
        sets[0].ulRestrictedToDevice=(uint64_t)(2-hand);tick();expect(hand,0);record("other_hand_restriction");
        sets[0].ulRestrictedToDevice=0;tick();expect(hand,1);record("restriction_restored_closed");
        c.connected=0;expect(hand,0);tick();expect(hand,0);record("disconnected");
        c.connected=1;++c.optical_interruption;expect(hand,0);tick();expect(hand,1);
        CHECK(!data(fire,hand).bState);record("connected_closed_recovery");
        ++c.optical_interruption;expect(hand,0);record("hand_interruption_before_tick");
        tick();expect(hand,1);record("hand_interruption_closed_recovery");
        klvr_null.hand[hand].valid=0;expect(hand,0);record("optical_pose_missing");
        klvr_null.hand[hand].valid=1;++c.optical_interruption;expect(hand,0);tick();expect(hand,1);record("optical_pose_recovered");
        klvr_optical_proximity_update(1);expect(hand,0);tick();expect(hand,0);record("proximity_blocked");
        klvr_optical_proximity_update(0);expect(hand,0);tick();expect(hand,1);CHECK(!data(fire,hand).bState);record("proximity_closed_recovery");
        klvr_optical_tracking_update(0,2);expect(hand,0);tick();expect(hand,0);record("tracking_blocked");
        klvr_optical_tracking_update(1,2);expect(hand,0);tick();expect(hand,1);record("tracking_closed_recovery");
        c.optical_source=0;expect(hand,0);tick();expect(hand,0);record("nonoptical_source");
        c.optical_source=1;tick();expect(hand,1);record("optical_source_restored");
        c.buttons=0;tick();expect(hand,0);record("optical_mode_disabled");
        c.buttons=KLVR_BTN_OPTICAL_FIRE_MODE|KLVR_BTN_OPTICAL_FIRE;tick();expect(hand,1);record("optical_mode_closed_restore");
        klvr_null.fixed_now+=.21;expect(hand,0);record("stale_read");
        tick();expect(hand,0);record("interrupted_update_clock");
        tick();expect(hand,1);record("valid_update_clock_recovers_closed");
        klvr_null.fixed_now-=1;expect(hand,0);tick();expect(hand,0);record("backward_update_clock");
        tick();expect(hand,1);record("clock_recovered");
        const double saved=klvr_null.fixed_now;
        klvr_null.fixed_now=NAN;expect(hand,0);tick();expect(hand,0);record("nan_clock");
        klvr_null.fixed_now=saved+.02;tick();expect(hand,0);tick();expect(hand,1);record("finite_after_nan");
        klvr_null.fixed_now=INFINITY;expect(hand,0);klvr_null.fixed_now=saved+.06;
        CHECK(in->SetActionManifestPath(argv[1])==0);expect(hand,0);record("manifest_invalidated");
        tick();expect(hand,1);CHECK(!data(fire,hand).bState);record("manifest_closed_recovery");
    }
    raw(true);CHECK(in->SetDominantHand(vr::TrackedControllerRole_RightHand)==0);tick();expect(1,1);
    vr::VR_ShutdownInternal();expect(1,0);record("runtime_shutdown");
    vr::VR_InitInternal2(&e,vr::VRApplication_Scene,nullptr);expect(1,0);record("runtime_reinit_before_tick");
    tick();expect(1,1);record("runtime_new_update");
    // A synthetic Fire-only manifest deliberately has no ReleaseSlide binding.
    CHECK(in->SetActionManifestPath(argv[2])==0);expect(1,0);tick();expect(1,1);
    CHECK(!klvr_input_release_slide_available(1,nullptr));record("fire_without_pistol_slide_route");
#ifdef HAVE_CAPTURE_READY
    CHECK(capture_test_read_locked(1)==1);CHECK(capture_test_read_busy(1)==0);expect(1,1);
    const unsigned before=capture_test_controller_reads();
    for(int i=0;i<100;i++)expect(1,1);
    CHECK(capture_test_controller_reads()==before); // no extra controller sampling
#endif
    std::printf("%d native capture-readiness/action checks; %d failures. Null-platform source observations, no game/device evidence.\n",checks,failures);
    return failures?1:0;
}
