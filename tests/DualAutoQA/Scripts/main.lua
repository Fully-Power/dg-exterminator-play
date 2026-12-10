-- DGExterminatorPlay :: tests/DualAutoQA/Scripts/main.lua
-- Reusable automated QA probe (ONLY staged into DualTest mirrors during tests/run_matrix.ps1 or run_m3_matrix.ps1 runs, never in production pack).
local ROLE = string.upper(os.getenv("DGEX_DUAL_ROLE") or "UNKNOWN")
local SLOT = string.upper(os.getenv("DGEX_QA_SLOT") or ROLE)
local QA_DIR = os.getenv("DGEX_QA_DIR") or ""
local CMD_FILE = QA_DIR .. "/cmd_" .. string.lower(SLOT) .. ".txt"
local RES_FILE = QA_DIR .. "/res_" .. string.lower(SLOT) .. ".txt"

local QA_PING_LOCAL_COUNT = 0
local QA_PING_TEAM_COUNT = 0
local QA_PING_LAST_LOC = "none"
local QA_PING_HOOKED = false

local function log(fmt, ...)
    local ok, s = pcall(string.format, fmt, ...)
    print(string.format("[DualAutoQA][%s] %s\n", SLOT, ok and s or tostring(fmt)))
end

local function isValid(o)
    if not o then return false end
    local ok, v = pcall(function() return o:IsValid() == true end)
    return ok and v
end

local function safeName(o)
    if not isValid(o) then return "nil" end
    local ok, s = pcall(function() return o:GetFullName() end)
    return ok and tostring(s) or "err"
end

local function findLocalPC()
    local list = FindAllOf("PlayerController")
    if not list then return nil end
    for _, pc in pairs(list) do
        local ok, loc = pcall(function() return isValid(pc) and pc:IsLocalPlayerController() == true end)
        if ok and loc then return pc end
    end
    return nil
end

local function execCmd(pc, cmd)
    local ksl = nil
    pcall(function() ksl = StaticFindObject("/Script/Engine.Default__KismetSystemLibrary") end)
    if not isValid(ksl) or not isValid(pc) then return false, "no_ksl_or_pc" end
    local ok, err = pcall(function() ksl:ExecuteConsoleCommand(pc, cmd, pc) end)
    return ok, err
end

local function writeResult(line)
    if #QA_DIR == 0 then return end
    local f = io.open(RES_FILE, "a")
    if f then
        f:write(line .. "\n")
        f:close()
    end
end

local function getExtermAndRaccoons()
    local exterm = nil
    pcall(function()
        local list = FindAllOf("BP_Exterminator_C")
        if list then
            for _, e in pairs(list) do
                if isValid(e) and not string.find(safeName(e), "Default__", 1, true) then
                    exterm = e
                    break
                end
            end
        end
    end)
    local racs = {}
    pcall(function()
        local list = FindAllOf("BP_Raccoon_C")
        if list then
            for _, r in pairs(list) do
                if isValid(r) and not string.find(safeName(r), "Default__", 1, true) then
                    racs[#racs + 1] = r
                end
            end
        end
    end)
    return exterm, racs
end

local function getEnemyAndDriverRaccoon(exterm, racs)
    local driver = nil
    local enemy = nil
    pcall(function()
        if isValid(exterm) then
            local ep = exterm:GetAttachParentActor()
            if isValid(ep) and string.find(safeName(ep), "BP_Raccoon_C", 1, true) then
                driver = ep
            end
        end
    end)
    local driverName = safeName(driver)
    for _, r in ipairs(racs) do
        local rn = safeName(r)
        if rn ~= driverName then
            local hid = false
            pcall(function() hid = (r.bHidden == true) end)
            if not hid then
                enemy = r
                break
            end
        end
    end
    if not isValid(enemy) then
        for _, r in ipairs(racs) do
            if safeName(r) ~= driverName then
                enemy = r
                break
            end
        end
    end
    return driver, enemy
end

local function getCapHalfHeight(actor)
    if not isValid(actor) then return nil end
    local h = nil
    pcall(function()
        local c = actor.CapsuleComponent
        if isValid(c) then h = c:GetScaledCapsuleHalfHeight() end
    end)
    return h
end

local function dumpCameraAndCap(tag)
    local pc = findLocalPC()
    local pawn = nil
    if isValid(pc) then pcall(function() pawn = pc.Pawn end) end
    local exterm = getExtermAndRaccoons()

    local camDist, armLen, offZ, probeSz = "n/a", "n/a", "n/a", "n/a"
    local camToPawn, camToExterm = "n/a", "n/a"
    local myZ, exZ, relZ, myCapH, exCapH, floorZ, sinkCm = "n/a", "n/a", "n/a", "n/a", "n/a", "n/a", "n/a"

    if isValid(pawn) then
        pcall(function() if type(pawn.CameraDistance) == "number" then camDist = string.format("%.1f", pawn.CameraDistance) end end)
        pcall(function()
            local sa = pawn.SpringArm
            if isValid(sa) then
                pcall(function() armLen = string.format("%.1f", sa.TargetArmLength) end)
                pcall(function() offZ = string.format("%.1f", sa.TargetOffset.Z) end)
                pcall(function() probeSz = string.format("%.1f", sa.ProbeSize) end)
            end
        end)
        local pLoc = nil
        pcall(function() pLoc = pawn:K2_GetActorLocation() end)
        local pH = getCapHalfHeight(pawn)
        if pH then myCapH = string.format("%.1f", pH) end
        if pLoc then
            myZ = string.format("%.1f", pLoc.Z)
            pcall(function()
                local pcm = pc.PlayerCameraManager
                if isValid(pcm) then
                    local cLoc = pcm:GetCameraLocation()
                    local dx, dy, dz = cLoc.X - pLoc.X, cLoc.Y - pLoc.Y, cLoc.Z - pLoc.Z
                    camToPawn = string.format("%.1f", math.sqrt(dx*dx + dy*dy + dz*dz))
                    if isValid(exterm) then
                        local eLoc = exterm:K2_GetActorLocation()
                        local edx, edy, edz = cLoc.X - eLoc.X, cLoc.Y - eLoc.Y, cLoc.Z - eLoc.Z
                        camToExterm = string.format("%.1f", math.sqrt(edx*edx + edy*edy + edz*edz))
                    end
                end
            end)
            -- Check floor height via CharacterMovement.CurrentFloor.HitResult.ImpactPoint.Z
            pcall(function()
                local cmc = pawn.CharacterMovement
                if isValid(cmc) and cmc.CurrentFloor and cmc.CurrentFloor.bBlockingHit then
                    local fz = cmc.CurrentFloor.HitResult.ImpactPoint.Z
                    if type(fz) == "number" then
                        floorZ = string.format("%.1f", fz)
                        if isValid(exterm) then
                            local eLoc = exterm:K2_GetActorLocation()
                            local eH = getCapHalfHeight(exterm) or 140.0
                            -- Foot Z = exterm center Z - exterm capsule half height
                            local footZ = eLoc.Z - eH
                            sinkCm = string.format("%.1f", fz - footZ) -- > 25cm means sunk into floor!
                        end
                    end
                end
            end)
        end
    end
    if isValid(exterm) then
        pcall(function()
            local eLoc = exterm:K2_GetActorLocation()
            if eLoc then exZ = string.format("%.1f", eLoc.Z) end
        end)
        pcall(function()
            local root = exterm:K2_GetRootComponent()
            if isValid(root) and root.RelativeLocation then
                relZ = string.format("%.1f", root.RelativeLocation.Z)
            end
        end)
        local eH = getCapHalfHeight(exterm)
        if eH then exCapH = string.format("%.1f", eH) end
    end

    local msg = string.format("CAMCAP[%s] CamDist=%s ArmLen=%s OffZ=%s Probe=%s CamToEx=%s | myZ=%s exZ=%s relZ=%s myCapH=%s exCapH=%s floorZ=%s sinkCm=%s",
        tostring(tag), camDist, armLen, offZ, probeSz, camToExterm, myZ, exZ, relZ, myCapH, exCapH, floorZ, sinkCm)
    log("%s", msg)
    writeResult(msg)
end

local function dumpFlashlightState(tag)
    local exterm = getExtermAndRaccoons()
    if not isValid(exterm) then
        writeResult("FLASHLIGHT[" .. tostring(tag) .. "] no_exterm")
        return
    end
    local flMeshVis, flMeshHid = "n/a", "n/a"
    local flLightVis, flLightHid, flIntensity = "n/a", "n/a", "n/a"
    pcall(function()
        local fm = exterm.Flashlight
        if isValid(fm) then
            pcall(function() flMeshVis = tostring(fm:IsVisible()) end)
            pcall(function() flMeshHid = tostring(fm.bHiddenInGame) end)
        end
    end)
    pcall(function()
        local fl = exterm.FlashlightLight
        if isValid(fl) then
            pcall(function() flLightVis = tostring(fl:IsVisible()) end)
            pcall(function() flLightHid = tostring(fl.bHiddenInGame) end)
            pcall(function() flIntensity = string.format("%.1f", fl.Intensity) end)
        end
    end)
    local msg = string.format("FLASHLIGHT[%s] meshVis=%s meshHid=%s lightVis=%s lightHid=%s intensity=%s",
        tostring(tag), flMeshVis, flMeshHid, flLightVis, flLightHid, flIntensity)
    log("%s", msg)
    writeResult(msg)
end

local function dumpCombatState(tag)
    local exterm, racs = getExtermAndRaccoons()
    local driver, enemy = getEnemyAndDriverRaccoon(exterm, racs)
    local exLoc, carried, arrived = "nil", "nil", "nil"
    local exPos, enPos = nil, nil
    if isValid(exterm) then
        pcall(function()
            local l = exterm:K2_GetActorLocation()
            exPos = l
            exLoc = string.format("(%.0f,%.0f,%.0f)", l.X, l.Y, l.Z)
        end)
        pcall(function() carried = safeName(exterm.CarriedRaccoon) end)
        pcall(function() arrived = tostring(exterm.Arrived) end)
    end
    local eInfo = "none"
    local dist2D = "n/a"
    if isValid(enemy) then
        local loc, rag, rs, cap, esc = "?", "?", "?", "?", "?"
        pcall(function()
            local l = enemy:K2_GetActorLocation()
            enPos = l
            loc = string.format("(%.0f,%.0f,%.0f)", l.X, l.Y, l.Z)
        end)
        if exPos and enPos then
            local dx, dy = enPos.X - exPos.X, enPos.Y - exPos.Y
            dist2D = string.format("%.0f", math.sqrt(dx * dx + dy * dy))
        end
        pcall(function() rag = tostring(enemy.Ragdolled) end)
        pcall(function() rs = tostring(enemy.RaccoonState) end)
        pcall(function()
            local ps = enemy.PlayerState
            if isValid(ps) then
                cap = tostring(ps["HasBeenCaptured?"])
                esc = tostring(ps["Escaped?"])
            end
        end)
        eInfo = string.format("%s(loc=%s,d2=%s,rag=%s,rState=%s,cap=%s,esc=%s)", safeName(enemy), loc, dist2D, rag, rs, cap, esc)
    end
    local dLoc = "nil"
    if isValid(driver) then
        pcall(function()
            local l = driver:K2_GetActorLocation()
            dLoc = string.format("(%.0f,%.0f,%.0f)", l.X, l.Y, l.Z)
        end)
    end
    local msg = string.format("COMBAT[%s] Arrived=%s ExLoc=%s DriverLoc=%s Carried=%s | Enemy=%s",
        tostring(tag), arrived, exLoc, dLoc, carried, eInfo)
    log("%s", msg)
    writeResult(msg)
end

local function spawnAllRaccoons(world)
    if not isValid(world) then return 0, "no_world" end
    local gm = nil
    pcall(function() gm = world.AuthorityGameMode end)
    if not isValid(gm) then return 0, "no_gm" end

    local sx, sy, sz = 2900.0, -3500.0, 820.0
    pcall(function()
        local starts = FindAllOf("PlayerStart")
        if starts then
            for _, ps in pairs(starts) do
                if isValid(ps) and not string.find(safeName(ps), "Default__", 1, true) then
                    local l = ps:K2_GetActorLocation()
                    sx, sy, sz = l.X, l.Y, l.Z + 30.0
                    break
                end
            end
        end
    end)

    local spawned = 0
    local pcs = FindAllOf("PlayerController")
    if pcs then
        for _, p in pairs(pcs) do
            if isValid(p) and not string.find(safeName(p), "Default__", 1, true) then
                local psCheck = nil
                pcall(function() psCheck = p.PlayerState end)
                local curPawn = nil
                pcall(function() curPawn = p.Pawn end)
                local needSpawn = isValid(psCheck)
                if isValid(curPawn) and string.find(safeName(curPawn), "BP_Raccoon_C", 1, true) then
                    needSpawn = false
                end
                if needSpawn then
                    local tf = {
                        Rotation = { X = 0.0, Y = 0.0, Z = 0.0, W = 1.0 },
                        Translation = { X = sx + spawned * 140.0, Y = sy, Z = sz },
                        Scale3D = { X = 1.0, Y = 1.0, Z = 1.0 },
                    }
                    local ok, err = pcall(function() gm:Server_SpawnInRaccoon_Int(p, tf) end)
                    log("Server_SpawnInRaccoon_Int(%s) ok=%s err=%s", safeName(p), tostring(ok), tostring(err))
                    pcall(function()
                        local ps = p.PlayerState
                        if isValid(ps) then ps:EscapeSuccess(false) end
                    end)
                    if ok then spawned = spawned + 1 end
                end
            end
        end
    end
    return spawned, "ok"
end

-- Smooth movement + sprint sampler (one-shot recursive ExecuteInGameThreadWithDelay — NEVER uses infinite LoopInGameThreadWithDelay!)
local moveSampleActive = false
local function runMoveSprintSample()
    if moveSampleActive then return end
    moveSampleActive = true
    local pc = findLocalPC()
    local pawn = isValid(pc) and pc.Pawn or nil
    if not isValid(pawn) then
        moveSampleActive = false
        writeResult("MOVESAMPLE err=no_pawn")
        return
    end
    local startLoc = nil
    pcall(function() startLoc = pawn:K2_GetActorLocation() end)
    local prevLoc = startLoc
    local ticks = 0
    local maxStep = 0.0
    local totalDist = 0.0
    local maxZJump = 0.0
    local fwd = { X = 1.0, Y = 0.0, Z = 0.0 }
    pcall(function() fwd = pawn:GetActorForwardVector() end)
    local lastCheckTick = 0
    local lastCheckDist = 0.0
    local turnCount = 0
    local doneM = false

    local function stepFn()
        if doneM then return end
        ticks = ticks + 1
        if _G.DGEX_MAP_LOADING or (not isValid(pawn)) or ticks > 60 then
            doneM = true
            moveSampleActive = false
            local endLoc = nil
            if (not _G.DGEX_MAP_LOADING) and isValid(pawn) then
                pcall(function() endLoc = pawn:K2_GetActorLocation() end)
            end
            local netDist = 0.0
            if startLoc and endLoc then
                local dx, dy = endLoc.X - startLoc.X, endLoc.Y - startLoc.Y
                netDist = math.sqrt(dx*dx + dy*dy)
            end
            local msg = string.format("MOVESAMPLE ticks=%d totalDist=%.1f netDist=%.1f maxStep=%.1f maxZJump=%.1f",
                ticks - 1, totalDist, netDist, maxStep, maxZJump)
            log("%s", msg)
            writeResult(msg)
            return
        end
        -- If blocked by a wall/furniture in front (moved <12cm in 10 ticks), turn 90 deg into open floor (up to 3 turns)
        if (ticks - lastCheckTick) >= 10 then
            if (totalDist - lastCheckDist) < 12.0 and turnCount < 3 then
                turnCount = turnCount + 1
                fwd = { X = -(fwd.Y or 0.0), Y = (fwd.X or 1.0), Z = 0.0 }
            end
            lastCheckTick = ticks
            lastCheckDist = totalDist
        end
        pcall(function() pawn:AddMovementInput(fwd, 1.0, true) end)
        pcall(function()
            local cur = pawn:K2_GetActorLocation()
            if cur and prevLoc then
                local dx, dy, dz = cur.X - prevLoc.X, cur.Y - prevLoc.Y, math.abs(cur.Z - prevLoc.Z)
                local step = math.sqrt(dx*dx + dy*dy)
                totalDist = totalDist + step
                if step > maxStep then maxStep = step end
                if dz > maxZJump then maxZJump = dz end
                prevLoc = cur
            end
        end)
        if type(ExecuteInGameThreadWithDelay) == "function" then
            pcall(function() ExecuteInGameThreadWithDelay(10, stepFn) end)
        else
            doneM = true
            moveSampleActive = false
            writeResult("MOVESAMPLE err=no_gt_delay")
        end
    end

    if type(ExecuteInGameThreadWithDelay) == "function" then
        pcall(function() ExecuteInGameThreadWithDelay(10, stepFn) end)
    else
        moveSampleActive = false
        writeResult("MOVESAMPLE err=no_gt_delay")
    end
end

local function syncTeleport(actor, isOwner)
    if not isValid(actor) then return false end
    local ssOk = false
    pcall(function()
        local ss = actor.SmoothSync
        if isValid(ss) then
            local ok1 = pcall(function() ss:Teleport() end)
            if not isOwner then
                pcall(function() ss:clearBuffer() end)
            end
            pcall(function() ss:forceStateSendNextFrame() end)
            ssOk = ok1
        end
    end)
    pcall(function() actor:ForceNetUpdate() end)
    return ssOk
end

local function handleCommand(cmd)
    cmd = cmd:gsub("^%s+", ""):gsub("%s+$", "")
    if #cmd == 0 then return end
    log("Executing QA cmd: %s", cmd)
    local pc = findLocalPC()
    local world = isValid(pc) and pc:GetWorld() or nil
    local gs = isValid(world) and world.GameState or nil

    if cmd == "STATUS" then
        local wName = safeName(world)
        local pCount = -1
        local maxPing = -1.0
        if isValid(gs) then
            pcall(function()
                if gs.PlayerArray then
                    pCount = #gs.PlayerArray
                    for i = 1, pCount do
                        local ps = gs.PlayerArray[i]
                        if isValid(ps) then
                            local p = -1.0
                            pcall(function() p = ps:GetPingInMilliseconds() end)
                            if (type(p) ~= "number" or p <= 0) then
                                pcall(function()
                                    if type(ps.CompressedPing) == "number" then p = ps.CompressedPing * 4.0 end
                                end)
                            end
                            if type(p) == "number" and p > maxPing then maxPing = p end
                        end
                    end
                end
            end)
        end
        local exterm, racs = getExtermAndRaccoons()
        local arrived = "nil"
        if isValid(exterm) then pcall(function() arrived = tostring(exterm.Arrived) end) end
        local msg = string.format("STATUS World=%s Players=%d Raccoons=%d Exterm=%s Arrived=%s PingMs=%.1f",
            wName, pCount, #racs, safeName(exterm), arrived, maxPing)
        log("%s", msg)
        writeResult(msg)

    elseif string.sub(cmd, 1, 7) == "DEPART " then
        local targetMap = string.sub(cmd, 8)
        if isValid(gs) then
            local ok, err = pcall(function() gs:ServerAdvanceToNextMap_Int(targetMap) end)
            writeResult("DEPART_OK=" .. tostring(ok) .. " map=" .. targetMap .. " err=" .. tostring(err))
        else
            writeResult("DEPART_ERR=no_gs")
        end

    elseif cmd == "SPAWN_RACCOONS" then
        local n, st = spawnAllRaccoons(world)
        writeResult(string.format("SPAWN_RACCOONS=%d status=%s", n, tostring(st)))

    elseif cmd == "LOAD_MISSION_AND_ARRIVE" then
        if isValid(gs) then
            local ok1, e1 = pcall(function() gs:GameStateDebugID_Int("LoadMapMission") end)
            local ok2, e2 = pcall(function() gs:Debug_DebugForceArrival() end)
            writeResult(string.format("MISSION_ARRIVE ok1=%s ok2=%s e1=%s e2=%s", tostring(ok1), tostring(ok2), tostring(e1), tostring(e2)))
        else
            writeResult("MISSION_ARRIVE_ERR=no_gs")
        end

    elseif string.sub(cmd, 1, 5) == "EXEC " then
        local c = string.sub(cmd, 6)
        local ok, err = execCmd(pc, c)
        writeResult(string.format("EXEC[%s] ok=%s err=%s", c, tostring(ok), tostring(err)))

    elseif cmd == "SHOT" then
        local ok, err = execCmd(pc, "HighResShot 960x540")
        writeResult(string.format("SHOT ok=%s err=%s", tostring(ok), tostring(err)))

    elseif string.sub(cmd, 1, 6) == "CAMCAP" then
        local tag = string.sub(cmd, 8)
        if #tag == 0 then tag = "CHECK" end
        dumpCameraAndCap(tag)

    elseif string.sub(cmd, 1, 10) == "FLASHLIGHT" then
        local tag = string.sub(cmd, 12)
        if #tag == 0 then tag = "CHECK" end
        dumpFlashlightState(tag)

    elseif string.sub(cmd, 1, 6) == "COMBAT" then
        local tag = string.sub(cmd, 8)
        if #tag == 0 then tag = "CHECK" end
        dumpCombatState(tag)

    elseif cmd == "MOVE_SAMPLE" then
        runMoveSprintSample()

    elseif cmd == "CHECK_KEY_API" then
        local ok1, v1 = pcall(function() return pc:IsInputKeyDown({ KeyName = FName("P") }) end)
        local ok2, v2 = pcall(function() return pc:WasInputKeyJustPressed({ KeyName = FName("P") }) end)
        local ok3, v3 = pcall(function() return pc:IsInputKeyDown({ KeyName = FName("LeftMouseButton") }) end)
        local ok4, v4 = pcall(function() return pc:IsInputKeyDown({ KeyName = FName("T") }) end)
        writeResult(string.format("KEY_API P_down=(%s,%s) P_just=(%s,%s) LMB_down=(%s,%s) T_down=(%s,%s)",
            tostring(ok1), tostring(v1), tostring(ok2), tostring(v2), tostring(ok3), tostring(v3), tostring(ok4), tostring(v4)))

    elseif string.sub(cmd, 1, 14) == "TELEPORT_LOCAL" then
        local xs, ys, zs, ys2 = string.match(cmd, "TELEPORT_LOCAL%s+([%-%d%.]+)%s+([%-%d%.]+)%s+([%-%d%.]+)%s*([%-%d%.]*)")
        local tx, ty, tz = tonumber(xs), tonumber(ys), tonumber(zs)
        local tyaw = tonumber(ys2)
        local myPawn = isValid(pc) and pc.Pawn or nil
        if tx and ty and tz and isValid(myPawn) then
            local ssOk = false
            local ok, err = pcall(function()
                pcall(function()
                    local cmc = myPawn.CharacterMovement
                    if isValid(cmc) then cmc.Velocity = { X = 0.0, Y = 0.0, Z = 0.0 } end
                end)
                myPawn:K2_SetActorLocation({ X = tx, Y = ty, Z = tz }, false, {}, true)
                if tyaw then
                    local rot = { Pitch = 0.0, Yaw = tyaw, Roll = 0.0 }
                    pcall(function() myPawn:K2_SetActorRotation(rot, false) end)
                    pcall(function() pc:SetControlRotation(rot) end)
                end
                ssOk = syncTeleport(myPawn, true)
                pcall(function() myPawn:AddMovementInput({ X = 1.0, Y = 0.0, Z = 0.0 }, 0.01, true) end)
            end)
            writeResult(string.format("TELEPORT_LOCAL ok=%s ss=%s pos=%.1f,%.1f,%.1f err=%s", tostring(ok), tostring(ssOk), tx, ty, tz, tostring(err)))
        else
            writeResult("TELEPORT_LOCAL_ERR args=" .. tostring(cmd))
        end

    elseif string.sub(cmd, 1, 15) == "WAIT_ACTOR_NEAR" then
        -- WAIT_ACTOR_NEAR <driver|enemy> <tx> <ty>: require 3 consecutive checks (~120ms) within 160cm so SmoothSync buffer fully flushes!
        local who, xs, ys = string.match(cmd, "WAIT_ACTOR_NEAR%s+(%a+)%s+([%-%d%.]+)%s+([%-%d%.]+)")
        local tx, ty = tonumber(xs), tonumber(ys)
        local tries = 0
        local stable = 0
        local doneW = false
        local function pollNear()
            if doneW then return end
            tries = tries + 1
            local exterm, racs = getExtermAndRaccoons()
            local driver, enemy = getEnemyAndDriverRaccoon(exterm, racs)
            local act = (who == "enemy") and enemy or driver
            local d2 = 99999.0
            if isValid(act) and tx and ty then
                pcall(function()
                    local l = act:K2_GetActorLocation()
                    local dx, dy = l.X - tx, l.Y - ty
                    d2 = math.sqrt(dx * dx + dy * dy)
                end)
            end
            if d2 <= 45.0 then
                stable = stable + 1
            else
                stable = 0
            end
            if stable >= 4 or tries >= 45 then
                doneW = true
                writeResult(string.format("WAIT_ACTOR_NEAR who=%s d2=%.0f tries=%d stable=%d", tostring(who), d2, tries, stable))
                return
            end
            if type(ExecuteInGameThreadWithDelay) == "function" then
                pcall(function() ExecuteInGameThreadWithDelay(40, pollNear) end)
            else
                doneW = true
                writeResult(string.format("WAIT_ACTOR_NEAR who=%s d2=%.0f tries=%d stable=%d", tostring(who), d2, tries, stable))
            end
        end
        pollNear()

    elseif string.sub(cmd, 1, 11) == "PLACE_ENEMY" then
        local distArg = tonumber(string.sub(cmd, 13)) or 110.0
        local exterm, racs = getExtermAndRaccoons()
        local driver, enemy = getEnemyAndDriverRaccoon(exterm, racs)
        if isValid(exterm) and isValid(enemy) then
            local outTx, outTy, outTz, outExYaw = 0.0, 0.0, 0.0, 0.0
            local flipped = false
            local ok, err = pcall(function()
                local exLoc = exterm:K2_GetActorLocation()
                local exFwd = exterm:GetActorForwardVector()
                local eH = getCapHalfHeight(exterm) or 140.0
                local rH = getCapHalfHeight(enemy) or 24.0
                local floorEst = exLoc.Z - eH
                local dirX, dirY = exFwd.X, exFwd.Y
                -- If enemy was knocked down by a prior thrown item or face-latch shakeoff, wake it up BEFORE teleporting so HandleEndRagdoll doesn't snap it back to its old pelvis!
                pcall(function()
                    if enemy.Ragdolled == true then
                        pcall(function() enemy:ExitKnockedOutState_Int() end)
                        pcall(function() enemy:HandleEndRagdoll() end)
                        pcall(function() enemy:MC_EndKnockoutRaccoon() end)
                        pcall(function() enemy.Ragdolled = false end)
                    end
                end)
                -- Avoid launching the raccoon off a high balcony/cliff (e.g. Map_House_01 spawn patio),
                -- but never flip directly toward the Cage (which would instant-jail on Grab #1!)
                pcall(function()
                    local ksl = StaticFindObject("/Script/Engine.Default__KismetSystemLibrary")
                    if isValid(ksl) then
                        local hit = {}
                        local hitOk = ksl:LineTraceSingle(
                            exterm,
                            { X = exLoc.X + dirX * 420.0, Y = exLoc.Y + dirY * 420.0, Z = floorEst + 120.0 },
                            { X = exLoc.X + dirX * 420.0, Y = exLoc.Y + dirY * 420.0, Z = floorEst - 180.0 },
                            0, false, { driver, exterm, enemy }, 0, hit, true,
                            { R = 1, G = 0, B = 0, A = 1 }, { R = 0, G = 1, B = 0, A = 1 }, 0.0
                        )
                        if not hitOk then
                            local flipIntoCage = false
                            pcall(function()
                                local cg = isValid(gs) and gs.CageReference or nil
                                if isValid(cg) then
                                    local cl = cg:K2_GetActorLocation()
                                    local fx2, fy2 = exLoc.X - dirX * 360.0, exLoc.Y - dirY * 360.0
                                    local d2c = math.sqrt((cl.X - fx2)^2 + (cl.Y - fy2)^2)
                                    if d2c < 450.0 then flipIntoCage = true end
                                end
                            end)
                            if not flipIntoCage then
                                dirX, dirY = -dirX, -dirY
                                flipped = true
                            end
                        end
                    end
                end)
                outExYaw = math.deg(math.atan(dirY, dirX))
                local tx = exLoc.X + dirX * distArg
                local ty = exLoc.Y + dirY * distArg
                local tz = floorEst + rH + 15.0
                pcall(function()
                    local curEL = enemy:K2_GetActorLocation()
                    if curEL and type(curEL.Z) == "number" and curEL.Z > tz and (curEL.Z - tz) < 120.0 then
                        tz = curEL.Z + 12.0
                    end
                end)
                outTx, outTy, outTz = tx, ty, tz
                if flipped and isValid(driver) and isValid(pc) and pc.Pawn == driver then
                    local fRot = { Pitch = 0.0, Yaw = outExYaw, Roll = 0.0 }
                    pcall(function() driver:K2_SetActorRotation(fRot, false) end)
                    pcall(function() pc:SetControlRotation(fRot) end)
                end
                if isValid(pc) and pc.Pawn == enemy then
                    pcall(function()
                        local cmc = enemy.CharacterMovement
                        if isValid(cmc) then cmc.Velocity = { X = 0.0, Y = 0.0, Z = 0.0 } end
                    end)
                    enemy:K2_SetActorLocation({ X = tx, Y = ty, Z = tz }, false, {}, true)
                    syncTeleport(enemy, true)
                end
                pcall(function()
                    local ps = enemy.PlayerState
                    if isValid(ps) then
                        if ps["Escaped?"] == true then ps:EscapeSuccess(false) end
                    end
                end)
            end)
            local dPos = "0,0,0"
            if isValid(driver) then
                pcall(function()
                    local dl = driver:K2_GetActorLocation()
                    dPos = string.format("%.1f,%.1f,%.1f", dl.X, dl.Y, dl.Z)
                end)
            end
            writeResult(string.format("PLACE_ENEMY ok=%s pos=%.1f,%.1f,%.1f yaw=%.1f flipped=%s dpos=%s err=%s",
                tostring(ok), outTx, outTy, outTz, outExYaw, tostring(flipped), dPos, tostring(err)))
            dumpCombatState("AFTER_PLACE")
        else
            writeResult("PLACE_ENEMY_ERR exterm=" .. safeName(exterm) .. " enemy=" .. safeName(enemy))
        end

    elseif string.sub(cmd, 1, 14) == "APPROACH_ENEMY" then
        -- Wait up to 2.5s until a flying ragdoll has LANDED on the ground (never trigger at jump apex!), then compute floor spot next to it!
        local distArg = tonumber(string.sub(cmd, 16)) or 95.0
        local ticks = 0
        local prevPos = nil
        local done = false
        local baseFloorZ = nil
        do
            local ex0, rac0 = getExtermAndRaccoons()
            local dr0 = getEnemyAndDriverRaccoon(ex0, rac0)
            if isValid(dr0) then
                pcall(function()
                    local dl0 = dr0:K2_GetActorLocation()
                    local dh0 = getCapHalfHeight(dr0) or 134.0
                    baseFloorZ = dl0.Z - dh0
                end)
            end
        end
        local function doPlace()
            if done then return end
            local exterm, racs = getExtermAndRaccoons()
            local driver, enemy = getEnemyAndDriverRaccoon(exterm, racs)
            if not isValid(driver) or not isValid(enemy) then
                done = true
                writeResult("APPROACH_ENEMY_ERR driver=" .. safeName(driver) .. " enemy=" .. safeName(enemy))
                return
            end
            local eLoc = nil
            pcall(function() eLoc = enemy:K2_GetActorLocation() end)
            local rag = false
            pcall(function() rag = (enemy.Ragdolled == true) end)
            ticks = ticks + 1
            if rag and eLoc and ticks < 30 then
                local needWait = false
                -- Never trigger while raccoon is still airborne above Exterminator's floor level (e.g. Z=1221 at jump apex!)
                if baseFloorZ and eLoc.Z > (baseFloorZ + 120.0) then
                    prevPos = { X = eLoc.X, Y = eLoc.Y, Z = eLoc.Z }
                    needWait = true
                elseif prevPos then
                    local dx = eLoc.X - prevPos.X
                    local dy = eLoc.Y - prevPos.Y
                    local dz = math.abs(eLoc.Z - prevPos.Z)
                    local dxy = math.sqrt(dx * dx + dy * dy)
                    prevPos = { X = eLoc.X, Y = eLoc.Y, Z = eLoc.Z }
                    if dz > 14.0 or dxy > 45.0 then needWait = true end
                else
                    prevPos = { X = eLoc.X, Y = eLoc.Y, Z = eLoc.Z }
                    needWait = true
                end
                if needWait and type(ExecuteInGameThreadWithDelay) == "function" then
                    pcall(function() ExecuteInGameThreadWithDelay(75, doPlace) end)
                    return
                end
            end
            done = true
            local outTx, outTy, outTz, outYaw = 0.0, 0.0, 0.0, 0.0
            local ok, err = pcall(function()
                local dLoc = driver:K2_GetActorLocation()
                local dx, dy = dLoc.X - eLoc.X, dLoc.Y - eLoc.Y
                local len = math.sqrt(dx * dx + dy * dy)
                local ux, uy = -1.0, 0.0
                if len > 1.0 then ux, uy = dx / len, dy / len end
                local dH = getCapHalfHeight(driver) or 134.0
                local rH = getCapHalfHeight(enemy) or 24.0
                local tx = eLoc.X + ux * distArg
                local ty = eLoc.Y + uy * distArg
                local floorZ = eLoc.Z - rH
                if baseFloorZ and floorZ > (baseFloorZ + 120.0) then
                    floorZ = baseFloorZ
                end
                local tz = floorZ + dH + 10.0
                local faceYaw = math.deg(math.atan(eLoc.Y - ty, eLoc.X - tx))
                outTx, outTy, outTz, outYaw = tx, ty, tz, faceYaw
                local lpc = findLocalPC()
                if isValid(lpc) and lpc.Pawn == driver then
                    local faceRot = { Pitch = 0.0, Yaw = faceYaw, Roll = 0.0 }
                    pcall(function()
                        local cmc = driver.CharacterMovement
                        if isValid(cmc) then cmc.Velocity = { X = 0.0, Y = 0.0, Z = 0.0 } end
                    end)
                    driver:K2_SetActorLocation({ X = tx, Y = ty, Z = tz }, false, {}, true)
                    pcall(function() driver:K2_SetActorRotation(faceRot, false) end)
                    pcall(function() lpc:SetControlRotation(faceRot) end)
                    syncTeleport(driver, true)
                end
            end)
            writeResult(string.format("APPROACH_ENEMY ok=%s waitTicks=%d pos=%.1f,%.1f,%.1f yaw=%.1f err=%s", tostring(ok), ticks, outTx, outTy, outTz, outYaw, tostring(err)))
            dumpCombatState("AFTER_APPROACH")
        end
        doPlace()

    elseif string.sub(cmd, 1, 15) == "BRING_NEAR_CAGE" then
        local offDist = tonumber(string.sub(cmd, 17)) or 120.0
        local exterm, racs = getExtermAndRaccoons()
        local driver, enemy = getEnemyAndDriverRaccoon(exterm, racs)
        local cage = nil
        if isValid(gs) then pcall(function() cage = gs.CageReference end) end
        if not isValid(cage) then
            pcall(function()
                local cages = FindAllOf("BP_Cage_C")
                if cages then
                    for _, cg in pairs(cages) do
                        if isValid(cg) and not string.find(safeName(cg), "Default__", 1, true) then
                            cage = cg; break
                        end
                    end
                end
            end)
        end
        if isValid(cage) and isValid(driver) then
            local outTx, outTy, outTz, outYaw = 0.0, 0.0, 0.0, 180.0
            local foundOpen = false
            local traceDiag = "none"
            local ok, err = pcall(function()
                local cLoc = cage:K2_GetActorLocation()
                local curLoc = driver:K2_GetActorLocation()
                local dH = getCapHalfHeight(driver) or 134.0
                -- 8 compass directions; use boolean SphereTraceSingle/LineTraceSingle ONLY (never read FHitResult fields in UE4SS!)
                local dirs8 = {
                    { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 },
                    { 0.7071, 0.7071 }, { 0.7071, -0.7071 }, { -0.7071, 0.7071 }, { -0.7071, -0.7071 },
                }
                local bestX, bestY, bestZ, bestYaw = cLoc.X + offDist, cLoc.Y, cLoc.Z + dH + 15.0, (offDist > 300.0 and 0.0 or 180.0)
                local tOk, tErr = pcall(function()
                    local ksl = StaticFindObject("/Script/Engine.Default__KismetSystemLibrary")
                    if isValid(ksl) then
                        local ignoreList = {}
                        for _, a in ipairs({ driver, exterm, enemy, cage }) do
                            if isValid(a) then ignoreList[#ignoreList + 1] = a end
                        end
                        local c1, c2 = { R = 1, G = 0, B = 0, A = 1 }, { R = 0, G = 1, B = 0, A = 1 }
                        local function isClearSphere(p1, p2, rad)
                            local hit = {}
                            local b = ksl:SphereTraceSingle(driver, p1, p2, rad, 0, false, ignoreList, 0, hit, true, c1, c2, 0.0)
                            return (b == false)
                        end
                        local function isClearCorridor(x1, y1, x2, y2, baseZ)
                            return isClearSphere({ X = x1, Y = y1, Z = baseZ + 75.0 }, { X = x2, Y = y2, Z = baseZ + 75.0 }, 42.0)
                               and isClearSphere({ X = x1, Y = y1, Z = baseZ + 145.0 }, { X = x2, Y = y2, Z = baseZ + 145.0 }, 42.0)
                        end
                        local function hasSolidFloor(px, py, refFloorZ)
                            local hit = {}
                            local b = ksl:LineTraceSingle(driver,
                                { X = px, Y = py, Z = refFloorZ + 100.0 },
                                { X = px, Y = py, Z = refFloorZ - 90.0 },
                                0, false, ignoreList, 0, hit, true, c1, c2, 0.0)
                            return (b == true)
                        end
                        local function hasClearSpot(px, py, refFloorZ)
                            return hasSolidFloor(px, py, refFloorZ)
                               and isClearSphere({ X = px, Y = py, Z = refFloorZ + 75.0 }, { X = px, Y = py, Z = refFloorZ + 185.0 }, 42.0)
                        end

                        local tryDists = (offDist > 300.0) and { offDist, 320.0 } or { offDist, 170.0 }
                        for _, td in ipairs(tryDists) do
                            for _, d in ipairs(dirs8) do
                                local candX = cLoc.X + d[1] * td
                                local candY = cLoc.Y + d[2] * td
                                if hasClearSpot(candX, candY, cLoc.Z) and isClearCorridor(cLoc.X, cLoc.Y, candX, candY, cLoc.Z) then
                                    if offDist > 300.0 then
                                        local fwdX, fwdY = d[1], d[2]
                                        local frontClear = isClearCorridor(candX, candY, candX + fwdX * 320.0, candY + fwdY * 320.0, cLoc.Z)
                                        local frontFloor = hasSolidFloor(candX + fwdX * 260.0, candY + fwdY * 260.0, cLoc.Z)
                                        if frontClear and frontFloor then
                                            bestX, bestY, bestZ = candX, candY, cLoc.Z + dH + 15.0
                                            bestYaw = math.deg(math.atan(fwdY, fwdX))
                                            foundOpen = true
                                            traceDiag = "cage_open"
                                            break
                                        end
                                    else
                                        bestX, bestY, bestZ = candX, candY, cLoc.Z + dH + 15.0
                                        bestYaw = math.deg(math.atan(-d[2], -d[1]))
                                        foundOpen = true
                                        traceDiag = "cage_near"
                                        break
                                    end
                                end
                            end
                            if foundOpen then break end
                        end

                        -- Fallback when cage is walled in (e.g. Map_Office_01B 2F / Map_School_02 cart): stay on current floor & face clearest open direction!
                        if (not foundOpen) and offDist > 300.0 and curLoc then
                            local curFloorZ = curLoc.Z - dH
                            for _, d in ipairs(dirs8) do
                                local fwdClear = isClearCorridor(curLoc.X, curLoc.Y, curLoc.X + d[1] * 340.0, curLoc.Y + d[2] * 340.0, curFloorZ)
                                local fwdFloor = hasSolidFloor(curLoc.X + d[1] * 260.0, curLoc.Y + d[2] * 260.0, curFloorZ)
                                if fwdClear and fwdFloor then
                                    bestX, bestY, bestZ = curLoc.X, curLoc.Y, curLoc.Z
                                    bestYaw = math.deg(math.atan(d[2], d[1]))
                                    foundOpen = true
                                    traceDiag = "stay_cur"
                                    break
                                end
                            end
                        end
                    end
                end)
                if not tOk then traceDiag = "err:" .. tostring(tErr) end
                outTx, outTy, outTz, outYaw = bestX, bestY, bestZ, bestYaw
                pcall(function()
                    if isValid(exterm) then
                        exterm:K2_SetActorRotation({ Pitch = 0.0, Yaw = outYaw, Roll = 0.0 }, false)
                    end
                end)
                if isValid(pc) and pc.Pawn == driver then
                    local fRot = { Pitch = 0.0, Yaw = outYaw, Roll = 0.0 }
                    pcall(function()
                        local cmc = driver.CharacterMovement
                        if isValid(cmc) then cmc.Velocity = { X = 0.0, Y = 0.0, Z = 0.0 } end
                    end)
                    driver:K2_SetActorLocation({ X = outTx, Y = outTy, Z = outTz }, false, {}, true)
                    pcall(function() driver:K2_SetActorRotation(fRot, false) end)
                    pcall(function() pc:SetControlRotation(fRot) end)
                    syncTeleport(driver, true)
                end
            end)
            writeResult(string.format("BRING_CAGE ok=%s open=%s(%s) pos=%.1f,%.1f,%.1f yaw=%.1f cage=%s err=%s", tostring(ok), tostring(foundOpen), tostring(traceDiag), outTx, outTy, outTz, outYaw, safeName(cage), tostring(err)))
        else
            writeResult("BRING_CAGE_ERR cage=" .. safeName(cage) .. " driver=" .. safeName(driver))
        end

    elseif cmd == "RELEASE_FROM_CAGE_1V1" then
        -- Trigger native ReleaseRaccoon / uncage on captured enemy raccoon (simulating 1v1 self-rescue escape!)
        local exterm, racs = getExtermAndRaccoons()
        local _, enemy = getEnemyAndDriverRaccoon(exterm, racs)
        if isValid(enemy) then
            local ok1, e1 = pcall(function() enemy:Server_RaccoonSelfEscape() end)
            pcall(function()
                local ps = enemy.PlayerState
                if isValid(ps) then ps["HasBeenCaptured?"] = false end
            end)
            writeResult(string.format("RELEASE_1V1 ok=%s err=%s", tostring(ok1), tostring(e1)))
            dumpCombatState("AFTER_1V1_RESCUE")
        else
            writeResult("RELEASE_1V1_ERR no_enemy")
        end

    elseif cmd == "PLACE_NEAR_DOOR" then
        local exterm, racs = getExtermAndRaccoons()
        local driver = getEnemyAndDriverRaccoon(exterm, racs)
        local doorClasses = {
            "BP_Door_C", "BP_Door_Office_01_C", "BP_Door_Greenhouse_C", "BP_Door_Shed_C",
            "BP_Door_Hideout_C", "BP_FarmhouseDoor_C", "BP_HouseBasementDoor_C",
            "BP_ToiletDoor_C", "BP_HideoutDoor_Apartment_C", "BP_Door_Office_C",
            "BP_OneWayDoor_C", "BP_OneWayDoor_DoubleDoor_C",
        }
        local foundDoor = nil
        local fallbackDoor = nil
        for _, dc in ipairs(doorClasses) do
            local ds = FindAllOf(dc)
            if ds then
                for _, d in pairs(ds) do
                    if isValid(d) and not string.find(safeName(d), "Default__", 1, true) then
                        local needsKey, isLocked, isOpen = false, false, false
                        pcall(function() needsKey = (d.LockedRequiresKeyItem == true) or (d.IsLockedRequiresKeyItem == true) end)
                        pcall(function() isLocked = (d["doorLocked?"] == true) end)
                        pcall(function() isOpen = (d.doorIsOpen == true) end)
                        if (not needsKey) and (not isLocked) and (not isOpen) then
                            foundDoor = d
                            break
                        elseif not fallbackDoor and (not needsKey) then
                            fallbackDoor = d
                        end
                    end
                end
            end
            if foundDoor then break end
        end
        if not foundDoor then foundDoor = fallbackDoor end
        if isValid(foundDoor) and isValid(driver) then
            local outTx, outTy, outTz, outYaw = 0.0, 0.0, 0.0, 0.0
            local ok, err = pcall(function()
                local dl = foundDoor:K2_GetActorLocation()
                local df = foundDoor:GetActorForwardVector()
                local dH = getCapHalfHeight(driver) or 134.0
                local tx, ty, tz = dl.X + df.X * 130.0, dl.Y + df.Y * 130.0, dl.Z + dH + 10.0
                local faceYaw = math.deg(math.atan(dl.Y - ty, dl.X - tx))
                outTx, outTy, outTz, outYaw = tx, ty, tz, faceYaw
                if isValid(pc) and pc.Pawn == driver then
                    local faceRot = { Pitch = 0.0, Yaw = faceYaw, Roll = 0.0 }
                    driver:K2_SetActorLocation({ X = tx, Y = ty, Z = tz }, false, {}, true)
                    pcall(function() driver:K2_SetActorRotation(faceRot, false) end)
                    pcall(function() pc:SetControlRotation(faceRot) end)
                    syncTeleport(driver, true)
                end
            end)
            writeResult(string.format("PLACE_DOOR ok=%s pos=%.1f,%.1f,%.1f yaw=%.1f door=%s err=%s", tostring(ok), outTx, outTy, outTz, outYaw, safeName(foundDoor), tostring(err)))
        else
            writeResult("PLACE_DOOR_NONE door=" .. safeName(foundDoor))
        end

    elseif cmd == "PLACE_NEAR_ITEM" then
        local exterm = getExtermAndRaccoons()
        local foundItem = nil
        local finalDist = 9999.0
        local items = FindAllOf("BP_PhysicsItem_C")
        if items and isValid(exterm) then
            local exLoc, exFwd, eH = nil, { X = 1.0, Y = 0.0, Z = 0.0 }, 140.0
            pcall(function() exLoc = exterm:K2_GetActorLocation() end)
            pcall(function() exFwd = exterm:GetActorForwardVector() end)
            eH = getCapHalfHeight(exterm) or 140.0
            local tried = 0
            for _, it in pairs(items) do
                if isValid(it) and not string.find(safeName(it), "Default__", 1, true) then
                    local par = nil
                    pcall(function() par = it:GetAttachParentActor() end)
                    if not isValid(par) and exLoc then
                        tried = tried + 1
                        local tx = exLoc.X + exFwd.X * 100.0
                        local ty = exLoc.Y + exFwd.Y * 100.0
                        local tz = (exLoc.Z - eH) + 40.0
                        pcall(function()
                            local root = it:K2_GetRootComponent()
                            if isValid(root) then
                                pcall(function() root:SetPhysicsLinearVelocity({ X = 0.0, Y = 0.0, Z = 0.0 }, false, FName("None")) end)
                            end
                            it:K2_SetActorLocation({ X = tx, Y = ty, Z = tz }, false, {}, true)
                        end)
                        local checkD = 9999.0
                        pcall(function()
                            local nl = it:K2_GetActorLocation()
                            local dx, dy, dz = nl.X - exLoc.X, nl.Y - exLoc.Y, nl.Z - exLoc.Z
                            checkD = math.sqrt(dx*dx + dy*dy + dz*dz)
                        end)
                        if checkD <= 260.0 then
                            foundItem = it
                            finalDist = checkD
                            break
                        end
                        if tried >= 8 then break end
                    end
                end
            end
        end
        if isValid(foundItem) then
            writeResult(string.format("PLACE_ITEM ok=true dist=%.0f item=%s err=nil", finalDist, safeName(foundItem)))
        else
            writeResult("PLACE_ITEM_NONE item=" .. safeName(foundItem))
        end

    elseif cmd == "SIMULATE_FACE_LATCH" then
        local exterm, racs = getExtermAndRaccoons()
        local _, enemy = getEnemyAndDriverRaccoon(exterm, racs)
        if isValid(exterm) and isValid(enemy) then
            local ok, err = pcall(function()
                exterm.ExterminatorIsAttackAttached = true
                enemy.CurrentlyAttachedAttacking = true
            end)
            writeResult("FACE_LATCH ok=" .. tostring(ok) .. " err=" .. tostring(err))
        else
            writeResult("FACE_LATCH_ERR exterm=" .. safeName(exterm) .. " enemy=" .. safeName(enemy))
        end

    elseif cmd == "CHECK_FACE_LATCH" then
        local exterm, racs = getExtermAndRaccoons()
        local _, enemy = getEnemyAndDriverRaccoon(exterm, racs)
        local exAtt, enAtt = "?", "?"
        if isValid(exterm) then pcall(function() exAtt = tostring(exterm.ExterminatorIsAttackAttached) end) end
        if isValid(enemy) then pcall(function() enAtt = tostring(enemy.CurrentlyAttachedAttacking) end) end
        writeResult(string.format("FACE_LATCH_STATE exAtt=%s enAtt=%s", exAtt, enAtt))

    elseif cmd == "MATCH_END_STATE" then
        local won, lost = "?", "?"
        if isValid(gs) then
            pcall(function() won = tostring(gs.RaccoonsWonTheLevel) end)
            pcall(function() lost = tostring(gs.RaccoonsLostTheLevel) end)
        end
        writeResult(string.format("MATCH_END won=%s lost=%s", won, lost))

    elseif cmd == "TRIGGER_RACCOON_WIN" then
        local exterm, racs = getExtermAndRaccoons()
        local _, enemy = getEnemyAndDriverRaccoon(exterm, racs)
        if isValid(enemy) and isValid(gs) then
            local ok, err = pcall(function()
                pcall(function() gs.EscapeOpen = true end)
                local ps = enemy.PlayerState
                if isValid(ps) then ps:EscapeSuccess(true) end
            end)
            writeResult("RACCOON_WIN_TRIGGER ok=" .. tostring(ok) .. " err=" .. tostring(err))
        else
            writeResult("RACCOON_WIN_ERR enemy=" .. safeName(enemy) .. " gs=" .. safeName(gs))
        end

    elseif cmd == "RETRY_MISSION" then
        if isValid(gs) then
            local ok, err = pcall(function() gs:ServerRetryCurrentMission_Int(false) end)
            writeResult("RETRY_OK=" .. tostring(ok) .. " err=" .. tostring(err))
        else
            writeResult("RETRY_ERR=no_gs")
        end

    elseif cmd == "LEAVE_TO_MAINMENU" then
        local ok, err = execCmd(pc, "open MainMenu")
        writeResult("LEAVE_MENU ok=" .. tostring(ok) .. " err=" .. tostring(err))

    elseif cmd == "MAP_SCAN" then
        -- M2 comprehensive map asset & scaling scanner (zero mutation, read-only)
        local doorClsList = {
            "BP_Door_C", "BP_Door_Office_01_C", "BP_Door_Greenhouse_C", "BP_Door_Shed_C",
            "BP_Door_Hideout_C", "BP_FarmhouseDoor_C", "BP_HouseBasementDoor_C",
            "BP_ToiletDoor_C", "BP_HideoutDoor_Apartment_C", "BP_OneWayDoor_C",
            "BP_OneWayDoor_DoubleDoor_C", "BP_BarnDoors_C", "BP_SecurityWingDoors_OneDoor_C",
            "BP_HideoutDoors_C", "BP_VaultDoor_C", "BP_VaultKeyDoor_C",
        }
        local doorParts = {}
        for _, cls in ipairs(doorClsList) do
            local cnt = 0
            pcall(function()
                local list = FindAllOf(cls)
                if list then
                    for _, o in pairs(list) do
                        if isValid(o) and not string.find(safeName(o), "Default__", 1, true) then
                            cnt = cnt + 1
                        end
                    end
                end
            end)
            if cnt > 0 then doorParts[#doorParts + 1] = string.format("%s=%d", cls, cnt) end
        end

        local coopParts = {}
        local coopDoorCls = { "BP_BarnDoors_C", "BP_SecurityWingDoors_C", "BP_SecurityWingDoors_OneDoor_C", "BP_HideoutDoors_C", "BP_VaultDoor_C" }
        local seenCoop = {}
        for _, cls in ipairs(coopDoorCls) do
            pcall(function()
                local list = FindAllOf(cls)
                if list then
                    for _, o in pairs(list) do
                        if isValid(o) then
                            local fn = safeName(o)
                            if (not seenCoop[fn]) and (not string.find(fn, "Default__", 1, true)) then
                                seenCoop[fn] = true
                                local ic, nc, cc = "?", "?", "?"
                                pcall(function() ic = tostring(o.IsCoOpInteractible) end)
                                pcall(function() nc = tostring(o.CoOpInteractible_NeedCustomPlayerCount) end)
                                pcall(function() cc = tostring(o.CoOpInteractible_CustomPlayerCount) end)
                                local short = fn:match("([^%.]+)$") or fn
                                coopParts[#coopParts + 1] = string.format("%s(isCoop=%s,needCust=%s,cust=%s)", short, ic, nc, cc)
                            end
                        end
                    end
                end
            end)
        end

        local numPlayers = -1
        if isValid(gs) then pcall(function() numPlayers = gs.NumOfPlayers end) end

        local function firstLocStr(clsName)
            local out = "none"
            local cnt = 0
            pcall(function()
                local list = FindAllOf(clsName)
                if list then
                    for _, o in pairs(list) do
                        if isValid(o) and not string.find(safeName(o), "Default__", 1, true) then
                            cnt = cnt + 1
                            if out == "none" then
                                local l = o:K2_GetActorLocation()
                                if l then out = string.format("(%.0f,%.0f,%.0f)", l.X, l.Y, l.Z) end
                            end
                        end
                    end
                end
            end)
            return out, cnt
        end

        local cageLoc, cageCnt = firstLocStr("BP_Cage_C")
        local burrowLoc, burrowCnt = firstLocStr("BP_RaccoonBurrow_C")
        local vanLoc, vanCnt = firstLocStr("BP_Van_C")
        local exterm, racs = getExtermAndRaccoons()
        local exLocStr, chaseSpd = "none", "n/a"
        if isValid(exterm) then
            pcall(function()
                local l = exterm:K2_GetActorLocation()
                if l then exLocStr = string.format("(%.0f,%.0f,%.0f)", l.X, l.Y, l.Z) end
            end)
            pcall(function()
                if type(exterm.ChaseSpeed_) == "number" then chaseSpd = string.format("%.0f", exterm.ChaseSpeed_) end
            end)
        end
        local _, joeCnt = firstLocStr("BP_Exterminator_Joe_C")
        local _, npcRacCnt = firstLocStr("BP_MinorAICage_Raccoon_C")

        local alertCls = { "BP_Trap_SecurityCamera_C", "BP_Trap_MotionSensor_C", "BP_FireAlarmSwitch_C", "BP_MilkCow_C", "BP_MinorAI_Chicken_C", "BP_Mousetrap_C" }
        local alertParts = {}
        for _, ac in ipairs(alertCls) do
            local _, acnt = firstLocStr(ac)
            if acnt > 0 then alertParts[#alertParts + 1] = string.format("%s=%d", ac, acnt) end
        end

        local msg = string.format(
            "MAP_SCAN[%s] NumPlayers=%s | Exterm=%s(chase=%s,joe=%d,npcRac=%d) | Cage=%d@%s | Burrow=%d@%s | Van=%d@%s | Doors=[%s] | CoOpDoors=[%s] | Alerts=[%s]",
            ROLE, tostring(numPlayers), exLocStr, chaseSpd, joeCnt, npcRacCnt,
            cageCnt, cageLoc, burrowCnt, burrowLoc, vanCnt, vanLoc,
            table.concat(doorParts, ","), table.concat(coopParts, ","), table.concat(alertParts, ",")
        )
        log("%s", msg)
        writeResult(msg)

    elseif cmd == "TEST_FLOOR_ALERT" then
        -- Trigger native ForceExterminatorToLocation_Int +380cm above Exterminator to verify Tier-1 multi-floor alert pipeline!
        local exterm = getExtermAndRaccoons()
        if isValid(exterm) then
            local ok, err = pcall(function()
                local ctrl = exterm:GetController()
                local l = exterm:K2_GetActorLocation()
                if isValid(ctrl) and l then
                    ctrl:ForceExterminatorToLocation_Int({ X = l.X + 420.0, Y = l.Y, Z = l.Z + 380.0 }, false)
                else
                    error("no_ctrl_or_loc")
                end
            end)
            writeResult(string.format("FLOOR_ALERT ok=%s err=%s", tostring(ok), tostring(err)))
        else
            writeResult("FLOOR_ALERT ok=false err=no_exterm")
        end

    elseif cmd == "REJOIN_HOST" then
        local ok, err = execCmd(pc, "open 127.0.0.1:7777")
        writeResult("REJOIN ok=" .. tostring(ok) .. " err=" .. tostring(err))

    elseif cmd == "M3_INSTALL_PING_SPY" then
        QA_PING_LOCAL_COUNT = 0
        QA_PING_TEAM_COUNT = 0
        QA_PING_LAST_LOC = "none"
        if not QA_PING_HOOKED then
            QA_PING_HOOKED = true
            pcall(function()
                RegisterHook("/Game/BP/BP_PlayerController.BP_PlayerController_C:OC_ExecutePingAtLocation",
                    function(pcP, onlyLocP, locP)
                        pcall(function()
                            local lpc = findLocalPC()
                            local rpc = pcP and pcP:get() or nil
                            if not isValid(lpc) or not isValid(rpc) or safeName(lpc) ~= safeName(rpc) then return end
                            local ol = (onlyLocP and onlyLocP:get() == true)
                            if ol then
                                QA_PING_LOCAL_COUNT = QA_PING_LOCAL_COUNT + 1
                                local lv = locP and locP:get() or nil
                                if lv then QA_PING_LAST_LOC = string.format("(%.0f,%.0f,%.0f)", lv.X or 0, lv.Y or 0, lv.Z or 0) end
                            else
                                QA_PING_TEAM_COUNT = QA_PING_TEAM_COUNT + 1
                            end
                        end)
                    end)
            end)
        end
        writeResult(string.format("M3_PING_SPY[%s] hooked=%s", SLOT, tostring(QA_PING_HOOKED)))

    elseif cmd == "M3_PING_STATS" then
        writeResult(string.format("M3_PING_STATS[%s] localOnly=%d team=%d lastLoc=%s",
            SLOT, QA_PING_LOCAL_COUNT, QA_PING_TEAM_COUNT, QA_PING_LAST_LOC))

    elseif cmd == "M3_DUMP_SCALING" then
        local wgs = nil
        pcall(function()
            local w = pc:GetWorld()
            if isValid(w) then wgs = w.GameState end
        end)
        if not isValid(wgs) then wgs = gs end
        local numP, dbgForce, dbg4Off, fourPAct, paLen, taskCnt = -1, -1, "?", "?", -1, -1
        if isValid(wgs) then
            pcall(function() numP = wgs.NumOfPlayers end)
            pcall(function() dbgForce = wgs.DebugForcePlayerCount end)
            pcall(function() dbg4Off = tostring(wgs.DebugForce4POff) end)
            pcall(function() fourPAct = tostring(wgs.FourPlayerOverridesActive) end)
            pcall(function()
                if wgs.PlayerArray and type(wgs.PlayerArray.GetArrayNum) == "function" then
                    paLen = wgs.PlayerArray:GetArrayNum()
                end
            end)
            pcall(function()
                local cm = wgs.CurrentMission
                if cm then
                    local tasks = cm.Tasks_29_7D7D21B04EE7BB9F5A7A95A5B7A3718A or cm.Tasks
                    if tasks and type(tasks.GetArrayNum) == "function" then taskCnt = tasks:GetArrayNum() end
                end
            end)
        end
        local exterm, racs = getExtermAndRaccoons()
        local coopParts = {}
        local seenCoop = {}
        local coopCls = { "BP_BarnDoors_C", "BP_SecurityWingDoors_C", "BP_SecurityWingDoors_OneDoor_C", "BP_HideoutDoors_C", "BP_VaultDoor_C" }
        for _, cls in ipairs(coopCls) do
            pcall(function()
                local list = FindAllOf(cls)
                if list then
                    for _, o in pairs(list) do
                        if isValid(o) then
                            local fn = safeName(o)
                            if (not seenCoop[fn]) and (not string.find(fn, "Default__", 1, true)) then
                                seenCoop[fn] = true
                                local ic, nc, cc = "?", "?", "?"
                                pcall(function() ic = tostring(o.IsCoOpInteractible) end)
                                pcall(function() nc = tostring(o.CoOpInteractible_NeedCustomPlayerCount) end)
                                pcall(function() cc = tostring(o.CoOpInteractible_CustomPlayerCount) end)
                                local short = fn:match("([^%.]+)$") or fn
                                coopParts[#coopParts + 1] = string.format("%s(isCoop=%s,needCust=%s,cust=%s)", short, ic, nc, cc)
                            end
                        end
                    end
                end
            end)
        end
        writeResult(string.format(
            "M3_SCALING[%s] NumP=%s DbgForce=%s Dbg4Off=%s FourPAct=%s PlayerArr=%s Racs=%d Tasks=%d CoOp=[%s]",
            SLOT, tostring(numP), tostring(dbgForce), dbg4Off, fourPAct, tostring(paLen), #racs, taskCnt, table.concat(coopParts, ";")
        ))

    elseif cmd == "M3_AUDIT_STEALTH" then
        local exterm, racs = getExtermAndRaccoons()
        local driver = getEnemyAndDriverRaccoon(exterm, racs)
        local driverName = safeName(driver)
        local myPawn = nil
        pcall(function() myPawn = pc.Pawn end)
        local myPawnName = safeName(myPawn)
        local iAmDriver = (driverName ~= "nil" and myPawnName == driverName)
        local enemiesTotal, hiddenNt, customDepthOff, visibleNt = 0, 0, 0, 0
        local details = {}
        for _, r in ipairs(racs) do
            local rn = safeName(r)
            if rn ~= driverName and rn ~= myPawnName then
                enemiesTotal = enemiesTotal + 1
                local ntVis, ntHid, cd = true, false, false
                pcall(function()
                    local nt = r.PlayerNametag
                    if isValid(nt) then
                        ntVis = (nt:IsVisible() == true)
                        ntHid = (nt.bHiddenInGame == true)
                    end
                end)
                pcall(function()
                    local m = r.Mesh
                    if isValid(m) then cd = (m.bRenderCustomDepth == true) end
                end)
                if (not ntVis) or ntHid then hiddenNt = hiddenNt + 1 else visibleNt = visibleNt + 1 end
                if not cd then customDepthOff = customDepthOff + 1 end
                local short = rn:match("([^%.]+)$") or rn
                details[#details + 1] = string.format("%s(ntVis=%s,ntHid=%s,cd=%s)", short, tostring(ntVis), tostring(ntHid), tostring(cd))
            end
        end
        writeResult(string.format(
            "M3_STEALTH[%s] isDriver=%s others=%d hiddenNt=%d visNt=%d cdOff=%d details=[%s]",
            SLOT, tostring(iAmDriver), enemiesTotal, hiddenNt, visibleNt, customDepthOff, table.concat(details, ";")
        ))

    elseif cmd == "M3_TEST_COOP_DOOR_OPEN" then
        local exterm, racs = getExtermAndRaccoons()
        local driver = getEnemyAndDriverRaccoon(exterm, racs)
        local driverName = safeName(driver)
        local enemies = {}
        for _, r in ipairs(racs) do
            if safeName(r) ~= driverName then enemies[#enemies + 1] = r end
        end
        table.sort(enemies, function(a, b) return safeName(a) < safeName(b) end)
        local door = nil
        local coopCls = { "BP_BarnDoors_C", "BP_SecurityWingDoors_C", "BP_HideoutDoors_C", "BP_VaultDoor_C" }
        for _, cls in ipairs(coopCls) do
            pcall(function()
                local list = FindAllOf(cls)
                if list then
                    for _, o in pairs(list) do
                        if isValid(o) and not string.find(safeName(o), "Default__", 1, true) then
                            door = o
                            break
                        end
                    end
                end
            end)
            if isValid(door) then break end
        end
        if not isValid(door) or #enemies == 0 then
            writeResult("M3_COOP_DOOR_OPEN err=no_door_or_enemies enemies=" .. tostring(#enemies))
        else
            local dl = nil
            pcall(function() dl = door:K2_GetActorLocation() end)
            local attachedOk = 0
            for idx, r in ipairs(enemies) do
                pcall(function()
                    if dl then
                        r:K2_SetActorLocation({ X = dl.X + (idx - 1) * 55.0, Y = dl.Y, Z = dl.Z + 45.0 }, false, {}, true)
                    end
                    local ps = r.PlayerState
                    if isValid(ps) then
                        pcall(function() r.InCoOpInteractibleState = true end)
                        pcall(function() door:SetCoOpInteractiblePlayerIsWaiting_Int(ps) end)
                        attachedOk = attachedOk + 1
                    end
                end)
            end
            pcall(function() door:HandleCoOpInteractibleLoopFunction() end)
            local reqCust, needCust, isCoop, prog, act, attLen = -1, false, false, 0.0, false, -1
            pcall(function() isCoop = (door.IsCoOpInteractible == true) end)
            pcall(function() needCust = (door.CoOpInteractible_NeedCustomPlayerCount == true) end)
            pcall(function() reqCust = door.CoOpInteractible_CustomPlayerCount end)
            pcall(function() prog = door.CoOpInteractProgress or 0.0 end)
            pcall(function() act = (door.IsActivated == true) end)
            pcall(function()
                if door.CoOpInteractible_PlayersAttached and type(door.CoOpInteractible_PlayersAttached.GetArrayNum) == "function" then
                    attLen = door.CoOpInteractible_PlayersAttached:GetArrayNum()
                end
            end)
            local shortD = (safeName(door):match("([^%.]+)$")) or "door"
            writeResult(string.format(
                "M3_COOP_DOOR_OPEN door=%s enemies=%d sent=%d attLen=%d isCoop=%s needCust=%s reqCust=%s prog=%.2f activated=%s",
                shortD, #enemies, attachedOk, attLen, tostring(isCoop), tostring(needCust), tostring(reqCust), tonumber(prog) or 0.0, tostring(act)
            ))
        end

    elseif cmd == "M3_MULTI_FACE_LATCH" then
        local exterm, racs = getExtermAndRaccoons()
        local driver = getEnemyAndDriverRaccoon(exterm, racs)
        local driverName = safeName(driver)
        local enemies = {}
        for _, r in ipairs(racs) do
            if safeName(r) ~= driverName then enemies[#enemies + 1] = r end
        end
        if isValid(exterm) and #enemies > 0 then
            local exLoc = nil
            pcall(function() exLoc = exterm:K2_GetActorLocation() end)
            pcall(function() exterm.ExterminatorIsAttackAttached = true end)
            local latched = 0
            for i, r in ipairs(enemies) do
                local okR = pcall(function()
                    if exLoc then
                        local ang = (i - 1) * 2.09
                        r:K2_SetActorLocation({ X = exLoc.X + math.cos(ang) * 45.0, Y = exLoc.Y + math.sin(ang) * 45.0, Z = exLoc.Z + 35.0 }, false, {}, true)
                    end
                    r.CurrentlyAttachedAttacking = true
                    pcall(function() r.CurrentlyAttachedAttackingExterminator = exterm end)
                end)
                if okR then latched = latched + 1 end
            end
            writeResult(string.format("M3_MULTI_LATCH ok=true latched=%d/%d", latched, #enemies))
        else
            writeResult("M3_MULTI_LATCH ok=false enemies=" .. tostring(#enemies))
        end

    elseif cmd == "M3_CHECK_MULTI_FACE_LATCH" then
        local exterm, racs = getExtermAndRaccoons()
        local driver = getEnemyAndDriverRaccoon(exterm, racs)
        local driverName = safeName(driver)
        local exAtt = "?"
        local exLoc = nil
        if isValid(exterm) then
            pcall(function() exAtt = tostring(exterm.ExterminatorIsAttackAttached) end)
            pcall(function() exLoc = exterm:K2_GetActorLocation() end)
        end
        local totalEn, stillAtt = 0, 0
        local dists = {}
        for _, r in ipairs(racs) do
            if safeName(r) ~= driverName then
                totalEn = totalEn + 1
                local att = false
                pcall(function() att = (r.CurrentlyAttachedAttacking == true) end)
                if att then stillAtt = stillAtt + 1 end
                local d = -1
                if exLoc then
                    pcall(function()
                        local rl = r:K2_GetActorLocation()
                        local dx, dy = rl.X - exLoc.X, rl.Y - exLoc.Y
                        d = math.floor(math.sqrt(dx*dx + dy*dy))
                    end)
                end
                dists[#dists + 1] = string.format("att=%s@%dcm", tostring(att), d)
            end
        end
        writeResult(string.format("M3_LATCH_STATE exAtt=%s stillAtt=%d/%d [%s]", exAtt, stillAtt, totalEn, table.concat(dists, ",")))

    elseif string.sub(cmd, 1, 16) == "M3_CAPTURE_ENEMY" then
        local targetIdx = tonumber(string.match(cmd, "M3_CAPTURE_ENEMY%s+(%d+)")) or 1
        local exterm, racs = getExtermAndRaccoons()
        local driver = getEnemyAndDriverRaccoon(exterm, racs)
        local driverName = safeName(driver)
        local enemies = {}
        for _, r in ipairs(racs) do
            if safeName(r) ~= driverName then enemies[#enemies + 1] = r end
        end
        table.sort(enemies, function(a, b) return safeName(a) < safeName(b) end)
        local target = enemies[targetIdx]
        local okCap, errCap = false, "no_target"
        if isValid(target) and isValid(exterm) then
            okCap, errCap = pcall(function() target:CaptureRaccoon(exterm) end)
            pcall(function() exterm:ClearCarriedRaccoon_Int() end)
        end
        local wgs = nil
        pcall(function() local w = pc:GetWorld(); if isValid(w) then wgs = w.GameState end end)
        if not isValid(wgs) then wgs = gs end
        local capCnt, escCnt, canSelf, won, lost, cageLen = 0, 0, "?", "?", "?", -1
        for _, r in ipairs(enemies) do
            pcall(function()
                local ps = r.PlayerState
                if isValid(ps) then
                    if ps["HasBeenCaptured?"] == true then capCnt = capCnt + 1 end
                    if ps["Escaped?"] == true then escCnt = escCnt + 1 end
                end
            end)
        end
        if isValid(wgs) then
            pcall(function() canSelf = tostring(wgs.RaccoonsCanSelfEscape) end)
            pcall(function() won = tostring(wgs.RaccoonsWonTheLevel) end)
            pcall(function() lost = tostring(wgs.RaccoonsLostTheLevel) end)
        end
        pcall(function()
            local cages = FindAllOf("BP_Cage_C")
            if cages then
                for _, c in pairs(cages) do
                    if isValid(c) and not string.find(safeName(c), "Default__", 1, true) then
                        if c.CapturedPlayers and type(c.CapturedPlayers.GetArrayNum) == "function" then
                            cageLen = c.CapturedPlayers:GetArrayNum()
                        end
                        break
                    end
                end
            end
        end)
        writeResult(string.format(
            "M3_CAPTURE idx=%d/%d ok=%s err=%s cap=%d esc=%d cageLen=%d selfEsc=%s won=%s lost=%s",
            targetIdx, #enemies, tostring(okCap), tostring(errCap), capCnt, escCnt, cageLen, canSelf, won, lost
        ))

    elseif string.sub(cmd, 1, 14) == "M3_RESCUE_CAGE" then
        local rescuerIdx = tonumber(string.match(cmd, "M3_RESCUE_CAGE%s+(%d+)")) or 2
        local exterm, racs = getExtermAndRaccoons()
        local driver = getEnemyAndDriverRaccoon(exterm, racs)
        local driverName = safeName(driver)
        local enemies = {}
        for _, r in ipairs(racs) do
            if safeName(r) ~= driverName then enemies[#enemies + 1] = r end
        end
        table.sort(enemies, function(a, b) return safeName(a) < safeName(b) end)
        local rescuer = enemies[rescuerIdx]
        local cage = nil
        pcall(function()
            local cages = FindAllOf("BP_Cage_C")
            if cages then
                for _, c in pairs(cages) do
                    if isValid(c) and not string.find(safeName(c), "Default__", 1, true) then cage = c; break end
                end
            end
        end)
        local okRes, errRes = false, "no_cage_or_rescuer"
        if isValid(cage) and isValid(rescuer) then
            local rps = nil
            pcall(function() rps = rescuer.PlayerState end)
            if isValid(rps) then
                okRes, errRes = pcall(function() cage:Server_GenericToollessInteraction(rps) end)
                -- Step freed raccoons clear of cage footprint so subsequent single-capture test won't re-overlap them
                pcall(function()
                    local cl = cage:K2_GetActorLocation()
                    if cl then
                        for i, r in ipairs(enemies) do
                            pcall(function()
                                r:K2_SetActorLocation({ X = cl.X + 420.0 + i * 60.0, Y = cl.Y + 420.0, Z = cl.Z + 80.0 }, false, {}, true)
                            end)
                        end
                    end
                end)
            else
                errRes = "no_rescuer_ps"
            end
        end
        local capCnt, cageLen = 0, -1
        for _, r in ipairs(enemies) do
            pcall(function()
                local ps = r.PlayerState
                if isValid(ps) and ps["HasBeenCaptured?"] == true then capCnt = capCnt + 1 end
            end)
        end
        pcall(function()
            if isValid(cage) and cage.CapturedPlayers and type(cage.CapturedPlayers.GetArrayNum) == "function" then
                cageLen = cage.CapturedPlayers:GetArrayNum()
            end
        end)
        writeResult(string.format("M3_RESCUE rescuer=%d ok=%s err=%s remainCap=%d cageLen=%d",
            rescuerIdx, tostring(okRes), tostring(errRes), capCnt, cageLen))

    elseif string.sub(cmd, 1, 15) == "M3_ESCAPE_ENEMY" then
        local targetIdx = tonumber(string.match(cmd, "M3_ESCAPE_ENEMY%s+(%d+)")) or 1
        local exterm, racs = getExtermAndRaccoons()
        local driver = getEnemyAndDriverRaccoon(exterm, racs)
        local driverName = safeName(driver)
        local enemies = {}
        for _, r in ipairs(racs) do
            if safeName(r) ~= driverName then
                local hasPS = false
                pcall(function() hasPS = isValid(r.PlayerState) end)
                if hasPS then enemies[#enemies + 1] = r end
            end
        end
        table.sort(enemies, function(a, b) return safeName(a) < safeName(b) end)
        local target = enemies[targetIdx]
        local wgs = nil
        pcall(function() local w = pc:GetWorld(); if isValid(w) then wgs = w.GameState end end)
        if not isValid(wgs) then wgs = gs end
        local okEsc, errEsc = false, "no_target"
        if isValid(target) and isValid(wgs) then
            okEsc, errEsc = pcall(function()
                pcall(function() wgs.EscapeOpen = true end)
                local ps = target.PlayerState
                if isValid(ps) then ps:EscapeSuccess(true) end
            end)
        end
        local capCnt, escCnt, won, lost = 0, 0, "?", "?"
        for _, r in ipairs(enemies) do
            pcall(function()
                local ps = r.PlayerState
                if isValid(ps) then
                    if ps["HasBeenCaptured?"] == true then capCnt = capCnt + 1 end
                    if ps["Escaped?"] == true then escCnt = escCnt + 1 end
                end
            end)
        end
        if isValid(wgs) then
            pcall(function() won = tostring(wgs.RaccoonsWonTheLevel) end)
            pcall(function() lost = tostring(wgs.RaccoonsLostTheLevel) end)
        end
        writeResult(string.format(
            "M3_ESCAPE idx=%d/%d ok=%s err=%s cap=%d esc=%d won=%s lost=%s",
            targetIdx, #enemies, tostring(okEsc), tostring(errEsc), capCnt, escCnt, won, lost
        ))

    elseif cmd == "M3_TEST_CONCURRENT_ALERTS" then
        local exterm = getExtermAndRaccoons()
        if isValid(exterm) then
            local ok1, e1 = pcall(function()
                local ctrl = exterm:GetController()
                local l = exterm:K2_GetActorLocation()
                if isValid(ctrl) and l then
                    -- Alert 1: Upper floor (+380cm Z)
                    ctrl:ForceExterminatorToLocation_Int({ X = l.X + 420.0, Y = l.Y, Z = l.Z + 380.0 }, false)
                    -- Alert 2: 0.45s later from >13m away (tests >900cm concurrent multi-source bypass!)
                    ExecuteInGameThreadWithDelay(450, function()
                        pcall(function()
                            if isValid(ctrl) then
                                ctrl:ForceExterminatorToLocation_Int({ X = l.X - 950.0, Y = l.Y + 950.0, Z = l.Z }, false)
                            end
                        end)
                    end)
                else
                    error("no_ctrl_or_loc")
                end
            end)
            writeResult(string.format("M3_CONCURRENT_ALERTS ok=%s err=%s", tostring(ok1), tostring(e1)))
        else
            writeResult("M3_CONCURRENT_ALERTS ok=false err=no_exterm")
        end

    elseif cmd == "M3_FORCE_PLAYERS_CHECK" then
        -- Trigger opening mode menu [1] or directly read ForcePlayers state after takeover
        local wgs = nil
        pcall(function() local w = pc:GetWorld(); if isValid(w) then wgs = w.GameState end end)
        if not isValid(wgs) then wgs = gs end
        local numP, dbgF, dbg4, fpa = -1, -1, "?", "?"
        if isValid(wgs) then
            pcall(function() numP = wgs.NumOfPlayers end)
            pcall(function() dbgF = wgs.DebugForcePlayerCount end)
            pcall(function() dbg4 = tostring(wgs.DebugForce4POff) end)
            pcall(function() fpa = tostring(wgs.FourPlayerOverridesActive) end)
        end
        writeResult(string.format("M3_FP_CHECK NumP=%s DbgForce=%s Dbg4Off=%s FourPAct=%s",
            tostring(numP), tostring(dbgF), dbg4, fpa))

    elseif cmd == "M4_TOGGLE_MISSION_BOARD" then
        local okT, errT = pcall(function()
            pc["Toggle Mission Board Int"](pc, false)
        end)
        local isOpen = false
        pcall(function() isOpen = isValid(pc.MissionSelect_UI) end)
        writeResult(string.format("M4_MISSION_BOARD ok=%s err=%s open=%s",
            tostring(okT), tostring(errT), tostring(isOpen)))

    elseif cmd == "M4_FORCE_VAN_ARRIVAL" then
        local wgs = nil
        pcall(function() local w = pc:GetWorld(); if isValid(w) then wgs = w.GameState end end)
        if not isValid(wgs) then wgs = gs end
        local okV, errV = false, "no_gs"
        if isValid(wgs) then
            okV, errV = pcall(function()
                pcall(function() wgs.ExterminatorArrivalDelay = 1.0 end)
                wgs:server_StartGame(true)
            end)
        end
        writeResult(string.format("M4_VAN_ARRIVAL ok=%s err=%s", tostring(okV), tostring(errV)))

    elseif string.sub(cmd, 1, 15) == "M4_EXTERM_STATE" then
        local tag = string.sub(cmd, 17)
        if #tag == 0 then tag = "CHK" end
        local exterm = getExtermAndRaccoons()
        local wgs = nil
        pcall(function() local w = pc:GetWorld(); if isValid(w) then wgs = w.GameState end end)
        if not isValid(wgs) then wgs = gs end
        local pCnt, numP, won, lost = -1, -1, "?", "?"
        if isValid(wgs) then
            pcall(function() if wgs.PlayerArray then pCnt = #wgs.PlayerArray end end)
            pcall(function() numP = wgs.NumOfPlayers end)
            pcall(function() won = tostring(wgs.RaccoonsWonTheLevel) end)
            pcall(function() lost = tostring(wgs.RaccoonsLostTheLevel) end)
        end
        if not isValid(exterm) then
            writeResult(string.format("M4_EXTERM_STATE[%s] valid=false players=%d numP=%s won=%s lost=%s",
                tag, pCnt, tostring(numP), won, lost))
        else
            local exX, exY, exZ = 0.0, 0.0, 0.0
            local grav, mm, maxSpd, cmcTick, repMove, attPar, carried, brainRun = "?", "?", "?", "?", "?", "nil", "nil", "?"
            pcall(function()
                local l = exterm:K2_GetActorLocation()
                if l then exX, exY, exZ = l.X, l.Y, l.Z end
            end)
            pcall(function()
                local cmc = exterm.CharacterMovement
                if isValid(cmc) then
                    grav = string.format("%.2f", cmc.GravityScale or -1)
                    mm = tostring(cmc.MovementMode)
                    maxSpd = string.format("%.1f", cmc.MaxWalkSpeed or -1)
                    pcall(function() cmcTick = tostring(cmc:IsComponentTickEnabled()) end)
                end
            end)
            pcall(function() repMove = tostring(exterm.bReplicateMovement) end)
            pcall(function() attPar = safeName(exterm:GetAttachParentActor()) end)
            pcall(function() carried = safeName(exterm.CarriedRaccoon) end)
            pcall(function()
                local ctrl = exterm:GetController()
                if isValid(ctrl) and isValid(ctrl.BrainComponent) then
                    brainRun = tostring(ctrl.BrainComponent:IsRunning())
                end
            end)
            writeResult(string.format(
                "M4_EXTERM_STATE[%s] valid=true pos=(%.1f,%.1f,%.1f) grav=%s mm=%s spd=%s cmcTick=%s rep=%s att=%s carried=%s brain=%s players=%d numP=%s won=%s lost=%s",
                tag, exX, exY, exZ, grav, mm, maxSpd, cmcTick, repMove, attPar, carried, brainRun, pCnt, tostring(numP), won, lost
            ))
        end

    elseif cmd == "GET_EXTERM_SPAWN" then
        local exterm, racs = getExtermAndRaccoons()
        local exStr = "nil"
        if isValid(exterm) then
            pcall(function()
                local l = exterm:K2_GetActorLocation()
                if l then exStr = string.format("%.1f,%.1f,%.1f", l.X, l.Y, l.Z) end
            end)
        end
        local myStr = "nil"
        local myPawn = isValid(pc) and pc.Pawn or nil
        if isValid(myPawn) then
            pcall(function()
                local l = myPawn:K2_GetActorLocation()
                if l then myStr = string.format("%.1f,%.1f,%.1f", l.X, l.Y, l.Z) end
            end)
        end
        writeResult(string.format("EXTERM_SPAWN[%s] ex=(%s) my=(%s) racs=%d", SLOT, exStr, myStr, #racs))

    elseif string.sub(cmd, 1, 13) == "SMOOTH_SAMPLE" then
        -- Usage: SMOOTH_SAMPLE <durationSec> <drive|observe> <csvName>
        local durS, modeS, csvName = string.match(cmd, "SMOOTH_SAMPLE%s+([%d%.]+)%s+(%a+)%s+(%S+)")
        local durSec = tonumber(durS) or 6.0
        local mode = (modeS == "observe") and "observe" or "drive"
        local csvPath = QA_DIR .. "/" .. (csvName or ("smooth_" .. string.lower(SLOT) .. ".csv"))

        local function wrap180(a)
            while a > 180.0 do a = a - 360.0 end
            while a < -180.0 do a = a + 360.0 end
            return a
        end

        local exterm = getExtermAndRaccoons()
        local myPawn = isValid(pc) and pc.Pawn or nil
        if not isValid(exterm) then
            writeResult(string.format("SMOOTH_SAMPLE_ERR[%s] no_exterm", SLOT))
        else
            local rows = { "tick,t_ms,dt_ms,px,py,pz,ex,ey,ez,step_xy,step_z,rev_flag,vel_xy,anim_spd,arm_len,cam_dist,cam_yaw,cam_pitch,d_arm,d_yaw,rel_z,mm" }
            local t0 = os.clock()
            local prevClock = t0
            local prevEx, prevEy, prevEz = nil, nil, nil
            local prevArm, prevYaw = nil, nil
            local curYaw = 0.0
            local curPitch = -8.0
            if isValid(pc) then
                pcall(function()
                    local cr = pc:GetControlRotation()
                    if cr then
                        curYaw = cr.Yaw or 0.0
                        curPitch = cr.Pitch or -8.0
                    end
                end)
            end
            local tickIdx = 0
            local totalDist = 0.0
            local lastTurnCheckDist = 0.0
            local lastTurnCheckTick = 0
            local doneS = false
            local turnDegPerTick = 0.75 -- gentle continuous smooth arc (~45 deg/sec)
            local attackedOnce = false
            local kickedOnce = false
            local lightToggled = false

            local function sampleStep()
                if doneS then return end
                local now = os.clock()
                local elapsed = now - t0
                if _G.DGEX_MAP_LOADING or (not isValid(exterm)) or elapsed >= durSec then
                    doneS = true
                    local f = io.open(csvPath, "w")
                    if f then
                        f:write(table.concat(rows, "\n") .. "\n")
                        f:close()
                    end
                    writeResult(string.format("SMOOTH_SAMPLE_DONE[%s] mode=%s ticks=%d elapsed=%.2f totalDist=%.1f csv=%s",
                        SLOT, mode, tickIdx, elapsed, totalDist, tostring(csvName or "")))
                    return
                end

                tickIdx = tickIdx + 1
                local dtMs = (now - prevClock) * 1000.0
                prevClock = now

                local cmdX, cmdY = 0.0, 0.0
                local cmdYawDelta = 0.0
                if mode == "drive" and isValid(pc) and isValid(myPawn) then
                    -- Trigger realistic mid-run actions (attack at 1.8s, flashlight toggle at 3.2s, kick at 4.4s)
                    if not attackedOnce and elapsed >= 1.8 then
                        attackedOnce = true
                        execCmd(pc, "dgex attack")
                    elseif not lightToggled and elapsed >= 3.2 then
                        lightToggled = true
                        execCmd(pc, "dgex light")
                    elseif not kickedOnce and elapsed >= 4.4 then
                        kickedOnce = true
                        execCmd(pc, "dgex kick")
                    end

                    -- Anti-wall-stuck turn if movement stalled over 14 frames
                    if (tickIdx - lastTurnCheckTick) >= 14 then
                        if (totalDist - lastTurnCheckDist) < 18.0 then
                            curYaw = wrap180(curYaw + 95.0)
                            cmdYawDelta = 95.0
                        end
                        lastTurnCheckTick = tickIdx
                        lastTurnCheckDist = totalDist
                    end
                    -- Smooth turn phase between 0.8s and 5.2s
                    if elapsed >= 0.8 and elapsed <= 5.2 and cmdYawDelta == 0.0 then
                        curYaw = wrap180(curYaw + turnDegPerTick)
                        cmdYawDelta = turnDegPerTick
                    end
                    pcall(function()
                        pc:SetControlRotation({ Pitch = curPitch, Yaw = curYaw, Roll = 0.0 })
                    end)
                    local rad = math.rad(curYaw)
                    cmdX, cmdY = math.cos(rad), math.sin(rad)
                    pcall(function()
                        myPawn:AddMovementInput({ X = cmdX, Y = cmdY, Z = 0.0 }, 1.0, true)
                    end)
                end

                local px, py, pz = 0.0, 0.0, 0.0
                local ex, ey, ez = 0.0, 0.0, 0.0
                local velXY, animSpd, armLen, camDist, camYaw, camPitch, relZ, mm = 0.0, -1.0, -1.0, -1.0, 0.0, 0.0, -999.0, -1
                pcall(function()
                    local el = exterm:K2_GetActorLocation()
                    if el then ex, ey, ez = el.X, el.Y, el.Z end
                end)
                local refPawn = myPawn
                if mode == "observe" then
                    pcall(function()
                        local par = exterm:GetAttachParentActor()
                        if isValid(par) then refPawn = par end
                    end)
                end
                if isValid(refPawn) then
                    pcall(function()
                        local pl = refPawn:K2_GetActorLocation()
                        if pl then px, py, pz = pl.X, pl.Y, pl.Z end
                    end)
                    pcall(function()
                        local cmc = refPawn.CharacterMovement
                        if isValid(cmc) then
                            mm = cmc.MovementMode or -1
                            local v = cmc.Velocity
                            if v then velXY = math.sqrt((v.X or 0)^2 + (v.Y or 0)^2) end
                        end
                    end)
                    pcall(function()
                        local arm = refPawn.SpringArm
                        if isValid(arm) and type(arm.TargetArmLength) == "number" then
                            armLen = arm.TargetArmLength
                        end
                    end)
                end
                pcall(function()
                    local mesh = exterm.Mesh
                    if isValid(mesh) then
                        local ai = mesh:GetAnimInstance()
                        if isValid(ai) and type(ai.Speed) == "number" then animSpd = ai.Speed end
                    end
                end)
                pcall(function()
                    local root = exterm:K2_GetRootComponent()
                    if isValid(root) and root.RelativeLocation and type(root.RelativeLocation.Z) == "number" then
                        relZ = root.RelativeLocation.Z
                    end
                end)
                if isValid(pc) then
                    pcall(function()
                        local cr = pc:GetControlRotation()
                        if cr then
                            camYaw = cr.Yaw or 0.0
                            camPitch = cr.Pitch or 0.0
                        end
                    end)
                    pcall(function()
                        local pcm = pc.PlayerCameraManager
                        if isValid(pcm) then
                            local cl = pcm:GetCameraLocation()
                            if cl then
                                camDist = math.sqrt((cl.X - ex)^2 + (cl.Y - ey)^2 + (cl.Z - ez)^2)
                            end
                        end
                    end)
                end

                local stepXY, stepZ, revFlag = 0.0, 0.0, 0
                if prevEx ~= nil then
                    local dx, dy = ex - prevEx, ey - prevEy
                    stepXY = math.sqrt(dx * dx + dy * dy)
                    stepZ = math.abs(ez - prevEz)
                    totalDist = totalDist + stepXY
                    if mode == "drive" and stepXY >= 8.0 and (cmdX ~= 0.0 or cmdY ~= 0.0) then
                        local dot = (dx * cmdX + dy * cmdY) / stepXY
                        if dot < -0.40 then revFlag = 1 end
                    end
                end
                prevEx, prevEy, prevEz = ex, ey, ez

                local dArm = 0.0
                if prevArm ~= nil and armLen >= 0.0 then dArm = math.abs(armLen - prevArm) end
                if armLen >= 0.0 then prevArm = armLen end

                local dYaw = 0.0
                if prevYaw ~= nil then
                    local rawDYaw = math.abs(wrap180(camYaw - prevYaw))
                    dYaw = math.max(0.0, rawDYaw - math.abs(cmdYawDelta) - 2.0)
                end
                prevYaw = camYaw

                rows[#rows + 1] = string.format("%d,%.1f,%.2f,%.1f,%.1f,%.1f,%.1f,%.1f,%.1f,%.2f,%.2f,%d,%.1f,%.1f,%.1f,%.1f,%.2f,%.2f,%.2f,%.2f,%.2f,%d",
                    tickIdx, elapsed * 1000.0, dtMs, px, py, pz, ex, ey, ez, stepXY, stepZ, revFlag,
                    velXY, animSpd, armLen, camDist, camYaw, camPitch, dArm, dYaw, relZ, mm)

                if type(ExecuteInGameThreadWithDelay) == "function" then
                    pcall(function() ExecuteInGameThreadWithDelay(8, sampleStep) end)
                else
                    doneS = true
                    writeResult(string.format("SMOOTH_SAMPLE_ERR[%s] no_gt_delay", SLOT))
                end
            end

            if type(ExecuteInGameThreadWithDelay) == "function" then
                pcall(function() ExecuteInGameThreadWithDelay(8, sampleStep) end)
            else
                writeResult(string.format("SMOOTH_SAMPLE_ERR[%s] no_gt_delay", SLOT))
            end
        end

    elseif string.sub(cmd, 1, 12) == "CLIP_CAPTURE" then
        -- Usage: CLIP_CAPTURE <durationSec> <fps> — drives Exterminator & fires native UE5 `Shot` frames for ffmpeg MP4 stitching
        local durS, fpsS = string.match(cmd, "CLIP_CAPTURE%s+([%d%.]+)%s+([%d%.]+)")
        local durSec = tonumber(durS) or 5.0
        local fps = math.max(4.0, math.min(15.0, tonumber(fpsS) or 10.0))
        local shotInterval = 1.0 / fps
        local myPawn = isValid(pc) and pc.Pawn or nil
        if not isValid(pc) or not isValid(myPawn) then
            writeResult(string.format("CLIP_CAPTURE_ERR[%s] no_pawn", SLOT))
        else
            local t0 = os.clock()
            local nextShotAt = 0.0
            local shotsSent = 0
            local curYaw = 0.0
            pcall(function()
                local cr = pc:GetControlRotation()
                if cr and type(cr.Yaw) == "number" then curYaw = cr.Yaw end
            end)
            local attacked, lighted, kicked = false, false, false
            local doneC = false
            local function clipStep()
                if doneC then return end
                local elapsed = os.clock() - t0
                if _G.DGEX_MAP_LOADING or (not isValid(myPawn)) or elapsed >= durSec then
                    doneC = true
                    writeResult(string.format("CLIP_CAPTURE_DONE[%s] shots=%d elapsed=%.2f", SLOT, shotsSent, elapsed))
                    return
                end
                curYaw = curYaw + 0.9
                if curYaw > 180.0 then curYaw = curYaw - 360.0 end
                pcall(function() pc:SetControlRotation({ Pitch = -8.0, Yaw = curYaw, Roll = 0.0 }) end)
                local rad = math.rad(curYaw)
                pcall(function() myPawn:AddMovementInput({ X = math.cos(rad), Y = math.sin(rad), Z = 0.0 }, 1.0, true) end)
                if not attacked and elapsed >= 1.2 then
                    attacked = true
                    execCmd(pc, "dgex attack")
                elseif not lighted and elapsed >= 2.6 then
                    lighted = true
                    execCmd(pc, "dgex light")
                elseif not kicked and elapsed >= 3.8 then
                    kicked = true
                    execCmd(pc, "dgex kick")
                end
                if elapsed >= nextShotAt then
                    nextShotAt = nextShotAt + shotInterval
                    execCmd(pc, "Shot")
                    shotsSent = shotsSent + 1
                end
                if type(ExecuteInGameThreadWithDelay) == "function" then
                    pcall(function() ExecuteInGameThreadWithDelay(10, clipStep) end)
                else
                    doneC = true
                    writeResult(string.format("CLIP_CAPTURE_DONE[%s] shots=%d elapsed=%.2f", SLOT, shotsSent, elapsed))
                end
            end
            if type(ExecuteInGameThreadWithDelay) == "function" then
                pcall(function() ExecuteInGameThreadWithDelay(10, clipStep) end)
            else
                writeResult(string.format("CLIP_CAPTURE_ERR[%s] no_gt_delay", SLOT))
            end
        end

    elseif cmd == "NATIVE_POUNCE_START" then
        local exterm, racs = getExtermAndRaccoons()
        local _, enemy = getEnemyAndDriverRaccoon(exterm, racs)
        if isValid(exterm) and isValid(enemy) then
            local ok, err = pcall(function()
                enemy.CurrentlyAttachedAttacking = true
                exterm:SetExterminatorAttackAttached_Int(true, enemy)
            end)
            writeResult(string.format("NATIVE_POUNCE_START ok=%s err=%s", tostring(ok), tostring(err)))
        else
            writeResult(string.format("NATIVE_POUNCE_START_ERR exterm=%s enemy=%s", safeName(exterm), safeName(enemy)))
        end

    elseif cmd == "NATIVE_POUNCE_END" then
        local exterm, racs = getExtermAndRaccoons()
        local _, enemy = getEnemyAndDriverRaccoon(exterm, racs)
        if isValid(exterm) then
            local ok, err = pcall(function()
                if isValid(enemy) then enemy.CurrentlyAttachedAttacking = false end
                exterm:SetExterminatorAttackAttached_Int(false, enemy)
            end)
            writeResult(string.format("NATIVE_POUNCE_END ok=%s err=%s", tostring(ok), tostring(err)))
        else
            writeResult("NATIVE_POUNCE_END_ERR no_exterm")
        end

    elseif string.sub(cmd, 1, 15) == "SAMPLE_IDLE_YAW" then
        local durS = string.match(cmd, "SAMPLE_IDLE_YAW%s+([%d%.]+)")
        local durSec = tonumber(durS) or 2.5
        local exterm = nil
        pcall(function() exterm = FindFirstOf("BP_Exterminator_C") end)
        if not isValid(exterm) then
            writeResult("SAMPLE_IDLE_YAW_ERR no_exterm")
        else
            local t0 = os.clock()
            local baseYaw = nil
            local maxYawDelta = 0.0
            local brainTrueCount = 0
            local tlTrueCount = 0
            local samples = 0
            local doneY = false
            local function stepY()
                if doneY then return end
                local elapsed = os.clock() - t0
                if not isValid(exterm) or elapsed >= durSec then
                    doneY = true
                    writeResult(string.format("SAMPLE_IDLE_YAW_DONE[%s] samples=%d maxYawDelta=%.2f brainTrue=%d tlTrue=%d",
                        SLOT, samples, maxYawDelta, brainTrueCount, tlTrueCount))
                    return
                end
                samples = samples + 1
                pcall(function()
                    local r = exterm:K2_GetActorRotation()
                    if r and type(r.Yaw) == "number" then
                        if baseYaw == nil then
                            baseYaw = r.Yaw
                        else
                            local d = math.abs((((r.Yaw - baseYaw + 540.0) % 360.0) - 180.0))
                            if d > maxYawDelta then maxYawDelta = d end
                        end
                    end
                end)
                pcall(function()
                    local ctrl = exterm:GetController()
                    if isValid(ctrl) then
                        local b = ctrl.BrainComponent
                        if isValid(b) and b:IsRunning() == true then
                            brainTrueCount = brainTrueCount + 1
                        end
                        for _, tn in ipairs({ "RotateToActorTimeline", "MoveInDirection", "Timeline", "MaxDistanceReturn", "DogPetTurn" }) do
                            local tl = ctrl[tn]
                            if isValid(tl) and tl:IsPlaying() == true then
                                tlTrueCount = tlTrueCount + 1
                            end
                        end
                    end
                end)
                if type(ExecuteInGameThreadWithDelay) == "function" then
                    pcall(function() ExecuteInGameThreadWithDelay(50, stepY) end)
                else
                    doneY = true
                    writeResult(string.format("SAMPLE_IDLE_YAW_DONE[%s] samples=%d maxYawDelta=%.2f brainTrue=%d tlTrue=%d",
                        SLOT, samples, maxYawDelta, brainTrueCount, tlTrueCount))
                end
            end
            if type(ExecuteInGameThreadWithDelay) == "function" then
                pcall(function() ExecuteInGameThreadWithDelay(50, stepY) end)
            else
                writeResult("SAMPLE_IDLE_YAW_ERR no_gt_delay")
            end
        end

    elseif cmd == "MOVE_TO_BURROW" then
        local myPawn = isValid(pc) and pc.Pawn or nil
        local burrow = nil
        pcall(function() burrow = FindFirstOf("BP_RaccoonBurrow_C") end)
        if isValid(myPawn) and isValid(burrow) then
            local ok, err = pcall(function()
                local bl = burrow:K2_GetActorLocation()
                myPawn:K2_SetActorLocation({ X = bl.X + 35.0, Y = bl.Y, Z = bl.Z + 35.0 }, false, {}, true)
                pcall(function() pc:SetControlRotation({ Pitch = -25.0, Yaw = 180.0, Roll = 0.0 }) end)
            end)
            writeResult(string.format("MOVE_TO_BURROW[%s] ok=%s err=%s", SLOT, tostring(ok), tostring(err)))
        else
            writeResult(string.format("MOVE_TO_BURROW[%s] ok=false pawn=%s burrow=%s", SLOT, safeName(myPawn), safeName(burrow)))
        end

    elseif cmd == "INJECT_BURROW_UI" then
        local myPawn = isValid(pc) and pc.Pawn or nil
        local ok1, ok2 = false, false
        if isValid(pc) then
            ok1 = pcall(function() pc:ToggleBurrowControls_Int(true) end)
        end
        if isValid(myPawn) then
            ok2 = pcall(function()
                local ip = myPawn.InteractPrompt
                if isValid(ip) and isValid(ip.Widget) then
                    ip.Widget:SetHiddenInGame(false, false)
                end
            end)
        end
        writeResult(string.format("INJECT_BURROW_UI[%s] ctrlOk=%s ipOk=%s", SLOT, tostring(ok1), tostring(ok2)))

    elseif string.sub(cmd, 1, 15) == "DUMP_PREWAIT_UI" then
        local tag = string.sub(cmd, 17)
        if #tag == 0 then tag = "CHK" end
        local myPawn = isValid(pc) and pc.Pawn or nil
        local disTrace = "n/a"
        local ctxPop, ctxHint, burCtrl = "nil", "nil", "nil"
        local ipHid, camZ = "n/a", "n/a"
        if isValid(myPawn) then
            pcall(function() disTrace = tostring(myPawn.DisableInteractionTrace) end)
            pcall(function()
                local ip = myPawn.InteractPrompt
                if isValid(ip) and isValid(ip.Widget) then
                    ipHid = tostring(ip.Widget.bHiddenInGame)
                end
            end)
        end
        if isValid(pc) then
            pcall(function()
                local w = pc.w_ContextPopup
                if isValid(w) then ctxPop = "valid(vis=" .. tostring(w:GetVisibility()) .. ")" end
            end)
            pcall(function()
                local w = pc["W Context Popup Hint"]
                if isValid(w) then ctxHint = "valid(vis=" .. tostring(w:GetVisibility()) .. ")" end
            end)
            pcall(function()
                local w = pc.w_BurrowControls
                if isValid(w) then burCtrl = "valid(vis=" .. tostring(w:GetVisibility()) .. ")" end
            end)
            pcall(function()
                local pcm = pc.PlayerCameraManager
                if isValid(pcm) then
                    local cl = pcm:GetCameraLocation()
                    if cl then camZ = string.format("%.1f", cl.Z) end
                end
            end)
        end
        writeResult(string.format("PREWAIT_UI[%s][%s] disableTrace=%s ctxPop=%s ctxHint=%s burCtrl=%s ipHid=%s camZ=%s",
            SLOT, tag, disTrace, ctxPop, ctxHint, burCtrl, ipHid, camZ))

    elseif cmd == "V088_SCAN_DOORS" then
        local list = {}
        local seen = {}
        for _, dc in ipairs({ "BP_Door_Office_01_C", "BP_Door_C", "BP_Door_House_01_C", "BP_Door_Hideout_C", "BP_FarmhouseDoor_C" }) do
            local ds = FindAllOf(dc)
            if ds then
                for _, d in pairs(ds) do
                    if isValid(d) then
                        local fn = safeName(d)
                        if not seen[fn] and not string.find(fn, "Default__", 1, true) then
                            seen[fn] = true
                            local isOW, canB, isOp, needK, isLk, hasOWChild = false, false, false, false, false, false
                            pcall(function() isOW = (d.IsOneWayDoor == true) end)
                            pcall(function() canB = (d.ExterminatorCanBreachOneWay == true) end)
                            pcall(function() isOp = (d.doorIsOpen == true) end)
                            pcall(function() needK = (d.LockedRequiresKeyItem == true) or (d.IsLockedRequiresKeyItem == true) end)
                            pcall(function() isLk = (d["doorLocked?"] == true) end)
                            pcall(function()
                                local c = d.OneWayDoorInteract
                                hasOWChild = isValid(c) and isValid(c.ChildActor)
                            end)
                            list[#list + 1] = string.format("%s(ow=%s,cb=%s,op=%s,key=%s,lk=%s,ch=%s)",
                                fn, tostring(isOW), tostring(canB), tostring(isOp), tostring(needK), tostring(isLk), tostring(hasOWChild))
                        end
                    end
                end
            end
        end
        writeResult("V088_SCAN_DOORS count=" .. tostring(#list) .. " " .. table.concat(list, " | "))

    elseif string.sub(cmd, 1, 17) == "V088_PLACE_ONEWAY" then
        -- Format: V088_PLACE_ONEWAY <locked|unlock|breach|normal> [doorSubstr]
        local parts = {}
        for tok in string.gmatch(cmd, "%S+") do parts[#parts + 1] = tok end
        local mode = parts[2] or "locked"
        local wantName = parts[3] or nil
        local exterm, racs = getExtermAndRaccoons()
        local driver = getEnemyAndDriverRaccoon(exterm, racs)
        local targetDoor = nil
        for _, dc in ipairs({ "BP_Door_Office_01_C", "BP_Door_C", "BP_Door_Hideout_C", "BP_FarmhouseDoor_C" }) do
            local ds = FindAllOf(dc)
            if ds then
                for _, d in pairs(ds) do
                    if isValid(d) then
                        local fn = safeName(d)
                        if not string.find(fn, "Default__", 1, true) then
                            local isOW, canB, isOp, needK, isLk = false, false, false, false, false
                            pcall(function() isOW = (d.IsOneWayDoor == true) end)
                            pcall(function() canB = (d.ExterminatorCanBreachOneWay == true) end)
                            pcall(function() isOp = (d.doorIsOpen == true) end)
                            pcall(function() needK = (d.LockedRequiresKeyItem == true) or (d.IsLockedRequiresKeyItem == true) end)
                            pcall(function() isLk = (d["doorLocked?"] == true) end)
                            if wantName then
                                if string.find(fn, wantName, 1, true) then
                                    targetDoor = d
                                    break
                                end
                            elseif mode == "normal" then
                                if (not isOW) and (not needK) and (not isLk) and (not isOp) then
                                    targetDoor = d
                                    break
                                end
                            else
                                if isOW and (not needK) and (not isOp) then
                                    targetDoor = d
                                    break
                                end
                            end
                        end
                    end
                end
            end
            if targetDoor then break end
        end

        if isValid(targetDoor) and isValid(driver) and isValid(exterm) then
            local origCanBreach = false
            pcall(function() origCanBreach = (targetDoor.ExterminatorCanBreachOneWay == true) end)
            if mode == "breach" then
                pcall(function() targetDoor.ExterminatorCanBreachOneWay = true end)
            elseif mode == "locked" or mode == "unlock" then
                pcall(function() targetDoor.ExterminatorCanBreachOneWay = false end)
            end

            local center = nil
            pcall(function()
                local dc = targetDoor.DoorCenter
                if isValid(dc) then center = dc:K2_GetComponentLocation() end
            end)
            if not center then pcall(function() center = targetDoor:K2_GetActorLocation() end) end

            local fwd = nil
            pcall(function()
                local arrow = targetDoor:GetComponentByClass(StaticFindObject("/Script/Engine.ArrowComponent"))
                if isValid(arrow) then fwd = arrow:GetForwardVector() end
            end)
            if not fwd then pcall(function() fwd = targetDoor:GetActorForwardVector() end) end
            if not fwd then fwd = { X = 1.0, Y = 0.0, Z = 0.0 } end

            local dH = getCapHalfHeight(driver) or 125.0
            local cands = {
                { X = center.X + fwd.X * 115.0, Y = center.Y + fwd.Y * 115.0, Z = center.Z + dH - 55.0 },
                { X = center.X - fwd.X * 115.0, Y = center.Y - fwd.Y * 115.0, Z = center.Z + dH - 55.0 },
                { X = center.X - fwd.Y * 115.0, Y = center.Y + fwd.X * 115.0, Z = center.Z + dH - 55.0 },
                { X = center.X + fwd.Y * 115.0, Y = center.Y - fwd.X * 115.0, Z = center.Z + dH - 55.0 },
            }

            local function checkOnUnlock(actor)
                local onU = false
                pcall(function()
                    local comp = targetDoor.OneWayDoorInteract
                    local ch = isValid(comp) and comp.ChildActor or nil
                    if isValid(ch) then
                        local out = { OnUnlockSide = false }
                        ch:IsOnUnlockSide(actor, out)
                        onU = (out.OnUnlockSide == true)
                    end
                end)
                return onU
            end

            local chosen = cands[1]
            local chosenOnUnlock = false
            local wantUnlock = (mode == "unlock")
            for _, cand in ipairs(cands) do
                local yaw = math.deg(math.atan(center.Y - cand.Y, center.X - cand.X))
                local rot = { Pitch = 0.0, Yaw = yaw, Roll = 0.0 }
                pcall(function() driver:K2_SetActorLocation(cand, false, {}, true) end)
                pcall(function() driver:K2_SetActorRotation(rot, false) end)
                pcall(function() exterm:K2_SetActorRotation(rot, false) end)
                if isValid(pc) and pc.Pawn == driver then pcall(function() pc:SetControlRotation(rot) end) end
                syncTeleport(driver, true)
                local onU = checkOnUnlock(exterm)
                chosen = cand
                chosenOnUnlock = onU
                if mode == "normal" or (onU == wantUnlock) then
                    break
                end
            end

            local yaw = math.deg(math.atan(center.Y - chosen.Y, center.X - chosen.X))
            local isOW, canB, isOp = false, false, false
            pcall(function() isOW = (targetDoor.IsOneWayDoor == true) end)
            pcall(function() canB = (targetDoor.ExterminatorCanBreachOneWay == true) end)
            pcall(function() isOp = (targetDoor.doorIsOpen == true) end)
            local shortDoor = string.match(safeName(targetDoor), "([^%.]+)$") or safeName(targetDoor)
            writeResult(string.format("V088_PLACE ok=true mode=%s door=%s onUnlock=%s isOW=%s canB=%s origCB=%s isOp=%s pos=%.1f,%.1f,%.1f yaw=%.1f",
                mode, shortDoor, tostring(chosenOnUnlock), tostring(isOW), tostring(canB), tostring(origCanBreach), tostring(isOp),
                chosen.X, chosen.Y, chosen.Z, yaw))
        else
            local shortDoor = string.match(safeName(targetDoor), "([^%.]+)$") or safeName(targetDoor)
            writeResult(string.format("V088_PLACE ok=false mode=%s door=%s driver=%s exterm=%s",
                mode, shortDoor, safeName(driver), safeName(exterm)))
        end

    elseif string.sub(cmd, 1, 15) == "V088_CHECK_DOOR" then
        local wantName = string.sub(cmd, 17)
        local found = nil
        for _, dc in ipairs({ "BP_Door_Office_01_C", "BP_Door_C", "BP_Door_Hideout_C", "BP_FarmhouseDoor_C" }) do
            local ds = FindAllOf(dc)
            if ds then
                for _, d in pairs(ds) do
                    if isValid(d) and string.find(safeName(d), wantName, 1, true) then
                        found = d
                        break
                    end
                end
            end
            if found then break end
        end
        if isValid(found) then
            local isOW, canB, isOp, opCl = false, false, false, false
            pcall(function() isOW = (found.IsOneWayDoor == true) end)
            pcall(function() canB = (found.ExterminatorCanBreachOneWay == true) end)
            pcall(function() isOp = (found.doorIsOpen == true) end)
            pcall(function() opCl = (found.OpeningClosing == true) end)
            writeResult(string.format("V088_DOOR[%s] door=%s isOp=%s opCl=%s isOW=%s canB=%s",
                SLOT, safeName(found), tostring(isOp), tostring(opCl), tostring(isOW), tostring(canB)))
        else
            writeResult(string.format("V088_DOOR[%s] NOT_FOUND name=%s", SLOT, wantName))
        end

    elseif string.sub(cmd, 1, 15) == "V089_PROBE_PING" then
        local ptype = tonumber(string.sub(cmd, 17)) or 5
        local myPawn = isValid(pc) and pc.Pawn or nil
        if isValid(pc) and isValid(myPawn) then
            local loc = myPawn:K2_GetActorLocation()
            local rot = pc:GetControlRotation()
            local yawRad = math.rad((rot and rot.Yaw) or 0.0)
            local tLoc = {
                X = loc.X + math.cos(yawRad) * 450.0,
                Y = loc.Y + math.sin(yawRad) * 450.0,
                Z = loc.Z + 80.0,
            }
            local okCall, errCall = pcall(function()
                pc:OC_ExecutePingAtLocation(true, tLoc, ptype, true, false, nil, false, true)
            end)
            writeResult(string.format("V089_PING_SPAWN[%s] ptype=%d ok=%s err=%s", SLOT, ptype, tostring(okCall), tostring(errCall)))
            ExecuteInGameThreadWithDelay(250, function()
                local actors = FindAllOf("BP_SPS_WidgetActor_C")
                local count = 0
                if actors then
                    for _, a in pairs(actors) do
                        if isValid(a) then
                            count = count + 1
                            local pt, inUse = "?", "?"
                            local dispA, dispW, txtMain, txt11, visMain, vis11 = "?", "?", "?", "?", "?", "?"
                            pcall(function() pt = tostring(a["Ping Type"]) end)
                            pcall(function() inUse = tostring(a.InUse) end)
                            pcall(function()
                                local s = a.Settings
                                if s then dispA = tostring(s.DisplayName_28_33BE8D9443778996E4507E85D0BEC6D2:ToString()) end
                            end)
                            local w = nil
                            pcall(function() w = a.SmartPingWidget end)
                            if isValid(w) then
                                pcall(function()
                                    local s = w.Settings
                                    if s then dispW = tostring(s.DisplayName_28_33BE8D9443778996E4507E85D0BEC6D2:ToString()) end
                                end)
                                pcall(function()
                                    if isValid(w.Text) then
                                        txtMain = tostring(w.Text:GetText():ToString())
                                        visMain = tostring(w.Text:GetVisibility())
                                    end
                                end)
                                pcall(function()
                                    if isValid(w.TextBlock_11) then
                                        txt11 = tostring(w.TextBlock_11:GetText():ToString())
                                        vis11 = tostring(w.TextBlock_11:GetVisibility())
                                    end
                                end)
                                -- Test mutating w.Text directly (the proven DisplayName TextBlock!) and verify it sticks after 600ms
                                local okSetDisp, errSetDisp = pcall(function()
                                    w.Settings.DisplayName_28_33BE8D9443778996E4507E85D0BEC6D2 = FText("可疑动静")
                                end)
                                local okSetA, errSetA = pcall(function()
                                    a.Settings.DisplayName_28_33BE8D9443778996E4507E85D0BEC6D2 = FText("可疑动静")
                                end)
                                local okSetTxt, errSetTxt = pcall(function()
                                    if isValid(w.Text) then w.Text:SetText(FText("可疑动静")) end
                                end)
                                writeResult(string.format("V089_PING_INSPECT[%s] #%d pt=%s inUse=%s dispA=[%s] dispW=[%s] Text=[%s](vis=%s) TextBlock_11=[%s](vis=%s) setDispW=%s(%s) setDispA=%s(%s) setTxt=%s(%s)",
                                    SLOT, count, pt, inUse, dispA, dispW, txtMain, visMain, txt11, vis11,
                                    tostring(okSetDisp), tostring(errSetDisp), tostring(okSetA), tostring(errSetA), tostring(okSetTxt), tostring(errSetTxt)))
                                local wRef, aRef, cIdx = w, a, count
                                ExecuteInGameThreadWithDelay(600, function()
                                    if not isValid(wRef) then return end
                                    local tM2, t112, dW2 = "?", "?", "?"
                                    pcall(function() if isValid(wRef.Text) then tM2 = tostring(wRef.Text:GetText():ToString()) end end)
                                    pcall(function() if isValid(wRef.TextBlock_11) then t112 = tostring(wRef.TextBlock_11:GetText():ToString()) end end)
                                    pcall(function() dW2 = tostring(wRef.Settings.DisplayName_28_33BE8D9443778996E4507E85D0BEC6D2:ToString()) end)
                                    writeResult(string.format("V089_PING_AFTER600[%s] #%d dispW=[%s] Text=[%s] TextBlock_11=[%s]",
                                        SLOT, cIdx, dW2, tM2, t112))
                                end)
                            else
                                writeResult(string.format("V089_PING_INSPECT[%s] #%d pt=%s inUse=%s dispA=[%s] widget=nil", SLOT, count, pt, inUse, dispA))
                            end
                        end
                    end
                end
                if count == 0 then
                    writeResult(string.format("V089_PING_INSPECT[%s] count=0", SLOT))
                end
            end)
        else
            writeResult(string.format("V089_PING_SPAWN[%s] ok=false pc=%s pawn=%s", SLOT, safeName(pc), safeName(myPawn)))
        end

    elseif string.sub(cmd, 1, 18) == "V089_TRIGGER_ALERT" then
        -- Format: V089_TRIGGER_ALERT <kind>   kind in {cage, strong_other, strong_elec, sound_noise, sound_animal, raccoon_vanilla}
        local kind = string.match(cmd, "^V089_TRIGGER_ALERT%s+(%S+)") or "sound_noise"
        local exterm, racs = getExtermAndRaccoons()
        local driver = getEnemyAndDriverRaccoon(exterm, racs)
        local targetPC = nil
        if kind == "raccoon_vanilla" then
            targetPC = pc
        elseif isValid(driver) then
            pcall(function() targetPC = driver:GetController() end)
        end
        if not isValid(targetPC) then targetPC = pc end

        local refActor = isValid(exterm) and exterm or (isValid(targetPC) and targetPC.Pawn or nil)
        local tLoc = { X = 0.0, Y = 0.0, Z = 100.0 }
        if isValid(refActor) then
            local loc = refActor:K2_GetActorLocation()
            local rot = refActor:K2_GetActorRotation()
            local yawRad = math.rad((rot and rot.Yaw) or 0.0)
            tLoc = {
                X = loc.X + math.cos(yawRad) * 420.0,
                Y = loc.Y + math.sin(yawRad) * 420.0,
                Z = loc.Z + 40.0,
            }
        end

        local exCtrl = nil
        if isValid(exterm) then pcall(function() exCtrl = exterm:GetController() end) end

        local ok, err = false, nil
        if kind == "cage" and isValid(exCtrl) then
            ok, err = pcall(function() exCtrl:CageAlarmForceToLocation_Int(tLoc) end)
        elseif kind == "strong_other" and isValid(exCtrl) then
            ok, err = pcall(function() exCtrl:ForceExterminatorToLocation_Int(tLoc, true) end)
        elseif kind == "sound_noise" and isValid(exCtrl) then
            ok, err = pcall(function() exCtrl:ForceSoundHearAtLocation_Int(tLoc, nil, true) end)
        elseif kind == "strong_elec" and isValid(targetPC) then
            ok, err = pcall(function() targetPC:OC_ExecutePingAtLocation(true, tLoc, 5, true, false, nil, true, true) end)
        elseif kind == "sound_animal" and isValid(targetPC) then
            ok, err = pcall(function() targetPC:OC_ExecutePingAtLocation(true, tLoc, 14, true, false, nil, true, true) end)
        elseif kind == "raccoon_vanilla" and isValid(targetPC) then
            ok, err = pcall(function() targetPC:OC_ExecutePingAtLocation(false, tLoc, 5, true, false, nil, false, true) end)
        else
            err = "missing_actor_or_pc"
        end
        writeResult(string.format("V089_TRIG[%s] kind=%s ok=%s err=%s targetPC=%s", SLOT, kind, tostring(ok), tostring(err), safeName(targetPC)))

    elseif string.sub(cmd, 1, 15) == "V089_DUMP_PINGS" then
        local wantPt = tonumber(string.match(cmd, "^V089_DUMP_PINGS%s+(%d+)"))
        local actors = FindAllOf("BP_SPS_WidgetActor_C")
        local items = {}
        if actors then
            for _, a in pairs(actors) do
                if isValid(a) then
                    local inUse = true
                    pcall(function() if a.InUse == false then inUse = false end end)
                    local pt = -1
                    pcall(function() pt = a["Ping Type"] end)
                    if inUse and (not wantPt or pt == wantPt) then
                        local dispW, txtMain, txt11 = "?", "?", "?"
                        local w = nil
                        pcall(function() w = a.SmartPingWidget end)
                        if isValid(w) then
                            pcall(function() dispW = tostring(w.Settings.DisplayName_28_33BE8D9443778996E4507E85D0BEC6D2:ToString()) end)
                            pcall(function() if isValid(w.Text) then txtMain = tostring(w.Text:GetText():ToString()) end end)
                            pcall(function() if isValid(w.TextBlock_11) then txt11 = tostring(w.TextBlock_11:GetText():ToString()) end end)
                        end
                        items[#items + 1] = string.format("pt=%s|Text=%s|dispW=%s|dist=%s", tostring(pt), txtMain, dispW, txt11)
                    end
                end
            end
        end
        writeResult(string.format("V089_PINGS[%s] count=%d %s", SLOT, #items, table.concat(items, " ; ")))

    elseif cmd == "V089_CLEAR_PINGS" then
        if isValid(pc) then
            for _, pt in ipairs({ 5, 13, 14 }) do
                pcall(function() pc:ClearPings(true, pt) end)
            end
        end
        writeResult(string.format("V089_CLEAR[%s] ok=true", SLOT))

    elseif cmd == "SURVEY_MAP_PREVIEW" then
        local function fmtV(v)
            if not v then return "nil" end
            return string.format("%.0f,%.0f,%.0f", v.X, v.Y, v.Z)
        end
        local function fmtR(r)
            if not r then return "nil" end
            return string.format("%.1f,%.1f", r.Pitch, r.Yaw)
        end
        local function getWorldLoc(a)
            if not isValid(a) then return nil end
            local ok, v = pcall(function() return a:K2_GetActorLocation() end)
            if ok and v then return { X = v.X, Y = v.Y, Z = v.Z } end
        end
        local function getWorldRot(a)
            if not isValid(a) then return nil end
            local ok, r = pcall(function() return a:K2_GetActorRotation() end)
            if ok and r then return { Pitch = r.Pitch, Yaw = r.Yaw, Roll = r.Roll } end
        end
        local myW = nil
        if isValid(pc) then pcall(function() myW = pc:GetWorld():GetFullName() end) end
        local function inMyWorld(a)
            if not isValid(a) then return false end
            local fn = safeName(a)
            if string.find(fn, "Default__", 1, true) then return false end
            if not myW then return true end
            local ok, aw = pcall(function() return a:GetWorld():GetFullName() end)
            return ok and aw == myW
        end
        local function findOne(cls)
            local list = FindAllOf(cls)
            if list then
                for _, a in pairs(list) do
                    if inMyWorld(a) then return a end
                end
            end
        end

        local gs = nil
        if isValid(pc) then pcall(function() gs = pc:GetWorld().GameState end) end

        -- EndOfMatchCamera
        local endCam = nil
        if isValid(gs) then pcall(function() endCam = gs.CameraRef end) end
        if not inMyWorld(endCam) then endCam = findOne("BP_EndOfMatchCamera_C") end
        local endLoc, endRot, endFov = nil, nil, 90.0
        if isValid(endCam) then
            pcall(function()
                local cc = endCam.Camera
                if isValid(cc) then
                    local v = cc:K2_GetComponentLocation()
                    local r = cc:K2_GetComponentRotation()
                    endLoc = { X = v.X, Y = v.Y, Z = v.Z }
                    endRot = { Pitch = r.Pitch, Yaw = r.Yaw, Roll = r.Roll }
                    if type(cc.FieldOfView) == "number" then endFov = cc.FieldOfView end
                end
            end)
            if not endLoc then endLoc = getWorldLoc(endCam) end
            if not endRot then endRot = getWorldRot(endCam) end
        end

        -- Van & Spline
        local van = nil
        if isValid(gs) then pcall(function() van = gs.VanReference end) end
        if not inMyWorld(van) then van = findOne("BP_Van_C") end
        local vanLoc = getWorldLoc(van)
        local spLen, spStart, spMid, spEnd, spEndRot = 0, nil, nil, nil, nil
        if isValid(van) then
            pcall(function()
                local sr = van.SplineReference
                if isValid(sr) and isValid(sr.Spline) then
                    local sp = sr.Spline
                    spLen = sp:GetSplineLength() or 0
                    local v0 = sp:GetLocationAtDistanceAlongSpline(0, 1)
                    local vm = sp:GetLocationAtDistanceAlongSpline(math.max(0, spLen - 1600), 1)
                    local ve = sp:GetLocationAtDistanceAlongSpline(spLen, 1)
                    local re = sp:GetRotationAtDistanceAlongSpline(spLen, 1)
                    spStart = v0 and { X = v0.X, Y = v0.Y, Z = v0.Z } or nil
                    spMid = vm and { X = vm.X, Y = vm.Y, Z = vm.Z } or nil
                    spEnd = ve and { X = ve.X, Y = ve.Y, Z = ve.Z } or nil
                    spEndRot = re and { Pitch = re.Pitch, Yaw = re.Yaw } or nil
                end
            end)
        end

        -- Cage, Burrow, Gate
        local cage = (isValid(gs) and pcall(function() return gs.CageReference end) and inMyWorld(gs.CageReference)) and gs.CageReference or findOne("BP_Cage_C")
        local burrow = findOne("BP_RaccoonBurrow_C")
        local gate, gateCls = nil, "none"
        for _, gcls in ipairs({ "BP_BarnDoors_C", "BP_SecurityWingDoors_C", "BP_HideoutDoors_C", "BP_VaultDoor_C" }) do
            local g = findOne(gcls)
            if isValid(g) then gate = g; gateCls = gcls; break end
        end

        -- Playable Door & Task Bounding Box
        local minX, maxX, minY, maxY, minZ, maxZ = 1e9, -1e9, 1e9, -1e9, 1e9, -1e9
        local dCnt = 0
        local seenD = {}
        for _, dcls in ipairs({ "BP_Door_C", "BP_Door_Office_01_C", "BP_FarmhouseDoor_C", "BP_Door_Greenhouse_C", "BP_Door_Shed_C", "BP_Door_Hideout_C", "BP_ToiletDoor_C", "BP_TaskOverlapActor_C" }) do
            local ds = FindAllOf(dcls)
            if ds then
                for _, d in pairs(ds) do
                    if inMyWorld(d) then
                        local fn = safeName(d)
                        if not seenD[fn] then
                            seenD[fn] = true
                            local l = getWorldLoc(d)
                            if l and l.Z > -1000 and l.Z < 3000 then
                                dCnt = dCnt + 1
                                if l.X < minX then minX = l.X end
                                if l.X > maxX then maxX = l.X end
                                if l.Y < minY then minY = l.Y end
                                if l.Y > maxY then maxY = l.Y end
                                if l.Z < minZ then minZ = l.Z end
                                if l.Z > maxZ then maxZ = l.Z end
                            end
                        end
                    end
                end
            end
        end
        local bStr = "none"
        if dCnt > 0 then
            bStr = string.format("cnt=%d center=%.0f,%.0f,%.0f X=[%.0f..%.0f] Y=[%.0f..%.0f] Z=[%.0f..%.0f]",
                dCnt, (minX + maxX) / 2, (minY + maxY) / 2, (minZ + maxZ) / 2, minX, maxX, minY, maxY, minZ, maxZ)
        end

        writeResult(string.format("SURVEY map=%s | EndCam=%s R=%s FOV=%.0f | Van=%s SpLen=%.0f SpMid=%s SpEnd=%s SpR=%s | Cage=%s R=%s | Burrow=%s | Gate=%s(%s) | Bounds(%s)",
            tostring(myW), fmtV(endLoc), fmtR(endRot), endFov,
            fmtV(vanLoc), spLen, fmtV(spMid), fmtV(spEnd), fmtR(spEndRot),
            fmtV(getWorldLoc(cage)), fmtR(getWorldRot(cage)),
            fmtV(getWorldLoc(burrow)), gateCls, fmtV(getWorldLoc(gate)), bStr))

    elseif string.sub(cmd, 1, 8) == "SET_CAM " then
        local x, y, z, p, yaw = string.match(cmd, "^SET_CAM%s+([%-%d%.]+)%s+([%-%d%.]+)%s+([%-%d%.]+)%s+([%-%d%.]+)%s+([%-%d%.]+)")
        if x and isValid(pc) then
            local loc = { X = tonumber(x), Y = tonumber(y), Z = tonumber(z) }
            local rot = { Pitch = tonumber(p), Yaw = tonumber(yaw), Roll = 0.0 }
            local cam = _G.DGEX_SURVEY_CAM
            local myW = nil
            pcall(function() myW = pc:GetWorld():GetFullName() end)
            if isValid(cam) then
                local cw = nil
                pcall(function() cw = cam:GetWorld():GetFullName() end)
                if cw ~= myW then cam = nil end
            end
            if not isValid(cam) then
                pcall(function()
                    local world = pc:GetWorld()
                    local camClass = StaticFindObject("/Script/Engine.CameraActor")
                    cam = world:SpawnActor(camClass, loc, rot)
                    if isValid(cam) then
                        pcall(function() cam:SetReplicates(false) end)
                        _G.DGEX_SURVEY_CAM = cam
                    end
                end)
            end
            if isValid(cam) then
                pcall(function() cam:K2_SetActorLocationAndRotation(loc, rot, false, {}, true) end)
                pcall(function() pc:SetViewTargetWithBlend(cam, 0.0, 0, 0, false) end)
                writeResult(string.format("SET_CAM ok=true pos=%.0f,%.0f,%.0f rot=%.1f,%.1f", loc.X, loc.Y, loc.Z, rot.Pitch, rot.Yaw))
            else
                writeResult("SET_CAM ok=false spawn_failed")
            end
        else
            writeResult("SET_CAM ok=false bad_args")
        end

    elseif cmd == "VIEW_ENDCAM" then
        local myW = nil
        if isValid(pc) then pcall(function() myW = pc:GetWorld():GetFullName() end) end
        local endCam = nil
        if isValid(pc) then pcall(function() endCam = pc:GetWorld().GameState.CameraRef end) end
        if not isValid(endCam) then
            local list = FindAllOf("BP_EndOfMatchCamera_C")
            if list then
                for _, a in pairs(list) do
                    if isValid(a) then
                        local ok, aw = pcall(function() return a:GetWorld():GetFullName() end)
                        if ok and aw == myW then endCam = a; break end
                    end
                end
            end
        end
        if isValid(pc) and isValid(endCam) then
            pcall(function() pc:SetViewTargetWithBlend(endCam, 0.0, 0, 0, false) end)
            writeResult("VIEW_ENDCAM ok=true")
        else
            writeResult("VIEW_ENDCAM ok=false")
        end

    elseif string.sub(cmd, 1, 15) == "V090_HAND_STATE" then
        local tag = string.match(cmd, "^V090_HAND_STATE%s+(%S+)") or "CHK"
        local exterm = FindFirstOf("BP_Exterminator_C")
        local hasMesh, meshName, isVis, isHid, throwing, itemId = false, "nil", false, false, false, ""
        local camDist, armLen, vtName = -1.0, -1.0, "nil"
        if isValid(exterm) then
            pcall(function()
                local mc = exterm.PickedUpItemRightHand
                if isValid(mc) then
                    local sm = mc.StaticMesh
                    if isValid(sm) then
                        hasMesh = true
                        meshName = string.match(safeName(sm), "([^%.]+)$") or safeName(sm)
                    end
                    isVis = (mc:IsVisible() == true)
                    isHid = (mc.bHiddenInGame == true)
                end
            end)
            pcall(function() throwing = (exterm.Throwing == true) end)
            pcall(function()
                local ih = exterm.ItemHeldRightHand
                if ih then itemId = tostring(ih.ItemID_2_2DAEC5FF4A672CE54E8BE6949967755E or "") end
            end)
        end
        pcall(function()
            local myP = isValid(pc) and pc.Pawn or nil
            local vt = isValid(pc) and pc:GetViewTarget() or nil
            if isValid(vt) then vtName = string.match(safeName(vt), "([^%.]+)$") or safeName(vt) end
            if isValid(myP) and isValid(myP.SpringArm) and isValid(myP.Camera) then
                armLen = tonumber(myP.SpringArm.TargetArmLength) or -1.0
                local al = myP.SpringArm:K2_GetComponentLocation()
                local cl = myP.Camera:K2_GetComponentLocation()
                if al and cl then
                    local dx, dy, dz = cl.X - al.X, cl.Y - al.Y, cl.Z - al.Z
                    camDist = math.sqrt(dx * dx + dy * dy + dz * dz)
                end
            end
        end)
        writeResult(string.format("V090_HAND[%s][%s] hasMesh=%s mesh=%s vis=%s hid=%s throwing=%s camDist=%.1f armLen=%.1f vt=%s itemId=[%s]",
            SLOT, tag, tostring(hasMesh), meshName, tostring(isVis), tostring(isHid), tostring(throwing), camDist, armLen, vtName, itemId))

    elseif string.sub(cmd, 1, 14) == "V090_OPEN_VIEW" then
        -- Move driver to open farmyard near the van so HighResShot clearly shows full Exterminator + right-hand held item
        local exterm, racs = getExtermAndRaccoons()
        local driver = nil
        if SLOT == "host" then
            driver = select(1, getEnemyAndDriverRaccoon(exterm, racs))
        else
            driver = isValid(pc) and pc.Pawn or nil
        end
        local tx, ty, tz = -350.0, -2450.0, 215.0
        local rot = { Pitch = -14.0, Yaw = 135.0, Roll = 0.0 }
        if isValid(driver) then
            pcall(function() driver:K2_SetActorLocation({ X = tx, Y = ty, Z = tz }, false, {}, true) end)
            pcall(function() driver:K2_SetActorRotation({ Pitch = 0.0, Yaw = -45.0, Roll = 0.0 }, false) end)
            if isValid(pc) and pc.Pawn == driver then
                pcall(function() pc:SetControlRotation(rot) end)
            end
            syncTeleport(driver, true)
        end
        writeResult(string.format("V090_OPEN_VIEW[%s] ok=%s", SLOT, tostring(isValid(driver))))

    elseif string.sub(cmd, 1, 15) == "V090_PLACE_ITEM" then
        local withEnemy = (string.find(cmd, "enemy", 1, true) ~= nil)
        local exterm, racs = getExtermAndRaccoons()
        local driver, enemy = getEnemyAndDriverRaccoon(exterm, racs)
        local bestItem = nil
        local items = FindAllOf("BP_PhysicsItem_C")
        if items then
            for _, it in pairs(items) do
                if isValid(it) and not string.find(safeName(it), "Default__", 1, true) then
                    local att, hid, isCoOp, dest, hasRoot = false, false, false, false, false
                    pcall(function() dest = (it:IsActorBeingDestroyed() == true) end)
                    pcall(function() hasRoot = isValid(it:K2_GetRootComponent()) end)
                    pcall(function() att = isValid(it:GetAttachParentActor()) end)
                    pcall(function() hid = (it.bHiddenInGame == true) or (it:IsHidden() == true) end)
                    pcall(function()
                        local o = { CoOpCarry = false }
                        it:IsCoOpCarryItem_Int(o)
                        isCoOp = (o.CoOpCarry == true)
                    end)
                    if (not dest) and hasRoot and (not att) and (not hid) and (not isCoOp) then
                        local okP, p = pcall(function() return it:K2_GetActorLocation() end)
                        if okP and p and p.Z > -500.0 and p.Z < 2000.0 and (math.abs(p.X) > 10.0 or math.abs(p.Y) > 10.0) then
                            bestItem = it
                            break
                        end
                    end
                end
            end
        end
        if isValid(bestItem) and isValid(driver) then
            local il = bestItem:K2_GetActorLocation()
            local dH = getCapHalfHeight(driver) or 134.0
            local tx, ty, tz = il.X - 90.0, il.Y, il.Z + dH + 5.0
            local yaw = 0.0
            local rot = { Pitch = 0.0, Yaw = yaw, Roll = 0.0 }
            pcall(function() driver:K2_SetActorLocation({ X = tx, Y = ty, Z = tz }, false, {}, true) end)
            pcall(function() driver:K2_SetActorRotation(rot, false) end)
            if isValid(pc) and pc.Pawn == driver then pcall(function() pc:SetControlRotation(rot) end) end
            syncTeleport(driver, true)
            if isValid(enemy) then
                if withEnemy then
                    pcall(function() enemy:K2_SetActorLocation({ X = tx + 280.0, Y = ty, Z = il.Z + 50.0 }, false, {}, true) end)
                else
                    pcall(function() enemy:K2_SetActorLocation({ X = tx - 2600.0, Y = ty, Z = il.Z + 80.0 }, false, {}, true) end)
                end
                syncTeleport(enemy, true)
            end
            writeResult(string.format("V090_PLACE_ITEM ok=true item=%s pos=%.1f,%.1f,%.1f yaw=%.1f enemy=%s",
                string.match(safeName(bestItem), "([^%.]+)$") or safeName(bestItem), tx, ty, tz, yaw, tostring(withEnemy)))
        else
            writeResult(string.format("V090_PLACE_ITEM ok=false item=%s driver=%s", safeName(bestItem), safeName(driver)))
        end

    elseif cmd == "V090_INTERRUPT_THROW_STUN" then
        local exterm = FindFirstOf("BP_Exterminator_C")
        local ok = false
        if isValid(exterm) then
            ok = pcall(function()
                exterm.IsStunned = true
                local mesh = exterm.Mesh
                local anim = isValid(mesh) and mesh:GetAnimInstance() or nil
                if isValid(anim) then
                    local curM = anim:GetCurrentActiveMontage()
                    if isValid(curM) then anim:Montage_Stop(0.02, curM) end
                end
                exterm:ForceNetUpdate()
            end)
            local exRef = exterm
            ExecuteInGameThreadWithDelay(850, function()
                if isValid(exRef) then
                    pcall(function()
                        exRef.IsStunned = false
                        exRef:ForceNetUpdate()
                    end)
                end
            end)
        end
        writeResult(string.format("V090_STUN_INT ok=%s", tostring(ok)))

    elseif cmd == "V090_INJECT_STALE_THROWING" then
        local exterm = FindFirstOf("BP_Exterminator_C")
        local ok = false
        if isValid(exterm) then
            ok = pcall(function()
                exterm.Throwing = true
                local mesh = exterm.Mesh
                local anim = isValid(mesh) and mesh:GetAnimInstance() or nil
                if isValid(anim) then
                    local curM = anim:GetCurrentActiveMontage()
                    if isValid(curM) then anim:Montage_Stop(0.0, curM) end
                end
            end)
        end
        writeResult(string.format("V090_INJECT_STALE ok=%s", tostring(ok)))

    elseif string.sub(cmd, 1, 14) == "V120_MOVE_SELF" then
        local xs, ys, zs = string.match(cmd, "%S+%s+(%S+)%s+(%S+)%s+(%S+)")
        local tx, ty, tz = tonumber(xs), tonumber(ys), tonumber(zs)
        local myP = isValid(pc) and pc.Pawn or nil
        local ok = false
        if isValid(myP) and tx and ty and tz then
            ok = pcall(function()
                myP:K2_SetActorLocation({ X = tx, Y = ty, Z = tz }, false, {}, true)
                syncTeleport(myP, true)
            end)
        end
        writeResult(string.format("V120_MOVE_SELF[%s] ok=%s", SLOT, tostring(ok)))

    elseif cmd == "V120_STAGE_SPOTLIGHT" or cmd == "V120_STAGE_SPOTLIGHT_HIDE" then
        local hideMode = (cmd == "V120_STAGE_SPOTLIGHT_HIDE")
        local exterm, racs = getExtermAndRaccoons()
        local driver, enemy = getEnemyAndDriverRaccoon(exterm, racs)
        local ok = false
        if isValid(driver) and isValid(enemy) and isValid(exterm) then
            ok = pcall(function()
                local dH = getCapHalfHeight(driver) or 134.0
                -- Wide-open flat farm road (same clear corridor verified in core14 combat)
                local tx, ty, tz = 180.0, 731.0, 175.0
                local rot = { Pitch = 0.0, Yaw = 0.0, Roll = 0.0 }
                driver:K2_SetActorLocation({ X = tx, Y = ty, Z = tz }, false, {}, true)
                driver:K2_SetActorRotation(rot, false)
                pcall(function() exterm:K2_SetActorRotation(rot, false) end)
                if isValid(pc) and pc.Pawn == driver then pcall(function() pc:SetControlRotation(rot) end) end
                syncTeleport(driver, true)
                pcall(function() enemy:SetIsHiding_Int(hideMode) end)
                pcall(function() enemy.IsHiding = hideMode end)
                enemy:K2_SetActorLocation({ X = tx + 420.0, Y = ty, Z = tz - dH + 55.0 }, false, {}, true)
                syncTeleport(enemy, true)
            end)
        end
        writeResult(string.format("%s ok=%s", cmd, tostring(ok)))

    elseif string.sub(cmd, 1, 17) == "V120_STAGE_RUSTLE" then
        local dist = tonumber(string.match(cmd, "%S+%s+(%S+)")) or 1250.0
        local exterm, racs = getExtermAndRaccoons()
        local _, enemy = getEnemyAndDriverRaccoon(exterm, racs)
        local ok, err = false, "missing"
        if isValid(exterm) and isValid(enemy) then
            ok, err = pcall(function()
                local ctrl = exterm:GetController()
                local el = exterm:K2_GetActorLocation()
                enemy:K2_SetActorLocation({ X = el.X + dist, Y = el.Y, Z = el.Z - 40.0 }, false, {}, true)
                syncTeleport(enemy, true)
                ctrl:AI_HidingRaccoonMoved_Int(enemy)
            end)
        end
        writeResult(string.format("V120_STAGE_RUSTLE dist=%.0f ok=%s err=%s", dist, tostring(ok), tostring(err)))

    elseif string.sub(cmd, 1, 16) == "V120_STAGE_SOUND" then
        local dist = tonumber(string.match(cmd, "%S+%s+(%S+)")) or 850.0
        local exterm, racs = getExtermAndRaccoons()
        local _, enemy = getEnemyAndDriverRaccoon(exterm, racs)
        local ok, err = false, "missing"
        if isValid(exterm) and isValid(enemy) then
            ok, err = pcall(function()
                local ctrl = exterm:GetController()
                local el = exterm:K2_GetActorLocation()
                ctrl:ForceSoundHearAtLocation_Int({ X = el.X + dist, Y = el.Y, Z = el.Z }, enemy, false)
            end)
        end
        writeResult(string.format("V120_STAGE_SOUND dist=%.0f ok=%s err=%s", dist, tostring(ok), tostring(err)))

    elseif cmd == "V120_STAGE_SPRINT_TRAIL" then
        local exterm, racs = getExtermAndRaccoons()
        local _, enemy = getEnemyAndDriverRaccoon(exterm, racs)
        local ok, err = false, "missing"
        if isValid(exterm) and isValid(enemy) then
            ok, err = pcall(function()
                local el = exterm:K2_GetActorLocation()
                pcall(function() enemy:SetIsHiding_Int(false) end)
                pcall(function() enemy.IsHiding = false end)
                -- Place 750cm away with slight height clearance so launch holds >=500 cm/s across scan tick
                enemy:K2_SetActorLocation({ X = el.X - 750.0, Y = el.Y, Z = el.Z + 80.0 }, false, {}, true)
                syncTeleport(enemy, true)
                enemy:LaunchCharacter({ X = 0.0, Y = 650.0, Z = 180.0 }, true, true)
                local eRef = enemy
                ExecuteInGameThreadWithDelay(200, function()
                    if isValid(eRef) then
                        pcall(function() eRef:LaunchCharacter({ X = 0.0, Y = 650.0, Z = 140.0 }, true, true) end)
                    end
                end)
                ExecuteInGameThreadWithDelay(400, function()
                    if isValid(eRef) then
                        pcall(function() eRef:LaunchCharacter({ X = 0.0, Y = 650.0, Z = 120.0 }, true, true) end)
                    end
                end)
            end)
        end
        writeResult(string.format("V120_STAGE_SPRINT_TRAIL ok=%s err=%s", tostring(ok), tostring(err)))

    elseif cmd == "V120_STAGE_CARRY" then
        local exterm, racs = getExtermAndRaccoons()
        local driver, enemy = getEnemyAndDriverRaccoon(exterm, racs)
        local ok, err = false, "missing"
        if isValid(exterm) and isValid(driver) and isValid(enemy) then
            ok, err = pcall(function()
                -- Move to open farmyard away from cage (>500cm) so sampleCarrier detects grab before jail
                driver:K2_SetActorLocation({ X = -350.0, Y = -2450.0, Z = 215.0 }, false, {}, true)
                syncTeleport(driver, true)
                exterm.CarriedRaccoon = enemy
                pcall(function() enemy:HandleRaccoonCarried(true, exterm, false) end)
            end)
        end
        writeResult(string.format("V120_STAGE_CARRY ok=%s err=%s", tostring(ok), tostring(err)))

    elseif cmd == "V120_MOVE_TO_CAGE" then
        local exterm, racs = getExtermAndRaccoons()
        local driver = select(1, getEnemyAndDriverRaccoon(exterm, racs))
        local cage = FindFirstOf("BP_Cage_C")
        local ok, err = false, "missing"
        if isValid(driver) and isValid(cage) then
            ok, err = pcall(function()
                local cl = cage:K2_GetActorLocation()
                local dH = getCapHalfHeight(driver) or 134.0
                driver:K2_SetActorLocation({ X = cl.X + 160.0, Y = cl.Y, Z = cl.Z + dH + 10.0 }, false, {}, true)
                syncTeleport(driver, true)
            end)
        end
        writeResult(string.format("V120_MOVE_TO_CAGE ok=%s err=%s", tostring(ok), tostring(err)))

    elseif string.sub(cmd, 1, 23) == "V121_ADD_ALARM_PROGRESS" then
        local amt = tonumber(string.match(cmd, "%S+%s+(%S+)")) or 3
        local wgs = nil
        pcall(function() local w = pc:GetWorld(); if isValid(w) then wgs = w.GameState end end)
        if not isValid(wgs) then wgs = gs end
        local ok, cur, thr, err = false, -1, -1, "no_gs"
        if isValid(wgs) then
            ok, err = pcall(function()
                wgs:AddToStartGameThreshold(math.floor(amt), nil)
                cur = wgs.StartGameCurrent or -1
                thr = wgs.StartGameThreshold or -1
            end)
        end
        writeResult(string.format("V121_ADD_ALARM_PROGRESS ok=%s cur=%s thr=%s err=%s", tostring(ok), tostring(cur), tostring(thr), tostring(err)))

    elseif string.sub(cmd, 1, 24) == "V121_TRIGGER_ALARM_DELAY" then
        local delaySec = tonumber(string.match(cmd, "%S+%s+(%S+)")) or 6.0
        local wgs = nil
        pcall(function() local w = pc:GetWorld(); if isValid(w) then wgs = w.GameState end end)
        if not isValid(wgs) then wgs = gs end
        local ok, err = false, "no_gs"
        if isValid(wgs) then
            ok, err = pcall(function()
                pcall(function() wgs.ExterminatorArrivalDelay = delaySec end)
                wgs:server_StartGame(false)
            end)
        end
        writeResult(string.format("V121_TRIGGER_ALARM_DELAY delay=%.1f ok=%s err=%s", delaySec, tostring(ok), tostring(err)))

    elseif cmd == "V121_DUMP_HUD" then
        local found = ""
        pcall(function()
            local widgets = FindAllOf("UI_TutorialTextLine_C")
            if widgets then
                for _, w in pairs(widgets) do
                    if isValid(w) then
                        local vis = -1
                        pcall(function() vis = w:GetVisibility() end)
                        if vis == 0 or vis == 3 or vis == 4 then
                            w:GetClass():ForEachProperty(function(prop)
                                local pn, pcName = nil, nil
                                pcall(function() pn = prop:GetFName():ToString() end)
                                pcall(function() pcName = prop:GetClass():GetFName():ToString() end)
                                if pn and pcName == "ObjectProperty" then
                                    local okV, v = pcall(function() return w[pn] end)
                                    if okV and isValid(v) then
                                        local cn = ""
                                        pcall(function() cn = v:GetClass():GetFName():ToString() end)
                                        if string.find(cn, "TextBlock", 1, true) then
                                            local okT, txt = pcall(function() return v:GetText():ToString() end)
                                            if okT and type(txt) == "string" and #txt > #found then
                                                found = txt
                                            end
                                        end
                                    end
                                end
                            end)
                        end
                    end
                end
            end
        end)
        writeResult("V121_HUD=" .. found)

    elseif cmd == "V122_COUNT_TRAPS" then
        local activeCnt, totalCnt, firstPos = 0, 0, "none"
        pcall(function()
            local traps = FindAllOf("BP_Mousetrap_C")
            if traps then
                for _, t in pairs(traps) do
                    if isValid(t) then
                        local fn = safeName(t)
                        if not string.find(fn, "Default__", 1, true) then
                            totalCnt = totalCnt + 1
                            local deact, hid = false, false
                            pcall(function() deact = (t.Deactivated == true) end)
                            pcall(function() hid = (t.bHidden == true) end)
                            if (not deact) and (not hid) then
                                activeCnt = activeCnt + 1
                                if firstPos == "none" then
                                    pcall(function()
                                        local tl = t:K2_GetActorLocation()
                                        firstPos = string.format("%.0f,%.0f,%.0f", tl.X, tl.Y, tl.Z)
                                    end)
                                end
                            end
                        end
                    end
                end
            end
        end)
        writeResult(string.format("V122_COUNT_TRAPS active=%d total=%d first=%s", activeCnt, totalCnt, firstPos))

    elseif string.sub(cmd, 1, 19) == "V122_MOVE_OPEN_SPOT" then
        -- Move local driver (or local pawn) to flat open farmyard position with explicit X Y Z Yaw
        local xArg, yArg, zArg, yawArg = string.match(cmd, "%S+%s+(%S+)%s+(%S+)%s+(%S+)%s*(%S*)")
        local tx, ty, tz = tonumber(xArg) or -350.0, tonumber(yArg) or -2450.0, tonumber(zArg) or 215.0
        local tyaw = tonumber(yawArg) or 0.0
        local lpc = findLocalPC()
        local pawn = isValid(lpc) and lpc.Pawn or nil
        local ok, err = false, "no_pawn"
        if isValid(pawn) then
            ok, err = pcall(function()
                local rot = { Pitch = 0.0, Yaw = tyaw, Roll = 0.0 }
                pcall(function()
                    local cmc = pawn.CharacterMovement
                    if isValid(cmc) then cmc.Velocity = { X = 0.0, Y = 0.0, Z = 0.0 } end
                end)
                pawn:K2_SetActorLocation({ X = tx, Y = ty, Z = tz }, false, {}, true)
                pcall(function() pawn:K2_SetActorRotation(rot, false) end)
                pcall(function() lpc:SetControlRotation(rot) end)
                local exterm = select(1, getExtermAndRaccoons())
                if isValid(exterm) then
                    pcall(function() exterm:K2_SetActorRotation(rot, false) end)
                end
                syncTeleport(pawn, true)
            end)
        end
        writeResult(string.format("V122_MOVE_OPEN_SPOT ok=%s pos=%.0f,%.0f,%.0f yaw=%.0f err=%s", tostring(ok), tx, ty, tz, tyaw, tostring(err)))

    elseif cmd == "V122_STEP_ON_NEAREST_TRAP" then
        -- Teleport enemy raccoon onto the nearest active BP_Mousetrap_C to verify native trap knockout + sound alert
        local exterm, racs = getExtermAndRaccoons()
        local _, enemy = getEnemyAndDriverRaccoon(exterm, racs)
        local trap, tLoc = nil, nil
        pcall(function()
            local traps = FindAllOf("BP_Mousetrap_C")
            if traps then
                for _, t in pairs(traps) do
                    if isValid(t) and not string.find(safeName(t), "Default__", 1, true) then
                        local deact, hid = false, false
                        pcall(function() deact = (t.Deactivated == true) end)
                        pcall(function() hid = (t.bHidden == true) end)
                        if (not deact) and (not hid) then
                            trap = t
                            tLoc = t:K2_GetActorLocation()
                            break
                        end
                    end
                end
            end
        end)
        local ok, err = false, "missing"
        if isValid(enemy) and isValid(trap) and tLoc then
            ok, err = pcall(function()
                pcall(function() enemy:SetIsHiding_Int(false) end)
                pcall(function() enemy.IsHiding = false end)
                local rH = getCapHalfHeight(enemy) or 24.0
                enemy:K2_SetActorLocation({ X = tLoc.X, Y = tLoc.Y, Z = tLoc.Z + rH + 4.0 }, false, {}, true)
                syncTeleport(enemy, true)
            end)
        end
        writeResult(string.format("V122_STEP_ON_NEAREST_TRAP ok=%s trap=%s err=%s", tostring(ok), safeName(trap), tostring(err)))

    elseif cmd == "V122_ENEMY_STATE" then
        local exterm, racs = getExtermAndRaccoons()
        local _, enemy = getEnemyAndDriverRaccoon(exterm, racs)
        local rag, stun = false, false
        if isValid(enemy) then
            pcall(function() rag = (enemy.Ragdolled == true) end)
            pcall(function() stun = (enemy.Stunned == true) end)
        end
        writeResult(string.format("V122_ENEMY_STATE valid=%s rag=%s stun=%s", tostring(isValid(enemy)), tostring(rag), tostring(stun)))

    elseif cmd == "V130_LOAD_MISSION" then
        local wgs = nil
        pcall(function() local w = pc:GetWorld(); if isValid(w) then wgs = w.GameState end end)
        if not isValid(wgs) then wgs = gs end
        local ok, err = false, "no_gs"
        if isValid(wgs) then
            ok, err = pcall(function() wgs:GameStateDebugID_Int("LoadMapMission") end)
        end
        writeResult(string.format("V130_LOAD_MISSION ok=%s err=%s", tostring(ok), tostring(err)))

    elseif cmd == "V130_BOSS_STATE" then
        local wgs = nil
        pcall(function() local w = pc:GetWorld(); if isValid(w) then wgs = w.GameState end end)
        if not isValid(wgs) then wgs = gs end
        local exterm = select(1, getExtermAndRaccoons())
        local inBoss, escOpen, won, lost, numP = "?", "?", "?", "?", "?"
        if isValid(wgs) then
            pcall(function() inBoss = tostring(wgs.InBossFight) end)
            pcall(function() escOpen = tostring(wgs.EscapeOpen) end)
            pcall(function() won = tostring(wgs.RaccoonsWonTheLevel) end)
            pcall(function() lost = tostring(wgs.RaccoonsLostTheLevel) end)
            pcall(function() numP = tostring(wgs.NumOfPlayers) end)
        end
        local exInBoss, arrived, hid, hp, maxHp, phase2, def, dead = "?", "?", "?", "?", "?", "?", "?", "?"
        if isValid(exterm) then
            pcall(function() exInBoss = tostring(exterm.InBossFight) end)
            pcall(function() arrived = tostring(exterm.Arrived) end)
            pcall(function() hid = tostring(exterm.bHidden == true) end)
            pcall(function() hp = tostring(exterm.BossHP) end)
            pcall(function() maxHp = tostring(exterm.BossMAXHP) end)
            pcall(function() phase2 = tostring(exterm.BossPhase2Active) end)
            pcall(function() def = tostring(exterm.Defeated) end)
            pcall(function() dead = tostring(exterm.Dead) end)
        end
        local vaultCoop = "?"
        pcall(function()
            local vd = FindAllOf("BP_VaultDoor_C")
            if vd then
                for _, d in pairs(vd) do
                    if isValid(d) and not string.find(safeName(d), "Default__", 1, true) then
                        vaultCoop = string.format("%s/%s", tostring(d.IsCoOpInteractible), tostring(d.CoOpInteractible_CustomPlayerCount))
                        break
                    end
                end
            end
        end)
        writeResult(string.format(
            "V130_BOSS_STATE inBoss=%s exInBoss=%s arrived=%s hidden=%s hp=%s maxHp=%s phase2=%s def=%s dead=%s escOpen=%s won=%s lost=%s numP=%s vaultCoop=%s",
            inBoss, exInBoss, arrived, hid, hp, maxHp, phase2, def, dead, escOpen, won, lost, numP, vaultCoop))

    elseif cmd == "V130_TRIGGER_BOSS" then
        local wgs = nil
        pcall(function() local w = pc:GetWorld(); if isValid(w) then wgs = w.GameState end end)
        if not isValid(wgs) then wgs = gs end
        local ped = nil
        pcall(function()
            local list = FindAllOf("BP_TreasurePedestal_C")
            if list then
                for _, p in pairs(list) do
                    if isValid(p) and not string.find(safeName(p), "Default__", 1, true) then
                        ped = p
                        break
                    end
                end
            end
        end)
        local ok, err, method = false, "missing", "none"
        if isValid(ped) then
            method = "pedestal"
            ok, err = pcall(function() ped:TriggerBossSequence() end)
        elseif isValid(wgs) then
            method = "gamestate"
            ok, err = pcall(function()
                wgs:ActivateExterminator()
                wgs:StartBossFight_Int()
            end)
        end
        if ok and isValid(wgs) then
            local enemyPS = nil
            local _, racs = getExtermAndRaccoons()
            if racs and racs[1] and isValid(racs[1].actor) then
                pcall(function() enemyPS = racs[1].actor.PlayerState end)
            end
            pcall(function() wgs:RevealHiddenTask_Int("hideout2_defeatjohn", 0) end)
            pcall(function() wgs:Debug_CompleteAllTasks_Int(enemyPS, false, true, 0) end)
            pcall(function() wgs:Debug_CompleteAllTasks_Int(enemyPS, false, true, 1) end)
        end
        writeResult(string.format("V130_TRIGGER_BOSS ok=%s method=%s ped=%s err=%s", tostring(ok), method, safeName(ped), tostring(err)))

    elseif string.sub(cmd, 1, 16) == "V130_DAMAGE_BOSS" then
        local dmg = tonumber(string.match(cmd, "%S+%s+(%S+)")) or 35
        local exterm, racs = getExtermAndRaccoons()
        local _, enemy = getEnemyAndDriverRaccoon(exterm, racs)
        local enemyPS = isValid(enemy) and enemy.PlayerState or nil
        local ok, err = false, "no_exterm"
        if isValid(exterm) then
            ok, err = pcall(function()
                exterm:BossFight_DamageExterminator_Int(dmg, enemyPS, 0)
            end)
        end
        local hp, maxHp, p2, def = "?", "?", "?", "?"
        if isValid(exterm) then
            pcall(function() hp = tostring(exterm.BossHP) end)
            pcall(function() maxHp = tostring(exterm.BossMAXHP) end)
            pcall(function() p2 = tostring(exterm.BossPhase2Active) end)
            pcall(function() def = tostring(exterm.Defeated) end)
        end
        writeResult(string.format("V130_DAMAGE_BOSS ok=%s dmg=%.0f hp=%s maxHp=%s phase2=%s def=%s err=%s",
            tostring(ok), dmg, hp, maxHp, p2, def, tostring(err)))

    elseif cmd == "V130_PLACE_DYNAMITE" then
        local exterm, racs = getExtermAndRaccoons()
        local _, enemy = getEnemyAndDriverRaccoon(exterm, racs)
        local ok, err, dynName = false, "no_exterm", "none"
        if isValid(exterm) then
            local spawnDiag = {}
            pcall(function()
                local exLoc = exterm:K2_GetActorLocation()
                local exFwd = exterm:GetActorForwardVector()
                local tx = exLoc.X + exFwd.X * 145.0
                local ty = exLoc.Y + exFwd.Y * 145.0
                local tz = exLoc.Z - (getCapHalfHeight(exterm) or 140.0) + 25.0
                local function findDynamite()
                    local items = FindAllOf("BP_PhysicsItem_Dynamite_C")
                    if items then
                        for _, it in pairs(items) do
                            if isValid(it) and not string.find(safeName(it), "Default__", 1, true) then
                                return it
                            end
                        end
                    end
                    local allItems = FindAllOf("BP_PhysicsItem_C")
                    if allItems then
                        for _, it in pairs(allItems) do
                            if isValid(it) and not string.find(safeName(it), "Default__", 1, true) then
                                local id = nil
                                pcall(function()
                                    local info = it.ItemInfoInGame
                                    local v = info and info.ItemID_2_2DAEC5FF4A672CE54E8BE6949967755E
                                    id = (type(v) == "string") and v or (v and v:ToString())
                                end)
                                if type(id) == "string" and string.find(string.lower(id), "dynamite", 1, true) then
                                    return it
                                end
                            end
                        end
                    end
                    return nil
                end

                local item = findDynamite()
                if not isValid(item) and isValid(enemy) then
                    local okH, errH = pcall(function() enemy:Server_ForceSpawnItemInHands_Int("dynamite_01", {}) end)
                    local okD, errD = pcall(function() enemy:DropCurrentItem({ X = 0.0, Y = 0.0, Z = 0.0 }, 0.0, false) end)
                    spawnDiag[#spawnDiag + 1] = string.format("hand=%s(%s),drop=%s(%s)", tostring(okH), tostring(errH), tostring(okD), tostring(errD))
                    item = findDynamite()
                end
                if not isValid(item) and isValid(enemy) then
                    local boxes = FindAllOf("BP_DynamiteBox_C")
                    if boxes then
                        for _, box in pairs(boxes) do
                            if isValid(box) and not string.find(safeName(box), "Default__", 1, true) then
                                local okB, errB = pcall(function() box:Server_ForceSpawnItem_Int() end)
                                local okP, errP = pcall(function() box:InteractSuccess_Server(enemy.PlayerState, enemy, true) end)
                                local okD2, errD2 = pcall(function() enemy:DropCurrentItem({ X = 0.0, Y = 0.0, Z = 0.0 }, 0.0, false) end)
                                spawnDiag[#spawnDiag + 1] = string.format("box=%s/%s/%s(%s)", tostring(okB), tostring(okP), tostring(okD2), tostring(errD2))
                                item = findDynamite()
                                break
                            end
                        end
                    end
                end
                if not isValid(item) then
                    local gm = nil
                    pcall(function()
                        local w = pc:GetWorld()
                        gm = isValid(w) and w.AuthorityGameMode or nil
                    end)
                    if isValid(gm) then
                        local out = {}
                        local okG, errG = pcall(function()
                            gm:Server_SpawnItemFromID_Int(
                                "dynamite_01",
                                { X = tx, Y = ty, Z = tz },
                                true,
                                { Pitch = 0.0, Yaw = 0.0, Roll = 0.0 },
                                true,
                                false,
                                { X = 0.0, Y = 0.0, Z = 0.0 },
                                { X = 0.0, Y = 0.0, Z = 0.0 },
                                false,
                                {},
                                false,
                                false,
                                exterm,
                                false,
                                out
                            )
                        end)
                        spawnDiag[#spawnDiag + 1] = string.format("gm=%s(%s)", tostring(okG), tostring(errG))
                        if type(out) == "table" and isValid(out.SpawnedItem) then
                            item = out.SpawnedItem
                        else
                            item = findDynamite()
                        end
                    end
                end
                if isValid(item) then
                    dynName = safeName(item)
                    local itemKey = dynName
                    local allClear = FindAllOf("BP_PhysicsItem_C")
                    if allClear then
                        for _, it in pairs(allClear) do
                            local sName = safeName(it)
                            if isValid(it) and sName ~= itemKey and not string.find(sName, "Default__", 1, true) then
                                pcall(function()
                                    local p = it:K2_GetActorLocation()
                                    if p then
                                        local dx, dy = p.X - exLoc.X, p.Y - exLoc.Y
                                        if dx * dx + dy * dy <= 420.0 * 420.0 then
                                            it:K2_SetActorLocation({ X = p.X + 2000.0, Y = p.Y, Z = p.Z + 100.0 }, false, {}, true)
                                        end
                                    end
                                end)
                            end
                        end
                    end
                    pcall(function() item:SetActorHiddenInGame(false) end)
                    pcall(function() item.bHiddenInGame = false end)
                    item:K2_SetActorLocation({ X = tx, Y = ty, Z = tz }, false, {}, true)
                    ok, err = true, nil
                else
                    err = "no_dynamite_item:" .. table.concat(spawnDiag, ";")
                end
            end)
        end
        writeResult(string.format("V130_PLACE_DYNAMITE ok=%s item=%s err=%s", tostring(ok), dynName, tostring(err)))

    elseif cmd == "V130_ESCAPE_ENEMY" then
        local exterm, racs = getExtermAndRaccoons()
        local _, enemy = getEnemyAndDriverRaccoon(exterm, racs)
        local wgs = nil
        pcall(function() local w = pc:GetWorld(); if isValid(w) then wgs = w.GameState end end)
        if not isValid(wgs) then wgs = gs end
        local ok, err, escOpen = false, "missing", "?"
        if isValid(enemy) and isValid(wgs) then
            pcall(function() escOpen = tostring(wgs.EscapeOpen) end)
            local ps = enemy.PlayerState
            if isValid(ps) then
                ok, err = pcall(function() ps:EscapeSuccess(true) end)
            else
                err = "no_ps"
            end
        end
        writeResult(string.format("V130_ESCAPE_ENEMY ok=%s escOpen=%s err=%s", tostring(ok), escOpen, tostring(err)))

    elseif cmd == "V131_LOAD_MISSION" then
        local w, wgs, wName = nil, nil, nil
        pcall(function()
            w = pc:GetWorld()
            if isValid(w) then
                wgs = w.GameState
                wName = safeName(w)
            end
        end)
        if not isValid(wgs) then wgs = gs end
        local ok, err = false, "no_gs"
        local trigOk, inBoss = false, "?"
        if isValid(wgs) then
            ok, err = pcall(function() wgs:GameStateDebugID_Int("LoadMapMission") end)
            pcall(function()
                wgs.AddedStartingMissionStates = true
                wgs:AddMissionState_Int("DynamiteHeist", nil)
                wgs:AddMissionState_Int("WinUnlocksJimothy", nil)
            end)
            pcall(function()
                for _, c in pairs(FindAllOf("BP_BossNPCCloset_C") or {}) do
                    if isValid(c) and not string.find(safeName(c), "Default__", 1, true)
                        and (not wName or safeName(c:GetWorld()) == wName)
                        and c.WatchMainBossHP ~= true and c.Triggered ~= true then
                        c:TriggerNPC()
                        trigOk = true
                        break
                    end
                end
            end)
            pcall(function() inBoss = tostring(wgs.InBossFight) end)
        end
        writeResult(string.format("V131_LOAD_MISSION ok=%s trig=%s inBoss=%s err=%s",
            tostring(ok), tostring(trigOk), inBoss, tostring(err)))

    elseif cmd == "V131_STATE" then
        local w, wgs, wName = nil, nil, nil
        pcall(function()
            w = pc:GetWorld()
            if isValid(w) then
                wgs = w.GameState
                wName = safeName(w)
            end
        end)
        if not isValid(wgs) then wgs = gs end
        local function inCurWorld(obj)
            if not isValid(obj) then return false end
            if not wName then return true end
            local ok, match = pcall(function() return safeName(obj:GetWorld()) == wName end)
            return ok and match == true
        end
        local john, joe = nil, nil
        pcall(function()
            for _, e in pairs(FindAllOf("BP_Exterminator_C") or {}) do
                if isValid(e) and not string.find(safeName(e), "Default__", 1, true) and inCurWorld(e) then
                    local cls = ""
                    pcall(function() cls = e:GetClass():GetFName():ToString() end)
                    local tag = ""
                    pcall(function() tag = tostring(e.BossTaskTag) end)
                    if cls == "BP_Exterminator_Joe_C" or tag == "BossHP_Joe" then
                        if not joe then joe = e end
                    else
                        if not john then john = e end
                    end
                end
            end
            for _, e in pairs(FindAllOf("BP_Exterminator_Joe_C") or {}) do
                if isValid(e) and not string.find(safeName(e), "Default__", 1, true) and inCurWorld(e) then
                    if not joe then joe = e end
                end
            end
        end)
        local function fmtBoss(b)
            if not isValid(b) then return "missing" end
            local arr, inB, hp, mhp, p2, def, dead, rake, par = "?", "?", "?", "?", "?", "?", "?", "?", "nil"
            pcall(function() arr = tostring(b.Arrived) end)
            pcall(function() inB = tostring(b.InBossFight) end)
            pcall(function() hp = tostring(b.BossHP) end)
            pcall(function() mhp = tostring(b.BossMAXHP) end)
            pcall(function() p2 = tostring(b.BossPhase2Active) end)
            pcall(function() def = tostring(b.Defeated) end)
            pcall(function() dead = tostring(b.Dead) end)
            pcall(function() rake = tostring(b.UseRakeGadget) end)
            pcall(function()
                local p = b:GetAttachParentActor()
                if isValid(p) then par = p:GetClass():GetFName():ToString() end
            end)
            return string.format("arr=%s,inB=%s,hp=%s/%s,p2=%s,def=%s,dead=%s,rake=%s,par=%s",
                arr, inB, hp, mhp, p2, def, dead, rake, par)
        end
        local inBoss, escOpen, won, lost, numP = "?", "?", "?", "?", "?"
        if isValid(wgs) then
            pcall(function() inBoss = tostring(wgs.InBossFight) end)
            pcall(function() escOpen = tostring(wgs.EscapeOpen) end)
            pcall(function() won = tostring(wgs.RaccoonsWonTheLevel) end)
            pcall(function() lost = tostring(wgs.RaccoonsLostTheLevel) end)
            pcall(function() numP = tostring(wgs.NumOfPlayers) end)
        end
        local hideDoor, keyDoor = "?", "?"
        pcall(function()
            for _, d in pairs(FindAllOf("BP_HideoutDoors_C") or {}) do
                if isValid(d) and not string.find(safeName(d), "Default__", 1, true) and inCurWorld(d) then
                    hideDoor = string.format("%s/%s", tostring(d.IsCoOpInteractible), tostring(d.CoOpInteractible_CustomPlayerCount))
                    break
                end
            end
        end)
        pcall(function()
            for _, d in pairs(FindAllOf("BP_VaultKeyDoor_C") or {}) do
                if isValid(d) and not string.find(safeName(d), "Default__", 1, true) and inCurWorld(d) then
                    local drops = 0
                    pcall(function() drops = d.DroppedKeyIDs:GetArrayNum() end)
                    keyDoor = string.format("req=%s/%s,open=%s,keys=%d", tostring(d.RequiredCount), tostring(d.RequiredKeyholes), tostring(d.VaultOpen), drops)
                    break
                end
            end
        end)
        local closetPct, closetTrig = "?", "?"
        pcall(function()
            for _, c in pairs(FindAllOf("BP_BossNPCCloset_C") or {}) do
                if isValid(c) and not string.find(safeName(c), "Default__", 1, true) and inCurWorld(c) and c.WatchMainBossHP == true then
                    closetPct = tostring(c.TriggerHPPercent)
                    closetTrig = tostring(c.Triggered)
                    break
                end
            end
        end)
        writeResult(string.format(
            "V131_STATE inBoss=%s escOpen=%s won=%s lost=%s numP=%s hideDoor=%s keyDoor=%s closet=%s/%s john=[%s] joe=[%s]",
            inBoss, escOpen, won, lost, numP, hideDoor, keyDoor, closetPct, closetTrig, fmtBoss(john), fmtBoss(joe)))

    elseif string.sub(cmd, 1, 18) == "V131_DAMAGE_TARGET" then
        local who, dmgStr = string.match(cmd, "^V131_DAMAGE_TARGET%s+(%S+)%s+(%S+)")
        local dmg = tonumber(dmgStr) or 30
        who = string.lower(who or "john")
        local w, wName = nil, nil
        pcall(function() w = pc:GetWorld(); if isValid(w) then wName = safeName(w) end end)
        local target = nil
        local racs = {}
        pcall(function()
            for _, r in pairs(FindAllOf("BP_Raccoon_C") or {}) do
                if isValid(r) and not string.find(safeName(r), "Default__", 1, true) and (not wName or safeName(r:GetWorld()) == wName) then
                    racs[#racs + 1] = r
                end
            end
            for _, e in pairs(FindAllOf("BP_Exterminator_C") or {}) do
                if isValid(e) and not string.find(safeName(e), "Default__", 1, true) and (not wName or safeName(e:GetWorld()) == wName) then
                    local cls = ""
                    pcall(function() cls = e:GetClass():GetFName():ToString() end)
                    local tag = ""
                    pcall(function() tag = tostring(e.BossTaskTag) end)
                    local isJoe = (cls == "BP_Exterminator_Joe_C" or tag == "BossHP_Joe")
                    if (who == "joe" and isJoe) or (who ~= "joe" and not isJoe) then
                        target = e
                        break
                    end
                end
            end
        end)
        local _, enemy = getEnemyAndDriverRaccoon(target, racs)
        local enemyPS = isValid(enemy) and enemy.PlayerState or nil
        local ok, err = false, "no_target"
        if isValid(target) then
            ok, err = pcall(function()
                target:BossFight_DamageExterminator_Int(dmg, enemyPS, 0)
            end)
        end
        local hp, maxHp, def = "?", "?", "?"
        if isValid(target) then
            pcall(function() hp = tostring(target.BossHP) end)
            pcall(function() maxHp = tostring(target.BossMAXHP) end)
            pcall(function() def = tostring(target.Defeated) end)
        end
        writeResult(string.format("V131_DAMAGE_TARGET ok=%s who=%s dmg=%.0f hp=%s/%s def=%s err=%s",
            tostring(ok), who, dmg, hp, maxHp, def, tostring(err)))

    elseif cmd == "V131_COMPLETE_RESCUE" then
        local w, wgs, wName = nil, nil, nil
        pcall(function() w = pc:GetWorld(); if isValid(w) then wgs = w.GameState; wName = safeName(w) end end)
        if not isValid(wgs) then wgs = gs end
        local enemyPS = nil
        pcall(function()
            local exterm = select(1, getExtermAndRaccoons())
            local racs = {}
            for _, r in pairs(FindAllOf("BP_Raccoon_C") or {}) do
                if isValid(r) and not string.find(safeName(r), "Default__", 1, true) and (not wName or safeName(r:GetWorld()) == wName) then
                    racs[#racs + 1] = r
                end
            end
            local _, enemy = getEnemyAndDriverRaccoon(exterm, racs)
            if isValid(enemy) then enemyPS = enemy.PlayerState end
        end)
        local ok, err = false, "no_gs"
        local preDiag, postDiag = "", ""
        local function fmtTaskDiag(gsObj)
            local tCnt, cCnt, cm = -1, -1, "?"
            pcall(function() tCnt = gsObj.CurrentMission.Tasks_50_34F6085D48A9AA3BFA03E68ABABBE1CB:GetArrayNum() end)
            pcall(function() cCnt = gsObj.CompletedTasks:GetArrayNum() end)
            pcall(function() cm = tostring(gsObj.CompletedMission) end)
            return string.format("t=%d,c=%d,cm=%s", tCnt, cCnt, cm)
        end
        if isValid(wgs) then
            preDiag = fmtTaskDiag(wgs)
            ok, err = pcall(function()
                wgs:Debug_CompleteAllTasks_Int(enemyPS, false, false, 0)
            end)
            postDiag = fmtTaskDiag(wgs)
        end
        local escOpen = "?"
        pcall(function() if isValid(wgs) then escOpen = tostring(wgs.EscapeOpen) end end)
        writeResult(string.format("V131_COMPLETE_RESCUE ok=%s escOpen=%s pre=[%s] post=[%s] err=%s", tostring(ok), escOpen, preDiag, postDiag, tostring(err)))

    elseif string.sub(cmd, 1, 12) == "V132_TRAVEL " then
        local targetMap = string.gsub(string.sub(cmd, 13), "^%s*(.-)%s*$", "%1")
        local w, wgs = nil, nil
        pcall(function() w = pc:GetWorld(); if isValid(w) then wgs = w.GameState end end)
        if not isValid(wgs) then wgs = gs end
        local ok, err = false, "no_gs"
        if isValid(wgs) and #targetMap > 0 then
            ok, err = pcall(function() wgs:ServerAdvanceToNextMap_Int(targetMap) end)
        end
        writeResult(string.format("V132_TRAVEL ok=%s map=%s err=%s", tostring(ok), targetMap, tostring(err)))

    elseif string.sub(cmd, 1, 23) == "V132_PLACE_SPECIAL_DOOR" then
        local clsArg = string.match(cmd, "^V132_PLACE_SPECIAL_DOOR%s+(%S+)") or "BP_OneWayDoor_DoubleDoor_C"
        local wName = nil
        pcall(function() local w = pc:GetWorld(); if isValid(w) then wName = safeName(w) end end)
        local function inCurW(o)
            if not isValid(o) then return false end
            if not wName then return true end
            local ow = nil
            pcall(function() ow = safeName(o:GetWorld()) end)
            return ow == wName
        end
        local exterm, racs = getExtermAndRaccoons()
        local driver = getEnemyAndDriverRaccoon(exterm, racs)
        local targetDoor = nil
        pcall(function()
            for _, d in pairs(FindAllOf(clsArg) or {}) do
                if inCurW(d) and not string.find(safeName(d), "Default__", 1, true) then
                    local act = false
                    pcall(function() act = (d.IsActivated == true) end)
                    if not act then targetDoor = d; break end
                end
            end
        end)
        if isValid(targetDoor) and isValid(driver) and isValid(pc) and pc.Pawn == driver then
            local dl, df = nil, { X = 1.0, Y = 0.0, Z = 0.0 }
            pcall(function()
                local dm = targetDoor.DoorMesh
                if isValid(dm) then dl = dm:K2_GetComponentLocation() end
            end)
            if not dl then pcall(function() dl = targetDoor:K2_GetActorLocation() end) end
            pcall(function() df = targetDoor:GetActorForwardVector() end)
            local dH = getCapHalfHeight(driver) or 134.0
            local tx, ty, tz = dl.X + df.X * 170.0, dl.Y + df.Y * 170.0, dl.Z + dH + 10.0
            local faceYaw = math.deg(math.atan(dl.Y - ty, dl.X - tx))
            local faceRot = { Pitch = 0.0, Yaw = faceYaw, Roll = 0.0 }
            local ok, err = pcall(function()
                driver:K2_SetActorLocation({ X = tx, Y = ty, Z = tz }, false, {}, true)
                pcall(function() driver:K2_SetActorRotation(faceRot, false) end)
                pcall(function() pc:SetControlRotation(faceRot) end)
                syncTeleport(driver, true)
            end)
            local actNow = false
            pcall(function() actNow = (targetDoor.IsActivated == true) end)
            writeResult(string.format("V132_PLACE_SPECIAL_DOOR ok=%s act=%s door=%s err=%s", tostring(ok), tostring(actNow), safeName(targetDoor), tostring(err)))
        else
            writeResult(string.format("V132_PLACE_SPECIAL_DOOR ok=false door=%s driver=%s pawnMatch=%s", safeName(targetDoor), safeName(driver), tostring(isValid(pc) and pc.Pawn == driver)))
        end

    elseif string.sub(cmd, 1, 23) == "V132_SPECIAL_DOOR_STATE" then
        local clsArg = string.match(cmd, "^V132_SPECIAL_DOOR_STATE%s+(%S+)") or "BP_OneWayDoor_DoubleDoor_C"
        local wName = nil
        pcall(function() local w = pc:GetWorld(); if isValid(w) then wName = safeName(w) end end)
        local cnt, actCnt = 0, 0
        pcall(function()
            for _, d in pairs(FindAllOf(clsArg) or {}) do
                if isValid(d) and not string.find(safeName(d), "Default__", 1, true) then
                    local ow = nil
                    pcall(function() ow = safeName(d:GetWorld()) end)
                    if not wName or ow == wName then
                        cnt = cnt + 1
                        if d.IsActivated == true then actCnt = actCnt + 1 end
                    end
                end
            end
        end)
        writeResult(string.format("V132_SPECIAL_DOOR_STATE cls=%s count=%d act=%d", clsArg, cnt, actCnt))

    elseif string.sub(cmd, 1, 19) == "V132_TEST_DOG_ALERT" then
        local mode = string.match(cmd, "^V132_TEST_DOG_ALERT%s+(%S+)") or "driver"
        local wName = nil
        pcall(function() local w = pc:GetWorld(); if isValid(w) then wName = safeName(w) end end)
        local exterm, racs = getExtermAndRaccoons()
        local driver, enemy = getEnemyAndDriverRaccoon(exterm, racs)
        local target = (mode == "enemy") and enemy or driver
        local dog, dogLoc = nil, nil
        pcall(function()
            for _, d in pairs(FindAllOf("BP_MinorAI_Dog_C") or {}) do
                if isValid(d) and not string.find(safeName(d), "Default__", 1, true) then
                    local ow = nil
                    pcall(function() ow = safeName(d:GetWorld()) end)
                    if not wName or ow == wName then
                        dog = d
                        dogLoc = d:K2_GetActorLocation()
                        break
                    end
                end
            end
        end)
        if not isValid(dog) and isValid(exterm) then
            pcall(function()
                local w = pc:GetWorld()
                local cls = StaticFindObject("/Game/BP/Gameplay/MinorAI/BP_MinorAI_Dog.BP_MinorAI_Dog_C")
                if not isValid(cls) and type(LoadAsset) == "function" then
                    cls = LoadAsset("/Game/BP/Gameplay/MinorAI/BP_MinorAI_Dog.BP_MinorAI_Dog_C")
                end
                local pt = nil
                for _, p in pairs(FindAllOf("BP_AIPatrolPoints_Dog_C") or {}) do
                    if isValid(p) and not string.find(safeName(p), "Default__", 1, true) then
                        local ow = nil
                        pcall(function() ow = safeName(p:GetWorld()) end)
                        if not wName or ow == wName then pt = p; break end
                    end
                end
                local sloc = isValid(pt) and pt:K2_GetActorLocation() or exterm:K2_GetActorLocation()
                if isValid(w) and isValid(cls) and sloc then
                    dog = w:SpawnActor(cls, sloc, { Pitch = 0.0, Yaw = 0.0, Roll = 0.0 })
                    if isValid(dog) then dogLoc = dog:K2_GetActorLocation() end
                end
            end)
        end
        if not isValid(dog) and isValid(exterm) then
            dog = exterm
            pcall(function() dogLoc = exterm:K2_GetActorLocation() end)
        end
        local exCtrl = nil
        if isValid(exterm) then pcall(function() exCtrl = exterm:GetController() end) end
        local ok, err = false, "missing_actor"
        if isValid(exCtrl) and isValid(dog) and dogLoc and isValid(target) then
            ok, err = pcall(function()
                exCtrl:ForceExterminatorToLocationIfNearby_Int(dogLoc, 2000.0, 5000.0, dog, false, {}, false, true, dog, target)
            end)
        end
        writeResult(string.format("V132_TEST_DOG_ALERT ok=%s mode=%s dog=%s target=%s err=%s", tostring(ok), mode, safeName(dog), safeName(target), tostring(err)))

    elseif cmd == "V132_TEST_SECURITY_WING_DOOR" then
        local wName = nil
        pcall(function() local w = pc:GetWorld(); if isValid(w) then wName = safeName(w) end end)
        local exterm, racs = getExtermAndRaccoons()
        local _, enemy = getEnemyAndDriverRaccoon(exterm, racs)
        local enemyPS = isValid(enemy) and enemy.PlayerState or nil
        local total, scaled, targetDoor = 0, 0, nil
        pcall(function()
            for _, d in pairs(FindAllOf("BP_SecurityWingDoors_C") or {}) do
                if isValid(d) and not string.find(safeName(d), "Default__", 1, true) then
                    local ow = nil
                    pcall(function() ow = safeName(d:GetWorld()) end)
                    if not wName or ow == wName then
                        total = total + 1
                        if d.IsCoOpInteractible == false and d.CoOpInteractible_CustomPlayerCount == 1 then
                            scaled = scaled + 1
                        end
                        if not targetDoor and d.IsActivated ~= true then
                            targetDoor = d
                        end
                    end
                end
            end
        end)
        local ok, err = false, "no_door"
        if isValid(targetDoor) then
            ok, err = pcall(function()
                targetDoor:Server_ActivateInteraction(enemyPS, {}, "")
            end)
        end
        writeResult(string.format("V132_TEST_SECURITY_WING_DOOR ok=%s total=%d scaled=%d door=%s err=%s", tostring(ok), total, scaled, safeName(targetDoor), tostring(err)))

    elseif cmd == "V132_TEST_BARN_DOOR" then
        local wName = nil
        pcall(function() local w = pc:GetWorld(); if isValid(w) then wName = safeName(w) end end)
        local exterm, racs = getExtermAndRaccoons()
        local _, enemy = getEnemyAndDriverRaccoon(exterm, racs)
        local enemyPS = isValid(enemy) and enemy.PlayerState or nil
        local targetDoor = nil
        pcall(function()
            for _, d in pairs(FindAllOf("BP_BarnDoors_C") or {}) do
                if isValid(d) and not string.find(safeName(d), "Default__", 1, true) then
                    local ow = nil
                    pcall(function() ow = safeName(d:GetWorld()) end)
                    if (not wName or ow == wName) and d.IsActivated ~= true then
                        targetDoor = d; break
                    end
                end
            end
        end)
        local ok, err = false, "no_barn_door"
        if isValid(targetDoor) then
            ok, err = pcall(function()
                targetDoor:Server_ActivateInteraction(enemyPS, {}, "")
            end)
        end
        writeResult(string.format("V132_TEST_BARN_DOOR ok=%s door=%s err=%s", tostring(ok), safeName(targetDoor), tostring(err)))

    elseif string.sub(cmd, 1, 23) == "V132_TEST_MOTION_SENSOR" then
        local mode = string.match(cmd, "^V132_TEST_MOTION_SENSOR%s+(%S+)") or "driver"
        local wName = nil
        pcall(function() local w = pc:GetWorld(); if isValid(w) then wName = safeName(w) end end)
        local exterm, racs = getExtermAndRaccoons()
        local driver, enemy = getEnemyAndDriverRaccoon(exterm, racs)
        local sen, senLoc = nil, nil
        pcall(function()
            for _, s in pairs(FindAllOf("BP_Trap_MotionSensor_C") or {}) do
                if isValid(s) and not string.find(safeName(s), "Default__", 1, true) then
                    local ow = nil
                    pcall(function() ow = safeName(s:GetWorld()) end)
                    if not wName or ow == wName then
                        sen = s
                        senLoc = s:K2_GetActorLocation()
                        break
                    end
                end
            end
        end)
        local exCtrl = nil
        if isValid(exterm) then pcall(function() exCtrl = exterm:GetController() end) end
        local ok, err = false, "missing_sensor"
        if isValid(sen) and senLoc and isValid(exCtrl) then
            if mode == "driver" then
                -- Move enemy far away so only exterm/driverPawn is near sensor
                if isValid(enemy) then
                    pcall(function() enemy:K2_SetActorLocation({ X = senLoc.X + 4000.0, Y = senLoc.Y + 4000.0, Z = senLoc.Z }, false, {}, true) end)
                end
                if isValid(driver) then
                    pcall(function()
                        driver:K2_SetActorLocation({ X = senLoc.X + 80.0, Y = senLoc.Y, Z = senLoc.Z + 80.0 }, false, {}, true)
                        syncTeleport(driver, true)
                    end)
                end
            else
                if isValid(enemy) then
                    pcall(function() enemy:K2_SetActorLocation({ X = senLoc.X + 80.0, Y = senLoc.Y, Z = senLoc.Z + 80.0 }, false, {}, true) end)
                end
            end
            ok, err = pcall(function()
                sen["Activated?"] = true
                sen.AlarmHasTriggered = true
                exCtrl:ForceExterminatorToLocation_Int(senLoc, false)
            end)
        end
        local alarmAft = "?"
        if isValid(sen) then pcall(function() alarmAft = tostring(sen.AlarmHasTriggered) end) end
        writeResult(string.format("V132_TEST_MOTION_SENSOR ok=%s mode=%s alarmAfter=%s sen=%s err=%s", tostring(ok), mode, alarmAft, safeName(sen), tostring(err)))

    elseif cmd == "V132_TEST_FIREALARM" then
        local wName = nil
        pcall(function() local w = pc:GetWorld(); if isValid(w) then wName = safeName(w) end end)
        local exterm, racs = getExtermAndRaccoons()
        local _, enemy = getEnemyAndDriverRaccoon(exterm, racs)
        local enemyPS = isValid(enemy) and enemy.PlayerState or nil
        local sw = nil
        pcall(function()
            for _, s in pairs(FindAllOf("BP_FireAlarmSwitch_C") or {}) do
                if isValid(s) and not string.find(safeName(s), "Default__", 1, true) then
                    local ow = nil
                    pcall(function() ow = safeName(s:GetWorld()) end)
                    if not wName or ow == wName then sw = s; break end
                end
            end
        end)
        local ok, err = false, "no_switch"
        if isValid(sw) then
            ok, err = pcall(function() sw:HandleServerActivated(enemyPS) end)
        end
        local tripped = "?"
        if isValid(sw) then pcall(function() tripped = tostring(sw.bSwitchTripped) end) end
        writeResult(string.format("V132_TEST_FIREALARM ok=%s tripped=%s sw=%s err=%s", tostring(ok), tripped, safeName(sw), tostring(err)))

    elseif string.sub(cmd, 1, 22) == "V132_TEST_SECURITY_CAM" then
        local mode = string.match(cmd, "^V132_TEST_SECURITY_CAM%s+(%S+)") or "track_driver"
        local wName = nil
        pcall(function() local w = pc:GetWorld(); if isValid(w) then wName = safeName(w) end end)
        local exterm, racs = getExtermAndRaccoons()
        local driver, enemy = getEnemyAndDriverRaccoon(exterm, racs)
        local cam, camLoc = nil, nil
        pcall(function()
            for _, c in pairs(FindAllOf("BP_Trap_SecurityCamera_C") or {}) do
                if isValid(c) and not string.find(safeName(c), "Default__", 1, true) then
                    local ow = nil
                    pcall(function() ow = safeName(c:GetWorld()) end)
                    if not wName or ow == wName then
                        cam = c
                        camLoc = c:K2_GetActorLocation()
                        break
                    end
                end
            end
        end)
        local exCtrl = nil
        if isValid(exterm) then pcall(function() exCtrl = exterm:GetController() end) end
        local ok, err = false, "no_cam"
        if isValid(cam) and camLoc then
            if mode == "track_driver" then
                ok, err = pcall(function()
                    cam["Activated?"] = true
                    cam.TrackedRaccoon = driver
                    cam.IsTracking = true
                    cam.DetectionProgress = 0.85
                end)
            elseif mode == "check_cam" then
                ok, err = true, "nil"
            elseif mode == "alert_driver" and isValid(exCtrl) then
                if isValid(enemy) then
                    pcall(function() enemy:K2_SetActorLocation({ X = camLoc.X + 4000.0, Y = camLoc.Y + 4000.0, Z = camLoc.Z }, false, {}, true) end)
                end
                ok, err = pcall(function()
                    cam.TrackedRaccoon = driver
                    cam.AlarmHasTriggered = true
                    exCtrl:ForceExterminatorToLocation_Int(camLoc, false)
                end)
            elseif mode == "alert_enemy" and isValid(exCtrl) then
                if isValid(enemy) then
                    pcall(function() enemy:K2_SetActorLocation({ X = camLoc.X + 80.0, Y = camLoc.Y, Z = camLoc.Z - 60.0 }, false, {}, true) end)
                end
                ok, err = pcall(function()
                    cam.TrackedRaccoon = enemy
                    cam.AlarmHasTriggered = true
                    exCtrl:ForceExterminatorToLocation_Int(camLoc, false)
                end)
            end
        end
        local prog, trk, trkNil = "?", "?", "?"
        if isValid(cam) then
            pcall(function() prog = string.format("%.2f", cam.DetectionProgress or -1) end)
            pcall(function() trk = tostring(cam.IsTracking) end)
            pcall(function() trkNil = tostring(not isValid(cam.TrackedRaccoon)) end)
        end
        writeResult(string.format("V132_TEST_SECURITY_CAM ok=%s mode=%s prog=%s trk=%s trkNil=%s cam=%s err=%s", tostring(ok), mode, prog, trk, trkNil, safeName(cam), tostring(err)))

    elseif cmd == "V133_STATE" then
        local exterm, racs = getExtermAndRaccoons()
        local driver = select(1, getEnemyAndDriverRaccoon(exterm, racs))
        local driverName = safeName(driver)
        local driverPSFull = nil
        if isValid(driver) then
            pcall(function()
                if isValid(driver.PlayerState) then driverPSFull = safeName(driver.PlayerState) end
            end)
        end
        local wgs = nil
        pcall(function() local w = pc:GetWorld(); if isValid(w) then wgs = w.GameState end end)
        if not isValid(wgs) then wgs = gs end
        local enemyTotal, freeCnt, capCnt, escCnt = 0, 0, 0, 0
        if isValid(wgs) and wgs.PlayerArray and type(wgs.PlayerArray.ForEach) == "function" then
            wgs.PlayerArray:ForEach(function(_, elem)
                local ps = nil
                pcall(function() ps = elem:get() end)
                if isValid(ps) then
                    local inactive = false
                    pcall(function() inactive = (ps.bIsInactive == true) end)
                    if not inactive and (not driverPSFull or safeName(ps) ~= driverPSFull) then
                        enemyTotal = enemyTotal + 1
                        local cap, esc = false, false
                        pcall(function() cap = (ps["HasBeenCaptured?"] == true) end)
                        pcall(function() esc = (ps["Escaped?"] == true) end)
                        if cap then capCnt = capCnt + 1 end
                        if esc then escCnt = escCnt + 1 end
                        if not cap and not esc then freeCnt = freeCnt + 1 end
                    end
                end
            end)
        end
        local cws, dMax, rawChase, rawCarry, numP, fourP, trapActive = -1, -1, -1, -1, -1, "?", 0
        if isValid(exterm) then
            pcall(function() cws = tonumber(exterm.CurrentWalkSpeed) or -1 end)
            pcall(function() rawChase = tonumber(exterm.ChaseSpeed_) or -1 end)
            pcall(function() rawCarry = tonumber(exterm.CarryToCageSpeed) or -1 end)
        end
        if isValid(driver) then
            pcall(function() dMax = tonumber(driver.CharacterMovement.MaxWalkSpeed) or -1 end)
        end
        if isValid(wgs) then
            pcall(function() numP = tonumber(wgs.NumOfPlayers) or -1 end)
            pcall(function() fourP = tostring(wgs.FourPlayerOverridesActive == true) end)
        end
        pcall(function()
            for _, t in pairs(FindAllOf("BP_Mousetrap_C") or {}) do
                if isValid(t) and not string.find(safeName(t), "Default__", 1, true) then
                    local deact, hid = false, false
                    pcall(function() deact = (t.Deactivated == true) end)
                    pcall(function() hid = (t.bHidden == true) end)
                    if not deact and not hid then trapActive = trapActive + 1 end
                end
            end
        end)
        writeResult(string.format(
            "V133_STATE enemies=%d free=%d cap=%d esc=%d cws=%.1f dMax=%.1f rawChase=%.1f rawCarry=%.1f numP=%d fourP=%s trapAct=%d driver=%s",
            enemyTotal, freeCnt, capCnt, escCnt, cws, dMax, rawChase, rawCarry, numP, fourP, trapActive, driverName
        ))

    elseif cmd == "V133_DROP_CARRY" then
        local exterm, racs = getExtermAndRaccoons()
        local ok, err = false, "no_exterm"
        if isValid(exterm) then
            ok, err = pcall(function()
                local cr = exterm.CarriedRaccoon
                if isValid(cr) then
                    pcall(function() cr:HandleRaccoonCarried(false, exterm, false) end)
                end
                exterm:ClearCarriedRaccoon_Int()
            end)
        end
        writeResult(string.format("V133_DROP_CARRY ok=%s err=%s", tostring(ok), tostring(err)))

    elseif cmd == "V134_TEST_LAST_RACCOON_ALERT" then
        local okCall = pcall(function() pc:OC_YouAreLastRaccoon() end)
        if type(ExecuteInGameThreadWithDelay) == "function" then
            ExecuteInGameThreadWithDelay(180, function()
                local total, visCount = 0, 0
                pcall(function()
                    local list = FindAllOf("UI_LastPlayerLeft_C")
                    for _, w in pairs(list or {}) do
                        if isValid(w) and not string.find(safeName(w), "Default__", 1, true) then
                            total = total + 1
                            local inVp, vis = false, 1
                            pcall(function() inVp = (w:IsInViewport() == true) end)
                            pcall(function() vis = tonumber(w:GetVisibility()) or 0 end)
                            if inVp and vis ~= 1 and vis ~= 2 then visCount = visCount + 1 end
                        end
                    end
                end)
                writeResult(string.format("V134_LAST_RACCOON okCall=%s total=%d vis=%d", tostring(okCall), total, visCount))
            end)
        end

    elseif cmd == "V134_CLEAR_LAST_RACCOON_ALERT" then
        pcall(function()
            for _, w in pairs(FindAllOf("UI_LastPlayerLeft_C") or {}) do
                if isValid(w) and not string.find(safeName(w), "Default__", 1, true) then
                    pcall(function() w:SetVisibility(1) end)
                    pcall(function() w:DestroyWidget() end)
                    pcall(function() w:RemoveFromParent() end)
                end
            end
        end)
        writeResult("V134_CLEAR_LAST_RACCOON ok=true")

    elseif cmd == "V134_CHECK_ARCS" then
        local cnt, visCnt, colStr, maxOp = 0, 0, "none", 0.0
        pcall(function()
            local list = FindAllOf("UI_DamageIndicator_C")
            for _, w in pairs(list or {}) do
                if isValid(w) and not string.find(safeName(w), "Default__", 1, true) then
                    local inVp = false
                    pcall(function() inVp = (w:IsInViewport() == true) end)
                    if inVp then
                        cnt = cnt + 1
                        local wOp, cOp = 0.0, 0.0
                        pcall(function() wOp = tonumber(w:GetRenderOpacity()) or 0.0 end)
                        pcall(function() if isValid(w.Indicator) then cOp = tonumber(w.Indicator:GetRenderOpacity()) or 0.0 end end)
                        if wOp > 0.15 and cOp > 0.15 then
                            visCnt = visCnt + 1
                            if wOp > maxOp then maxOp = wOp end
                            pcall(function()
                                local tc = w.TargetColor
                                if tc then colStr = string.format("%.2f,%.2f,%.2f,%.2f", tc.R, tc.G, tc.B, tc.A) end
                            end)
                        end
                    end
                end
            end
        end)
        writeResult(string.format("V134_ARCS inVp=%d vis=%d maxOp=%.2f col=%s", cnt, visCnt, maxOp, colStr))

    elseif cmd == "V134_TRIGGER_CYAN_TRAIL" then
        local exterm, racs = getExtermAndRaccoons()
        local driver, enemy = getEnemyAndDriverRaccoon(exterm, racs)
        local okTrig = false
        if isValid(driver) then
            local loc = nil
            pcall(function()
                local p = driver:K2_GetActorLocation()
                local r = driver:GetActorRightVector()
                local f = driver:GetActorForwardVector()
                loc = { X = p.X + r.X * 700.0 + f.X * 250.0, Y = p.Y + r.Y * 700.0 + f.Y * 250.0, Z = p.Z }
            end)
            if loc then
                local dpc = nil
                pcall(function() dpc = driver:GetController() end)
                if isValid(dpc) then
                    -- Send exact Tier 4 Cyan Trail pulse over native OC_ExecutePingAtLocation (same path as alerts.emitTrailPulse)
                    okTrig = pcall(function() dpc:OC_ExecutePingAtLocation(true, loc, 3, true, false, nil, true, false) end)
                end
            end
        end
        writeResult(string.format("V134_TRIGGER_CYAN_TRAIL ok=%s", tostring(okTrig)))

    elseif cmd == "V134_CHECK_FOOTSTEPS_AND_FLASH" then
        local exterm, racs = getExtermAndRaccoons()
        local myPawn = nil
        pcall(function() myPawn = pc.Pawn end)
        local ninja, shake, tickOpt, flVis, flInt, activeMont = "?", -1.0, -1, "?", -1.0, "none"
        if isValid(exterm) then
            pcall(function() shake = tonumber(exterm.FootstepShakeMaxScale) or -1.0 end)
            pcall(function()
                local anim = exterm.Mesh:GetAnimInstance()
                if isValid(anim) then
                    ninja = tostring(anim.ninjaSocks)
                    local m = anim:GetCurrentActiveMontage()
                    if isValid(m) then activeMont = safeName(m) end
                end
            end)
            pcall(function()
                local fl = exterm.FlashlightLight
                if isValid(fl) then
                    flVis = tostring(fl:IsVisible() == true)
                    flInt = tonumber(fl.Intensity) or -1.0
                end
            end)
        end
        if isValid(myPawn) then
            pcall(function() tickOpt = tonumber(myPawn.Mesh.VisibilityBasedAnimTickOption) or -1 end)
        end
        writeResult(string.format("V134_FOOTSTEPS ninja=%s shake=%.2f tickOpt=%d flVis=%s flInt=%.2f mont=%s",
            ninja, shake, tickOpt, flVis, flInt, activeMont))

    elseif cmd == "V134_SHOT_UI" then
        local ok, err = execCmd(pc, "Shot ShowUI")
        writeResult(string.format("V134_SHOT_UI ok=%s err=%s", tostring(ok), tostring(err)))

    elseif cmd == "V134_TEST_EMOTE_WHEEL" then
        local myPawn = nil
        pcall(function() myPawn = pc.Pawn end)
        if not isValid(myPawn) then
            writeResult("V134_EMOTE_WHEEL err=no_pawn")
            return
        end
        local okOpen = pcall(function() myPawn:CreateEmoteRadialMenu() end)
        if type(ExecuteInGameThreadWithDelay) == "function" then
            ExecuteInGameThreadWithDelay(180, function()
                local labels = {}
                local imgHidden, nonEmptyId = 0, 0
                local menu, radial = nil, nil
                pcall(function() menu = myPawn.EmoteRadialMenu end)
                if isValid(menu) then pcall(function() radial = menu.RadialMenu end) end
                if isValid(radial) and radial.Children then
                    radial.Children:ForEach(function(_, elem)
                        local it = nil; pcall(function() it = elem:get() end)
                        if isValid(it) then
                            local txt = "?"
                            pcall(function() if isValid(it.EmoteName) then txt = it.EmoteName:GetText():ToString() end end)
                            labels[#labels + 1] = txt
                            pcall(function() if isValid(it.EmoteImage) and tonumber(it.EmoteImage:GetVisibility()) == 1 then imgHidden = imgHidden + 1 end end)
                            pcall(function()
                                local eid = tostring(it.EmoteID:ToString())
                                if eid and #eid > 0 then nonEmptyId = nonEmptyId + 1 end
                            end)
                        end
                    end)
                end
                -- Capture visual proof of the adapted 8-slot wheel BEFORE selecting slot 5 (originally empty!)
                execCmd(pc, "Shot ShowUI")
                writeResult(string.format("V134_EMOTE_WHEEL_OPEN okOpen=%s slots=%d imgHid=%d ids=%d labels=[%s]",
                    tostring(okOpen), #labels, imgHidden, nonEmptyId, table.concat(labels, ",")))

                -- Test release-V selection on Slot 5 (index 4, "庆祝", originally empty slot in vanilla!)
                ExecuteInGameThreadWithDelay(220, function()
                    pcall(function()
                        if isValid(radial) then
                            radial.bInDeadzone = false
                            radial.Index = 4
                        end
                    end)
                    -- Wait 1 tick for emotewheel.tick() to see Index=4, then release V via DestroyEmoteRadialMenu(false)
                    ExecuteInGameThreadWithDelay(60, function()
                        local okClose = pcall(function() myPawn:DestroyEmoteRadialMenu(false) end)
                        ExecuteInGameThreadWithDelay(220, function()
                            local openAfter, moveLock, playRac, cursorShown = "?", "?", "?", "?"
                            pcall(function() openAfter = tostring(myPawn.EmoteMenuOpen) end)
                            pcall(function() moveLock = tostring(myPawn.MoveLocked) end)
                            pcall(function() playRac = tostring(myPawn.PlayingEmoteMontage) end)
                            pcall(function() cursorShown = tostring(pc.bShowMouseCursor) end)
                            writeResult(string.format("V134_EMOTE_WHEEL_RELEASE okClose=%s open=%s moveLock=%s racEmote=%s cursor=%s",
                                tostring(okClose), openAfter, moveLock, playRac, cursorShown))

                            -- Test click-slice selection on Slot 8 (index 7, "左右搜寻", also originally empty!)
                            ExecuteInGameThreadWithDelay(320, function()
                                pcall(function() myPawn:CreateEmoteRadialMenu() end)
                                ExecuteInGameThreadWithDelay(100, function()
                                    local okClick = pcall(function() myPawn:PlayEmoteIndexAndDestroyEmoteUI_Int(7, false) end)
                                    ExecuteInGameThreadWithDelay(220, function()
                                        local open2, lock2, cursor2 = "?", "?", "?"
                                        pcall(function() open2 = tostring(myPawn.EmoteMenuOpen) end)
                                        pcall(function() lock2 = tostring(myPawn.MoveLocked) end)
                                        pcall(function() cursor2 = tostring(pc.bShowMouseCursor) end)
                                        writeResult(string.format("V134_EMOTE_WHEEL_CLICK okClick=%s open=%s moveLock=%s cursor=%s",
                                            tostring(okClick), open2, lock2, cursor2))
                                    end)
                                end)
                            end)
                        end)
                    end)
                end)
            end)
        end

    elseif cmd == "V134_TEST_WHEEL_DETACH_CLEANUP" then
        local myPawn = nil
        pcall(function() myPawn = pc.Pawn end)
        if isValid(myPawn) then pcall(function() myPawn:CreateEmoteRadialMenu() end) end
        writeResult("V134_WHEEL_OPENED_FOR_DETACH ok=true")

    elseif cmd == "V134_CHECK_CLEAN_STATE" then
        local myPawn = nil
        pcall(function() myPawn = pc.Pawn end)
        local openAfter, moveLock, cursorShown, tickOpt = "?", "?", "?", -1
        if isValid(myPawn) then
            pcall(function() openAfter = tostring(myPawn.EmoteMenuOpen) end)
            pcall(function() moveLock = tostring(myPawn.MoveLocked) end)
            pcall(function() tickOpt = tonumber(myPawn.Mesh.VisibilityBasedAnimTickOption) or -1 end)
        end
        pcall(function() cursorShown = tostring(pc.bShowMouseCursor) end)
        writeResult(string.format("V134_CLEAN_STATE open=%s moveLock=%s cursor=%s tickOpt=%d", openAfter, moveLock, cursorShown, tickOpt))

    elseif cmd == "V134_BOSS_MISSION_CHECK" then
        local wName = safeName(world)
        local wgs = nil
        pcall(function() local w = pc:GetWorld(); if isValid(w) then wgs = w.GameState end end)
        if not isValid(wgs) then wgs = gs end
        local exCnt, joeCnt, hasDyn, hasUnlock, curMission = 0, 0, false, false, "?"
        pcall(function()
            for _, e in pairs(FindAllOf("BP_Exterminator_C") or {}) do
                if isValid(e) and not string.find(safeName(e), "Default__", 1, true) then exCnt = exCnt + 1 end
            end
        end)
        pcall(function()
            for _, e in pairs(FindAllOf("BP_Exterminator_Joe_C") or {}) do
                if isValid(e) and not string.find(safeName(e), "Default__", 1, true) then joeCnt = joeCnt + 1 end
            end
        end)
        if isValid(wgs) then
            pcall(function() curMission = tostring(wgs.CurrentlySelectedFullMission.UniqueMissionID_52_2918556C44F047C9FD039EA457CAF3B1:ToString()) end)
            pcall(function()
                if wgs.MissionStates then
                    wgs.MissionStates:ForEach(function(_, elem)
                        local s = ""
                        pcall(function() s = elem:get():ToString() end)
                        if s == "DynamiteHeist" then hasDyn = true end
                        if s == "WinUnlocksJimothy" then hasUnlock = true end
                    end)
                end
            end)
        end
        writeResult(string.format("V134_BOSS_CHECK world=%s ex=%d joe=%d dyn=%s unlock=%s mission=%s",
            wName, exCnt, joeCnt, tostring(hasDyn), tostring(hasUnlock), curMission))

    elseif cmd == "V135_MY_POS" then
        local myPawn = nil
        pcall(function() myPawn = pc.Pawn end)
        local x, y, z, vx, vy, vz = 0.0, 0.0, 0.0, 0.0, 0.0, 0.0
        local ok = false
        if isValid(myPawn) then
            ok = pcall(function()
                local l = myPawn:K2_GetActorLocation()
                x, y, z = l.X, l.Y, l.Z
                local cmc = myPawn.CharacterMovement
                if isValid(cmc) and cmc.Velocity then
                    vx, vy, vz = cmc.Velocity.X, cmc.Velocity.Y, cmc.Velocity.Z
                end
            end)
        end
        writeResult(string.format("V135_MY_POS ok=%s pos=%.1f,%.1f,%.1f vel=%.1f,%.1f,%.1f", tostring(ok), x, y, z, vx, vy, vz))

    elseif cmd == "V135_STAGE_KICK_PAIR" then
        local exterm, racs = getExtermAndRaccoons()
        local driver, enemy = getEnemyAndDriverRaccoon(exterm, racs)
        local ok, err = false, "missing"
        if isValid(exterm) and isValid(driver) and isValid(enemy) then
            ok, err = pcall(function()
                -- Place enemy cleanly 130cm in front of Exterminator in open farmyard
                local exLoc = exterm:K2_GetActorLocation()
                local exRot = exterm:K2_GetActorRotation()
                local rad = math.rad(exRot.Yaw or 0.0)
                local fx, fy = math.cos(rad), math.sin(rad)
                local tx = exLoc.X + fx * 130.0
                local ty = exLoc.Y + fy * 130.0
                local tz = exLoc.Z - 105.0
                pcall(function() enemy:SetIsHiding_Int(false) end)
                pcall(function() enemy.IsHiding = false end)
                -- Use native Warp Raccoon to Position Int so Client owning pawn ACTUALLY moves to the staged position!
                local warped = pcall(function() enemy["Warp Raccoon to Position Int"](enemy, { X = tx, Y = ty, Z = tz }) end)
                if not warped then
                    enemy:K2_SetActorLocation({ X = tx, Y = ty, Z = tz }, false, {}, true)
                    syncTeleport(enemy, true)
                end
            end)
        end
        writeResult(string.format("V135_STAGE_KICK_PAIR ok=%s err=%s", tostring(ok), tostring(err)))

    elseif cmd == "V135_TEST_WHEEL_LEFTCLICK" then
        local myPawn = nil
        pcall(function() myPawn = pc.Pawn end)
        if not isValid(myPawn) then
            writeResult("V135_WHEEL_CLICK_ERR no_pawn")
            return
        end
        pcall(function() myPawn:CreateEmoteRadialMenu() end)
        if type(ExecuteInGameThreadWithDelay) == "function" then
            ExecuteInGameThreadWithDelay(180, function()
                local menu, radial = nil, nil
                pcall(function() menu = myPawn.EmoteRadialMenu end)
                if isValid(menu) then pcall(function() radial = menu.RadialMenu end) end
                -- Force wedge to Slot 5 (index 4 = "庆祝", originally empty) right before wheelclick
                pcall(function()
                    if isValid(radial) then
                        radial.bInDeadzone = false
                        radial.Index = 4
                    end
                end)
                execCmd(pc, "dgex wheelclick")
                ExecuteInGameThreadWithDelay(220, function()
                    local open1, lock1, cur1 = "?", "?", "?"
                    pcall(function() open1 = tostring(myPawn.EmoteMenuOpen) end)
                    pcall(function() lock1 = tostring(myPawn.MoveLocked) end)
                    pcall(function() cur1 = tostring(pc.bShowMouseCursor) end)
                    writeResult(string.format("V135_WHEEL_CLICK_SLOT open=%s moveLock=%s cursor=%s", open1, lock1, cur1))

                    -- Now test Deadzone Left-Click cancel (must close wheel cleanly without triggering emote or attack)
                    ExecuteInGameThreadWithDelay(300, function()
                        pcall(function() myPawn:CreateEmoteRadialMenu() end)
                        ExecuteInGameThreadWithDelay(150, function()
                            local menu2, radial2 = nil, nil
                            pcall(function() menu2 = myPawn.EmoteRadialMenu end)
                            if isValid(menu2) then pcall(function() radial2 = menu2.RadialMenu end) end
                            pcall(function()
                                if isValid(radial2) then
                                    radial2.bUseCustomInput = true
                                    radial2.CustomInput = { X = 0.0, Y = 0.0 }
                                    radial2.bInDeadzone = true
                                end
                            end)
                            execCmd(pc, "dgex wheelclick")
                            ExecuteInGameThreadWithDelay(200, function()
                                local open2, lock2, cur2 = "?", "?", "?"
                                pcall(function() open2 = tostring(myPawn.EmoteMenuOpen) end)
                                pcall(function() lock2 = tostring(myPawn.MoveLocked) end)
                                pcall(function() cur2 = tostring(pc.bShowMouseCursor) end)
                                writeResult(string.format("V135_WHEEL_CLICK_DEADZONE open=%s moveLock=%s cursor=%s", open2, lock2, cur2))
                            end)
                        end)
                    end)
                end)
            end)
        end

    elseif string.sub(cmd, 1, 15) == "V136_DIAG_STATE" then
        local tag = string.sub(cmd, 17)
        if #tag == 0 then tag = "CHK" end
        local myPawn = nil
        pcall(function() myPawn = pc.Pawn end)
        local exterm = getExtermAndRaccoons()
        local myLoc, exLoc, relLoc = nil, nil, nil
        local capR, capH, mm, maxSpd, bOrient, bUseCtrl = -1, -1, -1, -1, "?", "?"
        local armRel, armTgt, armSock, armLen, armLag, armLagSpd, armLagMax = "?", "?", "?", -1, "?", -1, -1
        local camRelLoc, camRelRot, camLatCm, throwAcc = "?", "?", -999.0, -1.0
        local exPar = "nil"
        if isValid(myPawn) then
            pcall(function() myLoc = myPawn:K2_GetActorLocation() end)
            pcall(function()
                local cap = myPawn.CapsuleComponent
                if isValid(cap) then
                    capR = cap:GetScaledCapsuleRadius()
                    capH = cap:GetScaledCapsuleHalfHeight()
                end
            end)
            pcall(function()
                local cmc = myPawn.CharacterMovement
                if isValid(cmc) then
                    mm = cmc.MovementMode or -1
                    maxSpd = cmc.MaxWalkSpeed or -1
                    bOrient = tostring(cmc.bOrientRotationToMovement)
                    bUseCtrl = tostring(cmc.bUseControllerDesiredRotation)
                end
            end)
            pcall(function()
                local arm = myPawn.SpringArm
                if isValid(arm) then
                    local rl = arm.RelativeLocation
                    if rl then armRel = string.format("(%.1f,%.1f,%.1f)", rl.X, rl.Y, rl.Z) end
                    local to = arm.TargetOffset
                    if to then armTgt = string.format("(%.1f,%.1f,%.1f)", to.X, to.Y, to.Z) end
                    local so = arm.SocketOffset
                    if so then armSock = string.format("(%.1f,%.1f,%.1f)", so.X, so.Y, so.Z) end
                    armLen = arm.TargetArmLength or -1
                    armLag = tostring(arm.bEnableCameraLag)
                    armLagSpd = arm.CameraLagSpeed or -1
                    armLagMax = arm.CameraLagMaxDistance or -1
                end
            end)
            pcall(function()
                local cam = myPawn.Camera
                if isValid(cam) then
                    local rl = cam.RelativeLocation
                    if rl then camRelLoc = string.format("(%.1f,%.1f,%.1f)", rl.X, rl.Y, rl.Z) end
                    local rr = cam.RelativeRotation
                    if rr then camRelRot = string.format("(%.1f,%.1f,%.1f)", rr.Pitch, rr.Yaw, rr.Roll) end
                    if isValid(exterm) then
                        local cl = cam:K2_GetComponentLocation()
                        local cr = cam:K2_GetComponentRotation()
                        local el = exterm:K2_GetActorLocation()
                        if cl and cr and el then
                            local yawRad = math.rad(cr.Yaw or 0.0)
                            local rx, ry = -math.sin(yawRad), math.cos(yawRad)
                            camLatCm = (el.X - cl.X) * rx + (el.Y - cl.Y) * ry
                        end
                    end
                end
            end)
        end
        if isValid(exterm) then
            pcall(function() exLoc = exterm:K2_GetActorLocation() end)
            pcall(function() exPar = safeName(exterm:GetAttachParentActor()) end)
            pcall(function()
                local rt = exterm:K2_GetRootComponent()
                if isValid(rt) and rt.RelativeLocation then relLoc = rt.RelativeLocation end
            end)
            pcall(function()
                if type(exterm.DifficultyAccuracyThrowOffset) == "number" then
                    throwAcc = exterm.DifficultyAccuracyThrowOffset
                end
            end)
        end
        local function fmtV(v) return v and string.format("(%.1f,%.1f,%.1f)", v.X, v.Y, v.Z) or "nil" end
        writeResult(string.format(
            "V136_DIAG[%s] my=%s ex=%s rel=%s par=%s cap=(%.1f,%.1f) mm=%s spd=%.0f ori=%s ucd=%s armRel=%s armTgt=%s armSock=%s armLen=%.1f lag=%s(%.1f/%.1f) camRel=%s camRot=%s latCm=%.1f throwAcc=%.1f",
            tag, fmtV(myLoc), fmtV(exLoc), fmtV(relLoc), exPar, capR, capH, tostring(mm), maxSpd, bOrient, bUseCtrl,
            armRel, armTgt, armSock, armLen, armLag, armLagSpd, armLagMax, camRelLoc, camRelRot, camLatCm, throwAcc))

    elseif string.sub(cmd, 1, 14) == "V136_TEST_WALK" then
        local dir, durMs = string.match(cmd, "^V136_TEST_WALK%s+(%S+)%s+(%d+)")
        dir = dir or "F"
        durMs = tonumber(durMs) or 800
        local myPawn = nil
        pcall(function() myPawn = pc.Pawn end)
        local exterm = getExtermAndRaccoons()
        if not isValid(myPawn) then
            writeResult("V136_WALK_ERR no_pawn")
            return
        end
        local startLoc = nil
        pcall(function() startLoc = myPawn:K2_GetActorLocation() end)
        local startAt = os.clock()
        local maxAbsLat, lastLat, samples = 0.0, 0.0, 0
        local endSec = durMs / 1000.0
        local function walkStep()
            if not isValid(myPawn) then
                writeResult("V136_WALK_ERR pawn_lost")
                return
            end
            local elapsed = os.clock() - startAt
            local cYaw = 0.0
            pcall(function()
                local r = pc:GetControlRotation()
                if r then cYaw = r.Yaw or 0.0 end
            end)
            local angDeg = cYaw
            if dir == "L" then angDeg = cYaw - 90.0
            elseif dir == "R" then angDeg = cYaw + 90.0
            elseif dir == "B" then angDeg = cYaw + 180.0 end
            local rad = math.rad(angDeg)
            pcall(function()
                myPawn:AddMovementInput({ X = math.cos(rad), Y = math.sin(rad), Z = 0.0 }, 1.0, true)
            end)
            pcall(function()
                local cam = myPawn.Camera
                if isValid(cam) and isValid(exterm) then
                    local cl = cam:K2_GetComponentLocation()
                    local cr = cam:K2_GetComponentRotation()
                    local el = exterm:K2_GetActorLocation()
                    if cl and cr and el then
                        local yRad = math.rad(cr.Yaw or 0.0)
                        local rx, ry = -math.sin(yRad), math.cos(yRad)
                        local lat = (el.X - cl.X) * rx + (el.Y - cl.Y) * ry
                        lastLat = lat
                        if math.abs(lat) > maxAbsLat then maxAbsLat = math.abs(lat) end
                        samples = samples + 1
                    end
                end
            end)
            if elapsed >= endSec then
                local endLoc = nil
                pcall(function() endLoc = myPawn:K2_GetActorLocation() end)
                local d2 = 0.0
                if startLoc and endLoc then
                    d2 = math.sqrt((endLoc.X - startLoc.X)^2 + (endLoc.Y - startLoc.Y)^2)
                end
                writeResult(string.format("V136_WALK[%s] d2=%.1f startZ=%.1f endZ=%.1f maxAbsLat=%.1f lastLat=%.1f samples=%d",
                    dir, d2, startLoc and startLoc.Z or 0, endLoc and endLoc.Z or 0, maxAbsLat, lastLat, samples))
                return
            end
            ExecuteInGameThreadWithDelay(10, walkStep)
        end
        ExecuteInGameThreadWithDelay(10, walkStep)

    elseif string.sub(cmd, 1, 16) == "V136_STAGE_THROW" then
        local distArg = tonumber(string.match(cmd, "^V136_STAGE_THROW%s+(%d+)")) or 600
        local exterm, racs = getExtermAndRaccoons()
        local driver, enemy = getEnemyAndDriverRaccoon(exterm, racs)
        if not (isValid(exterm) and isValid(driver) and isValid(enemy)) then
            writeResult("V136_THROW_ERR missing_actors")
            return
        end
        local itemPicked = "none"
        local aimYaw, aimPitch = 0.0, 0.0
        local exLoc, enLoc = nil, nil
        pcall(function()
            exLoc = exterm:K2_GetActorLocation()
            local exRot = exterm:K2_GetActorRotation()
            local yaw = exRot and exRot.Yaw or 0.0
            local fx, fy = math.cos(math.rad(yaw)), math.sin(math.rad(yaw))
            -- Pick a clear horizontal direction (no wall/prop blocking the throw path + solid floor under target)
            pcall(function()
                local ksl = StaticFindObject("/Script/Engine.Default__KismetSystemLibrary")
                if isValid(ksl) then
                    local ign = { driver, exterm, enemy }
                    local c1, c2 = { R = 1, G = 0, B = 0, A = 1 }, { R = 0, G = 1, B = 0, A = 1 }
                    local bestYaw = nil
                    for deg = 0, 315, 45 do
                        local yTry = yaw + deg
                        local rx, ry = math.cos(math.rad(yTry)), math.sin(math.rad(yTry))
                        local tx0, ty0 = exLoc.X + rx * distArg, exLoc.Y + ry * distArg
                        local hitLo, hitHi, hitFl = {}, {}, {}
                        local blkLo = ksl:LineTraceSingle(exterm,
                            { X = exLoc.X, Y = exLoc.Y, Z = exLoc.Z - 40.0 },
                            { X = tx0, Y = ty0, Z = exLoc.Z - 95.0 },
                            0, false, ign, 0, hitLo, true, c1, c2, 0.0)
                        local blkHi = ksl:LineTraceSingle(exterm,
                            { X = exLoc.X, Y = exLoc.Y, Z = exLoc.Z + 55.0 },
                            { X = tx0, Y = ty0, Z = exLoc.Z - 70.0 },
                            0, false, ign, 0, hitHi, true, c1, c2, 0.0)
                        local hasFl = ksl:LineTraceSingle(exterm,
                            { X = tx0, Y = ty0, Z = exLoc.Z - 30.0 },
                            { X = tx0, Y = ty0, Z = exLoc.Z - 210.0 },
                            0, false, ign, 0, hitFl, true, c1, c2, 0.0)
                        if blkLo == false and blkHi == false and hasFl == true then
                            bestYaw = yTry
                            break
                        end
                    end
                    if bestYaw then
                        yaw = bestYaw
                        fx, fy = math.cos(math.rad(yaw)), math.sin(math.rad(yaw))
                    end
                end
            end)
            -- Place enemy straight ahead at distArg on same floor
            local tx = exLoc.X + fx * distArg
            local ty = exLoc.Y + fy * distArg
            local tz = exLoc.Z - 110.0
            pcall(function() enemy:ExitKnockedOutState_Int() end)
            pcall(function() enemy.Ragdolled = false end)
            pcall(function() enemy["Warp Raccoon to Position Int"](enemy, { X = tx, Y = ty, Z = tz }) end)
            enemy:K2_SetActorLocation({ X = tx, Y = ty, Z = tz }, false, {}, true)
            enLoc = enemy:K2_GetActorLocation()
            -- Aim driver controller directly from camera pivot height toward enemy center
            local eyeZ = exLoc.Z + 95.0
            local dx, dy, dz = enLoc.X - exLoc.X, enLoc.Y - exLoc.Y, (enLoc.Z + 12.0) - eyeZ
            local horiz = math.sqrt(dx * dx + dy * dy)
            aimYaw = math.deg(math.atan(dy, dx))
            aimPitch = math.deg(math.atan(dz, math.max(1.0, horiz)))
            -- Pick up a nearby throwable BP_PhysicsItem_C
            local items = FindAllOf("BP_PhysicsItem_C")
            if items then
                for _, it in pairs(items) do
                    if isValid(it) then
                        local okP = pcall(function() exterm:PickUpItem_Int(it, true) end)
                        local mesh = nil
                        pcall(function()
                            local comp = exterm.PickedUpItemRightHand
                            if isValid(comp) then mesh = comp.StaticMesh end
                        end)
                        if okP and isValid(mesh) then
                            itemPicked = safeName(it)
                            break
                        end
                    end
                end
            end
        end)
        writeResult(string.format("V136_THROW_STAGED dist=%d item=%s aimYaw=%.1f aimPitch=%.1f ex=(%.0f,%.0f,%.0f) en=(%.0f,%.0f,%.0f)",
            distArg, itemPicked, aimYaw, aimPitch,
            exLoc and exLoc.X or 0, exLoc and exLoc.Y or 0, exLoc and exLoc.Z or 0,
            enLoc and enLoc.X or 0, enLoc and enLoc.Y or 0, enLoc and enLoc.Z or 0))

    elseif string.sub(cmd, 1, 14) == "V136_AIM_LOCAL" then
        local y, p = string.match(cmd, "^V136_AIM_LOCAL%s+(-?%d+%.?%d*)%s+(-?%d+%.?%d*)")
        local ok = pcall(function()
            pc:SetControlRotation({ Pitch = tonumber(p) or 0.0, Yaw = tonumber(y) or 0.0, Roll = 0.0 })
        end)
        writeResult(string.format("V136_AIM_LOCAL ok=%s yaw=%s pitch=%s", tostring(ok), tostring(y), tostring(p)))

    elseif cmd == "V136_CHECK_ENEMY_HIT" then
        local exterm, racs = getExtermAndRaccoons()
        local _, enemy = getEnemyAndDriverRaccoon(exterm, racs)
        local rag, rState, z = "?", "?", 0.0
        if isValid(enemy) then
            pcall(function() rag = tostring(enemy.Ragdolled) end)
            pcall(function() rState = tostring(enemy.RaccoonState) end)
            pcall(function() local l = enemy:K2_GetActorLocation(); if l then z = l.Z end end)
        end
        writeResult(string.format("V136_ENEMY_HIT rag=%s rState=%s z=%.1f", rag, rState, z))

    elseif cmd == "V136_TRACK_THROW" then
        -- Snapshot existing physics items + world gravity, then sample newly spawned item every 16ms for 1.1s
        local exterm, racs = getExtermAndRaccoons()
        local _, enemy = getEnemyAndDriverRaccoon(exterm, racs)
        local gravZ = 0.0
        pcall(function()
            local w = pc:GetWorld()
            if isValid(w) and w.GetGravityZ then gravZ = w:GetGravityZ() end
        end)
        local before = {}
        pcall(function()
            local list = FindAllOf("BP_PhysicsItem_C")
            if list then
                for _, it in pairs(list) do
                    if isValid(it) then before[safeName(it)] = true end
                end
            end
        end)
        local tracked = nil
        local initVel, initPos, damp = "?", "?", -1.0
        local minD3, bestDxy, bestDz, bestT = 1e9, 0.0, 0.0, 0.0
        local samplesLog = {}
        local sampleTicks = 0
        local startAt = os.clock()
        local enLoc0 = isValid(enemy) and enemy:K2_GetActorLocation() or nil
        local doneT = false
        local function trackStep()
            if doneT then return end
            local el = os.clock() - startAt
            if not isValid(tracked) then
                pcall(function()
                    local list = FindAllOf("BP_PhysicsItem_C")
                    if list then
                        for _, it in pairs(list) do
                            if isValid(it) and not before[safeName(it)] then
                                tracked = it
                                local p = it:K2_GetActorLocation()
                                if p then initPos = string.format("(%.0f,%.0f,%.0f)", p.X, p.Y, p.Z) end
                                local sm = it.StaticMesh or it:K2_GetRootComponent()
                                if isValid(sm) then
                                    local lv = sm:GetPhysicsLinearVelocity(FName("None"))
                                    if lv then initVel = string.format("(%.0f,%.0f,%.0f)", lv.X, lv.Y, lv.Z) end
                                    pcall(function() damp = sm:GetLinearDamping() end)
                                end
                                break
                            end
                        end
                    end
                end)
            end
            if isValid(tracked) and enLoc0 then
                sampleTicks = sampleTicks + 1
                pcall(function()
                    local p = tracked:K2_GetActorLocation()
                    if p then
                        if sampleTicks == 1 or sampleTicks == 3 or sampleTicks == 6 or sampleTicks == 10 or sampleTicks == 15 or sampleTicks == 22 then
                            local v = tracked:GetVelocity()
                            samplesLog[#samplesLog + 1] = string.format("t%.2f:(%.0f,%.0f,%.0f)v(%.0f,%.0f,%.0f)",
                                el, p.X, p.Y, p.Z, v and v.X or 0, v and v.Y or 0, v and v.Z or 0)
                        end
                        local dx, dy, dz = p.X - enLoc0.X, p.Y - enLoc0.Y, p.Z - enLoc0.Z
                        local d3 = math.sqrt(dx * dx + dy * dy + dz * dz)
                        if d3 < minD3 then
                            minD3 = d3
                            bestDxy = math.sqrt(dx * dx + dy * dy)
                            bestDz = dz
                            bestT = el
                        end
                    end
                end)
            end
            if el >= 1.0 then
                doneT = true
                local endPos, endSpd, launched = "?", 0.0, "?"
                if isValid(tracked) then
                    pcall(function()
                        local p = tracked:K2_GetActorLocation()
                        if p then endPos = string.format("(%.0f,%.0f,%.0f)", p.X, p.Y, p.Z) end
                        local v = tracked:GetVelocity()
                        if v then endSpd = math.sqrt(v.X*v.X + v.Y*v.Y + v.Z*v.Z) end
                        launched = tostring(tracked.Launched)
                    end)
                end
                writeResult(string.format("V136_TRACK item=%s initPos=%s initVel=%s minD3=%.1f(dxy=%.1f,dz=%.1f@%.2fs) endPos=%s launched=%s pts=[%s]",
                    safeName(tracked), initPos, initVel, minD3, bestDxy, bestDz, bestT, endPos, launched, table.concat(samplesLog, ";")))
                return
            end
            ExecuteInGameThreadWithDelay(16, trackStep)
        end
        ExecuteInGameThreadWithDelay(16, trackStep)

    elseif cmd == "V136_POISON_CAM" then
        local myPawn = nil
        pcall(function() myPawn = pc.Pawn end)
        local ok = false
        if isValid(myPawn) then
            ok = pcall(function()
                local arm = myPawn.SpringArm
                if isValid(arm) then
                    arm:K2_SetRelativeLocation({ X = -40.0, Y = 25.0, Z = 0.0 }, false, {}, true)
                    arm.SocketOffset = { X = 0.0, Y = 45.0, Z = 45.0 }
                    arm.bEnableCameraLag = true
                    arm.CameraLagMaxDistance = 55.0
                end
                local cmc = myPawn.CharacterMovement
                if isValid(cmc) then cmc.bOrientRotationToMovement = false end
                myPawn.isChargingThrow = true
            end)
        end
        writeResult("V136_POISON_CAM ok=" .. tostring(ok))

    elseif cmd == "V136_CHECK_INPUTBLOCK" then
        local lmbFound = 0
        local totalMappings = 0
        local readOk = false
        pcall(function()
            local s = StaticFindObject("/Script/Engine.Default__InputSettings")
            if isValid(s) then
                local got = s:GetInputSettings()
                if isValid(got) then s = got end
                s.ActionMappings:ForEach(function(_, elem)
                    totalMappings = totalMappings + 1
                    pcall(function()
                        local m = elem:get()
                        local kn = m.Key.KeyName:ToString()
                        if kn == "LeftMouseButton" then lmbFound = lmbFound + 1 end
                    end)
                end)
                readOk = (totalMappings > 0)
            end
        end)
        writeResult(string.format("V136_INPUTBLOCK readOk=%s total=%d lmbMappings=%d blocked=%s",
            tostring(readOk), totalMappings, lmbFound, tostring(readOk and lmbFound == 0)))
    end
end

if #QA_DIR > 0 then
    log("DualAutoQA initialized. Watching %s", CMD_FILE)
    local pollFn = function()
        local f = io.open(CMD_FILE, "r")
        if f then
            local content = f:read("*a")
            f:close()
            os.remove(CMD_FILE)
            if content and #content > 0 then
                for line in string.gmatch(content, "[^\r\n]+") do
                    pcall(handleCommand, line)
                end
            end
        end
        return false
    end
    if type(LoopInGameThreadWithDelay) == "function" then
        pcall(function() LoopInGameThreadWithDelay(100, pollFn) end)
    else
        LoopAsync(100, function()
            ExecuteInGameThread(pollFn)
            return false
        end)
    end
end
