-- DGExterminatorPlay :: dcfallback.lua
local config = require("config")
local util = require("util")
local coopscale = require("coopscale")
local hud = require("hud")
local body = require("exterm_body")
local travelguard = require("travelguard")
local skills = require("skills")
local netbridge = require("netbridge")
local telemetry = require("telemetry")
local isValidObj = body.isValidObj
local fullNameOf = body.fullNameOf
local getActiveWorldGameState = travelguard.getActiveWorldGameState

local M = {}
local ctx, S

function M.init(context)
    ctx = context
    S = context.S
end

function M.isEnabled()
    return config.disconnectFallback and config.disconnectFallback.enabled ~= false
end

function M.isCheckDue(tick)
    if not M.isEnabled() then return false end
    local interval = math.max(1, math.floor(tonumber(config.disconnectFallback.pollIntervalTicks) or 30))
    return S.disconnectCheckSoon or tick % interval == 0
end

function M.getPlayerStateFull(pc, pawn)
    local ps
    if isValidObj(pc) then pcall(function() ps = pc.PlayerState end) end
    if not isValidObj(ps) and isValidObj(pawn) then
        pcall(function() ps = pawn.PlayerState end)
    end
    return isValidObj(ps) and fullNameOf(ps) or nil
end

function M.getOnlinePlayerStateSet()
    local gs = getActiveWorldGameState(true)
    if not isValidObj(gs) then return nil, nil end
    local psSet, count = {}, 0
    local ok, read = pcall(function()
        local arr = gs.PlayerArray
        if not arr or type(arr.ForEach) ~= "function" then return false end
        arr:ForEach(function(_, elem)
            local ps = elem:get()
            if not isValidObj(ps) then return end
            local okInactive, inactive = pcall(function() return ps.bIsInactive end)
            if okInactive and inactive == true then return end
            local fn = fullNameOf(ps)
            if not fn then error("PlayerState FullName unavailable") end
            if not fn:find("Default__", 1, true) and not psSet[fn] then
                psSet[fn] = true
                count = count + 1
            end
        end)
        return true
    end)
    if not ok or not read then return nil, nil end
    return count, psSet
end

function M.getLocalWorldName()
    local ok, name = pcall(function() return fullNameOf(util.findLocalPC():GetWorld()) end)
    return ok and name or nil
end

function M.broadcastAlertToOnlinePlayers(message, skipPCFull)
    util.log("%s", message)
    local worldName = M.getLocalWorldName()
    if not worldName then return end
    local _, psSet = M.getOnlinePlayerStateSet()
    local ok, controllers = pcall(FindAllOf, "PlayerController")
    if not ok or not controllers then return end
    for _, pc in pairs(controllers) do
        if isValidObj(pc) and fullNameOf(pc) ~= skipPCFull and ctx.isInWorld(pc, worldName)
            and (not psSet or psSet[M.getPlayerStateFull(pc)]) then
            pcall(function()
                if pc:IsLocalPlayerController() then
                    hud.show(message, 4.5)
                else
                    pc:OC_ExterminatorAlert(FText(message))
                end
            end)
        end
    end
end

function M.installDisconnectHook()
    if not M.isEnabled() then return end
    -- 与注册时的状态绑定，重载后由下一次安装刷新分发。
    local state = S
    _G.DGEX_DISCONNECT_DISPATCH = function()
        if not M.isEnabled() then return end
        state.disconnectCheckSoon = true
        util.log("[Disconnect] 捕获原生 HandlePlayerLeftMidMission 事件")
    end
    if _G.DGEX_DISCONNECT_HOOKED or type(RegisterHook) ~= "function" then return end
    local ok = pcall(function()
        RegisterHook("/Game/BP/BP_GameState.BP_GameState_C:HandlePlayerLeftMidMission", function()
            if _G.DGEX_DISCONNECT_DISPATCH then _G.DGEX_DISCONNECT_DISPATCH() end
        end)
    end)
    if ok then _G.DGEX_DISCONNECT_HOOKED = true end
end

function M.handleExterminatorDisconnected(reason)
    if not S.active or not isValidObj(S.exterm) or S.mapLoading or _G.DGEX_MAP_LOADING then return end
    local exterm, exCtrl = S.exterm, S.extermController
    local driverName, prevName = S.driverName, S.driverDisplayName or "玩家"
    local driverPSFull, driverPCFull = S.driverPSFull, fullNameOf(S.driverPC)
    if not isValidObj(exCtrl) then pcall(function() exCtrl = exterm:GetController() end) end
    local carried = skills.getCarriedRaccoon(exterm, driverName)
    if isValidObj(carried) then
        pcall(function() carried:HandleRaccoonCarried(false, exterm, true) end)
        pcall(function() exterm:ClearCarriedRaccoon_Int() end)
        if isValidObj(exCtrl) then pcall(function() exCtrl:DroppedCarriedRaccoonAI_Int() end) end
    end

    local aiResumed = ctx.detach(false, true)
    S.extermDisconnectedFallbackAI = true
    S.autoAssignedThisMap = true
    local remCount, psSet = M.getOnlinePlayerStateSet()
    if remCount == nil then
        remCount = 0
        for _, player in ipairs(ctx.listPlayers(M.getLocalWorldName())) do
            if player.pcFull ~= driverPCFull and player.pawnFull ~= driverName then
                remCount = remCount + 1
            end
        end
    elseif driverPSFull and psSet[driverPSFull] then
        -- Pawn/Controller 可能先失效，原生 PlayerArray 随后才移除该玩家。
        remCount = remCount - 1
    end
    S.lastKnownOnlineCount = remCount
    coopscale.applyVanillaCount(remCount)
    M.broadcastAlertToOnlinePlayers(string.format(
        "[AI接管|%d] 灭杀员 [%s] 已断开，已由原生 AI 接管继续本局！", remCount, prevName), driverPCFull)
    util.log("[Disconnect] 灭杀员 [%s] 掉线 (%s) -> 已无损交还原生 AI 接管，剩余浣熊=%d (extermValid=true aiResumed=%s)",
        prevName, reason, remCount, tostring(aiResumed))
    telemetry.finishMatch("ai_fallback", "exterm_dc_" .. tostring(reason or "left"))
end

function M.tickDisconnectedVanilla()
    if not S.extermDisconnectedFallbackAI or not S.lastKnownOnlineCount
        or not M.isCheckDue(S.idleTickCount) then return end
    S.disconnectCheckSoon = false
    local onlineCount = M.getOnlinePlayerStateSet()
    if onlineCount == nil or onlineCount >= S.lastKnownOnlineCount then return end
    S.lastKnownOnlineCount = onlineCount
    coopscale.applyVanillaCount(onlineCount)
    if onlineCount > 0 then
        M.broadcastAlertToOnlinePlayers(string.format("[AI接管|%d] 有浣熊断开连接，当前合作人数为 %d", onlineCount, onlineCount))
    end
end

function M.checkActivePlayerDisconnects()
    local onlineCount, psSet = M.getOnlinePlayerStateSet()
    if onlineCount == nil then return end
    if not S.driverPSFull then S.driverPSFull = M.getPlayerStateFull(S.driverPC, S.driverPawn) end
    if S.driverPSFull and not psSet[S.driverPSFull] then
        M.handleExterminatorDisconnected("ps_left_array")
        return
    end
    local prevCnt = S.lastKnownOnlineCount
    S.lastKnownOnlineCount = onlineCount
    if not prevCnt or onlineCount >= prevCnt then return end

    local enemyNow = onlineCount - 1
    if enemyNow >= 1 then
        coopscale.apply(onlineCount)
        coopscale.checkMatchEnd(S.driverPC, S.driverPawn, (S.jailHandoffTicks or 0) > 0)
        M.broadcastAlertToOnlinePlayers(string.format(
            "[人数变更|%d] %d 名浣熊已断开，机关已自动适配为 %d 名浣熊", enemyNow, prevCnt - onlineCount, enemyNow))
        util.log("[Disconnect] 敌方浣熊掉线 (%d -> %d) -> 剩余敌方浣熊=%d，已重算人数缩放、合作门并复核胜负",
            prevCnt, onlineCount, enemyNow)
    else
        util.log("[Disconnect] 所有敌方浣熊已断开连接 (online=%d) -> 自动退出对抗控制并恢复普通浣熊", onlineCount)
        -- 先封账，等退出控制及人数提示显示后再复用同一 HUD。
        local finalized = telemetry.finishMatch("aborted", "all_enemies_dc", true)
        ctx.detach(false)
        netbridge.resetHost()
        S.autoAssignedThisMap = true
        coopscale.applyVanillaCount(1)
        M.broadcastAlertToOnlinePlayers("所有敌方浣熊已断开连接，已自动退出灭杀员控制")
        if finalized then telemetry.showLastReport() end
    end
end

function M.checkPreWaitDisconnect(stillPossessed)
    S.disconnectCheckSoon = false
    local onlineCount, psSet = M.getOnlinePlayerStateSet()
    if stillPossessed and not S.preWaitPSFull then
        S.preWaitPSFull = M.getPlayerStateFull(S.preWaitPC, S.preWaitPawn)
    end
    if not stillPossessed or (psSet and S.preWaitPSFull and not psSet[S.preWaitPSFull]) then
        local oldPCFull = fullNameOf(S.preWaitPC)
        ctx.exitPreMatchWait(false, false)
        local remainPlayers = {}
        for _, player in ipairs(ctx.listPlayers(M.getLocalWorldName())) do
            if player.pcFull ~= oldPCFull and (not psSet or psSet[M.getPlayerStateFull(player.pc, player.pawn)]) then
                remainPlayers[#remainPlayers + 1] = player
            end
        end
        if #remainPlayers < 2 then
            S.roundMode = "normal"
            S.autoAssignedThisMap = true
            coopscale.applyVanillaCount(#remainPlayers)
            util.log("[Disconnect][PreWait] 备战灭杀员掉线且剩余人数<2 -> 已平滑回退原版合作")
        else
            if S.roundMode == "pick" then
                S.roundMode = "random"
                util.log("[Disconnect][PreWait] 指定的备战灭杀员掉线 -> 已回退为随机抽选")
            end
            if S.roundMode == "random" then
                local player = remainPlayers[ctx.drawUniformPlayerIdx(#remainPlayers)]
                ctx.enterPreMatchWait(player, #remainPlayers)
                if S.preWaitActive then
                    util.log("[Disconnect][PreWait] 备战灭杀员掉线 -> 已自动重抽 [%s] 接替", player.name)
                end
            end
        end
        return true
    end
    if onlineCount == nil then return false end
    local prevCnt = S.lastKnownOnlineCount
    S.lastKnownOnlineCount = onlineCount
    if not prevCnt or onlineCount >= prevCnt then return false end
    if onlineCount >= 2 then
        coopscale.apply(onlineCount)
        util.log("[Disconnect][PreWait] 等待期有浣熊掉线 -> 已重算人数缩放 (online=%d)", onlineCount)
        return false
    end
    ctx.exitPreMatchWait(false, false)
    S.roundMode = "normal"
    S.autoAssignedThisMap = true
    coopscale.applyVanillaCount(1)
    util.log("[Disconnect][PreWait] 等待期对手全部掉线 -> 已退出备战并恢复自由浣熊")
    return true
end

return M
