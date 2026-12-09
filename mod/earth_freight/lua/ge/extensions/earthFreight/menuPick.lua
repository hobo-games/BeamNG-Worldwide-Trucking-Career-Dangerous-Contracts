-- The game's vehicle menu asks Replace or Spawn new for every pick. Spawn new leaves the player's own truck standing
-- in the world, where the Garage tab's bill can't trade it in or take the new one away again. While the menu is open
-- this catches the menu's Spawn new for a truck or car and runs Replace instead, so both buttons end on the same bill:
-- trade in, keep the old truck in a slot, or get it back (workshop.lua's quoteCar). A trailer is left alone: either
-- button already ends with it behind the truck and the trailer bill (trailers.lua's vehiclePicked).
-- BeamMP catches the same two game calls to ask its server first; this sits in front of whichever function is there.
local M = {}

-- How long the catch stays on after the menu opened, in case the game never says it closed.
M.OPEN_SECONDS = 600
-- After the menu closes: the pick and the menu closing reach Lua in either order.
M.CLOSE_SECONDS = 3

-- Options the menu gives a new spawn that would move the replaced vehicle away from where it stands.
local PLACE = { pos = true, rot = true, autoEnterVehicle = true, spawnPoint = true }

local function defaults()
  return {
    vehicles = function() return rawget(_G, 'core_vehicles') or (extensions and extensions.core_vehicles) end,
    now = function() return os.clock() end,
    -- True when the trucking mod itself is spawning (a stolen car, a trailer behind the truck): never caught.
    fromMod = function()
      if type(debug) ~= 'table' or type(debug.getinfo) ~= 'function' then return false end
      for level = 3, 60 do
        local ok, info = pcall(debug.getinfo, level, 'S')
        if not ok or type(info) ~= 'table' then return false end
        local source = info.source
        if type(source) == 'string' and source:sub(1, 1) == '@' and source:find('earthFreight', 1, true) then return true end
      end
      return false
    end,
    -- True when the player is in their own truck, the one the bill trades in.
    inOwnTruck = function() return false end,
    -- True for a trailer or prop: Spawn new already puts it behind the truck (trailers.lua), so it is left alone.
    notACar = function() return false end,
  }
end

function M.new(env)
  local e = defaults()
  for k, v in pairs(env or {}) do e[k] = v end
  local gate = { env = e, caught = 0 }

  function gate:open()
    self.armedUntil = e.now() + M.OPEN_SECONDS
    return self:install()
  end
  function gate:closed()
    if self.armedUntil then self.armedUntil = math.min(self.armedUntil, e.now() + M.CLOSE_SECONDS) end
  end
  function gate:armed() return self.armedUntil ~= nil and e.now() < self.armedUntil end
  -- The game's UI moved screens: into the vehicle menu (not the parts menu) is it opening, back to driving is it closing.
  function gate:uiState(to)
    if type(to) ~= 'string' then return end
    if to == 'play' then return self:closed() end
    local lower = to:lower()
    if lower:find('vehicle', 1, true) and not lower:find('vehicleconfig', 1, true) then return self:open() end
  end

  -- Spawn new from the menu: Replace the truck the player is in, keeping the menu's config, paint and plate.
  function gate.spawnNew(model, options, ...)
    local original = gate.original
    local vehicles = e.vehicles()
    if gate:armed() and type(vehicles) == 'table' and type(vehicles.replaceVehicle) == 'function'
      and not e.fromMod() and e.inOwnTruck() and not e.notACar(model) then
      local kept = {}
      if type(options) == 'table' then for k, v in pairs(options) do if not PLACE[k] then kept[k] = v end end end
      gate.caught = gate.caught + 1
      return vehicles.replaceVehicle(model, kept)
    end
    if type(original) ~= 'function' then return nil end
    return original(model, options, ...)
  end

  -- Puts the catch in front of the game's Spawn new (again, when BeamMP put its own function there since).
  function gate:install()
    local vehicles = e.vehicles()
    if type(vehicles) ~= 'table' or type(vehicles.spawnNewVehicle) ~= 'function' then return false end
    if vehicles.spawnNewVehicle ~= self.spawnNew then
      self.original = vehicles.spawnNewVehicle
      vehicles.spawnNewVehicle = self.spawnNew
    end
    return true
  end
  -- The mod unloading: the game's own Spawn new goes back.
  function gate:remove()
    self.armedUntil = nil
    local vehicles = e.vehicles()
    if type(vehicles) == 'table' and vehicles.spawnNewVehicle == self.spawnNew and self.original then
      vehicles.spawnNewVehicle = self.original
      self.original = nil
    end
  end
  return gate
end

return M
