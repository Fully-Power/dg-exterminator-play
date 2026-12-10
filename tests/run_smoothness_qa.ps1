param(
    [string[]]$Maps = @('Map_Farm_01', 'Map_Hideout_01'),
    [string[]]$NetProfiles = @('0ms', '120ms'),
    [int]$Repeat = 1,
    [double]$SampleSec = 6.0,
    [int]$ClumsyLagMs = 60,
    [double]$ClumsyDropPct = 1.0,
    [switch]$RecordClip,
    [string]$RunLabel = 'v083_smoothness'
)

Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
$ErrorActionPreference = 'Continue'

$Maps        = @($Maps        | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' })
$NetProfiles = @($NetProfiles | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' })

$TestsDir   = Split-Path -Parent $MyInvocation.MyCommand.Path
$Ws         = Split-Path -Parent $TestsDir
$SrcScripts = Join-Path $Ws 'Scripts'
$QaSrc      = Join-Path $TestsDir 'DualAutoQA\Scripts\main.lua'
$GameRoot   = 'F:\Program Files (x86)\Steam\steamapps\common\Dumpster Gang'
$GameWin64  = Join-Path $GameRoot 'RaccoonGame\Binaries\Win64'
$GameUe4ss  = Join-Path $GameWin64 'ue4ss'
$MirrorRoot = 'F:\DumpsterGangTools\DualTest'
$FfmpegExe  = 'F:\Program Files\EVCapture\ffmpeg.exe'

$cfgText = [System.IO.File]::ReadAllText((Join-Path $Ws 'Scripts\config.lua'), [System.Text.Encoding]::UTF8)
$Version = if ($cfgText -match 'version\s*=\s*"([^"]+)"') { $Matches[1] } else { 'unknown' }

$ts = Get-Date -Format 'yyyyMMdd_HHmmss'
$SuiteDir = Join-Path $TestsDir ("evidence\v{0}\{1}_{2}" -f $Version, $RunLabel, $ts)
New-Item -ItemType Directory -Path $SuiteDir -Force | Out-Null

Add-Type -ReferencedAssemblies @('System.Drawing') -TypeDefinition @"
using System;
using System.Text;
using System.Collections.Generic;
using System.Runtime.InteropServices;

public class SmoothWinUtil {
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
function Start-Clumsy {
    param([string]$Profile)
    if ($Profile -eq '0ms') { return }
    $clumsyDir = 'F:\DumpsterGangTools\clumsy'
    $clumsyExe = Join-Path $clumsyDir 'clumsy.exe'
    if (-not (Test-Path $clumsyExe)) { throw "clumsy.exe not found at $clumsyExe" }
    Get-Process -Name 'clumsy' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    [System.Threading.Thread]::Sleep(300)
    $filter = 'outbound and loopback and (udp.DstPort == 7777 or udp.SrcPort == 7777)'
    $dropStr = [string]::Format([System.Globalization.CultureInfo]::InvariantCulture, '{0:0.0}', $ClumsyDropPct)
    $argsStr = "--filter `"$filter`" --lag on --lag-outbound on --lag-inbound off --lag-time $ClumsyLagMs --drop on --drop-outbound on --drop-inbound off --drop-chance $dropStr"
    $script:ClumsyProc = Start-Process -FilePath $clumsyExe -ArgumentList $argsStr -WorkingDirectory $clumsyDir -PassThru
    [System.Threading.Thread]::Sleep(1500)
    $txt = [SmoothWinUtil]::GetProcessWindowTexts([uint32]$script:ClumsyProc.Id)
    if ($txt -notmatch 'Started filtering') {
        Stop-Clumsy
        throw "clumsy failed to start filtering! [$txt]"
    }
    Write-Host ("  [CLUMSY] Active: lag={0}ms/dir drop={1}%/dir (port 7777 only)" -f $ClumsyLagMs, $dropStr) -ForegroundColor Magenta
}

function Stop-Clumsy {
    if ($script:ClumsyProc) {
        try { if (-not $script:ClumsyProc.HasExited) { Stop-Process -Id $script:ClumsyProc.Id -Force -ErrorAction SilentlyContinue } } catch {}
        $script:ClumsyProc = $null
    }
    Get-Process -Name 'clumsy' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
}

function Stop-MirrorProcs {
    $existing = Get-Process -Name 'RaccoonGame-Win64-Shipping' -ErrorAction SilentlyContinue
    foreach ($p in $existing) {
        $pPath = $null
        try { $pPath = $p.Path } catch {}
        if ($pPath -and $pPath.StartsWith($MirrorRoot, [System.StringComparison]::OrdinalIgnoreCase)) {
            Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
        }
    }
}

function Cleanup-QaProbes {
    foreach ($r in @('Host', 'Client')) {
        $modsDir = Join-Path $MirrorRoot ("{0}\RaccoonGame\Binaries\Win64\ue4ss\Mods" -f $r)
        $qaDir = Join-Path $modsDir 'DualAutoQA'
        if (Test-Path $qaDir) { Remove-Item $qaDir -Recurse -Force -ErrorAction SilentlyContinue }
        $modsTxt = Join-Path $modsDir 'mods.txt'
        if (Test-Path $modsTxt) { Set-Content -Path $modsTxt -Value "DGExterminatorPlay : 1`r`n" -Encoding ASCII }
    }
}

function Read-SharedUtf8Text {
    param([string]$Path)
    if (-not (Test-Path $Path)) { return '' }
    try {
        $fs = New-Object System.IO.FileStream($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
        try {
            $sr = New-Object System.IO.StreamReader($fs, [System.Text.Encoding]::UTF8)
            try { return $sr.ReadToEnd() } finally { $sr.Dispose() }
        } finally { $fs.Dispose() }
    } catch { return '' }
}

function Get-ResLen {
    param([string]$QaDir, [string]$Slot)
    $f = Join-Path $QaDir ("res_{0}.txt" -f $Slot.ToLower())
    if (-not (Test-Path $f)) { return 0 }
    return (Get-Content $f -ErrorAction SilentlyContinue | Measure-Object -Line).Lines
}

function Send-Qa {
    param([string]$QaDir, [string]$Slot, [string]$Cmd)
    $f   = Join-Path $QaDir ("cmd_{0}.txt" -f $Slot.ToLower())
    $tmp = Join-Path $QaDir ("cmd_{0}.tmp" -f $Slot.ToLower())
    [System.IO.File]::WriteAllText($tmp, $Cmd + "`n", [System.Text.Encoding]::ASCII)
    if (Test-Path $f) { Remove-Item $f -Force -ErrorAction SilentlyContinue }
    [System.IO.File]::Move($tmp, $f)
}

function Wait-Qa {
    param([string]$QaDir, [string]$Slot, [string]$Pattern, [int]$TimeoutSec, [int]$AfterLine)
    $f = Join-Path $QaDir ("res_{0}.txt" -f $Slot.ToLower())
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while ($sw.Elapsed.TotalSeconds -lt $TimeoutSec) {
        if (Test-Path $f) {
            $lines = @(Get-Content $f -ErrorAction SilentlyContinue)
            if ($lines.Count -gt $AfterLine) {
                for ($i = $AfterLine; $i -lt $lines.Count; $i++) {
                    if ($lines[$i] -match $Pattern) { return $lines[$i] }
                }
            }
        }
        [System.Threading.Thread]::Sleep(120)
    }
    return $null
}

function Find-NewestShot {
    param([string]$UserDir, [datetime]$SinceUtc)
    $sDir = Join-Path $UserDir 'Saved\Screenshots\Windows'
    if (-not (Test-Path $sDir)) { return $null }
    return (Get-ChildItem -Path $sDir -Filter '*.png' -ErrorAction SilentlyContinue |
        Where-Object { $_.LastWriteTimeUtc -ge $SinceUtc } |
        Sort-Object LastWriteTimeUtc -Descending |
        Select-Object -First 1)
}

function Stage-DualMirrors {
    $luaFiles = Get-ChildItem -Path $SrcScripts -Filter '*.lua' | Sort-Object Name
    foreach ($m in @('Host', 'Client')) {
        $gDir     = Join-Path $MirrorRoot $m
        $binDir   = Join-Path $gDir 'RaccoonGame\Binaries\Win64'
        $ue4ssDir = Join-Path $binDir 'ue4ss'
        $modsDir  = Join-Path $ue4ssDir 'Mods'
        $scrDir   = Join-Path $modsDir 'DGExterminatorPlay\Scripts'
        New-Item -ItemType Directory -Path $scrDir -Force | Out-Null

        # Sync scripts cleanly
        $existingLua = Get-ChildItem -Path $scrDir -Filter '*.lua' -ErrorAction SilentlyContinue
        $srcNames = @{}; foreach ($lf in $luaFiles) { $srcNames[$lf.Name] = $true }
        foreach ($el in $existingLua) { if (-not $srcNames.ContainsKey($el.Name)) { Remove-Item $el.FullName -Force } }
        foreach ($lf in $luaFiles) { Copy-Item -Path $lf.FullName -Destination (Join-Path $scrDir $lf.Name) -Force }

        # Stage DualAutoQA
        $qaModDir = Join-Path $modsDir 'DualAutoQA\Scripts'
        New-Item -ItemType Directory -Path $qaModDir -Force | Out-Null
        Copy-Item -Path $QaSrc -Destination (Join-Path $qaModDir 'main.lua') -Force
        Set-Content -Path (Join-Path $modsDir 'DualAutoQA\enabled.txt') -Value '' -Encoding ASCII
        Set-Content -Path (Join-Path $modsDir 'mods.txt') -Value "DGExterminatorPlay : 1`r`nDualAutoQA : 1`r`n" -Encoding ASCII

        # Configure 640x360 @ 60fps smooth dual-window profile for accurate 60Hz sampling!
        $uDir = Join-Path $MirrorRoot ("UserData\Smooth_{0}" -f $m)
        $cfgDir = Join-Path $uDir 'Saved\Config\Windows'
        New-Item -ItemType Directory -Path $cfgDir -Force | Out-Null
        $gus = @"
[ScalabilityGroups]
sg.ResolutionQuality=65
sg.ViewDistanceQuality=1
sg.AntiAliasingQuality=0
sg.ShadowQuality=0
sg.GlobalIlluminationQuality=0
sg.ReflectionQuality=0
sg.PostProcessQuality=0
sg.TextureQuality=1
sg.EffectsQuality=0
sg.FoliageQuality=0
sg.ShadingQuality=0
sg.LandscapeQuality=0

[/Script/Engine.GameUserSettings]
bUseVSync=False
bUseDynamicResolution=False
ResolutionSizeX=640
ResolutionSizeY=360
LastUserConfirmedResolutionSizeX=640
LastUserConfirmedResolutionSizeY=360
FullscreenMode=2
LastConfirmedFullscreenMode=2
PreferredFullscreenMode=2
Version=5
AudioQualityLevel=0
LastConfirmedAudioQualityLevel=0
FrameRateLimit=60.000000
bUseHDRDisplayOutput=False
"@
        Set-Content -Path (Join-Path $cfgDir 'GameUserSettings.ini') -Value $gus -Encoding ASCII

        Remove-Item (Join-Path $ue4ssDir 'UE4SS.log') -Force -ErrorAction SilentlyContinue
        Get-ChildItem -Path $binDir -Filter '*.dmp' -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
    }
}

function Get-Percentile {
    param([double[]]$Values, [double]$Pct)
    if ($null -eq $Values -or $Values.Count -eq 0) { return 0.0 }
    $sorted = @($Values | Sort-Object)
    $idx = [math]::Min($sorted.Count - 1, [math]::Max(0, [int][math]::Floor(($Pct / 100.0) * ($sorted.Count - 1))))
    return [math]::Round($sorted[$idx], 2)
}

function Parse-Vec3 {
    param([string]$Text, [string]$Key)
    if ($Text -match ("{0}=\(([\-0-9\.]+),([\-0-9\.]+),([\-0-9\.]+)\)" -f $Key)) {
        return @{ X = [double]$Matches[1]; Y = [double]$Matches[2]; Z = [double]$Matches[3] }
    }
    return $null
}

function Analyze-SmoothnessCsv {
    param([string]$ClientCsv, [string]$HostCsv, [string]$NetProfile)
    $cRows = @(Import-Csv -Path $ClientCsv)
    if ($cRows.Count -lt 30) {
        return [pscustomobject]@{ Pass = $false; Summary = "Insufficient samples ($($cRows.Count))" }
    }
    $dts      = New-Object System.Collections.Generic.List[double]
    $stepsXY  = New-Object System.Collections.Generic.List[double]
    $stepsZ   = New-Object System.Collections.Generic.List[double]
    $armSpikes = 0
    $yawSpikes = 0
    $rubberbands = 0
    $zOscCount = 0
    $animFlickers = 0
    $maxRelZDrift = 0.0
    $totalDist = 0.0

    $prevDzSigned = 0.0
    $animLowStreak = 0
    $animWasHigh = $false

    for ($i = 1; $i -lt $cRows.Count; $i++) {
        $r = $cRows[$i]
        $prev = $cRows[$i - 1]
        $dt = [double]$r.dt_ms
        $sxy = [double]$r.step_xy
        $sz = [double]$r.step_z
        $rev = [int]$r.rev_flag
        $vel = [double]$r.vel_xy
        $aspd = [double]$r.anim_spd
        $dArm = [double]$r.d_arm
        $dYaw = [double]$r.d_yaw
        $relZ = [double]$r.rel_z

        $dts.Add($dt)
        $stepsXY.Add($sxy)
        $stepsZ.Add($sz)
        $totalDist += $sxy

        if ($rev -eq 1) { $rubberbands++ }
        if ($dArm -gt 20.0) { $armSpikes++ }
        if ($dYaw -gt 25.0) { $yawSpikes++ }
        if ($relZ -gt -500.0) {
            $rd = [math]::Abs($relZ - 5.6)
            if ($rd -gt $maxRelZDrift) { $maxRelZDrift = $rd }
        }

        # High-frequency Z oscillation: sign flips with >= 3.0cm amplitude back-to-back
        $dzSigned = ([double]$r.ez) - ([double]$prev.ez)
        if ([math]::Abs($dzSigned) -ge 3.0 -and [math]::Abs($prevDzSigned) -ge 3.0 -and (($dzSigned * $prevDzSigned) -lt 0)) {
            $zOscCount++
        }
        $prevDzSigned = $dzSigned

        # AnimBP Speed flicker while moving fast (350 <-> 0 <-> 350 within 3 frames)
        if ($vel -ge 160.0 -and $aspd -ge 0.0) {
            if ($aspd -ge 120.0) {
                if ($animWasHigh -and $animLowStreak -ge 1 -and $animLowStreak -le 3) {
                    $animFlickers++
                }
                $animWasHigh = $true
                $animLowStreak = 0
            } elseif ($aspd -le 15.0) {
                $animLowStreak++
            }
        }
    }

    # Host-vs-Client position drift (compare by nearest t_ms)
    $driftP95 = -1.0
    $driftP50 = -1.0
    if (Test-Path $HostCsv) {
        $hRows = @(Import-Csv -Path $HostCsv)
        if ($hRows.Count -ge 20) {
            $drifts = New-Object System.Collections.Generic.List[double]
            $hi = 0
            foreach ($cr in $cRows) {
                $ct = [double]$cr.t_ms
                while (($hi + 1) -lt $hRows.Count -and ([math]::Abs([double]$hRows[$hi + 1].t_ms - $ct) -le [math]::Abs([double]$hRows[$hi].t_ms - $ct))) {
                    $hi++
                }
                $hr = $hRows[$hi]
                if ([math]::Abs([double]$hr.t_ms - $ct) -le 60.0) {
                    $dx = ([double]$cr.ex) - ([double]$hr.ex)
                    $dy = ([double]$cr.ey) - ([double]$hr.ey)
                    $drifts.Add([math]::Sqrt($dx * $dx + $dy * $dy))
                }
            }
            if ($drifts.Count -ge 10) {
                $driftP50 = Get-Percentile -Values $drifts.ToArray() -Pct 50
                $driftP95 = Get-Percentile -Values $drifts.ToArray() -Pct 95
            }
        }
    }

    $dtP50 = Get-Percentile -Values $dts.ToArray() -Pct 50
    $dtP95 = Get-Percentile -Values $dts.ToArray() -Pct 95
    $dtP99 = Get-Percentile -Values $dts.ToArray() -Pct 99
    $dtMax = [math]::Round(($dts | Measure-Object -Maximum).Maximum, 1)
    $maxStepXY = [math]::Round(($stepsXY | Measure-Object -Maximum).Maximum, 1)
    $p95StepZ  = Get-Percentile -Values $stepsZ.ToArray() -Pct 95
    $hz = [math]::Round(1000.0 / [math]::Max(1.0, $dtP50), 1)
    $maxDriftGate = if ($NetProfile -eq '120ms') { 260.0 } else { 120.0 }

    $gatesOk = (
        $totalDist -ge 120.0 -and
        $rubberbands -eq 0 -and
        $maxStepXY -lt 85.0 -and
        $zOscCount -le 2 -and
        $yawSpikes -eq 0 -and
        $animFlickers -eq 0 -and
        $maxRelZDrift -lt 12.0 -and
        ($driftP95 -lt 0 -or $driftP95 -le $maxDriftGate)
    )

    $summary = ("n={0} ({1}Hz) dtP50/95/99/Max={2}/{3}/{4}/{5}ms | dist={6}cm maxStepXY={7}cm p95StepZ={8}cm | rubberband={9} zOsc={10} armSpikes={11} yawSpikes={12} animFlicker={13} relZDrift={14}cm | HC_DriftP50/95={15}/{16}cm" -f `
        $cRows.Count, $hz, $dtP50, $dtP95, $dtP99, $dtMax, [math]::Round($totalDist, 1), $maxStepXY, $p95StepZ, `
        $rubberbands, $zOscCount, $armSpikes, $yawSpikes, $animFlickers, [math]::Round($maxRelZDrift, 2), $driftP50, $driftP95)

    return [pscustomobject]@{
        Pass         = $gatesOk
        Summary      = $summary
        Rubberbands  = $rubberbands
        ZOsc         = $zOscCount
        AnimFlickers = $animFlickers
        YawSpikes    = $yawSpikes
        ArmSpikes    = $armSpikes
        MaxStepXY    = $maxStepXY
        DtP95        = $dtP95
        DtP99        = $dtP99
        DriftP95     = $driftP95
        RelZDrift    = [math]::Round($maxRelZDrift, 2)
    }
}

function Encode-ShotSequenceToMp4 {
    param([string]$UserDir, [datetime]$SinceUtc, [string]$OutMp4, [int]$Fps = 10)
    if (-not (Test-Path $FfmpegExe)) { return @{ Ok = $false; Reason = 'no_ffmpeg' } }
    $sDir = Join-Path $UserDir 'Saved\Screenshots\Windows'
    if (-not (Test-Path $sDir)) { return @{ Ok = $false; Reason = 'no_shot_dir' } }
    $frames = @(Get-ChildItem -Path $sDir -Filter '*.png' -ErrorAction SilentlyContinue |
        Where-Object { $_.LastWriteTimeUtc -ge $SinceUtc } |
        Sort-Object LastWriteTimeUtc)
    if ($frames.Count -lt 8) { return @{ Ok = $false; Reason = "too_few_frames($($frames.Count))" } }

    $tmpSeq = Join-Path (Split-Path -Parent $OutMp4) 'clip_frames_tmp'
    if (Test-Path $tmpSeq) { Remove-Item $tmpSeq -Recurse -Force -ErrorAction SilentlyContinue }
    New-Item -ItemType Directory -Path $tmpSeq -Force | Out-Null
    $idx = 0
    foreach ($fr in $frames) {
        $idx++
        Copy-Item -Path $fr.FullName -Destination (Join-Path $tmpSeq ("f_{0:D4}.png" -f $idx)) -Force
    }
    $inPat = Join-Path $tmpSeq 'f_%04d.png'
    $args = "-y -framerate $Fps -i `"$inPat`" -vf `"scale=trunc(iw/2)*2:trunc(ih/2)*2`" -c:v libx264 -preset fast -crf 22 -pix_fmt yuv420p `"$OutMp4`""
    $p = Start-Process -FilePath $FfmpegExe -ArgumentList $args -WindowStyle Hidden -Wait -PassThru
    Remove-Item $tmpSeq -Recurse -Force -ErrorAction SilentlyContinue
    if ($p.ExitCode -eq 0 -and (Test-Path $OutMp4)) {
        $szKB = [math]::Round((Get-Item $OutMp4).Length / 1KB, 1)
        return @{ Ok = $true; Frames = $frames.Count; SizeKB = $szKB }
    }
    return @{ Ok = $false; Reason = "ffmpeg_exit_$($p.ExitCode)" }
}

function Invoke-OneSmoothnessRun {
    param([string]$MapName, [string]$NetProfile, [int]$Iter)
    $tag = "{0}_{1}_r{2}" -f $MapName, $NetProfile, $Iter
    $runDir = Join-Path $SuiteDir $tag
    $qaDir  = Join-Path $runDir 'qa_ipc'
    New-Item -ItemType Directory -Path $qaDir -Force | Out-Null
    $tStart = [DateTime]::UtcNow
    $cells = [ordered]@{}
    $clipProc = $null

    Write-Host ""
    Write-Host ("================================================================") -ForegroundColor Cyan
    Write-Host ("  v{0} Option-A + 60Hz Smoothness QA: {1} | Net={2} | Run {3}/{4}" -f $Version, $MapName, $NetProfile, $Iter, $Repeat) -ForegroundColor Cyan
    Write-Host ("================================================================") -ForegroundColor Cyan

    Stop-MirrorProcs
    Stop-Clumsy
    [System.Threading.Thread]::Sleep(600)

    try {
        Stage-DualMirrors
        Start-Clumsy -Profile $NetProfile

        $readyFile = Join-Path $MirrorRoot 'host_ready.txt'
        Remove-Item $readyFile -Force -ErrorAction SilentlyContinue

        $env:SteamAppId           = '2870790'
        $env:SteamGameId          = '2870790'
        $env:DGEX_DUAL_AUTO       = '1'
        $env:DGEX_DUAL_MAP        = 'Map_Lobby'
        $env:DGEX_DUAL_READY_FILE = $readyFile
        $env:DGEX_DUAL_ADDR       = '127.0.0.1:7777'
        $env:DGEX_QA_DIR          = $qaDir

        $hBin = Join-Path $MirrorRoot 'Host\RaccoonGame\Binaries\Win64'
        $cBin = Join-Path $MirrorRoot 'Client\RaccoonGame\Binaries\Win64'
        $hUsr = Join-Path $MirrorRoot 'UserData\Smooth_Host'
        $cUsr = Join-Path $MirrorRoot 'UserData\Smooth_Client'

        $env:DGEX_DUAL_ROLE = 'HOST';   $env:DGEX_QA_SLOT = 'HOST'
        $null = Start-Process -FilePath (Join-Path $hBin 'RaccoonGame-Win64-Shipping.exe') -ArgumentList "-windowed -ResX=640 -ResY=360 -WinX=20 -WinY=40 -nosound -UserDir=`"$hUsr`"" -WorkingDirectory $hBin -PassThru
        Start-Sleep -Seconds 3
        $env:DGEX_DUAL_ROLE = 'CLIENT'; $env:DGEX_QA_SLOT = 'CLIENT'
        $null = Start-Process -FilePath (Join-Path $cBin 'RaccoonGame-Win64-Shipping.exe') -ArgumentList "-windowed -ResX=640 -ResY=360 -WinX=680 -WinY=40 -nosound -UserDir=`"$cUsr`"" -WorkingDirectory $cBin -PassThru
        foreach ($k in @('DGEX_DUAL_ROLE','DGEX_QA_SLOT','DGEX_DUAL_AUTO','DGEX_DUAL_MAP','DGEX_DUAL_READY_FILE','DGEX_DUAL_ADDR','DGEX_QA_DIR')) {
            Remove-Item "Env:$k" -ErrorAction SilentlyContinue
        }

        # 1. Wait Lobby Players=2
        $lobOk = $false; $sw = [Diagnostics.Stopwatch]::StartNew()
        while ($sw.Elapsed.TotalSeconds -lt 60) {
            $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'STATUS'
            $st = Wait-Qa $qaDir 'host' 'STATUS' 4 $nh
            if ($st -and $st -match 'Map_Lobby' -and $st -match 'Players=2\b') { $lobOk = $true; break }
            [System.Threading.Thread]::Sleep(1200)
        }
        if (-not $lobOk) { throw "Lobby timeout" }

        # 2. Depart Map -> Spawn Raccoons -> Force Arrival
        $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' ("DEPART {0}" -f $MapName); $null = Wait-Qa $qaDir 'host' 'DEPART_' 8 $nh
        $inMap = $false; $sw2 = [Diagnostics.Stopwatch]::StartNew()
        while ($sw2.Elapsed.TotalSeconds -lt 50) {
            [System.Threading.Thread]::Sleep(1800)
            $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'STATUS'; $sh = Wait-Qa $qaDir 'host' 'STATUS' 4 $nh
            $nc = Get-ResLen $qaDir 'client'; Send-Qa $qaDir 'client' 'STATUS'; $sc = Wait-Qa $qaDir 'client' 'STATUS' 4 $nc
            if ($sh -match [regex]::Escape($MapName) -and $sh -match 'Players=2\b' -and $sc -match [regex]::Escape($MapName) -and $sc -match 'Players=2\b') {
                $inMap = $true; break
            }
        }
        if (-not $inMap) { throw "Travel timeout to $MapName" }
        [System.Threading.Thread]::Sleep(2500)

        for ($try = 1; $try -le 3; $try++) {
            $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'SPAWN_RACCOONS'
            if (Wait-Qa $qaDir 'host' 'SPAWN_RACCOONS=' 8 $nh) { break }
            [System.Threading.Thread]::Sleep(1000)
        }
        [System.Threading.Thread]::Sleep(1200)
        $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'LOAD_MISSION_AND_ARRIVE'; $null = Wait-Qa $qaDir 'host' 'MISSION_ARRIVE' 8 $nh

        $arrived = $false; $sw3 = [Diagnostics.Stopwatch]::StartNew()
        while ($sw3.Elapsed.TotalSeconds -lt 25) {
            [System.Threading.Thread]::Sleep(1500)
            $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'STATUS'; $sh = Wait-Qa $qaDir 'host' 'STATUS' 4 $nh
            if ($sh -match 'Arrived=true' -and $sh -match 'Raccoons=2\b') { $arrived = $true; break }
        }
        if (-not $arrived) { throw "Exterminator arrival timeout" }
        [System.Threading.Thread]::Sleep(1000)

        # Record PRE-TAKEOVER Exterminator spawn location vs Client Raccoon spawn location!
        $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'GET_EXTERM_SPAWN'
        $preH = Wait-Qa $qaDir 'host' 'EXTERM_SPAWN\[HOST\]' 5 $nh
        $nc = Get-ResLen $qaDir 'client'; Send-Qa $qaDir 'client' 'GET_EXTERM_SPAWN'
        $preC = Wait-Qa $qaDir 'client' 'EXTERM_SPAWN\[CLIENT\]' 5 $nc
        $exSpawn = Parse-Vec3 -Text $preH -Key 'ex'
        $racSpawn = Parse-Vec3 -Text $preC -Key 'my'
        Write-Host ("  [PreTakeover] ExtermSpawn=({0},{1},{2}) | ClientRacSpawn=({3},{4},{5})" -f `
            $exSpawn.X, $exSpawn.Y, $exSpawn.Z, $racSpawn.X, $racSpawn.Y, $racSpawn.Z) -ForegroundColor DarkCyan

        # 3. Takeover Client as Exterminator!
        $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'EXEC dgex list'; $null = Wait-Qa $qaDir 'host' 'EXEC\[' 4 $nh
        [System.Threading.Thread]::Sleep(200)
        $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'EXEC dgex next'; $null = Wait-Qa $qaDir 'host' 'EXEC\[' 4 $nh
        [System.Threading.Thread]::Sleep(200)
        $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'EXEC dgex toggle'; $null = Wait-Qa $qaDir 'host' 'EXEC\[' 4 $nh
        [System.Threading.Thread]::Sleep(3200)

        # 4. Verify Option A: Remote Client warped to exact Exterminator takeover target & stayed there (zero snapback, zero sink!)
        $nc = Get-ResLen $qaDir 'client'; Send-Qa $qaDir 'client' 'GET_EXTERM_SPAWN'
        $postC = Wait-Qa $qaDir 'client' 'EXTERM_SPAWN\[CLIENT\]' 5 $nc
        $postMy = Parse-Vec3 -Text $postC -Key 'my'
        $nc = Get-ResLen $qaDir 'client'; Send-Qa $qaDir 'client' 'CAMCAP POST_WARP'
        $cc = Wait-Qa $qaDir 'client' 'CAMCAP\[POST_WARP\]' 6 $nc

        # Capture HighResShot of Client standing at Exterminator's spawn point!
        $shotStart = [DateTime]::UtcNow.AddSeconds(-1)
        Send-Qa $qaDir 'client' 'SHOT'
        [System.Threading.Thread]::Sleep(1800)
        $sf = Find-NewestShot -UserDir $cUsr -SinceUtc $shotStart
        if ($sf) { Copy-Item $sf.FullName (Join-Path $runDir '01_client_at_exterm_spawn.png') -Force }

        $hLogPre = Read-SharedUtf8Text -Path (Join-Path $MirrorRoot 'Host\RaccoonGame\Binaries\Win64\ue4ss\UE4SS.log')
        $cLogPre = Read-SharedUtf8Text -Path (Join-Path $MirrorRoot 'Client\RaccoonGame\Binaries\Win64\ue4ss\UE4SS.log')
        $warpTarget = $null
        if ($hLogPre -match '\[RemoteSpawn\] 已向客机 \[.+\] 发送原生位置传送至灭杀员进场点 \(([\-0-9\.]+),\s*([\-0-9\.]+),\s*([\-0-9\.]+)\)') {
            $warpTarget = @{ X = [double]$Matches[1]; Y = [double]$Matches[2]; Z = [double]$Matches[3] }
        }

        $d2Target = -1.0; $dzTarget = -1.0; $d2Rac = -1.0
        if ($warpTarget -and $postMy) {
            $d2Target = [math]::Round([math]::Sqrt([math]::Pow($postMy.X - $warpTarget.X, 2) + [math]::Pow($postMy.Y - $warpTarget.Y, 2)), 1)
            # warpTarget.Z is small-capsule floorZ+32; after +124.4 lift postMy.Z settles near floorZ+136 -> delta ~105cm!
            $dzTarget = [math]::Round([math]::Abs(($postMy.Z - 110.0) - $warpTarget.Z), 1)
        }
        if ($racSpawn -and $postMy) {
            $d2Rac = [math]::Round([math]::Sqrt([math]::Pow($postMy.X - $racSpawn.X, 2) + [math]::Pow($postMy.Y - $racSpawn.Y, 2)), 1)
        }
        $armOk  = ($cc -and $cc -match 'ArmLen=([0-9\.]+)' -and ([double]$Matches[1] -ge 360.0))
        $sinkOk = ($cc -and $cc -match 'sinkCm=([\-0-9\.]+)' -and ([double]$Matches[1] -le 15.0) -and ([double]$Matches[1] -ge -30.0))
        $warpPosOk = ($d2Target -ge 0 -and $d2Target -le 120.0 -and $dzTarget -le 65.0 -and $d2Rac -ge 350.0)
        $warpLogsOk = ($null -ne $warpTarget -and $cLogPre -match '\[RemoteSpawn\]\[Client\] 已完成客机进场点同步')

        $cells['1_OptionA_RemoteSpawnSync'] = if ($warpPosOk -and $armOk -and $sinkOk -and $warpLogsOk) {
            "PASS (d2Target=${d2Target}cm dzAdj=${dzTarget}cm d2OldRac=${d2Rac}cm logs=$warpLogsOk | $cc)"
        } else {
            "FAIL (warpPos=$warpPosOk d2Target=${d2Target}cm dzAdj=${dzTarget}cm d2OldRac=${d2Rac}cm armOk=$armOk sinkOk=$sinkOk logs=$warpLogsOk | $cc)"
        }
        Write-Host ("  [OptionA] {0}" -f $cells['1_OptionA_RemoteSpawnSync']) -ForegroundColor $(if ($cells['1_OptionA_RemoteSpawnSync'].StartsWith('PASS')) { 'Green' } else { 'Red' })

        # 5. Layer-1 Pure 60Hz Motion & Camera Smoothness Telemetry (NO screenshot I/O during CSV capture!)
        $cCsvName = 'smooth_client.csv'
        $hCsvName = 'smooth_host.csv'
        $nh = Get-ResLen $qaDir 'host'
        $nc = Get-ResLen $qaDir 'client'
        Send-Qa $qaDir 'host'   ("SMOOTH_SAMPLE {0} observe {1}" -f $SampleSec, $hCsvName)
        Send-Qa $qaDir 'client' ("SMOOTH_SAMPLE {0} drive {1}"   -f $SampleSec, $cCsvName)

        $cDone = Wait-Qa $qaDir 'client' 'SMOOTH_SAMPLE_DONE\[CLIENT\]' ([int]$SampleSec + 12) $nc
        $hDone = Wait-Qa $qaDir 'host'   'SMOOTH_SAMPLE_DONE\[HOST\]'   ([int]$SampleSec + 12) $nh

        if ($cDone) {
            $cCsvPath = Join-Path $qaDir $cCsvName
            $hCsvPath = Join-Path $qaDir $hCsvName
            Copy-Item $cCsvPath (Join-Path $runDir $cCsvName) -Force -ErrorAction SilentlyContinue
            if (Test-Path $hCsvPath) { Copy-Item $hCsvPath (Join-Path $runDir $hCsvName) -Force -ErrorAction SilentlyContinue }
            $an = Analyze-SmoothnessCsv -ClientCsv (Join-Path $runDir $cCsvName) -HostCsv (Join-Path $runDir $hCsvName) -NetProfile $NetProfile
            $cells['2_Layer1_60Hz_Smoothness'] = if ($an.Pass) { "PASS ($($an.Summary))" } else { "FAIL ($($an.Summary))" }
        } else {
            $cells['2_Layer1_60Hz_Smoothness'] = "FAIL (SMOOTH_SAMPLE timeout)"
        }
        Write-Host ("  [60Hz]    {0}" -f $cells['2_Layer1_60Hz_Smoothness']) -ForegroundColor $(if ($cells['2_Layer1_60Hz_Smoothness'].StartsWith('PASS')) { 'Green' } else { 'Red' })

        # 6. Optional MP4 Clip Capture (UE5 native Shot sequence -> ffmpeg libx264 MP4, immune to locked/headless desktop!)
        if ($RecordClip -and $Iter -eq 1) {
            $clipPath = Join-Path $runDir ("clip_{0}_{1}.mp4" -f $MapName, $NetProfile)
            $clipSince = [DateTime]::UtcNow.AddSeconds(-0.2)
            $nc2 = Get-ResLen $qaDir 'client'
            Send-Qa $qaDir 'client' 'CLIP_CAPTURE 5.0 10'
            $null = Wait-Qa $qaDir 'client' 'CLIP_CAPTURE_DONE\[CLIENT\]' 14 $nc2
            [System.Threading.Thread]::Sleep(1000)
            $enc = Encode-ShotSequenceToMp4 -UserDir $cUsr -SinceUtc $clipSince -OutMp4 $clipPath -Fps 10
            if ($enc.Ok) {
                $cells['3_Clip_MP4'] = "PASS ($clipPath | $($enc.Frames) frames @ 10fps, $($enc.SizeKB)KB)"
            } else {
                $cells['3_Clip_MP4'] = "WARN (encode failed: $($enc.Reason))"
            }
            Write-Host ("  [Clip]    {0}" -f $cells['3_Clip_MP4']) -ForegroundColor Cyan
        }
    } catch {
        $cells['Run_Exception'] = "FAIL ($($_.Exception.Message))"
        Write-Host ("  [ERR] {0}" -f $_.Exception.Message) -ForegroundColor Red
    } finally {
        if ($clipProc) { try { Stop-Process -Id $clipProc.Id -Force -ErrorAction SilentlyContinue } catch {} }
        Stop-MirrorProcs
        Stop-Clumsy
        [System.Threading.Thread]::Sleep(700)

        $errLines = @(); $dmpCount = 0; $vers = @{}
        foreach ($m in @('Host', 'Client')) {
            $src = Join-Path $MirrorRoot ("{0}\RaccoonGame\Binaries\Win64\ue4ss\UE4SS.log" -f $m)
            $dst = Join-Path $runDir ("UE4SS_{0}.log" -f $m.ToLower())
            if (Test-Path $src) {
                Copy-Item $src $dst -Force -ErrorAction SilentlyContinue
                $txt = Read-SharedUtf8Text -Path $dst
                if ($txt -match 'DGExterminatorPlay v([0-9\.]+)') { $vers[$m] = $Matches[1] }
                foreach ($line in ($txt -split "`r?`n")) {
                    if ($line -match 'Lua Error|Execution error|attempt to |stack traceback|\[Lua\]\s*Error') {
                        $errLines += ("[{0}] {1}" -f $m, $line.Trim())
                    }
                }
            }
            $binDir = Join-Path $MirrorRoot ("{0}\RaccoonGame\Binaries\Win64" -f $m)
            $dmpCount += @(Get-ChildItem -Path $binDir -Filter '*.dmp' -ErrorAction SilentlyContinue).Count
            $crashDir = Join-Path $MirrorRoot ("UserData\Smooth_{0}\Saved\Crashes" -f $m)
            if (Test-Path $crashDir) {
                $dmpCount += @(Get-ChildItem -Path $crashDir -Directory -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTimeUtc -ge $tStart }).Count
            }
        }
        $verOk = ($vers.Count -eq 2 -and $vers['Host'] -eq $Version -and $vers['Client'] -eq $Version)
        $cells['4_Health'] = if ($errLines.Count -eq 0 -and $dmpCount -eq 0 -and $verOk) {
            "PASS (LuaErr=0 DMP=0 Host=v$($vers['Host']),Client=v$($vers['Client']))"
        } else {
            "FAIL (LuaErr=$($errLines.Count) DMP=$dmpCount verOk=$verOk | $(($errLines | Select-Object -First 2) -join ' | '))"
        }
    }
    return $cells
}

$allPass = $true
$report = @("=== v$Version Option-A Spawn Sync + Layer-1 60Hz Smoothness Report ===", "SuiteDir: $SuiteDir", "")
try {
    foreach ($np in $NetProfiles) {
        foreach ($mp in $Maps) {
            for ($it = 1; $it -le $Repeat; $it++) {
                $res = Invoke-OneSmoothnessRun -MapName $mp -NetProfile $np -Iter $it
                $report += ("--- {0} | {1} | Run {2}/{3} ---" -f $mp, $np, $it, $Repeat)
                foreach ($k in $res.Keys) {
                    $v = $res[$k]
                    if ($v.StartsWith('FAIL')) { $allPass = $false }
                    $report += ("  [{0}] {1}" -f $k, $v)
                }
                $report += ""
            }
        }
    }
} finally {
    Stop-MirrorProcs
    Stop-Clumsy
    Cleanup-QaProbes
}

$report += ("OVERALL: {0}" -f $(if ($allPass) { 'ALL PASS' } else { 'FAILED' }))
$repPath = Join-Path $SuiteDir 'SMOOTHNESS_REPORT.txt'
Set-Content -Path $repPath -Value ($report -join "`r`n") -Encoding UTF8
Write-Host ""
Write-Host ("REPORT:  {0}" -f $repPath) -ForegroundColor Cyan
Write-Host ("OVERALL: {0}" -f $(if ($allPass) { 'ALL PASS' } else { 'FAILED' })) -ForegroundColor $(if ($allPass) { 'Green' } else { 'Red' })
if (-not $allPass) { exit 1 }
exit 0
