-- DGExterminatorPlay :: alerts.lua
-- 灭杀员三级空间警报系统（完整版 A）：
--   一级（红）：摄像头发现、红外传感器、撬铁笼警报、安保/秘密基地/谷仓大门开启 -> 3D 空间标点 + 屏边箭头 + 红色准星方向弧 + 楼层距离提示（持续 6.5~7.5s）
--   二级（橙）：警犬/奶牛/动物惊叫、火警/破窗/电箱/捕鼠夹/地雷/重物砸击等噪音 -> 橙色准星方向弧 + ±2.4m 模糊偏移 3D 标点 + 楼层距离提示（持续 3.5s，戴耳机 NOSOUND 时屏蔽）
--   三级（白）：躲在纸箱/隐藏点内的浣熊乱动（仅 <=10.5m）-> 白色准星方向弧轻闪 + "附近有沙沙声…"，不打 3D 标点（戴耳机 NOSOUND 时屏蔽）
--
-- 主客同步架构：
--   房主 Hook BP_HumanAIController 的原生警觉入口 + AISense_Hearing:ReportNoiseEvent；
--   通过原版 OwningClient RPC `driverPC:OC_ExecutePingAtLocation(true, ...)` 单播给灭杀员本人（绝不泄露给敌方浣熊），
--   同时拦截敌方浣熊队友间标点（Only_Local_Client == false），在灭杀员本机调用 driverPawn.BP_CircleDamageIndicatorComponent:DmgTaken 绘制 360° 方向弧。
local util = require("util")
local config = require("config")

local M = {}

-- e_PingType 映射（与 BP_PlayerController.cpp:L3514-3540 严格一致）
local PING_TYPE_ALARM_STRONG = 5   -- Exterminator 红色警报 3D 图标
local PING_TYPE_CAGE_ALARM   = 13  -- Jailbreak 铁笼警报 3D 图标
local PING_TYPE_SOUND_BLUR   = 14  -- Exterminator Long 声源模糊 3D 图标（3.5s 后自动清除）
local PING_TYPE_RUSTLE_SILENT = 3  -- "None"：不生成任何 3D 图标，仅携带坐标触发白色近距方向弧

local SPS_DISPLAY_NAME_FIELD = "DisplayName_28_33BE8D9443778996E4507E85D0BEC6D2"

local COLOR_RED    = { R = 1.00, G = 0.14, B = 0.14, A = 1.00 }
local COLOR_ORANGE = { R = 1.00, G = 0.58, B = 0.08, A = 0.95 }
local COLOR_WHITE  = { R = 0.92, G = 0.96, B = 1.00, A = 0.85 }
local COLOR_CYAN   = { R = 0.18, G = 0.88, B = 0.96, A = 0.88 }

local A = {
    -- 房主权威上下文（仅在有玩家扮演灭杀员时有效）
    hostActive = false,
    driverPC = nil,
    driverPawn = nil,
    driverName = nil,
    driverIsLocal = false,
    exterm = nil,
    extermName = nil,
    extermCtrlName = nil,
    stealthListening = false,
    onHostAlert = nil,

    -- 本机灭杀员上下文（房主本机或客机本机）
    localActive = false,
    localPC = nil,
    localPawn = nil,
    localExterm = nil,

    -- 节流与状态
    lastTierClock = { [1] = -100.0, [2] = -100.0, [3] = -100.0 },
    lastStrongLoc = nil,
    lastDeafNoticeClock = -100.0,
    lastClientRenderClock = -100.0,
    selfActionSuppressUntil = 0.0,
    pendingClears = {}, -- pingType -> { pc, clearAt }
    lastPingLabelByType = {}, -- pingType -> 最新期望文案
    rewrittenPingActors = {}, -- actorFullName -> 已写入文案（日志去重）
    savedIndicatorColor = nil,
    savedIndicatorFade = nil,
    savedIndicatorComp = nil,
}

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

local function classNameOf(obj)
    if not isValidObj(obj) then return nil end
    local ok, cls = pcall(function() return obj:GetClass():GetFName():ToString() end)
    return ok and cls or nil
end

local function copyVec(v)
    if not v then return nil end
    local ok, x, y, z = pcall(function() return v.X, v.Y, v.Z end)
    if not ok or type(x) ~= "number" or type(y) ~= "number" or type(z) ~= "number" then
        return nil
    end
    return { X = x, Y = y, Z = z }
end

local function getActorLoc(actor)
    if not isValidObj(actor) then return nil end
    local loc = nil
    pcall(function() loc = copyVec(actor:K2_GetActorLocation()) end)
    return loc
end

local function dist3D(a, b)
    if not a or not b then return 1e12 end
    local dx, dy, dz = a.X - b.X, a.Y - b.Y, a.Z - b.Z
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

local function formatFloorAndDist(origin, target)
    if not origin or not target then return "" end
    local dx = target.X - origin.X
    local dy = target.Y - origin.Y
    local dz = target.Z - origin.Z
    local meters = math.max(1, math.floor(math.sqrt(dx * dx + dy * dy) / 100.0 + 0.5))
    local floorTag = "同层"
    if dz > 220.0 then
        floorTag = "↑楼上"
    elseif dz < -220.0 then
        floorTag = "↓楼下"
    end
    return string.format("%s · %dm", floorTag, meters), floorTag, meters
end

local function isExtermDeafened(exterm)
    if not isValidObj(exterm) then return false end
    local deaf = false
    pcall(function()
        local out = { Active = false }
        local ok = pcall(function() exterm:IsHeadgearEffectActive_Int("NOSOUND", out) end)
        if ok and out.Active == true then
            deaf = true
        end
    end)
    return deaf
end

--- 判断强警报坐标是否来自摄像头/红外传感器，以给出更直观的中文来源名称
local function classifyStrongSource(loc)
    local nearCam = false
    pcall(function()
        local list = FindAllOf("BP_Trap_SecurityCamera_C")
        if not list then return end
        for _, cam in pairs(list) do
            if isValidObj(cam) then
                local trig = false
                pcall(function() trig = (cam.AlarmHasTriggered == true) end)
                local cl = getActorLoc(cam)
                if cl and dist3D(cl, loc) <= 750.0 and trig then
                    nearCam = true
                    return
                end
            end
        end
    end)
    if nearCam then return "监控摄像头发现", true end

    local nearSensor = false
    pcall(function()
        local list = FindAllOf("BP_Trap_MotionSensor_C")
        if not list then return end
        for _, sen in pairs(list) do
            if isValidObj(sen) then
                local trig = false
                pcall(function() trig = (sen.AlarmHasTriggered == true) end)
                local sl = getActorLoc(sen)
                if sl and dist3D(sl, loc) <= 600.0 and trig then
                    nearSensor = true
                    return
                end
            end
        end
    end)
    if nearSensor then return "红外传感器触发", true end

    return "核心机关/大门被触发", false
end

--- 在当前操作灭杀员的本机屏幕上触发原生 360° 准星方向弧（driverPawn.BP_CircleDamageIndicatorComponent）
local function triggerLocalRadialArc(loc, color, fadeSpeed)
    if not A.localActive or not isValidObj(A.localPawn) or not loc then return false end
    local ok = false
    pcall(function()
        local comp = A.localPawn.BP_CircleDamageIndicatorComponent
        if not isValidObj(comp) then return end
        if A.savedIndicatorComp ~= comp then
            A.savedIndicatorComp = comp
            pcall(function()
                local c = comp.Color
                if c then A.savedIndicatorColor = { R = c.R, G = c.G, B = c.B, A = c.A } end
            end)
            pcall(function()
                if type(comp.DisappearanceSpeed) == "number" then
                    A.savedIndicatorFade = comp.DisappearanceSpeed
                end
            end)
        end
        pcall(function() comp.Color = color end)
        pcall(function() comp.DisappearanceSpeed = fadeSpeed or 0.35 end)
        ok = pcall(function() comp:DmgTaken(loc, nil) end)
    end)
    return ok
end

--- 在本机（房主或客机）渲染警报的方向弧与顶部楼层距离文字
local function renderLocalAlert(loc, tier, labelText)
    if not A.localActive or not loc then return end
    local cfg = config.alerts or {}
    if cfg.enabled == false then return end

    local origin = getActorLoc(A.localExterm) or getActorLoc(A.localPawn)
    local fdStr, floorTag = formatFloorAndDist(origin, loc)

    if tier == 1 then
        triggerLocalRadialArc(loc, COLOR_RED, 0.22)
        util.notify(string.format("【警报】%s (%s)", labelText or "强警报", fdStr))
    elseif tier == 2 then
        triggerLocalRadialArc(loc, COLOR_ORANGE, 0.42)
        util.notify(string.format("【声源】%s (%s)", labelText or "异常动静", fdStr))
    elseif tier == 3 then
        triggerLocalRadialArc(loc, COLOR_WHITE, 0.78)
        util.notify(string.format("附近有沙沙声… (%s)", floorTag or "近处"))
    elseif tier == 4 then
        local hf = config.huntFeel or {}
        if _G.DGEX_MAP_LOADING or hf.enabled == false or hf.scentTrailPulse == false then return end
        triggerLocalRadialArc(loc, COLOR_CYAN, 0.62)
        util.notify(string.format("发现逃窜余波 (%s)", fdStr))
        util.log("[Alerts][LocalT4] %s (%s) localHost=%s",
            tostring(labelText or "发现逃窜余波"), fdStr, tostring(A.hostActive and A.driverIsLocal))
    end
end

local function resolvePingLabel(pingType, subFlag)
    local labels = (config.alerts and config.alerts.pingLabels) or {}
    if pingType == PING_TYPE_CAGE_ALARM then
        return labels.cageAlarm or "有人撬笼"
    elseif pingType == PING_TYPE_ALARM_STRONG then
        return subFlag and (labels.strongElectronic or "监控警报") or (labels.strongOther or "入侵警报")
    elseif pingType == PING_TYPE_SOUND_BLUR then
        return subFlag and (labels.soundAnimal or "动物示警") or (labels.soundNoise or "可疑动静")
    end
    return nil
end

local function applyLocalPingLabels()
    if not A.localActive or _G.DGEX_MAP_LOADING or (config.alerts and config.alerts.rewritePingLabels) == false then
        return
    end

    local ok, actors = pcall(function() return FindAllOf("BP_SPS_WidgetActor_C") end)
    if not ok or not actors then return end

    for _, a in pairs(actors) do
        if isValidObj(a) then
            local inUse = true
            pcall(function()
                if a.InUse == false then inUse = false end
            end)
            if inUse then
                local pt = nil
                pcall(function() pt = a["Ping Type"] end)
                local desired = A.lastPingLabelByType[pt] or resolvePingLabel(pt, false)
                if desired and #desired > 0 then
                    pcall(function()
                        local s = a.Settings
                        if s then s[SPS_DISPLAY_NAME_FIELD] = FText(desired) end
                    end)

                    local w = nil
                    pcall(function() w = a.SmartPingWidget end)
                    if isValidObj(w) then
                        pcall(function()
                            local s = w.Settings
                            if s then s[SPS_DISPLAY_NAME_FIELD] = FText(desired) end
                        end)

                        local okTxt = false
                        pcall(function()
                            if isValidObj(w.Text) then
                                w.Text:SetText(FText(desired))
                                okTxt = true
                            end
                        end)
                        if okTxt then
                            local aFull = fullNameOf(a)
                            if aFull and A.rewrittenPingActors[aFull] ~= desired then
                                A.rewrittenPingActors[aFull] = desired
                                util.log("[Alerts][PingLabel] pt=%d -> [%s] (%s)", pt, desired, util.shortName(aFull))
                            end
                        end
                    end
                end
            end
        end
    end
end

local function scheduleRewritePingLabel(pingType, subFlag)
    if not A.localActive or (config.alerts and config.alerts.rewritePingLabels) == false then return end
    local desired = resolvePingLabel(pingType, subFlag)
    if not desired then return end
    A.lastPingLabelByType[pingType] = desired

    if type(ExecuteInGameThreadWithDelay) == "function" then
        -- 等待原版标点生成及客机 Widget 构建，退出接管后丢弃旧回调。
        local labelsAtSchedule = A.lastPingLabelByType
        local function rewriteAfterSpawn()
            if _G.DGEX_MAP_LOADING or not A.localActive then return end
            if A.lastPingLabelByType ~= labelsAtSchedule then return end
            applyLocalPingLabels()
        end
        ExecuteInGameThreadWithDelay(16, rewriteAfterSpawn)
        ExecuteInGameThreadWithDelay(80, rewriteAfterSpawn)
        ExecuteInGameThreadWithDelay(220, rewriteAfterSpawn)
    else
        ExecuteInGameThread(applyLocalPingLabels)
    end
end

local function scheduleClearPing(pc, pingType, delaySec)
    if not isValidObj(pc) or not delaySec or delaySec <= 0 then return end
    A.pendingClears[pingType] = {
        pc = pc,
        clearAt = os.clock() + delaySec,
    }
end

--- 房主权威分发入口：做耳机失聪过滤、节流、模糊偏移，并通过 OC_ExecutePingAtLocation 单播给灭杀员本人
local function emitHostAlert(tier, rawLoc, labelText, opts)
    opts = opts or {}
    local cfg = config.alerts or {}
    if cfg.enabled == false then return false end
    if not A.hostActive or not isValidObj(A.driverPC) or not isValidObj(A.exterm) or not rawLoc then
        return false
    end

    local now = os.clock()

    -- 听觉类警报（二级/三级）在佩戴耳机 NOSOUND 时自动静默
    if opts.isAudio == true and isExtermDeafened(A.exterm) then
        if (now - (A.lastDeafNoticeClock or -100.0)) >= 10.0 then
            A.lastDeafNoticeClock = now
            util.log("[Alerts] 灭杀员佩戴耳机失聪(NOSOUND)，已屏蔽听觉线索: %s", tostring(labelText))
            if A.driverIsLocal then
                util.notify("佩戴耳机中：听觉线索已被屏蔽！")
            end
        end
        return false
    end

    local exLoc = getActorLoc(A.exterm) or getActorLoc(A.driverPawn)
    local d3 = dist3D(exLoc, rawLoc)

    -- 灭杀员自己刚扔出道具或刚踹飞物品时，短时间内屏蔽近处非动物类二级噪音（防自己砸地误报声源警报）
    if tier == 2 and opts.isMinorAI ~= true and now < (A.selfActionSuppressUntil or 0.0) and d3 <= 950.0 then
        return false
    end

    local hf = config.huntFeel
    local tacticsEnabled = not hf or (hf.enabled ~= false and hf.flashlightTactics ~= false)
    local stealthActive = A.stealthListening == true and tacticsEnabled
    local hearingLog = ""

    -- 三级近距微线索（躲箱子乱动）仅在近距离内感知
    if tier == 3 then
        local maxRustle = (stealthActive and hf and hf.stealthRustleMaxDist) or (cfg.rustleMaxDist or 1050.0)
        if d3 > maxRustle then return false end
        if tacticsEnabled then
            hearingLog = string.format(" stealth=%s maxDist=%.0f", tostring(stealthActive), maxRustle)
        end
    end

    -- 分级节流防刷屏
    local minGap = (tier == 1 and (cfg.tier1CooldownSec or 2.0))
        or (tier == 2 and (cfg.tier2CooldownSec or 3.0))
        or (cfg.tier3CooldownSec or 3.5)
    if (now - (A.lastTierClock[tier] or -100.0)) < minGap then
        -- 一级强警报若新地点距离上次 > 900cm（另一处机关被触发）仍允许立即刷新
        if not (tier == 1 and A.lastStrongLoc and dist3D(A.lastStrongLoc, rawLoc) > 900.0) then
            return false
        end
    end
    A.lastTierClock[tier] = now
    if tier == 1 then
        A.lastStrongLoc = { X = rawLoc.X, Y = rawLoc.Y, Z = rawLoc.Z }
    end

    local sendLoc = { X = rawLoc.X, Y = rawLoc.Y, Z = rawLoc.Z }
    local pingType = PING_TYPE_ALARM_STRONG
    local showArrow = true
    local subFlag = false
    local clearAfter = cfg.tier1DurationSec or 7.0

    if tier == 1 then
        if opts.isCageAlarm then
            pingType = PING_TYPE_CAGE_ALARM
            clearAfter = cfg.cageAlarmDurationSec or 7.5
        else
            pingType = PING_TYPE_ALARM_STRONG
            subFlag = (opts.isElectronic == true)
            clearAfter = cfg.tier1DurationSec or 6.5
        end
        showArrow = true
    elseif tier == 2 then
        -- 二级声源加入水平随机模糊偏移
        local blurR = (stealthActive and hf and hf.stealthSoundBlurRadius) or (cfg.soundBlurRadius or 240.0)
        if tacticsEnabled then
            hearingLog = string.format(" stealth=%s blur=%.0f", tostring(stealthActive), blurR)
        end
        if blurR > 10.0 then
            local ang = math.random() * math.pi * 2.0
            local rad = (0.35 + math.random() * 0.65) * blurR
            sendLoc.X = sendLoc.X + math.cos(ang) * rad
            sendLoc.Y = sendLoc.Y + math.sin(ang) * rad
        end
        pingType = PING_TYPE_SOUND_BLUR
        subFlag = (opts.isMinorAI == true)
        showArrow = true
        clearAfter = cfg.tier2DurationSec or 3.5
    else
        -- 三级纸箱乱动：PingType=3 ("None") 不出 3D 图标，仅携带坐标触发白色近距方向弧
        pingType = PING_TYPE_RUSTLE_SILENT
        showArrow = false
        clearAfter = 0.0
    end

    util.log("[Alerts][T%d] %s dist=%.0fcm loc=(%.0f,%.0f,%.0f) ping=%d local=%s%s",
        tier, tostring(labelText), d3, sendLoc.X, sendLoc.Y, sendLoc.Z, pingType, tostring(A.driverIsLocal), hearingLog)

    if A.driverIsLocal then
        -- 房主本人就是灭杀员：本地直接出 3D 标点（一/二级）+ 方向弧 + 精确中文来源提示
        if tier <= 2 then
            pcall(function()
                A.driverPC:OC_ExecutePingAtLocation(true, sendLoc, pingType, true, false, nil, subFlag, showArrow)
            end)
            scheduleRewritePingLabel(pingType, subFlag)
            scheduleClearPing(A.driverPC, pingType, clearAfter)
        end
        renderLocalAlert(sendLoc, tier, labelText)
    else
        -- 远程客机是灭杀员：通过原生 OwningClient RPC 单播到客机（Only_Local_Client=true 作为 Mod 警报标记）
        -- 客机 Hook OC_ExecutePingAtLocation 解码后自动渲染红/橙/白 360° 方向弧与楼层距离提示
        pcall(function()
            A.driverPC:OC_ExecutePingAtLocation(true, sendLoc, pingType, true, false, nil, subFlag, showArrow)
        end)
        if clearAfter > 0.0 then
            scheduleClearPing(A.driverPC, pingType, clearAfter)
        end
    end
    if type(A.onHostAlert) == "function" then
        pcall(A.onHostAlert, tier, rawLoc, opts)
    end
    return true
end

local function isOurExtermController(ctrl)
    if not isValidObj(ctrl) then return false end
    if A.extermCtrlName and fullNameOf(ctrl) == A.extermCtrlName then
        return true
    end
    local okP, pawn = pcall(function() return ctrl:K2_GetPawn() end)
    if okP and isValidObj(pawn) and A.extermName and fullNameOf(pawn) == A.extermName then
        A.extermCtrlName = fullNameOf(ctrl)
        return true
    end
    return false
end

-- ---------------------------------------------------------------- Hook 分发（热重载安全）

local function onCageAlarmForce(selfParam, locParam)
    pcall(function()
        if not A.hostActive then return end
        local ctrl = selfParam and selfParam:get() or nil
        if not isOurExtermController(ctrl) then return end
        local loc = copyVec(locParam and locParam:get() or nil)
        if not loc then return end
        emitHostAlert(1, loc, "铁笼正在被撬锁！", { isCageAlarm = true, isAudio = false })
    end)
end

local function onForceExtermToLoc(selfParam, locParam, skipSoundParam)
    pcall(function()
        if not A.hostActive then return end
        local ctrl = selfParam and selfParam:get() or nil
        if not isOurExtermController(ctrl) then return end
        local loc = copyVec(locParam and locParam:get() or nil)
        if not loc then return end
        local srcLabel, isElectronic = classifyStrongSource(loc)
        emitHostAlert(1, loc, srcLabel, { isElectronic = isElectronic, isAudio = false })
    end)
end

local function onForceExtermIfNearby(selfParam, locParam, guarParam, maxParam, instParam, ignParam, tagsParam, asleepParam, isMinorParam)
    pcall(function()
        if not A.hostActive then return end
        local ctrl = selfParam and selfParam:get() or nil
        if not isOurExtermController(ctrl) then return end
        local loc = copyVec(locParam and locParam:get() or nil)
        if not loc then return end
        local exLoc = getActorLoc(A.exterm) or getActorLoc(A.driverPawn)
        local maxD = 5000.0
        pcall(function()
            local v = maxParam and maxParam:get() or nil
            if type(v) == "number" and v > 500.0 then maxD = v end
        end)
        if exLoc and dist3D(exLoc, loc) > maxD then return end

        local isMinorAI = false
        pcall(function() isMinorAI = (isMinorParam and isMinorParam:get() == true) end)
        local inst = nil
        pcall(function() inst = instParam and instParam:get() or nil end)
        local instCls = classNameOf(inst) or ""
        local label = "附近惊动声响"
        if instCls:find("Dog", 1, true) then
            label = "警犬狂吠示警"
            isMinorAI = true
        elseif instCls:find("Cow", 1, true) then
            label = "奶牛哞叫示警"
            isMinorAI = true
        elseif instCls:find("Chicken", 1, true) or instCls:find("Rooster", 1, true) then
            label = "家禽受惊叫声"
            isMinorAI = true
        elseif isMinorAI then
            label = "动物惊叫示警"
        end
        emitHostAlert(2, loc, label, { isAudio = true, isMinorAI = isMinorAI })
    end)
end

local function onForceSoundHear(selfParam, locParam, respParam, skipSoundParam)
    pcall(function()
        if not A.hostActive then return end
        local ctrl = selfParam and selfParam:get() or nil
        if not isOurExtermController(ctrl) then return end
        local loc = copyVec(locParam and locParam:get() or nil)
        if not loc then return end
        local resp = nil
        pcall(function() resp = respParam and respParam:get() or nil end)
        if isValidObj(resp) then
            local rf = fullNameOf(resp)
            if rf and (rf == A.driverName or rf == A.extermName) then return end
        end
        emitHostAlert(2, loc, "强烈声响（破窗/机关/警报）", { isAudio = true, isMinorAI = false })
    end)
end

local function onHidingRaccoonMoved(selfParam, actorParam)
    pcall(function()
        if not A.hostActive then return end
        local ctrl = selfParam and selfParam:get() or nil
        if not isOurExtermController(ctrl) then return end
        local actor = actorParam and actorParam:get() or nil
        if not isValidObj(actor) then return end
        local af = fullNameOf(actor)
        if af and af == A.driverName then return end
        local loc = getActorLoc(actor)
        if not loc then return end
        emitHostAlert(3, loc, "躲藏点沙沙声", { isAudio = true })
    end)
end

local function onReportNoiseEvent(ctxParam, worldCtxParam, locParam, loudParam, instParam, maxRangeParam, tagParam)
    pcall(function()
        if not A.hostActive then return end
        local cfg = config.alerts or {}
        if cfg.listenHearingEvents == false then return end
        local loc = copyVec(locParam and locParam:get() or nil)
        if not loc then return end
        local inst = nil
        pcall(function() inst = instParam and instParam:get() or nil end)
        if isValidObj(inst) then
            local inf = fullNameOf(inst)
            if inf and (inf == A.driverName or inf == A.extermName) then return end
            local ic = classNameOf(inst) or ""
            if ic:find("Exterminator", 1, true) then return end
        end

        local loud = 1.0
        local maxRange = 0.0
        pcall(function()
            local l = loudParam and loudParam:get() or nil
            if type(l) == "number" then loud = l end
        end)
        pcall(function()
            local mr = maxRangeParam and maxRangeParam:get() or nil
            if type(mr) == "number" then maxRange = mr end
        end)

        -- 过滤轻微脚步/小杂音，仅保留高响度噪音（捕鼠夹、地雷、破窗、重物摔落、浣熊大叫）
        local minLoud = cfg.minNoiseLoudness or 0.9
        if loud < minLoud and maxRange < 2000.0 then return end

        local exLoc = getActorLoc(A.exterm) or getActorLoc(A.driverPawn)
        local d3 = dist3D(exLoc, loc)
        local hearCap = (maxRange > 200.0) and math.min(maxRange, cfg.maxNoiseHearDist or 4500.0) or (cfg.defaultNoiseHearDist or 2600.0)
        if d3 > hearCap then return end

        local label = "异常声响"
        local ic = isValidObj(inst) and (classNameOf(inst) or "") or ""
        if ic:find("Mousetrap", 1, true) then
            label = "捕鼠夹触发"
        elseif ic:find("Landmine", 1, true) then
            label = "地雷引爆"
        elseif ic:find("Beartrap", 1, true) then
            label = "捕兽夹触发"
        elseif ic:find("Raccoon", 1, true) then
            label = "浣熊叫声/动静"
        elseif ic:find("Window", 1, true) or ic:find("Glass", 1, true) then
            label = "玻璃碎裂声"
        elseif ic:find("PhysicsItem", 1, true) then
            label = "重物砸地声"
        end
        emitHostAlert(2, loc, label, { isAudio = true, isMinorAI = false })
    end)
end

--- 本机 PlayerController 收到 OC_ExecutePingAtLocation 时：
---   1) Only_Local_Client == true：属于本 Mod 单播给灭杀员的空间警报 -> 在客机端补绘红/橙/白 360° 准星弧与楼层距离提示
---   2) Only_Local_Client == false：属于敌方浣熊的队友标点 -> 灭杀员开启遮蔽时立即清除，杜绝标点透视泄露
local function onClientPingReceived(pcParam, onlyLocalParam, locParam, pingTypeParam, clearOthersParam, attachParam, actorParam, ignoreLocalParam, showArrowParam)
    pcall(function()
        if not A.localActive or not isValidObj(A.localPC) then return end
        local pc = pcParam and pcParam:get() or nil
        if not isValidObj(pc) or fullNameOf(pc) ~= fullNameOf(A.localPC) then return end

        local onlyLocal = false
        local pingType = 0
        local subFlag = false
        pcall(function() onlyLocal = (onlyLocalParam and onlyLocalParam:get() == true) end)
        pcall(function()
            local pt = pingTypeParam and pingTypeParam:get() or 0
            if type(pt) == "number" then pingType = pt end
        end)
        pcall(function() subFlag = (ignoreLocalParam and ignoreLocalParam:get() == true) end)

        if not onlyLocal then
            -- 敌方浣熊打的队友标点：灭杀员视角禁止看到，下一帧清掉该类型标点
            if config.hideOtherRaccoonsUI ~= false and type(ExecuteInGameThreadWithDelay) == "function" then
                local clearPC = pc
                local clearType = pingType
                pcall(function()
                    ExecuteInGameThreadWithDelay(30, function()
                        if _G.DGEX_MAP_LOADING then return end
                        if A.localActive and isValidObj(clearPC) then
                            pcall(function() clearPC:ClearPings(true, clearType) end)
                        end
                    end)
                end)
            end
            return
        end

        scheduleRewritePingLabel(pingType, subFlag)

        -- 若本机同时是房主权威，renderLocalAlert 已在 emitHostAlert 里直接渲染过，跳过重复提示
        if A.hostActive and A.driverIsLocal then
            return
        end

        local loc = copyVec(locParam and locParam:get() or nil)
        if not loc then return end

        -- 余波在房主端独立节流，可紧跟触发它的二级声源警报。
        if pingType == PING_TYPE_RUSTLE_SILENT and subFlag then
            renderLocalAlert(loc, 4, "发现逃窜余波")
            return
        end

        local now = os.clock()
        if (now - (A.lastClientRenderClock or -100.0)) < 0.25 then return end
        A.lastClientRenderClock = now

        if pingType == PING_TYPE_CAGE_ALARM then
            renderLocalAlert(loc, 1, "铁笼正在被撬锁！")
        elseif pingType == PING_TYPE_ALARM_STRONG then
            renderLocalAlert(loc, 1, subFlag and "摄像头/红外警报" or "核心机关/大门被触发")
        elseif pingType == PING_TYPE_SOUND_BLUR then
            renderLocalAlert(loc, 2, subFlag and "警犬/动物惊叫" or "附近强烈声响")
        elseif pingType == PING_TYPE_RUSTLE_SILENT then
            renderLocalAlert(loc, 3, "躲藏点沙沙声")
        end
    end)
end

-- ---------------------------------------------------------------- 延迟挂接 Hook（蓝图加载后即自动生效）

local function registerOnce(key, funcPath, dispatcherKey)
    _G.DGEX_ALERTS_HOOKED = _G.DGEX_ALERTS_HOOKED or {}
    if _G.DGEX_ALERTS_HOOKED[key] then return true end
    if type(RegisterHook) ~= "function" then return false end
    local ok, err = pcall(function()
        RegisterHook(funcPath, function(a1, a2, a3, a4, a5, a6, a7, a8, a9, a10)
            if _G.DGEX_MAP_LOADING then return end
            local d = _G.DGEX_ALERTS_DISPATCH and _G.DGEX_ALERTS_DISPATCH[dispatcherKey]
            if d then d(a1, a2, a3, a4, a5, a6, a7, a8, a9, a10) end
        end)
    end)
    if ok then
        _G.DGEX_ALERTS_HOOKED[key] = true
        util.log("[Alerts] Hook 已挂接: %s", key)
        return true
    else
        return false, err
    end
end

function M.ensureHostHooks()
    _G.DGEX_ALERTS_DISPATCH = _G.DGEX_ALERTS_DISPATCH or {}
    _G.DGEX_ALERTS_DISPATCH.cageAlarm = onCageAlarmForce
    _G.DGEX_ALERTS_DISPATCH.forceLoc = onForceExtermToLoc
    _G.DGEX_ALERTS_DISPATCH.forceNearby = onForceExtermIfNearby
    _G.DGEX_ALERTS_DISPATCH.forceSound = onForceSoundHear
    _G.DGEX_ALERTS_DISPATCH.hidingMoved = onHidingRaccoonMoved
    _G.DGEX_ALERTS_DISPATCH.reportNoise = onReportNoiseEvent

    registerOnce("CageAlarmForce", "/Game/BP/AI/BP_HumanAIController.BP_HumanAIController_C:CageAlarmForceToLocation_Int", "cageAlarm")
    registerOnce("ForceExtermLoc", "/Game/BP/AI/BP_HumanAIController.BP_HumanAIController_C:ForceExterminatorToLocation_Int", "forceLoc")
    registerOnce("ForceExtermNearby", "/Game/BP/AI/BP_HumanAIController.BP_HumanAIController_C:ForceExterminatorToLocationIfNearby_Int", "forceNearby")
    registerOnce("ForceSoundHear", "/Game/BP/AI/BP_HumanAIController.BP_HumanAIController_C:ForceSoundHearAtLocation_Int", "forceSound")
    registerOnce("HidingMoved", "/Game/BP/AI/BP_HumanAIController.BP_HumanAIController_C:AI_HidingRaccoonMoved_Int", "hidingMoved")
    registerOnce("ReportNoiseEvent", "/Script/AIModule.AISense_Hearing:ReportNoiseEvent", "reportNoise")
end

function M.ensureClientHooks()
    _G.DGEX_ALERTS_DISPATCH = _G.DGEX_ALERTS_DISPATCH or {}
    _G.DGEX_ALERTS_DISPATCH.clientPing = onClientPingReceived
    registerOnce("OC_ExecutePing", "/Game/BP/BP_PlayerController.BP_PlayerController_C:OC_ExecutePingAtLocation", "clientPing")
end

-- ---------------------------------------------------------------- 生命周期接口

function M.notifySelfAction(durationSec)
    local dur = tonumber(durationSec) or 1.5
    if dur <= 0 then return end
    local untilT = os.clock() + dur
    if untilT > (A.selfActionSuppressUntil or 0.0) then
        A.selfActionSuppressUntil = untilT
    end
end

function M.setHostContext(driverPC, driverPawn, exterm, extermCtrl, driverIsLocal)
    A.hostActive = true
    A.driverPC = driverPC
    A.driverPawn = driverPawn
    A.driverName = fullNameOf(driverPawn)
    A.driverIsLocal = (driverIsLocal == true)
    A.exterm = exterm
    A.extermName = fullNameOf(exterm)
    A.extermCtrlName = fullNameOf(extermCtrl)
    A.pendingClears = {}
    A.lastStrongLoc = nil
    A.selfActionSuppressUntil = 0.0
    M.ensureHostHooks()
    if A.driverIsLocal then
        M.setLocalContext(driverPC, driverPawn, exterm)
    end
end

function M.clearHostContext()
    if isValidObj(A.driverPC) then
        pcall(function() A.driverPC:OC_ClearAllPings(true, PING_TYPE_ALARM_STRONG) end)
        pcall(function() A.driverPC:OC_ClearAllPings(true, PING_TYPE_CAGE_ALARM) end)
        pcall(function() A.driverPC:OC_ClearAllPings(true, PING_TYPE_SOUND_BLUR) end)
    end
    A.hostActive = false
    A.driverPC = nil
    A.driverPawn = nil
    A.driverName = nil
    A.driverIsLocal = false
    A.exterm = nil
    A.extermName = nil
    A.extermCtrlName = nil
    A.stealthListening = false
    A.onHostAlert = nil
    A.pendingClears = {}
    A.lastStrongLoc = nil
    A.selfActionSuppressUntil = 0.0
end

function M.setStealthListening(enabled)
    local v = (enabled == true)
    if A.stealthListening ~= v then
        A.stealthListening = v
    end
end

function M.isStealthListening()
    return A.stealthListening == true
end

function M.setOnHostAlertCallback(fn)
    A.onHostAlert = (type(fn) == "function") and fn or nil
end

function M.emitTrailPulse(rawLoc, labelText)
    local hf = config.huntFeel or {}
    if hf.enabled == false or hf.scentTrailPulse == false then return false end
    if (config.alerts and config.alerts.enabled) == false or not A.hostActive
        or not isValidObj(A.driverPC) then
        return false
    end

    local sendLoc = copyVec(rawLoc)
    if not sendLoc then return false end
    local d3 = dist3D(getActorLoc(A.exterm) or getActorLoc(A.driverPawn), sendLoc)
    local label = labelText or "发现逃窜余波"
    util.log("[Alerts][T4] %s dist=%.0fcm loc=(%.0f,%.0f,%.0f) local=%s",
        tostring(label), d3, sendLoc.X, sendLoc.Y, sendLoc.Z, tostring(A.driverIsLocal))
    if A.driverIsLocal then
        renderLocalAlert(sendLoc, 4, label)
    else
        pcall(function()
            A.driverPC:OC_ExecutePingAtLocation(true, sendLoc, PING_TYPE_RUSTLE_SILENT, true, false, nil, true, false)
        end)
    end
    return true
end

function M.setLocalContext(pc, pawn, exterm)
    A.localActive = true
    A.localPC = pc
    A.localPawn = pawn
    A.localExterm = exterm
    M.ensureClientHooks()
end

function M.clearLocalContext()
    if isValidObj(A.localPC) then
        pcall(function() A.localPC:ClearPings(true, PING_TYPE_ALARM_STRONG) end)
        pcall(function() A.localPC:ClearPings(true, PING_TYPE_CAGE_ALARM) end)
        pcall(function() A.localPC:ClearPings(true, PING_TYPE_SOUND_BLUR) end)
    end
    if isValidObj(A.savedIndicatorComp) then
        if A.savedIndicatorColor then
            pcall(function() A.savedIndicatorComp.Color = A.savedIndicatorColor end)
        end
        if A.savedIndicatorFade then
            pcall(function() A.savedIndicatorComp.DisappearanceSpeed = A.savedIndicatorFade end)
        end
    end
    A.savedIndicatorComp = nil
    A.savedIndicatorColor = nil
    A.savedIndicatorFade = nil
    A.localActive = false
    A.localPC = nil
    A.localPawn = nil
    A.localExterm = nil
    A.lastPingLabelByType = {}
    A.rewrittenPingActors = {}
end

function M.tickHost()
    if next(A.pendingClears) == nil then return end
    local now = os.clock()
    for pingType, item in pairs(A.pendingClears) do
        if now >= item.clearAt then
            if isValidObj(item.pc) then
                pcall(function() item.pc:OC_ClearAllPings(true, pingType) end)
            end
            A.pendingClears[pingType] = nil
        end
    end
end

function M.reset()
    A.hostActive = false
    A.driverPC = nil
    A.driverPawn = nil
    A.driverName = nil
    A.driverIsLocal = false
    A.exterm = nil
    A.extermName = nil
    A.extermCtrlName = nil
    A.stealthListening = false
    A.onHostAlert = nil
    A.localActive = false
    A.localPC = nil
    A.localPawn = nil
    A.localExterm = nil
    A.lastPingLabelByType = {}
    A.rewrittenPingActors = {}
    A.pendingClears = {}
    A.lastStrongLoc = nil
    A.lastTierClock = { [1] = -100.0, [2] = -100.0, [3] = -100.0 }
    A.lastDeafNoticeClock = -100.0
    A.lastClientRenderClock = -100.0
    A.selfActionSuppressUntil = 0.0
end

return M
