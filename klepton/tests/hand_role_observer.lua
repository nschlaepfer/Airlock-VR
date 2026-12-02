local path=assert((...) or arg[1])
local checks=0
local function check(ok) checks=checks+1;assert(ok,"hand-role contract "..checks) end
local callbacks,lines,registrations,reads={}, {}, 0, 0
local left=false
IsServer=function() return true end
Msg=function(s) lines[#lines+1]=s end
ListenToGameEvent=function(name,fn) registrations=registrations+1;callbacks[name]=fn;return registrations end
Convars={GetBool=function(_,name) reads=reads+1;assert(name=="hlvr_left_hand_primary");return left end}
SendToConsole=function() error("must not mutate game") end
local function load() check(loadfile(path)~=nil);assert(loadfile(path))() end
load();check(registrations==2);load();check(registrations==2)
for _,primaryLeft in ipairs({false,true}) do
 left=primaryLeft
 for _,event in ipairs({"item_pickup","item_released"}) do
  for tip=1,2 do
   callbacks[event]({vr_tip_attachment=tip,userid=123,item_name="private-name",item="private-class",origin="private-position"})
   local expected=(tip==1)==primaryLeft and "left" or "right"
   check(lines[#lines]:find("inferred_hand="..expected,1,true)~=nil)
   check(lines[#lines]:find("role="..(tip==1 and "primary" or "secondary"),1,true)~=nil)
  end
 end
end
for _,tip in ipairs({0,3,-1,1.5,0/0,math.huge,"1","private",true,{}}) do
 local before=reads;callbacks.item_pickup({vr_tip_attachment=tip})
 check(lines[#lines]:find("role=unknown inferred_hand=unknown",1,true)~=nil);check(reads==before)
end
callbacks.item_pickup(setmetatable({},{__index=function() error("private metamethod") end}))
check(lines[#lines]:find("role=unknown",1,true)~=nil)
for _,value in ipairs({0,1,"false","true",{},math.huge}) do
 Convars.GetBool=function() return value end;callbacks.item_released({vr_tip_attachment=1})
 check(lines[#lines]:find("role=primary inferred_hand=unknown",1,true)~=nil)
end
Convars.GetBool=function() error("private convar error") end;callbacks.item_released({vr_tip_attachment=2})
check(lines[#lines]:find("role=secondary inferred_hand=unknown",1,true)~=nil)
for i=1,80 do callbacks.item_pickup({vr_tip_attachment=1}) end
check(lines[#lines]=="KLHANDROLE limited=item_pickup\n")
local count=#lines;for i=1,1000 do callbacks.item_pickup({}) end;check(#lines==count)
check(not table.concat(lines):find("private",1,true))
-- Client VMs and unavailable/throwing server APIs register nothing.
for mode=1,3 do
 _G._kl_hand_role_observer=nil
 if mode==1 then IsServer=nil elseif mode==2 then IsServer=function() return false end else IsServer=function() error("private server error") end end
 local before=registrations;load();check(registrations==before)
end
-- This file is concatenated with other app scripts. Its optional early exits
-- must return from its installer, never skip the following script chunks.
local file=assert(io.open(path,"r"));local source=file:read("*a");file:close()
for mode=1,3 do
 _G._kl_hand_role_observer=nil;_G.roleTailReached=false
 if mode==1 then IsServer=nil else IsServer=function() return mode~=2 end end
 if mode==3 then Msg=nil else Msg=function() end end
 assert(loadstring(source.."\nroleTailReached=true"))();check(roleTailReached)
end
Msg=function(s) lines[#lines+1]=s end
-- A partial registration can retry on reload without duplicating its peer.
_G._kl_hand_role_observer=nil;IsServer=function() return true end
local attempts={};ListenToGameEvent=function(name,fn)
 attempts[name]=(attempts[name] or 0)+1
 if name=="item_released" and attempts[name]==1 then return nil end
 callbacks[name]=fn;return 1
end
load();load();check(attempts.item_pickup==1 and attempts.item_released==2)
Msg=function() error("private log error") end
check(pcall(callbacks.item_released,{}))
print(checks.." hand-role diagnostic checks passed; no game or headset execution.")
