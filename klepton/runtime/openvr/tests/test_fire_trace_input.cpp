#include "openvr.h"
#include "klvr_platform_null.h"
#include "klvr_room_area.h"
#include "klvr_fire_trace.h"
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <cmath>
#include <vector>
extern "C" void fire_test_time(double);
extern "C" void fire_test_track(int,int);
extern "C" void fire_test_publish(int,int,uint64_t,uint64_t,int);
extern "C" void fire_test_counts(uint64_t *,uint64_t *,uint64_t *);
static int checks,failures,row;static bool enabled;
#define CHECK(x) do{++checks;if(!(x)){++failures;std::fprintf(stderr,"FAIL%d: %s\n",__LINE__,#x);}}while(0)
static uint64_t epoch;static std::vector<klvr_fire_trace_event> events;
static void drain() {
#ifdef TRACE_NEW
 if(enabled){klvr_fire_trace_event e;while(klvr_fire_trace_read(epoch,&e)){CHECK(e.epoch==epoch && e.schema==1 && e.bytes==sizeof e && (e.flags&KLVR_FIRE_TRACE_NO_COMPLETE_IDENTITY));events.push_back(e);}}
#endif
}
static const klvr_fire_trace_event &last(unsigned kind){for(size_t i=events.size();i>0;i--)if(events[i-1].kind==kind)return events[i-1];std::abort();}
static void arm(){
#ifdef TRACE_NEW
 if(enabled){CHECK(klvr_fire_trace_arm(&epoch));klvr_fire_trace_config c;CHECK(klvr_input_fire_trace_config(&c));CHECK(c.flags&KLVR_FIRE_TRACE_NO_COMPLETE_IDENTITY);CHECK(klvr_fire_trace_append_config(epoch,&c));drain();}
#endif
}
static void stop(){
#ifdef TRACE_NEW
 if(enabled){CHECK(klvr_fire_trace_stop(epoch));drain();klvr_fire_trace_status s;CHECK(klvr_fire_trace_get_status(epoch,&s));CHECK(s.quiescent && s.drained && !s.dropped && !s.counter_limit);CHECK(klvr_fire_trace_close(epoch));}
#endif
}
static unsigned fbits(float x){unsigned u;memcpy(&u,&x,4);return u;}
static void output(int code,const vr::InputDigitalActionData_t &v){uint64_t c,t,n;fire_test_counts(&c,&t,&n);std::printf("%d %d %d %d %d %llu %u %llu %llu %llu\n",row++,code,v.bActive,v.bState,v.bChanged,(unsigned long long)v.activeOrigin,fbits(v.fUpdateTime),(unsigned long long)c,(unsigned long long)t,(unsigned long long)n);}
int main(int argc,char **argv){
 if(argc!=4)return 2;enabled=!strcmp(argv[1],"on");setenv("KLVR_HOST","0",1);setenv("KL_ALYX_HANDS_ONLY","1",1);unsetenv("KL_OVRP_POKE");klvr_null.quiet=1;fire_test_time(100);
 vr::EVRInitError error;vr::VR_InitInternal2(&error,vr::VRApplication_Scene,nullptr);auto *in=(vr::IVRInput*)vr::VR_GetGenericInterface(vr::IVRInput_Version,&error);CHECK(in);
 CHECK(in->SetActionManifestPath(argv[2])==vr::VRInputError_None);vr::VRActionHandle_t fire,use;in->GetActionHandle("/actions/weapon/in/fire",&fire);in->GetActionHandle("/actions/interact/in/use",&use);
 vr::VRActiveActionSet_t sets[2]{};in->GetActionSetHandle("/actions/weapon",&sets[0].ulActionSet);in->GetActionSetHandle("/actions/interact",&sets[1].ulActionSet);
 double now=100;uint64_t op[2]={0,0};
 auto publish=[&](int h,bool down,bool invalidate=false){fire_test_publish(h,down,enabled?epoch:0,++op[h],invalidate);};
 auto advance=[&](double dt){now+=dt;fire_test_time(now);for(int h=0;h<2;h++)fire_test_track(h,1);};
 auto tick=[&](bool weapon=true,double dt=.02){advance(dt);int rc=in->UpdateActionState(weapon?sets:sets+1,sizeof sets[0],weapon?2:1);CHECK(rc==0);output(rc,{});drain();};
 auto query=[&](uint64_t restriction,vr::VRActionHandle_t action=0){vr::InputDigitalActionData_t d{};int rc=in->GetDigitalActionData(action?action:fire,&d,sizeof d,restriction);output(rc,d);drain();return d;};
 klvr_optical_tracking_update(1,1);klvr_optical_proximity_update(0);for(int h=0;h<2;h++){fire_test_track(h,1);publish(h,false);}arm();query(0);
 if(enabled)CHECK(!last(KLVR_FIRE_TRACE_QUERY).data.query.evaluation_id && !last(KLVR_FIRE_TRACE_QUERY).data.query.evaluation_reference_status);
 for(int hand=0;hand<2;hand++){
  in->SetDominantHand(hand?vr::TrackedControllerRole_RightHand:vr::TrackedControllerRole_LeftHand);tick();tick();tick();
  publish(hand,true);uint64_t edge_op=op[hand];advance(.011);publish(hand,false);tick(true,.001);
  auto tap=query(hand+1);CHECK(tap.bActive && tap.bState);query(0);query(hand+1);query(3);query(0,use);
  uint64_t ev_id=0;
  if(enabled){const auto &ev=last(KLVR_FIRE_TRACE_EVALUATION);ev_id=ev.id;const auto &h=ev.data.evaluation.hand[hand];CHECK(h.sampled.input_provenance.publication_tag.operation_sequence==edge_op+1);CHECK(h.sampled.input_provenance.edge_origin_tag.operation_sequence==edge_op);CHECK(!(h.sampled.buttons&KLVR_BTN_OPTICAL_FIRE));CHECK(h.sampled_edge.known && h.delivered_after.supplied_tag.operation_sequence==edge_op);CHECK(h.delivery_class==KLVR_FIRE_DELIVERY_EMITTED);const auto &q=last(KLVR_FIRE_TRACE_QUERY);CHECK(q.data.query.restriction_kind==3 && !q.data.query.restriction_accepted && !q.data.query.clock_sampled && q.data.query.evaluation_id==ev_id);}
  publish(hand,false,true);auto same=query(hand+1);CHECK(same.bState);if(enabled)CHECK(last(KLVR_FIRE_TRACE_QUERY).data.query.evaluation_id==ev_id);tick();CHECK(!query(hand+1).bState);
  publish(hand,true);tick();CHECK(query(hand+1).bState);publish(hand,false);publish(hand,true);tick();CHECK(!query(hand+1).bState);
  if(enabled){auto &h=last(KLVR_FIRE_TRACE_EVALUATION).data.evaluation.hand[hand];CHECK(h.delivery_class==KLVR_FIRE_DELIVERY_SEPARATING_RELEASE && h.pending_after.sequence!=h.delivered_after.sequence);CHECK(h.pending_after.supplied_tag.operation_sequence!=h.delivered_after.supplied_tag.operation_sequence);}
  tick();CHECK(query(hand+1).bState);stop();arm();query(hand+1);if(enabled)CHECK(!last(KLVR_FIRE_TRACE_QUERY).data.query.evaluation_id && last(KLVR_FIRE_TRACE_QUERY).data.query.evaluation_reference_status==1);tick();query(hand+1);
  // No query at the first of two updates: the second cached evaluation wins.
  publish(hand,false);tick();publish(hand,true);tick();publish(hand,false);tick();query(hand+1);if(enabled)CHECK(last(KLVR_FIRE_TRACE_QUERY).data.query.evaluation_id==last(KLVR_FIRE_TRACE_EVALUATION).id);
  publish(hand,true);tick(false);CHECK(!query(hand+1).bState);if(enabled)CHECK(!(last(KLVR_FIRE_TRACE_EVALUATION).data.evaluation.hand[hand].gates&KLVR_FIRE_GATE_ALLOWED));tick();tick();CHECK(!query(hand+1).bState);publish(hand,false);tick();publish(hand,true);tick();CHECK(query(hand+1).bState);
  klvr_optical_proximity_update(1);tick();CHECK(!query(hand+1).bState);if(enabled)CHECK(last(KLVR_FIRE_TRACE_EVALUATION).data.evaluation.hand[hand].gates&KLVR_FIRE_GATE_ROOM_ZEROED);klvr_optical_proximity_update(0);publish(hand,false);tick();tick();
  publish(hand,true);tick(true,.4);CHECK(!query(hand+1).bState);if(enabled)CHECK(last(KLVR_FIRE_TRACE_EVALUATION).data.evaluation.hand[hand].gates&KLVR_FIRE_GATE_CLOCK_INTERRUPTED);publish(hand,false);tick();
  fire_test_track(hand,0);CHECK(in->UpdateActionState(sets,sizeof sets[0],2)==0);query(hand+1);if(enabled)CHECK(last(KLVR_FIRE_TRACE_EVALUATION).data.evaluation.hand[hand].sampled.input_provenance.sample_flags&KLVR_INPUT_TRACKING_GATE_BEFORE);tick();tick();
  publish(hand,false);
 }
 // Invalid boundaries never emit a result; unsupported Fire does emit inactive.
 size_t before=events.size();vr::InputDigitalActionData_t d{};output(in->GetDigitalActionData(fire,nullptr,sizeof d,0),d);output(in->GetDigitalActionData(fire,&d,1,0),d);output(in->GetDigitalActionData(UINT64_MAX,&d,sizeof d,0),d);vr::VRActiveActionSet_t invalid{};invalid.ulActionSet=UINT64_MAX;output(in->UpdateActionState(&invalid,sizeof invalid,1),d);drain();if(enabled)CHECK(events.size()==before);
 uint64_t gen=enabled?last(KLVR_FIRE_TRACE_EVALUATION).config_generation:0;CHECK(in->SetActionManifestPath(argv[3])==0);tick();query(0);
#ifdef TRACE_NEW
 if(enabled){klvr_fire_trace_config c;CHECK(klvr_input_fire_trace_config(&c));CHECK(c.generation>gen && c.binding_total>KLVR_FIRE_TRACE_BINDINGS && c.binding_count==KLVR_FIRE_TRACE_BINDINGS && c.flags&KLVR_FIRE_TRACE_CONFIG_TRUNCATED);CHECK(last(KLVR_FIRE_TRACE_EVALUATION).config_generation==c.generation);CHECK(c.gamepad_any_known);}
#endif
 // Runtime token change is recorded independently of binding generation.
 uint32_t token=enabled?last(KLVR_FIRE_TRACE_EVALUATION).data.evaluation.runtime_token:0;vr::VR_ShutdownInternal();vr::VR_InitInternal2(&error,vr::VRApplication_Scene,nullptr);tick();query(0);if(enabled)CHECK(last(KLVR_FIRE_TRACE_EVALUATION).data.evaluation.runtime_token!=token);
 stop();std::fprintf(stderr,"%d native capture checks; %d failures; %d parity rows.\n",checks,failures,row);return failures?1:0;
}
