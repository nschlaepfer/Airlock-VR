-- Real native transport plus the shipped listener; engine event/think delivery
-- is simulated. This does not establish that Alyx invokes the injected chunk.
local path, library = assert(arg[1]), assert(arg[2])
local ffi=require('ffi')
ffi.cdef[[
typedef struct {uint64_t source,generation,sequence;double heartbeat_time,event_time;int32_t event;} kl_hand_gameplay_frame;
uint64_t kl_hand_gameplay_new_source(void);
int kl_hand_gameplay_publish(uint64_t,int,double);
int kl_hand_gameplay_read(double,kl_hand_gameplay_frame*);
]]
local native=ffi.load(library)
local now, checks, failures=1,0,0
local callbacks,timers={},{}
local source=native.kl_hand_gameplay_new_source()
local function check(ok,why)
 checks=checks+1
 if not ok then failures=failures+1;print('FAIL: '..why) end
end
KLHandGameplay=function(...)
 check(select('#',...)==1,'only event code crosses native boundary')
 return native.kl_hand_gameplay_publish(source,(...),now)==1
end
IsServer=function()return true end
ListenToGameEvent=function(name,cb)callbacks[name]=cb;return #timers+1 end
Entities={First=function()return {SetThink=function(_,cb,name,delay)
 assert(name=='kl_hand_gameplay_feedback' and delay==0.1);timers[#timers+1]=cb
end}end}
Msg=function()end
local function read()
 local f=ffi.new('kl_hand_gameplay_frame[1]');local ok=native.kl_hand_gameplay_read(now,f)==1
 return ok,tonumber(f[0].event)
end
local function fire(name)
 -- This payload cannot even be read; event fields remain in the game.
 local payload=setmetatable({},{__index=function()error('payload accessed')end})
 if callbacks[name] then callbacks[name](payload) end
end
assert(loadfile(path))()
for _,event in ipairs({'map_transition','player_death','player_disconnect'}) do
 now=now+0.01;fire('player_activate');fire('player_pistol_clip_inserted')
 local valid,code=read();check(valid and code==2,'magazine event reaches actual transport')
 local old=timers[#timers]
 now=now+0.01;fire(event)
 valid,code=read();check(not valid or code==0,event..' immediately clears the old reload cue')
 now=now+0.01;fire('player_pistol_chambered_round')
 valid,code=read();check(not valid or code==0,event..' prevents inactive weapon callbacks')
 check(old()==nil,event..' terminates prior heartbeat')
 now=now+0.01;fire('player_activate')
 check(timers[#timers]()==0.1,'activation restores a current heartbeat')
 check(old()==nil,'a prior heartbeat cannot renew the new activation')
 fire('player_pistol_chambered_round');valid,code=read();check(valid and code==3,'fresh weapon event works after reactivation')
end
for _,event in ipairs({'player_spawn','game_newmap','primary_hand_changed'}) do
 now=now+0.01;fire('player_pistol_clip_inserted')
 local valid,code=read();check(valid and code==2,'new reload cue starts')
 now=now+0.01;fire(event);valid,code=read()
 check(valid and code==0,event..' clears old weapon feedback')
 now=now+0.01;fire('player_pistol_empty_chamber');valid,code=read()
 check(valid and code==4,event..' permits subsequent real weapon feedback')
end
local old=timers[#timers]
source=native.kl_hand_gameplay_new_source();now=now+0.01
assert(loadfile(path))()
check(old()==nil,'source rebinding cancels an old scheduled callback')
fire('player_pistol_chambered_round')
local valid,code=read();check(valid and code==3,'new source receives events without reinstalling listeners')
print(checks..' Lua/native lifecycle checks; '..failures..' failures. Simulated engine delivery.')
if failures>0 then os.exit(1)end
