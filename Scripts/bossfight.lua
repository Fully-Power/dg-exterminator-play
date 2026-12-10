-- DGExterminatorPlay :: bossfight.lua
local config = require("config")
local util = require("util")

local M = {}
local B = { scaledByActor = {}, closetThresholds = {} }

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

function M.isHideout1BEnabled(name)
    return M.isEnabled() and config.bossMaps.hideout1B == true and M.isHideout1BMap(name)
end

function M.isBossMapEnabled(name)
    return M.isHideout02Enabled(name) or M.isHideout1BEnabled(name)
end

function M.shouldFallbackVanilla(mapName)
    if config.fallbackVanillaOnBossMaps == false then return false end
    if M.isHideout02Map(mapName) then return not M.isHideout02Enabled(mapName) end
    if M.isHideout1BMap(mapName) then return not M.isHideout1BEnabled(mapName) end
    return false
end

local function fullNameOf(obj)
    if not isValidObj(obj) then return nil end
    local ok, name = pcall(function() return obj:GetFullName() end)
    if ok then return name end
end

local function isBossMapBoss(exterm)
    return M.isBossMapEnabled(fullNameOf(exterm))
end

function M.isJoeBoss(exterm)
    if not isValidObj(exterm) then return false end
    local ok, className = pcall(function() return exterm:GetClass():GetFName():ToString() end)
    if ok and className == "BP_Exterminator_Joe_C" then return true end
    local okTag, tag = pcall(function()
        local value = exterm.BossTaskTag
        return type(value) == "string" and value or (value and value:ToString())
    end)
    return okTag and tag == "BossHP_Joe"
end

function M.getBossLabel(exterm)
    return M.isJoeBoss(exterm) and "Joe" or "John"
end

local function isDefeated(exterm)
    return readProperty(exterm, "Defeated") == true or readProperty(exterm, "Dead") == true
end

function M.isBossDefeated(exterm)
    return isDefeated(exterm) and isBossMapBoss(exterm)
end

function M.shouldFreezeOnDefeat(exterm)
    return M.isBossDefeated(exterm) and config.bossMaps.freezeOnDefeat ~= false
end

function M.isBossFightActive(exterm, gs)
    local inBossFight = readProperty(exterm, "InBossFight") == true
    if M.isHideout1BEnabled(fullNameOf(exterm)) then
        return inBossFight and readProperty(exterm, "Arrived") == true
    end
    return inBossFight or readProperty(gs, "InBossFight") == true
end

local function findInWorld(className, worldName, visit)
    local ok, actors = pcall(FindAllOf, className)
    if not ok or not actors then return nil end
    local expectedPath = worldName:match("^%S+ (.+)$")
    for _, actor in pairs(actors) do
        local valid, matches = pcall(function()
            if not isValidObj(actor) then return false end
            local worldFull = fullNameOf(actor:GetWorld())
            if not worldFull then return false end
            if worldFull == worldName then return true end
            -- 接管入口也可传入 Actor FullName，按完整 World 路径匹配。
            local worldPath = worldFull:match("^%S+ (.+)$")
            return worldPath and expectedPath and expectedPath:sub(1, #worldPath + 1) == worldPath .. ":"
        end)
        if valid and matches then
            local visited, result = pcall(visit, actor)
            if visited and result then return result end
        end
    end
end

function M.configureHideout1BClosets(worldName)
    if not M.isHideout1BEnabled(worldName) or config.bossMaps.hideout1BSequentialRelay == false then return end
    findInWorld("BP_BossNPCCloset_C", worldName, function(closet)
        if closet.WatchMainBossHP ~= true or closet.Triggered == true then return end
        local percent = closet.TriggerHPPercent
        if type(percent) ~= "number" or percent <= 0 then return end
        local mainBoss = closet.MainBoss
        local hp, maxHp = readProperty(mainBoss, "BossHP"), readProperty(mainBoss, "BossMAXHP")
        if type(hp) ~= "number" or type(maxHp) ~= "number" or hp <= 0 or hp ~= maxHp or isDefeated(mainBoss) then return end
        local closetFull = fullNameOf(closet)
        if not closetFull then return end
        closet.TriggerHPPercent = 0
        B.closetThresholds[closetFull] = { actor = closet, percent = percent }
        util.log("[BossFight] 已将 Map_Hideout_1B 副 Boss Joe 衣柜设为顺序接力模式 (TriggerHPPercent -> 0)")
    end)
end

function M.restoreHideout1BClosets()
    for closetFull, saved in pairs(B.closetThresholds) do
        if isValidObj(saved.actor) then
            pcall(function()
                if saved.actor.Triggered ~= true and saved.actor.TriggerHPPercent == 0 then
                    saved.actor.TriggerHPPercent = saved.percent
                end
            end)
        end
        B.closetThresholds[closetFull] = nil
    end
end

function M.findNextRelayBoss(worldName, defeatedExterm)
    if not M.isHideout1BEnabled(worldName) or config.bossMaps.hideout1BRelayToJoe == false
        or M.isJoeBoss(defeatedExterm) then return nil end
    local defeatedFull = fullNameOf(defeatedExterm)
    local function findJoe(actor)
        local full = fullNameOf(actor)
        if full and full ~= defeatedFull and M.isJoeBoss(actor) and not isDefeated(actor) then
            return { actor = actor, full = full }
        end
    end
    return findInWorld("BP_Exterminator_Joe_C", worldName, findJoe)
        or findInWorld("BP_Exterminator_C", worldName, findJoe)
end

function M.ensureRelayBossActivated(worldName, joe)
    if not M.isHideout1BEnabled(worldName) or config.bossMaps.hideout1BRelayToJoe == false
        or not isValidObj(joe) or isDefeated(joe) then return false end
    if M.isBossFightActive(joe) then return true end
    local joeFull = fullNameOf(joe)
    if not joeFull then return false end
    findInWorld("BP_BossNPCCloset_C", worldName, function(closet)
        if closet.Triggered == true or fullNameOf(closet.NPCBoss) ~= joeFull then return end
        closet:TriggerNPC()
        local shown = pcall(function() joe:SetActorHiddenInGame(false) end)
        if not shown then pcall(function() joe.bHiddenInGame = false end) end
        return true
    end)
    return M.isBossFightActive(joe)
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
    local exFull = fullNameOf(exterm)
    if not M.isBossMapEnabled(exFull) or readProperty(exterm, "InBossFight") ~= true
        or isDefeated(exterm) then return end
    local state = B.scaledByActor[exFull]
    if not state then
        state = {}
        B.scaledByActor[exFull] = state
    end
    if state.damageObserved then return end

    local opts = config.bossMaps
    local isHideout1B = M.isHideout1BEnabled(exFull)
    local hpByRaccoons = opts.bossHpByRaccoons
    if isHideout1B then
        if M.isJoeBoss(exterm) then
            hpByRaccoons = opts.hideout1BJoeHpByRaccoons
        else
            hpByRaccoons = opts.hideout1BJohnHpByRaccoons
        end
    end
    local count = math.max(1, math.min(3, math.floor(tonumber(enemyCount) or 1)))
    local targetHp = state.scaledTargetHp or (hpByRaccoons and hpByRaccoons[count])
    if type(targetHp) ~= "number" or targetHp <= 0 then return end

    local curHp = readProperty(exterm, "BossHP")
    local curMax = readProperty(exterm, "BossMAXHP")
    if type(curHp) ~= "number" or type(curMax) ~= "number" or curMax <= 0 then return end
    if curHp < curMax then
        state.damageObserved = true
        return
    end
    if curHp ~= curMax then return end
    state.origMax = state.origMax or curMax
    if curMax == targetHp then
        state.hpScaled, state.scaledTargetHp = true, targetHp
        return
    end
    -- 仅在满血且尚未观测到伤害时纠正一次原生人数规则的回填。
    local nativeMax = curMax == state.origMax or curMax == 100
        or (isHideout1B and (curMax == 75 or curMax == 125 or curMax == 150))
    if state.hpScaled and (state.hpCorrected or not nativeMax) then return end

    local writeOk = pcall(function()
        exterm.BossMAXHP = targetHp
        exterm.BossHP = targetHp
    end)
    if not writeOk then
        pcall(function() exterm.BossMAXHP = curMax end)
        return
    end
    state.hpCorrected = state.hpScaled == true
    state.hpScaled = true
    state.scaledTargetHp = targetHp
    pcall(function() exterm:FlushNetDormancy() end)
    pcall(function() exterm:ForceNetUpdate() end)
    pcall(function() exterm:OnRep_BossHP() end)
    util.log("[BossFight] 已按 %d 名敌方浣熊缩放 Boss %s 血量 %s/%s -> %d/%d",
        count, M.getBossLabel(exterm), tostring(curHp), tostring(curMax), targetHp, targetHp)
end

local function alertPlayer(pc, message)
    if isValidObj(pc) then
        pcall(function() pc:OC_ExterminatorAlert(FText(message)) end)
    end
end

function M.onTakeover(exterm, enemyCount, gs, driverPC, driverIsLocal, isRelay)
    local exFull = fullNameOf(exterm)
    if not M.isBossMapEnabled(exFull) then return end
    M.scaleBossHealth(exterm, enemyCount, gs)
    local state = B.scaledByActor[exFull] or {}
    B.scaledByActor[exFull] = state
    if state.takeoverNotified then return end
    state.takeoverNotified = true
    local message = "Boss John 觉醒！守住基地并抓捕所有浣熊（小心炸药）"
    if M.isHideout1BEnabled(exFull) then
        if isRelay == true or M.isJoeBoss(exterm) then
            message = "副 Boss Joe（钉耙）接力出击！抓捕逃窜的浣熊！"
        else
            message = "Boss John 觉醒！守住基地并阻止浣熊解救 Jimothy！"
        end
    end
    if not driverIsLocal then alertPlayer(driverPC, message) end
    util.notify(message)
end

function M.tickHost(exterm, gs, enemyCount, driverPC, driverIsLocal, hasRelayNext)
    if not M.isBossDefeated(exterm) then
        M.scaleBossHealth(exterm, enemyCount, gs)
        return false
    end
    if not hasRelayNext and config.bossMaps.freezeOnDefeat == false then return false end
    local exFull = fullNameOf(exterm)
    local state = B.scaledByActor[exFull] or {}
    B.scaledByActor[exFull] = state
    local notice = hasRelayNext and "relayNotified" or "defeatedNotified"
    if state[notice] then return false end
    state[notice] = true
    local label = M.getBossLabel(exterm)
    util.log("[BossFight] Boss %s 已被击败 (Defeated=true, BossHP=%s/%s)",
        label, tostring(readProperty(exterm, "BossHP")), tostring(readProperty(exterm, "BossMAXHP")))
    if isValidObj(readProperty(exterm, "CarriedRaccoon")) then
        pcall(function() exterm:ClearCarriedRaccoon_Int() end)
    end
    local message = hasRelayNext and "Boss John 已倒下！副 Boss Joe（钉耙）破门出击..."
        or string.format("Boss %s 已被击败！等待浣熊玩家从地洞撤离...", label)
    if not driverIsLocal then alertPlayer(driverPC, message) end
    util.notify(message)
    return true, message
end

function M.reset()
    B = { scaledByActor = {}, closetThresholds = {} }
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
