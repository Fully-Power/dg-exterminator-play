-- DGExterminatorPlay :: telemetry.lua
-- 房主对抗会话的事件计数与战后报告，复用现有游戏线程采样点。
local config = require("config")
local util = require("util")
local hud = require("hud")
local balance = require("balance")

local M = {}
local current, lastSummary, lastCsvPath
local csvRowsWritten = 0

local CSV_HEADER = "timestamp,version,map,mode,total_players,enemy_raccoons,exterm_role,exterm_name,"
    .. "arrival_sec,first_grab_sec,match_sec,grabs,jails,rescues,self_rescues,rage_breaks,face_latches,winner,end_reason"
local WINNER_LABELS = {
    exterminator = "灭杀员获胜",
    raccoons = "浣熊阵营获胜",
    ai_fallback = "原生 AI 接管",
    aborted = "对局中止",
}

function M.isEnabled()
    return not (config.telemetry and config.telemetry.enabled == false)
end

function M.isRecording()
    return M.isEnabled() and current ~= nil and current.active and not current.finalized
end

function M.extractMapName(raw)
    if type(raw) ~= "string" or raw == "" then return "unknown" end
    return raw:match("([^%s./\\:]+):PersistentLevel")
        or raw:match("[/\\](Map_[%w_]+)[%.:]")
        or util.shortName(raw)
end

local function resolveCsvPath()
    local override = os.getenv("DGEX_TELEMETRY_CSV")
    if override and override ~= "" then return override end

    local fileName = (config.telemetry or {}).csvFileName or "dgex_match_telemetry.csv"
    local fallback = "ue4ss\\Mods\\DGExterminatorPlay\\" .. fileName
    local info = debug and debug.getinfo and debug.getinfo(1, "S")
    local modDir = info and info.source:match("^@(.*)[/\\]Scripts[/\\]telemetry%.lua$")
    if modDir then
        local path = modDir .. "\\" .. fileName
        if path ~= fallback then return path, fallback, fileName end
    end
    return fallback, fileName
end

local function csvEscape(value)
    local field = tostring(value)
    if field:find('[,"\r\n]') then
        return '"' .. field:gsub('"', '""') .. '"'
    end
    return field
end

local function secondsField(seconds)
    return (string.format("%.1f", seconds):gsub(",", "."))
end

local function appendCsv(path, row)
    local okOpen, file, openErr = pcall(function() return io.open(path, "a+b") end)
    if not okOpen then return false, file, true end
    if not file then return false, openErr, true end

    local okWrite, writeErr = pcall(function()
        local size = assert(file:seek("end"))
        local prefix = size == 0 and (CSV_HEADER .. "\n") or ""
        assert(file:write(prefix .. row .. "\n"))
    end)
    local okClose, closed, closeErr = pcall(function() return file:close() end)
    if not okWrite then return false, writeErr end
    if not okClose then return false, closed end
    return closed, closeErr
end

local function writeCsv(fields)
    for i, value in ipairs(fields) do
        fields[i] = csvEscape(value)
    end
    local row = table.concat(fields, ",")
    for _, path in ipairs({ resolveCsvPath() }) do
        local written, err, openFailed = appendCsv(path, row)
        if written then
            csvRowsWritten = csvRowsWritten + 1
            lastCsvPath = path
            util.log("[Telemetry][CSV] 已写入 %s (rows=%d)", path, csvRowsWritten)
            return
        end
        util.log("[Telemetry][WARN] CSV 写入失败 path=%s err=%s", path, tostring(err))
        -- 文件一旦打开便不换路径重试，避免写入或关闭失败后重复落盘。
        if not openFailed then return end
    end
end

local function elapsed(match, now)
    return math.max(0.0, now - match.takeoverClock)
end

local function rememberFirstGrab(match)
    if match.firstGrabSec < 0 then
        match.firstGrabSec = elapsed(match, os.clock())
    end
end

function M.startMatch(opts)
    if not M.isEnabled() then return end
    local now = os.clock()
    local mode = opts.mode
    if mode ~= "random" and mode ~= "pick" then mode = "manual" end
    local entered = opts.mapEnteredClock
    local arrival = type(entered) == "number" and entered >= 0 and math.max(0.0, now - entered) or -1.0
    current = {
        active = true,
        finalized = false,
        map = M.extractMapName(opts.map),
        mode = mode,
        totalPlayers = math.max(1, math.floor(tonumber(opts.totalPlayers) or 1)),
        extermRole = opts.driverIsLocal == true and "host" or "client",
        extermName = tostring(opts.extermName or "?"),
        arrivalSec = arrival,
        takeoverClock = now,
        firstGrabSec = -1.0,
        grabs = 0,
        jails = 0,
        rescues = 0,
        selfRescues = 0,
        rageBreaks = 0,
        faceLatches = 0,
        prevCapByPS = {},
        prevCarriedFull = nil,
        prevFaceLatch = false,
        lastFaceLatchClock = -100.0,
    }
    util.log("[Telemetry][Start] map=%s mode=%s players=%d role=%s name=%q arrival=%.1fs",
        current.map, current.mode, current.totalPlayers, current.extermRole, current.extermName, arrival)
end

function M.sampleCarrier(carriedFull)
    if not M.isRecording() then return end
    if carriedFull ~= nil and carriedFull ~= current.prevCarriedFull then
        current.grabs = current.grabs + 1
        rememberFirstGrab(current)
    end
    current.prevCarriedFull = carriedFull
end

function M.sampleFaceLatch(isAttached)
    if not M.isRecording() then return end
    if isAttached == true and not current.prevFaceLatch then
        local now = os.clock()
        if now - current.lastFaceLatchClock >= 1.5 then
            current.faceLatches = current.faceLatches + 1
            current.lastFaceLatchClock = now
        end
    end
    current.prevFaceLatch = isAttached == true
end

local function recordJail(match, psFull)
    if match.prevCapByPS[psFull] == true then return end
    match.prevCapByPS[psFull] = true
    match.jails = match.jails + 1
    rememberFirstGrab(match)
end

function M.onJailEvent(psFull)
    if not M.isRecording() or type(psFull) ~= "string" or psFull == "" then return end
    recordJail(current, psFull)
end

function M.sampleEnemyStates(capByPS, soloRescueActive)
    if not M.isRecording() then return end
    local match = current
    local soloPS = next(capByPS)
    local selfRescuePending = match.selfRescuePending and soloPS ~= nil and next(capByPS, soloPS) == nil
    local playerCount = 1
    for psFull, captured in pairs(capByPS) do
        playerCount = playerCount + 1
        if captured == true then
            recordJail(match, psFull)
        elseif captured == false then
            if match.prevCapByPS[psFull] == true and soloRescueActive ~= true and not selfRescuePending then
                match.rescues = match.rescues + 1
            end
            match.prevCapByPS[psFull] = false
        end
    end
    match.selfRescuePending = false
    match.totalPlayers = math.max(match.totalPlayers, playerCount)
end

function M.onSelfRescue()
    if not M.isRecording() then return end
    current.selfRescues = current.selfRescues + 1
    current.selfRescuePending = true
end

function M.onRageBreak()
    if not M.isRecording() then return end
    current.rageBreaks = current.rageBreaks + 1
end

local function formatMetrics(match, matchSec)
    return string.format("map=%s mode=%s total_players=%d enemy_raccoons=%d exterm_role=%s exterm_name=%q "
        .. "arrival_sec=%.1f first_grab_sec=%.1f match_sec=%.1f grabs=%d jails=%d rescues=%d "
        .. "self_rescues=%d rage_breaks=%d face_latches=%d",
        match.map, match.mode, match.totalPlayers, match.totalPlayers - 1, match.extermRole, match.extermName,
        match.arrivalSec, match.firstGrabSec, matchSec, match.grabs, match.jails, match.rescues,
        match.selfRescues, match.rageBreaks, match.faceLatches)
end

function M.showLastReport()
    local cfg = config.telemetry or {}
    if M.isEnabled() and cfg.showPostMatchHud ~= false and lastSummary then
        local ok, err = pcall(hud.show, lastSummary, tonumber(cfg.hudDurationSec) or 7.0)
        if not ok then util.log("[Telemetry][WARN] HUD 显示失败: %s", tostring(err)) end
    end
end

function M.finishMatch(winner, reason, deferHud)
    if not M.isRecording() then return false end
    local match = current
    match.finalized = true
    match.active = false
    local matchSec = elapsed(match, os.clock())
    local timestamp = os.date("%Y-%m-%d %H:%M:%S")
    local version = tostring(config.version or "?")
    local firstGrab = match.firstGrabSec >= 0 and secondsField(match.firstGrabSec) .. "s" or "无"
    lastSummary = string.format("【战报】%s | %s 1v%d | 时长%.0fs 首抓%s | 抓%d 笼%d 救%d 自救%d 挣脱%d 扑脸%d",
        WINNER_LABELS[winner] or tostring(winner), match.map, match.totalPlayers - 1, matchSec, firstGrab,
        match.grabs, match.jails, match.rescues, match.selfRescues, match.rageBreaks, match.faceLatches)

    util.log("[Telemetry][Match] timestamp=%q version=%s %s winner=%s end_reason=%s balance_tier=%s",
        timestamp, version, formatMetrics(match, matchSec), winner, reason, balance.getProfile().tierTag)
    if (config.telemetry or {}).writeCsv ~= false then
        writeCsv({
            timestamp, version, match.map, match.mode, match.totalPlayers, match.totalPlayers - 1,
            match.extermRole, match.extermName, secondsField(match.arrivalSec), secondsField(match.firstGrabSec),
            secondsField(matchSec), match.grabs, match.jails, match.rescues, match.selfRescues,
            match.rageBreaks, match.faceLatches, winner, reason,
        })
    end
    if not deferHud then M.showLastReport() end
    return true
end

function M.resetActive()
    current = nil
end

function M.logStatus()
    if M.isRecording() then
        util.log("[Telemetry][Stats] %s", formatMetrics(current, elapsed(current, os.clock())))
    else
        util.log("[Telemetry][Stats] %s", M.isEnabled() and "当前无进行中的对抗" or "遥测已关闭")
    end
    if lastSummary then util.log("[Telemetry][Stats] 上一局 %s", lastSummary) end
    util.log("[Telemetry][Stats] CSV %s (rows=%d)", lastCsvPath or resolveCsvPath(), csvRowsWritten)
end

return M
