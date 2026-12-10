-- DGExterminatorPlay :: hud.lua
-- 屏幕提示：Shipping 版游戏会屏蔽 PrintString，因此改为借用游戏自带的 UMG 控件蓝图
-- （动态创建一个实例并写入文字后加到视口），3 秒后自动隐藏。全程 pcall，失败只写日志。
local M = {}

local CANDIDATES = {
    "UI_TaskFeedReadout_C",
    "UI_TutorialTextLine_C",
    "UI_StyledTooltip_C",
    "UI_ShinyAmountPopup_C",
    "UI_Popup_InteractPrompt_C",
    "UI_World_InteractPrompt_C",
    "UI_ToDoTaskProgress_C",
    "UI_ObjectiveProgress_C",
}

local H = {
    widget = nil,
    textComp = nil,
    tried = false,
    failed = false,
    retryTick = 0,
    tick = 0,
    hideTick = 0,
    seq = 0,
    classesLogged = false,
}

local function log(fmt, ...)
    local ok, msg = pcall(string.format, fmt, ...)
    print("[DGExtermPlay] [HUD] " .. (ok and msg or tostring(fmt)) .. "\n")
end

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

local function classNameOf(obj)
    if not isValidObj(obj) then return nil end
    local ok, cls = pcall(function() return obj:GetClass():GetFName():ToString() end)
    return ok and cls or nil
end

--- 在控件蓝图实例的成员变量里找文字控件：优先 *TaskText* > *Text*（排除 Wrapper）> 任意 TextBlock
function M.findTextComp(w)
    local best, bestName, bestScore = nil, nil, -1
    pcall(function()
        w:GetClass():ForEachProperty(function(prop)
            local pn, pc = nil, nil
            pcall(function() pn = prop:GetFName():ToString() end)
            pcall(function() pc = prop:GetClass():GetFName():ToString() end)
            if pn and pc == "ObjectProperty" then
                local ok, v = pcall(function() return w[pn] end)
                if ok and isValidObj(v) then
                    local cn = classNameOf(v)
                    if cn and cn:find("TextBlock", 1, true) then
                        local lo = string.lower(pn)
                        local score = 1
                        if lo:find("wrapper", 1, true) or lo:find("failed", 1, true) then
                            score = 0
                        elseif lo:find("tasktext", 1, true) then
                            score = 3
                        elseif lo:find("text", 1, true) then
                            score = 2
                        end
                        if score > bestScore then
                            best, bestName, bestScore = v, pn, score
                        end
                    end
                end
            end
        end)
    end)
    return best, bestName
end

--- 把借用模板里其它文字清空、进度条隐藏，只留我们的提示文字
local function cleanTemplate(w, keepComp)
    local keepName = nil
    pcall(function() keepName = keepComp:GetFullName() end)
    pcall(function()
        w:GetClass():ForEachProperty(function(prop)
            local pn, pc = nil, nil
            pcall(function() pn = prop:GetFName():ToString() end)
            pcall(function() pc = prop:GetClass():GetFName():ToString() end)
            if not pn or pc ~= "ObjectProperty" then return end
            local ok, v = pcall(function() return w[pn] end)
            if not ok or not isValidObj(v) then return end
            local cn = classNameOf(v) or ""
            local fn = nil
            pcall(function() fn = v:GetFullName() end)
            if fn == keepName then return end
            if cn:find("TextBlock", 1, true) then
                pcall(function() v:SetText(FText("")) end)
            elseif cn:find("ProgressBar", 1, true) or cn == "Image" then
                pcall(function() v:SetVisibility(1) end)
            end
        end)
    end)
end

function M.isOwnWidget(fullName)
    if not fullName or not isValidObj(H.widget) then return false end
    local own = fullNameOf(H.widget)
    return own ~= nil and fullName:sub(1, #own) == own
end

local function tryBuild(pc)
    H.tried = true
    local classes = {}
    local uiNames = {}
    pcall(function()
        local list = FindAllOf("WidgetBlueprintGeneratedClass")
        if not list then return end
        for _, c in pairs(list) do
            if isValidObj(c) then
                local fn = fullNameOf(c) or ""
                local short = fn:match("([^%.]+)$")
                if short and not fn:find("Default__", 1, true) then
                    classes[short] = c
                    if short:sub(1, 3) == "UI_" then uiNames[#uiNames + 1] = short end
                end
            end
        end
    end)
    -- 备用：从已存在的控件实例上取得其类（本作 FindAllOf 枚举不到控件类对象）
    for _, name in ipairs(CANDIDATES) do
        if not classes[name] then
            pcall(function()
                local inst = FindFirstOf(name)
                if isValidObj(inst) then
                    local cls = inst:GetClass()
                    if isValidObj(cls) then
                        classes[name] = cls
                        uiNames[#uiNames + 1] = name .. "(实例)"
                    end
                end
            end)
        end
    end
    if not H.classesLogged then
        H.classesLogged = true
        table.sort(uiNames)
        local s = table.concat(uiNames, ", ")
        if #s > 1800 then s = s:sub(1, 1800) .. "..." end
        log("已加载的 UI 控件类 (%d): %s", #uiNames, s)
    end

    local wbl = nil
    pcall(function() wbl = StaticFindObject("/Script/UMG.Default__WidgetBlueprintLibrary") end)
    if not isValidObj(wbl) then
        log("找不到 WidgetBlueprintLibrary，屏幕提示不可用")
        H.failed = true
        H.retryTick = H.tick + 900
        return false
    end

    for _, name in ipairs(CANDIDATES) do
        local cls = classes[name]
        if cls then
            local ok, w = pcall(function() return wbl:Create(pc, cls, pc) end)
            if ok and isValidObj(w) then
                local tc, propName = M.findTextComp(w)
                if tc then
                    cleanTemplate(w, tc)
                    pcall(function() w:AddToViewport(9999) end)
                    pcall(function() w:SetDesiredSizeInViewport({ X = 1100.0, Y = 90.0 }) end)
                    pcall(function() w:SetPositionInViewport({ X = 80.0, Y = 260.0 }, true) end)
                    pcall(function() w:SetVisibility(1) end)
                    H.widget, H.textComp = w, tc
                    H.failed = false
                    log("屏幕提示使用控件模板 %s 的文字控件 %s", name, tostring(propName))
                    return true
                else
                    log("控件模板 %s 未找到文字控件，尝试下一个", name)
                end
            else
                log("创建控件模板 %s 失败: %s", name, tostring(w))
            end
        end
    end
    log("未找到可用的文字控件模板，稍后重试（期间提示只写入日志）")
    H.failed = true
    H.retryTick = H.tick + 900
    return false
end

--- 显示一条提示；支持可选 durationSec（默认约 3 秒），成功返回 true
function M.show(text, durationSec)
    if not isValidObj(H.widget) or not isValidObj(H.textComp) then
        H.widget, H.textComp = nil, nil
        if H.tried and H.failed and H.tick < H.retryTick then return false end
        local util = require("util")
        local pc = util.findLocalPC()
        if not isValidObj(pc) then return false end
        if not tryBuild(pc) then return false end
    end
    local okSet, errSet = pcall(function() H.textComp:SetText(FText(tostring(text))) end)
    if not okSet then
        if not H.setTextWarned then
            H.setTextWarned = true
            log("SetText 失败（%s），屏幕提示不可用", tostring(errSet))
        end
        return false
    end
    pcall(function() H.widget:SetVisibility(3) end) -- HitTestInvisible：可见但不挡鼠标
    local stayTicks = 190                           -- 默认约 3 秒
    if type(durationSec) == "number" and durationSec > 0 then
        local intervalMs = 16
        pcall(function()
            local cfg = require("config")
            if type(cfg.syncIntervalMs) == "number" and cfg.syncIntervalMs > 0 then
                intervalMs = cfg.syncIntervalMs
            end
        end)
        stayTicks = math.max(15, math.floor(durationSec * 1000.0 / intervalMs))
    end
    H.hideTick = H.tick + stayTicks
    H.seq = H.seq + 1
    return true
end

function M.hide()
    H.hideTick = 0
    if isValidObj(H.widget) then
        pcall(function() H.widget:SetVisibility(1) end)
    end
end

function M.isVisible()
    return H.hideTick > 0 and H.tick < H.hideTick and isValidObj(H.widget)
end

function M.getSeq()
    return H.seq
end

function M.tick()
    H.tick = H.tick + 1
    if H.hideTick > 0 and H.tick >= H.hideTick then
        H.hideTick = 0
        if isValidObj(H.widget) then
            pcall(function() H.widget:SetVisibility(1) end)
        end
    end
end

--- 换图：控件随旧世界销毁，只丢弃引用
function M.reset()
    H.widget = nil
    H.textComp = nil
    H.tried = false
    H.failed = false
    H.retryTick = 0
    H.hideTick = 0
    H.seq = 0
end

return M
