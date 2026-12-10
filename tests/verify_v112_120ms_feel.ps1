param(
    [int]$GoldenRepeats = 3,
    [switch]$SkipSmoothness,
    [string]$RunLabel = 'v112_120ms_feel'
)

Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
$ErrorActionPreference = 'Continue'

$TestsDir    = Split-Path -Parent $MyInvocation.MyCommand.Path
$Ws          = Split-Path -Parent $TestsDir
$SrcScripts  = Join-Path $Ws 'Scripts'
$QaSrc       = Join-Path $TestsDir 'DualAutoQA\Scripts\main.lua'
$MirrorRoot  = 'F:\DumpsterGangTools\DualTest'
$SteamModDir = 'F:\Program Files (x86)\Steam\steamapps\common\Dumpster Gang\RaccoonGame\Binaries\Win64\ue4ss\Mods\DGExterminatorPlay'
$GoldenPs1   = Join-Path $TestsDir 'run_v1_golden_smoke.ps1'
$SmoothPs1   = Join-Path $TestsDir 'run_smoothness_qa.ps1'
$GuardPs1    = Join-Path $TestsDir 'autopilot\autopilot_guard.ps1'

$cfgText = [System.IO.File]::ReadAllText((Join-Path $SrcScripts 'config.lua'), [System.Text.Encoding]::UTF8)
$Version = if ($cfgText -match 'version\s*=\s*"([^"]+)"') { $Matches[1] } else { 'unknown' }
$Proto   = if ($cfgText -match 'protocolVersion\s*=\s*(\d+)') { [int]$Matches[1] } else { 0 }

$ts = Get-Date -Format 'yyyyMMdd_HHmmss'
$SuiteDir = Join-Path $TestsDir ("evidence\v{0}\{1}_{2}" -f $Version, $RunLabel, $ts)
New-Item -ItemType Directory -Path $SuiteDir -Force | Out-Null
$ProbeDir = Join-Path $SuiteDir 'probe_120ms'
$QaDir    = Join-Path $ProbeDir 'qa_ipc'
New-Item -ItemType Directory -Path $QaDir -Force | Out-Null

Add-Type -TypeDefinition @"
using System;
using System.Text;
using System.Collections.Generic;
using System.Runtime.InteropServices;

public class V112WinUtil {
    public delegate bool EnumProc(IntPtr hWnd, IntPtr lParam);
    [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc lpEnumFunc, IntPtr lParam);
    [DllImport("user32.dll")] public static extern bool EnumChildWindows(IntPtr hWndParent, EnumProc lpEnumFunc, IntPtr lParam);
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint pid);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetWindowText(IntPtr hWnd, StringBuilder sb, int max);

    public static string GetProcessWindowTexts(uint targetPid) {
        var res = new List<string>();
        EnumWindows((h, l) => {
            uint p; GetWindowThreadProcessId(h, out p);
            if (p == targetPid) {
                EnumChildWindows(h, (ch, cl) => {
                    var csb = new StringBuilder(512); GetWindowText(ch, csb, 512);
                    if (csb.Length > 0) res.Add(csb.ToString());
                    return true;
                }, IntPtr.Zero);
            }
            return true;
        }, IntPtr.Zero);
        return string.Join(" | ", res);
    }
}
"@

function Get-SteamModSnapshot {
    if (-not (Test-Path $SteamModDir)) { return 'MISSING' }
    $items = Get-ChildItem -Path $SteamModDir -Recurse -File -ErrorAction SilentlyContinue | Sort-Object FullName
    $parts = @()
    foreach ($it in $items) {
        $rel = $it.FullName.Substring($SteamModDir.Length).TrimStart('\')
        $parts += ("{0}|{1}|{2}" -f $rel, $it.Length, $it.LastWriteTimeUtc.Ticks)
    }
    return ("COUNT={0};{1}" -f $items.Count, ($parts -join ';'))
}

function Stop-MirrorProcsOnly {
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

$script:ClumsyProc = $null
function Start-Clumsy120 {
    $clumsyDir = 'F:\DumpsterGangTools\clumsy'
    $clumsyExe = Join-Path $clumsyDir 'clumsy.exe'
    if (-not (Test-Path $clumsyExe)) { throw "clumsy.exe not found at $clumsyExe" }
    Get-Process -Name 'clumsy' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    Start-Sleep -Milliseconds 300
    $filter = 'outbound and loopback and (udp.DstPort == 7777 or udp.SrcPort == 7777)'
    $argsStr = "--filter `"$filter`" --lag on --lag-outbound on --lag-inbound off --lag-time 60 --drop on --drop-outbound on --drop-inbound off --drop-chance 1.0"
    $script:ClumsyProc = Start-Process -FilePath $clumsyExe -ArgumentList $argsStr -WorkingDirectory $clumsyDir -PassThru
    Start-Sleep -Milliseconds 1500
    $txt = [V112WinUtil]::GetProcessWindowTexts([uint32]$script:ClumsyProc.Id)
    if ($txt -notmatch 'Started filtering') {
        Stop-Clumsy120
        throw "clumsy failed to start filtering! [$txt]"
    }
    Write-Host "  [CLUMSY] Active: 120ms RTT (60ms/dir) + 1.0% drop/dir (UDP 7777 only)" -ForegroundColor Magenta
}

function Stop-Clumsy120 {
    if ($script:ClumsyProc) {
        try { if (-not $script:ClumsyProc.HasExited) { Stop-Process -Id $script:ClumsyProc.Id -Force -ErrorAction SilentlyContinue } } catch {}
        $script:ClumsyProc = $null
    }
    Get-Process -Name 'clumsy' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
}

function Prepare-ProbeMirrors {
    $global:LASTEXITCODE = 0
    & $GuardPs1 -Action sync-dualtest | Out-Null
    if ($LASTEXITCODE -and $LASTEXITCODE -ne 0) { throw "autopilot_guard sync-dualtest failed (exit=$LASTEXITCODE)" }
    foreach ($role in @('Host', 'Client')) {
        $modsDir = Join-Path $MirrorRoot "$role\RaccoonGame\Binaries\Win64\ue4ss\Mods"
        $qaModDir = Join-Path $modsDir 'DualAutoQA\Scripts'
        New-Item -ItemType Directory -Path $qaModDir -Force | Out-Null
        Copy-Item $QaSrc (Join-Path $qaModDir 'main.lua') -Force
        Set-Content -Path (Join-Path $modsDir 'DualAutoQA\enabled.txt') -Value '' -Encoding ASCII
        Set-Content -Path (Join-Path $modsDir 'mods.txt') -Value "DGExterminatorPlay : 1`r`nDualAutoQA : 1`r`n" -Encoding ASCII
        Remove-Item (Join-Path $MirrorRoot "$role\RaccoonGame\Binaries\Win64\ue4ss\UE4SS.log") -Force -ErrorAction SilentlyContinue
        Get-ChildItem (Join-Path $MirrorRoot "$role\RaccoonGame\Binaries\Win64") -Filter '*.dmp' -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
    }
}

function Cleanup-QaProbes {
    foreach ($role in @('Host', 'Client')) {
        $modsDir = Join-Path $MirrorRoot "$role\RaccoonGame\Binaries\Win64\ue4ss\Mods"
        $qaMod = Join-Path $modsDir 'DualAutoQA'
        if (Test-Path $qaMod) { Remove-Item $qaMod -Recurse -Force -ErrorAction SilentlyContinue }
        Set-Content -Path (Join-Path $modsDir 'mods.txt') -Value "DGExterminatorPlay : 1`r`n" -Encoding ASCII
    }
}

$Utf8NoBom = New-Object System.Text.UTF8Encoding($false)
function Send-Qa {
    param([string]$Slot, [string]$Cmd)
    $tmp = Join-Path $QaDir ("cmd_{0}_{1}.tmp" -f $Slot, ([Guid]::NewGuid().ToString('N').Substring(0,6)))
    $dst = Join-Path $QaDir ("cmd_{0}.txt" -f $Slot)
    [System.IO.File]::WriteAllText($tmp, ($Cmd + "`n"), $Utf8NoBom)
    if (Test-Path $dst) { Remove-Item $dst -Force -ErrorAction SilentlyContinue }
    [System.IO.File]::Move($tmp, $dst)
}

function Get-ResLines {
    param([string]$Slot)
    $f = Join-Path $QaDir ("res_{0}.txt" -f $Slot)
    if (-not (Test-Path $f)) { return @() }
    return [System.IO.File]::ReadAllLines($f, [System.Text.Encoding]::UTF8)
}

function Wait-QaPattern {
    param([string]$Slot, [string]$Pattern, [int]$TimeoutSec = 15, [int]$FromLine = 0)
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while ($sw.Elapsed.TotalSeconds -lt $TimeoutSec) {
        $lines = Get-ResLines $Slot
        for ($i = $FromLine; $i -lt $lines.Length; $i++) {
            if ($lines[$i] -match $Pattern) { return @{ Line = $lines[$i]; Index = $i + 1 } }
        }
        Start-Sleep -Milliseconds 100
    }
    return $null
}

function Sync-ClientToHostLine {
    param([string]$HostLine)
    if ($HostLine -match 'pos=([\-0-9\.]+),([\-0-9\.]+),([\-0-9\.]+)\s+yaw=([\-0-9\.]+)') {
        $tx = $Matches[1]; $ty = $Matches[2]; $tz = $Matches[3]; $tyaw = $Matches[4]
        $nc = (Get-ResLines 'client').Length
        Send-Qa 'client' "TELEPORT_LOCAL $tx $ty $tz $tyaw"
        $null = Wait-QaPattern 'client' 'TELEPORT_LOCAL' 5 $nc
        $nh = (Get-ResLines 'host').Length
        Send-Qa 'host' "WAIT_ACTOR_NEAR driver $tx $ty"
        $null = Wait-QaPattern 'host' 'WAIT_ACTOR_NEAR' 5 $nh
    }
}

function Grab-ClientShot {
    param([string]$OutPath)
    $shotDir = Join-Path $MirrorRoot 'UserData\Client\Saved\Screenshots\Windows'
    $before = @{}
    if (Test-Path $shotDir) { Get-ChildItem $shotDir -Filter '*.png' | ForEach-Object { $before[$_.FullName] = $true } }
    Send-Qa 'client' 'SHOT'
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while ($sw.Elapsed.TotalSeconds -lt 6) {
        if (Test-Path $shotDir) {
            $newF = Get-ChildItem $shotDir -Filter '*.png' | Where-Object { -not $before.ContainsKey($_.FullName) } | Sort-Object LastWriteTime -Descending | Select-Object -First 1
            if ($newF) {
                Start-Sleep -Milliseconds 250
                Copy-Item $newF.FullName $OutPath -Force
                return $true
            }
        }
        Start-Sleep -Milliseconds 150
    }
    return $false
}

$steamSnapBefore = Get-SteamModSnapshot
$checks = New-Object System.Collections.Generic.List[object]
function Add-Check {
    param([string]$Name, [bool]$Ok, [string]$Detail)
    $checks.Add([PSCustomObject]@{ Name = $Name; Passed = $Ok; Detail = $Detail })
    Write-Host ("  [{0}] {1,-32} : {2}" -f $(if ($Ok) { 'PASS' } else { 'FAIL' }), $Name, $Detail) -ForegroundColor $(if ($Ok) { 'Green' } else { 'Red' })
}

Write-Host "================================================================" -ForegroundColor Cyan
Write-Host "  DGExterminatorPlay v$Version T03 120ms Feel & Regression Suite" -ForegroundColor Cyan
Write-Host "================================================================" -ForegroundColor Cyan

# Check user Steam game is not running
$realSteamGame = @(Get-Process -Name 'RaccoonGame-Win64-Shipping' -ErrorAction SilentlyContinue | Where-Object {
    $p = ''; try { $p = $_.Path } catch {}
    -not ($p -and $p.StartsWith($MirrorRoot, [System.StringComparison]::OrdinalIgnoreCase))
})
if ($realSteamGame.Count -gt 0) { throw "User Steam game is running! Aborting." }

# ------------------------------------------------------------------
# Phase 1: Dedicated 120ms + 1% Drop Interactive Feel Probe
# ------------------------------------------------------------------
Write-Host "`n---- Phase 1: Live 120ms + 1% Interactive Feel Probe (Map_Farm_01) ----" -ForegroundColor Yellow
$tProbeStart = [DateTime]::UtcNow
Stop-MirrorProcsOnly
Stop-Clumsy120

try {
    Prepare-ProbeMirrors
    Start-Clumsy120

    $readyFile = Join-Path $MirrorRoot 'host_ready.txt'
    Remove-Item $readyFile -Force -ErrorAction SilentlyContinue
    $env:SteamAppId = '2870790'; $env:SteamGameId = '2870790'
    $env:DGEX_DUAL_AUTO = '1'; $env:DGEX_DUAL_MAP = 'Map_Lobby'
    $env:DGEX_DUAL_READY_FILE = $readyFile; $env:DGEX_DUAL_ADDR = '127.0.0.1:7777'; $env:DGEX_QA_DIR = $QaDir

    $hBin = Join-Path $MirrorRoot 'Host\RaccoonGame\Binaries\Win64'
    $cBin = Join-Path $MirrorRoot 'Client\RaccoonGame\Binaries\Win64'
    $hUsr = Join-Path $MirrorRoot 'UserData\Host'
    $cUsr = Join-Path $MirrorRoot 'UserData\Client'

    $env:DGEX_DUAL_ROLE = 'HOST';   $env:DGEX_QA_SLOT = 'host'
    $null = Start-Process -FilePath (Join-Path $hBin 'RaccoonGame-Win64-Shipping.exe') -ArgumentList "-windowed -ResX=800 -ResY=450 -WinX=10 -WinY=20 -nosound -UserDir=`"$hUsr`"" -WorkingDirectory $hBin -PassThru
    Start-Sleep -Seconds 3
    $env:DGEX_DUAL_ROLE = 'CLIENT'; $env:DGEX_QA_SLOT = 'client'
    $null = Start-Process -FilePath (Join-Path $cBin 'RaccoonGame-Win64-Shipping.exe') -ArgumentList "-windowed -ResX=800 -ResY=450 -WinX=820 -WinY=20 -nosound -UserDir=`"$cUsr`"" -WorkingDirectory $cBin -PassThru
    foreach ($k in @('DGEX_DUAL_ROLE','DGEX_QA_SLOT','DGEX_DUAL_AUTO','DGEX_DUAL_MAP','DGEX_DUAL_READY_FILE','DGEX_DUAL_ADDR','DGEX_QA_DIR')) {
        Remove-Item "Env:$k" -ErrorAction SilentlyContinue
    }

    # Wait Lobby Players=2
    $lobOk = $false; $sw = [Diagnostics.Stopwatch]::StartNew()
    while ($sw.Elapsed.TotalSeconds -lt 60) {
        $nh = (Get-ResLines 'host').Length; Send-Qa 'host' 'STATUS'
        $st = Wait-QaPattern 'host' 'STATUS' 4 $nh
        if ($st -and $st.Line -match 'Map_Lobby' -and $st.Line -match 'Players=2\b') { $lobOk = $true; break }
        Start-Sleep -Milliseconds 1000
    }
    if (-not $lobOk) { throw "Lobby Players=2 timeout" }

    # Depart Map_Farm_01 -> spawn -> arrive -> takeover Client
    $nh = (Get-ResLines 'host').Length; Send-Qa 'host' 'DEPART Map_Farm_01'; $null = Wait-QaPattern 'host' 'DEPART_' 8 $nh
    $inMap = $false; $sw2 = [Diagnostics.Stopwatch]::StartNew()
    while ($sw2.Elapsed.TotalSeconds -lt 50) {
        Start-Sleep -Milliseconds 1600
        $nh = (Get-ResLines 'host').Length; Send-Qa 'host' 'STATUS'; $sh = Wait-QaPattern 'host' 'STATUS' 4 $nh
        $nc = (Get-ResLines 'client').Length; Send-Qa 'client' 'STATUS'; $sc = Wait-QaPattern 'client' 'STATUS' 4 $nc
        if ($sh -and $sc -and $sh.Line -match 'Map_Farm_01' -and $sh.Line -match 'Players=2\b' -and $sc.Line -match 'Map_Farm_01' -and $sc.Line -match 'Players=2\b') {
            $inMap = $true; break
        }
    }
    if (-not $inMap) { throw "Map_Farm_01 travel timeout" }
    Start-Sleep -Milliseconds 2000

    for ($try = 1; $try -le 3; $try++) {
        $nh = (Get-ResLines 'host').Length; Send-Qa 'host' 'SPAWN_RACCOONS'
        if (Wait-QaPattern 'host' 'SPAWN_RACCOONS=' 8 $nh) { break }
        Start-Sleep -Milliseconds 1000
    }
    Start-Sleep -Milliseconds 1000
    $nh = (Get-ResLines 'host').Length; Send-Qa 'host' 'LOAD_MISSION_AND_ARRIVE'; $null = Wait-QaPattern 'host' 'MISSION_ARRIVE' 8 $nh

    $arrived = $false; $sw3 = [Diagnostics.Stopwatch]::StartNew()
    while ($sw3.Elapsed.TotalSeconds -lt 25) {
        Start-Sleep -Milliseconds 1200
        $nh = (Get-ResLines 'host').Length; Send-Qa 'host' 'STATUS'; $sh = Wait-QaPattern 'host' 'STATUS' 4 $nh
        if ($sh -and $sh.Line -match 'Arrived=true' -and $sh.Line -match 'Raccoons=2\b') { $arrived = $true; break }
    }
    if (-not $arrived) { throw "Arrival timeout" }
    Start-Sleep -Milliseconds 800

    Send-Qa 'host' 'EXEC dgex list'; Start-Sleep -Milliseconds 300
    Send-Qa 'host' 'EXEC dgex next'; Start-Sleep -Milliseconds 300
    Send-Qa 'host' 'EXEC dgex toggle'; Start-Sleep -Milliseconds 2800

    # Test A: 2-Hit Kick Combo + Door Kick + Kick Prediction + 1s DoOnce Fallback
    $nh = (Get-ResLines 'host').Length
    Send-Qa 'host' 'PLACE_NEAR_DOOR'
    $doorLine = Wait-QaPattern 'host' 'PLACE_DOOR' 8 $nh
    if ($doorLine) { Sync-ClientToHostLine -HostLine $doorLine.Line }
    Start-Sleep -Milliseconds 350

    Send-Qa 'client' 'EXEC dgex kick'
    Start-Sleep -Milliseconds 480
    Send-Qa 'client' 'EXEC dgex kick'
    Start-Sleep -Milliseconds 900

    # Test B: PickUp (with extraRange) -> Throw (with Throw Prediction) -> Hand Empty
    Start-Sleep -Milliseconds 1800
    $nh = (Get-ResLines 'host').Length
    Send-Qa 'host' 'BRING_NEAR_CAGE 480'
    $cageLine = Wait-QaPattern 'host' 'BRING_CAGE' 6 $nh
    if ($cageLine) { Sync-ClientToHostLine -HostLine $cageLine.Line }
    Start-Sleep -Milliseconds 300

    $nh = (Get-ResLines 'host').Length
    Send-Qa 'host' 'PLACE_NEAR_ITEM'
    $itemLine = Wait-QaPattern 'host' 'PLACE_ITEM' 6 $nh
    Start-Sleep -Milliseconds 250

    Send-Qa 'client' 'EXEC dgex pickup'
    Start-Sleep -Milliseconds 950
    $nc = (Get-ResLines 'client').Length
    Send-Qa 'client' 'V090_HAND_STATE AFTER_PICK'
    $handPick = Wait-QaPattern 'client' 'V090_HAND\[[^\]]+\]\[AFTER_PICK\]' 5 $nc

    Send-Qa 'client' 'EXEC dgex throw'
    Start-Sleep -Milliseconds 950
    $nc = (Get-ResLines 'client').Length
    Send-Qa 'client' 'V090_HAND_STATE AFTER_THROW'
    $handThrow = Wait-QaPattern 'client' 'V090_HAND\[[^\]]+\]\[AFTER_THROW\]' 5 $nc

    # Test C: Attack prediction + back-to-back attack -> 450ms -> kick (tests kickGlobalJitterSlack with DualAutoQA 100ms polling margin!)
    Start-Sleep -Milliseconds 500
    Send-Qa 'client' 'EXEC dgex attack'
    Start-Sleep -Milliseconds 450
    Send-Qa 'client' 'EXEC dgex kick'
    Start-Sleep -Milliseconds 900

    $nc = (Get-ResLines 'client').Length
    Send-Qa 'client' 'CAMCAP FINAL_120MS'
    $camLine = Wait-QaPattern 'client' 'CAMCAP\[FINAL_120MS\]' 6 $nc
    $shotOk = Grab-ClientShot -OutPath (Join-Path $ProbeDir 'shot_client_120ms_probe.png')
} finally {
    Stop-MirrorProcsOnly
    Stop-Clumsy120
    Cleanup-QaProbes
    Start-Sleep -Milliseconds 700
}

$hLogDst = Join-Path $ProbeDir 'Host_UE4SS.log'
$cLogDst = Join-Path $ProbeDir 'Client_UE4SS.log'
Copy-Item (Join-Path $MirrorRoot 'Host\RaccoonGame\Binaries\Win64\ue4ss\UE4SS.log')   $hLogDst -Force -ErrorAction SilentlyContinue
Copy-Item (Join-Path $MirrorRoot 'Client\RaccoonGame\Binaries\Win64\ue4ss\UE4SS.log') $cLogDst -Force -ErrorAction SilentlyContinue

$hTxt = if (Test-Path $hLogDst) { [System.IO.File]::ReadAllText($hLogDst, [System.Text.Encoding]::UTF8) } else { '' }
$cTxt = if (Test-Path $cLogDst) { [System.IO.File]::ReadAllText($cLogDst, [System.Text.Encoding]::UTF8) } else { '' }

$cPredKick   = ($cTxt -match '\[Predict\] 本地预测踢击已启用')
$cPredThrow  = ($cTxt -match '\[Predict\] 本地预测投掷已启用')
$cPredAtk    = ($cTxt -match '\[Predict\] 本地预测挥击已启用')
$cKick1      = ($cTxt -match '\[ClientSkill\] 发送 kick \(连击 1/2\)')
$cKick2      = ($cTxt -match '\[ClientSkill\] 发送 kick \(连击 2/2\)')
$hRpcKicks   = @([regex]::Matches($hTxt, '\[RPC 技能\].*触发 kick')).Count
$hKickMeta   = ($hTxt -match '\[Kick\] KickItemOutOfWayAnimation=true.*extraRange=[1-9]\d*\s+clientAim=true')
$hDoOnceFix  = ($hTxt -match '\[Kick\] 检测到原版 1s DoOnce 抑制踢击动画，已补播同步踢击蒙太奇 ok=true')
$hDoorOpen   = ($hTxt -match '\[KickDoor\] (已破除并踹开单向门|已踹开门|从可解锁侧打开单向门)')
$hKickReject = @([regex]::Matches($hTxt, '\[Skill\] 拒绝 kick:')).Count
$hPickupEx   = ($hTxt -match '\[TRACE Q\] start:.*extraRange=[1-9]\d*')
$pickOk      = ($handPick -and $handPick.Line -match 'hasMesh=true')
$throwClrOk  = ($handThrow -and $handThrow.Line -match 'hasMesh=false')
$verOk       = ($hTxt -match "DGExterminatorPlay v$([regex]::Escape($Version))" -and $cTxt -match "DGExterminatorPlay v$([regex]::Escape($Version))" -and $hTxt -match "\[VersionCheck\].*proto=$Proto")

$luaErrs = 0
foreach ($txt in @($hTxt, $cTxt)) {
    foreach ($ln in ($txt -split "`r?`n")) {
        if ($ln -match 'Lua Error|Execution error|attempt to |stack traceback|\[Lua\]\s*Error') { $luaErrs++ }
    }
}
$dmps = 0
foreach ($role in @('Host', 'Client')) {
    $dmps += @(Get-ChildItem (Join-Path $MirrorRoot "$role\RaccoonGame\Binaries\Win64") -Filter '*.dmp' -ErrorAction SilentlyContinue).Count
    $crDir = Join-Path $MirrorRoot "UserData\$role\Saved\Crashes"
    if (Test-Path $crDir) { $dmps += @(Get-ChildItem $crDir -Directory -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTimeUtc -ge $tProbeStart }).Count }
}

Add-Check -Name '1A_KickCombo_Predict_DoOnce' -Ok ($cPredKick -and $cKick1 -and $cKick2 -and $hRpcKicks -ge 2 -and $hKickMeta -and $hDoOnceFix -and $hDoorOpen) `
    -Detail ("cPredKick=$cPredKick cKicks=$cKick1/$cKick2 hRpcKicks=$hRpcKicks hKickMeta=$hKickMeta hDoOnceFix=$hDoOnceFix hDoorOpen=$hDoorOpen")
Add-Check -Name '1B_Pickup_Throw_Predict' -Ok ($hPickupEx -and $pickOk -and $cPredThrow -and $throwClrOk) `
    -Detail ("hPickupEx=$hPickupEx pickOk=$pickOk cPredThrow=$cPredThrow throwClrOk=$throwClrOk")
Add-Check -Name '1C_Attack_KickJitterSlack' -Ok ($cPredAtk -and $hRpcKicks -ge 3 -and $hKickReject -eq 0) `
    -Detail ("cPredAtk=$cPredAtk hRpcKicks=$hRpcKicks hKickReject=$hKickReject")
Add-Check -Name '1D_ProbeHealth_Cam_Shot' -Ok ($luaErrs -eq 0 -and $dmps -eq 0 -and $verOk -and $shotOk) `
    -Detail ("LuaErr=$luaErrs DMP=$dmps verOk=$verOk shotOk=$shotOk | $(if ($camLine) { $camLine.Line } else { 'no_cam' })")

# ------------------------------------------------------------------
# Phase 2: 3x Consecutive 120ms Golden Smoke (-NoGameSync)
# ------------------------------------------------------------------
for ($r = 1; $r -le $GoldenRepeats; $r++) {
    Write-Host "`n---- Phase 2.$r/$GoldenRepeats : 120ms Golden Smoke (-NoGameSync) ----" -ForegroundColor Yellow
    $lbl = "${RunLabel}_g${r}"
    $global:LASTEXITCODE = 0
    & $GoldenPs1 -NoGameSync -NetProfile 120ms -RunLabel $lbl
    $gCode = if ($null -eq $LASTEXITCODE) { 0 } else { $LASTEXITCODE }
    $gOk = ($gCode -eq 0)
    Add-Check -Name ("2_{0}_GoldenSmoke120ms_r{0}" -f $r) -Ok $gOk -Detail "exit=$gCode label=$lbl"
}

# ------------------------------------------------------------------
# Phase 3: 120ms 60Hz Smoothness QA (Map_Farm_01 + Map_Hideout_01)
# ------------------------------------------------------------------
if (-not $SkipSmoothness) {
    Write-Host "`n---- Phase 3: 120ms 60Hz Smoothness QA (Farm + Hideout) ----" -ForegroundColor Yellow
    $global:LASTEXITCODE = 0
    & $SmoothPs1 -NetProfiles @('120ms') -RunLabel "${RunLabel}_smooth"
    $sCode = if ($null -eq $LASTEXITCODE) { 0 } else { $LASTEXITCODE }
    $sOk = ($sCode -eq 0)
    Add-Check -Name '3_Smoothness60Hz_120ms_2Maps' -Ok $sOk -Detail "exit=$sCode"
}

$steamSnapAfter = Get-SteamModSnapshot
$steamUntouched = ($steamSnapBefore -eq $steamSnapAfter)
Add-Check -Name '9Z_SteamDirUntouched' -Ok $steamUntouched -Detail $(if ($steamUntouched) { 'Steam dir 100% unchanged' } else { 'STEAM DIR MUTATED!' })

$allPass = (@($checks | Where-Object { -not $_.Passed }).Count -eq 0)
$repPath = Join-Path $SuiteDir 'REPORT.md'
$rep = New-Object System.Collections.Generic.List[string]
[void]$rep.Add("# T03 120ms High-Latency Feel & 3x Regression Report (v$Version / proto=$Proto)")
[void]$rep.Add("")
[void]$rep.Add("- Timestamp: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')")
[void]$rep.Add("- Overall: **$(if ($allPass) { 'PASS' } else { 'FAIL' })**")
[void]$rep.Add("")
[void]$rep.Add("| Check | Status | Detail |")
[void]$rep.Add("| --- | :---: | --- |")
foreach ($ck in $checks) {
    [void]$rep.Add("| $($ck.Name) | **$(if ($ck.Passed) { 'PASS' } else { 'FAIL' })** | $($ck.Detail) |")
}
[System.IO.File]::WriteAllLines($repPath, $rep.ToArray(), $Utf8NoBom)

Write-Host "`n==== T03 120ms VERIFICATION FINISHED: Overall=$(if ($allPass) { 'PASS' } else { 'FAIL' }) ====" -ForegroundColor $(if ($allPass) { 'Green' } else { 'Red' })
Write-Host "Report: $repPath" -ForegroundColor Cyan
if (-not $allPass) { exit 1 }
exit 0
