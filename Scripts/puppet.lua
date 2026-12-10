-- DGExterminatorPlay :: puppet.lua
-- 核心逻辑：房主选择任意玩家（自己或队友），隐藏其浣熊并将其位置/速度/朝向同步到目标灭杀员。
local util = require("util")
local config = require("config")
local bossfight = require("bossfight")
local skills = require("skills")
local stealth = require("stealth")
local client = require("client")
local coopscale = require("coopscale")
local anticamp = require("anticamp")
local hud = require("hud")
local inputblock = require("inputblock")
local netbridge = require("netbridge")
local alerts = require("alerts")
local emotewheel = require("emotewheel")
local hints = require("hints")
local previewcam = require("previewcam")
local compatcheck = require("compatcheck")
local body = require("exterm_body")
local travelguard = require("travelguard")
local lobbyflow = require("lobbyflow")
local dcfallback = require("dcfallback")
local telemetry = require("telemetry")
local huntfeel = require("huntfeel")
local tactical = require("tactical")
local balance = require("balance")
local isValidObj = body.isValidObj
local ticksToSec = body.ticksToSec
local fullNameOf = body.fullNameOf
local classNameOf = body.classNameOf
local getLoc = body.getLoc
local distanceBetween = body.distanceBetween
local getCapsuleDims = body.getCapsuleDims
local getCapsuleHalfHeight = body.getCapsuleHalfHeight
local applyExtermCamProbeIgnore = body.applyExtermCamProbeIgnore
local restoreExtermCamProbeIgnore = body.restoreExtermCamProbeIgnore
local clearLocalPreWaitPrompts = body.clearLocalPreWaitPrompts
local hasVisiblePreWaitPrompt = body.hasVisiblePreWaitPrompt
local enforceDriverHatAndStamina = body.enforceHatAndStamina
skills.setImmuneCheck(anticamp.isImmune)

local M = {}

local getActiveWorldGameState = travelguard.getActiveWorldGameState

local S = {
    active = false,
    mapLoading = false,
    seamlessTravelSince = nil,
    travelOldGSFull = nil,
    travelResumePollAt = 0.0,
    travelStableCount = 0,
    travelCheckTick = 0,
    resumeAtTick = 0,
    tickCount = 0,
    mode = config.syncMode, -- "hybrid" | "moveinput"

    selectedPlayerIdx = 1,
    selectedExtermIdx = 1,

    driverPC = nil,
    driverPawn = nil,
    driverName = nil,
    driverDisplayName = nil,
    driverSavedSpeed = nil,
    driverSavedArmLen = nil,
    driverSavedTargetOffset = nil,
    driverSavedCapProfile = nil,
    driverSavedCapOverlap = nil,
    driverSavedMeshCollision = nil,
    driverSavedMeshOverlap = nil,
    driverSavedExtraComps = nil,
    driverSavedClimbSpeed = nil,
    driverSavedClimbSprintBoost = nil,
    driverSavedClimbBools = nil,
    driverSavedActionBools = nil,
    driverLockedActionTargets = nil,
    driverTargetArmLen = nil,
    driverTargetCamOffset = nil,
    driverSavedCamDist = nil,
    driverTargetCamDist = nil,
    driverSavedCamOffset = nil,
    driverSavedDoColTest = nil,
    driverSavedProbeSize = nil,
    driverCamProbeCh = nil,
    extermSavedCamComps = nil,
    driverHatStaminaSaved = nil,
    hatProbed = false,
    driverSavedCanBeDamaged = nil,
    driverSavedPreventWallclimb = nil,
    driverSavedJumpMaxCount = nil,
    driverSavedCapRadius = nil,
    driverSavedCapHalfHeight = nil,
    driverTargetCapRadius = nil,
    driverTargetCapHalfHeight = nil,
    driverSavedStepHeight = nil,
    driverSavedCrouchedHalfHeight = nil,
    driverSavedCanCrouch = nil,
    driverTimelines = nil,
    driverIsLocal = false,
    prevDriverLoc = nil,
    prevDriverClock = nil,
    controlSpeed = config.controlSpeed,
    immobilized = false,
    immobilizedReason = nil,
    jailHandoffTicks = 0,
    jailHandoffElapsed = 0,
    raccoonProbed = false,
    autoAssignedThisMap = false,
    extermDisconnectedFallbackAI = false,
    disconnectCheckSoon = false,
    lastKnownOnlineCount = nil,
    driverPSFull = nil,
    preWaitPSFull = nil,
    preWaitActive = false,
    preWaitPC = nil,
    preWaitPawn = nil,
    preWaitPawnName = nil,
    preWaitPlayerName = nil,
    preWaitIsLocal = false,
    preWaitSavedSpeed = nil,
    preWaitSavedPawnResp = nil,
    preWaitSavedMeshCollision = nil,
    preWaitEnteredClock = nil,
    preWaitVanNotified = false,
    arrivalDetectedTick = nil,
    arrivalDetectedClock = nil,
    mapBaselineCaptured = false,
    compatAlwaysChecked = false,
    compatMissionChecked = false,
    compatMissionWaitSince = nil,
    bossFallbackNotified = false,
    preplacedExterms = {},
    idleTickCount = 0,
    cachedHostCheck = nil,

    exterm = nil,
    extermName = nil,
    extermController = nil,
    lastAIGuardLogClock = nil,
    extermSavedSpeed = nil,
    extermSavedDebugNoAggro = nil,
    extermSavedCapCollision = nil,
    extermSavedCapOverlap = nil,
    extermSavedMeshCollision = nil,
    extermSavedMeshOverlap = nil,
    extermSavedOverlapComps = nil,
    extermSavedNetUpdateFreq = nil,
    extermSavedMinNetUpdateFreq = nil,
    extermSavedGravityScale = nil,
    extermSavedNetSmoothMode = nil,
    extermSavedOrientRot = nil,
    extermSavedUseCtrlDesiredRot = nil,
    extermSavedUseCtrlRotYaw = nil,
    kickWindowTicks = 0,
    attackWindowTicks = 0,
    kickComboCount = 0,
    kickComboLastClock = -100.0,
    kickCooldownUntilClock = 0.0,
    emoteWindowTicks = 0,
    emoteMenuTicks = 0,
    roundMode = nil,         -- nil | "random" | "pick" | "normal"
    menuState = nil,         -- nil | "mode" | "pickPlayer"
    menuRemindTick = 0,
    lobbyMissionUiOpen = false,
    lobbyWatchTick = 0,
    menuOpenedByMissionUI = false,
    lobbyPromptClock = 0.0,
    lobbyPostSelectWaitMode = false,
    lobbyMissionPickedAt = nil,
    mapEnteredClock = nil,
    prevCarryHintActive = false,
    prevHandHintActive = false,
    pickedPlayerPCFull = nil,
    pickedPlayerName = nil,
    lastSyncedPos = nil,
    campPenaltyApplied = false,
    attached = false,
    clientReadyReceived = false,
    remoteSpawnTarget = nil,
    remoteExtermStandLoc = nil,
    smoothVx = 0.0,
    smoothVy = 0.0,
    syncMovingLatch = false,
    fallTicks = 0,
    enemyAttachTick = -1,
    enemyAttachVal = false,

    zOffset = config.defaultZOffset,
    currentYaw = 0.0,
    flashlightHidden = false,
    holdingItem = false,
    throwConsumed = false,
    lastSkillClock = -100.0,
    skillLastClocks = {},
    prevCrouched = false,
    prevMontagePlaying = false,
}
M.S = S

-- ---------------------------------------------------------------- 基础校验与权威判断

local function isRaccoonPawn(pawn)
    return classNameOf(pawn) == config.raccoonClass
end

--- 检查本机是否拥有服务器权威（单机或监听服务器房主）
local function isHostAuthority(worldContext)
    local ctx = worldContext
    if not isValidObj(ctx) then
        ctx = util.findLocalPC()
    end
    if not isValidObj(ctx) then return false, "未找到有效 WorldContext" end

    local okStand, standalone = pcall(function()
        local helpers = require("UEHelpers")
        return helpers.GetKismetSystemLibrary():IsStandalone(ctx) == true
    end)
    if okStand and standalone then
        return true, "单机模式"
    end

    local okGM, hasGM = pcall(function()
        local helpers = require("UEHelpers")
        local gm = helpers.GetGameplayStatics():GetGameMode(ctx)
        return isValidObj(gm)
    end)
    if okGM and hasGM then
        return true, "房主（监听服务器）"
    end

    return false, "客户端模式无服务器权威"
end

-- ---------------------------------------------------------------- 玩家与灭杀员枚举

local function getPlayerDisplayName(pc, isLocal, fallbackIndex)
    local name = nil
    pcall(function()
        local ps = pc.PlayerState
        if not isValidObj(ps) then return end
        local ok, pname = pcall(function() return ps:GetPlayerName() end)
        if ok and pname ~= nil then
            local okStr, s = pcall(function()
                return type(pname) == "string" and pname or pname:ToString()
            end)
            if okStr and s and s ~= "" then name = s end
        end
        if not name then
            local okPriv, priv = pcall(function() return ps.PlayerNamePrivate end)
            if okPriv and priv ~= nil then
                local okStr, s = pcall(function()
                    return type(priv) == "string" and priv or priv:ToString()
                end)
                if okStr and s and s ~= "" then name = s end
            end
        end
    end)
    if name and name ~= "" then
        return isLocal and (name .. "(房主)") or name
    end
    return isLocal and "房主" or ("队友#" .. tostring(fallbackIndex))
end

local function isInWorld(actor, worldName)
    if not worldName then return true end
    local ok, name = pcall(function() return fullNameOf(actor:GetWorld()) end)
    return ok and name == worldName
end

--- 枚举所有携带有效 BP_Raccoon_C 的 PlayerController（本机房主排第一，其余按 FullName 排序）
function M.listPlayers(worldName)
    local entries = {}
    pcall(function()
        local list = FindAllOf("PlayerController")
        if not list then return end
        for _, pc in pairs(list) do
            if isValidObj(pc) then
                local pawn = nil
                pcall(function() pawn = pc.Pawn end)
                if isRaccoonPawn(pawn) and isInWorld(pawn, worldName) then
                    local isLocal = false
                    pcall(function() isLocal = pc:IsLocalPlayerController() == true end)
                    local pcFull = fullNameOf(pc) or ""
                    entries[#entries + 1] = {
                        pc = pc,
                        pawn = pawn,
                        isLocal = isLocal,
                        pcFull = pcFull,
                        pawnFull = fullNameOf(pawn) or "",
                    }
                end
            end
        end
    end)

    table.sort(entries, function(a, b)
        if a.isLocal ~= b.isLocal then
            return a.isLocal
        end
        return a.pcFull < b.pcFull
    end)

    local remoteIdx = 0
    for _, e in ipairs(entries) do
        if not e.isLocal then remoteIdx = remoteIdx + 1 end
        e.name = getPlayerDisplayName(e.pc, e.isLocal, remoteIdx)
    end
    return entries
end

--- 枚举所有有效的灭杀员（BP_Exterminator_C 以及 BP_Exterminator_Joe_C 等子类，主灭杀员排前）
function M.listExterminators(worldName)
    local entries = {}
    local seen = {}
    local classes = { config.exterminatorClass }
    if type(config.extraExterminatorClasses) == "table" then
        for _, extra in ipairs(config.extraExterminatorClasses) do
            if type(extra) == "string" and extra ~= "" and extra ~= config.exterminatorClass then
                classes[#classes + 1] = extra
            end
        end
    end
    for idxCls, clsName in ipairs(classes) do
        pcall(function()
            local list = FindAllOf(clsName)
            if not list then return end
            for _, ex in pairs(list) do
                if isValidObj(ex) and isInWorld(ex, worldName) then
                    local f = fullNameOf(ex) or ""
                    if f ~= "" and not f:find("Default__", 1, true) and not seen[f] then
                        seen[f] = true
                        local isMain = (classNameOf(ex) == config.exterminatorClass) and (idxCls == 1)
                        entries[#entries + 1] = {
                            actor = ex,
                            full = f,
                            isMain = isMain,
                        }
                    end
                end
            end
        end)
    end
    table.sort(entries, function(a, b)
        if a.isMain ~= b.isMain then return a.isMain end
        return a.full < b.full
    end)
    return entries
end

local function setDriverCapsuleMatched(driverPawn, exterm, enabled)
    if not isValidObj(driverPawn) then return false, 0.0 end
    if enabled then
        if config.matchExtermCapsule == false or not isValidObj(exterm) then
            return false, 0.0
        end
        local dSR, dSH, dUR, dUH = getCapsuleDims(driverPawn)
        local eSR, eSH = getCapsuleDims(exterm)
        if not (dSR and dSH and dUR and dUH and eSR and eSH) then
            return false, 0.0
        end
        S.driverSavedCapRadius = dUR
        S.driverSavedCapHalfHeight = dUH
        local scaleR = dSR / dUR
        local scaleH = dSH / dUH
        if scaleR <= 0 or scaleH <= 0 then
            return false, 0.0
        end
        local goalScaledR = eSR * 0.95
        local goalScaledH = eSH * 0.96
        local targetUR = goalScaledR / scaleR
        local targetUH = goalScaledH / scaleH
    local okResize = pcall(function()
        pcall(function()
            local tl = driverPawn.Timeline_8
            if isValidObj(tl) then tl:Stop() end
        end)
        local cap = driverPawn.CapsuleComponent
        if isValidObj(cap) then
            pcall(function() driverPawn:UnCrouch(false) end)
            cap:SetCapsuleSize(targetUR, targetUH, false)
        end
    end)
    if okResize then
        S.driverTargetCapRadius = targetUR
        S.driverTargetCapHalfHeight = targetUH
        pcall(function()
            local dcmc = driverPawn.CharacterMovement
            local ecmc = exterm.CharacterMovement
            if isValidObj(dcmc) then
                if isValidObj(ecmc) and type(ecmc.MaxStepHeight) == "number" and type(dcmc.MaxStepHeight) == "number" then
                    if ecmc.MaxStepHeight > dcmc.MaxStepHeight then
                        S.driverSavedStepHeight = dcmc.MaxStepHeight
                        dcmc.MaxStepHeight = ecmc.MaxStepHeight
                    end
                end
                if type(dcmc.CrouchedHalfHeight) == "number" then
                    S.driverSavedCrouchedHalfHeight = dcmc.CrouchedHalfHeight
                    dcmc.CrouchedHalfHeight = targetUH
                end
                pcall(function()
                    local nav = dcmc.NavAgentProps
                    if nav ~= nil and type(nav.bCanCrouch) == "boolean" then
                        S.driverSavedCanCrouch = nav.bCanCrouch
                        nav.bCanCrouch = false
                    end
                end)
            end
        end)
        local addedHalf = goalScaledH - dSH
        util.log("胶囊体匹配灭杀员: orig=(%.1f, %.1f) -> target=(%.1f, %.1f) extermScaled=(%.1f, %.1f)",
            dUR, dUH, targetUR, targetUH, eSR, eSH)
        return true, addedHalf
    end
        return false, 0.0
    else
        if S.driverSavedCapRadius and S.driverSavedCapHalfHeight then
            pcall(function()
                local cap = driverPawn.CapsuleComponent
                if isValidObj(cap) then
                    cap:SetCapsuleSize(S.driverSavedCapRadius, S.driverSavedCapHalfHeight, false)
                end
            end)
        end
        pcall(function()
            local dcmc = driverPawn.CharacterMovement
            if isValidObj(dcmc) then
                if S.driverSavedStepHeight ~= nil then
                    dcmc.MaxStepHeight = S.driverSavedStepHeight
                end
                if S.driverSavedCrouchedHalfHeight ~= nil then
                    dcmc.CrouchedHalfHeight = S.driverSavedCrouchedHalfHeight
                end
                if S.driverSavedCanCrouch ~= nil then
                    pcall(function()
                        local nav = dcmc.NavAgentProps
                        if nav ~= nil then nav.bCanCrouch = S.driverSavedCanCrouch end
                    end)
                end
            end
        end)
        S.driverSavedCapRadius = nil
        S.driverSavedCapHalfHeight = nil
        S.driverTargetCapRadius = nil
        S.driverTargetCapHalfHeight = nil
        S.driverSavedStepHeight = nil
        S.driverSavedCrouchedHalfHeight = nil
        S.driverSavedCanCrouch = nil
        return true, 0.0
    end
end

local function setDriverStimuli(pawn, enabled)
    pcall(function()
        local src = pawn.AIPerceptionStimuliSource
        if not isValidObj(src) then return end
        if enabled then
            src.bAutoRegisterAsSource = true
            pcall(function() src:RegisterWithPerceptionSystem() end)
        else
            src.bAutoRegisterAsSource = false
            pcall(function() src:UnregisterFromPerceptionSystem() end)
        end
    end)
end

local function lerpAngle(fromDeg, toDeg, alpha)
    local delta = ((toDeg - fromDeg + 540.0) % 360.0) - 180.0
    return fromDeg + delta * alpha
end

--- 隐藏/显示操纵者浣熊（同时调用 SetActorHiddenInGame 以网络复制到队友端，并显式保持灭杀员可见）
local function setDriverHidden(driverPawn, exterm, hidden)
    if isValidObj(driverPawn) then
        pcall(function() driverPawn:SetActorHiddenInGame(hidden) end)
        pcall(function()
            local mesh = driverPawn.Mesh
            if isValidObj(mesh) then
                -- bPropagateToChildren 必须为 false：避免恢复显示时把 Arrow1/ClimbVector/StolenProp/HatMesh 等原本隐藏的子组件全部强行显形
                pcall(function() mesh:SetVisibility(not hidden, false) end)
                pcall(function() mesh:SetHiddenInGame(hidden, false) end)
            end
        end)
        pcall(function()
            local nt = driverPawn.PlayerNametag
            if isValidObj(nt) then
                pcall(function() nt:SetVisibility(not hidden, false) end)
                pcall(function() nt:SetHiddenInGame(hidden, false) end)
            end
        end)
    end
    if hidden and isValidObj(exterm) then
        pcall(function() exterm:SetActorHiddenInGame(false) end)
    end
end

local function probeRaccoonOnce(driverPawn)
    if S.raccoonProbed or not isValidObj(driverPawn) then return end
    S.raccoonProbed = true
    local kw = { "climb", "grab", "catch", "knock", "ragdoll", "stun", "overlap", "canbe", "invuln", "immune" }
    local function matchKw(s)
        local lo = string.lower(s or "")
        for _, k in ipairs(kw) do
            if lo:find(k, 1, true) then return true end
        end
        return false
    end
    pcall(function()
        local cls = driverPawn:GetClass()
        local propHits, fnHits = {}, {}
        cls:ForEachProperty(function(prop)
            local pn, pc = nil, "?"
            pcall(function() pn = util.shortName(prop:GetFullName()) end)
            pcall(function() pc = prop:GetClass():GetFName():ToString() end)
            if pn and matchKw(pn) then
                local valStr = ""
                local okV, val = pcall(function() return driverPawn[pn] end)
                if okV and val ~= nil and type(val) ~= "table" and type(val) ~= "userdata" then
                    valStr = "=" .. tostring(val)
                end
                propHits[#propHits + 1] = string.format("%s:%s%s", pn, pc, valStr)
            end
        end)
        cls:ForEachFunction(function(fn)
            local fnName = nil
            pcall(function() fnName = fn:GetFName():ToString() end)
            if fnName and matchKw(fnName) then
                fnHits[#fnHits + 1] = fnName
            end
        end)
        if #propHits > 0 then
            util.log("浣熊探测属性 (%d): %s", #propHits, util.trim(table.concat(propHits, ", "), 1000))
        end
        if #fnHits > 0 then
            table.sort(fnHits)
            util.log("浣熊探测函数 (%d): %s", #fnHits, util.trim(table.concat(fnHits, ", "), 1000))
        end
    end)
end

--- 强制退出操纵者浣熊的布娃娃/击倒物理，防止禁用 Mesh 碰撞后 Pelvis 飞天并通过 Server_RagdollPelvis 瞬移至万米高空
local function forceExitDriverRagdoll(driverPawn)
    return body.forceExitRagdoll(driverPawn, "[RagdollGuard]")
end

--- 将隐藏的操纵者浣熊设为幽灵物理（只挡地面/墙体，彻底忽略所有 Pawn/PhysicsBody/踢击/抓取/Overlap 通道，防穿模弹射飞天与自抓）
local function setDriverGhostPhysics(driverPawn, driverName, enabled)
    if not isValidObj(driverPawn) then return end

    if enabled then
        pcall(function()
            local cap = driverPawn.CapsuleComponent
            if isValidObj(cap) then
                pcall(function() S.driverSavedCapProfile = cap:GetCollisionProfileName() end)
                pcall(function() S.driverSavedCapOverlap = cap:GetGenerateOverlapEvents() end)
                pcall(function() S.driverSavedCapObjectType = cap:GetCollisionObjectType() end)
                pcall(function() cap:SetGenerateOverlapEvents(false) end)
                pcall(function() cap:SetCollisionResponseToAllChannels(0) end) -- ECR_Ignore = 0
                pcall(function() cap:SetCollisionResponseToChannel(0, 2) end) -- ECC_WorldStatic = Block
                pcall(function() cap:SetCollisionResponseToChannel(1, 2) end) -- ECC_WorldDynamic = Block
                -- 绝不把 channel 5 (ECC_PhysicsBody) 设为 Block：exterm.Mesh 本身就是 ECC_PhysicsBody，且客机物理道具与服务器存在延迟差，
                -- 阻挡 channel 5 会触发 Chaos 穿模弹射飞天与 ClientAdjustPosition 回弹瞬移！
                -- v0.76（BP_Exterminator.cpp:L12644-12830）：HandleExterminatorDamageTrace 仅扫 [0x0 WorldStatic, 0x2 Pawn] 且仅排除 [this]；
                -- 将幽灵 driverPawn 胶囊的 ObjectType 切为 ECC_Vehicle(6)（不在近战/拾取/挡墙扫描通道内，且与 BP_Door.cpp:L2180 挥门忽略通道一致），
                -- 彻底消除钉耙/扫帚自伤布娃娃及普攻贴脸抢占 OutHits[0] 吞命中，并在退出接管时恢复原 ObjectType。
                if config.preventWeaponSelfHitDriver ~= false then
                    pcall(function() cap:SetCollisionObjectType(6) end)
                end
            end
        end)
        pcall(function()
            local mesh = driverPawn.Mesh
            if isValidObj(mesh) then
                pcall(function() S.driverSavedMeshCollision = mesh:GetCollisionEnabled() end)
                pcall(function() S.driverSavedMeshOverlap = mesh:GetGenerateOverlapEvents() end)
                pcall(function() mesh:SetCollisionEnabled(0) end) -- NoCollision
                pcall(function() mesh:SetGenerateOverlapEvents(false) end)
            end
        end)

        pcall(function()
            if type(driverPawn.bCanBeDamaged) == "boolean" then
                S.driverSavedCanBeDamaged = driverPawn.bCanBeDamaged
                driverPawn.bCanBeDamaged = false
            end
        end)

        local extras = {}
        local capName = fullNameOf(driverPawn.CapsuleComponent)
        local meshName = fullNameOf(driverPawn.Mesh)
        pcall(function()
            driverPawn:GetClass():ForEachProperty(function(prop)
                local pn, pc = nil, nil
                pcall(function() pn = util.shortName(prop:GetFullName()) end)
                pcall(function() pc = prop:GetClass():GetFName():ToString() end)
                if not pn or pc ~= "ObjectProperty" then return end
                local okVal, c = pcall(function() return driverPawn[pn] end)
                if not okVal or not isValidObj(c) then return end
                local cname = fullNameOf(c)
                if not cname or cname == capName or cname == meshName then return end
                local okOwn, own = pcall(function() return c:GetOwner() end)
                if not okOwn or not isValidObj(own) or (driverName and fullNameOf(own) ~= driverName) then return end
                local canCol = pcall(function() return type(c.SetCollisionEnabled) == "function" or c.SetCollisionEnabled ~= nil end)
                local canOv = pcall(function() return type(c.SetGenerateOverlapEvents) == "function" or c.SetGenerateOverlapEvents ~= nil end)
                local okGetCol, col = pcall(function() return c:GetCollisionEnabled() end)
                local okGetOv, ov = pcall(function() return c:GetGenerateOverlapEvents() end)
                if (canCol and okGetCol) or (canOv and okGetOv) then
                    extras[#extras + 1] = {
                        comp = c,
                        name = pn,
                        col = okGetCol and col or 0,
                        overlap = okGetOv and (ov == true) or false,
                    }
                    pcall(function() c:SetCollisionEnabled(0) end)
                    pcall(function() c:SetGenerateOverlapEvents(false) end)
                end
            end)
        end)
        S.driverSavedExtraComps = extras

        local profStr = "?"
        pcall(function()
            if S.driverSavedCapProfile ~= nil then
                profStr = type(S.driverSavedCapProfile) == "string"
                    and S.driverSavedCapProfile or S.driverSavedCapProfile:ToString()
            end
        end)
        local extraNames = {}
        for _, e in ipairs(extras) do extraNames[#extraNames + 1] = e.name end
        local capOtNow = "?"
        pcall(function()
            local c = driverPawn.CapsuleComponent
            if isValidObj(c) then capOtNow = tostring(c:GetCollisionObjectType()) end
        end)
        util.log("已启用浣熊幽灵物理: savedProfile=%s capObjType=%s->%s 静音附加组件=%d (%s)",
            profStr, tostring(S.driverSavedCapObjectType), capOtNow, #extras, table.concat(extraNames, ", "))
    else
        if type(S.driverSavedCanBeDamaged) == "boolean" then
            pcall(function() driverPawn.bCanBeDamaged = S.driverSavedCanBeDamaged end)
        end
        S.driverSavedCanBeDamaged = nil
        pcall(function()
            local cap = driverPawn.CapsuleComponent
            if isValidObj(cap) then
                if S.driverSavedCapProfile ~= nil then
                    local okProf = pcall(function() cap:SetCollisionProfileName(S.driverSavedCapProfile) end)
                    if not okProf then
                        for ch = 0, 5 do
                            pcall(function() cap:SetCollisionResponseToChannel(ch, 2) end)
                        end
                    end
                else
                    for ch = 0, 5 do
                        pcall(function() cap:SetCollisionResponseToChannel(ch, 2) end)
                    end
                end
                pcall(function() cap:SetGenerateOverlapEvents(S.driverSavedCapOverlap ~= false) end)
                if type(S.driverSavedCapObjectType) == "number" then
                    pcall(function() cap:SetCollisionObjectType(S.driverSavedCapObjectType) end)
                end
            end
        end)
        pcall(function()
            local mesh = driverPawn.Mesh
            if isValidObj(mesh) then
                pcall(function() mesh:SetCollisionEnabled(S.driverSavedMeshCollision or 1) end)
                pcall(function() mesh:SetGenerateOverlapEvents(S.driverSavedMeshOverlap == true) end)
            end
        end)
        if type(S.driverSavedExtraComps) == "table" then
            for _, e in ipairs(S.driverSavedExtraComps) do
                if isValidObj(e.comp) then
                    pcall(function() e.comp:SetCollisionEnabled(e.col or 1) end)
                    pcall(function() e.comp:SetGenerateOverlapEvents(e.overlap == true) end)
                end
            end
        end
        S.driverSavedCapProfile = nil
        S.driverSavedCapOverlap = nil
        S.driverSavedCapObjectType = nil
        S.driverSavedMeshCollision = nil
        S.driverSavedMeshOverlap = nil
        S.driverSavedExtraComps = nil
    end
end

local function setDriverActionLocked(driverPawn, locked)
    if not isValidObj(driverPawn) then return end
    local falseKws = {
        "canattack", "canbite", "cangrab", "canpickup", "caninteract",
        "canuse", "canthrow", "canbark", "allowattack", "allowgrab", "allowinteract",
        "canstand", "allowstand", "isstanding", "standingup", "bstanding",
        "biped", "hindleg", "twoleg", "upright", "cancrouch", "canprone",
        "iscrouching", "crouching",
        "currentlyattachedattacking",
        "canpounce", "canlunge",
    }
    local trueKws = {
        "preventattack", "preventbite", "preventgrab", "preventpickup",
        "preventinteract", "disableattack", "disableinteract",
        "preventstand", "disablestand", "preventcrouch", "disablecrouch",
        "preventpounce", "disablepounce", "disablebite", "preventlunge",
        "recentlyattachattacked",
    }
    local diagKws = {
        "stand", "biped", "hind", "leg", "upright", "crouch", "prone",
        "attack", "bite", "grab", "hand", "arm", "posture", "pose",
        "prevent", "disable", "pounce", "lunge", "interact",
    }
    local excludeKws = { "standard", "understanding", "outstanding", "standalone" }

    local function isExcluded(lo)
        for _, ex in ipairs(excludeKws) do
            if lo:find(ex, 1, true) then return true end
        end
        return false
    end

    if locked then
        local saved = {}
        local targets = {}
        local logged = {}
        local diag = {}
        pcall(function()
            driverPawn:GetClass():ForEachProperty(function(prop)
                local pn, pc = nil, nil
                pcall(function() pn = util.shortName(prop:GetFullName()) end)
                pcall(function() pc = prop:GetClass():GetFName():ToString() end)
                if not pn or pc ~= "BoolProperty" then return end
                local lo = string.lower(pn)
                if isExcluded(lo) then return end

                local okV, cur = pcall(function() return driverPawn[pn] end)
                if not okV or type(cur) ~= "boolean" then return end

                if #diag < 40 then
                    for _, dkw in ipairs(diagKws) do
                        if lo:find(dkw, 1, true) then
                            diag[#diag + 1] = string.format("%s=%s", pn, tostring(cur))
                            break
                        end
                    end
                end

                local targetVal = nil
                if lo == "standing" then
                    targetVal = false
                end
                if targetVal == nil then
                    for _, kw in ipairs(falseKws) do
                        if lo:find(kw, 1, true) then targetVal = false; break end
                    end
                end
                if targetVal == nil then
                    for _, kw in ipairs(trueKws) do
                        if lo:find(kw, 1, true) then targetVal = true; break end
                    end
                end
                if targetVal ~= nil then
                    saved[pn] = cur
                    targets[pn] = targetVal
                    pcall(function() driverPawn[pn] = targetVal end)
                    logged[#logged + 1] = string.format("%s=%s->%s", pn, tostring(cur), tostring(targetVal))
                end
            end)
        end)
        S.driverSavedActionBools = saved
        S.driverLockedActionTargets = targets
        S.driverTimelines = nil
        if #logged > 0 then
            util.log("[RaccoonLock] 已锁定浣熊动作标志 (%d): %s", #logged, table.concat(logged, ", "))
        end
        if #diag > 0 then
            util.log("[RaccoonLock 探测] BP_Raccoon_C 相关布尔 (%d): %s", #diag, table.concat(diag, ", "))
        end
    else
        if type(S.driverSavedActionBools) == "table" then
            for pn, orig in pairs(S.driverSavedActionBools) do
                pcall(function() driverPawn[pn] = orig end)
            end
        end
        S.driverSavedActionBools = nil
        S.driverLockedActionTargets = nil
        S.driverTimelines = nil
    end
end

--- 16ms 零 FindAllOf 快速扛人检查（仅读取复制属性 CarriedRaccoon 并排除扑脸攻击，杜绝每帧 60Hz 全表扫描）
local function isHostRealCarryingFast(exterm, driverName)
    if not isValidObj(exterm) then return false end
    local cr = nil
    pcall(function() cr = exterm.CarriedRaccoon end)
    if not isValidObj(cr) then return false end
    if driverName and fullNameOf(cr) == driverName then return false end
    local faceAtk = false
    pcall(function() faceAtk = (cr.CurrentlyAttachedAttacking == true) end)
    return not faceAtk
end

local function enforceNoRaccoonLeftClick(driverPawn)
    if not isValidObj(driverPawn) then return end
    -- 左键已在输入源头屏蔽时，不再每帧强写浣熊状态（仅本机适用，防与远程客机状态混淆）
    local srcBlocked = S.driverIsLocal and inputblock.hasBlocked()
    if type(S.driverLockedActionTargets) == "table" and not srcBlocked then
        for pn, targetVal in pairs(S.driverLockedActionTargets) do
            pcall(function()
                if driverPawn[pn] ~= targetVal then
                    driverPawn[pn] = targetVal
                end
            end)
        end
    end
    -- 每帧(16ms)即时守卫胶囊体高度：先停掉 BP_Raccoon::Timeline_8 插值并静默恢复尺寸，严禁每帧 K2_SetActorLocation 上抬（否则主客不同步瞬移引发 UE5 ClientAdjustPosition 剧烈抽搐）
    if S.driverTargetCapRadius and S.driverTargetCapHalfHeight then
        pcall(function()
            pcall(function()
                local tl = driverPawn.Timeline_8
                if isValidObj(tl) then tl:Stop() end
            end)
            local cap = driverPawn.CapsuleComponent
            if isValidObj(cap) then
                local okH, curH = pcall(function() return cap:GetUnscaledCapsuleHalfHeight() end)
                if okH and type(curH) == "number" and curH < (S.driverTargetCapHalfHeight - 5.0) then
                    cap:SetCapsuleSize(S.driverTargetCapRadius, S.driverTargetCapHalfHeight, false)
                end
            end
        end)
    end
    -- 16ms 移速守卫（与 client.lua 完全对称，O(1) 零 FindAllOf）：
    --   常态追击时防止左键站起拖慢且放行 Shift 冲刺；扛人或守门惩罚时每帧双向限速（与客机同帧对齐，零拉扯）
    if not S.immobilized and (S.jailHandoffTicks or 0) <= 0 then
        local baseSpd = S.controlSpeed or config.controlSpeed
        local carryingNow = isHostRealCarryingFast(S.exterm, S.driverName)
        local clampUpper = carryingNow or (S.campPenaltyApplied == true)
        pcall(function()
            local dcmc = driverPawn.CharacterMovement
            if isValidObj(dcmc) and type(dcmc.MaxWalkSpeed) == "number" then
                if dcmc.MaxWalkSpeed < (baseSpd - 5.0) then
                    dcmc.MaxWalkSpeed = baseSpd
                elseif clampUpper and dcmc.MaxWalkSpeed > (baseSpd + 10.0) then
                    dcmc.MaxWalkSpeed = baseSpd
                end
            end
        end)
    end
    -- 维持本机相机枢轴高度、原生 CameraDistance（拉远弹簧臂且保留 bDoCollisionTest 防穿墙）
    if S.driverIsLocal then
        if S.driverTargetCamDist then
            pcall(function()
                if type(driverPawn.CameraDistance) == "number" and math.abs(driverPawn.CameraDistance - S.driverTargetCamDist) > 2.0 then
                    driverPawn.CameraDistance = S.driverTargetCamDist
                end
                local co = driverPawn.CameraOffset
                if co and (math.abs(co.X or 0.0) > 1.0 or math.abs(co.Y or 0.0) > 1.0 or math.abs((co.Z or 0.0) - 60.0) > 2.0) then
                    driverPawn.CameraOffset = { X = 0.0, Y = 0.0, Z = 60.0 }
                end
            end)
        end
        if S.driverTargetCamOffset or S.driverTargetCamDist then
            pcall(function()
                local arm = driverPawn.SpringArm
                if S.cameraCenterLockApplied then
                    body.guardCameraCenterLock(driverPawn, arm, S.driverTargetCamOffset)
                end
                if isValidObj(arm) then
                    if S.driverTargetCamDist and type(arm.TargetArmLength) == "number" and math.abs(arm.TargetArmLength - S.driverTargetCamDist) > 10.0 then
                        arm.TargetArmLength = S.driverTargetCamDist
                    end
                    if type(arm.bDoCollisionTest) == "boolean" and not arm.bDoCollisionTest then
                        arm.bDoCollisionTest = true
                    end
                    if config.lockCameraCenter == false and S.driverTargetCamOffset then
                        local off = arm.TargetOffset
                        if off and math.abs((off.Z or 0.0) - S.driverTargetCamOffset.Z) > 1.0 then
                            arm.TargetOffset = S.driverTargetCamOffset
                        end
                    end
                end
            end)
        end
    end
    pcall(function()
        local mesh = driverPawn.Mesh
        if not isValidObj(mesh) then return end
        local anim = mesh:GetAnimInstance()
        if not isValidObj(anim) then return end
        if anim:IsAnyMontagePlaying() == true then
            local m = anim:GetCurrentActiveMontage()
            if isValidObj(m) then
                anim:Montage_Stop(0.0, m)
            end
        end
    end)
end

--- 接管期间禁止灭杀员爬墙（使用实测探测到的 PreventWallclimb / canClimb / ClimbSpeed 等字段）
local function setDriverClimbDisabled(driverPawn, disabled)
    if not isValidObj(driverPawn) then return end
    local climbBools = { "canClimb", "CanClimb", "bCanClimb", "AllowClimb", "AllowClimbing" }

    if disabled then
        pcall(function()
            if type(driverPawn.PreventWallclimb) == "boolean" then
                S.driverSavedPreventWallclimb = driverPawn.PreventWallclimb
                driverPawn.PreventWallclimb = true
            end
        end)
        pcall(function()
            if type(driverPawn.ClimbSpeed) == "number" then
                S.driverSavedClimbSpeed = driverPawn.ClimbSpeed
                driverPawn.ClimbSpeed = 0.0
            end
        end)
        pcall(function()
            if type(driverPawn.ClimbSprintBoost) == "number" then
                S.driverSavedClimbSprintBoost = driverPawn.ClimbSprintBoost
                driverPawn.ClimbSprintBoost = 0.0
            end
        end)
        local savedBools = {}
        for _, propName in ipairs(climbBools) do
            pcall(function()
                local v = driverPawn[propName]
                if type(v) == "boolean" then
                    savedBools[propName] = v
                    driverPawn[propName] = false
                end
            end)
        end
        S.driverSavedClimbBools = savedBools
    else
        if type(S.driverSavedPreventWallclimb) == "boolean" then
            pcall(function() driverPawn.PreventWallclimb = S.driverSavedPreventWallclimb end)
        end
        if type(S.driverSavedClimbSpeed) == "number" then
            pcall(function() driverPawn.ClimbSpeed = S.driverSavedClimbSpeed end)
        end
        if type(S.driverSavedClimbSprintBoost) == "number" then
            pcall(function() driverPawn.ClimbSprintBoost = S.driverSavedClimbSprintBoost end)
        end
        if type(S.driverSavedClimbBools) == "table" then
            for propName, val in pairs(S.driverSavedClimbBools) do
                pcall(function() driverPawn[propName] = val end)
            end
        end
        S.driverSavedPreventWallclimb = nil
        S.driverSavedClimbSpeed = nil
        S.driverSavedClimbSprintBoost = nil
        S.driverSavedClimbBools = nil
    end
end

--- 每帧反爬墙兜底：持续锁定 PreventWallclimb/canClimb，若进入攀爬状态则立即切回 Falling 并摆正身体
local function enforceAntiClimb(driverPawn)
    if not isValidObj(driverPawn) then return end
    pcall(function()
        if type(driverPawn.PreventWallclimb) == "boolean" and driverPawn.PreventWallclimb ~= true then
            driverPawn.PreventWallclimb = true
        end
    end)
    pcall(function()
        if type(driverPawn.canClimb) == "boolean" and driverPawn.canClimb ~= false then
            driverPawn.canClimb = false
        end
    end)

    local isClimbing = false
    local dcmc = nil
    pcall(function() dcmc = driverPawn.CharacterMovement end)
    if isValidObj(dcmc) then
        pcall(function()
            local mm = dcmc.MovementMode
            if mm == 5 or mm == 6 then
                isClimbing = true
            end
        end)
    end
    for _, bName in ipairs({ "isClimbing?", "IsClimbing", "bIsClimbing", "Climbing" }) do
        pcall(function()
            if driverPawn[bName] == true then
                isClimbing = true
            end
        end)
    end

    if isClimbing then
        if isValidObj(dcmc) then
            pcall(function() dcmc:SetMovementMode(3, 0) end) -- MOVE_Falling = 3
        end
        for _, bName in ipairs({ "isClimbing?", "IsClimbing", "bIsClimbing", "Climbing" }) do
            pcall(function()
                if driverPawn[bName] == true then
                    driverPawn[bName] = false
                end
            end)
        end
        pcall(function() driverPawn:StopClimbing() end)
        pcall(function() driverPawn:Server_StopClimbing() end)
        pcall(function() driverPawn:EndClimb() end)
        if S.driverIsLocal then
            pcall(function()
                local rot = driverPawn:K2_GetActorRotation()
                if rot then
                    driverPawn:K2_SetActorRotation({ Pitch = 0.0, Yaw = rot.Yaw, Roll = 0.0 }, false)
                end
            end)
        end
    end
end

--- 仅静音踢击触发盒(vol_Kick)以禁用被动自动踢击，保留胶囊/Mesh/HeadHitZone等受击与笼子重叠功能；同时禁用灭杀员 CMC Tick 防抽搐
local function muteExtermCollision(exterm, mute)
    if not isValidObj(exterm) then return end

    if mute then
        local overlapComps = {}
        local exFull = fullNameOf(exterm)
        pcall(function()
            exterm:GetClass():ForEachProperty(function(prop)
                local pn, pc = nil, nil
                pcall(function() pn = util.shortName(prop:GetFullName()) end)
                pcall(function() pc = prop:GetClass():GetFName():ToString() end)
                if not pn or pc ~= "ObjectProperty" then return end
                local lo = string.lower(pn)
                if lo ~= "vol_kick" and not lo:find("kick", 1, true) and not lo:find("broomsweep", 1, true) then return end
                local okVal, c = pcall(function() return exterm[pn] end)
                if not okVal or not isValidObj(c) then return end
                local okOwn, own = pcall(function() return c:GetOwner() end)
                if not okOwn or not isValidObj(own) or (exFull and fullNameOf(own) ~= exFull) then return end
                local okGetCol, col = pcall(function() return c:GetCollisionEnabled() end)
                local okGetOv, ov = pcall(function() return c:GetGenerateOverlapEvents() end)
                if okGetCol or okGetOv then
                    overlapComps[#overlapComps + 1] = {
                        comp = c,
                        name = pn,
                        col = okGetCol and col or 0,
                        overlap = okGetOv and (ov == true) or false,
                    }
                    pcall(function() c:SetGenerateOverlapEvents(false) end)
                    pcall(function() c:SetCollisionEnabled(0) end)
                end
            end)
        end)
        S.extermSavedOverlapComps = overlapComps

        local compNames = {}
        for _, e in ipairs(overlapComps) do compNames[#compNames + 1] = e.name end
        util.log("灭杀员静音自动踢击组件 (%d): %s", #overlapComps, table.concat(compNames, ", "))

        pcall(function() exterm:ResetDoorKickAttempts() end)
        pcall(function()
            local ecmc = exterm.CharacterMovement
            if isValidObj(ecmc) then
                if type(ecmc.GravityScale) == "number" then
                    S.extermSavedGravityScale = ecmc.GravityScale
                    ecmc.GravityScale = 0.0
                end
                if type(ecmc.NetworkSmoothingMode) == "number" then
                    S.extermSavedNetSmoothMode = ecmc.NetworkSmoothingMode
                    ecmc.NetworkSmoothingMode = 0 -- ENetworkSmoothingMode::Disabled（挂载期禁用模拟代理网格拖尾插值）
                end
                pcall(function() ecmc:SetMovementMode(1, 0) end)
                ecmc.MovementMode = 1
                pcall(function() ecmc:SetComponentTickEnabled(false) end)
            end
        end)
    else
        pcall(function()
            local ecmc = exterm.CharacterMovement
            if isValidObj(ecmc) then
                if type(ecmc.GravityScale) == "number" then
                    ecmc.GravityScale = S.extermSavedGravityScale or 1.0
                end
                if S.extermSavedNetSmoothMode ~= nil then
                    pcall(function() ecmc.NetworkSmoothingMode = S.extermSavedNetSmoothMode end)
                end
                pcall(function() ecmc:SetComponentTickEnabled(true) end)
                pcall(function() ecmc:SetMovementMode(1, 0) end)
            end
        end)
        if type(S.extermSavedOverlapComps) == "table" then
            for _, e in ipairs(S.extermSavedOverlapComps) do
                if isValidObj(e.comp) then
                    pcall(function() e.comp:SetCollisionEnabled(e.col or 1) end)
                    pcall(function() e.comp:SetGenerateOverlapEvents(e.overlap == true) end)
                end
            end
        end
        S.extermSavedCapCollision = nil
        S.extermSavedCapOverlap = nil
        S.extermSavedMeshCollision = nil
        S.extermSavedMeshOverlap = nil
        S.extermSavedOverlapComps = nil
    end
end

--- 检查是否有敌方浣熊正在扑咬当前灭杀员（单帧缓存，避免 16ms 内重复 FindAllOf）
local function hasEnemyRaccoonAttachAttacking(driverName)
    if S.enemyAttachTick == S.tickCount then
        return S.enemyAttachVal == true
    end
    local found = false
    pcall(function()
        local list = FindAllOf(config.raccoonClass)
        if not list then return end
        for _, r in pairs(list) do
            if isValidObj(r) and classNameOf(r) == config.raccoonClass then
                local fn = fullNameOf(r)
                if fn and fn ~= driverName and r.CurrentlyAttachedAttacking == true then
                    found = true
                    return
                end
            end
        end
    end)
    S.enemyAttachTick = S.tickCount
    S.enemyAttachVal = found
    return found
end

local enterAttachMode

--- 若操纵者自己的隐藏浣熊误扑到灭杀员身上，立即解除自扑与环形挂载，避免卡天上/反复硬直
local function clearSelfAttachIfNeeded(driverPawn, exterm, ctrl)
    if not isValidObj(driverPawn) or not isValidObj(exterm) then return end
    local selfLatched = false
    pcall(function()
        if driverPawn.CurrentlyAttachedAttacking == true then selfLatched = true end
    end)
    pcall(function()
        local dp = driverPawn:GetAttachParentActor()
        if isValidObj(dp) and fullNameOf(dp) == fullNameOf(exterm) then
            selfLatched = true
            pcall(function() driverPawn:K2_DetachFromActor(1, 1, 1) end)
        end
    end)
    local exFlag = false
    pcall(function()
        if exterm.ExterminatorIsAttackAttached == true or exterm.AttackAttached == true then
            exFlag = true
        end
    end)
    if not selfLatched and exFlag and not hasEnemyRaccoonAttachAttacking(S.driverName) then
        selfLatched = true
    end
    if not selfLatched then return end

    pcall(function() driverPawn.CurrentlyAttachedAttacking = false end)
    pcall(function() driverPawn.RecentlyAttachAttacked = true end)
    pcall(function() exterm.ExterminatorIsAttackAttached = false end)
    pcall(function() exterm.AttackAttached = false end)
    if isValidObj(ctrl) then
        pcall(function() ctrl.IsAttackAttached = false end)
        pcall(function() ctrl.AttachAttacked = false end)
        pcall(function() ctrl.RecoveringFromAttackAttach = false end)
    end
    pcall(function()
        local mesh = exterm.Mesh
        local anim = isValidObj(mesh) and mesh:GetAnimInstance() or nil
        if isValidObj(anim) then
            local m = anim:GetCurrentActiveMontage()
            if isValidObj(m) then
                local mn = string.lower(util.shortName(fullNameOf(m) or "") or "")
                if mn:find("wrestling", 1, true) then
                    anim:Montage_Stop(0.05, m)
                    pcall(function() exterm:MC_InterruptMontage(m) end)
                end
            end
        end
    end)
    -- 若自扑破坏了父子挂载，恢复灭杀员挂载到驱动者
    if S.mode == "attach" then
        pcall(function()
            local ep = exterm:GetAttachParentActor()
            if not isValidObj(ep) or fullNameOf(ep) ~= S.driverName then
                enterAttachMode(driverPawn, exterm, S.zOffset)
            end
        end)
    end
end

--- 纯安全只读检查灭杀员是否处于被眩晕/被武器打/被浣熊扑咬缠斗/被击败硬直状态（零反射扫描）
local function getExtermImmobilizeReason(exterm, ctrl)
    if not isValidObj(exterm) then return nil end

    for _, name in ipairs({ "IsStunned", "ExterminatorIsAttackAttached", "Defeated" }) do
        local okV, val = pcall(function() return exterm[name] end)
        if okV and val == true then
            if name == "ExterminatorIsAttackAttached" and not hasEnemyRaccoonAttachAttacking(S.driverName) then
                -- 忽略自己的隐藏浣熊误扑自己
            else
                return "exterm." .. name
            end
        end
    end

    local okByte, stunStatus = pcall(function() return exterm.StunStatus end)
    if okByte and type(stunStatus) == "number" and stunStatus ~= 0 then
        return "exterm.StunStatus=" .. tostring(stunStatus)
    end

    if isValidObj(ctrl) then
        for _, name in ipairs({ "IsExterminatorStunned", "IsAttackAttached", "RecoveringFromAttackAttach", "JailThrowInProgress" }) do
            local okV, val = pcall(function() return ctrl[name] end)
            if okV and val == true then
                if (name == "IsAttackAttached" or name == "RecoveringFromAttackAttach")
                    and not hasEnemyRaccoonAttachAttacking(S.driverName) then
                    -- 忽略自扑残余状态
                else
                    return "ctrl." .. name
                end
            end
        end
    end

    local montageReason = nil
    pcall(function()
        local mesh = exterm.Mesh
        if not isValidObj(mesh) then return end
        local anim = mesh:GetAnimInstance()
        if not isValidObj(anim) then return end
        local m = anim:GetCurrentActiveMontage()
        if not isValidObj(m) then return end
        local mName = string.lower(util.shortName(fullNameOf(m) or "") or "")
        for _, kw in ipairs({ "hitreact", "hitstumble", "wrestling", "defeated", "stunragewinded", "jailsraccoon" }) do
            if mName:find(kw, 1, true) then
                montageReason = "montage:" .. mName
                return
            end
        end
    end)
    return montageReason
end

--- 当灭杀员受击/被扑/眩晕时冻结移动与跳跃；仅在退出硬直或速度被清零时恢复一次，平时绝不覆盖原版冲刺/加速速度
local function applyImmobilizeState(driverPawn, immobilized, reason)
    if not isValidObj(driverPawn) then return end
    local wasImmobilized = S.immobilized
    if immobilized ~= wasImmobilized then
        S.immobilized = immobilized
        util.log("灭杀员受控状态变化: immobilized=%s reason=%s", tostring(immobilized), tostring(reason))
    end
    S.immobilizedReason = reason

    local dcmc = nil
    pcall(function() dcmc = driverPawn.CharacterMovement end)
    if immobilized then
        if isValidObj(dcmc) then
            pcall(function() dcmc.MaxWalkSpeed = 0.0 end)
            pcall(function()
                local vel = dcmc.Velocity
                dcmc.Velocity = { X = 0.0, Y = 0.0, Z = vel and vel.Z or 0.0 }
            end)
        end
        pcall(function()
            if type(driverPawn.JumpMaxCount) == "number" and driverPawn.JumpMaxCount ~= 0 then
                driverPawn.JumpMaxCount = 0
            end
        end)
    else
        local needRestore = (wasImmobilized == true)
        if not needRestore and isValidObj(dcmc) then
            pcall(function()
                if type(dcmc.MaxWalkSpeed) == "number" and dcmc.MaxWalkSpeed <= 1.0 then
                    needRestore = true
                end
            end)
        end
        if needRestore then
            if isValidObj(dcmc) then
                local targetSpeed = S.controlSpeed or config.controlSpeed
                pcall(function() dcmc.MaxWalkSpeed = targetSpeed end)
            end
            pcall(function()
                local savedJumps = S.driverSavedJumpMaxCount or 1
                if type(driverPawn.JumpMaxCount) == "number" then
                    driverPawn.JumpMaxCount = savedJumps
                end
            end)
        end
    end
end

--- 手动按 H 踢击时临时恢复灭杀员重叠盒，踢完立刻再次关闭（防平时自动踢浣熊与物品）
function M.setExtermKickOverlapTemp(enabled)
    if type(S.extermSavedOverlapComps) ~= "table" then return end
    for _, e in ipairs(S.extermSavedOverlapComps) do
        if isValidObj(e.comp) then
            if enabled then
                pcall(function() e.comp:SetCollisionEnabled(e.col or 1) end)
                pcall(function() e.comp:SetGenerateOverlapEvents(e.overlap == true) end)
            else
                pcall(function() e.comp:SetGenerateOverlapEvents(false) end)
                pcall(function() e.comp:SetCollisionEnabled(0) end)
            end
        end
    end
end

local function setExtermSmoothSyncEnabled(exterm, enabled)
    return body.setExtermSmoothSyncEnabled(exterm, enabled, true)
end

--- 进入原生 Attach 绑定模式（仅负责绑定父子层级，碰撞静音由 muteExtermCollision 统一管理）
enterAttachMode = function(driverPawn, exterm, zOffset)
    if not isValidObj(driverPawn) or not isValidObj(exterm) then return end

    pcall(function()
        local dLoc = driverPawn:K2_GetActorLocation()
        local dRot = driverPawn:K2_GetActorRotation()
        exterm:K2_SetActorLocation({ X = dLoc.X, Y = dLoc.Y, Z = dLoc.Z + zOffset }, false, {}, true)
        exterm:K2_SetActorRotation({ Pitch = 0.0, Yaw = dRot.Yaw, Roll = 0.0 }, false)
    end)

    local okAttach = pcall(function()
        exterm:K2_AttachToActor(driverPawn, FName("None"), 1, 1, 1, false)
    end)
    pcall(function()
        exterm:K2_SetActorRelativeLocation({ X = 0.0, Y = 0.0, Z = zOffset }, false, {}, true)
        exterm:K2_SetActorRelativeRotation({ Pitch = 0.0, Yaw = 0.0, Roll = 0.0 }, false, {}, true)
    end)
    -- 旋转不再继承浣熊（浣熊会贴地面/斜坡倾斜，继承后灭杀员绕腰部高频摆动，脚部抖得最明显）
    pcall(function()
        local root = exterm:K2_GetRootComponent()
        if isValidObj(root) then root:SetUsingAbsoluteRotation(true) end
    end)
    pcall(function()
        local dRot = driverPawn:K2_GetActorRotation()
        exterm:K2_SetActorRotation({ Pitch = 0.0, Yaw = dRot.Yaw, Roll = 0.0 }, false)
    end)
    -- attach 模式下灭杀员通过 UE 原生父子挂载（AttachmentReplication）随 driverPawn 同步移动；
    -- 关闭灭杀员自身的 ReplicateMovement，防止房主 60Hz 把未 tick 的零速度下发给客机把客机走路动作冲成僵硬平移！
    local smoothSyncOff = false
    if okAttach then
        pcall(function() exterm:SetReplicateMovement(false) end)
        smoothSyncOff = setExtermSmoothSyncEnabled(exterm, false)
    end
    S.attached = okAttach
    util.log("enterAttachMode: ok=%s zOffset=%.1f (ReplicateMovement=false SmoothSync=%s)",
        tostring(okAttach), zOffset, smoothSyncOff and "off" or "unchanged/unknown")
end

local function isBossControlFrozen(exterm)
    return S.isBossMap and (bossfight.shouldFreezeOnDefeat(exterm)
        or (S.bossRelayTarget and bossfight.isBossDefeated(exterm)))
end

local function leaveAttachMode(exterm)
    if isValidObj(exterm) then
        pcall(function()
            local root = exterm:K2_GetRootComponent()
            if isValidObj(root) then root:SetUsingAbsoluteRotation(false) end
        end)
        pcall(function() exterm:K2_DetachFromActor(1, 1, 1) end)
        if not isBossControlFrozen(exterm) then
            pcall(function() exterm:SetReplicateMovement(true) end)
            setExtermSmoothSyncEnabled(exterm, true)
        end
    end
    S.attached = false
end

--- 让操纵者浣熊与灭杀员互相忽略碰撞，同时保留地面/墙壁碰撞与灭杀员原生物理（用于 hybrid 备用模式）
local function setPawnCollisionIgnore(driverPawn, exterm, ignore)
    local pawnResponse = ignore and 0 or 2 -- ECC_Pawn = 2 (0x2); 0 = ECR_Ignore, 2 = ECR_Block
    if isValidObj(driverPawn) then
        pcall(function()
            local cap = driverPawn.CapsuleComponent
            if isValidObj(cap) then
                pcall(function() cap:SetCollisionResponseToChannel(2, pawnResponse) end)
                if isValidObj(exterm) then
                    pcall(function() cap:IgnoreActorWhenMoving(exterm, ignore) end)
                end
            end
        end)
    end
    if isValidObj(exterm) then
        pcall(function()
            local cap = exterm.CapsuleComponent
            if isValidObj(cap) and isValidObj(driverPawn) then
                pcall(function() cap:IgnoreActorWhenMoving(driverPawn, ignore) end)
            end
        end)
        pcall(function()
            local mesh = exterm.Mesh
            if isValidObj(mesh) and isValidObj(driverPawn) then
                pcall(function() mesh:IgnoreActorWhenMoving(driverPawn, ignore) end)
            end
        end)
    end
end

-- 前四项沿用 v0.84 的暂停范围，前五项用于探测转向或移动。
local EXTERM_CONTROLLER_TIMELINES = {
    "RotateToActorTimeline", "MoveInDirection", "Timeline", "DogPetTurn",
    "MaxDistanceReturn", "TargetReactionTime", "CheckStillPlayingMontage",
}
local EXTERM_TIMELINES = { "ForceLocation", "UpdateLocation" }

local function stopAITimelines(owner, names, count)
    for i = 1, count or #names do
        pcall(function()
            local timeline = owner[names[i]]
            if isValidObj(timeline) then timeline:Stop() end
        end)
    end
end

local function findPlayingAITimeline(owner, names, count)
    for i = 1, count or #names do
        local name = names[i]
        local ok, playing = pcall(function()
            local timeline = owner[name]
            return isValidObj(timeline) and timeline:IsPlaying() == true
        end)
        if ok and playing then return name end
    end
end

local function stopExtermControllerActions(controller)
    pcall(function() controller.DebugNoAggro = true end)
    pcall(function() controller.FilmingHoldThrow = true end)
    pcall(function() controller.DoorKickInProgress = false end)
    pcall(function() controller:StopMovement() end)
    pcall(function() controller:ClearFocus(2) end)
    pcall(function() controller:K2_ClearFocus() end)
    pcall(function() controller:StopRotateToActor() end)
    pcall(function() controller.RotationTargetReference = nil end)
    pcall(function() controller:ClearTargetActor_Int(true) end)
end

local function deactivateExtermPerception(controller)
    pcall(function()
        local perc = controller.AIPerception
        if not isValidObj(perc) then perc = controller.PerceptionComponent end
        if isValidObj(perc) then
            pcall(function() perc:ForgetAll() end)
            pcall(function() perc:Deactivate() end)
        end
    end)
end

local function clearExtermAITargets(exterm)
    -- 设为灭杀员自身（非浣熊哨兵）：使 BP_Mousetrap / BP_Trap_Landmine 的 GetCurrentlyTargetActor_Int 返回 HasTarget=true 正常夹中/炸晕灭杀员，
    -- 而 AIController 的 TargetActor 保持 nil（ForwardTrace 仍完全静默，绝不自动攻击或自动扔道具）！
    pcall(function() exterm.CurrentlyTargetedActor = exterm end)
    pcall(function() exterm.RaccoonToChase = nil end)
    pcall(function() exterm.CurrentAttackTarget = nil end)
end

local function pauseExtermAI(exterm, controller)
    body.wakeUpExterminatorIfAsleep(exterm, controller)
    local guardEnabled = config.guardExtermAIWakeup ~= false
    if isValidObj(controller) then
        stopExtermControllerActions(controller)
        stopAITimelines(controller, EXTERM_CONTROLLER_TIMELINES, guardEnabled and #EXTERM_CONTROLLER_TIMELINES or 4)
        pcall(function()
            local brain = controller.BrainComponent
            if isValidObj(brain) then
                local okPause = pcall(function() brain:PauseLogic("PlayerControlled") end)
                if okPause and guardEnabled then
                    local okRunning, running = pcall(function() return brain:IsRunning() end)
                    okPause = okRunning and running == false
                end
                if not okPause then
                    pcall(function() brain:StopLogic("PlayerControlled") end)
                end
            end
        end)
        deactivateExtermPerception(controller)
    end
    if isValidObj(exterm) then
        if guardEnabled then stopAITimelines(exterm, EXTERM_TIMELINES) end
        clearExtermAITargets(exterm)
        pcall(function() exterm.TimesAttackedWhenCarryingAnItem = 0 end)
        pcall(function() exterm.BossDynamiteFetchArmed = false end)
        pcall(function() exterm:ResetDoorKickAttempts() end)
        pcall(function()
            if type(exterm.bUseControllerRotationYaw) == "boolean" then
                if S.extermSavedUseCtrlRotYaw == nil then
                    S.extermSavedUseCtrlRotYaw = exterm.bUseControllerRotationYaw
                end
                exterm.bUseControllerRotationYaw = false
            end
        end)
        pcall(function()
            local ecmc = exterm.CharacterMovement
            if isValidObj(ecmc) then
                if type(ecmc.bOrientRotationToMovement) == "boolean" then
                    if S.extermSavedOrientRot == nil then
                        S.extermSavedOrientRot = ecmc.bOrientRotationToMovement
                    end
                    ecmc.bOrientRotationToMovement = false
                end
                if type(ecmc.bUseControllerDesiredRotation) == "boolean" then
                    if S.extermSavedUseCtrlDesiredRot == nil then
                        S.extermSavedUseCtrlDesiredRot = ecmc.bUseControllerDesiredRotation
                    end
                    ecmc.bUseControllerDesiredRotation = false
                end
            end
        end)
    end
end

local function guardExtermAIWakeup()
    local exterm = S.exterm
    if isBossControlFrozen(exterm) then return end
    local ctrl = S.extermController
    local ctrlValid = isValidObj(ctrl)
    if not ctrlValid then
        pcall(function() ctrl = exterm:GetController() end)
        ctrlValid = isValidObj(ctrl)
        if ctrlValid then S.extermController = ctrl end
    end

    local brain, tlPlaying
    local brainValid, brainWoke = false, false
    if ctrlValid then
        pcall(function()
            brain = ctrl.BrainComponent
            brainValid = isValidObj(brain)
            if brainValid then brainWoke = brain:IsRunning() == true end
        end)
        tlPlaying = findPlayingAITimeline(ctrl, EXTERM_CONTROLLER_TIMELINES, 5)
    end
    tlPlaying = tlPlaying or findPlayingAITimeline(exterm, EXTERM_TIMELINES)

    local ecmc
    local ecmcValid, rotDirty = false, false
    pcall(function() rotDirty = exterm.bUseControllerRotationYaw == true end)
    pcall(function()
        ecmc = exterm.CharacterMovement
        ecmcValid = isValidObj(ecmc)
        if ecmcValid then
            rotDirty = rotDirty or ecmc.bOrientRotationToMovement == true
                or ecmc.bUseControllerDesiredRotation == true
        end
    end)
    if not (brainWoke or tlPlaying or rotDirty) then return end

    if ctrlValid then
        if brainValid then pcall(function() brain:StopLogic("PlayerControlled") end) end
        stopExtermControllerActions(ctrl)
        stopAITimelines(ctrl, EXTERM_CONTROLLER_TIMELINES)
        deactivateExtermPerception(ctrl)
    end
    stopAITimelines(exterm, EXTERM_TIMELINES)
    clearExtermAITargets(exterm)
    pcall(function() exterm.bUseControllerRotationYaw = false end)
    if ecmcValid then
        pcall(function() ecmc.bOrientRotationToMovement = false end)
        pcall(function() ecmc.bUseControllerDesiredRotation = false end)
    end

    local now = os.clock()
    if not S.lastAIGuardLogClock or now - S.lastAIGuardLogClock >= 0.5 then
        S.lastAIGuardLogClock = now
        util.log("[AIGuard] 拦截到灭杀员 AI 复活 (brainWoke=%s tl=%s rotDirty=%s)，已立即 StopLogic 并停止转向/移动时间轴",
            tostring(brainWoke), tostring(tlPlaying or "none"), tostring(rotDirty))
    end
end

local function resumeExtermAI(controller, exterm)
    local targetEx = isValidObj(exterm) and exterm or S.exterm
    if isValidObj(targetEx) then
        pcall(function() targetEx.CurrentlyTargetedActor = nil end)
        pcall(function() targetEx.CantGrabRaccoons = false end)
        pcall(function()
            if type(S.extermSavedUseCtrlRotYaw) == "boolean" then
                targetEx.bUseControllerRotationYaw = S.extermSavedUseCtrlRotYaw
            end
        end)
        pcall(function()
            local ecmc = targetEx.CharacterMovement
            if isValidObj(ecmc) then
                if type(S.extermSavedOrientRot) == "boolean" then
                    ecmc.bOrientRotationToMovement = S.extermSavedOrientRot
                end
                if type(S.extermSavedUseCtrlDesiredRot) == "boolean" then
                    ecmc.bUseControllerDesiredRotation = S.extermSavedUseCtrlDesiredRot
                end
            end
        end)
    end
    if not isValidObj(controller) then return end
    if S.extermSavedDebugNoAggro ~= nil then
        pcall(function() controller.DebugNoAggro = S.extermSavedDebugNoAggro end)
    else
        pcall(function() controller.DebugNoAggro = false end)
    end
    pcall(function() controller.FilmingHoldThrow = false end)
    pcall(function() controller.DoorKickInProgress = false end)
    pcall(function()
        local perc = controller.AIPerception or controller.PerceptionComponent
        if isValidObj(perc) then perc:Activate(false) end
    end)
    pcall(function()
        local brain = controller.BrainComponent
        if isValidObj(brain) then
            local okResume = pcall(function() brain:ResumeLogic("PlayerReleased") end)
            if not okResume then
                pcall(function() brain:RestartLogic() end)
            end
        end
    end)
end

--- 临时把灭杀员交还原生 AI（约 4 秒）走完整原版“扔进笼子并上锁”动画与状态流，完毕后自动收回控制
local function startJailHandoff()
    if not isValidObj(S.exterm) or not isValidObj(S.driverPawn) then return false end
    if S.attached then
        leaveAttachMode(S.exterm)
    end
    pcall(function()
        local ecmc = S.exterm.CharacterMovement
        if isValidObj(ecmc) then
            if type(ecmc.GravityScale) == "number" then
                ecmc.GravityScale = S.extermSavedGravityScale or 1.0
            end
            pcall(function() ecmc:SetComponentTickEnabled(true) end)
            pcall(function() ecmc:SetMovementMode(1, 0) end)
        end
    end)
    resumeExtermAI(S.extermController, S.exterm)
    pcall(function()
        local dcmc = S.driverPawn.CharacterMovement
        if isValidObj(dcmc) then dcmc.MaxWalkSpeed = 0.0 end
    end)
    S.jailHandoffTicks = 250
    S.jailHandoffElapsed = 0
    if S.driverIsLocal then
        util.notify("已移交原生 AI 放进笼子（最多 4 秒自动收回控制，再按 Q 可提前收回）")
    else
        util.log("客机灭杀员已移交原生 AI 放进笼子")
    end
    return true
end

local function endJailHandoff(reason)
    S.prevDriverLoc, S.prevDriverClock = nil, nil
    S.jailHandoffTicks = 0
    S.jailHandoffElapsed = 0
    S.emoteWindowTicks = 0
    S.emoteMenuTicks = 0
    if not S.active or not isValidObj(S.exterm) or not isValidObj(S.driverPawn) then return end

    pauseExtermAI(S.exterm, S.extermController)
    pcall(function()
        local ecmc = S.exterm.CharacterMovement
        if isValidObj(ecmc) then
            if type(ecmc.GravityScale) == "number" then
                ecmc.GravityScale = 0.0
            end
            ecmc.MovementMode = 1
            pcall(function() ecmc:SetComponentTickEnabled(false) end)
        end
    end)
    S.lastSyncedPos = nil
    pcall(function()
        local exLoc = S.exterm:K2_GetActorLocation()
        local exRot = S.exterm:K2_GetActorRotation()
        S.driverPawn:K2_SetActorLocation(
            { X = exLoc.X, Y = exLoc.Y, Z = exLoc.Z - S.zOffset + 5.0 },
            false, {}, true)
        if S.driverIsLocal and exRot then
            S.driverPawn:K2_SetActorRotation({ Pitch = 0.0, Yaw = exRot.Yaw, Roll = 0.0 }, false)
        end
    end)
    pcall(function()
        local dcmc = S.driverPawn.CharacterMovement
        if isValidObj(dcmc) then
            dcmc.MaxWalkSpeed = S.controlSpeed or config.controlSpeed
        end
    end)
    pcall(function()
        if type(S.driverPawn.JumpMaxCount) == "number" then
            S.driverPawn.JumpMaxCount = S.driverSavedJumpMaxCount or 1
        end
    end)
    if S.mode == "attach" then
        enterAttachMode(S.driverPawn, S.exterm, S.zOffset)
    end
    util.log("入笼交接结束 (%s)，已收回灭杀员控制", tostring(reason or "done"))
    if S.driverIsLocal then
        util.notify("入笼交接结束，已收回灭杀员控制")
    end
end

--- 统计当前场上仍自由活动（未入笼、未逃脱、未被扛起、非灭杀员本体）的敌方浣熊数量
local function countFreeEnemyRaccoons(driverName, excludeActorFull)
    local freeCnt = 0
    pcall(function()
        local list = FindAllOf(config.raccoonClass)
        if not list then return end
        for _, r in pairs(list) do
            if isValidObj(r) and classNameOf(r) == config.raccoonClass then
                local fn = fullNameOf(r)
                if fn and fn ~= driverName and fn ~= excludeActorFull then
                    local outOfPlay = false
                    pcall(function()
                        local ps = r.PlayerState
                        if isValidObj(ps) then
                            if ps["HasBeenCaptured?"] == true or ps["Escaped?"] == true then
                                outOfPlay = true
                            end
                        end
                    end)
                    if not outOfPlay then
                        freeCnt = freeCnt + 1
                    end
                end
            end
        end
    end)
    return freeCnt
end

--- 根据地图/人数原版 ChaseSpeed_ / CarryToCageSpeed / BossPhase2 / 扛人 / 守门惩罚计算实时移速
local function computeDynamicSpeed(exterm, driverName, campPenalized)
    local fallback = config.controlSpeed or 480.0
    local ds = config.dynamicSpeed
    if not isValidObj(exterm) or not (ds and ds.enabled ~= false) then
        local sp = fallback
        if campPenalized then
            sp = sp * ((config.antiCamp and config.antiCamp.penaltySpeedMult) or 0.7)
        end
        return sp, "fixed", false
    end

    local carried = skills.getCarriedRaccoon(exterm, driverName)
    local isCarrying = isValidObj(carried)
    local chaseScale, carryScale, tierTag = balance.getSpeedMultipliers(isCarrying)

    local rawChase = nil
    pcall(function()
        if type(exterm.ChaseSpeed_) == "number" and exterm.ChaseSpeed_ > 100.0 then
            rawChase = exterm.ChaseSpeed_
        elseif type(exterm.OriginalChaseSpeed) == "number" and exterm.OriginalChaseSpeed > 100.0 then
            rawChase = exterm.OriginalChaseSpeed
        end
    end)
    local chaseMult = ds.chaseMult or 0.90
    local minSpd = ds.minSpeed or 460.0
    local maxSpd = ds.maxSpeed or 760.0
    local base = rawChase and (rawChase * chaseMult) or fallback
    if base < minSpd then base = minSpd end
    if base > maxSpd then base = maxSpd end
    if not isCarrying and chaseScale ~= 1.0 then
        local chaseMax = math.min(maxSpd * 1.15, maxSpd * math.max(1.0, chaseScale))
        base = math.max(minSpd, math.min(chaseMax, base * chaseScale))
    end

    local modeTag = "chase"
    local bossP2 = false
    pcall(function() bossP2 = (exterm.BossPhase2Active == true) end)
    if bossP2 then
        base = math.min(maxSpd * 1.15, base * (ds.bossPhase2Mult or 1.25))
        modeTag = "bossP2"
    end

    if isCarrying then
        local rawCarry = nil
        pcall(function()
            if type(exterm.CarryToCageSpeed) == "number" and exterm.CarryToCageSpeed > 80.0 then
                rawCarry = exterm.CarryToCageSpeed
            end
        end)
        local relCarry = base * (ds.carryMult or 0.78)
        local cSpd = rawCarry and ((rawCarry + relCarry) * 0.5) or relCarry
        local cMin = ds.carryMin or 320.0
        local cMax = ds.carryMax or 520.0
        if cSpd < cMin then cSpd = cMin end
        if cSpd > cMax then cSpd = cMax end
        if carryScale ~= 1.0 then
            local carryMax = cMax * math.max(1.0, carryScale)
            cSpd = math.max(cMin, math.min(carryMax, cSpd * carryScale))
        end

        local freeOthers = countFreeEnemyRaccoons(driverName, fullNameOf(carried))
        if freeOthers <= 0 then
            local carryLastMax = carryScale ~= 1.0 and maxSpd * 1.15 or maxSpd
            cSpd = math.min(carryLastMax, cSpd * (ds.lastRaccoonCarryMult or 1.35))
            modeTag = "carryLast"
        else
            modeTag = "carry"
        end
        base = cSpd
    end

    if campPenalized then
        base = base * ((config.antiCamp and config.antiCamp.penaltySpeedMult) or 0.7)
        modeTag = modeTag .. "+camp"
    end
    if tierTag ~= "1v1" then modeTag = modeTag .. "@" .. tierTag end
    return base, modeTag, isCarrying, carried
end

--- 房主权威刷新动态移速，并通过原版 SetMaxWalkSpeed_Int 复制 CurrentWalkSpeed 到客机（零拉扯）
local function syncDynamicSpeed(force)
    if not S.active or not isValidObj(S.exterm) or not isValidObj(S.driverPawn) then return end
    if (S.jailHandoffTicks or 0) > 0 then return end
    local targetSpd, modeTag, isCarrying, carried = computeDynamicSpeed(S.exterm, S.driverName, S.campPenaltyApplied == true)
    local prev = S.lastAppliedDynSpeed
    local modeChanged = (S.lastDynSpeedMode ~= modeTag)
    if force or modeChanged or not prev or math.abs(targetSpd - prev) > 8.0 then
        S.lastAppliedDynSpeed = targetSpd
        S.lastDynSpeedMode = modeTag
        S.controlSpeed = targetSpd
        pcall(function() S.exterm:SetMaxWalkSpeed_Int(targetSpd) end)
        -- 读回 CurrentWalkSpeed（防止 4P 倍率等造成主客偏差）
        local syncedSpd = targetSpd
        pcall(function()
            local cws = S.exterm.CurrentWalkSpeed
            if type(cws) == "number" and cws > 100.0 and cws < 1500.0 then
                syncedSpd = cws
            end
        end)
        S.controlSpeed = syncedSpd
        if not S.immobilized then
            pcall(function()
                local dcmc = S.driverPawn.CharacterMovement
                if isValidObj(dcmc) then dcmc.MaxWalkSpeed = syncedSpd end
            end)
        end
        if modeChanged then
            util.log("[DynSpeed] 模式切换 %s -> target=%.0f synced=%.0f", tostring(modeTag), targetSpd, syncedSpd)
        end
    elseif (isCarrying or S.campPenaltyApplied) and not S.immobilized then
        -- 扛人或守门惩罚期间限制驱动者不能靠按 Shift 冲刺绕过减速上限
        pcall(function()
            local dcmc = S.driverPawn.CharacterMovement
            local capSpd = S.controlSpeed or targetSpd
            if isValidObj(dcmc) and type(dcmc.MaxWalkSpeed) == "number" and dcmc.MaxWalkSpeed > (capSpd + 15.0) then
                dcmc.MaxWalkSpeed = capSpd
            end
        end)
    end
    return carried, modeTag ~= "fixed"
end

--- 1 帧原生直通入笼：在铁笼半径内直接 CaptureRaccoon + ClearCarriedRaccoon_Int，彻底取代 4 秒 AI 托管
local function tryInstantJail(autoMode)
    if not S.active or not isValidObj(S.exterm) then return false end
    local ok, reason, dist = skills.tryInstantJailCarried(S.exterm, S.driverName, config.cageJailRadius)
    if ok then
        S.lastAppliedDynSpeed = nil
        syncDynamicSpeed(true)
        util.notify("已将浣熊关入铁笼！")
        return true
    end
    if not autoMode then
        if reason == "too_far" then
            util.notify(string.format("距离铁笼 %.1f 米，请靠近铁笼再放人", (dist or 0.0) / 100.0))
        elseif reason == "no_cage" then
            util.notify("当前地图未找到铁笼，切换为 AI 入笼兜底")
            return startJailHandoff()
        end
    end
    return false
end

local driverHatResetOpts = { savedKey = "driverHatStaminaSaved", serverClear = true }

local function setDriverHatAndStaminaReset(driverPawn, driverPC, enabled)
    body.setHatAndStaminaReset(driverPawn, driverPC, enabled, S, driverHatResetOpts)
end

-- ---------------------------------------------------------------- 附身 / 解除控制

local function clearPreWaitState()
    S.preWaitActive = false
    S.preWaitPSFull = nil
    S.preWaitPC = nil
    S.preWaitPawn = nil
    S.preWaitPawnName = nil
    S.preWaitPlayerName = nil
    S.preWaitIsLocal = false
    S.preWaitSavedSpeed = nil
    S.preWaitSavedPawnResp = nil
    S.preWaitSavedMeshCollision = nil
    S.preWaitEnteredClock = nil
    S.preWaitVanNotified = false
end

local function exitPreMatchWait(forTakeover, skipWrites)
    if not S.preWaitActive then return end
    local pawn, pc, isLocal = S.preWaitPawn, S.preWaitPC, S.preWaitIsLocal
    local savedSpd, savedPawnResp = S.preWaitSavedSpeed, S.preWaitSavedPawnResp
    local savedMeshCollision = S.preWaitSavedMeshCollision
    clearPreWaitState()

    if isLocal then
        previewcam.stop(skipWrites == true)
        if skipWrites then
            -- LoadMap Pre 会先结束备战，再调用 detach；此处仍持有本机左键屏蔽。
            inputblock.reset()
        elseif not forTakeover then
            inputblock.restore()
            stealth.exit()
        end
    end
    if not skipWrites then
        if isValidObj(pawn) then
            -- 正式接管会重新备份移速、动作标志和碰撞，先恢复等待前的值。
            pcall(function() pawn:RaccoonLockInput_Int(false) end)
            pcall(function() pawn.CharacterMovement.MaxWalkSpeed = savedSpd end)
            pcall(function() pawn.CapsuleComponent:SetCollisionResponseToChannel(2, savedPawnResp) end)
            if savedMeshCollision ~= nil then
                pcall(function() pawn.Mesh:SetCollisionEnabled(savedMeshCollision) end)
            end
            setDriverActionLocked(pawn, false)
            if not forTakeover then
                setDriverHidden(pawn, nil, false)
                setDriverStimuli(pawn, true)
            end
        end
        if not forTakeover then
            coopscale.restore()
            S.bossCoopScaledFor = nil
            if not isLocal and isValidObj(pc) then
                pcall(function()
                    pc:OC_ExterminatorAlert(FText("[备战取消] 灭杀员备战已取消，已恢复自由浣熊"))
                end)
            end
        end
    end
    util.log("[PreWait] 已退出灭杀员开局等待期 (forTakeover=%s skipWrites=%s)",
        tostring(forTakeover == true), tostring(skipWrites == true))
end

local function enterPreMatchWait(targetPlayer, onlineCount)
    if S.preWaitActive or S.mapLoading or _G.DGEX_MAP_LOADING or not targetPlayer then return end
    local pawn, pc = targetPlayer.pawn, targetPlayer.pc
    if not isValidObj(pawn) or not isValidObj(pc) then return end

    local savedSpd, savedPawnResp, savedMeshCollision = 320.0, 2, nil
    pcall(function()
        local speed = pawn.CharacterMovement.MaxWalkSpeed
        if type(speed) == "number" and speed > 0 then savedSpd = speed end
    end)
    pcall(function() savedPawnResp = pawn.CapsuleComponent:GetCollisionResponseToChannel(2) or 2 end)
    pcall(function() savedMeshCollision = pawn.Mesh:GetCollisionEnabled() end)

    S.preWaitActive = true
    S.preWaitPC = pc
    S.preWaitPawn = pawn
    S.preWaitPawnName = targetPlayer.pawnFull
    S.preWaitPlayerName = targetPlayer.name
    S.preWaitIsLocal = targetPlayer.isLocal == true
    S.preWaitSavedSpeed = savedSpd
    S.preWaitSavedPawnResp = savedPawnResp
    S.preWaitSavedMeshCollision = savedMeshCollision
    S.preWaitEnteredClock = os.clock()
    S.preWaitVanNotified = false

    forceExitDriverRagdoll(pawn)
    setDriverHidden(pawn, nil, true)
    if savedMeshCollision ~= nil then
        pcall(function() pawn.Mesh:SetCollisionEnabled(0) end)
    end
    setDriverActionLocked(pawn, true)
    pcall(function() pawn:RaccoonLockInput_Int(true) end)
    setDriverStimuli(pawn, false)
    -- 仅改 Pawn 响应，保留静态地面和动态地面的原始阻挡。
    pcall(function() pawn.CapsuleComponent:SetCollisionResponseToChannel(2, 0) end)
    pcall(function() pawn.CharacterMovement.MaxWalkSpeed = 0.0 end)

    if S.preWaitIsLocal then
        if config.hideOtherRaccoonsUI ~= false then stealth.enter(S.preWaitPawnName) end
        inputblock.block()
        if config.preMatchWait and config.preMatchWait.clearBurrowPrompt ~= false then
            clearLocalPreWaitPrompts(pc, pawn)
            util.log("[PreWait] 已清理本地地洞/交互弹窗提示 (DisableInteractionTrace=true)")
        end
        previewcam.start(pc, pawn)
    else
        local ok, err = pcall(function()
            local waiting = bossfight.isHideout02Enabled(fullNameOf(pawn))
                and "等待浣熊偷取金库大熊惊动 Boss John" or "等待货车进场"
            pc:OC_ExterminatorAlert(FText("[灭杀员备战] 你已成为本局灭杀员！" .. waiting .. "（空格切镜 / 1-4战术点 / F1看键位）"))
        end)
        if not ok then
            util.log("[PreWait] 发送客机备战通知失败: %s", tostring(err))
            exitPreMatchWait(false, false)
            return
        end
    end
    if dcfallback.isEnabled() then
        S.preWaitPSFull = dcfallback.getPlayerStateFull(pc, pawn)
        S.lastKnownOnlineCount = onlineCount or dcfallback.getOnlinePlayerStateSet() or #M.listPlayers()
        onlineCount = S.lastKnownOnlineCount
    end
    util.runQuietNotify(function() coopscale.apply(onlineCount or #M.listPlayers()) end)
    util.log("[PreWait] 已进入灭杀员开局等待期: player=%s isLocal=%s savedSpd=%.1f",
        S.preWaitPlayerName, tostring(S.preWaitIsLocal), savedSpd)
end

function M.isPreWaitLocalActive()
    return S.preWaitActive == true and S.preWaitIsLocal == true
end

function M.previewNextCam()
    return M.isPreWaitLocalActive() and previewcam.nextView()
end

function M.previewSelectMode(modeArg)
    return M.isPreWaitLocalActive() and previewcam.selectMode(modeArg)
end

function M.getPreWaitStatus()
    local elapsed = S.preWaitEnteredClock and os.clock() - S.preWaitEnteredClock or 0
    return string.format("waiting=%s player=%s isLocal=%s elapsed=%.1fs vanNotified=%s %s",
        tostring(S.preWaitActive), tostring(S.preWaitPlayerName), tostring(S.preWaitIsLocal),
        elapsed, tostring(S.preWaitVanNotified), previewcam.getStatusString())
end

--- 清理控制状态并恢复玩家与灭杀员；skipWrites=true 时只清缓存，绝不触碰可能销毁的对象
function M.detach(skipWrites, disconnected)
    local hadLocalInputBlock = S.driverIsLocal == true or S.preWaitIsLocal == true
    if S.driverIsLocal then emotewheel.clearActive(skipWrites or _G.DGEX_MAP_LOADING == true) end
    local opts
    if type(disconnected) == "table" then
        opts, disconnected = disconnected, false
    end
    local isBossRelay = opts and opts.isBossRelay == true
    if not isBossRelay then balance.reset() end
    if not skipWrites and not isBossRelay then pcall(tactical.onDetach) end
    S.lastAIGuardLogClock = nil
    S.prevDriverLoc, S.prevDriverClock = nil, nil
    S.remoteSpawnTarget = nil
    S.remoteExtermStandLoc = nil
    local aiResumed = false
    if S.preWaitActive then
        exitPreMatchWait(false, skipWrites == true or _G.DGEX_MAP_LOADING == true)
        S.autoAssignedThisMap = true
    end
    if hadLocalInputBlock then
        if skipWrites then
            inputblock.reset()
        else
            inputblock.restore()
        end
    end
    if not skipWrites then
        if not _G.DGEX_MAP_LOADING then
            body.setDriverMeshFootstepMuted(S.driverPawn, false, S)
        end
        if S.attached then
            leaveAttachMode(S.exterm)
        end
        muteExtermCollision(S.exterm, false)
        setPawnCollisionIgnore(S.driverPawn, S.exterm, false)

        if isValidObj(S.driverPawn) then
            setDriverHatAndStaminaReset(S.driverPawn, S.driverPC, false)
            setDriverActionLocked(S.driverPawn, false)
            setDriverCapsuleMatched(S.driverPawn, S.exterm, false)
            setDriverGhostPhysics(S.driverPawn, S.driverName, false)
            setDriverClimbDisabled(S.driverPawn, false)
            setDriverHidden(S.driverPawn, S.exterm, false)
            setDriverStimuli(S.driverPawn, true)
            if S.driverSavedSpeed and S.driverSavedSpeed > 0 then
                pcall(function()
                    local cmc = S.driverPawn.CharacterMovement
                    if isValidObj(cmc) then cmc.MaxWalkSpeed = S.driverSavedSpeed end
                end)
            end
            if type(S.driverSavedJumpMaxCount) == "number" then
                pcall(function() S.driverPawn.JumpMaxCount = S.driverSavedJumpMaxCount end)
            end
            if S.driverIsLocal then
                pcall(function() body.restoreCameraCenterLock(S.driverPawn, S.driverPawn.SpringArm, S) end)
                pcall(function()
                    if type(S.driverSavedCamDist) == "number" then
                        S.driverPawn.CameraDistance = S.driverSavedCamDist
                    end
                    if S.driverSavedCamOffset then
                        pcall(function() S.driverPawn.CameraOffset = S.driverSavedCamOffset end)
                    end
                    local arm = S.driverPawn.SpringArm
                    if isValidObj(arm) then
                        if S.driverSavedArmLen then
                            arm.TargetArmLength = S.driverSavedArmLen
                        end
                        if S.driverSavedCamRel and isValidObj(S.driverCam) then
                            pcall(function() S.driverCam:K2_SetRelativeLocation(S.driverSavedCamRel, false, {}, true) end)
                        end
                        if S.driverSavedTargetOffset then
                            arm.TargetOffset = S.driverSavedTargetOffset
                        end
                        if S.driverSavedDoColTest ~= nil then
                            arm.bDoCollisionTest = S.driverSavedDoColTest
                        end
                        if S.driverSavedProbeSize ~= nil then
                            arm.ProbeSize = S.driverSavedProbeSize
                        end
                    end
                end)
            end
        end
        if (disconnected or (S.driverIsLocal and isValidObj(S.driverPawn)))
            and type(S.driverCamProbeCh) == "number" and type(S.extermSavedCamComps) == "table" then
            restoreExtermCamProbeIgnore(S.driverCamProbeCh, S.extermSavedCamComps)
        end

        if isValidObj(S.exterm) then
            if S.extermSavedSpeed and S.extermSavedSpeed > 0 then
                pcall(function()
                    local cmc = S.exterm.CharacterMovement
                    if isValidObj(cmc) then cmc.MaxWalkSpeed = S.extermSavedSpeed end
                end)
            end
            pcall(function()
                if S.extermSavedNetUpdateFreq ~= nil then
                    S.exterm.NetUpdateFrequency = S.extermSavedNetUpdateFreq
                end
                if S.extermSavedMinNetUpdateFreq ~= nil then
                    S.exterm.MinNetUpdateFrequency = S.extermSavedMinNetUpdateFreq
                end
            end)
            local ctrl = S.extermController
            if not isValidObj(ctrl) then
                pcall(function() ctrl = S.exterm:GetController() end)
            end
            local bossDefeated = isBossRelay or (S.isBossMap and bossfight.shouldFreezeOnDefeat(S.exterm))
            if disconnected and not bossDefeated then
                local exterm, savedSpd = S.exterm, S.extermSavedSpeed
                pcall(function() exterm:SetReplicateMovement(true) end)
                setExtermSmoothSyncEnabled(exterm, true)
                pcall(function()
                    local cmc = exterm.CharacterMovement
                    if isValidObj(cmc) then
                        cmc.GravityScale = S.extermSavedGravityScale or 1.0
                        cmc:SetComponentTickEnabled(true)
                        cmc:SetMovementMode(1, 0)
                        if savedSpd and savedSpd > 0 then cmc.MaxWalkSpeed = savedSpd end
                    end
                end)
                if savedSpd and savedSpd > 0 then
                    pcall(function() exterm:SetMaxWalkSpeed_Int(savedSpd) end)
                end
            end
            if not bossDefeated then resumeExtermAI(ctrl, S.exterm) end
            if disconnected and not bossDefeated and isValidObj(ctrl) then
                pcall(function() ctrl:ClearTargetActor_Int(true) end)
                pcall(function()
                    local perc = ctrl.AIPerception or ctrl.PerceptionComponent
                    if isValidObj(perc) then perc:Activate(true) end
                end)
                pcall(function()
                    local brain = ctrl.BrainComponent
                    if not isValidObj(brain) then return end
                    aiResumed = pcall(function() brain:ResumeLogic("ExtermDisconnected") end)
                    if not aiResumed then aiResumed = pcall(function() brain:RestartLogic() end) end
                    pcall(function()
                        if type(brain.IsRunning) == "function" then
                            if not brain:IsRunning() then brain:RestartLogic() end
                            aiResumed = brain:IsRunning() == true
                        end
                    end)
                end)
            end
        elseif not isBossRelay and isValidObj(S.extermController) then
            resumeExtermAI(S.extermController, S.exterm)
        end
    end

    if not skipWrites and not _G.DGEX_MAP_LOADING then
        if isValidObj(S.exterm) and S.flashlightHidden then
            skills.setFlashlightDesired(S.exterm, false)
            skills.applyFlashlightVisual(S.exterm, false)
            skills.broadcastFlashlightState(S.exterm, false)
        end
        skills.restoreStealthFootstepState(S.exterm)
    end

    if skipWrites then
        coopscale.reset()
        anticamp.reset()
        alerts.reset()
        huntfeel.reset()
    else
        huntfeel.stopHost()
        if not isBossRelay then
            coopscale.restore()
            coopscale.resetMatchEnd()
        end
        anticamp.endSession()
        alerts.clearHostContext()
        if S.driverIsLocal then
            alerts.clearLocalContext()
        end
    end
    S.campPenaltyApplied = false

    if S.driverIsLocal then
        if skipWrites then
            stealth.reset()
        else
            stealth.exit()
        end
    end

    local wasActive = S.active
    local prevName = S.driverDisplayName
    if disconnected then netbridge.resetHost() end
    if not disconnected and not isBossRelay then telemetry.resetActive() end

    S.active = false
    S.driverPSFull = nil
    S.lastKnownOnlineCount = nil
    S.disconnectCheckSoon = false
    S.attached = false
    S.driverIsLocal = false
    S.driverPC = nil
    S.driverPawn = nil
    S.driverName = nil
    S.driverDisplayName = nil
    S.savedAnimTickOpt = nil
    S.driverSavedSpeed = nil
    S.driverSavedArmLen = nil
    body.restoreCameraCenterLock(nil, nil, S)
    S.driverTargetSocketX = nil
    S.driverCam = nil
    S.driverSavedCamRel = nil
    S.driverTargetCamRel = nil
    S.driverSavedTargetOffset = nil
    S.driverSavedCapProfile = nil
    S.driverSavedCapOverlap = nil
    S.driverSavedMeshCollision = nil
    S.driverSavedMeshOverlap = nil
    S.driverSavedExtraComps = nil
    S.driverSavedClimbSpeed = nil
    S.driverSavedClimbSprintBoost = nil
    S.driverSavedClimbBools = nil
    S.driverSavedActionBools = nil
    S.driverLockedActionTargets = nil
    S.driverTargetArmLen = nil
    S.driverTargetCamOffset = nil
    S.driverSavedCamDist = nil
    S.driverTargetCamDist = nil
    S.driverSavedCamOffset = nil
    S.driverSavedDoColTest = nil
    S.driverSavedProbeSize = nil
    S.driverCamProbeCh = nil
    S.extermSavedCamComps = nil
    S.driverHatStaminaSaved = nil
    S.driverSavedCanBeDamaged = nil
    S.driverSavedPreventWallclimb = nil
    S.driverSavedJumpMaxCount = nil
    S.driverSavedCapRadius = nil
    S.driverSavedCapHalfHeight = nil
    S.driverTargetCapRadius = nil
    S.driverTargetCapHalfHeight = nil
    S.driverSavedStepHeight = nil
    S.driverSavedCrouchedHalfHeight = nil
    S.driverSavedCanCrouch = nil
    S.driverTimelines = nil
    S.controlSpeed = config.controlSpeed
    S.lastAppliedDynSpeed = nil
    S.lastDynSpeedMode = nil
    S.immobilized = false
    S.immobilizedReason = nil
    S.jailHandoffTicks = 0
    S.jailHandoffElapsed = 0
    S.emoteWindowTicks = 0
    S.emoteMenuTicks = 0

    S.exterm = nil
    S.extermName = nil
    S.extermController = nil
    S.isBossMap = nil
    S.bossRelayTarget, S.bossRelayReadyAt, S.bossRelayPlayer = nil, nil, nil
    S.extermSavedSpeed = nil
    S.extermSavedDebugNoAggro = nil
    S.extermSavedCapCollision = nil
    S.extermSavedCapOverlap = nil
    S.extermSavedMeshCollision = nil
    S.extermSavedMeshOverlap = nil
    S.extermSavedOverlapComps = nil
    S.extermSavedNetUpdateFreq = nil
    S.extermSavedMinNetUpdateFreq = nil
    S.extermSavedGravityScale = nil
    S.extermSavedNetSmoothMode = nil
    S.extermSavedOrientRot = nil
    S.extermSavedUseCtrlDesiredRot = nil
    S.extermSavedUseCtrlRotYaw = nil
    S.kickWindowTicks = 0
    S.attackWindowTicks = 0
    S.kickComboCount = 0
    S.kickComboLastClock = -100.0
    S.kickCooldownUntilClock = 0.0
    S.lastSyncedPos = nil
    S.clientReadyReceived = false
    S.smoothVx = 0.0
    S.smoothVy = 0.0
    S.syncMovingLatch = false
    S.fallTicks = 0
    S.enemyAttachTick = -1
    S.enemyAttachVal = false
    S.zOffset = config.defaultZOffset
    S.currentYaw = 0.0
    S.flashlightHidden = false
    S.holdingItem = false
    S.throwConsumed = false
    S.lastSkillClock = -100.0
    S.skillLastClocks = {}
    S.prevCrouched = false
    S.prevMontagePlaying = false
    S.prevCarryHintActive = false
    S.prevHandHintActive = false
    hints.reset()

    if wasActive and not skipWrites and not disconnected and not isBossRelay then
        util.notify(string.format("已退出灭杀员控制，%s 已恢复普通浣熊", prevName or "玩家"))
    end
    if disconnected then return aiResumed end
end

function M.cyclePlayer()
    local players = M.listPlayers()
    if #players == 0 then
        util.notify("当前局里没有可用的浣熊玩家")
        return
    end
    S.selectedPlayerIdx = (S.selectedPlayerIdx % #players) + 1
    local p = players[S.selectedPlayerIdx]
    util.notify(string.format("已选中玩家 [%d/%d]: %s", S.selectedPlayerIdx, #players, p.name))
end

function M.listPlayersToLog()
    local players = M.listPlayers()
    if #players == 0 then
        util.notify("当前没有可用的玩家（需进入游戏局内）")
        return
    end
    util.log("当前玩家列表 (%d):", #players)
    for i, p in ipairs(players) do
        local mark = (i == S.selectedPlayerIdx) and " <== 当前选中" or ""
        util.log("  [%d] %s | pawn=%s%s", i, p.name, p.pawnFull, mark)
    end
    local cur = players[math.min(S.selectedPlayerIdx, #players)]
    util.notify(string.format("共 %d 位玩家，当前选中: %s（详情见 UE4SS.log）", #players, cur.name))
end

function M.cycleExterminator()
    if S.active and isBossControlFrozen(S.exterm) then return end
    local exterms = M.listExterminators()
    if #exterms == 0 then
        util.notify("当前地图里没有灭杀员（BP_Exterminator_C）")
        return
    end
    S.selectedExtermIdx = (S.selectedExtermIdx % #exterms) + 1
    local ex = exterms[S.selectedExtermIdx]
    util.notify(string.format("已选中灭杀员 [%d/%d]: %s", S.selectedExtermIdx, #exterms, util.shortName(ex.full)))

    if S.active and isValidObj(S.driverPawn) then
        if bossfight.isHideout1BEnabled(ex.full)
            and (bossfight.isBossDefeated(ex.actor) or not bossfight.isBossFightActive(ex.actor)) then
            util.notify("所选 Boss 当前无法接管")
            return
        end
        -- 运行中切换灭杀员：先释放旧的，再重新绑定新的
        local savedIdx = S.selectedPlayerIdx
        M.detach(false)
        S.selectedPlayerIdx = savedIdx
        M.toggleControl()
    end
end

function M.toggleMode()
    if S.active and isBossControlFrozen(S.exterm) then return end
    S.mode = (S.mode == "attach") and "hybrid" or "attach"
    if S.active and isValidObj(S.driverPawn) and isValidObj(S.exterm) then
        if S.mode == "attach" then
            enterAttachMode(S.driverPawn, S.exterm, S.zOffset)
        else
            leaveAttachMode(S.exterm)
            pcall(function() S.exterm:SetReplicateMovement(true) end)
            pcall(function() S.exterm.bAlwaysRelevant = true end)
        end
    end
    util.notify(string.format("灭杀员同步模式已切换为: %s",
        S.mode == "attach" and "attach（原生父子绑定）" or "hybrid（独立位置+速度网络同步）"))
end

local rngSeeded = false
local function drawUniformPlayerIdx(count)
    if type(count) ~= "number" or count <= 1 then return 1 end
    if config.uniformRandomSelection ~= false then
        if not rngSeeded then
            rngSeeded = true
            local s1 = os.time()
            local s2 = math.floor((os.clock() or 0) * 1000000) + count * 7919
            local ok2 = pcall(math.randomseed, s1, s2)
            if not ok2 then
                pcall(math.randomseed, s1 + s2)
            end
            for _ = 1, 5 do math.random() end
        end
        return math.random(1, count)
    end
    math.randomseed(os.time() + (S.idleTickCount or 0) * 97 + count * 13)
    for _ = 1, 3 do math.random() end
    return math.random(1, count)
end

local function isExtermLeavingVan(exterm)
    local leaving = false
    pcall(function()
        local mesh = exterm.Mesh
        if not isValidObj(mesh) then return end
        local anim = mesh:GetAnimInstance()
        if not isValidObj(anim) then return end
        local m = anim:GetCurrentActiveMontage()
        if isValidObj(m) then
            local mName = string.lower(fullNameOf(m) or "")
            if mName:find("leavesvan", 1, true) then
                leaving = true
            end
        end
    end)
    return leaving
end

local function canTakeOverBossMap(mapName, exterm)
    if lobbyflow.shouldFallbackVanillaOnBossMap(mapName) then
        util.notify("当前为 Boss 关卡，已自动切换为原版合作模式！")
        return false
    end
    if not bossfight.isBossMapEnabled(mapName) then return true end
    if S.roundMode == "normal" then
        util.notify("当前已选择原版合作模式")
        return false
    end
    if not exterm and bossfight.isHideout1BEnabled(mapName) then return true end
    if not bossfight.isBossFightActive(exterm, getActiveWorldGameState(true))
        or bossfight.isBossDefeated(exterm) then
        util.notify(bossfight.isHideout1BMap(mapName) and "请等待 Boss 战斗开启"
            or "请等待浣熊偷取金库大熊惊动 Boss John")
        return false
    end
    return true
end

local function takeoverPlayer(targetPlayer, targetExterm, opts)
    local preserveSession = opts and opts.preserveSession == true
    if compatcheck.isDegraded() then return end
    local driverPawn = targetPlayer.pawn
    local exterm = targetExterm.actor
    local extermName = fullNameOf(exterm)
    if not canTakeOverBossMap(extermName, exterm) then return end
    S.isBossMap = bossfight.isBossMapEnabled(extermName)
    if bossfight.isHideout1BEnabled(extermName) then
        bossfight.configureHideout1BClosets(extermName)
    end
    local extermCtrl = nil
    pcall(function() extermCtrl = exterm:GetController() end)

    local driverIsLocal = false
    pcall(function() driverIsLocal = targetPlayer.pc:IsLocalPlayerController() == true end)

    -- 记录原速与胶囊体高度差
    local driverSavedSpeed = nil
    pcall(function()
        local cmc = driverPawn.CharacterMovement
        if isValidObj(cmc) and type(cmc.MaxWalkSpeed) == "number" then
            driverSavedSpeed = cmc.MaxWalkSpeed
        end
    end)

    local driverSavedJumpMaxCount = nil
    pcall(function()
        if type(driverPawn.JumpMaxCount) == "number" then
            driverSavedJumpMaxCount = driverPawn.JumpMaxCount
        end
    end)

    local extermSavedSpeed = nil
    pcall(function()
        local cmc = exterm.CharacterMovement
        if isValidObj(cmc) and type(cmc.MaxWalkSpeed) == "number" then
            extermSavedSpeed = cmc.MaxWalkSpeed
        end
    end)

    local savedDebugNoAggro = nil
    if isValidObj(extermCtrl) then
        pcall(function() savedDebugNoAggro = extermCtrl.DebugNoAggro end)
    end

    local driverName = fullNameOf(driverPawn)
    S.extermSavedCapCollision = nil
    S.extermSavedCapOverlap = nil
    S.extermSavedMeshCollision = nil
    S.extermSavedMeshOverlap = nil
    S.extermSavedOverlapComps = nil
    S.extermSavedNetUpdateFreq = nil
    S.extermSavedMinNetUpdateFreq = nil
    S.extermSavedGravityScale = nil
    S.extermSavedNetSmoothMode = nil
    S.extermSavedOrientRot = nil
    S.extermSavedUseCtrlDesiredRot = nil
    S.extermSavedUseCtrlRotYaw = nil
    S.kickWindowTicks = 0
    S.attackWindowTicks = 0
    S.kickComboCount = 0
    S.kickComboLastClock = -100.0
    S.kickCooldownUntilClock = 0.0
    S.lastSyncedPos = nil
    S.prevDriverLoc, S.prevDriverClock = nil, nil
    S.smoothVx = 0.0
    S.smoothVy = 0.0
    S.syncMovingLatch = false
    S.fallTicks = 0
    S.enemyAttachTick = -1
    S.enemyAttachVal = false
    S.driverSavedCapProfile = nil
    S.driverSavedCapOverlap = nil
    S.driverSavedMeshCollision = nil
    S.driverSavedMeshOverlap = nil
    S.driverSavedExtraComps = nil
    S.driverSavedClimbSpeed = nil
    S.driverSavedClimbSprintBoost = nil
    S.driverSavedClimbBools = nil
    S.driverSavedActionBools = nil
    S.driverSavedCanBeDamaged = nil
    S.driverSavedPreventWallclimb = nil
    S.driverSavedJumpMaxCount = nil
    S.driverSavedCapRadius = nil
    S.driverSavedCapHalfHeight = nil
    S.driverTargetCapRadius = nil
    S.driverTargetCapHalfHeight = nil
    S.driverSavedStepHeight = nil
    S.driverIsLocal = driverIsLocal
    S.driverDisplayName = targetPlayer.name
    S.clientReadyReceived = false
    S.remoteSpawnTarget = nil
    S.remoteExtermStandLoc = nil

    -- 接管前必须先强制退出布娃娃物理！否则若玩家恰处于被击倒布娃娃状态，随后禁用 Mesh 碰撞会让 Pelvis 在 Chaos 中飞天，
    -- BP_Raccoon::ReceiveTick 的 Server_RagdollPelvis 会把角色连同挂载的灭杀员一起瞬移到几百米高空！
    forceExitDriverRagdoll(driverPawn)

    -- 仅本机房主立即放大胶囊体；远程客机必须等客机端发来 clientReady 握手后再同步放大，
    -- 否则服务器放大为 134.4 而客机本地仍为 24.0 会导致 UE5 ClientAdjustPosition 把客机死死卡在地底/半空！
    local matchedCap, addedHalfH = false, 0.0
    if driverIsLocal then
        matchedCap, addedHalfH = setDriverCapsuleMatched(driverPawn, exterm, true)
    else
        util.log("远程客机接管：暂保持客机原胶囊体待 clientReady 握手，防地底/半空卡死")
    end

    local zOffset = config.defaultZOffset
    if config.useCapsuleZOffset then
        local dh = getCapsuleHalfHeight(driverPawn)
        local eh = getCapsuleHalfHeight(exterm)
        if dh and eh then
            zOffset = eh - dh
            util.log("胶囊体高度补偿: driverHalf=%.1f extermHalf=%.1f zOffset=%.1f matched=%s",
                dh, eh, zOffset, tostring(matchedCap))
        elseif matchedCap then
            zOffset = 0.0
        end
    end

    balance.setContext(driverPawn, exterm)
    local controlSpeed, initModeTag = computeDynamicSpeed(exterm, driverName, false)
    if not (config.dynamicSpeed and config.dynamicSpeed.enabled ~= false) then
        if extermSavedSpeed and extermSavedSpeed > controlSpeed then
            controlSpeed = extermSavedSpeed
        end
    end

    -- 暂停灭杀员 AI 逻辑；把操纵者玩家传到灭杀员位置并隐藏其浣熊模型
    S.lastAIGuardLogClock = nil
    pauseExtermAI(exterm, extermCtrl)
    pcall(function() exterm:SetMaxWalkSpeed_Int(controlSpeed) end)
    pcall(function()
        local cws = exterm.CurrentWalkSpeed
        if type(cws) == "number" and cws > 100.0 and cws < 1500.0 then
            controlSpeed = cws
        end
    end)
    pcall(function()
        local cmc = exterm.CharacterMovement
        if isValidObj(cmc) then cmc.MaxWalkSpeed = controlSpeed end
    end)
    S.lastAppliedDynSpeed = controlSpeed
    S.lastDynSpeedMode = initModeTag or "chase"
    util.log("[DynSpeed] 接管初始移速=%.0f (%s)", controlSpeed, tostring(S.lastDynSpeedMode))

    local startYaw = 0.0
    pcall(function()
        local exLoc = exterm:K2_GetActorLocation()
        local exRot = exterm:K2_GetActorRotation()
        startYaw = exRot and exRot.Yaw or 0.0
        local targetPos = { X = exLoc.X, Y = exLoc.Y, Z = exLoc.Z - zOffset + 8.0 }
        if not driverIsLocal and config.reliableClientCapLift ~= false then
            S.remoteExtermStandLoc = { X = exLoc.X, Y = exLoc.Y, Z = exLoc.Z }
        end
        if not driverIsLocal and config.syncRemoteSpawnToExterm ~= false then
            S.remoteSpawnTarget = { X = targetPos.X, Y = targetPos.Y, Z = targetPos.Z }
            local warpOk, warpErr = pcall(function()
                driverPawn["Warp Raccoon to Position Int"](driverPawn, targetPos)
            end)
            pcall(function() driverPawn:K2_SetActorLocation(targetPos, false, {}, true) end)
            pcall(function() driverPawn.SmoothSync:clearBuffer() end)
            pcall(function() driverPawn.SmoothSync:Teleport() end)
            if warpOk then
                util.log("[RemoteSpawn] 已向客机 [%s] 发送原生位置传送至灭杀员进场点 (%.1f, %.1f, %.1f)",
                    tostring(S.driverDisplayName), targetPos.X, targetPos.Y, targetPos.Z)
            else
                util.log("[RemoteSpawn] 客机 [%s] 原生位置传送调用失败，已尝试服务器端兜底：%s",
                    tostring(S.driverDisplayName), tostring(warpErr))
            end
        else
            driverPawn:K2_SetActorLocation(targetPos, false, {}, true)
            if driverIsLocal then
                driverPawn:K2_SetActorRotation({ Pitch = 0.0, Yaw = startYaw, Roll = 0.0 }, false)
            end
        end
    end)
    setDriverHidden(driverPawn, exterm, true)
    body.setDriverMeshFootstepMuted(driverPawn, true, S)
    setDriverStimuli(driverPawn, false)
    pcall(function()
        local cmc = driverPawn.CharacterMovement
        if isValidObj(cmc) then
            cmc.MaxWalkSpeed = controlSpeed
            pcall(function() cmc:SetMovementMode(1, 0) end)
        end
    end)

    S.controlSpeed = controlSpeed
    S.immobilized = false
    S.immobilizedReason = nil
    S.jailHandoffTicks = 0
    S.jailHandoffElapsed = 0
    S.emoteWindowTicks = 0
    S.emoteMenuTicks = 0
    S.attached = false

    setDriverClimbDisabled(driverPawn, true)
    setDriverActionLocked(driverPawn, true)
    setDriverHatAndStaminaReset(driverPawn, targetPlayer.pc, true)
    if S.driverIsLocal then
        inputblock.block()
    end
    setDriverGhostPhysics(driverPawn, driverName, true)
    setPawnCollisionIgnore(driverPawn, exterm, true)
    muteExtermCollision(exterm, true)
    pcall(function()
        if type(exterm.NetUpdateFrequency) == "number" then
            S.extermSavedNetUpdateFreq = exterm.NetUpdateFrequency
            exterm.NetUpdateFrequency = 60.0
        end
        if type(exterm.MinNetUpdateFrequency) == "number" then
            S.extermSavedMinNetUpdateFreq = exterm.MinNetUpdateFrequency
            exterm.MinNetUpdateFrequency = 30.0
        end
    end)
    if S.mode == "attach" then
        enterAttachMode(driverPawn, exterm, zOffset)
    else
        leaveAttachMode(exterm)
        pcall(function() exterm:SetReplicateMovement(true) end)
        pcall(function() exterm.bAlwaysRelevant = true end)
        pcall(function()
            local dLoc = driverPawn:K2_GetActorLocation()
            local dRot = driverPawn:K2_GetActorRotation()
            exterm:K2_SetActorLocation({ X = dLoc.X, Y = dLoc.Y, Z = dLoc.Z + zOffset }, false, {}, true)
            exterm:K2_SetActorRotation({ Pitch = 0.0, Yaw = dRot.Yaw, Roll = 0.0 }, false)
        end)
    end

    local savedArmLen = nil
    local savedTargetOffset = nil
    S.driverTargetArmLen = nil
    S.driverTargetCamOffset = nil
    S.driverSavedCamDist = nil
    S.driverTargetCamDist = nil
    S.driverSavedCamOffset = nil
    S.driverSavedDoColTest = nil
    S.driverSavedProbeSize = nil
    S.driverCamProbeCh = nil
    S.extermSavedCamComps = nil
    if driverIsLocal then
        pcall(function()
            local targetCamDist = config.cameraArmLength or 400.0
            S.driverTargetCamDist = targetCamDist
            if type(driverPawn.CameraDistance) == "number" then
                S.driverSavedCamDist = driverPawn.CameraDistance
                driverPawn.CameraDistance = targetCamDist
            end
            pcall(function()
                local co = driverPawn.CameraOffset
                if co then
                    S.driverSavedCamOffset = { X = co.X or 0.0, Y = co.Y or 0.0, Z = co.Z or 60.0 }
                    driverPawn.CameraOffset = { X = 0.0, Y = 0.0, Z = 60.0 }
                end
            end)
            local arm = driverPawn.SpringArm
            if isValidObj(arm) then
                if config.lockCameraCenter ~= false then
                    body.applyCameraCenterLock(driverPawn, arm, S)
                else
                    pcall(function() arm:K2_SetRelativeLocation({ X = 0.0, Y = 0.0, Z = 0.0 }, false, {}, true) end)
                end
                savedArmLen = arm.TargetArmLength
                arm.TargetArmLength = targetCamDist
                local off = arm.TargetOffset
                if off then
                    savedTargetOffset = { X = off.X, Y = off.Y, Z = off.Z }
                    -- 枢轴控制在灭杀员肩部高度（~200cm），配合原生 CameraDistance=400cm 既拉远又不穿墙/卡房顶
                    local effectiveCamZ = math.max(35.0, math.min(70.0, (config.cameraOffsetZ or 155.0) - (addedHalfH or 0.0)))
                    local targetOff = {
                        X = config.lockCameraCenter ~= false and 0.0 or off.X,
                        Y = config.lockCameraCenter ~= false and 0.0 or off.Y,
                        Z = off.Z + effectiveCamZ,
                    }
                    arm.TargetOffset = targetOff
                    S.driverTargetCamOffset = targetOff
                end
                -- 强制启用弹簧臂墙体/天花板防穿墙碰撞检测，绝不后移子摄像机绕过碰撞探针
                if type(arm.bDoCollisionTest) == "boolean" then
                    S.driverSavedDoColTest = arm.bDoCollisionTest
                    arm.bDoCollisionTest = true
                end
                if type(arm.ProbeSize) == "number" then
                    S.driverSavedProbeSize = arm.ProbeSize
                    arm.ProbeSize = math.max(arm.ProbeSize, config.cameraProbeSize or 20.0)
                end
                local probeCh = nil
                pcall(function()
                    if type(arm.ProbeChannel) == "number" then probeCh = arm.ProbeChannel end
                end)
                if type(probeCh) == "number" then
                    S.driverCamProbeCh = probeCh
                    S.extermSavedCamComps = {}
                    applyExtermCamProbeIgnore(exterm, probeCh, S.extermSavedCamComps)
                end
                util.log("灭杀员相机就绪: CameraDistance=%.1f TargetOffset.Z=+%.1f bDoCollisionTest=true ProbeSize=%.1f ProbeCh=%s ignoredComps=%d",
                    targetCamDist,
                    (S.driverTargetCamOffset and savedTargetOffset) and (S.driverTargetCamOffset.Z - savedTargetOffset.Z) or 0.0,
                    tonumber(arm.ProbeSize) or 0.0, tostring(probeCh),
                    S.extermSavedCamComps and #S.extermSavedCamComps or 0)
            end
        end)
    end

    S.driverPC = targetPlayer.pc
    S.driverPawn = driverPawn
    if S.driverIsLocal and config.preMatchWait and config.preMatchWait.clearBurrowPrompt ~= false then
        clearLocalPreWaitPrompts(S.driverPC, S.driverPawn)
    end
    S.driverName = driverName
    S.driverSavedSpeed = driverSavedSpeed
    S.driverSavedArmLen = savedArmLen
    S.driverSavedTargetOffset = savedTargetOffset
    S.driverSavedJumpMaxCount = driverSavedJumpMaxCount

    S.exterm = exterm
    S.extermName = fullNameOf(exterm)
    S.extermController = extermCtrl
    S.extermSavedSpeed = extermSavedSpeed
    S.extermSavedDebugNoAggro = savedDebugNoAggro
    S.zOffset = zOffset
    S.currentYaw = startYaw
    S.tickCount = 0
    S.attackWindowTicks = 0
    S.resumeAtTick = 0
    S.flashlightHidden = false
    S.holdingItem = false
    S.throwConsumed = false
    S.lastSkillClock = -100.0
    S.skillLastClocks = {}
    S.prevCrouched = false
    S.prevMontagePlaying = false
    S.active = true

    if driverIsLocal and (config.hideOtherRaccoonsUI ~= false or config.suppressLastRaccoonAlertForExterm ~= false) then
        stealth.enter(driverName)
    end
    alerts.setHostContext(targetPlayer.pc, driverPawn, exterm, extermCtrl, driverIsLocal)
    if driverIsLocal then emotewheel.setActive(driverPawn, function(idx) M.skillEmote(idx) end) end
    huntfeel.startHost(exterm, extermCtrl, driverPawn, driverName, driverIsLocal)

    local allPlayers = M.listPlayers()
    if dcfallback.isEnabled() then
        S.driverPSFull = dcfallback.getPlayerStateFull(S.driverPC, S.driverPawn)
        S.lastKnownOnlineCount = dcfallback.getOnlinePlayerStateSet() or #allPlayers
    end
    if not preserveSession then
        coopscale.resetMatchEnd()
        coopscale.apply(S.lastKnownOnlineCount or #allPlayers)
        if telemetry.isEnabled() then
            telemetry.startMatch({
                map = driverName or fullNameOf(exterm),
                mode = S.roundMode or "manual",
                totalPlayers = S.lastKnownOnlineCount or #allPlayers,
                driverIsLocal = driverIsLocal == true,
                extermName = targetPlayer.name,
                mapEnteredClock = S.mapEnteredClock,
            })
        end
    end

    balance.logStatus()
    skills.installFlashlightHooks()
    skills.setFlashlightDesired(exterm, false)
    skills.probeOnce(exterm)
    S.prevCarryHintActive = false
    S.prevHandHintActive = false

    local takeoverMsg = string.format("已将 [%s] 接管为灭杀员 (%s)！按 P 恢复",
        targetPlayer.name, util.shortName(S.extermName or "Exterminator"))
    if preserveSession then
        util.log("%s", takeoverMsg)
    elseif driverIsLocal and config.contextualHints ~= false then
        util.log("%s", takeoverMsg)
        hints.onTakeoverStart(false)
    else
        util.notify(takeoverMsg)
    end
    if S.isBossMap then
        bossfight.onTakeover(exterm, math.max(1, (S.lastKnownOnlineCount or #allPlayers) - 1),
            getActiveWorldGameState(true), targetPlayer.pc, driverIsLocal, preserveSession)
    end
end

function M.toggleControl()
    if S.mapLoading or _G.DGEX_MAP_LOADING then
        util.notify("正在换图，请稍后再试")
        return
    end

    if S.active then
        if isBossControlFrozen(S.exterm) then
            util.notify(S.bossRelayTarget and "副 Boss Joe 正在破门出击..."
                or string.format("Boss %s 已被击败，等待浣熊撤离...", bossfight.getBossLabel(S.exterm)))
            return
        end
        M.detach(false)
        return
    end
    if not canTakeOverBossMap(lobbyflow.getCurrentWorldMapName()) then return end

    local players = M.listPlayers()
    if #players == 0 then
        util.notify("未找到浣熊玩家，请先进入任务地图")
        return
    end

    local hostOk, hostReason = isHostAuthority(players[1].pawn)
    if not hostOk then
        util.notify(string.format("接管失败：%s（需要房主或单机）", hostReason))
        return
    end

    if S.selectedPlayerIdx > #players or S.selectedPlayerIdx < 1 then
        S.selectedPlayerIdx = 1
    end
    local targetPlayer = players[S.selectedPlayerIdx]

    if S.preWaitActive then
        exitPreMatchWait(false, false)
        S.autoAssignedThisMap = true
    end

    local exterms = M.listExterminators()
    if #exterms == 0 then
        util.notify("未找到灭杀员（BP_Exterminator_C），请进入有灭杀员的任务图")
        return
    end

    local chosenIdx = S.selectedExtermIdx
    if chosenIdx < 1 or chosenIdx > #exterms then
        chosenIdx = 1
        local bestDist = 1e12
        for i, e in ipairs(exterms) do
            local d = distanceBetween(targetPlayer.pawn, e.actor)
            if d < bestDist then
                bestDist = d
                chosenIdx = i
            end
        end
        S.selectedExtermIdx = chosenIdx
    end

    takeoverPlayer(targetPlayer, exterms[chosenIdx])
end

function M.randomTakeover()
    if S.mapLoading or _G.DGEX_MAP_LOADING then return end
    if not canTakeOverBossMap(lobbyflow.getCurrentWorldMapName(), S.exterm) then return end
    if S.preWaitActive then
        exitPreMatchWait(false, false)
        S.autoAssignedThisMap = true
    end
    if S.active then M.detach(false) end

    local players = M.listPlayers()
    if #players == 0 then
        util.notify("未找到浣熊玩家，请先进入任务地图")
        return
    end
    local hostOk, hostReason = isHostAuthority(players[1].pawn)
    if not hostOk then
        util.notify(string.format("随机抽取失败：%s（仅房主可用）", hostReason))
        return
    end
    local exterms = M.listExterminators()
    if #exterms == 0 then
        util.notify("当前地图里没有灭杀员（BP_Exterminator_C）")
        return
    end

    local idx = drawUniformPlayerIdx(#players)
    S.selectedPlayerIdx = idx
    S.selectedExtermIdx = 1
    S.autoAssignedThisMap = true
    util.notify(string.format("随机抽取灭杀员玩家: [%s] (%d/%d)", players[idx].name, idx, #players))
    takeoverPlayer(players[idx], exterms[1])
end

function M.getCompatCheckScope(pc)
    if S.mapLoading or _G.DGEX_MAP_LOADING then return nil end
    pc = pc or util.findLocalPC()
    if not isValidObj(pc) then return nil end

    local ok, mapName, hasPawn = pcall(function()
        local world = pc:GetWorld()
        if not isValidObj(world) or not isValidObj(world.GameState) then return nil end
        return fullNameOf(world), isValidObj(pc.Pawn)
    end)
    if not ok or not mapName then return nil end

    if lobbyflow.isMissionMapName(mapName) then
        if hasPawn and not lobbyflow.shouldFallbackVanillaOnBossMap(mapName) then
            if compatcheck.isMissionReady() then return "all" end
            S.compatMissionWaitSince = S.compatMissionWaitSince or os.clock()
            if os.clock() - S.compatMissionWaitSince >= 3.5 then return "all" end
        end
        return "always"
    end
    if lobbyflow.isLobbyMapName(mapName) then return "always" end
    return nil
end

function M.getSessionModeSummary()
    return lobbyflow.getSessionModeSummary()
end

function M.setSessionMode(modeArg, pickedName)
    return lobbyflow.setSessionMode(modeArg, pickedName)
end

function M.openModeMenu()
    return lobbyflow.openModeMenu()
end

function M.launchBossMapFromLobby(arg)
    return lobbyflow.launchBossMapFromLobby(arg)
end

function M.toggleEmoteMenu()
    return lobbyflow.toggleEmoteMenu()
end

function M.handleNumberKey(num)
    if lobbyflow.handleNumberKey(num) then return true end
    if M.isPreWaitLocalActive() then return previewcam.handleNumberKey(num) end
    return false
end

local function isExtermReadyAfterVanArrival(e)
    local actor = e.actor
    if not isValidObj(actor) then return false end
    if bossfight.isBossMapEnabled(e.full) then
        if bossfight.isBossDefeated(actor) then return false end
        if bossfight.isHideout1BEnabled(e.full) and not bossfight.isBossFightActive(actor) then return false end
        local hid = false
        local arrived = false
        local inBoss = false
        pcall(function() hid = (actor.bHidden == true) end)
        if not hid then
            pcall(function() hid = (actor.bHiddenInGame == true) end)
        end
        pcall(function() arrived = (actor.Arrived == true) end)
        pcall(function() inBoss = (actor.InBossFight == true) end)
        return (not hid) and (arrived or inBoss)
    end
    local hid = false
    pcall(function() hid = (actor.bHidden == true) end)
    if not hid then
        pcall(function() hid = (actor:IsHidden() == true) end)
    end
    if hid then return false end

    -- 仍在货车/父物体内（未下车）：绝不能提前接管，否则货车与笼子进场流程会中断
    local parent = nil
    pcall(function() parent = actor:GetAttachParentActor() end)
    if isValidObj(parent) then return false end

    local rec = S.preplacedExterms and S.preplacedExterms[e.full] or nil
    local leaving = isExtermLeavingVan(actor)
    if leaving then
        if rec then rec.leftVanSeen = true end
        return false
    end

    if not rec then
        -- 地图加载后才动态生成的灭杀员，且已脱离父物体、播完下车动画
        return true
    end

    if rec.leftVanSeen then
        return true
    end

    -- 计算预置灭杀员离开初始记录点的水平距离。
    local loc = getLoc(actor)
    if not loc then return false end
    local dx = loc.X - rec.x
    local dy = loc.Y - rec.y
    local dist2D = math.sqrt(dx * dx + dy * dy)

    if config.detectNativeExtermArrived ~= false then
        local ok, arrived = pcall(function() return actor.Arrived == true end)
        if ok and arrived and (dist2D >= 350.0
            or (math.abs(rec.x) < 15000.0 and math.abs(rec.y) < 15000.0 and rec.z > -1500.0)) then
            if not rec.arrivedSeen then
                rec.arrivedSeen = true
                util.log("[ArrivalBaseline] 检测到灭杀员 %s 原生 Arrived=true 已就位 (dist2D=%.0f)",
                    util.shortName(e.full), dist2D)
            end
            return true
        end
    end

    -- 旧版回退：离开初始待命点至少 350cm 后，继续采样地面步行速度。
    if dist2D < 350.0 then
        rec.walkPolls = 0
        return false
    end

    local mm = 0
    local spdXY = 0.0
    pcall(function()
        local cmc = actor.CharacterMovement
        if isValidObj(cmc) then
            mm = cmc.MovementMode or 0
            local v = cmc.Velocity
            if v then spdXY = math.sqrt(v.X * v.X + v.Y * v.Y) end
        end
    end)
    if (mm == 1 or mm == 2) and spdXY > 25.0 and spdXY < 700.0 then
        rec.walkPolls = (rec.walkPolls or 0) + 1
    else
        rec.walkPolls = 0
    end
    return (rec.walkPolls or 0) >= 6
end

local function isPreWaitMapEligible(exterms, readyExterms, mapFull)
    if not config.preMatchWait or config.preMatchWait.enabled == false or #readyExterms > 0 then return false end
    if bossfight.isHideout1BMap(mapFull) then return false end
    if bossfight.isHideout02Enabled(mapFull) then
        local gs = getActiveWorldGameState(true)
        if not isValidObj(gs) then return false end
        local ok, waiting = pcall(function()
            return gs.ExterminatorSpawnStatus == 1 and gs.InBossFight ~= true
        end)
        return ok and waiting == true
    end
    -- 到达检测对预置 Actor 还会等待移动采样，开局已在场的地图在这段时间也不应进备战。
    local mapName = string.lower(mapFull)
    for _, name in ipairs({ "map_hideout_01", "map_house_01b", "map_office_01b" }) do
        if mapName:find("%f[%w_]" .. name .. "%f[^%w_]") then return false end
    end
    for _, e in ipairs(exterms) do
        if S.preplacedExterms[e.full] then return true end
    end
    return false
end

local function pickArrivalPlayerIdx(players)
    local idx = nil
    if S.roundMode == "pick" and S.pickedPlayerPCFull then
        for i, p in ipairs(players) do
            if p.pcFull == S.pickedPlayerPCFull then
                idx = i
                break
            end
        end
        if not idx and S.pickedPlayerName then
            local pickedName = lobbyflow.normalizePlayerName(S.pickedPlayerName)
            for i, p in ipairs(players) do
                if lobbyflow.normalizePlayerName(p.name) == pickedName then
                    idx = i
                    break
                end
            end
        end
        if not idx then
            util.log("[Arrival] 指定玩家 [%s] 已不在房内，自动回退随机抽选", tostring(S.pickedPlayerName))
        end
    end
    local picked = idx ~= nil
    if not picked then idx = drawUniformPlayerIdx(#players) end

    return idx, picked
end

local function preWaitPlayersReady(players)
    local expectedCount = #players
    pcall(function()
        local gs = getActiveWorldGameState(true)
        if isValidObj(gs) and gs.PlayerArray then
            expectedCount = math.max(expectedCount, tonumber(gs.PlayerArray:GetArrayNum()) or 0)
        end
    end)
    local sinceEntry = os.clock() - S.mapEnteredClock
    local cfg = config.preMatchWait
    return sinceEntry >= (cfg.maxReadyWaitSec or 4.5)
        or (#players >= expectedCount and sinceEntry >= (cfg.minReadyWaitSec or 1.8))
end

local function tickArrivalWatcher()
    if not config.autoRandomOnArrival or S.active or S.autoAssignedThisMap or S.extermDisconnectedFallbackAI
        or S.mapLoading or S.lobbyMissionUiOpen then
        return
    end
    if (S.idleTickCount % 15) ~= 1 then return end

    local preWaitEnabled = config.preMatchWait and config.preMatchWait.enabled ~= false
    local activeWorldName = nil
    local worldName
    pcall(function()
        local pc = util.findLocalPC()
        if isValidObj(pc) then
            local current = fullNameOf(pc:GetWorld())
            activeWorldName = current
            if preWaitEnabled or bossfight.isBossMapEnabled(current) then worldName = current end
        end
    end)
    local players = M.listPlayers(worldName)
    local mapFull = (#players > 0) and (fullNameOf(players[1].pawn) or "") or ""
    if #players == 0 or not lobbyflow.isMissionMapName(mapFull) then
        S.arrivalDetectedTick = nil
        return
    end

    if lobbyflow.shouldFallbackVanillaOnBossMap(mapFull) then
        if not S.bossFallbackNotified then
            S.bossFallbackNotified = true
            S.roundMode = "normal"
            S.autoAssignedThisMap = true
            S.menuState = nil
            S.arrivalDetectedTick = nil
            S.arrivalDetectedClock = nil
            util.log("[BossGuard] 检测到 Boss 关卡 (%s)，已自动回退原版合作模式（跳过开局选人菜单与自动接管）", util.shortName(mapFull))
            util.notify("当前为 Boss 关卡，已自动切换为原版合作模式！")
        end
        return
    end

    -- 刚进入任务图时先快照预置的 BP_Exterminator_C（必须在模式弹窗 return 之前记录！）
    local exterms = M.listExterminators(worldName)
    if preWaitEnabled and not S.mapEnteredClock then S.mapEnteredClock = os.clock() end
    if not S.mapBaselineCaptured then
        S.mapBaselineCaptured = true
        S.preplacedExterms = {}
        for _, e in ipairs(exterms) do
            local loc = getLoc(e.actor) or { X = 0, Y = 0, Z = 0 }
            local hid = false
            local pName = "nil"
            local mm = -1
            pcall(function() hid = (e.actor:IsHidden() == true) or (e.actor.bHidden == true) end)
            pcall(function()
                local par = e.actor:GetAttachParentActor()
                if isValidObj(par) then pName = util.shortName(fullNameOf(par)) end
            end)
            pcall(function()
                local cmc = e.actor.CharacterMovement
                if isValidObj(cmc) then mm = cmc.MovementMode or -1 end
            end)
            S.preplacedExterms[e.full] = {
                x = loc.X, y = loc.Y, z = loc.Z,
                walkPolls = 0,
                leftVanSeen = false,
            }
            util.log("[ArrivalBaseline] 预置灭杀员 %s loc=(%.0f,%.0f,%.0f) hidden=%s parent=%s mm=%d（等待货车到场下车后再接管）",
                util.shortName(e.full), loc.X, loc.Y, loc.Z, tostring(hid), pName, mm)
        end
    end

    -- 即使房主还在选模式，也持续观察预置灭杀员是否已播过 LeavesVan 下车动画
    if S.preplacedExterms then
        for _, e in ipairs(exterms) do
            local rec = S.preplacedExterms[e.full]
            if rec and not rec.leftVanSeen and isExtermLeavingVan(e.actor) then
                rec.leftVanSeen = true
                util.log("[ArrivalBaseline] 检测到预置灭杀员 %s 正在播 LeavesVan 下车动画", util.shortName(e.full))
            end
        end
    end

    if (not config.compatCheck or config.compatCheck.enabled ~= false)
        and not S.compatMissionChecked and not lobbyflow.shouldFallbackVanillaOnBossMap(mapFull) then return end

    -- 开局模式三选一：若选任务阶段或上局已设定玩法且开启 rememberRoundMode，进图自动沿用；否则弹出 1/2/3 菜单兜底
    if config.promptModeOnMissionStart ~= false and S.roundMode == nil then
        if not S.mapEnteredClock then
            S.mapEnteredClock = os.clock()
        end
        local sessionPref = lobbyflow.getSessionPref()
        if config.rememberRoundMode ~= false and sessionPref.mode ~= nil then
            if sessionPref.mode == "random" then
                S.roundMode = "random"
                S.menuState = nil
                S.autoAssignedThisMap = false
                S.arrivalDetectedTick = nil
                S.arrivalDetectedClock = nil
                if not bossfight.isBossMapEnabled(mapFull) then coopscale.forceMissionPlayerCount(#players, true) end
                util.log("[ModeCarry] 进图自动沿用玩法: mode=random fromLobby=%s players=%d",
                    tostring(sessionPref.fromLobby), #players)
                hud.show("本局已自动沿用玩法: [随机1vN]（按 0 可重选）", 4.0)
                return
            elseif sessionPref.mode == "normal" then
                S.roundMode = "normal"
                S.menuState = nil
                S.autoAssignedThisMap = true
                S.arrivalDetectedTick = nil
                S.arrivalDetectedClock = nil
                util.log("[ModeCarry] 进图自动沿用玩法: mode=normal fromLobby=%s",
                    tostring(sessionPref.fromLobby))
                hud.show("本局已自动沿用玩法: [原版合作]（按 0 可改回对抗）", 4.0)
                return
            elseif sessionPref.mode == "pick" and sessionPref.pickedPlayerName then
                local matchedIdx, matchedP = nil, nil
                local pickedName = lobbyflow.normalizePlayerName(sessionPref.pickedPlayerName)
                for i, p in ipairs(players) do
                    if lobbyflow.normalizePlayerName(p.name) == pickedName
                        and (sessionPref.pickedIsHost == nil or p.isLocal == sessionPref.pickedIsHost) then
                        matchedIdx, matchedP = i, p
                        break
                    end
                end
                if matchedP then
                    S.roundMode = "pick"
                    S.pickedPlayerPCFull = matchedP.pcFull
                    S.pickedPlayerName = matchedP.name
                    S.selectedPlayerIdx = matchedIdx
                    S.menuState = nil
                    S.autoAssignedThisMap = false
                    S.arrivalDetectedTick = nil
                    S.arrivalDetectedClock = nil
                    if not bossfight.isBossMapEnabled(mapFull) then coopscale.forceMissionPlayerCount(#players, true) end
                    util.log("[ModeCarry] 进图自动沿用玩法: mode=pick player=%s fromLobby=%s",
                        tostring(matchedP.name), tostring(sessionPref.fromLobby))
                    hud.show(string.format("本局已自动沿用指定灭杀员: [%s]（按 0 可重选）", matchedP.name), 4.0)
                    return
                end
                -- PlayerArray 可能尚未同步齐，先无条件等 3 秒；人数仍未到齐时最多等 8 秒。
                local sinceEntry = os.clock() - S.mapEnteredClock
                if sinceEntry < 3.0 then return end
                local expectedCount = #players
                pcall(function()
                    local gs = getActiveWorldGameState()
                    if isValidObj(gs) and gs.PlayerArray and type(gs.PlayerArray.GetArrayNum) == "function" then
                        local n = tonumber(gs.PlayerArray:GetArrayNum()) or 0
                        if n > expectedCount then expectedCount = n end
                    end
                end)
                if #players < expectedCount and sinceEntry < 8.0 then
                    return
                end
                util.log("[ModeCarry] 指定玩家 [%s] 未在本局找到，回退打开指定菜单", tostring(sessionPref.pickedPlayerName))
                sessionPref.pickedPlayerName = nil
                sessionPref.pickedIsHost = nil
                S.roundMode = "pick"
                S.menuState = "pickPlayer"
                S.menuRemindTick = S.idleTickCount + 180
                lobbyflow.showPlayerPickPrompt(players)
                return
            end
        end
        if S.menuState == nil then
            S.menuState = "mode"
            S.menuRemindTick = S.idleTickCount + 180
            lobbyflow.showModePrompt()
        elseif S.idleTickCount >= (S.menuRemindTick or 0) then
            S.menuRemindTick = S.idleTickCount + 180
            if S.menuState == "mode" then
                lobbyflow.showModePrompt()
            elseif S.menuState == "pickPlayer" then
                lobbyflow.showPlayerPickPrompt(players)
            end
        end
        return
    end

    if S.roundMode == "normal" or (preWaitEnabled and S.menuState == "mode") then return end
    if bossfight.isHideout1BEnabled(mapFull) then
        bossfight.configureHideout1BClosets(worldName or mapFull)
    end
    if preWaitEnabled and S.roundMode == "pick" and not S.pickedPlayerPCFull and S.pickedPlayerName then
        local pickedName = lobbyflow.normalizePlayerName(S.pickedPlayerName)
        for _, player in ipairs(players) do
            if lobbyflow.normalizePlayerName(player.name) == pickedName then
                S.pickedPlayerPCFull = player.pcFull
                break
            end
        end
    end
    if S.roundMode == "pick" and not S.pickedPlayerPCFull then
        if S.menuState == "pickPlayer" and S.idleTickCount >= (S.menuRemindTick or 0) then
            S.menuRemindTick = S.idleTickCount + 180
            lobbyflow.showPlayerPickPrompt(players)
        end
        return
    end

    local isBossMap = bossfight.isBossMapEnabled(mapFull)
    if isBossMap and #players >= 2 and S.bossCoopScaledFor ~= #players then
        S.bossCoopScaledFor = #players
        util.runQuietNotify(function() coopscale.apply(#players) end)
    end
    local visibleExterms = {}
    local allBossesDefeated = isBossMap and #exterms > 0
    for _, e in ipairs(exterms) do
        if allBossesDefeated and not bossfight.isBossDefeated(e.actor) then allBossesDefeated = false end
        if isExtermReadyAfterVanArrival(e) then
            visibleExterms[#visibleExterms + 1] = e
        end
    end
    if allBossesDefeated then
        if S.preWaitActive then
            exitPreMatchWait(false, false)
        elseif S.bossCoopScaledFor then
            coopscale.restore()
            S.bossCoopScaledFor = nil
        end
        S.roundMode = "normal"
        S.autoAssignedThisMap = true
        S.arrivalDetectedTick, S.arrivalDetectedClock = nil, nil
        util.notify(string.format("Boss %s 已被击败，已取消本局接管", bossfight.getBossLabel(exterms[#exterms].actor)))
        return
    end
    if #visibleExterms == 0 then
        S.arrivalDetectedTick = nil
        S.arrivalDetectedClock = nil
        if preWaitEnabled and not S.preWaitActive and (S.roundMode == "random" or S.roundMode == "pick")
            and not lobbyflow.shouldFallbackVanillaOnBossMap(mapFull) and #players >= 2
            and isPreWaitMapEligible(exterms, visibleExterms, mapFull) and preWaitPlayersReady(players) then
            local idx = pickArrivalPlayerIdx(players)
            enterPreMatchWait(players[idx])
        end
        return
    end

    local waitSec = isBossMap and (config.bossMaps.arrivalWaitSec or 1.0) or (config.arrivalWaitSec or 3.0)
    if not S.arrivalDetectedClock then
        S.arrivalDetectedTick = S.idleTickCount
        S.arrivalDetectedClock = os.clock()
        util.log("检测到灭杀员到达 (%s)，等待 %.1f 秒后按模式(%s)接管...",
            util.shortName(visibleExterms[1].full), waitSec, tostring(S.roundMode or "random"))
        return
    end

    local elapsedSec = os.clock() - S.arrivalDetectedClock
    local maxWaitSec = config.arrivalMaxWaitSec or 7.0
    if elapsedSec < waitSec then return end

    local totalPCs = 0
    local filterPCsByWorld = config.filterArrivalPCsByWorld ~= false
    if filterPCsByWorld then
        pcall(function()
            local gs = getActiveWorldGameState(true)
            local count = tonumber(gs.PlayerArray:GetArrayNum())
            if count and count > 0 then
                totalPCs = count
            end
        end)
    end

    if totalPCs == 0 then
        pcall(function()
            local list = FindAllOf("PlayerController")
            if list then
                for _, pc in pairs(list) do
                    if isValidObj(pc) and (not filterPCsByWorld or not activeWorldName or isInWorld(pc, activeWorldName)) then
                        totalPCs = totalPCs + 1
                    end
                end
            end
        end)
    end
    if #players < totalPCs and elapsedSec < maxWaitSec then
        return
    end
    if not isBossMap and isExtermLeavingVan(visibleExterms[1].actor) and elapsedSec < (waitSec + 4.0) then
        return
    end

    if isBossMap and not bossfight.isBossFightActive(visibleExterms[1].actor, getActiveWorldGameState(true)) then
        return
    end
    local idx, picked, remoteHandoff
    if S.preWaitActive then
        if dcfallback.isEnabled() then
            local onlineCount, psSet = dcfallback.getOnlinePlayerStateSet()
            if not isValidObj(S.preWaitPC) or not isValidObj(S.preWaitPawn)
                or (psSet and S.preWaitPSFull and not psSet[S.preWaitPSFull])
                or (onlineCount and onlineCount < (S.lastKnownOnlineCount or 0)) then
                S.disconnectCheckSoon = true
                return
            end
        end
        local pcName = fullNameOf(S.preWaitPC)
        for i, p in ipairs(players) do
            if p.pcFull == pcName and p.pawnFull == S.preWaitPawnName then
                idx = i
                remoteHandoff = not S.preWaitIsLocal
                break
            end
        end
        exitPreMatchWait(idx ~= nil, false)
    end
    local reusedWait = idx ~= nil
    if not idx then idx, picked = pickArrivalPlayerIdx(players) end

    S.autoAssignedThisMap = true
    S.arrivalDetectedTick = nil
    S.arrivalDetectedClock = nil
    S.menuState = nil
    S.selectedPlayerIdx = idx
    S.selectedExtermIdx = 1

    util.notify(string.format("灭杀员到达！%s [%s] (%d/%d) 成为灭杀员",
        reusedWait and "备战中的" or (picked and "已按指定由" or "随机抽中"),
        players[idx].name, idx, #players))
    takeoverPlayer(players[idx], visibleExterms[1])
    if remoteHandoff and S.active then
        -- 兼容 hybrid 或挂载失败。接到房主确认后，客机才允许按距离识别接管。
        pcall(function()
            local parent = S.exterm:GetAttachParentActor()
            if fullNameOf(parent) ~= S.driverName then
                S.driverPC:OC_ExterminatorAlert(FText("[备战接管] 灭杀员已到达，正在交接控制"))
            end
        end)
    end
end

-- ---------------------------------------------------------------- 同步主循环

--- 反守门惩罚：通过动态移速管线统一刷新（并复制 CurrentWalkSpeed 给客机）
local function applyCampPenalty(penalty)
    if not isValidObj(S.driverPawn) then return end
    local want = (penalty == true)
    if S.campPenaltyApplied ~= want then
        S.campPenaltyApplied = want
        -- 同步复制 CantGrabRaccoons 布尔给客机，使客机与房主在完全同一网络包内同步开关守门限速，杜绝主客计时偏差引发回弹
        if isValidObj(S.exterm) then
            pcall(function() S.exterm.CantGrabRaccoons = want end)
        end
        syncDynamicSpeed(true)
    end
end

local function tickDefeatedBoss()
    if not bossfight.isBossDefeated(S.exterm) then return false end

    local worldName
    if S.bossRelayTarget == nil then
        worldName = lobbyflow.getCurrentWorldMapName()
        S.bossRelayTarget = bossfight.findNextRelayBoss(worldName, S.exterm) or false
    end
    local nextRelay = S.bossRelayTarget or nil
    if nextRelay and (not isValidObj(nextRelay.actor) or bossfight.isBossDefeated(nextRelay.actor)) then
        S.bossRelayTarget, S.bossRelayReadyAt, S.bossRelayPlayer = false, nil, nil
        nextRelay = nil
    end
    if not nextRelay and not bossfight.shouldFreezeOnDefeat(S.exterm) then return false end

    local firstDefeat, message = bossfight.tickHost(S.exterm, nil, nil, S.driverPC, S.driverIsLocal, nextRelay ~= nil)
    if firstDefeat then
        M.setExtermKickOverlapTemp(false)
        applyCampPenalty(false)
        worldName = worldName or lobbyflow.getCurrentWorldMapName()
        local driverPCFull = fullNameOf(S.driverPC)
        for _, player in ipairs(M.listPlayers(worldName)) do
            if not player.isLocal and player.pcFull ~= driverPCFull and isValidObj(player.pc) then
                pcall(function() player.pc:OC_ExterminatorAlert(FText(message)) end)
            end
        end
    end
    applyImmobilizeState(S.driverPawn, true, "exterm.Defeated")
    if firstDefeat or S.tickCount % 10 == 0 then
        anticamp.update({ exterm = S.exterm, isLocalExterm = S.driverIsLocal == true, suspend = true },
            10 * (config.syncIntervalMs or 16) / 1000.0)
    end

    if not nextRelay then
        if S.tickCount % 15 == 5 then
            coopscale.checkMatchEnd(S.driverPC, S.driverPawn, false)
        end
        return true
    end

    local delay = tonumber(config.bossMaps.hideout1BRelayDelaySec) or 0.65
    if not S.bossRelayPlayer then
        worldName = worldName or lobbyflow.getCurrentWorldMapName()
        nextRelay.activated = bossfight.ensureRelayBossActivated(worldName, nextRelay.actor)
        S.bossRelayReadyAt = os.clock() + delay
        S.bossRelayPlayer = {
            pc = S.driverPC, pawn = S.driverPawn,
            pcFull = fullNameOf(S.driverPC), pawnFull = fullNameOf(S.driverPawn),
            name = S.driverDisplayName, isLocal = S.driverIsLocal,
        }
    elseif not nextRelay.activated then
        nextRelay.activated = bossfight.isBossFightActive(nextRelay.actor)
        if not nextRelay.activated and S.tickCount % 15 == 5 then
            nextRelay.activated = bossfight.ensureRelayBossActivated(lobbyflow.getCurrentWorldMapName(), nextRelay.actor)
        end
        if nextRelay.activated then S.bossRelayReadyAt = os.clock() + delay end
    end

    local relayPlayer = S.bossRelayPlayer
    if nextRelay.activated and os.clock() >= S.bossRelayReadyAt and isValidObj(relayPlayer.pc)
        and bossfight.isBossFightActive(nextRelay.actor, getActiveWorldGameState(true)) then
        local oldExterm, oldFull = S.exterm, S.extermName
        M.detach(false, { isBossRelay = true })
        pcall(function() oldExterm:AI_SetExterminatorDead_Int(true) end)
        pcall(function() oldExterm:ForceNetUpdate() end)
        takeoverPlayer(relayPlayer, nextRelay, { preserveSession = true })
        util.log("[BossFight] 接力切换完成: %s -> %s", util.shortName(oldFull), util.shortName(nextRelay.full))
    end
    return true
end

local function tickPreMatchWait()
    if not S.preWaitActive then return end
    local due = dcfallback.isCheckDue(S.idleTickCount)
    if due or S.idleTickCount % 15 == 1 then
        local pawn, pc = S.preWaitPawn, S.preWaitPC
        local stillPossessed = false
        if isValidObj(pc) then
            pcall(function() stillPossessed = fullNameOf(pc.Pawn) == S.preWaitPawnName end)
        end
        if dcfallback.isEnabled() and (due or not isValidObj(pawn) or not stillPossessed) then
            if dcfallback.checkPreWaitDisconnect(isValidObj(pawn) and stillPossessed) then return end
        end
        if not isValidObj(pawn) or not stillPossessed then
            util.log("[PreWait] 备战玩家已掉线或更换 Pawn，释放本局预选")
            exitPreMatchWait(false, false)
            return
        end
        if forceExitDriverRagdoll(pawn) then pcall(function() pawn:RaccoonLockInput_Int(true) end) end
        pcall(function()
            local cmc = pawn.CharacterMovement
            if cmc.MaxWalkSpeed ~= 0.0 then cmc.MaxWalkSpeed = 0.0 end
        end)
        local okHidden, hidden = pcall(function() return pawn:IsHidden() == true end)
        if okHidden and not hidden then setDriverHidden(pawn, nil, true) end
        if S.preWaitIsLocal and S.idleTickCount % 15 == 1
            and config.preMatchWait and config.preMatchWait.clearBurrowPrompt ~= false then
            pcall(function()
                if pawn.DisableInteractionTrace ~= true then pawn.DisableInteractionTrace = true end
            end)
            if hasVisiblePreWaitPrompt(pc) then
                clearLocalPreWaitPrompts(pc, pawn)
            end
            pcall(function()
                local ip = pawn.InteractPrompt
                local widget = isValidObj(ip) and ip.Widget
                if isValidObj(widget) and widget.bHiddenInGame ~= true then
                    widget:SetHiddenInGame(true, false)
                end
            end)
        end
        if not S.preWaitVanNotified then
            pcall(function()
                local gs = getActiveWorldGameState(true)
                if not isValidObj(gs) then return end
                local current, threshold = gs.StartGameCurrent, gs.StartGameThreshold
                if type(current) == "number" and type(threshold) == "number"
                    and threshold > 0 and current >= threshold then
                    S.preWaitVanNotified = true
                end
            end)
        end
    end
    if S.preWaitIsLocal then
        if S.idleTickCount % 60 == 1 and config.hideOtherRaccoonsUI ~= false then stealth.refresh() end
        previewcam.tick(ticksToSec(1))
    end
end

function M.shouldTick()
    return not S.mapLoading
end

local function tickCompatCheck(pc)
    if S.compatMissionChecked or (config.compatCheck and config.compatCheck.enabled == false) then return end
    local scope = M.getCompatCheckScope(pc)
    if not scope then return end

    if not S.compatAlwaysChecked then
        S.compatAlwaysChecked = true
        local ok, summary = pcall(compatcheck.run, "always", false)
        if not ok then
            util.log("[CompatCheck] 通用检查异常: %s", tostring(summary))
        elseif summary.skipped then
            S.compatMissionChecked = true
            return
        end
    end
    if scope == "all" then
        S.compatMissionChecked = true
        local ok, err = pcall(compatcheck.run, "mission", false)
        if not ok then util.log("[CompatCheck] 任务检查异常: %s", tostring(err)) end
    end
end

function M.tick()
    if S.mapLoading or _G.DGEX_MAP_LOADING then return end
    if travelguard.checkSeamlessTravelSignal() then return end
    hud.tick()

    if S.active and S.tickCount % 30 == 0 then tickCompatCheck(S.driverPC) end
    if compatcheck.isDegraded() then
        if S.active then M.detach(false) end
        if S.preWaitActive then exitPreMatchWait(false, false) end
        S.menuState = nil
        client.onCompatDegraded()
    end

    if S.active and S.cachedHostCheck == true then
        lobbyflow.tickLobbyModeWatcher()
    end

    if not S.active then
        S.idleTickCount = (S.idleTickCount or 0) + 1
        -- 空闲期间每 30 帧复查一次网络身份：防止玩家从单机主菜单加入联机房间后一直卡在 cachedHostCheck=true 导致 client.tick 不运行
        if (S.cachedHostCheck == nil and (S.idleTickCount % 15) == 1) or (S.idleTickCount % 30) == 1 then
            local pc = util.findLocalPC()
            if isValidObj(pc) then
                tickCompatCheck(pc)
                local isHost = isHostAuthority(pc)
                if S.cachedHostCheck ~= isHost then
                    S.cachedHostCheck = isHost
                    util.log("网络身份探测完成: %s", isHost and "房主/单机权威" or "客机（等待灭杀员随机抽选）")
                end
            end
        end
        if S.cachedHostCheck == true then
            local pendingBossMap = lobbyflow.getSessionPref().pendingBossMissionInit
            if pendingBossMap then
                local mapName = lobbyflow.getCurrentWorldMapName()
                local departingLobby = config.lobbyBossShortcut ~= false and lobbyflow.isLobbyMapName(mapName)
                    and os.clock() < (S.lobbyBossRequestedUntil or 0)
                if not departingLobby then
                    lobbyflow.tryInitPendingBossMission(mapName)
                    if _G.DGEX_MAP_LOADING then return end
                    if lobbyflow.getSessionPref().pendingBossMissionInit
                        and (mapName == "" or mapName:lower():find(pendingBossMap:lower(), 1, true)) then
                        return -- 活跃 GameState 尚未就绪，下一帧先补齐 Boss 任务再检查到达。
                    end
                end
            end
            if S.idleTickCount % 30 == 1 and not _G.DGEX_DISCONNECT_HOOKED then dcfallback.installDisconnectHook() end
            dcfallback.tickDisconnectedVanilla()
            if not compatcheck.isDegraded() then
                tickPreMatchWait()
                lobbyflow.tickLobbyModeWatcher()
                tickArrivalWatcher()
            end
        elseif S.cachedHostCheck == false and not compatcheck.isDegraded() then
            client.tick()
        end
        return
    end
    S.tickCount = S.tickCount + 1
    if dcfallback.isEnabled() then
        if S.tickCount % 30 == 1 and not _G.DGEX_DISCONNECT_HOOKED then dcfallback.installDisconnectHook() end
        if not isValidObj(S.exterm) then
            util.log("灭杀员对象已失效，自动安全退出控制")
            M.detach(true)
            return
        end
        if not isValidObj(S.driverPawn) or not isValidObj(S.driverPC) then
            dcfallback.handleExterminatorDisconnected("driver_invalid")
            return
        end
    end
    if S.tickCount < (S.resumeAtTick or 0) then return end

    -- 严格在任何 GetFullName / 属性读写前先检查 IsValid()
    if not isValidObj(S.driverPawn) or not isValidObj(S.exterm) then
        util.log("操纵者或灭杀员对象已失效，自动安全退出控制")
        M.detach(true)
        return
    end

    if fullNameOf(S.driverPawn) ~= S.driverName or fullNameOf(S.exterm) ~= S.extermName then
        util.log("对象 FullName 发生变化，自动安全退出控制")
        M.detach(true)
        return
    end

    if S.driverIsLocal then
        alerts.tickLocal()
        emotewheel.tick()
    end

    if dcfallback.isCheckDue(S.tickCount) then
        S.disconnectCheckSoon = false
        dcfallback.checkActivePlayerDisconnects()
        if not S.active then return end
    end

    if S.tickCount % 10 == 0 then balance.setContext(S.driverPawn, S.exterm) end

    if S.isBossMap then
        if tickDefeatedBoss() then return end
        if S.tickCount % 10 == 0 then
            bossfight.tickHost(S.exterm, getActiveWorldGameState(true),
                math.max(1, (S.lastKnownOnlineCount or #M.listPlayers()) - 1), S.driverPC, S.driverIsLocal)
        end
    end

    -- 定期维持隐身、防爬墙、防蹲缩小、禁浣熊左键动作、防击晕、幽灵防重叠与无仇恨标志
    enforceAntiClimb(S.driverPawn)
    enforceNoRaccoonLeftClick(S.driverPawn)
    pcall(function()
        if S.driverPawn.bIsCrouched == true then
            S.driverPawn:UnCrouch(false)
        end
    end)
    if forceExitDriverRagdoll(S.driverPawn) then
        setDriverHidden(S.driverPawn, S.exterm, true)
        enforceDriverHatAndStamina(S.driverPawn, S.driverPC)
    end
    pcall(function()
        local cr = S.exterm.CarriedRaccoon
        if isValidObj(cr) and fullNameOf(cr) == S.driverName then
            S.exterm.CarriedRaccoon = nil
        end
    end)
    pcall(function()
        local ct = S.exterm.CurrentlyTargetedActor
        if isValidObj(ct) and fullNameOf(ct) == S.driverName then
            S.exterm.CurrentlyTargetedActor = nil
        end
    end)
    if (S.emoteMenuTicks or 0) > 0 then
        S.emoteMenuTicks = S.emoteMenuTicks - 1
    end
    if (S.emoteWindowTicks or 0) > 0 then
        S.emoteWindowTicks = S.emoteWindowTicks - 1
        -- 玩家主动移动时平滑打断嘲讽动作，避免站姿平移
        if S.emoteWindowTicks < 195 then
            pcall(function()
                local dcmc = S.driverPawn.CharacterMovement
                if isValidObj(dcmc) then
                    local vel = dcmc.Velocity
                    if vel and (vel.X * vel.X + vel.Y * vel.Y) > (120.0 * 120.0) then
                        S.emoteWindowTicks = 0
                        local mesh = S.exterm.Mesh
                        local anim = isValidObj(mesh) and mesh:GetAnimInstance() or nil
                        if isValidObj(anim) then
                            local m = anim:GetCurrentActiveMontage()
                            if isValidObj(m) then
                                pcall(function() anim:Montage_Stop(0.1, m) end)
                                pcall(function() S.exterm:MC_InterruptMontage(m) end)
                            end
                        end
                    end
                end
            end)
        end
    end
    if (S.attackWindowTicks or 0) > 0 then
        S.attackWindowTicks = S.attackWindowTicks - 1
    end
    if S.kickWindowTicks > 0 then
        S.kickWindowTicks = S.kickWindowTicks - 1
        -- 踢击动作播放期间分几次复查踢击重叠（门/障碍物进入判定区时触发原版踢门）
        local el = 110 - S.kickWindowTicks
        if el == 6 or el == 15 or el == 30 or el == 50 or el == 75 then
            local okC, resC = skills.checkKickOverlap(S.exterm)
            if el == 15 then util.log("[Kick] 复查踢击重叠 t=%d ok=%s res=%s", el, tostring(okC), tostring(resC)) end
        end
        if S.kickWindowTicks <= 0 then
            M.setExtermKickOverlapTemp(false)
        end
    end
    -- 禁用自动踢击与自主左右张望/起疑/警觉等原版待机动作（防平移晃头；手动攻击/踢击/嘲讽期间放行，避免误杀玩家主动触发的 AttackKick 原生攻击蒙太奇）
    pcall(function()
        local mesh = S.exterm.Mesh
        if not isValidObj(mesh) then return end
        local anim = mesh:GetAnimInstance()
        if not isValidObj(anim) then return end
        local m = anim:GetCurrentActiveMontage()
        if isValidObj(m) then
            local mName = string.lower(util.shortName(fullNameOf(m) or "") or "")
            local isAutoKick = (S.kickWindowTicks <= 0)
                and ((S.attackWindowTicks or 0) <= 0)
                and (mName:find("attackkick", 1, true) or mName:find("frontkick", 1, true))
            local isAutoIdle = (S.emoteWindowTicks <= 0)
                and (mName:find("searchingforwardarea", 1, true)
                    or mName:find("suspiciousofarea", 1, true)
                    or mName:find("enteraggrostate", 1, true)
                    or mName:find("exitaggrostate", 1, true)
                    or mName:find("petsdog", 1, true))
            if isAutoKick or isAutoIdle then
                pcall(function() anim:Montage_Stop(0.05, m) end)
                pcall(function() S.exterm:MC_InterruptMontage(m) end)
                if isAutoKick then
                    pcall(function() S.exterm:ResetDoorKickAttempts() end)
                end
            end
        end
    end)

    if S.tickCount % 8 == 3 and config.instantCageJail ~= false and not S.immobilized and (S.jailHandoffTicks or 0) <= 0 then
        if skills.getCarriedRaccoon(S.exterm, S.driverName) ~= nil then
            tryInstantJail(true)
        end
    end

    if S.tickCount % 10 == 0 then
        local st = anticamp.update({
            exterm = S.exterm,
            isLocalExterm = S.driverIsLocal == true,
            suspend = (S.jailHandoffTicks or 0) > 0,
        }, 10 * (config.syncIntervalMs or 16) / 1000.0)
        applyCampPenalty(st ~= nil and st.penalty == true)
        local carriedObj, carrySampled = syncDynamicSpeed(false)
        alerts.tickHost()

        local inJailHandoff = (S.jailHandoffTicks or 0) > 0
        local showHints = S.driverIsLocal and config.contextualHints ~= false and not inJailHandoff
        local recordTelemetry = telemetry.isRecording()
        local sampleHuntCarry = huntfeel.isEnabled() and not inJailHandoff
        if not carrySampled and (showHints or sampleHuntCarry or (recordTelemetry and not inJailHandoff)) then
            carriedObj = skills.getCarriedRaccoon(S.exterm, S.driverName)
        end
        if not inJailHandoff then
            huntfeel.sampleCarrier(carriedObj)
        end
        huntfeel.tickHost(S.exterm, S.extermController, S.driverPawn, S.driverName,
            S.flashlightHidden == true, S.immobilized == true, inJailHandoff)
        if recordTelemetry then
            if not inJailHandoff then
                telemetry.sampleCarrier(isValidObj(carriedObj) and fullNameOf(carriedObj) or nil)
            end
            local reason = S.immobilizedReason or ""
            telemetry.sampleFaceLatch(
                (S.enemyAttachVal == true and S.enemyAttachTick >= S.tickCount - 1)
                or reason == "exterm.ExterminatorIsAttackAttached"
                or reason == "ctrl.IsAttackAttached"
                or reason == "ctrl.RecoveringFromAttackAttach"
                or reason:match("^montage:.*wrestling") ~= nil)
        end
        if showHints then
            local carryNow = (carriedObj ~= nil)
            if carryNow and not S.prevCarryHintActive then
                hints.onCarriedRaccoon()
            end
            S.prevCarryHintActive = carryNow

            local hs = skills.getHandState(S.exterm)
            local handNow = (hs ~= nil and hs.hasMesh == true and hs.isVis == true)
            if handNow and not S.prevHandHintActive and not carryNow then
                hints.onPickedUpItem()
            end
            S.prevHandHintActive = handNow

            if S.immobilized or S.enemyAttachVal == true then
                local sk = config.skills or {}
                local rageCd = ticksToSec(balance.scaleCooldownTicks("rage", sk.rageCooldownTicks or 750))
                local lastRage = (S.skillLastClocks and S.skillLastClocks.rage) or -100.0
                if (os.clock() - lastRage) >= rageCd then
                    hints.onFaceAttackedOrStunned(true)
                end
            end
        end
    end

    if S.tickCount % 15 == 5 then
        coopscale.checkMatchEnd(S.driverPC, S.driverPawn, (S.jailHandoffTicks or 0) > 0)
    end

    if S.tickCount % 5 == 0 and (S.jailHandoffTicks or 0) <= 0 then
        pcall(function() S.exterm.TimesAttackedWhenCarryingAnItem = 0 end)
        pcall(function() S.exterm.BossDynamiteFetchArmed = false end)
        if isValidObj(S.extermController) then
            pcall(function() S.extermController.FilmingHoldThrow = true end)
            pcall(function() S.extermController.DoorKickInProgress = false end)
            pcall(function() S.extermController:StopRotateToActor() end)
            pcall(function() S.extermController.RotationTargetReference = nil end)
        end
    end

    if S.tickCount % 25 == 1 then
        if S.kickWindowTicks <= 0 then
            M.setExtermKickOverlapTemp(false)
        end
        if S.tickCount % 300 == 1 then
            coopscale.applyFast(S.lastKnownOnlineCount or #M.listPlayers())
        end
        setDriverHidden(S.driverPawn, S.exterm, true)
        enforceDriverHatAndStamina(S.driverPawn, S.driverPC)
        pcall(function()
            pcall(function()
                local tl = S.driverPawn.Timeline_8
                if isValidObj(tl) then tl:Stop() end
            end)
            local cap = S.driverPawn.CapsuleComponent
            if isValidObj(cap) then
                cap:SetGenerateOverlapEvents(false)
                if S.driverTargetCapRadius and S.driverTargetCapHalfHeight then
                    local okH, curH = pcall(function() return cap:GetUnscaledCapsuleHalfHeight() end)
                    if okH and type(curH) == "number" and curH < (S.driverTargetCapHalfHeight - 5.0) then
                        cap:SetCapsuleSize(S.driverTargetCapRadius, S.driverTargetCapHalfHeight, false)
                    end
                end
            end
        end)
        pcall(function()
            local mesh = S.driverPawn.Mesh
            if isValidObj(mesh) then mesh:SetCollisionEnabled(0) end
        end)
        pcall(function()
            if type(S.driverPawn.bCanBeDamaged) == "boolean" then
                S.driverPawn.bCanBeDamaged = false
            end
        end)
        if (S.jailHandoffTicks or 0) <= 0 then
            if isValidObj(S.extermController) then
                pcall(function() S.extermController.DebugNoAggro = true end)
                pcall(function() S.extermController.FilmingHoldThrow = true end)
                pcall(function() S.extermController.DoorKickInProgress = false end)
                pcall(function() S.extermController:ClearTargetActor_Int(true) end)
                pcall(function() S.extermController:K2_ClearFocus() end)
                pcall(function() S.extermController:StopRotateToActor() end)
                pcall(function() S.extermController.RotationTargetReference = nil end)
                stopAITimelines(S.extermController, EXTERM_CONTROLLER_TIMELINES, 4)
                pcall(function()
                    local perc = S.extermController.AIPerception or S.extermController.PerceptionComponent
                    if isValidObj(perc) then perc:Deactivate() end
                end)
            end
            pcall(function() S.exterm.CurrentlyTargetedActor = S.exterm end)
            pcall(function() S.exterm.RaccoonToChase = nil end)
            pcall(function() S.exterm.TimesAttackedWhenCarryingAnItem = 0 end)
            pcall(function() S.exterm.BossDynamiteFetchArmed = false end)
        end
        pcall(function()
            local exList = M.listExterminators()
            for _, entry in ipairs(exList) do
                local otherEx = entry.actor
                if isValidObj(otherEx) then
                    for _, targetField in ipairs({ "CurrentlyTargetedActor", "RaccoonToChase", "CurrentAttackTarget" }) do
                        pcall(function()
                            local tgt = otherEx[targetField]
                            if isValidObj(tgt) and fullNameOf(tgt) == S.driverName then
                                otherEx[targetField] = nil
                            end
                        end)
                    end
                end
            end
        end)
        pcall(function()
            local dps = nil
            if isValidObj(S.driverPC) then dps = S.driverPC.PlayerState end
            if not isValidObj(dps) and isValidObj(S.driverPawn) then dps = S.driverPawn.PlayerState end
            if isValidObj(dps) then
                coopscale.pruneEscapeHUD(dps)
            end
        end)
        if S.driverIsLocal and type(S.driverCamProbeCh) == "number" then
            applyExtermCamProbeIgnore(S.exterm, S.driverCamProbeCh, nil)
        end
        if S.driverIsLocal then stealth.refresh() end
    end

    if S.jailHandoffTicks > 0 then
        S.jailHandoffTicks = S.jailHandoffTicks - 1
        S.jailHandoffElapsed = S.jailHandoffElapsed + 1
        pcall(function()
            local exLoc = S.exterm:K2_GetActorLocation()
            local exRot = S.exterm:K2_GetActorRotation()
            S.driverPawn:K2_SetActorLocation(
                { X = exLoc.X, Y = exLoc.Y, Z = exLoc.Z - S.zOffset + 5.0 },
                false, {}, true)
            if S.driverIsLocal and exRot then
                S.driverPawn:K2_SetActorRotation({ Pitch = 0.0, Yaw = exRot.Yaw, Roll = 0.0 }, false)
            end
        end)
        local carriedObj = skills.getCarriedRaccoon(S.exterm, S.driverName)
        local stillCarrying = carriedObj ~= nil
        if S.tickCount % 10 == 0 and telemetry.isRecording() then
            telemetry.sampleCarrier(isValidObj(carriedObj) and fullNameOf(carriedObj) or nil)
        end
        local jailInProg = false
        if isValidObj(S.extermController) then
            pcall(function() jailInProg = S.extermController.JailThrowInProgress == true end)
        end
        if S.jailHandoffTicks <= 0 or (S.jailHandoffElapsed >= 60 and not stillCarrying and not jailInProg) then
            endJailHandoff(S.jailHandoffTicks <= 0 and "timeout" or "completed")
        end
        return
    end

    if config.guardExtermAIWakeup ~= false then
        guardExtermAIWakeup()
    end

    clearSelfAttachIfNeeded(S.driverPawn, S.exterm, S.extermController)
    local immReason = getExtermImmobilizeReason(S.exterm, S.extermController)
    applyImmobilizeState(S.driverPawn, immReason ~= nil, immReason)

    local driverLoc, driverRot, vx, vy, vz, dcmcMode
    local okRead = pcall(function()
        driverLoc = S.driverPawn:K2_GetActorLocation()
        driverRot = S.driverPawn:K2_GetActorRotation()
        local dcmc = S.driverPawn.CharacterMovement
        if isValidObj(dcmc) then
            local vel = dcmc.Velocity
            vx, vy, vz = vel.X, vel.Y, vel.Z
            dcmcMode = dcmc.MovementMode
        else
            vx, vy, vz = 0.0, 0.0, 0.0
            dcmcMode = 1
        end
    end)
    if not okRead or not driverLoc then return end

    -- 远程浣熊由 SmoothSync 推进位置，CMC 速度接近零时用连续位置采样补足动画速度。
    if not S.driverIsLocal and config.disableExtermSmoothSyncOnAttach ~= false then
        local now = os.clock()
        local prevLoc = S.prevDriverLoc
        if prevLoc and S.prevDriverClock and vx * vx + vy * vy < 5.0 * 5.0 then
            local dt = now - S.prevDriverClock
            if dt >= 0.008 and dt <= 0.15 then
                local dvx = (driverLoc.X - prevLoc.X) / dt
                local dvy = (driverLoc.Y - prevLoc.Y) / dt
                if dvx * dvx + dvy * dvy <= 1200.0 * 1200.0 then
                    vx, vy = dvx, dvy
                end
            end
        end
        S.prevDriverLoc = { X = driverLoc.X, Y = driverLoc.Y, Z = driverLoc.Z }
        S.prevDriverClock = now
    end

    -- 仅在本机操纵时归零 driverPawn 的 Pitch/Roll；严禁在服务器端改写远程客机 AutonomousProxy 的旋转（防客机与服务器打架抽搐/原地转圈）
    if S.driverIsLocal and driverRot and (math.abs(driverRot.Pitch or 0.0) > 0.5 or math.abs(driverRot.Roll or 0.0) > 0.5) then
        pcall(function()
            S.driverPawn:K2_SetActorRotation({ Pitch = 0.0, Yaw = driverRot.Yaw, Roll = 0.0 }, false)
        end)
    end

    S.currentYaw = driverRot and driverRot.Yaw or S.currentYaw
    -- 低通平滑速度 + 静止死区 + 移动模式迟滞，保持灭杀员脚步动画顺滑
    local rawVx = math.max(-1200.0, math.min(1200.0, vx or 0.0))
    local rawVy = math.max(-1200.0, math.min(1200.0, vy or 0.0))
    do
        local rs = math.sqrt(rawVx * rawVx + rawVy * rawVy)
        local moving = S.syncMovingLatch == true
        if moving then
            if rs < 35.0 then moving = false end
        else
            if rs > 70.0 then moving = true end
        end
        S.syncMovingLatch = moving
        if not moving then
            rawVx, rawVy = 0.0, 0.0
        end
    end
    local a = 0.35
    S.smoothVx = (S.smoothVx or 0.0) + (rawVx - (S.smoothVx or 0.0)) * a
    S.smoothVy = (S.smoothVy or 0.0) + (rawVy - (S.smoothVy or 0.0)) * a
    if math.abs(rawVx) < 1.0 and math.abs(rawVy) < 1.0 and math.abs(S.smoothVx) < 25.0 and math.abs(S.smoothVy) < 25.0 then
        S.smoothVx, S.smoothVy = 0.0, 0.0
    end
    local vxClamped = S.smoothVx
    local vyClamped = S.smoothVy
    if dcmcMode == 3 and math.abs(vz or 0.0) > 120.0 then
        S.fallTicks = (S.fallTicks or 0) + 1
    else
        S.fallTicks = 0
    end
    local syncMoveMode = ((S.fallTicks or 0) >= 6) and 3 or 1
    local syncVz = (syncMoveMode == 3) and math.max(-500.0, math.min(500.0, vz or 0.0)) or 0.0

    if S.mode == "attach" then
        if S.attached and config.disableExtermSmoothSyncOnAttach ~= false then
            pcall(function()
                local ss = S.exterm.SmoothSync
                if isValidObj(ss) and ss:IsComponentTickEnabled() == true then
                    setExtermSmoothSyncEnabled(S.exterm, false)
                end
            end)
        end
        local accX, accY = 0.0, 0.0
        pcall(function()
            local dcmc = S.driverPawn.CharacterMovement
            local acc = dcmc.Acceleration
            if acc then accX, accY = acc.X or 0.0, acc.Y or 0.0 end
        end)
        if math.abs(accX) < 1.0 and math.abs(accY) < 1.0 then
            local spd = math.sqrt(vxClamped * vxClamped + vyClamped * vyClamped)
            if spd > 20.0 then
                accX, accY = vxClamped / spd * 2048.0, vyClamped / spd * 2048.0
            end
        end
        pcall(function()
            local ecmc = S.exterm.CharacterMovement
            if isValidObj(ecmc) then
                local syncVel = { X = vxClamped, Y = vyClamped, Z = syncVz }
                ecmc.Velocity = syncVel
                pcall(function() ecmc.Acceleration = { X = accX, Y = accY, Z = 0.0 } end)
                pcall(function() ecmc.LastUpdateVelocity = syncVel end)
                pcall(function()
                    local root = S.exterm:K2_GetRootComponent()
                    if isValidObj(root) then root.ComponentVelocity = syncVel end
                end)
                -- 绝不在挂载期调用 ecmc:SetMovementMode(...)（UE5 内部会重新开启 CMC Tick！），直接赋值枚举并保持 Tick 关闭
                if ecmc.MovementMode ~= syncMoveMode then
                    ecmc.MovementMode = syncMoveMode
                end
                pcall(function()
                    if ecmc:IsComponentTickEnabled() == true then
                        ecmc:SetComponentTickEnabled(false)
                    end
                end)
            end
        end)
        pcall(function()
            local exRot = S.exterm:K2_GetActorRotation()
            local yawDelta = math.abs((((exRot.Yaw - S.currentYaw + 540.0) % 360.0) - 180.0))
            local root = S.exterm:K2_GetRootComponent()
            local rel = isValidObj(root) and root.RelativeLocation or nil
            if rel then
                local relOff = math.abs(rel.X or 0.0) + math.abs(rel.Y or 0.0) + math.abs((rel.Z or 0.0) - S.zOffset)
                if relOff > (config.lockCameraCenter ~= false and 2.0 or 12.0) then
                    S.exterm:K2_SetActorRelativeLocation({ X = 0.0, Y = 0.0, Z = S.zOffset }, false, {}, true)
                end
            end
            if yawDelta > 0.3 or math.abs(exRot.Pitch or 0.0) > 0.3 or math.abs(exRot.Roll or 0.0) > 0.3 then
                S.exterm:K2_SetActorRotation({ Pitch = 0.0, Yaw = S.currentYaw, Roll = 0.0 }, false)
            end
        end)
        if S.flashlightHidden then
            skills.enforceFlashlightDrift(S.exterm, true)
        end
    else
        local targetPos = { X = driverLoc.X, Y = driverLoc.Y, Z = driverLoc.Z + S.zOffset }
        if S.lastSyncedPos then
            local hdx = targetPos.X - S.lastSyncedPos.X
            local hdy = targetPos.Y - S.lastSyncedPos.Y
            local hStep = math.sqrt(hdx * hdx + hdy * hdy)
            local zStep = targetPos.Z - S.lastSyncedPos.Z
            if hStep < 120.0 and math.abs(zStep) > 180.0 then
                targetPos.Z = S.lastSyncedPos.Z + (zStep > 0 and 45.0 or -45.0)
            end
        end
        S.lastSyncedPos = { X = targetPos.X, Y = targetPos.Y, Z = targetPos.Z }

        pcall(function()
            S.exterm:K2_SetActorLocation(targetPos, false, {}, true)
        end)
        pcall(function()
            S.exterm:K2_SetActorRotation({ Pitch = 0.0, Yaw = S.currentYaw, Roll = 0.0 }, false)
        end)
        pcall(function()
            local ecmc = S.exterm.CharacterMovement
            if isValidObj(ecmc) then
                ecmc.Velocity = { X = vxClamped, Y = vyClamped, Z = syncVz }
                -- 绝不在挂载期调用 ecmc:SetMovementMode(...)（UE5 内部会重新开启 CMC Tick！），直接赋值枚举并保持 Tick 关闭
                if ecmc.MovementMode ~= syncMoveMode then
                    ecmc.MovementMode = syncMoveMode
                end
                pcall(function()
                    if ecmc:IsComponentTickEnabled() == true then
                        ecmc:SetComponentTickEnabled(false)
                    end
                end)
            end
        end)
    end

    -- 无插件队友原版动作触发技能：左键/叫唤 = 抓捕攻击；蹲下 = 空手捡起 / 有物扔出
    local sk = config.skills
    if sk and sk.teammateTriggers then
        local crouched = false
        local montagePlaying = false
        pcall(function() crouched = S.driverPawn.bIsCrouched == true end)
        pcall(function()
            local mesh = S.driverPawn.Mesh
            if isValidObj(mesh) then
                local anim = mesh:GetAnimInstance()
                if isValidObj(anim) then
                    montagePlaying = anim:IsAnyMontagePlaying() == true
                end
            end
        end)

        local cdSec = ticksToSec(sk.cooldownTicks or 35)
        local nowClk = os.clock()
        if not S.immobilized and (nowClk - (S.lastSkillClock or -100.0)) >= cdSec then
            if montagePlaying and not S.prevMontagePlaying then
                S.lastSkillClock = nowClk
                if skills.getCarriedRaccoon(S.exterm, S.driverName) ~= nil then
                    if config.instantCageJail ~= false then tryInstantJail(false) else startJailHandoff() end
                else
                    S.attackWindowTicks = 65
                    skills.attack(S.exterm, S.driverName, S.currentYaw, S.driverPawn)
                end
            elseif crouched and not S.prevCrouched then
                S.lastSkillClock = nowClk
                local known, holding = skills.isHoldingItem(S.exterm)
                if (known and holding) or S.holdingItem == true then
                    alerts.notifySelfAction(1.8)
    skills.throwItem(S.exterm, S.driverName, S.currentYaw, S, S.driverPawn)
                elseif skills.getCarriedRaccoon(S.exterm, S.driverName) ~= nil then
                    if config.instantCageJail ~= false then tryInstantJail(false) else startJailHandoff() end
                else
                    skills.pickUpItem(S.exterm, S, S.driverPawn)
                end
            end
        end
        S.prevCrouched = crouched
        S.prevMontagePlaying = montagePlaying
    end
end

-- ---------------------------------------------------------------- 技能入口

local function isBossSkillBlocked()
    if not isBossControlFrozen(S.exterm) then return false end
    util.notify(S.bossRelayTarget and "副 Boss Joe 正在破门出击..."
        or string.format("Boss %s 已被击败，等待浣熊撤离...", bossfight.getBossLabel(S.exterm)))
    return true
end

local function checkSkillReady(skillName, specificCdTicks, label)
    if not S.active or S.mapLoading or not isValidObj(S.exterm) then
        util.notify("请先按 P 附身灭杀员后再使用技能")
        return false
    end
    local sk = config.skills or {}
    local now = os.clock()
    local jitterSlack = S.driverIsLocal and 0.0 or 0.18
    local globalCdSec = math.max(0.10, ticksToSec(sk.cooldownTicks or 20) - jitterSlack)
    if (now - (S.lastSkillClock or -100.0)) < globalCdSec then
        if not S.driverIsLocal then
            util.log("[Skill] 拒绝 %s: 全局冷却中 (%.2fs)", tostring(skillName), globalCdSec - (now - (S.lastSkillClock or -100.0)))
        end
        return false
    end
    if skillName and type(specificCdTicks) == "number" and specificCdTicks > 0 then
        local cdSec = math.max(0.15, ticksToSec(specificCdTicks) - jitterSlack)
        local lastT = (S.skillLastClocks and S.skillLastClocks[skillName]) or -100.0
        local elapsed = now - lastT
        if elapsed < cdSec then
            local remSec = cdSec - elapsed
            if cdSec >= 1.9 and remSec >= 0.48 then
                util.notify(string.format("%s冷却中（剩余 %.1f 秒）", label or "技能", remSec))
            elseif not S.driverIsLocal then
                util.log("[Skill] 拒绝 %s: 独立冷却中 (剩 %.2fs)", tostring(skillName), remSec)
            end
            return false
        end
    end
    S.lastSkillClock = now
    if skillName then
        S.skillLastClocks = S.skillLastClocks or {}
        S.skillLastClocks[skillName] = now
    end
    return true
end

function M.skillAttack()
    if isBossSkillBlocked() then return end
    if S.active and anticamp.isPenalized() then
        util.notify("守门惩罚中：暂时无法抓捕（请离开撤离/任务点）")
        return
    end
    local sk = config.skills or {}
    if not checkSkillReady("attack", balance.scaleCooldownTicks("attack", sk.attackCooldownTicks or 85), "抓捕/攻击") then return end
    if S.jailHandoffTicks > 0 then return end
    if S.immobilized then
        util.notify("灭杀员当前处于受击/被扑/眩晕硬直，无法行动")
        return
    end
    if skills.getCarriedRaccoon(S.exterm, S.driverName) ~= nil then
        if config.instantCageJail ~= false then
            tryInstantJail(false)
        else
            startJailHandoff()
        end
        return
    end
    S.attackWindowTicks = 65
    skills.attack(S.exterm, S.driverName, S.currentYaw, S.driverPawn)
end

function M.skillKick()
    if isBossSkillBlocked() then return end
    if not S.active or S.mapLoading or not isValidObj(S.exterm) then
        util.notify("请先按 P 附身灭杀员后再使用技能")
        return
    end
    if S.immobilized then
        util.notify("灭杀员当前处于受击/被扑/眩晕硬直，无法行动")
        return
    end
    local sk = config.skills or {}
    local maxCombo = sk.kickComboMax or 2
    local jitterSlack = S.driverIsLocal and 0.0 or 0.18
    local comboGapSec = math.max(0.15, ticksToSec(sk.kickComboGapTicks or 22) - jitterSlack)
    local comboWinSec = ticksToSec(sk.kickComboWindowTicks or 125) + jitterSlack
    local kickCdSec = math.max(0.30, ticksToSec(balance.scaleCooldownTicks("kick", sk.kickCooldownTicks or 110)) - jitterSlack)
    local nc = config.netComp or {}
    local useKickJitter = (nc.enabled ~= false) and (nc.kickGlobalJitterSlack ~= false)
    local now = os.clock()

    -- 二连踢打完后的冷却检查（使用真实墙钟时间）
    if now < (S.kickCooldownUntilClock or 0.0) then
        local remSec = (S.kickCooldownUntilClock or 0.0) - now
        if not S.driverIsLocal then
            util.log("[Skill] 拒绝 kick: 踢击冷却中 (剩 %.2fs)", remSec)
        end
        if remSec >= 0.4 then
            util.notify(string.format("踢击冷却中（剩余 %.1f 秒）", remSec))
        end
        return
    end

    local cnt = S.kickComboCount or 0
    if cnt > 0 and (now - (S.kickComboLastClock or -100.0)) > comboWinSec then
        cnt = 0
    end
    if cnt > 0 then
        local elapsed = now - (S.kickComboLastClock or -100.0)
        if elapsed < comboGapSec then
            if not S.driverIsLocal then
                util.log("[Skill] 拒绝 kick: 连击间隔未到 (剩 %.2fs)", comboGapSec - elapsed)
            end
            return
        end
    else
        local globalCdSec = ticksToSec(sk.cooldownTicks or 20)
        if useKickJitter then
            globalCdSec = math.max(0.10, globalCdSec - jitterSlack)
        end
        local elapsed = now - (S.lastSkillClock or -100.0)
        if elapsed < globalCdSec then
            if not S.driverIsLocal then
                util.log("[Skill] 拒绝 kick: 全局冷却中 (剩 %.2fs)", globalCdSec - elapsed)
            end
            return
        end
    end

    S.lastSkillClock = now
    cnt = cnt + 1
    if cnt >= maxCombo then
        S.kickComboCount = 0
        S.kickComboLastClock = now
        S.kickCooldownUntilClock = now + kickCdSec
    else
        S.kickComboCount = cnt
        S.kickComboLastClock = now
    end

    alerts.notifySelfAction(1.0)
    skills.kick(S.exterm, S.driverName, S.currentYaw, S.driverPawn, function(ticks)
        S.kickWindowTicks = ticks or 110
        M.setExtermKickOverlapTemp(true)
    end)
end

function M.skillPickUp()
    if isBossSkillBlocked() then return end
    if not S.active or S.mapLoading or not isValidObj(S.exterm) then
        util.notify("请先按 P 附身灭杀员后再使用技能")
        return
    end
    if S.jailHandoffTicks > 0 then
        endJailHandoff("cancelled")
        return
    end
    local sk = config.skills or {}
    if not checkSkillReady("pickUp", sk.pickUpCooldownTicks or 40, "拾取/入笼") then return end
    if S.immobilized then
        util.notify("灭杀员当前处于受击/被扑/眩晕硬直，无法行动")
        return
    end
    if skills.getCarriedRaccoon(S.exterm, S.driverName) ~= nil then
        if config.instantCageJail ~= false then
            tryInstantJail(false)
        else
            startJailHandoff()
        end
        return
    end
    skills.pickUpItem(S.exterm, S, S.driverPawn)
end

function M.skillThrow()
    if isBossSkillBlocked() then return end
    local sk = config.skills or {}
    if not checkSkillReady("throwItem", sk.throwCooldownTicks or 60, "投掷") then return end
    if S.immobilized then
        util.notify("灭杀员当前处于受击/被扑/眩晕硬直，无法行动")
        return
    end
    alerts.notifySelfAction(1.8)
    skills.throwItem(S.exterm, S.driverName, S.currentYaw, S, S.driverPawn)
end

function M.skillFlashlight()
    if not S.active or S.mapLoading or not isValidObj(S.exterm) then
        util.notify("请先按 P 附身灭杀员后再使用技能")
        return
    end
    skills.toggleFlashlight(S.exterm, S)
end

function M.isLocalExterminator()
    return (S.active and S.driverIsLocal) == true
end

--- 读取远程客机的网络延迟（毫秒）；UE5 PlayerState 优先用 GetPingInMilliseconds，回退 CompressedPing*4
local function getRemotePingMs(pc)
    local ms = nil
    pcall(function()
        local ps = pc.PlayerState
        if not isValidObj(ps) then return end
        pcall(function()
            local v = ps:GetPingInMilliseconds()
            if type(v) == "number" and v > 0 then ms = v end
        end)
        if not ms then
            pcall(function()
                local c = ps.CompressedPing
                if type(c) == "number" and c > 0 then ms = c * 4.0 end
            end)
        end
    end)
    return ms
end

--- 根据客机技能包携带的元数据构造本次技能的远程提示（镜头朝向 + 按延迟补偿的判定距离）
local function buildRemoteHint(pc, meta)
    local nc = config.netComp or {}
    if nc.enabled == false then return nil end
    local hint = {}
    if nc.sendAim ~= false and type(meta) == "table" and type(meta.aimYaw) == "number" then
        hint.aimYaw = meta.aimYaw
        hint.aimPitch = meta.aimPitch or 0.0
    end
    local pingMs = getRemotePingMs(pc)
    if pingMs then
        local extra = pingMs * (nc.rangePerPingMs or 0.25)
        hint.extraRange = math.max(0.0, math.min(nc.maxExtraRange or 60.0, extra))
        hint.pingMs = pingMs
    end
    return hint
end

--- 在注入远程提示的作用域内执行房主端技能，执行后立即清除（防止串用到房主本机操纵或下一次技能）
local function runRemoteSkillWithHint(hint, fn)
    skills.setRemoteHint(hint)
    util.runQuietNotify(fn)
    skills.setRemoteHint(nil)
end

function M.handleRemoteSkill(pc, skillName, meta)
    if not S.active or S.mapLoading or not isValidObj(pc) or not isValidObj(S.driverPC) then
        return
    end
    if fullNameOf(pc) ~= fullNameOf(S.driverPC) then
        return
    end
    local hint = nil
    if skillName ~= "clientReady" then
        hint = buildRemoteHint(pc, meta)
    end
    util.log("[RPC 技能] 客机 [%s] 触发 %s (proto=%s aim=%s ping=%s extra=%s)",
        tostring(S.driverDisplayName), tostring(skillName),
        tostring(type(meta) == "table" and meta.proto or nil),
        (hint and hint.aimYaw) and string.format("%.1f/%.1f", hint.aimYaw, hint.aimPitch or 0.0) or "nil",
        (hint and hint.pingMs) and string.format("%.0fms", hint.pingMs) or "nil",
        (hint and hint.extraRange) and string.format("%.0f", hint.extraRange) or "nil")
    if skillName == "clientReady" then
        if not S.driverIsLocal and not S.clientReadyReceived and isValidObj(S.driverPawn) and isValidObj(S.exterm) then
            if isBossControlFrozen(S.exterm) then return end
            S.clientReadyReceived = true
            forceExitDriverRagdoll(S.driverPawn)
            pcall(function()
                local cmc = S.driverPawn.CharacterMovement
                if isValidObj(cmc) and cmc.Velocity and math.abs(cmc.Velocity.Z or 0.0) > 1200.0 then
                    cmc.Velocity = { X = 0.0, Y = 0.0, Z = 0.0 }
                end
            end)
            -- v0.69 版本握手：客机 Mod 版本与房主不一致时在房主屏幕提示（不阻断接管，避免旧客机直接无法游玩）
            local nc = config.netComp or {}
            local remoteProto = type(meta) == "table" and meta.proto or nil
            if nc.enabled ~= false and nc.warnVersionMismatch ~= false then
                if remoteProto ~= netbridge.PROTO then
                    local remoteVer = netbridge.formatProto(remoteProto)
                    util.log("[VersionCheck] 版本不一致：房主 v%s (proto=%d)，客机 [%s] %s", tostring(config.version),
                        netbridge.PROTO, tostring(S.driverDisplayName), remoteVer)
                    util.notify(string.format("注意：Mod 协议不一致。房主 v%s (proto=%d)，客机 [%s] %s，请双方更新到同一版本",
                        tostring(config.version), netbridge.PROTO, tostring(S.driverDisplayName), remoteVer))
                else
                    util.log("[VersionCheck] 客机 [%s] 版本一致 (proto=%d)", tostring(S.driverDisplayName), netbridge.PROTO)
                end
            end
            local okCap, addedH = setDriverCapsuleMatched(S.driverPawn, S.exterm, true)
            if okCap then
                local dh = getCapsuleHalfHeight(S.driverPawn)
                local eh = getCapsuleHalfHeight(S.exterm)
                S.zOffset = (dh and eh) and (eh - dh) or 0.0
                local preZ, postZ = 0.0, 0.0
                local liftedPos
                local reliable = config.reliableClientCapLift ~= false
                pcall(function()
                    local loc = S.driverPawn:K2_GetActorLocation()
                    if loc then
                        local baseLoc = loc
                        local target = S.remoteSpawnTarget
                        if config.syncRemoteSpawnToExterm ~= false and target then
                            local dx, dy, dz = loc.X - target.X, loc.Y - target.Y, loc.Z - target.Z
                            if dx * dx + dy * dy + dz * dz > 160.0 * 160.0 then
                                baseLoc = target
                                pcall(function() S.driverPawn.SmoothSync:clearBuffer() end)
                            end
                        end
                        preZ = baseLoc.Z or 0.0
                        postZ = preZ
                        if (addedH or 0.0) > 10.0 then
                            if reliable then
                                local standLoc = S.remoteExtermStandLoc or body.getLoc(S.exterm)
                                local fromPreZ = preZ + addedH + 10.0
                                local fromStandZ = standLoc and (standLoc.Z - S.zOffset + 6.0) or fromPreZ
                                postZ = math.max(fromPreZ, fromStandZ)
                            else
                                postZ = preZ + addedH + 14.0
                            end
                        end
                        liftedPos = { X = baseLoc.X, Y = baseLoc.Y, Z = postZ }
                        if reliable or (addedH or 0.0) > 10.0 then
                            S.driverPawn:K2_SetActorLocation(liftedPos, false, {}, true)
                        end
                    end
                end)
                if reliable then
                    pcall(function()
                        local cmc = S.driverPawn.CharacterMovement
                        if isValidObj(cmc) then
                            local vel = cmc.Velocity
                            cmc.Velocity = { X = vel and vel.X or 0.0, Y = vel and vel.Y or 0.0, Z = 0.0 }
                        end
                    end)
                end
                if S.mode == "attach" then
                    pcall(function()
                        -- 同帧重挂强制刷新 UE5 AttachmentReplication.LocationOffset 到 5.6，确保客机与观战视角全部收到新偏移而非旧 116.0
                        local curLoc = S.driverPawn:K2_GetActorLocation()
                        local curRot = S.driverPawn:K2_GetActorRotation()
                        S.exterm:K2_DetachFromActor(1, 1, 1)
                        if curLoc then
                            S.exterm:K2_SetActorLocation({ X = curLoc.X, Y = curLoc.Y, Z = curLoc.Z + S.zOffset }, false, {}, true)
                        end
                        S.exterm:K2_AttachToActor(S.driverPawn, FName("None"), 1, 1, 1, false)
                        S.exterm:K2_SetActorRelativeLocation({ X = 0.0, Y = 0.0, Z = S.zOffset }, false, {}, true)
                        S.exterm:K2_SetActorRelativeRotation({ Pitch = 0.0, Yaw = 0.0, Roll = 0.0 }, false, {}, true)
                        local root = S.exterm:K2_GetRootComponent()
                        if isValidObj(root) then root:SetUsingAbsoluteRotation(true) end
                        if curRot then
                            S.exterm:K2_SetActorRotation({ Pitch = 0.0, Yaw = curRot.Yaw, Roll = 0.0 }, false)
                        end
                        pcall(function() S.exterm:FlushNetDormancy() end)
                        pcall(function() S.exterm:ForceNetUpdate() end)
                        pcall(function() S.driverPawn:ForceNetUpdate() end)
                    end)
                end
                local liftedWarp = false
                -- 协议 111 客机可能对握手后的 Warp 再次上抬，沿用原有复制流程。
                if reliable and config.syncRemoteSpawnToExterm ~= false and liftedPos
                    and type(remoteProto) == "number" and remoteProto >= 112 then
                    liftedWarp = pcall(function()
                        S.driverPawn["Warp Raccoon to Position Int"](S.driverPawn, liftedPos)
                    end)
                    pcall(function() S.driverPawn.SmoothSync:clearBuffer() end)
                    pcall(function() S.driverPawn.SmoothSync:Teleport() end)
                    pcall(function() S.driverPawn:FlushNetDormancy() end)
                    pcall(function() S.driverPawn:ForceNetUpdate() end)
                end
                util.log("[RPC 握手] 客机 [%s] clientReady 已收到，房主先行放大胶囊体并上抬 Z=%.1f->%.1f (zOffset=%.1f liftedWarp=%s)",
                    tostring(S.driverDisplayName), preZ, postZ, S.zOffset, tostring(liftedWarp))
            end
            S.remoteSpawnTarget = nil
            S.remoteExtermStandLoc = nil
        end
    elseif skillName == "attack" then
        runRemoteSkillWithHint(hint, function() M.skillAttack() end)
    elseif skillName == "kick" then
        runRemoteSkillWithHint(hint, function() M.skillKick() end)
    elseif skillName == "pickUp" then
        runRemoteSkillWithHint(hint, function() M.skillPickUp() end)
    elseif skillName == "throwItem" then
        runRemoteSkillWithHint(hint, function() M.skillThrow() end)
    elseif skillName == "flashlight" then
        runRemoteSkillWithHint(hint, function() M.skillFlashlight() end)
    elseif skillName == "rage" then
        runRemoteSkillWithHint(hint, function() M.skillRage() end)
    elseif skillName == "placeTrap" then
        runRemoteSkillWithHint(hint, function() M.skillPlaceTrap(hint) end)
    else
        local eIdx = tonumber(string.match(tostring(skillName or ""), "^emote(%d+)$"))
        if eIdx and eIdx >= 1 and eIdx <= 8 then
            runRemoteSkillWithHint(hint, function() M.skillEmote(eIdx) end)
        end
    end
end

function M.skillRage()
    if isBossSkillBlocked() then return end
    local sk = config.skills or {}
    if not checkSkillReady("rage", balance.scaleCooldownTicks("rage", sk.rageCooldownTicks or 750), "暴怒/挣脱") then return end
    skills.rage(S.exterm, S.extermController, S.driverName)
end

function M.skillPlaceTrap(remoteHintOverride)
    if isBossSkillBlocked() then return false end
    if not S.active or S.mapLoading or _G.DGEX_MAP_LOADING then
        if S.driverIsLocal then util.notify("请先按 P 附身灭杀员后再使用技能") end
        return false
    end
    if not isValidObj(S.exterm) then
        if S.driverIsLocal then
            util.notify("请先按 P 附身灭杀员后再使用技能")
            return false
        end
        return tactical.placeMousetrap({ driverPC = S.driverPC, driverPawn = S.driverPawn })
    end

    local aimYaw = S.currentYaw
    if remoteHintOverride and type(remoteHintOverride.aimYaw) == "number" then
        aimYaw = remoteHintOverride.aimYaw
    elseif S.driverIsLocal and isValidObj(S.driverPawn) then
        pcall(function()
            local yaw = S.driverPawn:GetControlRotation().Yaw
            if type(yaw) == "number" then aimYaw = yaw end
        end)
    end

    return tactical.placeMousetrap({
        exterm = S.exterm,
        driverPawn = S.driverPawn,
        driverPC = S.driverPC,
        driverIsLocal = S.driverIsLocal == true,
        currentYaw = S.currentYaw,
        aimYaw = aimYaw,
        immobilized = S.immobilized == true,
        carrying = skills.getCarriedRaccoon(S.exterm, S.driverName) ~= nil,
        jailHandoff = (S.jailHandoffTicks or 0) > 0,
        flashlightHidden = skills.isFlashlightDesiredHidden(S.exterm),
    })
end

function M.skillEmote(idx)
    if isBossSkillBlocked() then return end
    if not S.active or S.mapLoading or not isValidObj(S.exterm) then return end
    if S.immobilized or (S.jailHandoffTicks or 0) > 0 then return end
    if not checkSkillReady("emote", 30, "动作") then return end
    S.emoteWindowTicks = 220 -- 约 3.5 秒允许播放，移动时自动打断
    skills.playEmote(S.exterm, idx)
end

-- ---------------------------------------------------------------- 换图 / 无缝切换（Retry Mission）处理

local function resetAllMapState()
    emotewheel.reset()
    balance.reset()
    bossfight.reset()
    S.isBossMap = nil
    S.bossRelayTarget, S.bossRelayReadyAt, S.bossRelayPlayer = nil, nil, nil
    S.bossCoopScaledFor = nil
    tactical.reset()
    telemetry.resetActive()
    pcall(compatcheck.reset)
    S.compatAlwaysChecked = false
    S.compatMissionChecked = false
    S.compatMissionWaitSince = nil
    S.prevDriverLoc, S.prevDriverClock = nil, nil
    S.remoteSpawnTarget = nil
    S.remoteExtermStandLoc = nil
    exitPreMatchWait(false, true)
    clearPreWaitState()
    netbridge.resetHost()
    netbridge.resetClient()
    stealth.reset()
    coopscale.reset()
    anticamp.reset()
    alerts.reset()
    huntfeel.reset()
    hud.reset()
    hints.reset()
    skills.resetCache()
    S.raccoonProbed = false
    S.hatProbed = false
    S.autoAssignedThisMap = false
    S.extermDisconnectedFallbackAI = false
    S.disconnectCheckSoon = false
    S.lastKnownOnlineCount = nil
    S.driverPSFull = nil
    S.preWaitPSFull = nil
    S.arrivalDetectedTick = nil
    S.arrivalDetectedClock = nil
    S.mapBaselineCaptured = false
    S.bossFallbackNotified = false
    S.preplacedExterms = {}
    S.roundMode = nil
    S.menuState = nil
    S.menuRemindTick = 0
    S.lobbyMissionUiOpen = false
    S.lobbyWatchTick = 0
    S.menuOpenedByMissionUI = false
    S.lobbyPromptClock = 0.0
    S.lobbyPostSelectWaitMode = false
    S.lobbyBossRequestedUntil = nil
    S.lobbyMissionPickedAt = nil
    S.mapEnteredClock = nil
    S.prevCarryHintActive = false
    S.prevHandHintActive = false
    S.pickedPlayerPCFull = nil
    S.pickedPlayerName = nil
    S.emoteWindowTicks = 0
    S.emoteMenuTicks = 0
    S.idleTickCount = 0
    S.cachedHostCheck = nil
    S.selectedPlayerIdx = 1
    S.selectedExtermIdx = 1
end

lobbyflow.init({
    S = S,
    listPlayers = function() return M.listPlayers() end,
    isHostAuthority = isHostAuthority,
    getActiveWorldGameState = getActiveWorldGameState,
    exitPreMatchWait = exitPreMatchWait,
    isLocalExterminator = function() return M.isLocalExterminator() end,
    skillEmote = function(idx) return M.skillEmote(idx) end,
})

dcfallback.init({
    S = S,
    listPlayers = function(worldName) return M.listPlayers(worldName) end,
    detach = function(...) return M.detach(...) end,
    isInWorld = isInWorld,
    enterPreMatchWait = enterPreMatchWait,
    exitPreMatchWait = exitPreMatchWait,
    drawUniformPlayerIdx = drawUniformPlayerIdx,
})

travelguard.init({
    S = S,
    detach = function(skipWrites, disconnected) return M.detach(skipWrites, disconnected) end,
    exitPreMatchWait = exitPreMatchWait,
    resetAllMapState = resetAllMapState,
    isActive = function() return S.active end,
    installDisconnectHook = dcfallback.installDisconnectHook,
    installLobbyMissionHook = lobbyflow.installLobbyMissionHook,
})

function M.onSeamlessTravelStart(reason)
    return travelguard.onSeamlessTravelStart(reason)
end

function M.installTravelHook()
    return travelguard.installTravelHook()
end

function M.pollSeamlessTravelResume()
    return travelguard.pollSeamlessTravelResume()
end

function M.onMapLoading()
    return travelguard.onMapLoading()
end

function M.onMapLoaded()
    return travelguard.onMapLoaded()
end

function M.isWaitingSeamlessResume()
    return travelguard.isWaitingSeamlessResume()
end

-- ---------------------------------------------------------------- 二期准备：函数与组件扫描

local function scanClassFunctions(obj, label, filterKeywords)
    if not isValidObj(obj) then
        util.log("%s 无效，跳过扫描", label)
        return
    end
    local all = {}
    local highlighted = {}
    local ok = pcall(function()
        local cls = obj:GetClass()
        cls:ForEachFunction(function(fn)
            if not fn then return end
            local fname = "?"
            pcall(function() fname = fn:GetFName():ToString() end)
            if fname == "?" then
                pcall(function() fname = util.shortName(fn:GetFullName()) end)
            end
            local params = {}
            pcall(function()
                fn:ForEachProperty(function(prop)
                    local pname = "?"
                    pcall(function() pname = util.shortName(prop:GetFullName()) end)
                    params[#params + 1] = pname
                end)
            end)
            local sig = string.format("%s(%s)", fname, table.concat(params, ", "))
            all[#all + 1] = sig

            local lo = string.lower(fname)
            for _, kw in ipairs(filterKeywords) do
                if lo:find(kw, 1, true) then
                    highlighted[#highlighted + 1] = sig
                    break
                end
            end
        end)
    end)
    if not ok then
        util.log("%s 函数扫描失败", label)
        return
    end
    table.sort(highlighted)
    table.sort(all)
    util.log("=== %s 重点匹配函数 (%d) ===", label, #highlighted)
    for _, sig in ipairs(highlighted) do
        util.log("  [HIT] %s", sig)
    end
    if label == "BP_Exterminator_C" then
        util.log("=== %s 全部 UFunction (%d) ===", label, #all)
        for _, sig in ipairs(all) do
            util.log("  %s", sig)
        end
    end
end

function M.probeMapGates()
    local refPawn = nil
    pcall(function()
        local pc = util.findLocalPC()
        if isValidObj(pc) then refPawn = pc.Pawn end
    end)
    local cnt = coopscale.probeMapGates(refPawn)
    util.notify(string.format("已扫描当前地图门类与多人机关（%d 类，详情见 UE4SS.log）", cnt or 0))
    return cnt
end

function M.dumpExterminatorInfo()
    -- 无论灭杀员是否已刷出，按 K 均先扫描当前地图门类与多人协作机关（支持单机直接抓仓库门）
    local refPawn = nil
    pcall(function()
        local pc = util.findLocalPC()
        if isValidObj(pc) then refPawn = pc.Pawn end
    end)
    local gateHits = coopscale.probeMapGates(refPawn)

    local targetExterm = isValidObj(S.exterm) and S.exterm or nil
    if not targetExterm then
        local exterms = M.listExterminators()
        if #exterms > 0 then
            local idx = math.min(math.max(S.selectedExtermIdx, 1), #exterms)
            targetExterm = exterms[idx].actor
        end
    end

    if not isValidObj(targetExterm) then
        util.notify(string.format("已扫描全图门/机关 (%d 类写入日志；当前暂无灭杀员)", gateHits or 0))
        return
    end

    local players = M.listPlayers()
    if #players > 0 then
        local dh = getCapsuleHalfHeight(players[1].pawn)
        local eh = getCapsuleHalfHeight(targetExterm)
        util.log("胶囊体信息: RaccoonHalf=%s ExterminatorHalf=%s 推荐Z偏移=%s",
            tostring(dh), tostring(eh), (dh and eh) and tostring(eh - dh) or "未知")
    end

    local kw = {
        "grab", "catch", "carry", "throw", "drop", "kick", "attack", "hit",
        "punch", "slam", "cage", "jail", "flash", "light", "chase", "target", "state",
        "stun", "stunned", "ragdoll", "anim", "montage", "server", "multicast",
    }
    scanClassFunctions(targetExterm, "BP_Exterminator_C", kw)

    local ctrl = nil
    pcall(function() ctrl = targetExterm:GetController() end)
    if isValidObj(ctrl) then
        scanClassFunctions(ctrl, "ExterminatorAIController", kw)
    end

    -- 输出重点技能函数的参数类型，以及灭杀员身上的 AnimMontage 属性
    local inspectFns = {
        "Server_PlayAttackMontageOnClients",
        "Server_AttemptToAttackRaccoon",
        "PickUpItem_Int",
        "ItemScan",
        "Server_ThrowItem",
    }
    pcall(function()
        local cls = targetExterm:GetClass()
        for _, fnName in ipairs(inspectFns) do
            local fnObj = nil
            pcall(function()
                cls:ForEachFunction(function(fn)
                    if fnObj then return end
                    local n = "?"
                    pcall(function() n = fn:GetFName():ToString() end)
                    if n == fnName then fnObj = fn end
                end)
            end)
            if fnObj then
                local typed = {}
                pcall(function()
                    fnObj:ForEachProperty(function(prop)
                        local pn, pc = "?", "?"
                        pcall(function() pn = util.shortName(prop:GetFullName()) end)
                        pcall(function() pc = prop:GetClass():GetFName():ToString() end)
                        typed[#typed + 1] = string.format("%s:%s", pn, pc)
                    end)
                end)
                util.log("参数类型 %s(%s)", fnName, table.concat(typed, ", "))
            end
        end

        local montages = {}
        cls:ForEachProperty(function(prop)
            local pn = nil
            pcall(function() pn = util.shortName(prop:GetFullName()) end)
            if pn then
                local lo = string.lower(pn)
                if lo:find("montage", 1, true) or lo:find("attack", 1, true) then
                    local okV, val = pcall(function() return targetExterm[pn] end)
                    if okV and isValidObj(val) then
                        montages[#montages + 1] = string.format("%s=%s", pn, util.shortName(fullNameOf(val) or "?"))
                    end
                end
            end
        end)
        if #montages > 0 then
            util.log("AnimMontage/Attack 对象属性: %s", table.concat(montages, ", "))
        end
    end)

    -- 同步输出灭杀员 AnimInstance（AnimBP_Human_C）函数与属性，便于排查客机动画驱动逻辑
    pcall(function()
        local mesh = targetExterm.Mesh
        local anim = isValidObj(mesh) and mesh:GetAnimInstance() or nil
        if isValidObj(anim) then
            local acn = classNameOf(anim) or "AnimBP"
            local aFns = {}
            anim:GetClass():ForEachFunction(function(fn)
                local n = nil
                pcall(function() n = fn:GetFName():ToString() end)
                if not n then return end
                local ps = {}
                pcall(function()
                    fn:ForEachProperty(function(pr)
                        local pn = nil
                        pcall(function() pn = util.shortName(pr:GetFullName()) end)
                        if pn then ps[#ps + 1] = pn end
                    end)
                end)
                aFns[#aFns + 1] = string.format("%s(%s)", n, util.trim(table.concat(ps, ", "), 420))
            end)
            util.log("=== %s 函数 (%d) ===", acn, #aFns)
            for _, line in ipairs(aFns) do
                util.log("  [AnimBP] %s", line)
            end
        end
    end)

    util.notify("灭杀员函数与组件已扫描并写入 UE4SS.log")
end

return M
