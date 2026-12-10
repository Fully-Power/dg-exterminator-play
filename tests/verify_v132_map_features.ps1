param(
    [int]$SmokeRepeat = 1,
    [string]$RunLabel = 'v132_map_features'
)

Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
$ErrorActionPreference = 'Stop'

$TestsDir   = Split-Path -Parent $MyInvocation.MyCommand.Path
$Ws         = Split-Path -Parent $TestsDir
$SrcScripts = Join-Path $Ws 'Scripts'
$QaSrc      = Join-Path $TestsDir 'DualAutoQA\Scripts\main.lua'
$GuardPs1   = Join-Path $TestsDir 'autopilot\autopilot_guard.ps1'
$GoldenPs1  = Join-Path $TestsDir 'run_v1_golden_smoke.ps1'
$MirrorRoot = 'F:\DumpsterGangTools\DualTest'
$SteamGameDir = 'F:\Program Files (x86)\Steam\steamapps\common\Dumpster Gang'
$SteamModDir  = Join-Path $SteamGameDir 'RaccoonGame\Binaries\Win64\ue4ss\Mods\DGExterminatorPlay'
$Utf8NoBom  = New-Object System.Text.UTF8Encoding($false)

$cfgText = [System.IO.File]::ReadAllText((Join-Path $SrcScripts 'config.lua'), [System.Text.Encoding]::UTF8)
$Version = if ($cfgText -match 'version\s*=\s*"([^"]+)"') { $Matches[1] } else { 'unknown' }
$Proto   = if ($cfgText -match 'protocolVersion\s*=\s*(\d+)') { [int]$Matches[1] } else { 0 }

$ts = Get-Date -Format 'yyyyMMdd_HHmmss'
$SuiteDir = Join-Path $TestsDir ("evidence\v{0}\{1}_{2}" -f $Version, $RunLabel, $ts)
New-Item -ItemType Directory -Path $SuiteDir -Force | Out-Null

function Get-SteamSnapshot {
    if (-not (Test-Path $SteamModDir)) { return 'MISSING' }
    $items = Get-ChildItem -Path (Join-Path $SteamModDir 'Scripts') -Filter '*.lua' -ErrorAction SilentlyContinue | Sort-Object Name
    $parts = @()
    foreach ($it in $items) {
        $h = (Get-FileHash -Path $it.FullName -Algorithm SHA256).Hash.Substring(0, 12)
        $parts += "$($it.Name):$h"
    }
    return ("COUNT={0};{1}" -f $items.Count, ($parts -join ';'))
}

function Stop-DualMirrorsOnly {
    $procs = Get-Process -Name 'RaccoonGame-Win64-Shipping' -ErrorAction SilentlyContinue
    foreach ($p in $procs) {
        $pPath = $null
        try { $pPath = $p.Path } catch {}
        if ($pPath -and $pPath.StartsWith($MirrorRoot, [System.StringComparison]::OrdinalIgnoreCase)) {
            Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
        }
    }
    Start-Sleep -Milliseconds 600
}

function Test-RealSteamGameRunning {
    $procs = Get-Process -Name 'RaccoonGame-Win64-Shipping' -ErrorAction SilentlyContinue
    foreach ($p in $procs) {
        $pPath = $null
        try { $pPath = $p.Path } catch {}
        if ($pPath -and $pPath.StartsWith($SteamGameDir, [System.StringComparison]::OrdinalIgnoreCase)) {
            return $true
        }
    }
    return $false
}

function Stage-DualAutoQA {
    foreach ($role in @('Host','Client')) {
        $modsDir = Join-Path $MirrorRoot "$role\RaccoonGame\Binaries\Win64\ue4ss\Mods"
        $qaDir   = Join-Path $modsDir 'DualAutoQA\Scripts'
        New-Item -ItemType Directory -Path $qaDir -Force | Out-Null
        Copy-Item $QaSrc (Join-Path $qaDir 'main.lua') -Force
        Set-Content -Path (Join-Path $modsDir 'DualAutoQA\enabled.txt') -Value '' -Encoding ASCII
        Set-Content -Path (Join-Path $modsDir 'mods.txt') -Value "DGExterminatorPlay : 1`r`nDualAutoQA : 1`r`n" -Encoding ASCII
        Remove-Item (Join-Path $MirrorRoot "$role\RaccoonGame\Binaries\Win64\ue4ss\UE4SS.log") -Force -ErrorAction SilentlyContinue
        $shotDir = Join-Path $MirrorRoot "UserData\$role\Saved\Screenshots\Windows"
        if (Test-Path $shotDir) { Remove-Item (Join-Path $shotDir '*.png') -Force -ErrorAction SilentlyContinue }
    }
}

function Clean-DualAutoQA {
    foreach ($role in @('Host','Client')) {
        $modsDir = Join-Path $MirrorRoot "$role\RaccoonGame\Binaries\Win64\ue4ss\Mods"
        $qaDir   = Join-Path $modsDir 'DualAutoQA'
        if (Test-Path $qaDir) { Remove-Item $qaDir -Recurse -Force -ErrorAction SilentlyContinue }
        Set-Content -Path (Join-Path $modsDir 'mods.txt') -Value "DGExterminatorPlay : 1`r`n" -Encoding ASCII
    }
}

function Send-Qa {
    param([string]$QaDir, [string]$Slot, [string]$Cmd)
    $tmp = Join-Path $QaDir ("cmd_{0}_{1}.tmp" -f $Slot, ([Guid]::NewGuid().ToString('N').Substring(0,6)))
    $dst = Join-Path $QaDir ("cmd_{0}.txt" -f $Slot)
    [System.IO.File]::WriteAllText($tmp, ($Cmd + "`n"), $Utf8NoBom)
    if (Test-Path $dst) { Remove-Item $dst -Force -ErrorAction SilentlyContinue }
    [System.IO.File]::Move($tmp, $dst)
}

function Get-ResLines {
    param([string]$QaDir, [string]$Slot)
    $f = Join-Path $QaDir ("res_{0}.txt" -f $Slot)
    if (-not (Test-Path $f)) { return ,@() }
    return ,([System.IO.File]::ReadAllLines($f, [System.Text.Encoding]::UTF8))
}

function Wait-QaPattern {
    param([string]$QaDir, [string]$Slot, [string]$Pattern, [int]$TimeoutSec = 10, [int]$FromLine = 0)
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while ($sw.Elapsed.TotalSeconds -lt $TimeoutSec) {
        $lines = Get-ResLines $QaDir $Slot
        for ($i = $FromLine; $i -lt $lines.Length; $i++) {
            if ($lines[$i] -match $Pattern) { return @{ Line = $lines[$i]; Index = $i + 1 } }
        }
        Start-Sleep -Milliseconds 120
    }
    return $null
}

function Count-LogMatches {
    param([string]$LogPath, [string]$Pattern)
    if (-not (Test-Path $LogPath)) { return 0 }
    return @(Select-String -Path $LogPath -Pattern $Pattern -ErrorAction SilentlyContinue).Count
}

function Count-LuaErrors {
    param([string]$LogPath)
    if (-not (Test-Path $LogPath)) { return 999 }
    return @(Select-String -Path $LogPath -Pattern 'Lua Error|attempt to |stack traceback:|syntax error' -ErrorAction SilentlyContinue).Count
}

Write-Host "================================================================" -ForegroundColor Cyan
Write-Host "  DGExterminatorPlay v$Version (proto=$Proto) T08 Map Features Verification" -ForegroundColor Cyan
Write-Host "================================================================" -ForegroundColor Cyan

if (Test-RealSteamGameRunning) {
    throw "ABORT: Real Steam Dumpster Gang process is running! Refusing to launch DualTest."
}

$steamBefore = Get-SteamSnapshot
$results = New-Object System.Collections.Generic.List[object]

# Step 0: Verify-Only + Sync-DualTest
Write-Host "`n[Step 0] Static verify-only + DualTest mirror sync..." -ForegroundColor Yellow
$global:LASTEXITCODE = 0
& $GuardPs1 -Action verify-only
if (-not $? -or ($LASTEXITCODE -and $LASTEXITCODE -ne 0)) { throw "verify-only failed (exit=$LASTEXITCODE)!" }
$global:LASTEXITCODE = 0
& $GuardPs1 -Action sync-dualtest
if (-not $? -or ($LASTEXITCODE -and $LASTEXITCODE -ne 0)) { throw "sync-dualtest failed (exit=$LASTEXITCODE)!" }
$results.Add([PSCustomObject]@{ Case = '0_StaticAndMirrorSync'; Status = 'PASS'; Detail = "v$Version proto=$Proto synced to DualTest (Steam untouched)" })

# Phase 1: Single-Boot Multi-Map Multi-Round T08 Verification
Write-Host "`n[Phase 1] Live DualTest T08 Multi-Map Probe (Map_Hideout_01 x2 -> Map_Office_02 -> Map_School_02 -> Map_Office_01B)..." -ForegroundColor Yellow
$QaDir = Join-Path $SuiteDir 'probe_qa_ipc'
New-Item -ItemType Directory -Path $QaDir -Force | Out-Null
$HostLog   = Join-Path $MirrorRoot 'Host\RaccoonGame\Binaries\Win64\ue4ss\UE4SS.log'
$ClientLog = Join-Path $MirrorRoot 'Client\RaccoonGame\Binaries\Win64\ue4ss\UE4SS.log'
$readyFile = Join-Path $MirrorRoot 'host_ready.txt'

Stop-DualMirrorsOnly
Stage-DualAutoQA
Remove-Item $readyFile -Force -ErrorAction SilentlyContinue

$hostBin    = Join-Path $MirrorRoot 'Host\RaccoonGame\Binaries\Win64'
$clientBin  = Join-Path $MirrorRoot 'Client\RaccoonGame\Binaries\Win64'
$hostUser   = Join-Path $MirrorRoot 'UserData\Host'
$clientUser = Join-Path $MirrorRoot 'UserData\Client'
$hShotDoorSaved = $false; $cShotDoorSaved = $false; $hShotWingSaved = $false

$dmpBefore = @(Get-ChildItem -Path $MirrorRoot -Recurse -Filter '*.dmp' -ErrorAction SilentlyContinue).Count

try {
    $env:SteamAppId = '2870790'
    $env:SteamGameId = '2870790'
    $env:DGEX_DUAL_AUTO = '1'
    $env:DGEX_DUAL_MAP = 'Map_Hideout_01'
    $env:DGEX_DUAL_READY_FILE = $readyFile
    $env:DGEX_DUAL_ADDR = '127.0.0.1:7777'
    $env:DGEX_QA_DIR = $QaDir

    $env:DGEX_DUAL_ROLE = 'HOST'
    $env:DGEX_QA_SLOT = 'host'
    $pH = Start-Process -FilePath (Join-Path $hostBin 'RaccoonGame-Win64-Shipping.exe') -ArgumentList "-windowed -ResX=960 -ResY=540 -WinX=10 -WinY=10 -nosound -UserDir=`"$hostUser`"" -WorkingDirectory $hostBin -PassThru

    $env:DGEX_DUAL_ROLE = 'CLIENT'
    $env:DGEX_QA_SLOT = 'client'
    $pC = Start-Process -FilePath (Join-Path $clientBin 'RaccoonGame-Win64-Shipping.exe') -ArgumentList "-windowed -ResX=960 -ResY=540 -WinX=980 -WinY=10 -nosound -UserDir=`"$clientUser`"" -WorkingDirectory $clientBin -PassThru

    foreach ($k in @('DGEX_DUAL_ROLE','DGEX_DUAL_AUTO','DGEX_DUAL_MAP','DGEX_DUAL_READY_FILE','DGEX_DUAL_ADDR','DGEX_QA_DIR','DGEX_QA_SLOT')) {
        Remove-Item "Env:$k" -ErrorAction SilentlyContinue
    }

    Write-Host "  [Boot] Waiting for Host & Client connection on Map_Hideout_01..."
    $swBoot = [Diagnostics.Stopwatch]::StartNew()
    $bootOk = $false
    while ($swBoot.Elapsed.TotalSeconds -lt 55) {
        if ((Test-Path $readyFile) -and (Test-Path $ClientLog) -and (Select-String -Path $ClientLog -Pattern 'client_SetPosition' -Quiet -ErrorAction SilentlyContinue)) {
            $bootOk = $true; break
        }
        Start-Sleep -Milliseconds 350
    }
    if (-not $bootOk) { throw "DualTest boot timeout on Map_Hideout_01" }
    Start-Sleep -Seconds 2

    # ======================== ROUND 1: Map_Hideout_01 (Host Exterminator) ========================
    Write-Host "  [1A] Map_Hideout_01 Host: BP_OneWayDoor_DoubleDoor_C kick + Dog self-alert suppress vs real alert..."
    Send-Qa $QaDir 'host' 'EXEC dgex setmode normal'
    Start-Sleep -Milliseconds 400
    Send-Qa $QaDir 'host' 'SPAWN_RACCOONS'
    Start-Sleep -Seconds 3
    Send-Qa $QaDir 'host' 'LOAD_MISSION_AND_ARRIVE'
    Start-Sleep -Seconds 5

    Send-Qa $QaDir 'host' 'EXEC dgex list'
    Start-Sleep -Milliseconds 500
    Send-Qa $QaDir 'host' 'EXEC dgex toggle'
    Start-Sleep -Seconds 2

    $fromH = (Get-ResLines $QaDir 'host').Length
    Send-Qa $QaDir 'host' 'V132_PLACE_SPECIAL_DOOR BP_OneWayDoor_DoubleDoor_C'
    $rPl1 = Wait-QaPattern $QaDir 'host' 'V132_PLACE_SPECIAL_DOOR' 8 $fromH
    Start-Sleep -Milliseconds 400
    Send-Qa $QaDir 'host' 'EXEC dgex kick'
    Start-Sleep -Milliseconds 900
    $fromH = (Get-ResLines $QaDir 'host').Length
    Send-Qa $QaDir 'host' 'V132_SPECIAL_DOOR_STATE BP_OneWayDoor_DoubleDoor_C'
    $rSt1 = Wait-QaPattern $QaDir 'host' 'V132_SPECIAL_DOOR_STATE' 8 $fromH
    Send-Qa $QaDir 'host' 'SHOT'
    Start-Sleep -Milliseconds 1200
    $hShotDir = Join-Path $MirrorRoot 'UserData\Host\Saved\Screenshots\Windows'
    $s1 = Get-ChildItem -Path $hShotDir -Filter '*.png' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($s1) { Copy-Item $s1.FullName (Join-Path $SuiteDir 'shot_v132_host_doubledoor.png') -Force; $hShotDoorSaved = $true }

    $doorKickCnt1 = Count-LogMatches $HostLog '\[KickDoor\] 已破除单向特殊门.*BP_OneWayDoor_DoubleDoor_C'

    # Dog false-alarm suppress vs real raccoon bark
    $dogSupBefore  = Count-LogMatches $HostLog '\[Alerts\]\[T8\] 拦截动物对隐藏驱动体误示警'
    $dogRealBefore = Count-LogMatches $HostLog '\[Alerts\]\[T2\] (警犬狂吠示警|动物惊叫示警)'
    $fromH = (Get-ResLines $QaDir 'host').Length
    Send-Qa $QaDir 'host' 'V132_TEST_DOG_ALERT driver'
    $null = Wait-QaPattern $QaDir 'host' 'V132_TEST_DOG_ALERT' 8 $fromH
    Start-Sleep -Milliseconds 600
    $dogSupDelta  = (Count-LogMatches $HostLog '\[Alerts\]\[T8\] 拦截动物对隐藏驱动体误示警') - $dogSupBefore
    $dogRealAfterDriver = (Count-LogMatches $HostLog '\[Alerts\]\[T2\] (警犬狂吠示警|动物惊叫示警)') - $dogRealBefore

    $fromH = (Get-ResLines $QaDir 'host').Length
    Send-Qa $QaDir 'host' 'V132_TEST_DOG_ALERT enemy'
    $null = Wait-QaPattern $QaDir 'host' 'V132_TEST_DOG_ALERT' 8 $fromH
    Start-Sleep -Milliseconds 600
    $dogRealAfterEnemy = (Count-LogMatches $HostLog '\[Alerts\]\[T2\] (警犬狂吠示警|动物惊叫示警)') - $dogRealBefore

    $pass1A = ($rPl1 -and $rPl1.Line -match 'ok=true' -and $rSt1 -and $rSt1.Line -match 'act=1' -and $doorKickCnt1 -ge 1 `
        -and $dogSupDelta -ge 1 -and $dogRealAfterDriver -eq 0 -and $dogRealAfterEnemy -ge 1)
    $results.Add([PSCustomObject]@{ Case = '1A_R1_Hideout01_Host_DoubleDoor_Dog'; Status = $(if ($pass1A) {'PASS'} else {'FAIL'}); Detail = "kick=$doorKickCnt1 state=[$($rSt1.Line)] dogSup=$dogSupDelta dogFalse=$dogRealAfterDriver dogReal=$dogRealAfterEnemy" })
    Write-Host ("    -> {0}: kick={1} dogSup={2} dogFalse={3} dogReal={4}" -f $(if ($pass1A) {'PASS'} else {'FAIL'}), $doorKickCnt1, $dogSupDelta, $dogRealAfterDriver, $dogRealAfterEnemy) -ForegroundColor $(if ($pass1A) {'Green'} else {'Red'})

    # ======================== ROUND 2: Map_Hideout_01 RETRY_MISSION (Client Exterminator) ========================
    Write-Host "  [1B] Map_Hideout_01 Client (RETRY_MISSION): BP_OneWayDoor_DoubleDoor_C kick + Dog suppress..."
    Send-Qa $QaDir 'host' 'EXEC dgex setmode normal'
    Start-Sleep -Milliseconds 300
    Send-Qa $QaDir 'host' 'RETRY_MISSION'
    Start-Sleep -Seconds 6

    Send-Qa $QaDir 'host' 'SPAWN_RACCOONS'
    Start-Sleep -Seconds 3
    Send-Qa $QaDir 'host' 'LOAD_MISSION_AND_ARRIVE'
    Start-Sleep -Seconds 5

    Send-Qa $QaDir 'host' 'EXEC dgex list'
    Start-Sleep -Milliseconds 500
    Send-Qa $QaDir 'host' 'EXEC dgex next'
    Start-Sleep -Milliseconds 400
    Send-Qa $QaDir 'host' 'EXEC dgex toggle'
    Start-Sleep -Seconds 3

    $fromC = (Get-ResLines $QaDir 'client').Length
    Send-Qa $QaDir 'client' 'V132_PLACE_SPECIAL_DOOR BP_OneWayDoor_DoubleDoor_C'
    $rPl2 = Wait-QaPattern $QaDir 'client' 'V132_PLACE_SPECIAL_DOOR' 8 $fromC
    Start-Sleep -Milliseconds 500
    $kickBefore2 = Count-LogMatches $HostLog '\[KickDoor\] 已破除单向特殊门.*BP_OneWayDoor_DoubleDoor_C'
    Send-Qa $QaDir 'client' 'EXEC dgex kick'
    Start-Sleep -Milliseconds 1100
    $fromH = (Get-ResLines $QaDir 'host').Length
    Send-Qa $QaDir 'host' 'V132_SPECIAL_DOOR_STATE BP_OneWayDoor_DoubleDoor_C'
    $rSt2 = Wait-QaPattern $QaDir 'host' 'V132_SPECIAL_DOOR_STATE' 8 $fromH
    Send-Qa $QaDir 'client' 'SHOT'
    Start-Sleep -Milliseconds 1200
    $cShotDir = Join-Path $MirrorRoot 'UserData\Client\Saved\Screenshots\Windows'
    $s2 = Get-ChildItem -Path $cShotDir -Filter '*.png' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($s2) { Copy-Item $s2.FullName (Join-Path $SuiteDir 'shot_v132_client_doubledoor.png') -Force; $cShotDoorSaved = $true }
    $kickDelta2 = (Count-LogMatches $HostLog '\[KickDoor\] 已破除单向特殊门.*BP_OneWayDoor_DoubleDoor_C') - $kickBefore2

    $dogSupBefore2 = Count-LogMatches $HostLog '\[Alerts\]\[T8\] 拦截动物对隐藏驱动体误示警'
    $fromH = (Get-ResLines $QaDir 'host').Length
    Send-Qa $QaDir 'host' 'V132_TEST_DOG_ALERT driver'
    $null = Wait-QaPattern $QaDir 'host' 'V132_TEST_DOG_ALERT' 8 $fromH
    Start-Sleep -Milliseconds 600
    $dogSupDelta2 = (Count-LogMatches $HostLog '\[Alerts\]\[T8\] 拦截动物对隐藏驱动体误示警') - $dogSupBefore2

    $pass1B = ($rPl2 -and $rPl2.Line -match 'ok=true' -and $rSt2 -and $rSt2.Line -match 'act=1' -and $kickDelta2 -ge 1 -and $dogSupDelta2 -ge 1)
    $results.Add([PSCustomObject]@{ Case = '1B_R2_Hideout01_Client_DoubleDoor_Dog'; Status = $(if ($pass1B) {'PASS'} else {'FAIL'}); Detail = "cPlace=$($rPl2.Line) kickDelta=$kickDelta2 state=[$($rSt2.Line)] dogSup=$dogSupDelta2" })
    Write-Host ("    -> {0}: kickDelta={1} dogSup={2}" -f $(if ($pass1B) {'PASS'} else {'FAIL'}), $kickDelta2, $dogSupDelta2) -ForegroundColor $(if ($pass1B) {'Green'} else {'Red'})

    # ======================== ROUND 3: Map_Office_02 (SecurityWingDoors + MotionSensor) ========================
    Write-Host "  [1C] Traveling to Map_Office_02 -> SecurityWingDoors CoOp+Alert + MotionSensor self-suppress vs real..."
    $fromH = (Get-ResLines $QaDir 'host').Length
    Send-Qa $QaDir 'host' 'V132_TRAVEL Map_Office_02'
    $null = Wait-QaPattern $QaDir 'host' 'V132_TRAVEL' 10 $fromH
    Start-Sleep -Seconds 6

    Send-Qa $QaDir 'host' 'EXEC dgex setmode normal'
    Start-Sleep -Milliseconds 400
    Send-Qa $QaDir 'host' 'SPAWN_RACCOONS'
    Start-Sleep -Seconds 3
    Send-Qa $QaDir 'host' 'LOAD_MISSION_AND_ARRIVE'
    Start-Sleep -Seconds 5

    Send-Qa $QaDir 'host' 'EXEC dgex list'
    Start-Sleep -Milliseconds 400
    Send-Qa $QaDir 'host' 'EXEC dgex toggle'
    Start-Sleep -Seconds 2

    $wingBefore = Count-LogMatches $HostLog '\[Alerts\]\[T1\] 安保区大门被打开'
    $fromH = (Get-ResLines $QaDir 'host').Length
    Send-Qa $QaDir 'host' 'V132_TEST_SECURITY_WING_DOOR'
    $rWing = Wait-QaPattern $QaDir 'host' 'V132_TEST_SECURITY_WING_DOOR' 8 $fromH
    Start-Sleep -Milliseconds 800
    $wingDelta = (Count-LogMatches $HostLog '\[Alerts\]\[T1\] 安保区大门被打开') - $wingBefore

    Send-Qa $QaDir 'host' 'SHOT'
    Start-Sleep -Milliseconds 1200
    $s3 = Get-ChildItem -Path $hShotDir -Filter '*.png' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($s3) { Copy-Item $s3.FullName (Join-Path $SuiteDir 'shot_v132_host_office02.png') -Force; $hShotWingSaved = $true }

    # Wait 2.3s so Tier-1 alert cooldown expires cleanly before MotionSensor real-alert test
    Start-Sleep -Milliseconds 2300
    $msSupBefore  = Count-LogMatches $HostLog '\[Alerts\]\[T8\] 拦截隐藏驱动体自触发警报 \(MotionSensor\)'
    $msRealBefore = Count-LogMatches $HostLog '\[Alerts\]\[T1\] 红外传感器触发'
    $fromH = (Get-ResLines $QaDir 'host').Length
    Send-Qa $QaDir 'host' 'V132_TEST_MOTION_SENSOR driver'
    $null = Wait-QaPattern $QaDir 'host' 'V132_TEST_MOTION_SENSOR' 8 $fromH
    Start-Sleep -Milliseconds 700
    $msSupDelta  = (Count-LogMatches $HostLog '\[Alerts\]\[T8\] 拦截隐藏驱动体自触发警报 \(MotionSensor\)') - $msSupBefore
    $msFalseReal = (Count-LogMatches $HostLog '\[Alerts\]\[T1\] 红外传感器触发') - $msRealBefore

    $fromH = (Get-ResLines $QaDir 'host').Length
    Send-Qa $QaDir 'host' 'V132_TEST_MOTION_SENSOR enemy'
    $null = Wait-QaPattern $QaDir 'host' 'V132_TEST_MOTION_SENSOR' 8 $fromH
    Start-Sleep -Milliseconds 700
    $msRealDelta = (Count-LogMatches $HostLog '\[Alerts\]\[T1\] 红外传感器触发') - $msRealBefore

    $pass1C = ($rWing -and $rWing.Line -match 'ok=true' -and $rWing.Line -match 'total=3 scaled=3' -and $wingDelta -ge 1 `
        -and $msSupDelta -ge 1 -and $msFalseReal -eq 0 -and $msRealDelta -ge 1)
    $results.Add([PSCustomObject]@{ Case = '1C_R3_Office02_WingDoor_MotionSensor'; Status = $(if ($pass1C) {'PASS'} else {'FAIL'}); Detail = "wing=[$($rWing.Line)] wingAlert=$wingDelta msSup=$msSupDelta msFalse=$msFalseReal msReal=$msRealDelta" })
    Write-Host ("    -> {0}: wingAlert={1} msSup={2} msFalse={3} msReal={4}" -f $(if ($pass1C) {'PASS'} else {'FAIL'}), $wingDelta, $msSupDelta, $msFalseReal, $msRealDelta) -ForegroundColor $(if ($pass1C) {'Green'} else {'Red'})

    # ======================== ROUND 4: Map_School_02 (FireAlarm -> Client Exterminator) ========================
    Write-Host "  [1D] Traveling to Map_School_02 -> FireAlarmSwitch -> Client LocalT2 alert..."
    $fromH = (Get-ResLines $QaDir 'host').Length
    Send-Qa $QaDir 'host' 'V132_TRAVEL Map_School_02'
    $null = Wait-QaPattern $QaDir 'host' 'V132_TRAVEL' 10 $fromH
    Start-Sleep -Seconds 6

    Send-Qa $QaDir 'host' 'EXEC dgex setmode normal'
    Start-Sleep -Milliseconds 400
    Send-Qa $QaDir 'host' 'SPAWN_RACCOONS'
    Start-Sleep -Seconds 3
    Send-Qa $QaDir 'host' 'LOAD_MISSION_AND_ARRIVE'
    Start-Sleep -Seconds 5

    Send-Qa $QaDir 'host' 'EXEC dgex list'
    Start-Sleep -Milliseconds 400
    Send-Qa $QaDir 'host' 'EXEC dgex next'
    Start-Sleep -Milliseconds 400
    Send-Qa $QaDir 'host' 'EXEC dgex toggle'
    Start-Sleep -Seconds 3

    $faHostBefore = Count-LogMatches $HostLog '\[Alerts\]\[T2\] 火警警报拉响'
    $faCliBefore  = Count-LogMatches $ClientLog '【声源】火警警报拉响|\[Alerts\]\[LocalT2\]'
    $fromH = (Get-ResLines $QaDir 'host').Length
    Send-Qa $QaDir 'host' 'V132_TEST_FIREALARM'
    $rFa = Wait-QaPattern $QaDir 'host' 'V132_TEST_FIREALARM' 8 $fromH
    Start-Sleep -Milliseconds 900
    $faHostDelta = (Count-LogMatches $HostLog '\[Alerts\]\[T2\] 火警警报拉响') - $faHostBefore
    $faCliDelta  = (Count-LogMatches $ClientLog '【声源】火警警报拉响|\[Alerts\]\[LocalT2\]') - $faCliBefore

    $pass1D = ($rFa -and $rFa.Line -match 'ok=true' -and $rFa.Line -match 'tripped=true' -and $faHostDelta -eq 1 -and $faCliDelta -ge 1)
    $results.Add([PSCustomObject]@{ Case = '1D_R4_School02_Client_FireAlarm'; Status = $(if ($pass1D) {'PASS'} else {'FAIL'}); Detail = "fa=[$($rFa.Line)] hT2=$faHostDelta cLocalT2=$faCliDelta" })
    Write-Host ("    -> {0}: hT2={1} cLocalT2={2}" -f $(if ($pass1D) {'PASS'} else {'FAIL'}), $faHostDelta, $faCliDelta) -ForegroundColor $(if ($pass1D) {'Green'} else {'Red'})

    # ======================== ROUND 5: Map_Office_01B (SecurityCamera self-track zeroing + alert suppress) ========================
    Write-Host "  [1E] Traveling to Map_Office_01B -> SecurityCamera self-track zeroing + suppress vs real..."
    $fromH = (Get-ResLines $QaDir 'host').Length
    Send-Qa $QaDir 'host' 'V132_TRAVEL Map_Office_01B'
    $null = Wait-QaPattern $QaDir 'host' 'V132_TRAVEL' 10 $fromH
    Start-Sleep -Seconds 6

    Send-Qa $QaDir 'host' 'EXEC dgex setmode normal'
    Start-Sleep -Milliseconds 400
    Send-Qa $QaDir 'host' 'SPAWN_RACCOONS'
    Start-Sleep -Seconds 3
    Send-Qa $QaDir 'host' 'LOAD_MISSION_AND_ARRIVE'
    Start-Sleep -Seconds 5

    Send-Qa $QaDir 'host' 'EXEC dgex list'
    Start-Sleep -Milliseconds 400
    Send-Qa $QaDir 'host' 'EXEC dgex toggle'
    Start-Sleep -Seconds 2

    $fromH = (Get-ResLines $QaDir 'host').Length
    Send-Qa $QaDir 'host' 'V132_TEST_SECURITY_CAM track_driver'
    $null = Wait-QaPattern $QaDir 'host' 'V132_TEST_SECURITY_CAM' 8 $fromH
    Start-Sleep -Milliseconds 500
    $fromH = (Get-ResLines $QaDir 'host').Length
    Send-Qa $QaDir 'host' 'V132_TEST_SECURITY_CAM check_cam'
    $rCamChk = Wait-QaPattern $QaDir 'host' 'V132_TEST_SECURITY_CAM' 8 $fromH

    $camSupBefore  = Count-LogMatches $HostLog '\[Alerts\]\[T8\] 拦截隐藏驱动体自触发警报 \(SecurityCamera\)'
    $camRealBefore = Count-LogMatches $HostLog '\[Alerts\]\[T1\] 监控摄像头发现'
    $fromH = (Get-ResLines $QaDir 'host').Length
    Send-Qa $QaDir 'host' 'V132_TEST_SECURITY_CAM alert_driver'
    $null = Wait-QaPattern $QaDir 'host' 'V132_TEST_SECURITY_CAM' 8 $fromH
    Start-Sleep -Milliseconds 600
    $camSupDelta  = (Count-LogMatches $HostLog '\[Alerts\]\[T8\] 拦截隐藏驱动体自触发警报 \(SecurityCamera\)') - $camSupBefore
    $camFalseReal = (Count-LogMatches $HostLog '\[Alerts\]\[T1\] 监控摄像头发现') - $camRealBefore

    $fromH = (Get-ResLines $QaDir 'host').Length
    Send-Qa $QaDir 'host' 'V132_TEST_SECURITY_CAM alert_enemy'
    $null = Wait-QaPattern $QaDir 'host' 'V132_TEST_SECURITY_CAM' 8 $fromH
    Start-Sleep -Milliseconds 600
    $camRealDelta = (Count-LogMatches $HostLog '\[Alerts\]\[T1\] 监控摄像头发现') - $camRealBefore

    $pass1E = ($rCamChk -and $rCamChk.Line -match 'prog=0\.00' -and $rCamChk.Line -match 'trk=false' -and $rCamChk.Line -match 'trkNil=true' `
        -and $camSupDelta -ge 1 -and $camFalseReal -eq 0 -and $camRealDelta -ge 1)
    $results.Add([PSCustomObject]@{ Case = '1E_R5_Office01B_SecurityCam'; Status = $(if ($pass1E) {'PASS'} else {'FAIL'}); Detail = "chk=[$($rCamChk.Line)] camSup=$camSupDelta camFalse=$camFalseReal camReal=$camRealDelta" })
    Write-Host ("    -> {0}: chk=[{1}] camSup={2} camFalse={3} camReal={4}" -f $(if ($pass1E) {'PASS'} else {'FAIL'}), $rCamChk.Line, $camSupDelta, $camFalseReal, $camRealDelta) -ForegroundColor $(if ($pass1E) {'Green'} else {'Red'})

    # ======================== ROUND 6: Map_Farm_01 (BarnDoors Alert) ========================
    Write-Host "  [1F] Traveling to Map_Farm_01 -> BP_BarnDoors_C Alert..."
    $fromH = (Get-ResLines $QaDir 'host').Length
    Send-Qa $QaDir 'host' 'V132_TRAVEL Map_Farm_01'
    $null = Wait-QaPattern $QaDir 'host' 'V132_TRAVEL' 10 $fromH
    Start-Sleep -Seconds 6

    Send-Qa $QaDir 'host' 'EXEC dgex setmode normal'
    Start-Sleep -Milliseconds 400
    Send-Qa $QaDir 'host' 'SPAWN_RACCOONS'
    Start-Sleep -Seconds 3
    Send-Qa $QaDir 'host' 'LOAD_MISSION_AND_ARRIVE'
    Start-Sleep -Seconds 5

    Send-Qa $QaDir 'host' 'EXEC dgex list'
    Start-Sleep -Milliseconds 400
    Send-Qa $QaDir 'host' 'EXEC dgex toggle'
    Start-Sleep -Seconds 2

    $barnBefore = Count-LogMatches $HostLog '\[Alerts\]\[T1\] 谷仓大门被打开'
    $fromH = (Get-ResLines $QaDir 'host').Length
    Send-Qa $QaDir 'host' 'V132_TEST_BARN_DOOR'
    $rBarn = Wait-QaPattern $QaDir 'host' 'V132_TEST_BARN_DOOR' 8 $fromH
    Start-Sleep -Milliseconds 800
    $barnDelta = (Count-LogMatches $HostLog '\[Alerts\]\[T1\] 谷仓大门被打开') - $barnBefore

    $pass1F = ($rBarn -and $rBarn.Line -match 'ok=true' -and $barnDelta -eq 1)
    $results.Add([PSCustomObject]@{ Case = '1F_R6_Farm01_BarnDoors'; Status = $(if ($pass1F) {'PASS'} else {'FAIL'}); Detail = "barn=[$($rBarn.Line)] barnAlert=$barnDelta" })
    Write-Host ("    -> {0}: barnAlert={1}" -f $(if ($pass1F) {'PASS'} else {'FAIL'}), $barnDelta) -ForegroundColor $(if ($pass1F) {'Green'} else {'Red'})

} finally {
    Stop-DualMirrorsOnly
    if (Test-Path $HostLog)   { Copy-Item $HostLog   (Join-Path $SuiteDir 'Probe_Host_UE4SS.log')   -Force -ErrorAction SilentlyContinue }
    if (Test-Path $ClientLog) { Copy-Item $ClientLog (Join-Path $SuiteDir 'Probe_Client_UE4SS.log') -Force -ErrorAction SilentlyContinue }
    Clean-DualAutoQA
}

$dmpAfter = @(Get-ChildItem -Path $MirrorRoot -Recurse -Filter '*.dmp' -ErrorAction SilentlyContinue).Count
$hErr = Count-LuaErrors (Join-Path $SuiteDir 'Probe_Host_UE4SS.log')
$cErr = Count-LuaErrors (Join-Path $SuiteDir 'Probe_Client_UE4SS.log')
$verOk = (Count-LogMatches (Join-Path $SuiteDir 'Probe_Host_UE4SS.log') "\[VersionCheck\].*proto=$Proto") -ge 1
$healthPass = ($hErr -eq 0 -and $cErr -eq 0 -and ($dmpAfter - $dmpBefore) -eq 0 -and $verOk -and $hShotDoorSaved -and $cShotDoorSaved -and $hShotWingSaved)
$results.Add([PSCustomObject]@{ Case = '2_ProbeHealth_Version_Shots'; Status = $(if ($healthPass) {'PASS'} else {'FAIL'}); Detail = "HostLuaErr=$hErr ClientLuaErr=$cErr DMP=$($dmpAfter - $dmpBefore) verOk=$verOk shots=$hShotDoorSaved/$cShotDoorSaved/$hShotWingSaved" })
Write-Host ("  [2] {0}: HostLuaErr={1} ClientLuaErr={2} DMP={3} verOk={4} shots={5}/{6}/{7}" -f $(if ($healthPass) {'PASS'} else {'FAIL'}), $hErr, $cErr, ($dmpAfter - $dmpBefore), $verOk, $hShotDoorSaved, $cShotDoorSaved, $hShotWingSaved) -ForegroundColor $(if ($healthPass) {'Green'} else {'Red'})

# Phase 2: -NoGameSync Golden Smoke Regression
Write-Host "`n[Phase 2] Running ${SmokeRepeat}x -NoGameSync Golden Smoke..." -ForegroundColor Yellow
for ($r = 1; $r -le $SmokeRepeat; $r++) {
    $lbl = "${RunLabel}_g${r}"
    Write-Host "  ---- Golden Smoke $r/$SmokeRepeat ($lbl) ----" -ForegroundColor Cyan
    $smokeExit = 1
    try {
        $global:LASTEXITCODE = 0
        & $GoldenPs1 -NoGameSync -RunLabel $lbl
        $smokeExit = if ($null -eq $LASTEXITCODE) { 0 } else { [int]$LASTEXITCODE }
    } catch {
        Write-Host "  [ERR] Golden smoke $r threw: $_" -ForegroundColor Red
        $smokeExit = 1
    }
    $results.Add([PSCustomObject]@{ Case = "3_${r}_GoldenSmoke"; Status = $(if ($smokeExit -eq 0) {'PASS'} else {'FAIL'}); Detail = "exit=$smokeExit label=$lbl" })
}

# Final Steam Dir Untouched Check
$steamAfter = Get-SteamSnapshot
$steamOk = ($steamBefore -eq $steamAfter)
$results.Add([PSCustomObject]@{ Case = '9Z_SteamDirUntouched'; Status = $(if ($steamOk) {'PASS'} else {'FAIL'}); Detail = $(if ($steamOk) {'Steam snapshot identical before/after'} else {"CHANGED! before=$steamBefore after=$steamAfter"}) })

$allPass = (@($results | Where-Object { $_.Status -ne 'PASS' }).Count -eq 0)

$repPath = Join-Path $SuiteDir 'REPORT.md'
$rep = New-Object System.Collections.Generic.List[string]
[void]$rep.Add("# DGExterminatorPlay v$Version (proto=$Proto) T08 Map Features Verification Report")
[void]$rep.Add("")
[void]$rep.Add("- Timestamp: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')")
[void]$rep.Add("- Overall: **$(if ($allPass) {'PASS'} else {'FAIL'})**")
[void]$rep.Add("")
[void]$rep.Add("| Case | Status | Detail |")
[void]$rep.Add("| --- | :---: | --- |")
foreach ($row in $results) {
    [void]$rep.Add("| $($row.Case) | **$($row.Status)** | $($row.Detail) |")
}
[System.IO.File]::WriteAllLines($repPath, $rep.ToArray(), $Utf8NoBom)

Write-Host "`n================================================================" -ForegroundColor $(if ($allPass) {'Green'} else {'Red'})
Write-Host "  T08 v$Version VERIFICATION FINISHED: Overall=$(if ($allPass) {'PASS'} else {'FAIL'})" -ForegroundColor $(if ($allPass) {'Green'} else {'Red'})
Write-Host "  Report: $repPath" -ForegroundColor Cyan
Write-Host "================================================================" -ForegroundColor $(if ($allPass) {'Green'} else {'Red'})

if (-not $allPass) { exit 1 }
exit 0
