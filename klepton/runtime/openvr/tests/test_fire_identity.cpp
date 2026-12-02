#include "openvr.h"
#include "klvr_platform_null.h"
#include "klvr_fire_trace.h"
#include "klvr_fire_identity.h"
#include "klvr_json.h"
#include <atomic>
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <string>
#include <thread>
#include <vector>
#include <sys/stat.h>
static int checks;
#define CHECK(x) do{++checks;if(!(x)){std::fprintf(stderr,"FAIL line%d %s\n",__LINE__,#x);std::abort();}}while(0)
static std::string hex(const uint8_t h[32]){static const char*d="0123456789abcdef";std::string s;for(int i=0;i<32;i++){s+=d[h[i]>>4];s+=d[h[i]&15];}return s;}
static std::string hash(const std::string&s){uint8_t h[32];klvr::fire_identity_hash(s.data(),s.size(),h);return hex(h);}
static void put(const std::string&p,const std::string&s){std::ofstream f(p,std::ios::binary);f.write(s.data(),s.size());CHECK(f.good());}
static std::string read(const std::string&p){std::ifstream f(p,std::ios::binary);return std::string(std::istreambuf_iterator<char>(f),{});}
static klvr_fire_trace_config config(){klvr_fire_trace_config c{};CHECK(klvr_input_fire_trace_config(&c));CHECK(c.flags&KLVR_FIRE_TRACE_NO_COMPLETE_IDENTITY);return c;}
static std::vector<klvr_fire_trace_event> drain(uint64_t e){std::vector<klvr_fire_trace_event>v;klvr_fire_trace_event row;while(klvr_fire_trace_read(e,&row)){CHECK(row.flags&KLVR_FIRE_TRACE_NO_COMPLETE_IDENTITY);v.push_back(row);}return v;}
static void close(uint64_t e){CHECK(klvr_fire_trace_stop(e));drain(e);klvr_fire_trace_status s{};CHECK(klvr_fire_trace_get_status(e,&s));CHECK(s.quiescent&&s.drained&&!s.dropped&&!s.counter_limit);CHECK(klvr_fire_trace_close(e));}
static std::atomic<uint64_t> pause_generation{0};static std::atomic<int> paused{0},proceed{0};
static void pause_hash(uint64_t gen){uint64_t zero=0;if(pause_generation.compare_exchange_strong(zero,gen)){paused=1;while(!proceed.load())std::this_thread::yield();}}
static void pause_snapshot(uint64_t){paused=1;while(!proceed.load())std::this_thread::yield();}
static void wait_pause(){auto end=std::chrono::steady_clock::now()+std::chrono::seconds(3);while(!paused.load()&&std::chrono::steady_clock::now()<end)std::this_thread::yield();CHECK(paused.load());}
static std::string rewrite_path;static uint32_t observed_pending;
static vr::IVRInput *identity_test_input;
static void create_fire_after_commit(uint64_t){CHECK(config().identity.status==KLVR_FIRE_IDENTITY_PENDING);vr::VRActionHandle_t h;CHECK(identity_test_input->GetActionHandle("/actions/weapon/in/fire",&h)==0);}
static void rewrite_after_parse(uint64_t gen){auto c=config();CHECK(c.generation==gen);observed_pending=c.identity.status;put(rewrite_path,"null");}
static const char*prefix="{\"supports_dominant_hand_setting\":true,\"action_sets\":[{\"name\":\"/actions/weapon\"},{\"name\":\"/actions/dev\"}],\"actions\":[{\"name\":\"/actions/weapon/in/fire\",\"type\":\"boolean\"},{\"name\":\"/actions/dev/in/togglemenu\",\"type\":\"boolean\"}],\"default_bindings\":";
static const char*route="{\"path\":\"/user/hand/right/input/trigger\",\"mode\":\"button\",\"parameters\":{\"click_activate_threshold\":0.75},\"inputs\":{\"click\":{\"output\":\"/actions/weapon/in/fire\"}}}";
int main(int argc,char**argv){
 if(argc==3&&!std::strcmp(argv[1],"--hash")){std::puts(hash(read(argv[2])).c_str());return 0;}
 if(argc!=2)return 2;std::string dir=argv[1];CHECK(mkdir(dir.c_str(),0700)==0);klvr_null.quiet=1;
 CHECK(hash("")=="e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855");
 CHECK(hash("abc")=="ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad");
 CHECK(hash("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq")=="248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1");
 CHECK(hash(std::string(1000000,'a'))=="cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0");
 klvr::FireIdentityRoutes declared;declared.present=1;declared.type=3;declared.set_plus_one=4;declared.supports_dominant=1;declared.hands_only=1;declared.set_name_bytes=15;std::memcpy(declared.set_name,"/actions/weapon",15);declared.total=declared.count=2;declared.routes[0]={1,2,3,4,5,6,7,8};declared.routes[1]={9,10,11,12,13,14,15,16};
 klvr_fire_runtime_identity encoded{};encoded.generation=2;klvr::fire_identity_finish(encoded,"","",declared);CHECK(hex(encoded.static_fire_routes_sha256)=="b3b416534fe78ef54909f53d131357c988afa1f4b2ad9a5550275ba2b92f1dc4");auto order=hex(encoded.static_fire_routes_sha256);std::swap(declared.routes[0],declared.routes[1]);encoded={};klvr::fire_identity_finish(encoded,"","",declared);CHECK(hex(encoded.static_fire_routes_sha256)!=order);
 // Same parser result, comments/BOM/trailing bytes preserved, missing-file behavior.
 std::string parser="\xef\xbb\xbf//comment\n{\"x\":3} ignored trailing bytes";put(dir+"/parser.json",parser);
 klvr::Json a,b;klvr::JsonSource source;std::string er1,er2;
 CHECK(klvr::Json::parse_file(dir+"/parser.json",a,er1));CHECK(klvr::Json::parse_file(dir+"/parser.json",b,er2,&source));CHECK(a["x"].num()==b["x"].num());CHECK(source.bytes==parser&&!source.read_error&&er1==er2);
 CHECK(!klvr::Json::parse_file(dir+"/missing",b,er2,&source));CHECK(source.bytes.empty());
 std::string manifest=std::string(prefix)+"[{\"controller_type\":\"oculus_touch\",\"binding_url\":\"bad.json\"},{\"controller_type\":\"frame_controller\",\"binding_url\":\"good.json\"}]}";
 std::string binding=std::string("//chosen bytes\n{\"bindings\":{\"/actions/weapon\":{\"sources\":[")+route+"]}}} trailing";
 put(dir+"/actions.json",manifest);put(dir+"/bad.json","{");put(dir+"/good.json",binding);
 unsetenv("KLVR_BINDING_FILE");unsetenv("KLVR_UNBIND");unsetenv("KLVR_CONTROLLER_TYPE");setenv("KL_ALYX_HANDS_ONLY","1",1);
 vr::EVRInitError error;vr::VR_InitInternal2(&error,vr::VRApplication_Scene,nullptr);auto*in=(vr::IVRInput*)vr::VR_GetGenericInterface(vr::IVRInput_Version,&error);CHECK(in);
 auto initial=config();CHECK(initial.identity.status==KLVR_FIRE_IDENTITY_NONE&&!initial.gamepad_any_known);
 identity_test_input=in;put(dir+"/empty-first.json","{\"default_bindings\":[]}");klvr_fire_identity_test_before_hash(create_fire_after_commit);CHECK(in->SetActionManifestPath((dir+"/empty-first.json").c_str())==0);klvr_fire_identity_test_before_hash(nullptr);auto late=config();CHECK(late.identity.status==KLVR_FIRE_IDENTITY_INCOMPLETE&&late.identity.flags&KLVR_FIRE_IDENTITY_ROUTES_UNAVAILABLE);CHECK(late.identity.flags&KLVR_FIRE_IDENTITY_MANIFEST_HASH);CHECK(!(late.identity.flags&KLVR_FIRE_IDENTITY_ROUTES_HASH));
 CHECK(in->SetActionManifestPath((dir+"/actions.json").c_str())==0);auto c=config();CHECK(c.identity.status==KLVR_FIRE_IDENTITY_READY&&c.identity.generation==c.generation);CHECK(c.identity.selection_kind==KLVR_FIRE_IDENTITY_SELECTION_DEFAULT&&c.identity.selection_ordinal==2);CHECK(hex(c.identity.manifest_sha256)==hash(manifest)&&hex(c.identity.binding_sha256)==hash(binding));CHECK(c.identity.manifest_bytes==manifest.size()&&c.identity.binding_bytes==binding.size());CHECK(c.binding_count==1&&!c.gamepad_any_known);
 auto original=c;CHECK(in->SetActionManifestPath((dir+"/bad.json").c_str())==vr::VRInputError_MismatchedActionManifest);c=config();CHECK(c.generation==original.generation&&!std::memcmp(&c.identity,&original.identity,sizeof c.identity));
 CHECK(in->SetActionManifestPath((dir+"/actions.json").c_str())==0);c=config();CHECK(c.generation>original.generation);CHECK(!std::memcmp(c.identity.static_fire_routes_sha256,original.identity.static_fire_routes_sha256,32));
 // Raw bytes differ while equivalent route declarations do not.
 put(dir+"/good.json",binding+" //new comment");CHECK(in->SetActionManifestPath((dir+"/actions.json").c_str())==0);c=config();CHECK(hex(c.identity.binding_sha256)!=hex(original.identity.binding_sha256));CHECK(!std::memcmp(c.identity.static_fire_routes_sha256,original.identity.static_fire_routes_sha256,32));put(dir+"/good.json",binding);
 // First parse-success wins even when it is null and supplies no routes.
 put(dir+"/override.json","null");setenv("KLVR_BINDING_FILE",(dir+"/override.json").c_str(),1);CHECK(in->SetActionManifestPath((dir+"/actions.json").c_str())==0);c=config();CHECK(c.binding_count==0&&c.identity.selection_kind==KLVR_FIRE_IDENTITY_SELECTION_OVERRIDE&&c.identity.selection_ordinal==1);CHECK(hex(c.identity.binding_sha256)==hash("null"));
 setenv("KLVR_BINDING_FILE",(dir+"/does-not-exist").c_str(),1);CHECK(in->SetActionManifestPath((dir+"/actions.json").c_str())==0);c=config();CHECK(c.binding_count==1&&c.identity.selection_ordinal==3);unsetenv("KLVR_BINDING_FILE");
 setenv("KLVR_UNBIND","/actions/weapon/in/fire",1);CHECK(in->SetActionManifestPath((dir+"/actions.json").c_str())==0);c=config();CHECK(!c.binding_count);CHECK(hex(c.identity.binding_sha256)==hash(binding));CHECK(hex(c.identity.static_fire_routes_sha256)!=hex(original.identity.static_fire_routes_sha256));unsetenv("KLVR_UNBIND");
 // Path mutation after parsing is not hashed; hook's getter proves g_mu released.
 rewrite_path=dir+"/good.json";klvr_fire_identity_test_before_hash(rewrite_after_parse);CHECK(in->SetActionManifestPath((dir+"/actions.json").c_str())==0);klvr_fire_identity_test_before_hash(nullptr);c=config();CHECK(observed_pending==KLVR_FIRE_IDENTITY_PENDING);CHECK(hex(c.identity.binding_sha256)==hash(binding)&&read(rewrite_path)=="null");put(rewrite_path,binding);
 // Empty binding selection is explicit, not SHA256(empty) masquerading as a file.
 std::string no_binding=std::string(prefix)+"[]}";put(dir+"/none.json",no_binding);CHECK(in->SetActionManifestPath((dir+"/none.json").c_str())==0);c=config();CHECK(c.identity.status==KLVR_FIRE_IDENTITY_READY);CHECK(c.identity.flags&KLVR_FIRE_IDENTITY_BINDING_NONE);CHECK(!(c.identity.flags&KLVR_FIRE_IDENTITY_BINDING_HASH));CHECK(c.identity.selection_kind==0&&c.identity.selection_ordinal==0);
 // A later commit/hash cannot be overwritten when an earlier hash resumes.
 paused=0;proceed=0;pause_generation=0;klvr_fire_identity_test_before_hash(pause_hash);
 std::thread older([&]{CHECK(in->SetActionManifestPath((dir+"/actions.json").c_str())==0);});wait_pause();auto pending=config();CHECK(pending.identity.status==KLVR_FIRE_IDENTITY_PENDING);
 CHECK(in->SetActionManifestPath((dir+"/none.json").c_str())==0);auto newer=config();CHECK(newer.generation>pending.generation&&newer.identity.status==KLVR_FIRE_IDENTITY_READY);proceed=1;older.join();klvr_fire_identity_test_before_hash(nullptr);c=config();CHECK(!std::memcmp(&c.identity,&newer.identity,sizeof c.identity));
 // Bounded route truncation is not a full static-route digest.
 std::string many="{\"bindings\":{\"/actions/weapon\":{\"sources\":[";for(int i=0;i<33;i++){if(i)many+=",";many+=route;}many+="]}}}";put(dir+"/good.json",many);CHECK(in->SetActionManifestPath((dir+"/actions.json").c_str())==0);c=config();CHECK(c.binding_total==33&&c.binding_count==32);CHECK(c.identity.status==KLVR_FIRE_IDENTITY_INCOMPLETE&&c.identity.flags&KLVR_FIRE_IDENTITY_ROUTES_TRUNCATED);CHECK(!(c.identity.flags&KLVR_FIRE_IDENTITY_ROUTES_HASH));put(dir+"/good.json",binding);
 CHECK(in->SetActionManifestPath((dir+"/actions.json").c_str())==0);c=config();const auto generation=c.generation;const auto route_hash=hex(c.identity.static_fire_routes_sha256);
 CHECK(in->SetDominantHand(vr::TrackedControllerRole_LeftHand)==0);c=config();CHECK(c.generation==generation&&c.dominant!=c.pending_dominant&&hex(c.identity.static_fire_routes_sha256)==route_hash);
 vr::VRActiveActionSet_t set{};in->GetActionSetHandle("/actions/weapon",&set.ulActionSet);vr::VRActionHandle_t fire;in->GetActionHandle("/actions/weapon/in/fire",&fire);for(int h=0;h<2;h++)klvr_null.ctl[h].connected=1;
 CHECK(in->UpdateActionState(&set,sizeof set,1)==0);c=config();CHECK(c.generation==generation&&c.dominant==c.pending_dominant&&hex(c.identity.static_fire_routes_sha256)==route_hash);CHECK(c.last_evaluation_reference_status==1&&!c.last_evaluation_id);
 uint64_t epoch;CHECK(klvr_fire_trace_arm(&epoch));CHECK(!klvr_input_fire_trace_snapshot(0));CHECK(!klvr_input_fire_trace_snapshot(epoch+1));auto sid=klvr_input_fire_trace_snapshot(epoch);CHECK(sid);auto events=drain(epoch);CHECK(events.size()==1&&events[0].id==sid&&events[0].data.config.last_evaluation_reference_status==1);
 CHECK(in->UpdateActionState(&set,sizeof set,1)==0);events=drain(epoch);CHECK(events.size()==1&&events[0].kind==KLVR_FIRE_TRACE_EVALUATION);uint64_t previous=events[0].id;
 // Snapshot enqueues last, but its ID/cached-evaluation cut precede later calls.
 paused=0;proceed=0;klvr_fire_identity_test_before_snapshot_finish(pause_snapshot);uint64_t ordered=0;std::thread snap([&]{ordered=klvr_input_fire_trace_snapshot(epoch);});wait_pause();
 CHECK(in->UpdateActionState(&set,sizeof set,1)==0);vr::InputDigitalActionData_t digital{};CHECK(in->GetDigitalActionData(fire,&digital,sizeof digital,999)==0);events=drain(epoch);CHECK(events.size()==2);proceed=1;snap.join();klvr_fire_identity_test_before_snapshot_finish(nullptr);auto configs=drain(epoch);CHECK(configs.size()==1&&configs[0].id==ordered&&ordered<events[0].id);CHECK(configs[0].data.config.last_evaluation_id==previous&&configs[0].data.config.last_evaluation_epoch==epoch&&configs[0].data.config.last_evaluation_reference_status==2);CHECK(events[1].data.query.evaluation_id==events[0].id);
 c=config();CHECK(c.gamepad_any_known&&!c.gamepad_any);close(epoch);CHECK(!klvr_input_fire_trace_snapshot(epoch));CHECK(klvr_fire_trace_arm(&epoch));sid=klvr_input_fire_trace_snapshot(epoch);events=drain(epoch);CHECK(sid&&events.size()==1&&events[0].data.config.last_evaluation_reference_status==1&&!events[0].data.config.last_evaluation_id);close(epoch);
 auto token=c.runtime_token;vr::VR_ShutdownInternal();vr::VR_InitInternal2(&error,vr::VRApplication_Scene,nullptr);c=config();CHECK(c.runtime_token!=token&&c.generation==generation&&c.identity.generation==generation);
 klvr_fire_identity_test_seed_generation(UINT64_MAX-1);CHECK(in->SetActionManifestPath((dir+"/actions.json").c_str())==0);c=config();CHECK(c.generation==UINT64_MAX&&c.identity.status==KLVR_FIRE_IDENTITY_EXHAUSTED&&!(c.identity.flags&KLVR_FIRE_IDENTITY_MANIFEST_HASH));CHECK(in->SetActionManifestPath((dir+"/none.json").c_str())==0);c=config();CHECK(c.identity.status==KLVR_FIRE_IDENTITY_EXHAUSTED&&c.identity.flags&KLVR_FIRE_IDENTITY_BINDING_NONE);
 std::printf("%d identity and ordered-snapshot checks passed; identity=%zu config=%zu event=%zu\n",checks,sizeof(klvr_fire_runtime_identity),sizeof(klvr_fire_trace_config),sizeof(klvr_fire_trace_event));return 0;
}
