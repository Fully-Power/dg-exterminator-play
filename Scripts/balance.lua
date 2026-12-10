-- DGExterminatorPlay :: balance.lua
-- 从活跃世界的 PlayerArray 采样，供房主和客机共用多人局曲线。
local config = require("config")
local util = require("util")

local M = {}
local SOLO_COUNTS = { total = 1, free = 1, captured = 0, escaped = 0 }
local B = { cachedCounts = SOLO_COUNTS }
local COOLDOWN_FIELDS = { attack = "attackCdMult", kick = "kickCdMult", rage = "rageCdMult" }
local ENDGAME_FIELDS = {
    "chaseMult", "carryMult", "attackCdMult", "kickCdMult",
    "rageCdMult", "trapCdMult", "antiCampTimeMult",
}

local function isValidObj(obj)
    if not obj then return false end
    local ok, valid = pcall(function() return obj:IsValid() end)
    return ok and valid == true
end

local function playerStateOf(pawn)
    if not isValidObj(pawn) then return nil end
    local ok, ps = pcall(function() return pawn.PlayerState end)
    if ok and isValidObj(ps) then return ps end
end

local function sampleCounts()
    local counts = { total = 0, free = 0, captured = 0, escaped = 0 }
    local seen = {}
    local ok, sampled = pcall(function()
        -- travelguard 加载 client，首次采样时再获取，避免初始化循环。
        local gs = require("travelguard").getActiveWorldGameState(true)
        if not isValidObj(gs) then return false end
        local arr = gs.PlayerArray
        if not arr or type(arr.ForEach) ~= "function" then return false end
        arr:ForEach(function(_, elem)
            local got, ps = pcall(function() return elem:get() end)
            if not got or not isValidObj(ps) or ps.bIsInactive == true then return end
            local name = ps:GetFullName()
            if type(name) ~= "string" or name == "" or seen[name] then return end
            seen[name] = true
            if name == B.driverPSFull or (B.driverPlayerId ~= nil and ps.PlayerId == B.driverPlayerId) then
                return
            end
            local captured = ps["HasBeenCaptured?"] == true
            local escaped = ps["Escaped?"] == true
            counts.total = counts.total + 1
            if captured then counts.captured = counts.captured + 1 end
            if escaped then counts.escaped = counts.escaped + 1 end
            if not captured and not escaped then counts.free = counts.free + 1 end
        end)
        return true
    end)
    return ok and sampled and counts or SOLO_COUNTS
end

function M.isEnabled()
    return config.multiBalance ~= nil and config.multiBalance.enabled ~= false
end

function M.setContext(driverPawn, exterm)
    if _G.DGEX_MAP_LOADING then return end
    local ps = playerStateOf(driverPawn)
    if not ps and isValidObj(exterm) then
        local ok, parent = pcall(function() return exterm:GetAttachParentActor() end)
        if ok then
            driverPawn = parent
            ps = playerStateOf(parent)
        end
    end

    local name, id, pawnName
    if ps then
        pcall(function() name = ps:GetFullName() end)
        pcall(function() id = ps.PlayerId end)
        pcall(function() pawnName = driverPawn:GetFullName() end)
    end
    if type(name) ~= "string" or name == "" then name = nil end
    if type(id) ~= "number" then id = nil end
    if name ~= B.driverPSFull or id ~= B.driverPlayerId then
        B.lastSampleClock = nil
        B.cachedCounts = SOLO_COUNTS
    end
    B.driverPSFull, B.driverPlayerId = name, id
    B.exterm, B.driverPawnFull = exterm, pawnName
    M.getEnemyCounts()
end

function M.reset()
    B = { cachedCounts = SOLO_COUNTS }
end

function M.getEnemyCounts()
    if _G.DGEX_MAP_LOADING or not B.driverPSFull then return SOLO_COUNTS end
    local now = os.clock()
    if not B.lastSampleClock or now - B.lastSampleClock >= 0.25 then
        B.lastSampleClock = now
        B.cachedCounts = sampleCounts()
    end
    return B.cachedCounts
end

local function isContextCarrying()
    if not isValidObj(B.exterm) then return false end
    local ok, carrying = pcall(function()
        local carried = B.exterm.CarriedRaccoon
        return isValidObj(carried) and carried:GetFullName() ~= B.driverPawnFull
            and carried.CurrentlyAttachedAttacking ~= true
    end)
    return ok and carrying == true
end

function M.getProfile(isCarrying)
    local counts = M.getEnemyCounts()
    local tierN = math.max(1, math.min(3, counts.total))
    local p = {
        tierN = tierN,
        totalEnemies = counts.total, freeEnemies = counts.free,
        capturedEnemies = counts.captured, escapedEnemies = counts.escaped,
        tierTag = "1v1", endgameRelieved = false,
        chaseMult = 1.0, carryMult = 1.0,
        attackCdMult = 1.0, kickCdMult = 1.0, rageCdMult = 1.0, trapCdMult = 1.0,
        maxActiveTrapsDelta = 0, antiCampTimeMult = 1.0, breakoutFillMult = 1.0,
    }
    if not M.isEnabled() or tierN <= 1 then return p end

    local cfg = config.multiBalance
    local tier = (cfg.tiers or {})[tierN] or {}
    p.tierTag = string.format("1v%d", tierN)
    if cfg.scaleDynamicSpeed ~= false then
        p.chaseMult = tier.chaseMult or 1.0
        p.carryMult = tier.carryMult or 1.0
    end
    if cfg.scaleCooldowns ~= false then
        p.attackCdMult = tier.attackCdMult or 1.0
        p.kickCdMult = tier.kickCdMult or 1.0
        p.rageCdMult = tier.rageCdMult or 1.0
        p.trapCdMult = tier.trapCdMult or 1.0
    end
    if cfg.scaleTrapCap ~= false then
        p.maxActiveTrapsDelta = math.floor(tier.maxActiveTrapsDelta or 0)
    end
    if cfg.scaleAntiCamp ~= false then
        p.antiCampTimeMult = tier.antiCampTimeMult or 1.0
        p.breakoutFillMult = tier.breakoutFillMult or 1.0
    end

    if cfg.endgamePressureRelief ~= false and counts.free <= 1 then
        if isCarrying == nil then isCarrying = isContextCarrying() end
        if not isCarrying then
            local blend = math.max(0.0, math.min(1.0, tonumber(cfg.endgameBlendToSolo) or 0.75))
            for _, field in ipairs(ENDGAME_FIELDS) do
                local v = p[field]
                p[field] = v + (1.0 - v) * blend
            end
            p.tierTag = p.tierTag .. "->1v1"
            p.endgameRelieved = true
        end
    end
    return p
end

function M.getSpeedMultipliers(isCarrying)
    local p = M.getProfile(isCarrying)
    return p.chaseMult, p.carryMult, p.tierTag, p
end

function M.scaleCooldownTicks(skillName, baseTicks)
    local field = COOLDOWN_FIELDS[skillName]
    if not field then return baseTicks end
    local p = M.getProfile()
    if p.tierTag == "1v1" or config.multiBalance.scaleCooldowns == false then return baseTicks end
    return math.max(10, math.floor(baseTicks * p[field] + 0.5))
end

function M.getTrapCooldownSec(baseCdSec)
    local p = M.getProfile()
    if p.tierTag == "1v1" or config.multiBalance.scaleCooldowns == false then return baseCdSec end
    return math.max(2.0, baseCdSec * p.trapCdMult)
end

function M.getMaxActiveTraps(baseMax)
    return math.max(1, math.floor(baseMax) + M.getProfile().maxActiveTrapsDelta)
end

function M.getAntiCampMultipliers()
    local p = M.getProfile()
    return p.antiCampTimeMult, p.breakoutFillMult
end

function M.logStatus()
    local p = M.getProfile()
    util.log("[MultiBalance][Status] enabled=%s tier=%s enemies=%d free=%d cap=%d esc=%d chase=%.2fx carry=%.2fx cd=(atk=%.2fx,kick=%.2fx,rage=%.2fx,trap=%.2fx) trapDelta=%+d antiCamp=%.2fx breakout=%.2fx",
        tostring(M.isEnabled()), p.tierTag, p.totalEnemies, p.freeEnemies, p.capturedEnemies, p.escapedEnemies,
        p.chaseMult, p.carryMult, p.attackCdMult, p.kickCdMult, p.rageCdMult, p.trapCdMult,
        p.maxActiveTrapsDelta, p.antiCampTimeMult, p.breakoutFillMult)
end

return M
