-- DGExterminatorPlay :: lobbyflow.lua
local util = require("util")
local config = require("config")
local bossfight = require("bossfight")
local coopscale = require("coopscale")
local hud = require("hud")
local compatcheck = require("compatcheck")
local body = require("exterm_body")
local isValidObj = body.isValidObj
local fullNameOf = body.fullNameOf

local M = {}
local ctx, S
local sessionPref

local LOBBY_BOSS_SHORTCUTS = {
    [4] = { map = "Map_Hideout_02", label = "单Boss关 Belly of the Beast (Hideout_02)" },
    [5] = { map = "Map_Hideout_1B", label = "双Boss关 Operation: Jimothy (Hideout_1B)" },
}

function M.init(context)
    ctx = context
    S = context.S
    -- 跨局会话玩法记忆（仅保存纯 Lua 字符串/布尔值，绝不存 UObject，不随 resetAllMapState 清空）
    sessionPref = {
        mode = nil,             -- nil | "random" | "pick" | "normal"
        pickedPlayerName = nil, -- 跨图按规范化玩家名匹配
        pickedIsHost = nil,
        fromLobby = false,
        pendingBossMissionInit = nil,
        pendingBossInitRetries = 0,
        pendingBossAutoDefaultedMode = false,
    }
end

function M.getSessionPref()
    return sessionPref
end

function M.isBossMapName(fullName)
    if not fullName or fullName == "" then return false end
    local lo = string.lower(fullName)
    return (lo:find("map_hideout_02", 1, true) ~= nil)
        or (lo:find("map_hideout_1b", 1, true) ~= nil)
end

function M.shouldFallbackVanillaOnBossMap(fullName)
    return bossfight.shouldFallbackVanilla(fullName)
end

function M.isMissionMapName(fullName)
    if not fullName or fullName == "" then return false end
    local lo = string.lower(fullName)
    if lo:find("lobby", 1, true)
        or lo:find("mainmenu", 1, true)
        or lo:find("travelmap", 1, true)
        or lo:find("tutorial", 1, true) then
        return false
    end
    return true
end

function M.isLobbyMapName(fullName)
    if not fullName or fullName == "" then return false end
    return string.lower(fullName):find("lobby", 1, true) ~= nil
end

function M.isMainMenuMapName(fullName)
    if not fullName or fullName == "" then return false end
    return string.lower(fullName):find("mainmenu", 1, true) ~= nil
end

function M.getCurrentWorldMapName()
    local mapName = ""
    pcall(function()
        local pc = util.findLocalPC()
        if isValidObj(pc) then
            local w = pc:GetWorld()
            if isValidObj(w) then
                mapName = fullNameOf(w) or ""
            end
        end
    end)
    if mapName == "" then
        local players = ctx.listPlayers()
        if #players > 0 then
            mapName = fullNameOf(players[1].pawn) or ""
        end
    end
    return mapName
end

function M.normalizePlayerName(name)
    local trimmed = tostring(name or ""):match("^%s*(.-)%s*$")
    return (trimmed:gsub("%s*%(房主%)$", ""))
end

local function listSelectablePlayers()
    local players = ctx.listPlayers()
    if #players > 0 then return players end
    local res = {}
    pcall(function()
        local gs = ctx.getActiveWorldGameState()
        if not isValidObj(gs) then return end
        local arr = gs.PlayerArray
        if not arr or type(arr.ForEach) ~= "function" then return end
        local pc, localPlayerState = util.findLocalPC(), nil
        if isValidObj(pc) then
            pcall(function() localPlayerState = fullNameOf(pc.PlayerState) end)
        end
        arr:ForEach(function(_, elem)
            local ps = nil
            pcall(function() ps = elem:get() end)
            if not isValidObj(ps) then return end
            local pname = nil
            pcall(function()
                local n = ps:GetPlayerName()
                if n then
                    local s = (type(n) == "string") and n or tostring(n:ToString())
                    if s and s ~= "" then pname = s end
                end
            end)
            if not pname then
                pcall(function()
                    local s = ps.PlayerNamePrivate
                    if s then
                        local str = (type(s) == "string") and s or tostring(s:ToString())
                        if str and str ~= "" then pname = str end
                    end
                end)
            end
            local isLocal = localPlayerState ~= nil and fullNameOf(ps) == localPlayerState
            pname = pname or ("Player" .. tostring(#res + 1))
            res[#res + 1] = {
                name = isLocal and (pname .. "(房主)") or pname,
                isLocal = isLocal,
                pcFull = nil,
                pawn = nil,
            }
        end)
    end)
    return res
end

function M.getSessionModeSummary()
    if sessionPref.mode == "random" then
        return "随机1vN"
    elseif sessionPref.mode == "normal" then
        return "原版合作"
    elseif sessionPref.mode == "pick" then
        return "指定:" .. tostring(sessionPref.pickedPlayerName or "待选")
    end
    return "未选"
end

local function lobbyModeConfirmationHint(mapName, fallback)
    if config.keepLobbyModePromptAfterMapSelect ~= false and config.lobbyModeSelection ~= false
        and M.isLobbyMapName(mapName) then
        if S.lobbyMissionUiOpen and S.menuState == "mode" then
            return "（现在可钻入地洞发车，仍可按 1/2/3 修改）"
        end
        return "（现在可钻入地洞发车，按 0 可修改）"
    end
    return fallback or ""
end

function M.setSessionMode(modeArg, pickedName)
    local m = modeArg and string.lower(tostring(modeArg)) or ""
    if S.preWaitActive and (m == "clear" or m == "none" or m == "" or m == "random" or m == "normal" or m == "pick") then
        ctx.exitPreMatchWait(false, S.mapLoading or _G.DGEX_MAP_LOADING == true)
    end
    if m == "clear" or m == "none" or m == "" then
        sessionPref.mode = nil
        sessionPref.pickedPlayerName = nil
        sessionPref.pickedIsHost = nil
        sessionPref.fromLobby = false
        S.roundMode = nil
        S.pickedPlayerPCFull = nil
        S.pickedPlayerName = nil
        util.log("[LobbyMode] 已清空跨局玩法记忆")
        hud.show("[灭杀员Mod] 已清空跨局玩法记忆（进图将重新询问）", 3.0)
        return true
    elseif m == "random" then
        sessionPref.mode = "random"
        sessionPref.pickedPlayerName = nil
        sessionPref.pickedIsHost = nil
        sessionPref.fromLobby = true
        S.roundMode = "random"
        S.autoAssignedThisMap = false
        S.menuState = nil
        S.lobbyPostSelectWaitMode = false
        util.log("[LobbyMode] 通过命令设定玩法: random")
        hud.show("[灭杀员Mod] 已设定玩法: [随机1vN]" .. lobbyModeConfirmationHint(M.getCurrentWorldMapName()), 3.5)
        return true
    elseif m == "normal" then
        sessionPref.mode = "normal"
        sessionPref.pickedPlayerName = nil
        sessionPref.pickedIsHost = nil
        sessionPref.fromLobby = true
        S.roundMode = "normal"
        S.autoAssignedThisMap = true
        S.menuState = nil
        S.lobbyPostSelectWaitMode = false
        util.log("[LobbyMode] 通过命令设定玩法: normal")
        hud.show("[灭杀员Mod] 已设定玩法: [原版合作]" .. lobbyModeConfirmationHint(M.getCurrentWorldMapName()), 3.5)
        return true
    elseif m == "pick" then
        sessionPref.mode = "pick"
        sessionPref.pickedPlayerName = pickedName and tostring(pickedName) or nil
        sessionPref.pickedIsHost = nil
        sessionPref.fromLobby = true
        S.roundMode = "pick"
        S.pickedPlayerName = sessionPref.pickedPlayerName
        S.pickedPlayerPCFull = nil
        S.autoAssignedThisMap = false
        S.menuState = nil
        S.lobbyPostSelectWaitMode = false
        util.log("[LobbyMode] 通过命令设定玩法: pick (%s)", tostring(sessionPref.pickedPlayerName))
        local hint = sessionPref.pickedPlayerName and lobbyModeConfirmationHint(M.getCurrentWorldMapName()) or ""
        hud.show(string.format("[灭杀员Mod] 已设定指定灭杀员: [%s]%s",
            tostring(sessionPref.pickedPlayerName or "待选"), hint), 3.5)
        return true
    end
    util.log("[LobbyMode] 未知 setmode 参数: %s (支持 random|normal|pick|clear)", tostring(modeArg))
    return false
end

local function isMissionSelectUIOpen(pc)
    if not isValidObj(pc) then return false end
    local open = false
    for _, field in ipairs({ "MissionSelect_UI", "w_RoguelikeMissions" }) do
        pcall(function()
            local w = pc[field]
            if isValidObj(w) then
                local inVp = true
                pcall(function()
                    if type(w.IsInViewport) == "function" then
                        inVp = (w:IsInViewport() == true)
                    end
                end)
                local vis = 0
                pcall(function()
                    if type(w.GetVisibility) == "function" then
                        vis = tonumber(w:GetVisibility()) or 0
                    end
                end)
                -- ESlateVisibility: 0=Visible, 1=Collapsed, 2=Hidden, 3=HitTestInvisible, 4=SelfHitTestInvisible
                if inVp and vis ~= 1 and vis ~= 2 then
                    open = true
                end
            end
        end)
        if open then break end
    end
    return open
end

local function withLobbyBossShortcut(text)
    if config.lobbyBossShortcut ~= false and M.isLobbyMapName(M.getCurrentWorldMapName()) then
        return text .. " | Boss直通:[4]单Boss [5]双Boss"
    end
    return text
end

local function showLobbyModePrompt()
    local text = string.format(
        "[选任务顺便选玩法] 当前:%s | [1]随机1vN  [2]指定灭杀员  [3]原版合作",
        M.getSessionModeSummary()
    )
    hud.show(withLobbyBossShortcut(text), 5.5)
end

local function showPostMapSelectPrompt()
    local text = string.format(
        "[已选定地图！请按 1/2/3 选本局玩法再进地洞] 当前:%s | [1]随机1vN  [2]指定灭杀员  [3]原版合作",
        M.getSessionModeSummary()
    )
    hud.show(withLobbyBossShortcut(text), 5.5)
end

function M.showModePrompt()
    local mapName = M.getCurrentWorldMapName()
    if S.lobbyPostSelectWaitMode and not S.lobbyMissionUiOpen and M.isLobbyMapName(mapName) then
        showPostMapSelectPrompt()
    elseif S.lobbyMissionUiOpen or M.isLobbyMapName(mapName) then
        showLobbyModePrompt()
    else
        hud.show("开局模式选择: [1] 随机一人变灭杀员  [2] 指定一人变灭杀员  [3] 正常游戏", 4.0)
    end
end

function M.showPlayerPickPrompt(players)
    if not players or #players == 0 then
        util.notify("当前没有可选玩家，请稍候再按 0 重试")
        return
    end
    local parts = {}
    for i, p in ipairs(players) do
        if i <= 8 then
            parts[#parts + 1] = string.format("[%d]%s", i, p.name)
        end
    end
    hud.show("指定灭杀员(按数字1-" .. tostring(math.min(#players, 8)) .. "): " .. table.concat(parts, "  "), 5.5)
end

function M.openModeMenu()
    if S.mapLoading or _G.DGEX_MAP_LOADING or compatcheck.isDegraded() then return end
    local pc = util.findLocalPC()
    if not isValidObj(pc) then return end
    local mapName = M.getCurrentWorldMapName()
    if M.isMainMenuMapName(mapName) then
        util.notify("请先进入大厅或任务地图后再选择玩法")
        return
    end
    local players = ctx.listPlayers()
    local hostRef = (#players > 0 and players[1].pawn) or pc
    local hostOk = ctx.isHostAuthority(hostRef)
    if not hostOk then return end
    local inLobby = M.isLobbyMapName(mapName)
    if inLobby and config.lobbyModeSelection == false then
        util.notify("请先进入任务地图后再选择模式")
        return
    end
    if not inLobby and #players == 0 then
        util.notify("请先进入大厅或任务地图后再选择玩法")
        return
    end
    if not inLobby and M.shouldFallbackVanillaOnBossMap(mapName) then
        util.log("[BossGuard] 手动打开模式菜单被拦截 (%s)，Boss 关卡自动保持原版合作模式", util.shortName(mapName))
        util.notify("当前为 Boss 关卡，已自动切换为原版合作模式！")
        return
    end
    if S.preWaitActive then ctx.exitPreMatchWait(false, false) end
    S.menuState = "mode"
    S.menuRemindTick = (S.idleTickCount or 0) + 180
    S.lobbyPromptClock = os.clock()
    M.showModePrompt()
    util.log("[LobbyMode] 房主手动打开玩法选择菜单 (inLobby=%s, 当前=%s)", tostring(inLobby), M.getSessionModeSummary())
end

function M.toggleEmoteMenu()
    if not ctx.isLocalExterminator() then return end
    if (S.emoteMenuTicks or 0) > 0 then
        S.emoteMenuTicks = 0
        util.notify("已关闭灭杀员动作菜单")
    else
        S.emoteMenuTicks = 375 -- 约 6 秒
        util.notify("灭杀员动作(按1-8): 1-4嘲讽 5庆祝 6摸狗 7暴怒 8搜寻 (再按X取消)")
    end
end

local function clearPendingBossMission(rollbackMode)
    if rollbackMode and sessionPref.pendingBossAutoDefaultedMode then
        sessionPref.mode = nil
        sessionPref.fromLobby = false
    end
    sessionPref.pendingBossMissionInit = nil
    sessionPref.pendingBossInitRetries = 0
    sessionPref.pendingBossAutoDefaultedMode = false
    S.lobbyBossRequestedUntil = nil
end

function M.launchBossMapFromLobby(target)
    if config.lobbyBossShortcut == false or S.mapLoading or _G.DGEX_MAP_LOADING then return false end

    local mapName = M.getCurrentWorldMapName()
    if not M.isLobbyMapName(mapName) then
        util.notify("请在大厅中使用 Boss 直通功能")
        return false
    end
    if not ctx.isHostAuthority() then
        util.notify("仅房主可以启动 Boss 直通")
        return false
    end

    local alias = string.lower(tostring(target or "")):gsub("^map_", "")
    local key = tonumber(alias)
    if alias == "1" or alias == "hideout_02" then key = 4 end
    if alias == "2" or alias == "hideout_1b" then key = 5 end
    local entry = key and LOBBY_BOSS_SHORTCUTS[key]
    if not entry then
        util.notify("用法：dgex bossmap <1|2|hideout_02|hideout_1b>")
        return false
    end

    if sessionPref.pendingBossMissionInit then
        if os.clock() < (S.lobbyBossRequestedUntil or 0) then
            util.notify("Boss 直通已启动，请等待换图")
            return false
        end
        clearPendingBossMission(true)
    end
    local gs = ctx.getActiveWorldGameState(true)
    if not isValidObj(gs) then
        util.notify("大厅尚未就绪，请稍后重试 Boss 直通")
        return false
    end

    local autoDefaultedMode = (sessionPref.mode == nil)
    if autoDefaultedMode then
        sessionPref.mode = "random"
        sessionPref.fromLobby = true
    end
    sessionPref.pendingBossMissionInit = entry.map
    sessionPref.pendingBossAutoDefaultedMode = autoDefaultedMode
    -- 原生发车与换图预警可能不同步，短暂保留从当前大厅出发的请求。
    S.lobbyBossRequestedUntil = os.clock() + 12.0
    local oldMenu, oldWait = S.menuState, S.lobbyPostSelectWaitMode
    S.menuState = nil
    S.lobbyPostSelectWaitMode = false
    util.log("[LobbyBoss] 启动免存档直通: map=%s mode=%s", entry.map, tostring(sessionPref.mode))
    hud.show("[Boss直通] 正在进入 " .. entry.label .. "（不改存档）...", 4.0)

    local ok, result = pcall(function() return gs:ServerAdvanceToNextMap_Int(entry.map) end)
    if not ok or result == false then
        clearPendingBossMission(true)
        if not S.mapLoading and not _G.DGEX_MAP_LOADING then
            S.menuState, S.lobbyPostSelectWaitMode = oldMenu, oldWait
            util.notify("Boss 直通启动失败，请稍后重试")
        end
        util.log("[LobbyBoss] 直通启动失败: map=%s err=%s", entry.map, tostring(result))
        return false
    end
    return true
end

function M.tryInitPendingBossMission(mapName)
    local targetMap = sessionPref.pendingBossMissionInit
    if not targetMap or S.mapLoading or _G.DGEX_MAP_LOADING then return false end
    local inLobby = M.isLobbyMapName(mapName)
    if config.lobbyBossShortcut == false or M.isMainMenuMapName(mapName) then
        clearPendingBossMission(inLobby)
        return false
    end
    if inLobby then
        if os.clock() >= (S.lobbyBossRequestedUntil or 0) then clearPendingBossMission(true) end
        return false
    end
    if not mapName or not string.lower(mapName):find(string.lower(targetMap), 1, true)
        or not ctx.isHostAuthority() then
        return false
    end

    local gs = ctx.getActiveWorldGameState(true)
    if not isValidObj(gs) then return false end
    local okLoad, errLoad = pcall(function() gs:GameStateDebugID_Int("LoadMapMission") end)
    if not okLoad then
        sessionPref.pendingBossInitRetries = sessionPref.pendingBossInitRetries + 1
        if sessionPref.pendingBossInitRetries >= 3 then
            util.log("[LobbyBoss] 警告：进图加载任务连续失败 3 次，已停止重试: map=%s err=%s",
                targetMap, tostring(errLoad))
            clearPendingBossMission(false)
        end
        return false
    end
    clearPendingBossMission(false)
    if targetMap == LOBBY_BOSS_SHORTCUTS[5].map and not _G.DGEX_MAP_LOADING then
        local added = false
        pcall(function() added = (gs.AddedStartingMissionStates == true) end)
        if not added then
            local okState, errState = pcall(function()
                gs.AddedStartingMissionStates = true
                gs:AddMissionState_Int("DynamiteHeist", nil)
            end)
            if not okState then
                pcall(function() gs.AddedStartingMissionStates = false end)
                util.log("[LobbyBoss] 初始化 DynamiteHeist 失败: %s", tostring(errState))
            end
        end
    end
    util.log("[LobbyBoss] 进图自动加载任务完成: map=%s ok=%s err=%s",
        targetMap, tostring(okLoad), tostring(errLoad))
    return true
end

function M.handleNumberKey(num)
    if S.mapLoading or _G.DGEX_MAP_LOADING or type(num) ~= "number" or num < 1 or num > 8 then
        return false
    end

    -- 选任务面板打开时，玩法菜单优先接收数字键。
    local missionMenuHasPriority = S.lobbyMissionUiOpen and (S.menuState == "mode" or S.menuState == "pickPlayer")
    if not missionMenuHasPriority and ctx.isLocalExterminator() and (S.emoteMenuTicks or 0) > 0 then
        S.emoteMenuTicks = 0
        ctx.skillEmote(num)
        return true
    end

    -- 2. 房主开局/选任务模式菜单 (1=随机 2=指定 3=正常)
    if S.menuState == "mode" then
        local mapName = M.getCurrentWorldMapName()
        local inMission = M.isMissionMapName(mapName) and not S.lobbyMissionUiOpen and not S.active
        if not inMission and M.isLobbyMapName(mapName) and LOBBY_BOSS_SHORTCUTS[num]
            and config.lobbyBossShortcut ~= false then
            M.launchBossMapFromLobby(num)
            return true
        end
        local players = inMission and ctx.listPlayers() or listSelectablePlayers()
        if num == 1 then
            if config.rememberRoundMode ~= false or not inMission then
                sessionPref.mode = "random"
                sessionPref.pickedPlayerName = nil
                sessionPref.pickedIsHost = nil
                sessionPref.fromLobby = not inMission
            end
            if inMission then
                S.menuState = nil
                S.roundMode = "random"
                S.autoAssignedThisMap = false
                S.arrivalDetectedTick = nil
                S.arrivalDetectedClock = nil
                if not bossfight.isBossMapEnabled(mapName) then coopscale.forceMissionPlayerCount(#players, true) end
                hud.show("已选 [1] 随机模式：灭杀员到达后将随机抽取 1 名玩家", 3.5)
            else
                S.lobbyPostSelectWaitMode = false
                S.menuState = S.lobbyMissionUiOpen and "mode" or nil
                S.lobbyPromptClock = os.clock()
                util.log("[LobbyMode] 选任务/大厅已设定玩法: mode=random")
                hud.show("[灭杀员Mod] 已设定: [1] 随机1vN" ..
                    lobbyModeConfirmationHint(mapName, "（发车进图自动生效，仍可按 1/2/3 修改）"), 4.5)
            end
            return true
        elseif num == 2 then
            if inMission then
                S.roundMode = "pick"
                if config.preMatchWait and config.preMatchWait.enabled ~= false then
                    S.pickedPlayerPCFull = nil
                    S.pickedPlayerName = nil
                end
            end
            S.menuState = "pickPlayer"
            S.menuRemindTick = (S.idleTickCount or 0) + 180
            S.lobbyPromptClock = os.clock()
            M.showPlayerPickPrompt(players)
            return true
        elseif num == 3 then
            if config.rememberRoundMode ~= false or not inMission then
                sessionPref.mode = "normal"
                sessionPref.pickedPlayerName = nil
                sessionPref.pickedIsHost = nil
                sessionPref.fromLobby = not inMission
            end
            if inMission then
                S.menuState = nil
                if S.preWaitActive then ctx.exitPreMatchWait(false, false) end
                S.roundMode = "normal"
                S.autoAssignedThisMap = true
                S.arrivalDetectedTick = nil
                S.arrivalDetectedClock = nil
                if bossfight.isBossMapEnabled(mapName) then
                    if bossfight.isHideout1BEnabled(mapName) then bossfight.restoreHideout1BClosets() end
                    if S.bossCoopScaledFor then
                        coopscale.restore()
                        S.bossCoopScaledFor = nil
                    end
                    hud.show("已选 [3] 原版合作（按 0 可重选）", 3.5)
                else
                    hud.show("已选 [3] 正常游戏（本局不自动变灭杀员，随时可按 P 手动接管或按 0 重选）", 3.5)
                end
            else
                S.lobbyPostSelectWaitMode = false
                S.menuState = S.lobbyMissionUiOpen and "mode" or nil
                S.lobbyPromptClock = os.clock()
                util.log("[LobbyMode] 选任务/大厅已设定玩法: mode=normal")
                hud.show("[灭杀员Mod] 已设定: [3] 原版合作" ..
                    lobbyModeConfirmationHint(mapName, "（发车进图保持原版，仍可按 1/2/3 修改）"), 4.5)
            end
            return true
        end
        return false
    end

    -- 3. 房主指定玩家菜单 (1-N)
    if S.menuState == "pickPlayer" then
        local mapName = M.getCurrentWorldMapName()
        local inMission = M.isMissionMapName(mapName) and not S.lobbyMissionUiOpen and not S.active
        local players = inMission and ctx.listPlayers() or listSelectablePlayers()
        if num <= #players then
            local p = players[num]
            if config.rememberRoundMode ~= false or not inMission then
                sessionPref.mode = "pick"
                sessionPref.pickedPlayerName = p.name
                sessionPref.pickedIsHost = (p.isLocal == true)
                sessionPref.fromLobby = not inMission
            end
            if inMission then
                S.menuState = nil
                S.roundMode = "pick"
                S.pickedPlayerPCFull = p.pcFull
                S.pickedPlayerName = p.name
                S.selectedPlayerIdx = num
                S.autoAssignedThisMap = false
                S.arrivalDetectedTick = nil
                S.arrivalDetectedClock = nil
                if not bossfight.isBossMapEnabled(mapName) then coopscale.forceMissionPlayerCount(#players, true) end
                hud.show(string.format("已指定 [%s]：灭杀员到达后将自动接管", p.name), 3.5)
            else
                S.lobbyPostSelectWaitMode = false
                S.menuState = S.lobbyMissionUiOpen and "mode" or nil
                S.lobbyPromptClock = os.clock()
                util.log("[LobbyMode] 选任务/大厅已指定灭杀员: %s", tostring(p.name))
                hud.show(string.format("[灭杀员Mod] 已指定 [%s] 为下局灭杀员%s", p.name,
                    lobbyModeConfirmationHint(mapName, "（发车进图自动生效，仍可按 1/2/3 修改）")), 4.5)
            end
            return true
        end
        return false
    end

    return false
end

function M.installLobbyMissionHook()
    if config.lobbyModeSelection == false or config.keepLobbyModePromptAfterMapSelect == false then return end
    local state = S
    _G.DGEX_LOBBY_MISSION_DISPATCH = function()
        if not state.mapLoading and not _G.DGEX_MAP_LOADING and config.lobbyModeSelection ~= false
            and config.keepLobbyModePromptAfterMapSelect ~= false then
            state.lobbyMissionPickedAt = os.clock()
        end
    end
    if _G.DGEX_LOBBY_MISSION_HOOKED or type(RegisterHook) ~= "function" then return end
    local ok = pcall(function()
        RegisterHook("/Game/BP/BP_PlayerController.BP_PlayerController_C:Server_SetMissionInLobby", function()
            if _G.DGEX_LOBBY_MISSION_DISPATCH then _G.DGEX_LOBBY_MISSION_DISPATCH() end
        end)
    end)
    if ok then _G.DGEX_LOBBY_MISSION_HOOKED = true end
end

local function keepLobbyModePromptOpen(now)
    S.lobbyPostSelectWaitMode = true
    S.menuOpenedByMissionUI = false
    S.lobbyPromptClock = now
    if S.menuState == "pickPlayer" then
        M.showPlayerPickPrompt(listSelectablePlayers())
    else
        S.menuState = "mode"
        showPostMapSelectPrompt()
    end
end

function M.tickLobbyModeWatcher()
    if config.lobbyModeSelection == false or S.mapLoading or _G.DGEX_MAP_LOADING then return end
    S.lobbyWatchTick = S.lobbyWatchTick + 1
    if (S.lobbyWatchTick % 15) ~= 1 then return end
    local pc = util.findLocalPC()
    if not isValidObj(pc) then return end
    local mapName = M.getCurrentWorldMapName()
    if M.isMainMenuMapName(mapName) then return end

    local openNow = isMissionSelectUIOpen(pc)
    local now = os.clock()
    local keepPrompt = config.keepLobbyModePromptAfterMapSelect ~= false and M.isLobbyMapName(mapName)
    if keepPrompt then
        -- 启动时若蓝图尚未加载，在大厅有本地 PC 后重试挂接。
        if not _G.DGEX_LOBBY_MISSION_HOOKED then M.installLobbyMissionHook() end
        if S.lobbyMissionPickedAt then
            S.lobbyMissionPickedAt = nil
            if sessionPref.mode == nil and not S.lobbyMissionUiOpen and not openNow then
                keepLobbyModePromptOpen(now)
                util.log("[LobbyMode] 捕获大厅选定地图 (Server_SetMissionInLobby)，激活玩法选择条等待 1/2/3")
            end
        end
    end
    if openNow and not S.lobbyMissionUiOpen then
        S.lobbyMissionUiOpen = true
        S.menuOpenedByMissionUI = true
        if S.menuState ~= "pickPlayer" then
            S.menuState = "mode"
        end
        S.lobbyPromptClock = now
        if S.menuState == "pickPlayer" then
            M.showPlayerPickPrompt(listSelectablePlayers())
        else
            showLobbyModePrompt()
        end
        util.log("[LobbyMode] 检测到任务选择界面打开，已激活玩法选择条 (当前=%s)", M.getSessionModeSummary())
    elseif openNow and S.lobbyMissionUiOpen then
        if (now - (S.lobbyPromptClock or 0.0)) >= 4.2 then
            S.lobbyPromptClock = now
            if S.menuState == "pickPlayer" then
                M.showPlayerPickPrompt(listSelectablePlayers())
            elseif S.menuState == "mode" then
                showLobbyModePrompt()
            end
        end
    elseif (not openNow) and S.lobbyMissionUiOpen then
        S.lobbyMissionUiOpen = false
        if keepPrompt and sessionPref.mode == nil then
            keepLobbyModePromptOpen(now)
            util.log("[LobbyMode] 任务面板已关闭且尚未选定玩法，继续保留大厅玩法选择条等待 1/2/3")
        else
            if S.menuOpenedByMissionUI then
                S.menuState = nil
                S.menuOpenedByMissionUI = false
            end
            util.log("[LobbyMode] 任务选择界面已关闭 (已存玩法=%s)", M.getSessionModeSummary())
        end
    elseif keepPrompt and S.lobbyPostSelectWaitMode and (S.menuState == "mode" or S.menuState == "pickPlayer") then
        if sessionPref.mode ~= nil then
            S.lobbyPostSelectWaitMode = false
        elseif (now - (S.lobbyPromptClock or 0.0)) >= 4.2 then
            keepLobbyModePromptOpen(now)
        end
    elseif not S.lobbyPostSelectWaitMode and not M.isMissionMapName(mapName)
        and (S.menuState == "mode" or S.menuState == "pickPlayer") then
        -- 大厅中手动按 0 打开的菜单超过 15s 自动收起。
        if (now - (S.lobbyPromptClock or 0.0)) >= 15.0 then
            S.menuState = nil
        end
    end
end

return M
