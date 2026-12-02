-- Actual native additive context plus shipped listener; server event delivery
-- and heartbeat scheduling are controlled fixtures. No game/entity mutation.
local script,library=assert(arg[1]),assert(arg[2])
local ffi=require('ffi')
ffi.cdef[[
typedef struct {uint64_t source,generation,sequence;double heartbeat_time,event_time;int32_t event;} kl_hand_gameplay_frame;
typedef struct {uint64_t sequence;double time;} kl_hand_gameplay_event_stamp;
typedef struct {uint32_t schema,bytes;uint64_t source,generation,sequence;double heartbeat_time,heartbeat_age,read_time;uint32_t present_events;int32_t grab_state;kl_hand_gameplay_event_stamp magazine_inserted,round_chambered,chamber_empty,grab_started,grab_ended;} kl_hand_gameplay_context;
uint64_t kl_hand_gameplay_new_source(void);int kl_hand_gameplay_publish(uint64_t,int,double);
int kl_hand_gameplay_read(double,kl_hand_gameplay_frame*);int kl_hand_gameplay_context_read(double,kl_hand_gameplay_context*);
]]
local native=ffi.load(library)
local now,checks=1,0
local callbacks,timers,registrations={}, {}, {}
local source=native.kl_hand_gameplay_new_source()
local function check(ok,why)checks=checks+1;assert(ok,why)end
local function bridge(owner)return function(...)
 check(select('#',...)==1,'only event code crosses bridge')
 return native.kl_hand_gameplay_publish(owner,(...),now)==1
end end
KLHandGameplay=bridge(source);IsServer=function()return true end;Msg=function()end
ListenToGameEvent=function(name,cb)
 registrations[name]=(registrations[name] or 0)+1
 callbacks[name]=callbacks[name] or {};callbacks[name][#callbacks[name]+1]=cb
 return 0
end
Entities={First=function()return {SetThink=function(_,cb,name,delay)
 check(name=='kl_hand_gameplay_feedback' and delay==0.1,'existing heartbeat scheduling retained');timers[#timers+1]=cb
end}end}
local function fire(name)
 local payload=setmetatable({},{__index=function()error('event payload must not be read')end})
 for _,cb in ipairs(callbacks[name] or {})do cb(payload)end
end
local function context()
 local f=ffi.new('kl_hand_gameplay_context[1]');check(native.kl_hand_gameplay_context_read(now,f)==1,'fresh native context available');return f[0]
end
local function old()
 local f=ffi.new('kl_hand_gameplay_frame[1]');check(native.kl_hand_gameplay_read(now,f)==1,'legacy feedback still readable');return f[0]
end
assert(loadfile(script))()
local count=0;for _ in pairs(registrations)do count=count+1 end;check(count==15,'two additive listeners registered')
now=1.01;fire('player_pistol_clip_inserted');local inserted=context().magazine_inserted;local legacy=old()
for _,event in ipairs({'two_hand_pistol_grab_start','two_hand_pistol_grab_end','two_hand_pistol_grab_start','two_hand_pistol_grab_start'})do
 now=now+0.01;fire(event);local c=context();local f=old()
 check(c.magazine_inserted.sequence==inserted.sequence and c.magazine_inserted.time==inserted.time,'grab sequence preserves insertion history')
 check(f.event==legacy.event and f.sequence==legacy.sequence and f.event_time==legacy.event_time and f.generation==legacy.generation,'new callback cannot manufacture legacy HUD cue')
end
local c=context();check(c.grab_state==1 and c.grab_started.sequence>c.grab_ended.sequence,'duplicate start remains latest observed phase, not invented cycle')
local last_sequence=c.sequence;local prior_timer=timers[#timers]
assert(loadfile(script))();for _,n in pairs(registrations)do check(n==1,'reload retains successful listener IDs')end
check(prior_timer()==nil,'old heartbeat cannot renew reload epoch')
c=context();check(c.present_events==0 and c.sequence==last_sequence,'activation clears history but preserves monotonic event sequence')
now=now+0.01;fire('two_hand_pistol_grab_end');c=context()
check(c.sequence==last_sequence+1 and c.grab_state==2 and c.grab_started.sequence==0,'end after epoch does not fabricate a matching start')
for _,event in ipairs({'weapon_switch','player_eject_clip','player_shoot_weapon','primary_hand_changed'})do
 now=now+0.01;fire('player_pistol_clip_inserted');fire('two_hand_pistol_grab_start')
 local generation=context().generation;now=now+0.01;fire(event);c=context()
 check(c.present_events==0 and c.grab_state==0 and c.generation>generation,event..' clears every retained context stamp')
end
now=now+0.01;fire('player_pistol_chambered_round');fire('player_pistol_empty_chamber');c=context()
check(c.round_chambered.sequence>0 and c.chamber_empty.sequence>c.round_chambered.sequence,'chamber and empty histories independent')
now=now+0.01;fire('map_transition');local stopped=context();local timer=timers[#timers]
fire('two_hand_pistol_grab_start');check(context().sequence==stopped.sequence,'stopped listener cannot send grab events');check(timer()==nil,'stopped heartbeat ends')
local old_bridge=KLHandGameplay;source=native.kl_hand_gameplay_new_source();KLHandGameplay=bridge(source)
now=now+0.01;assert(loadfile(script))();fire('player_pistol_clip_inserted');local current=context()
check(old_bridge(6)==false and old_bridge(0)==false,'retired source cannot publish or reclaim')
check(context().source==source and context().magazine_inserted.sequence==current.magazine_inserted.sequence,'retired source preserves new context')
now=now+0.5;local absent=ffi.new('kl_hand_gameplay_context[1]');check(native.kl_hand_gameplay_context_read(now,absent)==0 and absent[0].present_events==0,'native lease expiry invalidates all context')
check(timers[#timers]()==0.1,'current heartbeat can recover lease');check(context().present_events==0,'heartbeat cannot revive old history')
print(checks..' actual Lua-listener/native-context checks passed; simulated engine callbacks only.')
