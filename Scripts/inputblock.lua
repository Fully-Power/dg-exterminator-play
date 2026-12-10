-- DGExterminatorPlay :: inputblock.lua
-- 变身灭杀员期间，在输入源头临时移除浣熊“鼠标左键”映射（原版左键=趴下/站起），退出时恢复。
-- 只影响本机输入；UE4SS 热键（左键攻击）走系统键盘钩子，不受影响。
local util = require("util")

local M = {}

local BLOCK_KEYS = { LeftMouseButton = true }

local B = {
    active = false,
    eiRemoved = {},     -- { {imc=, action=, keyName=} }
    legacyRemoved = {}, -- { {actionName=, keyName=, shift=, ctrl=, alt=, cmd=} }
    logged = false,
}

local function isValidObj(obj)
    if not obj then return false end
    local ok, valid = pcall(function() return obj:IsValid() == true end)
    return ok and valid
end

local function fnameStr(v)
    if v == nil then return nil end
    local ok, s = pcall(function() return v:ToString() end)
    if ok and type(s) == "string" then return s end
    return tostring(v)
end

local function shortName(obj)
    local ok, n = pcall(function() return obj:GetFName():ToString() end)
    return ok and n or "?"
end

local function rebuildEnhancedInput()
    pcall(function()
        local subs = FindAllOf("EnhancedInputLocalPlayerSubsystem")
        if not subs then return end
        for _, s in pairs(subs) do
            if isValidObj(s) then
                pcall(function() s:RequestRebuildControlMappings({}, 0) end)
            end
        end
    end)
end

local function blockEnhancedInput()
    local hits = {}
    pcall(function()
        local imcs = FindAllOf("InputMappingContext")
        if not imcs then return end
        for _, imc in pairs(imcs) do
            if isValidObj(imc) then
                local found = {}
                pcall(function()
                    imc.Mappings:ForEach(function(_, elem)
                        pcall(function()
                            local m = elem:get()
                            local keyName = fnameStr(m.Key.KeyName)
                            if keyName and BLOCK_KEYS[keyName] then
                                local act = m.Action
                                if isValidObj(act) then
                                    found[#found + 1] = { action = act, keyName = keyName }
                                end
                            end
                        end)
                    end)
                end)
                for _, f in ipairs(found) do
                    local ok = pcall(function()
                        imc:UnmapKey(f.action, { KeyName = FName(f.keyName) })
                    end)
                    if ok then
                        B.eiRemoved[#B.eiRemoved + 1] = { imc = imc, action = f.action, keyName = f.keyName }
                        hits[#hits + 1] = string.format("%s:%s", shortName(imc), shortName(f.action))
                    end
                end
            end
        end
    end)
    if #hits > 0 then rebuildEnhancedInput() end
    return hits
end

local function restoreEnhancedInput()
    local n = 0
    for _, r in ipairs(B.eiRemoved) do
        if isValidObj(r.imc) and isValidObj(r.action) then
            local ok = pcall(function()
                r.imc:MapKey(r.action, { KeyName = FName(r.keyName) })
            end)
            if ok then n = n + 1 end
        end
    end
    B.eiRemoved = {}
    if n > 0 then rebuildEnhancedInput() end
    return n
end

local function getInputSettings()
    local s = nil
    pcall(function() s = StaticFindObject("/Script/Engine.Default__InputSettings") end)
    if isValidObj(s) then
        pcall(function()
            local got = s:GetInputSettings()
            if isValidObj(got) then s = got end
        end)
        return s
    end
    return nil
end

local function blockLegacy()
    local hits = {}
    local settings = getInputSettings()
    if not settings then return hits end
    local found = {}
    pcall(function()
        settings.ActionMappings:ForEach(function(_, elem)
            pcall(function()
                local m = elem:get()
                local keyName = fnameStr(m.Key.KeyName)
                if keyName and BLOCK_KEYS[keyName] then
                    found[#found + 1] = {
                        actionName = fnameStr(m.ActionName),
                        keyName = keyName,
                        shift = m.bShift == true, ctrl = m.bCtrl == true,
                        alt = m.bAlt == true, cmd = m.bCmd == true,
                    }
                end
            end)
        end)
    end)
    for _, f in ipairs(found) do
        local ok = pcall(function()
            settings:RemoveActionMapping({
                ActionName = FName(f.actionName), Key = { KeyName = FName(f.keyName) },
                bShift = f.shift, bCtrl = f.ctrl, bAlt = f.alt, bCmd = f.cmd,
            }, true)
        end)
        if ok then
            B.legacyRemoved[#B.legacyRemoved + 1] = f
            hits[#hits + 1] = "Legacy:" .. tostring(f.actionName)
        end
    end
    return hits
end

local function restoreLegacy()
    local n = 0
    local settings = getInputSettings()
    if settings then
        for _, f in ipairs(B.legacyRemoved) do
            local ok = pcall(function()
                settings:AddActionMapping({
                    ActionName = FName(f.actionName), Key = { KeyName = FName(f.keyName) },
                    bShift = f.shift, bCtrl = f.ctrl, bAlt = f.alt, bCmd = f.cmd,
                }, true)
            end)
            if ok then n = n + 1 end
        end
    end
    B.legacyRemoved = {}
    return n
end

--- 变身时调用：移除本机浣熊左键映射
function M.block()
    if B.active then return end
    M.repair()
    B.active = true
    local hits = blockEnhancedInput()
    local legacy = blockLegacy()
    for _, h in ipairs(legacy) do hits[#hits + 1] = h end
    if #hits > 0 then
        util.log("[InputBlock] 已临时移除浣熊左键映射 (%d): %s", #hits, table.concat(hits, ", "))
    else
        util.log("[InputBlock] 未找到可移除的浣熊左键映射（将继续依赖状态锁定兜底）")
    end
end

--- 退出时调用：恢复映射
function M.restore()
    if not B.active then return end
    B.active = false
    local n1 = restoreEnhancedInput()
    local n2 = restoreLegacy()
    util.log("[InputBlock] 已恢复浣熊左键映射 (EnhancedInput=%d, Legacy=%d)", n1, n2)
end

--- 换图/紧急卸载：绝不在 Map Teardown / SeamlessTravel 期间调用 AddActionMapping(..., true) 或 FindAllOf，
--- 只安全清空本机 Lua 状态（正常换图已在 MC_ShowTravelLoading 阶段提前调用 restore()，新图加载后会再由 repair() 兜底补回）
function M.reset()
    -- v0.69：InputMappingContext 是资产对象，换图后依然存在且仍处于被 UnmapKey 的状态。
    -- 这里不能调用 MapKey（Teardown 期间不安全），但必须保留记录，交给新图加载后的 repair() 补回，
    -- 否则硬换图（退回主菜单/掉线）时正在当灭杀员的玩家，之后整局浣熊左键都失效，直到重启游戏。
    if #B.eiRemoved > 0 then
        B.eiPendingRepair = B.eiPendingRepair or {}
        for _, r in ipairs(B.eiRemoved) do
            B.eiPendingRepair[#B.eiPendingRepair + 1] = r
        end
    end
    B.active = false
    B.eiRemoved = {}
    B.legacyRemoved = {}
end

local function imcHasMapping(imc, action, keyName)
    local has = false
    pcall(function()
        local actFull = action:GetFullName()
        imc.Mappings:ForEach(function(_, elem)
            pcall(function()
                local m = elem:get()
                if fnameStr(m.Key.KeyName) == keyName and isValidObj(m.Action) and m.Action:GetFullName() == actFull then
                    has = true
                end
            end)
        end)
    end)
    return has
end

--- 新图就绪后补回 reset() 时未能恢复的 Enhanced Input 左键映射（已存在则跳过，不会重复添加）
local function repairPendingEnhancedInput()
    local pending = B.eiPendingRepair
    if not pending or #pending == 0 then return 0 end
    B.eiPendingRepair = nil
    local n = 0
    for _, r in ipairs(pending) do
        if isValidObj(r.imc) and isValidObj(r.action) and not imcHasMapping(r.imc, r.action, r.keyName) then
            local ok = pcall(function()
                r.imc:MapKey(r.action, { KeyName = FName(r.keyName) })
            end)
            if ok then n = n + 1 end
        end
    end
    if n > 0 then
        rebuildEnhancedInput()
        util.log("[InputBlock] 换图后补回 Enhanced Input 左键映射 %d 条", n)
    end
    return n
end

function M.isActive()
    return B.active
end

-- 已知的原版浣熊左键映射（实测）；若在屏蔽状态下 Ctrl+R 重载导致丢失，启动/变身时自动补回
local KNOWN_LEGACY_LMB = { "Pickup Item / Stand", "Placement Place" }

function M.repair()
    if B.active then return 0 end
    pcall(repairPendingEnhancedInput)
    local settings = getInputSettings()
    if not settings then return 0 end
    local present = {}
    pcall(function()
        settings.ActionMappings:ForEach(function(_, elem)
            pcall(function()
                local m = elem:get()
                if fnameStr(m.Key.KeyName) == "LeftMouseButton" then
                    present[fnameStr(m.ActionName) or ""] = true
                end
            end)
        end)
    end)
    local fixed = {}
    for _, name in ipairs(KNOWN_LEGACY_LMB) do
        if not present[name] then
            local ok = pcall(function()
                settings:AddActionMapping({
                    ActionName = FName(name), Key = { KeyName = FName("LeftMouseButton") },
                    bShift = false, bCtrl = false, bAlt = false, bCmd = false,
                }, true)
            end)
            if ok then fixed[#fixed + 1] = name end
        end
    end
    if #fixed > 0 then
        util.log("[InputBlock] 检测到浣熊左键映射丢失（可能是屏蔽中重载脚本），已自动补回: %s", table.concat(fixed, ", "))
    end
    return #fixed
end

--- 是否确实在输入源头移除了至少一条左键映射
function M.hasBlocked()
    return B.active and (#B.eiRemoved + #B.legacyRemoved) > 0
end

return M
