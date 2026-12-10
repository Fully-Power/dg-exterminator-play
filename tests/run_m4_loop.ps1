param(
    [string]$RunLabel = 'M4_5MatchLoop'
)

Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
$ErrorActionPreference = 'Continue'

$TestsDir   = Split-Path -Parent $MyInvocation.MyCommand.Path
$Ws         = Split-Path -Parent $TestsDir
$SrcScripts = Join-Path $Ws 'Scripts'
$QaSrc      = Join-Path $TestsDir 'DualAutoQA\Scripts\main.lua'
$GameRoot   = 'F:\Program Files (x86)\Steam\steamapps\common\Dumpster Gang'
$GameWin64  = Join-Path $GameRoot 'RaccoonGame\Binaries\Win64'
$GameUe4ss  = Join-Path $GameWin64 'ue4ss'
$MirrorRoot = 'F:\DumpsterGangTools\DualTest'

$cfgText = [System.IO.File]::ReadAllText((Join-Path $Ws 'Scripts\config.lua'), [System.Text.Encoding]::UTF8)
$Version = if ($cfgText -match 'version\s*=\s*"([^"]+)"') { $Matches[1] } else { 'unknown' }

$ts = Get-Date -Format 'yyyyMMdd_HHmmss'
$SuiteDir = Join-Path $TestsDir ("evidence\v{0}\{1}_{2}" -f $Version, $RunLabel, $ts)
$QaDir    = Join-Path $SuiteDir 'qa_ipc'
New-Item -ItemType Directory -Path $QaDir -Force | Out-Null

Add-Type -ReferencedAssemblies @('System.Drawing') -TypeDefinition @"
using System;
using System.Drawing;
using System.Drawing.Imaging;

public class M4LoopCollage {
    public static bool StitchRow(string[] paths, string[] titles, string outPath) {
        try {
            int n = paths.Length;
            if (n == 0) return false;
            Bitmap[] bmps = new Bitmap[n];
            int cellW = 0, cellH = 0;
            for (int i = 0; i < n; i++) {
                if (!string.IsNullOrEmpty(paths[i]) && System.IO.File.Exists(paths[i])) {
                    bmps[i] = new Bitmap(paths[i]);
                    if (bmps[i].Width > cellW) cellW = bmps[i].Width;
                    if (bmps[i].Height > cellH) cellH = bmps[i].Height;
                }
            }
            if (cellW == 0 || cellH == 0) return false;
            int pad = 10, hdr = 26;
            int totalW = n * cellW + (n + 1) * pad;
            int totalH = cellH + hdr + 2 * pad;
            using (var dst = new Bitmap(totalW, totalH))
            using (var g = Graphics.FromImage(dst)) {
                g.Clear(Color.FromArgb(18, 20, 24));
                using (var font = new Font("Segoe UI", 11, FontStyle.Bold))
                using (var br = new SolidBrush(Color.FromArgb(130, 225, 255))) {
                    for (int i = 0; i < n; i++) {
                        int x = pad + i * (cellW + pad);
                        int y = pad;
                        g.DrawString(i < titles.Length ? titles[i] : ("Slot " + i), font, br, x + 4, y + 3);
                        if (bmps[i] != null) {
                            g.DrawImage(bmps[i], x, y + hdr, cellW, cellH);
                            bmps[i].Dispose();
                        }
                    }
                }
                dst.Save(outPath, ImageFormat.Png);
            }
            return true;
        } catch { return false; }
    }
}
"@

function Ensure-Junction {
    param([string]$LinkPath, [string]$TargetPath)
    if (Test-Path $LinkPath) { return }
    cmd /c "mklink /J `"$LinkPath`" `"$TargetPath`"" | Out-Null
}

function Ensure-ExeOrDll {
    param([string]$DstPath, [string]$SrcPath)
    if (Test-Path $DstPath) {
        if ((Get-Item $SrcPath).Length -eq (Get-Item $DstPath).Length) { return }
        Remove-Item $DstPath -Force
    }
    cmd /c "mklink /H `"$DstPath`" `"$SrcPath`"" | Out-Null
    if (-not (Test-Path $DstPath)) { Copy-Item -Path $SrcPath -Destination $DstPath -Force }
}

function Write-LowGraphicsIni {
    param([string]$UserDir, [int]$W = 480, [int]$H = 270, [int]$Fps = 24, [int]$ResQual = 50)
    $cfgDir = Join-Path $UserDir 'Saved\Config\Windows'
    New-Item -ItemType Directory -Path $cfgDir -Force | Out-Null
    $iniPath = Join-Path $cfgDir 'GameUserSettings.ini'
    $content = @"
[ScalabilityGroups]
sg.ResolutionQuality=$ResQual
sg.ViewDistanceQuality=0
sg.AntiAliasingQuality=0
sg.ShadowQuality=0
sg.GlobalIlluminationQuality=0
sg.ReflectionQuality=0
sg.PostProcessQuality=0
sg.TextureQuality=0
sg.EffectsQuality=0
sg.FoliageQuality=0
sg.ShadingQuality=0
sg.LandscapeQuality=0

[/Script/Engine.GameUserSettings]
bUseVSync=False
bUseDynamicResolution=False
ResolutionSizeX=$W
ResolutionSizeY=$H
LastUserConfirmedResolutionSizeX=$W
LastUserConfirmedResolutionSizeY=$H
FullscreenMode=2
LastConfirmedFullscreenMode=2
PreferredFullscreenMode=2
Version=5
AudioQualityLevel=0
LastConfirmedAudioQualityLevel=0
FrameRateLimit=$Fps.000000
bUseHDRDisplayOutput=False
"@
    Set-Content -Path $iniPath -Value $content -Encoding ASCII
    $engIni = Join-Path $cfgDir 'Engine.ini'
    $engContent = @"
[SystemSettings]
r.Streaming.PoolSize=160
r.Shadow.Virtual.Enable=0
r.Lumen.DiffuseIndirect.Allow=0
r.Lumen.Reflections.Allow=0
r.VolumetricFog=0
r.VolumetricCloud=0
"@
    Set-Content -Path $engIni -Value $engContent -Encoding ASCII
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

function Cleanup-AllQaProbes {
    foreach ($r in @('Host', 'Client', 'Client2', 'Client3')) {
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
    param([string]$Slot)
    $f = Join-Path $QaDir ("res_{0}.txt" -f $Slot.ToLower())
    if (-not (Test-Path $f)) { return 0 }
    return (Get-Content $f -ErrorAction SilentlyContinue | Measure-Object -Line).Lines
}

function Send-Qa {
    param([string]$Slot, [string]$Cmd)
    $f   = Join-Path $QaDir ("cmd_{0}.txt" -f $Slot.ToLower())
    $tmp = Join-Path $QaDir ("cmd_{0}.tmp" -f $Slot.ToLower())
    [System.IO.File]::WriteAllText($tmp, $Cmd + "`n", [System.Text.Encoding]::ASCII)
    if (Test-Path $f) { Remove-Item $f -Force -ErrorAction SilentlyContinue }
    [System.IO.File]::Move($tmp, $f)
}

function Invoke-SpawnRaccoons {
    param([int]$ExpectedPlayers)
    for ($try = 1; $try -le 3; $try++) {
        $nh = Get-ResLen 'host'
        Send-Qa 'host' 'SPAWN_RACCOONS'
        $sp = Wait-Qa 'host' 'SPAWN_RACCOONS=' 8 $nh
        if ($sp) {
            [System.Threading.Thread]::Sleep(800)
            $nh2 = Get-ResLen 'host'; Send-Qa 'host' 'STATUS'
            $st2 = Wait-Qa 'host' 'STATUS' 4 $nh2
            if ($st2 -and $st2 -match ("Raccoons={0}\b" -f $ExpectedPlayers)) { return $true }
        }
        [System.Threading.Thread]::Sleep(1000)
    }
    return $false
}

function Wait-Qa {
    param([string]$Slot, [string]$Pattern, [int]$TimeoutSec, [int]$AfterLine)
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
        [System.Threading.Thread]::Sleep(150)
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

function Stage-ThreeMirrors {
    $mirrorNames = @('Host', 'Client', 'Client2')
    $luaFiles = Get-ChildItem -Path $SrcScripts -Filter '*.lua' | Sort-Object Name
    foreach ($m in $mirrorNames) {
        $gDir     = Join-Path $MirrorRoot $m
        $rgDir    = Join-Path $gDir 'RaccoonGame'
        $binDir   = Join-Path $rgDir 'Binaries\Win64'
        $ue4ssDir = Join-Path $binDir 'ue4ss'
        $modsDir  = Join-Path $ue4ssDir 'Mods'
        $modDir   = Join-Path $modsDir 'DGExterminatorPlay'
        $scrDir   = Join-Path $modDir 'Scripts'
        $userDir  = Join-Path $MirrorRoot ("UserData\Multi_{0}" -f $m)

        New-Item -ItemType Directory -Path $scrDir -Force | Out-Null
        New-Item -ItemType Directory -Path $userDir -Force | Out-Null
        Write-LowGraphicsIni -UserDir $userDir -W 480 -H 270 -Fps 24 -ResQual 50

        Ensure-Junction -LinkPath (Join-Path $gDir 'Engine') -TargetPath (Join-Path $GameRoot 'Engine')
        Ensure-Junction -LinkPath (Join-Path $rgDir 'Content') -TargetPath (Join-Path $GameRoot 'RaccoonGame\Content')
        Ensure-Junction -LinkPath (Join-Path $rgDir 'Plugins') -TargetPath (Join-Path $GameRoot 'RaccoonGame\Plugins')
        Ensure-Junction -LinkPath (Join-Path $binDir 'D3D12') -TargetPath (Join-Path $GameWin64 'D3D12')

        foreach ($f in @('RaccoonGame-Win64-Shipping.exe', 'tbb12.dll', 'tbbmalloc.dll')) {
            Ensure-ExeOrDll -DstPath (Join-Path $binDir $f) -SrcPath (Join-Path $GameWin64 $f)
        }
        Copy-Item -Path (Join-Path $GameWin64 'dwmapi.dll') -Destination (Join-Path $binDir 'dwmapi.dll') -Force
        foreach ($uf in @('UE4SS.dll', 'UE4SS-settings.ini')) {
            Copy-Item -Path (Join-Path $GameUe4ss $uf) -Destination (Join-Path $ue4ssDir $uf) -Force
        }
        $srcShared = Join-Path $GameUe4ss 'Mods\shared'
        if (Test-Path $srcShared) { Ensure-Junction -LinkPath (Join-Path $modsDir 'shared') -TargetPath $srcShared }

        Copy-Item -Path (Join-Path $Ws 'enabled.txt') -Destination (Join-Path $modDir 'enabled.txt') -Force
        $existingLua = Get-ChildItem -Path $scrDir -Filter '*.lua' -ErrorAction SilentlyContinue
        $srcNames = @{}; foreach ($lf in $luaFiles) { $srcNames[$lf.Name] = $true }
        foreach ($el in $existingLua) { if (-not $srcNames.ContainsKey($el.Name)) { Remove-Item $el.FullName -Force } }
        foreach ($lf in $luaFiles) { Copy-Item -Path $lf.FullName -Destination (Join-Path $scrDir $lf.Name) -Force }

        $qaModDir = Join-Path $modsDir 'DualAutoQA\Scripts'
        New-Item -ItemType Directory -Path $qaModDir -Force | Out-Null
        Copy-Item -Path $QaSrc -Destination (Join-Path $qaModDir 'main.lua') -Force
        Set-Content -Path (Join-Path $modsDir 'DualAutoQA\enabled.txt') -Value '' -Encoding ASCII
        Set-Content -Path (Join-Path $modsDir 'mods.txt') -Value "DGExterminatorPlay : 1`r`nDualAutoQA : 1`r`n" -Encoding ASCII

        Remove-Item (Join-Path $ue4ssDir 'UE4SS.log') -Force -ErrorAction SilentlyContinue
        Get-ChildItem -Path $binDir -Filter '*.dmp' -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
    }
}

$SlotToMirror = @{ 'host' = 'Host'; 'client1' = 'Client'; 'client2' = 'Client2' }
$HostLogPath  = Join-Path $MirrorRoot 'Host\RaccoonGame\Binaries\Win64\ue4ss\UE4SS.log'

function Get-HostLogLen {
    $t = Read-SharedUtf8Text -Path $HostLogPath
    return $t.Length
}

function Get-HostLogSince {
    param([int]$Offset)
    $t = Read-SharedUtf8Text -Path $HostLogPath
    if ($t.Length -le $Offset) { return '' }
    return $t.Substring($Offset)
}

function Wait-AllInMap {
    param([string[]]$Slots, [string]$MapName, [int]$ExpectedPlayers, [int]$TimeoutSec = 55)
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while ($sw.Elapsed.TotalSeconds -lt $TimeoutSec) {
        [System.Threading.Thread]::Sleep(1800)
        $allIn = $true
        foreach ($sl in $Slots) {
            $ns = Get-ResLen $sl; Send-Qa $sl 'STATUS'
            $ss = Wait-Qa $sl 'STATUS' 4 $ns
            if (-not ($ss -and $ss -match [regex]::Escape($MapName) -and $ss -match ("Players={0}\b" -f $ExpectedPlayers))) {
                $allIn = $false; break
            }
        }
        if ($allIn) { return $true }
    }
    return $false
}

function Wait-AutoTakeover {
    param([string[]]$Slots, [int]$TimeoutSec = 35)
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while ($sw.Elapsed.TotalSeconds -lt $TimeoutSec) {
        foreach ($sl in $Slots) {
            $ns = Get-ResLen $sl; Send-Qa $sl 'M3_AUDIT_STEALTH'
            $sa = Wait-Qa $sl 'M3_STEALTH' 4 $ns
            if ($sa -and $sa -match 'isDriver=true') { return $sl }
        }
        [System.Threading.Thread]::Sleep(1200)
    }
    return $null
}

function Capture-Collage {
    param([string[]]$Slots, [string]$ExtermSlot, [string]$Label, [string]$OutPng)
    $shotStart = [DateTime]::UtcNow.AddSeconds(-1)
    foreach ($sl in $Slots) { Send-Qa $sl 'SHOT' }
    [System.Threading.Thread]::Sleep(2600)
    $paths = @(); $titles = @()
    foreach ($sl in $Slots) {
        $m = $SlotToMirror[$sl]
        $uDir = Join-Path $MirrorRoot ("UserData\Multi_{0}" -f $m)
        $sf = Find-NewestShot -UserDir $uDir -SinceUtc $shotStart
        $rTag = if ($sl -eq $ExtermSlot) { 'EXTERM' } elseif ($ExtermSlot -eq 'AI') { 'RACCOON (AI)' } else { 'RACCOON' }
        $titles += ("{0} [{1}] - {2}" -f $sl.ToUpper(), $rTag, $Label)
        $paths += if ($sf) { $sf.FullName } else { '' }
    }
    $null = [M4LoopCollage]::StitchRow($paths, $titles, $OutPng)
}

function Wait-HostPlayerCount {
    param([int]$TargetPlayers, [int]$TimeoutSec = 45)
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while ($sw.Elapsed.TotalSeconds -lt $TimeoutSec) {
        $nh = Get-ResLen 'host'; Send-Qa 'host' 'STATUS'
        $st = Wait-Qa 'host' 'STATUS' 4 $nh
        if ($st -and $st -match ("Players={0}\b" -f $TargetPlayers)) {
            return [math]::Round($sw.Elapsed.TotalSeconds, 1)
        }
        [System.Threading.Thread]::Sleep(800)
    }
    return -1.0
}

function Check-CamCap {
    param([string]$ExSlot, [string]$Tag)
    $ne = Get-ResLen $ExSlot; Send-Qa $ExSlot ("CAMCAP {0}" -f $Tag)
    $cc = Wait-Qa $ExSlot ("CAMCAP\[{0}\]" -f [regex]::Escape($Tag)) 6 $ne
    $armOk = ($cc -and $cc -match 'ArmLen=([0-9\.]+)' -and ([double]$Matches[1] -ge 360.0))
    $sinkOk = ($cc -and $cc -match 'sinkCm=([\-0-9\.]+)' -and ([double]$Matches[1] -le 15.0) -and ([double]$Matches[1] -ge -30.0))
    return @{ Ok = ($armOk -and $sinkOk); Line = $cc }
}

function Parse-Pos {
    param([string]$StateLine)
    if ($StateLine -match 'pos=\(([\-0-9\.]+),([\-0-9\.]+),([\-0-9\.]+)\)') {
        return @{ X = [double]$Matches[1]; Y = [double]$Matches[2]; Z = [double]$Matches[3] }
    }
    return $null
}

$results = [ordered]@{}
$tStart = [DateTime]::UtcNow
$procMap = [ordered]@{}
$hostInitPid = -1
$client1InitPid = -1

try {
    Write-Host "=================================================================" -ForegroundColor Cyan
    Write-Host "  M4 5-Match Continuous Loop QA (NO RESTART, NO MANUAL REPAIR)   " -ForegroundColor Cyan
    Write-Host "=================================================================" -ForegroundColor Cyan

    $readyFile = Join-Path $MirrorRoot 'host_ready.txt'
    Stop-MirrorProcs
    [System.Threading.Thread]::Sleep(600)
    Remove-Item $readyFile -Force -ErrorAction SilentlyContinue
    Stage-ThreeMirrors

    $env:SteamAppId           = '2870790'
    $env:SteamGameId          = '2870790'
    $env:DGEX_DUAL_AUTO       = '1'
    $env:DGEX_DUAL_MAP        = 'Map_Lobby'
    $env:DGEX_DUAL_READY_FILE = $readyFile
    $env:DGEX_DUAL_ADDR       = '127.0.0.1:7777'
    $env:DGEX_QA_DIR          = $QaDir

    $positions = @( @{ X=10; Y=20 }, @{ X=510; Y=20 }, @{ X=10; Y=330 } )
    $initMirrors = @('Host', 'Client', 'Client2')
    $initSlots   = @('host', 'client1', 'client2')
    for ($i = 0; $i -lt 3; $i++) {
        $m = $initMirrors[$i]; $sl = $initSlots[$i]
        $binDir  = Join-Path $MirrorRoot ("{0}\RaccoonGame\Binaries\Win64" -f $m)
        $userDir = Join-Path $MirrorRoot ("UserData\Multi_{0}" -f $m)
        $pos = $positions[$i]
        $argsStr = "-windowed -ResX=480 -ResY=270 -WinX=$($pos.X) -WinY=$($pos.Y) -nosound -UserDir=`"$userDir`""
        $env:DGEX_DUAL_ROLE = if ($i -eq 0) { 'HOST' } else { 'CLIENT' }
        $env:DGEX_QA_SLOT   = $sl.ToUpper()
        $procMap[$sl] = Start-Process -FilePath (Join-Path $binDir 'RaccoonGame-Win64-Shipping.exe') -ArgumentList $argsStr -WorkingDirectory $binDir -PassThru
        Start-Sleep -Seconds 3
    }
    foreach ($k in @('DGEX_DUAL_ROLE','DGEX_QA_SLOT','DGEX_DUAL_AUTO','DGEX_DUAL_MAP','DGEX_DUAL_READY_FILE','DGEX_DUAL_ADDR','DGEX_QA_DIR')) {
        Remove-Item "Env:$k" -ErrorAction SilentlyContinue
    }
    $hostInitPid = $procMap['host'].Id
    $client1InitPid = $procMap['client1'].Id

    # Wait Lobby 3P
    $lobbyOk = $false
    $swL = [Diagnostics.Stopwatch]::StartNew()
    while ($swL.Elapsed.TotalSeconds -lt 70) {
        $nh = Get-ResLen 'host'; Send-Qa 'host' 'STATUS'
        $st = Wait-Qa 'host' 'STATUS' 4 $nh
        if ($st -and $st -match 'Map_Lobby' -and $st -match 'Players=3\b') { $lobbyOk = $true; break }
        [System.Threading.Thread]::Sleep(1400)
    }
    if (-not $lobbyOk) { throw "Lobby 3P timeout" }
    [System.Threading.Thread]::Sleep(800)

    # Lobby Mission Board Mode Picker -> [1] Random (carried across all 5 matches!)
    $nh = Get-ResLen 'host'; Send-Qa 'host' 'M4_TOGGLE_MISSION_BOARD'; $null = Wait-Qa 'host' 'M4_MISSION_BOARD' 8 $nh
    [System.Threading.Thread]::Sleep(700)
    $nh = Get-ResLen 'host'; Send-Qa 'host' 'EXEC dgex num 1'; $null = Wait-Qa 'host' 'EXEC\[' 5 $nh
    [System.Threading.Thread]::Sleep(400)
    $nh = Get-ResLen 'host'; Send-Qa 'host' 'M4_TOGGLE_MISSION_BOARD'; $null = Wait-Qa 'host' 'M4_MISSION_BOARD' 8 $nh
    [System.Threading.Thread]::Sleep(500)
    $lobLog = Read-SharedUtf8Text -Path $HostLogPath
    $lobModeOk = ($lobLog -match '\[LobbyMode\] 检测到任务选择界面打开' -and $lobLog -match '\[LobbyMode\] 选任务/大厅已设定玩法: mode=random')
    $results['0_LobbyMissionBoardModePick'] = if ($lobModeOk) { "PASS (3P Map_Lobby Mission Board -> random)" } else { "FAIL (lobModeOk=$lobModeOk)" }
    Write-Host ("  [0_Lobby] {0}" -f $results['0_LobbyMissionBoardModePick']) -ForegroundColor $(if ($lobModeOk) { 'Green' } else { 'Red' })

    # ==================== MATCH 1: Map_Farm_01 (3P 1v2, PreMatchWait + Auto Takeover + Win) ====================
    Write-Host "`n--- MATCH 1: Map_Farm_01 (3P 1v2, Lobby->Map, PreWait + AutoTakeover + Escape Win) ---" -ForegroundColor Cyan
    $m1Off = Get-HostLogLen
    $nh = Get-ResLen 'host'; Send-Qa 'host' 'DEPART Map_Farm_01'; $null = Wait-Qa 'host' 'DEPART_' 8 $nh
    if (-not (Wait-AllInMap -Slots @('host','client1','client2') -MapName 'Map_Farm_01' -ExpectedPlayers 3)) { throw "M1 Travel timeout" }
    [System.Threading.Thread]::Sleep(2500)
    if (-not (Invoke-SpawnRaccoons -ExpectedPlayers 3)) { throw "M1 SPAWN_RACCOONS failed" }

    # Wait PreMatchWait automatically (WITHOUT forcing arrival yet!)
    $m1WaitOk = $false
    $swW1 = [Diagnostics.Stopwatch]::StartNew()
    while ($swW1.Elapsed.TotalSeconds -lt 22) {
        [System.Threading.Thread]::Sleep(1000)
        if ((Get-HostLogSince $m1Off) -match '\[PreWait\] 已进入灭杀员开局等待期:') { $m1WaitOk = $true; break }
    }
    # Force van arrival -> wait automatic takeover (NO dgex toggle!)
    $nh = Get-ResLen 'host'; Send-Qa 'host' 'LOAD_MISSION_AND_ARRIVE'; $null = Wait-Qa 'host' 'MISSION_ARRIVE' 8 $nh
    $ex1 = Wait-AutoTakeover -Slots @('host','client1','client2') -TimeoutSec 40
    if (-not $ex1) { throw "M1 AutoTakeover timeout" }
    [System.Threading.Thread]::Sleep(2800)

    $cc1 = Check-CamCap -ExSlot $ex1 -Tag 'M1_FARM'
    $nh = Get-ResLen 'host'; Send-Qa 'host' 'M3_DUMP_SCALING'; $sc1 = Wait-Qa 'host' 'M3_SCALING' 6 $nh
    Capture-Collage -Slots @('host','client1','client2') -ExtermSlot $ex1 -Label 'M1 Farm 3P' -OutPng (Join-Path $SuiteDir '01_match1_farm_3p.png')

    # Finish Match 1 cleanly (both enemy raccoons escape -> won=true)
    $nh = Get-ResLen 'host'; Send-Qa 'host' 'M3_ESCAPE_ENEMY 1'; $null = Wait-Qa 'host' 'M3_ESCAPE' 6 $nh
    [System.Threading.Thread]::Sleep(500)
    $nh = Get-ResLen 'host'; Send-Qa 'host' 'M3_ESCAPE_ENEMY 2'; $null = Wait-Qa 'host' 'M3_ESCAPE' 6 $nh
    [System.Threading.Thread]::Sleep(2200)
    $nh = Get-ResLen 'host'; Send-Qa 'host' 'M4_EXTERM_STATE M1_END'; $end1 = Wait-Qa 'host' 'M4_EXTERM_STATE\[M1_END\]' 6 $nh
    $m1Log = Get-HostLogSince $m1Off
    $m1Carry = ($m1Log -match '\[ModeCarry\] 进图自动沿用玩法: mode=random')
    $m1EndOk = ($end1 -match 'won=true' -or $m1Log -match '\[MatchEnd\].*全体敌方浣熊已逃脱')
    $m1Pass = ($m1Carry -and $m1WaitOk -and $cc1.Ok -and ($sc1 -match 'NumP=2\b') -and ($sc1 -match 'cust=2') -and $m1EndOk)
    $results['1_Match1_Farm_3P_PreWait_Win'] = if ($m1Pass) {
        "PASS (ex=$ex1, carry=$m1Carry, preWait=$m1WaitOk, camOk=$($cc1.Ok), win=$m1EndOk | $($cc1.Line))"
    } else {
        "FAIL (ex=$ex1, carry=$m1Carry, preWait=$m1WaitOk, camOk=$($cc1.Ok), sc=$sc1, win=$m1EndOk | $($cc1.Line))"
    }
    Write-Host ("  [Match 1] {0}" -f $results['1_Match1_Farm_3P_PreWait_Win']) -ForegroundColor $(if ($m1Pass) { 'Green' } else { 'Red' })

    # ==================== MATCH 2: Map_Farm_01 RETRY MISSION (3P -> MID-MATCH DISCONNECT client2 -> 2P) ====================
    Write-Host "`n--- MATCH 2: Map_Farm_01 RETRY MISSION (3P -> Hard Kill client2 Mid-Match Disconnect) ---" -ForegroundColor Cyan
    $m2Off = Get-HostLogLen
    $nh = Get-ResLen 'host'; Send-Qa 'host' 'RETRY_MISSION'; $null = Wait-Qa 'host' 'RETRY_' 8 $nh
    [System.Threading.Thread]::Sleep(7000)
    if (-not (Wait-AllInMap -Slots @('host','client1','client2') -MapName 'Map_Farm_01' -ExpectedPlayers 3)) { throw "M2 Retry travel timeout" }
    [System.Threading.Thread]::Sleep(2200)
    if (-not (Invoke-SpawnRaccoons -ExpectedPlayers 3)) { throw "M2 SPAWN_RACCOONS failed" }

    $m2WaitOk = $false
    $swW2 = [Diagnostics.Stopwatch]::StartNew()
    while ($swW2.Elapsed.TotalSeconds -lt 22) {
        [System.Threading.Thread]::Sleep(1000)
        if ((Get-HostLogSince $m2Off) -match '\[PreWait\] 已进入灭杀员开局等待期:') { $m2WaitOk = $true; break }
    }
    $nh = Get-ResLen 'host'; Send-Qa 'host' 'LOAD_MISSION_AND_ARRIVE'; $null = Wait-Qa 'host' 'MISSION_ARRIVE' 8 $nh
    $ex2 = Wait-AutoTakeover -Slots @('host','client1','client2') -TimeoutSec 40
    if (-not $ex2) { throw "M2 AutoTakeover timeout" }
    [System.Threading.Thread]::Sleep(2800)
    $cc2 = Check-CamCap -ExSlot $ex2 -Tag 'M2_RETRY'

    # MID-MATCH REAL DISCONNECT: Kill client2!
    $dcType = if ($ex2 -eq 'client2') { 'ExtermDC' } else { 'RaccoonDC' }
    Write-Host ("  [Match 2] Auto-drawn ex2={0} -> Hard-killing client2 (PID={1}, branch={2})..." -f $ex2, $procMap['client2'].Id, $dcType) -ForegroundColor Yellow
    Stop-Process -Id $procMap['client2'].Id -Force -ErrorAction SilentlyContinue
    $dcSec = Wait-HostPlayerCount -TargetPlayers 2 -TimeoutSec 45
    if ($dcSec -lt 0) { throw "M2 Host did not observe Players=2 after killing client2" }
    [System.Threading.Thread]::Sleep(2000)

    $m2DcOk = $false
    $m2Detail = ''
    if ($dcType -eq 'ExtermDC') {
        $nh = Get-ResLen 'host'; Send-Qa 'host' 'M4_EXTERM_STATE M2_DC0'; $dc0 = Wait-Qa 'host' 'M4_EXTERM_STATE\[M2_DC0\]' 6 $nh
        [System.Threading.Thread]::Sleep(4000)
        $nh = Get-ResLen 'host'; Send-Qa 'host' 'M4_EXTERM_STATE M2_DC1'; $dc1 = Wait-Qa 'host' 'M4_EXTERM_STATE\[M2_DC1\]' 6 $nh
        $m2Log = Get-HostLogSince $m2Off
        $m2DcOk = ($m2Log -match '\[Disconnect\] 灭杀员 \[.+\] 掉线 .+aiResumed=true' -and $dc1 -match 'att=nil' -and $dc1 -match 'brain=true' -and $dc1 -match 'numP=2\b')
        $m2Detail = "branch=ExtermDC detect=${dcSec}s dc1=$dc1"
        Capture-Collage -Slots @('host','client1') -ExtermSlot 'AI' -Label 'M2 Retry ExtermDC->AI' -OutPng (Join-Path $SuiteDir '02_match2_retry_dc.png')
    } else {
        $nh = Get-ResLen 'host'; Send-Qa 'host' 'M3_DUMP_SCALING'; $sc2 = Wait-Qa 'host' 'M3_SCALING' 6 $nh
        $nh = Get-ResLen 'host'; Send-Qa 'host' 'M3_ESCAPE_ENEMY 1'; $null = Wait-Qa 'host' 'M3_ESCAPE' 6 $nh
        [System.Threading.Thread]::Sleep(2200)
        $nh = Get-ResLen 'host'; Send-Qa 'host' 'M4_EXTERM_STATE M2_END'; $end2 = Wait-Qa 'host' 'M4_EXTERM_STATE\[M2_END\]' 6 $nh
        $m2Log = Get-HostLogSince $m2Off
        $m2DcOk = ($m2Log -match '\[Disconnect\] 敌方浣熊掉线 \(3 -> 2\)' -and $sc2 -match 'NumP=1\b' -and $sc2 -match 'isCoop=false,needCust=true,cust=1' -and ($end2 -match 'won=true' -or $m2Log -match '\[MatchEnd\].*全体敌方浣熊已逃脱'))
        $m2Detail = "branch=RaccoonDC detect=${dcSec}s sc=$sc2 end=$end2"
        Capture-Collage -Slots @('host','client1') -ExtermSlot $ex2 -Label 'M2 Retry RaccoonDC->Win' -OutPng (Join-Path $SuiteDir '02_match2_retry_dc.png')
    }
    $m2LogFull = Get-HostLogSince $m2Off
    $m2TravelOk = ($m2LogFull -match '\[TravelGuard\]' -and $m2LogFull -match '\[ModeCarry\] 进图自动沿用玩法: mode=random')
    $m2Pass = ($m2TravelOk -and $m2WaitOk -and $cc2.Ok -and $m2DcOk)
    $results['2_Match2_Retry_Disconnect'] = if ($m2Pass) {
        "PASS (ex=$ex2, travelCarry=$m2TravelOk, preWait=$m2WaitOk, camOk=$($cc2.Ok), $m2Detail)"
    } else {
        "FAIL (ex=$ex2, travelCarry=$m2TravelOk, preWait=$m2WaitOk, camOk=$($cc2.Ok), dcOk=$m2DcOk, $m2Detail)"
    }
    Write-Host ("  [Match 2] {0}" -f $results['2_Match2_Retry_Disconnect']) -ForegroundColor $(if ($m2Pass) { 'Green' } else { 'Red' })

    # ==================== MATCH 3: Map_House_01 (MAP SWITCH #1, 2P 1v1, NO RESTART!) ====================
    Write-Host "`n--- MATCH 3: Map_House_01 (MAP SWITCH #1, 2P 1v1, PreWait + AutoTakeover + Win) ---" -ForegroundColor Cyan
    $m3Off = Get-HostLogLen
    $nh = Get-ResLen 'host'; Send-Qa 'host' 'DEPART Map_House_01'; $null = Wait-Qa 'host' 'DEPART_' 8 $nh
    if (-not (Wait-AllInMap -Slots @('host','client1') -MapName 'Map_House_01' -ExpectedPlayers 2)) { throw "M3 Travel timeout to Map_House_01" }
    [System.Threading.Thread]::Sleep(2500)
    if (-not (Invoke-SpawnRaccoons -ExpectedPlayers 2)) { throw "M3 SPAWN_RACCOONS failed" }

    $m3WaitOk = $false
    $swW3 = [Diagnostics.Stopwatch]::StartNew()
    while ($swW3.Elapsed.TotalSeconds -lt 22) {
        [System.Threading.Thread]::Sleep(1000)
        if ((Get-HostLogSince $m3Off) -match '\[PreWait\] 已进入灭杀员开局等待期:') { $m3WaitOk = $true; break }
    }
    $nh = Get-ResLen 'host'; Send-Qa 'host' 'LOAD_MISSION_AND_ARRIVE'; $null = Wait-Qa 'host' 'MISSION_ARRIVE' 8 $nh
    $ex3 = Wait-AutoTakeover -Slots @('host','client1') -TimeoutSec 40
    if (-not $ex3) { throw "M3 AutoTakeover timeout on Map_House_01" }
    [System.Threading.Thread]::Sleep(2800)

    $cc3 = Check-CamCap -ExSlot $ex3 -Tag 'M3_HOUSE'
    $nh = Get-ResLen 'host'; Send-Qa 'host' 'M3_DUMP_SCALING'; $sc3 = Wait-Qa 'host' 'M3_SCALING' 6 $nh
    $ne3 = Get-ResLen $ex3; Send-Qa $ex3 'EXEC dgex help'; $null = Wait-Qa $ex3 'EXEC\[' 5 $ne3
    Capture-Collage -Slots @('host','client1') -ExtermSlot $ex3 -Label 'M3 House 2P Switch' -OutPng (Join-Path $SuiteDir '03_match3_house_2p.png')

    $nh = Get-ResLen 'host'; Send-Qa 'host' 'M3_ESCAPE_ENEMY 1'; $null = Wait-Qa 'host' 'M3_ESCAPE' 6 $nh
    [System.Threading.Thread]::Sleep(2200)
    $nh = Get-ResLen 'host'; Send-Qa 'host' 'M4_EXTERM_STATE M3_END'; $end3 = Wait-Qa 'host' 'M4_EXTERM_STATE\[M3_END\]' 6 $nh
    $m3Log = Get-HostLogSince $m3Off
    $m3Carry = ($m3Log -match '\[ModeCarry\] 进图自动沿用玩法: mode=random')
    $m3EndOk = ($end3 -match 'won=true' -or $m3Log -match '\[MatchEnd\]')
    $m3Pass = ($m3Carry -and $m3WaitOk -and $cc3.Ok -and ($sc3 -match 'NumP=1\b') -and $m3EndOk)
    $results['3_Match3_House_MapSwitch_2P'] = if ($m3Pass) {
        "PASS (ex=$ex3, carry=$m3Carry, preWait=$m3WaitOk, camOk=$($cc3.Ok), win=$m3EndOk | $($cc3.Line))"
    } else {
        "FAIL (ex=$ex3, carry=$m3Carry, preWait=$m3WaitOk, camOk=$($cc3.Ok), sc=$sc3, win=$m3EndOk | $($cc3.Line))"
    }
    Write-Host ("  [Match 3] {0}" -f $results['3_Match3_House_MapSwitch_2P']) -ForegroundColor $(if ($m3Pass) { 'Green' } else { 'Red' })

    # ==================== MATCH 4: Map_Office_01 (MAP SWITCH #2, 2P 1v1, PreWait + AutoTakeover + Win) ====================
    Write-Host "`n--- MATCH 4: Map_Office_01 (MAP SWITCH #2, 2P 1v1, PreWait + AutoTakeover + Win) ---" -ForegroundColor Cyan
    $m4Off = Get-HostLogLen
    $nh = Get-ResLen 'host'; Send-Qa 'host' 'DEPART Map_Office_01'; $null = Wait-Qa 'host' 'DEPART_' 8 $nh
    if (-not (Wait-AllInMap -Slots @('host','client1') -MapName 'Map_Office_01' -ExpectedPlayers 2)) { throw "M4 Travel timeout to Map_Office_01" }
    [System.Threading.Thread]::Sleep(2500)
    if (-not (Invoke-SpawnRaccoons -ExpectedPlayers 2)) { throw "M4 SPAWN_RACCOONS failed" }

    $m4WaitOk = $false
    $swW4 = [Diagnostics.Stopwatch]::StartNew()
    while ($swW4.Elapsed.TotalSeconds -lt 22) {
        [System.Threading.Thread]::Sleep(1000)
        if ((Get-HostLogSince $m4Off) -match '\[PreWait\] 已进入灭杀员开局等待期:') { $m4WaitOk = $true; break }
    }
    $nh = Get-ResLen 'host'; Send-Qa 'host' 'LOAD_MISSION_AND_ARRIVE'; $null = Wait-Qa 'host' 'MISSION_ARRIVE' 8 $nh
    $ex4 = Wait-AutoTakeover -Slots @('host','client1') -TimeoutSec 40
    if (-not $ex4) { throw "M4 AutoTakeover timeout on Map_Office_01" }
    [System.Threading.Thread]::Sleep(2800)

    $cc4 = Check-CamCap -ExSlot $ex4 -Tag 'M4_OFFICE'
    $nh = Get-ResLen 'host'; Send-Qa 'host' 'M3_DUMP_SCALING'; $sc4 = Wait-Qa 'host' 'M3_SCALING' 6 $nh
    Capture-Collage -Slots @('host','client1') -ExtermSlot $ex4 -Label 'M4 Office 2P Switch' -OutPng (Join-Path $SuiteDir '04_match4_office_2p.png')

    $nh = Get-ResLen 'host'; Send-Qa 'host' 'M3_ESCAPE_ENEMY 1'; $null = Wait-Qa 'host' 'M3_ESCAPE' 6 $nh
    [System.Threading.Thread]::Sleep(2200)
    $nh = Get-ResLen 'host'; Send-Qa 'host' 'M4_EXTERM_STATE M4_END'; $end4 = Wait-Qa 'host' 'M4_EXTERM_STATE\[M4_END\]' 6 $nh
    $m4Log = Get-HostLogSince $m4Off
    $m4Carry = ($m4Log -match '\[ModeCarry\] 进图自动沿用玩法: mode=random')
    $m4EndOk = ($end4 -match 'won=true' -or $m4Log -match '\[MatchEnd\].*全体敌方浣熊已逃脱')
    $m4Pass = ($m4Carry -and $m4WaitOk -and $cc4.Ok -and ($sc4 -match 'NumP=1\b') -and $m4EndOk)
    $results['4_Match4_Office_MapSwitch_2P'] = if ($m4Pass) {
        "PASS (ex=$ex4, carry=$m4Carry, preWait=$m4WaitOk, camOk=$($cc4.Ok), win=$m4EndOk | $($cc4.Line))"
    } else {
        "FAIL (ex=$ex4, carry=$m4Carry, preWait=$m4WaitOk, camOk=$($cc4.Ok), sc=$sc4, win=$m4EndOk | $($cc4.Line))"
    }
    Write-Host ("  [Match 4] {0}" -f $results['4_Match4_Office_MapSwitch_2P']) -ForegroundColor $(if ($m4Pass) { 'Green' } else { 'Red' })

    # ==================== MATCH 5: Map_Hideout_01 (MAP SWITCH #3: Already-Present Sleeping Map + Arrived AutoTakeover + MoveSample + Final Win) ====================
    Write-Host "`n--- MATCH 5: Map_Hideout_01 (MAP SWITCH #3, Already-Present Map, Arrived=true AutoTakeover + MoveSample + Win) ---" -ForegroundColor Cyan
    $m5Off = Get-HostLogLen
    $nh = Get-ResLen 'host'; Send-Qa 'host' 'DEPART Map_Hideout_01'; $null = Wait-Qa 'host' 'DEPART_' 8 $nh
    if (-not (Wait-AllInMap -Slots @('host','client1') -MapName 'Map_Hideout_01' -ExpectedPlayers 2)) { throw "M5 Travel timeout to Map_Hideout_01" }
    [System.Threading.Thread]::Sleep(2500)
    if (-not (Invoke-SpawnRaccoons -ExpectedPlayers 2)) { throw "M5 SPAWN_RACCOONS failed" }
    [System.Threading.Thread]::Sleep(1500)
    $nh = Get-ResLen 'host'; Send-Qa 'host' 'LOAD_MISSION_AND_ARRIVE'; $null = Wait-Qa 'host' 'MISSION_ARRIVE' 8 $nh

    $ex5 = Wait-AutoTakeover -Slots @('host','client1') -TimeoutSec 40
    if (-not $ex5) { throw "M5 AutoTakeover timeout on Map_Hideout_01" }
    [System.Threading.Thread]::Sleep(2800)

    $cc5 = Check-CamCap -ExSlot $ex5 -Tag 'M5_HIDEOUT'
    Capture-Collage -Slots @('host','client1') -ExtermSlot $ex5 -Label 'M5 Hideout 2P Present Final' -OutPng (Join-Path $SuiteDir '05_match5_hideout_2p.png')
    $ne5 = Get-ResLen $ex5; Send-Qa $ex5 'MOVE_SAMPLE'; $mv5 = Wait-Qa $ex5 'MOVESAMPLE' 10 $ne5
    $mvOk = ($mv5 -and $mv5 -match 'totalDist=([0-9\.]+)' -and ([double]$Matches[1] -ge 20.0) -and $mv5 -match 'maxStep=([0-9\.]+)' -and ([double]$Matches[1] -lt 120.0) -and $mv5 -match 'maxZJump=([0-9\.]+)' -and ([double]$Matches[1] -lt 165.0))
    $nh = Get-ResLen 'host'; Send-Qa 'host' 'M3_DUMP_SCALING'; $sc5 = Wait-Qa 'host' 'M3_SCALING' 6 $nh

    $nh = Get-ResLen 'host'; Send-Qa 'host' 'M3_ESCAPE_ENEMY 1'; $null = Wait-Qa 'host' 'M3_ESCAPE' 6 $nh
    [System.Threading.Thread]::Sleep(2200)
    $nh = Get-ResLen 'host'; Send-Qa 'host' 'M4_EXTERM_STATE M5_END'; $end5 = Wait-Qa 'host' 'M4_EXTERM_STATE\[M5_END\]' 6 $nh
    $m5Log = Get-HostLogSince $m5Off
    $m5Carry = ($m5Log -match '\[ModeCarry\] 进图自动沿用玩法: mode=random')
    $m5NoPreWait = ($m5Log -notmatch '\[PreWait\] 已进入灭杀员开局等待期:')
    $m5ArrivedLog = ($m5Log -match '\[ArrivalBaseline\] 检测到灭杀员 .+ 原生 Arrived=true 已就位')
    $m5EndOk = ($end5 -match 'won=true' -or $m5Log -match '\[MatchEnd\].*全体敌方浣熊已逃脱')
    $m5Pass = ($m5Carry -and $m5NoPreWait -and $m5ArrivedLog -and $cc5.Ok -and $mvOk -and ($sc5 -match 'NumP=1\b') -and $m5EndOk)
    $results['5_Match5_Hideout_PresentMap_2P'] = if ($m5Pass) {
        "PASS (ex=$ex5, carry=$m5Carry, noPreWait=$m5NoPreWait, arrivedLog=$m5ArrivedLog, camOk=$($cc5.Ok), mvOk=$mvOk, win=$m5EndOk | $mv5 | $($cc5.Line))"
    } else {
        "FAIL (ex=$ex5, carry=$m5Carry, noPreWait=$m5NoPreWait, arrivedLog=$m5ArrivedLog, camOk=$($cc5.Ok), mvOk=$mvOk, sc=$sc5, win=$m5EndOk | $mv5 | $($cc5.Line))"
    }
    Write-Host ("  [Match 5] {0}" -f $results['5_Match5_Hideout_PresentMap_2P']) -ForegroundColor $(if ($m5Pass) { 'Green' } else { 'Red' })

    # Zero-restart PID continuity verification!
    $hostAlive = -not $procMap['host'].HasExited
    $c1Alive   = -not $procMap['client1'].HasExited
    $results['6_ZeroRestartContinuity'] = if ($hostAlive -and $c1Alive) {
        "PASS (Host PID=$hostInitPid alive=True, Client1 PID=$client1InitPid alive=True across all 5 matches)"
    } else {
        "FAIL (Host alive=$hostAlive, Client1 alive=$c1Alive)"
    }
} catch {
    $results['Loop_Exception'] = "FAIL ($($_.Exception.Message))"
    Write-Host ("  [EXCEPTION] {0}" -f $_.Exception.Message) -ForegroundColor Red
} finally {
    Stop-MirrorProcs
    [System.Threading.Thread]::Sleep(800)

    $errLines = @()
    $dmpCount = 0
    $vers = @{}
    foreach ($m in @('Host', 'Client', 'Client2')) {
        $logSrc = Join-Path $MirrorRoot ("{0}\RaccoonGame\Binaries\Win64\ue4ss\UE4SS.log" -f $m)
        $logDst = Join-Path $SuiteDir ("UE4SS_{0}.log" -f $m.ToLower())
        if (Test-Path $logSrc) {
            Copy-Item $logSrc $logDst -Force -ErrorAction SilentlyContinue
            $txt = Read-SharedUtf8Text -Path $logDst
            if ($txt -match 'DGExterminatorPlay v([0-9\.]+)') { $vers[$m] = $Matches[1] }
            foreach ($line in ($txt -split "`r?`n")) {
                if ($line -match 'Lua Error|Execution error|attempt to |stack traceback|\[Lua\]\s*Error') {
                    $errLines += ("[{0}] {1}" -f $m, $line.Trim())
                }
            }
        }
        $binDir = Join-Path $MirrorRoot ("{0}\RaccoonGame\Binaries\Win64" -f $m)
        $dmpCount += @(Get-ChildItem -Path $binDir -Filter '*.dmp' -ErrorAction SilentlyContinue).Count
        $crashDir = Join-Path $MirrorRoot ("UserData\Multi_{0}\Saved\Crashes" -f $m)
        if (Test-Path $crashDir) {
            $dmpCount += @(Get-ChildItem -Path $crashDir -Directory -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTimeUtc -ge $tStart }).Count
        }
    }
    $verMatch = ($vers.Count -eq 3 -and ($vers.Values | Select-Object -Unique).Count -eq 1 -and ($vers['Host'] -eq $Version))
    $versStr = (($vers.GetEnumerator() | Sort-Object Name | ForEach-Object { "$($_.Key)=v$($_.Value)" }) -join ',')
    $results['7_SessionHealth_0DMP_0LuaErr'] = if ($errLines.Count -eq 0 -and $dmpCount -eq 0 -and $verMatch) {
        "PASS (LuaErr=0 DMP=0 $versStr)"
    } else {
        "FAIL (LuaErr=$($errLines.Count) DMP=$dmpCount VerMatch=$verMatch $versStr | $(($errLines | Select-Object -First 3) -join ' | '))"
    }

    Cleanup-AllQaProbes
}

$allPass = $true
$summary = @("=== v$Version M4 5-Match Continuous Loop Report ===", "SuiteDir: $SuiteDir", "")
foreach ($k in $results.Keys) {
    $v = $results[$k]
    if (-not $v.StartsWith('PASS')) { $allPass = $false }
    $summary += ("  [{0}] {1}" -f $k, $v)
    Write-Host ("  [{0}] {1}" -f $k, $v) -ForegroundColor $(if ($v.StartsWith('PASS')) { 'Green' } else { 'Red' })
}
$summary += ""
$summary += ("OVERALL: {0}" -f $(if ($allPass) { 'ALL PASS (5/5 Continuous Matches)' } else { 'FAILED' }))
Set-Content -Path (Join-Path $SuiteDir 'SUMMARY.txt') -Value ($summary -join "`r`n") -Encoding UTF8
Write-Host ""
Write-Host ("SUMMARY: {0}" -f (Join-Path $SuiteDir 'SUMMARY.txt')) -ForegroundColor Cyan
Write-Host ("OVERALL: {0}" -f $(if ($allPass) { 'ALL PASS (5/5 Continuous Matches)' } else { 'FAILED' })) -ForegroundColor $(if ($allPass) { 'Green' } else { 'Red' })
if (-not $allPass) { exit 1 }
exit 0
