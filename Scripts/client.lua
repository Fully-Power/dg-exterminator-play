-- DGExterminatorPlay :: client.lua
-- 客机端伴随运行时：当房主将本客机玩家接管为灭杀员时自动识别并接管本机视角、
-- 幽灵碰撞忽略、防爬墙、受控硬直同步、其余浣熊视觉屏蔽，并通过 netbridge 发送技能键。
local util = require("util")
local config = require("config")
local stealth = require("stealth")
local netbridge = require("netbridge")
local anticamp = require("anticamp")
local inputblock = require("inputblock")
local coopscale = require("coopscale")
local alerts = require("alerts")
local skills = require("skills")
local hints = require("hints")
local previewcam = require("previewcam")

local M = {}
local exitClientMode, restoreObservedExterms

local C = {
    active = false,
    preWaitActive = false,
    preWaitPC = nil,
    preWaitPawn = nil,
    preWaitPawnName = nil,
    preWaitSavedSpeed = nil,
    preWaitEnteredClock = 0,
    preWaitPendingPC = nil,
    preWaitHandoff = false,
    myPC = nil,
    myPawn = nil,
    myPawnName = nil,
    exterm = nil,
    extermName = nil,
    exitGraceTicks = 0,
    tickCount = 0,
    lastSkillClock = -100.0,
    skillLastClocks = {},
    kickComboCount = 0,
    kickComboLastClock = -100.0,
    kickCooldownUntilClock = 0.0,
    emoteMenuUntilClock = 0.0,
    everAttached = false,
    detachedHiddenTicks = 0,
    jailHandoffLocal = false,
    immobilized = false,
    immobilizedReason = nil,
    controlSpeed = config.controlSpeed,

    savedArmLen = nil,
    savedTargetOffset = nil,
    savedSpeed = nil,
    savedJumpMaxCount = nil,
    savedPreventWallclimb = nil,
    savedClimbSpeed = nil,
    savedClimbSprintBoost = nil,
    savedClimbBools = nil,
    savedActionBools = nil,
    lockedActionTargets = nil,
    targetArmLen = nil,
    targetCamOffset = nil,
    savedCamDist = nil,
    targetCamDist = nil,
    savedCamOffset = nil,
    savedExtermSmoothMode = nil,
    savedDoColTest = nil,
    savedProbeSize = nil,
    camProbeCh = nil,
    extermSavedCamComps = nil,
    camDiagAtClock = nil,
    hatStaminaSaved = nil,
    pendingClearHandAt = nil,
    savedCapProfile = nil,
    savedCapOverlap = nil,
    savedMeshCol = nil,
    savedMeshOverlap = nil,
    savedExtraComps = nil,
    savedCanBeDamaged = nil,
    savedExtermOverlapComps = nil,
    savedCapRadius = nil,
    savedCapHalfHeight = nil,
    targetCapRadius = nil,
    targetCapHalfHeight = nil,
    savedStepHeight = nil,
    waitingHostCapSync = false,
    capSyncStartClock = 0.0,
    capSyncInitZ = nil,
    pendingWarpFlush = nil,
    capDiagAtClock = nil,
    expectedRelZ = nil,
    smoothedExterms = {},
    campPenaltyApplied = false,
    clientCoopMirrorActive = false,
    vanillaMirrorActive = false,
    disconnectedDrivers = {},
    predict = nil,
    predictLogged = false,
}

local function isValidObj(obj)
    if not obj then return false end
    local ok, valid = pcall(function() return obj:IsValid() == true end)
    return ok and valid
end

local function ticksToSec(ticks)
    return (ticks or 0) * (config.syncIntervalMs or 16) / 1000.0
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

local function isPawnHidden(pawn)
    if not isValidObj(pawn) then return false end
    local hidden = false
    pcall(function() hidden = pawn:IsHidden() == true end)
    if not hidden then
        pcall(function() hidden = pawn.bHidden == true end)
    end
    return hidden
end

local function getAllExterminatorsClient()
    local out = {}
    local seen = {}
    local classes = { config.exterminatorClass }
    if type(config.extraExterminatorClasses) == "table" then
        for _, extra in ipairs(config.extraExterminatorClasses) do
            if type(extra) == "string" and extra ~= "" and extra ~= config.exterminatorClass then
                classes[#classes + 1] = extra
            end
        end
    end
    for _, clsName in ipairs(classes) do
        pcall(function()
            local list = FindAllOf(clsName)
            if not list then return end
            for _, ex in pairs(list) do
                if isValidObj(ex) then
                    local fn = fullNameOf(ex) or ""
                    if fn ~= "" and not fn:find("Default__", 1, true) and not seen[fn] then
                        seen[fn] = true
                        out[#out + 1] = ex
                    end
                end
            end
        end)
    end
    return out
end

local function findTakeoverExterm(myPawn)
    if not isValidObj(myPawn) then return nil end
    local myName = fullNameOf(myPawn)
    if not myName then return nil end

    local list = getAllExterminatorsClient()
    if #list == 0 then return nil end

    -- 第一轮：直接匹配 Attach 到本客机浣熊上的灭杀员
    for _, ex in ipairs(list) do
        if isValidObj(ex) then
            local parent = nil
            pcall(function() parent = ex:GetAttachParentActor() end)
            if isValidObj(parent) and fullNameOf(parent) == myName then
                return ex
            end
        end
    end

    -- 等待期的隐藏 Pawn 可能碰巧靠近原版灭杀员，hybrid 识别先等房主确认交接。
    if (C.preWaitActive or C.preWaitPendingPC) and not C.preWaitHandoff then return nil end
    -- 第二轮：hybrid 模式下，当本机浣熊已被房主隐藏且位于某灭杀员附近（XY<=220, |Z差|<=220）时识别接管
    if not isPawnHidden(myPawn) then return nil end
    local myLoc = nil
    pcall(function() myLoc = myPawn:K2_GetActorLocation() end)
    if not myLoc then return nil end

    local bestEx, bestDist = nil, 1e12
    for _, ex in ipairs(list) do
        if isValidObj(ex) then
            pcall(function()
                local exLoc = ex:K2_GetActorLocation()
                local dx = exLoc.X - myLoc.X
                local dy = exLoc.Y - myLoc.Y
                local dz = exLoc.Z - myLoc.Z
                local xy = math.sqrt(dx * dx + dy * dy)
                if xy <= 220.0 and math.abs(dz) <= 220.0 and xy < bestDist then
                    bestDist = xy
                    bestEx = ex
                end
            end)
        end
    end
    return bestEx
end

local function getCapsuleDims(actor)
    local sr, sh, ur, uh = nil, nil, nil, nil
    pcall(function()
        local cap = actor.CapsuleComponent
        if isValidObj(cap) then
            local ok1, v1 = pcall(function() return cap:GetScaledCapsuleRadius() end)
            local ok2, v2 = pcall(function() return cap:GetScaledCapsuleHalfHeight() end)
            local ok3, v3 = pcall(function() return cap:GetUnscaledCapsuleRadius() end)
            local ok4, v4 = pcall(function() return cap:GetUnscaledCapsuleHalfHeight() end)
            if ok1 and type(v1) == "number" and v1 > 0 then sr = v1 end
            if ok2 and type(v2) == "number" and v2 > 0 then sh = v2 end
            if ok3 and type(v3) == "number" and v3 > 0 then ur = v3 end
            if ok4 and type(v4) == "number" and v4 > 0 then uh = v4 end
        end
    end)
    return sr, sh, ur, uh
end

local function setLocalCapsuleMatched(myPawn, exterm, enabled)
    if not isValidObj(myPawn) then return false, 0.0 end
    if enabled then
        if config.matchExtermCapsule == false or not isValidObj(exterm) then
            return false, 0.0
        end
        local dSR, dSH, dUR, dUH = getCapsuleDims(myPawn)
        local eSR, eSH = getCapsuleDims(exterm)
        if not (dSR and dSH and dUR and dUH and eSR and eSH) then
            return false, 0.0
        end
        C.savedCapRadius = dUR
        C.savedCapHalfHeight = dUH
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
                local tl = myPawn.Timeline_8
                if isValidObj(tl) then tl:Stop() end
            end)
            local cap = myPawn.CapsuleComponent
            if isValidObj(cap) then
                pcall(function() myPawn:UnCrouch(false) end)
                cap:SetCapsuleSize(targetUR, targetUH, false)
            end
        end)
        if okResize then
            C.targetCapRadius = targetUR
            C.targetCapHalfHeight = targetUH
            pcall(function()
                local dcmc = myPawn.CharacterMovement
                local ecmc = exterm.CharacterMovement
                if isValidObj(dcmc) then
                    if isValidObj(ecmc) and type(ecmc.MaxStepHeight) == "number" and type(dcmc.MaxStepHeight) == "number" then
                        if ecmc.MaxStepHeight > dcmc.MaxStepHeight then
                            C.savedStepHeight = dcmc.MaxStepHeight
                            dcmc.MaxStepHeight = ecmc.MaxStepHeight
                        end
                    end
                    if type(dcmc.CrouchedHalfHeight) == "number" then
                        C.savedCrouchedHalfHeight = dcmc.CrouchedHalfHeight
                        dcmc.CrouchedHalfHeight = targetUH
                    end
                    pcall(function()
                        local nav = dcmc.NavAgentProps
                        if nav ~= nil and type(nav.bCanCrouch) == "boolean" then
                            C.savedCanCrouch = nav.bCanCrouch
                            nav.bCanCrouch = false
                        end
                    end)
                end
            end)
            util.log("[Client] 胶囊体匹配灭杀员: orig=(%.1f, %.1f) -> target=(%.1f, %.1f) extermScaled=(%.1f, %.1f)",
                dUR, dUH, targetUR, targetUH, eSR, eSH)
            return true, goalScaledH - dSH
        end
        return false, 0.0
    else
        if C.savedCapRadius and C.savedCapHalfHeight then
            pcall(function()
                local cap = myPawn.CapsuleComponent
                if isValidObj(cap) then
                    cap:SetCapsuleSize(C.savedCapRadius, C.savedCapHalfHeight, false)
                end
            end)
        end
        pcall(function()
            local dcmc = myPawn.CharacterMovement
            if isValidObj(dcmc) then
                if C.savedStepHeight ~= nil then
                    dcmc.MaxStepHeight = C.savedStepHeight
                end
                if C.savedCrouchedHalfHeight ~= nil then
                    dcmc.CrouchedHalfHeight = C.savedCrouchedHalfHeight
                end
                if C.savedCanCrouch ~= nil then
                    pcall(function()
                        local nav = dcmc.NavAgentProps
                        if nav ~= nil then nav.bCanCrouch = C.savedCanCrouch end
                    end)
                end
            end
        end)
        C.savedCapRadius = nil
        C.savedCapHalfHeight = nil
        C.targetCapRadius = nil
        C.targetCapHalfHeight = nil
        C.savedStepHeight = nil
        C.savedCrouchedHalfHeight = nil
        C.savedCanCrouch = nil
        return true, 0.0
    end
end

local EXTERM_CAM_IGNORE_COMPS = {
    "CapsuleComponent",
    "Mesh",
    "HeadHitZone",
    "Broom",
    "Flashlight",
    "HeadgearMesh",
    "PickedUpItemRightHand",
    "PickedUpItemRightHandGlow",
    "BeltItemMesh",
    "ChestItemMesh",
    "vol_Interaction",
}

local function applyExtermCamProbeIgnore(exterm, probeCh, saveList)
    if not isValidObj(exterm) or type(probeCh) ~= "number" then return end
    for _, compName in ipairs(EXTERM_CAM_IGNORE_COMPS) do
        pcall(function()
            local comp = exterm[compName]
            if isValidObj(comp) then
                if saveList ~= nil then
                    local okR, origResp = pcall(function() return comp:GetCollisionResponseToChannel(probeCh) end)
                    if okR and origResp ~= nil then
                        saveList[#saveList + 1] = { comp = comp, resp = origResp }
                    end
                end
                pcall(function() comp:SetCollisionResponseToChannel(probeCh, 0) end)
            end
        end)
    end
end

local function restoreExtermCamProbeIgnore(probeCh, saveList)
    if type(probeCh) ~= "number" or type(saveList) ~= "table" then return end
    for _, e in ipairs(saveList) do
        if isValidObj(e.comp) and e.resp ~= nil then
            pcall(function() e.comp:SetCollisionResponseToChannel(probeCh, e.resp) end)
        end
    end
end

local function forceExitLocalRagdoll(myPawn)
    if not isValidObj(myPawn) then return end
    local wasRag = false
    pcall(function() wasRag = (myPawn.Ragdolled == true) end)
    local meshSim = false
    pcall(function()
        local mesh = myPawn.Mesh
        if isValidObj(mesh) and mesh:IsSimulatingPhysics() == true then
            meshSim = true
        end
    end)
    if not wasRag and not meshSim then return end
    pcall(function() myPawn:ExitKnockedOutState_Int() end)
    pcall(function() myPawn:HandleEndRagdoll() end)
    pcall(function() myPawn:MC_EndKnockoutRaccoon() end)
    pcall(function() myPawn:OC_ExitKnockedOutState() end)
    pcall(function() myPawn.Ragdolled = false end)
    pcall(function()
        local mesh = myPawn.Mesh
        if isValidObj(mesh) then
            pcall(function() mesh:SetAllBodiesSimulatePhysics(false) end)
            pcall(function() mesh:SetSimulatePhysics(false) end)
        end
    end)
    pcall(function()
        local cmc = myPawn.CharacterMovement
        if isValidObj(cmc) then
            cmc.Velocity = { X = 0.0, Y = 0.0, Z = 0.0 }
            pcall(function() cmc:SetMovementMode(1, 0) end)
        end
    end)
    pcall(function()
        local arm = myPawn.SpringArm
        if isValidObj(arm) then
            arm:K2_SetRelativeLocation({ X = 0.0, Y = 0.0, Z = 0.0 }, false, {}, true)
        end
    end)
    util.log("[Client] 已在接管/运行期强制退出本机布娃娃物理 (wasRag=%s meshSim=%s)", tostring(wasRag), tostring(meshSim))
end

local function setLocalExtermSmoothSync(exterm, enabled)
    if config.disableExtermSmoothSyncOnAttach == false then return false end
    local ok, ss = pcall(function() return exterm.SmoothSync end)
    if not ok or not isValidObj(ss) then return false end

    if enabled then
        pcall(function() ss:SetComponentTickEnabled(true) end)
        pcall(function() ss:Activate(true) end)
        pcall(function() ss:enableSmoothSync(true) end)
        pcall(function() ss:clearBuffer() end)
        pcall(function() ss:Teleport() end)
    else
        pcall(function() ss:clearBuffer() end)
        pcall(function() ss:enableSmoothSync(false) end)
        pcall(function() ss:Deactivate() end)
        pcall(function() ss:SetComponentTickEnabled(false) end)
    end
    return true
end

local function setLocalGhostPhysics(myPawn, myPawnName, exterm, enabled)
    if not isValidObj(myPawn) then return end
    if enabled then
        pcall(function()
            local cap = myPawn.CapsuleComponent
            if isValidObj(cap) then
                pcall(function() C.savedCapProfile = cap:GetCollisionProfileName() end)
                pcall(function() C.savedCapOverlap = cap:GetGenerateOverlapEvents() end)
                pcall(function() cap:SetGenerateOverlapEvents(false) end)
                pcall(function() cap:SetCollisionResponseToAllChannels(0) end)
                pcall(function() cap:SetCollisionResponseToChannel(0, 2) end) -- ECC_WorldStatic = Block
                pcall(function() cap:SetCollisionResponseToChannel(1, 2) end) -- ECC_WorldDynamic = Block
                -- 绝不把 channel 5 (ECC_PhysicsBody) 设为 Block：exterm.Mesh 本身就是 ECC_PhysicsBody，且客机物理道具与服务器存在延迟差，
                -- 阻挡 channel 5 会触发 Chaos 穿模弹射飞天与 ClientAdjustPosition 回弹瞬移！
                if isValidObj(exterm) then
                    pcall(function() cap:IgnoreActorWhenMoving(exterm, true) end)
                end
            end
        end)
        pcall(function()
            local mesh = myPawn.Mesh
            if isValidObj(mesh) then
                pcall(function() C.savedMeshCol = mesh:GetCollisionEnabled() end)
                pcall(function() C.savedMeshOverlap = mesh:GetGenerateOverlapEvents() end)
                pcall(function() mesh:SetCollisionEnabled(0) end)
                pcall(function() mesh:SetGenerateOverlapEvents(false) end)
                pcall(function() mesh:SetVisibility(false, false) end)
                pcall(function() mesh:SetHiddenInGame(true, false) end)
            end
        end)
        pcall(function()
            if type(myPawn.bCanBeDamaged) == "boolean" then
                C.savedCanBeDamaged = myPawn.bCanBeDamaged
                myPawn.bCanBeDamaged = false
            end
        end)

        local extras = {}
        local capName = fullNameOf(myPawn.CapsuleComponent)
        local meshName = fullNameOf(myPawn.Mesh)
        pcall(function()
            myPawn:GetClass():ForEachProperty(function(prop)
                local pn, pc = nil, nil
                pcall(function() pn = util.shortName(prop:GetFullName()) end)
                pcall(function() pc = prop:GetClass():GetFName():ToString() end)
                if not pn or pc ~= "ObjectProperty" then return end
                local okVal, comp = pcall(function() return myPawn[pn] end)
                if not okVal or not isValidObj(comp) then return end
                local cname = fullNameOf(comp)
                if not cname or cname == capName or cname == meshName then return end
                local okOwn, own = pcall(function() return comp:GetOwner() end)
                if not okOwn or not isValidObj(own) or (myPawnName and fullNameOf(own) ~= myPawnName) then return end
                local okCol, col = pcall(function() return comp:GetCollisionEnabled() end)
                local okOv, ov = pcall(function() return comp:GetGenerateOverlapEvents() end)
                if okCol or okOv then
                    extras[#extras + 1] = {
                        comp = comp,
                        col = okCol and col or 0,
                        overlap = okOv and (ov == true) or false,
                    }
                    pcall(function() comp:SetCollisionEnabled(0) end)
                    pcall(function() comp:SetGenerateOverlapEvents(false) end)
                end
            end)
        end)
        C.savedExtraComps = extras

        if isValidObj(exterm) then
            pcall(function()
                local ecap = exterm.CapsuleComponent
                if isValidObj(ecap) then
                    pcall(function() ecap:IgnoreActorWhenMoving(myPawn, true) end)
                end
            end)
            pcall(function()
                local emesh = exterm.Mesh
                if isValidObj(emesh) then
                    pcall(function() emesh:IgnoreActorWhenMoving(myPawn, true) end)
                end
            end)
            pcall(function()
                local ecmc = exterm.CharacterMovement
                if isValidObj(ecmc) then
                    if type(ecmc.GravityScale) == "number" then
                        C.savedExtermGravity = ecmc.GravityScale
                        ecmc.GravityScale = 0.0
                    end
                    if type(ecmc.NetworkSmoothingMode) == "number" then
                        C.savedExtermSmoothMode = ecmc.NetworkSmoothingMode
                        ecmc.NetworkSmoothingMode = 0 -- ENetworkSmoothingMode::Disabled（消除 SimulatedProxy 网格插值卡顿/拖尾）
                    end
                    ecmc.MovementMode = 1
                    pcall(function() ecmc:SetComponentTickEnabled(false) end)
                end
            end)
            pcall(function()
                local root = exterm:K2_GetRootComponent()
                if isValidObj(root) then root:SetUsingAbsoluteRotation(true) end
            end)
            pcall(function()
                C.savedExtermRepMove = (exterm.bReplicateMovement == true)
                exterm:SetReplicateMovement(false)
            end)
            setLocalExtermSmoothSync(exterm, false)
            local exOverlaps = {}
            for _, compName in ipairs({ "vol_Kick", "vol_BroomSweep" }) do
                pcall(function()
                    local comp = exterm[compName]
                    if isValidObj(comp) then
                        local okCol, col = pcall(function() return comp:GetCollisionEnabled() end)
                        local okOv, ov = pcall(function() return comp:GetGenerateOverlapEvents() end)
                        exOverlaps[#exOverlaps + 1] = {
                            comp = comp,
                            col = okCol and col or 1,
                            overlap = okOv and (ov == true) or true,
                        }
                        pcall(function() comp:SetGenerateOverlapEvents(false) end)
                        pcall(function() comp:SetCollisionEnabled(0) end)
                    end
                end)
            end
            C.savedExtermOverlapComps = exOverlaps
        end
    else
        if type(C.savedCanBeDamaged) == "boolean" then
            pcall(function() myPawn.bCanBeDamaged = C.savedCanBeDamaged end)
        end
        C.savedCanBeDamaged = nil
        pcall(function()
            local cap = myPawn.CapsuleComponent
            if isValidObj(cap) then
                if C.savedCapProfile ~= nil then
                    local okProf = pcall(function() cap:SetCollisionProfileName(C.savedCapProfile) end)
                    if not okProf then
                        for ch = 0, 5 do pcall(function() cap:SetCollisionResponseToChannel(ch, 2) end) end
                    end
                else
                    for ch = 0, 5 do pcall(function() cap:SetCollisionResponseToChannel(ch, 2) end) end
                end
                pcall(function() cap:SetGenerateOverlapEvents(C.savedCapOverlap ~= false) end)
                if isValidObj(exterm) then
                    pcall(function() cap:IgnoreActorWhenMoving(exterm, false) end)
                end
            end
        end)
        pcall(function()
            local mesh = myPawn.Mesh
            if isValidObj(mesh) then
                pcall(function() mesh:SetCollisionEnabled(C.savedMeshCol or 1) end)
                pcall(function() mesh:SetGenerateOverlapEvents(C.savedMeshOverlap == true) end)
                pcall(function() mesh:SetVisibility(true, false) end)
                pcall(function() mesh:SetHiddenInGame(false, false) end)
            end
        end)
        if type(C.savedExtraComps) == "table" then
            for _, e in ipairs(C.savedExtraComps) do
                if isValidObj(e.comp) then
                    pcall(function() e.comp:SetCollisionEnabled(e.col or 1) end)
                    pcall(function() e.comp:SetGenerateOverlapEvents(e.overlap == true) end)
                end
            end
        end
        if isValidObj(exterm) then
            pcall(function()
                local ecap = exterm.CapsuleComponent
                if isValidObj(ecap) then
                    pcall(function() ecap:IgnoreActorWhenMoving(myPawn, false) end)
                end
            end)
            pcall(function()
                local emesh = exterm.Mesh
                if isValidObj(emesh) then pcall(function() emesh:IgnoreActorWhenMoving(myPawn, false) end) end
            end)
            pcall(function()
                local root = exterm:K2_GetRootComponent()
                if isValidObj(root) then root:SetUsingAbsoluteRotation(false) end
            end)
            pcall(function()
                if C.savedExtermRepMove ~= nil then
                    exterm:SetReplicateMovement(C.savedExtermRepMove)
                else
                    exterm:SetReplicateMovement(true)
                end
            end)
            setLocalExtermSmoothSync(exterm, true)
            C.savedExtermRepMove = nil
            C.animInst = nil
            pcall(function()
                local ecmc = exterm.CharacterMovement
                if isValidObj(ecmc) then
                    if C.savedExtermGravity ~= nil then
                        ecmc.GravityScale = C.savedExtermGravity
                    end
                    if C.savedExtermSmoothMode ~= nil and type(ecmc.NetworkSmoothingMode) == "number" then
                        ecmc.NetworkSmoothingMode = C.savedExtermSmoothMode
                    end
                    pcall(function() ecmc:SetComponentTickEnabled(true) end)
                    pcall(function() ecmc:SetMovementMode(1, 0) end)
                end
            end)
            C.savedExtermGravity = nil
            C.savedExtermSmoothMode = nil
            C.smoothVx, C.smoothVy, C.syncMovingLatch, C.fallTicks = 0.0, 0.0, false, 0
            if type(C.savedExtermOverlapComps) == "table" then
                for _, e in ipairs(C.savedExtermOverlapComps) do
                    if isValidObj(e.comp) then
                        pcall(function() e.comp:SetCollisionEnabled(e.col or 1) end)
                        pcall(function() e.comp:SetGenerateOverlapEvents(e.overlap == true) end)
                    end
                end
            end
        end
        C.savedCapProfile = nil
        C.savedCapOverlap = nil
        C.savedMeshCol = nil
        C.savedMeshOverlap = nil
        C.savedExtraComps = nil
        C.savedExtermOverlapComps = nil
    end
end

local function setLocalAntiClimb(myPawn, disabled)
    if not isValidObj(myPawn) then return end
    local climbBools = { "canClimb", "CanClimb", "bCanClimb", "AllowClimb", "AllowClimbing" }
    if disabled then
        pcall(function()
            if type(myPawn.PreventWallclimb) == "boolean" then
                C.savedPreventWallclimb = myPawn.PreventWallclimb
                myPawn.PreventWallclimb = true
            end
        end)
        pcall(function()
            if type(myPawn.ClimbSpeed) == "number" then
                C.savedClimbSpeed = myPawn.ClimbSpeed
                myPawn.ClimbSpeed = 0.0
            end
        end)
        pcall(function()
            if type(myPawn.ClimbSprintBoost) == "number" then
                C.savedClimbSprintBoost = myPawn.ClimbSprintBoost
                myPawn.ClimbSprintBoost = 0.0
            end
        end)
        local savedBools = {}
        for _, propName in ipairs(climbBools) do
            pcall(function()
                local v = myPawn[propName]
                if type(v) == "boolean" then
                    savedBools[propName] = v
                    myPawn[propName] = false
                end
            end)
        end
        C.savedClimbBools = savedBools
    else
        if type(C.savedPreventWallclimb) == "boolean" then
            pcall(function() myPawn.PreventWallclimb = C.savedPreventWallclimb end)
        end
        if type(C.savedClimbSpeed) == "number" then
            pcall(function() myPawn.ClimbSpeed = C.savedClimbSpeed end)
        end
        if type(C.savedClimbSprintBoost) == "number" then
            pcall(function() myPawn.ClimbSprintBoost = C.savedClimbSprintBoost end)
        end
        if type(C.savedClimbBools) == "table" then
            for propName, val in pairs(C.savedClimbBools) do
                pcall(function() myPawn[propName] = val end)
            end
        end
        C.savedPreventWallclimb = nil
        C.savedClimbSpeed = nil
        C.savedClimbSprintBoost = nil
        C.savedClimbBools = nil
    end
end

local function setLocalActionLocked(myPawn, locked)
    if not isValidObj(myPawn) then return end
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
        pcall(function()
            myPawn:GetClass():ForEachProperty(function(prop)
                local pn, pc = nil, nil
                pcall(function() pn = util.shortName(prop:GetFullName()) end)
                pcall(function() pc = prop:GetClass():GetFName():ToString() end)
                if not pn or pc ~= "BoolProperty" then return end
                local lo = string.lower(pn)
                if isExcluded(lo) then return end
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
                    local okV, cur = pcall(function() return myPawn[pn] end)
                    if okV and type(cur) == "boolean" then
                        saved[pn] = cur
                        targets[pn] = targetVal
                        pcall(function() myPawn[pn] = targetVal end)
                    end
                end
            end)
        end)
        C.savedActionBools = saved
        C.lockedActionTargets = targets
    else
        if type(C.savedActionBools) == "table" then
            for pn, orig in pairs(C.savedActionBools) do
                pcall(function() myPawn[pn] = orig end)
            end
        end
        C.savedActionBools = nil
        C.lockedActionTargets = nil
    end
end

local function isLocalRealCarrying(exterm, myPawnName)
    if not isValidObj(exterm) then return false end
    local cr = nil
    pcall(function() cr = exterm.CarriedRaccoon end)
    if not isValidObj(cr) then return false end
    if myPawnName and fullNameOf(cr) == myPawnName then return false end
    local faceAtk = false
    pcall(function() faceAtk = (cr.CurrentlyAttachedAttacking == true) end)
    return not faceAtk
end

local function enforceLocalNoRaccoonLeftClick(myPawn)
    if not isValidObj(myPawn) then return end
    if type(C.lockedActionTargets) == "table" and not inputblock.hasBlocked() then
        for pn, targetVal in pairs(C.lockedActionTargets) do
            pcall(function()
                if myPawn[pn] ~= targetVal then
                    myPawn[pn] = targetVal
                end
            end)
        end
    end
    -- 16ms 胶囊体守卫：先停掉 BP_Raccoon::Timeline_8 并静默恢复尺寸，严禁每帧 K2_SetActorLocation 上抬（防与服务器不同步触发 ClientAdjustPosition 抽搐）
    if C.targetCapRadius and C.targetCapHalfHeight then
        pcall(function()
            pcall(function()
                local tl = myPawn.Timeline_8
                if isValidObj(tl) then tl:Stop() end
            end)
            local cap = myPawn.CapsuleComponent
            if isValidObj(cap) then
                local okH, curH = pcall(function() return cap:GetUnscaledCapsuleHalfHeight() end)
                if okH and type(curH) == "number" and curH < (C.targetCapHalfHeight - 5.0) then
                    cap:SetCapsuleSize(C.targetCapRadius, C.targetCapHalfHeight, false)
                end
            end
        end)
    end
    -- 16ms 动态移速镜像（与房主 puppet.lua 逐帧对称，零拉扯）：
    --   实时读取房主经 SetMaxWalkSpeed_Int 复制下来的 exterm.CurrentWalkSpeed，扛人/守门惩罚时每帧双向限速
    local spdChanged = false
    if isValidObj(C.exterm) then
        local repSpd = nil
        pcall(function()
            local cws = C.exterm.CurrentWalkSpeed
            if type(cws) == "number" and cws > 100.0 and cws < 1500.0 then
                repSpd = cws
            end
        end)
        if repSpd then
            spdChanged = (not C.controlSpeed) or math.abs(repSpd - C.controlSpeed) > 3.0
            C.controlSpeed = repSpd
        end
    end
    if not C.immobilized and not C.jailHandoffLocal then
        local baseSpd = C.controlSpeed or config.controlSpeed
        local carryingNow = isLocalRealCarrying(C.exterm, C.myPawnName)
        -- 严格以房主复制的 CantGrabRaccoons 作为守门限速权威信号（绝不靠客机独立计时提前/延后限速引发 ClientAdjustPosition 卡顿）
        local campRep = false
        if isValidObj(C.exterm) then
            pcall(function() campRep = (C.exterm.CantGrabRaccoons == true) end)
        end
        local clampUpper = carryingNow or campRep
        pcall(function()
            local dcmc = myPawn.CharacterMovement
            if isValidObj(dcmc) and type(dcmc.MaxWalkSpeed) == "number" then
                if spdChanged then
                    dcmc.MaxWalkSpeed = baseSpd
                elseif dcmc.MaxWalkSpeed < (baseSpd - 5.0) then
                    dcmc.MaxWalkSpeed = baseSpd
                elseif clampUpper and dcmc.MaxWalkSpeed > (baseSpd + 10.0) then
                    dcmc.MaxWalkSpeed = baseSpd
                end
            end
        end)
    end
    if C.targetCamDist then
        pcall(function()
            if type(myPawn.CameraDistance) == "number" and math.abs(myPawn.CameraDistance - C.targetCamDist) > 2.0 then
                myPawn.CameraDistance = C.targetCamDist
            end
            local co = myPawn.CameraOffset
            if co and (math.abs(co.X or 0.0) > 1.0 or math.abs(co.Y or 0.0) > 1.0 or math.abs((co.Z or 0.0) - 60.0) > 2.0) then
                myPawn.CameraOffset = { X = 0.0, Y = 0.0, Z = 60.0 }
            end
        end)
    end
    if C.targetCamOffset or C.targetCamDist then
        pcall(function()
            local arm = myPawn.SpringArm
            if isValidObj(arm) then
                if C.targetCamDist and type(arm.TargetArmLength) == "number" and math.abs(arm.TargetArmLength - C.targetCamDist) > 10.0 then
                    arm.TargetArmLength = C.targetCamDist
                end
                if type(arm.bDoCollisionTest) == "boolean" and not arm.bDoCollisionTest then
                    arm.bDoCollisionTest = true
                end
                if C.targetCamOffset then
                    local off = arm.TargetOffset
                    if off and math.abs((off.Z or 0.0) - C.targetCamOffset.Z) > 1.0 then
                        arm.TargetOffset = C.targetCamOffset
                    end
                end
            end
        end)
    end
    pcall(function()
        local mesh = myPawn.Mesh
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

local function enforceLocalAntiClimb(myPawn)
    if not isValidObj(myPawn) then return end
    pcall(function()
        if type(myPawn.PreventWallclimb) == "boolean" and not myPawn.PreventWallclimb then
            myPawn.PreventWallclimb = true
        end
        if myPawn["isClimbing?"] == true then
            myPawn["isClimbing?"] = false
        end
        if myPawn.canClimb == true then
            myPawn.canClimb = false
        end
    end)
    pcall(function()
        local cmc = myPawn.CharacterMovement
        if isValidObj(cmc) and (cmc.MovementMode == 5 or cmc.MovementMode == 6) then
            cmc:SetMovementMode(1, 0)
        end
    end)
end

local function getLocalImmobilizeReason(exterm)
    if not isValidObj(exterm) then return nil end
    local reason = nil
    pcall(function()
        if exterm.IsStunned == true then reason = "exterm.IsStunned" end
    end)
    if reason then return reason end
    pcall(function()
        if exterm.ExterminatorIsAttackAttached == true then
            local selfAtk = false
            pcall(function() selfAtk = (isValidObj(C.myPawn) and C.myPawn.CurrentlyAttachedAttacking == true) end)
            if not selfAtk then
                reason = "exterm.ExterminatorIsAttackAttached"
            end
        end
    end)
    if reason then return reason end
    pcall(function()
        if exterm.Defeated == true then reason = "exterm.Defeated" end
    end)
    return reason
end

local function resyncClientHandVisual(exterm)
    if not isValidObj(exterm) then return end
    pcall(function() exterm:OnRep_ItemHeldRightHand() end)
    pcall(function()
        local meshComp = exterm.PickedUpItemRightHand
        if not isValidObj(meshComp) then return end
        local sm = nil
        pcall(function() sm = meshComp.StaticMesh end)
        meshComp:SetHiddenInGame(false, true)
        meshComp:SetVisibility(true, true)
        if not isValidObj(sm) then
            local glowComp = exterm.PickedUpItemRightHandGlow
            if isValidObj(glowComp) then
                glowComp:SetVisibility(false, true)
                glowComp:SetHiddenInGame(true, true)
            end
        end
    end)
end

local function applyLocalImmobilize(myPawn, immobilized, reason)
    if not isValidObj(myPawn) then return end
    local wasImmobilized = C.immobilized
    if C.immobilized ~= immobilized then
        C.immobilized = immobilized
        C.immobilizedReason = reason
        util.log("客机受控状态变化: immobilized=%s reason=%s", tostring(immobilized), tostring(reason))
    end
    local dcmc = nil
    pcall(function() dcmc = myPawn.CharacterMovement end)
    if immobilized then
        if isValidObj(dcmc) then
            pcall(function() dcmc.MaxWalkSpeed = 0.0 end)
            pcall(function()
                local vel = dcmc.Velocity
                dcmc.Velocity = { X = 0.0, Y = 0.0, Z = vel and vel.Z or 0.0 }
            end)
        end
        pcall(function()
            if type(myPawn.JumpMaxCount) == "number" and myPawn.JumpMaxCount ~= 0 then
                myPawn.JumpMaxCount = 0
            end
        end)
    else
        if wasImmobilized == true and config.fixHeldItemDesync ~= false then
            resyncClientHandVisual(C.exterm)
        end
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
                pcall(function() dcmc.MaxWalkSpeed = C.controlSpeed or config.controlSpeed end)
            end
            pcall(function()
                if type(myPawn.JumpMaxCount) == "number" then
                    myPawn.JumpMaxCount = C.savedJumpMaxCount or 1
                end
            end)
        end
    end
end

local function setLocalHatAndStaminaReset(myPawn, myPC, enabled)
    if not isValidObj(myPawn) then return end
    local ps = nil
    if isValidObj(myPC) then
        pcall(function() ps = myPC.PlayerState end)
    end
    if not isValidObj(ps) then
        pcall(function() ps = myPawn.PlayerState end)
    end
    if enabled then
        local saved = {}
        if isValidObj(ps) then
            pcall(function()
                if type(ps.BonusMaxStamina) == "number" then
                    saved.ps = ps
                    saved.bonusMaxStamina = ps.BonusMaxStamina
                    if ps.BonusMaxStamina ~= 0.0 then
                        ps.BonusMaxStamina = 0.0
                        pcall(function() ps:OnRep_BonusMaxStamina() end)
                    end
                end
            end)
        end
        pcall(function()
            if type(myPawn.MaximumStamina) == "number" then
                saved.maxStamina = myPawn.MaximumStamina
                myPawn.MaximumStamina = 100.0
            end
            if type(myPawn.CurrentStamina) == "number" and myPawn.CurrentStamina > 100.0 then
                myPawn.CurrentStamina = 100.0
            end
        end)
        pcall(function() myPawn:HandleClearWornHat() end)
        pcall(function() myPawn:TogglePassiveHatPerk("") end)
        pcall(function()
            local hm = myPawn.HatMesh
            if isValidObj(hm) then
                saved.hatMesh = hm
                pcall(function() saved.hatVis = (hm:IsVisible() == true) end)
                pcall(function() saved.hatHid = (hm.bHiddenInGame == true) end)
                pcall(function() saved.hatSM = hm.StaticMesh end)
                pcall(function() hm:SetStaticMesh(nil) end)
                pcall(function() hm:SetVisibility(false, false) end)
                pcall(function() hm:SetHiddenInGame(true, false) end)
            end
        end)
        C.hatStaminaSaved = saved
    else
        local saved = C.hatStaminaSaved
        if type(saved) == "table" then
            if isValidObj(saved.ps) and type(saved.bonusMaxStamina) == "number" then
                pcall(function()
                    saved.ps.BonusMaxStamina = saved.bonusMaxStamina
                    pcall(function() saved.ps:OnRep_BonusMaxStamina() end)
                end)
            end
            if type(saved.maxStamina) == "number" then
                pcall(function() myPawn.MaximumStamina = saved.maxStamina end)
            end
            if isValidObj(saved.hatMesh) then
                pcall(function()
                    if isValidObj(saved.hatSM) then saved.hatMesh:SetStaticMesh(saved.hatSM) end
                    saved.hatMesh:SetVisibility(saved.hatVis ~= false, false)
                    saved.hatMesh:SetHiddenInGame(saved.hatHid == true, false)
                end)
            end
        end
        C.hatStaminaSaved = nil
    end
end

local function enforceLocalHatAndStamina(myPawn, myPC)
    if not isValidObj(myPawn) then return end
    pcall(function()
        if type(myPawn.MaximumStamina) == "number" and myPawn.MaximumStamina > 100.5 then
            myPawn.MaximumStamina = 100.0
        end
        if type(myPawn.CurrentStamina) == "number" and myPawn.CurrentStamina > 100.5 then
            myPawn.CurrentStamina = 100.0
        end
    end)
    pcall(function()
        local ps = (isValidObj(myPC) and myPC.PlayerState) or myPawn.PlayerState
        if isValidObj(ps) and type(ps.BonusMaxStamina) == "number" and ps.BonusMaxStamina ~= 0.0 then
            ps.BonusMaxStamina = 0.0
            pcall(function() ps:OnRep_BonusMaxStamina() end)
        end
    end)
    pcall(function()
        local hm = myPawn.HatMesh
        if isValidObj(hm) then
            hm:SetVisibility(false, false)
            hm:SetHiddenInGame(true, false)
        end
    end)
end

local function clearLocalPreWaitPrompts(myPC, myPawn)
    if not isValidObj(myPC) then return end
    pcall(function() myPC:ClearPopupContexts_Int() end)
    pcall(function() myPC:ToggleBurrowControls_Int(false) end)
    for _, field in ipairs({ "w_ContextPopup", "W Context Popup Hint", "w_BurrowControls" }) do
        pcall(function()
            local widget = myPC[field]
            if isValidObj(widget) then
                pcall(function() widget:SetVisibility(1) end)
                pcall(function() widget:RemoveFromParent() end)
            end
        end)
    end
    if isValidObj(myPawn) then
        pcall(function()
            local ip = myPawn.InteractPrompt
            local widget = isValidObj(ip) and ip.Widget
            if isValidObj(widget) then widget:SetHiddenInGame(true, false) end
        end)
    end
end


local function hasVisiblePreWaitPrompt(pc)
    local found = false
    for _, field in ipairs({ "w_ContextPopup", "W Context Popup Hint", "w_BurrowControls" }) do
        pcall(function()
            local w = pc[field]
            if isValidObj(w) then
                local inVp = true
                pcall(function()
                    if type(w.IsInViewport) == "function" then inVp = (w:IsInViewport() == true) end
                end)
                local vis = 0
                pcall(function()
                    if type(w.GetVisibility) == "function" then vis = tonumber(w:GetVisibility()) or 0 end
                end)
                if inVp and vis ~= 1 and vis ~= 2 then found = true end
            end
        end)
    end
    return found == true
end

local function enterClientPreMatchWait(myPC)
    if C.active or C.preWaitActive or _G.DGEX_MAP_LOADING then return false end
    local ok, myPawn = pcall(function() return myPC.Pawn end)
    if not ok or classNameOf(myPawn) ~= config.raccoonClass then return false end

    local savedSpd = 320.0
    pcall(function()
        local speed = myPawn.CharacterMovement.MaxWalkSpeed
        if type(speed) == "number" and speed > 0 then savedSpd = speed end
    end)
    C.preWaitActive = true
    C.preWaitPC = myPC
    C.preWaitPawn = myPawn
    C.preWaitPawnName = fullNameOf(myPawn)
    C.preWaitSavedSpeed = savedSpd
    C.preWaitEnteredClock = os.clock()
    C.preWaitPendingPC = nil

    forceExitLocalRagdoll(myPawn)
    pcall(function() myPawn:RaccoonLockInput_Int(true) end)
    pcall(function() myPawn.CharacterMovement.MaxWalkSpeed = 0.0 end)
    if config.hideOtherRaccoonsUI ~= false then stealth.enter(C.preWaitPawnName) end
    inputblock.block()
    if config.preMatchWait and config.preMatchWait.clearBurrowPrompt ~= false then
        setLocalActionLocked(myPawn, true)
        clearLocalPreWaitPrompts(myPC, myPawn)
        util.log("[PreWait][Client] 已锁定交互探测并清理地洞/交互弹窗提示")
    end
    previewcam.start(myPC, myPawn)
    util.log("[PreWait][Client] 客机已进入灭杀员开局等待预览 (savedSpd=%.1f)", savedSpd)
    return true
end

local function exitClientPreMatchWait(forTakeover, skipWrites)
    C.preWaitPendingPC = nil
    C.preWaitHandoff = false
    if not C.preWaitActive then return end
    local pawn, savedSpd = C.preWaitPawn, C.preWaitSavedSpeed
    C.preWaitActive = false
    C.preWaitPC = nil
    C.preWaitPawn = nil
    C.preWaitPawnName = nil
    C.preWaitSavedSpeed = nil
    C.preWaitEnteredClock = 0

    previewcam.stop(skipWrites == true)
    if not skipWrites then
        if isValidObj(pawn) then
            pcall(function() pawn:RaccoonLockInput_Int(false) end)
            pcall(function() pawn.CharacterMovement.MaxWalkSpeed = savedSpd end)
            if C.savedActionBools ~= nil then setLocalActionLocked(pawn, false) end
        else
            C.savedActionBools = nil
            C.lockedActionTargets = nil
        end
        if not forTakeover then
            inputblock.restore()
            stealth.exit()
        end
    else
        C.savedActionBools = nil
        C.lockedActionTargets = nil
    end
    util.log("[PreWait][Client] 客机已退出灭杀员开局等待预览 (forTakeover=%s skipWrites=%s)",
        tostring(forTakeover == true), tostring(skipWrites == true))
end

local function dispatchPreWaitAlert(selfParam, textParam)
    if _G.DGEX_MAP_LOADING then return end
    local preWaitEnabled = config.preMatchWait and config.preMatchWait.enabled ~= false
    local disconnectEnabled = config.disconnectFallback and config.disconnectFallback.enabled ~= false
    if not preWaitEnabled and not disconnectEnabled then return end
    pcall(function()
        local selfPC = selfParam:get()
        if not isValidObj(selfPC) or selfPC:IsLocalPlayerController() ~= true then return end
        local value = textParam:get()
        local ok, text = pcall(function() return value:ToString() end)
        if not ok or type(text) ~= "string" then text = tostring(value) end
        local entering = preWaitEnabled and text:find("[灭杀员备战]", 1, true)
        local cancelling = preWaitEnabled and text:find("[备战取消]", 1, true)
        local handingOff = preWaitEnabled and text:find("[备战接管]", 1, true)
        local rem = disconnectEnabled and tonumber(string.match(text, "%[AI接管|(%d+)%]"))
        local enemyNow = disconnectEnabled and tonumber(string.match(text, "%[人数变更|(%d+)%]"))
        local opponentsLeft = disconnectEnabled and text == "所有敌方浣熊已断开连接，已自动退出灭杀员控制"
        if not (entering or cancelling or handingOff or rem or enemyNow or opponentsLeft) then return end
        local helpers = require("UEHelpers")
        local isHost = isValidObj(helpers.GetGameplayStatics():GetGameMode(selfPC))
        if isHost then return end
        if entering and not C.active and not C.preWaitActive then
            if not enterClientPreMatchWait(selfPC) then C.preWaitPendingPC = selfPC end
        elseif cancelling then
            exitClientPreMatchWait(false, false)
        elseif handingOff and (C.preWaitActive or C.preWaitPendingPC) then
            C.preWaitHandoff = true
        elseif rem or opponentsLeft then
            -- RPC 可能先于隐藏状态和挂载关系的复制，先停止同步旧操纵者。
            for _, entry in pairs(C.smoothedExterms) do
                if entry.driverName then C.disconnectedDrivers[entry.driverName] = true end
            end
            if C.active then
                if C.myPawnName then C.disconnectedDrivers[C.myPawnName] = true end
                exitClientMode(false)
            end
            if C.preWaitActive or C.preWaitPendingPC then exitClientPreMatchWait(false, false) end
            restoreObservedExterms(true)
            coopscale.applyClientVanillaMirror(rem or 1)
            C.vanillaMirrorActive = true
            if rem then
                util.log("[Disconnect][Client] 收到灭杀员掉线 AI 接管通知，已同步本地合作门人数=%d", rem)
            end
        elseif enemyNow and enemyNow >= 1 then
            if C.vanillaMirrorActive then
                coopscale.restore()
                C.vanillaMirrorActive = false
            end
            coopscale.applyClientMirror(enemyNow + 1)
            C.clientCoopMirrorActive = true
            util.log("[Disconnect][Client] 收到浣熊掉线人数变更通知，已同步本地合作门敌方浣熊数=%d", enemyNow)
        end
    end)
end

local function installPreWaitHook()
    _G.DGEX_CLIENT_PREWAIT_DISPATCH = dispatchPreWaitAlert
    if _G.DGEX_CLIENT_PREWAIT_HOOKED or type(RegisterHook) ~= "function" then return end
    local ok = pcall(function()
        RegisterHook("/Game/BP/BP_PlayerController.BP_PlayerController_C:OC_ExterminatorAlert", function(selfParam, textParam)
            if _G.DGEX_CLIENT_PREWAIT_DISPATCH then
                _G.DGEX_CLIENT_PREWAIT_DISPATCH(selfParam, textParam)
            end
        end)
    end)
    if ok then
        _G.DGEX_CLIENT_PREWAIT_HOOKED = true
        util.log("[PreWait][Client] 已挂接 OC_ExterminatorAlert")
    end
end

local function flushLocalSmoothSync(pawn)
    pcall(function() pawn.SmoothSync:clearBuffer() end)
    pcall(function() pawn.SmoothSync:Teleport() end)
    pcall(function() pawn.SmoothSync:forceStateSendNextFrame() end)
    pcall(function() pawn:ForceNetUpdate() end)
end

local function dispatchWarp(selfParam, posParam)
    if _G.DGEX_MAP_LOADING or config.syncRemoteSpawnToExterm == false then return end
    pcall(function()
        local selfPawn = selfParam:get()
        local pawnName = fullNameOf(selfPawn)
        if not pawnName then return end
        local localPC = util.findLocalPC()
        if not isValidObj(localPC) then return end
        if fullNameOf(localPC.Pawn) ~= pawnName and fullNameOf(C.myPawn) ~= pawnName then return end
        local helpers = require("UEHelpers")
        local isHost = isValidObj(helpers.GetGameplayStatics():GetGameMode(localPC))
        if isHost ~= false then return end

        local pos = posParam:get()
        local x, y, z = pos.X, pos.Y, pos.Z
        if type(x) ~= "number" or type(y) ~= "number" or type(z) ~= "number" then return end
        C.pendingWarpFlush = { x = x, y = y, z = z, clock = os.clock(), pawnName = pawnName }
    end)
end

local function installWarpHook()
    _G.DGEX_CLIENT_WARP_DISPATCH = dispatchWarp
    if _G.DGEX_CLIENT_WARP_HOOKED or type(RegisterHook) ~= "function" then return end
    local ok = pcall(function()
        RegisterHook("/Game/BP/Characters/BP_Raccoon.BP_Raccoon_C:client_SetPosition", function(selfParam, posParam)
            if _G.DGEX_CLIENT_WARP_DISPATCH then
                _G.DGEX_CLIENT_WARP_DISPATCH(selfParam, posParam)
            end
        end)
    end)
    if ok then
        _G.DGEX_CLIENT_WARP_HOOKED = true
        util.log("[RemoteSpawn][Client] 已挂接 client_SetPosition")
    end
end

local function processPendingWarpFlush(wf)
    local pawn = C.myPawn
    if not isValidObj(pawn) then
        local localPC = util.findLocalPC()
        if not isValidObj(localPC) then return end
        pcall(function() pawn = localPC.Pawn end)
    end
    if fullNameOf(pawn) ~= wf.pawnName then return end

    if C.active and C.waitingHostCapSync then
        C.capSyncInitZ = wf.z
    elseif C.active then
        local _, curSH = getCapsuleDims(pawn)
        if curSH and curSH > 80.0 then
            pcall(function()
                local curLoc = pawn:K2_GetActorLocation()
                if curLoc and math.abs(curLoc.Z - wf.z) < 25.0 then
                    local liftedZ = wf.z + (curSH - 24.0) + 14.0
                    pawn:K2_SetActorLocation({ X = curLoc.X, Y = curLoc.Y, Z = liftedZ }, false, {}, true)
                    local cmc = pawn.CharacterMovement
                    if isValidObj(cmc) then
                        local vel = cmc.Velocity
                        cmc.Velocity = { X = vel and vel.X or 0.0, Y = vel and vel.Y or 0.0, Z = 0.0 }
                    end
                end
            end)
        end
    end
    flushLocalSmoothSync(pawn)
    util.log("[RemoteSpawn][Client] 已完成客机进场点同步与 SmoothSync 刷新 (%.1f, %.1f, %.1f) active=%s waitingCap=%s",
        wf.x, wf.y, wf.z, tostring(C.active), tostring(C.waitingHostCapSync))
end

local function tickClientPreMatchWait()
    if C.preWaitPendingPC then
        if isValidObj(C.preWaitPendingPC) then
            enterClientPreMatchWait(C.preWaitPendingPC)
        else
            C.preWaitPendingPC = nil
            C.preWaitHandoff = false
        end
    end
    if not C.preWaitActive then return end
    if C.tickCount % 15 == 1 then
        local pawn, pc = C.preWaitPawn, C.preWaitPC
        local stillPossessed = false
        if isValidObj(pc) then
            pcall(function() stillPossessed = fullNameOf(pc.Pawn) == C.preWaitPawnName end)
        end
        if not isValidObj(pawn) or not stillPossessed then
            exitClientPreMatchWait(false, false)
            return
        end
        if config.preMatchWait and config.preMatchWait.clearBurrowPrompt ~= false then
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
        if os.clock() - C.preWaitEnteredClock > 2.0 and not isPawnHidden(pawn) then
            local okSpeed, speed = pcall(function() return pawn.CharacterMovement.MaxWalkSpeed end)
            if okSpeed and type(speed) == "number" and speed > 50 then
                exitClientPreMatchWait(false, false)
                return
            end
        end
    end
    if C.tickCount % 60 == 1 and config.hideOtherRaccoonsUI ~= false then stealth.refresh() end
    previewcam.tick(ticksToSec(1))
end

local function enterClientMode(myPC, myPawn, exterm)
    local myName = fullNameOf(myPawn)
    local exName = fullNameOf(exterm)
    if not myName or not exName then return end
    -- 胶囊体握手及 C.savedSpeed 的读取沿用正式接管之前的原始 Pawn 状态。
    if C.preWaitActive or C.preWaitPendingPC then exitClientPreMatchWait(true, false) end

    C.myPC = myPC
    C.myPawn = myPawn
    C.myPawnName = myName
    C.exterm = exterm
    C.extermName = exName
    C.exitGraceTicks = 0
    C.immobilized = false
    C.immobilizedReason = nil
    C.lastSkillClock = -100.0
    C.skillLastClocks = {}
    C.kickComboCount = 0
    C.kickComboLastClock = -100.0
    C.kickCooldownUntilClock = 0.0
    C.emoteMenuUntilClock = 0.0
    C.everAttached = false
    C.detachedHiddenTicks = 0
    C.jailHandoffLocal = false
    C.animDiagLogged = false
    C.animDiagCount = 0
    C.animDiagNextClock = 0.0
    C.animInst = nil
    C.savedExtermRepMove = nil
    C.flashlightHidden = false
    C.predict = nil
    C.predictLogged = false
    C.prevCarryHintActive = false
    C.prevHandHintActive = false
    -- 预热攻击蒙太奇缓存（一次性 FindAllOf("AnimMontage")），避免第一次按攻击键时卡顿
    local nc0 = config.netComp or {}
    if nc0.enabled ~= false and nc0.predictAttackMontage ~= false then
        pcall(function() skills.getAttackMontage() end)
    end
    pcall(function()
        local parent = exterm:GetAttachParentActor()
        if isValidObj(parent) and fullNameOf(parent) == myName then
            C.everAttached = true
        end
    end)
    C.savedCapRadius = nil
    C.savedCapHalfHeight = nil
    C.targetCapRadius = nil
    C.targetCapHalfHeight = nil
    C.savedStepHeight = nil
    C.savedCrouchedHalfHeight = nil
    C.savedCanCrouch = nil
    C.waitingHostCapSync = false
    C.capSyncStartClock = 0.0
    C.capSyncInitZ = nil
    C.capSyncInitRelZ = nil
    C.capDiagAtClock = nil
    C.expectedRelZ = nil

    -- 接管前先强制退出本机布娃娃物理，防止禁用 Mesh 碰撞后 Pelvis 飞天并由 Server_RagdollPelvis 瞬移至万米高空
    forceExitLocalRagdoll(myPawn)

    -- 休眠态灭杀员客机侧即刻同步唤醒（防首帧横卧挡镜头或 Zzz 粒子/关手电残留）
    if config.wakeSleepingExtermOnTakeover ~= false then
        pcall(function()
            local needWake = false
            pcall(function()
                local states = exterm.ExterminatorStates
                if states and type(states.GetArrayNum) == "function" and states:GetArrayNum() > 0 then
                    needWake = true
                elseif states and #states > 0 then
                    needWake = true
                end
            end)
            pcall(function()
                if isValidObj(exterm.SleepyZzzParticle) or isValidObj(exterm.SnoringSound) then needWake = true end
            end)
            local anim = nil
            pcall(function()
                local mesh = exterm.Mesh
                if isValidObj(mesh) then anim = mesh:GetAnimInstance() end
            end)
            if isValidObj(anim) then
                pcall(function() if anim.Asleep == true then needWake = true end end)
            end
            if needWake then
                pcall(function()
                    local states = exterm.ExterminatorStates
                    if states and type(states.Empty) == "function" then states:Empty() end
                end)
                pcall(function() exterm:HandleStateChanges() end)
                pcall(function() exterm:HideUnhideFlashlight(false) end)
                pcall(function()
                    if isValidObj(exterm.SnoringSound) then exterm.SnoringSound:K2_DestroyComponent(exterm) end
                end)
                pcall(function()
                    if isValidObj(exterm.SleepyZzzParticle) then exterm.SleepyZzzParticle:K2_DestroyComponent(exterm) end
                end)
                if isValidObj(anim) then
                    pcall(function() anim.Asleep = false end)
                    pcall(function() anim.Stirred = false end)
                end
                util.log("[WakeUp][Client] 客机同步唤醒休眠态灭杀员并恢复手电/站立")
            end
        end)
    end

    -- Host-First 胶囊体握手：先发 clientReady 让房主先行放大服务器侧胶囊体并上抬 Z，
    -- 待客机收到同步信号（exterm.RelZ 降至 <45 或房主上抬 Z）后再放大客机本地胶囊体，彻底杜绝 ClientAdjustPosition 压进地底！
    pcall(function()
        local myLoc = myPawn:K2_GetActorLocation()
        if myLoc and type(myLoc.Z) == "number" then
            C.capSyncInitZ = myLoc.Z
        end
    end)
    local initRelZ = nil
    if C.everAttached then
        pcall(function()
            local root = exterm:K2_GetRootComponent()
            if isValidObj(root) and root.RelativeLocation and type(root.RelativeLocation.Z) == "number" then
                initRelZ = root.RelativeLocation.Z
            end
        end)
    end
    netbridge.sendSkillFromClient(myPC, "clientReady")
    local addedHalfH = 0.0
    local _, curLocalSH = getCapsuleDims(myPawn)
    local localAlreadyEnlarged = (type(curLocalSH) == "number" and curLocalSH >= 80.0)
    if localAlreadyEnlarged and C.everAttached and initRelZ ~= nil and initRelZ < 45.0 then
        -- 仅热重载场景（本机胶囊体已放大）：直接校准本地 RelativeLocation.Z 并跳过等待
        local matchedCap, addH = setLocalCapsuleMatched(myPawn, exterm, true)
        if matchedCap then
            addedHalfH = addH or 0.0
            local _, dSHNew = getCapsuleDims(myPawn)
            local _, eSH = getCapsuleDims(exterm)
            C.expectedRelZ = (eSH and dSHNew) and (eSH - dSHNew) or 5.6
            pcall(function()
                exterm:K2_SetActorRelativeLocation({ X = 0.0, Y = 0.0, Z = C.expectedRelZ }, false, {}, true)
                local root = exterm:K2_GetRootComponent()
                if isValidObj(root) then root:SetUsingAbsoluteRotation(true) end
            end)
            C.capDiagAtClock = os.clock() + 1.5
        end
    else
        C.waitingHostCapSync = true
        C.capSyncStartClock = os.clock()
        C.capSyncInitRelZ = initRelZ
        local _, dSH = getCapsuleDims(myPawn)
        local _, eSH = getCapsuleDims(exterm)
        if dSH and eSH then
            addedHalfH = math.max(0.0, (eSH * 0.96) - dSH)
        end
        util.log("[Client] 已发 clientReady，等待房主先行放大胶囊体 (initAttached=%s initRelZ=%s initZ=%s localSH=%s estAddH=%.1f)",
            tostring(C.everAttached), tostring(initRelZ), tostring(C.capSyncInitZ), tostring(curLocalSH), addedHalfH)
    end

    pcall(function()
        local cmc = myPawn.CharacterMovement
        if isValidObj(cmc) and type(cmc.MaxWalkSpeed) == "number" then
            C.savedSpeed = cmc.MaxWalkSpeed
        end
    end)
    pcall(function()
        if type(myPawn.JumpMaxCount) == "number" then
            C.savedJumpMaxCount = myPawn.JumpMaxCount
        end
    end)

    local exSpeed = config.controlSpeed
    pcall(function()
        local cws = exterm.CurrentWalkSpeed
        if type(cws) == "number" and cws > 100.0 and cws < 1500.0 then
            exSpeed = cws
        else
            local ecmc = exterm.CharacterMovement
            if isValidObj(ecmc) and type(ecmc.MaxWalkSpeed) == "number" and ecmc.MaxWalkSpeed > exSpeed then
                exSpeed = ecmc.MaxWalkSpeed
            end
        end
    end)
    C.controlSpeed = exSpeed

    pcall(function()
        local cmc = myPawn.CharacterMovement
        if isValidObj(cmc) then
            cmc.MaxWalkSpeed = exSpeed
            pcall(function() cmc:SetMovementMode(1, 0) end)
        end
    end)
    pcall(function()
        local ecmc = exterm.CharacterMovement
        if isValidObj(ecmc) and type(ecmc.MaxWalkSpeed) == "number" then
            ecmc.MaxWalkSpeed = exSpeed
        end
    end)

    C.targetArmLen = nil
    C.targetCamOffset = nil
    C.savedCamDist = nil
    C.targetCamDist = nil
    C.savedCamOffset = nil
    C.savedExtermSmoothMode = nil
    C.savedSocketOffset = nil
    C.targetSocketX = nil
    C.cam = nil
    C.savedCamRel = nil
    C.targetCamRel = nil
    C.savedDoColTest = nil
    C.savedProbeSize = nil
    C.camProbeCh = nil
    C.extermSavedCamComps = nil
    C.camDiagAtClock = nil
    C.pendingClearHandAt = nil
    pcall(function()
        local targetCamDist = config.cameraArmLength or 400.0
        C.targetCamDist = targetCamDist
        if type(myPawn.CameraDistance) == "number" then
            C.savedCamDist = myPawn.CameraDistance
            myPawn.CameraDistance = targetCamDist
        end
        pcall(function()
            local co = myPawn.CameraOffset
            if co then
                C.savedCamOffset = { X = co.X or 0.0, Y = co.Y or 0.0, Z = co.Z or 60.0 }
                myPawn.CameraOffset = { X = 0.0, Y = 0.0, Z = 60.0 }
            end
        end)
        local arm = myPawn.SpringArm
        if isValidObj(arm) then
            pcall(function() arm:K2_SetRelativeLocation({ X = 0.0, Y = 0.0, Z = 0.0 }, false, {}, true) end)
            C.savedArmLen = arm.TargetArmLength
            arm.TargetArmLength = targetCamDist
            local off = arm.TargetOffset
            if off then
                C.savedTargetOffset = { X = off.X, Y = off.Y, Z = off.Z }
                -- 枢轴控制在灭杀员肩部高度（~200cm），配合原生 CameraDistance=400cm 既拉远又不穿墙/卡房顶
                local effectiveCamZ = math.max(35.0, math.min(70.0, (config.cameraOffsetZ or 155.0) - (addedHalfH or 0.0)))
                local targetOff = {
                    X = off.X,
                    Y = off.Y,
                    Z = off.Z + effectiveCamZ,
                }
                arm.TargetOffset = targetOff
                C.targetCamOffset = targetOff
            end
            if type(arm.bDoCollisionTest) == "boolean" then
                C.savedDoColTest = arm.bDoCollisionTest
                arm.bDoCollisionTest = true
            end
            if type(arm.ProbeSize) == "number" then
                C.savedProbeSize = arm.ProbeSize
                arm.ProbeSize = math.max(arm.ProbeSize, config.cameraProbeSize or 20.0)
            end
            local probeCh = nil
            pcall(function()
                if type(arm.ProbeChannel) == "number" then probeCh = arm.ProbeChannel end
            end)
            if type(probeCh) == "number" then
                C.camProbeCh = probeCh
                C.extermSavedCamComps = {}
                applyExtermCamProbeIgnore(exterm, probeCh, C.extermSavedCamComps)
            end
            C.camDiagAtClock = os.clock() + 1.5
            util.log("[ClientCam] 客机相机就绪: CameraDistance=%.1f TargetArmLength=%.1f TargetOffset.Z=+%.1f ProbeSize=%.1f ProbeCh=%s ignoredComps=%d",
                targetCamDist, tonumber(arm.TargetArmLength) or 0.0,
                (C.targetCamOffset and C.savedTargetOffset) and (C.targetCamOffset.Z - C.savedTargetOffset.Z) or 0.0,
                tonumber(arm.ProbeSize) or 0.0, tostring(probeCh),
                C.extermSavedCamComps and #C.extermSavedCamComps or 0)
        end
    end)

    setLocalAntiClimb(myPawn, true)
    setLocalActionLocked(myPawn, true)
    if config.preMatchWait and config.preMatchWait.clearBurrowPrompt ~= false then
        clearLocalPreWaitPrompts(myPC, myPawn)
    end
    setLocalHatAndStaminaReset(myPawn, myPC, true)
    inputblock.block()
    setLocalGhostPhysics(myPawn, myName, exterm, true)
    pcall(function() exterm:SetActorHiddenInGame(false) end)

    if config.hideOtherRaccoonsUI ~= false then
        stealth.enter(myName)
    end
    alerts.setLocalContext(myPC, myPawn, exterm)

    C.active = true
    skills.installFlashlightHooks()
    skills.setFlashlightDesired(exterm, false)
    util.log("客机伴随模式已激活: exterm=%s speed=%.1f", util.shortName(exName), exSpeed)
    if config.contextualHints ~= false then
        hints.onTakeoverStart(true)
    else
        util.notify("你已被选为灭杀员！按键：I抓/攻 H踢 Q捡/入笼 Y扔 T手电 G暴怒")
    end
end

exitClientMode = function(skipWrites)
    C.pendingWarpFlush = nil
    if skipWrites then inputblock.reset() else inputblock.restore() end
    if not skipWrites and isValidObj(C.myPawn) then
        pcall(function()
            if type(C.savedCamDist) == "number" then
                C.myPawn.CameraDistance = C.savedCamDist
            end
            if C.savedCamOffset then
                pcall(function() C.myPawn.CameraOffset = C.savedCamOffset end)
            end
            local arm = C.myPawn.SpringArm
            if isValidObj(arm) then
                if C.savedArmLen then arm.TargetArmLength = C.savedArmLen end
                if C.savedCamRel and isValidObj(C.cam) then
                    pcall(function() C.cam:K2_SetRelativeLocation(C.savedCamRel, false, {}, true) end)
                end
                C.cam = nil
                C.savedCamRel = nil
                C.targetCamRel = nil
                if C.savedTargetOffset then arm.TargetOffset = C.savedTargetOffset end
                if C.savedDoColTest ~= nil then arm.bDoCollisionTest = C.savedDoColTest end
                if C.savedProbeSize ~= nil then arm.ProbeSize = C.savedProbeSize end
            end
        end)
        if type(C.camProbeCh) == "number" and type(C.extermSavedCamComps) == "table" then
            restoreExtermCamProbeIgnore(C.camProbeCh, C.extermSavedCamComps)
        end
        C.extermSavedCamComps = nil
        C.savedCamOffset = nil
        C.camDiagAtClock = nil
        pcall(function()
            local cmc = C.myPawn.CharacterMovement
            if isValidObj(cmc) and C.savedSpeed then
                cmc.MaxWalkSpeed = C.savedSpeed
            end
        end)
        pcall(function()
            if type(C.myPawn.JumpMaxCount) == "number" and C.savedJumpMaxCount ~= nil then
                C.myPawn.JumpMaxCount = C.savedJumpMaxCount
            end
        end)
        setLocalHatAndStaminaReset(C.myPawn, C.myPC, false)
        setLocalActionLocked(C.myPawn, false)
        setLocalCapsuleMatched(C.myPawn, C.exterm, false)
        setLocalAntiClimb(C.myPawn, false)
        setLocalGhostPhysics(C.myPawn, C.myPawnName, C.exterm, false)
        stealth.exit()
        util.notify("灭杀员接管已结束，已恢复普通浣熊")
    else
        stealth.reset()
    end

    if skipWrites then
        anticamp.reset()
        alerts.reset()
    else
        anticamp.endSession()
        alerts.clearLocalContext()
    end
    C.campPenaltyApplied = false
    C.prevCarryHintActive = false
    C.prevHandHintActive = false
    hints.reset()
    netbridge.resetClient()
    C.active = false
    C.myPC = nil
    C.myPawn = nil
    C.myPawnName = nil
    C.exterm = nil
    C.extermName = nil
    C.exitGraceTicks = 0
    C.immobilized = false
    C.immobilizedReason = nil
    C.lastSkillClock = -100.0
    C.skillLastClocks = {}
    C.kickComboCount = 0
    C.kickComboLastClock = -100.0
    C.kickCooldownUntilClock = 0.0
    C.emoteMenuUntilClock = 0.0
    C.everAttached = false
    C.detachedHiddenTicks = 0
    C.jailHandoffLocal = false
    C.animDiagLogged = false
    C.animDiagCount = 0
    C.animDiagNextClock = 0.0
    C.animInst = nil
    C.savedExtermRepMove = nil
    C.flashlightHidden = false
    C.predict = nil
    C.predictLogged = false
    C.prevCarryHintActive = false
    C.prevHandHintActive = false
    C.savedArmLen = nil
    C.savedTargetOffset = nil
    C.targetArmLen = nil
    C.targetCamOffset = nil
    C.savedCamDist = nil
    C.targetCamDist = nil
    C.savedCamOffset = nil
    C.savedExtermSmoothMode = nil
    C.savedDoColTest = nil
    C.savedProbeSize = nil
    C.camProbeCh = nil
    C.extermSavedCamComps = nil
    C.camDiagAtClock = nil
    C.hatStaminaSaved = nil
    C.pendingClearHandAt = nil
    C.cam = nil
    C.savedCamRel = nil
    C.targetCamRel = nil
    C.savedCapProfile = nil
    C.savedCapOverlap = nil
    C.savedMeshCol = nil
    C.savedMeshOverlap = nil
    C.savedExtraComps = nil
    C.savedCanBeDamaged = nil
    C.savedExtermOverlapComps = nil
    C.savedCapRadius = nil
    C.savedCapHalfHeight = nil
    C.targetCapRadius = nil
    C.targetCapHalfHeight = nil
    C.savedStepHeight = nil
    C.savedCrouchedHalfHeight = nil
    C.savedCanCrouch = nil
    C.waitingHostCapSync = false
    C.capSyncStartClock = 0.0
    C.capSyncInitZ = nil
    C.capSyncInitRelZ = nil
    C.capDiagAtClock = nil
    C.expectedRelZ = nil
    C.savedPreventWallclimb = nil
    C.savedClimbSpeed = nil
    C.savedClimbSprintBoost = nil
    C.savedClimbBools = nil
    C.savedActionBools = nil
    C.lockedActionTargets = nil
    C.savedSpeed = nil
    C.savedJumpMaxCount = nil
    C.savedExtermGravity = nil
    C.smoothVx = 0.0
    C.smoothVy = 0.0
    C.syncMovingLatch = false
    C.fallTicks = 0
end

function M.isActive()
    return C.active == true
end

function M.isPreWaitActive()
    return C.preWaitActive == true
end

function M.previewNextCam()
    return C.preWaitActive and previewcam.nextView()
end

function M.getPreWaitStatus()
    return string.format("waiting=%s pendingPawn=%s %s",
        tostring(C.preWaitActive), tostring(C.preWaitPendingPC ~= nil), previewcam.getStatusString())
end

function M.toggleEmoteMenu()
    if not C.active then return end
    local now = os.clock()
    if now < (C.emoteMenuUntilClock or 0.0) then
        C.emoteMenuUntilClock = 0.0
        util.notify("已关闭灭杀员动作菜单")
    else
        C.emoteMenuUntilClock = now + 6.0
        util.notify("灭杀员动作(按1-8): 1-4嘲讽 5庆祝 6摸狗 7暴怒 8搜寻 (再按X取消)")
    end
end

function M.handleNumberKey(num)
    if not C.active or os.clock() >= (C.emoteMenuUntilClock or 0.0) then return false end
    if type(num) ~= "number" or num < 1 or num > 8 then return false end
    C.emoteMenuUntilClock = 0.0
    return M.triggerSkill("emote" .. tostring(num))
end

local function getExtermAnimInstance(exterm)
    local anim = nil
    pcall(function()
        local mesh = exterm.Mesh
        if isValidObj(mesh) then
            local a = mesh:GetAnimInstance()
            if isValidObj(a) then anim = a end
        end
    end)
    return anim
end

--- v0.69 客机本地预测：按下攻击键的同一帧在本机灭杀员上播放挥击动画（纯本地表现，不复制、不影响房主判定）。
--- 命中与否仍完全由房主 skills.attack 决定；房主广播回来的同名动画由 reconcileAttackPrediction 对齐进度。
local function predictLocalAttack()
    local nc = config.netComp or {}
    if nc.enabled == false or nc.predictAttackMontage == false then return end
    if not isValidObj(C.exterm) or C.jailHandoffLocal or C.immobilized then return end
    -- 扛着浣熊时攻击键 = 入笼，不预测挥击
    if isLocalRealCarrying(C.exterm, C.myPawnName) then return end
    local anim = getExtermAnimInstance(C.exterm)
    if not anim then return end
    -- 与房主空挥分支保持一致：已有蒙太奇（投掷/嘲讽/受击）在播时不打断
    local busy = false
    pcall(function() busy = anim:IsAnyMontagePlaying() == true end)
    if busy then return end
    local montage = nil
    pcall(function() montage = skills.getAttackMontage() end)
    if not isValidObj(montage) then return end
    local duration = nil
    local ok = pcall(function()
        duration = C.exterm:PlayAnimMontage(montage, 1.0, FName("None"))
    end)
    if not ok then return end
    local now = os.clock()
    local win = nc.predictMaxSec or 1.2
    if type(duration) == "number" and duration > 0.05 then
        win = math.min(win, duration)
    end
    C.predict = { montage = montage, startClock = now, untilClock = now + win, fixes = 0 }
    if not C.predictLogged then
        C.predictLogged = true
        util.log("[Predict] 本地预测挥击已启用: montage=%s duration=%s",
            util.shortName(fullNameOf(montage) or "?"), tostring(duration))
    end
end

--- 房主的 MC 广播会把同一蒙太奇从 0 秒重播（落后约半个 RTT）：检测到落后就跳回本地预测进度，避免“挥两次/卡一下”
local function reconcileAttackPrediction()
    local p = C.predict
    if not p then return end
    local now = os.clock()
    if now >= p.untilClock or not isValidObj(C.exterm) or not isValidObj(p.montage) then
        C.predict = nil
        return
    end
    local anim = getExtermAnimInstance(C.exterm)
    if not anim then
        C.predict = nil
        return
    end
    local playing = false
    pcall(function() playing = anim:Montage_IsPlaying(p.montage) == true end)
    if not playing then
        -- 被房主的命中/抓取蒙太奇替换（或已播完）：以房主为准，结束预测
        C.predict = nil
        return
    end
    local pos = nil
    pcall(function() pos = anim:Montage_GetPosition(p.montage) end)
    if type(pos) ~= "number" then return end
    local expected = now - p.startClock
    local slack = (config.netComp or {}).predictResyncSlackSec or 0.12
    if pos + slack < expected and p.fixes < 2 then
        p.fixes = p.fixes + 1
        pcall(function() anim:Montage_SetPosition(p.montage, expected) end)
        util.log("[Predict] 房主广播重播同一挥击，进度 %.2fs -> %.2fs 对齐 (#%d)", pos, expected, p.fixes)
    end
end

function M.triggerSkill(skillName)
    if not C.active or not isValidObj(C.myPC) then return false end
    local sk = config.skills or {}
    local now = os.clock()

    if C.immobilized and skillName ~= "rage" and skillName ~= "flashlight" then
        util.notify("灭杀员当前处于受击/被扑/眩晕硬直，无法行动")
        util.log("[ClientSkill] 拦截 %s: 本地硬直 (%s)", tostring(skillName), tostring(C.immobilizedReason))
        return false
    end

    if skillName == "attack" and anticamp.isPenalized() then
        util.notify("守门惩罚中：暂时无法抓捕（请离开撤离/任务点）")
        util.log("[ClientSkill] 拦截 attack: 本地守门惩罚中")
        return false
    end

    -- H 踢击支持二连踢：第一脚后约 0.35s~2.0s 内可立刻接第二脚，两脚踢完再进入冷却（使用真实墙钟时间）
    if skillName == "kick" then
        local maxCombo = sk.kickComboMax or 2
        local comboGapSec = ticksToSec(sk.kickComboGapTicks or 22)
        local comboWinSec = ticksToSec(sk.kickComboWindowTicks or 125)
        local kickCdSec = ticksToSec(sk.kickCooldownTicks or 110)
        if now < (C.kickCooldownUntilClock or 0.0) then
            local remSec = (C.kickCooldownUntilClock or 0.0) - now
            if remSec >= 0.4 then
                util.notify(string.format("踢击冷却中（剩余 %.1f 秒）", remSec))
            end
            return false
        end
        local cnt = C.kickComboCount or 0
        if cnt > 0 and (now - (C.kickComboLastClock or -100.0)) > comboWinSec then
            cnt = 0
        end
        if cnt > 0 then
            if (now - (C.kickComboLastClock or -100.0)) < comboGapSec then
                return false
            end
        else
            local globalCdSec = ticksToSec(sk.cooldownTicks or 20)
            if (now - (C.lastSkillClock or -100.0)) < globalCdSec then
                return false
            end
        end
        C.lastSkillClock = now
        cnt = cnt + 1
        if cnt >= maxCombo then
            C.kickComboCount = 0
            C.kickComboLastClock = now
            C.kickCooldownUntilClock = now + kickCdSec
        else
            C.kickComboCount = cnt
            C.kickComboLastClock = now
        end
        util.log("[ClientSkill] 发送 kick (连击 %d/%d)", cnt, maxCombo)
        return netbridge.sendSkillFromClient(C.myPC, "kick")
    end

    local globalCdSec = ticksToSec(sk.cooldownTicks or 20)
    if (now - (C.lastSkillClock or -100.0)) < globalCdSec then
        return false
    end

    local perSkillSec = nil
    local label = nil
    if skillName == "attack" then
        perSkillSec = ticksToSec(sk.attackCooldownTicks or 85)
        label = "抓捕/攻击"
    elseif skillName == "pickUp" then
        perSkillSec = ticksToSec(sk.pickUpCooldownTicks or 40)
        label = "拾取/入笼"
    elseif skillName == "throwItem" then
        perSkillSec = ticksToSec(sk.throwCooldownTicks or 60)
        label = "投掷"
    elseif skillName == "rage" then
        perSkillSec = ticksToSec(sk.rageCooldownTicks or 750)
        label = "暴怒/挣脱"
    end

    if perSkillSec and perSkillSec > 0.0 then
        local lastT = (C.skillLastClocks and C.skillLastClocks[skillName]) or -100.0
        local elapsed = now - lastT
        if elapsed < perSkillSec then
            local remSec = perSkillSec - elapsed
            if perSkillSec >= 1.9 and remSec >= 0.48 then
                util.notify(string.format("%s冷却中（剩余 %.1f 秒）", label or "技能", remSec))
            end
            return false
        end
    end

    C.lastSkillClock = now
    C.skillLastClocks = C.skillLastClocks or {}
    C.skillLastClocks[skillName] = now
    if skillName == "flashlight" and isValidObj(C.exterm) then
        skills.installFlashlightHooks()
        C.flashlightHidden = not (C.flashlightHidden == true)
        skills.setFlashlightDesired(C.exterm, C.flashlightHidden)
        local okFl = skills.applyFlashlightVisual(C.exterm, C.flashlightHidden)
        util.notify(string.format("灭杀员手电筒: %s", C.flashlightHidden and "关" or "开"))
        util.log("[ClientSkill] 本地切换手电筒 hidden=%s ok=%s", tostring(C.flashlightHidden), tostring(okFl))
    elseif skillName == "pickUp" and isValidObj(C.exterm) then
        C.pendingClearHandAt = nil
        if config.fixHeldItemDesync ~= false then
            resyncClientHandVisual(C.exterm)
        else
            pcall(function()
                local meshComp = C.exterm.PickedUpItemRightHand
                if isValidObj(meshComp) then
                    meshComp:SetHiddenInGame(false, true)
                    meshComp:SetVisibility(true, true)
                end
            end)
        end
        if C.jailHandoffLocal then
            util.notify("正在提前收回灭杀员控制...")
        end
    elseif skillName == "throwItem" and isValidObj(C.exterm) then
        if config.fixHeldItemDesync ~= false then
            resyncClientHandVisual(C.exterm)
        end
        local hasHandMesh = false
        pcall(function()
            local meshComp = C.exterm.PickedUpItemRightHand
            if isValidObj(meshComp) then
                local sm = meshComp.StaticMesh
                local vis = (meshComp:IsVisible() == true) and (meshComp.bHiddenInGame ~= true)
                hasHandMesh = isValidObj(sm) and vis
            end
        end)
        if hasHandMesh then
            util.notify("灭杀员投掷物品")
        else
            util.notify("手里没有可投掷的物品（先按 Q 捡起附近物品）")
        end
        if config.fixHeldItemDesync == false then
            C.pendingClearHandAt = os.clock() + 0.22
        end
    elseif skillName == "rage" then
        util.notify("灭杀员暴怒吼叫！")
    elseif skillName == "attack" then
        pcall(predictLocalAttack)
    else
        local eIdx = tonumber(string.match(tostring(skillName or ""), "^emote(%d+)$"))
        if eIdx and eIdx >= 1 and eIdx <= 8 then
            local labels = { "嘲讽1", "嘲讽2", "嘲讽3", "嘲讽4", "庆祝", "摸狗", "暴怒威吓", "左右搜寻" }
            util.notify(string.format("灭杀员动作 [%d] %s", eIdx, labels[eIdx] or ""))
        end
    end
    util.log("[ClientSkill] 发送 %s", tostring(skillName))
    return netbridge.sendSkillFromClient(C.myPC, skillName)
end

local function restoreSingleObservedExterm(entry, nativeAI)
    if not entry or not isValidObj(entry.exterm) then return end
    pcall(function()
        local root = entry.exterm:K2_GetRootComponent()
        if isValidObj(root) then root:SetUsingAbsoluteRotation(false) end
    end)
    pcall(function()
        if nativeAI then
            entry.exterm:SetReplicateMovement(true)
        elseif entry.repMove ~= nil then
            entry.exterm:SetReplicateMovement(entry.repMove)
        else
            entry.exterm:SetReplicateMovement(true)
        end
    end)
    if entry.smoothSyncSuspended then
        setLocalExtermSmoothSync(entry.exterm, true)
    end
    pcall(function()
        local ecmc = entry.exterm.CharacterMovement
        if isValidObj(ecmc) then
            if type(ecmc.GravityScale) == "number" then
                ecmc.GravityScale = entry.gravity or 1.0
            end
            if entry.smoothMode ~= nil and type(ecmc.NetworkSmoothingMode) == "number" then
                ecmc.NetworkSmoothingMode = entry.smoothMode
            end
            pcall(function() ecmc:SetComponentTickEnabled(true) end)
            pcall(function() ecmc:SetMovementMode(1, 0) end)
        end
    end)
    if isValidObj(entry.kickComp) then
        pcall(function() entry.kickComp:SetCollisionEnabled(entry.kickCol or 1) end)
        pcall(function() entry.kickComp:SetGenerateOverlapEvents(entry.kickOverlap == true) end)
    end
end

--- 本地同步任意灭杀员代理的走路速度/加速度/朝向（驱动客机与观战浣熊客机共用）
local function syncExtermAnimFromDriver(exterm, driverPawn, st)
    if not isValidObj(exterm) or not isValidObj(driverPawn) then return end
    pcall(function()
        local dRot = driverPawn:K2_GetActorRotation()
        local dcmc = driverPawn.CharacterMovement
        local ecmc = exterm.CharacterMovement
        if isValidObj(dcmc) and isValidObj(ecmc) then
            local vel = dcmc.Velocity
            local rawVx = math.max(-1200.0, math.min(1200.0, (vel and vel.X) or 0.0))
            local rawVy = math.max(-1200.0, math.min(1200.0, (vel and vel.Y) or 0.0))
            local vz = (vel and vel.Z) or 0.0
            local rs = math.sqrt(rawVx * rawVx + rawVy * rawVy)
            local smoothAttach = config.disableExtermSmoothSyncOnAttach ~= false
            local localDriver = smoothAttach and st == C
            if smoothAttach and not localDriver then
                -- 观察者的浣熊可能只有 SmoothSync 位置在更新，用相邻采样补足缺失的水平速度。
                local now = os.clock()
                local okLoc, loc = pcall(function() return driverPawn:K2_GetActorLocation() end)
                if okLoc and loc then
                    local prevLoc = st.prevDriverLoc
                    if rs < 5.0 and prevLoc and st.prevDriverClock then
                        local dt = now - st.prevDriverClock
                        if dt >= 0.008 and dt <= 0.15 then
                            local dvx = (loc.X - prevLoc.X) / dt
                            local dvy = (loc.Y - prevLoc.Y) / dt
                            local deltaSpeed = math.sqrt(dvx * dvx + dvy * dvy)
                            if deltaSpeed <= 1200.0 then
                                rawVx, rawVy, rs = dvx, dvy, deltaSpeed
                            end
                        end
                    end
                    st.prevDriverLoc = { X = loc.X, Y = loc.Y, Z = loc.Z }
                    st.prevDriverClock = now
                else
                    st.prevDriverLoc, st.prevDriverClock = nil, nil
                end
            end

            if localDriver then
                if rs < 3.0 then rawVx, rawVy = 0.0, 0.0 end
            else
                local stopSpeed = smoothAttach and 20.0 or 35.0
                local startSpeed = smoothAttach and 40.0 or 70.0
                local moving = st.syncMovingLatch == true
                if moving then
                    if rs < stopSpeed then moving = false end
                else
                    if rs > startSpeed then moving = true end
                end
                st.syncMovingLatch = moving
                if not moving then rawVx, rawVy = 0.0, 0.0 end
            end
            local a = localDriver and 0.65 or 0.35
            st.smoothVx = (st.smoothVx or 0.0) + (rawVx - (st.smoothVx or 0.0)) * a
            st.smoothVy = (st.smoothVy or 0.0) + (rawVy - (st.smoothVy or 0.0)) * a
            local stopped = (localDriver and rs < 3.0)
                or (not localDriver and math.abs(rawVx) < 1.0 and math.abs(rawVy) < 1.0)
            local snapSpeed = localDriver and 3.0 or 25.0
            if stopped and math.abs(st.smoothVx) < snapSpeed and math.abs(st.smoothVy) < snapSpeed then
                st.smoothVx, st.smoothVy = 0.0, 0.0
            end
            local vxClamped, vyClamped = st.smoothVx, st.smoothVy
            local accX, accY = 0.0, 0.0
            pcall(function()
                local acc = dcmc.Acceleration
                if acc then accX, accY = acc.X or 0.0, acc.Y or 0.0 end
            end)
            if math.abs(accX) < 1.0 and math.abs(accY) < 1.0 then
                local spd = math.sqrt(vxClamped * vxClamped + vyClamped * vyClamped)
                if spd > 20.0 then
                    accX, accY = vxClamped / spd * 2048.0, vyClamped / spd * 2048.0
                end
            end
            local dMode = dcmc.MovementMode
            if dMode == 3 and math.abs(vz) > 120.0 then
                st.fallTicks = (st.fallTicks or 0) + 1
            else
                st.fallTicks = 0
            end
            local syncMoveMode = ((st.fallTicks or 0) >= 6) and 3 or 1
            local syncVz = (syncMoveMode == 3) and math.max(-500.0, math.min(500.0, vz)) or 0.0
            local syncVel = { X = vxClamped, Y = vyClamped, Z = syncVz }
            local spd2D = math.sqrt(vxClamped * vxClamped + vyClamped * vyClamped)
            local inAir = (syncMoveMode == 3)

            local wantDiag = (st == C) and ((C.animDiagCount or 0) < 2) and (rs > 120.0) and (os.clock() >= (C.animDiagNextClock or 0.0))
            local preVelStr = nil
            local preAbpSpd = nil
            if wantDiag then
                preVelStr = "?"
                pcall(function()
                    local pv = exterm:GetVelocity()
                    if pv then preVelStr = string.format("(%.0f,%.0f,%.0f)", pv.X or 0, pv.Y or 0, pv.Z or 0) end
                end)
            end

            ecmc.Velocity = syncVel
            pcall(function() ecmc.Acceleration = { X = accX, Y = accY, Z = 0.0 } end)
            pcall(function() ecmc.LastUpdateVelocity = syncVel end)
            pcall(function()
                local root = exterm:K2_GetRootComponent()
                if isValidObj(root) then root.ComponentVelocity = syncVel end
            end)
            -- 绝不在客机挂载期调用 ecmc:SetMovementMode(...)（UE5 内部会重新开启 SimulatedProxy CMC Tick，
            -- 导致 SimulateMovement 每渲染帧把 Velocity 归零并让 AnimBP_Human.Speed 在 350<->0 之间高频闪烁！）
            if ecmc.MovementMode ~= syncMoveMode then
                ecmc.MovementMode = syncMoveMode
            end
            pcall(function()
                if ecmc:IsComponentTickEnabled() == true then
                    ecmc:SetComponentTickEnabled(false)
                end
                if type(ecmc.NetworkSmoothingMode) == "number" and ecmc.NetworkSmoothingMode ~= 0 then
                    ecmc.NetworkSmoothingMode = 0
                end
                if exterm.bReplicateMovement == true then
                    exterm:SetReplicateMovement(false)
                end
            end)

            if smoothAttach then
                pcall(function()
                    local ss = exterm.SmoothSync
                    if isValidObj(ss) and ss:IsComponentTickEnabled() == true then
                        setLocalExtermSmoothSync(exterm, false)
                    end
                end)
            end

            -- 同步直写 AnimBP_Human_C 的 Speed / IsInAir?，避免客机 SimulatedProxy 未更新 AnimBP 变量导致僵硬平移
            local animInst = st.animInst
            if not isValidObj(animInst) then
                pcall(function()
                    local mesh = exterm.Mesh
                    if isValidObj(mesh) then
                        animInst = mesh:GetAnimInstance()
                        st.animInst = animInst
                    end
                end)
            end
            if isValidObj(animInst) then
                if wantDiag then
                    pcall(function() preAbpSpd = animInst.Speed end)
                end
                pcall(function()
                    animInst.Speed = spd2D
                    animInst["IsInAir?"] = inAir
                    if config.wakeSleepingExtermOnTakeover ~= false then
                        if animInst.Asleep == true then animInst.Asleep = false end
                        if animInst.Stirred == true then animInst.Stirred = false end
                    end
                end)
            end

            -- 客机奔跑时采样两次动画蓝图诊断（t=0 与 t=+0.6s），并首次输出 AnimBP 函数结构以便彻底定位
            if wantDiag then
                C.animDiagCount = (C.animDiagCount or 0) + 1
                C.animDiagNextClock = os.clock() + 0.6
                C.animDiagLogged = true
                local exVelStr = "?"
                pcall(function()
                    local ev = exterm:GetVelocity()
                    if ev then exVelStr = string.format("(%.0f,%.0f,%.0f)", ev.X or 0, ev.Y or 0, ev.Z or 0) end
                end)
                local repMove = "?"
                pcall(function() repMove = tostring(exterm.bReplicateMovement) end)
                local isRepMove = "?"
                pcall(function() isRepMove = tostring(exterm:IsReplicatingMovement()) end)
                local ssTick = nil
                pcall(function()
                    local ss = exterm.SmoothSync
                    if isValidObj(ss) then ssTick = ss:IsComponentTickEnabled() end
                end)
                local abpInfo = ""
                if isValidObj(animInst) then
                    pcall(function()
                        local acn = classNameOf(animInst) or "?"
                        local props = {}
                        animInst:GetClass():ForEachProperty(function(prop)
                            if #props >= 14 then return end
                            local pn, pc = nil, nil
                            pcall(function() pn = prop:GetFName():ToString() end)
                            pcall(function() pc = prop:GetClass():GetFName():ToString() end)
                            if pn and (pc == "FloatProperty" or pc == "DoubleProperty" or pc == "BoolProperty" or pc == "ByteProperty") then
                                local lo = string.lower(pn)
                                if lo:find("speed", 1, true) or lo:find("move", 1, true) or lo:find("fall", 1, true)
                                    or lo:find("vel", 1, true) or lo:find("walk", 1, true) or lo:find("run", 1, true)
                                    or lo:find("air", 1, true) or lo:find("crouch", 1, true) or lo:find("state", 1, true) then
                                    local okV, v = pcall(function() return animInst[pn] end)
                                    if okV and (type(v) == "number" or type(v) == "boolean") then
                                        props[#props + 1] = string.format("%s=%s", pn, tostring(v))
                                    end
                                end
                            end
                        end)
                        abpInfo = string.format("ABP=%s preSpd=%s [%s]", acn, tostring(preAbpSpd), table.concat(props, ", "))
                        if C.animDiagCount == 1 then
                            animInst:GetClass():ForEachFunction(function(fn)
                                local fnName = nil
                                pcall(function() fnName = fn:GetFName():ToString() end)
                                if not fnName then return end
                                local ps = {}
                                pcall(function()
                                    fn:ForEachProperty(function(pr)
                                        local pn = nil
                                        pcall(function() pn = util.shortName(pr:GetFullName()) end)
                                        if pn then ps[#ps + 1] = pn end
                                    end)
                                end)
                                util.log("[ClientAnimBPFn] %s(%s)", fnName, util.trim(table.concat(ps, ", "), 420))
                            end)
                        end
                    end)
                end
                util.log("[ClientAnimDiag #%d] dSpd=%.0f preVel=%s ecmcVel=(%.0f,%.0f) exGetVel=%s mm=%s repMove=%s isRep=%s ssTick=%s %s",
                    C.animDiagCount, rs, tostring(preVelStr), vxClamped, vyClamped, exVelStr,
                    tostring(ecmc.MovementMode), repMove, isRepMove, tostring(ssTick), abpInfo)
            end
        end
        if dRot then
            local exRot = exterm:K2_GetActorRotation()
            local yawDelta = exRot and math.abs((((exRot.Yaw - dRot.Yaw + 540.0) % 360.0) - 180.0)) or 99.0
            if yawDelta > 0.3 or (exRot and (math.abs(exRot.Pitch or 0.0) > 0.3 or math.abs(exRot.Roll or 0.0) > 0.3)) then
                exterm:K2_SetActorRotation({ Pitch = 0.0, Yaw = dRot.Yaw, Roll = 0.0 }, false)
            end
        end
    end)
end

local function tickObservedExterms()
    for _, entry in pairs(C.smoothedExterms) do
        if isValidObj(entry.exterm) and isValidObj(entry.driverPawn) then
            local attached = false
            pcall(function()
                local par = entry.exterm:GetAttachParentActor()
                attached = isValidObj(par) and fullNameOf(par) == entry.driverName
            end)
            if attached then
                if config.disableExtermSmoothSyncOnAttach ~= false and not entry.smoothSyncSuspended then
                    entry.smoothSyncSuspended = setLocalExtermSmoothSync(entry.exterm, false)
                end
                syncExtermAnimFromDriver(entry.exterm, entry.driverPawn, entry)
            else
                if entry.smoothSyncSuspended then
                    setLocalExtermSmoothSync(entry.exterm, true)
                    entry.smoothSyncSuspended = nil
                end
                entry.prevDriverLoc, entry.prevDriverClock = nil, nil
            end
            if skills.isFlashlightDesiredHidden(entry.exterm) then
                skills.enforceFlashlightDrift(entry.exterm, true)
            end
        end
    end
end

restoreObservedExterms = function(nativeAI)
    for _, entry in pairs(C.smoothedExterms) do
        restoreSingleObservedExterm(entry, nativeAI)
    end
    C.smoothedExterms = {}
    if C.clientCoopMirrorActive then
        C.clientCoopMirrorActive = false
        coopscale.restore()
    end
end

local function smoothObservedExterms()
    local hiddenDrivers = {}
    local totalRaccoons = 0
    pcall(function()
        local rList = FindAllOf(config.raccoonClass)
        if not rList then return end
        for _, r in pairs(rList) do
            if isValidObj(r) then
                local rFull = fullNameOf(r) or ""
                if not rFull:find("Default__", 1, true) then
                    totalRaccoons = totalRaccoons + 1
                    if not isPawnHidden(r) then
                        C.disconnectedDrivers[rFull] = nil
                    elseif not C.disconnectedDrivers[rFull] then
                        local rLoc = nil
                        pcall(function() rLoc = r:K2_GetActorLocation() end)
                        hiddenDrivers[#hiddenDrivers + 1] = { pawn = r, name = rFull, loc = rLoc }
                    end
                end
            end
        end
    end)

    local authoritativePlayers = totalRaccoons
    if config.fixMultiPlayerScaling ~= false then
        pcall(function()
            local lpc = util.findLocalPC()
            local w = isValidObj(lpc) and lpc:GetWorld() or nil
            local gs = isValidObj(w) and w.GameState or nil
            if isValidObj(gs) and gs.PlayerArray and type(gs.PlayerArray.GetArrayNum) == "function" then
                local n = gs.PlayerArray:GetArrayNum()
                if type(n) == "number" and n >= 2 then
                    authoritativePlayers = n
                end
            end
        end)
    end

    if #hiddenDrivers == 0 then
        if next(C.smoothedExterms) ~= nil or C.clientCoopMirrorActive then
            restoreObservedExterms()
        end
        return
    end

    local exList = getAllExterminatorsClient()
    if #exList == 0 then return end
    skills.installFlashlightHooks()

    local activeKeys = {}
    for _, ex in ipairs(exList) do
        if isValidObj(ex) then
            local exFull = fullNameOf(ex)
            local matched = false
            local parent = nil
            pcall(function() parent = ex:GetAttachParentActor() end)
            local parentFull = isValidObj(parent) and fullNameOf(parent) or nil

            local matchedDriver = nil
            for _, hd in ipairs(hiddenDrivers) do
                if parentFull and hd.name and parentFull == hd.name then
                    matched = true
                    matchedDriver = hd
                    break
                elseif hd.loc then
                    local exLoc = nil
                    pcall(function() exLoc = ex:K2_GetActorLocation() end)
                    if exLoc then
                        local dx = exLoc.X - hd.loc.X
                        local dy = exLoc.Y - hd.loc.Y
                        local dz = exLoc.Z - hd.loc.Z
                        local xy = math.sqrt(dx * dx + dy * dy)
                        if xy <= 260.0 and math.abs(dz) <= 240.0 then
                            matched = true
                            matchedDriver = hd
                            break
                        end
                    end
                end
            end

            if matched and exFull then
                activeKeys[exFull] = true
                if not C.smoothedExterms[exFull] then
                    local origG, origSmooth = 1.0, nil
                    local origRepMove = true
                    local kickComp, origKickCol, origKickOv = nil, 1, true
                    pcall(function() origRepMove = (ex.bReplicateMovement == true) end)
                    pcall(function()
                        local ecmc = ex.CharacterMovement
                        if isValidObj(ecmc) then
                            if type(ecmc.GravityScale) == "number" then origG = ecmc.GravityScale end
                            if type(ecmc.NetworkSmoothingMode) == "number" then origSmooth = ecmc.NetworkSmoothingMode end
                        end
                    end)
                    pcall(function()
                        local kick = ex.vol_Kick
                        if isValidObj(kick) then
                            kickComp = kick
                            local okC, c = pcall(function() return kick:GetCollisionEnabled() end)
                            local okO, o = pcall(function() return kick:GetGenerateOverlapEvents() end)
                            if okC and c ~= nil then origKickCol = c end
                            if okO then origKickOv = (o == true) end
                        end
                    end)
                    C.smoothedExterms[exFull] = {
                        exterm = ex,
                        driverPawn = matchedDriver and matchedDriver.pawn or nil,
                        driverName = matchedDriver and matchedDriver.name or nil,
                        gravity = origG,
                        smoothMode = origSmooth,
                        repMove = origRepMove,
                        kickComp = kickComp,
                        kickCol = origKickCol,
                        kickOverlap = origKickOv,
                        smoothVx = 0.0,
                        smoothVy = 0.0,
                        syncMovingLatch = false,
                        fallTicks = 0,
                        animInst = nil,
                    }
                    pcall(function() ex:SetReplicateMovement(false) end)
                    pcall(function()
                        local root = ex:K2_GetRootComponent()
                        if isValidObj(root) then root:SetUsingAbsoluteRotation(true) end
                    end)
                    pcall(function()
                        local ecmc = ex.CharacterMovement
                        if isValidObj(ecmc) then
                            ecmc.MovementMode = 1
                            if type(ecmc.NetworkSmoothingMode) == "number" then
                                ecmc.NetworkSmoothingMode = 0
                            end
                            pcall(function() ecmc:SetComponentTickEnabled(false) end)
                        end
                    end)
                elseif matchedDriver then
                    local entry = C.smoothedExterms[exFull]
                    if entry.driverName ~= matchedDriver.name then
                        entry.prevDriverLoc, entry.prevDriverClock = nil, nil
                    end
                    entry.driverPawn = matchedDriver.pawn
                    entry.driverName = matchedDriver.name
                end
                local entry = C.smoothedExterms[exFull]
                if config.disableExtermSmoothSyncOnAttach ~= false and matchedDriver
                    and parentFull == matchedDriver.name and not entry.smoothSyncSuspended then
                    entry.smoothSyncSuspended = setLocalExtermSmoothSync(ex, false)
                end
                pcall(function()
                    local ecmc = ex.CharacterMovement
                    if isValidObj(ecmc) then
                        if type(ecmc.GravityScale) == "number" and ecmc.GravityScale ~= 0.0 then
                            ecmc.GravityScale = 0.0
                        end
                        if type(ecmc.NetworkSmoothingMode) == "number" and ecmc.NetworkSmoothingMode ~= 0 then
                            ecmc.NetworkSmoothingMode = 0
                        end
                        if ecmc:IsComponentTickEnabled() == true then
                            ecmc:SetComponentTickEnabled(false)
                        end
                    end
                end)
                pcall(function()
                    local kick = ex.vol_Kick
                    if isValidObj(kick) then
                        kick:SetGenerateOverlapEvents(false)
                        kick:SetCollisionEnabled(0)
                    end
                end)
            end
        end
    end

    for k, entry in pairs(C.smoothedExterms) do
        if not activeKeys[k] then
            restoreSingleObservedExterm(entry)
            C.smoothedExterms[k] = nil
        end
    end

    if next(C.smoothedExterms) ~= nil and authoritativePlayers >= 2 then
        if C.vanillaMirrorActive then
            coopscale.restore()
            C.vanillaMirrorActive = false
        end
        C.clientCoopMirrorActive = true
        coopscale.applyClientMirror(authoritativePlayers)
        for _, entry in pairs(C.smoothedExterms) do
            if isValidObj(entry.driverPawn) then
                pcall(function()
                    local dps = entry.driverPawn.PlayerState
                    if isValidObj(dps) then
                        coopscale.pruneEscapeHUD(dps)
                    end
                end)
            end
        end
    elseif C.clientCoopMirrorActive then
        C.clientCoopMirrorActive = false
        coopscale.restore()
    end
end

function M.onMapLoading()
    exitClientPreMatchWait(false, true)
    exitClientMode(true)
    anticamp.reset()
    coopscale.reset()
    alerts.reset()
    hints.reset()
    skills.resetFlashlightState()
    C.clientCoopMirrorActive = false
    C.vanillaMirrorActive = false
    C.disconnectedDrivers = {}
    C.smoothedExterms = {}
    C.tickCount = 0
end

--- SeamlessTravel 提前预警（MC_ShowTravelLoading，比 ServerTravel 早 1.8s）：对象尚完好，先安全恢复输入与相机再清空缓存
function M.onSeamlessTravelStart()
    C.pendingWarpFlush = nil
    exitClientPreMatchWait(false, false)
    if C.active then
        exitClientMode(false)
    else
        restoreObservedExterms()
        inputblock.reset()
    end
    if C.vanillaMirrorActive then coopscale.restore() end
    anticamp.reset()
    coopscale.reset()
    alerts.reset()
    stealth.reset()
    hints.reset()
    netbridge.resetClient()
    skills.resetFlashlightState()
    C.clientCoopMirrorActive = false
    C.vanillaMirrorActive = false
    C.disconnectedDrivers = {}
    C.smoothedExterms = {}
    C.tickCount = 0
end

function M.tick()
    if _G.DGEX_MAP_LOADING then return end
    C.tickCount = C.tickCount + 1

    local wf = C.pendingWarpFlush
    if wf then
        C.pendingWarpFlush = nil
        if config.syncRemoteSpawnToExterm ~= false then processPendingWarpFlush(wf) end
    end
    if config.syncRemoteSpawnToExterm ~= false and C.tickCount % 25 == 1 then installWarpHook() end

    if not C.active then
        local preWaitEnabled = config.preMatchWait and config.preMatchWait.enabled ~= false
        local disconnectEnabled = config.disconnectFallback and config.disconnectFallback.enabled ~= false
        if (preWaitEnabled or disconnectEnabled) and C.tickCount % 25 == 1 then installPreWaitHook() end
        if preWaitEnabled then tickClientPreMatchWait() end
        if C.tickCount % 25 == 1 then
            smoothObservedExterms()
        end
        if next(C.smoothedExterms) ~= nil then
            tickObservedExterms()
        end
        if C.tickCount % 10 == 0 then
            local obsEx = nil
            for _, entry in pairs(C.smoothedExterms) do
                if isValidObj(entry.exterm) then
                    obsEx = entry.exterm
                    break
                end
            end
            if obsEx then
                anticamp.update({ exterm = obsEx, isLocalExterm = false },
                    10 * (config.syncIntervalMs or 16) / 1000.0)
            else
                anticamp.idle()
            end
        end
        if C.tickCount % 3 ~= 1 then return end
        local myPC = util.findLocalPC()
        if not isValidObj(myPC) then return end
        local myPawn = nil
        pcall(function() myPawn = myPC.Pawn end)
        if classNameOf(myPawn) ~= config.raccoonClass then return end

        if C.disconnectedDrivers[fullNameOf(myPawn)] then return end
        local exterm = findTakeoverExterm(myPawn)
        if isValidObj(exterm) then
            if C.vanillaMirrorActive then
                coopscale.restore()
                C.vanillaMirrorActive = false
            end
            enterClientMode(myPC, myPawn, exterm)
        end
        return
    end

    if not isValidObj(C.myPawn) or not isValidObj(C.exterm) then
        exitClientMode(true)
        return
    end
    if fullNameOf(C.myPawn) ~= C.myPawnName or fullNameOf(C.exterm) ~= C.extermName then
        exitClientMode(true)
        return
    end

    netbridge.tickClient(C.myPC)
    if C.predict then
        pcall(reconcileAttackPrediction)
    end

    local stillAttached = false
    pcall(function()
        local parent = C.exterm:GetAttachParentActor()
        stillAttached = isValidObj(parent) and fullNameOf(parent) == C.myPawnName
    end)
    if stillAttached then
        C.everAttached = true
        C.detachedHiddenTicks = 0
        if C.jailHandoffLocal then
            C.jailHandoffLocal = false
            pcall(function()
                local root = C.exterm:K2_GetRootComponent()
                if isValidObj(root) then root:SetUsingAbsoluteRotation(true) end
            end)
            pcall(function() C.exterm:SetReplicateMovement(false) end)
            setLocalExtermSmoothSync(C.exterm, false)
            pcall(function()
                local ecmc = C.exterm.CharacterMovement
                if isValidObj(ecmc) then
                    if type(ecmc.GravityScale) == "number" then ecmc.GravityScale = 0.0 end
                    pcall(function() ecmc:SetMovementMode(1, 0) end)
                    pcall(function() ecmc:SetComponentTickEnabled(false) end)
                end
            end)
            util.log("[Client] 入笼交接结束，恢复本地动作与朝向同步")
            util.notify("入笼交接结束，已收回灭杀员控制")
        end
    end

    -- Host-First 胶囊体握手完成检测：等房主放大并下调 exterm.RelZ（或房主上抬 Z）后再放大客机本地胶囊体
    if C.waitingHostCapSync then
        local curRelZ = nil
        if stillAttached then
            pcall(function()
                local root = C.exterm:K2_GetRootComponent()
                if isValidObj(root) and root.RelativeLocation and type(root.RelativeLocation.Z) == "number" then
                    curRelZ = root.RelativeLocation.Z
                end
            end)
        end
        local myLoc = nil
        pcall(function() myLoc = C.myPawn:K2_GetActorLocation() end)
        local elapsed = os.clock() - (C.capSyncStartClock or 0.0)
        local triggerReason = nil
        local initRelWasLow = (C.capSyncInitRelZ ~= nil and C.capSyncInitRelZ < 45.0)
        if C.capSyncInitZ ~= nil and myLoc ~= nil and type(myLoc.Z) == "number" and (myLoc.Z - C.capSyncInitZ) > 70.0 then
            triggerReason = "serverLift"
        elseif stillAttached and curRelZ ~= nil and curRelZ < 45.0 and elapsed >= 0.08 and ((not initRelWasLow) or elapsed >= 0.25) then
            triggerReason = "relZ"
        elseif elapsed >= 1.2 then
            triggerReason = "timeout"
        end
        if triggerReason then
            C.waitingHostCapSync = false
            local matchedCap, addH = setLocalCapsuleMatched(C.myPawn, C.exterm, true)
            if matchedCap then
                local _, dSHNew = getCapsuleDims(C.myPawn)
                local _, eSH = getCapsuleDims(C.exterm)
                C.expectedRelZ = (eSH and dSHNew) and (eSH - dSHNew) or 5.6
                pcall(function()
                    C.exterm:K2_SetActorRelativeLocation({ X = 0.0, Y = 0.0, Z = C.expectedRelZ }, false, {}, true)
                    local root = C.exterm:K2_GetRootComponent()
                    if isValidObj(root) then root:SetUsingAbsoluteRotation(true) end
                end)
                pcall(function() myLoc = C.myPawn:K2_GetActorLocation() end)
                local preZ = (myLoc and myLoc.Z) or 0.0
                local liftThresh = math.max(55.0, (addH or 110.0) * 0.70)
                local alreadyLifted = (C.capSyncInitZ ~= nil and myLoc ~= nil and (preZ - C.capSyncInitZ) > liftThresh)
                local postZ = preZ
                if not alreadyLifted and myLoc and (addH or 0.0) > 10.0 then
                    postZ = preZ + addH + 14.0
                    pcall(function()
                        C.myPawn:K2_SetActorLocation({ X = myLoc.X, Y = myLoc.Y, Z = postZ }, false, {}, true)
                    end)
                end
                pcall(function()
                    local cmc = C.myPawn.CharacterMovement
                    if isValidObj(cmc) then
                        if not alreadyLifted or (cmc.Velocity and math.abs(cmc.Velocity.Z or 0.0) > 1200.0) then
                            cmc.Velocity = { X = 0.0, Y = 0.0, Z = 0.0 }
                        end
                        pcall(function() cmc:SetMovementMode(1, 0) end)
                    end
                end)
                if config.syncRemoteSpawnToExterm ~= false then flushLocalSmoothSync(C.myPawn) end
                if C.targetCamDist then
                    pcall(function()
                        if type(C.myPawn.CameraDistance) == "number" then
                            C.myPawn.CameraDistance = C.targetCamDist
                        end
                        local arm = C.myPawn.SpringArm
                        if isValidObj(arm) then
                            arm.TargetArmLength = C.targetCamDist
                            if C.targetCamOffset then arm.TargetOffset = C.targetCamOffset end
                        end
                    end)
                end
                if type(C.camProbeCh) == "number" then
                    applyExtermCamProbeIgnore(C.exterm, C.camProbeCh, nil)
                end
                util.log("[ClientCapSync] 客机完成胶囊体同步: trigger=%s elapsed=%.2fs relZ=%s->%.1f preZ=%.1f postZ=%.1f alreadyLifted=%s",
                    triggerReason, elapsed, tostring(curRelZ), C.expectedRelZ, preZ, postZ, tostring(alreadyLifted))
                C.capDiagAtClock = os.clock() + 1.5
            end
        end
    end

    if C.camDiagAtClock and os.clock() >= C.camDiagAtClock then
        C.camDiagAtClock = nil
        pcall(function()
            local arm = C.myPawn.SpringArm
            local cam = C.myPawn.Camera
            local cd = C.myPawn.CameraDistance
            local tal = isValidObj(arm) and arm.TargetArmLength or nil
            local offZ = (isValidObj(arm) and arm.TargetOffset) and arm.TargetOffset.Z or nil
            local actualDist = nil
            if isValidObj(arm) and isValidObj(cam) then
                local al = arm:K2_GetComponentLocation()
                local cl = cam:K2_GetComponentLocation()
                if al and cl then
                    local dx, dy, dz = cl.X - al.X, cl.Y - al.Y, cl.Z - al.Z
                    actualDist = math.sqrt(dx * dx + dy * dy + dz * dz)
                end
            end
            util.log("[ClientCamDiag] CameraDistance=%s TargetArmLength=%s TargetOffset.Z=%s actualDist=%s ProbeCh=%s",
                tostring(cd), tostring(tal), tostring(offZ),
                actualDist and string.format("%.1f", actualDist) or "nil",
                tostring(C.camProbeCh))
        end)
    end

    if C.capDiagAtClock and os.clock() >= C.capDiagAtClock then
        C.capDiagAtClock = nil
        local myZ, exZ, relZ, sH, uH = 0.0, 0.0, nil, nil, nil
        pcall(function()
            local ml = C.myPawn:K2_GetActorLocation()
            if ml then myZ = ml.Z or 0.0 end
        end)
        pcall(function()
            local el = C.exterm:K2_GetActorLocation()
            if el then exZ = el.Z or 0.0 end
        end)
        pcall(function()
            local root = C.exterm:K2_GetRootComponent()
            if isValidObj(root) and root.RelativeLocation then relZ = root.RelativeLocation.Z end
        end)
        local _, capSH, _, capUH = getCapsuleDims(C.myPawn)
        sH, uH = capSH, capUH
        util.log("[ClientCapDiag] 稳定后校验: myZ=%.1f exZ=%.1f relZ=%s capScaledH=%s capUnscaledH=%s",
            myZ, exZ, tostring(relZ), tostring(sH), tostring(uH))
    end

    local hiddenNow = isPawnHidden(C.myPawn)
    if not stillAttached and not hiddenNow then
        C.exitGraceTicks = C.exitGraceTicks + 1
        if C.exitGraceTicks >= 10 then
            exitClientMode(false)
            return
        end
    else
        C.exitGraceTicks = 0
    end

    -- 房主入笼交接（startJailHandoff）期间会暂时 Detach 灭杀员交给 AI，此时 myPawn 仍隐藏：
    -- 客机暂停本地速度/朝向覆写，避免与服务器 AI 入笼动画打架，并暂停反守门计时
    if not stillAttached and hiddenNow and C.everAttached then
        C.detachedHiddenTicks = (C.detachedHiddenTicks or 0) + 1
        if C.detachedHiddenTicks >= 2 and not C.jailHandoffLocal then
            C.jailHandoffLocal = true
            pcall(function()
                local root = C.exterm:K2_GetRootComponent()
                if isValidObj(root) then root:SetUsingAbsoluteRotation(false) end
            end)
            pcall(function() C.exterm:SetReplicateMovement(true) end)
            setLocalExtermSmoothSync(C.exterm, true)
            pcall(function()
                local ecmc = C.exterm.CharacterMovement
                if isValidObj(ecmc) then
                    if type(ecmc.GravityScale) == "number" then
                        ecmc.GravityScale = C.savedExtermGravity or 1.0
                    end
                    pcall(function() ecmc:SetComponentTickEnabled(true) end)
                    pcall(function() ecmc:SetMovementMode(1, 0) end)
                end
            end)
            util.log("[Client] 检测到房主入笼交接（或脱离挂载），暂停本地动作/朝向覆写")
            util.notify("已移交原生 AI 放进笼子（再按 Q 可提前收回）")
        end
    end

    -- 投掷后延迟 0.22s 清理本地右手残留幽灵网格（若正处于原版 Server_ThrowItem 挥手动画则跳过交由原版处理）
    if config.fixHeldItemDesync == false and C.pendingClearHandAt and os.clock() >= C.pendingClearHandAt then
        C.pendingClearHandAt = nil
        pcall(function()
            if C.exterm.Throwing ~= true then
                local meshComp = C.exterm.PickedUpItemRightHand
                if isValidObj(meshComp) then
                    pcall(function() meshComp:SetStaticMesh(nil) end)
                    pcall(function() meshComp:SetVisibility(false, true) end)
                    pcall(function() meshComp:SetHiddenInGame(true, true) end)
                end
                local glowComp = C.exterm.PickedUpItemRightHandGlow
                if isValidObj(glowComp) then
                    pcall(function() glowComp:SetVisibility(false, true) end)
                    pcall(function() glowComp:SetHiddenInGame(true, true) end)
                end
            end
        end)
    end

    enforceLocalAntiClimb(C.myPawn)
    enforceLocalNoRaccoonLeftClick(C.myPawn)
    forceExitLocalRagdoll(C.myPawn)
    pcall(function()
        if C.myPawn.bIsCrouched == true then
            C.myPawn:UnCrouch(false)
        end
    end)
    local immReason = getLocalImmobilizeReason(C.exterm)
    applyLocalImmobilize(C.myPawn, immReason ~= nil, immReason)

    -- 客机本地实时同步速度/加速度/朝向到灭杀员代理（入笼交接期间跳过，让服务器 AI 完整播放入笼）
    if not C.jailHandoffLocal then
        syncExtermAnimFromDriver(C.exterm, C.myPawn, C)
        local desiredHidden = skills.isFlashlightDesiredHidden(C.exterm)
        if desiredHidden then
            C.flashlightHidden = true
            skills.enforceFlashlightDrift(C.exterm, true)
        elseif C.flashlightHidden then
            C.flashlightHidden = false
        end
        if stillAttached and not C.waitingHostCapSync and C.expectedRelZ ~= nil then
            pcall(function()
                local root = C.exterm:K2_GetRootComponent()
                if isValidObj(root) then
                    local rel = root.RelativeLocation
                    if rel then
                        local relOff = math.abs(rel.X or 0.0) + math.abs(rel.Y or 0.0) + math.abs((rel.Z or 0.0) - C.expectedRelZ)
                        if relOff > 12.0 then
                            root:SetUsingAbsoluteRotation(true)
                            C.exterm:K2_SetActorRelativeLocation({ X = 0.0, Y = 0.0, Z = C.expectedRelZ }, false, {}, true)
                        end
                    end
                end
            end)
        end
    end

    -- 反守门提示（动态移速镜像已上移至 16ms enforceLocalNoRaccoonLeftClick 与房主逐帧对齐）
    if C.tickCount % 10 == 0 then
        local st = anticamp.update({
            exterm = C.exterm,
            isLocalExterm = true,
            suspend = C.jailHandoffLocal == true,
        }, 10 * (config.syncIntervalMs or 16) / 1000.0)
        C.campPenaltyApplied = (st ~= nil and st.penalty == true)

        if config.contextualHints ~= false and not C.jailHandoffLocal then
            local carryNow = (skills.getCarriedRaccoon(C.exterm, C.myPawnName) ~= nil)
            if carryNow and not C.prevCarryHintActive then
                hints.onCarriedRaccoon()
            end
            C.prevCarryHintActive = carryNow

            local hs = skills.getHandState(C.exterm)
            local handNow = (hs ~= nil and hs.hasMesh == true and hs.isVis == true)
            if handNow and not C.prevHandHintActive and not carryNow then
                hints.onPickedUpItem()
            end
            C.prevHandHintActive = handNow

            if C.immobilized then
                local sk = config.skills or {}
                local rageCd = ticksToSec(sk.rageCooldownTicks or 750)
                local lastRage = (C.skillLastClocks and C.skillLastClocks.rage) or -100.0
                if (os.clock() - lastRage) >= rageCd then
                    hints.onFaceAttackedOrStunned(true)
                end
            end
        end
    end

    if C.tickCount % 25 == 1 then
        pcall(function()
            local mesh = C.myPawn.Mesh
            if isValidObj(mesh) then
                mesh:SetCollisionEnabled(0)
                mesh:SetVisibility(false, false)
                mesh:SetHiddenInGame(true, false)
            end
        end)
        pcall(function()
            pcall(function()
                local tl = C.myPawn.Timeline_8
                if isValidObj(tl) then tl:Stop() end
            end)
            local cap = C.myPawn.CapsuleComponent
            if isValidObj(cap) then
                cap:SetGenerateOverlapEvents(false)
                cap:IgnoreActorWhenMoving(C.exterm, true)
                if C.targetCapRadius and C.targetCapHalfHeight then
                    local okH, curH = pcall(function() return cap:GetUnscaledCapsuleHalfHeight() end)
                    if okH and type(curH) == "number" and curH < (C.targetCapHalfHeight - 5.0) then
                        cap:SetCapsuleSize(C.targetCapRadius, C.targetCapHalfHeight, false)
                    end
                end
            end
        end)
        pcall(function() C.exterm:SetActorHiddenInGame(false) end)
        if type(C.camProbeCh) == "number" then
            applyExtermCamProbeIgnore(C.exterm, C.camProbeCh, nil)
        end
        enforceLocalHatAndStamina(C.myPawn, C.myPC)
        pcall(function()
            local myPS = isValidObj(C.myPC) and C.myPC.PlayerState or nil
            if not isValidObj(myPS) and isValidObj(C.myPawn) then myPS = C.myPawn.PlayerState end
            if isValidObj(myPS) then coopscale.pruneEscapeHUD(myPS) end
        end)
        if config.hideOtherRaccoonsUI ~= false then
            stealth.refresh()
        end
    end
end

return M
