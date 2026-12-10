param(
    [string]$MapName = 'Map_Farm_01',
    [int]$SmokeRepeat = 3,
    [string]$RunLabel = 'v122_tactical'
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

function Parse-TrapCountLine {
    param([string]$Line)
    $res = @{ Active = -1; Total = -1; X = $null; Y = $null; Z = $null }
    if (-not $Line) { return $res }
    if ($Line -match 'active=(\d+)\s+total=(\d+)\s+first=([^\s]+)') {
        $res.Active = [int]$Matches[1]
        $res.Total  = [int]$Matches[2]
        if ($Matches[3] -match '^(-?\d+),(-?\d+),(-?\d+)$') {
            $res.X = [double]$Matches[1]
            $res.Y = [double]$Matches[2]
            $res.Z = [double]$Matches[3]
        }
    }
    return $res
}

Write-Host "================================================================" -ForegroundColor Cyan
Write-Host "  DGExterminatorPlay v$Version (proto=$Proto) T06 Tactical Verification" -ForegroundColor Cyan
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

# Phase 1: Dedicated T06 Field Mousetrap Live Probe (Host + Client)
Write-Host "`n[Phase 1] Live DualTest T06 Field Mousetrap Probe ($MapName)..." -ForegroundColor Yellow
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
$hShotSaved = $false
$cShotSaved = $false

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
    Send-Qa $QaDir 'host' 'LOAD_MISSION_AND_ARRIVE'
    Start-Sleep -Seconds 5

    # 1A: Host Exterminator -> Anti-camp reject near cage (0 cd) -> Open yard place -> Host+Client replicate -> Cooldown reject -> Shot
    Write-Host "  [1A] Host Exterminator: Cage anti-camp reject (0 cd) -> Place mousetrap -> Replicate -> Cooldown reject..."
    Send-Qa $QaDir 'host' 'EXEC dgex list'
    Start-Sleep -Milliseconds 600
    Send-Qa $QaDir 'host' 'EXEC dgex toggle'
    Start-Sleep -Seconds 2

    # Move enemy raccoon safely aside so it does not interfere yet
    $fromC = (Get-ResLines $QaDir 'client').Length
    Send-Qa $QaDir 'client' 'V120_MOVE_SELF 600 731 95'
    $null = Wait-QaPattern $QaDir 'client' 'V120_MOVE_SELF' 8 $fromC

    $fromH = (Get-ResLines $QaDir 'host').Length
    Send-Qa $QaDir 'host' 'BRING_NEAR_CAGE 160'
    $null = Wait-QaPattern $QaDir 'host' 'BRING_CAGE' 8 $fromH
    Start-Sleep -Milliseconds 400
    Send-Qa $QaDir 'host' 'EXEC dgex trap'
    Start-Sleep -Milliseconds 700
    Send-Qa $QaDir 'host' 'EXEC dgex tactical'
    Start-Sleep -Milliseconds 400

    $nearRejCnt = Count-LogMatches $HostLog '\[Tactical\]\[TrapReject\].*reason=near_anchor'
    $zeroCdOk   = (Count-LogMatches $HostLog '\[Tactical\]\[Status\].*active=0/3.*rejected=1.*cdRem=0\.0s') -ge 1

    # Record baseline vanilla mousetrap counts on Host & Client before placing any player traps
    $fromH = (Get-ResLines $QaDir 'host').Length
    Send-Qa $QaDir 'host' 'V122_COUNT_TRAPS'
    $rBaseH = Wait-QaPattern $QaDir 'host' 'V122_COUNT_TRAPS' 8 $fromH
    $baseH = (Parse-TrapCountLine ($rBaseH.Line)).Active

    $fromC = (Get-ResLines $QaDir 'client').Length
    Send-Qa $QaDir 'client' 'V122_COUNT_TRAPS'
    $rBaseC = Wait-QaPattern $QaDir 'client' 'V122_COUNT_TRAPS' 8 $fromC
    $baseC = (Parse-TrapCountLine ($rBaseC.Line)).Active

    # Move immediately to flat open yard and place trap #1 (proves near_anchor consumed 0 cooldown!)
    $fromH = (Get-ResLines $QaDir 'host').Length
    Send-Qa $QaDir 'host' 'V122_MOVE_OPEN_SPOT -350 -2450 215 0'
    $null = Wait-QaPattern $QaDir 'host' 'V122_MOVE_OPEN_SPOT' 8 $fromH
    Start-Sleep -Milliseconds 500
    Send-Qa $QaDir 'host' 'EXEC dgex trap'
    $trap1At = [Diagnostics.Stopwatch]::StartNew()
    Start-Sleep -Milliseconds 1100

    $fromH = (Get-ResLines $QaDir 'host').Length
    Send-Qa $QaDir 'host' 'V122_COUNT_TRAPS'
    $rTrapH = Wait-QaPattern $QaDir 'host' 'V122_COUNT_TRAPS' 8 $fromH
    $tH1 = Parse-TrapCountLine ($rTrapH.Line)

    $fromC = (Get-ResLines $QaDir 'client').Length
    Send-Qa $QaDir 'client' 'V122_COUNT_TRAPS'
    $rTrapC = Wait-QaPattern $QaDir 'client' 'V122_COUNT_TRAPS' 8 $fromC
    $tC1 = Parse-TrapCountLine ($rTrapC.Line)

    # Parse exact coordinates of the newly player-placed trap from Host log
    $placedMatch = Select-String -Path $HostLog -Pattern '\[Tactical\]\[TrapPlaced\].*pos=\((-?\d+),(-?\d+),(-?\d+)\)' -ErrorAction SilentlyContinue | Select-Object -Last 1
    $pTrapX = $null; $pTrapY = $null; $pTrapZ = $null
    if ($placedMatch -and $placedMatch.Line -match 'pos=\((-?\d+),(-?\d+),(-?\d+)\)') {
        $pTrapX = [double]$Matches[1]
        $pTrapY = [double]$Matches[2]
        $pTrapZ = [double]$Matches[3]
    }

    # Capture screenshot showing freshly placed mousetrap right in front of Exterminator
    Send-Qa $QaDir 'host' 'SHOT'
    Start-Sleep -Milliseconds 1200

    # Immediate second press -> cooldown reject
    Send-Qa $QaDir 'host' 'EXEC dgex trap'
    Start-Sleep -Milliseconds 600

    $placed1Cnt = Count-LogMatches $HostLog '\[Tactical\]\[TrapPlaced\].*active=1/3.*montage=true vfx=true'
    $cdRejCnt   = Count-LogMatches $HostLog '\[Tactical\]\[TrapReject\].*reason=cooldown'
    $pass1A = ($nearRejCnt -ge 1 -and $zeroCdOk -and $placed1Cnt -ge 1 -and $tH1.Active -eq ($baseH + 1) -and $tC1.Active -eq ($baseC + 1) -and $cdRejCnt -ge 1)
    $results.Add([PSCustomObject]@{ Case = '1A_Host_AntiCamp_Place_Replicate_Cooldown'; Status = $(if ($pass1A) {'PASS'} else {'FAIL'}); Detail = "nearRej=$nearRejCnt zeroCd=$zeroCdOk placed=$placed1Cnt hAct=$($tH1.Active)/base$baseH cAct=$($tC1.Active)/base$baseC cdRej=$cdRejCnt" })
    Write-Host ("    -> {0}: nearRej={1} zeroCd={2} placed={3} hAct={4}(base {5}) cAct={6}(base {7}) cdRej={8}" -f $(if ($pass1A) {'PASS'} else {'FAIL'}), $nearRejCnt, $zeroCdOk, $placed1Cnt, $tH1.Active, $baseH, $tC1.Active, $baseC, $cdRejCnt) -ForegroundColor $(if ($pass1A) {'Green'} else {'Red'})

    # 1B: Enemy Raccoon steps on Host-placed mousetrap -> native knockout + [Tactical][TrapTriggered] + [Alerts][T2]
    Write-Host "  [1B] Enemy Raccoon steps on player-placed mousetrap ($pTrapX,$pTrapY,$pTrapZ) -> Knockout + TrapTriggered + Alerts T2..."
    $t2Before = Count-LogMatches $HostLog '\[Alerts\]\[T2\]'
    $trigBefore = Count-LogMatches $HostLog '\[Tactical\]\[TrapTriggered\]'
    $ragObserved = $false
    if ($null -ne $pTrapX) {
        $stepZ = [math]::Round($pTrapZ + 26.0)
        $fromC = (Get-ResLines $QaDir 'client').Length
        Send-Qa $QaDir 'client' ("V120_MOVE_SELF {0} {1} {2}" -f [math]::Round($pTrapX), [math]::Round($pTrapY), $stepZ)
        $null = Wait-QaPattern $QaDir 'client' 'V120_MOVE_SELF' 8 $fromC
        Start-Sleep -Milliseconds 900
        $fromH = (Get-ResLines $QaDir 'host').Length
        Send-Qa $QaDir 'host' 'V122_ENEMY_STATE'
        $rEn = Wait-QaPattern $QaDir 'host' 'V122_ENEMY_STATE' 8 $fromH
        if ($rEn -and $rEn.Line -match 'rag=true') { $ragObserved = $true }
        Start-Sleep -Milliseconds 600
    }
    $fromH = (Get-ResLines $QaDir 'host').Length
    Send-Qa $QaDir 'host' 'V122_COUNT_TRAPS'
    $rTrapAfter = Wait-QaPattern $QaDir 'host' 'V122_COUNT_TRAPS' 8 $fromH
    $tAfterTrig = Parse-TrapCountLine ($rTrapAfter.Line)

    $trigDelta = (Count-LogMatches $HostLog '\[Tactical\]\[TrapTriggered\]') - $trigBefore
    $t2Delta   = (Count-LogMatches $HostLog '\[Alerts\]\[T2\]') - $t2Before
    $pass1B = ($ragObserved -and $trigDelta -ge 1 -and $t2Delta -ge 1 -and $tAfterTrig.Active -eq $baseH)
    $results.Add([PSCustomObject]@{ Case = '1B_Raccoon_Trigger_Knockout_And_AlertT2'; Status = $(if ($pass1B) {'PASS'} else {'FAIL'}); Detail = "rag=$ragObserved trigDelta=$trigDelta t2Delta=$t2Delta activeAfter=$($tAfterTrig.Active)/base$baseH" })
    Write-Host ("    -> {0}: rag={1} trigDelta={2} t2Delta={3} activeAfter={4}(base {5})" -f $(if ($pass1B) {'PASS'} else {'FAIL'}), $ragObserved, $trigDelta, $t2Delta, $tAfterTrig.Active, $baseH) -ForegroundColor $(if ($pass1B) {'Green'} else {'Red'})

    # Move Client pawn out of farmyard again for 1C
    $fromC = (Get-ResLines $QaDir 'client').Length
    Send-Qa $QaDir 'client' 'V120_MOVE_SELF 600 731 95'
    $null = Wait-QaPattern $QaDir 'client' 'V120_MOVE_SELF' 8 $fromC

    # 1C: Natural 18s cooldown expiry -> Place #2 -> Spacing reject (0 cd) -> Immediate Place #3 -> Cap #4 FIFO recycle
    Write-Host "  [1C] Real cooldown expiry -> Spacing reject (0 cd) -> Cap 3/3 -> 4th trap FIFO recycle..."
    $remWaitMs = [math]::Max(1500, [int](18800 - $trap1At.ElapsedMilliseconds))
    Write-Host "    Waiting $([math]::Round($remWaitMs/1000.0,1))s for natural 18s cooldown..."
    Start-Sleep -Milliseconds $remWaitMs

    # Place trap A at (-350, -2450)
    $fromH = (Get-ResLines $QaDir 'host').Length
    Send-Qa $QaDir 'host' 'V122_MOVE_OPEN_SPOT -350 -2450 215 0'
    $null = Wait-QaPattern $QaDir 'host' 'V122_MOVE_OPEN_SPOT' 8 $fromH
    Start-Sleep -Milliseconds 350
    Send-Qa $QaDir 'host' 'EXEC dgex trap'
    $trapAAt = [Diagnostics.Stopwatch]::StartNew()
    Start-Sleep -Milliseconds 800

    # Wait for cooldown, then try placing at exact same spot -> expect reason=too_close & 0 cooldown!
    $w2 = [math]::Max(1500, [int](18800 - $trapAAt.ElapsedMilliseconds))
    Start-Sleep -Milliseconds $w2
    Send-Qa $QaDir 'host' 'EXEC dgex trap'
    Start-Sleep -Milliseconds 600
    $spaceRejCnt = Count-LogMatches $HostLog '\[Tactical\]\[TrapReject\].*reason=too_close'

    # Immediately step 260cm aside and place trap B WITHOUT waiting -> proves too_close consumed 0 cooldown!
    $fromH = (Get-ResLines $QaDir 'host').Length
    Send-Qa $QaDir 'host' 'V122_MOVE_OPEN_SPOT -350 -2190 215 0'
    $null = Wait-QaPattern $QaDir 'host' 'V122_MOVE_OPEN_SPOT' 8 $fromH
    Start-Sleep -Milliseconds 350
    Send-Qa $QaDir 'host' 'EXEC dgex trap'
    $trapBAt = [Diagnostics.Stopwatch]::StartNew()
    Start-Sleep -Milliseconds 800
    $active2Cnt = Count-LogMatches $HostLog '\[Tactical\]\[TrapPlaced\].*active=2/3'

    # Wait cooldown, place trap C -> active=3/3
    $w3 = [math]::Max(1500, [int](18800 - $trapBAt.ElapsedMilliseconds))
    Start-Sleep -Milliseconds $w3
    $fromH = (Get-ResLines $QaDir 'host').Length
    Send-Qa $QaDir 'host' 'V122_MOVE_OPEN_SPOT -350 -1930 215 0'
    $null = Wait-QaPattern $QaDir 'host' 'V122_MOVE_OPEN_SPOT' 8 $fromH
    Start-Sleep -Milliseconds 350
    Send-Qa $QaDir 'host' 'EXEC dgex trap'
    $trapCAt = [Diagnostics.Stopwatch]::StartNew()
    Start-Sleep -Milliseconds 800
    $active3Cnt = Count-LogMatches $HostLog '\[Tactical\]\[TrapPlaced\].*active=3/3.*recycled=false'

    # Wait cooldown, place trap D -> FIFO recycle oldest -> active=3/3, recycled=true
    $w4 = [math]::Max(1500, [int](18800 - $trapCAt.ElapsedMilliseconds))
    Start-Sleep -Milliseconds $w4
    $fromH = (Get-ResLines $QaDir 'host').Length
    Send-Qa $QaDir 'host' 'V122_MOVE_OPEN_SPOT -350 -1670 215 0'
    $null = Wait-QaPattern $QaDir 'host' 'V122_MOVE_OPEN_SPOT' 8 $fromH
    Start-Sleep -Milliseconds 350
    Send-Qa $QaDir 'host' 'EXEC dgex trap'
    Start-Sleep -Milliseconds 900

    $recycleCnt = Count-LogMatches $HostLog '\[Tactical\]\[TrapRecycle\]'
    $placedRecCnt = Count-LogMatches $HostLog '\[Tactical\]\[TrapPlaced\].*active=3/3.*recycled=true'
    $fromH = (Get-ResLines $QaDir 'host').Length
    Send-Qa $QaDir 'host' 'V122_COUNT_TRAPS'
    $rTrapCap = Wait-QaPattern $QaDir 'host' 'V122_COUNT_TRAPS' 8 $fromH
    $tCap = Parse-TrapCountLine ($rTrapCap.Line)

    $pass1C = ($spaceRejCnt -ge 1 -and $active2Cnt -ge 1 -and $active3Cnt -ge 1 -and $recycleCnt -ge 1 -and $placedRecCnt -ge 1 -and $tCap.Active -eq ($baseH + 3))
    $results.Add([PSCustomObject]@{ Case = '1C_SpacingZeroCd_Cap3_And_FifoRecycle'; Status = $(if ($pass1C) {'PASS'} else {'FAIL'}); Detail = "spaceRej=$spaceRejCnt act2=$active2Cnt act3=$active3Cnt recycle=$recycleCnt placedRec=$placedRecCnt liveAct=$($tCap.Active)/base$baseH" })
    Write-Host ("    -> {0}: spaceRej={1} act2={2} act3={3} recycle={4} placedRec={5} liveAct={6}(base {7})" -f $(if ($pass1C) {'PASS'} else {'FAIL'}), $spaceRejCnt, $active2Cnt, $active3Cnt, $recycleCnt, $placedRecCnt, $tCap.Active, $baseH) -ForegroundColor $(if ($pass1C) {'Green'} else {'Red'})

    # 1D: Retry Mission (proves tactical.reset()) -> Client Exterminator -> Local precheck near cage (0 cd) -> Open yard remote placeTrap -> Replicate + Shot
    Write-Host "  [1D] Retry + Client Exterminator: Local precheck near cage (0 cd) -> Remote placeTrap -> Replicate + Shot..."
    Send-Qa $QaDir 'host' 'EXEC dgex stop'
    Start-Sleep -Milliseconds 800
    Send-Qa $QaDir 'host' 'RETRY_MISSION'
    Start-Sleep -Seconds 6

    Send-Qa $QaDir 'host' 'EXEC dgex setmode normal'
    Start-Sleep -Milliseconds 600
    Send-Qa $QaDir 'host' 'SPAWN_RACCOONS'
    Start-Sleep -Seconds 3
    Send-Qa $QaDir 'host' 'LOAD_MISSION_AND_ARRIVE'
    Start-Sleep -Seconds 5

    Send-Qa $QaDir 'host' 'EXEC dgex list'
    Start-Sleep -Milliseconds 600
    Send-Qa $QaDir 'host' 'EXEC dgex next'
    Start-Sleep -Milliseconds 600
    Send-Qa $QaDir 'host' 'EXEC dgex toggle'
    Start-Sleep -Seconds 3

    $placedBeforeClient = Count-LogMatches $HostLog '\[Tactical\]\[TrapPlaced\]'
    $cSendBefore = Count-LogMatches $ClientLog '\[ClientSkill\] 发送 placeTrap'

    # Move Client Exterminator near cage -> expect local precheck reject & NO packet sent & 0 cd
    $fromC = (Get-ResLines $QaDir 'client').Length
    Send-Qa $QaDir 'client' 'BRING_NEAR_CAGE 160'
    $null = Wait-QaPattern $QaDir 'client' 'BRING_CAGE' 8 $fromC
    Start-Sleep -Milliseconds 500
    Send-Qa $QaDir 'client' 'EXEC dgex trap'
    Start-Sleep -Milliseconds 600
    $cSendAfterCage = Count-LogMatches $ClientLog '\[ClientSkill\] 发送 placeTrap'

    # Immediately move Client Exterminator to open farmyard and place trap (proves 0 false cooldown on Client!)
    $fromC = (Get-ResLines $QaDir 'client').Length
    Send-Qa $QaDir 'client' 'V122_MOVE_OPEN_SPOT -350 -2450 215 0'
    $null = Wait-QaPattern $QaDir 'client' 'V122_MOVE_OPEN_SPOT' 8 $fromC
    Start-Sleep -Milliseconds 600
    Send-Qa $QaDir 'client' 'EXEC dgex trap'
    Start-Sleep -Milliseconds 1300

    $fromC = (Get-ResLines $QaDir 'client').Length
    Send-Qa $QaDir 'client' 'V122_COUNT_TRAPS'
    $rClientTrap = Wait-QaPattern $QaDir 'client' 'V122_COUNT_TRAPS' 8 $fromC
    $tC2 = Parse-TrapCountLine ($rClientTrap.Line)

    Send-Qa $QaDir 'host' 'EXEC dgex tactical'
    Start-Sleep -Milliseconds 500
    Send-Qa $QaDir 'client' 'SHOT'
    Start-Sleep -Milliseconds 1200

    $cSendDelta   = (Count-LogMatches $ClientLog '\[ClientSkill\] 发送 placeTrap') - $cSendBefore
    $cNoSpamAtCage = ($cSendAfterCage -eq $cSendBefore)
    $hPlacedDelta = (Count-LogMatches $HostLog '\[Tactical\]\[TrapPlaced\]') - $placedBeforeClient
    $statusCnt    = Count-LogMatches $HostLog '\[Tactical\]\[Status\]'

    $pass1D = ($cNoSpamAtCage -and $cSendDelta -ge 1 -and $hPlacedDelta -ge 1 -and $tC2.Active -ge 1 -and $statusCnt -ge 2)
    $results.Add([PSCustomObject]@{ Case = '1D_Client_ZeroFalseCd_RemotePlace_Shot'; Status = $(if ($pass1D) {'PASS'} else {'FAIL'}); Detail = "cNoSpamCage=$cNoSpamAtCage cSend=$cSendDelta hPlaced=$hPlacedDelta cLiveAct=$($tC2.Active) status=$statusCnt" })
    Write-Host ("    -> {0}: cNoSpamCage={1} cSend={2} hPlaced={3} cLiveAct={4} status={5}" -f $(if ($pass1D) {'PASS'} else {'FAIL'}), $cNoSpamAtCage, $cSendDelta, $hPlacedDelta, $tC2.Active, $statusCnt) -ForegroundColor $(if ($pass1D) {'Green'} else {'Red'})

    # Copy screenshots
    $hShotDir = Join-Path $MirrorRoot 'UserData\Host\Saved\Screenshots\Windows'
    $cShotDir = Join-Path $MirrorRoot 'UserData\Client\Saved\Screenshots\Windows'
    $hShot = Get-ChildItem -Path $hShotDir -Filter '*.png' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
    $cShot = Get-ChildItem -Path $cShotDir -Filter '*.png' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($hShot) { Copy-Item $hShot.FullName (Join-Path $SuiteDir 'shot_v122_host_trap.png') -Force; $hShotSaved = $true }
    if ($cShot) { Copy-Item $cShot.FullName (Join-Path $SuiteDir 'shot_v122_client_trap.png') -Force; $cShotSaved = $true }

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
$healthPass = ($hErr -eq 0 -and $cErr -eq 0 -and ($dmpAfter - $dmpBefore) -eq 0 -and $verOk -and $hShotSaved -and $cShotSaved)
$results.Add([PSCustomObject]@{ Case = '1E_ProbeHealth_Version_Shots'; Status = $(if ($healthPass) {'PASS'} else {'FAIL'}); Detail = "HostLuaErr=$hErr ClientLuaErr=$cErr DMP=$($dmpAfter - $dmpBefore) verOk=$verOk hShot=$hShotSaved cShot=$cShotSaved" })
Write-Host ("  [1E] {0}: HostLuaErr={1} ClientLuaErr={2} DMP={3} verOk={4} hShot={5} cShot={6}" -f $(if ($healthPass) {'PASS'} else {'FAIL'}), $hErr, $cErr, ($dmpAfter - $dmpBefore), $verOk, $hShotSaved, $cShotSaved) -ForegroundColor $(if ($healthPass) {'Green'} else {'Red'})

# Phase 2: 3x Consecutive -NoGameSync Golden Smoke
Write-Host "`n[Phase 2] Running ${SmokeRepeat}x Consecutive -NoGameSync Golden Smoke..." -ForegroundColor Yellow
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
    $results.Add([PSCustomObject]@{ Case = "2_${r}_GoldenSmoke"; Status = $(if ($smokeExit -eq 0) {'PASS'} else {'FAIL'}); Detail = "exit=$smokeExit label=$lbl" })
}

# Final Steam Dir Untouched Check
$steamAfter = Get-SteamSnapshot
$steamOk = ($steamBefore -eq $steamAfter)
$results.Add([PSCustomObject]@{ Case = '9Z_SteamDirUntouched'; Status = $(if ($steamOk) {'PASS'} else {'FAIL'}); Detail = $(if ($steamOk) {'Steam snapshot identical before/after'} else {"CHANGED! before=$steamBefore after=$steamAfter"}) })

$allPass = (@($results | Where-Object { $_.Status -ne 'PASS' }).Count -eq 0)

$repPath = Join-Path $SuiteDir 'REPORT.md'
$rep = New-Object System.Collections.Generic.List[string]
[void]$rep.Add("# DGExterminatorPlay v$Version (proto=$Proto) T06 Tactical Verification Report")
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
Write-Host "  T06 v$Version VERIFICATION FINISHED: Overall=$(if ($allPass) {'PASS'} else {'FAIL'})" -ForegroundColor $(if ($allPass) {'Green'} else {'Red'})
Write-Host "  Report: $repPath" -ForegroundColor Cyan
Write-Host "================================================================" -ForegroundColor $(if ($allPass) {'Green'} else {'Red'})

if (-not $allPass) { exit 1 }
exit 0
