local location = require('earthFreight/location')
local home = require('earthFreight/home')
local depotPlacement = require('earthFreight/depotPlacement')
local depotLayout = require('earthFreight/depotLayout')
local fleet = require('earthFreight/fleet')
local depotFleet = require('earthFreight/depotFleet')

local config = require('earthFreight/infrastructureConfig')
local infra = require('earthFreight/infrastructure')
local fuelService = require('earthFreight/corporationFuel')
local arrival=require('earthFreight/depotArrival')
local words=require('earthFreight/depotWords')
local M = {}
-- Survey once per committed geometry. Never let an unavailable approach
-- interrupt payment, construction rollback or saving an existing depot.
local function survey(c)
  local site=c.depotSite
  if not site or not site.depot or not c.adapter.depotTerrainReady then return end
  c.surveyedDepot=site.depot
  local ok,point=pcall(arrival.find,c,site,true)
  if not ok and log then log('W','wwDepot',tostring(point)) end
end
function M.attach(c)
  depotFleet.attach(c)
  require('earthFreight/depotNeighbours').attach(c)
  if c.adapter.depotFrame then
    local site=c.adapter.depotSite and c.adapter:depotSite()
    c.depotSharedSite=site
    c.depot = depotPlacement.new(c.adapter,site)
    c.pumpRuntime = depotPlacement.new(c.adapter,site,'fuel')
    local clear=c.depot.clear
    function c.depot:clear()
      c.pumpRuntime:clear()
      clear(self)
    end
  end
  function c:resolveInfrastructure()
    local record = self.infrastructure
    self.suspended = record and (self.corp or record.parent ~= infra.key(self.property)) or nil
    self.pumpSite = record and not self.suspended and record.pump or nil
    self.stock = record and not self.suspended and record.stock or nil
    self.bulkLoad = self.stock and self.stock.shipment or nil
    self.depotSite = record and not self.suspended and record.site or nil
  end

  local camera=require('earthFreight/depotCamera')
  local function moveProblem(c,redevelop)
    local old=c.depotSite
    if not old or not redevelop and old.depot.version~=4 then return 'Install a current layout before relocation.' end
    if c.depot.driveJob then return 'Finish the driveway rebuild first.' end
    if c.bulkLoad or c.stock and c.stock.shipment then return 'Finish the fuel replenishment before relocation.' end
    if c.depotVehicleSwitch or c.depotSpawningAsset or c.depotParkingCandidate then
      return 'Finish fleet retrieval or trailer parking first.'
    end
    if c.load or c.pendingFreightTake or c.refuelPending or c.insideDepotRigHold then
      return 'Finish freight, refuelling and rig operations before moving.'
    end
    if not c:canMoveDepotFleet() then return 'Finish retrieving or uncoupling parked vehicles.' end
    if (depotLayout.distanceToFootprint(old,c.lastSample) or math.huge)<2 then return 'Leave the old foundation before moving it.' end
    if c.depot.frame then
      local bounds=depotLayout.rectangles(old.depot.bays,depotLayout.savedDesign(old.depot))
      for _,v in ipairs(c.adapter:depotVehicles()) do
        local x,y=depotLayout.localPoint(c.depot.frame,v.x,v.y)
        if not c:depotParkedVehicle(v.id) and depotLayout.contains(bounds,x,y,
            c.adapter.depotVehicleRadius and c.adapter:depotVehicleRadius(v.id) or 12) then
          return 'Move active vehicles off the old foundation and approaches.'
        end
      end
    end
  end

  local function price(design,moving,redevelop)
    if moving and not redevelop then return config.relocationPrice end
    return depotLayout.price(design)
  end

  function c:depotProblem(pump,moving,design,redevelop)
    if not self.depot then return 'Physical depots are not available in this game.' end
    if not self.property or self.corp or self.suspended then return 'An active owned base is required.' end
    if pump and not self.depotSite then return 'Purchase a physical depot first.' end
    if pump and self.stock then return 'Fuel facility already installed.' end
    if moving then
      local reason=moveProblem(self,redevelop)
      if reason then return reason end
    end
    if not moving and not pump and self.depotSite then return 'You already own a depot here.' end
    if self.state ~= 'READY' or not self.arrived or self.hire or self.stranded or self.booking or self.pendingCar then return 'Finish your current vehicle operation first.' end
    local cost=pump and config.fuelPrice or price(design,moving,redevelop)
    if cost and not self:canAfford(cost) then return 'Insufficient funds.' end
    if self.onFoot then
      if not self.footCar or (location.distance(self.lastSample,self.footCar) or math.huge)>260 then return 'Stay near your vehicle.' end
    elseif not self.odometer:stopped() then return 'Stop to place the depot.' end
    local here = self.lastSample
    if not (here and here.valid and location.valid(here)) then return 'Waiting for a valid position.' end
    return nil
  end

  function c:constructStation(d)
    local depot=self.depot
    local objects=require('earthFreight/depotObjects')
    if not d or not d.fuelSocket then return 'No fuel socket on this layout.' end
    if not depot.verified or not depot.mesh then return 'Approach the depot and wait for collision checks.' end
    if not objects.stationClear(self,d.fuelSocket) then return 'Clear vehicles from the station beside the shed.' end
    local why
    depot.mesh.station,why=objects.pump(depot.frame,d.fuelSocket)
    if not objects.stationAlive(depot.mesh,d.fuelSocket) then
      return 'Station assembly failed. '..tostring(why or 'Check West Coast USA assets.')
    end
  end

  -- Online: a yard has to keep clear of every other player's depot too (their base circles can overlap ours).
  local function neighbourProblem(c,circle,point,heading,count,design)
    local bases=c.mp and c.mp.state=='server' and c.mp.bases
    for _,n in ipairs(bases and require('earthFreight/depotNeighbours').near(bases,point,5000) or {}) do
      local why=infra.validate(circle,point,heading,count,design,n.site)
      if why then return why=='Leave clearance around the other installation.' and "Too close to another player's depot." or why end
    end
  end

  local function startDrive(c)
    local site=c.depotSite
    if not site or not c.arrived or c.stranded or c.booking or c.hire then return false end
    return c.depot:startDrive(site,c.clock,true,function(design)
      return infra.validate(c:baseCircle(),site,site.depot.heading,site.depot.bays,design,c.pumpSite)
    end)
  end

  function c:depotCommand(action)
    if not self.depot then return false end
    if self.infrastructure then self:resolveInfrastructure() end
    if action=='rebuildDriveway' then
      local started=startDrive(self)
      self.homeFeedback=started and 'Checking road access...' or 'Wait for a loaded depot with a selected gate and finish other construction.'
      return started
    end
    local current=self.depot.preview
    if current and camera.adjust(current,action,self.clock) then return true end
    if current and (action=='socket' or action=='relocate' or action:match('^start') or action:match('^approve') or action:match('^replace')) then return false end
    local choice=action:match('^replace:([a-z]+)$')
    local approved=action:match('^approve:([a-z]+)$')
    local redevelop=approved or current and current.redevelop
    local moving=redevelop or action=='relocate' or current and current.relocating
    if choice or approved then
      local id=choice or approved
      local d=depotLayout.design(id,4)
      if not self.depotSite or not d or not d.capacity or not depotLayout.price(d)
          or self.depotSite.depot.layout==id and self.depotSite.depot.version==4 then return false end
      if choice then
        self.infrastructure.selection=id
        self.homeFeedback='Drive to where you want the new yard, inside your base circle, then press Choose a spot.'
        return true
      end
      if self.infrastructure.selection~=approved then return false end
    end
    if action=='withdraw' and self.infrastructure then self.infrastructure.selection=nil; self.homeFeedback='Layout change cancelled.'; return true end
    local depot=self.depot
    if action=='socket' then
      local d=self.depotSite and depotLayout.savedDesign(self.depotSite.depot)
      local problem=self:depotProblem(true)
      if not problem then problem=self:constructStation(d) end
      if problem then self.homeFeedback=problem; return false end
      if not self:spend(config.fuelPrice,'fuel_install') then
        require('earthFreight/depotObjects').removeStation(depot.mesh)
        return false
      end
      self.homeFeedback='Fuel station built. Stop beside a pump and refuel from Garage.'
      -- Only a completed purchase includes starter stock. Inventory is stored in ml.
      local purchased=fuelService.new(true)
      purchased.diesel,purchased.gasoline=500000,500000
      self.infrastructure.stock=purchased
      self:resolveInfrastructure()
      self:saveNowOrSoon('installing pump')
      return true
    end
    if action=='pump' or action=='start:pump' or action=='layout:pump' then return false end
    if action == 'navigate' and self.depotSite and self.adapter.setDestination then
      if self.bulkLoad then return fuelService.navigate(self) end
      local entry=(depotLayout.savedDesign(self.depotSite.depot) or {}).entrance
      self.depotGps=entry and depotLayout.geographicPoint(self.depotSite,entry.x,entry.y)
        or depotLayout.resumeApproaches(self.depotSite,self.lastSample)[1].point
      self.depotGps.name='Physical depot entrance'
      return self.adapter:setDestination(self.depotGps,self.depotGps.name)
    end
    if action == 'cancel' then
      depot:cancel()
      self.homeFeedback = 'Cancelled. Nothing was paid.'
      return true
    end
    local selected = approved or action:match('^start:(%w+)$')
    if action~='relocate' and action ~= 'start' and not selected and action ~= 'confirm' then
      local sample = self.lastSample
      return sample and sample.valid and depot:adjust(action, sample) or false
    end
    if action=='relocate' and self.depotSite then selected=self.depotSite.depot.layout end
    local design=current and current.design or depotLayout.design(selected or depotLayout.DEFAULT,depotLayout.VERSION)
    if not design or not price(design,moving,redevelop) then return false end
    local problem = self:depotProblem(false,moving,design,redevelop)
    if redevelop and not problem then
      if self.stock and self.stock.socket and not design.fuelSocket then problem='Replacement needs a fuel socket.' end
      local issues=require('earthFreight/depotClearance').validate(design,design.capacity)
      problem=problem or issues[1]
    end
    if problem then
      self.homeFeedback = problem
      if action == 'confirm' and (depot.staged or depot.preview and depot.preview.clearing) then depot:cancel() end
      return false
    end
    if action=='relocate' or action == 'start' or selected then
      if redevelop then
        local plan,why=self:replacementParking(design,design.capacity)
        if not plan then self.homeFeedback=why; return false end
      end
      depot:aim(self.lastSample, fleet.BOUGHT_SLOTS * home.CORP_MAX, design)
      local p=depot.preview
      if moving then
        p.relocating,p.redevelop=self.depotSite,redevelop
        if not redevelop then p.bays=self.depotSite.depot.bays end
      end
      p.validateSite=function(design)
        local circle=self:baseCircle()
        local reason=infra.validate(circle,p.point,p.heading,p.bays,design,self.pumpSite)
          or neighbourProblem(self,circle,p.point,p.heading,p.bays,design)
        if reason then return reason end
        if p.relocating and not p.redevelop and infra.validate(circle,p.point,p.heading,p.bays,design,p.relocating) then
          return 'Choose a location clear of the old depot.'
        end
      end
      if self.adapter.planDepotAccess and not camera.open(p,self.clock,self.footCarId) then
        depot:cancel()
        self.homeFeedback='The placement camera couldn\'t open. Stop, get out and try again from the normal camera.'
        return false
      end
      if redevelop then
        self:clearDepotFleet()
        if next(self.depotFleetObjects or {}) then
          depot:cancel()
          self.homeFeedback='Put away or drive off the trailers you took out first.'
          return false
        end
      end
      p.aerialEntry=p.camera and p.camera.fromCar or nil
      self.homeFeedback = nil
      return true
    end
    local preview = depot.preview
    if not preview or not preview.fixed then return false end
    if redevelop and not depot.staged and not preview.clearing and preview.state~='valid' and preview.state~='clearance' then return false end
    local why = preview.validateSite(preview.plan or preview.design)
    if moving and preview.relocating~=self.depotSite then depot:cancel(); return false end
    if why then depot:reject(why,self.clock); return false end
    if not depot.staged then
      local _, _, failure = depot:build(self.clock, self.lastSample)
      if type(failure) == 'string' then self.diag:event('depot_build_failed', failure, 'W') end
    end
    if not depot:constructionReady(self.clock) then return false end
    local stage = depot.staged
    local spot, data, mesh, frame = stage.point, stage.data, stage.mesh, stage.frame
    local built=depotLayout.savedDesign(data)
    local failure=infra.validate(self:baseCircle(),spot,data.heading,data.bays,built,self.pumpSite)
      or neighbourProblem(self,self:baseCircle(),spot,data.heading,data.bays,built)
    local parking
    if moving then
      if redevelop then
        if data.layout~=redevelop or data.bays~=design.capacity then depot:cancel(); return false end
        local reason
        parking,reason=self:replacementParking(built,data.bays)
        if not parking then depot:reject(reason,self.clock); return false end
      else
        failure=failure or infra.validate(self:baseCircle(),spot,data.heading,data.bays,built,self.depotSite)
      end
      if failure then depot:reject(failure,self.clock); return false end
      if self.stock and self.stock.socket then
        local objects=require('earthFreight/depotObjects')
        if not mesh.station then mesh.station=objects.pump(frame,built.fuelSocket) end
        if not objects.stationAlive(mesh,built.fuelSocket) then
          depot:reject('Station reconstruction failed. Original depot retained.',self.clock)
          return false
        end
      end
      self:clearDepotFleet()
      if next(self.depotFleetObjects or {}) then depot:reject('Parked vehicles still in use.',self.clock); return false end
    end
    local cost=price(built,moving,redevelop)
    if failure or not cost then depot:cancel(); return false end
    local replacement=location.copy(spot)
    replacement.depot=data
    data.parkingRevision=81
    local label=redevelop and 'depot_redevelopment' or moving and 'depot_relocation' or 'physical_depot'
    if not depot:use(replacement,mesh,frame,function() return cost==0 or self:spend(cost,label) end) then
      self.homeFeedback='Couldn\'t finish building. Nothing was paid.'
      return false
    end
    self.infrastructure = self.infrastructure or {version=1,parent=infra.key(self.property)}
    self.depotSite=replacement
    self.infrastructure.selection=nil
    if parking then self:applyDepotParking(parking) end
    self.infrastructure.site = self.depotSite
    survey(self)
    if moving then
      local old=self.depotGps
      self.depotGps=nil
      if old and self.adapter.clearJobDestination then pcall(self.adapter.clearJobDestination,self.adapter,old) end
    end
    self.homeFeedback = redevelop and ('Depot redeveloped for $'..cost..'.') or moving and 'Depot relocated.' or 'Depot purchased for $'..cost..'.'
    self.diag:event('depot_placed', string.format('%.6f, %.6f | heading %d | %d bays', spot.latitude, spot.longitude,
      math.floor(data.heading + 0.5), data.bays))
    self:saveNowOrSoon('placing your depot')
    if self.onFoot and not preview.aerialEntry then self.homeFeedback = 'Depot built! Get back in your truck and stop, so the game saves it.' end
    return true
  end

  function c:careerSavePose(sample)
    local pose = location.copy(sample)
    pose.heading = sample.heading
    local property = self.depotSite
    -- Keep a rig saved at the standalone pump clear of its reconstructed slab.
    if self.pumpSite and self.pumpSite.depot and depotLayout.distanceToFootprint(self.pumpSite,sample)==0 then
      for _,choice in ipairs(depotLayout.resumeApproaches(self.pumpSite,sample)) do
        if (not property or depotLayout.distanceToFootprint(property,choice.point)>42)
            and self.adapter.depotSafeApproach and self.adapter:depotSafeApproach(choice.point) then
          local outside=location.copy(choice.point)
          outside.heading=sample.heading
          return outside
        end
      end
    end
    if not property or not property.depot or depotLayout.distanceToFootprint(property, sample) ~= 0 then return pose end
    pose.depotHome = depotLayout.homeIdentity(property)
    if not self.garage or not self.garage.depotVehicleGeometry then return pose end
    local vehicle = sample.vehicle
    if not vehicle or not vehicle.id then return pose end
    local ids = { vehicle.id }
    if self.trailerOut and self.trailerOut.hitched then ids[#ids + 1] = self.trailerOut.id end
    for _, element in ipairs(self.train or {}) do
      if element.out.hitched then ids[#ids + 1] = element.out.id end
    end
    local length, width = 0, 0
    for _, id in ipairs(ids) do
      local geometry = self.garage:depotVehicleGeometry(id)
      if not geometry then return pose end
      if id == vehicle.id and self.depot.verified and self.depot.frame and location.finite(geometry.z) then
        local offset = geometry.z - self.depot.frame.z
        if offset > 0 and offset <= 4 then pose.depotOffset = offset end
      end
      length, width = length + 2 * geometry.halfLength + 1.2, math.max(width, 2 * geometry.halfWidth)
    end
    pose.rigLength, pose.rigWidth = length, width
    return pose
  end

  function c:prepareDepotResume()
    self.depotResume, self.lastDepotResume, self.insideDepotRigHold = nil, nil, nil
    if not self.depot or self.mode ~= 'resume' or not self.depotSite or not self.depotSite.depot then return end
    local distance = depotLayout.distanceToFootprint(self.depotSite, self.startupTarget)
    if not distance or distance > 0 then return end
    local choices = depotLayout.resumeApproaches(self.depotSite, self.startupTarget)
    -- Only offer targets outside the saved yard, even before its mesh exists.
    for i = #choices, 1, -1 do
      if (depotLayout.distanceToFootprint(self.depotSite, choices[i].point) or 0) < 42 then
        table.remove(choices, i)
      end
    end
    if not choices[1] then
      local data = self.depotSite.depot
      local w, h = depotLayout.dimensions(data.bays, depotLayout.savedDesign(data))
      choices[1] = { point = depotLayout.geographicPoint(self.depotSite, w + 60, h + 60) }
    end
    local profile = self.profile or {}
    local saved = profile.resume or self.startupTarget
    local coupled = (profile.trailer and profile.trailer.stored == false) or (profile.train and #profile.train > 0)
    local identity = depotLayout.homeIdentity(self.depotSite)
    local reason
    if saved.depotHome and saved.depotHome ~= identity then reason = 'The saved depot identity does not match this site.'
    elseif not self.adapter.depotHomePad or not self.adapter.depotRestoreVehicle then reason = 'The engine cannot verify an internal assembly spawn.'
    elseif coupled and not saved.rigLength then reason = 'This saved rig has no measured envelope for a safe assembly spawn.' end
    local pads = not reason and depotLayout.homePads(self.depotSite, saved.rigLength, saved.rigWidth) or {}
    if not reason and not coupled and self.depotSite.depot.layout == 'micro' then
      pads = depotLayout.microResumePads(self.depotSite, saved)
    end
    if #pads == 0 and not reason then reason = 'No assembly position fits the saved rig.' end
    self.depotResume = { saved = saved, choices = choices, pads = pads, mode = reason and 'exterior' or 'staging',
      identity = identity, reason = reason, expectedTrain = #(profile.train or {}), expectedLead = coupled and true or nil }
    self.lastDepotResume = self.depotResume
    self.startupTarget = choices[1].point
    self.diag:event('depot_resume', 'inside: ' .. (reason or 'staging for assembly'))
  end

  -- A driveway probe can fail while the entire assembly lane is sound.
  -- Only use the current mesh, with the lane's own full-length collision checks.
  local function resumeFrame(c)
    local d = c.depot
    if not d.frame or not (d.mesh or d.verified) then return end
    local x, y, z = c.adapter:depotFrame(c.depotSite, c.depotSite.depot.height)
    if location.finite(x) and location.finite(y) and location.finite(z)
        and math.abs(x-d.frame.x) + math.abs(y-d.frame.y) + math.abs(z-d.frame.z) < 0.06 then
      return d.frame
    end
  end

  function c:depotArrivalReady(sample)
    local resume = self.depotResume
    if not resume then return true end
    if resume.mode == 'placing_home' then
      if resumeFrame(self) == resume.frame and (location.distance(resume.pad.pose, sample) or math.huge) < 1
          and (not self.adapter.depotRestoredPose
          or self.adapter:depotRestoredPose(resume.pad.pose, resume.expectedZ)) then
        resume.mode, self.startupTarget = 'restoring_rig', resume.pad.pose
        self.insideDepotRigHold = resume
        resume.rigDeadline = self.clock + 35
        return true
      end
      if self.clock < resume.deadline then return false end
      resume.pad, resume.frame = nil, nil
      resume.mode, resume.reason = 'exterior', 'The vehicle did not reach the validated assembly position.'
      self.diag:event('depot_resume_fallback', resume.reason, 'W')
      self:teleportToResume()
      return false
    end
    -- Start the budget at the approach, never while travelling or waiting for the server.
    resume.waitUntil = resume.waitUntil or self.clock + 12
    local distance = depotLayout.distanceToFootprint(self.depotSite, sample)
    if not distance or distance < 42 or self.onFoot then
      self.teleportFeedback = 'Stop in your vehicle clear of the yard or teleport to the approach again.'
      return false
    end
    local a = self.adapter
    local expired = self.clock >= resume.waitUntil
    local frame = not expired and resume.mode == 'staging' and resumeFrame(self)
    if not frame and not self.depot.verified and not expired then
      self.teleportFeedback = 'Checking depot collision before restoring your rig.'
      return false
    end
    -- The assembly lane has its own collision checks. A slope beside the
    -- stand-in says nothing about the verified deck we are moving it onto.
    if frame then
      if resume.nextProbe and self.clock < resume.nextProbe then return false end
      resume.nextProbe = self.clock + 0.5
      resume.padDeadline = resume.padDeadline or self.clock + 5
      for _, pad in ipairs(resume.pads) do
        local z, reason = a:depotHomePad(frame, pad)
        if location.finite(z) and location.valid(pad.point) then
          local pose = location.copy(pad.point)
          pose.heading = (self.depotSite.depot.heading + pad.heading) % 360
          local moved, why = a:depotRestoreVehicle(pose, z)
          if moved then
            pad.pose, resume.pad, resume.expectedZ, resume.frame = pose, pad, z, frame
            self.diag:event('depot_resume_pad', pad.solo and 'saved Micro position' or 'assembly lane')
            resume.mode, resume.deadline, resume.reason = 'placing_home', self.clock + 3, nil
            self.teleportFeedback = 'Moving to the checked depot position.'
            return false
          end
          reason = why
        end
        resume.reason = reason
      end
      if self.clock < resume.padDeadline then
        self.teleportFeedback = resume.reason or 'Checking the depot assembly lane.'
        return false
      end
      resume.mode, resume.reason = 'exterior', resume.reason or 'No safe assembly position was found.'
    end
    if not expired and a.depotSafeApproach and not a:depotSafeApproach(sample) then
      self.teleportFeedback = 'Checking the depot approach. Stop on clear ground outside the yard.'
      return false
    end
    if expired and not resume.timedOut then
      resume.timedOut = true
      resume.reason = not self.depot.verified and 'Depot collision was not ready.'
        or 'The depot approach could not be surveyed.'
      self.diag:event('depot_resume_timeout', resume.reason, 'W')
      -- Try at most one surveyed alternate. If Earth refuses it, keep the
      -- current target so a valid landing here can still complete arrival.
      if a.depotSafeApproach and a:depotSafeApproach(sample) == false then
        local original = self.startupTarget
        for _, choice in ipairs(resume.choices) do
          local separation = location.distance(sample, choice.point)
          if separation > 2 and separation <= self.configuration.resumeRadiusMetres and a:depotSafeApproach(choice.point) then
            self.startupTarget = choice.point
            if self:teleportToResume() then
              resume.alternateUntil = self.clock + 5
              return false
            end
            self.startupTarget = original
            break
          end
        end
      end
    end
    if resume.alternateUntil and self.clock < resume.alternateUntil
        and location.distance(sample, self.startupTarget) > 2 then return false end
    -- A 16 m square survey can fail forever on a hill. Fall back to the
    -- actual Earth landing, never to an untested coordinate or the saved slab.
    if expired and (not sample.vehicle or not sample.vehicle.id
        or (sample.speed or 0) > 0.5 or (a.depotVehicleSettled and not a:depotVehicleSettled())) then
      self.teleportFeedback = 'Stop on clear ground outside the yard to restore your rig.'
      return false
    end
    resume.mode = 'exterior'
    self.diag:event('depot_resume_exterior', resume.reason or 'verified approach')
    -- Keep the existing save and coupling interlock through vehicle replacement.
    if self.profile.vehicle and self.profile.vehicle.config then
      self.insideDepotRigHold = resume
      resume.rigDeadline = self.clock + 35
    end
    return true
  end

  -- Replacement and safeTeleport both run BeamNG's ground placement.
  -- Check each newly spawned unit before the next unit hitches to it.
  function c:checkDepotSpawnHeight(id, trailer)
    local r = self.insideDepotRigHold
    if not r or r.mode ~= 'restoring_rig' or not r.pad or not self.garage.raiseDepotUnit
        or r.unfrozen or r.spawnFailed or resumeFrame(self) ~= r.frame then return end
    if not trailer then
      if r.checkedTruck or not self.vehicleProvided or self.partsCheckDue or self.ourRespawn
          or self.arrivingModel or not self.ownedParts or self.trailerOut then return end
      local vehicle = self.profile.vehicle
      if not vehicle or not vehicle.config or vehicle.config.model ~= self.ownedParts.model then return end
      id, r.checkedTruck = self.ownedParts.id, true
    end
    local offset = not trailer and r.saved.depotOffset or nil
    local lifted, why = self.garage:raiseDepotUnit(id, r.frame, r.pad, offset)
    if lifted or why then self.diag:event('depot_resume_height', why or 'raised to slab', lifted and 'I' or 'W') end
  end

  function c:finishHomeRig(restore, mode, message)
    if restore.held and self.garage.holdDepotTruck then self.garage:holdDepotTruck(restore.held, false) end
    self.diag:event('depot_resume_complete', (restore.mode or 'rig') .. ': ' .. mode)
    self.insideDepotRigHold, restore.mode = nil, mode
    self.teleportFeedback = message
    self:applyWeight(true)
  end

  function c:homeRigEquipmentChanged(reason)
    local restore = self.insideDepotRigHold
    if not restore then return end
    restore.reconciliation = reason
    restore.expectedLead = self.trailer and not self.trailer.stored or nil
    restore.expectedTrain = #(self.train or {}) + #(self.trainComing or {})
    restore.failures, restore.coupleAttempt = 0, nil
    if not restore.expectedLead and restore.expectedTrain == 0 then
      restore.coupling = 'stored by player'
      self:finishHomeRig(restore, 'home_reconciled', 'Restore ended. The trailer equipment is in storage.')
    end
  end

  function c:watchHomeRig()
    local restore = self.insideDepotRigHold
    if not restore then return end
    local id = self.ownedParts and self.ownedParts.id
    if self.clock >= restore.rigDeadline and not restore.unfrozen then
      if restore.held then self.garage:holdDepotTruck(restore.held, false) end
      restore.unfrozen = true
      restore.coupling = 'waiting for manual coupling'
      self.teleportFeedback = 'Automatic coupling stopped. Finish coupling manually, recover to the road or store the empty rig.'
    end
    if restore.spawnFailed then
      self.teleportFeedback = 'The saved vehicle could not spawn. Restart from the last verified save.'
      return
    end
    if not (self.vehicleProvided and id and not self.partsCheckDue and not self.ourRespawn and not self.arrivingModel) then return end
    local saved = self.profile and self.profile.vehicle
    if saved and saved.config and saved.config.model ~= self.ownedParts.model then
      self.teleportFeedback = 'The saved truck did not finish loading. Restart from the last verified save.'
      restore.coupling = 'owned truck unavailable'
      return
    end
    if not restore.unfrozen and restore.held ~= id and self.garage.holdDepotTruck then
      self.garage:holdDepotTruck(id, true)
      restore.held = id
    end
    local lead = not restore.expectedLead or self.trailerOut and self.trailerOut.hitched
    local train = self.train or {}
    local coupled = #train == restore.expectedTrain
    for _, unit in ipairs(train) do coupled = coupled and unit.out.hitched end
    if lead and coupled and not self.trainComing then
      restore.coupling = 'verified'
      self:finishHomeRig(restore, 'home_ready', restore.mode == 'exterior'
        and 'Your rig is ready outside the depot.' or 'Your rig is ready in the depot.')
      return
    end
    local prior, waiting = id, self.trailerOut
    if waiting and waiting.hitched then
      prior, waiting = waiting.id, nil
      for _, unit in ipairs(train) do
        if not unit.out.hitched then waiting = unit.out; break end
        prior = unit.out.id
      end
    end
    restore.pending = waiting and { parent = prior, trailer = waiting.id } or nil
    if waiting and not restore.unfrozen and self.clock < restore.rigDeadline and self.garage.hitch then
      local attempt = restore.coupleAttempt
      if not attempt or attempt.id ~= waiting.id then
        attempt = { id = waiting.id, count = 0, at = (waiting.at or self.clock) + 2 }
        restore.coupleAttempt = attempt
      end
      if attempt.count < 3 and self.clock >= attempt.at and self.odometer:stopped() then
        attempt.count, attempt.at = attempt.count + 1, self.clock + 3
        if attempt.count == 1 and self.garage.alignDepotCouplers and self:insideFleetDepot()
            and restore.pad and (location.distance(restore.pad.pose, self.lastSample) or math.huge) < 6 then
          attempt.alignment = self.garage:alignDepotCouplers(prior, waiting.id)
        end
        self.garage:hitch(waiting.id, prior)
      end
    end
  end

  function c:retryHomeRig()
    local restore = self.insideDepotRigHold
    if not restore or ((restore.failures or 0) < 4 and not restore.unfrozen) then return false end
    restore.failures, restore.retryAt, restore.rigDeadline = 0, nil, self.clock + 35
    restore.coupleAttempt = nil
    if restore.unfrozen then restore.held, restore.unfrozen = nil, nil end
    return true
  end

  function c:watchDepot(sample)
    if self.infrastructure then self:resolveInfrastructure() end
    local depot = self.depot
    if not depot then return end
    if not self.profile or self.error then
      depot:clear()
      self:clearNeighbourDepots()
      return
    end
    self:watchNeighbourDepots(sample)
    if not self.arrived or self.stranded or self.booking or self.hire then depot:cancel(); self.pumpRuntime:cancel() end
    local pump=self.pumpRuntime
    -- Grandfather existing standalone installations without offering new placement.
    if self.pumpSite or pump.mesh then pump:update(self.clock,sample,self.pumpSite) end
    if not (depot.preview or depot.mesh or self.depotSite) then return end
    depot.keepForFleet = not self:canMoveDepotFleet()
    self:watchDepotTrailerCleanup()
    if self.roadsideLanding then arrival.finish(self,sample) end
    depot:update(self.clock, sample, self.depotSite)
    local data=self.depotSite and self.depotSite.depot
    if data and not data.arrival and self.surveyedDepot~=data and depot.verified and not depot.driveJob then
      survey(self)
    end
    if depot.driveJob then
      local manual=depot.driveJob.manual
      if depot:stepDrive(self.clock,self.depotSite) then
        survey(self)
        self:saveNowOrSoon('rebuilding the driveway')
      end
      if manual and not depot.driveJob then self.homeFeedback=depot.drivewayStatus end
    end
    if depot.interrupted then
      local why=depot.interrupted~=true and tostring(depot.interrupted) or nil
      depot.interrupted=nil
      self.homeFeedback='The overhead view closed'..(why and not why:find(':') and (' because '..why) or '')..'. Press Place depot to try again.'
    end
    local blocked=depot.state=='vehicle_in_unbuilt_footprint'
    depot.guidance=blocked and 'A vehicle is parked where your yard goes. Move it out and the yard builds itself.' or nil
    if blocked and not depot.warned and self.arrived then
      if log then log('I','wwDepot','Rebuild held for vehicle '..tostring(depot.blocker and depot.blocker.id or '')) end
      self:showFlash('cancelled','MOVE OUT OF YOUR YARD',depot.guidance)
      depot.warned=true
    elseif not blocked then depot.warned=nil end
    require('earthFreight/depotRoadside').update(depot,self.clock)
    require('earthFreight/depotObjects').update(self)
    if self.stock and self.stock.socket and depot.mesh and depot.verified and self.depotSite then
      local socket=depotLayout.savedDesign(self.depotSite.depot).fuelSocket
      if not require('earthFreight/depotObjects').stationAlive(depot.mesh,socket) then
        if self.clock>=(depot.mesh.stationRetry or 0) then
          depot.mesh.stationProblem=self:constructStation(depotLayout.savedDesign(self.depotSite.depot))
          depot.mesh.stationRetry=self.clock+3
        end
        depot.guidance=depot.mesh.stationProblem
      end
    end
    if self.bulkLoad and self.arrived and not self.depotGps and self.clock>=(self.nextDepotGps or 0) then
      self.nextDepotGps=self.clock+5
      if not fuelService.navigate(self) then self.depotGps=nil end
    end
    local p = depot.preview
    if p and (p.state=='valid' or p.state=='clearance') then
      local why=p.validateSite and p.validateSite(p.plan or p.design)
      if why then p.state,p.status='invalid',why end
    end
    if not (depot.preview and depot.preview.redevelop) then self:watchDepotFleet(self.clock) end
    self:watchDepotTrailerParking()
    if depot.preview and (depot.staged or depot.preview.clearing and depot.preview.state == 'valid') then
      self:depotCommand('confirm')
    end
    local resume = self.depotResume
    -- A manual Earth map drop on the original saved slab can leave the stand-in inside the unbuilt lot.
    if resume and resume.mode ~= 'placing_home' and not self.arrived and not resume.autoRequested and self.state == 'READY' and sample.valid
        and (depotLayout.distanceToFootprint(self.depotSite, sample) or math.huge) < 15
        and location.distance(resume.saved, sample) <= self.configuration.resumeRadiusMetres then
      resume.autoRequested = true
      self:teleportToResume()
    end
  end

  function c:depotStatus()
    local d=self.depot
    if d.verified and self.stock and self.stock.socket and not (d.mesh and d.mesh.station) then return 'waiting_for_station' end
    return d.state
  end

  function c:depotDiagnostics()
    if not self.depot then return { owned = false, state = 'unavailable' } end
    local state = self.depot:diagnostics(self.depotSite)
    state.stationParts=self.depot.mesh and self.depot.mesh.station and #self.depot.mesh.station or 0
    state.stationProblem=self.depot.mesh and self.depot.mesh.stationProblem
    state.selectedLayout=self.infrastructure and self.infrastructure.selection
    state.state=self:depotStatus()
    state.complete=state.state=='ready'
    local resume = self.lastDepotResume
    local data = self.depotSite and self.depotSite.depot
    if data then
      local active = depotLayout.savedDesign(data)
      local original = depotLayout.design(data.layout)
      local revised = depotLayout.design(data.layout, depotLayout.VERSION)
      local w, l = depotLayout.dimensions(data.bays, active)
      state.layoutVersion = data.version
      state.footprint = { width = w * 2, length = l * 2,
        original = original and { width = original.width, length = original.length },
        revised = revised and { width = revised.width, length = revised.length },
        localRectangles = depotLayout.rectangles(data.bays, active) }
    end
    if resume then state.resume = { saved = resume.saved, savedInside = true, staged = self.startupTarget,
      mode = resume.mode, reason = resume.reason, identity = resume.identity, assembly = resume.pad,
      candidates = #resume.pads, expectedLead = resume.expectedLead, expectedTrain = resume.expectedTrain,
      collisionReady = state.foundationCollisionReady, coupling = resume.coupling, feedback = self.teleportFeedback,
      cargo = self.load and { id = self.load.id, trailerUnits = self.load.trailerUnits },
      validation = resume.pad and 'assembly pad checked' or resume.reason,
      pending = resume.pending, retries = resume.coupleAttempt, spawnFailures = resume.failures,
      cancellation = self.insideDepotRigHold and (self:homeRigCancelProblem() or 'available') or nil,
      reconciliation = resume.reconciliation } end
    local property = self.depotSite
    state.base = self.property and { spot = location.copy(self.property), territoryTown = self.property.town }
    state.depotSpot = data and location.copy(property) or nil
    state.manualSave = self.manualSaveStatus
    state.vehicleEvent = self.vehicleEvent
    state.fleet = self:depotFleetStatus(true)
    state.rig = self:connectedDepotRig(true)
    state.parkingCandidate, state.parkingRestriction = self.depotParkingCandidate, self.depotParkingRestriction
    state.contract = self.load and { id = self.load.id, trailerUnits = self.load.trailerUnits } or nil
    state.recovery = { feedback = self.recoverFeedback, returning = self.trailerReturning,
      last = self.recoveredAt, pendingFreight = self.pendingFreightTake and self.pendingFreightTake.id }
    state.lastCleanup, state.lastSwitch = self.depotLastCleanup, self.depotLastSwitch
    return state
  end


  function c:infrastructureView(view)
    if not view then return end
    if self.depot and not self.corp and self.property then
      local p=self.depot.preview
      local problem=self:depotProblem(false,p and p.relocating,p and p.design,p and p.redevelop)
      local design = self.depotSite and self.depotSite.depot and depotLayout.savedDesign(self.depotSite.depot)
      -- Every message is in plain English for the player (depotWords.lua); the checks' own words stay in the log.
      view.physical = { rebuild=design and design.access~=nil and not self.depot.driveJob, driveway=words.say(self.depot.drivewayStatus), choice=self.infrastructure and self.infrastructure.selection,
        guidance=words.say(self.depot.guidance), state=words.state(self:depotStatus()), stateCode=self:depotStatus(), centre=self.depotSite and location.copy(self.depotSite), changing=p~=nil,
        installed=design and {capacity=self.depotSite.depot.bays,size=design.size or 'Existing',preview=design.preview or design.id,name=design.name,id=design.id,width=design.width,length=design.length,description=design.description},
        legacy=self.depotSite and self.depotSite.depot.version~=4, price=p and price(p.design,p.relocating,p.redevelop), fuel=fuelService.view(self), pumpCost=config.fuelPrice, socket=design and design.fuelSocket~=nil,
        canInstall=design and design.fuelSocket~=nil and not self.stock and not self.suspended, canStart = problem == nil, problem = words.say(problem), layouts = depotLayout.options(),
        defaultLayout = design and design.id or depotLayout.DEFAULT, bays = p and p.bays or design and self.depotSite.depot.bays or (depotLayout.design(depotLayout.DEFAULT,depotLayout.VERSION) or {}).capacity or fleet.BOUGHT_SLOTS * home.CORP_MAX,
        placed = self.depotSite and self.depotSite.depot and self.depotSite.depot.bays or nil }
      if view.physical.placed then
        local fleetState = self:depotFleetStatus()
        view.physical.occupied = fleetState.occupied
      end
      if p then
        local runtime=self.depot
        view.physical.preview = { redevelop=p.redevelop~=nil, downsizing=p.redevelop and p.bays<p.relocating.depot.bays, aerial=p.camera~=nil,adjusted=p.adjusted,relocating=p.relocating~=nil,state = p.state, status = words.say(problem or p.boundary or p.status), statusDetail = problem or p.boundary or p.status, bays = p.bays, heading = math.floor(p.heading+0.5)%360,
          fixed = p.fixed, distance = p.distance, layout = p.design and p.design.id, name = p.design and p.design.name,
          width = p.design and p.design.width, length = p.design and p.design.length,
          clearing = p.clearing ~= nil or runtime.staged ~= nil,
          canConfirm = p.fixed and not p.clearing and not runtime.staged and (p.state == 'valid' or p.state == 'clearance') and problem == nil }
      end
    end
    return view
  end
end
return M
