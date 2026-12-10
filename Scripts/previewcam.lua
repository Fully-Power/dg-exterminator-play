-- DGExterminatorPlay :: previewcam.lua
-- 本地观战镜头。地图锚点及原版货车进度仅读取。
local config = require("config")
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

local function findAnchorActor(world, gs, refName, className)
    local function inWorld(actor)
        if not isValidObj(actor) then return false end
        local ok, valid = pcall(function()
            local actorWorld = worldOf(actor)
            return actorWorld and actorWorld:GetFullName() == world:GetFullName()
                and not actor:GetFullName():find("Default__", 1, true)
        end)
        return ok and valid
    end

    local actor
    if gs and refName then pcall(function() actor = gs[refName] end) end
    if inWorld(actor) then return actor end
    local okAll, actors = pcall(FindAllOf, className)
    if okAll and actors then
        for _, candidate in pairs(actors) do
            if inWorld(candidate) then return candidate end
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
        local sp = ref and ref.Spline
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

local function buildShots(world)
    P.preset = nil
    if okPresets and type(previewpresets) == "table" and type(previewpresets.getPreset) == "function" then
        local ok, preset = pcall(function() return previewpresets.getPreset(world:GetFullName()) end)
        if ok then P.preset = preset end
    end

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

local function showHud(periodic)
    P.hudIn = P.wait.hudRefreshSec or 4.2
    -- 让单独唤出的 F1 键位卡与模式提示按自己的时长显示。
    if periodic and hud.isVisible() and hud.getSeq() ~= P.hudSeq then return end
    local message
    if P.vanOnWay then
        message = "[警报触发！] 灭杀员货车正在驶入现场，即将下车接管..."
    else
        local shot = P.shots[P.idx]
        message = string.format("[地图巡礼 · %d/%d %s] 运镜播放中，等待警报进场 | 空格切镜头 | F1看键位",
            P.idx or 0, #P.shots, shot and shot.label or "地图预览")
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
        lastTickClock = os.clock(),
    }
    refreshLandmarks(gameStateOf(world))
    P.shots = buildShots(world)
    for idx = 1, #P.shots do
        if cutTo(idx, 0) then break end
    end
    showHud()
    local shot = P.shots[P.idx]
    util.log("[PreviewCam] 已启动地图/货车预览 (shots=%d cur=%s camMode=%s)",
        #P.shots, shot and shot.id or "none", cameraMode())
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
        if vanHasMoved(vanLoc) and distanceSquared(vanLoc, spline.endLoc) <= 3600 * 3600 then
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

function M.notifyVanOnWay()
    if not P.active or P.vanOnWay then return end
    P.vanOnWay = true
    P.vanTrackElapsed = 0
    trackVan(0, getLocation(P.van))
    showHud()
end

function M.nextView()
    if not P.active or P.vanOnWay or #P.shots <= 1 then return false end
    for step = 1, #P.shots do
        local idx = ((P.idx + step - 1) % #P.shots) + 1
        if idx ~= P.idx and cutTo(idx, 0) then
            showHud()
            util.log("[PreviewCam] 切换预览机位 -> %d/%d (%s)", idx, #P.shots, P.shots[idx].label)
            return true
        end
    end
    return false
end

function M.getShotCount()
    return #(P.shots or {})
end

function M.selectShot(idx, tNorm)
    if not P.active or type(idx) ~= "number" or not P.shots[idx] then return false end
    if not cutTo(idx, clamp01(tonumber(tNorm) or 0.5)) then return false end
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
                showHud()
                break
            end
        end
        return
    end

    P.shotElapsed = P.shotElapsed + dtSec
    if P.wait.autoCycleShots ~= false and #P.shots > 1 and P.shotElapsed >= shot.duration then
        if M.nextView() then return end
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
        local gs = gameStateOf(P.world)
        if refreshLandmarks(gs) or #P.shots == 0 then
            refreshShots()
            if #P.shots > 0 then showHud(true) end
        end
        if not P.vanOnWay and gs then
            local ok, reached = pcall(function()
                local current, threshold = gs.StartGameCurrent, gs.StartGameThreshold
                return type(current) == "number" and type(threshold) == "number"
                    and threshold > 0 and current >= threshold
            end)
            if ok and reached then M.notifyVanOnWay() end
        end
    end

    local vanLoc = getLocation(P.van)
    P.vanInitLoc = P.vanInitLoc or vanLoc
    if not P.vanOnWay and vanHasMoved(vanLoc) then M.notifyVanOnWay() end
    if P.vanOnWay then
        trackVan(dtSec, vanLoc)
    else
        stepTour(dtSec)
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
        if not isValidObj(pawn) then pcall(function() pawn = P.pc.Pawn end) end
        setView(pawn, 0.2)
        if isValidObj(P.camActor) then pcall(function() P.camActor:K2_DestroyActor() end) end
        if isValidObj(P.deferredCamera) then pcall(function() P.deferredCamera:K2_DestroyActor() end) end
        if P.hudSeq and hud.getSeq() == P.hudSeq then pcall(hud.hide) end
    end
    P = { active = false, shots = {} }
    util.log("[PreviewCam] 已退出预览视角 (skipDestroy=%s)", tostring(skipDestroy))
end

function M.getStatusString()
    return string.format("active=%s idx=%d/%d vanOnWay=%s camMode=%s",
        tostring(P.active == true), P.idx or 0, #P.shots, tostring(P.vanOnWay == true), cameraMode())
end

return M
