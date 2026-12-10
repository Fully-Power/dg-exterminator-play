-- DGExterminatorPlay :: exterm_body.lua
-- 房主与客机共用的身体、镜头与接管辅助函数，恢复数据由调用方持有。
local util = require("util")
local config = require("config")

local M = {}

local function isValidObj(obj)
    if not obj then return false end
    local ok, valid = pcall(function() return obj:IsValid() == true end)
    return ok and valid
end
M.isValidObj = isValidObj

function M.setDriverMeshFootstepMuted(driverPawn, muted, savedBox)
    if _G.DGEX_MAP_LOADING or not savedBox then return end
    local hf = config.huntFeel or {}
    if muted then
        if hf.enabled == false or hf.stealthQuietFootsteps == false then return end
    elseif savedBox.savedAnimTickOpt == nil then
        return
    end
    if not isValidObj(driverPawn) then return end

    pcall(function()
        local mesh = driverPawn.Mesh
        if not isValidObj(mesh) then return end
        if muted then
            if savedBox.savedAnimTickOpt == nil then
                local original = mesh.VisibilityBasedAnimTickOption
                if type(original) ~= "number" then return end
                savedBox.savedAnimTickOpt = original
            end
            mesh.VisibilityBasedAnimTickOption = 4 -- UE 5.8: OnlyTickPoseWhenRendered
        else
            mesh.VisibilityBasedAnimTickOption = savedBox.savedAnimTickOpt
            savedBox.savedAnimTickOpt = nil
        end
    end)
end

function M.ticksToSec(ticks)
    return (ticks or 0) * (config.syncIntervalMs or 16) / 1000.0
end

local function fullNameOf(obj)
    if not isValidObj(obj) then return nil end
    local ok, name = pcall(function() return obj:GetFullName() end)
    return ok and name or nil
end
M.fullNameOf = fullNameOf

function M.classNameOf(obj)
    if not isValidObj(obj) then return nil end
    local ok, cls = pcall(function() return obj:GetClass():GetFName():ToString() end)
    return ok and cls or nil
end

function M.getLoc(actor)
    if not isValidObj(actor) then return nil end
    local ok, loc = pcall(function() return actor:K2_GetActorLocation() end)
    return ok and loc or nil
end

function M.distanceBetween(a, b)
    local dist = 1e12
    pcall(function()
        local pa = a:K2_GetActorLocation()
        local pb = b:K2_GetActorLocation()
        local dx, dy, dz = pa.X - pb.X, pa.Y - pb.Y, pa.Z - pb.Z
        dist = math.sqrt(dx * dx + dy * dy + dz * dz)
    end)
    return dist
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
M.getCapsuleDims = getCapsuleDims

function M.getCapsuleHalfHeight(actor)
    local _, sh = getCapsuleDims(actor)
    return sh
end

local CAMERA_CENTER = { X = 0.0, Y = 0.0, Z = 0.0 }
local CAMERA_SOCKET_OFFSET = { X = 0.0, Y = 0.0, Z = 60.0 }

local function cameraOffsetDiffers(actual, target, zThreshold)
    return actual and (math.abs(actual.X - target.X) > 0.5
        or math.abs(actual.Y - target.Y) > 0.5
        or math.abs(actual.Z - target.Z) > zThreshold)
end

local function stopThrowCharge(pawn)
    pawn.isChargingThrow = false
    local timeline = pawn.Timeline_7
    if isValidObj(timeline) then timeline:Stop() end
end

function M.applyCameraCenterLock(pawn, arm, stateBox)
    if config.lockCameraCenter == false or stateBox.cameraCenterLockApplied then return end
    if not isValidObj(pawn) or not isValidObj(arm) then return end
    stateBox.cameraCenterLockApplied = true
    pcall(function()
        if type(arm.bEnableCameraLag) == "boolean" then
            stateBox.savedEnableCamLag = arm.bEnableCameraLag
            arm.bEnableCameraLag = false
        end
        if type(arm.CameraLagMaxDistance) == "number" then
            stateBox.savedCamLagMaxDist = arm.CameraLagMaxDistance
            arm.CameraLagMaxDistance = 0.0
        end
    end)
    pcall(function()
        local offset = arm.SocketOffset
        if offset then
            stateBox.savedSocketOffset = { X = offset.X, Y = offset.Y, Z = offset.Z }
            arm.SocketOffset = CAMERA_SOCKET_OFFSET
        end
    end)
    pcall(function()
        local offset = arm.RelativeLocation
        if offset then
            stateBox.savedArmRelLocation = { X = offset.X, Y = offset.Y, Z = offset.Z }
        end
        arm:K2_SetRelativeLocation(CAMERA_CENTER, false, {}, true)
    end)
    pcall(function()
        local distance = pawn["Camera Lag Max Distance"]
        if type(distance) == "number" then
            stateBox.savedPawnCamLagMaxDist = distance
            pawn["Camera Lag Max Distance"] = 0.0
        end
    end)
    pcall(function()
        local cam = pawn.Camera
        local offset = isValidObj(cam) and cam.RelativeLocation
        if offset then
            stateBox.savedCameraRelLocation = { X = offset.X, Y = offset.Y, Z = offset.Z }
            if cameraOffsetDiffers(offset, CAMERA_CENTER, 0.5) then
                cam:K2_SetRelativeLocation(CAMERA_CENTER, false, {}, true)
            end
        end
    end)
    pcall(function()
        local cmc = pawn.CharacterMovement
        if isValidObj(cmc) and type(cmc.bOrientRotationToMovement) == "boolean" then
            stateBox.savedOrientRotToMove = cmc.bOrientRotationToMovement
            cmc.bOrientRotationToMovement = true
        end
    end)
    pcall(function()
        if pawn.isChargingThrow == true then stopThrowCharge(pawn) end
    end)
    pcall(function()
        if type(pawn.HasCustomizedAimCameraOffset) == "boolean" then
            stateBox.savedHasCustomAimCamOffset = pawn.HasCustomizedAimCameraOffset
            pawn.HasCustomizedAimCameraOffset = false
        end
    end)
end

function M.guardCameraCenterLock(pawn, arm, targetCamOffset)
    if config.lockCameraCenter == false then return end
    if isValidObj(arm) then
        pcall(function()
            if arm.bEnableCameraLag == true then arm.bEnableCameraLag = false end
            if type(arm.CameraLagMaxDistance) == "number" and arm.CameraLagMaxDistance > 0.5 then
                arm.CameraLagMaxDistance = 0.0
            end
            if cameraOffsetDiffers(arm.RelativeLocation, CAMERA_CENTER, 0.5) then
                arm:K2_SetRelativeLocation(CAMERA_CENTER, false, {}, true)
            end
            if cameraOffsetDiffers(arm.SocketOffset, CAMERA_SOCKET_OFFSET, 2.0) then
                arm.SocketOffset = CAMERA_SOCKET_OFFSET
            end
            if targetCamOffset and cameraOffsetDiffers(arm.TargetOffset, targetCamOffset, 1.0) then
                arm.TargetOffset = targetCamOffset
            end
        end)
    end
    if not isValidObj(pawn) then return end
    pcall(function()
        local cam = pawn.Camera
        if isValidObj(cam) and cameraOffsetDiffers(cam.RelativeLocation, CAMERA_CENTER, 0.5) then
            cam:K2_SetRelativeLocation(CAMERA_CENTER, false, {}, true)
        end
    end)
    pcall(function()
        local cmc = pawn.CharacterMovement
        if isValidObj(cmc) and cmc.bOrientRotationToMovement == false then
            cmc.bOrientRotationToMovement = true
        end
    end)
    pcall(function()
        if pawn.isChargingThrow == true then stopThrowCharge(pawn) end
    end)
end

function M.restoreCameraCenterLock(pawn, arm, stateBox)
    if not stateBox.cameraCenterLockApplied then return end
    if isValidObj(arm) then
        if stateBox.savedEnableCamLag ~= nil then
            pcall(function() arm.bEnableCameraLag = stateBox.savedEnableCamLag end)
        end
        if stateBox.savedCamLagMaxDist ~= nil then
            pcall(function() arm.CameraLagMaxDistance = stateBox.savedCamLagMaxDist end)
        end
        if stateBox.savedSocketOffset then
            pcall(function() arm.SocketOffset = stateBox.savedSocketOffset end)
        end
        pcall(function() arm:K2_SetRelativeLocation(stateBox.savedArmRelLocation or CAMERA_CENTER, false, {}, true) end)
    end
    if isValidObj(pawn) then
        if stateBox.savedHasCustomAimCamOffset ~= nil then
            pcall(function() pawn.HasCustomizedAimCameraOffset = stateBox.savedHasCustomAimCamOffset end)
        end
        if stateBox.savedPawnCamLagMaxDist ~= nil then
            pcall(function() pawn["Camera Lag Max Distance"] = stateBox.savedPawnCamLagMaxDist end)
        end
        if stateBox.savedCameraRelLocation then
            pcall(function()
                local cam = pawn.Camera
                if isValidObj(cam) then cam:K2_SetRelativeLocation(stateBox.savedCameraRelLocation, false, {}, true) end
            end)
        end
        if stateBox.savedOrientRotToMove ~= nil then
            pcall(function()
                local cmc = pawn.CharacterMovement
                if isValidObj(cmc) then cmc.bOrientRotationToMovement = stateBox.savedOrientRotToMove end
            end)
        end
    end
    stateBox.cameraCenterLockApplied = nil
    stateBox.savedEnableCamLag = nil
    stateBox.savedCamLagMaxDist = nil
    stateBox.savedPawnCamLagMaxDist = nil
    stateBox.savedSocketOffset = nil
    stateBox.savedArmRelLocation = nil
    stateBox.savedHasCustomAimCamOffset = nil
    stateBox.savedCameraRelLocation = nil
    stateBox.savedOrientRotToMove = nil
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

function M.applyExtermCamProbeIgnore(exterm, probeCh, saveList)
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

function M.restoreExtermCamProbeIgnore(probeCh, saveList)
    if type(probeCh) ~= "number" or type(saveList) ~= "table" then return end
    for _, e in ipairs(saveList) do
        if isValidObj(e.comp) and e.resp ~= nil then
            pcall(function() e.comp:SetCollisionResponseToChannel(probeCh, e.resp) end)
        end
    end
end

--- 强制退出操纵者浣熊的布娃娃/击倒物理，防止禁用 Mesh 碰撞后 Pelvis 飞天并通过 Server_RagdollPelvis 瞬移至万米高空
function M.forceExitRagdoll(pawn, logTag)
    if not isValidObj(pawn) then return false end
    local wasRag = false
    pcall(function() wasRag = (pawn.Ragdolled == true) end)
    local meshSim = false
    pcall(function()
        local mesh = pawn.Mesh
        if isValidObj(mesh) and mesh:IsSimulatingPhysics() == true then
            meshSim = true
        end
    end)
    if not wasRag and not meshSim then return false end
    pcall(function() pawn:ExitKnockedOutState_Int() end)
    pcall(function() pawn:HandleEndRagdoll() end)
    pcall(function() pawn:MC_EndKnockoutRaccoon() end)
    pcall(function() pawn:OC_ExitKnockedOutState() end)
    pcall(function() pawn.Ragdolled = false end)
    pcall(function()
        local mesh = pawn.Mesh
        if isValidObj(mesh) then
            pcall(function() mesh:SetAllBodiesSimulatePhysics(false) end)
            pcall(function() mesh:SetSimulatePhysics(false) end)
        end
    end)
    pcall(function()
        local cmc = pawn.CharacterMovement
        if isValidObj(cmc) then
            cmc.Velocity = { X = 0.0, Y = 0.0, Z = 0.0 }
            pcall(function() cmc:SetMovementMode(1, 0) end)
        end
    end)
    pcall(function()
        local arm = pawn.SpringArm
        if isValidObj(arm) then
            arm:K2_SetRelativeLocation({ X = 0.0, Y = 0.0, Z = 0.0 }, false, {}, true)
        end
    end)
    if logTag == "[Client]" then
        util.log(logTag .. " 已在接管/运行期强制退出本机布娃娃物理 (wasRag=%s meshSim=%s)", tostring(wasRag), tostring(meshSim))
    else
        util.log(logTag .. " 已强制退出操纵者布娃娃物理 (wasRag=%s meshSim=%s)", tostring(wasRag), tostring(meshSim))
    end
    return true
end

-- 房主恢复时补发状态，并以实际 Tick 状态确认暂停。客机只切换本地组件。
function M.setExtermSmoothSyncEnabled(exterm, enabled, isHost)
    if config.disableExtermSmoothSyncOnAttach == false then return false end
    local ok, ss = pcall(function() return exterm.SmoothSync end)
    if not ok or not isValidObj(ss) then return false end

    if enabled then
        pcall(function() ss:SetComponentTickEnabled(true) end)
        pcall(function() ss:Activate(true) end)
        pcall(function() ss:enableSmoothSync(true) end)
        pcall(function() ss:clearBuffer() end)
        pcall(function() ss:Teleport() end)
        if isHost then
            pcall(function() ss:forceStateSendNextFrame() end)
        end
    else
        pcall(function() ss:clearBuffer() end)
        pcall(function() ss:enableSmoothSync(false) end)
        pcall(function() ss:Deactivate() end)
        pcall(function() ss:SetComponentTickEnabled(false) end)
        if isHost then
            local okTick, tickEnabled = pcall(function() return ss:IsComponentTickEnabled() end)
            return okTick and tickEnabled == false
        end
    end
    return true
end

function M.clearLocalPreWaitPrompts(pc, pawn)
    if not isValidObj(pc) then return end
    pcall(function() pc:ClearPopupContexts_Int() end)
    pcall(function() pc:ToggleBurrowControls_Int(false) end)
    for _, field in ipairs({ "w_ContextPopup", "W Context Popup Hint", "w_BurrowControls" }) do
        pcall(function()
            local widget = pc[field]
            if isValidObj(widget) then
                pcall(function() widget:SetVisibility(1) end)
                pcall(function() widget:RemoveFromParent() end)
            end
        end)
    end
    if isValidObj(pawn) then
        pcall(function()
            local ip = pawn.InteractPrompt
            local widget = isValidObj(ip) and ip.Widget
            if isValidObj(widget) then widget:SetHiddenInGame(true, false) end
        end)
    end
end

function M.hasVisiblePreWaitPrompt(pc)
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

local function saveAndHideHatMesh(pawn, saved)
    pcall(function()
        local hm = pawn.HatMesh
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
end

--- 变成灭杀员时卸掉浣熊帽子并清空吃东西增长的体力加成；退出灭杀员时无损恢复
function M.setHatAndStaminaReset(pawn, pc, enabled, stateBox, opts)
    if not isValidObj(pawn) then return end
    local ps = nil
    if isValidObj(pc) then
        pcall(function() ps = pc.PlayerState end)
    end
    if not isValidObj(ps) then
        pcall(function() ps = pawn.PlayerState end)
    end

    if enabled then
        local saved = {}
        if opts.serverClear then saved.props = {} end
        -- 1. 清空吃东西增加的体力上限（PlayerState.BonusMaxStamina -> 0，MaximumStamina -> 100）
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
            if type(pawn.MaximumStamina) == "number" then
                saved.maxStamina = pawn.MaximumStamina
                pawn.MaximumStamina = 100.0
            end
            if type(pawn.CurrentStamina) == "number" and pawn.CurrentStamina > 100.0 then
                pawn.CurrentStamina = 100.0
            end
        end)

        -- 房主先保存外观再走原生卸帽 RPC，客机先本地卸帽再保存外观。
        local okClear1
        if opts.serverClear then
            saveAndHideHatMesh(pawn, saved)
            okClear1 = pcall(function() pawn:Server_ClearWornHat() end)
        end
        local okClear2 = pcall(function() pawn:HandleClearWornHat() end)
        local okPerk = pcall(function() pawn:TogglePassiveHatPerk("") end)
        if not opts.serverClear then
            saveAndHideHatMesh(pawn, saved)
        end
        stateBox[opts.savedKey] = saved
        if opts.serverClear then
            util.log("[TransformReset] 已重置体力(原上限=%s, 原加成=%s -> 100/0)并卸除帽子(Server_ClearWornHat=%s HandleClear=%s TogglePerk=%s)",
                tostring(saved.maxStamina), tostring(saved.bonusMaxStamina),
                tostring(okClear1), tostring(okClear2), tostring(okPerk))
        end
    else
        local saved = stateBox[opts.savedKey]
        if type(saved) == "table" then
            if isValidObj(saved.ps) and type(saved.bonusMaxStamina) == "number" then
                pcall(function()
                    saved.ps.BonusMaxStamina = saved.bonusMaxStamina
                    pcall(function() saved.ps:OnRep_BonusMaxStamina() end)
                end)
            end
            if type(saved.maxStamina) == "number" then
                pcall(function() pawn.MaximumStamina = saved.maxStamina end)
            end
            if isValidObj(saved.hatMesh) then
                pcall(function()
                    if isValidObj(saved.hatSM) then saved.hatMesh:SetStaticMesh(saved.hatSM) end
                    saved.hatMesh:SetVisibility(saved.hatVis ~= false, false)
                    saved.hatMesh:SetHiddenInGame(saved.hatHid == true, false)
                end)
            end
            if opts.serverClear and type(saved.props) == "table" then
                for _, e in ipairs(saved.props) do
                    if isValidObj(e.obj) then
                        pcall(function() e.obj[e.prop] = e.orig end)
                        pcall(function()
                            local repFn = e.obj["OnRep_" .. e.prop]
                            if repFn then e.obj["OnRep_" .. e.prop](e.obj) end
                        end)
                    end
                end
            end
        end
        stateBox[opts.savedKey] = nil
    end
end

function M.enforceHatAndStamina(pawn, pc, _stateBox)
    if not isValidObj(pawn) then return end
    pcall(function()
        if type(pawn.MaximumStamina) == "number" and pawn.MaximumStamina > 100.5 then
            pawn.MaximumStamina = 100.0
        end
        if type(pawn.CurrentStamina) == "number" and pawn.CurrentStamina > 100.5 then
            pawn.CurrentStamina = 100.0
        end
    end)
    pcall(function()
        local ps = (isValidObj(pc) and pc.PlayerState) or pawn.PlayerState
        if isValidObj(ps) and type(ps.BonusMaxStamina) == "number" and ps.BonusMaxStamina ~= 0.0 then
            ps.BonusMaxStamina = 0.0
            pcall(function() ps:OnRep_BonusMaxStamina() end)
        end
    end)
    pcall(function()
        local hm = pawn.HatMesh
        if isValidObj(hm) then
            hm:SetVisibility(false, false)
            hm:SetHiddenInGame(true, false)
        end
    end)
end

local function hasExterminatorStates(exterm)
    local ok, hasStates = pcall(function()
        local states = exterm.ExterminatorStates
        if states and type(states.GetArrayNum) == "function" and states:GetArrayNum() > 0 then
            return true
        elseif states and #states > 0 then
            return true
        end
        return false
    end)
    return ok and hasStates
end

local function hasExtermSleepEffects(exterm)
    local ok, hasEffects = pcall(function()
        return isValidObj(exterm.SleepyZzzParticle) or isValidObj(exterm.SnoringSound)
    end)
    return ok and hasEffects
end

local function emptyExterminatorStates(exterm)
    pcall(function()
        local states = exterm.ExterminatorStates
        if states and type(states.Empty) == "function" then states:Empty() end
    end)
end

local function clearExtermSleepEffects(exterm)
    pcall(function()
        if isValidObj(exterm.SnoringSound) then exterm.SnoringSound:K2_DestroyComponent(exterm) end
    end)
    pcall(function()
        if isValidObj(exterm.SleepyZzzParticle) then exterm.SleepyZzzParticle:K2_DestroyComponent(exterm) end
    end)
end

local function clearExtermAnimSleep(anim)
    pcall(function() anim.Asleep = false end)
    pcall(function() anim.Stirred = false end)
end

local function wakeUpLocalExterminatorIfAsleep(exterm)
    pcall(function()
        local needWake = hasExterminatorStates(exterm)
        if hasExtermSleepEffects(exterm) then needWake = true end

        local anim = nil
        pcall(function()
            local mesh = exterm.Mesh
            if isValidObj(mesh) then anim = mesh:GetAnimInstance() end
        end)
        if isValidObj(anim) then
            pcall(function() if anim.Asleep == true then needWake = true end end)
        end
        if needWake then
            emptyExterminatorStates(exterm)
            pcall(function() exterm:HandleStateChanges() end)
            pcall(function() exterm:HideUnhideFlashlight(false) end)
            clearExtermSleepEffects(exterm)
            if isValidObj(anim) then
                clearExtermAnimSleep(anim)
            end
            util.log("[WakeUp][Client] 客机同步唤醒休眠态灭杀员并恢复手电/站立")
        end
    end)
end

function M.wakeUpExterminatorIfAsleep(exterm, controller, isClient)
    if config.wakeSleepingExtermOnTakeover == false then return false end
    if isClient then
        wakeUpLocalExterminatorIfAsleep(exterm)
        return
    end

    if not isValidObj(exterm) then return false end
    local wasAsleep = hasExterminatorStates(exterm)
    if not wasAsleep and isValidObj(controller) then
        pcall(function()
            if controller.IsExterminatorAsleep == true then wasAsleep = true end
        end)
    end
    if not wasAsleep then wasAsleep = hasExtermSleepEffects(exterm) end
    if not wasAsleep then
        pcall(function()
            local mesh = exterm.Mesh
            local anim = isValidObj(mesh) and mesh:GetAnimInstance() or nil
            if isValidObj(anim) and anim.Asleep == true then wasAsleep = true end
        end)
    end
    if not wasAsleep then return false end

    -- 1) 原生清空 ExterminatorStates 并标脏复制给所有客机（BP_Exterminator.cpp:L7801/L2566）
    local clearedViaNative = pcall(function() exterm:SetExterminatorStates_Int({}, false, true) end)
    if not clearedViaNative then
        emptyExterminatorStates(exterm)
    end
    -- 2) 触发原生退出休眠逻辑：关呼噜、毁 Zzz 粒子、恢复胶囊体碰撞与手电筒（BP_Exterminator.cpp:L7865/L3820）
    pcall(function() exterm:SetExterminatorAsleepStirred_Int(false) end)
    pcall(function() exterm:HandleStateChanges() end)
    pcall(function() exterm:HandleExterminatorAsleepInteract(false) end)
    pcall(function() exterm:HideUnhideFlashlight(false) end)
    pcall(function() exterm:MC_InterruptMontage(0.1) end)
    clearExtermSleepEffects(exterm)
    -- 3) 清理 AIController 与 AnimBP_Human 睡眠标志，确保首帧站立
    if isValidObj(controller) then
        pcall(function() controller.IsExterminatorAsleep = false end)
        pcall(function() controller.AsleepAwakenessMeterCurrent = 0.0 end)
    end
    pcall(function()
        local mesh = exterm.Mesh
        local anim = isValidObj(mesh) and mesh:GetAnimInstance() or nil
        if isValidObj(anim) then
            clearExtermAnimSleep(anim)
        end
    end)
    pcall(function() exterm:ForceNetUpdate() end)
    util.log("[WakeUp] 检测到休眠态灭杀员 (%s)，已唤醒并恢复站立/手电 (nativeClear=%s)",
        util.shortName(fullNameOf(exterm)), tostring(clearedViaNative))
    return true
end

return M
