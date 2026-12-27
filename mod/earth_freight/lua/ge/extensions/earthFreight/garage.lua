-- Reads and repairs the player vehicle. Base-game calls only, so it works outside career mode
-- (career's repair modules are not loaded in Earth Freeroam). Every call is guarded: a missing
-- or changed game function makes the quote or repair fail without touching the balance.
local rockets = require('earthFreight/rockets')
local modPrices = require('earthFreight/modPrices')
local pricing = require('earthFreight/pricing')
local M = {}

local function defaults()
  return {
    vehicle = function() return getPlayerVehicle(0) end,
    -- GE keeps each vehicle's beamstate damage in map.objects[id].damage.
    objects = function() local m = rawget(_G, 'map'); return type(m) == 'table' and m.objects or nil end,
    manager = function() return rawget(_G, 'core_vehicle_manager') or (extensions and extensions.core_vehicle_manager) end,
    vehicles = function() return rawget(_G, 'core_vehicles') or (extensions and extensions.core_vehicles) end,
    -- On a BeamMP server, BeamMP puts its own function in place of the game's replaceVehicle, and that one drops the
    -- vehicle it is given and always replaces the one the player is in (MPVehicleGE's replaceRequest). True then.
    replacesPlayerOnly = function()
      local mp = rawget(_G, 'MPVehicleGE')
      local vehicles = rawget(_G, 'core_vehicles') or (extensions and extensions.core_vehicles)
      if type(mp) == 'table' and type(vehicles) == 'table' and mp.replaceRequest ~= nil
        and vehicles.replaceVehicle == mp.replaceRequest then return true end
      local net = rawget(_G, 'MPCoreNetwork')
      if type(net) ~= 'table' or type(net.isMPSession) ~= 'function' then return false end
      local ok, on = pcall(net.isMPSession)
      return ok and on == true
    end,
    -- Respawns that very vehicle where it stands with a config table, as BeamMP itself does for a car whose setup
    -- changed, without the game putting the player in it.
    respawnInPlace = function(vehicle, config)
      vehicle:setDynDataFieldbyName('autoEnterVehicle', 0, 'false')
      vehicle:respawn(serialize(config))
    end,
    -- jbeam/io looks up a part's jbeam data, whose information.value is the price career uses.
    jbeam = function() return require('jbeam/io') end,
    objectById = function(id) return getObjectByID(id) end,
    enter = function(vehicle) be:enterVehicle(0, vehicle) end,
    -- BeamNG's spawn module, whose teleportToLastRoad is the recovery menu's "teleport to last road".
    spawn = function() return rawget(_G, 'spawn') or (package.loaded and package.loaded.spawn) end,
    -- BeamNG's walking mode, where the player is a unicycle beside their parked car.
    walk = function() return rawget(_G, 'gameplay_walk') or (extensions and extensions.gameplay_walk) end,
    -- BeamNG's traffic, which moves and repaints any of its cars nobody is in once out of sight.
    traffic = function() return rawget(_G, 'gameplay_traffic') or (extensions and extensions.gameplay_traffic) end,
    -- An upright rotation facing along a direction, for a car put down on its wheels.
    upright = function(dir) return quatFromDir(dir, vec3(0, 0, 1)) end,
    point = function(x, y, z) return vec3(x, y, z) end,
    -- The parts menu's own Save, which writes a config and takes its photo.
    partmgmt = function() return rawget(_G, 'core_vehicle_partmgmt') or (extensions and extensions.core_vehicle_partmgmt) end,
    exists = function(path) return FS:fileExists(path) end,
    -- Reads a JSON file, such as a car config's .pc, as a table.
    read = function(path) return jsonReadFile(path) end,
    remove = function(path) return FS:removeFile(path) end,
    -- Whether a file sits loose in the player's own folder, as the parts menu's Save writes it: not
    -- the game's own and not from a mod. Nil when the game can't say.
    fromPlayer = function(path)
      local origin = FS:getFileOriginInfo(path)
      if type(origin) ~= 'table' then return nil end
      local game = FS:getGamePath()
      if type(game) == 'string' and game ~= '' and (origin.mountPath or ''):sub(1, #game) == game then return false end
      if type(origin.archivePath) == 'string' and origin.archivePath:lower():match('%.zip$') then return false end
      local mods = extensions and extensions.core_modmanager
      if type(mods) ~= 'table' or type(mods.getModFromOriginArchivePath) ~= 'function' then return nil end
      return mods.getModFromOriginArchivePath(origin.archivePath) == nil
    end,
  }
end

local function copy(value)
  if type(value) ~= 'table' then return value end
  local out = {}
  for k, v in pairs(value) do out[k] = copy(v) end
  return out
end

-- Flattens a 0.39 partsTree into { [slot path] = part name }; an empty slot has part name ''.
-- With slots, also fills { [slot path] = slot name } (the key in its parent's children), and
-- parents, { [slot path] = its parent's path }; the root's slot name is ''.
local function fitted(node, out, slots, parents, slotName, parentPath, depth)
  depth = depth or 1
  if type(node) ~= 'table' or depth > 64 then return out end
  local path = tostring(node.path or node.id or '')
  if type(node.chosenPartName) == 'string' then
    out[path] = node.chosenPartName
    if slots then slots[path], parents[path] = slotName or '', parentPath end
  end
  if type(node.children) == 'table' then
    for key, child in pairs(node.children) do fitted(child, out, slots, parents, tostring(key), path, depth + 1) end
  end
  return out
end

-- Names that replace the game's for our own configs, by model/config key.
M.NAMES = { ['burnside/earth_freight_starter'] = 'Burnside Rusty' }
-- The photo of the player's own car: one config per model, saved with the parts menu's Save and
-- written over each time, so a player never collects more than one per car model they have owned.
M.PHOTO_KEY = 'earth_freight_my_truck'
M.PHOTO_TYPES = { '.jpg', '.png' }

-- Whether a config key is one of the mod's own (earth_freight_*, such as the starter), not the photo config.
function M.ours(key)
  return type(key) == 'string' and key ~= M.PHOTO_KEY and key:sub(1, 14) == 'earth_freight_'
end
-- Pictures for our own configs, for when the game's vehicle list can't name one.
M.PREVIEWS = { ['burnside/earth_freight_starter'] = '/vehicles/burnside/earth_freight_starter.jpg' }

function M.new(environment)
  local env = environment or defaults()
  local g = {}

  -- An info table's Name with its Brand in front, such as "Gavril D-Series"; nil without a Name.
  local function branded(info)
    local name = type(info) == 'table' and type(info.Name) == 'string' and info.Name ~= '' and info.Name or nil
    if not name then return nil end
    local brand = type(info.Brand) == 'string' and info.Brand or ''
    return (brand ~= '' and name:sub(1, #brand) ~= brand) and (brand .. ' ' .. name) or name
  end

  -- The game's info for a model (Brand, Name, Type...), read once per model; nil when it has none.
  local models = {}
  local function modelInfo(model)
    if models[model] ~= nil then return models[model] or nil end
    local vehicles, info = env.vehicles(), nil
    if type(vehicles) == 'table' and type(vehicles.getModel) == 'function' then
      local ok, data = pcall(vehicles.getModel, model)
      info = ok and type(data) == 'table' and type(data.model) == 'table' and data.model or nil
    end
    models[model] = info or false
    return info
  end
  local function modelLabel(model) return branded(modelInfo(model)) end

  -- A config's name as the player sees it: the model's name and the config's version, with
  -- underscores as spaces. The config's own Name is only a fallback: the game makes one up from
  -- the file name for configs without one.
  local function carName(model, key, info)
    if key and M.NAMES[model .. '/' .. key] then return M.NAMES[model .. '/' .. key] end
    local label = modelLabel(model) or branded(info) or model
    local version = info and type(info.Configuration) == 'string' and info.Configuration or ''
    version = version:gsub('_', ' '):gsub('%s+', ' '):gsub('^ ', ''):gsub(' $', '')
    return version ~= '' and (label .. ' ' .. version) or label
  end

  local function current()
    local ok, vehicle = pcall(env.vehicle)
    if not ok or not vehicle then return nil end
    local idOK, id = pcall(function() return vehicle:getID() end)
    if not idOK or id == nil then return nil end
    return vehicle, id
  end

  -- Returns { id, damage } for the player vehicle, or for the vehicle with carId (the parked car
  -- while the player is on foot), or nil and a reason.
  function g:inspect(carId)
    local vehicle, id = current()
    if carId ~= nil then vehicle, id = true, carId end
    if not vehicle then return nil, 'vehicle_required' end
    local ok, objects = pcall(env.objects)
    local entry = ok and type(objects) == 'table' and objects[id] or nil
    local damage = type(entry) == 'table' and tonumber(entry.damage) or nil
    if not damage or damage ~= damage or damage == math.huge or damage < 0 then return nil, 'damage_unavailable' end
    return { id = id, damage = damage }
  end

  local function vehicleData(id)
    local manager = env.manager()
    if type(manager) ~= 'table' or type(manager.getVehicleData) ~= 'function' then return nil end
    local ok, data = pcall(manager.getVehicleData, id)
    return ok and type(data) == 'table' and type(data.config) == 'table' and data or nil
  end

  -- Returns { value, name } from the part's jbeam information, or nothing when unreadable.
  local function partInfo(data, partName)
    local ok, jbeam = pcall(env.jbeam)
    if not ok or type(jbeam) ~= 'table' or type(jbeam.getPart) ~= 'function' or data.ioCtx == nil then return nil end
    local partOK, part = pcall(jbeam.getPart, data.ioCtx, partName)
    local info = partOK and type(part) == 'table' and part.information or nil
    if type(info) ~= 'table' then return nil end
    local value = tonumber(info.value)
    if value and (value ~= value or value < 0 or value == math.huge) then value = nil end
    -- A few add-on mods' prices are fixed (modPrices.lua).
    return modPrices.part(partName, value), type(info.name) == 'string' and info.name or nil
  end

  -- What kind of vehicle a model is, by the game's own info: 'Car', 'Truck', 'Trailer', 'Prop' and
  -- so on; nil when the game does not say.
  function g:vehicleType(model)
    if type(model) ~= 'string' or model == '' then return nil end
    local info = modelInfo(model)
    return info and type(info.Type) == 'string' and info.Type or nil
  end

  -- How many axles the vehicle with this id has: its wheels grouped by how far along the vehicle
  -- they sit (twin wheels and the two sides of an axle share a place). Nil when unreadable.
  function g:axles(id)
    local data = vehicleData(id)
    local vdata = data and type(data.vdata) == 'table' and data.vdata or nil
    if not vdata or type(vdata.wheels) ~= 'table' or type(vdata.nodes) ~= 'table' then return nil end
    local places = {}
    for _, wheel in pairs(vdata.wheels) do
      -- A node's position may be a table or the game's vec3.
      local function along(node)
        local ok, y = pcall(function() return vdata.nodes[node].pos.y end)
        return ok and tonumber(y) or nil
      end
      local ya = type(wheel) == 'table' and along(wheel.node1) or nil
      local yb = type(wheel) == 'table' and along(wheel.node2) or nil
      if ya and yb and ya == ya and yb == yb then
        local y = (ya + yb) / 2
        local found = false
        for _, at in ipairs(places) do if math.abs(at - y) < 0.4 then found = true; break end end
        if not found then places[#places + 1] = y end
      end
    end
    return #places > 0 and #places or nil
  end

  -- What the vehicle with this id weighs empty, in kg: the sum of its jbeam node weights. Nil when unreadable.
  function g:mass(id)
    local data = vehicleData(id)
    local nodes = data and type(data.vdata) == 'table' and data.vdata.nodes or nil
    if type(nodes) ~= 'table' then return nil end
    local kg = 0
    for _, node in pairs(nodes) do
      local w = type(node) == 'table' and tonumber(node.nodeWeight) or nil
      if w and w == w and w > 0 and w < 1e6 then kg = kg + w end
    end
    return kg > 0 and kg or nil
  end

  -- The game's Body Style for a car, such as Sedan, Van or Pickup: the config's own, else its
  -- model's. Nil when the game has none.
  function g:bodyStyle(model, configFile)
    if type(model) ~= 'string' or model == '' then return nil end
    local key = type(configFile) == 'string' and configFile:match('([^/\\]+)%.pc$') or nil
    local vehicles = env.vehicles()
    if key and type(vehicles) == 'table' and type(vehicles.getConfig) == 'function' then
      local ok, info = pcall(vehicles.getConfig, model, key)
      local style = ok and type(info) == 'table' and info['Body Style'] or nil
      if type(style) == 'string' and style ~= '' then return style end
    end
    local info = modelInfo(model)
    local style = info and info['Body Style'] or nil
    return type(style) == 'string' and style ~= '' and style or nil
  end

  -- What a car config weighs empty by the game's own info (its Weight), for a car that is not
  -- out in the world. Nil when the info has none.
  function g:configMass(model, configFile)
    if type(model) ~= 'string' or model == '' then return nil end
    local key = type(configFile) == 'string' and configFile:match('([^/\\]+)%.pc$') or nil
    local vehicles = env.vehicles()
    if not key or type(vehicles) ~= 'table' or type(vehicles.getConfig) ~= 'function' then return nil end
    local ok, info = pcall(vehicles.getConfig, model, key)
    local kg = ok and type(info) == 'table' and tonumber(info.Weight) or nil
    return kg and kg == kg and kg > 0 and kg < 1e6 and kg or nil
  end

  -- Whether a config's own Value is its price. Not for a config the player made themselves with
  -- the parts menu's Save (the game calls its source Custom), nor one whose info file the player
  -- wrote over the game's: anyone can type any Value into those.
  local function ownPrice(info)
    if type(info) ~= 'table' then return true end
    if info.Source == 'Custom' then return false end
    if type(info.infoFilename) == 'string' and type(env.fromPlayer) == 'function' then
      local ok, mine = pcall(env.fromPlayer, info.infoFilename)
      if ok and mine == true then return false end
    end
    return true
  end

  -- The config a player-made config of this model is priced from: the model's default config, else
  -- its cheapest, of those whose Value can be trusted. Returns its price and .pc path, or false
  -- when the model has none. Read once per model.
  local bases = {}
  local function basePrice(model)
    if bases[model] then return bases[model].value, bases[model].config end
    local vehicles, data = env.vehicles(), nil
    if type(vehicles) == 'table' and type(vehicles.getModel) == 'function' then
      local ok, result = pcall(vehicles.getModel, model)
      data = ok and type(result) == 'table' and result or nil
    end
    local configs = data and type(data.configs) == 'table' and data.configs or {}
    local default = data and type(data.model) == 'table' and data.model.default_pc or nil
    local function priced(name, info)
      local key = type(info) == 'table' and type(info.key) == 'string' and info.key or name
      if type(key) ~= 'string' or key == M.PHOTO_KEY or not ownPrice(info) then return nil end
      local value = modPrices.car(model, key, type(info) == 'table' and tonumber(info.Value) or nil)
      if not value then return nil end
      local pc = type(info.pcFilename) == 'string' and info.pcFilename or ('vehicles/' .. model .. '/' .. key .. '.pc')
      return value, pc, key
    end
    local value, config = nil, nil
    if default ~= nil and configs[default] ~= nil then value, config = priced(default, configs[default]) end
    if not value then
      local bestKey
      for name, info in pairs(configs) do
        local v, pc, key = priced(name, info)
        if v and (not value or v < value or (v == value and key < bestKey)) then value, config, bestKey = v, pc, key end
      end
    end
    if data then bases[model] = { value = value or false, config = config or false } end
    return value or false, config or false
  end

  -- Returns the game's price (the Value in the config's info file) and a display name for a car
  -- config, given its .pc path. The price is nil when the config has none. For a config the player
  -- made themselves, its own Value is ignored: the price is the model's base config's (false when
  -- it has none), and the third result is that config's .pc path (false when none), so g:parts can
  -- add what the player's parts are worth beyond it.
  function g:carValue(model, configFile)
    if type(model) ~= 'string' or model == '' then return nil end
    local key = type(configFile) == 'string' and configFile:match('([^/\\]+)%.pc$') or nil
    local vehicles = env.vehicles()
    local info
    if key and type(vehicles) == 'table' and type(vehicles.getConfig) == 'function' then
      local ok, result = pcall(vehicles.getConfig, model, key)
      info = ok and type(result) == 'table' and result or nil
    end
    -- Our photo config has no price: the car keeps the one it had. The mod's own configs
    -- (earth_freight_*) keep their Value even when a loose copy of one sits in the player's folder.
    if info and key ~= M.PHOTO_KEY and not M.ours(key) and not ownPrice(info) then
      local value, base = basePrice(model)
      return value or nil, carName(model, key, info), base
    end
    -- A few add-on mods' prices are fixed, and a Value of $0 is no price (modPrices.lua).
    return modPrices.car(model, key, info and tonumber(info.Value)), carName(model, key, info)
  end

  -- The picture of a car config, given its .pc path, for the start page's Your truck card: the
  -- config's own, else the model's. Nil when the game has none; only a picture found is kept.
  local previews = {}
  local function picture(info) return type(info) == 'table' and type(info.preview) == 'string' and info.preview ~= '' and info.preview or nil end
  function g:preview(model, configFile)
    if type(model) ~= 'string' or model == '' then return nil end
    local key = type(configFile) == 'string' and configFile:match('([^/\\]+)%.pc$') or nil
    local id = model .. '/' .. tostring(key)
    if previews[id] then return previews[id] end
    local found
    local okVehicles, vehicles = pcall(env.vehicles)
    if key and okVehicles and type(vehicles) == 'table' and type(vehicles.getConfig) == 'function' then
      local ok, info = pcall(vehicles.getConfig, model, key)
      found = ok and picture(info) or nil
    end
    if not found and key then found = M.PREVIEWS[id] end
    if not found then
      local ok, info = pcall(modelInfo, model)
      found = ok and picture(info) or nil
    end
    previews[id] = found
    return found
  end

  -- Takes a photo of the player's car as it is now, the way the parts menu's Save does: the parts
  -- are saved as the config vehicles/<model>/PHOTO_KEY.pc, written over each time, and the game
  -- takes its picture. The picture appears a moment later. True once the game took both requests.
  function g:takePhoto()
    local vehicle = current()
    if not vehicle then return false, 'vehicle_required' end
    local okManager, manager = pcall(env.partmgmt or function() end)
    if not okManager or type(manager) ~= 'table' or type(manager.saveLocal) ~= 'function'
      or type(manager.saveLocalScreenshot) ~= 'function' then return false, 'photo_unavailable' end
    local file = M.PHOTO_KEY .. '.pc'
    local okSave, why = pcall(manager.saveLocal, file)
    if not okSave then return false, 'save_failed', tostring(why) end
    local okShot, shotWhy = pcall(manager.saveLocalScreenshot, file)
    if not okShot then return false, 'photo_failed', tostring(shotWhy) end
    return true
  end

  -- The photo of the player's car of this model, as a path the HUD can show; nil when none.
  function g:photo(model)
    if type(model) ~= 'string' or not model:match('^[%w_%-]+$') or not env.exists then return nil end
    for _, ext in ipairs(M.PHOTO_TYPES) do
      local path = '/vehicles/' .. model .. '/' .. M.PHOTO_KEY .. ext
      local ok, found = pcall(env.exists, path)
      if ok and found then return path end
    end
  end

  -- Removes the photo config of a model the player no longer drives, so only the car they own has one.
  function g:removePhoto(model)
    if type(model) ~= 'string' or not model:match('^[%w_%-]+$') or not env.remove then return end
    for _, ext in ipairs({ '.pc', M.PHOTO_TYPES[1], M.PHOTO_TYPES[2] }) do
      local path = '/vehicles/' .. model .. '/' .. M.PHOTO_KEY .. ext
      local okExists, found = pcall(env.exists, path)
      if okExists and found then pcall(env.remove, path) end
    end
  end

  -- Every car config the game has, read once: a list of { model, key, config (its .pc path), name,
  -- value, type, source, preview }. Empty when the game's list is unreadable.
  local configList
  function g:configs()
    if configList then return configList end
    local vehicles = env.vehicles()
    if type(vehicles) ~= 'table' or type(vehicles.getConfigList) ~= 'function' then return {} end
    local ok, result = pcall(vehicles.getConfigList)
    if not ok or type(result) ~= 'table' then return {} end
    local out = {}
    for _, info in pairs(type(result.configs) == 'table' and result.configs or result) do
      local model, key = type(info) == 'table' and info.model_key, type(info) == 'table' and info.key
      -- The player's own photo config is not a car for sale.
      if type(model) == 'string' and model ~= '' and type(key) == 'string' and key ~= '' and key ~= M.PHOTO_KEY then
        out[#out + 1] = { model = model, key = key, config = 'vehicles/' .. model .. '/' .. key .. '.pc', name = carName(model, key, info),
          -- A config may not carry its model's Type (Car, Truck, Trailer, Prop...), so the model's is asked too.
          -- A config the player made, or whose info file they wrote, has no price of its own here.
          value = ownPrice(info) and modPrices.car(model, key, tonumber(info.Value)) or nil, type = type(info.Type) == 'string' and info.Type
            or (modelInfo(model) and type(modelInfo(model).Type) == 'string' and modelInfo(model).Type) or nil,
          source = type(info.Source) == 'string' and info.Source or nil,
          preview = type(info.preview) == 'string' and info.preview or nil }
      end
    end
    if #out > 0 then configList = out end
    return out
  end

  -- Runs Lua inside the player vehicle (the flying truck's hover, flights.lua). Returns true once queued.
  function g:vehicleLua(command)
    local vehicle = current()
    if not vehicle then return false, 'vehicle_required' end
    local ok, why = pcall(function() vehicle:queueLuaCommand(command) end)
    if not ok then return false, 'lua_failed', tostring(why) end
    return true
  end

  -- Makes the player vehicle look used: the game's part condition is set to this many kilometres,
  -- with the paint faded to look (1 is new). Only the looks change. Returns true once queued.
  function g:wear(km, look)
    local vehicle = current()
    if not vehicle then return false, 'vehicle_required' end
    local command = string.format('if partCondition and partCondition.initConditions then '
      .. 'partCondition.initConditions(nil, %d, nil, %.3f) end', math.floor((km or 0) * 1000), look or 1)
    local ok, why = pcall(function() vehicle:queueLuaCommand(command) end)
    if not ok then return false, 'wear_failed', tostring(why) end
    return true
  end

  -- Whether JATO rockets are fitted to the player vehicle, or to the vehicle with vehicleId (the hitched trailer):
  -- true or false, or nil when its parts can't be read. Cheaper than g:parts, as it prices nothing.
  function g:rockets(vehicleId)
    local id = vehicleId
    if id == nil then
      local vehicle, currentId = current()
      if not vehicle then return nil end
      id = currentId
    end
    local data = vehicleData(id)
    if not data or type(data.config.partsTree) ~= 'table' then return nil end
    return rockets.inTree(data.config.partsTree)
  end

  -- Returns the player vehicle's fitted parts:
  -- { id, model, config, parts = { [slot] = part }, values = { [part] = price or nil }, names = { [part] = name },
  --   configFile, value, name } where value is the car's own price from carValue.
  -- With vehicleId, the parts of that vehicle instead, such as the player's trailer.
  function g:parts(vehicleId)
    local vehicle, id = current()
    if vehicleId ~= nil then
      local found, other = pcall(env.objectById, vehicleId)
      vehicle, id = found and other or nil, vehicleId
    end
    if not vehicle then return nil, 'vehicle_required' end
    local data = vehicleData(id)
    if not data or type(data.config.partsTree) ~= 'table' then return nil, 'parts_unavailable' end
    local slots, parents = {}, {}
    local parts = fitted(data.config.partsTree, {}, slots, parents)
    local values, names = {}, {}
    for _, partName in pairs(parts) do
      if partName ~= '' and names[partName] == nil then
        local value, name = partInfo(data, partName)
        values[partName], names[partName] = value, name or partName
      end
    end
    local model = data.config.model
    if type(model) ~= 'string' or model == '' then
      local ok, filename = pcall(function() return vehicle:getJBeamFilename() end)
      model = ok and filename or nil
    end
    local configFile = type(data.config.partConfigFilename) == 'string' and data.config.partConfigFilename or nil
    local value, name, base = g:carValue(model, configFile)
    -- After a photo the game may say the car came from our photo config, which has no name or price.
    local photo = type(configFile) == 'string' and configFile:match('([^/\\]+)%.pc$') == M.PHOTO_KEY or nil
    local snapshot = { id = id, model = model, config = copy(data.config), parts = parts, values = values, names = names,
      slots = slots, parents = parents, configFile = configFile, value = value, name = name or model, photo = photo }
    if base ~= nil then g:priceHomemade(snapshot, value, base) end
    return snapshot
  end

  -- Prices a car from a config the player made (g:carValue gave base, the model's base config, or
  -- false) as that base config's price plus what the fitted parts add beyond its parts, like a
  -- parts bill; with no base config, as all its parts. Marks the snapshot homemade.
  function g:priceHomemade(snapshot, value, base)
    local stock = {}
    if base then
      stock = g:stockParts({ id = snapshot.id, parts = snapshot.parts, slots = snapshot.slots, parents = snapshot.parents,
        configFile = base, values = snapshot.values, names = snapshot.names }) or {}
    end
    snapshot.value = math.max(0, math.floor((value or 0)
      + pricing.partsWorth({ stock = stock, parts = snapshot.parts, values = snapshot.values }) + 0.5))
    snapshot.homemade = true
  end

  -- Prices a snapshot again once its .pc file is known (a respawned car may not say it): only a car
  -- from a config the player made changes. True when it did.
  function g:reprice(snapshot)
    if type(snapshot) ~= 'table' or type(snapshot.parts) ~= 'table' then return false end
    local value, _, base = g:carValue(snapshot.model, snapshot.configFile)
    if base == nil then return false end
    g:priceHomemade(snapshot, value, base)
    return true
  end

  -- The parts the car's own config (its .pc file) comes with, lined up with the fitted slots of
  -- snapshot (from g:parts), so pricing.partsWorth can price what was changed since:
  -- { [slot path] = part name }, plus '#slot name' entries for config slots the car no longer has.
  -- A slot the config does not name keeps its fitted part as stock, unless the part above it was
  -- changed (it came with that part). Also prices the stock parts no longer fitted into
  -- snapshot.values and names. Nil when the config file can't be read.
  function g:stockParts(snapshot)
    if type(snapshot) ~= 'table' or type(snapshot.parts) ~= 'table' or type(snapshot.configFile) ~= 'string' then return nil end
    -- A car from a config the player made was priced from the parts it had then: those are its stock.
    if snapshot.homemade then return copy(snapshot.parts) end
    if type(env.read) ~= 'function' then return nil end
    local ok, pc = pcall(env.read, snapshot.configFile)
    if not ok or type(pc) ~= 'table' then return nil end
    local stock = {}
    if type(pc.partsTree) == 'table' then
      -- A config saved with a tree: slots line up by path.
      fitted(pc.partsTree, stock)
      for path, part in pairs(snapshot.parts) do if stock[path] == nil then stock[path] = part end end
    elseif type(pc.parts) == 'table' then
      -- A format 2 config names each slot's part by slot name.
      local slots, parents, byName, seen = snapshot.slots or {}, snapshot.parents or {}, {}, {}
      for slot, part in pairs(pc.parts) do if type(part) == 'string' then byName[tostring(slot)] = part end end
      local function stockOf(path, depth)
        if stock[path] ~= nil then return stock[path] end
        local slot, part = slots[path], nil
        if slot == '' then
          part = type(pc.mainPartName) == 'string' and pc.mainPartName ~= '' and pc.mainPartName or snapshot.parts[path]
        elseif slot and byName[slot] ~= nil then
          part = byName[slot]
          seen[slot] = true
        else
          local parent = parents[path]
          local changed = parent ~= nil and depth < 64 and stockOf(parent, depth + 1) ~= snapshot.parts[parent]
          part = changed and '' or snapshot.parts[path]
        end
        stock[path] = part
        return part
      end
      for path in pairs(snapshot.parts) do stockOf(path, 1) end
      for slot in pairs(byName) do
        if not seen[slot] and byName[slot] ~= '' then stock['#' .. slot] = byName[slot] end
      end
    else
      return nil
    end
    -- What each stock part costs, for the parts no longer fitted.
    local data = snapshot.id ~= nil and vehicleData(snapshot.id) or nil
    snapshot.values, snapshot.names = snapshot.values or {}, snapshot.names or {}
    for _, part in pairs(stock) do
      if part ~= '' and snapshot.names[part] == nil then
        local value, name
        if data then value, name = partInfo(data, part) end
        snapshot.values[part], snapshot.names[part] = value, name or part
      end
    end
    return stock
  end

  -- A config file (.pc) as the game reads it: a table, or nil when it can't be read.
  function g:readConfig(path)
    if type(path) ~= 'string' or type(env.read) ~= 'function' then return nil end
    local ok, pc = pcall(env.read, path)
    return ok and type(pc) == 'table' and copy(pc) or nil
  end

  -- The game's options for respawning a vehicle where it stands. The game puts the player in a vehicle it respawns
  -- unless told not to, a moment later, once it has spawned. A vehicle that is not the one the player is in (their
  -- trailer, respawned to fill its Load Volume or to put its parts back) must not take them out of their car: they
  -- would be left sitting in the trailer, and the HUD would bill it as a car they are buying.
  local function respawnOptions(config, id)
    local options = { config = config, keepOtherVehRotation = true }
    local _, playerId = current()
    if id ~= nil and id ~= playerId then options.autoEnterVehicle = false end
    return options
  end

  -- Respawns vehicle (id) where it stands as model with config. The player's own vehicle goes through the game's
  -- replaceVehicle. Another vehicle (their trailer, for its Load Volume or its parts put back) does too in single
  -- player, but on a BeamMP server that would replace the player's truck instead, turning it into the trailer: there
  -- the vehicle itself is respawned. A config that is a .pc path is read first. -> ok, why.
  local function replaceInPlace(vehicles, model, config, vehicle, id)
    local _, playerId = current()
    local other = id ~= nil and id ~= playerId
    local mpOK, mp = pcall(function() return env.replacesPlayerOnly and env.replacesPlayerOnly() end)
    if not other or not (mpOK and mp) then
      return pcall(vehicles.replaceVehicle, model, respawnOptions(config, id), vehicle)
    end
    if type(env.respawnInPlace) ~= 'function' then return false, 'respawn_unavailable' end
    local spawnConfig = config
    if type(config) == 'string' then
      local readOK, data = pcall(env.read, config)
      if not readOK or type(data) ~= 'table' then return false, 'config_unavailable' end
      spawnConfig = copy(data)
      spawnConfig.partConfigFilename = config
    else
      spawnConfig = copy(config)
    end
    if type(spawnConfig.model) ~= 'string' or spawnConfig.model == '' then spawnConfig.model = model end
    return pcall(env.respawnInPlace, vehicle, spawnConfig)
  end

  -- Respawns the vehicle where it stands, which leaves every part new. With no config it keeps the
  -- current parts, tuning and paint; with one, it fits that config's parts but keeps the current
  -- tuning and paint. Returns true once the game accepted the respawn.
  function g:repair(withConfig, vehicleId)
    local vehicle, id = current()
    if vehicleId ~= nil then
      local found, other = pcall(env.objectById, vehicleId)
      vehicle, id = found and other or nil, vehicleId
    end
    if not vehicle then return false, 'vehicle_required' end
    local vehicles = env.vehicles()
    if type(env.manager()) ~= 'table' or type(vehicles) ~= 'table' or type(vehicles.replaceVehicle) ~= 'function' then
      return false, 'repair_unavailable'
    end
    local data = vehicleData(id)
    if not data then return false, 'config_unavailable' end
    local config = data.config
    if type(withConfig) == 'table' then
      config = copy(withConfig)
      config.vars, config.paints = copy(data.config.vars), copy(data.config.paints)
    elseif type(withConfig) == 'string' and withConfig ~= '' then
      -- A .pc path: the vehicle as that setup comes (a trailer put back as it was sold).
      config = withConfig
    end
    local modelOK, model = pcall(function() return vehicle:getJBeamFilename() end)
    if not modelOK or type(model) ~= 'string' or model == '' then model = config.model end
    if type(model) ~= 'string' or model == '' then return false, 'config_unavailable' end
    local ok, why = replaceInPlace(vehicles, model, config, vehicle, id)
    if not ok then return false, 'repair_failed', tostring(why) end
    return true
  end

  -- The tuning setting that fills a vehicle's load in litres, as the game's own tanker trailers
  -- have ("Load Volume" under Load in Vehicle Config, Tuning): { name, max, value }, value being
  -- what it is set to now. nil when the vehicle has none.
  function g:loadVolume(id)
    local data = vehicleData(id)
    local variables = data and type(data.vdata) == 'table' and data.vdata.variables or nil
    if type(variables) ~= 'table' then return nil end
    for key, v in pairs(variables) do
      if type(v) == 'table' then
        local title = tostring(v.title or ''):lower()
        local unit = tostring(v.unit or ''):lower()
        local name = type(v.name) == 'string' and v.name or (type(key) == 'string' and key or nil)
        if name and title:find('load', 1, true) and title:find('volume', 1, true) and (unit == 'l' or unit == '') then
          local vars = type(data.config.vars) == 'table' and data.config.vars or {}
          local value = tonumber(vars[name]) or tonumber(v.val) or tonumber(v.default) or 0
          return { name = name, max = tonumber(v.max), value = value }
        end
      end
    end
    return nil
  end

  -- Sets a vehicle's Load Volume (the name loadVolume gave) to litres and respawns it where it
  -- stands with everything else as it was, as the game's own Apply does. The respawn leaves it as
  -- new. Returns true once the game accepted the respawn.
  function g:setLoadVolume(id, name, litres)
    local found, vehicle = pcall(env.objectById, id)
    if not found or not vehicle then return false, 'vehicle_required' end
    local vehicles = env.vehicles()
    if type(vehicles) ~= 'table' or type(vehicles.replaceVehicle) ~= 'function' then return false, 'respawn_unavailable' end
    local data = vehicleData(id)
    if not data then return false, 'config_unavailable' end
    local config = copy(data.config)
    config.vars = copy(type(data.config.vars) == 'table' and data.config.vars or {})
    config.vars[name] = litres
    local modelOK, model = pcall(function() return vehicle:getJBeamFilename() end)
    if not modelOK or type(model) ~= 'string' or model == '' then model = config.model end
    if type(model) ~= 'string' or model == '' then return false, 'config_unavailable' end
    local ok, why = replaceInPlace(vehicles, model, config, vehicle, id)
    if not ok then return false, 'respawn_failed', tostring(why) end
    return true
  end

  -- Makes where a vehicle stands now its reset point: the place the game puts it back when it resets it (its
  -- "original transform"). That point is otherwise where it was last reset or spawned, which after a long drive can be
  -- far away: a reset the player didn't ask for, such as BeamMP's when it sees a physics hiccup (multiplayer.lua
  -- onInstabilityDetected: obj:requestReset), then took the truck back there and left its trailers behind (#419).
  -- Done as BeamNG.Earth does when it moves the world (rebase.lua updateResetState): the vehicle's position and the
  -- rotation of its bounding box. Returns true when it was set.
  function g:pinReset(id)
    local found, vehicle = pcall(env.objectById, id)
    if not found or not vehicle then return false end
    local ok = pcall(function()
      local p = vehicle:getPosition()
      local r = vehicle:getSpawnWorldOOBB():getMatrix():toQuatF()
      vehicle:setOriginalTransform(p.x, p.y, p.z, r.x, r.y, r.z, r.w)
    end)
    return ok
  end

  -- Puts the player vehicle back on the road it was last on, as the game's recovery menu does.
  -- Returns true once the game was asked; the move happens a moment later.
  function g:toRoad(keepDamage)
    local vehicle = current()
    if not vehicle then return false, 'vehicle_required' end
    local ok, spawn = pcall(env.spawn)
    if not ok or type(spawn) ~= 'table' or type(spawn.teleportToLastRoad) ~= 'function' then return false, 'road_unavailable' end
    local moved, why = pcall(spawn.teleportToLastRoad, vehicle, keepDamage and {resetVehicle=false} or nil)
    if not moved then return false, 'road_failed', tostring(why) end
    return true
  end

  -- Whether the vehicle with this id is the unicycle the game's walking mode puts the player in.
  function g:isWalker(id)
    local ok, vehicle = pcall(env.objectById, id)
    if not ok or not vehicle then return false end
    local read, model = pcall(function() return vehicle:getJBeamFilename() end)
    return read and model == 'unicycle'
  end

  -- Whether the player is on foot, in the game's walking mode.
  function g:onFoot()
    local ok, walk = pcall(env.walk)
    if ok and type(walk) == 'table' and type(walk.isWalking) == 'function' then
      local asked, walking = pcall(walk.isWalking)
      if asked and walking == true then return true end
    end
    local _, id = current()
    return id ~= nil and self:isWalker(id)
  end

  -- How far the player, on foot, stands from the car with this id, in metres; nil when unreadable.
  function g:carDistance(carId)
    local walker = current()
    local ok, car = pcall(env.objectById, carId)
    if not walker or not ok or not car then return nil end
    local read, d = pcall(function()
      local a, b = walker:getPosition(), car:getPosition()
      return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2 + (a.z - b.z) ^ 2)
    end)
    return read and type(d) == 'number' and d == d and d or nil
  end

  -- Tows the car with this id to the player on foot: it is put down on its wheels TOW_AHEAD metres
  -- in front of them, by the game's safe teleport, which keeps it clear of walls and other cars,
  -- and the player is put back in it. Returns true once the car was moved.
  M.TOW_AHEAD = 4
  function g:towHere(carId, keepDamage)
    local walker = current()
    if not walker then return false, 'vehicle_required' end
    local found, car = pcall(env.objectById, carId)
    if not found or not car then return false, 'vehicle_gone' end
    local ok, spawn = pcall(env.spawn)
    if not ok or type(spawn) ~= 'table' or type(spawn.safeTeleport) ~= 'function' then return false, 'tow_unavailable' end
    local placed, why = pcall(function()
      local dir, at = walker:getDirectionVector(), walker:getPosition()
      local dx, dy = dir.x, dir.y
      local length = math.sqrt(dx * dx + dy * dy)
      if length < 1e-3 then dx, dy, length = 0, 1, 1 end
      dx, dy = dx / length, dy / length
      spawn.safeTeleport(car, env.point(at.x + dx * M.TOW_AHEAD, at.y + dy * M.TOW_AHEAD, at.z),
        env.upright(env.point(dx, dy, 0)),nil,nil,nil,nil,not keepDamage)
    end)
    if not placed then return false, 'tow_failed', tostring(why) end
    -- Back in the car: walking mode's own way in first, as it also puts the unicycle away.
    local walkOK, walk = pcall(env.walk)
    local inCar = walkOK and type(walk) == 'table' and type(walk.getInVehicle) == 'function' and pcall(walk.getInVehicle, car)
    if not inCar then pcall(env.enter, car) end
    return true
  end

  -- Puts the player in walking mode, beside the car, as the game's own get out does.
  function g:getOut()
    local ok, walk = pcall(env.walk)
    if not ok or type(walk) ~= 'table' or type(walk.setWalkingMode) ~= 'function' then return false, 'walk_unavailable' end
    local done, why = pcall(walk.setWalkingMode, true)
    if not done then return false, 'walk_failed', tostring(why) end
    return true
  end

  -- BeamNG's traffic counts the player's car among its own. Once the player gets out, it is an
  -- empty traffic car, and out of sight traffic respawns it on another road in a new paint. While
  -- the player is on foot the car is taken out of traffic, so it waits where it was left; it is
  -- given back once they are in it again. Returns true when the car was taken out.
  local parked
  function g:keepParked(carId)
    if carId == nil then return false end
    local ok, traffic = pcall(env.traffic)
    if not ok or type(traffic) ~= 'table' or type(traffic.getTrafficData) ~= 'function'
      or type(traffic.removeTraffic) ~= 'function' then return false end
    local read, data = pcall(traffic.getTrafficData)
    if not read or type(data) ~= 'table' or data[carId] == nil then return false end
    local done = pcall(traffic.removeTraffic, carId)
    if done then parked = carId end
    return done
  end

  -- Gives the car back to traffic once the player is in it again. Returns true when it was.
  function g:releaseParked()
    if parked == nil then return false end
    local _, id = current()
    if id ~= parked then return false end
    parked = nil
    local ok, traffic = pcall(env.traffic)
    if not ok or type(traffic) ~= 'table' or type(traffic.insertTraffic) ~= 'function' then return false end
    return (pcall(traffic.insertTraffic, id, true))
  end

  -- Replaces the player vehicle where it stands with a config: a .pc file path, such as the
  -- starter car, or a saved config table. Returns true once the game accepted the spawn. A car
  -- spawned from the same file is respawned too: it may have had parts changed since.
  function g:spawnConfig(model, config)
    local vehicle = current()
    if not vehicle then return false, 'vehicle_required' end
    local vehicles = env.vehicles()
    if type(vehicles) ~= 'table' or type(vehicles.replaceVehicle) ~= 'function' then return false, 'spawn_unavailable' end
    if type(config) ~= 'string' then config = copy(config) end
    local ok, why = pcall(vehicles.replaceVehicle, model, { config = config, keepOtherVehRotation = true }, vehicle)
    if not ok then return false, 'spawn_failed', tostring(why) end
    return true
  end

  -- Spawns a car for a player who has none, the way the game's vehicle menu does: where the camera is, and the player
  -- put in it. BeamMP drops a joining player into the world with no car, as a free camera. Returns true once the game
  -- spawned it; false with 'has_vehicle' when there already is one.
  function g:spawnFirst(model, config)
    if current() then return false, 'has_vehicle' end
    local vehicles = env.vehicles()
    if type(vehicles) ~= 'table' or type(vehicles.spawnNewVehicle) ~= 'function' then return false, 'spawn_unavailable' end
    local ok, car = pcall(vehicles.spawnNewVehicle, model, { config = config, autoEnterVehicle = true })
    if not ok then return false, 'spawn_failed', tostring(car) end
    if not car then return false, 'spawn_failed' end
    return true
  end

  -- A part's slot types: a 0.39 part's slotType is a string, or a list of them.
  local function slotTypes(part)
    local t = type(part) == 'table' and part.slotType or nil
    if type(t) == 'string' then return { t } end
    local out = {}
    if type(t) == 'table' then
      for _, v in ipairs(t) do if type(v) == 'string' then out[#out + 1] = v end end
    end
    return out
  end

  -- The names of every part the game has for a slot type. jbeam/io's slot map is asked first,
  -- then its per-slot list; both are guarded, as their shapes are not in the API dump.
  local function partsForSlot(jbeam, ioCtx, slotType, cache)
    if cache[slotType] then return cache[slotType] end
    local names = {}
    local function add(list)
      if type(list) ~= 'table' then return end
      for k, v in pairs(list) do
        if type(v) == 'string' then names[#names + 1] = v
        elseif type(k) == 'string' and v then names[#names + 1] = k end
      end
    end
    if cache.slotMap == nil then
      local ok, map = false, nil
      if type(jbeam.getAvailableSlotNameMap) == 'function' then ok, map = pcall(jbeam.getAvailableSlotNameMap, ioCtx) end
      cache.slotMap = ok and type(map) == 'table' and map or false
    end
    if cache.slotMap then add(cache.slotMap[slotType]) end
    if #names == 0 and type(jbeam.getAvailablePartNamesForSlot) == 'function' then
      local ok, list = pcall(jbeam.getAvailablePartNamesForSlot, ioCtx, slotType)
      if ok then add(list) end
    end
    cache[slotType] = names
    return names
  end

  -- Better parts for the player vehicle: for each fitted part whose slot category(slotType) names,
  -- the cheapest part of the same slot type with a higher jbeam value. Returns a list of
  -- { path, label, current, part, name, value }, or nil and a reason.
  function g:upgrades(category)
    local vehicle, id = current()
    if not vehicle then return nil, 'vehicle_required' end
    local data = vehicleData(id)
    if not data or type(data.config.partsTree) ~= 'table' then return nil, 'parts_unavailable' end
    local ok, jbeam = pcall(env.jbeam)
    if not ok or type(jbeam) ~= 'table' or type(jbeam.getPart) ~= 'function' or data.ioCtx == nil then
      return nil, 'parts_unavailable'
    end
    local function getPart(name)
      local partOK, part = pcall(jbeam.getPart, data.ioCtx, name)
      return partOK and type(part) == 'table' and part or nil
    end
    local cache, out = {}, {}
    local function visit(node)
      if type(node) ~= 'table' then return end
      local chosen = node.chosenPartName
      local part = type(chosen) == 'string' and chosen ~= '' and getPart(chosen) or nil
      local types = slotTypes(part)
      local label = category(types[1])
      if label then
        local currentValue = modPrices.part(chosen, tonumber(type(part.information) == 'table' and part.information.value)) or 0
        local best
        for _, name in ipairs(partsForSlot(jbeam, data.ioCtx, types[1], cache)) do
          if name ~= chosen then
            local candidate = getPart(name)
            local info = candidate and candidate.information
            local value = modPrices.part(name, type(info) == 'table' and tonumber(info.value) or nil)
            local fits = false
            for _, t in ipairs(slotTypes(candidate)) do if t == types[1] then fits = true end end
            if fits and value and value == value and value > currentValue and value ~= math.huge
                and (not best or value < best.value) then
              best = { path = tostring(node.path or node.id or ''), label = label, current = chosen, part = name,
                name = type(info.name) == 'string' and info.name or name, value = value }
            end
          end
        end
        if best then out[#out + 1] = best end
      end
      if type(node.children) == 'table' then
        for _, child in pairs(node.children) do visit(child) end
      end
    end
    visit(data.config.partsTree)
    return out
  end

  -- The truck's slots a loot drop can fill (lootDrops.lua): each filled slot whose part can drop, with the parts that
  -- could go there instead. { { path, kind, replaces, value, options = { { part, name, value } } } }, or nil when the
  -- truck's parts can't be read.
  function g:lootSlots()
    local _, id = current()
    if id == nil then return nil end
    local data = vehicleData(id)
    if not data or type(data.config.partsTree) ~= 'table' then return nil end
    local ok, jbeam = pcall(env.jbeam)
    if not ok or type(jbeam) ~= 'table' or type(jbeam.getPart) ~= 'function' or data.ioCtx == nil then return nil end
    local loot = require('earthFreight/lootDrops')
    local function getPart(name)
      local partOK, part = pcall(jbeam.getPart, data.ioCtx, name)
      return partOK and type(part) == 'table' and part or nil
    end
    local function info(part, name)
      local i = part and part.information
      local value = modPrices.part(name, type(i) == 'table' and tonumber(i.value) or nil)
      if not value or value ~= value or value == math.huge or value < 0 then value = 0 end
      local title = type(i) == 'table' and type(i.name) == 'string' and i.name ~= '' and i.name or name
      return value, title
    end
    local cache, out = {}, {}
    local function visit(node, depth, key)
      if type(node) ~= 'table' or depth > 64 then return end
      local chosen = node.chosenPartName
      local part = type(chosen) == 'string' and chosen ~= '' and getPart(chosen) or nil
      local types = slotTypes(part)
      local kind = depth > 1 and part and #types > 0 and loot.kindOf(types, node.id or key,
        type(part.information) == 'table' and part.information.description or nil)
      if kind then
        local options, seen = {}, {}
        for _, slotType in ipairs(types) do
          for _, name in ipairs(partsForSlot(jbeam, data.ioCtx, slotType, cache)) do
            if name ~= chosen and not seen[name] then
              local candidate = getPart(name)
              for _, t in ipairs(slotTypes(candidate)) do
                if t == slotType then
                  local value, title = info(candidate, name)
                  options[#options + 1] = { part = name, name = title, value = value }
                  seen[name] = true
                  break
                end
              end
            end
          end
        end
        if #options > 0 then
          local value, title = info(part, chosen)
          out[#out + 1] = { path = tostring(node.path or node.id or ''), kind = kind, replaces = title, value = value,
            options = options }
        end
      end
      if type(node.children) == 'table' then
        for childKey, child in pairs(node.children) do visit(child, depth + 1, childKey) end
      end
    end
    visit(data.config.partsTree, 1)
    table.sort(out, function(a, b) return a.path < b.path end)
    return out
  end

  -- Fits one part in the slot at this path and respawns the vehicle where it stands, which also
  -- mends every part. The new part's own slots are left for the game to fill with its defaults.
  -- Returns true once the game accepted the respawn.
  function g:fitPart(path, partName)
    local vehicle, id = current()
    if not vehicle then return false, 'vehicle_required' end
    local data = vehicleData(id)
    if not data or type(data.config.partsTree) ~= 'table' then return false, 'config_unavailable' end
    local config = copy(data.config)
    -- The slot's name is its key in the parent's children (and its id, when the node has one).
    local found, slotName
    local function visit(node, key)
      if type(node) ~= 'table' or found then return end
      if tostring(node.path or node.id or '') == path then found, slotName = node, node.id or key; return end
      if type(node.children) == 'table' then
        for childKey, child in pairs(node.children) do visit(child, childKey) end
      end
    end
    visit(config.partsTree)
    if not found then return false, 'slot_not_found' end
    found.chosenPartName, found.children = partName, nil
    -- The flat parts list, by slot name or path, is kept in step with the tree.
    if type(config.parts) == 'table' then
      for slot in pairs(config.parts) do
        if slot == path or slot == slotName then config.parts[slot] = partName end
      end
    end
    return g:repair(config)
  end

  -- Trailers. The player's trailer is a vehicle of its own, spawned behind their car. Every call is
  -- guarded: a missing or changed game function makes it fail without touching the money.

  function g:depotVehicleGeometry(id)
    local ok, geometry = pcall(function()
      local obj = env.objectById(id)
      local p, dir, box = obj:getPosition(), obj:getDirectionVector(), obj:getSpawnWorldOOBB()
      local half, centre = box:getHalfExtents(), box:getCenter()
      return { x = p.x, y = p.y, z = p.z, cx = centre.x, cy = centre.y, cz = centre.z,
        halfWidth = half.x, halfLength = half.y, halfHeight = half.z, speed = obj:getVelocity():length(),
        heading = math.deg(math.atan2(dir.x, dir.y)) % 360 }
    end)
    if ok then return geometry end
  end

  function g:spawnDepotAsset(model, config, x, y, z, heading, enterable)
    local vehicles = env.vehicles()
    if not vehicles or not vehicles.spawnNewVehicle then return nil, 'BeamNG vehicle spawning is unavailable.' end
    local ok, vehicle = pcall(function()
      local r = math.rad(heading)
      return vehicles.spawnNewVehicle(model, { config = copy(config), autoEnterVehicle = false, centeredPosition = true,
        pos = env.point(x, y, z + 0.08), rot = env.upright(env.point(math.sin(r), math.cos(r), 0)) })
    end)
    if not ok or not vehicle then return nil, 'BeamNG refused the parking spawn or configuration.' end
    local id = vehicle:getID()
    pcall(function()
      vehicle.playerUsable = false
    end)
    return id
  end

  -- Never move a linked unit separately. Only correct a newly placed unit
  -- below its checked pad, preserving the engine's horizontal pose and rotation.
  function g:raiseDepotUnit(id, frame, pad, offset)
    local ok, lifted, why = pcall(function()
      local v = env.objectById(id)
      if not v then return false, 'vehicle unavailable' end
      for _, pair in ipairs(env.vehicles().attachedCouplers or {}) do
        if pair[1] == id or pair[2] == id then return false end
      end
      local p, box = v:getPosition(), v:getSpawnWorldOOBB()
      local floor = math.huge
      for _, i in ipairs({0, 3, 4, 7}) do
        floor = math.min(floor, box:getPoint(i).z)
      end
      local lift = frame.z - floor
      if not (lift > 0.15 and lift <= 12) then return false end
      local layout = require('earthFreight/depotLayout')
      local localPad = layout.frame(pad.x, pad.y, 0, pad.heading)
      local x, y = layout.localPoint(localPad, layout.localPoint(frame, p.x, p.y))
      if math.abs(x) > pad.width/2 or y < -pad.length or y > (pad.front or 5) then
        return false, 'vehicle outside checked lane'
      end
      local reference = p.z - floor
      if offset and math.abs(offset - reference) < 0.25 then reference = math.max(reference, offset) end
      local matrix = v:getRefNodeMatrix()
      matrix:setPosition(env.point(p.x, p.y, frame.z + reference + 0.05))
      v:setTransform(matrix)
      return true
    end)
    if not ok then return false, tostring(lifted) end
    return lifted, why
  end

  function g:holdDepotTruck(id, held)
    local ok, done = pcall(function()
      local vehicle = env.objectById(id)
      if not vehicle then return false end
      vehicle:queueLuaCommand(held and 'controller.setFreeze(1)' or 'controller.setFreeze(0)')
      return true
    end)
    return ok and done
  end

  function g:enableDepotAsset(id, usable, enterable)
    local ok, activated = pcall(function()
      local vehicle = env.objectById(id)
      if not vehicle then return false end
      vehicle.playerUsable = usable or enterable == true
      vehicle:queueLuaCommand(usable and 'controller.setFreeze(0)' or 'controller.setFreeze(1)')
      return true
    end)
    return ok and activated == true
  end

  -- The length of a vehicle, in metres, from its bounding box; nil when unreadable.
  local function length(vehicle)
    local ok, l = pcall(function()
      local box = vehicle:getSpawnWorldOOBB()
      local half = box:getHalfExtents()
      return math.max(half.x, half.y) * 2
    end)
    return ok and type(l) == 'number' and l == l and l > 0 and l < 100 and l or nil
  end

  -- How far behind the car a trailer is put down, between the car's tail and the trailer's nose.
  M.TRAILER_GAP = 1
  -- A trailer whose length cannot be read is put this far behind the car's middle.
  M.TRAILER_BACK = 12

  -- Spawns a trailer config (a .pc path) behind the player vehicle, facing the same way, and asks
  -- both to couple once it is close. The player stays in their car. Returns the trailer's id once
  -- the game spawned it.
  -- With behindId, behind that vehicle instead (the last trailer of a road train), coupling to it.
  function g:spawnTrailer(model, config, behindId, beforeHitch)
    local player = current()
    local car = player
    if behindId ~= nil then
      local found, other = pcall(env.objectById, behindId)
      car = found and other or nil
    end
    if not car then return nil, 'vehicle_required' end
    local vehicles = env.vehicles()
    if type(vehicles) ~= 'table' or type(vehicles.spawnNewVehicle) ~= 'function' then return nil, 'spawn_unavailable' end
    local ok, result = pcall(function()
      local dir, at = car:getDirectionVector(), car:getPosition()
      local dx, dy = dir.x, dir.y
      local size = math.sqrt(dx * dx + dy * dy)
      if size < 1e-3 then dx, dy, size = 0, 1, 1 end
      dx, dy = dx / size, dy / size
      local back = M.TRAILER_BACK
      local rotation = env.upright(env.point(dx, dy, 0))
      local trailer = vehicles.spawnNewVehicle(model, { config = config, pos = env.point(at.x - dx * back, at.y - dy * back, at.z + 0.5),
        rot = rotation, autoEnterVehicle = false, cling = true })
      if not trailer then return nil end
      -- Now its length is known: nose up to the car's tail, with a small gap.
      local carLength, trailerLength = length(car), length(trailer)
      if carLength and trailerLength then
        back = carLength / 2 + M.TRAILER_GAP + trailerLength / 2
        local spawn = env.spawn()
        if type(spawn) == 'table' and type(spawn.safeTeleport) == 'function' then
          spawn.safeTeleport(trailer, env.point(at.x - dx * back, at.y - dy * back, at.z), rotation)
        end
      end
      return trailer:getID()
    end)
    if not ok then return nil, 'spawn_failed', tostring(result) end
    if result == nil then return nil, 'spawn_failed' end
    -- If the game put the player in the trailer anyway, back to the car.
    local _, nowId = current()
    if nowId == result and player then pcall(env.enter, player) end
    if beforeHitch then beforeHitch(result) end
    g:hitch(result, behindId)
    return result
  end

  -- Asks the trailer and the player vehicle to couple as soon as their hitches touch, as the game's
  -- couple key does. Returns true once asked.
  -- With otherId, the trailer and that vehicle (the one ahead of it in a road train) instead.
  -- Match the engine's native coupled-node placement for the first settled restore attempt.
  function g:alignDepotCouplers(parentId, childId)
    local ok, result = pcall(function()
      local vehicles, spawn = env.vehicles(), env.spawn()
      local parent, child = env.objectById(parentId), env.objectById(childId)
      if not (vehicles and vehicles.getCouplerOffset and spawn and spawn.calculateRelativeVehiclePlacement
          and MatrixF and parent and child) then return 'native coupler offsets unavailable' end
      for _, link in ipairs(vehicles.attachedCouplers or {}) do
        if link[1] == childId or link[2] == childId then return 'trailer already attached' end
      end
      local parentOffset, childOffset
      for _, host in pairs(vehicles.getCouplerOffset(parentId) or {}) do
        for _, plug in pairs(vehicles.getCouplerOffset(childId) or {}) do
          if host.couplerTag and host.couplerTag == plug.tag then
            if parentOffset then return 'more than one matching coupler pair' end
            parentOffset, childOffset = host, plug
          end
        end
      end
      if not parentOffset then return 'no matching engine coupler offsets' end
      local matrix = spawn.calculateRelativeVehiclePlacement(parent:getRefNodeMatrix(),
        env.point(parentOffset.x, parentOffset.y, parentOffset.z),
        env.point(childOffset.x, childOffset.y, childOffset.z), MatrixF(true))
      local target, old = matrix:getColumn(3), child:getPosition()
      if (target - old):length() > 8 or math.abs(target.z - old.z) > 1.2 then return 'coupler target outside the safe placement tolerance' end
      child:setTransform(matrix)
      child:resetBrokenFlexMesh()
      return 'native coupler offsets applied'
    end)
    return ok and result or 'native coupler alignment API refused the request'
  end

  function g:hitch(trailerId, otherId)
    local car = current()
    if otherId ~= nil then
      local found, other = pcall(env.objectById, otherId)
      car = found and other or nil
    end
    local found, trailer = pcall(env.objectById, trailerId)
    if not car or not found or not trailer then return false end
    local command = 'if beamstate and beamstate.activateAutoCoupling then beamstate.activateAutoCoupling() end'
    pcall(function() trailer:queueLuaCommand(command) end)
    pcall(function() car:queueLuaCommand(command) end)
    return true
  end

  -- Whether a vehicle with this id is still in the world.
  function g:exists(id)
    if id == nil then return false end
    local ok, vehicle = pcall(env.objectById, id)
    return ok and vehicle ~= nil
  end

  -- Takes the vehicle with this id out of the world. Returns true once it is gone.
  function g:removeVehicle(id)
    local ok, vehicle = pcall(env.objectById, id)
    if not ok or not vehicle then return true end
    local done = pcall(function() vehicle:delete() end)
    return done
  end

  -- The cargo containers of a vehicle (its jbeam's cargoStorage): a list of { kind, capacity },
  -- kind being 'parcel', 'fluid' or 'dryBulk'. Empty when there are none or they are unreadable.
  function g:cargoStorage(id)
    local data = vehicleData(id)
    local storage = data and type(data.vdata) == 'table' and data.vdata.cargoStorage or nil
    local out = {}
    for _, c in pairs(type(storage) == 'table' and storage or {}) do
      local capacity = type(c) == 'table' and tonumber(c.capacity) or nil
      if capacity and capacity == capacity and capacity > 0 and capacity < 1e6 then
        local kind
        for _, t in pairs(type(c.cargoTypes) == 'table' and c.cargoTypes or {}) do
          local text = type(t) == 'string' and t:lower() or ''
          if text:find('fluid', 1, true) then kind = 'fluid'
          elseif text:find('bulk', 1, true) then kind = kind or 'dryBulk'
          elseif text:find('parcel', 1, true) then kind = kind or 'parcel' end
        end
        if kind then out[#out + 1] = { kind = kind, capacity = capacity } end
      end
    end
    return out
  end

  -- Opens the game's own parts menu on the vehicle the player is in. Returns true once asked.
  function g:openPartsMenu()
    local vehicles = env.vehicles()
    if type(vehicles) ~= 'table' or type(vehicles.openPartsSelectorUI) ~= 'function' then return false end
    return (pcall(vehicles.openPartsSelectorUI))
  end

  -- Puts the player back in the vehicle with this id, if it still exists.
  function g:enter(id)
    local ok, vehicle = pcall(env.objectById, id)
    if not ok or not vehicle then return false, 'vehicle_gone' end
    local entered, why = pcall(env.enter, vehicle)
    if not entered then return false, 'enter_failed', tostring(why) end
    return true
  end

  return g
end

return M
