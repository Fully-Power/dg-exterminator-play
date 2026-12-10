-- DGExterminatorPlay :: main.lua
-- 独立插件入口：游戏线程定时器、热键和控制台命令。
local util = require("util")
local config = require("config")
local bossfight = require("bossfight")
local puppet = require("puppet")
local client = require("client")
local netbridge = require("netbridge")
local dualtest = require("dualtest")
local emotewheel = require("emotewheel")
local hints = require("hints")
local compatcheck = require("compatcheck")
local telemetry = require("telemetry")
local huntfeel = require("huntfeel")
local tactical = require("tactical")
local balance = require("balance")

local START_DELAY_MS = 2500

local BINDINGS = {
    { keyName = config.keys.cyclePlayer, action = "cyclePlayer", label = "O  切换目标玩家（房主/队友）" },
    { keyName = config.keys.toggle,      action = "toggle",      label = "P  一键附身/退出灭杀员" },
    { keyName = config.keys.cycleExterm, action = "cycleExterm", label = "L  切换目标灭杀员" },
    { keyName = config.keys.dumpInfo,    action = "dumpInfo",    label = "K  扫描灭杀员函数写入日志" },
    { keyName = config.keys.stopAll,     action = "stopAll",     label = "U  紧急恢复全部原状" },
    { keyName = config.keys.attack,      action = "attack",      label = "I  灭杀员抓捕/攻击最近浣熊" },
    { keyName = config.keys.attackMouse or "LEFT_MOUSE_BUTTON", action = "attackMouse", label = "鼠标左键  灭杀员抓捕/攻击最近浣熊" },
    { keyName = config.keys.kick,        action = "kick",        label = "H  灭杀员踢击/踢障碍" },
    { keyName = config.keys.pickUp,      action = "pickUp",      label = "Q  灭杀员捡起附近物品" },
    { keyName = config.keys.throwItem,   action = "throwItem",   label = "Y  灭杀员扔出手里物品" },
    { keyName = config.keys.flashlight,  action = "flashlight",  label = "T  开关灭杀员手电筒" },
    { keyName = config.keys.rage,        action = "rage",        label = "G  灭杀员暴怒吼叫" },
    { keyName = config.keys.placeTrap or "C", action = "placeTrap", label = (config.keys.placeTrap or "C") .. "  灭杀员现场布设捕鼠夹" },
    { keyName = config.keys.emoteMenu or "X",   action = "emoteMenu", label = "X  打开灭杀员动作菜单(再按1-8)" },
    { keyName = config.keys.modeMenu or "ZERO", action = "modeMenu",  label = "0  房主打开玩法选择菜单(大厅/局内)" },
    { keyName = config.keys.helpHint or "F1",   action = "helpHint",  label = "F1 显示/隐藏灭杀员键位速查卡" },
    { keyName = "ONE",   action = "num1", label = "1  菜单/动作选项1" },
    { keyName = "TWO",   action = "num2", label = "2  菜单/动作选项2" },
    { keyName = "THREE", action = "num3", label = "3  菜单/动作选项3" },
    { keyName = "FOUR",  action = "num4", label = "4  菜单/动作选项4" },
    { keyName = "FIVE",  action = "num5", label = "5  菜单/动作选项5" },
    { keyName = "SIX",   action = "num6", label = "6  菜单/动作选项6" },
    { keyName = "SEVEN", action = "num7", label = "7  菜单/动作选项7" },
    { keyName = "EIGHT", action = "num8", label = "8  菜单/动作选项8" },
}

if config.preMatchWait and config.preMatchWait.enabled ~= false then
    BINDINGS[#BINDINGS + 1] = {
        keyName = config.keys.previewNextCam or "SPACE_BAR",
        action = "previewNextCam",
        label = "空格 灭杀员等待期切换巡礼镜头或战术点",
    }
end

local function runLocalOrClientSkill(action)
    if _G.DGEX_MAP_LOADING then return end
    if client.isActive() then
        client.triggerSkill(action)
    elseif puppet.isLocalExterminator() then
        if action == "attack" then
            puppet.skillAttack()
        elseif action == "kick" then
            puppet.skillKick()
        elseif action == "pickUp" then
            puppet.skillPickUp()
        elseif action == "throwItem" then
            puppet.skillThrow()
        elseif action == "flashlight" then
            puppet.skillFlashlight()
        elseif action == "rage" then
            puppet.skillRage()
        elseif action == "placeTrap" then
            puppet.skillPlaceTrap()
        end
    end
end

local function isMouseCursorShown()
    local shown = false
    pcall(function()
        local pc = util.findLocalPC()
        if pc and pc:IsValid() then
            shown = pc.bShowMouseCursor == true
        end
    end)
    return shown
end

local function handleAction(action)
    if _G.DGEX_MAP_LOADING then return end
    if action == "cyclePlayer" then
        puppet.cyclePlayer()
    elseif action == "toggle" then
        puppet.toggleControl()
    elseif action == "cycleExterm" then
        puppet.cycleExterminator()
    elseif action == "stopAll" then
        if config.lockCameraCenter ~= false and (client.isActive() or client.isPreWaitActive()) then
            util.log("[Main] 客机灭杀员期间忽略 U 键 stopAll，防止误恢复浣熊左键映射")
            return
        end
        puppet.detach(false)
    elseif action == "dumpInfo" then
        puppet.dumpExterminatorInfo()
    elseif action == "attackMouse" then
        if emotewheel.handleLeftClick() then return end
        if not isMouseCursorShown() then
            runLocalOrClientSkill("attack")
        end
    elseif action == "emoteMenu" then
        if client.isActive() then
            client.toggleEmoteMenu()
        elseif puppet.isLocalExterminator() then
            puppet.toggleEmoteMenu()
        end
    elseif action == "modeMenu" then
        puppet.openModeMenu()
    elseif action == "previewNextCam" then
        if client.isPreWaitActive() then
            client.previewNextCam()
        elseif puppet.isPreWaitLocalActive() then
            puppet.previewNextCam()
        end
    elseif action == "helpHint" then
        if config.contextualHints == false then return end
        local isEx = client.isActive() or client.isPreWaitActive()
            or puppet.isLocalExterminator() or puppet.isPreWaitLocalActive()
        hints.toggleKeyCard(isEx)
    elseif string.sub(action, 1, 3) == "num" then
        local n = tonumber(string.sub(action, 4))
        if n then
            if not client.handleNumberKey(n) then
                puppet.handleNumberKey(n)
            end
        end
    elseif action == "attack"
        or action == "kick"
        or action == "pickUp"
        or action == "throwItem"
        or action == "flashlight"
        or action == "rage"
        or action == "placeTrap" then
        runLocalOrClientSkill(action)
    end
end

local function bindAll()
    for _, b in ipairs(BINDINGS) do
        local okKey, keyVal = pcall(function()
            return Key[b.keyName] or (b.keyName == "SPACE_BAR" and Key.SPACE)
        end)
        if not okKey or type(keyVal) ~= "number" then
            util.log("键位 %s (%s) 在 Key 表中不存在，可用控制台命令 dgex 替代", b.keyName, b.label)
        else
            local already = false
            pcall(function() already = IsKeyBindRegistered(keyVal) == true end)
            if already then
                util.log("%s 已注册过，跳过", b.label)
            else
                local gtRunner = function()
                    if not dualtest.shouldHandleKey(b.keyName, b.action) then return end
                    local okRun, errRun = pcall(handleAction, b.action)
                    if not okRun then
                        util.log("%s 执行异常: %s", b.label, tostring(errRun))
                    end
                end
                local okBind, err = pcall(function()
                    RegisterKeyBind(keyVal, function()
                        ExecuteInGameThread(gtRunner)
                    end)
                end)
                if not okBind then
                    util.log("注册 %s 失败: %s", b.label, tostring(err))
                else
                    util.log("已绑定 %s -> %s (%d)", b.label, b.keyName, keyVal)
                end
            end
        end
    end
end

local function registerConsoleCommands()
    if type(RegisterConsoleCommandGlobalHandler) ~= "function" then
        util.log("控制台命令 API 不可用，跳过注册")
        return
    end

    pcall(function()
        RegisterConsoleCommandGlobalHandler("dgex", function(fullCmd, params)
            local tokens = {}
            if type(params) == "table" and #params > 0 then
                for i = 1, #params do
                    tokens[#tokens + 1] = tostring(params[i])
                end
            else
                for tok in string.gmatch(tostring(fullCmd or ""), "%S+") do
                    tokens[#tokens + 1] = tok
                end
                if tokens[1] and string.lower(tokens[1]) == "dgex" then
                    table.remove(tokens, 1)
                end
            end
            local cmd = tokens[1]
            if cmd == "list" then
                ExecuteInGameThread(function() pcall(puppet.listPlayersToLog) end)
            elseif cmd == "next" then
                ExecuteInGameThread(function() pcall(puppet.cyclePlayer) end)
            elseif cmd == "toggle" then
                ExecuteInGameThread(function() pcall(puppet.toggleControl) end)
            elseif cmd == "random" then
                ExecuteInGameThread(function() pcall(puppet.randomTakeover) end)
            elseif cmd == "exterm" then
                ExecuteInGameThread(function() pcall(puppet.cycleExterminator) end)
            elseif cmd == "stop" then
                ExecuteInGameThread(function() pcall(puppet.detach, false) end)
            elseif cmd == "dump" then
                ExecuteInGameThread(function() pcall(puppet.dumpExterminatorInfo) end)
            elseif cmd == "boss" then
                ExecuteInGameThread(function() pcall(bossfight.logStatus) end)
            elseif cmd == "bossmap" then
                local target = tokens[2]
                ExecuteInGameThread(function() pcall(puppet.launchBossMapFromLobby, target) end)
            elseif cmd == "gates" then
                ExecuteInGameThread(function() pcall(puppet.probeMapGates) end)
            elseif cmd == "stats" then
                ExecuteInGameThread(function() pcall(telemetry.logStatus) end)
            elseif cmd == "huntfeel" then
                ExecuteInGameThread(function() pcall(huntfeel.logStatus) end)
            elseif cmd == "tactical" then
                ExecuteInGameThread(function() pcall(tactical.logStatus) end)
            elseif cmd == "balance" then
                ExecuteInGameThread(function() pcall(balance.logStatus) end)
            elseif cmd == "compat" then
                ExecuteInGameThread(function()
                    local ok, err = pcall(function()
                        if config.compatCheck and config.compatCheck.enabled == false then
                            util.log("[CompatCheck] 兼容性自检已关闭")
                            return
                        end
                        local scope = puppet.getCompatCheckScope()
                        if not scope then
                            util.log("[CompatCheck] 请在大厅或任务地图就绪后重试")
                            return
                        end
                        if scope ~= "all" then
                            util.log("[CompatCheck] 当前检查通用接口，普通任务地图的灭杀员类加载后可执行完整检查")
                        end
                        compatcheck.run(scope, true)
                    end)
                    if not ok then util.log("[CompatCheck] 控制台检查异常: %s", tostring(err)) end
                end)
            elseif cmd == "mode" then
                ExecuteInGameThread(function() pcall(puppet.toggleMode) end)
            elseif cmd == "attack" then
                ExecuteInGameThread(function() pcall(runLocalOrClientSkill, "attack") end)
            elseif cmd == "kick" then
                ExecuteInGameThread(function() pcall(runLocalOrClientSkill, "kick") end)
            elseif cmd == "pickup" then
                ExecuteInGameThread(function() pcall(runLocalOrClientSkill, "pickUp") end)
            elseif cmd == "throw" then
                ExecuteInGameThread(function() pcall(runLocalOrClientSkill, "throwItem") end)
            elseif cmd == "light" then
                ExecuteInGameThread(function() pcall(runLocalOrClientSkill, "flashlight") end)
            elseif cmd == "rage" then
                ExecuteInGameThread(function() pcall(runLocalOrClientSkill, "rage") end)
            elseif cmd == "trap" then
                ExecuteInGameThread(function() pcall(runLocalOrClientSkill, "placeTrap") end)
            elseif cmd == "emote" then
                local idx = tonumber(tokens[2])
                if idx and idx >= 1 and idx <= 8 then
                    ExecuteInGameThread(function()
                        if client.isActive() then
                            pcall(client.triggerSkill, "emote" .. tostring(idx))
                        elseif puppet.isLocalExterminator() then
                            pcall(puppet.skillEmote, idx)
                        end
                    end)
                else
                    ExecuteInGameThread(function() pcall(handleAction, "emoteMenu") end)
                end
            elseif cmd == "wheelclick" then
                ExecuteInGameThread(function() pcall(emotewheel.handleLeftClick) end)
            elseif cmd == "host" then
                local mapArg = tokens[2]
                ExecuteInGameThread(function() pcall(dualtest.cmdHost, mapArg) end)
            elseif cmd == "join" then
                local addrArg = tokens[2]
                ExecuteInGameThread(function() pcall(dualtest.cmdJoin, addrArg) end)
            elseif cmd == "dualstatus" then
                ExecuteInGameThread(function() pcall(dualtest.cmdStatus) end)
            elseif cmd == "help" then
                util.log("战术技能命令 dgex trap（布设捕鼠夹） | dgex tactical（查看布夹状态） | dgex balance（查看多人局平衡档位）")
                if config.lobbyBossShortcut ~= false then
                    util.log("房主大厅直通：dgex bossmap <1|2|hideout_02|hideout_1b>")
                end
                ExecuteInGameThread(function() pcall(handleAction, "helpHint") end)
            elseif cmd == "nextcam" then
                ExecuteInGameThread(function() pcall(handleAction, "previewNextCam") end)
            elseif cmd == "cam" then
                local arg = tokens[2]
                ExecuteInGameThread(function()
                    if client.isPreWaitActive() then
                        pcall(client.previewSelectMode, arg)
                    elseif puppet.isPreWaitLocalActive() then
                        pcall(puppet.previewSelectMode, arg)
                    else
                        util.log("[PreviewCam] cam 仅在灭杀员备战期间可用")
                    end
                end)
            elseif cmd == "waitstatus" then
                ExecuteInGameThread(function()
                    util.log("[PreWait] host %s", puppet.getPreWaitStatus())
                    util.log("[PreWait] client %s", client.getPreWaitStatus())
                end)
            elseif cmd == "menu" then
                ExecuteInGameThread(function() pcall(handleAction, "modeMenu") end)
            elseif cmd == "num" then
                local n = tonumber(tokens[2])
                if n and n >= 1 and n <= 8 then
                    ExecuteInGameThread(function() pcall(handleAction, "num" .. tostring(n)) end)
                end
            elseif cmd == "setmode" then
                local mArg = tokens[2]
                local pArg = tokens[3]
                ExecuteInGameThread(function() pcall(puppet.setSessionMode, mArg, pArg) end)
            elseif cmd == "reload" then
                util.log("请在游戏内直接按 Ctrl+R 重载全部 Mod（避免在脚本回调内自重载触发 UE4SS 崩溃）")
            else
                util.log("用法: dgex list | next | toggle | random | exterm | stop | dump | gates | boss | bossmap <1|2|hideout_02|hideout_1b> | stats | huntfeel | tactical | balance | compat | mode | attack | kick | pickup | throw | light | rage | trap | emote [1-8] | wheelclick | help | nextcam | cam <tour|cage|burrow|van|pause> | waitstatus | setmode <random|normal|pick|clear> [名] | host [地图] | join [IP] | dualstatus")
            end
            return true
        end)
    end)
end

local started = false

local function startRuntime()
    if started or _G.DGEX_RUNTIME_STARTED then
        netbridge.installHostHook(puppet.handleRemoteSkill)
        puppet.installTravelHook()
        return
    end
    started = true
    _G.DGEX_RUNTIME_STARTED = true
    _G.DGEX_MAP_LOADING = false
    netbridge.installHostHook(puppet.handleRemoteSkill)
    puppet.installTravelHook()
    pcall(function() require("inputblock").repair() end)
    pcall(dualtest.start)

    if type(RegisterLoadMapPreHook) == "function" then
        pcall(function()
            RegisterLoadMapPreHook(function()
                pcall(puppet.onMapLoading)
            end)
        end)
    end
    if type(RegisterLoadMapPostHook) == "function" then
        pcall(function()
            RegisterLoadMapPostHook(function()
                pcall(puppet.onMapLoaded)
                pcall(dualtest.onMapLoaded)
            end)
        end)
    end

    local function onGameThreadTick()
        if puppet.shouldTick() then
            local ok, err = pcall(puppet.tick)
            if not ok then
                util.log("同步循环异常: %s", tostring(err))
            end
        elseif puppet.isWaitingSeamlessResume() then
            pcall(puppet.pollSeamlessTravelResume)
        end
        return false
    end

    if type(LoopInGameThreadWithDelay) == "function" then
        local okLoop, errLoop = pcall(LoopInGameThreadWithDelay, config.syncIntervalMs, onGameThreadTick)
        if okLoop then
            util.log("DGExterminatorPlay 运行时就绪（GameThread 同步间隔 %dms，零跨线程竞态）", config.syncIntervalMs)
            return
        end
        util.log("警告：LoopInGameThreadWithDelay 调用失败 (%s)", tostring(errLoop))
    end

    if type(ExecuteInGameThreadWithDelay) == "function" then
        local function delayedTick()
            onGameThreadTick()
            ExecuteInGameThreadWithDelay(config.syncIntervalMs, delayedTick)
        end
        ExecuteInGameThreadWithDelay(config.syncIntervalMs, delayedTick)
        util.log("DGExterminatorPlay 运行时就绪（GameThread 延时同步间隔 %dms）", config.syncIntervalMs)
    else
        util.log("警告：游戏线程定时器不可用，无法启动同步循环")
    end
end

if not _G.DGEX_START_SCHEDULED then
    _G.DGEX_START_SCHEDULED = true
    local function startRunner()
        local compatOk, compatErr = pcall(function()
            if (not config.compatCheck or config.compatCheck.enabled ~= false)
                and puppet.getCompatCheckScope() then
                compatcheck.run("always", false)
            end
        end)
        if not compatOk then util.log("[CompatCheck] 启动检查异常: %s", tostring(compatErr)) end

        local ok, err = pcall(startRuntime)
        if not ok then util.log("启动运行时失败: %s", tostring(err)) end
    end
    local scheduledGT = false
    if type(ExecuteInGameThreadWithDelay) == "function" then
        local okSched = pcall(function()
            ExecuteInGameThreadWithDelay(START_DELAY_MS, startRunner)
        end)
        if okSched then
            scheduledGT = true
        end
    end
    if not scheduledGT then
        if type(LoopInGameThreadWithDelay) == "function" then
            local ok = pcall(LoopInGameThreadWithDelay, START_DELAY_MS, function()
                startRunner()
                return true
            end)
            if not ok then ExecuteInGameThread(startRunner) end
        else
            ExecuteInGameThread(startRunner)
        end
    end
end

bindAll()
registerConsoleCommands()

util.log("==== DGExterminatorPlay v%s (proto=%d) 已加载 ====", config.version, netbridge.PROTO)
for _, b in ipairs(BINDINGS) do
    util.log("  %s", b.label)
end
util.log("  控制台命令: dgex list | next | toggle | random | exterm | stop | dump | gates | boss | stats | huntfeel | tactical | balance | compat | mode | attack | kick | pickup | throw | light | rage | trap | emote [1-8] | nextcam | cam <tour|cage|burrow|van|pause> | waitstatus | host | join | dualstatus")
