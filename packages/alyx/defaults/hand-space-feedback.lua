-- Read-only game HMD-anchor registration. The existing gameplay heartbeat owns
-- scheduling and lifecycle; this helper never adds listeners, moves an entity,
-- presses an action or infers a valid teleport destination.
do
  local bridge=KLGameSpace
  if type(bridge)~="function" or type(IsServer)~="function" then return end
  local ok,server=pcall(IsServer)
  if not ok or server~=true then return end
  local state=rawget(_G,"_kl_hand_space_feedback")
  if state and (type(state)~="table" or state.schema~=1) then return end
  if not state then state={schema=1};_G._kl_hand_space_feedback=state end
  state.bridge=bridge
  state.activate=function()
    state.desiredActive=true
    state.serial=(state.serial or 0)+1
    local serial,owner=state.serial,state.bridge
    state.token=nil
    local success,token=pcall(owner,0)
    if state.serial==serial and state.bridge==owner and success and type(token)=="number" and token>=1 and token<=9007199254740991 and token==math.floor(token) then
      state.token=token
    end
  end
  state.stop=function()
    state.desiredActive=false
    state.serial=(state.serial or 0)+1
    local token=state.token;state.token=nil
    if token then pcall(state.bridge,3,token) end
  end
  state.sample=function()
    if not state.desiredActive then return end
    local token,owner=state.token,state.bridge
    if not token then state.activate();return end
    local success,values=pcall(function()
      local player=Entities:GetLocalPlayer()
      assert(player and IsValidEntity(player))
      local anchor,avatar=player:GetHMDAnchor(),player:GetHMDAvatar()
      assert(anchor and avatar and IsValidEntity(anchor) and IsValidEntity(avatar))
      local left,right=avatar:GetVRHand(0),avatar:GetVRHand(1)
      assert(left and right and IsValidEntity(left) and IsValidEntity(right))
      local p,f,r,u=anchor:GetAbsOrigin(),anchor:GetForwardVector(),anchor:GetRightVector(),anchor:GetUpVector()
      return {f.x,-r.x,u.x,p.x,f.y,-r.y,u.y,p.y,f.z,-r.z,u.z,p.z,
              left:GetHandID(),left:GetLiteralHandType(),right:GetHandID(),right:GetLiteralHandType()}
    end)
    if state.token~=token or state.bridge~=owner then return end
    local accepted
    if success then success,accepted=pcall(owner,1,token,unpack(values))
    else success,accepted=pcall(owner,2,token) end
    if state.token==token and state.bridge==owner and (not success or accepted~=true) then state.token=nil end
  end
end
