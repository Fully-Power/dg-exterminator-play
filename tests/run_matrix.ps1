param(
    [ValidateSet('Full','MapAudit','CapZ','Flashlight','Combat')][string]$Mode = 'Full',
    [string[]]$Roles = @('Client'),
    [string[]]$Maps = @('Map_House_01'),
    [ValidateSet('','M1','M2New10','M2Regular13')][string]$MapPreset = '',
    [int]$Repeat = 1,
    [ValidateSet('0ms','120ms')][string]$NetProfile = '0ms',
    [int]$ClumsyLagMs = 60,
    [double]$ClumsyDropPct = 1.0,
    [string]$RunLabel = ''
)

Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
$ErrorActionPreference = 'Continue'

# Normalize comma-separated string arguments when invoked via powershell -File
$Roles = @($Roles | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' })
if ($MapPreset -eq 'M1') {
    $Maps = @('Map_House_01','Map_Farm_01','Map_Office_01')
} elseif ($MapPreset -eq 'M2New10') {
    $Maps = @('Map_House_01B','Map_House_02','Map_Farm_02','Map_Farm_02B','Map_Office_01B','Map_Office_02','Map_School_01','Map_School_01B','Map_School_02','Map_Hideout_01')
} elseif ($MapPreset -eq 'M2Regular13') {
    $Maps = @('Map_House_01','Map_House_01B','Map_House_02','Map_Farm_01','Map_Farm_02','Map_Farm_02B','Map_Office_01','Map_Office_01B','Map_Office_02','Map_School_01','Map_School_01B','Map_School_02','Map_Hideout_01')
} else {
    $Maps  = @($Maps  | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' })
}

$TestsDir    = Split-Path -Parent $MyInvocation.MyCommand.Path
$Ws          = Split-Path -Parent $TestsDir
$MirrorRoot  = 'F:\DumpsterGangTools\DualTest'
$QaSrc       = Join-Path $TestsDir 'DualAutoQA\Scripts\main.lua'
$LogCheckPs1 = Join-Path $TestsDir 'log_check.ps1'

# Parse current version from config.lua
$cfgText = [System.IO.File]::ReadAllText((Join-Path $Ws 'Scripts\config.lua'), [System.Text.Encoding]::UTF8)
$Version = if ($cfgText -match 'version\s*=\s*"([^"]+)"') { $Matches[1] } else { 'unknown' }

$ts = Get-Date -Format 'yyyyMMdd_HHmmss'
$tag = if ([string]::IsNullOrWhiteSpace($RunLabel)) { "${Mode}_${ts}" } else { "${RunLabel}_${ts}" }
$SuiteDir = Join-Path $TestsDir "evidence\v${Version}\${tag}"
New-Item -ItemType Directory -Path $SuiteDir -Force | Out-Null

Add-Type -ReferencedAssemblies @('System.Drawing', 'System.Windows.Forms') -TypeDefinition @"
using System;
using System.Drawing;
using System.Drawing.Imaging;
using System.Text;
using System.Collections.Generic;
using System.Runtime.InteropServices;

public class MatrixImg {
    public static bool Stitch(string leftPath, string rightPath, string outPath, string titleL, string titleR) {
        try {
            if (!System.IO.File.Exists(leftPath) || !System.IO.File.Exists(rightPath)) return false;
            using (var bL = new Bitmap(leftPath))
            using (var bR = new Bitmap(rightPath)) {
                int w = bL.Width + bR.Width + 12;
                int h = Math.Max(bL.Height, bR.Height) + 28;
                using (var dst = new Bitmap(w, h))
                using (var g = Graphics.FromImage(dst)) {
                    g.Clear(Color.FromArgb(20, 22, 26));
                    using (var font = new Font("Segoe UI", 11, FontStyle.Bold))
                    using (var brL = new SolidBrush(Color.FromArgb(120, 220, 255)))
                    using (var brR = new SolidBrush(Color.FromArgb(255, 190, 100))) {
                        g.DrawString(titleL, font, brL, 8, 4);
                        g.DrawString(titleR, font, brR, bL.Width + 20, 4);
                    }
                    g.DrawImage(bL, 0, 28);
                    g.DrawImage(bR, bL.Width + 12, 28);
                    dst.Save(outPath, ImageFormat.Png);
                }
            }
            return true;
        } catch { return false; }
    }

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

$script:ClumsyProc = $null
function Start-ClumsyNetProfile {
    if ($NetProfile -eq '0ms') { return }
    $clumsyDir = 'F:\DumpsterGangTools\clumsy'
    $clumsyExe = Join-Path $clumsyDir 'clumsy.exe'
    if (-not (Test-Path $clumsyExe)) {
        throw "clumsy.exe not found at $clumsyExe"
    }
    # Kill any stale clumsy instance before starting clean
    Get-Process -Name 'clumsy' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    [System.Threading.Thread]::Sleep(300)

    # STRICT safety filter: ONLY UDP 7777 loopback (NEVER plain 'loopback' to protect IDE/Steam!)
    $filter = 'outbound and loopback and (udp.DstPort == 7777 or udp.SrcPort == 7777)'
    $dropStr = [string]::Format([System.Globalization.CultureInfo]::InvariantCulture, '{0:0.0}', $ClumsyDropPct)
    $argsStr = "--filter `"$filter`" --lag on --lag-outbound on --lag-inbound off --lag-time $ClumsyLagMs --drop on --drop-outbound on --drop-inbound off --drop-chance $dropStr"
    Write-Host "[CLUMSY] Starting: $argsStr" -ForegroundColor Magenta
    # Must show window normally so IUP SHOW_CB auto-clicks Start!
    $script:ClumsyProc = Start-Process -FilePath $clumsyExe -ArgumentList $argsStr -WorkingDirectory $clumsyDir -PassThru
    [System.Threading.Thread]::Sleep(1500)
    if ($null -eq $script:ClumsyProc -or $script:ClumsyProc.HasExited) {
        throw "clumsy exited prematurely!"
    }
    $txt = [MatrixImg]::GetProcessWindowTexts([uint32]$script:ClumsyProc.Id)
    if ($txt -notmatch 'Started filtering') {
        Stop-ClumsyNetProfile
        throw "clumsy failed to start filtering! WindowText=[$txt]"
    }
    Write-Host "[CLUMSY] Verified active (PID=$($script:ClumsyProc.Id)): Started filtering | filter=[$filter] lag=${ClumsyLagMs}ms/dir drop=${dropStr}%/dir" -ForegroundColor Magenta
}

function Stop-ClumsyNetProfile {
    if ($script:ClumsyProc) {
        try {
            if (-not $script:ClumsyProc.HasExited) {
                Stop-Process -Id $script:ClumsyProc.Id -Force -ErrorAction SilentlyContinue
            }
        } catch {}
        $script:ClumsyProc = $null
    }
    Get-Process -Name 'clumsy' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    Write-Host "[CLUMSY] Stopped & cleaned up." -ForegroundColor DarkMagenta
}

function Send-Qa {
    param([string]$QaDir, [string]$Role, [string]$Cmd)
    $f   = Join-Path $QaDir ("cmd_{0}.txt" -f $Role.ToLower())
    $tmp = $f + ".tmp"
    [System.IO.File]::WriteAllText($tmp, $Cmd + "`n", [System.Text.Encoding]::ASCII)
    for ($try = 0; $try -lt 5; $try++) {
        try {
            Move-Item -Path $tmp -Destination $f -Force -ErrorAction Stop
            break
        } catch {
            [System.Threading.Thread]::Sleep(30)
        }
    }
}

function Get-ResLen {
    param([string]$QaDir, [string]$Role)
    $f = Join-Path $QaDir ("res_{0}.txt" -f $Role.ToLower())
    if (Test-Path $f) { return @(Get-Content $f -ErrorAction SilentlyContinue).Count }
    return 0
}

function Wait-Qa {
    param([string]$QaDir, [string]$Role, [string]$Pattern, [int]$TimeoutSec = 10, [int]$After = 0)
    $f = Join-Path $QaDir ("res_{0}.txt" -f $Role.ToLower())
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while ($sw.Elapsed.TotalSeconds -lt $TimeoutSec) {
        if (Test-Path $f) {
            $lines = @(Get-Content $f -ErrorAction SilentlyContinue)
            if ($lines.Count -gt $After) {
                for ($i = $After; $i -lt $lines.Count; $i++) {
                    if ($lines[$i] -match $Pattern) { return $lines[$i] }
                }
            }
        }
        [System.Threading.Thread]::Sleep(100)
    }
    return $null
}

function Start-ShotAsync {
    param([string]$QaDir)
    $hShotDir = "$MirrorRoot\UserData\Host\Saved\Screenshots\Windows"
    $cShotDir = "$MirrorRoot\UserData\Client\Saved\Screenshots\Windows"
    $hBefore = @(Get-ChildItem $hShotDir -Filter '*.png' -ErrorAction SilentlyContinue).Count
    $cBefore = @(Get-ChildItem $cShotDir -Filter '*.png' -ErrorAction SilentlyContinue).Count
    $nhS = Get-ResLen $QaDir 'host'; $ncS = Get-ResLen $QaDir 'client'
    Send-Qa $QaDir 'host' 'SHOT'
    Send-Qa $QaDir 'client' 'SHOT'
    # Wait ~100ms for both sides to acknowledge SHOT before sending the next IPC command!
    $null = Wait-Qa $QaDir 'host' 'SHOT ok=' 2 $nhS
    $null = Wait-Qa $QaDir 'client' 'SHOT ok=' 2 $ncS
    return @{ HBefore = $hBefore; CBefore = $cBefore; HDir = $hShotDir; CDir = $cShotDir }
}

function Complete-ShotAsync {
    param($ShotState, [string]$OutDir, [string]$Name, [string]$ExtermRole)
    $hPng = $null; $cPng = $null
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while ($sw.Elapsed.TotalSeconds -lt 4) {
        $hf = @(Get-ChildItem $ShotState.HDir -Filter '*.png' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending)
        $cf = @(Get-ChildItem $ShotState.CDir -Filter '*.png' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending)
        if ($hf.Count -gt $ShotState.HBefore) { $hPng = $hf[$hf.Count - 1 - $ShotState.HBefore].FullName }
        if ($cf.Count -gt $ShotState.CBefore) { $cPng = $cf[$cf.Count - 1 - $ShotState.CBefore].FullName }
        if ($hPng -and $cPng) { break }
        [System.Threading.Thread]::Sleep(100)
    }
    $out = Join-Path $OutDir ("shot_{0}.png" -f $Name)
    $tL = if ($ExtermRole -eq 'Host') { 'HOST [EXTERMINATOR]' } else { 'HOST [RACCOON]' }
    $tR = if ($ExtermRole -eq 'Client') { 'CLIENT [EXTERMINATOR]' } else { 'CLIENT [RACCOON]' }
    if ($hPng -and $cPng -and [MatrixImg]::Stitch($hPng, $cPng, $out, $tL, $tR)) {
        Write-Host "    [SHOT] $out" -ForegroundColor DarkCyan
        return $out
    }
    Write-Host "    [SHOT-WARN] failed for $Name" -ForegroundColor Yellow
    return $null
}

function Sync-HostTeleportToClient {
    param([string]$QaDir, [string]$HostResultLine, [bool]$NeedClientSync, [string]$Who = 'driver')
    if ($NeedClientSync -and $HostResultLine -match 'pos=([\-0-9\.]+),([\-0-9\.]+),([\-0-9\.]+)\s+yaw=([\-0-9\.]+)') {
        $tx = $Matches[1]; $ty = $Matches[2]; $tz = $Matches[3]; $tyaw = $Matches[4]
        $ncT = Get-ResLen $QaDir 'client'
        Send-Qa $QaDir 'client' "TELEPORT_LOCAL $tx $ty $tz $tyaw"
        $null = Wait-Qa $QaDir 'client' 'TELEPORT_LOCAL' 4 $ncT
        # Wait until Host SmoothSync actually reflects Client's new coordinates!
        $nhW = Get-ResLen $QaDir 'host'
        Send-Qa $QaDir 'host' "WAIT_ACTOR_NEAR $Who $tx $ty"
        $null = Wait-Qa $QaDir 'host' 'WAIT_ACTOR_NEAR' 4 $nhW
    } else {
        [System.Threading.Thread]::Sleep(80)
    }
}

function Take-Shot {
    param([string]$QaDir, [string]$OutDir, [string]$Name, [string]$ExtermRole)
    $hShotDir = "$MirrorRoot\UserData\Host\Saved\Screenshots\Windows"
    $cShotDir = "$MirrorRoot\UserData\Client\Saved\Screenshots\Windows"
    $hBefore = @(Get-ChildItem $hShotDir -Filter '*.png' -ErrorAction SilentlyContinue).Count
    $cBefore = @(Get-ChildItem $cShotDir -Filter '*.png' -ErrorAction SilentlyContinue).Count

    Send-Qa $QaDir 'host' 'SHOT'
    Send-Qa $QaDir 'client' 'SHOT'

    $hPng = $null; $cPng = $null
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while ($sw.Elapsed.TotalSeconds -lt 9) {
        $hf = @(Get-ChildItem $hShotDir -Filter '*.png' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending)
        $cf = @(Get-ChildItem $cShotDir -Filter '*.png' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending)
        if ($hf.Count -gt $hBefore) { $hPng = $hf[0].FullName }
        if ($cf.Count -gt $cBefore) { $cPng = $cf[0].FullName }
        if ($hPng -and $cPng) { break }
        [System.Threading.Thread]::Sleep(150)
    }
    $out = Join-Path $OutDir ("shot_{0}.png" -f $Name)
    $tL = if ($ExtermRole -eq 'Host') { 'HOST [EXTERMINATOR]' } else { 'HOST [RACCOON]' }
    $tR = if ($ExtermRole -eq 'Client') { 'CLIENT [EXTERMINATOR]' } else { 'CLIENT [RACCOON]' }
    if ($hPng -and $cPng -and [MatrixImg]::Stitch($hPng, $cPng, $out, $tL, $tR)) {
        Write-Host "    [SHOT] $out" -ForegroundColor DarkCyan
        return $out
    }
    Write-Host "    [SHOT-WARN] failed for $Name" -ForegroundColor Yellow
    return $null
}

function Invoke-OneMatch {
    param([string]$ExtermRole, [string]$MapName, [int]$IterIdx)

    $runKey = "${ExtermRole}_${MapName}_r${IterIdx}"
    $runDir = Join-Path $SuiteDir $runKey
    $qaDir  = Join-Path $runDir 'ipc'
    New-Item -ItemType Directory -Path $qaDir -Force | Out-Null

    Write-Host "`n================================================================" -ForegroundColor Cyan
    Write-Host "  RUN: $runKey | Mode=$Mode | Net=$NetProfile | Version=v$Version" -ForegroundColor Cyan
    Write-Host "================================================================" -ForegroundColor Cyan

    # Clean old screenshots & crash dumps before run
    Remove-Item "$MirrorRoot\UserData\Host\Saved\Screenshots\Windows\*.png" -Force -ErrorAction SilentlyContinue
    Remove-Item "$MirrorRoot\UserData\Client\Saved\Screenshots\Windows\*.png" -Force -ErrorAction SilentlyContinue
    Get-ChildItem $MirrorRoot -Recurse -Filter '*.dmp' -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue

    $cells = [ordered]@{}
    $info = $null
    try {
        # Stage DualAutoQA mod into Host & Client DualTest mirrors
        foreach ($rn in @('Host', 'Client')) {
            $qaModDir = Join-Path $MirrorRoot "$rn\RaccoonGame\Binaries\Win64\ue4ss\Mods\DualAutoQA"
            $qaScrDir = Join-Path $qaModDir 'Scripts'
            New-Item -ItemType Directory -Path $qaScrDir -Force | Out-Null
            Copy-Item $QaSrc (Join-Path $qaScrDir 'main.lua') -Force
            Set-Content -Path (Join-Path $qaModDir 'enabled.txt') -Value '1' -Encoding ASCII
        }

        $env:DGEX_QA_DIR = $qaDir
        $info = & "$Ws\launch_dual_test.ps1" -Map Map_Lobby -MuteBoth -NoVerify -ReturnPids
        Remove-Item Env:DGEX_QA_DIR -ErrorAction SilentlyContinue

        $hPid = [int]$info.HostPid
        $cPid = [int]$info.ClientPid

        # 1. Wait for Map_Lobby Players=2
        $lobbyOk = $false
        $sw = [Diagnostics.Stopwatch]::StartNew()
        while ($sw.Elapsed.TotalSeconds -lt 45) {
            $n = Get-ResLen $qaDir 'host'
            Send-Qa $qaDir 'host' 'STATUS'
            $st = Wait-Qa $qaDir 'host' 'STATUS' 4 $n
            if ($st -and $st -match 'Map_Lobby' -and $st -match 'Players=2') { $lobbyOk = $true; break }
            [System.Threading.Thread]::Sleep(1200)
        }
        if (-not $lobbyOk) { throw 'Timeout waiting for Map_Lobby Players=2' }
        [System.Threading.Thread]::Sleep(900)

        # 2. Depart to target Map + Spawn Raccoons + Force Exterminator Arrival
        $n = Get-ResLen $qaDir 'host'
        Send-Qa $qaDir 'host' "DEPART $MapName"
        $null = Wait-Qa $qaDir 'host' 'DEPART_' 8 $n

        $inMap = $false
        $sw2 = [Diagnostics.Stopwatch]::StartNew()
        while ($sw2.Elapsed.TotalSeconds -lt 38) {
            [System.Threading.Thread]::Sleep(2000)
            $nh = Get-ResLen $qaDir 'host'; $nc = Get-ResLen $qaDir 'client'
            Send-Qa $qaDir 'host' 'STATUS'; Send-Qa $qaDir 'client' 'STATUS'
            $sh = Wait-Qa $qaDir 'host' 'STATUS' 4 $nh
            $sc = Wait-Qa $qaDir 'client' 'STATUS' 4 $nc
            if ($sh -match $MapName -and $sh -match 'Players=2' -and $sc -match $MapName -and $sc -match 'Players=2') {
                $inMap = $true; break
            }
        }
        if (-not $inMap) { throw "Timeout SeamlessTravel to $MapName" }

        [System.Threading.Thread]::Sleep(3500)
        $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'SPAWN_RACCOONS'; $null = Wait-Qa $qaDir 'host' 'SPAWN_RACCOONS' 6 $nh
        [System.Threading.Thread]::Sleep(1500)
        $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'LOAD_MISSION_AND_ARRIVE'; $null = Wait-Qa $qaDir 'host' 'MISSION_ARRIVE' 6 $nh

        $sw3 = [Diagnostics.Stopwatch]::StartNew()
        while ($sw3.Elapsed.TotalSeconds -lt 24) {
            [System.Threading.Thread]::Sleep(2000)
            $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'STATUS'
            $sh = Wait-Qa $qaDir 'host' 'STATUS' 4 $nh
            if ($sh -match 'Arrived=true') { break }
        }
        [System.Threading.Thread]::Sleep(2200)

        # 3. Takeover target role (Host or Client)
        $actorRole = $ExtermRole.ToLower()
        $takeoverOk = $false
        for ($attempt = 1; $attempt -le 3; $attempt++) {
            $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'EXEC dgex stop'; $null = Wait-Qa $qaDir 'host' 'EXEC\[' 4 $nh
            [System.Threading.Thread]::Sleep(700)
            if ($attempt -gt 1 -or $ExtermRole -eq 'Client') {
                $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'EXEC dgex next'; $null = Wait-Qa $qaDir 'host' 'EXEC\[' 4 $nh
                [System.Threading.Thread]::Sleep(500)
            }
            $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'EXEC dgex toggle'; $null = Wait-Qa $qaDir 'host' 'EXEC\[' 4 $nh
            [System.Threading.Thread]::Sleep(3200)

            $hTxt = Get-Content $info.HostLog -Raw -Encoding UTF8 -ErrorAction SilentlyContinue
            $cTxt = Get-Content $info.ClientLog -Raw -Encoding UTF8 -ErrorAction SilentlyContinue
            if ($ExtermRole -eq 'Client') {
                if ($cTxt -match '客机伴随模式已激活') {
                    # Verify Client did NOT subsequently exit
                    $lastEnter = $cTxt.LastIndexOf('客机伴随模式已激活')
                    $lastExit  = $cTxt.LastIndexOf('灭杀员接管已结束')
                    if ($lastEnter -gt $lastExit) { $takeoverOk = $true; break }
                }
            } else {
                # Host is local Exterminator (Client should NOT be active)
                $cActive = ($cTxt -match '客机伴随模式已激活') -and ($cTxt.LastIndexOf('客机伴随模式已激活') -gt $cTxt.LastIndexOf('灭杀员接管已结束'))
                if (-not $cActive -and $hTxt -match '接管为灭杀员') { $takeoverOk = $true; break }
            }
        }

        # Check CAMCAP (camera distance + floor sinkCm!)
        $na = Get-ResLen $qaDir $actorRole
        Send-Qa $qaDir $actorRole 'CAMCAP POST_TAKEOVER'
        $camCap = Wait-Qa $qaDir $actorRole 'CAMCAP\[' 6 $na
        Write-Host "  [CAMCAP] $camCap"

        $sinkOk = $false
        $camOk = $false
        if ($camCap -match 'sinkCm=([-0-9\.]+)') {
            $sinkVal = [double]$Matches[1]
            $sinkOk = ($sinkVal -le 28.0 -and $sinkVal -ge -45.0)
        }
        if ($camCap -match 'ArmLen=([0-9\.]+)') {
            $armVal = [double]$Matches[1]
            $camOk = ($armVal -ge 360.0)
        }
        $cells['接管'] = if ($takeoverOk -and $sinkOk -and $camOk) { "PASS ($camCap)" } else { "FAIL (active=$takeoverOk sinkOk=$sinkOk camOk=$camOk | $camCap)" }
        Take-Shot $qaDir $runDir '01_takeover_camcap' $ExtermRole | Out-Null

        if ($Mode -eq 'MapAudit' -or $Mode -eq 'Full') {
            $nhM = Get-ResLen $qaDir 'host'; $ncM = Get-ResLen $qaDir 'client'
            Send-Qa $qaDir 'host' 'MAP_SCAN'; Send-Qa $qaDir 'client' 'MAP_SCAN'
            $scanH = Wait-Qa $qaDir 'host' 'MAP_SCAN\[' 6 $nhM
            $scanC = Wait-Qa $qaDir 'client' 'MAP_SCAN\[' 6 $ncM
            [System.IO.File]::WriteAllText((Join-Path $runDir 'map_scan.txt'), ("HOST: $scanH`r`nCLIENT: $scanC`r`n"), [System.Text.Encoding]::UTF8)
            Write-Host "  [MAP_SCAN] $scanH" -ForegroundColor DarkYellow

            if ($Mode -eq 'MapAudit') {
                # Check Cage & Burrow presence
                $cbOk = ($scanH -match 'Cage=[1-9]' -and $scanH -match 'Burrow=[1-9]')
                $cells['笼子与地洞'] = if ($cbOk) { "PASS ($($scanH -replace '.*(Cage=[^|]+\|\s*Burrow=[^|]+).*', '$1'))" } else { "FAIL ($scanH)" }

                # Check Co-op door scaling on Host & Client (in 1v1, NumPlayers=1 and any CoOp door must have isCoop=false or cust=1)
                $numOk = ($scanH -match 'NumPlayers=1')
                $coopOk = $numOk
                $coopDesc = 'noCoOpDoors'
                if ($scanH -match 'CoOpDoors=\[([^\]]+)\]') {
                    $coopDesc = $Matches[1]
                    $hScaled = ($coopDesc -notmatch 'isCoop=true,needCust=false')
                    $cScaled = $true
                    # Client CoOp mirror runs on Client Raccoon (when Host is Exterminator); when Client is Exterminator, only Host Raccoon uses CoOp doors
                    if ($ExtermRole -eq 'Host' -and $scanC -match 'CoOpDoors=\[([^\]]+)\]') {
                        $cScaled = ($Matches[1] -notmatch 'isCoop=true,needCust=false')
                    }
                    $coopOk = ($numOk -and $hScaled -and $cScaled)
                }
                $cells['合作大门缩放'] = if ($coopOk) { "PASS (NumPlayers=1 | $coopDesc)" } else { "FAIL (H=[$scanH] C=[$scanC])" }

                # Test Tier-1 multi-floor alert pipeline (+380cm above Exterminator -> ↑楼上)
                $nhFA = Get-ResLen $qaDir 'host'
                Send-Qa $qaDir 'host' 'TEST_FLOOR_ALERT'
                $faRes = Wait-Qa $qaDir 'host' 'FLOOR_ALERT' 5 $nhFA
                [System.Threading.Thread]::Sleep(600)
                $actorLogPath = if ($ExtermRole -eq 'Client') { $info.ClientLog } else { $info.HostLog }
                $hTxtFA = Get-Content $info.HostLog -Raw -Encoding UTF8 -ErrorAction SilentlyContinue
                $aTxtFA = Get-Content $actorLogPath -Raw -Encoding UTF8 -ErrorAction SilentlyContinue
                $faOk = ($faRes -match 'ok=true') -and ($hTxtFA -match '\[Alerts\]') -and ($aTxtFA -match '↑楼上')
                $cells['楼层警报'] = if ($faOk) { "PASS ($faRes | floorTag=↑楼上)" } else { "FAIL ($faRes | hostAlert=$($hTxtFA -match '\[Alerts\]') actorFloor=$($aTxtFA -match '↑楼上'))" }
            }
        }

        if ($Mode -eq 'CapZ') {
            # Also sample movement smoothness in CapZ mode
            $na = Get-ResLen $qaDir $actorRole
            Send-Qa $qaDir $actorRole 'MOVE_SAMPLE'
            $mv = Wait-Qa $qaDir $actorRole 'MOVESAMPLE' 6 $na
            Write-Host "  [MOVE] $mv"
            $mvOk = ($mv -match 'maxStep=([0-9\.]+)' -and [double]$Matches[1] -lt 140.0 -and $mv -match 'maxZJump=([0-9\.]+)' -and [double]$Matches[1] -lt 90.0)
            $cells['跑动/冲刺/被扑脸'] = if ($mvOk) { "PASS ($mv)" } else { "FAIL ($mv)" }
        }

        if ($Mode -eq 'Flashlight' -or $Mode -eq 'Full' -or $Mode -eq 'MapAudit') {
            $na = Get-ResLen $qaDir $actorRole; Send-Qa $qaDir $actorRole 'FLASHLIGHT INIT'
            $flInit = Wait-Qa $qaDir $actorRole 'FLASHLIGHT\[' 5 $na

            # Toggle OFF
            $na = Get-ResLen $qaDir $actorRole; Send-Qa $qaDir $actorRole 'EXEC dgex light'; $null = Wait-Qa $qaDir $actorRole 'EXEC\[' 5 $na
            [System.Threading.Thread]::Sleep(600)
            # Run a montage skill (emote 1) to confirm flashlight STAYS OFF after montage (and keep rage off-cooldown)!
            $na = Get-ResLen $qaDir $actorRole; Send-Qa $qaDir $actorRole 'EXEC dgex emote 1'; $null = Wait-Qa $qaDir $actorRole 'EXEC\[' 5 $na
            [System.Threading.Thread]::Sleep(1400)

            $nh = Get-ResLen $qaDir 'host'; $nc = Get-ResLen $qaDir 'client'
            Send-Qa $qaDir 'host' 'FLASHLIGHT OFF_CHECK'; Send-Qa $qaDir 'client' 'FLASHLIGHT OFF_CHECK'
            $flOffH = Wait-Qa $qaDir 'host' 'FLASHLIGHT\[' 5 $nh
            $flOffC = Wait-Qa $qaDir 'client' 'FLASHLIGHT\[' 5 $nc
            Take-Shot $qaDir $runDir '02_flashlight_off' $ExtermRole | Out-Null

            # Toggle back ON
            $na = Get-ResLen $qaDir $actorRole; Send-Qa $qaDir $actorRole 'EXEC dgex light'; $null = Wait-Qa $qaDir $actorRole 'EXEC\[' 5 $na
            [System.Threading.Thread]::Sleep(700)
            $nh = Get-ResLen $qaDir 'host'; $nc = Get-ResLen $qaDir 'client'
            Send-Qa $qaDir 'host' 'FLASHLIGHT ON_CHECK'; Send-Qa $qaDir 'client' 'FLASHLIGHT ON_CHECK'
            $flOnH = Wait-Qa $qaDir 'host' 'FLASHLIGHT\[' 5 $nh
            $flOnC = Wait-Qa $qaDir 'client' 'FLASHLIGHT\[' 5 $nc
            Take-Shot $qaDir $runDir '03_flashlight_on' $ExtermRole | Out-Null

            $offGood = ($flOffH -match 'lightVis=false' -and $flOffC -match 'lightVis=false')
            $onGood  = ($flOnH -match 'lightVis=true' -and $flOnC -match 'lightVis=true')
            $cells['手电'] = if ($offGood -and $onGood) { "PASS (OffH=[$flOffH] OffC=[$flOffC] OnC=[$flOnC])" } else { "FAIL (OffH=[$flOffH] OffC=[$flOffC] OnH=[$flOnH] OnC=[$flOnC])" }
        }

        if ($Mode -eq 'Combat' -or $Mode -eq 'Full' -or $Mode -eq 'MapAudit') {
            $enemyRole = if ($ExtermRole -eq 'Client') { 'host' } else { 'client' }

            if ($Mode -eq 'Full' -or $Mode -eq 'MapAudit') {
                # Kick door (BEFORE combat ends the match! Host-First -> exact Client TELEPORT_LOCAL sync!)
                $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'PLACE_NEAR_DOOR'
                $pd = Wait-Qa $qaDir 'host' 'PLACE_DOOR' 5 $nh
                Sync-HostTeleportToClient $qaDir $pd ($actorRole -eq 'client') 'driver'
                [System.Threading.Thread]::Sleep(150)
                $na = Get-ResLen $qaDir $actorRole; Send-Qa $qaDir $actorRole 'EXEC dgex kick'; $null = Wait-Qa $qaDir $actorRole 'EXEC\[' 5 $na
                [System.Threading.Thread]::Sleep(900)
                $hTxt = Get-Content $info.HostLog -Raw -Encoding UTF8 -ErrorAction SilentlyContinue
                $cells['踢门'] = if (($pd -match 'PLACE_DOOR ok=true') -and ($hTxt -match '\[Kick\]')) { "PASS ($pd)" } else { "FAIL ($pd)" }

                # Emote menu (verify emote 2 as well as emote 1 from flashlight check)
                $na = Get-ResLen $qaDir $actorRole; Send-Qa $qaDir $actorRole 'EXEC dgex emote 2'; $null = Wait-Qa $qaDir $actorRole 'EXEC\[' 5 $na
                [System.Threading.Thread]::Sleep(800)
                $hTxt = Get-Content $info.HostLog -Raw -Encoding UTF8 -ErrorAction SilentlyContinue
                $cells['动作菜单'] = if ($hTxt -match '\[Emote\] \[(1|2)\].*ok=true') { 'PASS' } else { 'FAIL (no [Emote] ok=true log)' }
            }

            # Move Exterminator onto flat open ground (480cm from cage, outside 380cm auto-jail radius) for Move/Rage/Item/Combat!
            $nh0 = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'BRING_NEAR_CAGE 480'
            $bc0 = Wait-Qa $qaDir 'host' 'BRING_CAGE' 5 $nh0
            Sync-HostTeleportToClient $qaDir $bc0 ($actorRole -eq 'client') 'driver'

            # Movement + Face-latch + Rage shake-off + Item Pickup/Throw (Full/MapAudit mode, on open flat ground!)
            if ($Mode -eq 'Full' -or $Mode -eq 'MapAudit') {
                $na = Get-ResLen $qaDir $actorRole; Send-Qa $qaDir $actorRole 'MOVE_SAMPLE'
                $mv = Wait-Qa $qaDir $actorRole 'MOVESAMPLE' 6 $na
                $mvOk = ($mv -match 'totalDist=([0-9\.]+)' -and [double]$Matches[1] -ge 10.0 -and $mv -match 'maxStep=([0-9\.]+)' -and [double]$Matches[1] -lt 140.0 -and $mv -match 'maxZJump=([0-9\.]+)' -and [double]$Matches[1] -lt 90.0)

                # Simulate face latch and shake off with dgex rage!
                $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'SIMULATE_FACE_LATCH'; $fls = Wait-Qa $qaDir 'host' 'FACE_LATCH' 5 $nh
                [System.Threading.Thread]::Sleep(250)
                $na = Get-ResLen $qaDir $actorRole; Send-Qa $qaDir $actorRole 'EXEC dgex rage'; $null = Wait-Qa $qaDir $actorRole 'EXEC\[' 5 $na
                [System.Threading.Thread]::Sleep(700)
                $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'CHECK_FACE_LATCH'; $flEnd = Wait-Qa $qaDir 'host' 'FACE_LATCH_STATE' 5 $nh
                $hTxtR = Get-Content $info.HostLog -Raw -Encoding UTF8 -ErrorAction SilentlyContinue
                $rageOk = ($flEnd -match 'exAtt=false' -and ($hTxtR -match '暴怒挣脱成功' -or $hTxtR -match 'attached=true'))
                $cells['跑动/冲刺/被扑脸'] = if ($mvOk -and ($fls -match 'ok=true')) { "PASS ($mv | $flEnd)" } else { "FAIL ($mv | $fls | $flEnd)" }
                $cells['暴怒挣脱'] = if ($rageOk) { "PASS ($flEnd)" } else { "FAIL ($fls | $flEnd)" }
                [System.Threading.Thread]::Sleep(900)

                # Pickup & Throw a real physics item on flat open ground!
                $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'PLACE_NEAR_ITEM'; $pi = Wait-Qa $qaDir 'host' 'PLACE_ITEM' 5 $nh
                [System.Threading.Thread]::Sleep(400)
                $na = Get-ResLen $qaDir $actorRole; Send-Qa $qaDir $actorRole 'EXEC dgex pickup'; $null = Wait-Qa $qaDir $actorRole 'EXEC\[' 5 $na
                [System.Threading.Thread]::Sleep(800)
                $na = Get-ResLen $qaDir $actorRole; Send-Qa $qaDir $actorRole 'EXEC dgex throw'; $null = Wait-Qa $qaDir $actorRole 'EXEC\[' 5 $na
                [System.Threading.Thread]::Sleep(800)
                $hTxt = Get-Content $info.HostLog -Raw -Encoding UTF8 -ErrorAction SilentlyContinue
                $pickOk = ($hTxt -match '捡起物品|已捡起附近物品')
                $throwOk = ($hTxt -match '\[TRACE Y\] calling (Server_ThrowItem|ForceThrowItem_Int)')
                $cells['投掷'] = if (($pi -match 'PLACE_ITEM ok=true') -and $pickOk -and $throwOk) { "PASS ($pi | pick=$pickOk throw=$throwOk)" } else { "FAIL ($pi | pick=$pickOk throw=$throwOk)" }

                # Re-center Exterminator onto verified open combat spot (MOVE_SAMPLE may have walked up to a boundary wall!)
                $nh0b = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'BRING_NEAR_CAGE 480'
                $bc0b = Wait-Qa $qaDir 'host' 'BRING_CAGE' 5 $nh0b
                Sync-HostTeleportToClient $qaDir $bc0b ($actorRole -eq 'client') 'driver'
            }

            # Attack #1: Host-First teleport -> exact Client coordinate sync -> Native Knockdown!
            $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'PLACE_ENEMY 110'
            $pe1 = Wait-Qa $qaDir 'host' 'PLACE_ENEMY' 5 $nh
            $cbPre = Wait-Qa $qaDir 'host' 'COMBAT\[' 5 $nh
            if ($actorRole -eq 'client' -and $pe1 -match 'flipped=true' -and $pe1 -match 'yaw=([\-0-9\.]+)' -and $pe1 -match 'dpos=([\-0-9\.]+),([\-0-9\.]+),([\-0-9\.]+)') {
                $dyaw = $pe1 -replace '.*yaw=([\-0-9\.]+).*', '$1'
                $dxyz = ($pe1 -replace '.*dpos=([\-0-9\.]+,[.\-0-9]+,[.\-0-9]+).*', '$1') -split ','
                $ncF = Get-ResLen $qaDir 'client'
                Send-Qa $qaDir 'client' ("TELEPORT_LOCAL {0} {1} {2} {3}" -f $dxyz[0], $dxyz[1], $dxyz[2], $dyaw)
                $null = Wait-Qa $qaDir 'client' 'TELEPORT_LOCAL' 4 $ncF
                [System.Threading.Thread]::Sleep(120)
            }
            Sync-HostTeleportToClient $qaDir $pe1 ($enemyRole -eq 'client') 'enemy'

            $tAtk1 = [Diagnostics.Stopwatch]::StartNew()
            $na = Get-ResLen $qaDir $actorRole; Send-Qa $qaDir $actorRole 'EXEC dgex attack'; $null = Wait-Qa $qaDir $actorRole 'EXEC\[' 5 $na
            [System.Threading.Thread]::Sleep(320)
            $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'COMBAT AFTER_ATK1'; $cb1 = Wait-Qa $qaDir 'host' 'COMBAT\[' 5 $nh
            # Slower weapon windups (e.g. Map_Farm_02B Rake gadget=1) finish ~500-600ms; do one extra sample if still mid-windup
            if ($cb1 -and ($cb1 -notmatch 'rag=true') -and ($cb1 -notmatch 'rState=6')) {
                [System.Threading.Thread]::Sleep(320)
                $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'COMBAT AFTER_ATK1'; $cb1 = Wait-Qa $qaDir 'host' 'COMBAT\[' 5 $nh
            }
            # Trigger knockdown screenshot NON-BLOCKING so we NEVER burn 1s of the 3.25s KO window!
            $atkShotState = Start-ShotAsync $qaDir

            $hTxt = Get-Content $info.HostLog -Raw -Encoding UTF8 -ErrorAction SilentlyContinue
            $fallbackUsed = ($hTxt -match '\[AttackFallback\]')
            $atkHit = ($hTxt -match '命中目标 BP_Raccoon_C' -and ($cb1 -match 'rag=true' -or $cb1 -match 'rState=6') -and (-not $fallbackUsed))
            $cells['攻击'] = if ($atkHit) { "PASS (nativeNoFallback | $cb1)" } else { "FAIL (fallbackUsed=$fallbackUsed | $cb1)" }

            # Host-First APPROACH_ENEMY -> exact Client TELEPORT_LOCAL sync (with SmoothSync:Teleport()!)
            $doApproach = {
                $nhA = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'APPROACH_ENEMY 95'
                $apRes = Wait-Qa $qaDir 'host' 'APPROACH_ENEMY' 6 $nhA
                $null = Wait-Qa $qaDir 'host' 'COMBAT\[' 4 $nhA
                Sync-HostTeleportToClient $qaDir $apRes ($actorRole -eq 'client')
            }

            # Attack #2: Wait until flying ragdoll LANDS, approach on floor cleanly, clear 1.36s attack cooldown, & Grab!
            & $doApproach
            $rem1 = [int](1550 - $tAtk1.ElapsedMilliseconds)
            if ($rem1 -gt 0) { [System.Threading.Thread]::Sleep($rem1) }
            $na = Get-ResLen $qaDir $actorRole; Send-Qa $qaDir $actorRole 'EXEC dgex attack'; $null = Wait-Qa $qaDir $actorRole 'EXEC\[' 5 $na
            # Stitch the async knockdown screenshot while grab animation settles
            Complete-ShotAsync $atkShotState $runDir '04_attack_knockdown' $ExtermRole | Out-Null
            [System.Threading.Thread]::Sleep(900)
            $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'COMBAT AFTER_GRAB1'; $cbGrab1 = Wait-Qa $qaDir 'host' 'COMBAT\[' 5 $nh
            Take-Shot $qaDir $runDir '05_grab_carry' $ExtermRole | Out-Null
            $grab1Ok = ($cbGrab1 -match 'Carried=BP_Raccoon_C')
            $cells['抓起倒地浣熊'] = if ($grab1Ok) { "PASS ($cbGrab1)" } else { "FAIL ($cbGrab1)" }

            # Cage jail (Host-First -> exact Client TELEPORT_LOCAL sync!)
            $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'BRING_NEAR_CAGE'
            $bc = Wait-Qa $qaDir 'host' 'BRING_CAGE' 5 $nh
            Sync-HostTeleportToClient $qaDir $bc ($actorRole -eq 'client')
            [System.Threading.Thread]::Sleep(200)
            $na = Get-ResLen $qaDir $actorRole; Send-Qa $qaDir $actorRole 'EXEC dgex attack'; $null = Wait-Qa $qaDir $actorRole 'EXEC\[' 5 $na
            [System.Threading.Thread]::Sleep(1100)
            $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'COMBAT AFTER_CAGE'; $cbCage = Wait-Qa $qaDir 'host' 'COMBAT\[' 5 $nh
            Take-Shot $qaDir $runDir '06_caged' $ExtermRole | Out-Null
            $cageOk = ($cbCage -match 'cap=true' -and $cbCage -match 'Carried=nil')
            $cells['入笼'] = if ($cageOk) { "PASS ($cbCage)" } else { "FAIL ($cbCage | $bc)" }

            # 1v1 Self-Rescue + Move onto flat open ground (480cm from cage so raccoon is NEVER placed inside iron cage bars!) + Second Knockdown + Second Grab!
            $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'RELEASE_FROM_CAGE_1V1'; $null = Wait-Qa $qaDir 'host' 'COMBAT\[' 5 $nh
            [System.Threading.Thread]::Sleep(650)
            $nhR0 = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'BRING_NEAR_CAGE 480'
            $bcR0 = Wait-Qa $qaDir 'host' 'BRING_CAGE' 5 $nhR0
            Sync-HostTeleportToClient $qaDir $bcR0 ($actorRole -eq 'client') 'driver'

            $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'PLACE_ENEMY 110'
            $pe2 = Wait-Qa $qaDir 'host' 'PLACE_ENEMY' 5 $nh
            $null = Wait-Qa $qaDir 'host' 'COMBAT\[' 5 $nh
            if ($actorRole -eq 'client' -and $pe2 -match 'flipped=true' -and $pe2 -match 'yaw=([\-0-9\.]+)' -and $pe2 -match 'dpos=([\-0-9\.]+),([\-0-9\.]+),([\-0-9\.]+)') {
                $dyaw2 = $pe2 -replace '.*yaw=([\-0-9\.]+).*', '$1'
                $dxyz2 = ($pe2 -replace '.*dpos=([\-0-9\.]+,[.\-0-9]+,[.\-0-9]+).*', '$1') -split ','
                $ncF2 = Get-ResLen $qaDir 'client'
                Send-Qa $qaDir 'client' ("TELEPORT_LOCAL {0} {1} {2} {3}" -f $dxyz2[0], $dxyz2[1], $dxyz2[2], $dyaw2)
                $null = Wait-Qa $qaDir 'client' 'TELEPORT_LOCAL' 4 $ncF2
                [System.Threading.Thread]::Sleep(120)
            }
            Sync-HostTeleportToClient $qaDir $pe2 ($enemyRole -eq 'client') 'enemy'

            $tAtk2 = [Diagnostics.Stopwatch]::StartNew()
            $na = Get-ResLen $qaDir $actorRole; Send-Qa $qaDir $actorRole 'EXEC dgex attack'; $null = Wait-Qa $qaDir $actorRole 'EXEC\[' 5 $na
            [System.Threading.Thread]::Sleep(450)
            & $doApproach
            $rem2 = [int](1550 - $tAtk2.ElapsedMilliseconds)
            if ($rem2 -gt 0) { [System.Threading.Thread]::Sleep($rem2) }
            $na = Get-ResLen $qaDir $actorRole; Send-Qa $qaDir $actorRole 'EXEC dgex attack'; $null = Wait-Qa $qaDir $actorRole 'EXEC\[' 5 $na
            [System.Threading.Thread]::Sleep(1100)
            $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'COMBAT AFTER_REGRAB'; $cbGrab2 = Wait-Qa $qaDir 'host' 'COMBAT\[' 5 $nh
            Take-Shot $qaDir $runDir '07_regrab_after_rescue' $ExtermRole | Out-Null
            $hTxt2 = Get-Content $info.HostLog -Raw -Encoding UTF8 -ErrorAction SilentlyContinue
            $selfRescued = ($hTxt2 -match '单人浣熊已自救出笼')
            $grab2Ok = ($selfRescued -and ($cbGrab2 -match 'Carried=BP_Raccoon_C' -or $cbGrab2 -match 'cap=true'))
            $cells['1v1 自救后再抓'] = if ($grab2Ok) { "PASS (selfRescued=$selfRescued | $cbGrab2)" } else { "FAIL (selfRescued=$selfRescued | $cbGrab2)" }
        }

        if ($Mode -eq 'Full' -or $Mode -eq 'MapAudit') {
            # Settlement #1: Exterminator Win (ensure 2nd capture jails -> soloSelfRescueLives=0 -> RaccoonsLoseThisLevel!)
            if ($cbGrab2 -match 'Carried=BP_Raccoon_C') {
                $nhS1 = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'BRING_NEAR_CAGE'
                $bcS1 = Wait-Qa $qaDir 'host' 'BRING_CAGE' 5 $nhS1
                Sync-HostTeleportToClient $qaDir $bcS1 ($actorRole -eq 'client') 'driver'
                [System.Threading.Thread]::Sleep(300)
                $na = Get-ResLen $qaDir $actorRole; Send-Qa $qaDir $actorRole 'EXEC dgex attack'; $null = Wait-Qa $qaDir $actorRole 'EXEC\[' 5 $na
            }
            [System.Threading.Thread]::Sleep(2000)
            $nhM1 = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'MATCH_END_STATE'; $me1 = Wait-Qa $qaDir 'host' 'MATCH_END' 5 $nhM1
            $hTxtW = Get-Content $info.HostLog -Raw -Encoding UTF8 -ErrorAction SilentlyContinue
            $extermWinOk = (($me1 -match 'lost=true') -or ($hTxtW -match 'RaccoonsLoseThisLevel ok=true' -or $hTxtW -match '灭杀员获胜'))

            # Retry Mission SeamlessTravel right after Exterminator Win while possessed!
            $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'RETRY_MISSION'; $null = Wait-Qa $qaDir 'host' 'RETRY_' 6 $nh
            [System.Threading.Thread]::Sleep(11000)
            $hAlive = (Get-Process -Id $hPid -ErrorAction SilentlyContinue) -ne $null
            $cAlive = (Get-Process -Id $cPid -ErrorAction SilentlyContinue) -ne $null
            $racWinOk = $false
            if ($hAlive -and $cAlive) {
                $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'STATUS'; $stPost = Wait-Qa $qaDir 'host' 'STATUS' 5 $nh
                Take-Shot $qaDir $runDir '08_after_retry' $ExtermRole | Out-Null
                $cells['结算后重试'] = if ($stPost -match $MapName -and $stPost -match 'Players=2') { "PASS ($stPost)" } else { "FAIL ($stPost)" }

                # Settlement #2: Re-possess on retried round -> trigger RaccoonsWinThisLevel()!
                $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'SPAWN_RACCOONS'; $null = Wait-Qa $qaDir 'host' 'SPAWN_RACCOONS=' 6 $nh
                [System.Threading.Thread]::Sleep(1200)
                $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'LOAD_MISSION_AND_ARRIVE'; $null = Wait-Qa $qaDir 'host' 'MISSION_ARRIVE' 6 $nh
                $swA2 = [Diagnostics.Stopwatch]::StartNew()
                while ($swA2.Elapsed.TotalSeconds -lt 15) {
                    [System.Threading.Thread]::Sleep(1500)
                    $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'STATUS'
                    $stA2 = Wait-Qa $qaDir 'host' 'STATUS' 4 $nh
                    if ($stA2 -match 'Arrived=true') { break }
                }
                [System.Threading.Thread]::Sleep(1500)
                $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'EXEC dgex stop'; $null = Wait-Qa $qaDir 'host' 'EXEC\[' 5 $nh
                [System.Threading.Thread]::Sleep(500)
                if ($ExtermRole -eq 'Client') {
                    $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'EXEC dgex next'; $null = Wait-Qa $qaDir 'host' 'EXEC\[' 5 $nh
                    [System.Threading.Thread]::Sleep(400)
                }
                $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'EXEC dgex toggle'; $null = Wait-Qa $qaDir 'host' 'EXEC\[' 5 $nh
                [System.Threading.Thread]::Sleep(2500)

                $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'TRIGGER_RACCOON_WIN'; $rwRes = Wait-Qa $qaDir 'host' 'RACCOON_WIN' 5 $nh
                [System.Threading.Thread]::Sleep(2000)
                $nhM2 = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'MATCH_END_STATE'; $me2 = Wait-Qa $qaDir 'host' 'MATCH_END' 5 $nhM2
                $hAlive = (Get-Process -Id $hPid -ErrorAction SilentlyContinue) -ne $null
                $cAlive = (Get-Process -Id $cPid -ErrorAction SilentlyContinue) -ne $null
                $hTxtRW = Get-Content $info.HostLog -Raw -Encoding UTF8 -ErrorAction SilentlyContinue
                $racWinOk = ($hAlive -and $cAlive -and ($rwRes -match 'ok=true') -and (($me2 -match 'won=true') -or ($hTxtRW -match 'RaccoonsWinThisLevel ok=true')))
            } else {
                $cells['结算后重试'] = "FAIL (HostAlive=$hAlive ClientAlive=$cAlive)"
            }
            $cells['胜负两种结算'] = if ($extermWinOk -and $racWinOk) { "PASS (extermWin=$extermWinOk [$me1] racWin=$racWinOk [$me2])" } else { "FAIL (extermWin=$extermWinOk [$me1] racWin=$racWinOk [$me2])" }

            # Disconnect to MainMenu & Rejoin while possessed!
            if ($hAlive -and $cAlive) {
                $nc = Get-ResLen $qaDir 'client'; Send-Qa $qaDir 'client' 'LEAVE_TO_MAINMENU'; $null = Wait-Qa $qaDir 'client' 'LEAVE_MENU' 5 $nc
                [System.Threading.Thread]::Sleep(4500)
                $nc = Get-ResLen $qaDir 'client'; Send-Qa $qaDir 'client' 'REJOIN_HOST'; $null = Wait-Qa $qaDir 'client' 'REJOIN' 5 $nc
                $rejoinOk = $false
                $swR = [Diagnostics.Stopwatch]::StartNew()
                while ($swR.Elapsed.TotalSeconds -lt 18) {
                    [System.Threading.Thread]::Sleep(2000)
                    $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'STATUS'
                    $stR = Wait-Qa $qaDir 'host' 'STATUS' 4 $nh
                    if (($stR -match $MapName -or $stR -match 'Map_Lobby') -and $stR -match 'Players=2') { $rejoinOk = $true; break }
                }
                $cells['灭杀员中途退回菜单再进'] = if ($rejoinOk) { "PASS (rejoined: $stR)" } else { "FAIL (rejoin timeout: $stR)" }
            } else {
                $cells['灭杀员中途退回菜单再进'] = 'FAIL (prior crash)'
            }
        }
    } catch {
        Write-Host "  [RUN-ERROR] $_" -ForegroundColor Red
        $cells['_EXCEPTION'] = "FAIL ($_)"
    } finally {
        if ($info) {
            if ($info.HostPid)   { Stop-Process -Id $info.HostPid   -Force -ErrorAction SilentlyContinue }
            if ($info.ClientPid) { Stop-Process -Id $info.ClientPid -Force -ErrorAction SilentlyContinue }
            [System.Threading.Thread]::Sleep(600)
            if (Test-Path $info.HostLog)   { Copy-Item $info.HostLog   (Join-Path $runDir 'Host_UE4SS.log')   -Force }
            if (Test-Path $info.ClientLog) { Copy-Item $info.ClientLog (Join-Path $runDir 'Client_UE4SS.log') -Force }
        }
        foreach ($rn in @('Host', 'Client')) {
            $qaModDir = Join-Path $MirrorRoot "$rn\RaccoonGame\Binaries\Win64\ue4ss\Mods\DualAutoQA"
            if (Test-Path $qaModDir) { Remove-Item $qaModDir -Recurse -Force -ErrorAction SilentlyContinue }
        }
    }

    # Audit logs & crash dumps
    $reqVC = ($ExtermRole -eq 'Client')
    $audit = & $LogCheckPs1 -RunDir $runDir -MirrorRoot $MirrorRoot -ExpectedVersion $Version -RequireVersionCheck:$reqVC

    $allCellsPass = $audit.Passed
    foreach ($k in $cells.Keys) {
        $v = $cells[$k]
        $color = if ($v -like 'PASS*') { 'Green' } else { 'Red' }
        Write-Host ("  [{0}] {1}: {2}" -f ($v.Split(' ')[0]), $k, $v) -ForegroundColor $color
        if ($v -notlike 'PASS*') { $allCellsPass = $false }
    }

    return [PSCustomObject]@{
        RunKey = $runKey
        Role   = $ExtermRole
        Map    = $MapName
        Iter   = $IterIdx
        RunDir = $runDir
        Passed = $allCellsPass
        Audit  = $audit
        Cells  = $cells
    }
}

# Run requested matrix (with guaranteed clumsy cleanup!)
$results = @()
try {
    Start-ClumsyNetProfile
    for ($r = 1; $r -le $Repeat; $r++) {
        foreach ($m in $Maps) {
            foreach ($role in $Roles) {
                $results += Invoke-OneMatch -ExtermRole $role -MapName $m -IterIdx $r
            }
        }
    }
} finally {
    if ($NetProfile -ne '0ms') { Stop-ClumsyNetProfile }
}

# Write Markdown summary
$md = New-Object System.Text.StringBuilder
[void]$md.AppendLine("# Matrix Run Summary (v$Version | Mode=$Mode | Net=$NetProfile | $ts)")
if ($NetProfile -ne '0ms') {
    [void]$md.AppendLine("Clumsy profile: filter=``outbound and loopback and (udp.DstPort == 7777 or udp.SrcPort == 7777)``, lag=${ClumsyLagMs}ms/dir, drop=${ClumsyDropPct}%/dir")
}
[void]$md.AppendLine('')
[void]$md.AppendLine('| Run | Role | Map | Audit | Overall | Failed Cells |')
[void]$md.AppendLine('|---|---|---|---|---|---|')
$overallPass = $true
foreach ($res in $results) {
    $fails = @()
    foreach ($k in $res.Cells.Keys) {
        if ($res.Cells[$k] -notlike 'PASS*') { $fails += "${k}: $($res.Cells[$k])" }
    }
    if (-not $res.Passed) { $overallPass = $false }
    $failText = if ($fails.Count -gt 0) { $fails -join '; ' } else { 'None' }
    [void]$md.AppendLine("| $($res.RunKey) | $($res.Role) | $($res.Map) | $(if($res.Audit.Passed){'PASS'}else{'FAIL'}) | $(if($res.Passed){'PASS'}else{'FAIL'}) | $failText |")
}
$summaryPath = Join-Path $SuiteDir 'SUMMARY.md'
[System.IO.File]::WriteAllText($summaryPath, $md.ToString(), [System.Text.Encoding]::UTF8)

Write-Host "`n==== MATRIX SUITE FINISHED: OverallPass=$overallPass ====" -ForegroundColor $(if($overallPass){'Green'}else{'Red'})
Write-Host "Summary: $summaryPath" -ForegroundColor Cyan
if (-not $overallPass) { exit 1 }
exit 0
