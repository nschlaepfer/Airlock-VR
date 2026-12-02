-- Original local diagnostics. Event names were verified against the owned
-- core/game .gameevents resources; no game script or event payload is copied.
-- Reads numeric settings and observes events only. Never moves entities,
-- changes convars, grants items, writes saves, or makes network requests.
do
  local function install()
    if type(ListenToGameEvent) ~= "function" or type(Msg) ~= "function" then return end
    if _G._kl_hand_observer_version == 1 then return end
    _G._kl_hand_observer_version = 1
    local events = {
      "player_activate", "item_pickup", "item_released", "player_shoot_weapon",
      "grabbity_glove_pull", "grabbity_glove_catch", "player_retrieved_backpack_clip",
      "player_drop_ammo_in_backpack", "player_eject_clip", "player_pistol_clip_inserted",
      "player_pistol_chambered_round", "player_shotgun_shell_loaded", "player_shotgun_is_ready",
      "player_rapidfire_inserted_capsule_in_magazine", "player_rapidfire_inserted_capsule_in_chamber",
      "player_attempted_invalid_storage", "player_attempted_invalid_pistol_clip_storage",
      "player_stored_item_in_itemholder", "player_removed_item_from_itemholder",
      "player_teleport_start", "player_teleport_finish", "player_quick_turned",
      "primary_hand_changed", "two_hand_pistol_grab_start", "two_hand_pistol_grab_end", "weapon_switch",
      "game_saved", "save_game_loaded"
    }
    local settings = {
      "vr_backpack_max_width", "vr_backpack_min_width",
      "vr_backpack_deposit_vertical_dist_from_hmd", "vr_backpack_drop_width_addon",
      "vr_backpack_distance_from_model", "vr_backpack_distance_from_model_drop",
      "vr_backpack_max_vertical_diff", "vr_backpack_min_vertical_diff"
    }
    local counts, settings_printed = {}, false
    local function number(value)
      local n = tonumber(value)
      if n and n == n and n > -1000000000 and n < 1000000000 then
        return string.format("%.6g", n)
      end
      return "unavailable"
    end
    local function clock()
      if type(Time) ~= "function" then return "unavailable" end
      local ok, value = pcall(Time)
      return ok and number(value) or "unavailable"
    end
    local function read_settings()
      if settings_printed then return end
      settings_printed = true
      for _, name in ipairs(settings) do
        local ok, value = pcall(function() return Convars:GetStr(name) end)
        Msg("KLPLAY setting=" .. name .. " value=" .. (ok and number(value) or "unavailable") .. "\n")
      end
    end
    local registered = 0
    for _, name in ipairs(events) do
      local event = name
      counts[event] = 0
      local ok = pcall(ListenToGameEvent, event, function()
        -- Deliberately ignore the event payload: no user IDs, save paths,
        -- item names or world positions enter this diagnostic stream.
        counts[event] = counts[event] + 1
        if counts[event] <= 64 then
          Msg("KLPLAY event=" .. event .. " count=" .. counts[event] .. " time=" .. clock() .. "\n")
        elseif counts[event] == 65 then
          Msg("KLPLAY limited=" .. event .. "\n")
        end
        if event == "player_activate" then read_settings() end
      end, nil)
      if ok then registered = registered + 1
      else Msg("KLPLAY unavailable=" .. event .. "\n") end
    end
    Msg("KLPLAY ready=1 schema=1 listeners=" .. registered .. "\n")
  end
  install()
end
