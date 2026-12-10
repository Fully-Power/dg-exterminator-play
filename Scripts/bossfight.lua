-- DGExterminatorPlay :: bossfight.lua
local config = require("config")
local util = require("util")

local M = {}
local B = {}

local function isValidObj(obj)
    if not obj then return false end
    local ok, valid = pcall(function() return obj:IsValid() == true end)
    return ok and valid == true
end

local function readProperty(obj, name)
    if not isValidObj(obj) then return nil end
    local ok, value = pcall(function() return obj[name] end)
    if ok then return value end
end

local function mapMatches(name, map)
    return type(name) == "string" and name:lower():find("%f[%w_]" .. map .. "%f[^%w_]") ~= nil
end

function M.isEnabled()
    return config.bossMaps ~= nil and config.bossMaps.enabled ~= false
end

function M.isHideout02Map(name)
    return mapMatches(name, "map_hideout_02")
end

function M.isHideout1BMap(name)
    return mapMatches(name, "map_hideout_1b")
end

function M.isHideout02Enabled(name)
    return M.isEnabled() and config.bossMaps.hideout02 ~= false and M.isHideout02Map(name)
end

function M.shouldFallbackVanilla(mapName)
    if config.fallbackVanillaOnBossMaps == false then return false end
    if M.isHideout02Map(mapName) then return not M.isHideout02Enabled(mapName) end
    if M.isHideout1BMap(mapName) then
        return not M.isEnabled() or config.bossMaps.hideout1B ~= true
    end
    return false
end

local function isHideout02Boss(exterm)
    if not isValidObj(exterm) then return false end
    local ok, name = pcall(function() return exterm:GetFullName() end)
    return ok and M.isHideout02Enabled(name)
end

function M.isBossDefeated(exterm)
    if not M.isEnabled() or config.bossMaps.freezeOnDefeat == false then return false end
    return (readProperty(exterm, "Defeated") == true or readProperty(exterm, "Dead") == true)
        and isHideout02Boss(exterm)
end

function M.isBossFightActive(exterm, gs)
    return readProperty(exterm, "InBossFight") == true or readProperty(gs, "InBossFight") == true
end

function M.isDynamiteActor(actor)
    if not isValidObj(actor) then return false end
    local ok, className = pcall(function()
        local cls = actor:GetClass()
        if isValidObj(cls) then return cls:GetFName():ToString() end
    end)
    if ok and className == "BP_PhysicsItem_Dynamite_C" then return true end

    local readOk, matches = pcall(function()
        local info = actor.ItemInfoInGame
        local id = info and info.ItemID_2_2DAEC5FF4A672CE54E8BE6949967755E
        if id and type(id) ~= "string" then id = id:ToString() end
        return type(id) == "string" and id:lower():find("dynamite", 1, true) ~= nil
    end)
    return readOk and matches == true
end

function M.scaleBossHealth(exterm, enemyCount, gs)
    if not M.isEnabled() or B.damageObserved
        or readProperty(exterm, "InBossFight") ~= true or not isHideout02Boss(exterm)
        or readProperty(exterm, "Defeated") == true or readProperty(exterm, "Dead") == true then return end

    local hpByRaccoons = config.bossMaps.bossHpByRaccoons or {}
    local count = math.max(1, math.min(3, math.floor(tonumber(enemyCount) or 1)))
    local targetHp = B.scaledTargetHp or hpByRaccoons[count]
    if type(targetHp) ~= "number" or targetHp <= 0 then return end
    local curHp = readProperty(exterm, "BossHP")
    local curMax = readProperty(exterm, "BossMAXHP")
    if type(curHp) ~= "number" or type(curMax) ~= "number" or curMax <= 0 then return end
    if curHp < curMax or (B.hpScaled and curHp < B.scaledTargetHp) then
        B.damageObserved = true
        return
    end
    if curHp <= 0 or curHp ~= curMax then return end
    if B.hpScaled and (B.hpCorrected or curMax == B.scaledTargetHp or curMax ~= 100) then return end
    -- 反制开始前允许一次纠偏，覆盖原生规则回填的满血 100。
    local writeOk = pcall(function()
        exterm.BossMAXHP = targetHp
        exterm.BossHP = targetHp
    end)
    if not writeOk then return end
    B.hpCorrected = B.hpScaled == true
    B.hpScaled = true
    B.scaledTargetHp = targetHp
    pcall(function() exterm:FlushNetDormancy() end)
    pcall(function() exterm:ForceNetUpdate() end)
    pcall(function() exterm:OnRep_BossHP() end)
    util.log("[BossFight] 已按 %d 名敌方浣熊缩放 Boss John 血量: %s/%s -> %d/%d",
        count, tostring(curHp), tostring(curMax), targetHp, targetHp)
end

local function alertPlayer(pc, message)
    if isValidObj(pc) then
        pcall(function() pc:OC_ExterminatorAlert(FText(message)) end)
    end
end

function M.onTakeover(exterm, enemyCount, gs, driverPC, driverIsLocal)
    if not isHideout02Boss(exterm) then return end
    M.scaleBossHealth(exterm, enemyCount, gs)
    if B.takeoverNotified then return end
    B.takeoverNotified = true
    local message = "Boss John 觉醒！守住基地并抓捕所有浣熊（小心炸药！）"
    if not driverIsLocal then alertPlayer(driverPC, message) end
    util.notify(message)
end

function M.tickHost(exterm, gs, enemyCount, driverPC, driverIsLocal)
    if M.isBossDefeated(exterm) then
        if B.defeatedNotified then return false end
        B.defeatedNotified = true
        util.log("[BossFight] Boss John 已被击败 (Defeated=true, BossHP=%s/%s)",
            tostring(readProperty(exterm, "BossHP")), tostring(readProperty(exterm, "BossMAXHP")))
        if isValidObj(readProperty(exterm, "CarriedRaccoon")) then
            pcall(function() exterm:ClearCarriedRaccoon_Int() end)
        end
        if not driverIsLocal then alertPlayer(driverPC, "[Boss战败] Boss John 已被击败，等待浣熊撤离") end
        util.notify("Boss John 已被击败！等待浣熊玩家从地洞撤离...")
        return true
    end
    M.scaleBossHealth(exterm, enemyCount, gs)
    return false
end

function M.reset()
    B = {}
end

function M.logStatus()
    local pc = util.findLocalPC()
    local gs
    if isValidObj(pc) then
        pcall(function()
            local world = pc:GetWorld()
            if isValidObj(world) then gs = world.GameState end
        end)
    end
    local exterm = readProperty(gs, "ExterminatorRef")
    local opts = config.bossMaps or {}
    local defeated = readProperty(exterm, "Defeated") == true or readProperty(exterm, "Dead") == true
    util.log("[BossFight] enabled=%s hideout02=%s hideout1B=%s freezeOnDefeat=%s preventBossSelfDynamite=%s active=%s HP=%s/%s phase2=%s defeated=%s",
        tostring(M.isEnabled()), tostring(opts.hideout02 ~= false), tostring(opts.hideout1B == true),
        tostring(opts.freezeOnDefeat ~= false), tostring(opts.preventBossSelfDynamite ~= false),
        tostring(M.isBossFightActive(exterm, gs)),
        tostring(readProperty(exterm, "BossHP")), tostring(readProperty(exterm, "BossMAXHP")),
        tostring(readProperty(exterm, "BossPhase2Active") == true), tostring(defeated))
end

return M
