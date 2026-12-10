-- DGExterminatorPlay :: skills.lua
-- 灭杀员技能模块：抓捕/攻击浣熊、踢击、扔道具、开关手电、暴怒吼叫。
local util = require("util")
local config = require("config")
local bossfight = require("bossfight")
local telemetry = require("telemetry")
local huntfeel = require("huntfeel")

local M = {}

-- 反守门突围免抓判定（由 puppet 注入 anticamp.isImmune）
local immuneCheck = nil
function M.setImmuneCheck(fn)
    immuneCheck = fn
end

local function isImmune(name)
    if not immuneCheck or not name then return false end
    local ok, res = pcall(immuneCheck, name)
    return ok and res == true
end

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

-- v0.69 远程客机技能提示：房主处理客机技能包时临时注入 { aimYaw, aimPitch, extraRange }，处理完立即清除。
-- 仅在 driverPawn 为远程客机时生效；房主本机操纵完全不受影响。
local remoteHint = nil
function M.setRemoteHint(hint)
    remoteHint = hint
end

local function getAimRotation(exterm, driverPawn, fallbackYaw)
    local yaw = fallbackYaw
    local pitch = 0.0
    if isValidObj(exterm) then
        pcall(function()
            local exRot = exterm:K2_GetActorRotation()
            if exRot and type(exRot.Yaw) == "number" then yaw = exRot.Yaw end
        end)
    end
    if isValidObj(driverPawn) then
        local isLocal = false
        pcall(function()
            local ctrl = driverPawn:GetController()
            if isValidObj(ctrl) then isLocal = (ctrl:IsLocalPlayerController() == true) end
        end)
        if isLocal then
            pcall(function()
                local cRot = driverPawn:GetControlRotation()
                if cRot and type(cRot.Yaw) == "number" then
                    yaw = cRot.Yaw
                    pitch = cRot.Pitch or 0.0
                end
            end)
        elseif remoteHint and type(remoteHint.aimYaw) == "number" then
            -- v0.69：客机按键瞬间的真实镜头朝向（随技能包上送），与房主本机 GetControlRotation 语义一致
            yaw = remoteHint.aimYaw
            pitch = remoteHint.aimPitch or 0.0
        else
            -- 远程客机的 ControlRotation 在服务端不复制，优先用复制的 BaseAimRotation，回退角色朝向
            local gotAim = false
            pcall(function()
                local aRot = driverPawn:GetBaseAimRotation()
                if aRot and type(aRot.Yaw) == "number" then
                    local p = aRot.Pitch or 0.0
                    if math.abs(aRot.Yaw) > 0.01 or math.abs(p) > 0.01 then
                        yaw = aRot.Yaw
                        pitch = p
                        gotAim = true
                    end
                end
            end)
            if not gotAim then
                pcall(function()
                    local dRot = driverPawn:K2_GetActorRotation()
                    if dRot and type(dRot.Yaw) == "number" then yaw = dRot.Yaw end
                end)
            end
        end
    end
    return yaw or 0.0, pitch or 0.0
end

local function getActionExtraRange()
    local nc = config.netComp or {}
    if nc.enabled ~= false and nc.compensateActionRange ~= false
        and remoteHint and type(remoteHint.extraRange) == "number" and remoteHint.extraRange > 0 then
        return remoteHint.extraRange
    end
    return 0.0
end

local function getForwardAndAimVectors(exterm, driverPawn, currentYaw)
    local rad = math.rad(currentYaw)
    local fx, fy = math.cos(rad), math.sin(rad)
    local nc = config.netComp or {}
    if nc.enabled ~= false and nc.compensateActionRange ~= false and isValidObj(driverPawn) then
        local aimYaw = getAimRotation(exterm, driverPawn, currentYaw)
        local aimRad = math.rad(aimYaw)
        return fx, fy, math.cos(aimRad), math.sin(aimRad)
    end
    return fx, fy, nil, nil
end

local function isRaccoonCapturedOrEscaped(pawn)
    if not isValidObj(pawn) then return false end
    local skip = false
    pcall(function()
        local ps = pawn.PlayerState
        if isValidObj(ps) then
            if ps["HasBeenCaptured?"] == true or ps["Escaped?"] == true then
                skip = true
            end
        end
    end)
    return skip
end

--- 寻找距离灭杀员最近的敌方浣熊（采用水平 2D 距离 + 非对称高度差，同时兼容身体朝向与镜头瞄准朝向）
local function findNearestEnemyRaccoon(exterm, driverName, maxRange, currentYaw, coneHalfDeg, pointBlankDist, driverPawn)
    if not isValidObj(exterm) then return nil, nil, nil end
    local exLoc = nil
    local exRot = nil
    pcall(function() exLoc = exterm:K2_GetActorLocation() end)
    if not exLoc then return nil, nil, nil end

    local useCone = (type(coneHalfDeg) == "number" and coneHalfDeg > 0 and coneHalfDeg < 180)
    local fx, fy, minDot, pb = 1.0, 0.0, -1.0, pointBlankDist or 140.0
    local aimFx, aimFy = nil, nil
    if useCone then
        pcall(function() exRot = exterm:K2_GetActorRotation() end)
        local yawDeg = (exRot and exRot.Yaw) or currentYaw or 0.0
        local rad = math.rad(yawDeg)
        fx, fy = math.cos(rad), math.sin(rad)
        minDot = math.cos(math.rad(coneHalfDeg))
        if isValidObj(driverPawn) then
            local aYaw = getAimRotation(exterm, driverPawn, yawDeg)
            local ar = math.rad(aYaw)
            aimFx, aimFy = math.cos(ar), math.sin(ar)
        end
    end

    local bestPawn, bestDist = nil, maxRange or 1e12
    local nearDiag = nil
    local nearDiagD = 1e12
    pcall(function()
        local list = FindAllOf(config.raccoonClass)
        if not list then return end
        for _, pawn in pairs(list) do
            if isValidObj(pawn) and classNameOf(pawn) == config.raccoonClass then
                local pName = fullNameOf(pawn)
                if pName and pName ~= driverName then
                    local okPos, pos = pcall(function() return pawn:K2_GetActorLocation() end)
                    if okPos and pos then
                        local dx = pos.X - exLoc.X
                        local dy = pos.Y - exLoc.Y
                        local dz = pos.Z - exLoc.Z
                        local d2 = math.sqrt(dx * dx + dy * dy)
                        local imm = isImmune(pName)
                        local dotBody = 1.0
                        local dotAim = -1.0
                        if d2 > 1.0 then
                            local ux, uy = dx / d2, dy / d2
                            dotBody = ux * fx + uy * fy
                            if aimFx and aimFy then
                                dotAim = ux * aimFx + uy * aimFy
                            end
                        end
                        local bestDot = math.max(dotBody, dotAim)
                        local zOk = (dz >= -280.0 and dz <= 180.0)
                        local inCone = (not useCone) or (d2 <= pb) or (bestDot >= minDot)
                        local outOfPlay = isRaccoonCapturedOrEscaped(pawn)
                        if not imm and not outOfPlay and zOk and d2 <= bestDist and inCone then
                            bestDist = d2
                            bestPawn = pawn
                        elseif d2 < nearDiagD then
                            nearDiagD = d2
                            nearDiag = string.format("%s d2=%.0f dz=%.0f dot=%.2f(min=%.2f) imm=%s capEsc=%s",
                                util.shortName(pName), d2, dz, bestDot, minDot, tostring(imm), tostring(outOfPlay))
                        end
                    end
                end
            end
        end
    end)
    return bestPawn, bestDist, nearDiag
end

local function isRaccoonFaceAttacking(r)
    if not isValidObj(r) then return false end
    local attacking = false
    pcall(function() attacking = (r.CurrentlyAttachedAttacking == true) end)
    return attacking
end

local function isLocalPawn(pawn)
    if not isValidObj(pawn) then return false end
    local isLoc = false
    pcall(function()
        local ctrl = pawn:GetController()
        if isValidObj(ctrl) and ctrl:IsLocalPlayerController() == true then
            isLoc = true
        end
    end)
    return isLoc
end

local function faceTarget(exterm, target, driverPawn)
    pcall(function()
        local ref = isValidObj(driverPawn) and driverPawn or exterm
        local refLoc = ref:K2_GetActorLocation()
        local tLoc = target:K2_GetActorLocation()
        local yaw = math.deg(math.atan(tLoc.Y - refLoc.Y, tLoc.X - refLoc.X))
        -- 仅在本机操纵时微调 driverPawn 朝向；严禁在服务器端改写远程客机 AutonomousProxy 的旋转（否则触发客机抽搐/原地打转）
        if isValidObj(driverPawn) and isLocalPawn(driverPawn) then
            driverPawn:K2_SetActorRotation({ Pitch = 0.0, Yaw = yaw, Roll = 0.0 }, false)
        end
        -- 无论是否挂载于 driverPawn（attach 模式下已开启 SetUsingAbsoluteRotation），都直接同步灭杀员朝向
        exterm:K2_SetActorRotation({ Pitch = 0.0, Yaw = yaw, Roll = 0.0 }, false)
    end)
end

local probed = false
local cachedAttackMontage = nil
local cachedKickMontage = nil
local kickAnimFallbackSeq = 0
local cachedThrowMontage = nil
local cachedPickupMontage = nil
local montageByName = {}
local montagesLogged = false
local doorFuncLogged = {}
local cachedDoorClasses = nil

M.EMOTES = {
    { montage = "Anim_Exterm_Taunt_01_Montage", label = "嘲讽1" },
    { montage = "Anim_Exterm_Taunt_02_Montage", label = "嘲讽2" },
    { montage = "Anim_Exterm_Taunt_03_Montage", label = "嘲讽3" },
    { montage = "Anim_Exterm_Taunt_04_Montage", label = "嘲讽4" },
    { montage = "Anim_Exterm_GrabRaccoonAndCelebrate_Celebrate_Montage", label = "庆祝" },
    { montage = "Anim_Exterm_PetsDog_Montage", label = "摸狗" },
    { montage = "Anim_Exterm_EnterRageState_Montage", label = "暴怒威吓" },
    { montage = "Anim_Exterm_SearchingForwardArea_Montage", label = "左右搜寻" },
}

function M.resetCache()
    probed = false
    cachedAttackMontage = nil
    cachedKickMontage = nil
    kickAnimFallbackSeq = kickAnimFallbackSeq + 1
    cachedThrowMontage = nil
    cachedPickupMontage = nil
    montageByName = {}
    montagesLogged = false
    doorFuncLogged = {}
    cachedDoorClasses = nil
    remoteHint = nil
    M.resetFlashlightState()
end

--- 清空灭杀员右手残留的物品引用和网格
local function clearHeldItemVisualAndState(exterm)
    if not isValidObj(exterm) then return end
    -- BP_Exterminator.cpp:L9650 原生清空 ItemHeldRightHand 并调用 MarkPropertyDirty 和 OnRep。
    pcall(function() exterm:ForceClearHeldItem_Int() end)
    pcall(function()
        local meshComp = exterm.PickedUpItemRightHand
        if isValidObj(meshComp) then
            pcall(function() meshComp:SetStaticMesh(nil) end)
            if config.fixHeldItemDesync ~= false then
                pcall(function() meshComp:SetHiddenInGame(false, true) end)
                pcall(function() meshComp:SetVisibility(true, true) end)
            else
                pcall(function() meshComp:SetVisibility(false, true) end)
                pcall(function() meshComp:SetHiddenInGame(true, true) end)
            end
        end
    end)
    pcall(function()
        local glowComp = exterm.PickedUpItemRightHandGlow
        if isValidObj(glowComp) then
            pcall(function() glowComp:SetVisibility(false, true) end)
            pcall(function() glowComp:SetHiddenInGame(true, true) end)
        end
    end)
end

--- 首次附身时做一次纯安全基线日志（零 ForEachFunction/ForEachProperty 反射扫描，避免 UE4SS 4.0 崩溃）
function M.probeOnce(exterm)
    if probed or not isValidObj(exterm) then return end
    probed = true

    local handBase = M.getHandState(exterm)
    util.log("初始手持基线: compValid=%s hasMesh=%s meshName=%s isVis=%s throwing=%s belt=%s chest=%s",
        tostring(handBase.compValid), tostring(handBase.hasMesh), tostring(handBase.meshName),
        tostring(handBase.isVis), tostring(handBase.throwing),
        tostring(handBase.beltMesh), tostring(handBase.chestMesh))
end

--- 按优先级挑选真正的攻击动作蒙太奇（不再误选 Celebrate 等非攻击动作）
local function findCachedAttackMontage()
    if isValidObj(cachedAttackMontage) then return cachedAttackMontage end

    local priority = {
        "Anim_Exterm_UpperSlap_Montage",
        "Anim_Exterm_GrabRaccoonAndCelebrate_GrabOnly_Montage",
        "Anim_Exterm_AttackKick_Montage",
        "Exterminator_SpinAttack",
    }
    local byName = {}
    local extermMontages = {}

    pcall(function()
        local list = FindAllOf("AnimMontage")
        if not list then return end
        for _, m in pairs(list) do
            if isValidObj(m) then
                local full = fullNameOf(m) or ""
                if full ~= "" and not full:find("Default__", 1, true) then
                    local mName = util.shortName(full) or ""
                    local lo = string.lower(mName)
                    if lo:find("exterm", 1, true) then
                        extermMontages[#extermMontages + 1] = mName
                        byName[mName] = m
                    elseif mName == "Anim_Take_From_Floor1_Montage" then
                        byName[mName] = m
                    end
                end
            end
        end
    end)

    if not montagesLogged then
        montagesLogged = true
        table.sort(extermMontages)
        util.log("灭杀员 AnimMontage 清单 (%d): %s",
            #extermMontages, util.trim(table.concat(extermMontages, ", "), 1200))
    end

    montageByName = byName
    for _, name in ipairs(priority) do
        if isValidObj(byName[name]) then
            cachedAttackMontage = byName[name]
            break
        end
    end
    cachedKickMontage = byName["Anim_Exterm_AttackKick_Montage"]
    if isValidObj(byName["Anim_Exterm_Throw_Montage"]) then
        cachedThrowMontage = byName["Anim_Exterm_Throw_Montage"]
    end
    return cachedAttackMontage
end

local function findCachedKickMontage()
    if not montagesLogged then findCachedAttackMontage() end
    return cachedKickMontage
end

local function findCachedThrowMontage()
    if isValidObj(cachedThrowMontage) then return cachedThrowMontage end
    findCachedAttackMontage()
    return cachedThrowMontage
end

--- 客机本地预测使用与房主一致的蒙太奇，共用附身时预热的缓存
function M.getAttackMontage()
    return findCachedAttackMontage()
end

function M.getKickMontage()
    return findCachedKickMontage()
end

function M.getThrowMontage()
    if not montagesLogged then findCachedAttackMontage() end
    return cachedThrowMontage
end

--- 全员同步播放灭杀员蒙太奇（严格匹配蓝图 8 参 Server / 6 参 MC 签名，确保客机也能看到空挥/投掷/嘲讽动画）
local function playSyncedMontage(exterm, montage, playRate, hideFlashlight)
    if not isValidObj(exterm) or not isValidObj(montage) then return false, "invalid" end
    local rate = playRate or 1.0
    local overrideRate = math.abs(rate - 1.0) > 0.01
    local hideFl = (hideFlashlight == true) or M.isFlashlightDesiredHidden(exterm)
    local ok, err = pcall(function()
        -- Server_PlayMontageAnimation(Montage, SkipServer, OverridePlayRate, PlayRate, InterruptableBySight, HideFlashlight, Loop, Force)
        exterm:Server_PlayMontageAnimation(montage, false, overrideRate, rate, false, hideFl, false, true)
    end)
    if ok then return true, "Server8" end
    local ok2, err2 = pcall(function()
        -- MC_PlayMontageAnimation(Montage, SkipServer, OverridePlayRate, PlayRate, HideFlashlight, Loop)
        exterm:MC_PlayMontageAnimation(montage, false, overrideRate, rate, hideFl, false)
    end)
    if ok2 then return true, "MC6" end
    local ok3, err3 = pcall(function()
        exterm:PlayAnimMontage(montage, rate, FName("None"))
    end)
    if ok3 then return true, "LocalFallback" end
    return false, string.format("s8=%s | mc6=%s | loc=%s", tostring(err), tostring(err2), tostring(err3))
end

--- 6. 播放灭杀员嘲讽/互动动作（1-8）
function M.playEmote(exterm, idx)
    if not isValidObj(exterm) then return false end
    local def = M.EMOTES[idx]
    if not def then return false end

    local m = montageByName[def.montage]
    if not isValidObj(m) then
        cachedAttackMontage = nil
        findCachedAttackMontage()
        m = montageByName[def.montage]
    end
    if not isValidObj(m) then
        util.notify("未找到动作蒙太奇: " .. def.label)
        return false
    end

    local ok, via = playSyncedMontage(exterm, m, 1.0)
    util.log("[Emote] [%d] %s ok=%s via=%s", idx, def.label, tostring(ok), tostring(via))
    util.notify(string.format("灭杀员动作 [%d] %s: %s", idx, def.label, ok and "已播放" or "失败"))
    return ok
end

local function isAnyMontagePlaying(exterm)
    local playing = false
    pcall(function()
        local mesh = exterm.Mesh
        if isValidObj(mesh) then
            local anim = mesh:GetAnimInstance()
            if isValidObj(anim) then
                playing = anim:IsAnyMontagePlaying() == true
            end
        end
    end)
    return playing
end

local function getActiveMontage(exterm)
    local active = nil
    pcall(function()
        local mesh = exterm.Mesh
        local anim = isValidObj(mesh) and mesh:GetAnimInstance() or nil
        if isValidObj(anim) then
            local m = anim:GetCurrentActiveMontage()
            if isValidObj(m) then active = m end
        end
    end)
    return active
end

local function clearStaleThrowingIfIdle(exterm)
    if config.fixHeldItemDesync == false or not isValidObj(exterm) then return end
    local throwing = false
    pcall(function() throwing = exterm.Throwing == true end)
    if throwing and not isAnyMontagePlaying(exterm) then
        local cleared = pcall(function() exterm.Throwing = false end)
        if cleared then
            util.log("[HeldSync] 清理残留 Throwing=true 标志（当前无活跃蒙太奇）")
        end
    end
end

--- 1. 抓捕 / 攻击最近的敌方浣熊（若范围内无目标则全员同步播放空挥攻击 AnimMontage）
function M.attack(exterm, driverName, currentYaw, driverPawn)
    if not isValidObj(exterm) then
        util.notify("技能失败：当前没有控制中的灭杀员")
        return false
    end

    local sk = config.skills or {}
    local attackType = sk.attackType or 0
    local extraRange = 0.0
    if remoteHint and type(remoteHint.extraRange) == "number" and remoteHint.extraRange > 0 then
        extraRange = remoteHint.extraRange
    end
    local target, dist, nearDiag = findNearestEnemyRaccoon(
        exterm, driverName,
        (sk.attackRange or 310.0) + extraRange,
        currentYaw,
        sk.attackConeDeg or 80.0,
        150.0,
        driverPawn)
    if isValidObj(target) and fullNameOf(target) == driverName then
        target = nil
    end

    if isValidObj(target) then
        local wasCantGrab = false
        local wasHiding = false
        local targetRagdolled = false
        local targetRState = -1
        local wasNoAttack = false
        local wasPlayingM = false
        local handBefore = M.getHandState(exterm)
        local hasVisItem = (handBefore.compValid and handBefore.hasMesh and handBefore.isVis) == true

        pcall(function() targetRagdolled = (target.Ragdolled == true) end)
        pcall(function()
            local rs = target.RaccoonState
            if type(rs) == "number" then targetRState = rs end
        end)
        local isDowned = targetRagdolled or (targetRState == 6)

        pcall(function()
            if exterm.CantGrabRaccoons == true then
                wasCantGrab = true
                exterm.CantGrabRaccoons = false
            end
        end)
        pcall(function() wasNoAttack = (exterm.NoAttack == true) end)
        pcall(function() wasPlayingM = (exterm.PlayingMontage == true) end)

        -- 关键根因修复（BP_Exterminator.cpp:L5677）：
        -- 原版抓起倒地浣熊前会检查 IsEmpty(ItemHeldRightHand.ItemID)；若此前用 ForceThrowItem_Int 扔过道具，
        -- ForceThrowItem_Int 不会清空 ItemHeldRightHand 结构体，导致后续一直无法抓起倒地浣熊！
        -- 手里视觉为空、或正试图近身抓起倒地浣熊时，调用原生 ForceClearHeldItem_Int() 彻底清干净右手结构体。
        if not hasVisItem or (isDowned and (dist or 999.0) <= 240.0) then
            if hasVisItem and isDowned then
                clearHeldItemVisualAndState(exterm)
            else
                pcall(function() exterm:ForceClearHeldItem_Int() end)
            end
        end

        -- 若灭杀员当前并没有在播蒙太奇，清掉残留的 NoAttack / PlayingMontage 锁，避免 DoOnce/蒙太奇被打断后永久锁抓
        if isDowned and not isAnyMontagePlaying(exterm) then
            pcall(function()
                if exterm.NoAttack == true then exterm.NoAttack = false end
                if exterm.PlayingMontage == true then exterm.PlayingMontage = false end
            end)
        end

        -- 源码 BP_Exterminator.cpp:L6381 会拒绝攻击静止躲藏中的浣熊("Cant attack (because maybe hidden)")：
        -- 人类灭杀员贴脸挥击时先强制解除其躲藏状态，确保能直接拍出纸箱/躲藏点
        pcall(function()
            local hideOut = { Hiding = false }
            local okH = pcall(function() target:GetIsHiding_Int(hideOut) end)
            if okH and hideOut.Hiding == true then
                wasHiding = true
            end
        end)
        if not wasHiding then
            pcall(function()
                if target.IsHiding == true or target["IsHiding?"] == true then
                    wasHiding = true
                end
            end)
        end
        if wasHiding then
            pcall(function() target:SetIsHiding_Int(false) end)
        end

        faceTarget(exterm, target, driverPawn)
        -- 绝不写入 AI Controller 的 TargetActor 或 RaccoonToChase：
        -- BP_Exterminator::ForwardTrace（50ms 定时器）只要检测到 ctrl.TargetActor 非空就会自动攻击并在 0.15s 内把手中物品自动扔向浣熊！
        -- 调用前先确保 CurrentlyTargetedActor 指向灭杀员自身哨兵（BP_Exterminator.cpp:L6376 要求 HasTarget=true 才允许原生攻击），
        -- 调用后再将 ClearTargetActor_Int 放在前面、最后重设 CurrentlyTargetedActor = exterm，防止被 ClearTargetActor_Int 清空。
        pcall(function() exterm.TimesAttackedWhenCarryingAnItem = 0 end)
        pcall(function() exterm.CurrentlyTargetedActor = exterm end)
        pcall(function() exterm.CurrentAttackTarget = target end)

        pcall(function() exterm:EndChaseGrabInterCooldown() end)
        pcall(function() exterm:EndChaseGrabLockout() end)

        local diagLOS, diagCanAtk, diagJailed, diagGadget = "?", "?", "?", "?"
        pcall(function()
            local ctrl = exterm:GetController()
            if isValidObj(ctrl) then
                local outLOS = { HasLOS = false }
                local okL = pcall(function() ctrl:CheckLOSToTargetRaccoon_Int(target, outLOS) end)
                if okL then diagLOS = tostring(outLOS.HasLOS) end
            end
        end)
        pcall(function()
            local outCan = { OK = false }
            local okC = pcall(function() exterm:HandleCheckCanAttack(target, outCan) end)
            if okC then diagCanAtk = tostring(outCan.OK) end
        end)
        pcall(function()
            local outJail = { Jailed = false }
            local okJ = pcall(function() exterm:IsRaccoonInJail(target, outJail) end)
            if okJ then diagJailed = tostring(outJail.Jailed) end
        end)
        pcall(function() diagGadget = tostring(exterm.EquippedGadget) end)

        local ok, err = pcall(function()
            exterm:Server_AttemptToAttackRaccoon(target, true, false, attackType)
        end)
        if not ok then
            ok, err = pcall(function()
                exterm:AttemptToAttackRaccoon_Int(target, attackType)
            end)
        end
        pcall(function() exterm.TimesAttackedWhenCarryingAnItem = 0 end)
        pcall(function() exterm.RaccoonToChase = nil end)
        pcall(function()
            local ctrl = exterm:GetController()
            if isValidObj(ctrl) then
                pcall(function() ctrl:ClearTargetActor_Int(true) end)
                pcall(function() ctrl:StopRotateToActor() end)
            end
        end)
        -- 放在 ClearTargetActor_Int 之后，保证哨兵不被清空（使捕鼠夹/地雷与下次原生攻击均能读到 HasTarget=true）
        pcall(function() exterm.CurrentlyTargetedActor = exterm end)
        local playingAfter = isAnyMontagePlaying(exterm)

        -- 倒地抓捕兜底（针对 Temp_bool_IsClosed_Variable_5 DoOnce 门偶发未复位或抓捕蒙太奇 AnimNotify("PickUp") 被打断的情况）：
        -- 延迟复核倒地状态及贴脸起身宽限，满足条件时直接执行 BP_Exterminator.cpp:L1276-1288 原生抓起
        if isDowned and (dist or 999.0) <= (275.0 + extraRange) and type(ExecuteInGameThreadWithDelay) == "function" then
            local fbExterm = exterm
            local fbTarget = target
            local fbDriverName = driverName
            local fbGrabMax = 290.0 + extraRange
            -- 技能包处理结束即清除 remoteHint，提前保存本次距离补偿。
            local fbActionExtra = getActionExtraRange()
            local nc = config.netComp or {}
            local allowWakeGrace = (nc.enabled ~= false) and (nc.grabWakeGrace ~= false)
            local fbDelayMs = (fbActionExtra > 0 and allowWakeGrace) and 170 or 220
            pcall(function()
                ExecuteInGameThreadWithDelay(fbDelayMs, function()
                    if _G.DGEX_MAP_LOADING then return end
                    if not isValidObj(fbExterm) or not isValidObj(fbTarget) then return end
                    if isRaccoonCapturedOrEscaped(fbTarget) then return end
                    if isValidObj(M.getCarriedRaccoon(fbExterm, fbDriverName)) then return end
                    local stillDown = false
                    pcall(function() stillDown = (fbTarget.Ragdolled == true) end)
                    if not stillDown then
                        pcall(function() stillDown = (fbTarget.RaccoonState == 6) end)
                    end
                    if not stillDown and not allowWakeGrace then return end
                    local el, tl = nil, nil
                    pcall(function() el = fbExterm:K2_GetActorLocation() end)
                    pcall(function() tl = fbTarget:K2_GetActorLocation() end)
                    if not el or not tl then return end
                    local dx, dy, dz = tl.X - el.X, tl.Y - el.Y, tl.Z - el.Z
                    local d2Now = math.sqrt(dx * dx + dy * dy)
                    if math.abs(dz) > 180.0 then return end
                    if stillDown then
                        if d2Now > fbGrabMax then return end
                    elseif d2Now > (185.0 + fbActionExtra) or isRaccoonFaceAttacking(fbTarget) then
                        return
                    end

                    pcall(function() fbExterm:ForceClearHeldItem_Int() end)
                    pcall(function() fbExterm.CantGrabRaccoons = false end)
                    pcall(function() fbExterm.NoAttack = false end)
                    pcall(function() fbExterm.CarriedRaccoon = fbTarget end)
                    local okCarry, errCarry = pcall(function()
                        fbTarget:HandleRaccoonCarried(true, fbExterm, false)
                    end)
                    local grabM = montageByName["Anim_Exterm_GrabRaccoonAndCelebrate_GrabOnly_Montage"]
                    if not isValidObj(grabM) then
                        findCachedAttackMontage()
                        grabM = montageByName["Anim_Exterm_GrabRaccoonAndCelebrate_GrabOnly_Montage"]
                    end
                    if isValidObj(grabM) then
                        playSyncedMontage(fbExterm, grabM, 1.0)
                    end
                    util.log("[GrabFallback] 倒地目标原生抓起未触发(d2=%.0f) -> 直接补调 HandleRaccoonCarried ok=%s err=%s wakeGrace=%s",
                        d2Now, tostring(okCarry), tostring(errCarry), tostring(not stillDown))
                end)
            end)
        end

        -- 反静默拒打兜底：对刚从躲藏点拍出或贴脸被矮遮挡/AI LOS 静默拦截的目标，120ms 后补一次原生击晕
        local actionExtra = getActionExtraRange()
        if not isDowned and (wasHiding or (dist and dist <= (185.0 + actionExtra))) and type(ExecuteInGameThreadWithDelay) == "function" then
            local fbExterm = exterm
            local fbTarget = target
            local fbDriverName = driverName
            local fbWasHiding = wasHiding
            -- 技能包处理结束即清除 remoteHint，延迟复核使用本次技能的距离补偿。
            local fbActionExtra = actionExtra
            pcall(function()
                ExecuteInGameThreadWithDelay(120, function()
                    if _G.DGEX_MAP_LOADING then return end
                    if not isValidObj(fbExterm) or not isValidObj(fbTarget) then return end
                    if isRaccoonCapturedOrEscaped(fbTarget) then return end
                    local carriedNow = M.getCarriedRaccoon(fbExterm, fbDriverName)
                    if isValidObj(carriedNow) then return end
                    local ragdolled = false
                    pcall(function() ragdolled = (fbTarget.Ragdolled == true) end)
                    if ragdolled then return end
                    if isAnyMontagePlaying(fbExterm) then return end
                    local el, tl = nil, nil
                    pcall(function() el = fbExterm:K2_GetActorLocation() end)
                    pcall(function() tl = fbTarget:K2_GetActorLocation() end)
                    if not el or not tl then return end
                    local dx, dy, dz = tl.X - el.X, tl.Y - el.Y, tl.Z - el.Z
                    local d2Now = math.sqrt(dx * dx + dy * dy)
                    local fbRange = fbWasHiding and (260.0 + fbActionExtra) or (195.0 + fbActionExtra)
                    if d2Now > fbRange or math.abs(dz) > 180.0 then return end
                    local ux, uy = 1.0, 0.0
                    if d2Now > 1.0 then ux, uy = dx / d2Now, dy / d2Now end
                    local koTime = 3.25
                    pcall(function()
                        if type(fbExterm.MeleeAttackKOTime) == "number" and fbExterm.MeleeAttackKOTime > 0.5 then
                            koTime = fbExterm.MeleeAttackKOTime
                        end
                    end)
                    local okKO, errKO = pcall(function()
                        fbTarget:KnockOutRaccoon(koTime, { X = ux, Y = uy, Z = 0.25 }, 420.0, true, fbExterm, true, false, false, 0)
                    end)
                    local montage = findCachedAttackMontage()
                    if isValidObj(montage) then
                        -- P1-3 修复（BP_Exterminator.cpp:L12549-12569 + e_ExterminatorAttackType::e_MAX = 4）：
                        -- 视觉挥击蒙太奇内置 AnimNotify 会触发 HandleExterminatorDamageTrace()；
                        -- 置为合法枚举值 e_MAX=4（落入原版 switch 默认直接 return 分支）并在 650ms 后复位，彻底消除二次击飞。
                        local prevAtkType = nil
                        if config.preventAttackDoubleHit ~= false then
                            pcall(function()
                                prevAtkType = fbExterm.LastAttackType
                                fbExterm.LastAttackType = 4
                            end)
                        end
                        playSyncedMontage(fbExterm, montage, 1.0)
                        if prevAtkType ~= nil then
                            pcall(function()
                                ExecuteInGameThreadWithDelay(650, function()
                                    if _G.DGEX_MAP_LOADING or not isValidObj(fbExterm) then return end
                                    pcall(function()
                                        if fbExterm.LastAttackType == 4 then
                                            fbExterm.LastAttackType = prevAtkType
                                        end
                                    end)
                                end)
                            end)
                        end
                    end
                    util.log("[AttackFallback] 原版攻击被AI门控拦截(hiding=%s d2=%.0f) -> 补调 KnockOutRaccoon(%.2fs,noDoubleHit=%s) ok=%s err=%s",
                        tostring(fbWasHiding), d2Now, koTime, tostring(config.preventAttackDoubleHit ~= false), tostring(okKO), tostring(errKO))
                end)
            end)
        end

        local shortT = util.shortName(fullNameOf(target) or "Raccoon")
        local dzDiag = 0.0
        pcall(function()
            local el = exterm:K2_GetActorLocation()
            local tl = target:K2_GetActorLocation()
            if el and tl then dzDiag = (tl.Z or 0.0) - (el.Z or 0.0) end
        end)
        util.log("[AttackDiag] 命中目标 %s d2=%.0f dz=%.0f rag=%s rState=%d hiding=%s cantGrabWas=%s noAtk=%s playM=%s playAfter=%s los=%s canAtk=%s jail=%s gadget=%s hand=%s extraRange=%.0f clientAim=%s ok=%s err=%s",
            shortT, dist or 0, dzDiag, tostring(targetRagdolled), targetRState,
            tostring(wasHiding), tostring(wasCantGrab), tostring(wasNoAttack), tostring(wasPlayingM),
            tostring(playingAfter), diagLOS, diagCanAtk, diagJailed, diagGadget,
            tostring(handBefore.meshName), extraRange,
            tostring(remoteHint ~= nil and remoteHint.aimYaw ~= nil), tostring(ok), tostring(err))
        util.notify(string.format("灭杀员攻击目标 %s (距离 %.0f): %s",
            shortT,
            dist or 0,
            ok and "已触发" or ("失败:" .. tostring(err))))
        return ok
    end

    -- 附近没有敌方浣熊时：全员同步播放空挥攻击动画（客机也能立刻看到挥击反馈）
    if isAnyMontagePlaying(exterm) then
        util.log("[AttackDiag] 无目标(%s)，当前已有蒙太奇播放中跳过空挥", tostring(nearDiag or "none"))
        return true
    end
    local montage = findCachedAttackMontage()
    if isValidObj(montage) then
        local playedName = util.shortName(fullNameOf(montage) or "Montage")
        local prevAtkType = nil
        if config.preventAttackDoubleHit ~= false then
            pcall(function()
                prevAtkType = exterm.LastAttackType
                exterm.LastAttackType = 4
            end)
        end
        local okSwing, swingVia = playSyncedMontage(exterm, montage, 1.0)
        if prevAtkType ~= nil and type(ExecuteInGameThreadWithDelay) == "function" then
            local swEx = exterm
            pcall(function()
                ExecuteInGameThreadWithDelay(650, function()
                    if _G.DGEX_MAP_LOADING or not isValidObj(swEx) then return end
                    pcall(function()
                        if swEx.LastAttackType == 4 then
                            swEx.LastAttackType = prevAtkType
                        end
                    end)
                end)
            end)
        end
        util.log("[AttackDiag] 无目标(%s) -> 空挥 Montage=%s ok=%s via=%s playing=%s",
            tostring(nearDiag or "none"), playedName, tostring(okSwing), tostring(swingVia), tostring(isAnyMontagePlaying(exterm)))
        util.notify(string.format("空挥攻击动画: %s", okSwing and playedName or "播放失败"))
        return okSwing
    end

    util.notify("未找到攻击蒙太奇，已记录全部灭杀员蒙太奇到 UE4SS.log")
    return false
end

--- 安全只读获取灭杀员右手/槽位持物状态（绝不调用含 StructProperty 出参的 UFunction，也绝不读写结构体字段）
function M.getHandState(exterm)
    local st = {
        compValid = false,
        hasMesh = false,
        meshName = "nil",
        isVis = false,
        throwing = false,
        beltMesh = "nil",
        chestMesh = "nil",
    }
    if not isValidObj(exterm) then return st end

    pcall(function()
        local comp = exterm.PickedUpItemRightHand
        if isValidObj(comp) then
            st.compValid = true
            local sm = nil
            pcall(function() sm = comp.StaticMesh end)
            if isValidObj(sm) then
                st.hasMesh = true
                st.meshName = util.shortName(fullNameOf(sm) or "SM") or "SM"
            end
            local okVis, vis = pcall(function() return comp:IsVisible() == true end)
            if okVis then
                st.isVis = vis
            end
        end
    end)

    pcall(function()
        st.throwing = exterm.Throwing == true
    end)

    pcall(function()
        local belt = exterm.BeltItemMesh
        if isValidObj(belt) then
            local sm = belt.StaticMesh
            if isValidObj(sm) then
                st.beltMesh = util.shortName(fullNameOf(sm) or "SM") or "SM"
            end
        end
    end)

    pcall(function()
        local chest = exterm.ChestItemMesh
        if isValidObj(chest) then
            local sm = chest.StaticMesh
            if isValidObj(sm) then
                st.chestMesh = util.shortName(fullNameOf(sm) or "SM") or "SM"
            end
        end
    end)

    return st
end

--- 安全检查灭杀员当前手里是否拿有可见物品；返回 known, holding
function M.isHoldingItem(exterm)
    if not isValidObj(exterm) then return false, false end
    local st = M.getHandState(exterm)
    if st.compValid then
        return true, (st.hasMesh and st.isVis)
    end
    return false, false
end

local function isPickupCandidate(item, ctrl, extermWorld, blockDynamite)
    if not isValidObj(item) then return false end
    if blockDynamite and bossfight.isDynamiteActor(item) then return false end
    local fn = fullNameOf(item)
    if fn and fn:find("Default__", 1, true) then return false end
    if classNameOf(item) == "BP_PhysicsItem_CoOp_C" then return false end

    local destroying = false
    pcall(function() destroying = item:IsActorBeingDestroyed() == true end)
    if destroying then return false end

    local hasRoot = false
    pcall(function() hasRoot = isValidObj(item:K2_GetRootComponent()) end)
    if not hasRoot then return false end
    local isHidden = false
    pcall(function() isHidden = item:IsHidden() == true end)
    if isHidden then return false end

    if extermWorld then
        local itemWorld = nil
        pcall(function() itemWorld = fullNameOf(item:GetWorld()) end)
        if itemWorld and itemWorld ~= extermWorld then return false end
    end

    local attached, hidden, isCoOp, blocked = false, false, false, false
    pcall(function() attached = isValidObj(item:GetAttachParentActor()) end)
    pcall(function() hidden = item.bHiddenInGame == true end)
    if attached or hidden then return false end
    pcall(function()
        local out = { CoOpCarry = false }
        item:IsCoOpCarryItem_Int(out)
        isCoOp = out.CoOpCarry == true
    end)
    if isCoOp then return false end
    if isValidObj(ctrl) then
        pcall(function()
            local out = { Blocked = false }
            ctrl:ItemHasNeverPickUpTag(item, out)
            blocked = out.Blocked == true
        end)
    end
    return not blocked
end

local pickupItemClasses = {
    "BP_PhysicsItem_C",
    "BP_PhysicsItem_Roomba_C",
    "BP_Base_Item_C",
    "BP_MasterItem_C",
    "BP_Item_C",
}

local function pickupWorldName(actor)
    local worldName = nil
    pcall(function() worldName = fullNameOf(actor:GetWorld()) end)
    return worldName
end

--- 在附近 350cm 内扫描地图物品作为 ItemScan 兜底
local function findNearbyItemActor(exterm, maxRange, isDynamiteBlocked)
    local exLoc = nil
    pcall(function() exLoc = exterm:K2_GetActorLocation() end)
    if not exLoc then return nil, nil end

    local range = maxRange or 350.0
    local bestItem, bestDist = nil, range
    local classes = { table.unpack(pickupItemClasses) }
    table.insert(classes, 2, "BP_PhysicsItem_CoOp_C")
    for _, clsName in ipairs(classes) do
        pcall(function()
            local list = FindAllOf(clsName)
            if not list then return end
            for _, item in pairs(list) do
                if isValidObj(item) and not isDynamiteBlocked(item, exLoc, range) then
                    local okPos, pos = pcall(function() return item:K2_GetActorLocation() end)
                    if okPos and pos then
                        local dx = pos.X - exLoc.X
                        local dy = pos.Y - exLoc.Y
                        local dz = pos.Z - exLoc.Z
                        local d = math.sqrt(dx * dx + dy * dy + dz * dz)
                        if d <= bestDist then
                            bestDist = d
                            bestItem = item
                        end
                    end
                end
            end
        end)
        if isValidObj(bestItem) then break end
    end
    return bestItem, bestDist
end

local function findNearbyItemCandidates(exterm, maxRange, ctrl, maxCount, isDynamiteBlocked)
    local candidates = {}
    local exLoc = nil
    pcall(function() exLoc = exterm:K2_GetActorLocation() end)
    if not exLoc then return candidates end

    local extermWorld = pickupWorldName(exterm)
    local range = maxRange or 350.0
    local seen = {}
    for _, clsName in ipairs(pickupItemClasses) do
        local ok, list = pcall(FindAllOf, clsName)
        if ok and list then
            for _, item in pairs(list) do
                if not isDynamiteBlocked(item, exLoc, range) and isPickupCandidate(item, ctrl, extermWorld) then
                    local key = fullNameOf(item) or item
                    if not seen[key] then
                        seen[key] = true
                        local okPos, pos = pcall(function() return item:K2_GetActorLocation() end)
                        if okPos and pos then
                            local dx = pos.X - exLoc.X
                            local dy = pos.Y - exLoc.Y
                            local dz = pos.Z - exLoc.Z
                            local distSq = dx * dx + dy * dy + dz * dz
                            if distSq <= range * range then
                                candidates[#candidates + 1] = { item = item, key = key, distSq = distSq }
                            end
                        end
                    end
                end
            end
        end
    end
    table.sort(candidates, function(a, b) return a.distSq < b.distSq end)
    for i = #candidates, (maxCount or 3) + 1, -1 do
        candidates[i] = nil
    end
    return candidates
end

local function notifyDriverFeedback(driverPawn, msg)
    local pc = nil
    pcall(function() pc = isValidObj(driverPawn) and driverPawn:GetController() or nil end)
    if isValidObj(pc) then
        local okLocal, isLocal = pcall(function() return pc:IsLocalController() end)
        if okLocal and isLocal == false then
            pcall(function() pc:OC_ExterminatorAlert(FText(msg)) end)
            return
        end
    end
    util.notify(msg)
end

local function resolvePickupMontage()
    if _G.DGEX_MAP_LOADING then return nil end
    if isValidObj(cachedPickupMontage) then return cachedPickupMontage end

    local montage = montageByName["Anim_Take_From_Floor1_Montage"]
    if not isValidObj(montage) then
        local base = "/Game/AssetPacks/GenericNPCAnimPack/Animations/"
        for _, name in ipairs({ "Anim_Take_From_Floor1_Montage", "Anim_Take_From_Floor1-trap_Montage" }) do
            local path = base .. name .. "." .. name
            pcall(function() montage = StaticFindObject(path) end)
            if not isValidObj(montage) and type(LoadAsset) == "function" then
                pcall(function() montage = LoadAsset(path) end)
            end
            if isValidObj(montage) then break end
        end
    end
    if isValidObj(montage) then
        cachedPickupMontage = montage
        return montage
    end
end

local function confirmItemPickup(exterm, state, syncNet)
    if _G.DGEX_MAP_LOADING then return end
    if state then
        state.holdingItem = true
        state.throwConsumed = false
    end
    pcall(function()
        local meshComp = exterm.PickedUpItemRightHand
        if isValidObj(meshComp) then
            meshComp:SetHiddenInGame(false, true)
            meshComp:SetVisibility(true, true)
        end
    end)
    if syncNet then
        pcall(function() exterm:FlushNetDormancy() end)
        pcall(function() exterm:ForceNetUpdate() end)
    end
    if syncNet and config.pickupPlayAnimation ~= false and isValidObj(exterm) then
        local pm = resolvePickupMontage()
        if isValidObj(pm) then
            local okAnim, viaAnim = playSyncedMontage(exterm, pm, 1.45)
            util.log("[PickupAnim] ok=%s via=%s rate=1.45", tostring(okAnim), tostring(viaAnim))
        end
    end
end

--- 2b. 捡起附近地图上已有的物品（与扔出分开，绝不刷出新物品）
function M.pickUpItem(exterm, state, driverPawn)
    if not isValidObj(exterm) then
        util.notify("技能失败：当前没有控制中的灭杀员")
        return false
    end

    local fixHeldItem = config.fixHeldItemDesync ~= false
    local actionExtra = getActionExtraRange()
    clearStaleThrowingIfIdle(exterm)
    local before = M.getHandState(exterm)
    util.log("[TRACE Q] start: compValid=%s hasMesh=%s meshName=%s isVis=%s throwing=%s stateHolding=%s stateConsumed=%s extraRange=%.0f",
        tostring(before.compValid), tostring(before.hasMesh), tostring(before.meshName),
        tostring(before.isVis), tostring(before.throwing),
        tostring(state and state.holdingItem), tostring(state and state.throwConsumed), actionExtra)

    if (before.hasMesh and before.isVis) and (state and state.holdingItem == true) then
        if state then state.throwConsumed = false end
        if fixHeldItem then
            pcall(function() exterm:ForceNetUpdate() end)
        end
        notifyDriverFeedback(fixHeldItem and driverPawn or nil, "手里已经拿着物品了（先按 Y 扔出）")
        return false
    end

    local ctrl = nil
    if fixHeldItem then
        if before.hasMesh and not (state and state.holdingItem == true) then
            util.log("[TRACE Q] 检测到非持有态残留手部物品 (%s)，先清理再拾取", tostring(before.meshName))
            clearHeldItemVisualAndState(exterm)
            before = M.getHandState(exterm)
        end
        if state then state.holdingItem = false end
        pcall(function() ctrl = exterm:GetController() end)
    end

    local extermWorld
    local blockDynamite = false
    local dynamiteBlockedLogged = false
    if fixHeldItem or (bossfight.isEnabled() and config.bossMaps.preventBossSelfDynamite ~= false) then
        extermWorld = pickupWorldName(exterm)
    end
    if bossfight.isEnabled() and config.bossMaps.preventBossSelfDynamite ~= false then
        blockDynamite = bossfight.isBossMapEnabled(extermWorld)
        if not blockDynamite and not bossfight.isHideout02Map(extermWorld) and not bossfight.isHideout1BMap(extermWorld) then
            local gs
            pcall(function()
                local world = exterm:GetWorld()
                if isValidObj(world) then gs = world.GameState end
            end)
            blockDynamite = bossfight.isBossFightActive(exterm, gs)
        end
    end

    local function isDynamiteBlocked(item, exLoc, range)
        if not blockDynamite or not bossfight.isDynamiteActor(item) then return false end
        if dynamiteBlockedLogged then return true end

        if exLoc then
            if not extermWorld or pickupWorldName(item) ~= extermWorld then return true end
            local hid = false
            pcall(function() hid = (item.bHiddenInGame == true) end)
            if not hid then
                pcall(function() hid = (item:IsHidden() == true) end)
            end

            local attached = false
            pcall(function() attached = isValidObj(item:GetAttachParentActor()) end)
            if hid or attached then return true end

            local ok, nearby = pcall(function()
                local pos = item:K2_GetActorLocation()
                local dx = pos.X - exLoc.X
                local dy = pos.Y - exLoc.Y
                local dz = pos.Z - exLoc.Z
                return dx * dx + dy * dy + dz * dz <= range * range
            end)
            if not ok or not nearby then return true end
        end

        util.log("[BossFight] 已阻止 Boss %s 拾取炸药 (%s)",
            bossfight.getBossLabel(exterm), util.shortName(fullNameOf(item) or "Dynamite"))
        dynamiteBlockedLogged = true
        return true
    end

    -- ItemScan 是 0 实参函数，不能传参数
    local itemActor = nil
    local okScan, res = pcall(function() return exterm:ItemScan() end)
    if okScan and res ~= nil then
        if isValidObj(res) then
            itemActor = res
        elseif type(res) == "table" and isValidObj(res.Closest) then
            itemActor = res.Closest
        end
    elseif not okScan then
        util.log("ItemScan 调用异常: %s", tostring(res))
    end

    if isDynamiteBlocked(itemActor) then itemActor = nil end

    if fixHeldItem then
        local function hasNewHandMesh(hand)
            return hand.hasMesh and (not before.hasMesh or hand.meshName ~= before.meshName
                or (hand.isVis and not before.isVis))
        end
        local function tryCandidate(candidate)
            local name = util.shortName(fullNameOf(candidate) or "Item")
            local ok, err = pcall(function() exterm:PickUpItem_Int(candidate, true) end)
            local afterDirect = M.getHandState(exterm)
            if not hasNewHandMesh(afterDirect) and isPickupCandidate(candidate, ctrl, extermWorld, blockDynamite) then
                ok, err = pcall(function() exterm:Server_HandlePickUpItem(candidate) end)
                afterDirect = M.getHandState(exterm)
            end
            util.log("[TRACE Q] pickup %s ok=%s err=%s hasMesh=%s meshName=%s isVis=%s",
                name, tostring(ok), tostring(err), tostring(afterDirect.hasMesh),
                tostring(afterDirect.meshName), tostring(afterDirect.isVis))
            if hasNewHandMesh(afterDirect) then
                confirmItemPickup(exterm, state, true)
                util.notify(string.format("捡起物品 %s: 已触发", name))
                return true
            end
            return false
        end

        local scanKey = nil
        local attempts = 0
        if isPickupCandidate(itemActor, ctrl, extermWorld) then
            scanKey = fullNameOf(itemActor) or itemActor
            attempts = 1
            if tryCandidate(itemActor) then return true end
        end
        for _, candidate in ipairs(findNearbyItemCandidates(exterm, 350.0 + actionExtra, ctrl, 3, isDynamiteBlocked)) do
            if attempts == 3 then break end
            if candidate.key ~= scanKey and isPickupCandidate(candidate.item, ctrl, extermWorld, blockDynamite) then
                attempts = attempts + 1
                if tryCandidate(candidate.item) then return true end
            end
        end
    else
        if not isValidObj(itemActor) then
            local nearItem, nearDist = findNearbyItemActor(exterm, 350.0 + actionExtra, isDynamiteBlocked)
            if isValidObj(nearItem) then
                itemActor = nearItem
                util.log("ItemScan 未返回，已通过 FindAllOf 找到最近物品 %s (%.0fcm)",
                    util.shortName(fullNameOf(nearItem) or "Item"), nearDist or 0)
            end
        end
        if isValidObj(itemActor) then
            local ok, err = pcall(function() exterm:PickUpItem_Int(itemActor, false) end)
            if not ok then
                ok, err = pcall(function() exterm:Server_HandlePickUpItem(itemActor) end)
            end
            if ok then confirmItemPickup(exterm, state, false) end
            local afterDirect = M.getHandState(exterm)
            util.log("[TRACE Q] after direct pickup ok=%s err=%s hasMesh=%s meshName=%s isVis=%s",
                tostring(ok), tostring(err), tostring(afterDirect.hasMesh),
                tostring(afterDirect.meshName), tostring(afterDirect.isVis))
            util.notify(string.format("捡起物品 %s: %s",
                util.shortName(fullNameOf(itemActor) or "Item"),
                ok and "已触发" or ("失败:" .. tostring(err))))
            return ok
        end
    end

    -- 原版兜底会自行选物，无法应用炸药过滤。
    if blockDynamite then
        notifyDriverFeedback(driverPawn, "附近没有可拾取物品（Boss John 无法拾取炸药）")
        return false
    end
    local okCheck, errCheck = pcall(function() exterm:CheckForItemsToPickUp() end)
    local after = M.getHandState(exterm)
    util.log("[TRACE Q] after CheckForItemsToPickUp ok=%s err=%s hasMesh=%s meshName=%s isVis=%s throwing=%s",
        tostring(okCheck), tostring(errCheck), tostring(after.hasMesh),
        tostring(after.meshName), tostring(after.isVis), tostring(after.throwing))

    local pickedUp = (after.hasMesh and after.isVis)
        or (after.hasMesh and not before.hasMesh)
        or (after.meshName ~= before.meshName and after.meshName ~= "nil")
        or (after.isVis and not before.isVis)

    if fixHeldItem then
        pickedUp = after.hasMesh and (not before.hasMesh or after.meshName ~= before.meshName
            or (after.isVis and not before.isVis))
    end
    if pickedUp then
        confirmItemPickup(exterm, state, fixHeldItem)
        util.notify("已捡起附近物品")
        return true
    end
    notifyDriverFeedback(fixHeldItem and driverPawn or nil, "附近没有可拾取的物品")
    return false
end

--- 安全调用 BP_Exterminator_C:CheckKickOverlap_Int(out Success)
function M.checkKickOverlap(exterm)
    if not isValidObj(exterm) then return false, "invalid" end
    pcall(function() exterm.TimesAttackedWhenCarryingAnItem = 0 end)
    local out = {}
    local ok, res = pcall(function() return exterm:CheckKickOverlap_Int(out) end)
    pcall(function() exterm.TimesAttackedWhenCarryingAnItem = 0 end)
    if ok then
        local val = (type(out) == "table" and out.Success ~= nil) and out.Success or res
        return true, val
    end
    local ok2, res2 = pcall(function() return exterm:CheckKickOverlap_Int(false) end)
    pcall(function() exterm.TimesAttackedWhenCarryingAnItem = 0 end)
    if ok2 then
        return true, res2
    end
    return false, tostring(res)
end

local function replaySuppressedKick(exterm)
    local kickM = findCachedKickMontage()
    if isValidObj(kickM) then
        local okK, viaK = playSyncedMontage(exterm, kickM, 1.0)
        util.log("[Kick] 检测到原版 1s DoOnce 抑制踢击动画，已补播同步踢击蒙太奇 ok=%s via=%s", tostring(okK), tostring(viaK))
    end
end

local function launchRaccoonReplicated(r, vel, beforeLegacyLaunch)
    if _G.DGEX_MAP_LOADING then return false end
    if not config.skills or config.skills.useReplicatedKickLaunch ~= false then
        local okInt = pcall(function() r:OC_LaunchCharacter_Int(vel) end)
        if okInt then return true, "OC_LaunchCharacter_Int" end
        local okRPC = pcall(function() r:OC_LaunchCharacter(vel) end)
        if okRPC then return true, "OC_LaunchCharacter" end
    end
    if beforeLegacyLaunch then pcall(beforeLegacyLaunch) end
    local ok = pcall(function() r:LaunchCharacter(vel, true, true) end)
    return ok, "LaunchCharacter"
end

--- 2. 踢击 / 踢飞障碍物与前方浣熊
function M.kick(exterm, driverName, currentYaw, driverPawn, onKickWindowStart)
    if _G.DGEX_MAP_LOADING then return false end
    if not isValidObj(exterm) then
        util.notify("技能失败：当前没有控制中的灭杀员")
        return false
    end

    local sk = config.skills or {}
    local nc = config.netComp or {}
    local actionExtra = getActionExtraRange()
    local kickRange = (sk.kickRange or 260.0) + actionExtra
    local kickConeDeg = sk.kickConeDeg or 75.0
    local pointBlank = 120.0
    local minDot = math.cos(math.rad(kickConeDeg))

    -- 用水平距离 + 地面高度差查找目标（灭杀员质心比浣熊高约 116cm，避免 3D 距离吃掉水平射程）
    local target = nil
    pcall(function()
        local exLoc = exterm:K2_GetActorLocation()
        local exRot = exterm:K2_GetActorRotation()
        local yawDeg = (exRot and exRot.Yaw) or currentYaw or 0.0
        local fx, fy, aimFx, aimFy = getForwardAndAimVectors(exterm, driverPawn, yawDeg)
        local list = FindAllOf(config.raccoonClass)
        if not list or not exLoc then return end
        local bestD = kickRange
        for _, r in pairs(list) do
            if isValidObj(r) and classNameOf(r) == config.raccoonClass then
                local rFull = fullNameOf(r)
                if rFull and rFull ~= driverName and not isImmune(rFull) then
                    local okPos, pos = pcall(function() return r:K2_GetActorLocation() end)
                    if okPos and pos then
                        local dx, dy, dz = pos.X - exLoc.X, pos.Y - exLoc.Y, pos.Z - exLoc.Z
                        local d2 = math.sqrt(dx * dx + dy * dy)
                        if d2 <= bestD and dz >= -280.0 and dz <= 180.0 then
                            local inCone = (d2 <= pointBlank)
                            if not inCone and d2 > 1.0 then
                                local ux, uy = dx / d2, dy / d2
                                local dotBody = ux * fx + uy * fy
                                local dotAim = aimFx and (ux * aimFx + uy * aimFy) or -1.0
                                inCone = math.max(dotBody, dotAim) >= minDot
                            end
                            if inCone then
                                bestD = d2
                                target = r
                            end
                        end
                    end
                end
            end
        end
    end)
    if isValidObj(target) then
        faceTarget(exterm, target, driverPawn)
    end

    if type(onKickWindowStart) == "function" then
        pcall(onKickWindowStart, 110)
    end

    local fixKickComboAnim = nc.enabled ~= false and nc.fixKickComboAnim ~= false
    local stoppedPrevKick = false
    -- 立即停止上一脚，等待 AnimInstance Tick 清理已停止的蒙太奇。
    pcall(function()
        local mesh = exterm.Mesh
        local anim = isValidObj(mesh) and mesh:GetAnimInstance() or nil
        if isValidObj(anim) then
            local curM = anim:GetCurrentActiveMontage()
            if isValidObj(curM) then
                local mn = string.lower(util.shortName(fullNameOf(curM) or "") or "")
                if mn:find("kick", 1, true) then
                    anim:Montage_Stop(fixKickComboAnim and 0.0 or 0.05, curM)
                    stoppedPrevKick = true
                end
            elseif fixKickComboAnim and curM == nil and isValidObj(cachedKickMontage)
                and anim:Montage_IsPlaying(cachedKickMontage) == true then
                anim:Montage_Stop(0.0, cachedKickMontage)
            end
        end
    end)

    pcall(function() exterm.TimesAttackedWhenCarryingAnItem = 0 end)
    local ok = pcall(function() exterm:KickItemOutOfWayAnimation() end)
    local okChk, chkRes = M.checkKickOverlap(exterm)
    pcall(function() exterm.TimesAttackedWhenCarryingAnItem = 0 end)
    local hasClientAim = nc.enabled ~= false and nc.compensateActionRange ~= false
        and remoteHint ~= nil and type(remoteHint.aimYaw) == "number" and isValidObj(driverPawn)
    util.log("[Kick] KickItemOutOfWayAnimation=%s CheckKickOverlap_Int ok=%s res=%s extraRange=%.0f clientAim=%s",
        tostring(ok), tostring(okChk), tostring(chkRes), actionExtra, tostring(hasClientAim))
    M.probeDoorsNear(exterm)
    local doorCount, doorBlockedReason = M.kickDoorsNear(exterm, currentYaw, driverPawn)

    -- 先让原版踹门路径播放 FrontKick，再补播被 DoOnce 吞掉的踢击。
    if fixKickComboAnim then
        kickAnimFallbackSeq = kickAnimFallbackSeq + 1
        local seq = kickAnimFallbackSeq
        if not getActiveMontage(exterm) then
            replaySuppressedKick(exterm)
        elseif stoppedPrevKick then
            local fbExterm = exterm
            ExecuteInGameThreadWithDelay(45, function()
                if _G.DGEX_MAP_LOADING then return end
                if seq ~= kickAnimFallbackSeq then return end
                if not isValidObj(fbExterm) then return end
                if getActiveMontage(fbExterm) then return end
                replaySuppressedKick(fbExterm)
            end)
        end
    end

    local kickedCount = 0
    pcall(function()
        local exLoc = exterm:K2_GetActorLocation()
        local exRot = exterm:K2_GetActorRotation()
        local yawDeg = (exRot and exRot.Yaw) or currentYaw or 0.0
        local fx, fy, aimFx, aimFy = getForwardAndAimVectors(exterm, driverPawn, yawDeg)

        local list = FindAllOf(config.raccoonClass)
        if not list then return end
        for _, r in pairs(list) do
            if isValidObj(r) and classNameOf(r) == config.raccoonClass then
                local rFull = fullNameOf(r)
                if rFull and rFull ~= driverName then
                    local okPos, rLoc = pcall(function() return r:K2_GetActorLocation() end)
                    if okPos and rLoc then
                        local dx = rLoc.X - exLoc.X
                        local dy = rLoc.Y - exLoc.Y
                        local dz = rLoc.Z - exLoc.Z
                        local dist2D = math.sqrt(dx * dx + dy * dy)
                        local ux, uy = fx, fy
                        if dist2D > 1.0 then
                            ux, uy = dx / dist2D, dy / dist2D
                        end
                        local dotBody = ux * fx + uy * fy
                        local dotAim = aimFx and (ux * aimFx + uy * aimFy) or -1.0
                        local dot = math.max(dotBody, dotAim)
                        local imm = isImmune(rFull)
                        local inRange = (dist2D <= kickRange and dz >= -280.0 and dz <= 180.0)
                        local inCone = (dot >= minDot or dist2D <= pointBlank)
                        if not imm and inRange and inCone then
                            local cmc, mm, climbing, ragdolled = nil, -1, false, false
                            pcall(function()
                                cmc = r.CharacterMovement
                                if isValidObj(cmc) then mm = cmc.MovementMode or -1 end
                            end)
                            climbing = mm == 5 or mm == 6
                            pcall(function() climbing = climbing or r["isClimbing?"] == true end)
                            pcall(function()
                                if r.bIsCrouched == true then r:UnCrouch(false) end
                            end)
                            pcall(function() ragdolled = (r.Ragdolled == true) end)
                            local kickVel = { X = ux * 850.0, Y = uy * 850.0, Z = 380.0 }
                            local launched, launchVia = launchRaccoonReplicated(r, kickVel, function()
                                -- 原生 RPC 会在拥有端按 MovementMode 脱墙，旧版回退才需要手动清理。
                                if climbing then pcall(function() r["isClimbing?"] = false end) end
                                if mm == 5 or mm == 6 then pcall(function() cmc:SetMovementMode(3, 0) end) end
                            end)
                            if ragdolled then
                                pcall(function()
                                    local rm = r.Mesh
                                    if isValidObj(rm) then
                                        rm:SetPhysicsLinearVelocity(kickVel, false, FName("None"))
                                    end
                                end)
                            end
                            if type(sk.kickStunSec) == "number" and sk.kickStunSec > 0.05 and not ragdolled then
                                pcall(function()
                                    r:KnockOutRaccoon(sk.kickStunSec, { X = ux, Y = uy, Z = 0.35 }, 750.0, true, exterm, true, true, false, 0)
                                end)
                            end
                            if launched or ragdolled then kickedCount = kickedCount + 1 end
                            util.log("[KickDiag] 踢飞 %s d2=%.0f dz=%.0f dot=%.2f mm=%d climb=%s ragdoll=%s ok=%s via=%s stun=%.2f",
                                util.shortName(rFull), dist2D, dz, dot, mm, tostring(climbing), tostring(ragdolled),
                                tostring(launched), tostring(launchVia), tonumber(sk.kickStunSec) or 0.0)
                        elseif dist2D <= 400.0 then
                            local mm = -1
                            pcall(function()
                                local cmc = r.CharacterMovement
                                if isValidObj(cmc) then mm = cmc.MovementMode or -1 end
                            end)
                            util.log("[KickDiag] 跳过附近浣熊 %s d2=%.0f dz=%.0f dot=%.2f(min=%.2f) imm=%s mm=%d",
                                util.shortName(rFull), dist2D, dz, dot, minDot, tostring(imm), mm)
                        end
                    end
                end
            end
        end
    end)

    -- 直接踢飞前方锥形范围内的物理道具（不依赖 vol_Kick 重叠事件，避免重叠盒刚开启时尚未刷新导致踢不到）
    local itemCount = 0
    pcall(function()
        local exLoc = exterm:K2_GetActorLocation()
        local exRot = exterm:K2_GetActorRotation()
        local yawDeg = (exRot and exRot.Yaw) or currentYaw or 0.0
        local fx, fy, aimFx, aimFy = getForwardAndAimVectors(exterm, driverPawn, yawDeg)
        local itemRange = (sk.kickItemRange or 230.0) + actionExtra
        local heldMesh = nil
        pcall(function() heldMesh = exterm.PickedUpItemRightHand end)
        for _, clsName in ipairs({ "BP_PhysicsItem_C", "BP_PhysicsItem_CoOp_C", "BP_PhysicsItem_Roomba_C", "BP_TestItem_C" }) do
            pcall(function()
                local list = FindAllOf(clsName)
                if not list then return end
                for _, it in pairs(list) do
                    if isValidObj(it) then
                        local okPos, pos = pcall(function() return it:K2_GetActorLocation() end)
                        if okPos and pos then
                            local dx, dy, dz = pos.X - exLoc.X, pos.Y - exLoc.Y, pos.Z - exLoc.Z
                            local d2 = math.sqrt(dx * dx + dy * dy)
                            if d2 <= itemRange and dz > -200.0 and dz < 120.0 then
                                local ux, uy = fx, fy
                                if d2 > 1.0 then ux, uy = dx / d2, dy / d2 end
                                local dotBody = ux * fx + uy * fy
                                local dotAim = aimFx and (ux * aimFx + uy * aimFy) or -1.0
                                if math.max(dotBody, dotAim) >= minDot or d2 <= 90.0 then
                                    local root = nil
                                    pcall(function() root = it:K2_GetRootComponent() end)
                                    local attachedParent = nil
                                    pcall(function() attachedParent = it:GetAttachParentActor() end)
                                    if isValidObj(root) and not isValidObj(attachedParent) then
                                        local kv = { X = ux * 1100.0, Y = uy * 1100.0, Z = 450.0 }
                                        pcall(function() root:SetSimulatePhysics(true) end)
                                        local okV = pcall(function() root:SetPhysicsLinearVelocity(kv, false, FName("None")) end)
                                        if okV then
                                            itemCount = itemCount + 1
                                            util.log("灭杀员踢飞道具 %s (距离 %.0f)", util.shortName(fullNameOf(it) or "Item"), d2)
                                        end
                                    end
                                end
                            end
                        end
                    end
                end
            end)
        end
    end)

    if kickedCount > 0 or itemCount > 0 or (doorCount or 0) > 0 then
        pcall(function() exterm:server_SpawnHitFX() end)
        pcall(function() exterm:MC_SpawnHitFX() end)
        if (doorCount or 0) > 0 and kickedCount == 0 and itemCount == 0 then
            util.notify(string.format("灭杀员踹开了 %d 扇门！", doorCount))
        else
            util.notify(string.format("灭杀员踢击命中: 浣熊 %d / 道具 %d / 门 %d", kickedCount, itemCount, doorCount or 0))
        end
    elseif doorBlockedReason == "key" then
        notifyDriverFeedback(driverPawn, "该门需要钥匙，无法直接踹开")
    elseif doorBlockedReason == "oneway" then
        notifyDriverFeedback(driverPawn, "单向门无法从这一侧踹开")
    else
        util.notify(string.format("灭杀员踢击: %s", ok and "已触发" or "调用失败"))
    end
    return ok or (kickedCount > 0) or (itemCount > 0) or ((doorCount or 0) > 0)
end

--- 踢门排查：列出附近门类 Actor 及其与开门/踢门相关的函数签名、关键属性与碰撞组件（只读不调用）
local DOOR_CLASSES = {
    "BP_Door_C", "BP_Door_Office_01_C", "BP_Door_Office_C", "BP_Door_Shed_C",
    "BP_Door_Greenhouse_C", "BP_Door_Hideout_C", "BP_HideoutDoor_Apartment_C",
    "BP_BarnDoors_C", "BP_BarnLockedDoor_C", "BP_FarmhouseDoor_C", "BP_HouseBasementDoor_C",
    "BP_OneWayDoor_C", "BP_OneWayDoor_DoubleDoor_C", "BP_OneWayDoorInteract_C",
    "BP_OneWayDoorInteract_DoubleDoor_C", "BP_OneWayDoorRegularDoorInteract_C",
    "BP_OneWayDoorRegularDoorCannotOpenInteract_C", "BP_ToiletDoor_C", "BP_SecurityWingDoors_C",
    "BP_SecurityWingDoors_OneDoor_C", "BP_LockedDoorRequiresKey_C", "BP_HideoutDoors_C",
    "BP_VaultDoor_C", "BP_VaultKeyDoor_C", "BP_VaultKeyhole_C",
}
M.DOOR_CLASSES = DOOR_CLASSES

local DOOR_PRIM_TYPES = {
    BoolProperty = true,
    IntProperty = true,
    ByteProperty = true,
    FloatProperty = true,
    DoubleProperty = true,
}

local function getAllDoorClasses()
    if cachedDoorClasses ~= nil then return cachedDoorClasses end
    local seen = {}
    local out = {}
    for _, cls in ipairs(DOOR_CLASSES) do
        if not seen[cls] then
            seen[cls] = true
            out[#out + 1] = cls
        end
    end
    pcall(function()
        local bpClasses = FindAllOf("BlueprintGeneratedClass")
        if not bpClasses then return end
        for _, c in pairs(bpClasses) do
            if isValidObj(c) then
                local okN, cn = pcall(function() return c:GetFName():ToString() end)
                if okN and cn and cn:sub(1, 3) == "BP_" and not seen[cn] then
                    local lo = string.lower(cn)
                    if lo:find("door", 1, true) or lo:find("gate", 1, true)
                        or lo:find("shutter", 1, true) or lo:find("hatch", 1, true) then
                        seen[cn] = true
                        out[#out + 1] = cn
                    end
                end
            end
        end
    end)
    cachedDoorClasses = out
    return out
end

local function walkDoorClassChain(obj, fn)
    local cur = nil
    pcall(function() cur = obj:GetClass() end)
    local depth = 0
    local visited = {}
    while isValidObj(cur) and depth < 8 do
        local cn = nil
        pcall(function() cn = cur:GetFName():ToString() end)
        if not cn or visited[cn] or cn == "Actor" or cn == "Pawn" or cn == "Character" or cn == "Object" then
            break
        end
        visited[cn] = true
        fn(cur, cn)
        local sup = nil
        pcall(function() sup = cur:GetSuperStruct() end)
        if not isValidObj(sup) then break end
        cur = sup
        depth = depth + 1
    end
end

local function isBpTempVar(pn)
    if not pn then return true end
    return pn:sub(1, 9) == "CallFunc_"
        or pn:sub(1, 7) == "K2Node_"
        or pn:sub(1, 5) == "Temp_"
        or pn:sub(1, 12) == "NewLocalVar_"
end

local SWING_DOOR_CLASSES = {
    "BP_Door_C",
    "BP_Door_Office_01_C",
    "BP_Door_Greenhouse_C",
    "BP_Door_Shed_C",
    "BP_Door_Hideout_C",
    "BP_FarmhouseDoor_C",
    "BP_HouseBasementDoor_C",
    "BP_ToiletDoor_C",
    "BP_HideoutDoor_Apartment_C",
}

local SPECIAL_ONEWAY_DOOR_CLASSES = {
    "BP_OneWayDoor_C",
    "BP_OneWayDoor_DoubleDoor_C",
}

local function getDoorCenterLoc(door)
    local loc = nil
    pcall(function()
        local dc = door.DoorCenter
        if isValidObj(dc) then
            loc = dc:K2_GetComponentLocation()
        end
    end)
    if not loc then
        pcall(function() loc = door:K2_GetActorLocation() end)
    end
    return loc
end

local function isActorOnOneWayUnlockSide(door, actor)
    if not isValidObj(door) or not isValidObj(actor) then return false end
    local onUnlock = false
    pcall(function()
        local comp = door.OneWayDoorInteract
        local child = isValidObj(comp) and comp.ChildActor or nil
        if isValidObj(child) then
            local out = { OnUnlockSide = false }
            child:IsOnUnlockSide(actor, out)
            onUnlock = (out.OnUnlockSide == true)
        end
    end)
    return onUnlock
end

local function doorNowOpening(door)
    local isOpen, opening = false, false
    pcall(function() isOpen = (door.doorIsOpen == true) end)
    pcall(function() opening = (door.OpeningClosing == true) end)
    return isOpen or opening, isOpen, opening
end

--- 主动踹开前方的普通门，以及原版允许突破或可从当前侧解锁的单向门
function M.kickDoorsNear(exterm, currentYaw, driverPawn)
    if not isValidObj(exterm) then return 0 end
    local exLoc, exRot = nil, nil
    pcall(function() exLoc = exterm:K2_GetActorLocation() end)
    pcall(function() exRot = exterm:K2_GetActorRotation() end)
    if not exLoc then return 0 end

    local yawDeg = (exRot and exRot.Yaw) or currentYaw or 0.0
    local fx, fy, aimFx, aimFy = getForwardAndAimVectors(exterm, driverPawn, yawDeg)
    local minDot = math.cos(math.rad(82.0))
    local actionExtra = getActionExtraRange()

    local function getKickableDoorDistance(p)
        if not p then return nil end
        local dx, dy, dz = p.X - exLoc.X, p.Y - exLoc.Y, p.Z - exLoc.Z
        local d2 = math.sqrt(dx * dx + dy * dy)
        if not (d2 <= (260.0 + actionExtra) and math.abs(dz) <= 220.0) then return nil end
        if d2 <= 150.0 then return d2 end
        local ux, uy = dx / d2, dy / d2
        local dotBody = ux * fx + uy * fy
        local dotAim = aimFx and (ux * aimFx + uy * aimFy) or -1.0
        if math.max(dotBody, dotAim) >= minDot then return d2 end
    end

    local ctrl = nil
    pcall(function() ctrl = exterm:GetController() end)

    local visited = {}
    local opened = 0
    local blockedReason = nil

    for _, cls in ipairs(SWING_DOOR_CLASSES) do
        pcall(function()
            local list = FindAllOf(cls)
            if not list then return end
            for _, d in pairs(list) do
                if isValidObj(d) then
                    local dFull = fullNameOf(d)
                    if dFull and not visited[dFull] and not dFull:find("Default__", 1, true) then
                        visited[dFull] = true
                        local d2 = getKickableDoorDistance(getDoorCenterLoc(d))
                        if d2 then
                            local isOpen, opening = false, false
                            local needsKey, isLocked, canBreach, isOneWay = false, false, false, false
                            pcall(function() isOpen = (d.doorIsOpen == true) end)
                            pcall(function() opening = (d.OpeningClosing == true) end)
                            pcall(function()
                                needsKey = (d.LockedRequiresKeyItem == true) or (d.IsLockedRequiresKeyItem == true)
                            end)
                            pcall(function() isLocked = (d["doorLocked?"] == true) end)
                            pcall(function() canBreach = (d.ExterminatorCanBreachOneWay == true) end)
                            pcall(function() isOneWay = (d.IsOneWayDoor == true) end)

                            local shortD = util.shortName(dFull)
                            if isOpen or opening then
                                -- 门已打开或正在开关，跳过
                            elseif needsKey then
                                util.log("[KickDoor] 跳过需要钥匙的门 %s (d2=%.0f)", shortD, d2)
                                blockedReason = blockedReason or "key"
                            elseif config.respectOneWayDoorBreach ~= false and isOneWay then
                                if canBreach then
                                    local ok1, err1 = pcall(function() d:InteractWithDoor_Int(exterm, nil, true) end)
                                    local nowOpening, aftOpen, aftAnim = doorNowOpening(d)
                                    if ok1 and nowOpening then
                                        opened = opened + 1
                                        local aftOneWay = nil
                                        pcall(function() aftOneWay = d.IsOneWayDoor end)
                                        util.log("[KickDoor] 已破除并踹开单向门 %s (d2=%.0f) via InteractWithDoor_Int(breach=true) -> doorIsOpen=%s OpeningClosing=%s IsOneWayDoor=%s",
                                            shortD, d2, tostring(aftOpen), tostring(aftAnim), tostring(aftOneWay))
                                    else
                                        util.log("[KickDoor] 可突破单向门 %s 尝试破除未立即打开 (ok=%s err=%s)",
                                            shortD, tostring(ok1), tostring(err1))
                                    end
                                elseif isActorOnOneWayUnlockSide(d, exterm) then
                                    pcall(function() d:DeactivateObstacle_Int() end)
                                    pcall(function() d:MC_OneWayDoorUnlocked() end)
                                    pcall(function() d:UnlockDoubleDoorPartner() end)
                                    pcall(function() d:InteractWithDoor_Int(exterm, nil, true) end)
                                    local nowOpening, aftOpen, aftAnim = doorNowOpening(d)
                                    if nowOpening then
                                        opened = opened + 1
                                        local aftOneWay = nil
                                        pcall(function() aftOneWay = d.IsOneWayDoor end)
                                        util.log("[KickDoor] 从可解锁侧打开单向门 %s (d2=%.0f) -> doorIsOpen=%s OpeningClosing=%s IsOneWayDoor=%s",
                                            shortD, d2, tostring(aftOpen), tostring(aftAnim), tostring(aftOneWay))
                                    end
                                else
                                    pcall(function() d:LockedShake() end)
                                    util.log("[KickDoor] 跳过不可从该侧踹开的单向门 %s (d2=%.0f, IsOneWayDoor=true, ExterminatorCanBreachOneWay=false, onUnlockSide=false)",
                                        shortD, d2)
                                    blockedReason = blockedReason or "oneway"
                                end
                            elseif isLocked and not canBreach then
                                util.log("[KickDoor] 跳过不可突破的锁门 %s (d2=%.0f)", shortD, d2)
                            else
                                -- 源码 BP_Exterminator.cpp:L3340 原版踢门直接传 InteractWithDoor_Int(this, nil, true)，
                                -- BP_Door.cpp:L1176 内部会在 ExterminatorCanBreachOneWay=true 时自动破除单向门
                                local method = nil

                                local ok1, err1 = pcall(function() d:InteractWithDoor_Int(exterm, nil, true) end)
                                if ok1 and doorNowOpening(d) then
                                    method = "InteractWithDoor_Int(nil,alt=true)"
                                else
                                    local ok2, err2 = pcall(function() d:InteractWithDoor_Int(exterm, nil, false) end)
                                    if ok2 and doorNowOpening(d) then
                                        method = "InteractWithDoor_Int(nil,alt=false)"
                                    else
                                        local ok3, err3 = pcall(function() d:TriggerDoor(0.25, ctrl, true) end)
                                        if ok3 then
                                            method = "TriggerDoor(0.25,deadly=true)"
                                        else
                                            util.log("[KickDoor] 踹门失败 %s: e1=%s e2=%s e3=%s",
                                                shortD, tostring(err1), tostring(err2), tostring(err3))
                                        end
                                    end
                                end

                                if method then
                                    opened = opened + 1
                                    local aftOpen, aftAnim = false, false
                                    pcall(function() aftOpen = (d.doorIsOpen == true) end)
                                    pcall(function() aftAnim = (d.OpeningClosing == true) end)
                                    util.log("[KickDoor] 已踹开门 %s (d2=%.0f) via %s -> doorIsOpen=%s OpeningClosing=%s",
                                        shortD, d2, method, tostring(aftOpen), tostring(aftAnim))
                                end
                            end
                        end
                    end
                end
            end
        end)
    end
    local mf = config.mapFeatures or {}
    if mf.enabled ~= false and mf.oneWayDoubleDoorKick ~= false then
        local extermWorld = pickupWorldName(exterm)
        for _, cls in ipairs(SPECIAL_ONEWAY_DOOR_CLASSES) do
            pcall(function()
                for _, d in pairs(FindAllOf(cls) or {}) do
                    local dFull = fullNameOf(d)
                    if dFull and not visited[dFull] and not dFull:find("Default__", 1, true) then
                        visited[dFull] = true
                        local destroying = false
                        pcall(function() destroying = (d:IsActorBeingDestroyed() == true) end)
                        local doorWorld = extermWorld and pickupWorldName(d)
                        if not destroying and (not doorWorld or doorWorld == extermWorld) then
                            local p = nil
                            pcall(function()
                                local mesh = d.DoorMesh
                                if isValidObj(mesh) then p = mesh:K2_GetComponentLocation() end
                            end)
                            if not p then pcall(function() p = d:K2_GetActorLocation() end) end
                            local d2 = getKickableDoorDistance(p)
                            if d2 then
                                local isAct = false
                                pcall(function() isAct = (d.IsActivated == true) end)
                                if not isAct then
                                    -- nil 走原生非浣熊破门路径，避免计入浣熊任务进度。
                                    pcall(function() d:MeleeBreakOpen_Int(nil) end)
                                    local aftAct = false
                                    pcall(function() aftAct = (d.IsActivated == true) end)
                                    if not aftAct then
                                        pcall(function() d:Server_GenericToollessInteraction(nil) end)
                                        pcall(function() aftAct = (d.IsActivated == true) end)
                                    end
                                    if aftAct then
                                        opened = opened + 1
                                        local shortD = util.shortName(dFull)
                                        util.log("[KickDoor] 已破除单向特殊门 %s (d2=%.0f) -> IsActivated=%s", shortD, d2, tostring(aftAct))
                                    end
                                end
                            end
                        end
                    end
                end
            end)
        end
    end
    return opened, blockedReason
end

function M.probeDoorsNear(exterm)
    local exLoc = nil
    pcall(function() exLoc = exterm:K2_GetActorLocation() end)
    if not exLoc then return end
    local found = {}
    local allDoorClasses = getAllDoorClasses()
    for _, cls in ipairs(allDoorClasses) do
        pcall(function()
            local list = FindAllOf(cls)
            if not list then return end
            for _, d in pairs(list) do
                if isValidObj(d) then
                    local okP, p = pcall(function() return d:K2_GetActorLocation() end)
                    if okP and p then
                        local dx, dy = p.X - exLoc.X, p.Y - exLoc.Y
                        local dz = p.Z - exLoc.Z
                        local dist = math.sqrt(dx * dx + dy * dy)
                        if dist < 500.0 and math.abs(dz) < 300.0 then
                            found[#found + 1] = string.format("%s(%.0f)", util.shortName(fullNameOf(d) or cls), dist)
                            if not doorFuncLogged[cls] then
                                doorFuncLogged[cls] = true
                                local chain = {}
                                local fnSeen = {}
                                local fnSigs = {}
                                local propSeen = {}
                                local propVals = {}
                                local compSeen = {}
                                local compNames = {}
                                local dFull = fullNameOf(d)
                                walkDoorClassChain(d, function(ucls, ucn)
                                    chain[#chain + 1] = ucn
                                    pcall(function()
                                        ucls:ForEachFunction(function(fn)
                                            local n = nil
                                            pcall(function() n = fn:GetFName():ToString() end)
                                            if not n or fnSeen[n] then return end
                                            if n:sub(1, 16) == "ExecuteUbergraph"
                                                or n:sub(1, 12) == "OnCompleted_"
                                                or n:sub(1, 14) == "OnInterrupted_"
                                                or n:sub(1, 11) == "OnBlendOut_"
                                                or n:sub(1, 8) == "OnNotify" then
                                                return
                                            end
                                            local lo = string.lower(n)
                                            if lo:find("kick", 1, true) or lo:find("open", 1, true) or lo:find("close", 1, true)
                                                or lo:find("break", 1, true) or lo:find("bust", 1, true) or lo:find("bash", 1, true)
                                                or lo:find("breach", 1, true) or lo:find("exterm", 1, true) or lo:find("lock", 1, true)
                                                or lo:find("interact", 1, true) or lo:find("toggle", 1, true) or lo:find("push", 1, true)
                                                or lo:find("hit", 1, true) or lo:find("damage", 1, true) or lo:find("door", 1, true)
                                                or lo:find("coop", 1, true) or lo:find("overlap", 1, true) then
                                                fnSeen[n] = true
                                                local params = {}
                                                pcall(function()
                                                    fn:ForEachProperty(function(pr)
                                                        local pn, pc = nil, "?"
                                                        pcall(function() pn = util.shortName(pr:GetFullName()) end)
                                                        if isBpTempVar(pn) then return end
                                                        pcall(function() pc = pr:GetClass():GetFName():ToString() end)
                                                        local shortT = pc:gsub("Property$", "")
                                                        params[#params + 1] = string.format("%s:%s", pn, shortT)
                                                    end)
                                                end)
                                                fnSigs[#fnSigs + 1] = string.format("%s(%s)", n, table.concat(params, ", "))
                                            end
                                        end)
                                    end)
                                    pcall(function()
                                        ucls:ForEachProperty(function(prop)
                                            local pn, pc = nil, nil
                                            pcall(function() pn = util.shortName(prop:GetFullName()) end)
                                            pcall(function() pc = prop:GetClass():GetFName():ToString() end)
                                            if not pn or not pc or propSeen[pn] then return end
                                            local lo = string.lower(pn)
                                            if DOOR_PRIM_TYPES[pc] then
                                                if lo:find("open", 1, true) or lo:find("lock", 1, true) or lo:find("kick", 1, true)
                                                    or lo:find("break", 1, true) or lo:find("bust", 1, true) or lo:find("breach", 1, true)
                                                    or lo:find("state", 1, true) or lo:find("close", 1, true) or lo:find("exterm", 1, true)
                                                    or lo:find("player", 1, true) or lo:find("req", 1, true) or lo:find("num", 1, true)
                                                    or lo:find("coop", 1, true) or lo:find("interact", 1, true) or lo:find("need", 1, true) then
                                                    propSeen[pn] = true
                                                    local okV, v = pcall(function() return d[pn] end)
                                                    if okV and (type(v) == "boolean" or type(v) == "number") then
                                                        propVals[#propVals + 1] = string.format("%s=%s", pn, tostring(v))
                                                    end
                                                end
                                            elseif pc == "ObjectProperty" and not compSeen[pn] then
                                                if lo:find("vol", 1, true) or lo:find("box", 1, true) or lo:find("trig", 1, true)
                                                    or lo:find("overlap", 1, true) or lo:find("interact", 1, true)
                                                    or lo:find("prompt", 1, true) or lo:find("door", 1, true) or lo:find("kick", 1, true) then
                                                    compSeen[pn] = true
                                                    local okV, c = pcall(function() return d[pn] end)
                                                    if okV and isValidObj(c) then
                                                        local okOwn, own = pcall(function() return c:GetOwner() end)
                                                        if okOwn and isValidObj(own) and dFull and fullNameOf(own) == dFull then
                                                            compNames[#compNames + 1] = string.format("%s:%s", pn, classNameOf(c) or "?")
                                                        end
                                                    end
                                                end
                                            end
                                        end)
                                    end)
                                end)
                                util.log("[DoorProbe] %s 继承链: %s", cls, table.concat(chain, " -> "))
                                util.log("[DoorProbe] %s 函数(%d): %s", cls, #fnSigs, util.trim(table.concat(fnSigs, " | "), 3200))
                                util.log("[DoorProbe] %s 属性(%d): %s", cls, #propVals, util.trim(table.concat(propVals, ", "), 1600))
                                if #compNames > 0 then
                                    util.log("[DoorProbe] %s 组件(%d): %s", cls, #compNames, util.trim(table.concat(compNames, ", "), 800))
                                end
                            end
                        end
                    end
                end
            end
        end)
    end
    util.log("[DoorProbe] 踢击时附近的门: %s", #found > 0 and table.concat(found, ", ") or "无")
end

local function computeBallisticVelocity(origin, aimPt, speed, forward, gravity)
    local dx, dy, dz = aimPt.X - origin.X, aimPt.Y - origin.Y, aimPt.Z - origin.Z
    local dist3D = math.sqrt(dx * dx + dy * dy + dz * dz)
    local t = math.max(0.05, math.min(0.85, dist3D / speed))
    if dist3D < 1.0 then
        return { X = forward.X * speed, Y = forward.Y * speed, Z = forward.Z * speed }, t, dist3D
    end
    local vz = (dz + 0.5 * gravity * t * t) / t
    return { X = dx / t, Y = dy / t, Z = math.max(-3200.0, math.min(2200.0, vz)) }, t, dist3D
end

local function getBallisticThrow(exterm, target, currentYaw, driverPawn, speed, gravity)
    local rawYaw, rawPitch = getAimRotation(exterm, driverPawn, currentYaw or 0.0)
    local targetLoc
    if isValidObj(target) then
        faceTarget(exterm, target, driverPawn)
        pcall(function() targetLoc = target:K2_GetActorLocation() end)
        if targetLoc then
            pcall(function() rawYaw = exterm:K2_GetActorRotation().Yaw end)
            rawPitch = 0.0
        end
    end
    rawPitch = (rawPitch + 180.0) % 360.0 - 180.0
    local aimPitch = math.max(-65.0, math.min(45.0, rawPitch))
    local yawRad, pitchRad = math.rad(rawYaw), math.rad(aimPitch)
    local fx, fy = math.cos(yawRad), math.sin(yawRad)
    local cosP, sinP = math.cos(pitchRad), math.sin(pitchRad)
    local forward = { X = fx * cosP, Y = fy * cosP, Z = sinP }

    local exLoc
    pcall(function() exLoc = exterm:K2_GetActorLocation() end)
    if not exLoc then return nil end

    -- 原生道具从手部生成，按角色位置搜索，再移到前方胸口高度释放。
    local releaseOrigin = { X = exLoc.X + fx * 95.0, Y = exLoc.Y + fy * 95.0, Z = exLoc.Z + 55.0 }
    if targetLoc then
        local aimPt = { X = targetLoc.X, Y = targetLoc.Y, Z = targetLoc.Z + 12.0 }
        local vel, t, dist = computeBallisticVelocity(releaseOrigin, aimPt, speed, forward, gravity)
        util.log("[TRACE Y] ballistic locked target=%s dist=%.0f originZ=%.1f targetZ=%.1f vel=(%.1f,%.1f,%.1f) t=%.2f",
            util.shortName(fullNameOf(target) or "Raccoon"), dist, releaseOrigin.Z, aimPt.Z, vel.X, vel.Y, vel.Z, t)
        return vel, exLoc, releaseOrigin, true
    end

    local camPivot = { X = exLoc.X, Y = exLoc.Y, Z = exLoc.Z + 95.0 }
    local aimDist = 850.0
    if sinP < -0.08 then
        local floorTargetZ = exLoc.Z - 104.0
        local dFloor = (floorTargetZ - camPivot.Z) / sinP
        if dFloor > 150.0 then aimDist = math.max(220.0, math.min(1800.0, dFloor)) end
    end
    local aimPt = {
        X = camPivot.X + forward.X * aimDist,
        Y = camPivot.Y + forward.Y * aimDist,
        Z = camPivot.Z + forward.Z * aimDist,
    }
    local vel = computeBallisticVelocity(releaseOrigin, aimPt, speed, forward, gravity)
    util.log("[TRACE Y] ballistic free pitch=%.1f aimDist=%.0f vel=(%.1f,%.1f,%.1f)",
        aimPitch, aimDist, vel.X, vel.Y, vel.Z)
    return vel, exLoc, releaseOrigin, false
end

--- 3. 扔出手里已拿的物品（绝不再自己刷或无限复制）
function M.throwItem(exterm, driverName, currentYaw, state, driverPawn)
    if not isValidObj(exterm) then
        util.notify("技能失败：当前没有控制中的灭杀员")
        return false
    end

    clearStaleThrowingIfIdle(exterm)
    local before = M.getHandState(exterm)
    util.log("[TRACE Y] start: compValid=%s hasMesh=%s meshName=%s isVis=%s throwing=%s stateHolding=%s stateConsumed=%s",
        tostring(before.compValid), tostring(before.hasMesh), tostring(before.meshName),
        tostring(before.isVis), tostring(before.throwing),
        tostring(state and state.holdingItem), tostring(state and state.throwConsumed))

    local hasVisual = before.compValid and before.hasMesh and before.isVis

    if (state and state.throwConsumed == true) and not hasVisual then
        util.notify("物品已扔出，请先按 Q 捡起新物品")
        return false
    end
    if before.compValid and not hasVisual and not (state and state.holdingItem == true) then
        util.notify("手里没有可投掷的物品（先按 Q 捡起附近物品）")
        return false
    end

    local sk = config.skills or {}
    local target, dist = findNearestEnemyRaccoon(
        exterm, driverName,
        sk.throwRange or 1050.0,
        currentYaw,
        sk.throwConeDeg or 38.0,
        110.0,
        driverPawn)
    local ballistic = sk.ballisticThrow ~= false
    if not ballistic and isValidObj(target) then
        faceTarget(exterm, target, driverPawn)
        pcall(function() exterm.CurrentlyTargetedActor = target end)
        util.log("[TRACE Y] calling Server_ThrowItem target=%s dist=%.0f",
            util.shortName(fullNameOf(target) or "Raccoon"), dist or 0)
        local ok, err = pcall(function() exterm:Server_ThrowItem(target) end)
        if not ok then
            util.log("[TRACE Y] Server_ThrowItem failed (%s), calling ThrowItemAtActor_Int", tostring(err))
            ok, err = pcall(function() exterm:ThrowItemAtActor_Int(target) end)
        end
        if ok then
            if state then
                state.throwConsumed = true
                state.holdingItem = false
            end
            local after = M.getHandState(exterm)
            util.log("[TRACE Y] after throw: hasMesh=%s meshName=%s isVis=%s throwing=%s",
                tostring(after.hasMesh), tostring(after.meshName), tostring(after.isVis), tostring(after.throwing))
            if not after.throwing then
                clearHeldItemVisualAndState(exterm)
            end
        end
        if type(ExecuteInGameThreadWithDelay) == "function" then
            local clrEx = exterm
            pcall(function()
                ExecuteInGameThreadWithDelay(120, function()
                    if _G.DGEX_MAP_LOADING then return end
                    if not isValidObj(clrEx) then return end
                    pcall(function() clrEx.CurrentlyTargetedActor = clrEx end)
                    pcall(function()
                        local ctrl = clrEx:GetController()
                        if isValidObj(ctrl) then
                            pcall(function() ctrl:ClearTargetActor_Int(true) end)
                            pcall(function() ctrl:StopRotateToActor() end)
                        end
                    end)
                end)
            end)
            if ok and config.fixHeldItemDesync ~= false then
                local stateExterm = state and state.exterm
                local stateDriver = state and state.driverPawn
                pcall(function()
                    ExecuteInGameThreadWithDelay(1300, function()
                        if _G.DGEX_MAP_LOADING or not isValidObj(clrEx) then return end
                        if config.fixHeldItemDesync == false then return end
                        if state and (state.exterm ~= stateExterm or state.driverPawn ~= stateDriver) then return end
                        clearStaleThrowingIfIdle(clrEx)
                        if isAnyMontagePlaying(clrEx) then return end
                        local stAfter = M.getHandState(clrEx)
                        if stAfter.hasMesh and stAfter.isVis and state and state.holdingItem == false then
                            state.holdingItem = true
                            state.throwConsumed = false
                            pcall(function() clrEx:ForceNetUpdate() end)
                            util.log("[TRACE Y] 投掷疑似被打断，已将 holdingItem 恢复同步为 true (%s)",
                                tostring(stAfter.meshName))
                        end
                    end)
                end)
            end
        else
            pcall(function() exterm.CurrentlyTargetedActor = exterm end)
        end
        util.notify(string.format("灭杀员扔道具砸 %s (距离 %.0f): %s",
            util.shortName(fullNameOf(target) or "Raccoon"),
            dist or 0,
            ok and "已投出" or ("失败:" .. tostring(err))))
        return ok
    end

    local vel, searchOrigin, spawnPos, locked, aimPitch
    local throwSpeed = 1900.0
    if ballistic then
        throwSpeed = math.max(1600.0, math.min(4200.0, sk.throwSpeed or 3200.0))
        local gravity = math.max(500.0, math.min(8000.0, (sk and sk.throwGravity) or 3920.0))
        vel, searchOrigin, spawnPos, locked = getBallisticThrow(exterm, target, currentYaw, driverPawn, throwSpeed, gravity)
        if not vel then
            util.notify("技能失败：无法读取投掷起点")
            return false
        end
    else
        local rawYaw, rawPitch = getAimRotation(exterm, driverPawn, currentYaw or 0.0)
        if rawPitch > 180.0 then rawPitch = rawPitch - 360.0 end
        aimPitch = math.max(-10.0, math.min(35.0, rawPitch + 12.0))
        local yawRad = math.rad(rawYaw)
        local pitchRad = math.rad(aimPitch)
        local cosP = math.cos(pitchRad)
        local fx, fy = math.cos(yawRad), math.sin(yawRad)
        vel = {
            X = fx * cosP * throwSpeed,
            Y = fy * cosP * throwSpeed,
            Z = math.max(320.0, math.sin(pitchRad) * throwSpeed + 180.0),
        }
        pcall(function() searchOrigin = exterm:K2_GetActorLocation() end)
        if searchOrigin then
            spawnPos = {
                X = searchOrigin.X + fx * 85.0,
                Y = searchOrigin.Y + fy * 85.0,
                Z = searchOrigin.Z + 55.0,
            }
        end
    end

    -- 记录按键前已有的物理道具，只处理这次投掷新生成的道具。
    local itemClasses = { "BP_PhysicsItem_C", "BP_PhysicsItem_CoOp_C", "BP_PhysicsItem_Roomba_C" }
    local beforeItems = {}
    if searchOrigin then
        for _, clsName in ipairs(itemClasses) do
            pcall(function()
                local list = FindAllOf(clsName)
                if not list then return end
                for _, it in pairs(list) do
                    if isValidObj(it) then
                        local fn = fullNameOf(it)
                        if fn then beforeItems[fn] = true end
                    end
                end
            end)
        end
    end

    pcall(function() exterm.PendingThrowVelocity = vel end)
    local throwMontage = findCachedThrowMontage()
    if isValidObj(throwMontage) then
        playSyncedMontage(exterm, throwMontage, 1.15)
    end

    util.log("[TRACE Y] calling ForceThrowItem_Int vel=(%.1f, %.1f, %.1f) pitch=%.1f",
        vel.X, vel.Y, vel.Z, aimPitch or 0.0)
    local okFwd, errFwd = pcall(function() exterm:ForceThrowItem_Int(true, vel) end)
    if not okFwd then
        util.log("[TRACE Y] ForceThrowItem_Int failed (%s), calling DropCurrentHeldItem", tostring(errFwd))
        okFwd, errFwd = pcall(function() exterm:DropCurrentHeldItem() end)
    end

    -- 新道具脱手后立即校准弹道，旧模式仅在原生初速度过低时补加。
    if okFwd and searchOrigin then
        for _, clsName in ipairs(itemClasses) do
            pcall(function()
                local list = FindAllOf(clsName)
                if not list then return end
                for _, it in pairs(list) do
                    if isValidObj(it) then
                        local fn = fullNameOf(it)
                        if fn and not beforeItems[fn] then
                            local okPos, pos = pcall(function() return it:K2_GetActorLocation() end)
                            if okPos and pos then
                                local dx, dy, dz = pos.X - searchOrigin.X, pos.Y - searchOrigin.Y, pos.Z - searchOrigin.Z
                                local d = math.sqrt(dx * dx + dy * dy + dz * dz)
                                if d <= 320.0 then
                                    local root = nil
                                    pcall(function() root = it:K2_GetRootComponent() end)
                                    if isValidObj(root) then
                                        -- 同一道具若出现在多个类的搜索结果中，只处理一次。
                                        beforeItems[fn] = true
                                        if sk.throwIgnoreSelfCollision ~= false then
                                            pcall(function() root:IgnoreActorWhenMoving(exterm, true) end)
                                            local hasDriver = isValidObj(driverPawn)
                                            if hasDriver then pcall(function() root:IgnoreActorWhenMoving(driverPawn, true) end) end

                                            local mesh
                                            pcall(function() mesh = it.StaticMesh end)
                                            if isValidObj(mesh) and fullNameOf(mesh) ~= fullNameOf(root) then
                                                pcall(function() mesh:IgnoreActorWhenMoving(exterm, true) end)
                                                if hasDriver then pcall(function() mesh:IgnoreActorWhenMoving(driverPawn, true) end) end
                                            end
                                        end

                                        local curSpd = 0.0
                                        if not ballistic then
                                            pcall(function()
                                                local lv = root:GetPhysicsLinearVelocity(FName("None"))
                                                if lv then
                                                    curSpd = math.sqrt(lv.X * lv.X + lv.Y * lv.Y + lv.Z * lv.Z)
                                                end
                                            end)
                                        end
                                        if ballistic or curSpd < 450.0 then
                                            local okMove, moved = pcall(function()
                                                return it:K2_SetActorLocation(spawnPos, false, {}, true)
                                            end)
                                            local okSim = pcall(function() root:SetSimulatePhysics(true) end)
                                            local okVel = pcall(function() root:SetAllPhysicsLinearVelocity(vel, false) end)
                                            if not okVel then
                                                okVel = pcall(function() root:SetPhysicsLinearVelocity(vel, false, FName("None")) end)
                                            end
                                            if not (okMove and moved and okSim and okVel) then
                                                util.log("[TRACE Y] 脱手道具 %s 校准未完成 (relocated=%s sim=%s velocity=%s)",
                                                    util.shortName(fn), tostring(okMove and moved), tostring(okSim), tostring(okVel))
                                            elseif ballistic then
                                                util.log("[TRACE Y] 已对脱手道具 %s 校准弹道起点与初速度 (pos=(%.1f,%.1f,%.1f) vel=(%.1f,%.1f,%.1f))",
                                                    util.shortName(fn), spawnPos.X, spawnPos.Y, spawnPos.Z, vel.X, vel.Y, vel.Z)
                                            else
                                                util.log("[TRACE Y] 已对脱手道具 %s 补加投掷初速度 (原速 %.0f -> %.0f)",
                                                    util.shortName(fn), curSpd, throwSpeed)
                                            end
                                        end
                                    end
                                end
                            end
                        end
                    end
                end
            end)
        end
    end
    if okFwd then
        if state then
            state.throwConsumed = true
            state.holdingItem = false
        end
        local after = M.getHandState(exterm)
        util.log("[TRACE Y] after throw: hasMesh=%s meshName=%s isVis=%s throwing=%s",
            tostring(after.hasMesh), tostring(after.meshName), tostring(after.isVis), tostring(after.throwing))
        if ballistic or config.fixHeldItemDesync ~= false then
            pcall(function() exterm.Throwing = false end)
            clearHeldItemVisualAndState(exterm)
            pcall(function() exterm:FlushNetDormancy() end)
            pcall(function() exterm:ForceNetUpdate() end)
        elseif not after.throwing then
            clearHeldItemVisualAndState(exterm)
        end
    end
    if locked then
        util.notify(string.format("灭杀员扔道具砸 %s (距离 %.0f): %s",
            util.shortName(fullNameOf(target) or "Raccoon"), dist or 0,
            okFwd and "已投出" or ("失败:" .. tostring(errFwd))))
    else
        util.notify(string.format("向前投掷物品: %s", okFwd and "已触发" or ("失败:" .. tostring(errFwd))))
    end
    return okFwd
end

-- ---------------------------------------------------------------- 4. 手电筒视觉与跨端同步（v0.71）
-- BP_Exterminator.cpp:L7932 HideUnhideFlashlight 仅对 StaticMesh 调用 SetHiddenInGame，不会关闭 USpotLightComponent* FlashlightLight，
-- 且蒙太奇结束(L47152)会无条件调用 HideUnhideFlashlight(false) 将关掉的手电重新点亮。
-- 这里统一控制 Flashlight + FlashlightLight 的 Visibility / HiddenInGame / Intensity，并通过原生可靠 NetMulticast 魔数信号广播至全员。
local FLASHLIGHT_MC_RATE_OFF = -991.0
local FLASHLIGHT_MC_RATE_ON  = -992.0
local flashlightStateByExterm = {}
local inApplyFlashlight = false
local lastFlashlightHookTryClock = -100.0

function M.resetFlashlightState()
    flashlightStateByExterm = {}
end

function M.setFlashlightDesired(exterm, hidden)
    local exFull = fullNameOf(exterm)
    if not exFull then return end
    local rec = flashlightStateByExterm[exFull]
    if not rec then
        rec = { hidden = false, savedIntensity = nil }
        flashlightStateByExterm[exFull] = rec
    end
    rec.hidden = (hidden == true)
end

function M.isFlashlightDesiredHidden(exterm)
    local exFull = fullNameOf(exterm)
    if not exFull then return false end
    local rec = flashlightStateByExterm[exFull]
    return rec ~= nil and rec.hidden == true
end

local function setNinjaSocks(exterm, quiet, rec)
    local ok, applied = pcall(function()
        local mesh = exterm.Mesh
        if not isValidObj(mesh) then return false end
        local anim = mesh:GetAnimInstance()
        if not isValidObj(anim) then return false end
        if rec and rec.savedNinjaSocks == nil then
            local original = anim.ninjaSocks
            if type(original) == "boolean" then rec.savedNinjaSocks = original end
        end
        local enabled = quiet or (rec ~= nil and rec.savedNinjaSocks == true)
        anim.ninjaSocks = enabled
        return enabled
    end)
    return ok and applied == true
end

function M.applyStealthFootstepState(exterm, quiet)
    if _G.DGEX_MAP_LOADING then return end
    local hf = config.huntFeel or {}
    if hf.enabled == false or hf.stealthQuietFootsteps == false then return end

    local exFull = fullNameOf(exterm)
    if not exFull then return end
    local rec = flashlightStateByExterm[exFull]
    if not rec then
        rec = { hidden = quiet == true }
        flashlightStateByExterm[exFull] = rec
    end
    quiet = quiet == true
    if rec.savedFootstepShake == nil then
        local ok, curShake = pcall(function() return exterm.FootstepShakeMaxScale end)
        if ok and type(curShake) == "number" then
            rec.savedFootstepShake = curShake
        end
    end
    local shakeScale = quiet and 0.0 or (rec.savedFootstepShake or 1.0)
    pcall(function() exterm.FootstepShakeMaxScale = shakeScale end)
    local ninjaSocks = setNinjaSocks(exterm, quiet, rec)
    if rec.lastStealthFootstepState ~= quiet then
        rec.lastStealthFootstepState = quiet
        util.log("[HuntFeel][Footsteps] quiet=%s ninjaSocks=%s shakeScale=%.2f",
            tostring(quiet), tostring(ninjaSocks), shakeScale)
    end
end

function M.restoreStealthFootstepState(exterm)
    if _G.DGEX_MAP_LOADING then return end
    local exFull = fullNameOf(exterm)
    local rec = exFull and flashlightStateByExterm[exFull]
    if not rec or rec.lastStealthFootstepState == nil then return end

    setNinjaSocks(exterm, rec.savedNinjaSocks == true)
    pcall(function() exterm.FootstepShakeMaxScale = rec.savedFootstepShake or 1.0 end)
    rec.savedNinjaSocks = nil
    rec.savedFootstepShake = nil
    rec.lastStealthFootstepState = nil
end

function M.applyFlashlightVisual(exterm, hidden)
    if _G.DGEX_MAP_LOADING or not isValidObj(exterm) then return false end
    local hide = (hidden == true)
    M.applyStealthFootstepState(exterm, hide)
    if config.syncFlashlightVisual == false then
        return pcall(function() exterm:HideUnhideFlashlight(hide) end)
    end
    local exFull = fullNameOf(exterm)
    local rec = nil
    if exFull then
        rec = flashlightStateByExterm[exFull]
        if not rec then
            rec = { hidden = hide, savedIntensity = nil }
            flashlightStateByExterm[exFull] = rec
        else
            rec.hidden = hide
        end
    end

    local vis = not hide
    inApplyFlashlight = true
    local okAny = false
    pcall(function()
        exterm:HideUnhideFlashlight(hide)
        okAny = true
    end)
    pcall(function()
        local fm = exterm.Flashlight
        if isValidObj(fm) then
            pcall(function() fm:SetHiddenInGame(hide, true) end)
            pcall(function() fm:SetVisibility(vis, true) end)
            okAny = true
        end
    end)
    pcall(function()
        local fl = exterm.FlashlightLight
        if isValidObj(fl) then
            local curI = nil
            pcall(function() curI = fl.Intensity end)
            if type(curI) == "number" and curI > 0.001 and rec and not rec.savedIntensity then
                rec.savedIntensity = curI
            end
            pcall(function() fl:SetHiddenInGame(hide, false) end)
            pcall(function() fl:SetVisibility(vis, false) end)
            if hide then
                pcall(function() fl:SetIntensity(0.0) end)
            else
                local restoreI = (rec and rec.savedIntensity) or 0.5
                pcall(function() fl:SetIntensity(restoreI) end)
            end
            okAny = true
        end
    end)
    inApplyFlashlight = false
    return okAny
end

--- 轻量漂移守卫：仅当手电模型或聚光灯状态与期望不一致时才纠偏，零每帧无条件覆写
function M.enforceFlashlightDrift(exterm, desiredHidden)
    if config.syncFlashlightVisual == false then return end
    if not isValidObj(exterm) then return end
    local hide = (desiredHidden == true)
    local drifted = false
    pcall(function()
        local fl = exterm.FlashlightLight
        if isValidObj(fl) then
            local vis = (fl:IsVisible() == true)
            if hide and vis then
                drifted = true
            elseif (not hide) and (not vis) then
                drifted = true
            elseif hide and type(fl.Intensity) == "number" and fl.Intensity > 0.001 then
                drifted = true
            end
        end
    end)
    if not drifted then
        pcall(function()
            local fm = exterm.Flashlight
            if isValidObj(fm) then
                local vis = (fm:IsVisible() == true)
                local hid = (fm.bHiddenInGame == true)
                if hide and (vis or not hid) then
                    drifted = true
                elseif (not hide) and ((not vis) or hid) then
                    drifted = true
                end
            end
        end)
    end
    if drifted then
        M.applyFlashlightVisual(exterm, hide)
    end
end

--- 房主权威向全员可靠广播手电状态（复用原生 NetMulticast MC_PlayMontageAnimation，Montage=nil 安全空返回，魔数 PlayRate=-991/-992 携带开关位）
function M.broadcastFlashlightState(exterm, hidden)
    if config.syncFlashlightVisual == false then return false end
    if not isValidObj(exterm) then return false end
    local hide = (hidden == true)
    local magicRate = hide and FLASHLIGHT_MC_RATE_OFF or FLASHLIGHT_MC_RATE_ON
    local ok, err = pcall(function()
        exterm:MC_PlayMontageAnimation(nil, false, true, magicRate, hide, false)
    end)
    if not ok then
        util.log("[Flashlight] MC_PlayMontageAnimation 广播失败: %s", tostring(err))
    end
    return ok
end

local function onMCPlayMontageHook(selfParam, montageParam, skipParam, ovParam, rateParam, hideParam, loopParam)
    if _G.DGEX_MAP_LOADING or config.syncFlashlightVisual == false then return end
    pcall(function()
        if not selfParam or not rateParam then return end
        local ex = selfParam:get()
        local rate = rateParam:get()
        if not isValidObj(ex) or type(rate) ~= "number" then return end
        if math.abs(rate - FLASHLIGHT_MC_RATE_OFF) < 0.25 then
            M.setFlashlightDesired(ex, true)
            M.applyFlashlightVisual(ex, true)
            util.log("[Flashlight] 收到全员同步信号 -> 关 (%s)", util.shortName(fullNameOf(ex) or "Exterm"))
        elseif math.abs(rate - FLASHLIGHT_MC_RATE_ON) < 0.25 then
            M.setFlashlightDesired(ex, false)
            M.applyFlashlightVisual(ex, false)
            util.log("[Flashlight] 收到全员同步信号 -> 开 (%s)", util.shortName(fullNameOf(ex) or "Exterm"))
        end
    end)
end

local function onHideUnhideFlashlightPre(selfParam, hideParam)
    if _G.DGEX_MAP_LOADING or config.syncFlashlightVisual == false or inApplyFlashlight then return end
    local ex = nil
    pcall(function() if selfParam then ex = selfParam:get() end end)
    if not isValidObj(ex) or not M.isFlashlightDesiredHidden(ex) then return end
    return function()
        if _G.DGEX_MAP_LOADING or inApplyFlashlight then return end
        if isValidObj(ex) and M.isFlashlightDesiredHidden(ex) then
            M.applyFlashlightVisual(ex, true)
        end
    end
end

--- 安装手电跨端同步与防蒙太奇复亮钩子（幂等，热重载自动刷新分发闭包）
function M.installFlashlightHooks()
    if config.syncFlashlightVisual == false then return false end
    _G.DGEX_FLASHLIGHT_ON_MC = onMCPlayMontageHook
    _G.DGEX_FLASHLIGHT_ON_HIDE = onHideUnhideFlashlightPre

    if _G.DGEX_FLASHLIGHT_HOOKED_MC and _G.DGEX_FLASHLIGHT_HOOKED_HIDE then
        return true
    end
    if type(RegisterHook) ~= "function" then return false end

    local now = os.clock()
    if (now - lastFlashlightHookTryClock) < 1.5 then
        return false
    end
    lastFlashlightHookTryClock = now

    if not _G.DGEX_FLASHLIGHT_HOOKED_MC then
        local okMc = pcall(function()
            RegisterHook("/Game/BP/Characters/BP_Exterminator.BP_Exterminator_C:MC_PlayMontageAnimation",
                function(a1, a2, a3, a4, a5, a6, a7)
                    if _G.DGEX_FLASHLIGHT_ON_MC then
                        _G.DGEX_FLASHLIGHT_ON_MC(a1, a2, a3, a4, a5, a6, a7)
                    end
                end)
        end)
        if okMc then
            _G.DGEX_FLASHLIGHT_HOOKED_MC = true
            util.log("[Flashlight] 已挂接 BP_Exterminator_C:MC_PlayMontageAnimation 跨端手电同步钩子")
        end
    end

    if not _G.DGEX_FLASHLIGHT_HOOKED_HIDE then
        local okHide = pcall(function()
            RegisterHook("/Game/BP/Characters/BP_Exterminator.BP_Exterminator_C:HideUnhideFlashlight",
                function(a1, a2)
                    if _G.DGEX_FLASHLIGHT_ON_HIDE then
                        return _G.DGEX_FLASHLIGHT_ON_HIDE(a1, a2)
                    end
                end)
        end)
        if okHide then
            _G.DGEX_FLASHLIGHT_HOOKED_HIDE = true
            util.log("[Flashlight] 已挂接 BP_Exterminator_C:HideUnhideFlashlight 蒙太奇防复亮钩子")
        end
    end
    return _G.DGEX_FLASHLIGHT_HOOKED_MC == true
end

--- 4. 开关手电筒
function M.toggleFlashlight(exterm, state)
    if not isValidObj(exterm) then
        util.notify("技能失败：当前没有控制中的灭杀员")
        return false
    end
    M.installFlashlightHooks()
    state.flashlightHidden = not (state.flashlightHidden == true)
    M.setFlashlightDesired(exterm, state.flashlightHidden)
    local ok = M.applyFlashlightVisual(exterm, state.flashlightHidden)
    M.broadcastFlashlightState(exterm, state.flashlightHidden)
    huntfeel.onFlashlightToggled(exterm, state.flashlightHidden == true)
    util.log("[Flashlight] 房主切换手电筒 hidden=%s ok=%s", tostring(state.flashlightHidden), tostring(ok))
    local hf = config.huntFeel
    if hf and hf.enabled ~= false and hf.flashlightTactics ~= false then
        util.notify(state.flashlightHidden and "灭杀员手电筒: 关（潜行听觉增强，静默语音）"
            or "灭杀员手电筒: 开（光锥侦测启用）")
    else
        util.notify(string.format("灭杀员手电筒: %s (%s)",
            state.flashlightHidden and "关" or "开", ok and "成功" or "失败"))
    end
    return ok
end

--- 检查灭杀员当前手里是否扛着敌方浣熊（严格排除隐藏本体与正在扑脸攻击的浣熊）
function M.getCarriedRaccoon(exterm, driverName)
    if not isValidObj(exterm) then return nil end
    local cr = nil
    pcall(function() cr = exterm.CarriedRaccoon end)
    if isValidObj(cr) and fullNameOf(cr) ~= driverName and not isRaccoonFaceAttacking(cr) then
        return cr
    end

    local exFull = fullNameOf(exterm)
    local found = nil
    pcall(function()
        local list = FindAllOf(config.raccoonClass)
        if not list then return end
        for _, r in pairs(list) do
            if isValidObj(r) and classNameOf(r) == config.raccoonClass then
                local rFull = fullNameOf(r)
                if rFull and rFull ~= driverName and not isRaccoonFaceAttacking(r) then
                    local parent = nil
                    pcall(function() parent = r:GetAttachParentActor() end)
                    if isValidObj(parent) and fullNameOf(parent) == exFull then
                        found = r
                        return
                    end
                end
            end
        end
    end)
    return found
end

--- 1 帧原生直通入笼（BP_HumanAIController.cpp:L1926 同款 CaptureRaccoon + ClearCarriedRaccoon_Int）
--- 仅在灭杀员确实扛着敌方浣熊（严禁误抓正在扑脸攻击的浣熊）且位于铁笼有效半径内时触发。
function M.tryInstantJailCarried(exterm, driverName, maxRadius)
    if not isValidObj(exterm) then return false, "invalid", nil end
    local carried = nil
    pcall(function() carried = exterm.CarriedRaccoon end)
    if isValidObj(carried) and fullNameOf(carried) == driverName then
        carried = nil
    end
    if not isValidObj(carried) then
        local fallback = M.getCarriedRaccoon(exterm, driverName)
        if isValidObj(fallback) then
            local attackingFace = false
            pcall(function() attackingFace = (fallback.CurrentlyAttachedAttacking == true) end)
            if not attackingFace then
                carried = fallback
            end
        end
    end
    if not isValidObj(carried) then
        return false, "not_carrying", nil
    end
    if isRaccoonCapturedOrEscaped(carried) then
        pcall(function() exterm:ClearCarriedRaccoon_Int() end)
        pcall(function() exterm.CarriedRaccoon = nil end)
        return false, "already_captured", nil
    end

    local exLoc = nil
    pcall(function() exLoc = exterm:K2_GetActorLocation() end)
    if not exLoc then return false, "no_loc", nil end

    local bestCage, bestDist2D = nil, 1e12
    pcall(function()
        local list = FindAllOf("BP_Cage_C")
        if not list then return end
        for _, cage in pairs(list) do
            if isValidObj(cage) then
                local fn = fullNameOf(cage) or ""
                if fn ~= "" and not fn:find("Default__", 1, true) then
                    local okP, cLoc = pcall(function() return cage:K2_GetActorLocation() end)
                    if okP and cLoc then
                        local dx = cLoc.X - exLoc.X
                        local dy = cLoc.Y - exLoc.Y
                        local dz = cLoc.Z - exLoc.Z
                        local d2 = math.sqrt(dx * dx + dy * dy)
                        if math.abs(dz) <= 280.0 and d2 < bestDist2D then
                            bestDist2D = d2
                            bestCage = cage
                        end
                    end
                end
            end
        end
    end)

    if not isValidObj(bestCage) then
        return false, "no_cage", nil
    end

    local rad = (maxRadius or config.cageJailRadius or 380.0) + getActionExtraRange()
    if bestDist2D > rad then
        return false, "too_far", bestDist2D
    end

    local shortR = util.shortName(fullNameOf(carried) or "Raccoon")
    local okCap, errCap = pcall(function() carried:CaptureRaccoon(exterm) end)
    if okCap then
        if telemetry.isRecording() then
            local okPS, psFull = pcall(function()
                local ps = carried.PlayerState
                return isValidObj(ps) and fullNameOf(ps) or nil
            end)
            if okPS then telemetry.onJailEvent(psFull) end
        end
        huntfeel.onJailComplete(exterm)
    end
    local okClr, errClr = pcall(function() exterm:ClearCarriedRaccoon_Int() end)
    pcall(function()
        if isValidObj(exterm.CarriedRaccoon) then
            exterm.CarriedRaccoon = nil
        end
    end)
    pcall(function()
        local ctrl = exterm:GetController()
        if isValidObj(ctrl) then
            ctrl.JailThrowInProgress = false
        end
    end)
    util.log("[InstantJail] 原生1帧入笼 %s (距铁笼 %.0fcm <= %.0fcm) Capture=%s(%s) Clear=%s(%s)",
        shortR, bestDist2D, rad, tostring(okCap), tostring(errCap), tostring(okClr), tostring(errClr))
    return okCap, okCap and "jailed" or "failed", bestDist2D
end

--- 5. 暴怒吼叫 / 强力挣脱（被浣熊扑咬或被道具打晕时，可立即甩开敌方浣熊并解除硬直）
function M.rage(exterm, ctrl, driverName)
    if _G.DGEX_MAP_LOADING then return false end
    if not isValidObj(exterm) then
        util.notify("技能失败：当前没有控制中的灭杀员")
        return false
    end

    local exFull = fullNameOf(exterm)
    local attached = false
    pcall(function()
        attached = (exterm.ExterminatorIsAttackAttached == true)
            or (exterm.AttackAttached == true)
    end)
    if not attached and isValidObj(ctrl) then
        pcall(function()
            attached = (ctrl.IsAttackAttached == true)
                or (ctrl.AttachAttacked == true)
                or (ctrl.RecoveringFromAttackAttach == true)
        end)
    end

    -- 找出所有正扑在灭杀员身上的敌方浣熊
    local attachedRaccoons = {}
    pcall(function()
        local list = FindAllOf(config.raccoonClass)
        if not list then return end
        for _, r in pairs(list) do
            if isValidObj(r) and classNameOf(r) == config.raccoonClass then
                local rFull = fullNameOf(r)
                if rFull and rFull ~= driverName then
                    local isAtt = false
                    pcall(function() isAtt = (r.CurrentlyAttachedAttacking == true) end)
                    if not isAtt and exFull then
                        pcall(function()
                            local par = r:GetAttachParentActor()
                            if isValidObj(par) and fullNameOf(par) == exFull then
                                isAtt = true
                            end
                        end)
                    end
                    if isAtt then
                        attachedRaccoons[#attachedRaccoons + 1] = r
                        attached = true
                    end
                end
            end
        end
    end)

    local stunned = false
    pcall(function()
        stunned = (exterm.IsStunned == true)
            or (type(exterm.StunStatus) == "number" and exterm.StunStatus ~= 0)
    end)
    if not stunned and isValidObj(ctrl) then
        pcall(function() stunned = (ctrl.IsExterminatorStunned == true) end)
    end

    local dropOk, spinOk, flung = false, false, 0
    if attached then
        if isValidObj(ctrl) then
            dropOk = pcall(function() ctrl:AI_DropAllAttackAttachedRaccoons_Int(true, 1.2) end)
            -- Attack_SpinGetOffMe(Force: Bool) 必须传入 Force=true
            spinOk = pcall(function() ctrl:Attack_SpinGetOffMe(true) end)
            pcall(function() ctrl.IsAttackAttached = false end)
            pcall(function() ctrl.AttachAttacked = false end)
            pcall(function() ctrl.RecoveringFromAttackAttach = false end)
        end
        pcall(function() exterm:SetExterminatorAttackAttached_Int(false, nil) end)
        pcall(function() exterm:SetExterminatorAttackAttached_Animation_Int(false) end)
        pcall(function() exterm.ExterminatorIsAttackAttached = false end)
        pcall(function() exterm.AttackAttached = false end)

        local exLoc = nil
        pcall(function() exLoc = exterm:K2_GetActorLocation() end)
        for _, r in ipairs(attachedRaccoons) do
            if isValidObj(r) then
                pcall(function() r.CurrentlyAttachedAttacking = false end)
                pcall(function() r:K2_DetachFromActor(1, 1, 1) end)
                pcall(function()
                    local rLoc = r:K2_GetActorLocation()
                    local ux, uy = 1.0, 0.0
                    if exLoc and rLoc then
                        local dx, dy = rLoc.X - exLoc.X, rLoc.Y - exLoc.Y
                        local d = math.sqrt(dx * dx + dy * dy)
                        if d > 1.0 then ux, uy = dx / d, dy / d end
                    end
                    local launched = launchRaccoonReplicated(r, { X = ux * 680.0, Y = uy * 680.0, Z = 340.0 })
                    if launched then flung = flung + 1 end
                end)
            end
        end
    end

    local unstunOk = false
    if stunned then
        local u1 = pcall(function() exterm:SetIsStunnedBool_Int(false) end)
        local u2 = pcall(function() exterm:SetStunStatus_Int(0) end)
        pcall(function() exterm:ReduceStunLength() end)
        pcall(function() exterm.IsStunned = false end)
        pcall(function() exterm.StunStatus = 0 end)
        if isValidObj(ctrl) then
            pcall(function() ctrl.IsExterminatorStunned = false end)
        end
        unstunOk = u1 or u2
    end

    -- 若当前在播缠斗/受击硬直蒙太奇，立刻全员打断以便挣脱恢复行动
    if attached or stunned then
        pcall(function()
            local mesh = exterm.Mesh
            local anim = isValidObj(mesh) and mesh:GetAnimInstance() or nil
            if isValidObj(anim) then
                local m = anim:GetCurrentActiveMontage()
                if isValidObj(m) then
                    local mn = string.lower(util.shortName(fullNameOf(m) or "") or "")
                    if mn:find("wrestling", 1, true) or mn:find("hitreact", 1, true)
                        or mn:find("hitstumble", 1, true) or mn:find("stunragewinded", 1, true) then
                        anim:Montage_Stop(0.05, m)
                        pcall(function() exterm:MC_InterruptMontage(m) end)
                    end
                end
            end
        end)
    end

    local ok = pcall(function() exterm:TryEnterStunRage() end)
    local okFx = pcall(function() exterm:server_SpawnDetectedFX() end)
    if not okFx then
        pcall(function() exterm:BossPhase2RoarShake() end)
    end

    -- 播放全员可见的暴怒吼叫动作（挣脱时用 1.25 倍速更利落）
    local rageM = montageByName["Anim_Exterm_EnterRageState_Montage"]
    if not isValidObj(rageM) then
        cachedAttackMontage = nil
        findCachedAttackMontage()
        rageM = montageByName["Anim_Exterm_EnterRageState_Montage"]
    end
    if isValidObj(rageM) then
        playSyncedMontage(exterm, rageM, (attached or stunned) and 1.25 or 1.0)
    end

    util.log("[RageDiag] attached=%s stunned=%s dropOk=%s spinOk=%s flung=%d unstunOk=%s rageOk=%s fxOk=%s",
        tostring(attached), tostring(stunned), tostring(dropOk), tostring(spinOk),
        flung, tostring(unstunOk), tostring(ok), tostring(okFx))
    if attached or stunned or ok or okFx then
        huntfeel.onRageTrigger(exterm, (attached or stunned) == true)
    end
    if attached or stunned then
        telemetry.onRageBreak()
        util.notify("灭杀员暴怒挣脱成功！")
    else
        util.notify(string.format("灭杀员暴怒吼叫: %s", (ok or okFx) and "已触发" or "失败"))
    end
    return attached or stunned or ok or okFx
end

return M
