-- DGExterminatorPlay :: coopscale.lua
-- 多人合作人数动态缩放：当有 1 名玩家接管灭杀员时，在安全范围内将
-- N 人协作机关/任务/交互物品的“所需浣熊人数”由 N 降为 N - 1，避免少一人无法完成。
local util = require("util")
local config = require("config")
local telemetry = require("telemetry")

local M = {}

local CS = {
    saved = {},      -- key ("objFull.propName") -> { obj, prop, orig }
    savedGS = {},    -- gsFull -> { gs, origNum, origDebugForce, origDebug4POff }
    diagLogged = {}, -- clsName -> true
    propCache = {},  -- clsName -> { propName, ... } (每个类只做一次反射，零卡顿)
    dynClasses = {},
    missionForcedCount = nil,
    prunedEscapeWidgets = {},
    escapeHudPrunedLogged = false,
    soloSelfRescueLeft = nil,
    soloRescueActive = false,
    matchEndTriggered = false,
    matchEndType = nil,       -- "win" | "lose"
    matchEndClock = nil,
    matchEndFallbackDone = false,
    psPropsLogged = false,
    allEscapedSince = nil,
    partialEscapedSince = nil,
    allCapturedSince = nil,
    lastMatchDiagKey = nil,
}

local TARGET_CLASSES = {
    "BP_PhysicsItem_CoOp_C",
    "BP_TaskOverlapActor_C",
    "BP_MissionStateVolume_C",
    "BP_InteractHere_C",
    "BP_InteractibleMesh_C",
    "BP_InteractableActor_C",
    "BP_GameState_C",
    "BP_GameMode_C",
    "BP_Van_C",
    "BP_GarageVan_C",
    "BP_BarnDoors_C",
    "BP_BarnLockedDoor_C",
    "BP_SecurityWingDoors_C",
    "BP_SecurityWingDoors_OneDoor_C",
    "BP_VaultDoor_C",
    "BP_HideoutDoors_C",
    "BP_OneWayDoorInteract_C",
    "BP_OneWayDoorInteract_DoubleDoor_C",
    "BP_OneWayDoorRegularDoorInteract_C",
}

-- 门/交互类使用更宽的字段名匹配（GameState/GameMode 仍用严格匹配）
local STRICT_CLASSES = { BP_GameState_C = true, BP_GameMode_C = true }
local BROAD_KWS = {
    "player", "raccoon", "coop", "co_op", "required", "require", "needed", "need",
    "num", "count", "amount", "min", "people", "user", "member", "simultaneous",
}

local POSITIVE_KWS = {
    "player", "raccoon", "coop", "required", "needed",
    "simultaneous", "minnum", "numreq", "escape", "carry",
}

local NEGATIVE_KWS = {
    "score", "money", "cash", "xp", "quota", "time", "sec", "ms",
    "index", "id", "seed", "hat", "skin", "color", "mesh", "slot",
    "health", "hp", "damage", "stun", "level", "diff", "wave", "phase",
    "round", "maxplayer", "maxlobby", "lobby", "cap", "points", "reward", "trash", "loot",
    "item", "ammo", "charge", "sound", "audio", "voice", "fps", "ping",
    "tick", "frame", "currentcount",
}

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

local function containsAny(lo, list)
    for _, kw in ipairs(list) do
        if lo:find(kw, 1, true) then return true end
    end
    return false
end

local function classNameOf(obj)
    local ok, n = pcall(function() return obj:GetClass():GetFName():ToString() end)
    return ok and n or nil
end

local IGNORED_DYN_CLASSES = {
    BP_VaultKeyDoor_C = true, -- RequiredCount / RequiredKeyholes 是 Boss 钥匙数量
    BP_PhysicsItem_C = true,
    BP_PhysicsItem_Roomba_C = true,
    BP_InteractionPrompt_C = true,
    BP_TestItem_C = true,
    BP_Raccoon_C = true,
    BP_Exterminator_C = true,
}

--- 自适应发现：从各浣熊当前正在看/交互的协作物体引用中，找出未知的多人机关类（跳过高频普通物理道具防卡顿），返回新发现的类列表
local function discoverFromRaccoons()
    local newlyFound = {}
    pcall(function()
        local list = FindAllOf(config.raccoonClass)
        if not list then return end
        local refFields = CS.raccoonRefFields
        for _, r in pairs(list) do
            if isValidObj(r) then
                if not refFields then
                    refFields = {}
                    pcall(function()
                        r:GetClass():ForEachProperty(function(prop)
                            local pn, pc = nil, nil
                            pcall(function() pn = util.shortName(prop:GetFullName()) end)
                            pcall(function() pc = prop:GetClass():GetFName():ToString() end)
                            if pn and pc == "ObjectProperty" then
                                local lo = string.lower(pn)
                                if lo:find("interact", 1, true) or lo:find("coop", 1, true) or lo:find("focus", 1, true) then
                                    refFields[#refFields + 1] = pn
                                end
                            end
                        end)
                    end)
                    CS.raccoonRefFields = refFields
                end
                for _, pn in ipairs(refFields) do
                    local okV, obj = pcall(function() return r[pn] end)
                    if okV and isValidObj(obj) then
                        local cn = classNameOf(obj)
                        if cn and cn:sub(1, 3) == "BP_" and not IGNORED_DYN_CLASSES[cn] and not CS.dynClasses[cn] then
                            local isListed = false
                            for _, c in ipairs(TARGET_CLASSES) do if c == cn then isListed = true break end end
                            if not isListed then
                                CS.dynClasses[cn] = true
                                newlyFound[#newlyFound + 1] = cn
                                util.log("[CoOpScale] 从浣熊字段 %s 发现协作物体类 %s，已加入缩放扫描", pn, cn)
                            end
                        end
                    end
                end
            end
        end
    end)
    return newlyFound
end

local function walkClassChain(obj, fn)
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

local function getCandidateProps(clsName, obj, strict)
    local cached = CS.propCache[clsName]
    if cached ~= nil then return cached end
    local props = {}
    local seen = {}
    walkClassChain(obj, function(cls)
        pcall(function()
            cls:ForEachProperty(function(prop)
                local pn, pc = nil, nil
                pcall(function() pn = util.shortName(prop:GetFullName()) end)
                pcall(function() pc = prop:GetClass():GetFName():ToString() end)
                if not pn or seen[pn] then return end
                if pc ~= "IntProperty" and pc ~= "ByteProperty" and pc ~= "Int64Property" then return end
                local lo = string.lower(pn)
                local nameOk = strict and containsAny(lo, POSITIVE_KWS) or containsAny(lo, BROAD_KWS)
                if nameOk and not containsAny(lo, NEGATIVE_KWS) then
                    seen[pn] = true
                    props[#props + 1] = pn
                end
            end)
        end)
    end)
    CS.propCache[clsName] = props
    return props
end

local function scanClassList(classes, totalPlayers, activeRaccoons)
    local adjustedNow = 0
    for _, clsName in ipairs(classes) do
        local strict = STRICT_CLASSES[clsName] == true
        pcall(function()
            local list = FindAllOf(clsName)
            if not list then return end
            for _, obj in pairs(list) do
                if isValidObj(obj) then
                    local objFull = fullNameOf(obj) or ""
                    if objFull ~= "" and not objFull:find("Default__", 1, true)
                        and classNameOf(obj) ~= "BP_VaultKeyDoor_C" then
                        local props = getCandidateProps(clsName, obj, strict)
                        for _, pn in ipairs(props) do
                            local okV, val = pcall(function() return obj[pn] end)
                            if okV and type(val) == "number" and val == totalPlayers then
                                local k = objFull .. "." .. pn
                                if not CS.saved[k] then
                                    CS.saved[k] = { obj = obj, prop = pn, orig = val }
                                end
                                local okW = pcall(function() obj[pn] = activeRaccoons end)
                                if okW then
                                    adjustedNow = adjustedNow + 1
                                    util.log("[CoOpScale] 调整 %s.%s: %d -> %d (总人数=%d, 浣熊=%d)",
                                        util.shortName(objFull), pn, val, activeRaccoons, totalPlayers, activeRaccoons)
                                end
                            end
                        end
                    end
                end
            end
        end)
    end
    return adjustedNow
end

local function saveAndWriteProp(obj, objFull, propName, newVal)
    local okCur, curVal = pcall(function() return obj[propName] end)
    if not okCur or curVal == nil then return false end
    if curVal == newVal then return false end
    local k = objFull .. "." .. propName
    if not CS.saved[k] then
        CS.saved[k] = { obj = obj, prop = propName, orig = curVal }
    end
    local okW = pcall(function() obj[propName] = newVal end)
    return okW
end

--- 精确缩放所有 BP_InteractableActor_C（含 BP_BarnDoors_C、仓库/金库/安保多人门等）的原生协作人数字段（零反射，耗时 <0.05ms）
local function scaleCoOpInteractables(totalPlayers, activeRaccoons)
    local adjusted = 0
    pcall(function()
        local list = FindAllOf("BP_InteractableActor_C")
        if not list then return end
        for _, obj in pairs(list) do
            if isValidObj(obj) then
                local objFull = fullNameOf(obj) or ""
                if objFull ~= "" and not objFull:find("Default__", 1, true) then
                    local isCoop = false
                    pcall(function() isCoop = (obj.IsCoOpInteractible == true) end)
                    if isCoop and classNameOf(obj) ~= "BP_VaultKeyDoor_C" then
                        local shortObj = util.shortName(objFull)
                        local clsName = classNameOf(obj) or "BP_InteractableActor_C"
                        if activeRaccoons <= 1 then
                            -- 2 人局仅剩 1 只浣熊：直接取消多人门协作人数门槛，允许单只浣熊开启
                            local c1 = saveAndWriteProp(obj, objFull, "IsCoOpInteractible", false)
                            local c2 = saveAndWriteProp(obj, objFull, "CoOpInteractible_NeedCustomPlayerCount", true)
                            local c3 = saveAndWriteProp(obj, objFull, "CoOpInteractible_CustomPlayerCount", 1)
                            if c1 or c2 or c3 then
                                adjusted = adjusted + 1
                                util.log("[CoOpScale] 协作门/机关 %s (%s): 2人局仅剩1只浣熊，已改为单人可开", shortObj, clsName)
                            end
                        else
                            local needCustom = false
                            local curCustom = 0
                            pcall(function() needCustom = (obj.CoOpInteractible_NeedCustomPlayerCount == true) end)
                            pcall(function()
                                local v = obj.CoOpInteractible_CustomPlayerCount
                                if type(v) == "number" then curCustom = v end
                            end)
                            if not needCustom then
                                local c1 = saveAndWriteProp(obj, objFull, "CoOpInteractible_NeedCustomPlayerCount", true)
                                local c2 = saveAndWriteProp(obj, objFull, "CoOpInteractible_CustomPlayerCount", activeRaccoons)
                                if c1 or c2 then
                                    adjusted = adjusted + 1
                                    util.log("[CoOpScale] 协作门/机关 %s (%s): 启用自定义所需人数 -> %d (原默认全员=%d)",
                                        shortObj, clsName, activeRaccoons, totalPlayers)
                                end
                            elseif curCustom == 0 or curCustom > activeRaccoons then
                                if saveAndWriteProp(obj, objFull, "CoOpInteractible_CustomPlayerCount", activeRaccoons) then
                                    adjusted = adjusted + 1
                                    util.log("[CoOpScale] 协作门/机关 %s (%s): CustomPlayerCount %d -> %d",
                                        shortObj, clsName, curCustom, activeRaccoons)
                                end
                            end
                        end
                    end
                end
            end
        end
    end)
    return adjusted
end

--- 通过官方 server_SetNumOfPlayers 同步 GameState 有效人数（确保网络复制与客户端 OnRep_NumOfPlayers 刷新），并关闭多余 4P 覆写
local function saveGameState(gs, fn, curNum)
    if CS.savedGS[fn] then return CS.savedGS[fn] end
    local origDF, orig4POff, orig4PAct = 0, false, false
    pcall(function()
        if type(gs.DebugForcePlayerCount) == "number" then origDF = gs.DebugForcePlayerCount end
    end)
    pcall(function() orig4POff = (gs.DebugForce4POff == true) end)
    pcall(function() orig4PAct = (gs.FourPlayerOverridesActive == true) end)
    local entry = {
        gs = gs,
        origNum = curNum,
        origDebugForce = origDF,
        origDebug4POff = orig4POff,
        origFourPActive = orig4PAct,
    }
    CS.savedGS[fn] = entry
    return entry
end

local function getCurrentGameState()
    local ok, gs = pcall(function() return util.findLocalPC():GetWorld().GameState end)
    local fn = ok and isValidObj(gs) and fullNameOf(gs)
    if fn and fn:find("BP_GameState_C", 1, true) and not fn:find("Default__", 1, true) then
        return gs
    end
end

local function disconnectFallbackEnabled()
    return config.disconnectFallback and config.disconnectFallback.enabled ~= false
end

local function scaleGameStatePlayers(totalPlayers, activeRaccoons)
    local adjusted = 0
    pcall(function()
        local current = disconnectFallbackEnabled() and getCurrentGameState()
        local list = current and { current } or FindAllOf("BP_GameState_C")
        if not list then return end
        for _, gs in pairs(list) do
            if isValidObj(gs) then
                local fn = fullNameOf(gs) or ""
                if fn ~= "" and not fn:find("Default__", 1, true) then
                    local okN, curNum = pcall(function() return gs.NumOfPlayers end)
                    local fourPAct = false
                    pcall(function() fourPAct = (gs.FourPlayerOverridesActive == true) end)
                    local needFourPFix = (config.fixMultiPlayerScaling ~= false) and (activeRaccoons < 4) and fourPAct
                    if okN and type(curNum) == "number" and (curNum > activeRaccoons or needFourPFix) then
                        saveGameState(gs, fn, curNum)
                        pcall(function() gs.DebugForcePlayerCount = activeRaccoons end)
                        local repushed = false
                        if activeRaccoons < 4 then
                            pcall(function() gs.DebugForce4POff = true end)
                            pcall(function() gs.DebugForce4POverrides = false end)
                            if config.fixMultiPlayerScaling ~= false then
                                pcall(function() gs.FourPlayerOverridesActive = false end)
                                repushed = pcall(function() gs:RepushCageParams() end)
                            end
                        end
                        local okRpc = true
                        if curNum > activeRaccoons then
                            okRpc = pcall(function() gs:server_SetNumOfPlayers(activeRaccoons) end)
                            pcall(function()
                                if gs.NumOfPlayers ~= activeRaccoons then
                                    gs.NumOfPlayers = activeRaccoons
                                end
                            end)
                            pcall(function() gs:CheckIfSinglePlayer() end)
                        end
                        adjusted = adjusted + 1
                        util.log("[CoOpScale] BP_GameState_C.NumOfPlayers: %d -> %d (server_SetNumOfPlayers=%s, DebugForce4POff=%s, FourPAct:%s->false, RepushCage=%s)",
                            curNum, activeRaccoons, tostring(okRpc), tostring(activeRaccoons < 4), tostring(fourPAct), tostring(repushed))
                    end
                end
            end
        end
    end)
    return adjusted
end

--- 开局早期按真实浣熊人数（N - 1）调用原版 GameStateDebugID_Int("ForcePlayersN") 重载任务清单、Boss 血量并关闭多余 4P 覆写。
--- 仅在任务尚未启动且尚无进度时触发，绝不在对局中途重置玩家已做任务。
function M.forceMissionPlayerCount(totalPlayers, allowEarlyAlreadyPresent)
    if config.scaleCoopTasks == false or config.autoForceMissionPlayerCount == false then return false end
    if type(totalPlayers) ~= "number" or totalPlayers < 2 then return false end
    local activeRaccoons = math.max(1, math.min(3, totalPlayers - 1))
    if CS.missionForcedCount == activeRaccoons then return false end

    local applied = false
    pcall(function()
        local list = FindAllOf("BP_GameState_C")
        if not list then return end
        for _, gs in pairs(list) do
            if isValidObj(gs) then
                local fn = fullNameOf(gs) or ""
                if fn ~= "" and not fn:find("Default__", 1, true) then
                    local levelStarted = false
                    local buildup = 0
                    pcall(function() levelStarted = (gs["LevelHasStarted?"] == true) end)
                    pcall(function()
                        if type(gs.StartGameCurrent) == "number" then buildup = gs.StartGameCurrent end
                    end)
                    if (not levelStarted or allowEarlyAlreadyPresent == true) and buildup <= 0 then
                        if not CS.savedGS[fn] then
                            local origNum, origDF, orig4POff = totalPlayers, 0, false
                            pcall(function()
                                if type(gs.NumOfPlayers) == "number" then origNum = gs.NumOfPlayers end
                            end)
                            pcall(function()
                                if type(gs.DebugForcePlayerCount) == "number" then origDF = gs.DebugForcePlayerCount end
                            end)
                            pcall(function() orig4POff = (gs.DebugForce4POff == true) end)
                            CS.savedGS[fn] = {
                                gs = gs,
                                origNum = origNum,
                                origDebugForce = origDF,
                                origDebug4POff = orig4POff,
                            }
                        end
                        local cmd = "ForcePlayers" .. tostring(activeRaccoons)
                        local okCmd, errCmd = pcall(function() gs:GameStateDebugID_Int(cmd) end)
                        if okCmd then
                            CS.missionForcedCount = activeRaccoons
                            applied = true
                            util.log("[CoOpScale] 开局重载任务表: GameStateDebugID_Int(%s) 成功 (total=%d -> raccoons=%d, started=%s)",
                                cmd, totalPlayers, activeRaccoons, tostring(levelStarted))
                        else
                            util.log("[CoOpScale] GameStateDebugID_Int(%s) 失败: %s，回退轻量缩放", cmd, tostring(errCmd))
                            scaleGameStatePlayers(totalPlayers, activeRaccoons)
                        end
                    else
                        util.log("[CoOpScale] 任务已开始或已有进度(started=%s, buildup=%d)，跳过任务表重载以保护进度",
                            tostring(levelStarted), buildup)
                    end
                    break
                end
            end
        end
    end)
    if applied then
        scaleCoOpInteractables(totalPlayers, activeRaccoons)
    end
    return applied
end

--- 隐藏顶部逃脱提示条（UI_QuotaSuccess_C -> UI_PlayersReady_Child_C）中属于灭杀员玩家的 "?" 头像框
function M.pruneEscapeHUD(driverPS)
    if config.pruneEscapeHUD == false or not isValidObj(driverPS) then return 0 end
    local hasEscapeUI = false
    pcall(function()
        local qList = FindAllOf("UI_QuotaSuccess_C")
        if qList then
            for _, w in pairs(qList) do
                if isValidObj(w) then
                    local fn = fullNameOf(w) or ""
                    if fn ~= "" and not fn:find("Default__", 1, true) then
                        hasEscapeUI = true
                        break
                    end
                end
            end
        end
    end)
    if not hasEscapeUI then return 0 end

    local driverPSFull = fullNameOf(driverPS)
    local driverPlayerId = nil
    pcall(function()
        if type(driverPS.PlayerId) == "number" then driverPlayerId = driverPS.PlayerId end
    end)

    local hidden = 0
    pcall(function()
        local children = FindAllOf("UI_PlayersReady_Child_C")
        if not children then return end
        for _, child in pairs(children) do
            if isValidObj(child) then
                local cFull = fullNameOf(child) or ""
                if cFull ~= "" and not cFull:find("Default__", 1, true) then
                    local ownerPS = nil
                    pcall(function() ownerPS = child["Owning Player State"] end)
                    if isValidObj(ownerPS) then
                        local match = (driverPSFull and fullNameOf(ownerPS) == driverPSFull)
                        if not match and driverPlayerId ~= nil then
                            pcall(function()
                                if type(ownerPS.PlayerId) == "number" and ownerPS.PlayerId == driverPlayerId then
                                    match = true
                                end
                            end)
                        end
                        if match then
                            local curVis = nil
                            pcall(function() curVis = child:GetVisibility() end)
                            if curVis ~= 1 then
                                pcall(function() child:SetVisibility(1) end) -- ESlateVisibility::Collapsed
                                CS.prunedEscapeWidgets[cFull] = child
                                hidden = hidden + 1
                                if not CS.escapeHudPrunedLogged then
                                    CS.escapeHudPrunedLogged = true
                                    util.log("[EscapeHUD] 已折叠隐藏灭杀员逃脱头像框 (%s)", util.shortName(cFull))
                                end
                            end
                        end
                    end
                end
            end
        end
    end)
    return hidden
end

function M.apply(totalPlayers)
    if disconnectFallbackEnabled() then CS.lastMatchDiagKey = nil end
    if not config.scaleCoopTasks then return 0 end
    if type(totalPlayers) ~= "number" or totalPlayers < 2 then return 0 end

    local activeRaccoons = math.max(1, totalPlayers - 1)
    local adjustedNow = 0
    adjustedNow = adjustedNow + scaleGameStatePlayers(totalPlayers, activeRaccoons)
    adjustedNow = adjustedNow + scaleCoOpInteractables(totalPlayers, activeRaccoons)

    discoverFromRaccoons()
    local classes = {}
    for _, c in ipairs(TARGET_CLASSES) do
        if c ~= "BP_GameState_C" then classes[#classes + 1] = c end
    end
    for c, _ in pairs(CS.dynClasses) do classes[#classes + 1] = c end

    adjustedNow = adjustedNow + scanClassList(classes, totalPlayers, activeRaccoons)
    if adjustedNow > 0 then
        util.notify(string.format("合作任务与多人门已适配为 %d 只浣熊（调整 %d 项）", activeRaccoons, adjustedNow))
    end
    return adjustedNow
end

--- 客机端本地镜像：同步改写本地 BP_InteractableActor_C 的多人门人数需求，确保客机交互提示 UI 也显示 N-1
function M.applyClientMirror(totalPlayers)
    if not config.scaleCoopTasks then return 0 end
    if type(totalPlayers) ~= "number" or totalPlayers < 2 then return 0 end
    local activeRaccoons = math.max(1, totalPlayers - 1)
    return scaleCoOpInteractables(totalPlayers, activeRaccoons)
end

--- 轻量周期巡检（刷新 GameState、原生协作门与动态发现新类，耗时 <0.1ms）
function M.applyFast(totalPlayers)
    if not config.scaleCoopTasks then return 0 end
    if type(totalPlayers) ~= "number" or totalPlayers < 2 then return 0 end
    local activeRaccoons = math.max(1, totalPlayers - 1)
    local n = scaleGameStatePlayers(totalPlayers, activeRaccoons)
    n = n + scaleCoOpInteractables(totalPlayers, activeRaccoons)
    local newlyFound = discoverFromRaccoons()
    if #newlyFound > 0 then
        n = n + scanClassList(newlyFound, totalPlayers, activeRaccoons)
    end
    return n
end

local PROBE_CLASS_KWS = {
    "door", "gate", "coop", "co_op", "warehouse", "barn", "garage", "shutter",
    "roller", "vault", "lock", "lever", "button", "switch", "escape", "interact",
    "task", "van", "burrow", "mission",
}

local PROBE_PRIM_TYPES = {
    BoolProperty = true,
    IntProperty = true,
    ByteProperty = true,
    Int64Property = true,
    FloatProperty = true,
    DoubleProperty = true,
}

local PROBE_FIELD_KWS = {
    "player", "raccoon", "coop", "co_op", "req", "need", "num", "count",
    "amount", "min", "max", "people", "member", "simultaneous", "open",
    "lock", "state", "interact", "active", "progress", "kick", "break",
    "escaped", "captured", "won", "lost", "jail",
}

local PROBE_EXTRA_CLASSES = {
    "BP_Door_C", "BP_Door_Office_C", "BP_Door_Shed_C", "BP_Door_Greenhouse_C", "BP_Door_Hideout_C",
    "BP_FarmhouseDoor_C", "BP_HouseBasementDoor_C", "BP_OneWayDoor_C", "BP_OneWayDoor_DoubleDoor_C",
    "BP_OneWayDoor_BarnDoor_C", "BP_OneWayDoorRegularDoorCannotOpenInteract_C",
    "BP_ToiletDoor_C", "BP_LockedDoorRequiresKey_C", "BP_InteractionPrompt_C",
    "BP_InteractHere_TurnOffVan_C", "BP_RaccoonBurrow_C",
}

local function inspectObjFields(obj)
    local vals = {}
    local chain = {}
    local seen = {}
    walkClassChain(obj, function(cls, ucn)
        chain[#chain + 1] = ucn
        pcall(function()
            cls:ForEachProperty(function(prop)
                if #vals >= 40 then return end
                local pn, pc = nil, nil
                pcall(function() pn = util.shortName(prop:GetFullName()) end)
                pcall(function() pc = prop:GetClass():GetFName():ToString() end)
                if not pn or seen[pn] or not PROBE_PRIM_TYPES[pc] then return end
                local lo = string.lower(pn)
                if containsAny(lo, PROBE_FIELD_KWS) then
                    seen[pn] = true
                    local okV, v = pcall(function() return obj[pn] end)
                    if okV and (type(v) == "number" or type(v) == "boolean") then
                        vals[#vals + 1] = string.format("%s=%s", pn, tostring(v))
                    end
                end
            end)
        end)
    end)
    return vals, chain
end

--- 手动单次全图门/多人协作机关探针（由 K 键或 dgex gates 调用，沿 SuperStruct 继承链完整扫描）
function M.probeMapGates(refPawn)
    local refLoc = nil
    if isValidObj(refPawn) then
        pcall(function() refLoc = refPawn:K2_GetActorLocation() end)
    end
    util.log("==== [GateProbe] 开始扫描当前地图门类、继承链与人数逻辑 ====")

    -- 1. 扫描本机浣熊当前指向/聚焦/交互的对象引用（含 LastPromptStateActor 与 InteractPrompt）
    if isValidObj(refPawn) then
        local focusHits = {}
        pcall(function()
            refPawn:GetClass():ForEachProperty(function(prop)
                local pn, pc = nil, nil
                pcall(function() pn = util.shortName(prop:GetFullName()) end)
                pcall(function() pc = prop:GetClass():GetFName():ToString() end)
                if not pn or pc ~= "ObjectProperty" then return end
                local lo = string.lower(pn)
                if lo:find("interact", 1, true) or lo:find("focus", 1, true) or lo:find("coop", 1, true)
                    or lo:find("prompt", 1, true) or lo:find("target", 1, true) or lo:find("door", 1, true)
                    or lo:find("overlap", 1, true) then
                    local okV, v = pcall(function() return refPawn[pn] end)
                    if okV and isValidObj(v) then
                        local cn = classNameOf(v) or "?"
                        local fv, ch = inspectObjFields(v)
                        focusHits[#focusHits + 1] = string.format("%s -> %s (%s) 链=[%s] 字段(%d)=[%s]",
                            pn, cn, util.shortName(fullNameOf(v) or "?"),
                            table.concat(ch, "->"), #fv, util.trim(table.concat(fv, ", "), 500))
                    end
                end
            end)
        end)
        if #focusHits > 0 then
            for _, line in ipairs(focusHits) do
                util.log("[GateProbe][Focus] %s", line)
            end
        end
    end

    -- 2. 扫描 GameState 关键人数属性 + 人数相关函数（读取 GetNumOfPlayers_Int 真实蓝图逻辑）
    pcall(function()
        local gsList = FindAllOf("BP_GameState_C")
        if gsList then
            for _, gs in pairs(gsList) do
                if isValidObj(gs) and not (fullNameOf(gs) or ""):find("Default__", 1, true) then
                    local fv = inspectObjFields(gs)
                    local arrLen = -1
                    pcall(function()
                        if gs.PlayerArray and type(gs.PlayerArray.GetArrayNum) == "function" then
                            arrLen = gs.PlayerArray:GetArrayNum()
                        end
                    end)
                    util.log("[GateProbe][GameState] %s PlayerArray=%d 字段: %s",
                        util.shortName(fullNameOf(gs) or "GS"), arrLen, util.trim(table.concat(fv, ", "), 1000))
                    local gsFns = {}
                    walkClassChain(gs, function(ucls)
                        pcall(function()
                            ucls:ForEachFunction(function(fn)
                                local n = nil
                                pcall(function() n = fn:GetFName():ToString() end)
                                if not n then return end
                                local lo = string.lower(n)
                                if lo:find("numofplayer", 1, true) or lo:find("playercount", 1, true)
                                    or lo:find("coop", 1, true) or lo:find("forceplayer", 1, true)
                                    or lo:find("adjust", 1, true) or lo:find("singleplayer", 1, true)
                                    or lo:find("fourplayer", 1, true) or lo:find("win", 1, true)
                                    or lo:find("won", 1, true) or lo:find("lose", 1, true)
                                    or lo:find("lost", 1, true) or lo:find("escape", 1, true)
                                    or lo:find("burrow", 1, true) or lo:find("jail", 1, true)
                                    or lo:find("captur", 1, true) or lo:find("endlevel", 1, true)
                                    or lo:find("endmatch", 1, true) or lo:find("complete", 1, true) then
                                    local ps = {}
                                    pcall(function()
                                        fn:ForEachProperty(function(pr)
                                            local pn = nil
                                            pcall(function() pn = util.shortName(pr:GetFullName()) end)
                                            if pn then ps[#ps + 1] = pn end
                                        end)
                                    end)
                                    gsFns[#gsFns + 1] = string.format("%s(%s)", n, util.trim(table.concat(ps, ", "), 350))
                                end
                            end)
                        end)
                    end)
                    for _, line in ipairs(gsFns) do
                        util.log("[GateProbe][GSFn] %s", line)
                    end
                end
            end
        end
    end)

    -- 2b. 扫描 BP_RaccoonBurrow_C 与 PlayerState 的获胜/撤离/被抓函数（用于排除灭杀员玩家出结算条件）
    pcall(function()
        local burrows = FindAllOf("BP_RaccoonBurrow_C")
        if burrows then
            for _, b in pairs(burrows) do
                if isValidObj(b) and not (fullNameOf(b) or ""):find("Default__", 1, true) then
                    local bFns = {}
                    walkClassChain(b, function(ucls)
                        pcall(function()
                            ucls:ForEachFunction(function(fn)
                                local n = nil
                                pcall(function() n = fn:GetFName():ToString() end)
                                if not n or n:sub(1, 16) == "ExecuteUbergraph" then return end
                                local ps = {}
                                pcall(function()
                                    fn:ForEachProperty(function(pr)
                                        local pn = nil
                                        pcall(function() pn = util.shortName(pr:GetFullName()) end)
                                        if pn then ps[#ps + 1] = pn end
                                    end)
                                end)
                                bFns[#bFns + 1] = string.format("%s(%s)", n, util.trim(table.concat(ps, ", "), 350))
                            end)
                        end)
                    end)
                    for _, line in ipairs(bFns) do
                        util.log("[GateProbe][BurrowFn] %s", line)
                    end
                    break
                end
            end
        end
    end)
    pcall(function()
        local pc = util.findLocalPC()
        local psObj = isValidObj(pc) and pc.PlayerState or nil
        if isValidObj(psObj) then
            local fv, ch = inspectObjFields(psObj)
            util.log("[GateProbe][PlayerState] %s 链=[%s] 字段: %s",
                util.shortName(fullNameOf(psObj) or "PS"), table.concat(ch, "->"), util.trim(table.concat(fv, ", "), 800))
            local psFns = {}
            walkClassChain(psObj, function(ucls)
                pcall(function()
                    ucls:ForEachFunction(function(fn)
                        local n = nil
                        pcall(function() n = fn:GetFName():ToString() end)
                        if not n or n:sub(1, 16) == "ExecuteUbergraph" then return end
                        local lo = string.lower(n)
                        if lo:find("captur", 1, true) or lo:find("jail", 1, true) or lo:find("escape", 1, true)
                            or lo:find("burrow", 1, true) or lo:find("win", 1, true) or lo:find("alive", 1, true)
                            or lo:find("ready", 1, true) or lo:find("extract", 1, true) or lo:find("state", 1, true) then
                            local ps = {}
                            pcall(function()
                                fn:ForEachProperty(function(pr)
                                    local pn = nil
                                    pcall(function() pn = util.shortName(pr:GetFullName()) end)
                                    if pn then ps[#ps + 1] = pn end
                                end)
                            end)
                            psFns[#psFns + 1] = string.format("%s(%s)", n, util.trim(table.concat(ps, ", "), 250))
                        end
                    end)
                end)
            end)
            for _, line in ipairs(psFns) do
                util.log("[GateProbe][PSFn] %s", line)
            end
        end
    end)

    -- 3. 扫描所有已知协作类、门类与动态发现类（UE5.8 下 BlueprintGeneratedClass 不可枚举，改为精确清单 + SuperStruct 继承链）
    local matchedClasses = {}
    local seen = {}
    local function addCls(cn)
        if cn and not seen[cn] then
            seen[cn] = true
            matchedClasses[#matchedClasses + 1] = cn
        end
    end
    for _, cn in ipairs(TARGET_CLASSES) do addCls(cn) end
    for _, cn in ipairs(PROBE_EXTRA_CLASSES) do addCls(cn) end
    for cn, _ in pairs(CS.dynClasses) do addCls(cn) end
    table.sort(matchedClasses)

    local hitCount = 0
    for _, clsName in ipairs(matchedClasses) do
        pcall(function()
            local list = FindAllOf(clsName)
            if not list then return end
            local instCount = 0
            local nearestObj, nearestDist = nil, 1e12
            for _, obj in pairs(list) do
                if isValidObj(obj) then
                    local fn = fullNameOf(obj) or ""
                    if fn ~= "" and not fn:find("Default__", 1, true) then
                        instCount = instCount + 1
                        local d = 99999.0
                        if refLoc then
                            local okP, p = pcall(function() return obj:K2_GetActorLocation() end)
                            if okP and p then
                                local dx, dy, dz = p.X - refLoc.X, p.Y - refLoc.Y, p.Z - refLoc.Z
                                d = math.sqrt(dx * dx + dy * dy + dz * dz)
                            end
                        end
                        if d < nearestDist or not nearestObj then
                            nearestDist = d
                            nearestObj = obj
                        end
                    end
                end
            end
            if instCount > 0 and isValidObj(nearestObj) then
                hitCount = hitCount + 1
                local fv, ch = inspectObjFields(nearestObj)
                local distStr = (refLoc and nearestDist < 90000.0) and string.format("%.0fcm", nearestDist) or "N/A"
                util.log("[GateProbe][Class] %s (实例=%d, 最近=%s) 链=[%s] 字段(%d): %s",
                    clsName, instCount, distStr, table.concat(ch, "->"), #fv, util.trim(table.concat(fv, ", "), 800))
            end
        end)
    end
    util.log("==== [GateProbe] 扫描完成，共发现 %d 个有效实例类 ====", hitCount)
    return hitCount
end

function M.restore()
    local restored = 0
    for _, entry in pairs(CS.savedGS) do
        if isValidObj(entry.gs) then
            if entry.origDebugForce ~= nil then
                pcall(function() entry.gs.DebugForcePlayerCount = entry.origDebugForce end)
            end
            if entry.origDebug4POff ~= nil then
                pcall(function() entry.gs.DebugForce4POff = entry.origDebug4POff end)
            end
            if entry.origFourPActive ~= nil and (entry.vanillaFallback or config.fixMultiPlayerScaling ~= false) then
                pcall(function() entry.gs.FourPlayerOverridesActive = entry.origFourPActive end)
                pcall(function() entry.gs:RepushCageParams() end)
            end
            local ok = pcall(function() entry.gs:server_SetNumOfPlayers(entry.origNum) end)
            pcall(function() entry.gs.NumOfPlayers = entry.origNum end)
            pcall(function() entry.gs:CheckIfSinglePlayer() end)
            pcall(function() entry.gs:SetRaccoonsCanSelfEscape_Int(false) end)
            if ok then restored = restored + 1 end
        end
    end
    CS.savedGS = {}
    for _, w in pairs(CS.prunedEscapeWidgets) do
        if isValidObj(w) then
            pcall(function() w:SetVisibility(0) end)
        end
    end
    CS.prunedEscapeWidgets = {}
    CS.escapeHudPrunedLogged = false
    for _, entry in pairs(CS.saved) do
        if isValidObj(entry.obj) then
            local ok = pcall(function() entry.obj[entry.prop] = entry.orig end)
            if ok then restored = restored + 1 end
        end
    end
    CS.saved = {}
    if restored > 0 then
        util.log("[CoOpScale] 已恢复 %d 项多人任务与门人数需求", restored)
    end
end

function M.applyVanillaCount(remainingRaccoons)
    if not disconnectFallbackEnabled() then return 0 end
    M.restore()
    if type(remainingRaccoons) ~= "number" or remainingRaccoons < 1 then return 0 end

    local adjusted = 0
    if remainingRaccoons < 4 then
        local gs = getCurrentGameState()
        if not gs then
            pcall(function()
                for _, obj in pairs(FindAllOf("BP_GameState_C") or {}) do
                    local fn = isValidObj(obj) and fullNameOf(obj)
                    if fn and fn ~= "" and not fn:find("Default__", 1, true) then
                        gs = obj
                        break
                    end
                end
            end)
        end
        if isValidObj(gs) then
            local ok, curNum = pcall(function() return gs.NumOfPlayers end)
            local fn = fullNameOf(gs)
            if ok and type(curNum) == "number" and fn then
                saveGameState(gs, fn, curNum).vanillaFallback = true
            end
            pcall(function() gs.DebugForcePlayerCount = remainingRaccoons end)
            pcall(function() gs.DebugForce4POff = true end)
            pcall(function() gs:server_SetNumOfPlayers(remainingRaccoons) end)
            pcall(function()
                if gs.NumOfPlayers ~= remainingRaccoons then gs.NumOfPlayers = remainingRaccoons end
            end)
            pcall(function() gs:CheckIfSinglePlayer() end)
            pcall(function() gs.FourPlayerOverridesActive = false end)
            pcall(function() gs:RepushCageParams() end)
            adjusted = 1
        end
        adjusted = adjusted + scaleCoOpInteractables(remainingRaccoons, remainingRaccoons)
    end
    util.log("[CoOpScale] 灭杀员掉线回退合作，已将人数与合作门重平衡为 %d 名浣熊", remainingRaccoons)
    return adjusted
end

function M.applyClientVanillaMirror(remainingRaccoons)
    if not disconnectFallbackEnabled() or config.scaleCoopTasks == false then return 0 end
    if type(remainingRaccoons) ~= "number" or remainingRaccoons < 1 then return 0 end
    M.restore()
    return scaleCoOpInteractables(remainingRaccoons, remainingRaccoons)
end

function M.resetMatchEnd()
    CS.matchEndTriggered = false
    CS.matchEndType = nil
    CS.matchEndClock = nil
    CS.matchEndFallbackDone = false
    CS.psPropsLogged = false
    CS.allEscapedSince = nil
    CS.partialEscapedSince = nil
    CS.allCapturedSince = nil
    CS.lastMatchDiagKey = nil
    CS.soloSelfRescueLeft = nil
    CS.soloRescueActive = false
end

local function readPSBool(ps, propNames, fnName, outKey)
    if not isValidObj(ps) then return false end
    for _, pn in ipairs(propNames) do
        local ok, v = pcall(function() return ps[pn] end)
        if ok and type(v) == "boolean" then
            return v
        end
    end
    if fnName then
        local out = {}
        if outKey then out[outKey] = false end
        local ok, ret = pcall(function() return ps[fnName](ps, out) end)
        if ok then
            if type(out) == "table" and outKey and type(out[outKey]) == "boolean" then
                return out[outKey]
            end
            if type(out) == "table" and type(out[1]) == "boolean" then
                return out[1]
            end
            if type(ret) == "boolean" then
                return ret
            end
        end
    end
    return false
end

--- 房主权威结算校验：排除灭杀员玩家本人，仅按其余敌方浣熊的撤离/被抓状态触发原版胜负结算
function M.checkMatchEnd(driverPC, driverPawn, jailHandoffActive)
    local gs = disconnectFallbackEnabled() and getCurrentGameState() or nil
    if not gs then
        pcall(function()
            for _, obj in pairs(FindAllOf("BP_GameState_C") or {}) do
                if isValidObj(obj) then
                    local fn = fullNameOf(obj) or ""
                    if fn ~= "" and not fn:find("Default__", 1, true) then
                        gs = obj
                        break
                    end
                end
            end
        end)
    end
    if not isValidObj(gs) then return false end

    local nativeWon, nativeLost = false, false
    pcall(function()
        nativeWon = (gs.RaccoonsWonTheLevel == true)
        nativeLost = (gs.RaccoonsLostTheLevel == true)
    end)
    local nativeEnd = nativeWon or nativeLost
    local sampleTelemetry = not CS.matchEndTriggered and telemetry.isRecording()
    if nativeEnd then
        if not CS.matchEndTriggered and config.logNativeMatchEnd ~= false then
            util.log("[MatchEnd] 检测到原版胜负结算已生效 (won=%s, lost=%s)", tostring(nativeWon), tostring(nativeLost))
            if nativeLost then
                util.notify("全部浣熊已被抓捕，灭杀员获胜！")
            elseif nativeWon then
                util.notify("全部浣熊已撤离，浣熊阵营获胜！")
            end
        end
        CS.matchEndTriggered = true
        CS.matchEndFallbackDone = true
        if not sampleTelemetry then return false end
        -- 原版可能先置胜负标志；在封账前复用下方遍历取最后一次入笼快照。
    end

    -- 识别灭杀员玩家的 PlayerState（同时比对 FullName 与 PlayerId，识别失败时绝不误触发）
    local driverPS = nil
    if isValidObj(driverPC) then
        pcall(function() driverPS = driverPC.PlayerState end)
    end
    if not isValidObj(driverPS) and isValidObj(driverPawn) then
        pcall(function() driverPS = driverPawn.PlayerState end)
    end

    -- 0.6s 自愈兜底：若直接调用 RaccoonsWinThisLevel / RaccoonsLoseThisLevel 后原版仍未置位结算标志，再补齐 driverPS 状态强制收尾
    if CS.matchEndTriggered and not nativeEnd then
        if not CS.matchEndFallbackDone and CS.matchEndClock and (os.clock() - CS.matchEndClock) >= 0.65 then
            CS.matchEndFallbackDone = true
            if CS.matchEndType == "win" then
                util.log("[MatchEnd] 0.65s 后 RaccoonsWonTheLevel 仍为 false，执行兜底结算（补标灭杀员 Escaped 并触发 UpdateEscapeProgress）")
                if isValidObj(driverPS) then
                    pcall(function() driverPS:server_SetEscaped(true) end)
                    pcall(function() driverPS["Escaped?"] = true end)
                end
                if isValidObj(driverPC) then
                    pcall(function() gs:UpdateEscapeProgress(driverPC, true) end)
                end
                pcall(function() gs:MC_ClearEscapeProgressUI() end)
                pcall(function() gs:RaccoonsWinThisLevel() end)
            elseif CS.matchEndType == "lose" then
                util.log("[MatchEnd] 0.65s 后 RaccoonsLostTheLevel 仍为 false，执行兜底结算（补标灭杀员 Captured 并刷新计数）")
                if isValidObj(driverPS) then
                    pcall(function() driverPS:SetCapturedStatus(true) end)
                    pcall(function() driverPS["HasBeenCaptured?"] = true end)
                end
                pcall(function() gs:UpdateCapturedCount() end)
                pcall(function() gs:RaccoonsLoseThisLevel(false) end)
            end
        end
        return false
    end
    local driverPSFull = isValidObj(driverPS) and fullNameOf(driverPS) or nil
    local driverPlayerId = nil
    if isValidObj(driverPS) then
        pcall(function()
            if type(driverPS.PlayerId) == "number" then
                driverPlayerId = driverPS.PlayerId
            end
        end)
    end
    local driverIdentified = driverPSFull ~= nil or driverPlayerId ~= nil
    if not driverIdentified and not nativeEnd then
        return false
    end

    local enemyTotal = 0
    local enemyEscaped = 0
    local enemyCaptured = 0
    local enemyResolved = 0
    local seenPS = {}
    local enemyCapByPS = sampleTelemetry and {} or nil
    local function inspectPS(ps)
        if not isValidObj(ps) then return end
        local psFull = fullNameOf(ps) or ""
        if psFull == "" or psFull:find("Default__", 1, true) or seenPS[psFull] then return end
        seenPS[psFull] = true
        local inactive = false
        pcall(function() inactive = (ps.bIsInactive == true) end)
        if inactive then return end
        local isDriver = (driverPSFull and psFull == driverPSFull)
        if not isDriver and driverPlayerId ~= nil then
            pcall(function()
                if type(ps.PlayerId) == "number" and ps.PlayerId == driverPlayerId then
                    isDriver = true
                end
            end)
        end
        if not isDriver then
            if not nativeEnd and not CS.psPropsLogged then
                CS.psPropsLogged = true
                local bprops = {}
                pcall(function()
                    ps:GetClass():ForEachProperty(function(prop)
                        local pn, pc = nil, nil
                        pcall(function() pn = util.shortName(prop:GetFullName()) end)
                        pcall(function() pc = prop:GetClass():GetFName():ToString() end)
                        if pn and pc == "BoolProperty" and #bprops < 24 then
                            local okV, v = pcall(function() return ps[pn] end)
                            if okV and type(v) == "boolean" then
                                bprops[#bprops + 1] = string.format("%s=%s", pn, tostring(v))
                            end
                        end
                    end)
                end)
                util.log("[MatchEnd][PSProps] %s 布尔属性(%d): %s",
                    util.shortName(psFull), #bprops, table.concat(bprops, ", "))
            end
            enemyTotal = enemyTotal + 1
            local esc = not nativeEnd and readPSBool(ps, { "Escaped?", "Escaped", "bEscaped" }, "ReturnEscapedStatus", "TRUE")
            local cap = readPSBool(ps, { "HasBeenCaptured?", "HasBeenCaptured", "Captured?", "Captured" }, "ReturnCapturedStatus", "Captured?")
            if enemyCapByPS then enemyCapByPS[psFull] = cap end
            if esc then enemyEscaped = enemyEscaped + 1 end
            if cap then enemyCaptured = enemyCaptured + 1 end
            if esc or cap then enemyResolved = enemyResolved + 1 end
        end
    end

    -- 优先遍历与原版 CheckEscapeSuccessProgress / ReturnAllRaccoonsCaptured 相同的 gs.PlayerArray，失败再回退 FindAllOf
    if driverIdentified then
        local usedArray = false
        pcall(function()
            local arr = gs.PlayerArray
            if arr and type(arr.ForEach) == "function" then
                arr:ForEach(function(_, elem)
                    local ps = nil
                    pcall(function() ps = elem:get() end)
                    if isValidObj(ps) then
                        usedArray = true
                        inspectPS(ps)
                    end
                end)
            end
        end)
        if not usedArray then
            pcall(function()
                local psList = FindAllOf("BP_PlayerState_C")
                if not psList then return end
                for _, ps in pairs(psList) do
                    inspectPS(ps)
                end
            end)
        end
    end

    if enemyCapByPS and enemyTotal >= 1 then
        telemetry.sampleEnemyStates(enemyCapByPS, CS.soloRescueActive == true)
    end
    if nativeEnd then
        telemetry.finishMatch(nativeLost and "exterminator" or "raccoons",
            nativeLost and "native_raccoons_lost" or "native_raccoons_won")
        return false
    end

    -- 单机测试（无敌方浣熊）绝不误触发胜负
    if enemyTotal < 1 then
        CS.allEscapedSince = nil
        CS.partialEscapedSince = nil
        CS.allCapturedSince = nil
        return false
    end

    local escapeOpen = false
    pcall(function() escapeOpen = (gs.EscapeOpen == true) end)

    local diagKey = string.format("%d/%d/%d/%s", enemyTotal, enemyEscaped, enemyCaptured, tostring(escapeOpen))
    if CS.lastMatchDiagKey ~= diagKey then
        CS.lastMatchDiagKey = diagKey
        util.log("[MatchEnd] 敌方浣熊状态: total=%d escaped=%d captured=%d escapeOpen=%s (已排除灭杀员 %s)",
            enemyTotal, enemyEscaped, enemyCaptured, tostring(escapeOpen), util.shortName(driverPSFull or "?"))
    end

    local now = os.clock()

    -- 条件 1：撤离已开启且敌方浣熊全部撤离（或所有未被抓的敌方浣熊均已撤离且稳定 2.5 秒防卡死）
    local allResolvedForWin = (config.fixMultiPlayerScaling ~= false)
        and (enemyResolved >= enemyTotal)
        or ((enemyEscaped + enemyCaptured) >= enemyTotal)
    if escapeOpen and enemyEscaped == enemyTotal then
        if not CS.allEscapedSince then CS.allEscapedSince = now end
        CS.partialEscapedSince = nil
        if (now - CS.allEscapedSince) >= 0.35 then
            CS.matchEndTriggered = true
            CS.matchEndType = "win"
            CS.matchEndClock = now
            util.log("[MatchEnd] 全部敌方浣熊已撤离 (%d/%d)，排除灭杀员玩家并触发 RaccoonsWinThisLevel()",
                enemyEscaped, enemyTotal)
            pcall(function() gs:MC_ClearEscapeProgressUI() end)
            local okWin, errWin = pcall(function() gs:RaccoonsWinThisLevel() end)
            util.log("[MatchEnd] RaccoonsWinThisLevel ok=%s err=%s", tostring(okWin), tostring(errWin))
            util.notify("全部浣熊已撤离，浣熊阵营获胜！")
            telemetry.finishMatch("raccoons", "all_escaped")
            return true
        end
    elseif escapeOpen and enemyEscaped > 0 and allResolvedForWin then
        CS.allEscapedSince = nil
        if not CS.partialEscapedSince then CS.partialEscapedSince = now end
        if (now - CS.partialEscapedSince) >= 2.5 then
            CS.matchEndTriggered = true
            CS.matchEndType = "win"
            CS.matchEndClock = now
            util.log("[MatchEnd] 全部自由敌方浣熊已撤离 (撤离=%d 被抓=%d 总敌方=%d)，触发 RaccoonsWinThisLevel()",
                enemyEscaped, enemyCaptured, enemyTotal)
            pcall(function() gs:MC_ClearEscapeProgressUI() end)
            local okWin, errWin = pcall(function() gs:RaccoonsWinThisLevel() end)
            util.log("[MatchEnd] RaccoonsWinThisLevel (含被抓队友) ok=%s err=%s", tostring(okWin), tostring(errWin))
            util.notify("存活浣熊已全部撤离，浣熊阵营获胜！")
            telemetry.finishMatch("raccoons", "partial_escaped")
            return true
        end
    else
        CS.allEscapedSince = nil
        CS.partialEscapedSince = nil
    end

    -- 条件 2：全部敌方浣熊已被关入笼子（1v1 模式支持保留 soloSelfRescueLives 次跨主机/客机笼中自救机会）
    if enemyCaptured >= enemyTotal then
        if enemyTotal == 1 then
            if CS.soloSelfRescueLeft == nil then
                CS.soloSelfRescueLeft = math.max(0, tonumber(config.soloSelfRescueLives) or 1)
            end
            if CS.soloSelfRescueLeft > 0 then
                CS.allCapturedSince = nil
                if not CS.soloRescueActive then
                    CS.soloRescueActive = true
                    local okSE = pcall(function() gs:SetRaccoonsCanSelfEscape_Int(true) end)
                    pcall(function() gs.SinglePlayerLivesLeft = CS.soloSelfRescueLeft end)
                    util.log("[MatchEnd][1v1SelfRescue] 单人浣熊首次入笼：保留自救机会 (剩余=%d, SetRaccoonsCanSelfEscape=%s)",
                        CS.soloSelfRescueLeft, tostring(okSE))
                    util.notify(string.format("1v1 首次入笼：浣熊获得 %d 次笼中自救机会！", CS.soloSelfRescueLeft))
                end
                return false
            else
                -- 自救次数耗尽，关闭自救开关准备最终判负
                pcall(function() gs:SetRaccoonsCanSelfEscape_Int(false) end)
                pcall(function() gs.SinglePlayerLivesLeft = 0 end)
            end
        end

        if not CS.allCapturedSince then CS.allCapturedSince = now end
        local waited = now - CS.allCapturedSince
        if (not jailHandoffActive and waited >= 0.8) or waited >= 2.5 then
            CS.matchEndTriggered = true
            CS.matchEndType = "lose"
            CS.matchEndClock = now
            util.log("[MatchEnd] 全部敌方浣熊已被抓捕 (%d/%d)，排除灭杀员玩家并触发 RaccoonsLoseThisLevel(false)",
                enemyCaptured, enemyTotal)
            local okLose, errLose = pcall(function() gs:RaccoonsLoseThisLevel(false) end)
            util.log("[MatchEnd] RaccoonsLoseThisLevel(false) ok=%s err=%s", tostring(okLose), tostring(errLose))
            util.notify("全部浣熊已被抓捕，灭杀员获胜！")
            telemetry.finishMatch("exterminator", "all_captured")
            return true
        end
    else
        CS.allCapturedSince = nil
        if CS.soloRescueActive then
            telemetry.onSelfRescue()
            CS.soloRescueActive = false
            CS.soloSelfRescueLeft = math.max(0, (CS.soloSelfRescueLeft or 1) - 1)
            pcall(function() gs:SetRaccoonsCanSelfEscape_Int(false) end)
            pcall(function() gs.SinglePlayerLivesLeft = CS.soloSelfRescueLeft end)
            util.log("[MatchEnd][1v1SelfRescue] 单人浣熊已自救出笼！剩余自救次数=%d", CS.soloSelfRescueLeft)
            util.notify(string.format("浣熊已自救逃出铁笼（剩余自救次数: %d）！", CS.soloSelfRescueLeft))
        end
    end

    return false
end

function M.reset()
    CS.saved = {}
    CS.savedGS = {}
    CS.diagLogged = {}
    CS.propCache = {}
    CS.dynClasses = {}
    CS.missionForcedCount = nil
    CS.prunedEscapeWidgets = {}
    CS.escapeHudPrunedLogged = false
    CS.raccoonRefFields = nil
    M.resetMatchEnd()
end

return M
