-- 房主权威的狩猎感官，余波经 alerts 单播，语音与反应粒子走原生多播。
local config = require("config")
local util = require("util")
local alerts = require("alerts")

local M = {}
local SOUND_PATHS = {
    grab = "/Game/Sounds/temp/Exterminator/V2/cue/vo_exterm_grabsuccess_cue.vo_exterm_grabsuccess_cue",
    jail = "/Game/Sounds/temp/Exterminator/V2/cue/vo_exterm_jailcomplete_cue.vo_exterm_jailcomplete_cue",
    rage = "/Game/Sounds/temp/Exterminator/V2/cue/vo_exterm_stunrecover_cue.vo_exterm_stunrecover_cue",
    spot = "/Game/Sounds/temp/Exterminator/V2/cue/vo_exterm_aggroonly_cue.vo_exterm_aggroonly_cue",
    hmm = "/Game/Sounds/temp/Exterminator/V2/cue/vo_exterm_hmm_cue.vo_exterm_hmm_cue",
}

local H = {
    active = false,
    exterm = nil, extermCtrl = nil, driverPawn = nil, driverName = nil, driverIsLocal = false,
    flashlightHidden = false,
    prevCarriedName = nil,
    lastScanClock = -100.0,
    lastVoiceClock = {},
    lastSilentVoiceClock = {},
    lastSpotClock = -100.0,
    lastRustleReactionClock = -100.0,
    lastTrailPulseClock = -100.0,
    warmTrails = {},
    lastSprintSampleByRaccoon = {},
    soundCache = {},
    warnedSounds = {},
    stats = { voices = 0, particles = 0, spots = 0, trailSamples = 0, trailPulses = 0, stealthToggles = 0 },
}

local function cfg() return config.huntFeel or {} end
function M.isEnabled() return cfg().enabled ~= false end
local function isVoiceEnabled() return M.isEnabled() and cfg().voiceAndReactions ~= false end
local function isFlashlightTacticsEnabled() return M.isEnabled() and cfg().flashlightTactics ~= false end
local function isScentTrailEnabled() return M.isEnabled() and cfg().scentTrailPulse ~= false end
local function isSilentStealth() return isFlashlightTacticsEnabled() and H.flashlightHidden end
local function isHostRunning() return H.active and not _G.DGEX_MAP_LOADING end

local function isValidObj(obj)
    if not obj then return false end
    local ok, valid = pcall(function() return obj:IsValid() == true end)
    return ok and valid
end

local function fullNameOf(obj)
    if not isValidObj(obj) then return nil end
    local ok, name = pcall(function() return obj:GetFullName() end)
    return ok and type(name) == "string" and name or nil
end

local function getActorLoc(actor)
    local ok, loc = pcall(function()
        local v = actor:K2_GetActorLocation()
        local x, y, z = v.X, v.Y, v.Z
        if type(x) == "number" and type(y) == "number" and type(z) == "number" then
            return { X = x, Y = y, Z = z }
        end
    end)
    return ok and loc or nil
end

local function horizontalDist(dx, dy) return math.sqrt(dx * dx + dy * dy) end

local function resolveSoundCue(key)
    local cue = H.soundCache[key]
    if isValidObj(cue) then return cue end
    H.soundCache[key] = nil
    local path = SOUND_PATHS[key]
    local ok
    ok, cue = pcall(StaticFindObject, path)
    if (not ok or not isValidObj(cue)) and type(LoadAsset) == "function" then
        ok, cue = pcall(LoadAsset, path)
    end
    if ok and isValidObj(cue) then
        H.soundCache[key] = cue
        return cue
    end
    if not H.warnedSounds[key] then
        H.warnedSounds[key] = true
        util.log("[HuntFeel][WARN] 语音资产未加载 key=%s path=%s", key, path)
    end
    return nil
end

local function playVoice(exterm, key, cooldownSec, allowDuringStealth)
    if not isVoiceEnabled() or not isValidObj(exterm) then return false end
    local now = os.clock()
    if now - (H.lastVoiceClock[key] or -100.0) < cooldownSec then return false end
    if not allowDuringStealth and isSilentStealth() then
        if now - (H.lastSilentVoiceClock[key] or -100.0) >= cooldownSec then
            H.lastSilentVoiceClock[key] = now
            util.log("[HuntFeel][VoiceSilent] key=%s (flashlight_off)", key)
        end
        return false
    end
    local cue = resolveSoundCue(key)
    if not cue then return false end
    local ok = pcall(function() exterm:HandlePlayExterminatorSound_Int(cue, false, nil, true, false) end)
    if ok then
        H.lastVoiceClock[key] = now
        H.stats.voices = H.stats.voices + 1
    end
    util.log("[HuntFeel][Voice] key=%s ok=%s", key, tostring(ok))
    return ok
end

local function spawnParticle(exterm, isExclamation, allowDuringStealth)
    if not isVoiceEnabled() or not isValidObj(exterm) then return false end
    if not allowDuringStealth and isSilentStealth() then return false end
    local ok = pcall(function() exterm:ServerSpawnReactionParticle_Int(false, isExclamation == true) end)
    if ok then H.stats.particles = H.stats.particles + 1 end
    util.log("[HuntFeel][Particle] type=%s ok=%s", isExclamation and "exclamation" or "question", tostring(ok))
    return ok
end

local function pruneWarmTrails(now)
    local ttl = cfg().trailTtlSec or 8.0
    for i = #H.warmTrails, 1, -1 do
        if now - H.warmTrails[i].createdAt > ttl then table.remove(H.warmTrails, i) end
    end
end

local function recordWarmTrail(loc, source, key)
    if not isHostRunning() or not isScentTrailEnabled() or not loc then return false end
    local now = os.clock()
    pruneWarmTrails(now)
    local sample = { X = loc.X, Y = loc.Y, Z = loc.Z }
    if source == "sprint" and key then
        local prev = H.lastSprintSampleByRaccoon[key]
        if prev and now - prev.clock < 1.0
            and horizontalDist(sample.X - prev.loc.X, sample.Y - prev.loc.Y) < 250.0 then
            return false
        end
        H.lastSprintSampleByRaccoon[key] = { clock = now, loc = sample }
    end
    if #H.warmTrails >= 6 then table.remove(H.warmTrails, 1) end
    H.warmTrails[#H.warmTrails + 1] = { loc = sample, createdAt = now, source = source, key = key, pulsed = false }
    H.stats.trailSamples = H.stats.trailSamples + 1
    util.log("[HuntFeel][TrailSample] src=%s loc=(%.0f,%.0f,%.0f) count=%d",
        source, sample.X, sample.Y, sample.Z, #H.warmTrails)
    return true
end

local function isEnemyActiveRaccoon(r, rFull, exFull)
    if not rFull or rFull == H.driverName or rFull:find("Default__", 1, true) then return false end
    local ok, excluded = pcall(function()
        local ps = r.PlayerState
        if isValidObj(ps) and (ps["HasBeenCaptured?"] == true or ps["Escaped?"] == true) then return true end
        if r.CurrentlyAttachedAttacking == true then return true end
        local parent = r:GetAttachParentActor()
        return parent == H.exterm or (exFull ~= nil and fullNameOf(parent) == exFull)
    end)
    return ok and not excluded
end

local function isRaccoonHiding(r)
    local hideOut = { Hiding = false }
    local ok = pcall(function() r:GetIsHiding_Int(hideOut) end)
    if ok and hideOut.Hiding == true then return true end
    local okProp, hidden = pcall(function() return r.IsHiding == true end)
    if okProp and hidden then return true end
    okProp, hidden = pcall(function() return r["IsHiding?"] == true end)
    return okProp and hidden
end

local function getSpotYaw()
    local ok, yaw = pcall(function() return H.exterm:K2_GetActorRotation().Yaw end)
    if ok and type(yaw) == "number" then return yaw end
    ok, yaw = pcall(function() return H.driverPawn:GetBaseAimRotation().Yaw end)
    return ok and type(yaw) == "number" and yaw or nil
end

local function hasLineOfSight(r)
    local ctrl = H.extermCtrl
    if not isValidObj(ctrl) then
        local ok
        ok, ctrl = pcall(function() return H.exterm:GetController() end)
        if not ok or not isValidObj(ctrl) then return false end
    end
    local ok, los = pcall(function()
        return ctrl:LineOfSightTo(r, { X = 0.0, Y = 0.0, Z = 0.0 }, false)
    end)
    return ok and los == true
end

local function tryTrailPulse(now, exLoc, c)
    pruneWarmTrails(now)
    if now - H.lastTrailPulseClock < (c.trailCooldownSec or 6.0) then return end
    for i = #H.warmTrails, 1, -1 do
        local pt = H.warmTrails[i]
        local loc = pt.loc
        local d2 = horizontalDist(loc.X - exLoc.X, loc.Y - exLoc.Y)
        if not pt.pulsed and d2 >= (c.trailMinDist or 450.0) and d2 <= (c.trailMaxDist or 1400.0)
            and math.abs(loc.Z - exLoc.Z) <= 350.0 then
            pt.pulsed = true
            if alerts.emitTrailPulse(loc, "发现逃窜余波") then
                H.lastTrailPulseClock = now
                H.stats.trailPulses = H.stats.trailPulses + 1
                util.log("[HuntFeel][TrailPulse] src=%s age=%.1fs d2=%.0fcm", pt.source, now - pt.createdAt, d2)
            end
            return
        end
    end
end

function M.onTier3Rustle()
    if not isHostRunning() or not isVoiceEnabled() or isSilentStealth() then return end
    local now, cooldown = os.clock(), cfg().rustleVoiceCooldownSec or 8.0
    if now - H.lastRustleReactionClock < cooldown then return end
    H.lastRustleReactionClock = now
    playVoice(H.exterm, "hmm", cooldown, false)
    spawnParticle(H.exterm, false, false)
end

function M.stopHost()
    H.active = false
    H.exterm, H.extermCtrl, H.driverPawn, H.driverName, H.driverIsLocal = nil, nil, nil, nil, false
    H.flashlightHidden, H.prevCarriedName = false, nil
    H.lastScanClock, H.lastSpotClock, H.lastRustleReactionClock, H.lastTrailPulseClock = -100.0, -100.0, -100.0, -100.0
    H.lastVoiceClock, H.lastSilentVoiceClock = {}, {}
    H.warmTrails, H.lastSprintSampleByRaccoon = {}, {}
    alerts.setStealthListening(false)
    alerts.setOnHostAlertCallback(nil)
end

function M.startHost(exterm, extermCtrl, driverPawn, driverName, driverIsLocal)
    M.stopHost()
    H.active = true
    H.exterm, H.extermCtrl, H.driverPawn, H.driverName = exterm, extermCtrl, driverPawn, driverName
    H.driverIsLocal = driverIsLocal == true
    if not M.isEnabled() then return end
    alerts.setOnHostAlertCallback(function(tier, rawLoc)
        if tier == 2 then
            recordWarmTrail(rawLoc, "sound", "sound")
        elseif tier == 3 then
            M.onTier3Rustle()
        end
    end)
    util.log("[HuntFeel] Host 会话启动 enabled=%s voice=%s flashlight=%s trail=%s",
        tostring(M.isEnabled()), tostring(isVoiceEnabled()), tostring(isFlashlightTacticsEnabled()), tostring(isScentTrailEnabled()))
end

function M.reset()
    M.stopHost()
    H.soundCache, H.warnedSounds = {}, {}
    for key in pairs(H.stats) do H.stats[key] = 0 end
end

function M.onFlashlightToggled(exterm, hidden)
    if not isHostRunning() then return end
    H.flashlightHidden = hidden == true
    local stealth = isSilentStealth()
    alerts.setStealthListening(stealth)
    if isFlashlightTacticsEnabled() then
        H.stats.stealthToggles = H.stats.stealthToggles + 1
        util.log("[HuntFeel][Stealth] flashlightHidden=%s acousticBoost=%s voiceSilent=%s",
            tostring(H.flashlightHidden), tostring(stealth), tostring(stealth))
    end
end

function M.sampleCarrier(carriedObj)
    if not isHostRunning() or not M.isEnabled() then return end
    local curName = fullNameOf(carriedObj)
    if curName and not H.prevCarriedName then
        playVoice(H.exterm, "grab", cfg().grabVoiceCooldownSec or 3.0, false)
    end
    H.prevCarriedName = curName
end

function M.onJailComplete(exterm)
    if not isHostRunning() or not M.isEnabled() then return end
    playVoice(exterm or H.exterm, "jail", cfg().jailVoiceCooldownSec or 3.0, false)
end

function M.onRageTrigger(exterm, wasBreakFree)
    if not isHostRunning() or not M.isEnabled() then return end
    exterm = exterm or H.exterm
    playVoice(exterm, "rage", cfg().rageVoiceCooldownSec or 6.0, true)
    if wasBreakFree == true then spawnParticle(exterm, true, true) end
end

function M.tickHost(exterm, extermCtrl, driverPawn, driverName, flashlightHidden, immobilized, inJailHandoff)
    if not isHostRunning() then return end
    if not M.isEnabled() then
        alerts.setStealthListening(false)
        return
    end
    H.exterm, H.extermCtrl, H.driverPawn, H.driverName = exterm, extermCtrl, driverPawn, driverName
    H.flashlightHidden = flashlightHidden == true
    alerts.setStealthListening(isSilentStealth())

    local c, now = cfg(), os.clock()
    if now - H.lastScanClock < (c.spotCheckIntervalSec or 0.32) then return end
    H.lastScanClock = now
    local canReact = not immobilized and not inJailHandoff
    local spotCooldown = c.spotCooldownSec or 12.0
    local needSpotlight = isFlashlightTacticsEnabled() and not H.flashlightHidden and canReact
        and now - H.lastSpotClock >= spotCooldown
    local needTrail = isScentTrailEnabled()
    if not (needSpotlight or needTrail) or not isValidObj(exterm) then return end
    local exLoc = getActorLoc(exterm)
    if not exLoc then return end

    local yaw = needSpotlight and getSpotYaw()
    needSpotlight = type(yaw) == "number"
    local fx, fy, minDot
    if needSpotlight then
        local rad = math.rad(yaw)
        fx, fy = math.cos(rad), math.sin(rad)
        minDot = math.cos(math.rad(c.spotConeHalfDeg or 24.0))
    end

    if needSpotlight or needTrail then
        local ok, raccoons = pcall(FindAllOf, config.raccoonClass)
        local exFull = fullNameOf(exterm)
        for _, r in pairs(ok and type(raccoons) == "table" and raccoons or {}) do
            local rFull = fullNameOf(r)
            if isEnemyActiveRaccoon(r, rFull, exFull) and not isRaccoonHiding(r) then
                local loc = getActorLoc(r)
                if loc then
                    if needTrail then
                        local okVel, speed = pcall(function()
                            local vel = r:GetVelocity()
                            return horizontalDist(vel.X, vel.Y)
                        end)
                        if okVel and speed >= (c.sprintSpeedThreshold or 420.0) then
                            recordWarmTrail(loc, "sprint", rFull)
                        end
                    end
                    if needSpotlight then
                        local dx, dy, dz = loc.X - exLoc.X, loc.Y - exLoc.Y, loc.Z - exLoc.Z
                        local d2 = horizontalDist(dx, dy)
                        local dot = d2 > 0.0 and (fx * dx + fy * dy) / d2 or 1.0
                        if d2 <= (c.spotMaxDist or 1500.0) and math.abs(dz) <= 280.0
                            and (d2 <= 180.0 or dot >= minDot) and hasLineOfSight(r) then
                            H.lastSpotClock = now
                            playVoice(exterm, "spot", spotCooldown, false)
                            spawnParticle(exterm, true, false)
                            H.stats.spots = H.stats.spots + 1
                            util.log("[HuntFeel][Spotlight] 照中目标 %s d2=%.0fcm dot=%.2f los=true", util.shortName(rFull), d2, dot)
                            needSpotlight = false
                        end
                    end
                end
            end
        end
    end
    if needTrail and canReact then tryTrailPulse(now, exLoc, c) end
end

function M.logStatus()
    local s = H.stats
    util.log("[HuntFeel][Status] enabled=%s active=%s stealth=%s warmTrails=%d voices=%d particles=%d spots=%d samples=%d pulses=%d toggles=%d",
        tostring(M.isEnabled()), tostring(H.active), tostring(isSilentStealth()), #H.warmTrails,
        s.voices, s.particles, s.spots, s.trailSamples, s.trailPulses, s.stealthToggles)
end

return M
