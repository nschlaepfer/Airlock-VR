-- Original bounded, read-only slide-cycle diagnostics. GetCycle is documented
-- by HLA-VScript and its binding in the owned server reads the same animation
-- field used by the pistol's interaction-stop path. No library code imported.
-- A unique WORLD slide is not proof of a held/selected slide. Multiple slides,
-- unavailable methods and invalid handles stay unknown. No entity I/O changes,
-- camera/joint capture, positions, names, IDs, save writes or control commands.
do
  if type(IsServer)~="function" or type(ListenToGameEvent)~="function" or type(Msg)~="function" then return end
  local ok,server=pcall(IsServer)
  if not ok or server~=true then return end
  local state=rawget(_G,"_kl_hand_pistol_observer")
  if state and (type(state)~="table" or state.schema~=1) then return end
  if not state then
    state={schema=1,listeners={},tokens={},epoch=0,logs=0,active=false}
    _G._kl_hand_pistol_observer=state
  end
  state.window=state.window or 0
  local invalidators={"weapon_switch","player_eject_clip","player_shoot_weapon","primary_hand_changed"}
  local function window_listeners_ready()
    for _,event in ipairs(invalidators) do
      if state.listeners[event]==nil then return false end
    end
    return true
  end
  local function clear_window()
    state.window=state.window+1;state.deadline=nil;state.last=nil
  end
  local function clock()
    if type(Time)~="function" then return nil end
    local good,t=pcall(Time)
    if good and type(t)=="number" and t==t and t>=0 and t<1e9 then return t end
  end
  local function emit(reason,status,cycle,t)
    if state.logs>=128 then return end
    state.logs=state.logs+1
    pcall(Msg,"KLPISTOL schema=1 event="..reason.." status="..status.." cycle="..cycle
      .." time="..(t and string.format("%.9g",t) or "unknown").."\n")
    if state.logs==128 then pcall(Msg,"KLPISTOL limited=1\n") end
  end
  local function valid(entity)
    if entity==nil or type(IsValidEntity)~="function" then return false end
    local good,result=pcall(IsValidEntity,entity)
    return good and result==true
  end
  local function read_cycle()
    -- Bounded enumeration: at most two matches per class, four queries.
    -- Every sample refreshes identity; no cached handle or inferred ownership.
    local count,selected=0,nil
    for _,class in ipairs({"hlvr_slide_interactable","hlvr_generic_pistol_slide_interactable"}) do
      local previous=nil
      for _=1,2 do
        local good,entity=pcall(function() return Entities:FindByClassname(previous,class) end)
        if not good then return "unavailable","unknown" end
        if entity==nil then break end
        if entity==previous or not valid(entity) then return "unavailable","unknown" end
        local named,name=pcall(function() return entity:GetClassname() end)
        if not named or name~=class then return "unavailable","unknown" end
        count=count+1
        if count>1 then return "ambiguous","unknown" end
        selected=entity;previous=entity
      end
    end
    if count==0 then return "absent","unknown" end
    local good,value=pcall(function() return selected:GetCycle() end)
    if not good or type(value)~="number" or value~=value or value<0 or value>1 then
      return "unavailable","unknown"
    end
    return "unique_world",string.format("%.9g",value)
  end
  local function snapshot(reason,t)
    local epoch,window=state.epoch,state.window
    local status,cycle=read_cycle()
    if epoch~=state.epoch or window~=state.window or not state.active then return end
    local key=status..":"..cycle
    if reason~="sample" or key~=state.last then emit(reason,status,cycle,t) end
    if epoch==state.epoch and window==state.window and state.active then state.last=key end
  end
  local function stop()
    state.active=false;state.epoch=state.epoch+1;clear_window()
  end
  local function observe(reason,seconds)
    if not state.active or state.logs>=128 then return end
    if not window_listeners_ready() then clear_window();return end
    local epoch,window=state.epoch,state.window
    local t=clock()
    if epoch~=state.epoch or window~=state.window or not state.active then return end
    if not t or (state.lastTime and t<state.lastTime) then
      state.deadline=nil;state.last=nil;state.lastTime=t
      emit(reason,"clock_unavailable","unknown",t);return
    end
    state.lastTime=t
    snapshot(reason,t)
    if epoch==state.epoch and window==state.window and state.active then state.deadline=t+seconds end
  end
  state.handlers={}
  for _,event in ipairs({"player_activate","player_spawn","game_newmap"}) do
    state.handlers[event]=function() state.start() end
  end
  for _,event in ipairs({"map_transition","player_disconnect","player_death"}) do state.handlers[event]=stop end
  for _,event in ipairs(invalidators) do
    local name=event
    state.handlers[event]=function()
      local was_open=state.deadline~=nil
      clear_window()
      -- Close the old observation without killing the world's listener timer.
      -- A later real insertion/grab may open a separate window. Neither window
      -- proves held-slide ownership or makes a reload eligible for assistance.
      if state.active and was_open then emit(name,"window_cleared","unknown",clock()) end
    end
  end
  for _,event in ipairs({"player_pistol_clip_inserted","two_hand_pistol_grab_start","two_hand_pistol_grab_end","player_pistol_chambered_round","player_pistol_empty_chamber"}) do
    local name=event
    state.handlers[event]=function() observe(name,name=="player_pistol_clip_inserted" and 30 or 5) end
  end
  local function register_missing()
    for event,_ in pairs(state.handlers) do
      if state.listeners[event]==nil then
        local name,token=event,{}
        state.tokens[name]=token
        local good,id=pcall(ListenToGameEvent,name,function()
          if state.tokens[name]~=token or state.listeners[name]==nil then return end
          local handler=state.handlers[name]
          if handler then handler() end
        end,nil)
        if good and type(id)=="number" and id==id and id>=0 and id<math.huge and id==math.floor(id) then state.listeners[name]=id end
      end
    end
  end
  state.start=function()
    stop()
    if state.logs>=128 then return end
    local epoch=state.epoch
    state.lastTime=nil
    local retryAt=0
    local function think()
      if epoch~=state.epoch or not state.active or state.logs>=128 then return nil end
      local t=clock()
      if not t or (state.lastTime and t<state.lastTime) then
        state.deadline=nil;state.last=nil;state.lastTime=t
        return 1
      end
      state.lastTime=t
      if t>=retryAt then register_missing();retryAt=t+1 end
      if epoch~=state.epoch or not state.active then return nil end
      if not window_listeners_ready() then clear_window();return 0.1 end
      if state.deadline and t<=state.deadline then snapshot("sample",t);return 0.1 end
      state.deadline=nil;state.last=nil
      return 0.1 -- events can open a window between these inexpensive idle ticks
    end
    register_missing()
    if epoch~=state.epoch then return end
    local started=pcall(function()
      local world=Entities:First()
      assert(valid(world))
      world:SetThink(think,"kl_hand_pistol_observer",0.1)
    end)
    if epoch==state.epoch then state.active=started end
  end
  state.start()
end
