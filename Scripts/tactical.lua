-- DGExterminatorPlay :: tactical.lua
-- 房主生成和跟踪原生捕鼠夹，主客共用落点预检。
local config = require("config")
local util = require("util")
local alerts = require("alerts")
local anticamp = require("anticamp")
local balance = require("balance")

local M = {}

local TRAP_CLASS = "/Game/BP/Gameplay/Traps/BP_Mousetrap.BP_Mousetrap_C"
local MONTAGE = "/Game/AssetPacks/GenericNPCAnimPack/Animations/Anim_Take_From_Floor1-trap_Montage.Anim_Take_From_Floor1-trap_Montage"
local PUFF = "/Game/Particles/NIAGARA/NS_LittlePuff_02.NS_LittlePuff_02"
local VOICE = "/Game/Sounds/temp/Exterminator/V2/cue/vo_exterm_placetrap_cue.vo_exterm_placetrap_cue"
local ANCHOR_CLASSES = { "BP_Cage_C", "BP_RaccoonBurrow_C" }
local DISABLED_MSG = "现场布设捕鼠夹已在配置中关闭"
local AIRBORNE_MSG = "请在地面上布设捕鼠夹"

local placedTraps, lastPlaceClock, stats, assets

local function isValidObj(obj)
    if not obj then return false end
    local ok, valid = pcall(function() return obj:IsValid() end)
    return ok and valid == true
end

local function fullNameOf(obj)
    if not isValidObj(obj) then return nil end
    local ok, name = pcall(function() return obj:GetFullName() end)
    if ok and type(name) == "string" then return name end
end

local function worldOf(actor)
    if not isValidObj(actor) then return nil end
    local ok, world = pcall(function() return actor:GetWorld() end)
    if ok and isValidObj(world) then return world end
end

local function locationOf(actor)
    if not isValidObj(actor) then return nil end
    local ok, loc = pcall(function()
        local v = actor:K2_GetActorLocation()
        if type(v.X) == "number" and type(v.Y) == "number" and type(v.Z) == "number" then
            return { X = v.X, Y = v.Y, Z = v.Z }
        end
    end)
    if ok then return loc end
end

local function readFlag(actor, property)
    if not isValidObj(actor) then return false end
    local ok, value = pcall(function() return actor[property] end)
    return ok and value == true
end

local function isActiveTrap(actor)
    return isValidObj(actor) and not readFlag(actor, "Deactivated") and not readFlag(actor, "bHidden")
end

local function pruneTraps()
    for i = #placedTraps, 1, -1 do
        local entry = placedTraps[i]
        if entry.triggered or not isActiveTrap(entry.actor) then table.remove(placedTraps, i) end
    end
end

local function maxActiveTraps()
    return balance.getMaxActiveTraps((config.tactical or {}).maxActiveTraps or 3)
end

local function retireTrap(actor)
    if not isValidObj(actor) then return true end
    local deactivated = pcall(function() actor.Deactivated = true end)
    local collisionDisabled = pcall(function() actor:SetActorEnableCollision(false) end)
    local ok, destroyed = pcall(function() return actor:K2_DestroyActor() end)
    return (ok and destroyed ~= false) or (deactivated and collisionDisabled)
end

local function markTriggered(entry)
    entry.triggered = true
    stats.triggered = stats.triggered + 1
    pruneTraps()
    util.log("[Tactical][TrapTriggered] name=%s active=%d/%d",
        tostring(entry.fullName), #placedTraps, maxActiveTraps())
end

local function dispatchDeactivate(selfParam)
    if _G.DGEX_MAP_LOADING then return end
    local ok, trap = pcall(function() return selfParam:get() end)
    local name = ok and fullNameOf(trap)
    if not name then return end
    for _, entry in ipairs(placedTraps) do
        if entry.fullName == name and not entry.triggered and not entry.retiring then
            markTriggered(entry)
            return
        end
    end
end

local function installTrapHook()
    if _G.DGEX_TACTICAL_TRAP_HOOKED or type(RegisterHook) ~= "function" then return end
    local ok = pcall(RegisterHook, TRAP_CLASS .. ":server_DeactivateTrap", function(selfParam)
        local dispatch = _G.DGEX_TACTICAL_TRAP_DISPATCH
        if dispatch then dispatch(selfParam) end
    end)
    if ok then _G.DGEX_TACTICAL_TRAP_HOOKED = true end
end

function M.isEnabled()
    local c = config.tactical
    return c ~= nil and c.enabled ~= false and c.placeMousetrap ~= false
end

function M.reset()
    placedTraps = {}
    lastPlaceClock = -100.0
    stats = { placed = 0, recycled = 0, triggered = 0, rejected = 0 }
    assets = {}
    _G.DGEX_TACTICAL_TRAP_DISPATCH = dispatchDeactivate
end

function M.onDetach()
    if not config.tactical or config.tactical.cleanupOnDetach ~= true then return end
    pruneTraps()
    for _, entry in ipairs(placedTraps) do
        entry.retiring = true
        retireTrap(entry.actor)
    end
    placedTraps = {}
end

local function effectiveCooldownSec()
    return balance.getTrapCooldownSec((config.tactical or {}).cooldownSec or 18.0)
end

local function cooldownAt(now, cdSec)
    if lastPlaceClock < 0.0 then return 0.0 end
    return math.max(0.0, math.max(0.5, cdSec or effectiveCooldownSec()) - (now - lastPlaceClock))
end

function M.getCooldownRemaining()
    return cooldownAt(os.clock())
end

local function isAirborne(pawn)
    if not isValidObj(pawn) then return false end
    local ok, falling = pcall(function()
        local movement = pawn.CharacterMovement
        return isValidObj(movement) and movement:IsFalling()
    end)
    return ok and falling == true
end

local function placementYaw(actor, aimYaw, currentYaw)
    if type(aimYaw) == "number" and math.abs(aimYaw) < math.huge then return aimYaw end
    if type(currentYaw) == "number" and math.abs(currentYaw) < math.huge then return currentYaw end
    local ok, yaw = pcall(function() return actor:K2_GetActorRotation().Yaw end)
    if ok and type(yaw) == "number" and math.abs(yaw) < math.huge then return yaw end
    return 0.0
end

local function capsuleHalfHeight(actor)
    local ok, height = pcall(function()
        local capsule = actor.CapsuleComponent
        if isValidObj(capsule) then return capsule:GetScaledCapsuleHalfHeight() end
    end)
    if ok and type(height) == "number" and height > 0.0 then return height end
    return 140.0
end

local function hasNearbyActor(className, worldName, loc, radius, maxDz, trapsOnly)
    if radius <= 0.0 then return false end
    local ok, list = pcall(FindAllOf, className)
    if not ok or not list then return false end
    for _, actor in pairs(list) do
        local name = fullNameOf(actor)
        if name and not name:find("Default__", 1, true)
            and (not trapsOnly or isActiveTrap(actor))
            and fullNameOf(worldOf(actor)) == worldName then
            local other = locationOf(actor)
            if other and (trapsOnly or other.Z > -2500.0) and math.abs(other.Z - loc.Z) <= maxDz then
                local dx, dy = other.X - loc.X, other.Y - loc.Y
                if dx * dx + dy * dy < radius * radius then return true end
            end
        end
    end
    return false
end

function M.checkPlacementZone(refActor, aimYaw, currentYaw, driverPawn)
    if not M.isEnabled() then return false, "disabled", DISABLED_MSG end
    if _G.DGEX_MAP_LOADING then return false, "map_loading", "换图期间无法布设捕鼠夹" end

    local exLoc = locationOf(refActor)
    local worldName = fullNameOf(worldOf(refActor))
    if not exLoc or not worldName then return false, "no_exterm", "当前无法定位灭杀员" end
    if isAirborne(driverPawn) then return false, "airborne", AIRBORNE_MSG end

    local c = config.tactical
    local yaw = placementYaw(refActor, aimYaw, currentYaw)
    local rad = math.rad(yaw)
    local dist = c.placeDistanceCm or 115.0
    local spawnLoc = {
        X = exLoc.X + math.cos(rad) * dist,
        Y = exLoc.Y + math.sin(rad) * dist,
        Z = exLoc.Z - capsuleHalfHeight(refActor) - 2.0,
    }
    local maxDz = c.sameFloorMaxDzCm or 220.0
    local anchorRadius = c.noTrapNearCageBurrowCm or 400.0
    for _, className in ipairs(ANCHOR_CLASSES) do
        if hasNearbyActor(className, worldName, spawnLoc, anchorRadius, maxDz, false) then
            return false, "near_anchor",
                string.format("铁笼/地洞附近 %.0fm 内禁止布设捕鼠夹", anchorRadius / 100.0)
        end
    end
    if hasNearbyActor("BP_Mousetrap_C", worldName, spawnLoc, c.minTrapSpacingCm or 160.0, maxDz, true) then
        return false, "too_close", "附近已有捕鼠夹，请拉开间距布设"
    end

    return true, nil, nil, spawnLoc, yaw
end

local function getAsset(path, allowLoad)
    if isValidObj(assets[path]) then return assets[path] end
    local ok, obj = pcall(StaticFindObject, path)
    if (not ok or not isValidObj(obj)) and allowLoad and type(LoadAsset) == "function" then
        ok, obj = pcall(LoadAsset, path)
    end
    if ok and isValidObj(obj) then
        assets[path] = obj
        return obj
    end
end

local function setInstigator(actor, instigator)
    if not isValidObj(actor) or not isValidObj(instigator) then return end
    local ok, assigned = pcall(function()
        local sys = StaticFindObject("/Script/Engine.Default__KismetSystemLibrary")
        if not isValidObj(sys) then return false end
        sys:SetObjectPropertyByName(actor, FName("Instigator"), instigator)
        return true
    end)
    if not ok or not assigned then pcall(function() actor.Instigator = instigator end) end
end

local function yawToQuat(yaw)
    local halfAngle = math.rad(yaw) / 2.0
    return { X = 0.0, Y = 0.0, Z = math.sin(halfAngle), W = math.cos(halfAngle) }
end

local function spawnTrap(exterm, spawnLoc, yaw)
    local world = worldOf(exterm)
    local trapClass = getAsset(TRAP_CLASS, true)
    if not world or not trapClass then return nil end
    installTrapHook()

    local trap, deferred
    local transform = {
        Translation = spawnLoc,
        Rotation = yawToQuat(yaw),
        Scale3D = { X = 1.0, Y = 1.0, Z = 1.0 },
    }
    pcall(function()
        local statics = StaticFindObject("/Script/Engine.Default__GameplayStatics")
        if not isValidObj(statics) then return end
        deferred = statics:BeginDeferredActorSpawnFromClass(world, trapClass, transform, 1, exterm, 0)
        if not isValidObj(deferred) then return end
        setInstigator(deferred, exterm)
        trap = statics:FinishSpawningActor(deferred, transform, 0)
    end)
    if isValidObj(trap) then return trap end
    if isValidObj(deferred) and not retireTrap(deferred) then return nil end

    pcall(function()
        trap = world:SpawnActor(trapClass, spawnLoc, { Pitch = 0.0, Yaw = yaw, Roll = 0.0 })
    end)
    if isValidObj(trap) then
        setInstigator(trap, exterm)
        return trap
    end
end

local function sendFeedback(ctx, ok, msg)
    if ctx.driverIsLocal then
        pcall(util.notify, msg)
        return
    end
    pcall(function()
        local pc = ctx.driverPC
        if not isValidObj(pc) and isValidObj(ctx.driverPawn) then pc = ctx.driverPawn:GetController() end
        if isValidObj(pc) then pc:OC_ExterminatorAlert(FText(ok and msg or "[捕鼠夹失败] " .. msg)) end
    end)
end

local function reject(ctx, reason, msg)
    stats.rejected = stats.rejected + 1
    util.log("[Tactical][TrapReject] reason=%s", reason)
    sendFeedback(ctx, false, msg)
    return false
end

local function playPlacementEffects(ctx, loc, c)
    local exterm = ctx.exterm
    local montageOk, vfxOk = false, false
    local montage = c.playMontage ~= false and getAsset(MONTAGE, true)
    if montage and isValidObj(exterm) then
        montageOk = pcall(function()
            exterm:Server_PlayMontageAnimation(montage, false, true, 1.35, false,
                ctx.flashlightHidden == true, false, true)
        end)
    end

    local puff = c.playVfx ~= false and getAsset(PUFF, true)
    if puff then
        local ok, played = pcall(function()
            local pc = util.findLocalPC()
            if not isValidObj(pc) then return false end
            pc:CreateVFXAtLocation_Int(puff, loc, { Pitch = 0.0, Yaw = 0.0, Roll = 0.0 },
                { X = 1.0, Y = 1.0, Z = 1.0 }, nil)
            return true
        end)
        vfxOk = ok and played == true
    end

    local feel = config.huntFeel
    local quiet = feel and feel.enabled ~= false and feel.flashlightTactics ~= false and ctx.flashlightHidden == true
    local voice = c.playVoice ~= false and not quiet and getAsset(VOICE, false)
    if voice and isValidObj(exterm) then
        pcall(function() exterm:HandlePlayExterminatorSound_Int(voice, false, nil, true, false) end)
    end
    return montageOk, vfxOk
end

function M.placeMousetrap(ctx)
    if not M.isEnabled() then return reject(ctx, "disabled", DISABLED_MSG) end
    if _G.DGEX_MAP_LOADING then return false end
    if not isValidObj(ctx.exterm) then return reject(ctx, "no_exterm", "当前无法定位灭杀员") end
    if ctx.immobilized or ctx.carrying or ctx.jailHandoff then
        return reject(ctx, "busy", "当前状态无法布设捕鼠夹")
    end
    if anticamp.isPenalized() then
        return reject(ctx, "anticamp", "反守门惩罚期间无法布设捕鼠夹")
    end
    if isAirborne(ctx.driverPawn) then return reject(ctx, "airborne", AIRBORNE_MSG) end

    local c = config.tactical
    local now = os.clock()
    local cdSec = effectiveCooldownSec()
    local jitterSlack = ctx.driverIsLocal and 0.0 or 0.20
    if lastPlaceClock >= 0.0 and now - lastPlaceClock < math.max(0.5, cdSec - jitterSlack) then
        return reject(ctx, "cooldown", string.format("捕鼠夹冷却中（剩余 %.1f 秒）", cooldownAt(now, cdSec)))
    end

    local ok, reason, msg, loc, yaw = M.checkPlacementZone(ctx.exterm, ctx.aimYaw, ctx.currentYaw)
    if not ok then return reject(ctx, reason, msg) end

    pruneTraps()
    local maxActive = maxActiveTraps()
    if #placedTraps >= maxActive and c.replaceOldestAtCap == false then
        return reject(ctx, "cap_reached", string.format("场上主动捕鼠夹已达上限 (%d/%d)", #placedTraps, maxActive))
    end

    local trap = spawnTrap(ctx.exterm, loc, yaw)
    if not isValidObj(trap) then return reject(ctx, "spawn_failed", "捕鼠夹生成失败，请重试") end

    -- 新夹生成后再回收旧夹，生成失败时场上的夹子仍可使用。
    local recycled = false
    while #placedTraps >= maxActive and isActiveTrap(trap) do
        local old = placedTraps[1]
        old.retiring = true
        if not retireTrap(old.actor) then
            old.retiring = nil
            retireTrap(trap)
            return reject(ctx, "recycle_failed", "旧捕鼠夹回收失败，请重试")
        end
        table.remove(placedTraps, 1)
        stats.recycled = stats.recycled + 1
        recycled = true
        util.log("[Tactical][TrapRecycle] name=%s", old.fullName)
    end

    local name = fullNameOf(trap)
    lastPlaceClock = now
    local entry = { actor = trap, fullName = name, placedAt = now, x = loc.X, y = loc.Y, z = loc.Z }
    placedTraps[#placedTraps + 1] = entry
    stats.placed = stats.placed + 1
    pcall(function() if isValidObj(trap) then trap:FlushNetDormancy() end end)
    pcall(function() if isValidObj(trap) then trap:ForceNetUpdate() end end)
    -- BeginPlay 期间已经触发的夹子可能早于列表登记收到钩子。
    if not entry.triggered and readFlag(trap, "Deactivated") then markTriggered(entry) end
    pruneTraps()

    pcall(alerts.notifySelfAction, 0.8)
    local montage, vfx = playPlacementEffects(ctx, loc, c)
    util.log("[Tactical][TrapPlaced] name=%s pos=(%.0f,%.0f,%.0f) yaw=%.0f active=%d/%d recycled=%s montage=%s vfx=%s",
        tostring(name), loc.X, loc.Y, loc.Z, yaw, #placedTraps, maxActive, tostring(recycled),
        tostring(montage), tostring(vfx))
    sendFeedback(ctx, true, string.format("已布设捕鼠夹 (%d/%d)%s（冷却 %.0fs）",
        #placedTraps, maxActive, recycled and " · 已回收最早夹子" or "", cdSec))
    return true
end

function M.getActiveCount()
    if _G.DGEX_MAP_LOADING then return 0 end
    pruneTraps()
    return #placedTraps
end

function M.logStatus()
    util.log("[Tactical][Status] enabled=%s active=%d/%d placed=%d recycled=%d triggered=%d rejected=%d cdRem=%.1fs",
        tostring(M.isEnabled()), M.getActiveCount(), maxActiveTraps(), stats.placed, stats.recycled,
        stats.triggered, stats.rejected, M.getCooldownRemaining())
end

M.reset()
return M
