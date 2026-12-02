-- Actual native lease transport; only the engine listener/think delivery is
-- scripted. Registration failure must recover without duplicated event sends.
local path,library=assert(arg[1]),assert(arg[2])
local ffi=require('ffi')
ffi.cdef[[typedef struct {uint64_t source,generation,sequence;double heartbeat_time,event_time;int32_t event;} kl_hand_gameplay_frame;
uint64_t kl_hand_gameplay_new_source(void);int kl_hand_gameplay_publish(uint64_t,int,double);int kl_hand_gameplay_read(double,kl_hand_gameplay_frame*);]]
local native=ffi.load(library)
local names={'player_activate','player_spawn','game_newmap','map_transition','player_disconnect','player_death','player_pistol_clip_inserted','player_pistol_chambered_round','player_pistol_empty_chamber','weapon_switch','player_eject_clip','player_shoot_weapon','primary_hand_changed','two_hand_pistol_grab_start','two_hand_pistol_grab_end'}
local checks,failures,now=0,0,1
local function check(ok,why)checks=checks+1;if not ok then failures=failures+1;if failures<=15 then print('FAIL: '..why)end end end
local function setup(failed,kind)
 _G._kl_hand_gameplay_feedback=nil;now=now+1
 local f={calls={},callbacks={},sent={},timers={},fail_first_n=1}
 local source=native.kl_hand_gameplay_new_source()
 IsServer=function()return true end
 KLHandGameplay=function(...)
  check(select('#',...)==1,'only an event code crosses the native boundary')
  local code=(...);f.sent[#f.sent+1]=code
  return native.kl_hand_gameplay_publish(source,code,now)==1
 end
 Msg=function(text)check(not text:find('private',1,true),'registration errors and payloads stay private')end
 Entities={First=function()return {SetThink=function(_,cb,name,delay)
  check(name=='kl_hand_gameplay_feedback' and delay==0.1,'existing heartbeat schedule retained');f.timers[#f.timers+1]=cb
 end}end}
 ListenToGameEvent=function(name,cb)
  f.calls[name]=(f.calls[name] or 0)+1
  if (failed==true or name==failed) and f.calls[name]<=f.fail_first_n then
   if kind=='throw' then error('private registration error')end
   if kind=='nil' then return nil end
   if kind=='negative' then return -1 end
   if kind=='string' then return 'private invalid handle' end
   if kind=='fraction' then return 0.5 end
   if kind=='infinite' then return math.huge end
   -- Model an ambiguous failure where the engine retained a callback without
   -- returning a usable handle. A retry must shadow that old dispatcher.
   f.callbacks[name]=f.callbacks[name] or {};table.insert(f.callbacks[name],cb);return nil
  end
  f.callbacks[name]=f.callbacks[name] or {};table.insert(f.callbacks[name],cb)
  return 0 -- Zero is a valid numeric listener handle in the existing contract.
 end
 function f.load()now=now+0.01;local ok=pcall(assert(loadfile(path)));check(ok,'script load cannot throw');return ok end
 function f.fire(name)
  local payload=setmetatable({},{__index=function()error('private payload read')end})
  for _,cb in ipairs(f.callbacks[name] or {})do local ok=pcall(cb,payload);check(ok,'callback delivery cannot throw')end
 end
 function f.read()local value=ffi.new('kl_hand_gameplay_frame[1]');local valid=native.kl_hand_gameplay_read(now,value)==1;return valid,tonumber(value[0].event)end
 return f
end
for _,failed in ipairs(names)do for _,kind in ipairs({'throw','nil','negative','string','fraction','infinite','ambiguous'})do
 local f=setup(failed,kind);f.load();local valid=f.read()
 check(not valid and #f.sent==0,'partial listener installation cannot activate native feedback')
 if kind=='ambiguous'then f.fire(failed);check(#f.sent==0,'unacknowledged callback cannot activate or publish')end
 f.load();valid=f.read();check(valid and _G._kl_hand_gameplay_feedback.active,'reload retries missing registration and activates feedback')
 for _,name in ipairs(names)do check(f.calls[name]==(name==failed and 2 or 1),'only the failed event is registered again')end
 local count=#f.sent;f.fire('player_pistol_clip_inserted');local event;valid,event=f.read()
 check(#f.sent==count+1 and valid and event==2,'one event emits once after registration recovery')
 local old=f.timers[#f.timers];local attempts=0;for _,n in pairs(f.calls)do attempts=attempts+n end
 f.load();local after=0;for _,n in pairs(f.calls)do after=after+n end
 check(after==attempts,'successful reload cannot duplicate listeners')
 if old then check(old()==nil,'old heartbeat cannot renew the reloaded source')end
 count=#f.sent;f.fire('player_pistol_chambered_round');valid,event=f.read()
 check(#f.sent==count+1 and valid and event==3,'reloaded callbacks dispatch once through the current bridge')
end end
for _,activation in ipairs({'player_activate','player_spawn','game_newmap'})do
 local f=setup('player_pistol_clip_inserted','nil');f.load();f.fire(activation)
 local valid=f.read();check(valid and f.calls.player_pistol_clip_inserted==2,'lifecycle activation retries a failed listener')
 f.fire('player_pistol_clip_inserted');local event;valid,event=f.read();check(valid and event==2,'lifecycle recovery accepts a fresh weapon event')
end
do
 local all=setup(true,'nil');all.load();local timer=all.timers[#all.timers]
 check(type(timer)=='function','even a wholly unavailable registry can schedule an inactive retry')
 if timer then
  now=now+0.1;check(timer()==0.1,'registry recovery switches back to ordinary heartbeat')
  local valid=all.read();check(valid and _G._kl_hand_gameplay_feedback.active,'automatic retry activates only after complete registration')
  for _,name in ipairs(names)do check(all.calls[name]==2,'each initially failed registration is retried once')end
 end
 local delayed=setup('player_pistol_clip_inserted','nil');delayed.fail_first_n=5;delayed.load();timer=delayed.timers[#delayed.timers]
 check(type(timer)=='function','partial registry has a retry timer')
 if timer then
  for _,delay in ipairs({0.2,0.4,0.8,1})do
   now=now+1;check(timer()==delay,'failed registration backs off with a one-second cap')
   local valid=delayed.read();check(not valid,'failed retry cannot claim native feedback availability')
  end
  now=now+1;check(timer()==0.1,'successful delayed retry resumes the original heartbeat cadence')
  local valid=delayed.read();check(valid,'delayed successful registration becomes available')
  check(delayed.calls.player_pistol_clip_inserted==6,'only the missing listener consumes retries')
  for _,name in ipairs(names)do if name~='player_pistol_clip_inserted'then check(delayed.calls[name]==1,'successful listeners survive every retry')end end
 end
 local stopped=setup('player_pistol_clip_inserted','nil');stopped.fail_first_n=10;stopped.load();timer=stopped.timers[#stopped.timers]
 stopped.fire('map_transition');local attempts=stopped.calls.player_pistol_clip_inserted
 if timer then check(timer()==nil and stopped.calls.player_pistol_clip_inserted==attempts,'stopped world cancels queued registration retries')end
 check(#stopped.sent==0,'retry cancellation cannot activate an unavailable source')
end
do
 local stale=setup('player_pistol_clip_inserted','nil');stale.load();local timer=stale.timers[#stale.timers]
 local newer=native.kl_hand_gameplay_new_source();now=now+0.01
 check(native.kl_hand_gameplay_publish(newer,0,now)==1,'newer native source can take ownership while old registration waits')
 if timer then
  now=now+0.1;check(timer()==nil,'late registration retry stops when its native source has been replaced')
  check(not _G._kl_hand_gameplay_feedback.active,'rejected retry cannot advertise an active bridge')
 end
 local frame=ffi.new('kl_hand_gameplay_frame[1]');check(native.kl_hand_gameplay_read(now,frame)==1 and frame[0].source==newer,'old registration retry cannot reclaim the newer native source')
end
do
 local logging=setup('player_pistol_clip_inserted','nil');logging.load();local timer=logging.timers[#logging.timers]
 Msg=function()error('private logging failure')end
 if timer then
  now=now+0.1;local ok,interval=pcall(timer)
  check(ok and interval==0.1,'optional logging failure cannot terminate recovered heartbeat')
  local valid=logging.read();check(valid and _G._kl_hand_gameplay_feedback.active,'logging failure cannot disable native feedback')
 end
end
if arg[3] then
 local legacy=arg[3]
 local full=setup(nil,'nil');check(pcall(assert(loadfile(legacy))),'legacy complete fixture loads')
 local old=full.timers[#full.timers];full.load()
 local total=0;for _,n in pairs(full.calls)do total=total+n end
 check(total==13,'legacy complete state retains its existing registrations')
 local valid=full.read();check(valid and _G._kl_hand_gameplay_feedback.active,'legacy complete bridge remains available')
 local count=#full.sent;full.fire('player_pistol_clip_inserted');local event;valid,event=full.read()
 check(#full.sent==count+1 and valid and event==2,'legacy handlers still publish once')
 if old then check(old()==nil,'legacy reload still cancels the old heartbeat')end
 local partial=setup('player_pistol_clip_inserted','nil');check(pcall(assert(loadfile(legacy))),'legacy partial fixture loads');partial.load()
 total=0;for _,n in pairs(partial.calls)do total=total+n end
 check(total==13 and #partial.sent==0,'unknown legacy registrations are not duplicated while awaiting a fresh VM')
 valid=partial.read();check(not valid and not _G._kl_hand_gameplay_feedback.active,'legacy partial state remains inactive rather than claiming recovery')
end
print(checks..' Lua/native registration checks; '..failures..' failures. Engine registration/delivery is simulated.')
if failures>0 then os.exit(1)end
