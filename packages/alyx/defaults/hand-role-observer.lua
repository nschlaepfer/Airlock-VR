-- Original read-only diagnostics; this is not a held-object authority.
-- Role interpretation checked against AlyxLib (MIT), commit
-- c9a901aad6dbcda1199c53a73a22a5c7ce48a80e, utils/common.lua:
-- vr_tip_attachment 1 is primary, 2 is secondary. No library code is imported.
-- Only fixed labels/counts leave the callback. Never log names, IDs, geometry
-- or exception text, and never let these observations change game input.
do
  local function install()
    if type(IsServer)~="function" or type(ListenToGameEvent)~="function" or type(Msg)~="function" then return end
    local ok,server=pcall(IsServer)
    if not ok or server~=true then return end
    local state=rawget(_G,"_kl_hand_role_observer")
    if not state then state={registered={},counts={}};_G._kl_hand_role_observer=state end
    local function labels(payload)
      if type(payload)~="table" then return " role=unknown inferred_hand=unknown primary_left=unknown" end
      local tip=rawget(payload,"vr_tip_attachment")
      if type(tip)~="number" or (tip~=1 and tip~=2) then return " role=unknown inferred_hand=unknown primary_left=unknown" end
      local primary=tip==1
      local role=primary and "primary" or "secondary"
      local good,left=pcall(function() return Convars:GetBool("hlvr_left_hand_primary") end)
      if not good or type(left)~="boolean" then return " role="..role.." inferred_hand=unknown primary_left=unknown" end
      return " role="..role.." inferred_hand="..((primary==left) and "left" or "right").." primary_left="..(left and "1" or "0")
    end
    for _,name in ipairs({"item_pickup","item_released"}) do
      local event=name
      if not state.registered[event] then
        state.counts[event]=state.counts[event] or 0
        local success,id=pcall(ListenToGameEvent,event,function(payload)
          local n=state.counts[event]
          if n>=65 then return end
          n=n+1;state.counts[event]=n
          if n<=64 then
            pcall(Msg,"KLHANDROLE schema=1 event="..event.." count="..n..labels(payload).."\n")
          else pcall(Msg,"KLHANDROLE limited="..event.."\n") end
        end,nil)
        if success and type(id)=="number" and id>=0 then state.registered[event]=true end
      end
    end
  end
  install()
end
