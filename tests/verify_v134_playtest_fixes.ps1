param(
    [string]$RunLabel = 'v134_playtest_fixes'
)

Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
$ErrorActionPreference = 'Stop'

$TestsDir     = Split-Path -Parent $MyInvocation.MyCommand.Path
$Ws           = Split-Path -Parent $TestsDir
$SrcScripts   = Join-Path $Ws 'Scripts'
$QaSrc        = Join-Path $TestsDir 'DualAutoQA\Scripts\main.lua'
$GuardPs1     = Join-Path $TestsDir 'autopilot\autopilot_guard.ps1'
$MirrorRoot   = 'F:\DumpsterGangTools\DualTest'
$SteamGameDir = 'F:\Program Files (x86)\Steam\steamapps\common\Dumpster Gang'
$SteamModDir  = Join-Path $SteamGameDir 'RaccoonGame\Binaries\Win64\ue4ss\Mods\DGExterminatorPlay'
$Utf8NoBom    = New-Object System.Text.UTF8Encoding($false)

$cfgText = [System.IO.File]::ReadAllText((Join-Path $SrcScripts 'config.lua'), [System.Text.Encoding]::UTF8)
$Version = if ($cfgText -match 'version\s*=\s*"([^"]+)"') { $Matches[1] } else { 'unknown' }
$Proto   = if ($cfgText -match 'protocolVersion\s*=\s*(\d+)') { [int]$Matches[1] } else { 0 }

$ts = Get-Date -Format 'yyyyMMdd_HHmmss'
$SuiteDir = Join-Path $TestsDir ("evidence\v{0}\{1}_{2}" -f $Version, $RunLabel, $ts)
$ShotOut  = Join-Path $SuiteDir 'screenshots'
New-Item -ItemType Directory -Path $ShotOut -Force | Out-Null

function Get-DirSnapshot([string]$DirPath) {
    if (-not (Test-Path $DirPath)) { return 'MISSING' }
    $items = Get-ChildItem -Path $DirPath -Recurse -File -ErrorAction SilentlyContinue | Sort-Object FullName
    $parts = @()
    foreach ($it in $items) {
        $rel = $it.FullName.Substring($DirPath.Length).TrimStart('\')
        $h = (Get-FileHash -Path $it.FullName -Algorithm SHA256).Hash.Substring(0, 12)
        $parts += "${rel}:${h}"
    }
    return ("COUNT={0};{1}" -f $items.Count, ($parts -join ';'))
}

function Stop-DualMirrorsOnly {
    foreach ($p in (Get-Process -Name 'RaccoonGame-Win64-Shipping' -ErrorAction SilentlyContinue)) {
        $pp = $null; try { $pp = $p.Path } catch {}
        if ($pp -and $pp.StartsWith($MirrorRoot, [System.StringComparison]::OrdinalIgnoreCase)) {
            Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
        }
    }
    Start-Sleep -Milliseconds 600
}

function Test-RealSteamGameRunning {
    foreach ($p in (Get-Process -Name 'RaccoonGame-Win64-Shipping' -ErrorAction SilentlyContinue)) {
        $pp = $null; try { $pp = $p.Path } catch {}
        if ($pp -and $pp.StartsWith($SteamGameDir, [System.StringComparison]::OrdinalIgnoreCase)) { return $true }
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

function Send-Qa([string]$QaDir, [string]$Slot, [string]$Cmd) {
    $tmp = Join-Path $QaDir ("cmd_{0}_{1}.tmp" -f $Slot, ([Guid]::NewGuid().ToString('N').Substring(0,6)))
    $dst = Join-Path $QaDir ("cmd_{0}.txt" -f $Slot)
    [System.IO.File]::WriteAllText($tmp, ($Cmd + "`n"), $Utf8NoBom)
    if (Test-Path $dst) { Remove-Item $dst -Force -ErrorAction SilentlyContinue }
    [System.IO.File]::Move($tmp, $dst)
}

function Get-ResLines([string]$QaDir, [string]$Slot) {
    $f = Join-Path $QaDir ("res_{0}.txt" -f $Slot)
    if (-not (Test-Path $f)) { return ,@() }
    return ,([System.IO.File]::ReadAllLines($f, [System.Text.Encoding]::UTF8))
}

function Wait-QaPattern([string]$QaDir, [string]$Slot, [string]$Pattern, [int]$TimeoutSec = 12, [int]$FromLine = 0) {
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

function Save-LatestShot([string]$Role, [string]$DestName) {
    $shotDir = Join-Path $MirrorRoot "UserData\$Role\Saved\Screenshots\Windows"
    $latest = Get-ChildItem $shotDir -Filter '*.png' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($latest) {
        $dst = Join-Path $ShotOut $DestName
        Copy-Item $latest.FullName $dst -Force
        Remove-Item (Join-Path $shotDir '*.png') -Force -ErrorAction SilentlyContinue
        return $dst
    }
    return $null
}

function Count-LogMatches([string]$LogPath, [string]$Pattern) {
    if (-not (Test-Path $LogPath)) { return 0 }
    return @(Select-String -Path $LogPath -Pattern $Pattern -ErrorAction SilentlyContinue).Count
}

function Count-LuaErrors([string]$LogPath) {
    if (-not (Test-Path $LogPath)) { return 999 }
    return @(Select-String -Path $LogPath -Pattern 'Lua Error|attempt to |stack traceback:|syntax error' -ErrorAction SilentlyContinue).Count
}

function Launch-DualPair([string]$MapName, [string]$QaDir) {
    $readyFile = Join-Path $MirrorRoot 'host_ready.txt'
    $clientLog = Join-Path $MirrorRoot 'Client\RaccoonGame\Binaries\Win64\ue4ss\UE4SS.log'
    Remove-Item $readyFile -Force -ErrorAction SilentlyContinue
    New-Item -ItemType Directory -Path $QaDir -Force | Out-Null
    Remove-Item (Join-Path $QaDir '*') -Force -ErrorAction SilentlyContinue
    Stage-DualAutoQA

    $hostBin    = Join-Path $MirrorRoot 'Host\RaccoonGame\Binaries\Win64'
    $clientBin  = Join-Path $MirrorRoot 'Client\RaccoonGame\Binaries\Win64'
    $hostUser   = Join-Path $MirrorRoot 'UserData\Host'
    $clientUser = Join-Path $MirrorRoot 'UserData\Client'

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

    $sw = [Diagnostics.Stopwatch]::StartNew()
    while ($sw.Elapsed.TotalSeconds -lt 55) {
        if ((Test-Path $readyFile) -and (Test-Path $clientLog) -and (Select-String -Path $clientLog -Pattern 'client_SetPosition|客户端|已连接到' -Quiet -ErrorAction SilentlyContinue)) {
            Start-Sleep -Seconds 2
            return $true
        }
        Start-Sleep -Milliseconds 350
    }
    return $false
}

Write-Host "================================================================" -ForegroundColor Cyan
Write-Host "  DGExterminatorPlay v$Version (proto=$Proto) Playtest Fixes QA" -ForegroundColor Cyan
Write-Host "================================================================" -ForegroundColor Cyan

if (Test-RealSteamGameRunning) {
    throw "ABORT: Real Steam Dumpster Gang process is running!"
}

$steamBefore = Get-DirSnapshot (Join-Path $SteamModDir 'Scripts')
$results = New-Object System.Collections.Generic.List[object]

function Add-Res([string]$Case, [bool]$Pass, [string]$Detail) {
    $st = if ($Pass) { 'PASS' } else { 'FAIL' }
    $color = if ($Pass) { 'Green' } else { 'Red' }
    Write-Host ("  [{0}] {1} :: {2}" -f $st, $Case, $Detail) -ForegroundColor $color
    $results.Add([PSCustomObject]@{ Case = $Case; Status = $st; Detail = $Detail })
}

# Step 0: Verify-Only + Config Checks + Sync-DualTest
Write-Host "`n[Step 0] Static Verify-Only + DualTest Mirror Sync..." -ForegroundColor Yellow
$global:LASTEXITCODE = 0
& $GuardPs1 -Action verify-only
if (-not $? -or ($LASTEXITCODE -and $LASTEXITCODE -ne 0)) { throw "verify-only failed!" }
$global:LASTEXITCODE = 0
& $GuardPs1 -Action sync-dualtest
if (-not $? -or ($LASTEXITCODE -and $LASTEXITCODE -ne 0)) { throw "sync-dualtest failed!" }
$hasCTrap = ($cfgText -match 'placeTrap\s*=\s*"C"')
Add-Res '0_StaticAndConfig' ($Version -eq '1.3.4' -and $Proto -eq 111 -and $hasCTrap) "ver=$Version proto=$Proto placeTrapC=$hasCTrap"

$dmpBefore = @(Get-ChildItem -Path $MirrorRoot -Recurse -Filter '*.dmp' -ErrorAction SilentlyContinue).Count
$HostLog   = Join-Path $MirrorRoot 'Host\RaccoonGame\Binaries\Win64\ue4ss\UE4SS.log'
$ClientLog = Join-Path $MirrorRoot 'Client\RaccoonGame\Binaries\Win64\ue4ss\UE4SS.log'

# ==============================================================================
# Phase 1: 3 Independent Verification Rounds on Map_Farm_01 (R1 Client, R2 Host, R3 Client)
# ==============================================================================
$rounds = @(
    @{ Id = 'R1'; Role = 'client'; RoleTitle = 'Client'; Other = 'host';   OtherTitle = 'Host' },
    @{ Id = 'R2'; Role = 'host';   RoleTitle = 'Host';   Other = 'client'; OtherTitle = 'Client' },
    @{ Id = 'R3'; Role = 'client'; RoleTitle = 'Client'; Other = 'host';   OtherTitle = 'Host' }
)

foreach ($rd in $rounds) {
    $rid = $rd.Id
    $exSlot = $rd.Role
    $exTitle = $rd.RoleTitle
    $racSlot = $rd.Other
    $exLog = if ($exSlot -eq 'host') { $HostLog } else { $ClientLog }
    $qaDir = Join-Path $SuiteDir ("ipc_{0}" -f $rid)
    Write-Host ("`n[Phase 1 - {0}] Fresh DualTest on Map_Farm_01 ({1} Exterminator)..." -f $rid, $exTitle) -ForegroundColor Yellow

    Stop-DualMirrorsOnly
    try {
        $bootOk = Launch-DualPair 'Map_Farm_01' $qaDir
        if (-not $bootOk) { throw "Boot timeout in $rid" }

        Send-Qa $qaDir 'host' 'EXEC dgex setmode normal'
        Start-Sleep -Milliseconds 400
        $fromH = (Get-ResLines $qaDir 'host').Length
        Send-Qa $qaDir 'host' 'SPAWN_RACCOONS'
        $null = Wait-QaPattern $qaDir 'host' 'SPAWN_RACCOONS=' 10 $fromH
        $fromH = (Get-ResLines $qaDir 'host').Length
        Send-Qa $qaDir 'host' 'LOAD_MISSION_AND_ARRIVE'
        $null = Wait-QaPattern $qaDir 'host' 'MISSION_ARRIVE' 10 $fromH
        Start-Sleep -Seconds 2

        Send-Qa $qaDir 'host' 'EXEC dgex list'
        Start-Sleep -Milliseconds 300
        if ($exSlot -eq 'client') {
            Send-Qa $qaDir 'host' 'EXEC dgex next'
            Start-Sleep -Milliseconds 300
        }
        Send-Qa $qaDir 'host' 'EXEC dgex toggle'
        Start-Sleep -Seconds 3

        # Move Exterminator away from burrow to open farmyard (-350, -2450, 215) so AntiCamp doesn't interfere with trap test
        $fromEx = (Get-ResLines $qaDir $exSlot).Length
        Send-Qa $qaDir $exSlot 'TELEPORT_LOCAL -350 -2450 215'
        $null = Wait-QaPattern $qaDir $exSlot 'TELEPORT_LOCAL' 8 $fromEx
        Start-Sleep -Milliseconds 400

        # 1. VersionCheck / proto=111 handshake
        $protoOk = ((Count-LogMatches $HostLog 'proto=111|1\.3\.4') -gt 0) -and ((Count-LogMatches $ClientLog '1\.3\.4') -gt 0)
        $mismatch = (Count-LogMatches $HostLog '版本不一致')
        Add-Res "${rid}_1_Proto111" ($protoOk -and $mismatch -eq 0) "host+client v1.3.4 proto=111 mismatch=$mismatch"

        # 2. Suppress UI_LastPlayerLeft_C on Exterminator (and NOT on normal raccoon!)
        $fromEx = (Get-ResLines $qaDir $exSlot).Length
        Send-Qa $qaDir $exSlot 'V134_TEST_LAST_RACCOON_ALERT'
        $rLastEx = Wait-QaPattern $qaDir $exSlot 'V134_LAST_RACCOON' 8 $fromEx
        $exVis0 = ($rLastEx -and $rLastEx.Line -match 'vis=0')
        $exLogHit = ((Count-LogMatches $exLog '\[Stealth\]\[LastRaccoonAlert\]') -gt 0)

        $fromRac = (Get-ResLines $qaDir $racSlot).Length
        Send-Qa $qaDir $racSlot 'V134_TEST_LAST_RACCOON_ALERT'
        $rLastRac = Wait-QaPattern $qaDir $racSlot 'V134_LAST_RACCOON' 8 $fromRac
        $racVisPos = ($rLastRac -and $rLastRac.Line -match 'vis=[1-9]')
        Send-Qa $qaDir $racSlot 'V134_CLEAR_LAST_RACCOON_ALERT'
        Start-Sleep -Milliseconds 200
        Add-Res "${rid}_2_LastRaccoonAlert" ($exVis0 -and $exLogHit -and $racVisPos) "ex=($($rLastEx.Line)) logHit=$exLogHit rac=($($rLastRac.Line))"

        # 3. Standalone Cyan Trail Arc (vivid cyan, persists >800ms, expires cleanly, Shot ShowUI)
        $shotDirEx = Join-Path $MirrorRoot "UserData\$exTitle\Saved\Screenshots\Windows"
        if (Test-Path $shotDirEx) { Remove-Item (Join-Path $shotDirEx '*.png') -Force -ErrorAction SilentlyContinue }
        if ($exSlot -eq 'client') {
            $fromH = (Get-ResLines $qaDir 'host').Length
            Send-Qa $qaDir 'host' 'V134_TRIGGER_CYAN_TRAIL'
            $null = Wait-QaPattern $qaDir 'host' 'V134_TRIGGER_CYAN_TRAIL' 8 $fromH
        } else {
            # Real HuntFeel sound -> warmTrail -> emitTrailPulse -> Tier 4 Cyan Arc on Host Exterminator
            $fromH = (Get-ResLines $qaDir 'host').Length
            Send-Qa $qaDir 'host' 'V120_STAGE_SOUND 850'
            $null = Wait-QaPattern $qaDir 'host' 'V120_STAGE_SOUND' 10 $fromH
            Start-Sleep -Milliseconds 600
        }
        Start-Sleep -Milliseconds 350
        $fromEx = (Get-ResLines $qaDir $exSlot).Length
        Send-Qa $qaDir $exSlot 'V134_CHECK_ARCS'
        $rArc1 = Wait-QaPattern $qaDir $exSlot 'V134_ARCS' 8 $fromEx
        Send-Qa $qaDir $exSlot 'V134_SHOT_UI'
        Start-Sleep -Milliseconds 500
        $fromEx = (Get-ResLines $qaDir $exSlot).Length
        Send-Qa $qaDir $exSlot 'V134_CHECK_ARCS'
        $rArc2 = Wait-QaPattern $qaDir $exSlot 'V134_ARCS' 8 $fromEx
        $cyanShot = Save-LatestShot $exTitle ("{0}_{1}_cyan_arc.png" -f $rid, $exSlot)
        # Wait for 2.8s duration to expire and verify 0 leaked widgets
        Start-Sleep -Seconds 3
        $fromEx = (Get-ResLines $qaDir $exSlot).Length
        Send-Qa $qaDir $exSlot 'V134_CHECK_ARCS'
        $rArcAfter = Wait-QaPattern $qaDir $exSlot 'V134_ARCS' 8 $fromEx
        $arcVisOk = ($rArc1 -and $rArc1.Line -match 'vis=[1-9]' -and $rArc1.Line -match 'col=0\.0[0-9],0\.9[0-9],1\.00')
        $arcPersOk = ($rArc2 -and $rArc2.Line -match 'vis=[1-9]')
        $arcCleanOk = ($rArcAfter -and $rArcAfter.Line -match 'inVp=0')
        Add-Res "${rid}_3_CyanTrailArc" ($arcVisOk -and $arcPersOk -and $arcCleanOk) "t1=($($rArc1.Line)) t2=($($rArc2.Line)) end=($($rArcAfter.Line)) shot=$(Split-Path -Leaf $cyanShot)"

        # 4. Flashlight-off Quiet Footsteps + Pickup Bend-Down Animation + Flashlight stays OFF
        Send-Qa $qaDir $exSlot 'EXEC dgex light'
        Start-Sleep -Milliseconds 700
        $fromEx = (Get-ResLines $qaDir $exSlot).Length
        Send-Qa $qaDir $exSlot 'V134_CHECK_FOOTSTEPS_AND_FLASH'
        $rFootOff = Wait-QaPattern $qaDir $exSlot 'V134_FOOTSTEPS' 8 $fromEx
        $footOffOk = ($rFootOff -and $rFootOff.Line -match 'ninja=true' -and $rFootOff.Line -match 'shake=0\.00' -and $rFootOff.Line -match 'tickOpt=4' -and $rFootOff.Line -match 'flVis=false')

        $fromH = (Get-ResLines $qaDir 'host').Length
        Send-Qa $qaDir 'host' 'PLACE_NEAR_ITEM'
        $null = Wait-QaPattern $qaDir 'host' 'PLACE_NEAR_ITEM' 10 $fromH
        Start-Sleep -Milliseconds 400
        $pickBefore = Count-LogMatches $HostLog '\[PickupAnim\] ok=true'
        Send-Qa $qaDir $exSlot 'EXEC dgex pickup'
        Start-Sleep -Milliseconds 600
        $pickAfter = Count-LogMatches $HostLog '\[PickupAnim\] ok=true'
        $fromEx = (Get-ResLines $qaDir $exSlot).Length
        Send-Qa $qaDir $exSlot 'V134_CHECK_FOOTSTEPS_AND_FLASH'
        $rAfterPick = Wait-QaPattern $qaDir $exSlot 'V134_FOOTSTEPS' 8 $fromEx
        $flStillOff = ($rAfterPick -and $rAfterPick.Line -match 'flVis=false')

        # Turn flashlight back ON and verify ninjaSocks=false & shake restored
        Send-Qa $qaDir $exSlot 'EXEC dgex light'
        Start-Sleep -Milliseconds 700
        $fromEx = (Get-ResLines $qaDir $exSlot).Length
        Send-Qa $qaDir $exSlot 'V134_CHECK_FOOTSTEPS_AND_FLASH'
        $rFootOn = Wait-QaPattern $qaDir $exSlot 'V134_FOOTSTEPS' 8 $fromEx
        $footOnOk = ($rFootOn -and $rFootOn.Line -match 'ninja=false' -and $rFootOn.Line -match 'shake=1\.00' -and $rFootOn.Line -match 'flVis=true')
        Add-Res "${rid}_4_StealthFootstepAndPickupAnim" ($footOffOk -and ($pickAfter -gt $pickBefore) -and $flStillOff -and $footOnOk) "off=($($rFootOff.Line)) pickAnimDelta=$($pickAfter - $pickBefore) afterPickFlOff=$flStillOff on=($($rFootOn.Line))"

        # 5. Native V Emote Wheel (8 slots incl. empty 4-8, release + click, Shot ShowUI) + C Trap
        if (Test-Path $shotDirEx) { Remove-Item (Join-Path $shotDirEx '*.png') -Force -ErrorAction SilentlyContinue }
        $emLogBefore = Count-LogMatches $exLog '\[EmoteWheel\] 原生 V 轮盘触发灭杀员动作'
        $hostEmBefore = Count-LogMatches $HostLog '\[Emote\] \[[4-8]\]'
        $fromEx = (Get-ResLines $qaDir $exSlot).Length
        Send-Qa $qaDir $exSlot 'V134_TEST_EMOTE_WHEEL'
        $rWheelOpen = Wait-QaPattern $qaDir $exSlot 'V134_EMOTE_WHEEL_OPEN' 10 $fromEx
        $rWheelRel  = Wait-QaPattern $qaDir $exSlot 'V134_EMOTE_WHEEL_RELEASE' 10 $fromEx
        $rWheelClk  = Wait-QaPattern $qaDir $exSlot 'V134_EMOTE_WHEEL_CLICK' 10 $fromEx
        Start-Sleep -Milliseconds 400
        $wheelShot = Save-LatestShot $exTitle ("{0}_{1}_emote_wheel.png" -f $rid, $exSlot)
        $emLogDelta = (Count-LogMatches $exLog '\[EmoteWheel\] 原生 V 轮盘触发灭杀员动作') - $emLogBefore
        $hostEmDelta = (Count-LogMatches $HostLog '\[Emote\] \[[4-8]\]') - $hostEmBefore
        $wheelSlotsOk = ($rWheelOpen -and $rWheelOpen.Line -match 'slots=8' -and $rWheelOpen.Line -match 'imgHid=8' -and $rWheelOpen.Line -match 'ids=8' -and $rWheelOpen.Line -match '庆祝' -and $rWheelOpen.Line -match '左右搜寻')
        $wheelRelOk = ($rWheelRel -and $rWheelRel.Line -match 'open=false' -and $rWheelRel.Line -match 'moveLock=false' -and $rWheelRel.Line -match 'racEmote=false' -and $rWheelRel.Line -match 'cursor=false')
        $wheelClkOk = ($rWheelClk -and $rWheelClk.Line -match 'open=false' -and $rWheelClk.Line -match 'moveLock=false' -and $rWheelClk.Line -match 'cursor=false')
        Add-Res "${rid}_5_NativeVEmoteWheel" ($wheelSlotsOk -and $wheelRelOk -and $wheelClkOk -and $emLogDelta -eq 2 -and $hostEmDelta -eq 2) "open=($($rWheelOpen.Line)) rel=($($rWheelRel.Line)) clk=($($rWheelClk.Line)) localTrig=$emLogDelta hostExec=$hostEmDelta shot=$(Split-Path -Leaf $wheelShot)"

        # 6. Trap placement (rebound to C) + Wheel-open Detach cleanup
        $trapLogBefore = Count-LogMatches $HostLog '\[Tactical\]\[TrapPlaced\]'
        Send-Qa $qaDir $exSlot 'EXEC dgex trap'
        Start-Sleep -Milliseconds 800
        $trapDelta = (Count-LogMatches $HostLog '\[Tactical\]\[TrapPlaced\]') - $trapLogBefore

        # Open wheel then immediately detach to verify Review Fix A/B (cursor/moveLock/tickOpt cleanly restored)
        Send-Qa $qaDir $exSlot 'V134_TEST_WHEEL_DETACH_CLEANUP'
        Start-Sleep -Milliseconds 250
        Send-Qa $qaDir 'host' 'EXEC dgex stop'
        Start-Sleep -Seconds 1
        $fromEx = (Get-ResLines $qaDir $exSlot).Length
        Send-Qa $qaDir $exSlot 'V134_CHECK_CLEAN_STATE'
        $rClean = Wait-QaPattern $qaDir $exSlot 'V134_CLEAN_STATE' 8 $fromEx
        $cleanOk = ($rClean -and $rClean.Line -match 'open=false' -and $rClean.Line -match 'moveLock=false' -and $rClean.Line -match 'cursor=false' -and $rClean.Line -notmatch 'tickOpt=4')
        Add-Res "${rid}_6_TrapAndDetachCleanup" ($trapDelta -ge 1 -and $cleanOk) "trapPlacedDelta=$trapDelta clean=($($rClean.Line))"

        # 7. Zero Lua Errors for this round
        $hErr = Count-LuaErrors $HostLog
        $cErr = Count-LuaErrors $ClientLog
        Copy-Item $HostLog (Join-Path $SuiteDir ("{0}_Host_UE4SS.log" -f $rid)) -Force
        Copy-Item $ClientLog (Join-Path $SuiteDir ("{0}_Client_UE4SS.log" -f $rid)) -Force
        Add-Res "${rid}_7_ZeroLuaErrors" ($hErr -eq 0 -and $cErr -eq 0) "hostErr=$hErr clientErr=$cErr"
    } finally {
        Stop-DualMirrorsOnly
    }
}

# ==============================================================================
# Phase 2: Lobby Boss Map Direct Shortcut E2E (Map_Lobby -> Hideout_02 & Hideout_1B, Zero Save Pollution)
# ==============================================================================
Write-Host "`n[Phase 2] Lobby Boss Map Direct Shortcut E2E (Map_Lobby -> Hideout_02 & Hideout_1B)..." -ForegroundColor Yellow
function Get-ProgressionSaveSnapshot([string]$DirPath) {
    if (-not (Test-Path $DirPath)) { return 'MISSING' }
    $progPattern = '^(MissionProgress|Milestones|LobbyTags|CosmeticsData|MissionStatsData|TutorialProgress|XP).*\.sav$'
    $items = Get-ChildItem -Path $DirPath -Recurse -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -match $progPattern } | Sort-Object FullName
    $parts = @()
    foreach ($it in $items) {
        $rel = $it.FullName.Substring($DirPath.Length).TrimStart('\')
        $h = (Get-FileHash -Path $it.FullName -Algorithm SHA256).Hash.Substring(0, 12)
        $parts += "${rel}:${h}"
    }
    return ("COUNT={0};{1}" -f $items.Count, ($parts -join ';'))
}

$saveDirHost   = Join-Path $MirrorRoot 'UserData\Host\Saved\SaveGames'
$saveDirClient = Join-Path $MirrorRoot 'UserData\Client\Saved\SaveGames'
$saveBeforeH   = Get-ProgressionSaveSnapshot $saveDirHost
$saveBeforeC   = Get-ProgressionSaveSnapshot $saveDirClient

$bossRuns = @(
    @{ Id = 'B1'; Cmd = 'EXEC dgex bossmap 1'; TargetMap = 'Map_Hideout_02'; ExpectJoe = $false; ExpectDyn = $false; Shot = 'boss_hideout02_from_lobby.png' },
    @{ Id = 'B2'; Cmd = 'EXEC dgex bossmap 2'; TargetMap = 'Map_Hideout_1B'; ExpectJoe = $true;  ExpectDyn = $true;  Shot = 'boss_hideout1b_from_lobby.png' }
)

foreach ($br in $bossRuns) {
    $bid = $br.Id
    $qaDir = Join-Path $SuiteDir ("ipc_{0}" -f $bid)
    Stop-DualMirrorsOnly
    try {
        $bootOk = Launch-DualPair 'Map_Lobby' $qaDir
        if (-not $bootOk) { throw "Lobby boot timeout in $bid" }
        Start-Sleep -Seconds 2

        # Trigger Lobby Boss Shortcut as Host (same path as Lobby 0 menu -> 4 / 5)
        $fromH = (Get-ResLines $qaDir 'host').Length
        Send-Qa $qaDir 'host' $br.Cmd
        $null = Wait-QaPattern $qaDir 'host' 'EXEC\[dgex bossmap' 10 $fromH
        Start-Sleep -Seconds 3
        # Wait for SeamlessTravel onto target Boss map for BOTH Host and Client
        $arrivedH = $false; $arrivedC = $false
        $swTr = [Diagnostics.Stopwatch]::StartNew()
        while ($swTr.Elapsed.TotalSeconds -lt 40) {
            $fromH = (Get-ResLines $qaDir 'host').Length
            Send-Qa $qaDir 'host' 'STATUS'
            $rH = Wait-QaPattern $qaDir 'host' 'STATUS World=' 4 $fromH
            if ($rH -and $rH.Line -match $br.TargetMap) { $arrivedH = $true }
            $fromC = (Get-ResLines $qaDir 'client').Length
            Send-Qa $qaDir 'client' 'STATUS'
            $rC = Wait-QaPattern $qaDir 'client' 'STATUS World=' 4 $fromC
            if ($rC -and $rC.Line -match $br.TargetMap) { $arrivedC = $true }
            if ($arrivedH -and $arrivedC) { break }
            Start-Sleep -Milliseconds 800
        }
        # Allow post-travel LoadMapMission init (travelguard 4.5s cooldown + init)
        Start-Sleep -Seconds 7
        $fromH = (Get-ResLines $qaDir 'host').Length
        Send-Qa $qaDir 'host' 'V134_BOSS_MISSION_CHECK'
        $rBoss = Wait-QaPattern $qaDir 'host' 'V134_BOSS_CHECK' 10 $fromH
        Send-Qa $qaDir 'host' 'V134_SHOT_UI'
        Start-Sleep -Milliseconds 600
        $bShot = Save-LatestShot 'Host' $br.Shot

        $initLog = (Count-LogMatches $HostLog '\[LobbyBoss\] 进图自动加载任务完成.*ok=true')
        $exOk = ($rBoss -and $rBoss.Line -match 'ex=[1-9]')
        $joeOk = if ($br.ExpectJoe) { ($rBoss -and $rBoss.Line -match 'joe=[1-9]') } else { $true }
        $dynOk = if ($br.ExpectDyn) { ($rBoss -and $rBoss.Line -match 'dyn=true') } else { $true }
        $hErr = Count-LuaErrors $HostLog
        $cErr = Count-LuaErrors $ClientLog
        Copy-Item $HostLog (Join-Path $SuiteDir ("{0}_Host_UE4SS.log" -f $bid)) -Force
        Copy-Item $ClientLog (Join-Path $SuiteDir ("{0}_Client_UE4SS.log" -f $bid)) -Force

        $allB = ($arrivedH -and $arrivedC -and $initLog -gt 0 -and $exOk -and $joeOk -and $dynOk -and $hErr -eq 0 -and $cErr -eq 0)
        Add-Res "${bid}_LobbyTo_$($br.TargetMap)" $allB "arrH=$arrivedH arrC=$arrivedC initLog=$initLog boss=($($rBoss.Line)) errH=$hErr errC=$cErr shot=$(Split-Path -Leaf $bShot)"
    } finally {
        Stop-DualMirrorsOnly
    }
}

$saveAfterH = Get-ProgressionSaveSnapshot $saveDirHost
$saveAfterC = Get-ProgressionSaveSnapshot $saveDirClient
Add-Res 'B3_ZeroProgressionSavePollution' ($saveBeforeH -eq $saveAfterH -and $saveBeforeC -eq $saveAfterC) "hostProgSame=$($saveBeforeH -eq $saveAfterH) clientProgSame=$($saveBeforeC -eq $saveAfterC)"

Clean-DualAutoQA

$dmpAfter = @(Get-ChildItem -Path $MirrorRoot -Recurse -Filter '*.dmp' -ErrorAction SilentlyContinue).Count
Add-Res 'Z1_ZeroCrashDumps' ($dmpAfter -eq $dmpBefore) "dmpBefore=$dmpBefore dmpAfter=$dmpAfter"

$steamAfter = Get-DirSnapshot (Join-Path $SteamModDir 'Scripts')
Add-Res 'Z2_SteamDirUntouched' ($steamBefore -eq $steamAfter) "unchanged=$($steamBefore -eq $steamAfter)"

# Write Markdown summary
$passCnt = @($results | Where-Object { $_.Status -eq 'PASS' }).Count
$failCnt = @($results | Where-Object { $_.Status -eq 'FAIL' }).Count
$verdict = if ($failCnt -eq 0) { 'ALL_PASS' } else { 'FAIL' }

$rep = New-Object System.Collections.Generic.List[string]
$rep.Add("# DGExterminatorPlay v$Version (proto=$Proto) Playtest Fixes Verification Report")
$rep.Add("")
$rep.Add("- Verdict: **$verdict** ($passCnt/$($results.Count) PASS, $failCnt FAIL)")
$rep.Add("- EvidenceDir: ``$SuiteDir``")
$rep.Add("")
$rep.Add("| Case | Status | Detail |")
$rep.Add("|---|---|---|")
foreach ($r in $results) {
    $rep.Add("| $($r.Case) | $($r.Status) | $($r.Detail) |")
}
$repPath = Join-Path $SuiteDir 'REPORT.md'
[System.IO.File]::WriteAllLines($repPath, $rep, $Utf8NoBom)

Write-Host "`n================================================================" -ForegroundColor Cyan
Write-Host ("  FINAL VERDICT: {0} ({1}/{2} PASS) | Report: {3}" -f $verdict, $passCnt, $results.Count, $repPath) -ForegroundColor $(if ($failCnt -eq 0) { 'Green' } else { 'Red' })
Write-Host "================================================================" -ForegroundColor Cyan

if ($failCnt -gt 0) { exit 1 }
exit 0
