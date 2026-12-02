#include "klvr_fire_trace.h"
#include <atomic>
#include <thread>
#include <vector>
#include <cstdio>
#include <cstdlib>
#include <set>
static int checks;
#define CHECK(x) do{++checks;if(!(x)){std::fprintf(stderr,"line%d %s\n",__LINE__,#x);std::abort();}}while(0)
static std::atomic<int> paused{0},resume{0};
static void before_lease() {paused.store(1);while(!resume.load())std::this_thread::yield();}
static void drain(uint64_t e) {klvr_fire_trace_event v;while(klvr_fire_trace_read(e,&v)){} }
static klvr_fire_trace_status status(uint64_t e) {klvr_fire_trace_status s;CHECK(klvr_fire_trace_get_status(e,&s));return s;}
int main() {
 CHECK(!klvr_fire_trace_reserve(0).epoch);uint64_t e=0,e2=0;CHECK(klvr_fire_trace_arm(&e));CHECK(e);CHECK(!klvr_fire_trace_arm(&e2));
 klvr_fire_trace_event out{},v{};v.kind=KLVR_FIRE_TRACE_QUERY;
 auto t=klvr_fire_trace_reserve(e);CHECK(t.epoch==e && t.id==1);CHECK(klvr_fire_trace_stop(e));
 auto s=status(e);CHECK(!s.active && !s.quiescent && !s.drained && !s.closed && s.inflight==1);
 CHECK(!klvr_fire_trace_close(e));CHECK(!klvr_fire_trace_arm(&e2));klvr_fire_trace_finish(t,&v);
 s=status(e);CHECK(s.quiescent && !s.drained && s.accepted==1 && s.queued==1);
 CHECK(!klvr_fire_trace_read(e+1,&out));CHECK(klvr_fire_trace_read(e,&out));CHECK(out.epoch==e && out.id==1 && out.schema==1 && out.bytes==sizeof out && out.flags&KLVR_FIRE_TRACE_NO_COMPLETE_IDENTITY);
 CHECK(status(e).drained);CHECK(klvr_fire_trace_close(e));CHECK(status(e).closed);
 // A thread that read old active before lease cannot join a later capture.
 CHECK(klvr_fire_trace_arm(&e));klvr_fire_trace_test_before_lease(before_lease);
 klvr_fire_trace_ticket delayed{};std::thread slow([&]{delayed=klvr_fire_trace_reserve(0);});
 while(!paused.load())std::this_thread::yield();CHECK(klvr_fire_trace_stop(e));CHECK(status(e).quiescent);CHECK(klvr_fire_trace_close(e));CHECK(klvr_fire_trace_arm(&e2));
 resume.store(1);slow.join();klvr_fire_trace_test_before_lease(nullptr);CHECK(!delayed.epoch);CHECK(!status(e2).reserved && !status(e2).inflight);
 CHECK(!klvr_fire_trace_stop(e));CHECK(!klvr_fire_trace_close(e));CHECK(!klvr_fire_trace_read(e,&out));
 // The producer never waits behind the consumer or a full queue.
 t=klvr_fire_trace_reserve(e2);klvr_fire_trace_test_hold_queue(1);klvr_fire_trace_finish(t,&v);klvr_fire_trace_test_hold_queue(0);CHECK(status(e2).dropped==0 && status(e2).accepted==1);
 for(unsigned i=0;i<KLVR_FIRE_TRACE_CAPACITY+3;i++){t=klvr_fire_trace_reserve(e2);klvr_fire_trace_finish(t,&v);}
 s=status(e2);CHECK(s.queued==KLVR_FIRE_TRACE_CAPACITY && s.dropped==4 && !s.inflight);
 klvr_fire_trace_config config{};config.schema=1;config.bytes=sizeof config;config.flags=KLVR_FIRE_TRACE_NO_COMPLETE_IDENTITY;
 CHECK(!klvr_fire_trace_append_config(0,&config));CHECK(!klvr_fire_trace_append_config(e,&config));
 CHECK(klvr_fire_trace_append_config(e2,&config));CHECK(status(e2).dropped==5); // config loss cannot be silently called complete
 CHECK(klvr_fire_trace_stop(e2));drain(e2);CHECK(klvr_fire_trace_close(e2));
 // IDs assigned at reserve, not arrival: reversed enqueue remains explicit.
 CHECK(klvr_fire_trace_arm(&e));auto a=klvr_fire_trace_reserve(e),b=klvr_fire_trace_reserve(e);
 klvr_fire_trace_finish(b,&v);klvr_fire_trace_finish(a,&v);CHECK(klvr_fire_trace_read(e,&out) && out.id==2);CHECK(klvr_fire_trace_read(e,&out) && out.id==1);
 CHECK(klvr_fire_trace_stop(e));CHECK(klvr_fire_trace_close(e));
 // Actual bounded MPSC ring; contention can drop but cannot corrupt/alias IDs.
 CHECK(klvr_fire_trace_arm(&e));std::atomic<int> done{0};std::vector<std::thread> producers;
 for(int i=0;i<8;i++)producers.emplace_back([&,i]{for(int j=0;j<4000;j++){auto x=klvr_fire_trace_reserve(e);klvr_fire_trace_event ev{};ev.kind=KLVR_FIRE_TRACE_QUERY;ev.data.query.retained_origin=(uint64_t)i;ev.data.query.restrict_to=(uint64_t)i;klvr_fire_trace_finish(x,&ev);}done.fetch_add(1);});
 std::set<uint64_t> ids;while(done.load()!=8){if(klvr_fire_trace_read(e,&out)){CHECK(out.epoch==e && out.data.query.retained_origin==out.data.query.restrict_to);CHECK(ids.insert(out.id).second);}else std::this_thread::yield();}
 for(auto &thread:producers)thread.join();CHECK(klvr_fire_trace_stop(e));while(klvr_fire_trace_read(e,&out))CHECK(ids.insert(out.id).second);
 s=status(e);CHECK(s.quiescent && s.drained && !s.counter_limit);CHECK(s.reserved+s.reservation_dropped==32000 && s.accepted+s.dropped==32000 && s.accepted==ids.size());CHECK(klvr_fire_trace_close(e));
 CHECK(klvr_fire_trace_arm(&e));klvr_fire_trace_test_seed_counter(KLVR_FIRE_TRACE_MAX_RECORDS-1);t=klvr_fire_trace_reserve(e);CHECK(t.id==KLVR_FIRE_TRACE_MAX_RECORDS);klvr_fire_trace_finish(t,&v);CHECK(!klvr_fire_trace_reserve(e).epoch);CHECK(status(e).counter_limit && !status(e).active);drain(e);CHECK(klvr_fire_trace_close(e));
 CHECK(klvr_fire_trace_arm(&e));klvr_fire_trace_test_seed_counter(UINT64_MAX);CHECK(!klvr_fire_trace_reserve(e).epoch);CHECK(status(e).reserved==UINT64_MAX && status(e).counter_limit);CHECK(klvr_fire_trace_close(e));
 klvr_fire_trace_test_seed_epoch(UINT64_MAX);CHECK(!klvr_fire_trace_arm(&e));
 std::printf("%d queue checks; 32000 concurrent reservations; no game/device.\n",checks);
}
