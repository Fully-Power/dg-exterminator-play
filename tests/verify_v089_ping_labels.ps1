param(
    [string]$MapName = 'Map_Farm_01',
    [string]$RunLabel = 'v089_ping_labels'
)

Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
$ErrorActionPreference = 'Continue'

$TestsDir   = Split-Path -Parent $MyInvocation.MyCommand.Path
$Ws         = Split-Path -Parent $TestsDir
$SrcScripts = Join-Path $Ws 'Scripts'
$QaSrc      = Join-Path $TestsDir 'DualAutoQA\Scripts\main.lua'
$MirrorRoot = 'F:\DumpsterGangTools\DualTest'

$cfgText = [System.IO.File]::ReadAllText((Join-Path $Ws 'Scripts\config.lua'), [System.Text.Encoding]::UTF8)
$Version = if ($cfgText -match 'version\s*=\s*"([^"]+)"') { $Matches[1] } else { 'unknown' }

$ts = Get-Date -Format 'yyyyMMdd_HHmmss'
$SuiteDir = Join-Path $TestsDir ("evidence\v{0}\{1}_{2}" -f $Version, $RunLabel, $ts)
New-Item -ItemType Directory -Path $SuiteDir -Force | Out-Null

# STRICTLY stop ONLY DualTest mirror processes — NEVER touch user's Steam game!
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

function Prepare-Mirrors {
    $luaFiles = Get-ChildItem -Path $SrcScripts -Filter '*.lua' | Sort-Object Name
    foreach ($role in @('Host','Client')) {
        $modsDir = Join-Path $MirrorRoot "$role\RaccoonGame\Binaries\Win64\ue4ss\Mods"
        $scrDir  = Join-Path $modsDir 'DGExterminatorPlay\Scripts'
        $qaDir   = Join-Path $modsDir 'DualAutoQA\Scripts'
        New-Item -ItemType Directory -Path $scrDir -Force | Out-Null
        New-Item -ItemType Directory -Path $qaDir  -Force | Out-Null
        foreach ($lf in $luaFiles) { Copy-Item $lf.FullName (Join-Path $scrDir $lf.Name) -Force }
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

$QaDir = Join-Path $SuiteDir 'qa_ipc'
New-Item -ItemType Directory -Path $QaDir -Force | Out-Null
$HostLog = Join-Path $MirrorRoot 'Host\RaccoonGame\Binaries\Win64\ue4ss\UE4SS.log'
$ClientLog = Join-Path $MirrorRoot 'Client\RaccoonGame\Binaries\Win64\ue4ss\UE4SS.log'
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
    if (-not (Test-Path $f)) { return ,@() }
    $arr = [System.IO.File]::ReadAllLines($f, [System.Text.Encoding]::UTF8)
    return ,$arr
}

function Wait-QaPattern {
    param([string]$Slot, [string]$Pattern, [int]$TimeoutSec = 10, [int]$FromLine = 0)
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while ($sw.Elapsed.TotalSeconds -lt $TimeoutSec) {
        $lines = Get-ResLines $Slot
        for ($i = $FromLine; $i -lt $lines.Length; $i++) {
            if ($lines[$i] -match $Pattern) { return @{ Line = $lines[$i]; Index = $i + 1 } }
        }
        Start-Sleep -Milliseconds 120
    }
    return $null
}

# Capture full window including Slate/UMG HUD via PrintWindow (PW_RENDERFULLCONTENT=2) so 3D ping text is visible!
Add-Type -AssemblyName System.Drawing
Add-Type @"
using System;
using System.Runtime.InteropServices;
public class WinCapV089 {
    [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hWnd, out RECT lpRect);
    [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr hwnd, IntPtr hdcBlt, uint nFlags);
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hWnd);
}
"@

function Capture-WinHud {
    param([System.Diagnostics.Process]$Proc, [string]$OutName)
    try {
        $Proc.Refresh()
        $h = $Proc.MainWindowHandle
        if ($h -eq [IntPtr]::Zero) { return $false }
        [void][WinCapV089]::ShowWindow($h, 9)
        [void][WinCapV089]::SetForegroundWindow($h)
        Start-Sleep -Milliseconds 180
        $r = New-Object WinCapV089+RECT
        if (-not [WinCapV089]::GetWindowRect($h, [ref]$r)) { return $false }
        $w = $r.Right - $r.Left
        $ht = $r.Bottom - $r.Top
        if ($w -le 0 -or $ht -le 0) { return $false }
        $bmp = New-Object System.Drawing.Bitmap($w, $ht)
        $g = [System.Drawing.Graphics]::FromImage($bmp)
        $hdc = $g.GetHdc()
        $ok = [WinCapV089]::PrintWindow($h, $hdc, 2)
        $g.ReleaseHdc($hdc)
        $g.Dispose()
        $bmp.Save((Join-Path $SuiteDir $OutName), [System.Drawing.Imaging.ImageFormat]::Png)
        $bmp.Dispose()
        return $ok
    } catch { return $false }
}

$report = New-Object System.Collections.Generic.List[string]
$report.Add("=== v$Version Exterminator Alert 3D Ping Labels Verification ($MapName x 3 Rounds) ===")
$allPass = $true

Stop-DualMirrorsOnly
Prepare-Mirrors

$readyFile = Join-Path $MirrorRoot 'host_ready.txt'
Remove-Item $readyFile -Force -ErrorAction SilentlyContinue

$env:SteamAppId = '2870790'
$env:SteamGameId = '2870790'
$env:DGEX_DUAL_AUTO = '1'
$env:DGEX_DUAL_MAP = $MapName
$env:DGEX_DUAL_READY_FILE = $readyFile
$env:DGEX_DUAL_ADDR = '127.0.0.1:7777'
$env:DGEX_QA_DIR = $QaDir

$hostBin = Join-Path $MirrorRoot 'Host\RaccoonGame\Binaries\Win64'
$clientBin = Join-Path $MirrorRoot 'Client\RaccoonGame\Binaries\Win64'
$hostUser = Join-Path $MirrorRoot 'UserData\Host'
$clientUser = Join-Path $MirrorRoot 'UserData\Client'

$cases = @(
    @{ Kind = 'sound_noise';  Pt = 14; Expect = '可疑动静'; WaitMs = 450; GapMs = 3300 },
    @{ Kind = 'sound_animal'; Pt = 14; Expect = '动物示警'; WaitMs = 450; GapMs = 400  },
    @{ Kind = 'strong_other'; Pt = 5;  Expect = '入侵警报'; WaitMs = 450; GapMs = 2300 },
    @{ Kind = 'strong_elec';  Pt = 5;  Expect = '监控警报'; WaitMs = 450; GapMs = 400  },
    @{ Kind = 'cage';         Pt = 13; Expect = '有人撬笼'; WaitMs = 450; GapMs = 2300 }
)

try {
    $env:DGEX_DUAL_ROLE = 'HOST'
    $env:DGEX_QA_SLOT = 'host'
    $pH = Start-Process -FilePath (Join-Path $hostBin 'RaccoonGame-Win64-Shipping.exe') -ArgumentList "-windowed -ResX=800 -ResY=450 -WinX=10 -WinY=10 -nosound -UserDir=`"$hostUser`"" -WorkingDirectory $hostBin -PassThru

    $env:DGEX_DUAL_ROLE = 'CLIENT'
    $env:DGEX_QA_SLOT = 'client'
    $pC = Start-Process -FilePath (Join-Path $clientBin 'RaccoonGame-Win64-Shipping.exe') -ArgumentList "-windowed -ResX=800 -ResY=450 -WinX=820 -WinY=10 -nosound -UserDir=`"$clientUser`"" -WorkingDirectory $clientBin -PassThru

    foreach ($k in @('DGEX_DUAL_ROLE','DGEX_DUAL_AUTO','DGEX_DUAL_MAP','DGEX_DUAL_READY_FILE','DGEX_DUAL_ADDR','DGEX_QA_DIR','DGEX_QA_SLOT')) {
        Remove-Item "Env:$k" -ErrorAction SilentlyContinue
    }

    Write-Host "[Boot] Waiting for Host & Client on $MapName..."
    $swBoot = [Diagnostics.Stopwatch]::StartNew()
    $bootOk = $false
    while ($swBoot.Elapsed.TotalSeconds -lt 45) {
        if ((Test-Path $readyFile) -and (Test-Path $ClientLog) -and (Select-String -Path $ClientLog -Pattern 'client_SetPosition' -Quiet -ErrorAction SilentlyContinue)) {
            $bootOk = $true; break
        }
        Start-Sleep -Milliseconds 350
    }
    if (-not $bootOk) { throw "Boot/Connect timeout on $MapName" }
    Start-Sleep -Seconds 2

    Send-Qa 'host' 'EXEC dgex setmode normal'
    Start-Sleep -Milliseconds 600
    Send-Qa 'host' 'SPAWN_RACCOONS'
    Start-Sleep -Seconds 3
    Send-Qa 'host' 'LOAD_MISSION_AND_ARRIVE'
    Start-Sleep -Seconds 5

    # Round 1: Host as Exterminator (all 5 labels!)
    # Round 2: Client as Exterminator (all 5 labels!)
    # Round 3: Host as Exterminator again (3rd consecutive pass!)
    $rounds = @(
        @{ Id = 1; Role = 'host';   Proc = $pH; SwitchCmd = @('EXEC dgex list', 'EXEC dgex toggle') },
        @{ Id = 2; Role = 'client'; Proc = $pC; SwitchCmd = @('EXEC dgex stop', 'EXEC dgex next', 'EXEC dgex toggle') },
        @{ Id = 3; Role = 'host';   Proc = $pH; SwitchCmd = @('EXEC dgex stop', 'EXEC dgex next', 'EXEC dgex toggle') }
    )

    foreach ($rd in $rounds) {
        Write-Host "=== Round $($rd.Id)/3 ($($rd.Role) as Exterminator) ==="
        foreach ($sc in $rd.SwitchCmd) {
            Send-Qa 'host' $sc
            Start-Sleep -Milliseconds 900
        }
        Start-Sleep -Seconds 2

        $roundPass = $true
        foreach ($c in $cases) {
            Send-Qa $rd.Role 'V089_CLEAR_PINGS'
            Start-Sleep -Milliseconds 250

            $fromH = (Get-ResLines 'host').Length
            Send-Qa 'host' "V089_TRIGGER_ALERT $($c.Kind)"
            $tRes = Wait-QaPattern 'host' 'V089_TRIG' 8 $fromH

            Start-Sleep -Milliseconds $c.WaitMs
            $fromR = (Get-ResLines $rd.Role).Length
            Send-Qa $rd.Role "V089_DUMP_PINGS $($c.Pt)"
            $dRes = Wait-QaPattern $rd.Role 'V089_PINGS' 8 $fromR

            $line = if ($dRes) { $dRes.Line } else { 'TIMEOUT' }
            $okTxt = ($line -match ("Text=" + [regex]::Escape($c.Expect))) -and ($line -notmatch 'Text=灭杀员') -and ($line -notmatch 'Text=好友在监狱')
            $okDist = ($line -notmatch ("dist=" + [regex]::Escape($c.Expect)))
            $ok = $okTxt -and $okDist

            if ($rd.Id -eq 1 -and $c.Kind -eq 'sound_noise') {
                $sOk = Capture-WinHud $pH 'round1_host_sound_noise_hud.png'
                Write-Host "  [HudShot Host sound_noise] $sOk"
            }
            if ($rd.Id -eq 2 -and $c.Kind -eq 'cage') {
                $sOk = Capture-WinHud $pC 'round2_client_cage_hud.png'
                Write-Host "  [HudShot Client cage] $sOk"
            }

            $tag = if ($ok) { 'PASS' } else { 'FAIL'; $roundPass = $false; $allPass = $false }
            Write-Host "  [$tag] kind=$($c.Kind) expect=[$($c.Expect)] -> $line"
            $report.Add("Round $($rd.Id) ($($rd.Role)) [$($c.Kind) pt=$($c.Pt) expect=$($c.Expect)]: $tag | $line")
            Start-Sleep -Milliseconds $c.GapMs
        }
    }

    # Negative test: Detach Exterminator -> Host is now normal Raccoon -> PingType=5 MUST remain vanilla "灭杀员"!
    Write-Host "=== Negative Test: Normal Raccoon POV (Must remain vanilla '灭杀员') ==="
    Send-Qa 'host' 'EXEC dgex stop'
    Start-Sleep -Seconds 2
    Send-Qa 'host' 'V089_CLEAR_PINGS'
    Start-Sleep -Milliseconds 300
    $fromH = (Get-ResLines 'host').Length
    Send-Qa 'host' 'V089_TRIGGER_ALERT raccoon_vanilla'
    $null = Wait-QaPattern 'host' 'V089_TRIG' 8 $fromH
    Start-Sleep -Milliseconds 500
    $fromH = (Get-ResLines 'host').Length
    Send-Qa 'host' 'V089_DUMP_PINGS 5'
    $negRes = Wait-QaPattern 'host' 'V089_PINGS' 8 $fromH
    $negLine = if ($negRes) { $negRes.Line } else { 'TIMEOUT' }
    $okNeg = ($negLine -match 'Text=灭杀员')
    $negTag = if ($okNeg) { 'PASS' } else { 'FAIL'; $allPass = $false }
    Write-Host "  [$negTag] Raccoon POV vanilla pt=5 -> $negLine"
    $report.Add("NegativeTest (Raccoon POV pt=5 remains '灭杀员'): $negTag | $negLine")

} finally {
    if (Test-Path $HostLog)   { Copy-Item $HostLog   (Join-Path $SuiteDir 'Host_UE4SS.log')   -Force }
    if (Test-Path $ClientLog) { Copy-Item $ClientLog (Join-Path $SuiteDir 'Client_UE4SS.log') -Force }
    Stop-DualMirrorsOnly
    Clean-DualAutoQA
}

$hostSaved = Join-Path $SuiteDir 'Host_UE4SS.log'
$clientSaved = Join-Path $SuiteDir 'Client_UE4SS.log'
$errPat = 'Lua error|Error running|attempt to|stack traceback|Unhandled Exception'
$hErr = if (Test-Path $hostSaved) { (Select-String -Path $hostSaved -Pattern $errPat | Measure-Object).Count } else { -1 }
$cErr = if (Test-Path $clientSaved) { (Select-String -Path $clientSaved -Pattern $errPat | Measure-Object).Count } else { -1 }
$verCheck = if (Test-Path $hostSaved) { (Select-String -Path $hostSaved -Pattern '\[VersionCheck\]' | Select-Object -Last 1).Line } else { 'none' }
$dmps = @()
foreach ($d in @((Join-Path $MirrorRoot 'UserData\Host\Saved\Crashes'), (Join-Path $MirrorRoot 'UserData\Client\Saved\Crashes'))) {
    if (Test-Path $d) { $dmps += Get-ChildItem $d -Recurse -Filter '*.dmp' -ErrorAction SilentlyContinue }
}
if ($hErr -ne 0 -or $cErr -ne 0 -or $dmps.Count -gt 0) { $allPass = $false }

$report.Add("Health: HostLuaErr=$hErr ClientLuaErr=$cErr DMP=$($dmps.Count)")
$report.Add("VersionCheck: $verCheck")
$report.Add("OVERALL: $(if ($allPass) { 'PASS' } else { 'FAIL' })")

$repPath = Join-Path $SuiteDir 'REPORT.txt'
[System.IO.File]::WriteAllLines($repPath, $report, $Utf8NoBom)
Write-Host ""
Write-Host "================ REPORT ($repPath) ================"
$report | ForEach-Object { Write-Host $_ }
if (-not $allPass) { exit 1 }
