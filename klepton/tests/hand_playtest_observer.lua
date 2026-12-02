-- Host-side contract checks with original synthetic event payloads.
local path = assert((...) or arg[1])
local callbacks, output, reads, registrations = {}, {}, 0, 0
Msg = function(s) output[#output+1] = s end
Time = function() return 12.5 end
ListenToGameEvent = function(name, callback)
  registrations = registrations + 1
  callbacks[name] = callback
  return registrations
end
Convars = { GetStr = function(_, name)
  reads = reads + 1
  if name == "vr_backpack_max_width" then return "15" end
  if name == "vr_backpack_min_width" then return "private-token-must-never-appear" end
  if name == "vr_backpack_distance_from_model" then error("private-error-must-never-appear") end
  return "nan"
end }
SendToConsole = function() error("Observer attempted to change game state") end
assert(loadfile(path))()
assert(registrations == 28 and reads == 0)
local initial = #output
assert(loadfile(path))()
assert(registrations == 28 and #output == initial)
callbacks.player_activate({userid=123,savepath="private-path"})
assert(reads == 8)
callbacks.player_activate({})
assert(reads == 8)
callbacks.player_retrieved_backpack_clip({userid=456,item="private-item"})
callbacks.player_pistol_clip_inserted({})
callbacks.player_pistol_chambered_round({})
callbacks.player_shoot_weapon({})
callbacks.game_saved({})
callbacks.save_game_loaded({sub_directory="private-save"})
for i=1,80 do callbacks.item_pickup({}) end
local text=table.concat(output)
assert(not string.find(text,"private",1,true))
assert(string.find(text,"setting=vr_backpack_max_width value=15",1,true))
assert(string.find(text,"setting=vr_backpack_min_width value=unavailable",1,true))
assert(string.find(text,"event=player_retrieved_backpack_clip count=1",1,true))
assert(string.find(text,"limited=item_pickup",1,true))
assert(not string.find(text,"count=65",1,true))
local before=#output
for i=1,1000 do callbacks.item_pickup({}) end
assert(#output==before)
Time=function() return 0/0 end
callbacks.item_released({})
assert(string.find(output[#output],"time=unavailable",1,true))
_G._kl_hand_observer_version=nil
ListenToGameEvent=function() error("private listener error") end
assert(loadfile(path))()
assert(not string.find(table.concat(output),"private",1,true))
_G._kl_hand_observer_version=nil
ListenToGameEvent=nil
assert(loadfile(path))()
