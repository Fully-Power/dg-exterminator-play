-- DGExterminatorPlay :: hints.lua
-- 灭杀员键位速查卡（F1 一键呼出/关闭）与克制的局内情境微提示（开局/拾取/扛人/被扑脸）。
-- 全程 pcall 保护，仅保存纯标量时间戳与计数，绝不缓存跨图 UObject。
local config = require("config")
local util = require("util")
local hud = require("hud")
local tactical = require("tactical")

local M = {}

local H = {
    keyCardUntilClock = 0.0,
    cardHudSeq = 0,
    lastTakeoverHintClock = -100.0,
    counts = { pickup = 0, carry = 0, rage = 0 },
    lastClock = { pickup = -100.0, carry = -100.0, rage = -100.0 },
}

local LIMITS = {
    pickup = { maxCount = 2, cooldownSec = 30.0 },
    carry  = { maxCount = 2, cooldownSec = 25.0 },
    rage   = { maxCount = 3, cooldownSec = 18.0 },
}

local function nowClock()
    local ok, t = pcall(os.clock)
    return (ok and type(t) == "number") and t or 0.0
end

function M.reset()
    H.keyCardUntilClock = 0.0
    H.cardHudSeq = 0
    H.lastTakeoverHintClock = -100.0
    H.counts.pickup = 0
    H.counts.carry = 0
    H.counts.rage = 0
    H.lastClock.pickup = -100.0
    H.lastClock.carry = -100.0
    H.lastClock.rage = -100.0
end

local function emoteKeyHint()
    local legacyKey = config.keys.emoteMenu or "X"
    if config.nativeEmoteWheel == false then return legacyKey .. "+1~8:动作" end
    return "V/" .. legacyKey .. ":动作"
end

--- 展示键位速查卡（约 5.5 秒）
function M.showKeyCard(isExterm)
    if config.contextualHints == false then return false end
    local dur = 5.5
    local text
    if isExterm then
        text = "[灭杀员键位] 左键/I:抓捕攻击 | H:二连踢/踹门 | Q:捡物/入笼 | Y:投掷 | G:暴怒挣脱 | T:手电"
        if tactical.isEnabled() then text = text .. " | " .. (config.keys.placeTrap or "C") .. ":捕鼠夹" end
        text = text .. " | " .. emoteKeyHint() .. " | F1:关闭"
    else
        local lobbyHint = config.lobbyBossShortcut ~= false and "0 可选玩法/Boss直通" or "0 可选玩法"
        text = "[灭杀员Mod帮助] 房主选任务时可选玩法(1随机/2指定/3原版) | "
            .. lobbyHint .. " | 变身灭杀员后按 F1 查看技能键位"
    end
    local ok, shown = pcall(hud.show, text, dur)
    if not ok or not shown then return false end
    H.cardHudSeq = hud.getSeq()
    H.keyCardUntilClock = nowClock() + dur
    util.log("[Hints] 显示键位速查卡 (isExterm=%s)", tostring(isExterm == true))
    return true
end

--- F1 一键呼出或关闭键位速查卡
function M.toggleKeyCard(isExterm)
    if config.contextualHints == false then return false end
    local now = nowClock()
    if now < H.keyCardUntilClock and hud.isVisible() and hud.getSeq() == H.cardHudSeq then
        H.keyCardUntilClock = 0.0
        pcall(hud.hide)
        util.log("[Hints] 手动关闭键位速查卡")
        return false
    end
    return M.showKeyCard(isExterm)
end

--- 变身接管成功时展示精简核心键位速查
function M.onTakeoverStart(isClient)
    if config.contextualHints == false then return false end
    local now = nowClock()
    if (now - (H.lastTakeoverHintClock or -100.0)) < 5.0 then return false end
    H.lastTakeoverHintClock = now
    local dur = 5.5
    local text = "你已成为灭杀员！左键/I抓捕 | H踹门 | Q捡/Y扔 | G挣脱 | T手电"
    if tactical.isEnabled() then text = text .. " | " .. (config.keys.placeTrap or "C") .. ":捕鼠夹" end
    text = text .. " | " .. emoteKeyHint() .. " | F1键位表"
    local ok, shown = pcall(hud.show, text, dur)
    if not ok or not shown then return false end
    H.cardHudSeq = hud.getSeq()
    H.keyCardUntilClock = now + dur
    util.log("[Hints] 接管核心键位速查已展示 (client=%s)", tostring(isClient == true))
    return true
end

local function tryContextual(kind, text, durationSec)
    if config.contextualHints == false then return false end
    local lim = LIMITS[kind]
    if not lim then return false end
    local cnt = H.counts[kind] or 0
    if cnt >= lim.maxCount then return false end
    local now = nowClock()
    if (now - (H.lastClock[kind] or -100.0)) < lim.cooldownSec then return false end
    H.counts[kind] = cnt + 1
    H.lastClock[kind] = now
    pcall(hud.show, text, durationSec or 3.2)
    util.log("[Hints] 情境提示触发: %s (%d/%d)", tostring(kind), H.counts[kind], lim.maxCount)
    return true
end

function M.onPickedUpItem()
    return tryContextual("pickup", "提示：已捡起物品，按 [Y] 朝准星方向投掷", 3.2)
end

function M.onCarriedRaccoon()
    return tryContextual("carry", "提示：已扛起浣熊，带到铁笼附近自动关押（或按 Q / 左键）", 3.5)
end

function M.onFaceAttackedOrStunned(rageReady)
    if not rageReady then return false end
    return tryContextual("rage", "被缠住了！按 [G] 暴怒挣脱", 3.0)
end

return M
