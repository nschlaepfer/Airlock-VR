local spacePath,gameplayPath=assert(arg[1]),assert(arg[2])
local checks=0
local function check(ok,why) checks=checks+1;assert(ok,why) end
local now=1
local function advance() now=now+0.1;TestClock(now) end
local callbacks,timers={},{}
local unavailable=false
local literal=1
local anchor={}
anchor.GetAbsOrigin=function() return {x=100,y=200,z=300} end
anchor.GetForwardVector=function() return {x=1,y=0,z=0} end
anchor.GetRightVector=function() return {x=0,y=-1,z=0} end
anchor.GetUpVector=function() return {x=0,y=0,z=1} end
local avatar={GetVRHand=function(_,index)
  return {GetHandID=function()return index end,GetLiteralHandType=function()return index==0 and literal or 0 end}
end}
local player={GetHMDAnchor=function()return not unavailable and anchor or nil end,GetHMDAvatar=function()return avatar end}
Entities={GetLocalPlayer=function()return player end,First=function()return {SetThink=function(_,cb)timers[#timers+1]=cb end}end}
IsValidEntity=function(e)return e~=nil end
IsServer=function()return true end
ListenToGameEvent=function(name,callback)callbacks[name]=callback;return 1 end
Msg=function()end
KLHandGameplay=function()return true end
assert(loadfile(spacePath))();assert(loadfile(gameplayPath))()
local helper=_kl_hand_space_feedback
check(helper.token~=nil,"source activated through existing lifecycle")
check(not TestRead(),"activation does not invent game geometry")
advance();check(timers[#timers]()==0.1,"existing heartbeat schedules publication")
local valid,epoch,revision,sequence,x,hand=TestRead()
check(valid and x==100 and hand==1,"actual Lua/native boundary publishes rigid game space")
check(not KLGameSpace(4,epoch),"unknown operation refused")
check(KLGameSpace(1,epoch),"malformed geometry invalidates current frame")
check(not TestRead(),"wrong argument count cannot keep prior pose alive")
advance();timers[#timers]();valid,epoch,revision=TestRead();check(valid,"next real sample recovers")
unavailable=true;advance();timers[#timers]();check(not TestRead(),"missing game anchor releases registration")
unavailable=false;advance();timers[#timers]();local recovered,_,nextRevision=TestRead()
check(recovered and nextRevision>revision,"anchor recovery uses a new revision")
literal=0;advance();timers[#timers]();check(not TestRead(),"inconsistent physical hand mapping rejected")
literal=1;advance();timers[#timers]();check(TestRead(),"valid hand mapping recovers")
for _,event in ipairs({"map_transition","player_death","player_disconnect"}) do
  local old=timers[#timers]
  advance();callbacks[event]();check(not TestRead(),event.." invalidates native registration")
  check(old()==nil,event.." old heartbeat ends")
  advance();callbacks.player_activate();check(not TestRead(),"reactivation awaits actual anchor")
  check(old()==nil,"old callback cannot publish into new activation")
  advance();timers[#timers]();check(TestRead(),"new world publishes normally")
end
local old=timers[#timers]
advance();TestRebind();assert(loadfile(spacePath))();assert(loadfile(gameplayPath))()
check(old()==nil,"VM rebind fences old heartbeat")
check(not TestRead(),"rebind cannot inherit prior world geometry")
advance();timers[#timers]();check(TestRead(),"rebound source publishes")
local original=anchor.GetAbsOrigin
anchor.GetAbsOrigin=function() helper.activate();return original() end
advance();timers[#timers]();check(helper.token~=nil and not TestRead(),"reentrant activation discards the old sample without erasing the new token")
anchor.GetAbsOrigin=original
advance();timers[#timers]();check(TestRead(),"new token survives reentrant old sampling")
now=now+0.5;TestClock(now);check(not TestRead(),"paused engine expires registration")
advance();timers[#timers]();check(TestRead(),"fresh engine callback recovers expired feed")
local normalFirst=Entities.First
local nested=false
Entities.First=function()return {SetThink=function(_,cb)
  if not nested then nested=true;callbacks.player_activate();error("old scheduler failed after newer activation") end
  timers[#timers+1]=cb
end}end
advance();callbacks.player_activate()
check(helper.token~=nil and _kl_hand_gameplay_feedback.active,"old failed timer setup cannot stop the newer activation")
Entities.First=normalFirst
advance();check(timers[#timers]()==0.1 and TestRead(),"newer heartbeat survives a reentrant older setup failure")
now=0.1;TestClock(now);timers[#timers]()
check(helper.token==nil,"backwards observation cannot retain its old token")
advance();timers[#timers]();check(helper.token~=nil and not TestRead(),"clock recovery activates a fresh empty world")
advance();timers[#timers]();check(TestRead(),"next fresh anchor completes clock recovery")
helper.stop();advance();helper.sample()
check(helper.token==nil and not TestRead(),"explicitly stopped helper cannot auto-reactivate")
print(checks.." actual Lua bridge/lifecycle checks passed; engine scheduling simulated.")
