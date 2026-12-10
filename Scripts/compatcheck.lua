-- DGExterminatorPlay :: compatcheck.lua
local config = require("config")
local util = require("util")

local M = {}

local EXTERM = "/Game/BP/Characters/BP_Exterminator.BP_Exterminator_C"
local CONTRACTS = {
    { id = "GameStateClass", scope = "always", critical = true,
        path = "/Game/BP/BP_GameState.BP_GameState_C", feature = "mission state" },
    { id = "PlayerControllerClass", scope = "always", critical = true,
        path = "/Game/BP/BP_PlayerController.BP_PlayerController_C", feature = "player control" },
    { id = "RaccoonClass", scope = "always", critical = true,
        path = "/Game/BP/Characters/BP_Raccoon.BP_Raccoon_C", feature = "raccoon control" },
    { id = "NetBridgeRPC", scope = "always", critical = true,
        path = "/Script/Engine.PlayerController:ServerSetSpectatorLocation", feature = "remote skills and clientReady" },
    { id = "TravelLoadingMC", scope = "always", critical = true,
        path = "/Game/BP/BP_GameState.BP_GameState_C:MC_ShowTravelLoading", feature = "seamless travel guard" },
    { id = "ExtermAlertOC", scope = "always", critical = true,
        path = "/Game/BP/BP_PlayerController.BP_PlayerController_C:OC_ExterminatorAlert", feature = "remote role notification" },
    { id = "ExecutePingOC", scope = "always", critical = true,
        path = "/Game/BP/BP_PlayerController.BP_PlayerController_C:OC_ExecutePingAtLocation", feature = "remote ping" },
    { id = "CaptureRaccoon", scope = "always", critical = true,
        path = "/Game/BP/Characters/BP_Raccoon.BP_Raccoon_C:CaptureRaccoon", feature = "native capture" },
    { id = "WarpRaccoon", scope = "always", critical = true,
        path = "/Game/BP/Characters/BP_Raccoon.BP_Raccoon_C:Warp Raccoon to Position Int", feature = "remote spawn sync" },
    { id = "HandlePlayerLeft", scope = "always", critical = false,
        path = "/Game/BP/BP_GameState.BP_GameState_C:HandlePlayerLeftMidMission", feature = "disconnect hook" },
    { id = "SetMissionInLobby", scope = "always", critical = false,
        path = "/Game/BP/BP_PlayerController.BP_PlayerController_C:Server_SetMissionInLobby", feature = "lobby mode prompt" },

    { id = "ExtermClass", scope = "mission", critical = true, path = EXTERM, feature = "exterminator control" },
    { id = "HumanAIClass", scope = "mission", critical = true,
        path = "/Game/BP/AI/BP_HumanAIController.BP_HumanAIController_C", feature = "native AI handoff" },
    { id = "ForceClearHeldItem", scope = "mission", critical = true,
        path = EXTERM .. ":ForceClearHeldItem_Int", feature = "held item cleanup" },
    { id = "AttemptAttack", scope = "mission", critical = true,
        path = EXTERM .. ":Server_AttemptToAttackRaccoon", feature = "native attack" },
    { id = "HideFlashlight", scope = "mission", critical = false,
        path = EXTERM .. ":HideUnhideFlashlight", feature = "flashlight visuals" },
    { id = "CageClass", scope = "mission", critical = false,
        path = "/Game/BP/Gameplay/Cage/BP_Cage.BP_Cage_C", feature = "cage interactions" },
    { id = "BurrowClass", scope = "mission", critical = false,
        path = "/Game/BP/Gameplay/Burrow/BP_RaccoonBurrow.BP_RaccoonBurrow_C", feature = "burrow prompts" },
    { id = "DoorClass", scope = "mission", critical = false,
        path = "/Game/BP/Gameplay/Doors/BP_Door.BP_Door_C", feature = "door interactions" },
}

local state = { cache = {}, scopeCritFail = {}, degraded = false, notifiedDegraded = false, warnedNoLookup = false }

local function recomputeDegraded(options)
    if options and options.autoDegradeOnCritical == false then return false end
    return (state.scopeCritFail.always or 0) > 0 or (state.scopeCritFail.mission or 0) > 0
end

local function isLoaded(path)
    local ok, res = pcall(StaticFindObject, path)
    if not ok or res == nil then return false end
    local validOk, valid = pcall(function() return res:IsValid() end)
    return validOk and valid == true
end

function M.isMissionReady()
    return type(StaticFindObject) == "function" and isLoaded(EXTERM)
end

function M.run(scope, force)
    local options = config.compatCheck
    if options and options.enabled == false then
        return { skipped = true, degraded = false }
    end
    if type(StaticFindObject) ~= "function" then
        if not state.warnedNoLookup then
            state.warnedNoLookup = true
            util.log("[CompatCheck][WARN] StaticFindObject 不可用，跳过兼容性自检")
        end
        return { skipped = true, degraded = false }
    end
    if force ~= true and state.cache[scope] then
        local cached = state.cache[scope]
        cached.degraded = state.degraded
        return cached
    end

    local summary = {
        scope = scope, checked = 0, passed = 0, critFail = 0, warnFail = 0,
        degraded = false, missingCrit = {}, missingWarn = {},
    }
    local scopeCritFail = { always = 0, mission = 0 }
    for _, c in ipairs(CONTRACTS) do
        if c.scope == scope or scope == "all" then
            summary.checked = summary.checked + 1
            if isLoaded(c.path) then
                summary.passed = summary.passed + 1
            else
                local missing = c.critical and summary.missingCrit or summary.missingWarn
                missing[#missing + 1] = c.id
                if c.critical then scopeCritFail[c.scope] = scopeCritFail[c.scope] + 1 end
                util.log("[CompatCheck][MISSING][%s] %s (%s) -> %s",
                    c.critical and "CRIT" or "WARN", c.id, c.feature, c.path)
            end
        end
    end

    summary.critFail = #summary.missingCrit
    summary.warnFail = #summary.missingWarn
    if scope == "all" then
        state.scopeCritFail = scopeCritFail
        state.cache.always = nil
        state.cache.mission = nil
    elseif scopeCritFail[scope] ~= nil then
        state.scopeCritFail[scope] = scopeCritFail[scope]
        state.cache.all = nil
    end
    local wasDegraded = state.degraded
    state.degraded = recomputeDegraded(options)
    summary.degraded = state.degraded
    state.cache[scope] = summary
    state.lastSummary = summary

    util.log("[CompatCheck] scope=%s passed=%d/%d critFail=%d warnFail=%d degraded=%s",
        scope, summary.passed, summary.checked, summary.critFail, summary.warnFail, tostring(summary.degraded))
    if wasDegraded and not state.degraded then
        state.notifiedDegraded = false
        if force == true and summary.critFail == 0 then
            util.log("[CompatCheck] 强制复检通过，已解除自动降级保护")
        end
    end
    if not wasDegraded and state.degraded and not state.notifiedDegraded then
        state.notifiedDegraded = true
        util.notify("检测到关键蓝图接口缺失，可能由游戏更新引起。为避免崩溃，已自动切换为原版合作模式。")
    elseif summary.critFail == 0 and options and options.notifyOnPass == true then
        util.notify(string.format("兼容性自检（%s）：通过 %d/%d，警告 %d",
            scope, summary.passed, summary.checked, summary.warnFail))
    end
    return summary
end

function M.isDegraded()
    return state.degraded and (not config.compatCheck or config.compatCheck.enabled ~= false)
end

function M.getLastSummary()
    return state.lastSummary
end

function M.reset()
    state = { cache = {}, scopeCritFail = {}, degraded = false, notifiedDegraded = false, warnedNoLookup = false }
end

return M
