#include "klvr_fire_trace.h"
#include <atomic>
#include <thread>
#include <vector>
#include <set>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <chrono>
#include <mutex>
static std::atomic<unsigned> checks{0};
#define CHECK(x) do {checks.fetch_add(1,std::memory_order_relaxed);if(!(x)){std::fprintf(stderr,"line%d %s\n",__LINE__,#x);std::abort();}} while(0)
#ifdef KLVR_SLOT_QUEUE_IMPLEMENTATION
extern "C" void klvr_fire_trace_test_after_slot_claim(void (*)());
extern "C" void klvr_fire_trace_test_after_accept(void (*)());
#endif
static std::atomic<bool> paused{false}, resumed{false};
[[maybe_unused]] static void pause_hook(){paused=true;while(!resumed.load())std::this_thread::yield();}
[[maybe_unused]] static void await_pause(){auto deadline=std::chrono::steady_clock::now()+std::chrono::seconds(5);while(!paused.load()){CHECK(std::chrono::steady_clock::now()<deadline);std::this_thread::yield();}}
[[maybe_unused]] static void reset_pause(){paused=false;resumed=false;}
static klvr_fire_trace_event event(uint64_t marker){
 klvr_fire_trace_event v{};v.kind=KLVR_FIRE_TRACE_QUERY;v.config_generation=marker;
 std::memset(&v.data,static_cast<unsigned char>(marker),sizeof v.data);return v;
}
static void validate(const klvr_fire_trace_event &v,uint64_t epoch){
 CHECK(v.schema==KLVR_FIRE_TRACE_SCHEMA && v.bytes==sizeof v && v.epoch==epoch && v.id);
 CHECK(v.flags==KLVR_FIRE_TRACE_NO_COMPLETE_IDENTITY && v.kind==KLVR_FIRE_TRACE_QUERY);
 auto want=event(v.config_generation);CHECK(!std::memcmp(&v.data,&want.data,sizeof v.data));
}
static klvr_fire_trace_status status(uint64_t e){klvr_fire_trace_status s{};CHECK(klvr_fire_trace_get_status(e,&s));return s;}
static std::vector<uint64_t> drain(uint64_t e){klvr_fire_trace_event v{};std::vector<uint64_t> ids;while(klvr_fire_trace_read(e,&v)){validate(v,e);ids.push_back(v.id);}return ids;}
static void finish(uint64_t e){CHECK(klvr_fire_trace_stop(e));drain(e);auto s=status(e);CHECK(s.quiescent&&s.drained&&!s.inflight&&!s.queued);CHECK(klvr_fire_trace_close(e));}
int main(){
 uint64_t e=0;[[maybe_unused]] uint64_t e2=0;[[maybe_unused]] klvr_fire_trace_event out{};auto v=event(0x31);
 CHECK(!klvr_fire_trace_reserve(0).epoch);CHECK(klvr_fire_trace_arm(&e));
 auto t=klvr_fire_trace_reserve(e);CHECK(t.id==1);klvr_fire_trace_test_hold_queue(1);
 // A nonnull event while the admin gate is deterministically held. No reader,
 // status call or producer scheduling probability is required for this witness.
 klvr_fire_trace_finish(t,&v);klvr_fire_trace_test_hold_queue(0);auto s=status(e);
 std::printf("{\"witness\":\"nonnull_finish_admin_gate_held\",\"epoch\":%llu,\"reserved\":%llu,\"accepted\":%llu,\"dropped\":%llu,\"queued\":%llu}\n",e,s.reserved,s.accepted,s.dropped,s.queued);
#ifdef KLVR_SLOT_QUEUE_IMPLEMENTATION
 CHECK(s.accepted==1&&s.dropped==0&&s.queued==1&&!s.inflight);
 CHECK(klvr_fire_trace_read(e,&out));validate(out,e);CHECK(out.id==1);finish(e);
#else
 CHECK(s.accepted==0&&s.dropped==1&&s.queued==0&&!s.inflight);finish(e);
 std::printf("%u deterministic baseline checks; original failure preserved.\n",checks.load());return 0;
#endif
#ifdef KLVR_SLOT_QUEUE_IMPLEMENTATION
 // Every slot can publish behind a held admin gate, and overflow/null remain
 // genuine recorded losses. Producer event bits are untouched except metadata.
 CHECK(klvr_fire_trace_arm(&e));klvr_fire_trace_test_hold_queue(1);
 for(unsigned i=0;i<KLVR_FIRE_TRACE_CAPACITY+3;i++){t=klvr_fire_trace_reserve(e);v=event(i);klvr_fire_trace_finish(t,&v);}
 t=klvr_fire_trace_reserve(e);klvr_fire_trace_finish(t,nullptr);
 klvr_fire_trace_test_hold_queue(0);s=status(e);CHECK(s.queued==128&&s.accepted==128&&s.dropped==4&&s.reserved==132&&!s.inflight);
 auto ids=drain(e);CHECK(ids.size()==128);for(size_t i=0;i<ids.size();i++)CHECK(ids[i]==i+1);finish(e);
 // Reuse across repeated ring wraps must preserve single producer FIFO.
 CHECK(klvr_fire_trace_arm(&e));uint64_t previous=0;
 for(int batch=0;batch<20;batch++){
  for(int i=0;i<64;i++){t=klvr_fire_trace_reserve(e);v=event(t.id);klvr_fire_trace_finish(t,&v);}
  for(int i=0;i<64;i++){CHECK(klvr_fire_trace_read(e,&out));validate(out,e);CHECK(out.id==++previous);}
 }
 s=status(e);CHECK(s.accepted==1280&&s.reserved==1280&&!s.dropped&&!s.queued);finish(e);
 // IDs are reservation identity, not global causality. A completed later ID
 // can be consumed while an earlier reservation has not published.
 CHECK(klvr_fire_trace_arm(&e));auto a=klvr_fire_trace_reserve(e),b=klvr_fire_trace_reserve(e);
 v=event(1);klvr_fire_trace_finish(b,&v);klvr_fire_trace_finish(a,&v);
 CHECK(klvr_fire_trace_read(e,&out)&&out.id==2);CHECK(klvr_fire_trace_read(e,&out)&&out.id==1);finish(e);
 CHECK(klvr_fire_trace_arm(&e));a=klvr_fire_trace_reserve(e);b=klvr_fire_trace_reserve(e);
 v=event(1);klvr_fire_trace_finish(b,&v);CHECK(klvr_fire_trace_read(e,&out)&&out.id==2);
 klvr_fire_trace_finish(a,&v);CHECK(klvr_fire_trace_read(e,&out)&&out.id==1);finish(e);
 // stop never depends on admin gate; accepted inflight finish remains valid.
 CHECK(klvr_fire_trace_arm(&e));t=klvr_fire_trace_reserve(e);klvr_fire_trace_test_hold_queue(1);
 CHECK(klvr_fire_trace_stop(e));CHECK(klvr_fire_trace_stop(e));klvr_fire_trace_finish(t,&v);
 CHECK(!klvr_fire_trace_reserve(e).epoch);klvr_fire_trace_test_hold_queue(0);
 s=status(e);CHECK(s.quiescent&&s.queued==1&&!s.drained);CHECK(!klvr_fire_trace_close(e));drain(e);CHECK(klvr_fire_trace_close(e));
 // SC lease recheck prevents a delayed old caller joining a new epoch.
 CHECK(klvr_fire_trace_arm(&e));reset_pause();klvr_fire_trace_test_before_lease(pause_hook);
 klvr_fire_trace_ticket delayed{};std::thread slow([&]{delayed=klvr_fire_trace_reserve(0);});await_pause();
 CHECK(klvr_fire_trace_stop(e));CHECK(status(e).quiescent);CHECK(klvr_fire_trace_close(e));CHECK(klvr_fire_trace_arm(&e2));
 resumed=true;slow.join();klvr_fire_trace_test_before_lease(nullptr);CHECK(!delayed.epoch);
 s=status(e2);CHECK(!s.reserved&&!s.accepted&&!s.inflight&&!s.queued);
 CHECK(!klvr_fire_trace_stop(e)&&!klvr_fire_trace_close(e)&&!klvr_fire_trace_read(e,&out));finish(e2);
 // Stop with storage WRITING, both before and after accepted increments:
 // nothing can close/reset storage; accepted-before-READY counts queued but
 // cannot produce a false drained/quiescent status.
 for(int phase=0;phase<2;phase++){
  CHECK(klvr_fire_trace_arm(&e));reset_pause();
  if(phase==0)klvr_fire_trace_test_after_slot_claim(pause_hook);else klvr_fire_trace_test_after_accept(pause_hook);
  t=klvr_fire_trace_reserve(e);std::thread writer([&]{auto ev=event(77);klvr_fire_trace_finish(t,&ev);});await_pause();
  CHECK(klvr_fire_trace_stop(e));s=status(e);CHECK(s.inflight==1&&!s.quiescent&&!s.drained&&s.accepted==static_cast<uint64_t>(phase)&&s.queued==static_cast<uint64_t>(phase));
  CHECK(!klvr_fire_trace_read(e,&out));CHECK(!klvr_fire_trace_close(e));CHECK(!klvr_fire_trace_arm(&e2));
  resumed=true;writer.join();klvr_fire_trace_test_after_slot_claim(nullptr);klvr_fire_trace_test_after_accept(nullptr);
  s=status(e);CHECK(s.quiescent&&s.accepted==1&&s.queued==1&&!s.dropped);CHECK(klvr_fire_trace_read(e,&out));validate(out,e);CHECK(klvr_fire_trace_close(e));
 }
 // Two readers plus frequent status snapshots, eight actual producers. The
 // reader/admin gate can return busy; producers never use it. Capacity and
 // bounded reserve-CAS saturation are still visible and explicitly accounted.
 CHECK(klvr_fire_trace_arm(&e));std::atomic<int> done{0};std::atomic<bool> readersStop{false};std::mutex idMutex;std::set<uint64_t> seen;
 auto take=[&]{klvr_fire_trace_event ev{};if(!klvr_fire_trace_read(e,&ev))return false;validate(ev,e);std::lock_guard<std::mutex> lock(idMutex);CHECK(seen.insert(ev.id).second);return true;};
 std::vector<std::thread> readers;for(int r=0;r<2;r++)readers.emplace_back([&]{while(!readersStop.load()){if(!take())std::this_thread::yield();}});
 std::atomic<unsigned> statusSamples{0};std::thread observer([&]{while(done.load()!=8){klvr_fire_trace_status x{};if(klvr_fire_trace_get_status(e,&x)){CHECK(x.queued<=128&&x.accepted<=x.reserved&&!x.closed&&!x.quiescent);statusSamples++;}else std::this_thread::yield();}});
 std::vector<std::thread> writers;for(int n=0;n<8;n++)writers.emplace_back([&,n]{for(int i=0;i<8000;i++){auto ticket=klvr_fire_trace_reserve(e);auto ev=event((n*8000+i)&255);klvr_fire_trace_finish(ticket,&ev);}done++;});
 for(auto &w:writers)w.join();observer.join();CHECK(klvr_fire_trace_stop(e));readersStop=true;for(auto &r:readers)r.join();while(take()){}
 s=status(e);CHECK(s.quiescent&&s.drained&&!s.counter_limit&&!s.inflight&&s.accepted==seen.size());
 CHECK(s.reserved+s.reservation_dropped==64000&&s.accepted+s.dropped==64000);
 std::printf("{\"stress_reservations\":64000,\"accepted\":%llu,\"dropped\":%llu,\"reservation_dropped\":%llu,\"read_ids\":%zu,\"status_samples\":%u}\n",s.accepted,s.dropped,s.reservation_dropped,seen.size(),statusSamples.load());CHECK(klvr_fire_trace_close(e));
 // Lifecycle-only contention: concurrent stop + reserve while admin queries
 // run, no rearm until all accepted leases finish and every queued ID drains.
 for(int round=0;round<40;round++){
  CHECK(klvr_fire_trace_arm(&e));std::atomic<bool> begin{false};std::vector<std::thread> ws;
  for(int n=0;n<4;n++)ws.emplace_back([&]{while(!begin.load())std::this_thread::yield();for(int j=0;j<40;j++){auto ticket=klvr_fire_trace_reserve(e);auto ev=event(j);klvr_fire_trace_finish(ticket,&ev);}});
  begin=true;CHECK(klvr_fire_trace_stop(e));for(auto &w:ws)w.join();
  drain(e);s=status(e);CHECK(s.quiescent&&s.drained&&s.reserved+s.reservation_dropped==s.accepted+s.dropped);CHECK(klvr_fire_trace_close(e));
 }
 CHECK(klvr_fire_trace_arm(&e));klvr_fire_trace_test_seed_counter(KLVR_FIRE_TRACE_MAX_RECORDS-1);
 t=klvr_fire_trace_reserve(e);CHECK(t.id==KLVR_FIRE_TRACE_MAX_RECORDS);v=event(99);klvr_fire_trace_finish(t,&v);
 CHECK(!klvr_fire_trace_reserve(e).epoch);s=status(e);CHECK(!s.active&&s.counter_limit&&s.reservation_dropped==1&&s.dropped==1&&s.accepted==1);drain(e);CHECK(klvr_fire_trace_close(e));
 CHECK(klvr_fire_trace_arm(&e));klvr_fire_trace_test_seed_counter(UINT64_MAX);CHECK(!klvr_fire_trace_reserve(e).epoch);s=status(e);CHECK(s.counter_limit&&s.reserved==UINT64_MAX&&s.drained);CHECK(klvr_fire_trace_close(e));
 klvr_fire_trace_test_seed_epoch(UINT64_MAX);CHECK(!klvr_fire_trace_arm(&e));
 std::printf("%u private queue checks; synthetic host-only; fixed producer scan bounded by128.\n",checks.load());
#endif
}
