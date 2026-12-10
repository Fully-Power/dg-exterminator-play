-- DGExterminatorPlay :: emotewheel.lua
-- 复用本地浣熊轮盘，将选择转给灭杀员的动作入口。
local config = require("config")
local util = require("util")
local skills = require("skills")
local body = require("exterm_body")
local isValidObj = body.isValidObj
local fullNameOf = body.fullNameOf

local M = {}
local W = { active = false, session = 0, lastTriggerClock = -math.huge }
local hooks = {}
local dispatch
local SLOT_COUNT = 8
local RACCOON_PATH = "/Game/BP/Characters/BP_Raccoon.BP_Raccoon_C:"

local function isEnabled()
    return not _G.DGEX_MAP_LOADING and W.active and config.nativeEmoteWheel ~= false
end

local function isTargetLocalDriver(pawn)
    if not isEnabled() or not isValidObj(pawn) then return false end
    -- UE4SS 可能为同一个 UObject 返回不同的 Lua 包装。
    return pawn == W.pawn or (isValidObj(W.pawn) and fullNameOf(pawn) == W.pawnName)
end

local function afterDelay(ms, fn)
    if type(ExecuteInGameThreadWithDelay) ~= "function" then return end
    local session = W.session
    pcall(ExecuteInGameThreadWithDelay, ms, function()
        if not isEnabled() or W.session ~= session or _G.DGEX_EMOTEWHEEL_DISPATCH ~= dispatch then return end
        pcall(fn)
    end)
end

local function hasOpenWheel(pawn)
    return pawn.EmoteMenuOpen == true or isValidObj(pawn.EmoteRadialMenu)
end

local function styleWheelIfNeeded(pawn)
    local menu = pawn.EmoteRadialMenu
    local radial = isValidObj(menu) and menu.RadialMenu or nil
    if not isValidObj(radial) or radial.Children == nil then return false end
    local menuFull = fullNameOf(menu)
    if not menuFull then return false end
    if W.styledMenuName == menuFull and W.styledSlotCount == SLOT_COUNT then return true end

    local i, styledCount = 0, 0
    radial.Children:ForEach(function(_, elem)
        i = i + 1
        if i > SLOT_COUNT then return end
        local ok, item = pcall(function() return elem:get() end)
        local def = skills.EMOTES[i]
        if not ok or not isValidObj(item) or not def then return end
        local textOK, textSet = pcall(function()
            if not isValidObj(item.EmoteName) then return false end
            item.EmoteName:SetText(FText(def.label))
            item.EmoteName:SetVisibility(0)
            return true
        end)
        local imageOK, imageSet = pcall(function()
            if not isValidObj(item.EmoteImage) then return false end
            item.EmoteImage:SetVisibility(1)
            return true
        end)
        local idOK = pcall(function() item.EmoteID = "dgex_emote_" .. tostring(i) end)
        if textOK and textSet and imageOK and imageSet and idOK then styledCount = styledCount + 1 end
    end)
    if styledCount > 0 and (W.styledMenuName ~= menuFull or W.styledSlotCount ~= styledCount) then
        util.log("[EmoteWheel] 已将原生 V 轮盘适配为灭杀员动作 (slots=%d)", styledCount)
    end
    W.styledMenuName, W.styledSlotCount = menuFull, styledCount
    return styledCount == SLOT_COUNT
end

local function isWheelIndex(index)
    return type(index) == "number" and index >= 0 and index < SLOT_COUNT and index % 1 == 0
end

local function readSelectedIndex0(pawn)
    local menu = pawn.EmoteRadialMenu
    if not isValidObj(menu) then return nil, false end
    local radial = menu.RadialMenu
    local outsideDeadzone = false
    if isValidObj(radial) then
        local ok, deadzone = pcall(function() return radial.bInDeadzone end)
        if ok then
            if deadzone == true then return nil, true end
            outsideDeadzone = deadzone == false
            local okIndex, index = pcall(function() return radial.Index end)
            if okIndex and isWheelIndex(index) then return index, true, outsideDeadzone end
        end
    end
    local out = { OutIndex = -1, Valid = false }
    local ok = pcall(function() menu:GetSelectedOption(out) end)
    if ok and out.Valid == true and isWheelIndex(out.OutIndex) then return out.OutIndex, true, outsideDeadzone end
    return nil, true, outsideDeadzone
end

local function fireExtermEmote(idx1, source)
    local def = skills.EMOTES[idx1]
    if not isEnabled() or not def then return end
    local now = os.clock()
    if now - W.lastTriggerClock < 0.25 then return end
    W.lastTriggerClock, W.lastTriggerIdx = now, idx1
    util.log("[EmoteWheel] 原生 V 轮盘触发灭杀员动作 [%d] %s (via=%s)", idx1, def.label, source)
    pcall(W.triggerFn, idx1)
end

local function cancelRaccoonEmoteOnDriver(pawn)
    if W.cancelling or not isTargetLocalDriver(pawn) then return end
    W.cancelling = true
    pcall(function() pawn:CancelEmoteButtonPressed() end)
    W.cancelling = false
    if not isTargetLocalDriver(pawn) then return end
    pcall(function() pawn.PlayingEmoteMontage = false end)
    pcall(function() pawn.MoveLocked = false end)

    afterDelay(30, function()
        if not isTargetLocalDriver(pawn) or pawn.EmoteMenuOpen == true then return end
        pcall(function() pawn.PlayingEmoteMontage = false end)
        pcall(function() pawn.MoveLocked = false end)
        local mesh = pawn.Mesh
        local anim = isValidObj(mesh) and mesh:GetAnimInstance() or nil
        local montage = isValidObj(anim) and anim:GetCurrentActiveMontage() or nil
        if isValidObj(montage) then anim:Montage_Stop(0.05, montage) end
    end)
end

local function clearWheelState()
    W.styledMenuName, W.styledSlotCount = nil, nil
    W.selectedIndex0, W.vanillaIndex0, W.vanillaSelectionClock = nil, nil, nil
    W.lastSelectedIndex0, W.lastSelectedClock = nil, nil
end

local function finishSelection(pawn, index, source)
    local session = W.session
    local done = false
    local function finish()
        if done or W.session ~= session or _G.DGEX_EMOTEWHEEL_DISPATCH ~= dispatch then return end
        if not isTargetLocalDriver(pawn) then return end
        done = true
        fireExtermEmote(index + 1, source)
        cancelRaccoonEmoteOnDriver(pawn)
    end
    -- 蓝图脚本钩子可能不执行返回的后置闭包。
    afterDelay(1, finish)
    return function() pcall(finish) end
end

function hooks.CreateEmoteRadialMenu(pawn)
    clearWheelState()
    pcall(styleWheelIfNeeded, pawn)
    afterDelay(20, function()
        if isTargetLocalDriver(pawn) then styleWheelIfNeeded(pawn) end
    end)
end

function hooks.DestroyEmoteRadialMenu(pawn, skipParam)
    local skip = skipParam and skipParam:get() == true
    if skip then return end
    local index
    if hasOpenWheel(pawn) then index = readSelectedIndex0(pawn) end
    -- 蓝图可能先关闭轮盘，短暂保留原生确认和最近一次选中的槽位。
    local now = os.clock()
    if index == nil and W.vanillaSelectionClock and now - W.vanillaSelectionClock < 0.25 then
        index = W.vanillaIndex0
    end
    if index == nil and W.lastSelectedClock and now - W.lastSelectedClock < 0.25 then
        index = W.lastSelectedIndex0
    end
    W.selectedIndex0, W.vanillaIndex0, W.vanillaSelectionClock = nil, nil, nil
    W.lastSelectedIndex0, W.lastSelectedClock = nil, nil
    if index ~= nil then return finishSelection(pawn, index, "DestroyWheel") end
end

function hooks.PlayEmoteIndexAndDestroyEmoteUI_Int(pawn, idxParam, doNotPlayParam)
    local index = idxParam and idxParam:get()
    local doNotPlay = doNotPlayParam and doNotPlayParam:get() == true
    if not doNotPlay and isWheelIndex(index) then return finishSelection(pawn, index, "ClickSlot") end
end

function hooks.EmoteButtonPressed(pawn)
    if W.cancelling then return end
    local ok, index, hasMenu = pcall(readSelectedIndex0, pawn)
    if not ok or not hasMenu then index = W.selectedIndex0 end
    W.vanillaIndex0, W.vanillaSelectionClock = index, os.clock()
    cancelRaccoonEmoteOnDriver(pawn)
end

hooks.NR_HandlePlayEmote = cancelRaccoonEmoteOnDriver

local function ensureHooks()
    if type(RegisterHook) ~= "function" then return end
    _G.DGEX_EMOTEWHEEL_HOOKED = _G.DGEX_EMOTEWHEEL_HOOKED or {}
    local hooked = _G.DGEX_EMOTEWHEEL_HOOKED
    for name in pairs(hooks) do
        if not hooked[name] then
            -- RegisterHook 的单回调覆盖蓝图脚本钩子，并通过全局分发表支持重载。
            local ok, err = pcall(RegisterHook, RACCOON_PATH .. name, function(selfParam, ...)
                if _G.DGEX_MAP_LOADING then return end
                local current = _G.DGEX_EMOTEWHEEL_DISPATCH
                if current then return current(name, selfParam, ...) end
            end)
            if ok then
                hooked[name] = true
            else
                util.log("[EmoteWheel] 挂接 %s 失败: %s", name, tostring(err))
            end
        end
    end
end

dispatch = function(name, selfParam, ...)
    if not isEnabled() then return end
    local ok, pawn = pcall(function() return selfParam and selfParam:get() end)
    if not ok or not isTargetLocalDriver(pawn) then return end
    local handled, post = pcall(hooks[name], pawn, ...)
    if handled then return post end
end
_G.DGEX_EMOTEWHEEL_DISPATCH = dispatch

local function closeWheelAndRestoreInput(pawn)
    if _G.DGEX_MAP_LOADING or not isValidObj(pawn) then return end
    pcall(function() pawn:DestroyEmoteRadialMenu(true) end)
    if _G.DGEX_MAP_LOADING then return end
    pcall(function() pawn.EmoteMenuOpen = false end)
    pcall(function() pawn.MoveLocked = false end)

    local okPC, pc = pcall(function()
        local controller = pawn:GetController()
        if isValidObj(controller) and controller:IsLocalPlayerController() == true then return controller end
    end)
    if not okPC or not pc then return end
    pcall(function() pc.bShowMouseCursor = false end)
    pcall(function() pc:SetIgnoreLookInput(false) end)
    pcall(function()
        local wbl = StaticFindObject("/Script/UMG.Default__WidgetBlueprintLibrary")
        if isValidObj(wbl) then wbl:SetInputMode_GameOnly(pc, false) end
    end)
end

function M.isWheelOpen()
    if not isEnabled() or not isValidObj(W.pawn) then return false end
    local ok, open = pcall(hasOpenWheel, W.pawn)
    return ok and open == true
end

function M.handleLeftClick()
    if config.nativeEmoteWheelLeftClick == false or not M.isWheelOpen() then return false end

    local pawn = W.pawn
    local ok, index, _, outsideDeadzone = pcall(readSelectedIndex0, pawn)
    local idx0 = ok and index or nil
    if idx0 == nil and outsideDeadzone and isWheelIndex(W.selectedIndex0) then
        idx0 = W.selectedIndex0
    end

    closeWheelAndRestoreInput(pawn)
    clearWheelState()
    if idx0 ~= nil then
        fireExtermEmote(idx0 + 1, "LeftClickWheel")
    else
        util.log("[EmoteWheel] 原生 V 轮盘左键点击死区，已取消关闭")
    end
    return true
end

function M.clearActive(skipWidgetCalls)
    local pawn = W.pawn
    W.session = W.session + 1
    W.active, W.pawn, W.pawnName, W.triggerFn = false, nil, nil, nil
    W.lastTriggerClock, W.lastTriggerIdx = -math.huge, nil
    clearWheelState()
    if skipWidgetCalls or _G.DGEX_MAP_LOADING or not isValidObj(pawn) then return end
    local okOpen, wasOpen = pcall(hasOpenWheel, pawn)
    if okOpen and wasOpen then closeWheelAndRestoreInput(pawn) end
end

function M.setActive(pawn, triggerFn)
    if _G.DGEX_MAP_LOADING or config.nativeEmoteWheel == false or type(triggerFn) ~= "function" then return end
    local pawnName = fullNameOf(pawn)
    if not pawnName then return end
    if W.active then M.clearActive(false) end
    W.active, W.pawn, W.pawnName, W.triggerFn = true, pawn, pawnName, triggerFn
    ensureHooks()
end

function M.tick()
    if not isEnabled() or not isValidObj(W.pawn) then return end
    pcall(function()
        if hasOpenWheel(W.pawn) then
            pcall(styleWheelIfNeeded, W.pawn)
            local index = readSelectedIndex0(W.pawn)
            W.selectedIndex0 = index
            if index ~= nil then
                W.lastSelectedIndex0, W.lastSelectedClock = index, os.clock()
            end
        else
            W.styledMenuName, W.styledSlotCount, W.selectedIndex0 = nil, nil, nil
        end
    end)
end

function M.reset()
    M.clearActive(true)
end

return M
