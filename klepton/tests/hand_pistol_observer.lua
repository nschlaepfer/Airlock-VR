-- Actual observer chunk, simulated VScript delivery. No engine/game execution.
local path=assert(arg[1])
local checks=0
local function check(ok,why) checks=checks+1;assert(ok,why) end
local function setup()
  local f={now=100,logs={},timers={},callbacks={},registrations={},slides={},queries=0,fail={},validations=0}
  local env=setmetatable({},{__index=_G});env._G=env
  env.IsServer=function() return true end
  env.Time=function() return f.now end
  env.Msg=function(s) check(not s:find('PRIVATE',1,true),'no payload, entity text or exception leak');f.logs[#f.logs+1]=s end
  env.IsValidEntity=function(e) f.validations=f.validations+1;return e.valid==true end
  local world={valid=true,SetThink=function(_,cb,name,delay)
    check(name=='kl_hand_pistol_observer' and delay==0.1,'isolated named timer');f.timers[#f.timers+1]=cb
  end}
  env.Entities={First=function() return world end,FindByClassname=function(_,previous,class)
    f.queries=f.queries+1;local seen=previous==nil
    for _,e in ipairs(f.slides) do
      if e.class==class then
        if seen then return e end
        if previous==e then seen=true end
      end
    end
  end}
  env.ListenToGameEvent=function(name,cb)
    f.registrations[name]=(f.registrations[name] or 0)+1
    f.callbacks[name]=f.callbacks[name] or {};table.insert(f.callbacks[name],cb)
    if f.fail[name] then f.fail[name]=nil;return nil end -- retained callback, uncertain registration
    return 0
  end
  local function forbidden() error('unexpected game mutation',0) end
  env.SendToConsole=forbidden;env.EntFireByHandle=forbidden;env.RedirectOutput=forbidden
  function f.load() local chunk=assert(loadfile(path));setfenv(chunk,env);chunk() end
  function f.fire(name) for _,cb in ipairs(f.callbacks[name] or {}) do cb({PRIVATE='PRIVATE'}) end end
  function f.tick(dt) f.now=f.now+dt;return f.timers[#f.timers]() end
  function f.entity(class,cycle)
    local e={valid=true,class=class,cycle=cycle,GetClassname=function(self)return self.class end,
      GetCycle=function(self)return self.cycle end,GetName=forbidden,GetAbsOrigin=forbidden,RedirectOutput=forbidden,SetCycle=forbidden}
    f.slides[#f.slides+1]=e;return e
  end
  function f.last()return f.logs[#f.logs] or '' end
  f.env=env;f.world=world;return f
end
do
  local f=setup();f.env.IsServer=function()return false end;f.load()
  check(#f.timers==0 and next(f.registrations)==nil,'client VM remains untouched')
end
do
  local f=setup();local e=f.entity('hlvr_slide_interactable',0.8);f.load()
  f.tick(0.1);check(f.queries==0 and #f.logs==0,'idle timer never scans entities')
  f.fire('player_pistol_clip_inserted');check(f.last():find('status=unique_world cycle=0.8',1,true),'unique world cycle sampled on insertion')
  local logs=#f.logs;f.tick(0.1);check(#f.logs==logs,'unchanged cycle not spammed')
  e.cycle=0.95;f.tick(0.1);check(f.last():find('cycle=0.95',1,true),'changed cycle sampled')
  check(f.queries<=12,'bounded enumeration for three samples')
  f.tick(31);local queries=f.queries;f.tick(0.1);check(f.queries==queries,'window expires without scans')
  f.fire('two_hand_pistol_grab_start');check(f.queries>queries,'support event opens another observation window')
  f.load();for _,n in pairs(f.registrations) do check(n==1,'reload retains successful listeners') end
  logs=#f.logs;f.fire('player_pistol_clip_inserted');check(#f.logs==logs+1,'reloaded handler delivers once')
  local old=f.timers[1];queries=f.queries;check(old()==nil and f.queries==queries,'retired timer does not sample')
  f.fire('map_transition');local timer=f.timers[#f.timers];queries=f.queries
  check(timer()==nil and f.queries==queries,'transition stops sampling');logs=#f.logs;f.fire('player_pistol_clip_inserted');check(#f.logs==logs,'inactive events do not sample')
  f.fire('player_activate');f.fire('player_pistol_clip_inserted');check(#f.logs==logs+1,'new activation can observe again')
end
for _,case in ipairs({'absent','multiple','invalid','wrong_class','throw','nan','infinite','negative','large','string','repeated'}) do
  local f=setup();local e=f.entity('hlvr_slide_interactable',0.5)
  local expected='unavailable'
  if case=='absent' then f.slides={};expected='absent'
  elseif case=='multiple' then f.entity('hlvr_generic_pistol_slide_interactable',0.6);expected='ambiguous'
  elseif case=='invalid' then e.valid=false
  elseif case=='wrong_class' then e.GetClassname=function() return 'PRIVATE' end
  elseif case=='throw' then e.GetCycle=function()error('PRIVATE')end
  elseif case=='nan' then e.cycle=0/0
  elseif case=='infinite' then e.cycle=math.huge
  elseif case=='negative' then e.cycle=-0.1
  elseif case=='large' then e.cycle=1.1
  elseif case=='string' then e.cycle='PRIVATE'
  elseif case=='repeated' then f.env.Entities.FindByClassname=function() f.queries=f.queries+1;return e end end
  f.load();f.fire('player_pistol_clip_inserted')
  check(f.last():find('status='..expected..' cycle=unknown',1,true),case..' remains unknown')
  check(f.queries<=4,'query count bounded on '..case)
end
for _,cycle in ipairs({0,1}) do
  local f=setup();f.entity('hlvr_generic_pistol_slide_interactable',cycle);f.load();f.fire('player_pistol_clip_inserted')
  check(f.last():find('status=unique_world cycle='..cycle,1,true),'cycle endpoint retained')
end
do
  local f=setup();f.fail.player_pistol_clip_inserted=true;f.entity('hlvr_slide_interactable',0.9);f.load()
  f.fire('player_pistol_clip_inserted');check(#f.logs==0,'unacknowledged listener is inactive')
  f.tick(1);f.fire('player_pistol_clip_inserted');check(#f.logs==1,'retry shadows retained unacknowledged callback')
  check(f.registrations.player_pistol_clip_inserted==2,'missing registration retried')
  for name,n in pairs(f.registrations) do if name~='player_pistol_clip_inserted' then check(n==1,'other listeners not duplicated')end end
end
do
  local f=setup();f.entity('hlvr_slide_interactable',0.5);f.load();f.fire('player_pistol_clip_inserted')
  f.tick(-1);local q=f.queries;f.tick(2);check(q==f.queries,'clock reversal invalidates pending window')
  f.env.Time=function()return 0/0 end;f.fire('player_pistol_clip_inserted');check(f.last():find('clock_unavailable',1,true),'bad clock explicitly unknown')
  check(q==f.queries,'bad clock cannot query entities')
end
do
  local f=setup();local e=f.entity('hlvr_slide_interactable',0.5);f.load()
  e.GetCycle=function()f.fire('map_transition');return 0.9 end
  f.fire('player_pistol_clip_inserted');check(#f.logs==0 and f.env._kl_hand_pistol_observer.deadline==nil,'retired world cannot publish or renew its window')
end
do
  local f=setup();f.entity('hlvr_slide_interactable',0.5);f.load()
  for _=1,300 do f.fire('player_pistol_clip_inserted') end
  check(#f.logs==129 and f.last()=='KLPISTOL limited=1\n','128 observations plus one explicit limit notice')
  local q=f.queries;check(f.tick(0.1)==nil and q==f.queries,'budget exhaustion stops timer work')
  f.load();check(#f.logs==129,'reload cannot reset the VM output budget')
end
for _,event in ipairs({'weapon_switch','player_eject_clip','player_shoot_weapon','primary_hand_changed'}) do
  local f=setup();local e=f.entity('hlvr_slide_interactable',0.8);f.load()
  f.fire('player_pistol_clip_inserted');local q=f.queries
  f.fire(event);check(f.last():find('event='..event..' status=window_cleared cycle=unknown',1,true),event..' explicitly closes observation')
  e.cycle=0.2;check(f.tick(0.1)==0.1 and f.queries==q,event..' cancels scans but keeps listener timer alive')
  f.fire('player_pistol_clip_inserted');check(f.queries>q,event..' permits a new independent insertion window')
  e.GetCycle=function()f.fire(event);return 0.9 end
  q=f.queries;local logs=#f.logs;f.fire('two_hand_pistol_grab_start')
  check(f.queries>q and #f.logs==logs+1 and f.last():find('window_cleared',1,true),event..' during a sample suppresses stale cycle')
  q=f.queries;f.tick(0.1);check(f.queries==q and f.env._kl_hand_pistol_observer.deadline==nil,event..' during sample cannot renew window')
  e.GetCycle=function()return 0.8 end
  local normal_time=f.env.Time
  f.env.Time=function()f.env.Time=normal_time;f.fire(event);return f.now end
  q=f.queries;f.fire('player_pistol_clip_inserted')
  check(f.queries==q and f.env._kl_hand_pistol_observer.deadline==nil,event..' inside clock cannot reopen an earlier insertion')
end
for _,event in ipairs({'weapon_switch','player_eject_clip','player_shoot_weapon','primary_hand_changed'}) do
  local f=setup();f.fail[event]=true;f.entity('hlvr_slide_interactable',0.5);f.load()
  f.fire('player_pistol_clip_inserted');check(f.queries==0 and #f.logs==0,'missing '..event..' listener prevents unbounded observation')
  f.tick(1);f.fire('player_pistol_clip_inserted');local q=f.queries
  check(q>0,'confirmed '..event..' retry permits observations')
  local logs=#f.logs;f.fire(event)
  check(#f.logs==logs+1,'retained unacknowledged '..event..' callback cannot double-close')
  f.tick(0.1);check(f.queries==q,'recovered '..event..' listener closes window')
end
do
  local f=setup();f.entity('hlvr_slide_interactable',0.5);f.load();f.env.Msg=function()error('PRIVATE')end
  check(pcall(function()f.fire('player_pistol_clip_inserted');f.tick(0.1)end),'optional logger failure cannot escape callbacks')
end
print(checks..' pistol observer checks passed; mocked VScript delivery, no Alyx/headset execution.')
