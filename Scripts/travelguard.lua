-- DGExterminatorPlay :: travelguard.lua
local util = require("util")
local config = require("config")
local client = require("client")
local coopscale = require("coopscale")
local inputblock = require("inputblock")
local body = require("exterm_body")
local isValidObj = body.isValidObj
local fullNameOf = body.fullNameOf

local M = {}
local ctx, S

function M.init(context)
    ctx = context
    S = context.S
end

local function getActiveWorldGameState(activeWorldOnly)
    if activeWorldOnly or config.useWorldGameStateForTravel ~= false then
        local gs = nil
        pcall(function()
            local pc = util.findLocalPC()
            if isValidObj(pc) then
                local w = pc:GetWorld()
                if isValidObj(w) then
                    local cand = w.GameState
                    if isValidObj(cand) then
                        local fn = fullNameOf(cand) or ""
                        if fn ~= "" and not fn:find("Default__", 1, true) and fn:find("BP_GameState_C", 1, true) then
                            gs = cand
                        end
                    end
                end
            end
        end)
        return gs
    end
    local gs = nil
    pcall(function()
        local cand = FindFirstOf("BP_GameState_C")
        if isValidObj(cand) then
            local fn = fullNameOf(cand) or ""
            if fn ~= "" and not fn:find("Default__", 1, true) then
                gs = cand
            end
        end
    end)
    return gs
end

M.getActiveWorldGameState = getActiveWorldGameState

function M.checkSeamlessTravelSignal()
    S.travelCheckTick = (S.travelCheckTick or 0) + 1
    if (S.travelCheckTick % 20) ~= 1 then return false end
    -- 蓝图加载后再懒挂一次 MC_ShowTravelLoading 钩子（主菜单启动时 BP_GameState_C 可能尚未加载）
    if not _G.DGEX_TRAVEL_HOOKED then
        M.installTravelHook()
    end
    local travelling = false
    pcall(function()
        local gs = getActiveWorldGameState()
        if isValidObj(gs) then
            if gs.TravelPending == true or gs.TravelCommitted == true then
                travelling = true
            end
        end
    end)
    if travelling then
        M.onSeamlessTravelStart("TravelPending")
        return true
    end
    return false
end

--- 在 SeamlessTravel（如重试任务 Retry Mission）真正开始前 1.8 秒提前安全退出控制、恢复人数与键位映射、并冻结全部定时扫描
function M.onSeamlessTravelStart(reason)
    if S.mapLoading or _G.DGEX_MAP_LOADING then return end
    S.mapLoading = true
    -- 提前预警时世界仍活跃，先清理本地界面并释放相机，再设置卸载标志。
    pcall(function() local ew = require("emotewheel"); ew.clearActive(false) end)
    pcall(function() local al = require("alerts"); al.clearLocalContext() end)
    ctx.exitPreMatchWait(false, false)
    if not ctx.isActive() then
        pcall(coopscale.restore)
        client.onSeamlessTravelStart()
    end
    _G.DGEX_MAP_LOADING = true
    S.seamlessTravelSince = os.clock()
    S.travelResumePollAt = S.seamlessTravelSince + 4.5
    S.travelStableCount = 0
    S.travelOldGSFull = nil
    pcall(function()
        local gs = getActiveWorldGameState()
        if isValidObj(gs) then
            local fn = fullNameOf(gs)
            if fn and not fn:find("Default__", 1, true) then
                S.travelOldGSFull = fn
            end
        end
    end)

    -- 此时距离 ServerTravel 尚有约 1.8s，全部 Actor 仍完好，立即正常退出控制以恢复 GameState.NumOfPlayers 与本机左键映射
    if ctx.isActive() then ctx.detach(false) end
    ctx.resetAllMapState()
    util.log("检测到无缝换图/重试任务 (%s)，已提前安全退出控制并暂停全部同步循环（等待新图稳定后自动恢复）", tostring(reason or "MC_ShowTravelLoading"))
end

--- 挂接 BP_GameState_C:MC_ShowTravelLoading（NetMulticast，主客双端在 ServerTravel 前 1.8 秒同步触发）
function M.installTravelHook()
    ctx.installDisconnectHook()
    ctx.installLobbyMissionHook()
    _G.DGEX_TRAVEL_DISPATCH = function()
        pcall(M.onSeamlessTravelStart, "MC_ShowTravelLoading")
    end
    if _G.DGEX_TRAVEL_HOOKED then return true end
    if type(RegisterHook) ~= "function" then return false end
    local ok = pcall(function()
        RegisterHook("/Game/BP/BP_GameState.BP_GameState_C:MC_ShowTravelLoading", function()
            if _G.DGEX_TRAVEL_DISPATCH then
                _G.DGEX_TRAVEL_DISPATCH()
            end
        end)
    end)
    if ok then
        _G.DGEX_TRAVEL_HOOKED = true
        util.log("[TravelGuard] 已挂接 BP_GameState_C:MC_ShowTravelLoading（无缝换图/重试防崩保护）")
    end
    return ok
end

--- 无缝换图（SeamlessTravel 不触发 LoadMap Post）期间静默冷却 4.5s，随后每 0.5s 轻探新关卡 GameState 与本地 Pawn，连续两次稳定后自动恢复
function M.pollSeamlessTravelResume()
    if not S.mapLoading or not S.seamlessTravelSince then return end
    local now = os.clock()
    if now < (S.travelResumePollAt or 0.0) then return end
    S.travelResumePollAt = now + 0.5

    local ready = false
    pcall(function()
        local gs = getActiveWorldGameState()
        if not isValidObj(gs) then return end
        local fn = fullNameOf(gs) or ""
        if fn == "" or fn:find("Default__", 1, true) then return end
        if gs.TravelPending == true or gs.TravelCommitted == true then return end
        local isNewGS = (S.travelOldGSFull == nil) or (fn ~= S.travelOldGSFull)
        local timedOut = (now - S.seamlessTravelSince) >= 12.0
        if not isNewGS and not timedOut then return end

        local pc = util.findLocalPC()
        if not isValidObj(pc) then return end
        local pawn = pc.Pawn
        if not isValidObj(pawn) then return end
        ready = true
    end)

    if ready then
        S.travelStableCount = (S.travelStableCount or 0) + 1
        if S.travelStableCount >= 2 then
            util.log("[TravelGuard] 无缝换图新关卡已就绪 (耗时 %.1fs)，自动恢复同步循环", now - S.seamlessTravelSince)
            M.onMapLoaded()
            M.installTravelHook()
        end
    else
        S.travelStableCount = 0
    end
end

function M.onMapLoading()
    S.lastAIGuardLogClock = nil
    _G.DGEX_MAP_LOADING = true
    S.mapLoading = true
    S.seamlessTravelSince = nil
    S.travelOldGSFull = nil
    S.travelStableCount = 0
    ctx.exitPreMatchWait(false, true)
    ctx.detach(true)
    client.onMapLoading()
    ctx.resetAllMapState()
    util.log("检测到换图（LoadMap Pre），已停止灭杀员接管并清空全部对象缓存")
end

function M.onMapLoaded()
    S.seamlessTravelSince = nil
    S.travelOldGSFull = nil
    S.travelStableCount = 0
    S.mapLoading = false
    _G.DGEX_MAP_LOADING = false
    S.resumeAtTick = 20
    pcall(inputblock.repair)
    util.log("换图完成（LoadMap Post / SeamlessTravel Resume）")
end

function M.isWaitingSeamlessResume()
    return S.mapLoading == true and S.seamlessTravelSince ~= nil
end

return M
