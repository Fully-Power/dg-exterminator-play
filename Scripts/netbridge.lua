-- DGExterminatorPlay :: netbridge.lua
-- 客机 -> 房主技能指令轻量桥接：复用 UE5 原生 ServerSetSpectatorLocation RPC 携带技能编码与序号，
-- 无需任何额外端口或第三方网络库；房主端钩住该函数解码并去重执行。
-- v0.69 协议扩展（双向向下兼容）：原先恒为 0 的 Rotator 参数改为携带
--   Pitch/Yaw = 客机本地 ControlRotation（服务器拿不到客机镜头朝向，只能拿到角色朝向）
--   Roll      = 协议版本号（v1.01 起优先用 config.protocolVersion；v0.68 及更早的客机为 0）
-- FRotator 在 RPC 中按 16bit/轴压缩并归一到 [0,360)，精度约 0.0055°，整数版本号可无损还原。
local util = require("util")
local config = require("config")

local M = {}

local MAGIC_X = 91827.0

function M.computeProtoFor(verStr, protoNum, decoupleEnabled)
    if decoupleEnabled ~= false and type(protoNum) == "number" then
        local p = math.floor(protoNum + 0.5)
        if p >= 1 and p <= 359 then return p end
    end

    local p = 0
    local v = tonumber(verStr)
    if v then
        p = math.floor(v * 100.0 + 0.5)
    else
        local major, minor, patch = tostring(verStr):match("^(%d+)%.(%d+)%.?(%d*)")
        if major then
            p = tonumber(major) * 100.0 + tonumber(minor) * 10.0 + (tonumber(patch) or 0)
        end
    end
    if p >= 1 and p <= 359 then return math.floor(p) end
    return 0
end

local function computeProto()
    local nc = config.netComp or {}
    return M.computeProtoFor(config.version, config.protocolVersion, nc.decoupleProtocolVersion)
end
M.PROTO = computeProto()

function M.formatProto(p)
    if not p or p <= 0 then return "v0.68 或更早" end
    if p < 100 then return string.format("v0.%02d (proto=%d)", p, p) end
    return string.format("proto=%d", p)
end

local function normDeg180(d)
    if type(d) ~= "number" then return nil end
    d = d % 360.0
    if d > 180.0 then d = d - 360.0 end
    return d
end

local SKILL_TO_CODE = {
    attack     = 1,
    kick       = 2,
    pickUp     = 3,
    throwItem  = 4,
    flashlight = 5,
    rage       = 6,
    placeTrap  = 7,
    emote1     = 11,
    emote2     = 12,
    emote3     = 13,
    emote4     = 14,
    emote5     = 15,
    emote6     = 16,
    emote7     = 17,
    emote8     = 18,
    clientReady = 99,
}

local CODE_TO_SKILL = {
    [1]  = "attack",
    [2]  = "kick",
    [3]  = "pickUp",
    [4]  = "throwItem",
    [5]  = "flashlight",
    [6]  = "rage",
    [7]  = "placeTrap",
    [11] = "emote1",
    [12] = "emote2",
    [13] = "emote3",
    [14] = "emote4",
    [15] = "emote5",
    [16] = "emote6",
    [17] = "emote7",
    [18] = "emote8",
    [99] = "clientReady",
}

local DEDUP_WINDOW = 32
local clientSeq = ((os.time() % 250) * 100) + 1
local pendingResends = {} -- { { code, seq, sendAt, aim }, ... }
local seenSeqByPC = {}    -- pcName -> { ring = {}, set = {}, head = 0 }
local hostCallback = nil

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

local function isDuplicateSeq(pcName, seq)
    local rec = seenSeqByPC[pcName]
    if not rec then
        rec = { ring = {}, set = {}, head = 0 }
        seenSeqByPC[pcName] = rec
    end
    if rec.set[seq] then
        return true
    end
    rec.head = (rec.head % DEDUP_WINDOW) + 1
    local evicted = rec.ring[rec.head]
    if evicted ~= nil then
        rec.set[evicted] = nil
    end
    rec.ring[rec.head] = seq
    rec.set[seq] = true
    return false
end

--- 客机本地读取镜头朝向（本机 PlayerController 的 ControlRotation 在客机端是准确的）
local function readLocalAim(pc)
    local aim = nil
    pcall(function()
        local r = pc:GetControlRotation()
        if r and type(r.Yaw) == "number" then
            aim = { yaw = r.Yaw % 360.0, pitch = (r.Pitch or 0.0) % 360.0 }
        end
    end)
    return aim
end

local function sendPacket(pc, code, seq, aim)
    if not isValidObj(pc) then return false end
    local rot = { Pitch = 0.0, Yaw = 0.0, Roll = 0.0 }
    local nc = config.netComp or {}
    if nc.enabled ~= false then
        rot.Roll = M.PROTO + 0.0
        if aim and nc.sendAim ~= false then
            rot.Pitch = aim.pitch + 0.0
            rot.Yaw = aim.yaw + 0.0
            -- 兼容接收端 (|Yaw|>0.001 or |Pitch|>0.001) 的 sendAim=false 哨兵：正东水平 (0, 0) 偏置 0.005° 防丢失 clientAim
            if math.abs(rot.Yaw) < 0.002 and math.abs(rot.Pitch) < 0.002 then
                rot.Yaw = 0.005
            end
        end
    end
    local ok, err = pcall(function()
        pc:ServerSetSpectatorLocation(
            { X = MAGIC_X, Y = code + 0.0, Z = seq + 0.0 },
            rot)
    end)
    if not ok then
        util.log("[NetBridge] ServerSetSpectatorLocation 发送失败: %s", tostring(err))
    end
    return ok
end

function M.sendSkillFromClient(pc, skillName)
    local code = SKILL_TO_CODE[skillName]
    if not code then return false end
    if not isValidObj(pc) then return false end

    clientSeq = (clientSeq % 30000) + 1
    local seq = clientSeq
    -- 按键瞬间的镜头朝向随包上送（重发包沿用同一朝向，保证幂等）
    local aim = readLocalAim(pc)
    local ok = sendPacket(pc, code, seq, aim)
    local now = os.clock()
    -- 队列化两次幂等重发（房主端滑动窗口去重），使用真实墙钟时间防不同帧率漂移
    pendingResends[#pendingResends + 1] = { code = code, seq = seq, sendAt = now + 0.05, aim = aim }
    pendingResends[#pendingResends + 1] = { code = code, seq = seq, sendAt = now + 0.11, aim = aim }
    if skillName == "clientReady" then
        util.log("[NetBridge] 客机已发送 clientReady 握手 (seq=%d proto=%d ok=%s)", seq, M.PROTO, tostring(ok))
    end
    return ok
end

function M.tickClient(pc)
    if #pendingResends == 0 then return end
    if not isValidObj(pc) then
        pendingResends = {}
        return
    end
    local now = os.clock()
    local nextList = {}
    for _, item in ipairs(pendingResends) do
        if now >= item.sendAt then
            sendPacket(pc, item.code, item.seq, item.aim)
        else
            nextList[#nextList + 1] = item
        end
    end
    pendingResends = nextList
end

function M.resetClient()
    pendingResends = {}
end

function M.resetHost()
    seenSeqByPC = {}
end

local function dispatchIncoming(pcParam, locParam, rotParam)
    if _G.DGEX_MAP_LOADING then return end
    pcall(function()
        if not pcParam or not locParam then return end
        local pc = pcParam:get()
        local loc = locParam:get()
        if not isValidObj(pc) or not loc then return end
        if type(loc.X) ~= "number" or math.abs(loc.X - MAGIC_X) >= 1.5 then return end

        local code = math.floor((loc.Y or 0) + 0.5)
        local seq = math.floor((loc.Z or 0) + 0.5)
        local skillName = CODE_TO_SKILL[code]
        if not skillName then return end

        local pcName = fullNameOf(pc)
        if not pcName then return end
        if isDuplicateSeq(pcName, seq) then return end

        -- 解析 v0.69 扩展字段（旧版客机 Roll=0 -> proto=nil, aim=nil，房主自动回退旧逻辑）
        local meta = { proto = nil, aimYaw = nil, aimPitch = nil }
        pcall(function()
            local rot = rotParam and rotParam:get() or nil
            if not rot then return end
            local roll = tonumber(rot.Roll)
            if roll then
                local p = math.floor((roll % 360.0) + 0.5)
                if p >= 1 and p <= 359 then
                    meta.proto = p
                    local y, pt = tonumber(rot.Yaw), tonumber(rot.Pitch)
                    if y and pt and (math.abs(y) > 0.001 or math.abs(pt) > 0.001) then
                        meta.aimYaw = normDeg180(y)
                        meta.aimPitch = normDeg180(pt)
                    end
                end
            end
        end)

        if _G.DGEX_NETBRIDGE_CALLBACK then
            _G.DGEX_NETBRIDGE_CALLBACK(pc, skillName, meta)
        end
    end)
end

function M.installHostHook(onRemoteSkill)
    hostCallback = onRemoteSkill
    _G.DGEX_NETBRIDGE_CALLBACK = function(pc, skillName, meta)
        if hostCallback then
            hostCallback(pc, skillName, meta)
        end
    end
    -- 每次加载/热重载都刷新分发函数，避免已有 RegisterHook 持有旧模块闭包
    _G.DGEX_NETBRIDGE_DISPATCH = dispatchIncoming

    if _G.DGEX_NETBRIDGE_HOOKED then
        return true
    end
    if type(RegisterHook) ~= "function" then
        util.log("[NetBridge] 警告：RegisterHook 不可用，无法监听客机技能通道")
        return false
    end

    local okHook, errHook = pcall(function()
        RegisterHook("/Script/Engine.PlayerController:ServerSetSpectatorLocation", function(pcParam, locParam, rotParam)
            if _G.DGEX_NETBRIDGE_DISPATCH then
                _G.DGEX_NETBRIDGE_DISPATCH(pcParam, locParam, rotParam)
            end
        end)
    end)

    if okHook then
        _G.DGEX_NETBRIDGE_HOOKED = true
        util.log("[NetBridge] 房主端 ServerSetSpectatorLocation 技能监听已挂接")
        return true
    else
        util.log("[NetBridge] 警告：ServerSetSpectatorLocation 挂接失败: %s", tostring(errHook))
        return false
    end
end

return M
