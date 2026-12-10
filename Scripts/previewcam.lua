-- DGExterminatorPlay :: previewcam.lua
-- 本地观战镜头。地图锚点及原版货车进度仅读取。
local config = require("config")
local bossfight = require("bossfight")
local util = require("util")
local hud = require("hud")
local okPresets, previewpresets = pcall(require, "previewpresets")

local M = {}
local P = { shots = {} }

local function isValidObj(obj)
    if not obj then return false end
    local ok, valid = pcall(function() return obj:IsValid() == true end)
    return ok and valid
end

local function worldOf(obj)
    if not isValidObj(obj) then return nil end
    local ok, world = pcall(function() return obj:GetWorld() end)
    if ok and isValidObj(world) then return world end
end

local function gameStateOf(world)
    if not isValidObj(world) then return nil end
    local ok, gs = pcall(function() return world.GameState end)
    if ok and isValidObj(gs) then return gs end
end

local function actorNameInWorld(actor, world)
    if not isValidObj(world) then return nil end
    local actorWorld = worldOf(actor)
    if not actorWorld then return nil end
    local ok, name = pcall(function()
        if actorWorld:GetFullName() ~= world:GetFullName() then return nil end
        local fullName = actor:GetFullName()
        if not fullName:find("Default__", 1, true) then return fullName end
    end)
    if ok then return name end
end

local function readProperty(obj, name)
    if not isValidObj(obj) then return nil end
    local ok, value = pcall(function() return obj[name] end)
    if ok then return value end
end

local function findAnchorActor(world, gs, refName, className)
    local actor = refName and readProperty(gs, refName)
    if actorNameInWorld(actor, world) then return actor end
    local okAll, actors = pcall(FindAllOf, className)
    if okAll and actors then
        for _, candidate in pairs(actors) do
            if actorNameInWorld(candidate, world) then return candidate end
        end
    end
end

local function copyVector(v)
    if type(v.X) == "number" and type(v.Y) == "number" and type(v.Z) == "number" then
        return { X = v.X, Y = v.Y, Z = v.Z }
    end
end

local function getLocation(actor)
    if not isValidObj(actor) then return nil end
    local ok, loc = pcall(function() return copyVector(actor:K2_GetActorLocation()) end)
    if ok then return loc end
end

local function copyRotation(r)
    if type(r.Pitch) == "number" and type(r.Yaw) == "number" and type(r.Roll) == "number" then
        return { Pitch = r.Pitch, Yaw = r.Yaw, Roll = r.Roll }
    end
end

local function findEndOfMatchCamera(world, gs)
    local actor = findAnchorActor(world, gs, "CameraRef", "BP_EndOfMatchCamera_C")
    if not actor then return nil end
    local ok, loc, rot = pcall(function()
        local camera = actor.Camera
        if isValidObj(camera) then
            return copyVector(camera:K2_GetComponentLocation()), copyRotation(camera:K2_GetComponentRotation())
        end
    end)
    if not (ok and loc and rot) then
        ok, loc, rot = pcall(function()
            return copyVector(actor:K2_GetActorLocation()), copyRotation(actor:K2_GetActorRotation())
        end)
    end
    if ok and loc and rot then return { actor = actor, loc = loc, rot = rot } end
end

local function clamp01(t)
    return math.max(0, math.min(1, t))
end

local function easeInOutSine(t)
    return 0.5 - 0.5 * math.cos(math.pi * clamp01(t))
end

local function lerp(a, b, alpha)
    return a + (b - a) * alpha
end

local function lerpVector(a, b, alpha)
    return { X = lerp(a.X, b.X, alpha), Y = lerp(a.Y, b.Y, alpha), Z = lerp(a.Z, b.Z, alpha) }
end

local function lerpAngle(a, b, alpha)
    return a + ((b - a + 180) % 360 - 180) * alpha
end

local function rotLookAt(from, to)
    local dx, dy, dz = to.X - from.X, to.Y - from.Y, to.Z - from.Z
    return {
        Pitch = math.deg(math.atan(dz, math.sqrt(dx * dx + dy * dy))),
        Yaw = math.deg(math.atan(dy, dx)),
        Roll = 0.0,
    }
end

local function distanceSquared(a, b)
    local dx, dy, dz = a.X - b.X, a.Y - b.Y, a.Z - b.Z
    return dx * dx + dy * dy + dz * dz
end

local function laneOffset(loc, yaw, forward, right, height)
    local cosYaw, sinYaw = math.cos(math.rad(yaw)), math.sin(math.rad(yaw))
    return {
        X = loc.X + forward * cosYaw - right * sinYaw,
        Y = loc.Y + forward * sinYaw + right * cosYaw,
        Z = loc.Z + height,
    }
end

local function readVanSplineInfo(van)
    if not isValidObj(van) then return nil end
    local ok, info = pcall(function()
        local ref = van.SplineReference
        local sp = isValidObj(ref) and ref.Spline
        if not isValidObj(sp) then return nil end
        local len = sp:GetSplineLength()
        if type(len) ~= "number" or len < 400 then return nil end
        local endLoc = copyVector(sp:GetLocationAtDistanceAlongSpline(len, 1))
        local endRot = copyRotation(sp:GetRotationAtDistanceAlongSpline(len, 1))
        local approachLoc = copyVector(sp:GetLocationAtDistanceAlongSpline(math.max(0, len - 1200), 1))
        if not (endLoc and endRot and approachLoc) then return nil end
        return {
            sp = sp, len = len, endLoc = endLoc, endYaw = endRot.Yaw, approachLoc = approachLoc,
        }
    end)
    if ok then return info end
end

local function makeEndcamGlide(spec, camera)
    if not camera then return nil end
    local pitch, yaw, roll = math.rad(camera.rot.Pitch), math.rad(camera.rot.Yaw), math.rad(camera.rot.Roll)
    local cp, sp = math.cos(pitch), math.sin(pitch)
    local cy, sy = math.cos(yaw), math.sin(yaw)
    local cr, sr = math.cos(roll), math.sin(roll)
    local forward = { X = cp * cy, Y = cp * sy, Z = sp }
    local right = { X = sr * sp * cy - cr * sy, Y = sr * sp * sy + cr * cy, Z = -sr * cp }
    local up = { X = -cr * sp * cy - sr * sy, Y = -cr * sp * sy + sr * cy, Z = cr * cp }
    local function offsetPoint(offset)
        return {
            X = camera.loc.X + offset.right * right.X + offset.forward * forward.X + offset.up * up.X,
            Y = camera.loc.Y + offset.right * right.Y + offset.forward * forward.Y + offset.up * up.Y,
            Z = camera.loc.Z + offset.right * right.Z + offset.forward * forward.Z + offset.up * up.Z,
        }
    end
    local from, to = offsetPoint(spec.offsetFrom), offsetPoint(spec.offsetTo)
    return function(alpha)
        return lerpVector(from, to, alpha), {
            Pitch = camera.rot.Pitch + lerpAngle(spec.pitchDelta[1], spec.pitchDelta[2], alpha),
            Yaw = camera.rot.Yaw + lerpAngle(spec.yawDelta[1], spec.yawDelta[2], alpha),
            Roll = camera.rot.Roll,
        }
    end
end

local function makeVanApproach(spec, spline)
    if not spline then return nil end
    local sp, len = spline.sp, spline.len
    local startDist = math.max(0, len - spec.distStartFromEnd)
    local endDist = math.max(0, len - spec.distEndFromEnd)
    local function pose(alpha)
        if not isValidObj(sp) then return nil end
        local dist = lerp(startDist, endDist, alpha)
        local ok, loc, rot = pcall(function()
            local point = copyVector(sp:GetLocationAtDistanceAlongSpline(dist, 1))
            local heading = copyRotation(sp:GetRotationAtDistanceAlongSpline(dist, 1))
            local ahead = copyVector(sp:GetLocationAtDistanceAlongSpline(math.min(len, dist + spec.lookAhead), 1))
            local camLoc = laneOffset(point, heading.Yaw, 0, spec.sideOffset, lerp(spec.heightFrom, spec.heightTo, alpha))
            local look = lerpVector(ahead, spline.endLoc, 0.5)
            look.Z = look.Z + 100
            return camLoc, rotLookAt(camLoc, look)
        end)
        if ok then return loc, rot end
    end
    if pose(0) and pose(1) then return pose end
end

local function makeCageShot(world, gs)
    local cage = findAnchorActor(world, gs, "CageReference", "BP_Cage_C")
    local loc = getLocation(cage)
    if not loc or loc.Z <= -2500 then return nil end
    local ok, forward = pcall(function() return copyVector(cage:GetActorForwardVector()) end)
    if not ok or not forward or (forward.X == 0 and forward.Y == 0) then return nil end
    local yaw = math.deg(math.atan(forward.Y, forward.X))
    local look = { X = loc.X, Y = loc.Y, Z = loc.Z + 100 }
    return {
        id = "cage", label = "铁笼区域 · 正面横移", duration = P.defaultDuration,
        pose = function(alpha)
            local camLoc = laneOffset(loc, yaw + lerp(-20, 20, alpha), 280, 0, 150)
            return camLoc, rotLookAt(camLoc, look)
        end,
    }
end

local function findPreset(world)
    if not isValidObj(world) then return nil end
    if okPresets and type(previewpresets) == "table" and type(previewpresets.getPreset) == "function" then
        local ok, preset = pcall(function() return previewpresets.getPreset(world:GetFullName()) end)
        if ok then return preset end
    end
end

local function buildShots(world)

    local vt = P.preset and P.preset.vanTrack or nil
    local shots = {}
    local function add(spec)
        local pose
        if spec.mode == "endcam_glide" then
            pose = makeEndcamGlide(spec, P.endCam)
        elseif spec.mode == "van_approach" and not (vt and vt.mode == "endcam_push") then
            pose = makeVanApproach(spec, P.spline)
        elseif spec.mode == "rail" then
            pose = function(alpha)
                local loc = lerpVector(spec.from, spec.to, alpha)
                return loc, rotLookAt(loc, lerpVector(spec.lookFrom, spec.lookTo, alpha))
            end
        end
        if pose then
            shots[#shots + 1] = {
                id = spec.id, label = spec.label, duration = spec.duration or P.defaultDuration, pose = pose,
            }
        end
    end

    if P.wait.cinematicFlythrough ~= false and P.preset then
        for _, spec in ipairs(P.preset.shots) do add(spec) end
    end
    if #shots > 0 then return shots end

    add({
        id = "endcam_glide", label = "地图主景 · 电影推镜", mode = "endcam_glide",
        offsetFrom = { right = -60, forward = 0, up = 0 },
        offsetTo = { right = 60, forward = 100, up = 0 },
        yawDelta = { -3, 3 }, pitchDelta = { 0, -1 },
    })
    add({
        id = "van_approach", label = "入场路口 · 驶入路线", mode = "van_approach",
        distStartFromEnd = 1200, distEndFromEnd = 350,
        heightFrom = 240, heightTo = 180, sideOffset = 180, lookAhead = 260,
    })
    local cage = makeCageShot(world, gameStateOf(world))
    if cage then shots[#shots + 1] = cage end
    return shots
end

local function actorForwardYaw(actor)
    if not isValidObj(actor) then return nil end
    local ok, forward = pcall(function() return copyVector(actor:GetActorForwardVector()) end)
    if ok and forward and (forward.X ~= 0 or forward.Y ~= 0) then
        return math.deg(math.atan(forward.Y, forward.X))
    end
end

local function landmarkOrbit(loc, yaw, dist, side, height, panDeg, lookZ)
    local look = laneOffset(loc, 0, 0, 0, lookZ)
    return function(tSec)
        local angle = yaw + math.sin(tSec * 0.45) * panDeg
        local camLoc = laneOffset(loc, angle, dist, side, height)
        return camLoc, rotLookAt(camLoc, look)
    end
end

local function buildCageTactical(world, gs, isIndoor)
    local cage = findAnchorActor(world, gs, "CageReference", "BP_Cage_C")
    local loc = getLocation(cage)
    if not loc or loc.Z <= -2500 then return nil end

    local arrow = readProperty(cage, "WalkToCageSpot")
    local frontYaw
    if isValidObj(arrow) then
        local ok, walkLoc = pcall(function() return copyVector(arrow:K2_GetComponentLocation()) end)
        if ok and walkLoc then
            local dx, dy = walkLoc.X - loc.X, walkLoc.Y - loc.Y
            if dx * dx + dy * dy > 10 * 10 then frontYaw = math.deg(math.atan(dy, dx)) end
        end
    end
    frontYaw = frontYaw or actorForwardYaw(cage)
    if not frontYaw then return nil end

    local dist, height, panDeg, lookZ = 340, 195, 16, 95
    if isIndoor then dist, height, panDeg, lookZ = 230, 145, 12, 85 end
    return {
        label = readProperty(cage, "isVisible?") == false and "铁笼落位" or "铁笼区域",
        loc = loc, pose = landmarkOrbit(loc, frontYaw, dist, 0, height, panDeg, lookZ),
    }
end

local function buildBurrowTacticals(world, isIndoor)
    local burrows = {}
    local okAll, actors = pcall(FindAllOf, "BP_RaccoonBurrow_C")
    if not okAll or not actors then return burrows end
    local dist, height, panDeg, lookZ = 330, 195, 16, 60
    if isIndoor then dist, height, panDeg, lookZ = 220, 140, 12, 55 end

    for _, burrow in pairs(actors) do
        local name = actorNameInWorld(burrow, world)
        local loc = name and getLocation(burrow)
        if loc and loc.Z > -2500 then
            local arrow = readProperty(burrow, "CameraStartDirection")
            local yaw
            if isValidObj(arrow) then
                local ok, angle = pcall(function() return arrow:K2_GetComponentRotation().Yaw end)
                if ok and type(angle) == "number" then yaw = angle end
            end
            yaw = yaw or actorForwardYaw(burrow)
            if yaw then
                burrows[#burrows + 1] = {
                    name = name, loc = loc,
                    isDefault = readProperty(burrow, "DefaultBurrow") == true,
                    isActive = readProperty(burrow, "BurrowIsActive") == true,
                    pose = landmarkOrbit(loc, yaw, dist, 0, height, panDeg, lookZ),
                }
            end
        end
    end

    table.sort(burrows, function(a, b)
        if a.isDefault ~= b.isDefault then return a.isDefault end
        if a.isActive ~= b.isActive then return a.isActive end
        return a.name < b.name
    end)
    for i = #burrows, 7, -1 do burrows[i] = nil end
    local total = #burrows
    for i, point in ipairs(burrows) do
        point.label = total == 1 and "地洞撤离" or string.format("地洞撤离(%d/%d)", i, total)
    end
    return burrows
end

local function readDropoffLocation(gs)
    local vt = P.preset and P.preset.vanTrack
    if P.spline and not (vt and vt.mode == "endcam_push") then return P.spline.endLoc end
    if isValidObj(gs) then
        local ok, loc = pcall(function() return copyVector(gs.ExterminatorSpawnLocation) end)
        if ok and loc and loc.Z > -2500 and (loc.X ~= 0 or loc.Y ~= 0 or loc.Z ~= 0) then return loc end
    end
    return P.endCam and P.endCam.loc
end

local function buildDropoffTactical()
    local vt = P.preset and P.preset.vanTrack
    local spline, endCam = P.spline, P.endCam
    if spline and not (vt and vt.mode == "endcam_push") then
        local back, side, height = (vt and vt.back) or 580, (vt and vt.side) or 320, (vt and vt.height) or 260
        return {
            label = "货车落客点", loc = spline.endLoc,
            pose = landmarkOrbit(spline.endLoc, spline.endYaw, -back, side, height, 8, 100),
        }
    elseif endCam then
        local glide = makeEndcamGlide({
            offsetFrom = { right = -24, forward = 0, up = 0 },
            offsetTo = { right = 24, forward = 50, up = 0 },
            yawDelta = { -2, 2 }, pitchDelta = { 0, 0 },
        }, { loc = endCam.loc, rot = endCam.rot })
        return {
            label = "大厅进场区", loc = P.dropoffLoc,
            pose = function(tSec) return glide(easeInOutSine(0.5 + 0.5 * math.sin(tSec * 0.45))) end,
        }
    elseif P.dropoffLoc then
        return {
            label = "灭杀员进场点", loc = P.dropoffLoc,
            pose = landmarkOrbit(P.dropoffLoc, 0, 210, 0, 230, 8, 70),
        }
    end
end

local function formatDropoffRelation(loc)
    if not loc or not P.dropoffLoc then return nil end
    local dx, dy, dz = loc.X - P.dropoffLoc.X, loc.Y - P.dropoffLoc.Y, loc.Z - P.dropoffLoc.Z
    local distM = math.floor(math.sqrt(dx * dx + dy * dy) / 100 + 0.5)
    if distM < 1 or distM > 500 then return nil end
    local floor = "同层"
    if dz >= 220 then
        floor = "↑楼上"
    elseif dz <= -220 then
        floor = "↓楼下"
    end
    return string.format("距落客点%dm %s", distM, floor)
end

local function refreshLandmarks(gs)
    local oldEndCam, oldSpline = P.endCam, P.spline
    if not P.endCam or not isValidObj(P.endCam.actor) then
        P.endCam = findEndOfMatchCamera(P.world, gs)
    end
    if not isValidObj(P.van) then
        P.van = findAnchorActor(P.world, gs, "VanReference", "BP_Van_C")
        P.vanInitLoc = getLocation(P.van)
        P.spline = nil
    end
    if not P.spline or not isValidObj(P.spline.sp) then
        P.spline = readVanSplineInfo(P.van)
    end
    if P.wait.tacticalViews ~= false then
        local isIndoor = (P.preset and P.preset.indoor == true) or false
        local selected = P.tactical.burrows[P.burrowIdx]
        local burrows = buildBurrowTacticals(P.world, isIndoor)
        if P.viewMode == "burrow" and selected then
            P.burrowIdx = 0
            for i, point in ipairs(burrows) do
                if point.name == selected.name then
                    P.burrowIdx = i
                    break
                end
            end
        else
            P.burrowIdx = math.max(1, math.min(P.burrowIdx, #burrows))
        end
        P.dropoffLoc = readDropoffLocation(gs)
        P.tactical = {
            cage = buildCageTactical(P.world, gs, isIndoor),
            burrows = burrows,
            dropoff = buildDropoffTactical(),
        }
    end
    return oldEndCam ~= P.endCam or oldSpline ~= P.spline
end

local function ensurePreviewCamera(pc, initLoc, initRot)
    if P.fallbackActorView or isValidObj(P.camActor) then return end
    local world = worldOf(pc)
    local okClass, camClass = pcall(StaticFindObject, "/Script/Engine.CameraActor")
    local cam
    if world and okClass and isValidObj(camClass) then
        pcall(function() cam = world:SpawnActor(camClass, initLoc, initRot) end)
        if not isValidObj(cam) then
            local deferred
            pcall(function()
                local statics = StaticFindObject("/Script/Engine.Default__GameplayStatics")
                if not isValidObj(statics) then return end
                local p, y = math.rad(initRot.Pitch) / 2, math.rad(initRot.Yaw) / 2
                local sp, cp, sy, cy = math.sin(p), math.cos(p), math.sin(y), math.cos(y)
                local r = math.rad(initRot.Roll) / 2
                local sr, cr = math.sin(r), math.cos(r)
                local transform = {
                    Translation = initLoc,
                    Rotation = {
                        X = cr * sp * sy - sr * cp * cy, Y = -cr * sp * cy - sr * cp * sy,
                        Z = cr * cp * sy - sr * sp * cy, W = cr * cp * cy + sr * sp * sy,
                    },
                    Scale3D = { X = 1.0, Y = 1.0, Z = 1.0 },
                }
                deferred = statics:BeginDeferredActorSpawnFromClass(world, camClass, transform, 1, nil, 0)
                if isValidObj(deferred) then
                    cam = statics:FinishSpawningActor(deferred, transform, 0)
                end
            end)
            if not isValidObj(cam) and isValidObj(deferred) then P.deferredCamera = deferred end
        end
    end
    if isValidObj(cam) then
        local ok = pcall(function() cam:SetReplicates(false) end)
        if not ok then pcall(function() cam.bReplicates = false end) end
        P.camActor = cam
    else
        P.fallbackActorView = true
    end
end

local function setView(actor, blendSec)
    if not isValidObj(P.pc) or not isValidObj(actor) then return end
    pcall(function() P.pc:SetViewTargetWithBlend(actor, blendSec, 0, 0, false) end)
end

local function setPreviewTarget(actor, cut)
    if not cut and actor == P.target then return end
    setView(actor, 0.0)
    P.target = actor
end

local function presentPose(loc, rot, cut)
    if not loc or not rot then return false end
    ensurePreviewCamera(P.pc, loc, rot)
    if P.fallbackActorView then
        if P.endCam then setPreviewTarget(P.endCam.actor) end
        return false
    end

    -- CameraActor 无碰撞。直接传送只需输入参数，切镜不会经过两个机位之间的空间。
    if not isValidObj(P.camActor) then return false end
    local ok, moved = pcall(function() return P.camActor:K2_TeleportTo(loc, rot) end)
    if not ok or moved == false then return false end
    setPreviewTarget(P.camActor, cut)
    P.lastRot = rot
    return true
end

local function cutTo(idx, tNorm)
    local shot = P.shots[idx]
    if not shot then return false end
    local loc, rot = shot.pose(easeInOutSine(tNorm))
    if not presentPose(loc, rot, true) then return false end
    P.idx, P.shotElapsed = idx, tNorm * shot.duration
    P.trackingAnchor = nil
    return true
end

local function currentPhase()
    if not P.active then return "none" end
    if P.vanArrived then return "van_arrived" end
    if P.vanMoving then return "van_moving" end
    if P.alarmTriggered then return "alarm_delay" end
    return "pre_alarm"
end

local function formatArrivalRhythm(gs, phase)
    local mapName = readProperty(gs, "MapName")
    if P.isBossMap or bossfight.isBossMapEnabled(mapName) then
        if bossfight.isHideout1BEnabled(P.worldName) or bossfight.isHideout1BEnabled(mapName) then
            return "Boss 战即将打响 · 正在接管控制"
        end
        if readProperty(gs, "InBossFight") == true then return "Boss John 已惊动！正在交接控制" end
        if not P.vanMoving then return "潜入阶段 · 等待浣熊偷取金库大熊惊动 Boss John" end
    end
    if phase == "van_arrived" then return "灭杀员已抵达！即将下车" end
    if phase == "van_moving" then
        local travelSec = readProperty(P.van, "TimeToArrive")
        if type(travelSec) ~= "number" or travelSec <= 0 or travelSec >= math.huge then travelSec = 3.0 end
        local rem = math.max(1, math.ceil(travelSec + 2.0 - (os.clock() - P.vanMovingClock)))
        return string.format("货车驶入中 · 约%ds下车", rem)
    end
    if phase == "alarm_delay" then
        local rem = math.max(0, math.ceil(P.alarmDelaySec - (os.clock() - P.alarmTriggeredClock)))
        if rem > 0 then return string.format("警报已响 · 约%ds抵达", rem) end
        return "货车即将进场"
    end

    if readProperty(gs, "HasTimeLimit") == true then
        local remaining = readProperty(gs, "TimeLimitSecondsRemaining")
        if type(remaining) == "number" and remaining > 0 then
            return string.format("倒计时 %ds", math.floor(remaining))
        end
    end
    local current = readProperty(gs, "StartGameCurrent")
    local threshold = readProperty(gs, "StartGameThreshold")
    if not P.isHost and threshold == 10 then
        local difficulty = readProperty(gs, "DifficultyLevel")
        if type(difficulty) == "number" and difficulty >= 1 then
            difficulty = math.min(20, math.max(1, difficulty))
            threshold = math.max(3, math.floor(30 + (difficulty - 1) / 19 * (3 - 30)))
        end
    end
    local pct = 0
    if type(current) == "number" and type(threshold) == "number" and threshold > 0 then
        pct = math.floor(current / threshold * 100 + 0.5)
    end
    return string.format("警戒 %d%%", math.max(0, math.min(P.isHost and 99 or 95, pct)))
end

local function tacticalPoint(mode, burrowIdx)
    if mode == "cage" then return P.tactical.cage end
    if mode == "burrow" then return P.tactical.burrows[burrowIdx] end
    if mode == "van" then return P.tactical.dropoff end
end

local function showHud(periodic)
    local phase = currentPhase()
    local showRhythm = P.wait.showArrivalRhythm ~= false
    local showTactical = P.wait.tacticalViews ~= false
    P.hudIn = P.wait.hudRefreshSec or 4.2
    if showRhythm and (phase == "alarm_delay" or phase == "van_moving") then P.hudIn = 1.0 end
    -- 让单独唤出的 F1 键位卡与模式提示按自己的时长显示。
    if periodic and hud.isVisible() and hud.getSeq() ~= P.hudSeq then return end

    local shot = P.shots[P.idx]
    local label = shot and shot.label or "地图预览"
    local rhythm = showRhythm and formatArrivalRhythm(P.gs, phase)
    local message
    if not showRhythm and not showTactical then
        if P.vanOnWay then
            message = "[警报触发！] 灭杀员货车正在驶入现场，即将下车接管..."
        else
            message = string.format("[地图巡礼 · %d/%d %s] 运镜播放中，等待警报进场 | 空格切镜头 | F1看键位",
                P.idx or 0, #P.shots, label)
        end
    elseif P.viewMode == "van" and P.vanMoving then
        local keys = showTactical and " | 1-4仍可切视角 | F1键位" or " | F1键位"
        if phase == "van_arrived" then
            message = "[" .. (rhythm or "灭杀员已抵达！即将下车") .. "]" .. keys
        else
            message = "[" .. (rhythm or "货车入场") .. "] 正在驶入现场，即将下车接管" .. keys
        end
    elseif showTactical and P.viewMode ~= "tour" then
        local point = tacticalPoint(P.viewMode, P.burrowIdx)
        local relation = point and showRhythm and formatDropoffRelation(point.loc)
        local heading = point and point.label or "战术预览"
        if relation then heading = heading .. " · " .. relation end
        message = string.format("[战术点 · %s]%s | 1巡礼 2铁笼 3地洞 4落客点 | 空格切点",
            heading, rhythm and (" " .. rhythm) or "")
    elseif P.viewMode == "van" then
        message = "[警报触发！] " .. (rhythm or "等待货车进场") .. " | F1键位"
    else
        local tour = P.tourPaused and "地图巡礼(已暂停)" or "地图巡礼"
        local keys = showTactical and ("空格切镜 1" .. (P.tourPaused and "继续" or "暂停") .. " 2铁笼 3地洞 4落客点")
            or "空格切镜"
        message = string.format("[%s · %d/%d %s] %s | %s | F1键位",
            tour, P.idx or 0, #P.shots, label, rhythm or "等待货车进场", keys)
    end
    local ok, shown = pcall(hud.show, message, P.hudIn)
    if ok and shown then P.hudSeq = hud.getSeq() end
end

local function cameraMode()
    if isValidObj(P.camActor) then return "camera" end
    return P.fallbackActorView and "actor" or "none"
end

function M.isActive()
    return P.active == true
end

local function isHostWorld(world)
    if not isValidObj(world) then return false end
    local ok, host = pcall(function()
        local statics = require("UEHelpers").GetGameplayStatics()
        return isValidObj(statics) and isValidObj(statics:GetGameMode(world))
    end)
    return ok and host == true
end

local function vanHasMoved(loc)
    return loc and P.vanInitLoc and loc.Z > -2000 and distanceSquared(loc, P.vanInitLoc) > 120 * 120
end

local function trackVan(dtSec, vanLoc)
    local vt = P.preset and P.preset.vanTrack or nil
    local spline, endCam = P.spline, P.endCam
    if vt and vt.mode == "endcam_push" then spline = nil end
    local anchor = spline or endCam
    if not anchor then return end

    local loc, rot
    if spline then
        local back = (vt and vt.back) or 580
        local side = (vt and vt.side) or 320
        local height = (vt and vt.height) or 260
        loc = laneOffset(spline.endLoc, spline.endYaw, -back, side, height)
        local focus = spline.approachLoc
        -- 短样条的待命点也可能落在追焦半径内，货车离开待命点后才追焦。
        if vanLoc and vanLoc.Z > -2000 and (P.vanArrived or vanHasMoved(vanLoc))
            and distanceSquared(vanLoc, spline.endLoc) <= 3600 * 3600 then
            focus = vanLoc
        end
        rot = rotLookAt(loc, { X = focus.X, Y = focus.Y, Z = focus.Z + 100 })
        if P.trackingAnchor == anchor and P.lastRot then
            local alpha = 1 - math.exp(-6 * dtSec)
            rot.Pitch = lerpAngle(P.lastRot.Pitch, rot.Pitch, alpha)
            rot.Yaw = lerpAngle(P.lastRot.Yaw, rot.Yaw, alpha)
        end
    else
        P.vanTrackElapsed = (P.vanTrackElapsed or 0) + dtSec
        local push = 220 * easeInOutSine(math.min(1, P.vanTrackElapsed / 4.5))
        local pitch = math.rad(endCam.rot.Pitch)
        loc = laneOffset(endCam.loc, endCam.rot.Yaw, push * math.cos(pitch), 0, push * math.sin(pitch))
        rot = endCam.rot
    end
    if presentPose(loc, rot, P.trackingAnchor ~= anchor) then P.trackingAnchor = anchor end
end

function M.notifyAlarmTriggered(source)
    if not P.active or _G.DGEX_MAP_LOADING or P.alarmTriggered then return end
    local delay = P.isHost and readProperty(gameStateOf(P.world), "ExterminatorArrivalDelay")
    P.alarmDelaySec = type(delay) == "number" and delay > 0 and delay < 180 and delay or 20.0
    P.alarmTriggered, P.vanOnWay, P.alarmTriggeredClock = true, true, os.clock()
    util.log("[PreviewCam] 警报已触发 (source=%s delay=%.1fs)", tostring(source), P.alarmDelaySec)
    if P.wait.tacticalViews == false then
        P.viewMode = "van"
        P.vanTrackElapsed = 0
        trackVan(0, getLocation(P.van))
    end
    showHud(true)
end

function M.notifyVanOnWay()
    return M.notifyAlarmTriggered("notifyVanOnWay")
end

local function dispatchAlarm(selfParam)
    if not P.active or _G.DGEX_MAP_LOADING then return end
    local ok, gs = pcall(function() return selfParam:get() end)
    if ok and actorNameInWorld(gs, P.world) then
        M.notifyAlarmTriggered("MC_ExtermOnHisWay")
    end
end

local function installAlarmHook()
    _G.DGEX_PREVIEW_EXWAY_DISPATCH = dispatchAlarm
    if _G.DGEX_PREVIEW_EXWAY_HOOKED or type(RegisterHook) ~= "function" then return end
    local ok = pcall(RegisterHook, "/Game/BP/BP_GameState.BP_GameState_C:MC_ExtermOnHisWay", function(selfParam)
        local dispatch = _G.DGEX_PREVIEW_EXWAY_DISPATCH
        if dispatch then dispatch(selfParam) end
    end)
    if ok then _G.DGEX_PREVIEW_EXWAY_HOOKED = true end
end

function M.start(pc, myPawn)
    local wait = config.preMatchWait
    if P.active or _G.DGEX_MAP_LOADING or not wait or wait.enabled == false then return end
    local world = worldOf(pc)
    if not world then return end
    local duration = tonumber(wait.shotDurationSec)
    P = {
        active = true, pc = pc, myPawn = myPawn, world = world, wait = wait,
        defaultDuration = duration and duration > 0 and duration < math.huge and duration or 7.0,
        idx = 0, shotElapsed = 0, vanOnWay = false, checkViewIn = 0.5, checkLandmarksIn = 0.5,
        viewMode = "tour", tourPaused = false, burrowIdx = 1, tacticalElapsed = 0,
        tactical = { burrows = {} },
        lastTickClock = os.clock(), isHost = isHostWorld(world),
    }
    P.preset = findPreset(world)
    P.gs = gameStateOf(world)
    local ok, worldName = pcall(function() return world:GetFullName() end)
    P.worldName = ok and worldName or nil
    P.isBossMap = bossfight.isBossMapEnabled(P.worldName)
        or bossfight.isBossMapEnabled(readProperty(P.gs, "MapName"))
    refreshLandmarks(P.gs)
    P.shots = buildShots(world)
    for idx = 1, #P.shots do
        if cutTo(idx, 0) then break end
    end
    installAlarmHook()
    showHud()
    local shot = P.shots[P.idx]
    util.log("[PreviewCam] 已启动地图/货车预览 (shots=%d cur=%s camMode=%s)",
        #P.shots, shot and shot.id or "none", cameraMode())
end

local function returnToTour(paused)
    P.viewMode, P.tourPaused, P.trackingAnchor = "tour", paused, nil
    local shot = P.shots[P.idx]
    if shot and cutTo(P.idx, clamp01(P.shotElapsed / shot.duration)) then return end
    for idx = 1, #P.shots do
        if cutTo(idx, 0) then return end
    end
end

local function presentTactical(point, cut)
    local loc, rot = point.pose(P.tacticalElapsed)
    presentPose(loc, rot, cut)
end

local function selectTactical(mode, burrowIdx)
    local point = tacticalPoint(mode, burrowIdx)
    local tracking = mode == "van" and P.vanMoving
    if not point and not tracking then return false end

    P.viewMode, P.tacticalElapsed, P.trackingAnchor = mode, 0, nil
    if mode == "burrow" then P.burrowIdx = burrowIdx end
    if tracking then
        P.vanTrackElapsed = 0
        trackVan(0, getLocation(P.van))
    else
        presentTactical(point, true)
    end
    showHud()
    util.log("[PreviewCam] 切换战术视角 -> mode=%s label=%s", mode,
        tracking and "货车追焦" or point.label)
    return true
end

local numberModes = { "tour", "cage", "burrow", "van" }
local missingLandmarks = { cage = "本图暂无有效铁笼", burrow = "本图暂无地面地洞", van = "本图暂无落客点" }

function M.selectMode(modeArg)
    if not P.active or _G.DGEX_MAP_LOADING or P.wait.tacticalViews == false then return false end
    local mode = string.lower(tostring(modeArg or ""))
    mode = numberModes[tonumber(mode)] or (mode == "dropoff" and "van" or mode)
    if mode == "tour" or mode == "pause" then
        if P.viewMode == "tour" then
            P.tourPaused = not P.tourPaused
            util.log("[PreviewCam] 巡礼自动轮播 -> paused=%s", tostring(P.tourPaused))
        else
            returnToTour(mode == "pause")
            local shot = P.shots[P.idx]
            util.log("[PreviewCam] 切换战术视角 -> mode=tour label=%s", shot and shot.label or "地图预览")
            if mode == "pause" then util.log("[PreviewCam] 巡礼自动轮播 -> paused=true") end
        end
        showHud()
        return true
    end

    local missing = missingLandmarks[mode]
    if not missing then return false end
    local burrowIdx
    if mode == "burrow" then
        local count = #P.tactical.burrows
        if count > 0 then
            burrowIdx = math.max(1, math.min(P.burrowIdx, count))
            if P.viewMode == "burrow" and count > 1 then burrowIdx = (burrowIdx % count) + 1 end
        end
    end
    if selectTactical(mode, burrowIdx) then return true end

    local ok, shown = pcall(hud.show, missing, 1.8)
    if ok and shown then P.hudSeq, P.hudIn = hud.getSeq(), 1.8 end
    return false
end

function M.handleNumberKey(num)
    if not P.active or _G.DGEX_MAP_LOADING or P.wait.tacticalViews == false then return false end
    local mode = numberModes[num]
    if not mode then return false end
    M.selectMode(mode)
    return true
end

local function nextTourView(periodic)
    if #P.shots <= 1 then return false end
    for step = 1, #P.shots do
        local idx = ((P.idx + step - 1) % #P.shots) + 1
        if idx ~= P.idx and cutTo(idx, 0) then
            showHud(periodic)
            util.log("[PreviewCam] 切换预览机位 -> %d/%d (%s)", idx, #P.shots, P.shots[idx].label)
            return true
        end
    end
    return false
end

function M.nextView()
    if not P.active or _G.DGEX_MAP_LOADING then return false end
    if P.wait.tacticalViews == false and P.vanOnWay then return false end
    local mode = P.viewMode
    if mode == "tour" then return nextTourView(false) end

    local count = #P.tactical.burrows
    if mode == "cage" and count > 0 then return selectTactical("burrow", 1) end
    if mode == "burrow" and P.burrowIdx < count then return selectTactical("burrow", P.burrowIdx + 1) end
    if mode ~= "van" and (P.tactical.dropoff or P.vanMoving) then return selectTactical("van") end
    if mode ~= "cage" and P.tactical.cage then return selectTactical("cage") end
    if count > 0 and (mode ~= "burrow" or count > 1) then return selectTactical("burrow", 1) end
    return false
end

function M.getShotCount()
    return #(P.shots or {})
end

function M.selectShot(idx, tNorm)
    if not P.active or _G.DGEX_MAP_LOADING or type(idx) ~= "number" or not P.shots[idx] then return false end
    if not cutTo(idx, clamp01(tonumber(tNorm) or 0.5)) then return false end
    if P.wait.tacticalViews ~= false then P.viewMode = "tour" end
    showHud()
    local shot = P.shots[idx]
    return true, shot.id, shot.label
end

local function refreshShots()
    local oldShot = P.shots[P.idx]
    P.shots = buildShots(P.world)
    P.idx = 0
    for idx, shot in ipairs(P.shots) do
        if oldShot and shot.id == oldShot.id then
            P.idx = idx
            break
        end
    end
end

local function stepTour(dtSec)
    local shot = P.shots[P.idx]
    if not shot then
        for idx = 1, #P.shots do
            if cutTo(idx, 0) then
                showHud(true)
                break
            end
        end
        return
    end

    if P.tourPaused then return end
    P.shotElapsed = P.shotElapsed + dtSec
    if P.wait.autoCycleShots ~= false and #P.shots > 1 and P.shotElapsed >= shot.duration then
        if nextTourView(true) then return end
    end
    local loc, rot = shot.pose(easeInOutSine(P.shotElapsed / shot.duration))
    presentPose(loc, rot)
end

function M.tick(dtSec)
    if not P.active or _G.DGEX_MAP_LOADING then return end
    local now = os.clock()
    local realDt = P.lastTickClock and (now - P.lastTickClock) or dtSec
    P.lastTickClock = now
    if type(realDt) == "number" and realDt > 0.0005 then
        dtSec = math.min(0.25, realDt)
    else
        dtSec = math.max(0.001, math.min(0.25, tonumber(dtSec) or 0.016))
    end
    P.checkLandmarksIn = P.checkLandmarksIn - dtSec
    if P.checkLandmarksIn <= 0 then
        P.checkLandmarksIn = 0.5
        if not actorNameInWorld(P.pc, P.world) then
            M.stop(true)
            return
        end
        local gs = gameStateOf(P.world)
        P.gs = gs
        if refreshLandmarks(gs) or #P.shots == 0 then
            refreshShots()
            if #P.shots > 0 then showHud(true) end
        end
        if P.isBossMap then
            if not P.bossAwakened and readProperty(gs, "InBossFight") == true then
                P.bossAwakened = true
                showHud(true)
            end
        elseif P.isHost and not P.alarmTriggered and isValidObj(gs) then
            local ok, reached = pcall(function()
                local current, threshold = gs.StartGameCurrent, gs.StartGameThreshold
                return type(current) == "number" and type(threshold) == "number"
                    and threshold > 0 and current >= threshold
            end)
            if ok and reached then M.notifyAlarmTriggered("host_threshold") end
        end
    end

    local vanLoc = getLocation(P.van)
    P.vanInitLoc = P.vanInitLoc or vanLoc
    local wasArrived = P.vanArrived
    P.vanArrived = P.vanArrived or readProperty(P.van, "VanHasArrived") == true
    if not P.vanMoving and (P.vanArrived or vanHasMoved(vanLoc)) then
        P.vanMoving, P.vanMovingClock = true, now
        P.alarmTriggered, P.vanOnWay = true, true
        if P.wait.autoCutToVanOnMove ~= false then
            P.viewMode = "van"
            util.log("[PreviewCam] 货车已驶入车道，自动切至入场追焦")
        end
        showHud(true)
    elseif P.vanArrived and not wasArrived then
        showHud(true)
    end

    if P.viewMode == "van" and (P.vanMoving or (P.wait.tacticalViews == false and P.vanOnWay)) then
        trackVan(dtSec, vanLoc)
    elseif P.viewMode == "tour" then
        stepTour(dtSec)
    else
        local point = tacticalPoint(P.viewMode, P.burrowIdx)
        if point then
            P.tacticalElapsed = P.tacticalElapsed + dtSec
            presentTactical(point)
        else
            returnToTour(false)
            showHud(true)
        end
    end

    P.checkViewIn = P.checkViewIn - dtSec
    if P.checkViewIn <= 0 then
        P.checkViewIn = 0.5
        local target = P.target
        if isValidObj(target) and isValidObj(P.pc) then
            pcall(function()
                local current = P.pc:GetViewTarget()
                if not isValidObj(current) or current:GetFullName() ~= target:GetFullName() then
                    setView(target, 0.0)
                end
            end)
        end
    end
    P.hudIn = P.hudIn - dtSec
    if P.hudIn <= 0 then showHud(true) end
end

function M.stop(skipDestroy)
    if not P.active then return end
    skipDestroy = skipDestroy == true or _G.DGEX_MAP_LOADING == true
    if not skipDestroy then
        local pawn = P.myPawn
        if not isValidObj(pawn) and isValidObj(P.pc) then
            pcall(function() pawn = P.pc.Pawn end)
        end
        setView(pawn, 0.2)
        if isValidObj(P.camActor) then pcall(function() P.camActor:K2_DestroyActor() end) end
        if isValidObj(P.deferredCamera) then pcall(function() P.deferredCamera:K2_DestroyActor() end) end
        if P.hudSeq and hud.getSeq() == P.hudSeq then pcall(hud.hide) end
    end
    P = { active = false, shots = {} }
    util.log("[PreviewCam] 已退出预览视角 (skipDestroy=%s)", tostring(skipDestroy))
end

function M.getStatusString()
    local tactical = P.tactical
    return string.format("active=%s idx=%d/%d vanOnWay=%s camMode=%s viewMode=%s paused=%s phase=%s tactical=cage:%d,burrows:%d,van:%d",
        tostring(P.active == true), P.idx or 0, #P.shots, tostring(P.vanOnWay == true), cameraMode(),
        P.viewMode or "none", tostring(P.tourPaused == true), currentPhase(),
        tactical and tactical.cage and 1 or 0, tactical and #tactical.burrows or 0,
        tactical and tactical.dropoff and 1 or 0)
end

return M
