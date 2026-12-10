-- DGExterminatorPlay :: stealth.lua
-- 灭杀员视角遮蔽模块（仅在当前操作灭杀员的本机屏幕上生效）：
-- 隐藏其余浣熊头顶名字、墙体透视描边（CustomDepth）、发光提示及屏幕位置标点/求救指示；
-- 保留其余浣熊正常视野下的 3D 本体模型，并在退出灭杀员时无损恢复。
local util = require("util")
local config = require("config")

local M = {}

local ST = {
    active = false,
    activation = 0,
    myDriverName = nil,
    savedComps = {},       -- fullName -> { comp, vis, hidden }
    savedCustomDepth = {}, -- fullName -> { comp, customDepth }
    savedWidgets = {},     -- fullName -> { widget, vis }
    savedTexts = {},       -- fullName -> { comp, orig, written }（任务进度文字遮蔽）
    taskProbed = {},       -- clsName -> true
    taskSchema = {},       -- clsName -> { textProps = {}, barProps = {}, done = bool, tries = n }
}

local HIDE_WIDGET_CLASSES = {
    "PlayerNametag_UI_C",
    "UI_PlayerPings_C",
    "UI_CallForHelp_C",
    "UI_NeedsHelpPrompt_C",
    "UI_WorldWidgetProgressTracker_C",
    "UI_KnockoutTimer_C",
}

local HIDE_RACCOON_COMP_PROPS = {
    "PlayerNametag",
    "GlowMesh",
    "Arrow1",
    "InteractSparkle",
    "RaritySparkle",
    "HeldAmbientFX",
    "HeldFuseSparks",
}

local XRAY_RACCOON_MESH_PROPS = {
    "Mesh",
    "HatMesh",
    "GlowMesh",
    "Eye_L",
    "Eye_R",
    "StolenProp",
    "StolenPropSkeletal",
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

local function hideCompOnce(comp)
    if not isValidObj(comp) then return end
    local fn = fullNameOf(comp)
    if not fn then return end
    if not ST.savedComps[fn] then
        local origVis = true
        local origHid = false
        pcall(function() origVis = comp:IsVisible() == true end)
        pcall(function() origHid = comp.bHiddenInGame == true end)
        ST.savedComps[fn] = {
            comp = comp,
            vis = origVis,
            hidden = origHid,
        }
    end
    pcall(function() comp:SetVisibility(false, true) end)
    pcall(function() comp:SetHiddenInGame(true, true) end)
end

local function disableCustomDepthOnce(comp)
    if not isValidObj(comp) then return end
    local fn = fullNameOf(comp)
    if not fn then return end
    if not ST.savedCustomDepth[fn] then
        local origDepth = false
        pcall(function() origDepth = comp.bRenderCustomDepth == true end)
        ST.savedCustomDepth[fn] = {
            comp = comp,
            customDepth = origDepth,
        }
    end
    pcall(function() comp:SetRenderCustomDepth(false) end)
end

local function collapseWidgetOnce(w)
    if not isValidObj(w) then return end
    local fn = fullNameOf(w)
    if not fn then return end
    if not ST.savedWidgets[fn] then
        local origVis = 0
        pcall(function()
            local v = w:GetVisibility()
            if type(v) == "number" then origVis = v end
        end)
        ST.savedWidgets[fn] = {
            widget = w,
            vis = origVis,
        }
    end
    pcall(function() w:SetVisibility(1) end) -- ESlateVisibility::Collapsed
end

local TASK_WIDGET_CLASSES = {
    "UI_MissionWidget_ToDoText_C",
    "UI_MissionWidget_ToDoList_C",
    "UI_ToDoListParent_C",
    "UI_ToDoTaskProgress_C",
    "UI_ObjectiveProgress_C",
    "UI_MissionProgress_C",
    "UI_MissionWidget_ChallengeText_C",
    "UI_MissionWidget_ChallengeText_V2_C",
}

--- 把任务文字里的进度（如 "2/4"、"50%"）替换成“已完成/未完成”
local function maskProgressText(s)
    if type(s) ~= "string" or s == "" then return s, false end
    local changed = false
    local out = s:gsub("(%d+)%s*/%s*(%d+)", function(a, b)
        changed = true
        local na, nb = tonumber(a), tonumber(b)
        if na and nb and nb > 0 and na >= nb then return "已完成" end
        return "未完成"
    end)
    out = out:gsub("%d+%s*%%", function()
        changed = true
        return ""
    end)
    return out, changed
end

local function textOf(comp)
    local s = nil
    pcall(function() s = comp:GetText():ToString() end)
    return s
end

local function className(obj)
    local ok, cn = pcall(function() return obj:GetClass():GetFName():ToString() end)
    return ok and cn or nil
end

--- 灭杀员视角：任务列表只显示完成/未完成，隐藏进度数字与进度条（每个控件类只做一次属性反射并缓存）
local function maskTaskWidget(w, clsName)
    local schema = ST.taskSchema[clsName]
    if not schema or not schema.done then
        local textProps, barProps = {}, {}
        local probe = (not ST.taskProbed[clsName]) and {} or nil
        pcall(function()
            w:GetClass():ForEachProperty(function(prop)
                local pn, pc = nil, nil
                pcall(function() pn = prop:GetFName():ToString() end)
                pcall(function() pc = prop:GetClass():GetFName():ToString() end)
                if not pn or pc ~= "ObjectProperty" then return end
                local ok, v = pcall(function() return w[pn] end)
                if not ok or not isValidObj(v) then return end
                local cn = className(v) or ""
                if cn:find("TextBlock", 1, true) then
                    textProps[#textProps + 1] = pn
                    if probe and #probe < 12 then
                        probe[#probe + 1] = string.format("%s=\"%s\"", pn, tostring(textOf(v)))
                    end
                elseif cn:find("ProgressBar", 1, true) then
                    barProps[#barProps + 1] = pn
                    if probe and #probe < 12 then
                        probe[#probe + 1] = pn .. "=<ProgressBar>"
                    end
                end
            end)
        end)
        local tries = (schema and schema.tries or 0) + 1
        local foundAny = (#textProps > 0 or #barProps > 0)
        schema = {
            textProps = textProps,
            barProps = barProps,
            tries = tries,
            done = foundAny or (tries >= 3),
        }
        ST.taskSchema[clsName] = schema
        if probe and (foundAny or tries >= 3) then
            ST.taskProbed[clsName] = true
            util.log("[任务UI探测] %s: %s", clsName, table.concat(probe, ", "))
        end
    end

    for _, pn in ipairs(schema.textProps) do
        local ok, v = pcall(function() return w[pn] end)
        if ok and isValidObj(v) then
            local cur = textOf(v)
            if cur then
                local fn = fullNameOf(v)
                if fn then
                    local entry = ST.savedTexts[fn]
                    if not entry or entry.written ~= cur then
                        local masked, changed = maskProgressText(cur)
                        if changed then
                            ST.savedTexts[fn] = { comp = v, orig = cur, written = masked }
                            local okSet, errSet = pcall(function() v:SetText(FText(masked)) end)
                            if not okSet and not ST.setTextWarned then
                                ST.setTextWarned = true
                                util.log("[任务UI] 改写进度文字失败: %s", tostring(errSet))
                            end
                        end
                    end
                end
            end
        end
    end

    for _, pn in ipairs(schema.barProps) do
        local ok, v = pcall(function() return w[pn] end)
        if ok and isValidObj(v) then
            collapseWidgetOnce(v)
        end
    end
end

local function dismissLastPlayerLeftWidgets()
    if not ST.active or _G.DGEX_MAP_LOADING or config.suppressLastRaccoonAlertForExterm == false then
        return 0
    end
    local ok, widgets = pcall(FindAllOf, "UI_LastPlayerLeft_C")
    if not ok or not widgets then return 0 end

    local count = 0
    for _, w in pairs(widgets) do
        local name = fullNameOf(w)
        if name and not name:find("Default__", 1, true) then
            local inVp = false
            pcall(function() inVp = (w:IsInViewport() == true) end)
            local vis = 1
            pcall(function() vis = tonumber(w:GetVisibility()) or 0 end)
            if inVp or (vis ~= 1 and vis ~= 2) then
                pcall(function() w:SetVisibility(1) end)
                pcall(function() w:DestroyWidget() end)
                pcall(function() w:RemoveFromParent() end)
                count = count + 1
            end
        end
    end
    return count
end

local function onLastRaccoonAlert(selfParam)
    if _G.DGEX_MAP_LOADING or not ST.active or config.suppressLastRaccoonAlertForExterm == false then return end
    local ok, isLocal = pcall(function()
        local pc = selfParam:get()
        return isValidObj(pc) and pc:IsLocalPlayerController() == true
    end)
    if not ok or not isLocal then return end

    dismissLastPlayerLeftWidgets()
    if type(ExecuteInGameThreadWithDelay) == "function" then
        local activation = ST.activation
        local function sweep()
            if _G.DGEX_STEALTH_DISPATCH == onLastRaccoonAlert and ST.activation == activation then
                dismissLastPlayerLeftWidgets()
            end
        end
        pcall(ExecuteInGameThreadWithDelay, 30, sweep)
        pcall(ExecuteInGameThreadWithDelay, 120, sweep)
    end
    util.log("[Stealth][LastRaccoonAlert] 已屏蔽灭杀员端仅存浣熊提示 (OC_YouAreLastRaccoon)")
end

_G.DGEX_STEALTH_DISPATCH = onLastRaccoonAlert

local function ensureLastRaccoonHook()
    if _G.DGEX_MAP_LOADING or config.suppressLastRaccoonAlertForExterm == false then return end
    if _G.DGEX_STEALTH_HOOKED or type(RegisterHook) ~= "function" then return end

    local ok = pcall(RegisterHook,
        "/Game/BP/BP_PlayerController.BP_PlayerController_C:OC_YouAreLastRaccoon",
        function(selfParam)
            if _G.DGEX_MAP_LOADING then return end
            local dispatch = _G.DGEX_STEALTH_DISPATCH
            if dispatch then pcall(dispatch, selfParam) end
        end)
    if ok then _G.DGEX_STEALTH_HOOKED = true end
end

function M.refresh()
    if not ST.active or _G.DGEX_MAP_LOADING then return end

    if config.suppressLastRaccoonAlertForExterm ~= false then
        if not _G.DGEX_STEALTH_HOOKED then ensureLastRaccoonHook() end
        local count = dismissLastPlayerLeftWidgets()
        if count > 0 then
            util.log("[Stealth][LastRaccoonAlert] 巡检清理灭杀员端仅存浣熊提示 count=%d", count)
        end
    end
    if config.hideOtherRaccoonsUI == false then return end

    pcall(function()
        local raccoons = FindAllOf(config.raccoonClass)
        if not raccoons then return end
        for _, r in pairs(raccoons) do
            if isValidObj(r) then
                local rName = fullNameOf(r)
                local isSelf = (ST.myDriverName ~= nil and rName == ST.myDriverName)
                if isSelf then
                    pcall(function()
                        local nt = r.PlayerNametag
                        if isValidObj(nt) then hideCompOnce(nt) end
                    end)
                else
                    for _, propName in ipairs(HIDE_RACCOON_COMP_PROPS) do
                        pcall(function()
                            local c = r[propName]
                            if isValidObj(c) then hideCompOnce(c) end
                        end)
                    end
                    for _, meshProp in ipairs(XRAY_RACCOON_MESH_PROPS) do
                        pcall(function()
                            local mc = r[meshProp]
                            if isValidObj(mc) then disableCustomDepthOnce(mc) end
                        end)
                    end
                end
            end
        end
    end)

    for _, clsName in ipairs(HIDE_WIDGET_CLASSES) do
        pcall(function()
            local list = FindAllOf(clsName)
            if list then
                for _, w in pairs(list) do
                    if isValidObj(w) then
                        collapseWidgetOnce(w)
                    end
                end
            end
        end)
    end

    if config.hideTaskProgress ~= false then
        for _, clsName in ipairs(TASK_WIDGET_CLASSES) do
            pcall(function()
                local list = FindAllOf(clsName)
                if list then
                    for _, w in pairs(list) do
                        if isValidObj(w) then
                            local fn = fullNameOf(w) or ""
                            local isHud = false
                            pcall(function() isHud = require("hud").isOwnWidget(fn) end)
                            if not fn:find("Default__", 1, true) and not isHud then
                                maskTaskWidget(w, clsName)
                            end
                        end
                    end
                end
            end)
        end
    end
end

function M.enter(myDriverName)
    if _G.DGEX_MAP_LOADING then return end
    ST.active = true
    ST.activation = ST.activation + 1
    ST.myDriverName = myDriverName
    ensureLastRaccoonHook()
    M.refresh()
    if config.hideOtherRaccoonsUI ~= false then
        util.log("已启用灭杀员视角遮蔽（屏蔽其余浣熊名字、透视描边与位置标点）")
    end
end

function M.exit()
    if not ST.active then return end
    for _, entry in pairs(ST.savedComps) do
        if isValidObj(entry.comp) then
            pcall(function() entry.comp:SetVisibility(entry.vis ~= false, true) end)
            pcall(function() entry.comp:SetHiddenInGame(entry.hidden == true, true) end)
        end
    end
    for _, entry in pairs(ST.savedCustomDepth) do
        if isValidObj(entry.comp) then
            pcall(function() entry.comp:SetRenderCustomDepth(entry.customDepth == true) end)
        end
    end
    for _, entry in pairs(ST.savedWidgets) do
        if isValidObj(entry.widget) then
            pcall(function() entry.widget:SetVisibility(entry.vis or 0) end)
        end
    end
    for _, entry in pairs(ST.savedTexts) do
        if isValidObj(entry.comp) then
            local cur = textOf(entry.comp)
            if cur == entry.written then
                pcall(function() entry.comp:SetText(FText(entry.orig)) end)
            end
        end
    end
    ST.savedTexts = {}
    ST.savedComps = {}
    ST.savedCustomDepth = {}
    ST.savedWidgets = {}
    ST.myDriverName = nil
    ST.active = false
    if config.hideOtherRaccoonsUI ~= false then
        util.log("已恢复浣熊名字与位置标记显示")
    end
end

function M.reset()
    ST.savedTexts = {}
    ST.taskProbed = {}
    ST.taskSchema = {}
    ST.savedComps = {}
    ST.savedCustomDepth = {}
    ST.savedWidgets = {}
    ST.myDriverName = nil
    ST.active = false
end

return M
