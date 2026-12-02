local path=assert(arg[1])
local callbacks, sent, count, scheduled = {}, {}, 0, nil
KLHandGameplay=function(code) sent[#sent+1]=code;return true end
IsServer=function() return false end
ListenToGameEvent=function(name,callback) count=count+1;callbacks[name]=callback;return count end
Entities={First=function()return {SetThink=function(_,callback,name,delay)
  assert(name=="kl_hand_gameplay_feedback" and delay==0.1);scheduled=callback
end}end}
Msg=function(s) assert(not s:find("private",1,true)) end
assert(loadfile(path))();assert(count==0 and #sent==0) -- Client cannot publish server context.
IsServer=function() return true end
assert(loadfile(path))();assert(count==15 and sent[1]==0 and scheduled)
callbacks.player_pistol_clip_inserted({userid=123,item="private-item"});assert(sent[#sent]==2)
callbacks.player_pistol_chambered_round({});assert(sent[#sent]==3)
callbacks.player_pistol_empty_chamber({});assert(sent[#sent]==4)
callbacks.two_hand_pistol_grab_start({});assert(sent[#sent]==6)
callbacks.two_hand_pistol_grab_end({});assert(sent[#sent]==7)
callbacks.player_eject_clip({});assert(sent[#sent]==5)
callbacks.weapon_switch({});assert(sent[#sent]==5)
assert(scheduled()==0.1 and sent[#sent]==1)
local before=count
assert(loadfile(path))();assert(count==before and sent[#sent]==0) -- Reload rebinds, no duplicate listeners.
local current=_G._kl_hand_gameplay_feedback
KLHandGameplay=function()return false end
assert(loadfile(path))();assert(current.active==false and scheduled()==nil)
_G._kl_hand_gameplay_feedback=nil
KLHandGameplay=function(code) sent[#sent+1]=code;return true end
ListenToGameEvent=function()error("private listener error")end
local n=#sent
assert(loadfile(path))();assert(#sent==n) -- Partial installation cannot activate feedback.
print("Lua gameplay feedback contract passed: server-only, scoped callbacks, rebinding, failure and payload privacy.")
