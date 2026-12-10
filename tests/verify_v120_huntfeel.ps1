param(
    [string]$MapName = 'Map_Farm_01',
    [int]$SmokeRepeat = 3,
    [string]$RunLabel = 'v120_huntfeel'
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
Write-Host "  DGExterminatorPlay v$Version (proto=$Proto) T04 HuntFeel Verification" -ForegroundColor Cyan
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

# Phase 1: Dedicated T04 HuntFeel Live Probe (Host + Client)
Write-Host "`n[Phase 1] Live DualTest T04 HuntFeel Probe ($MapName)..." -ForegroundColor Yellow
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

    # 1A: Host as Exterminator -> Hiding Exemption -> Clear-LOS Spotlight + Voice(spot) + Particle(!) + HighResShot
    Write-Host "  [1A] Host Exterminator: Hiding exemption -> Spotlight cone + voice + ! particle..."
    Send-Qa $QaDir 'host' 'EXEC dgex list'
    Start-Sleep -Milliseconds 600
    Send-Qa $QaDir 'host' 'EXEC dgex toggle'
    Start-Sleep -Seconds 2

    $fromC = (Get-ResLines $QaDir 'client').Length
    Send-Qa $QaDir 'client' 'V120_MOVE_SELF 600 731 95'
    $null = Wait-QaPattern $QaDir 'client' 'V120_MOVE_SELF' 8 $fromC
    $fromH = (Get-ResLines $QaDir 'host').Length
    Send-Qa $QaDir 'host' 'V120_STAGE_SPOTLIGHT_HIDE'
    $null = Wait-QaPattern $QaDir 'host' 'V120_STAGE_SPOTLIGHT_HIDE' 8 $fromH
    Start-Sleep -Milliseconds 900
    $spotWhileHiding = Count-LogMatches $HostLog '\[HuntFeel\]\[Spotlight\]'

    $fromC = (Get-ResLines $QaDir 'client').Length
    Send-Qa $QaDir 'client' 'V120_MOVE_SELF 600 731 95'
    $null = Wait-QaPattern $QaDir 'client' 'V120_MOVE_SELF' 8 $fromC
    $fromH = (Get-ResLines $QaDir 'host').Length
    Send-Qa $QaDir 'host' 'V120_STAGE_SPOTLIGHT'
    $rSpot = Wait-QaPattern $QaDir 'host' 'V120_STAGE_SPOTLIGHT' 8 $fromH
    Start-Sleep -Milliseconds 1300

    Send-Qa $QaDir 'host' 'SHOT'
    Start-Sleep -Milliseconds 1200

    $spotCnt   = Count-LogMatches $HostLog '\[HuntFeel\]\[Spotlight\]'
    $vSpotCnt  = Count-LogMatches $HostLog '\[HuntFeel\]\[Voice\] key=spot ok=true'
    $pExclCnt  = Count-LogMatches $HostLog '\[HuntFeel\]\[Particle\] type=exclamation ok=true'
    $warn1A    = Count-LogMatches $HostLog '\[HuntFeel\]\[WARN\]'
    $pass1A    = ($spotWhileHiding -eq 0 -and $spotCnt -ge 1 -and $vSpotCnt -ge 1 -and $pExclCnt -ge 1 -and $warn1A -eq 0)
    $results.Add([PSCustomObject]@{ Case = '1A_Spotlight_HideExempt_Voice_Particle'; Status = $(if ($pass1A) {'PASS'} else {'FAIL'}); Detail = "hideSpot=$spotWhileHiding spot=$spotCnt voiceSpot=$vSpotCnt excl=$pExclCnt warn=$warn1A" })
    Write-Host ("    -> {0}: hideSpot={1} spot={2} voiceSpot={3} excl={4} warn={5}" -f $(if ($pass1A) {'PASS'} else {'FAIL'}), $spotWhileHiding, $spotCnt, $vSpotCnt, $pExclCnt, $warn1A) -ForegroundColor $(if ($pass1A) {'Green'} else {'Red'})

    # 1B: Flashlight OFF Stealth Acoustic Boost (maxDist=1450, blur=160) + Silent Voice -> Flashlight ON Normal + Hmm/?
    Write-Host "  [1B] Flashlight OFF stealth listening + voice silence -> ON hmm/?..."
    Send-Qa $QaDir 'host' 'EXEC dgex light'
    Start-Sleep -Milliseconds 900

    $fromH = (Get-ResLines $QaDir 'host').Length
    Send-Qa $QaDir 'host' 'V120_STAGE_RUSTLE 1250'
    $null = Wait-QaPattern $QaDir 'host' 'V120_STAGE_RUSTLE' 8 $fromH
    Start-Sleep -Milliseconds 600

    $fromH = (Get-ResLines $QaDir 'host').Length
    Send-Qa $QaDir 'host' 'V120_STAGE_SOUND 850'
    $null = Wait-QaPattern $QaDir 'host' 'V120_STAGE_SOUND' 8 $fromH
    Start-Sleep -Milliseconds 800

    $stealthOnCnt  = Count-LogMatches $HostLog '\[HuntFeel\]\[Stealth\] flashlightHidden=true acousticBoost=true voiceSilent=true'
    $t3StealthCnt  = Count-LogMatches $HostLog '\[Alerts\]\[T3\].*stealth=true maxDist=1450'
    $t2StealthCnt  = Count-LogMatches $HostLog '\[Alerts\]\[T2\].*stealth=true blur=160'
    $sndSampleCnt  = Count-LogMatches $HostLog '\[HuntFeel\]\[TrailSample\] src=sound'
    $hmmWhileOff   = Count-LogMatches $HostLog '\[HuntFeel\]\[Voice\] key=hmm ok=true'

    # Now turn flashlight back ON, wait >3.6s for Tier-3 alert cooldown, trigger rustle at 600cm -> expect hmm + ?
    Send-Qa $QaDir 'host' 'EXEC dgex light'
    Start-Sleep -Milliseconds 3800
    $fromH = (Get-ResLines $QaDir 'host').Length
    Send-Qa $QaDir 'host' 'V120_STAGE_RUSTLE 600'
    $null = Wait-QaPattern $QaDir 'host' 'V120_STAGE_RUSTLE' 8 $fromH
    Start-Sleep -Milliseconds 800

    $stealthOffCnt = Count-LogMatches $HostLog '\[HuntFeel\]\[Stealth\] flashlightHidden=false acousticBoost=false voiceSilent=false'
    $t3NormalCnt   = Count-LogMatches $HostLog '\[Alerts\]\[T3\].*stealth=false maxDist=1050'
    $vHmmCnt       = Count-LogMatches $HostLog '\[HuntFeel\]\[Voice\] key=hmm ok=true'
    $pQuestCnt     = Count-LogMatches $HostLog '\[HuntFeel\]\[Particle\] type=question ok=true'

    $pass1B = ($stealthOnCnt -ge 1 -and $t3StealthCnt -ge 1 -and $t2StealthCnt -ge 1 -and $sndSampleCnt -ge 1 `
        -and $hmmWhileOff -eq 0 -and $stealthOffCnt -ge 1 -and $t3NormalCnt -ge 1 -and $vHmmCnt -ge 1 -and $pQuestCnt -ge 1)
    $results.Add([PSCustomObject]@{ Case = '1B_StealthAcoustic_And_Hmm'; Status = $(if ($pass1B) {'PASS'} else {'FAIL'}); Detail = "stealthOn=$stealthOnCnt t3S=$t3StealthCnt t2S=$t2StealthCnt sndSample=$sndSampleCnt hmmOff=$hmmWhileOff stealthOff=$stealthOffCnt t3N=$t3NormalCnt hmmOn=$vHmmCnt quest=$pQuestCnt" })
    Write-Host ("    -> {0}: stealthOn={1} t3S={2} t2S={3} sndSample={4} hmmOff={5} t3N={6} hmmOn={7} quest={8}" -f $(if ($pass1B) {'PASS'} else {'FAIL'}), $stealthOnCnt, $t3StealthCnt, $t2StealthCnt, $sndSampleCnt, $hmmWhileOff, $t3NormalCnt, $vHmmCnt, $pQuestCnt) -ForegroundColor $(if ($pass1B) {'Green'} else {'Red'})

    # 1C: Rage Break Voice + Grab Voice + Jail Complete Voice
    Write-Host "  [1C] Rage break voice + grab voice + instant jail voice..."
    $fromH = (Get-ResLines $QaDir 'host').Length
    Send-Qa $QaDir 'host' 'INJECT_FACE_LATCH'
    $null = Wait-QaPattern $QaDir 'host' 'FACE_LATCH' 8 $fromH
    Start-Sleep -Milliseconds 400
    Send-Qa $QaDir 'host' 'EXEC dgex rage'
    Start-Sleep -Milliseconds 1000

    $fromH = (Get-ResLines $QaDir 'host').Length
    Send-Qa $QaDir 'host' 'V120_STAGE_CARRY'
    $null = Wait-QaPattern $QaDir 'host' 'V120_STAGE_CARRY' 8 $fromH
    Start-Sleep -Milliseconds 900

    $fromH = (Get-ResLines $QaDir 'host').Length
    Send-Qa $QaDir 'host' 'V120_MOVE_TO_CAGE'
    $null = Wait-QaPattern $QaDir 'host' 'V120_MOVE_TO_CAGE' 8 $fromH
    Start-Sleep -Milliseconds 1200

    $vRageCnt = Count-LogMatches $HostLog '\[HuntFeel\]\[Voice\] key=rage ok=true'
    $vGrabCnt = Count-LogMatches $HostLog '\[HuntFeel\]\[Voice\] key=grab ok=true'
    $vJailCnt = Count-LogMatches $HostLog '\[HuntFeel\]\[Voice\] key=jail ok=true'
    $pass1C   = ($vRageCnt -ge 1 -and $vGrabCnt -ge 1 -and $vJailCnt -ge 1)
    $results.Add([PSCustomObject]@{ Case = '1C_Rage_Grab_Jail_Voices'; Status = $(if ($pass1C) {'PASS'} else {'FAIL'}); Detail = "rage=$vRageCnt grab=$vGrabCnt jail=$vJailCnt" })
    Write-Host ("    -> {0}: rage={1} grab={2} jail={3}" -f $(if ($pass1C) {'PASS'} else {'FAIL'}), $vRageCnt, $vGrabCnt, $vJailCnt) -ForegroundColor $(if ($pass1C) {'Green'} else {'Red'})

    # 1D: Switch to Client as Exterminator -> Sprint Trail Sample -> Cyan Unicast Pulse on Client + Status + HighResShot
    Write-Host "  [1D] Client Exterminator: Sprint trail sample -> cyan unicast pulse (LocalT4) + dgex huntfeel..."
    # Release enemy from cage first via retry or just free raccoon? Retry is clean & also tests reset()!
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

    # Toggle flashlight on Client (verifies client tactical notify + host stealth sync) then turn back ON
    Send-Qa $QaDir 'client' 'EXEC dgex light'
    Start-Sleep -Milliseconds 900
    Send-Qa $QaDir 'client' 'EXEC dgex light'
    Start-Sleep -Milliseconds 900

    # Stage sprint trail on Host (enemy raccoon is Host's pawn) -> Host samples sprint -> emits T4 unicast -> Client renders LocalT4!
    $fromH = (Get-ResLines $QaDir 'host').Length
    Send-Qa $QaDir 'host' 'V120_STAGE_SPRINT_TRAIL'
    $null = Wait-QaPattern $QaDir 'host' 'V120_STAGE_SPRINT_TRAIL' 8 $fromH
    Start-Sleep -Milliseconds 1800

    Send-Qa $QaDir 'host' 'EXEC dgex huntfeel'
    Start-Sleep -Milliseconds 600

    Send-Qa $QaDir 'client' 'SHOT'
    Start-Sleep -Milliseconds 1200

    $sprintSampleCnt = Count-LogMatches $HostLog '\[HuntFeel\]\[TrailSample\] src=sprint'
    $trailPulseCnt   = Count-LogMatches $HostLog '\[HuntFeel\]\[TrailPulse\]'
    $hostT4RemoteCnt = Count-LogMatches $HostLog '\[Alerts\]\[T4\].*local=false'
    $clientT4Cnt     = Count-LogMatches $ClientLog '\[Alerts\]\[LocalT4\].*localHost=false'
    $statusCnt       = Count-LogMatches $HostLog '\[HuntFeel\]\[Status\]'
    $warnAll         = Count-LogMatches $HostLog '\[HuntFeel\]\[WARN\]'

    $pass1D = ($sprintSampleCnt -ge 1 -and $trailPulseCnt -ge 1 -and $hostT4RemoteCnt -ge 1 -and $clientT4Cnt -ge 1 -and $statusCnt -ge 1 -and $warnAll -eq 0)
    $results.Add([PSCustomObject]@{ Case = '1D_Client_SprintTrail_CyanUnicast'; Status = $(if ($pass1D) {'PASS'} else {'FAIL'}); Detail = "sprint=$sprintSampleCnt pulse=$trailPulseCnt hT4Remote=$hostT4RemoteCnt cLocalT4=$clientT4Cnt status=$statusCnt warn=$warnAll" })
    Write-Host ("    -> {0}: sprint={1} pulse={2} hT4Remote={3} cLocalT4={4} status={5} warn={6}" -f $(if ($pass1D) {'PASS'} else {'FAIL'}), $sprintSampleCnt, $trailPulseCnt, $hostT4RemoteCnt, $clientT4Cnt, $statusCnt, $warnAll) -ForegroundColor $(if ($pass1D) {'Green'} else {'Red'})

    # Copy screenshots & logs before killing processes
    $hShotDir = Join-Path $MirrorRoot 'UserData\Host\Saved\Screenshots\Windows'
    $cShotDir = Join-Path $MirrorRoot 'UserData\Client\Saved\Screenshots\Windows'
    $hShot = Get-ChildItem -Path $hShotDir -Filter '*.png' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
    $cShot = Get-ChildItem -Path $cShotDir -Filter '*.png' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
    $hShotSaved = $false; $cShotSaved = $false
    if ($hShot) { Copy-Item $hShot.FullName (Join-Path $SuiteDir 'shot_v120_host_spotlight.png') -Force; $hShotSaved = $true }
    if ($cShot) { Copy-Item $cShot.FullName (Join-Path $SuiteDir 'shot_v120_client_huntfeel.png') -Force; $cShotSaved = $true }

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
[void]$rep.Add("# DGExterminatorPlay v$Version (proto=$Proto) T04 HuntFeel Verification Report")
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
Write-Host "  T04 v$Version VERIFICATION FINISHED: Overall=$(if ($allPass) {'PASS'} else {'FAIL'})" -ForegroundColor $(if ($allPass) {'Green'} else {'Red'})
Write-Host "  Report: $repPath" -ForegroundColor Cyan
Write-Host "================================================================" -ForegroundColor $(if ($allPass) {'Green'} else {'Red'})

if (-not $allPass) { exit 1 }
exit 0
