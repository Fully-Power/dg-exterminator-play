param(
    [string]$RunLabel = 'v135_wheel_and_kick'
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
New-Item -ItemType Directory -Path $SuiteDir -Force | Out-Null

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

function Parse-Pos([string]$Line) {
    if ($Line -and $Line -match 'pos=(-?\d+\.?\d*),(-?\d+\.?\d*),(-?\d+\.?\d*)') {
        return @{ X = [double]$Matches[1]; Y = [double]$Matches[2]; Z = [double]$Matches[3] }
    }
    return $null
}

function Dist2D($a, $b) {
    if (-not $a -or -not $b) { return -1.0 }
    return [Math]::Sqrt([Math]::Pow($a.X - $b.X, 2) + [Math]::Pow($a.Y - $b.Y, 2))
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
    $null = Start-Process -FilePath (Join-Path $hostBin 'RaccoonGame-Win64-Shipping.exe') -ArgumentList "-windowed -ResX=960 -ResY=540 -WinX=10 -WinY=10 -nosound -UserDir=`"$hostUser`"" -WorkingDirectory $hostBin -PassThru

    $env:DGEX_DUAL_ROLE = 'CLIENT'
    $env:DGEX_QA_SLOT = 'client'
    $null = Start-Process -FilePath (Join-Path $clientBin 'RaccoonGame-Win64-Shipping.exe') -ArgumentList "-windowed -ResX=960 -ResY=540 -WinX=980 -WinY=10 -nosound -UserDir=`"$clientUser`"" -WorkingDirectory $clientBin -PassThru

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
Write-Host "  DGExterminatorPlay v$Version (proto=$Proto) V-Click & H-Kick QA" -ForegroundColor Cyan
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

& $GuardPs1 -Action verify-only
if (-not $? -or ($LASTEXITCODE -and $LASTEXITCODE -ne 0)) { throw "verify-only failed!" }
& $GuardPs1 -Action sync-dualtest
if (-not $? -or ($LASTEXITCODE -and $LASTEXITCODE -ne 0)) { throw "sync-dualtest failed!" }
Add-Res '0_StaticAndSync' ($Version -eq '1.3.5' -and $Proto -eq 111) "ver=$Version proto=$Proto"

$dmpBefore = @(Get-ChildItem -Path $MirrorRoot -Recurse -Filter '*.dmp' -ErrorAction SilentlyContinue).Count
$HostLog   = Join-Path $MirrorRoot 'Host\RaccoonGame\Binaries\Win64\ue4ss\UE4SS.log'
$ClientLog = Join-Path $MirrorRoot 'Client\RaccoonGame\Binaries\Win64\ue4ss\UE4SS.log'

# 3 Independent Rounds: R1 Host Exterm vs Client Raccoon, R2 Client Exterm vs Host Raccoon, R3 Host Exterm vs Client Raccoon
$rounds = @(
    @{ Id = 'R1'; ExSlot = 'host';   RacSlot = 'client'; Desc = 'HostExterm_vs_ClientRaccoon' },
    @{ Id = 'R2'; ExSlot = 'client'; RacSlot = 'host';   Desc = 'ClientExterm_vs_HostRaccoon' },
    @{ Id = 'R3'; ExSlot = 'host';   RacSlot = 'client'; Desc = 'HostExterm_vs_ClientRaccoon' }
)

foreach ($rd in $rounds) {
    $rid = $rd.Id
    $exSlot = $rd.ExSlot
    $racSlot = $rd.RacSlot
    $exLog = if ($exSlot -eq 'host') { $HostLog } else { $ClientLog }
    $qaDir = Join-Path $SuiteDir ("ipc_{0}" -f $rid)
    Write-Host ("`n[{0}] {1} (Map_Farm_01)..." -f $rid, $rd.Desc) -ForegroundColor Yellow

    Stop-DualMirrorsOnly
    try {
        if (-not (Launch-DualPair 'Map_Farm_01' $qaDir)) { throw "Boot timeout in $rid" }
        Send-Qa $qaDir 'host' 'EXEC dgex setmode normal'
        Start-Sleep -Milliseconds 350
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

        # Move Exterm to open farmyard (-350, -2450, 215)
        $fromEx = (Get-ResLines $qaDir $exSlot).Length
        Send-Qa $qaDir $exSlot 'TELEPORT_LOCAL -350 -2450 215'
        $null = Wait-QaPattern $qaDir $exSlot 'TELEPORT_LOCAL' 8 $fromEx
        Start-Sleep -Milliseconds 500

        # 1. Test V Emote Wheel Left-Click (Slot 5 + Deadzone cancel, ZERO attack swing!)
        $atkBefore = Count-LogMatches $HostLog '\[AttackDiag\]|空挥'
        $emClickBefore = Count-LogMatches $exLog '\[EmoteWheel\] 原生 V 轮盘触发灭杀员动作 .*LeftClickWheel'
        $emDzBefore = Count-LogMatches $exLog '\[EmoteWheel\] 原生 V 轮盘左键点击死区'
        $hostEm5Before = Count-LogMatches $HostLog '\[Emote\] \[[1-8]\]'
        $fromEx = (Get-ResLines $qaDir $exSlot).Length
        Send-Qa $qaDir $exSlot 'V135_TEST_WHEEL_LEFTCLICK'
        $rSlot = Wait-QaPattern $qaDir $exSlot 'V135_WHEEL_CLICK_SLOT' 10 $fromEx
        $rDz   = Wait-QaPattern $qaDir $exSlot 'V135_WHEEL_CLICK_DEADZONE' 10 $fromEx
        Start-Sleep -Milliseconds 350
        $atkDelta = (Count-LogMatches $HostLog '\[AttackDiag\]|空挥') - $atkBefore
        $emClickDelta = (Count-LogMatches $exLog '\[EmoteWheel\] 原生 V 轮盘触发灭杀员动作 .*LeftClickWheel') - $emClickBefore
        $emDzDelta = (Count-LogMatches $exLog '\[EmoteWheel\] 原生 V 轮盘左键点击死区') - $emDzBefore
        $hostEmDelta = (Count-LogMatches $HostLog '\[Emote\] \[[1-8]\]') - $hostEm5Before
        $slotOk = ($rSlot -and $rSlot.Line -match 'open=false' -and $rSlot.Line -match 'moveLock=false' -and $rSlot.Line -match 'cursor=false')
        $dzOk   = ($rDz -and $rDz.Line -match 'open=false' -and $rDz.Line -match 'moveLock=false' -and $rDz.Line -match 'cursor=false')
        Add-Res "${rid}_1_VWheelLeftClick" ($slotOk -and $dzOk -and $emClickDelta -eq 1 -and $hostEmDelta -eq 1 -and $emDzDelta -eq 1 -and $atkDelta -eq 0) "slot=($($rSlot.Line)) dz=($($rDz.Line)) click=$emClickDelta hostEm=$hostEmDelta dzCancel=$emDzDelta atk=$atkDelta"

        # 2. Test H Kick REAL Owning-Client Displacement via OC_LaunchCharacter_Int!
        $fromH = (Get-ResLines $qaDir 'host').Length
        Send-Qa $qaDir 'host' 'V135_STAGE_KICK_PAIR'
        $null = Wait-QaPattern $qaDir 'host' 'V135_STAGE_KICK_PAIR' 8 $fromH
        Start-Sleep -Milliseconds 500

        $fromRac = (Get-ResLines $qaDir $racSlot).Length
        Send-Qa $qaDir $racSlot 'V135_MY_POS'
        $rPosBefore = Wait-QaPattern $qaDir $racSlot 'V135_MY_POS' 8 $fromRac
        $posA = Parse-Pos ($rPosBefore.Line)

        $kickRpcBefore = Count-LogMatches $HostLog '\[KickDiag\] 踢飞 .*via=OC_LaunchCharacter_Int'
        Send-Qa $qaDir $exSlot 'EXEC dgex kick'
        Start-Sleep -Milliseconds 120
        $fromRacMid = (Get-ResLines $qaDir $racSlot).Length
        Send-Qa $qaDir $racSlot 'V135_MY_POS'
        $rPosMid = Wait-QaPattern $qaDir $racSlot 'V135_MY_POS' 8 $fromRacMid
        Start-Sleep -Milliseconds 430

        $fromRac = (Get-ResLines $qaDir $racSlot).Length
        Send-Qa $qaDir $racSlot 'V135_MY_POS'
        $rPosAfter = Wait-QaPattern $qaDir $racSlot 'V135_MY_POS' 8 $fromRac
        $posB = Parse-Pos ($rPosAfter.Line)

        $kickRpcDelta = (Count-LogMatches $HostLog '\[KickDiag\] 踢飞 .*via=OC_LaunchCharacter_Int') - $kickRpcBefore
        $movedCm = Dist2D $posA $posB
        $dzPeak = if ($posA -and $posB) { [Math]::Abs($posB.Z - $posA.Z) } else { 0.0 }
        Add-Res "${rid}_2_HKickRealLaunch" ($kickRpcDelta -ge 1 -and $movedCm -ge 150.0) ("rpcDelta={0} moved2D={1:F0}cm dZ={2:F0}cm before=({3}) mid=({4}) after=({5})" -f $kickRpcDelta, $movedCm, $dzPeak, $rPosBefore.Line, $rPosMid.Line, $rPosAfter.Line)

        # 3. Zero Lua Errors
        $hErr = Count-LuaErrors $HostLog
        $cErr = Count-LuaErrors $ClientLog
        Copy-Item $HostLog (Join-Path $SuiteDir ("{0}_Host_UE4SS.log" -f $rid)) -Force
        Copy-Item $ClientLog (Join-Path $SuiteDir ("{0}_Client_UE4SS.log" -f $rid)) -Force
        Add-Res "${rid}_3_ZeroLuaErrors" ($hErr -eq 0 -and $cErr -eq 0) "hostErr=$hErr clientErr=$cErr"
    } finally {
        Stop-DualMirrorsOnly
    }
}

Clean-DualAutoQA
$dmpAfter = @(Get-ChildItem -Path $MirrorRoot -Recurse -Filter '*.dmp' -ErrorAction SilentlyContinue).Count
Add-Res 'Z1_ZeroCrashDumps' ($dmpAfter -eq $dmpBefore) "dmpBefore=$dmpBefore dmpAfter=$dmpAfter"
$steamAfter = Get-DirSnapshot (Join-Path $SteamModDir 'Scripts')
Add-Res 'Z2_SteamDirUntouched' ($steamBefore -eq $steamAfter) "unchanged=$($steamBefore -eq $steamAfter)"

$passCnt = @($results | Where-Object { $_.Status -eq 'PASS' }).Count
$failCnt = @($results | Where-Object { $_.Status -eq 'FAIL' }).Count
$verdict = if ($failCnt -eq 0) { 'ALL_PASS' } else { 'FAIL' }

$rep = New-Object System.Collections.Generic.List[string]
$rep.Add("# DGExterminatorPlay v$Version (proto=$Proto) V-Click & H-Kick Verification Report")
$rep.Add("")
$rep.Add("- Verdict: **$verdict** ($passCnt/$($results.Count) PASS, $failCnt FAIL)")
$rep.Add("")
$rep.Add("| Case | Status | Detail |")
$rep.Add("|---|---|---|")
foreach ($r in $results) { $rep.Add("| $($r.Case) | $($r.Status) | $($r.Detail) |") }
$repPath = Join-Path $SuiteDir 'REPORT.md'
[System.IO.File]::WriteAllLines($repPath, $rep, $Utf8NoBom)

Write-Host ("`nFINAL VERDICT: {0} ({1}/{2} PASS) | Report: {3}" -f $verdict, $passCnt, $results.Count, $repPath) -ForegroundColor $(if ($failCnt -eq 0) { 'Green' } else { 'Red' })
if ($failCnt -gt 0) { exit 1 }
exit 0
