-- Read-only local feedback from real server-side game events. No event payload
-- is passed to native code. The bridge never presses a button or moves an item.
do
  local bridge = KLHandGameplay
  if type(bridge) ~= "function" or type(IsServer) ~= "function" then return end
  local ok, server = pcall(IsServer)
  if not ok or server ~= true then return end
  if type(ListenToGameEvent) ~= "function" then return end

  local state = rawget(_G, "_kl_hand_gameplay_feedback")
  if state and type(state) ~= "table" then return end
  if state and state.listener_schema ~= 2 then
    -- Older chunks did not retain listener identities. Keep their established
    -- callbacks instead of risking duplicates. An old partial installation
    -- needs a fresh VM; new app launches use the recoverable schema below.
    if type(state.start)=="function" and type(state.registered)=="boolean" then
      state.bridge=bridge
      state.start()
    end
    return
  end
  if not state then
    state={listener_schema=2, listeners={}, tokens={}, active=false, registered=false, epoch=0}
    _G._kl_hand_gameplay_feedback=state
  end
  if type(state.listeners)~="table" or type(state.tokens)~="table" then return end
  state.bridge=bridge
  local function send(event)
    local success, accepted = pcall(state.bridge, event)
    return success and accepted == true
  end
  local function space(method)
    local helper=rawget(_G,"_kl_hand_space_feedback")
    if type(helper)=="table" and helper.schema==1 and type(helper[method])=="function" then
      pcall(helper[method])
    end
  end
  local function stop()
    space("stop")
    if state.active then send(5) end
    state.active=false
    state.epoch=state.epoch+1
  end
  state.handlers={}
  for _,event in ipairs({"player_activate","player_spawn","game_newmap"}) do
    state.handlers[event]=function() state.start() end
  end
  for _,event in ipairs({"map_transition","player_disconnect","player_death"}) do
    state.handlers[event]=stop
  end
  for event,code in pairs({player_pistol_clip_inserted=2,
                          player_pistol_chambered_round=3,
                          player_pistol_empty_chamber=4,
                          two_hand_pistol_grab_start=6, two_hand_pistol_grab_end=7,
                          weapon_switch=5,
                          player_eject_clip=5, player_shoot_weapon=5,
                          primary_hand_changed=5}) do
    local value=code
    state.handlers[event]=function()
      if state.active and not send(value) then state.active=false end
    end
  end
  local function register_missing()
    state.registering=true
    local complete=true
    for name,_ in pairs(state.handlers) do
      if state.listeners[name]==nil then
        local event,token=name,{}
        state.tokens[event]=token
        local success,id=pcall(ListenToGameEvent,event,function()
          -- Failed/unacknowledged attempts cannot double-deliver after retry.
          -- Resolve the current handler so reloads can rebind the same listener.
          if state.tokens[event]~=token or state.listeners[event]==nil then return end
          local handler=state.handlers[event]
          if handler then handler() end
        end,nil)
        if success and type(id)=="number" and id>=0 and id<math.huge and id==math.floor(id) then
          state.listeners[event]=id
        else complete=false end
      end
    end
    state.registering=false
    state.registered=complete
    return complete
  end
  state.start = function()
    if state.registering then return end
    space("activate")
    state.active = false
    state.epoch=state.epoch+1
    local epoch=state.epoch
    local waiting=not register_missing()
    if epoch~=state.epoch then return end
    if not waiting then
      local accepted=send(0)
      if epoch~=state.epoch then return end
      if not accepted then space("stop");return end
    end
    local retry_delay=0.1
    local function heartbeat()
      -- A queued callback from an earlier world/activation must not renew the
      -- current source or disable a newer heartbeat when it finishes late.
      if epoch ~= state.epoch then return nil end
      if waiting then
        local complete=register_missing()
        if epoch~=state.epoch then return nil end
        if not complete then retry_delay=math.min(1,retry_delay*2);return retry_delay end
        local accepted=send(0)
        if epoch~=state.epoch then return nil end
        if not accepted then space("stop");return nil end
        waiting=false;state.active=true
        if type(Msg)=="function" then pcall(Msg,"KLHANDCTX schema=1 registered=1 recovered=1\n") end
      end
      if not state.active then space("stop");return nil end
      local accepted=send(1)
      if epoch~=state.epoch then return nil end
      if not accepted then state.active=false;space("stop");return nil end
      space("sample")
      return 0.1
    end
    local started = pcall(function()
      local world = Entities:First()
      assert(world)
      world:SetThink(heartbeat, "kl_hand_gameplay_feedback", 0.1)
    end)
    if epoch~=state.epoch then return end
    state.active = started and not waiting
    if not started then space("stop") end
  end
  state.start()
  if type(Msg)=="function" then
    pcall(Msg,"KLHANDCTX schema=1 registered=" .. (state.registered and "1" or "0") .. "\n")
  end
end
