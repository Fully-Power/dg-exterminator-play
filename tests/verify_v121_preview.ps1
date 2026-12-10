param(
    [string]$MapName = 'Map_Farm_01',
    [int]$SmokeRepeat = 3,
    [string]$RunLabel = 'v121_preview'
)

Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
$ErrorActionPreference = 'Stop'

$TestsDir     = Split-Path -Parent $MyInvocation.MyCommand.Path
$Ws           = Split-Path -Parent $TestsDir
$SrcScripts   = Join-Path $Ws 'Scripts'
$QaSrc        = Join-Path $TestsDir 'DualAutoQA\Scripts\main.lua'
$GuardPs1     = Join-Path $TestsDir 'autopilot\autopilot_guard.ps1'
$GoldenPs1    = Join-Path $TestsDir 'run_v1_golden_smoke.ps1'
$MirrorRoot   = 'F:\DumpsterGangTools\DualTest'
$SteamGameDir = 'F:\Program Files (x86)\Steam\steamapps\common\Dumpster Gang'
$SteamModDir  = Join-Path $SteamGameDir 'RaccoonGame\Binaries\Win64\ue4ss\Mods\DGExterminatorPlay'
$Utf8NoBom    = New-Object System.Text.UTF8Encoding($false)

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

function Get-LastWaitStatus {
    param([string]$LogPath)
    if (-not (Test-Path $LogPath)) { return '' }
    $hit = Select-String -Path $LogPath -Pattern 'active=(true|false) idx=\d+/\d+ vanOnWay=(true|false) camMode=\w+.*' -ErrorAction SilentlyContinue | Select-Object -Last 1
    if ($hit) { return $hit.Line }
    return ''
}

function Get-HudText {
    param([string]$QaDir, [string]$Slot)
    $from = (Get-ResLines $QaDir $Slot).Length
    Send-Qa $QaDir $Slot 'V121_DUMP_HUD'
    $r = Wait-QaPattern $QaDir $Slot 'V121_HUD=' 6 $from
    if ($r) {
        $m = [regex]::Match($r.Line, 'V121_HUD=(.*)$')
        if ($m.Success) { return $m.Groups[1].Value }
    }
    return ''
}

function Capture-LatestShot {
    param([string]$QaDir, [string]$Slot, [string]$ShotDir, [string]$DestPath)
    $before = @{}
    if (Test-Path $ShotDir) {
        foreach ($f in (Get-ChildItem $ShotDir -Filter '*.png' -ErrorAction SilentlyContinue)) { $before[$f.Name] = $true }
    }
    Send-Qa $QaDir $Slot 'SHOT'
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while ($sw.Elapsed.TotalSeconds -lt 5) {
        Start-Sleep -Milliseconds 250
        if (Test-Path $ShotDir) {
            $newFile = Get-ChildItem $ShotDir -Filter '*.png' -ErrorAction SilentlyContinue | Where-Object { -not $before.ContainsKey($_.Name) } | Sort-Object LastWriteTime -Descending | Select-Object -First 1
            if ($newFile -and $newFile.Length -gt 1024) {
                Copy-Item $newFile.FullName $DestPath -Force
                return $true
            }
        }
    }
    return $false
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
Write-Host "  DGExterminatorPlay v$Version (proto=$Proto) T05 PreMatch Preview QA" -ForegroundColor Cyan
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

# Phase 1: Dedicated T05 Live DualTest Probe (Host + Client PreMatchWait)
Write-Host "`n[Phase 1] Live DualTest T05 Tactical PreMatchWait Probe ($MapName)..." -ForegroundColor Yellow
$QaDir      = Join-Path $SuiteDir 'probe_qa_ipc'
New-Item -ItemType Directory -Path $QaDir -Force | Out-Null
$HostLog    = Join-Path $MirrorRoot 'Host\RaccoonGame\Binaries\Win64\ue4ss\UE4SS.log'
$ClientLog  = Join-Path $MirrorRoot 'Client\RaccoonGame\Binaries\Win64\ue4ss\UE4SS.log'
$HostShots  = Join-Path $MirrorRoot 'UserData\Host\Saved\Screenshots\Windows'
$ClientShots = Join-Path $MirrorRoot 'UserData\Client\Saved\Screenshots\Windows'
$readyFile  = Join-Path $MirrorRoot 'host_ready.txt'

Stop-DualMirrorsOnly
Stage-DualAutoQA
Remove-Item $readyFile -Force -ErrorAction SilentlyContinue

$hostBin    = Join-Path $MirrorRoot 'Host\RaccoonGame\Binaries\Win64'
$clientBin  = Join-Path $MirrorRoot 'Client\RaccoonGame\Binaries\Win64'
$hostUser   = Join-Path $MirrorRoot 'UserData\Host'
$clientUser = Join-Path $MirrorRoot 'UserData\Client'

$dmpBefore = @(Get-ChildItem -Path $MirrorRoot -Recurse -Filter '*.dmp' -ErrorAction SilentlyContinue).Count

try {
    $env:SteamAppId = '2870790'
    $env:SteamGameId = '2870790'
    $env:DGEX_DUAL_AUTO = '1'
    $env:DGEX_DUAL_MAP = $MapName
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

    Write-Host "  [Boot] Waiting for Host & Client connection on $MapName..."
    $swBoot = [Diagnostics.Stopwatch]::StartNew()
    $bootOk = $false
    while ($swBoot.Elapsed.TotalSeconds -lt 50) {
        if ((Test-Path $readyFile) -and (Test-Path $ClientLog) -and (Select-String -Path $ClientLog -Pattern 'client_SetPosition' -Quiet -ErrorAction SilentlyContinue)) {
            $bootOk = $true; break
        }
        Start-Sleep -Milliseconds 350
    }
    if (-not $bootOk) { throw "DualTest boot timeout on $MapName" }
    Start-Sleep -Seconds 2

    Send-Qa $QaDir 'host' 'EXEC dgex setmode normal'
    Start-Sleep -Milliseconds 600
    Send-Qa $QaDir 'host' 'SPAWN_RACCOONS'
    Start-Sleep -Seconds 3

    # 1A: Host PreMatchWait -> Tour + Pause/Resume(1) + Tactical Cage(2) + Burrow(3) + Dropoff(4) + Cancel
    Write-Host "  [1A] Host PreMatchWait: Tour/Pause + Cage(2) + Burrow(3) + Dropoff(4)..."
    Send-Qa $QaDir 'host' 'EXEC dgex menu'
    Start-Sleep -Milliseconds 450
    Send-Qa $QaDir 'host' 'EXEC dgex num 2'
    Start-Sleep -Milliseconds 450
    Send-Qa $QaDir 'host' 'EXEC dgex num 1'
    $hInit = ''
    for ($w = 0; $w -lt 10; $w++) {
        Start-Sleep -Milliseconds 500
        Send-Qa $QaDir 'host' 'EXEC dgex waitstatus'
        Start-Sleep -Milliseconds 250
        $hInit = Get-LastWaitStatus $HostLog
        if ($hInit -match 'active=true idx=1/4') { break }
    }

    Send-Qa $QaDir 'host' 'EXEC dgex num 1'
    Start-Sleep -Milliseconds 450
    Send-Qa $QaDir 'host' 'EXEC dgex waitstatus'
    Start-Sleep -Milliseconds 350
    $hPause = Get-LastWaitStatus $HostLog

    Send-Qa $QaDir 'host' 'EXEC dgex num 2'
    Start-Sleep -Milliseconds 600
    Send-Qa $QaDir 'host' 'EXEC dgex waitstatus'
    Start-Sleep -Milliseconds 350
    $hCage = Get-LastWaitStatus $HostLog
    $hCageHud = Get-HudText $QaDir 'host'

    Send-Qa $QaDir 'host' 'EXEC dgex num 3'
    Start-Sleep -Milliseconds 600
    Send-Qa $QaDir 'host' 'EXEC dgex waitstatus'
    Start-Sleep -Milliseconds 350
    $hBurrow = Get-LastWaitStatus $HostLog
    $hBurrowHud = Get-HudText $QaDir 'host'

    Send-Qa $QaDir 'host' 'EXEC dgex num 4'
    Start-Sleep -Milliseconds 600
    Send-Qa $QaDir 'host' 'EXEC dgex waitstatus'
    Start-Sleep -Milliseconds 350
    $hVan = Get-LastWaitStatus $HostLog

    $pass1A = ($hInit   -match 'active=true idx=1/4 vanOnWay=false camMode=camera viewMode=tour paused=false phase=pre_alarm tactical=cage:1,burrows:[1-9]\d*,van:1') -and
              ($hPause  -match 'viewMode=tour paused=true') -and
              ($hCage   -match 'viewMode=cage') -and
              ($hBurrow -match 'viewMode=burrow') -and
              ($hVan    -match 'viewMode=van') -and
              ($hCageHud   -match '铁笼') -and
              ($hBurrowHud -match '地洞撤离')
    $results.Add([PSCustomObject]@{
        Case   = '1A_Host_PreWait_Tactical_Parity'
        Status = $(if ($pass1A) {'PASS'} else {'FAIL'})
        Detail = "init=$(($hInit -match 'viewMode=tour paused=false')) pause=$(($hPause -match 'paused=true')) cage=$(($hCage -match 'viewMode=cage')) burrow=$(($hBurrow -match 'viewMode=burrow')) van=$(($hVan -match 'viewMode=van')) cageHud=[$hCageHud] burrowHud=[$hBurrowHud]"
    })
    Write-Host ("    -> {0}: cageHud=[{1}] burrowHud=[{2}]" -f $(if ($pass1A) {'PASS'} else {'FAIL'}), $hCageHud, $hBurrowHud) -ForegroundColor $(if ($pass1A) {'Green'} else {'Red'})

    # Cancel Host PreMatchWait back to normal
    Send-Qa $QaDir 'host' 'EXEC dgex menu'
    Start-Sleep -Milliseconds 450
    Send-Qa $QaDir 'host' 'EXEC dgex num 3'
    Start-Sleep -Milliseconds 1200

    # 1B: Client PreMatchWait -> Tour + Pause + Tactical(2/3/4) + Shots + SPACE tactical cycle + Return Tour
    Write-Host "  [1B] Client PreMatchWait: Tour + Pause + Cage/Burrow/Dropoff + Screenshots..."
    Send-Qa $QaDir 'host' 'EXEC dgex menu'
    Start-Sleep -Milliseconds 450
    Send-Qa $QaDir 'host' 'EXEC dgex num 2'
    Start-Sleep -Milliseconds 450
    Send-Qa $QaDir 'host' 'EXEC dgex num 2'

    $cInit = ''
    for ($w = 0; $w -lt 10; $w++) {
        Start-Sleep -Milliseconds 600
        Send-Qa $QaDir 'client' 'EXEC dgex waitstatus'
        Start-Sleep -Milliseconds 250
        $cInit = Get-LastWaitStatus $ClientLog
        if ($cInit -match 'active=true idx=1/4') { break }
    }
    $cTourHud = Get-HudText $QaDir 'client'

    # Pause via num 1, verify pause holds, resume via num 1
    Send-Qa $QaDir 'client' 'EXEC dgex num 1'
    Start-Sleep -Milliseconds 450
    Send-Qa $QaDir 'client' 'EXEC dgex waitstatus'
    Start-Sleep -Milliseconds 250
    $cPaused = Get-LastWaitStatus $ClientLog

    Send-Qa $QaDir 'client' 'EXEC dgex num 1'
    Start-Sleep -Milliseconds 450
    Send-Qa $QaDir 'client' 'EXEC dgex waitstatus'
    Start-Sleep -Milliseconds 250
    $cResumed = Get-LastWaitStatus $ClientLog

    # Switch to Cage(2) + Shot + HUD
    Send-Qa $QaDir 'client' 'EXEC dgex num 2'
    Start-Sleep -Milliseconds 700
    Send-Qa $QaDir 'client' 'EXEC dgex waitstatus'
    Start-Sleep -Milliseconds 250
    $cCage = Get-LastWaitStatus $ClientLog
    $cCageHud = Get-HudText $QaDir 'client'
    $shotCage = Capture-LatestShot $QaDir 'client' $ClientShots (Join-Path $SuiteDir 'shot_v121_client_cage.png')

    # Switch to Burrow(3) + Shot + HUD
    Send-Qa $QaDir 'client' 'EXEC dgex num 3'
    Start-Sleep -Milliseconds 700
    Send-Qa $QaDir 'client' 'EXEC dgex waitstatus'
    Start-Sleep -Milliseconds 250
    $cBurrow = Get-LastWaitStatus $ClientLog
    $cBurrowHud = Get-HudText $QaDir 'client'
    $shotBurrow = Capture-LatestShot $QaDir 'client' $ClientShots (Join-Path $SuiteDir 'shot_v121_client_burrow.png')

    # Switch to Dropoff(4) + Shot + HUD
    Send-Qa $QaDir 'client' 'EXEC dgex num 4'
    Start-Sleep -Milliseconds 700
    Send-Qa $QaDir 'client' 'EXEC dgex waitstatus'
    Start-Sleep -Milliseconds 250
    $cVan = Get-LastWaitStatus $ClientLog
    $cVanHud = Get-HudText $QaDir 'client'
    $shotDropoff = Capture-LatestShot $QaDir 'client' $ClientShots (Join-Path $SuiteDir 'shot_v121_client_dropoff.png')

    # SPACE (nextcam) in tactical van -> cycles to cage; then dgex cam tour -> back to tour
    Send-Qa $QaDir 'client' 'EXEC dgex nextcam'
    Start-Sleep -Milliseconds 500
    Send-Qa $QaDir 'client' 'EXEC dgex waitstatus'
    Start-Sleep -Milliseconds 250
    $cNextTact = Get-LastWaitStatus $ClientLog

    Send-Qa $QaDir 'client' 'EXEC dgex cam tour'
    Start-Sleep -Milliseconds 500
    Send-Qa $QaDir 'client' 'EXEC dgex waitstatus'
    Start-Sleep -Milliseconds 250
    $cBackTour = Get-LastWaitStatus $ClientLog

    $pass1B = ($cInit     -match 'active=true idx=1/4 vanOnWay=false camMode=camera viewMode=tour paused=false phase=pre_alarm tactical=cage:1,burrows:[1-9]\d*,van:1') -and
              ($cPaused   -match 'viewMode=tour paused=true') -and
              ($cResumed  -match 'viewMode=tour paused=false') -and
              ($cCage     -match 'viewMode=cage') -and
              ($cBurrow   -match 'viewMode=burrow') -and
              ($cVan      -match 'viewMode=van') -and
              ($cNextTact -match 'viewMode=cage') -and
              ($cBackTour -match 'viewMode=tour') -and
              ($cCageHud   -match '铁笼.*距落客点') -and
              ($cBurrowHud -match '地洞撤离.*距落客点') -and
              ($cVanHud    -match '货车落客点') -and
              $shotCage -and $shotBurrow -and $shotDropoff
    $results.Add([PSCustomObject]@{
        Case   = '1B_Client_PreWait_Tactical_Views_And_Shots'
        Status = $(if ($pass1B) {'PASS'} else {'FAIL'})
        Detail = "tourHud=[$cTourHud] cageHud=[$cCageHud] burrowHud=[$cBurrowHud] vanHud=[$cVanHud] shots=($shotCage,$shotBurrow,$shotDropoff) nextTact=$(($cNextTact -match 'viewMode=cage')) backTour=$(($cBackTour -match 'viewMode=tour'))"
    })
    Write-Host ("    -> {0}: shots=({1},{2},{3}) cageHud=[{4}]" -f $(if ($pass1B) {'PASS'} else {'FAIL'}), $shotCage, $shotBurrow, $shotDropoff, $cCageHud) -ForegroundColor $(if ($pass1B) {'Green'} else {'Red'})

    # 1C: Client Alarm Progress % + Delayed Alarm Countdown (6s) + Tactical Peek During Countdown + Auto-Cut on Van Move + Seamless Takeover
    Write-Host "  [1C] Client Alarm Progress -> 6s Alarm Countdown -> Tactical Peek -> Auto-Cut Van -> Takeover..."
    $fromH = (Get-ResLines $QaDir 'host').Length
    Send-Qa $QaDir 'host' 'V121_ADD_ALARM_PROGRESS 4'
    $rProg = Wait-QaPattern $QaDir 'host' 'V121_ADD_ALARM_PROGRESS' 6 $fromH
    Start-Sleep -Milliseconds 900
    Send-Qa $QaDir 'client' 'EXEC dgex cam cage'
    Start-Sleep -Milliseconds 400
    $cProgHud = Get-HudText $QaDir 'client'
    Send-Qa $QaDir 'client' 'EXEC dgex waitstatus'
    Start-Sleep -Milliseconds 250
    $cProgSt = Get-LastWaitStatus $ClientLog

    # Trigger 6s alarm delay -> vanilla warns ~3s then fires MC_ExtermOnHisWay multicast!
    $fromH = (Get-ResLines $QaDir 'host').Length
    Send-Qa $QaDir 'host' 'V121_TRIGGER_ALARM_DELAY 6'
    $rTrig = Wait-QaPattern $QaDir 'host' 'V121_TRIGGER_ALARM_DELAY' 6 $fromH
    $cAlarmSt = ''
    for ($w = 0; $w -lt 14; $w++) {
        Start-Sleep -Milliseconds 600
        Send-Qa $QaDir 'client' 'EXEC dgex waitstatus'
        Start-Sleep -Milliseconds 200
        $cAlarmSt = Get-LastWaitStatus $ClientLog
        if ($cAlarmSt -match 'phase=alarm_delay') { break }
    }
    $cAlarmHud = Get-HudText $QaDir 'client'

    # During alarm_delay countdown, verify player can STILL peek burrow(3)!
    Send-Qa $QaDir 'client' 'EXEC dgex num 3'
    Start-Sleep -Milliseconds 450
    Send-Qa $QaDir 'client' 'EXEC dgex waitstatus'
    Start-Sleep -Milliseconds 250
    $cAlarmPeek = Get-LastWaitStatus $ClientLog
    $cAlarmPeekHud = Get-HudText $QaDir 'client'

    # Wait up to 18s for van to start moving (auto-cut to van) and complete seamless takeover!
    $sawAutoCut = $false
    $cPostTakeover = ''
    for ($w = 0; $w -lt 20; $w++) {
        Start-Sleep -Milliseconds 900
        if ((Count-LogMatches $ClientLog '货车已驶入车道，自动切至入场追焦') -ge 1) { $sawAutoCut = $true }
        Send-Qa $QaDir 'client' 'EXEC dgex waitstatus'
        Start-Sleep -Milliseconds 200
        $st = Get-LastWaitStatus $ClientLog
        if ($st -match 'active=false') {
            $cPostTakeover = $st
            break
        }
    }
    if ((Count-LogMatches $ClientLog '货车已驶入车道，自动切至入场追焦') -ge 1) { $sawAutoCut = $true }
    Start-Sleep -Milliseconds 1200
    $tookOver = ((Count-LogMatches $ClientLog 'clientReady 握手') -ge 1)
    $alarmHookLog = ((Count-LogMatches $ClientLog '\[PreviewCam\] 警报已触发') -ge 1)
    Send-Qa $QaDir 'host' 'EXEC dgex stop'
    Start-Sleep -Seconds 2
    $exitedClean = ((Count-LogMatches $ClientLog '已退出预览视角') -ge 1)

    $pass1C = ($cProgSt    -match 'vanOnWay=false.*phase=pre_alarm') -and
              ($cProgHud   -match '警戒 [1-9]\d*%') -and
              ($cAlarmSt   -match 'vanOnWay=true.*phase=alarm_delay') -and
              ($cAlarmHud  -match '警报已响') -and
              ($cAlarmPeek -match 'viewMode=burrow.*phase=alarm_delay') -and
              $alarmHookLog -and $sawAutoCut -and
              ($cPostTakeover -match 'active=false') -and $tookOver -and $exitedClean
    $results.Add([PSCustomObject]@{
        Case   = '1C_Client_AlarmRhythm_Countdown_AutoCut_Takeover'
        Status = $(if ($pass1C) {'PASS'} else {'FAIL'})
        Detail = "progHud=[$cProgHud] alarmSt=$(($cAlarmSt -match 'phase=alarm_delay')) alarmHud=[$cAlarmHud] peekBurrow=$(($cAlarmPeek -match 'viewMode=burrow')) hookLog=$alarmHookLog autoCut=$sawAutoCut tookOver=$tookOver exited=$exitedClean"
    })
    Write-Host ("    -> {0}: progHud=[{1}] alarmHud=[{2}] autoCut={3} tookOver={4}" -f $(if ($pass1C) {'PASS'} else {'FAIL'}), $cProgHud, $cAlarmHud, $sawAutoCut, $tookOver) -ForegroundColor $(if ($pass1C) {'Green'} else {'Red'})

    # 1D: Probe Health & VersionCheck
    $hErr = Count-LuaErrors $HostLog
    $cErr = Count-LuaErrors $ClientLog
    $dmpAfter = @(Get-ChildItem -Path $MirrorRoot -Recurse -Filter '*.dmp' -ErrorAction SilentlyContinue).Count
    $dmpDelta = $dmpAfter - $dmpBefore
    $verLine = (Select-String -Path $HostLog -Pattern '\[VersionCheck\]' -ErrorAction SilentlyContinue | Select-Object -Last 1).Line
    $verOk = ($verLine -match "proto=$Proto")
    $pass1D = ($hErr -eq 0 -and $cErr -eq 0 -and $dmpDelta -eq 0 -and $verOk)
    $results.Add([PSCustomObject]@{
        Case   = '1D_ProbeHealth_And_Version'
        Status = $(if ($pass1D) {'PASS'} else {'FAIL'})
        Detail = "HostLuaErr=$hErr ClientLuaErr=$cErr DMP=$dmpDelta verOk=$verOk ($verLine)"
    })
    Write-Host ("    -> [1D] {0}: HostLuaErr={1} ClientLuaErr={2} DMP={3} verOk={4}" -f $(if ($pass1D) {'PASS'} else {'FAIL'}), $hErr, $cErr, $dmpDelta, $verOk) -ForegroundColor $(if ($pass1D) {'Green'} else {'Red'})
} finally {
    if (Test-Path $HostLog)   { Copy-Item $HostLog   (Join-Path $SuiteDir 'probe_host_UE4SS.log')   -Force }
    if (Test-Path $ClientLog) { Copy-Item $ClientLog (Join-Path $SuiteDir 'probe_client_UE4SS.log') -Force }
    Stop-DualMirrorsOnly
    Clean-DualAutoQA
}

# Phase 2: Consecutive -NoGameSync Golden Smoke Regressions
Write-Host "`n[Phase 2] Running $SmokeRepeat x Consecutive -NoGameSync Golden Smoke..." -ForegroundColor Yellow
for ($r = 1; $r -le $SmokeRepeat; $r++) {
    Write-Host ("  [Smoke {0}/{1}] run_v1_golden_smoke.ps1 -NoGameSync ..." -f $r, $SmokeRepeat)
    $global:LASTEXITCODE = 0
    $smokeOut = & $GoldenPs1 -NoGameSync -MapName $MapName -RunLabel ("{0}_g{1}" -f $RunLabel, $r) 2>&1
    $smokeCode = if ($LASTEXITCODE) { $LASTEXITCODE } else { 0 }
    $smokePass = ($smokeCode -eq 0)
    $smokeSummary = ($smokeOut | Select-String -Pattern 'OVERALL|1A_LiveDualCore14|9Z_SteamDirUntouched' | Select-Object -Last 3) -join ' | '
    $results.Add([PSCustomObject]@{
        Case   = ("2_{0}_GoldenSmoke_NoGameSync" -f $r)
        Status = $(if ($smokePass) {'PASS'} else {'FAIL'})
        Detail = "exit=$smokeCode $smokeSummary"
    })
    Write-Host ("    -> Smoke {0}/{1}: {2} (exit={3})" -f $r, $SmokeRepeat, $(if ($smokePass) {'PASS'} else {'FAIL'}), $smokeCode) -ForegroundColor $(if ($smokePass) {'Green'} else {'Red'})
}

# Final Steam Directory Untouched Guard
$steamAfter = Get-SteamSnapshot
$steamUntouched = ($steamBefore -eq $steamAfter)
$results.Add([PSCustomObject]@{
    Case   = '9Z_SteamDirUntouched'
    Status = $(if ($steamUntouched) {'PASS'} else {'FAIL'})
    Detail = "beforeLen=$($steamBefore.Length) afterLen=$($steamAfter.Length) identical=$steamUntouched"
})

$allPass = ($results | Where-Object { $_.Status -ne 'PASS' }).Count -eq 0

$md = New-Object System.Collections.Generic.List[string]
$md.Add("# DGExterminatorPlay v$Version (proto=$Proto) T05 PreMatch Tactical Preview Verification Report")
$md.Add("")
$md.Add("- Timestamp: $ts")
$md.Add("- Map: $MapName | SmokeRepeat: $SmokeRepeat")
$md.Add("- Overall: **$(if ($allPass) {'PASS'} else {'FAIL'})**")
$md.Add("")
$md.Add("| Case | Status | Detail |")
$md.Add("| --- | --- | --- |")
foreach ($row in $results) {
    $d = ($row.Detail -replace '\|', '/')
    $md.Add("| $($row.Case) | **$($row.Status)** | $d |")
}
$reportPath = Join-Path $SuiteDir 'REPORT.md'
[System.IO.File]::WriteAllLines($reportPath, $md, $Utf8NoBom)

Write-Host "`n================ SUMMARY ($Version) ================" -ForegroundColor Cyan
$results | Format-Table -AutoSize | Out-String | Write-Host
Write-Host "Report: $reportPath" -ForegroundColor Cyan
Write-Host ("OVERALL: {0}" -f $(if ($allPass) {'PASS'} else {'FAIL'})) -ForegroundColor $(if ($allPass) {'Green'} else {'Red'})
if (-not $allPass) { exit 1 }
exit 0
