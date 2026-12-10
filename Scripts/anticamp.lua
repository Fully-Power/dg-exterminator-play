-- DGExterminatorPlay :: anticamp.lua
-- 反守门 + 突围读条：
--   1) 灭杀员在撤离/任务锚点半径内累计停留过久 -> 警告 -> 减速且禁抓 -> 位置暴露给浣熊；离开后计时缓慢回落。
--   2) 灭杀员守在锚点附近时，区域内的自由浣熊会累积“突围进度”（灭杀员贴近核心区时减速，但永不归零），
--      进度满后区域内浣熊获得短暂免抓保护，用来完成原版“全员到达”类任务。
-- 本模块在房主与客机上都运行：房主负责权威判定（禁抓/免抓/减速），客机负责本地提示、减速镜像与暴露显示。
local util = require("util")
local config = require("config")
local balance = require("balance")

local M = {}

local DEFAULT_ANCHOR_CLASSES = {
    "BP_Van_C",
    "BP_GarageVan_C",
    "BP_TaskOverlapActor_C",
    "BP_InteractHere_TurnOffVan_C",
}

local PRIMITIVE = {
    BoolProperty = true,
    IntProperty = true,
    FloatProperty = true,
    DoubleProperty = true,
    ByteProperty = true,
}

local A = {
    now = 0.0,
    lastUpdateClock = nil,
    active = false,
    anchors = {},
    nextScan = 0.0,
    anchorSig = nil,
    probedClasses = {},
    campSec = 0.0,
    stage = 0,
    progress = {},    -- anchorKey -> 0..1
    milestone = {},   -- anchorKey -> 0..3（25/50/75%）
    immuneUntil = {}, -- raccoonFullName -> A.now 过期时间
    revealComp = nil,
    revealPrev = false,
    nextRevealNotify = 0.0,
}

local function cfgAC() return config.antiCamp or {} end
local function cfgBO() return config.breakout or {} end

local function isValidObj(obj)
    if not obj then return false end
    local ok, valid = pcall(function() return obj:IsValid() == true end)
    return ok and valid
end

local function fullNameOf(obj)
    if not isValidObj(obj) then return nil end
    local ok, name = pcall(function() return obj:GetFullName() end)
    return ok and name or nil
end

local function isHidden(actor)
    local hidden = false
    pcall(function() hidden = actor:IsHidden() == true end)
    if not hidden then
        pcall(function() hidden = actor.bHidden == true end)
    end
    return hidden
end

local function dist2D(a, loc)
    local dx = a.x - loc.X
    local dy = a.y - loc.Y
    local dz = a.z - loc.Z
    if math.abs(dz) > 400.0 then return 1e12 end
    return math.sqrt(dx * dx + dy * dy)
end

--- 每类锚点只做一次纯基础类型字段探测（Bool/Int/Float/Double/Byte），便于后续精确识别“全员到达”任务
local function probeClassOnce(clsName, obj)
    if A.probedClasses[clsName] then return end
    A.probedClasses[clsName] = true
    local parts = {}
    pcall(function()
        obj:GetClass():ForEachProperty(function(prop)
            if #parts >= 40 then return end
            local pn, pc = nil, nil
            pcall(function() pn = util.shortName(prop:GetFullName()) end)
            pcall(function() pc = prop:GetClass():GetFName():ToString() end)
            if pn and pc and PRIMITIVE[pc] then
                local ok, v = pcall(function() return obj[pn] end)
                if ok and (type(v) == "number" or type(v) == "boolean") then
                    parts[#parts + 1] = string.format("%s=%s", pn, tostring(v))
                end
            end
        end)
    end)
    util.log("[AntiCamp 探测] %s 字段: %s", clsName, util.trim(table.concat(parts, ", "), 1500))
end

local function scanAnchors()
    local list = {}
    for _, clsName in ipairs(cfgAC().anchorClasses or DEFAULT_ANCHOR_CLASSES) do
        pcall(function()
            local objs = FindAllOf(clsName)
            if not objs then return end
            for _, o in pairs(objs) do
                if isValidObj(o) then
                    local full = fullNameOf(o) or ""
                    if full ~= "" and not full:find("Default__", 1, true) then
                        local okL, loc = pcall(function() return o:K2_GetActorLocation() end)
                        if okL and loc then
                            list[#list + 1] = { key = full, cls = clsName, x = loc.X, y = loc.Y, z = loc.Z }
                            probeClassOnce(clsName, o)
                        end
                    end
                end
            end
        end)
    end
    A.anchors = list
    local sig = tostring(#list)
    if sig ~= A.anchorSig then
        A.anchorSig = sig
        local names = {}
        for i, a in ipairs(list) do
            if i <= 20 then
                names[#names + 1] = string.format("%s(%.0f,%.0f,%.0f)", util.shortName(a.key), a.x, a.y, a.z)
            end
        end
        util.log("[AntiCamp] 识别到 %d 个撤离/任务锚点: %s", #list, table.concat(names, ", "))
    end
end

local function setReveal(ex, on)
    if on then
        if A.revealComp then return end
        pcall(function()
            local mesh = ex.Mesh
            if isValidObj(mesh) then
                local prev = false
                pcall(function() prev = mesh.bRenderCustomDepth == true end)
                A.revealPrev = prev
                mesh:SetRenderCustomDepth(true)
                A.revealComp = mesh
            end
        end)
    else
        if A.revealComp and isValidObj(A.revealComp) then
            local comp = A.revealComp
            pcall(function() comp:SetRenderCustomDepth(A.revealPrev == true) end)
        end
        A.revealComp = nil
        A.revealPrev = false
    end
end

local function scaledThresholds(ac)
    local timeMult, fillMult = balance.getAntiCampMultipliers()
    return (ac.warnSec or 5.0) * timeMult, (ac.penaltySec or 8.0) * timeMult,
        (ac.revealSec or 12.0) * timeMult, fillMult
end

local function onStageChanged(ctx, oldStage, newStage, penaltySec)
    local ac = cfgAC()
    util.log("[AntiCamp] 守门阶段 %d -> %d (累计 %.1f 秒)", oldStage, newStage, A.campSec)
    if ctx.isLocalExterm then
        if newStage == 1 and oldStage == 0 then
            util.notify(string.format("你在撤离/任务点附近停留过久，再待约 %.0f 秒将受到守门惩罚",
                math.max(1.0, penaltySec - A.campSec)))
        elseif newStage == 2 and oldStage < 2 then
            util.notify(string.format("守门惩罚：移速 -%.0f%%，暂时无法抓捕（请远离撤离/任务点）",
                (1.0 - (ac.penaltySpeedMult or 0.7)) * 100.0))
        elseif newStage == 3 then
            util.notify("你守门太久，位置已暴露给所有浣熊！")
        elseif newStage < 2 and oldStage >= 2 then
            util.notify("守门惩罚已解除")
        end
    else
        if newStage >= 2 and oldStage < 2 then
            util.notify("灭杀员守门过久，已被削弱（减速、无法抓捕）")
        elseif newStage < 2 and oldStage >= 2 then
            util.notify("灭杀员已离开撤离/任务点，削弱解除")
        end
    end
end

local function collectFreeRaccoons()
    local out = {}
    pcall(function()
        local list = FindAllOf(config.raccoonClass)
        if not list then return end
        for _, r in pairs(list) do
            if isValidObj(r) and not isHidden(r) then
                local carried = false
                pcall(function()
                    local parent = r:GetAttachParentActor()
                    carried = isValidObj(parent)
                end)
                if not carried then
                    local okL, loc = pcall(function() return r:K2_GetActorLocation() end)
                    local name = fullNameOf(r)
                    if okL and loc and name then
                        out[#out + 1] = { name = name, loc = loc }
                    end
                end
            end
        end
    end)
    return out
end

local function tickBreakout(ctx, exLoc, dt, fillMult)
    local ac, bo = cfgAC(), cfgBO()
    local radius = ac.radius or 1200.0
    local core = ac.coreRadius or 700.0
    local raccoons = nil

    for _, a in ipairs(A.anchors) do
        local exD = dist2D(a, exLoc)
        -- 只有灭杀员守在该锚点附近时才需要突围；灭杀员不在时进度保持不变（永不归零）
        if exD <= radius then
            raccoons = raccoons or collectFreeRaccoons()
            local inside = {}
            for _, r in ipairs(raccoons) do
                if dist2D(a, r.loc) <= radius then
                    inside[#inside + 1] = r
                end
            end
            if #inside > 0 then
                local rate = (dt * fillMult) / (bo.fillSec or 25.0)
                if exD <= core then
                    rate = rate * (bo.slowMult or 0.4)
                end
                local p = math.min(1.0, (A.progress[a.key] or 0.0) + rate)
                A.progress[a.key] = p

                local ms = math.floor(p * 4.0)
                if ms >= 1 and ms <= 3 and ms > (A.milestone[a.key] or 0) then
                    A.milestone[a.key] = ms
                    if ctx.isLocalExterm then
                        util.notify(string.format("浣熊正在突围（进度 %d%%），离开该区域可打断提速", ms * 25))
                    else
                        util.notify(string.format("突围进度 %d%%（灭杀员贴近时会减速，但不会清零）", ms * 25))
                    end
                end

                if p >= 1.0 then
                    local immuneSec = bo.immuneSec or 10.0
                    for _, r in ipairs(inside) do
                        A.immuneUntil[r.name] = A.now + immuneSec
                    end
                    A.progress[a.key] = 0.0
                    A.milestone[a.key] = 0
                    util.log("[AntiCamp] 锚点 %s 突围完成，%d 只浣熊获得 %.0f 秒免抓",
                        util.shortName(a.key), #inside, immuneSec)
                    if ctx.isLocalExterm then
                        util.notify(string.format("浣熊突围成功！区域内浣熊 %.0f 秒内无法被抓", immuneSec))
                    else
                        util.notify(string.format("突围成功！区域内浣熊 %.0f 秒内不会被抓，快完成任务", immuneSec))
                    end
                end
            end
        end
    end
end

--- 主更新（每 ~10 Tick 调用一次）。ctx = { exterm, isLocalExterm, suspend }，内部使用真实墙钟 os.clock() 计算 dt
function M.update(ctx, fallbackDt)
    local ac, bo = cfgAC(), cfgBO()
    if ac.enabled == false and bo.enabled == false then return nil end
    local ex = ctx and ctx.exterm
    if not isValidObj(ex) then return nil end

    local nowClk = os.clock()
    local dt = fallbackDt or 0.16
    if A.lastUpdateClock ~= nil then
        local realDt = nowClk - A.lastUpdateClock
        if realDt > 0.0 then
            dt = math.max(0.01, math.min(0.5, realDt))
        end
    end
    A.lastUpdateClock = nowClk

    A.active = true
    A.now = A.now + dt
    if A.now >= A.nextScan then
        A.nextScan = A.now + 5.0
        scanAnchors()
    end
    if #A.anchors == 0 then
        return { stage = 0, penalty = false }
    end

    local okE, exLoc = pcall(function() return ex:K2_GetActorLocation() end)
    if not okE or not exLoc then return nil end

    local radius = ac.radius or 1200.0
    local nearest = 1e12
    for _, a in ipairs(A.anchors) do
        local d = dist2D(a, exLoc)
        if d < nearest then nearest = d end
    end
    local inZone = nearest <= radius
    local warnSec, penaltySec, revealSec, fillMult = scaledThresholds(ac)

    if ac.enabled ~= false then
        -- 扛着浣熊 / 正在放笼子时不计守门时间（属于正常玩法）
        local carrying = ctx.suspend == true
        if not carrying then
            pcall(function()
                carrying = isValidObj(ex.CarriedRaccoon)
            end)
        end
        if inZone and not carrying then
            A.campSec = A.campSec + dt
        else
            A.campSec = math.max(0.0, A.campSec - dt * (ac.decayRate or 0.5))
        end
        A.campSec = math.min(A.campSec, revealSec + 6.0)
    else
        A.campSec = 0.0
    end

    local newStage = 0
    if A.campSec >= revealSec then
        newStage = 3
    elseif A.campSec >= penaltySec then
        newStage = 2
    elseif A.campSec >= warnSec then
        newStage = 1
    end
    if newStage ~= A.stage then
        local old = A.stage
        A.stage = newStage
        onStageChanged(ctx, old, newStage, penaltySec)
    end

    -- 暴露：仅在浣熊视角的机器上点亮灭杀员描边，并定期提示方位距离
    if not ctx.isLocalExterm then
        setReveal(ex, A.stage >= 3)
        if A.stage >= 3 and A.now >= A.nextRevealNotify then
            A.nextRevealNotify = A.now + 3.0
            local distM = nil
            pcall(function()
                local pc = util.findLocalPC()
                local pawn = pc and pc.Pawn
                if isValidObj(pawn) then
                    local l = pawn:K2_GetActorLocation()
                    local dx, dy = l.X - exLoc.X, l.Y - exLoc.Y
                    distM = math.sqrt(dx * dx + dy * dy) / 100.0
                end
            end)
            if distM then
                util.notify(string.format("灭杀员守门已暴露：距你约 %.0f 米", distM))
            else
                util.notify("灭杀员守门已暴露位置")
            end
        end
    end

    if bo.enabled ~= false then
        tickBreakout(ctx, exLoc, dt or 0.16, fillMult)
    end

    return { stage = A.stage, penalty = (ac.enabled ~= false and A.stage >= 2) }
end

function M.isPenalized()
    return A.active and cfgAC().enabled ~= false and A.stage >= 2
end

function M.isImmune(raccoonFullName)
    if not raccoonFullName then return false end
    local t = A.immuneUntil[raccoonFullName]
    return t ~= nil and t > A.now
end

--- 结束一次灭杀员会话（会恢复描边等 UObject 状态）
function M.endSession()
    setReveal(nil, false)
    A.active = false
    A.lastUpdateClock = nil
    A.campSec = 0.0
    A.stage = 0
    A.progress = {}
    A.milestone = {}
    A.immuneUntil = {}
    A.nextRevealNotify = 0.0
end

--- 观察者端暂时没有玩家灭杀员时调用
function M.idle()
    if A.active then
        M.endSession()
    end
end

--- 换图：只清缓存，绝不触碰 UObject
function M.reset()
    A.active = false
    A.lastUpdateClock = nil
    A.anchors = {}
    A.nextScan = 0.0
    A.anchorSig = nil
    A.probedClasses = {}
    A.campSec = 0.0
    A.stage = 0
    A.progress = {}
    A.milestone = {}
    A.immuneUntil = {}
    A.revealComp = nil
    A.revealPrev = false
    A.nextRevealNotify = 0.0
end

return M
