-- DGExterminatorPlay :: util.lua
-- 日志 / 屏幕提示 / 安全查找等公共工具（完全独立于 DGControls）。
local M = {}

local PREFIX = "[DGExtermPlay] "
local notifySuppressDepth = 0

--- 在静默通知作用域内执行函数：期间 util.notify 只写日志，不在本机屏幕弹出 HUD 提示（避免客机灭杀员技能刷屏房主浣熊）
function M.runQuietNotify(fn)
    if type(fn) ~= "function" then return nil end
    notifySuppressDepth = notifySuppressDepth + 1
    local ok, res = pcall(fn)
    notifySuppressDepth = math.max(0, notifySuppressDepth - 1)
    if not ok then
        M.log("[QuietNotify 异常] %s", tostring(res))
        return nil
    end
    return res
end

--- 写 UE4SS.log
function M.log(fmt, ...)
    local msg
    if select("#", ...) > 0 then
        local ok, formatted = pcall(string.format, fmt, ...)
        msg = ok and formatted or tostring(fmt)
    else
        msg = tostring(fmt)
    end
    print(PREFIX .. msg .. "\n")
end

--- 安全查找本机 PlayerController（先判 IsValid 再访问）
function M.findLocalPC()
    local found = nil
    pcall(function()
        local list = FindAllOf("PlayerController")
        if not list then return end
        for _, pc in pairs(list) do
            local ok, isLocal = pcall(function()
                return pc and pc:IsValid() and pc:IsLocalPlayerController() == true
            end)
            if ok and isLocal then
                found = pc
                return
            end
        end
    end)
    if found and found:IsValid() then return found end

    local fallback = nil
    pcall(function()
        local helpers = require("UEHelpers")
        local pc = helpers.GetPlayerController()
        if pc and pc:IsValid() then fallback = pc end
    end)
    return fallback
end

--- 同时写日志与游戏内屏幕提示（PrintString）
function M.notify(text, color)
    M.log("%s", text)
    if notifySuppressDepth > 0 then return true end
    -- Shipping 版 PrintString 不显示，优先走自建 UMG 提示控件
    local okHud, shown = pcall(function()
        return require("hud").show(text) == true
    end)
    if okHud and shown then return true end
    local ok = pcall(function()
        local pc = M.findLocalPC()
        if not pc or not pc:IsValid() then return end
        local helpers = require("UEHelpers")
        local sys = helpers.GetKismetSystemLibrary()
        sys:PrintString(pc, text, true, false,
            color or { R = 1.0, G = 0.65, B = 0.25, A = 1.0 },
            3.0, FName("DGExtermPlay"))
    end)
    return ok
end

--- "BP_Exterminator_C_2147481800.CapsuleComponent" -> "CapsuleComponent"
function M.shortName(fullName)
    if type(fullName) ~= "string" then return tostring(fullName) end
    local tail = fullName:match("([^%.%:/\\]+)$")
    return tail or fullName
end

function M.trim(text, limit)
    if type(text) ~= "string" then return tostring(text) end
    if #text <= limit then return text end
    return string.sub(text, 1, limit) .. "..."
end

return M
