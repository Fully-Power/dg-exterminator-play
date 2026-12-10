-- DGExterminatorPlay :: dualtest.lua
-- 本地双开联机测试辅助模块：
-- 1) 默认完全休眠（未设置环境变量 DGEX_DUAL_ROLE 时零钩子、零定时器、零前台拦截，完全不影响正常玩家）。
-- 2) 双开模式下启用前台窗口焦点防串键保护（防止按一次 P/I/Q/H/G 两个窗口同时响应）。
-- 3) 支持一键/自动 Host 建房（Map_Lobby?bIsLanMatch=1?listen + 关闭 bEnableLobbyReservations）与 Client 直连 127.0.0.1:7777。
-- 4) 提供控制台命令 dgex host [地图] | dgex join [IP:端口] | dgex dualstatus。
local util = require("util")
local config = require("config")

local M = {}

local rawRole = os.getenv("DGEX_DUAL_ROLE")
local ROLE = (type(rawRole) == "string" and #rawRole > 0) and string.upper(rawRole) or nil
local AUTO_CONNECT = (os.getenv("DGEX_DUAL_AUTO") == "1")
local TARGET_MAP = os.getenv("DGEX_DUAL_MAP")
if type(TARGET_MAP) ~= "string" or #TARGET_MAP == 0 then
    TARGET_MAP = "Map_Lobby"
end
local READY_FILE = os.getenv("DGEX_DUAL_READY_FILE")
local TARGET_ADDR = os.getenv("DGEX_DUAL_ADDR")
if type(TARGET_ADDR) ~= "string" or #TARGET_ADDR == 0 then
    TARGET_ADDR = "127.0.0.1:7777"
end

-- UE4SS Key 名 -> UE5 FKey KeyName 映射（供 APlayerController:IsInputKeyDown / WasInputKeyJustPressed 查询）
local UE_FKEY_MAP = {
    LEFT_MOUSE_BUTTON = "LeftMouseButton",
    RIGHT_MOUSE_BUTTON = "RightMouseButton",
    MIDDLE_MOUSE_BUTTON = "MiddleMouseButton",
    SPACE_BAR = "SpaceBar",
    ZERO = "Zero",
    ONE = "One",
    TWO = "Two",
    THREE = "Three",
    FOUR = "Four",
    FIVE = "Five",
    SIX = "Six",
    SEVEN = "Seven",
    EIGHT = "Eight",
    NINE = "Nine",
    F9 = "F9",
}

local D = {
    started = false,
    focusHooked = false,
    hasFocusSignal = false,
    appFocused = true,
    autoHostDone = false,
    autoJoinDone = false,
    readyWritten = false,
    pollTicks = 0,
    lastBlockedLogAt = 0,
}

local function isValidObj(obj)
    if not obj then return false end
    local ok, v = pcall(function() return obj:IsValid() == true end)
    return ok and v
end

local function safeFullName(obj)
    if not isValidObj(obj) then return "nil" end
    local ok, n = pcall(function() return obj:GetFullName() end)
    return ok and tostring(n) or "err"
end

local function toUEKeyName(ue4ssKeyName)
    if type(ue4ssKeyName) ~= "string" then return nil end
    local mapped = UE_FKEY_MAP[ue4ssKeyName]
    if mapped then return mapped end
    -- 单字母键（O/P/L/K/U/I/H/Q/Y/T/G/X 等）与 UE FKey 名称一致
    if #ue4ssKeyName == 1 then
        return string.upper(ue4ssKeyName)
    end
    return ue4ssKeyName
end

local function execConsoleCommand(cmd)
    local pc = util.findLocalPC()
    if not isValidObj(pc) then
        util.log("[DualTest] 找不到本机 PlayerController，无法执行命令: %s", tostring(cmd))
        return false
    end
    local ksl = nil
    pcall(function() ksl = StaticFindObject("/Script/Engine.Default__KismetSystemLibrary") end)
    if not isValidObj(ksl) then
        pcall(function() ksl = require("UEHelpers").GetKismetSystemLibrary() end)
    end
    if not isValidObj(ksl) then
        util.log("[DualTest] 找不到 KismetSystemLibrary，无法执行命令: %s", tostring(cmd))
        return false
    end
    util.log("[DualTest][%s] 执行控制台命令: %s", ROLE or "MANUAL", tostring(cmd))
    local ok, err = pcall(function()
        ksl:ExecuteConsoleCommand(pc, cmd, pc)
    end)
    if not ok then
        util.log("[DualTest] ExecuteConsoleCommand 异常: %s", tostring(err))
        return false
    end
    return true
end

local function disableLobbyReservations(world)
    if not isValidObj(world) then return false end
    local changed = false
    pcall(function()
        local gm = world.AuthorityGameMode
        if not isValidObj(gm) then return end
        local okR, cur = pcall(function() return gm.bEnableLobbyReservations end)
        if okR and cur == true then
            pcall(function() gm.bEnableLobbyReservations = false end)
            pcall(function() gm.MaxLobbyPlayers = 4 end)
            changed = true
            util.log("[DualTest][%s] 已关闭 GameMode.bEnableLobbyReservations -> false (MaxLobbyPlayers=4)", ROLE or "HOST")
        end
    end)
    return changed
end

local function writeReadyMarker(worldName, netDriverName)
    if type(READY_FILE) ~= "string" or #READY_FILE == 0 then return end
    local f = io.open(READY_FILE, "w")
    if f then
        f:write(string.format("READY %s %s\n", tostring(worldName), tostring(netDriverName)))
        f:close()
        util.log("[DualTest][HOST] 已写入就绪标记 -> %s (NetDriver=%s)", READY_FILE, tostring(netDriverName))
    end
end

local function isHostReadyFilePresent()
    if type(READY_FILE) ~= "string" or #READY_FILE == 0 then return false end
    local f = io.open(READY_FILE, "r")
    if f then
        f:close()
        return true
    end
    return false
end

local function installFocusHooks()
    if D.focusHooked then return end
    D.focusHooked = true

    pcall(function()
        RegisterHook("/Script/RaccoonGame.OnlineManagerBase:HandleApplicationStateChange", function(_, bIsFocusedParam)
            local focused = nil
            pcall(function()
                if bIsFocusedParam and type(bIsFocusedParam.get) == "function" then
                    focused = bIsFocusedParam:get() == true
                elseif type(bIsFocusedParam) == "boolean" then
                    focused = bIsFocusedParam
                end
            end)
            if focused ~= nil then
                local prev = D.appFocused
                D.hasFocusSignal = true
                D.appFocused = focused
                if prev ~= focused then
                    util.log("[DualTest][%s] 窗口焦点变化: %s", ROLE or "?", focused and "前台(获得焦点)" or "后台(失去焦点)")
                end
            end
        end)
    end)

    pcall(function()
        RegisterHook("/Script/RaccoonGame.OnlineManagerBase:HandleToForeground", function()
            D.hasFocusSignal = true
            D.appFocused = true
        end)
    end)

    pcall(function()
        RegisterHook("/Script/RaccoonGame.OnlineManagerBase:HandleReactivated", function()
            D.hasFocusSignal = true
            D.appFocused = true
        end)
    end)
end

function M.isEnabled()
    return ROLE ~= nil
end

function M.getRole()
    return ROLE
end

--- 双开模式前台焦点防串键检查：正常单开始终返回 true
function M.shouldHandleKey(ue4ssKeyName, actionName)
    if _G.DGEX_MAP_LOADING then return false end
    if not ROLE then return true end

    -- 第 1 层：如果引擎已明确报告本窗口在后台，直接拦截
    if D.hasFocusSignal and D.appFocused == false then
        local now = os.clock()
        if now - D.lastBlockedLogAt >= 0.8 then
            D.lastBlockedLogAt = now
            util.log("[DualTest][%s] 忽略非前台窗口按键: %s (%s) [FocusHook=false]", ROLE, tostring(ue4ssKeyName), tostring(actionName))
        end
        return false
    end

    -- 第 2 层：Slate 可能先接收轮盘左键，导致 PC 查不到按键状态。
    if actionName == "attackMouse" and D.appFocused ~= false and config.nativeEmoteWheelLeftClick ~= false then
        local ok, wheelOpen = pcall(function() return require("emotewheel").isWheelOpen() end)
        if ok and wheelOpen == true then return true end
    end

    -- 利用 APlayerController 原生硬件输入状态（Windows 仅向当前聚焦窗口投递 WM_KEYDOWN / WM_LBUTTONDOWN）。
    local ueKey = toUEKeyName(ue4ssKeyName)
    local pc = util.findLocalPC()
    if ueKey and isValidObj(pc) then
        local keyStruct = { KeyName = FName(ueKey) }
        local okDown, isDown = pcall(function() return pc:IsInputKeyDown(keyStruct) == true end)
        local okJust, justPressed = pcall(function() return pc:WasInputKeyJustPressed(keyStruct) == true end)
        if okDown or okJust then
            if isDown or justPressed then
                return true
            end
            -- 焦点信号已知为前台且按键可能极短点击已抬起：允许；否则判定为非前台窗口串键并拦截
            if D.hasFocusSignal and D.appFocused == true then
                return true
            end
            -- 房主的 Slate 界面可能先接收数字键，导致 PC 查不到按键状态。
            if config.keepLobbyModePromptAfterMapSelect ~= false and D.appFocused ~= false
                and ROLE == "HOST" and ue4ssKeyName ~= "LEFT_MOUSE_BUTTON"
                and (actionName == "modeMenu" or tostring(actionName):match("^num[1-8]$") ~= nil) then
                local okCur, showCur = pcall(function() return pc.bShowMouseCursor == true end)
                if okCur and showCur then return true end
            end
            local now = os.clock()
            if now - D.lastBlockedLogAt >= 0.8 then
                D.lastBlockedLogAt = now
                util.log("[DualTest][%s] 忽略非前台窗口按键: %s (%s) [PC输入未按下]", ROLE, tostring(ue4ssKeyName), tostring(actionName))
            end
            return false
        end
    end

    return D.appFocused ~= false
end

--- 房主一键开本机局域网 Listen Server（默认 Map_Lobby）
function M.cmdHost(mapName)
    local m = (type(mapName) == "string" and #mapName > 0) and mapName or TARGET_MAP
    D.readyWritten = false
    local cmd = string.format("open %s?bIsLanMatch=1?listen", m)
    if execConsoleCommand(cmd) then
        util.notify(string.format("[双开测试] 房主正在开启局域网房间: %s (UDP 7777)", m))
    end
end

--- 客机一键 IP 直连（默认 127.0.0.1:7777）
function M.cmdJoin(addr)
    local target = (type(addr) == "string" and #addr > 0) and addr or TARGET_ADDR
    local cmd = "open " .. target
    if execConsoleCommand(cmd) then
        util.notify(string.format("[双开测试] 客机正在直连: %s", target))
    end
end

--- 打印当前双开/联机诊断信息
function M.cmdStatus()
    local pc = util.findLocalPC()
    local world = nil
    if isValidObj(pc) then
        pcall(function() world = pc:GetWorld() end)
    end
    local wName = safeFullName(world)
    local ndName = "nil"
    local gmName = "nil"
    local gmRes = "n/a"
    local psCount = -1
    local racCount = 0
    if isValidObj(world) then
        pcall(function() ndName = safeFullName(world.NetDriver) end)
        pcall(function()
            local gm = world.AuthorityGameMode
            if isValidObj(gm) then
                gmName = safeFullName(gm)
                local okR, v = pcall(function() return gm.bEnableLobbyReservations end)
                if okR then gmRes = tostring(v) end
            end
        end)
        pcall(function()
            local gs = world.GameState
            if isValidObj(gs) and gs.PlayerArray then
                psCount = #gs.PlayerArray
            end
        end)
        pcall(function()
            local racs = FindAllOf("BP_Raccoon_C")
            if racs then
                for i = 1, #racs do
                    if isValidObj(racs[i]) and not string.find(safeFullName(racs[i]), "Default__", 1, true) then
                        racCount = racCount + 1
                    end
                end
            end
        end)
    end
    util.log("[DualTest][STATUS] Role=%s Auto=%s FocusHook=%s Focused=%s | World=%s | NetDriver=%s | GM=%s(res=%s) | Players=%d | Raccoons=%d",
        tostring(ROLE or "OFF"), tostring(AUTO_CONNECT), tostring(D.hasFocusSignal), tostring(D.appFocused),
        wName, ndName, gmName, gmRes, psCount, racCount)
end

function M.onMapLoaded()
    if not ROLE then return end
    if ROLE == "HOST" then
        local pc = util.findLocalPC()
        if isValidObj(pc) then
            local world = nil
            pcall(function() world = pc:GetWorld() end)
            if isValidObj(world) then
                disableLobbyReservations(world)
            end
        end
    end
end

local function pollDualAuto()
    if not ROLE then return true end
    D.pollTicks = D.pollTicks + 1
    if _G.DGEX_MAP_LOADING then return false end

    local pc = util.findLocalPC()
    if not isValidObj(pc) then return false end
    local world = nil
    pcall(function() world = pc:GetWorld() end)
    if not isValidObj(world) then return false end

    local wName = safeFullName(world)
    local isMainMenu = string.find(wName, "MainMenu", 1, true) ~= nil

    if ROLE == "HOST" then
        disableLobbyReservations(world)

        if AUTO_CONNECT and not D.autoHostDone and isMainMenu and D.pollTicks >= 2 then
            D.autoHostDone = true
            M.cmdHost(TARGET_MAP)
            return false
        end

        if not isMainMenu and not D.readyWritten then
            local ndName = "nil"
            pcall(function() ndName = safeFullName(world.NetDriver) end)
            if ndName ~= "nil" and ndName ~= "invalid" then
                D.readyWritten = true
                writeReadyMarker(wName, ndName)
                util.notify(string.format("[双开测试-房主] 已就绪（%s），等待客机直连 127.0.0.1:7777", TARGET_MAP))
            end
        end
    elseif ROLE == "CLIENT" then
        if AUTO_CONNECT and not D.autoJoinDone and isMainMenu and D.pollTicks >= 2 and isHostReadyFilePresent() then
            D.autoJoinDone = true
            M.cmdJoin(TARGET_ADDR)
            return false
        end
    end

    -- 自动直连完成且已不在 MainMenu 后，Host 保留低频看护（切图时重关预约），Client 可在稳定后停止轮询
    if ROLE == "CLIENT" and D.autoJoinDone and not isMainMenu and D.pollTicks >= 20 then
        return true
    end
    return false
end

local function bindDualReconnectHotkey()
    if not ROLE then return end
    local okKey, keyVal = pcall(function() return Key.F9 end)
    if not okKey or type(keyVal) ~= "number" then return end
    local already = false
    pcall(function() already = IsKeyBindRegistered(keyVal) == true end)
    if already then return end

    pcall(function()
        RegisterKeyBind(keyVal, function()
            ExecuteInGameThread(function()
                if not M.shouldHandleKey("F9", "dualReconnect") then return end
                if ROLE == "HOST" then
                    M.cmdHost(TARGET_MAP)
                elseif ROLE == "CLIENT" then
                    M.cmdJoin(TARGET_ADDR)
                end
            end)
        end)
        util.log("[DualTest][%s] 已绑定快捷重连键 F9（房主重建房 / 客机直连 %s）", ROLE, TARGET_ADDR)
    end)
end

function M.start()
    if not ROLE or D.started then return end
    D.started = true
    installFocusHooks()
    bindDualReconnectHotkey()
    util.log("[DualTest] 本地双开测试模式已激活 | Role=%s | Auto=%s | Map=%s | Addr=%s",
        ROLE, tostring(AUTO_CONNECT), TARGET_MAP, TARGET_ADDR)

    local function poll()
        local ok, stop = pcall(pollDualAuto)
        if not ok then
            util.log("[DualTest] 轮询异常: %s", tostring(stop))
            return false
        end
        return stop == true
    end

    if type(LoopInGameThreadWithDelay) == "function" then
        local ok = pcall(LoopInGameThreadWithDelay, 1500, poll)
        if ok then return end
    end
    if type(ExecuteInGameThreadWithDelay) == "function" then
        local function delayedPoll()
            if not poll() then ExecuteInGameThreadWithDelay(1500, delayedPoll) end
        end
        local ok, err = pcall(ExecuteInGameThreadWithDelay, 1500, delayedPoll)
        if not ok then util.log("[DualTest] 安排轮询失败: %s", tostring(err)) end
    else
        util.log("[DualTest] 游戏线程延时 API 不可用，未安排自动轮询")
    end
end

return M
