param(
    [int]$Repeat = 3,
    [string]$MapName = 'Map_Farm_01',
    [string]$RunLabel = 'v081_disconnect'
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
New-Item -ItemType Directory -Path $SuiteDir -Force | Out-Null

Add-Type -ReferencedAssemblies @('System.Drawing') -TypeDefinition @"
using System;
using System.Drawing;
using System.Drawing.Imaging;

public class V081Collage {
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
    param([string]$QaDir, [string]$Slot)
    $f = Join-Path $QaDir ("res_{0}.txt" -f $Slot.ToLower())
    if (-not (Test-Path $f)) { return 0 }
    return (Get-Content $f -ErrorAction SilentlyContinue | Measure-Object -Line).Lines
}

function Send-Qa {
    param([string]$QaDir, [string]$Slot, [string]$Cmd)
    $f = Join-Path $QaDir ("cmd_{0}.txt" -f $Slot.ToLower())
    [System.IO.File]::WriteAllText($f, $Cmd + "`n", [System.Text.Encoding]::ASCII)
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

function Launch-ThreePlayers {
    param([string]$QaDir)
    $mirrorNames = @('Host', 'Client', 'Client2')
    $slots       = @('host', 'client1', 'client2')
    $readyFile   = Join-Path $MirrorRoot 'host_ready.txt'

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

    $positions = @(
        @{ X = 10;  Y = 20  },
        @{ X = 510; Y = 20  },
        @{ X = 10;  Y = 330 }
    )
    $procMap = [ordered]@{}
    for ($i = 0; $i -lt 3; $i++) {
        $m = $mirrorNames[$i]
        $sl = $slots[$i]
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

    $lobbyOk = $false
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while ($sw.Elapsed.TotalSeconds -lt 70) {
        $nh = Get-ResLen $QaDir 'host'; Send-Qa $QaDir 'host' 'STATUS'
        $st = Wait-Qa $QaDir 'host' 'STATUS' 4 $nh
        if ($st -and $st -match 'Map_Lobby' -and $st -match 'Players=3\b') { $lobbyOk = $true; break }
        [System.Threading.Thread]::Sleep(1400)
    }
    if (-not $lobbyOk) { throw "Timeout waiting for Map_Lobby Players=3" }
    [System.Threading.Thread]::Sleep(800)
    return $procMap
}

function Wait-AllInMap {
    param([string]$QaDir, [string[]]$Slots, [string]$MapName, [int]$ExpectedPlayers)
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while ($sw.Elapsed.TotalSeconds -lt 50) {
        [System.Threading.Thread]::Sleep(1800)
        $allIn = $true
        foreach ($sl in $Slots) {
            $ns = Get-ResLen $QaDir $sl; Send-Qa $QaDir $sl 'STATUS'
            $ss = Wait-Qa $QaDir $sl 'STATUS' 4 $ns
            if (-not ($ss -and $ss -match [regex]::Escape($MapName) -and $ss -match ("Players={0}\b" -f $ExpectedPlayers))) {
                $allIn = $false; break
            }
        }
        if ($allIn) { return $true }
    }
    return $false
}

function Wait-HostPlayerCount {
    param([string]$QaDir, [int]$TargetPlayers, [int]$TimeoutSec = 50)
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while ($sw.Elapsed.TotalSeconds -lt $TimeoutSec) {
        $nh = Get-ResLen $QaDir 'host'; Send-Qa $QaDir 'host' 'STATUS'
        $st = Wait-Qa $QaDir 'host' 'STATUS' 4 $nh
        if ($st -and $st -match ("Players={0}\b" -f $TargetPlayers)) {
            return [math]::Round($sw.Elapsed.TotalSeconds, 1)
        }
        [System.Threading.Thread]::Sleep(800)
    }
    return -1.0
}

function Check-LogsAndDumps {
    param([string]$SessionDir, [datetime]$SessionStartUtc)
    $mirrors = @('Host', 'Client', 'Client2')
    $errLines = @()
    $dmpCount = 0
    $vers = @{}
    foreach ($m in $mirrors) {
        $logSrc = Join-Path $MirrorRoot ("{0}\RaccoonGame\Binaries\Win64\ue4ss\UE4SS.log" -f $m)
        $logDst = Join-Path $SessionDir ("UE4SS_{0}.log" -f $m.ToLower())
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
            $dmpCount += @(Get-ChildItem -Path $crashDir -Directory -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTimeUtc -ge $SessionStartUtc }).Count
        }
    }
    $verMatch = ($vers.Count -eq 3 -and ($vers.Values | Select-Object -Unique).Count -eq 1 -and ($vers['Host'] -eq $Version))
    return [pscustomobject]@{
        LuaErrors = $errLines.Count
        ErrSample = ($errLines | Select-Object -First 3) -join ' | '
        DmpCount  = $dmpCount
        VerMatch  = $verMatch
        VersText  = (($vers.GetEnumerator() | Sort-Object Name | ForEach-Object { "$($_.Key)=v$($_.Value)" }) -join ',')
    }
}

function Parse-Pos {
    param([string]$StateLine)
    if ($StateLine -match 'pos=\(([\-0-9\.]+),([\-0-9\.]+),([\-0-9\.]+)\)') {
        return @{ X = [double]$Matches[1]; Y = [double]$Matches[2]; Z = [double]$Matches[3] }
    }
    return $null
}

function Invoke-SessionA-ExtermDisconnect {
    param([string]$RunDir)
    $sDir = Join-Path $RunDir 'SessionA_ExtermDC'
    $qaDir = Join-Path $sDir 'qa_ipc'
    New-Item -ItemType Directory -Path $qaDir -Force | Out-Null
    $tStart = [DateTime]::UtcNow
    $res = [ordered]@{}

    try {
        $procMap = Launch-ThreePlayers -QaDir $qaDir
        $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' ("DEPART {0}" -f $MapName); $null = Wait-Qa $qaDir 'host' 'DEPART_' 8 $nh
        if (-not (Wait-AllInMap -QaDir $qaDir -Slots @('host','client1','client2') -MapName $MapName -ExpectedPlayers 3)) {
            throw "SessionA: Travel timeout to $MapName"
        }
        [System.Threading.Thread]::Sleep(3000)
        $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'SPAWN_RACCOONS'; $null = Wait-Qa $qaDir 'host' 'SPAWN_RACCOONS=' 8 $nh
        [System.Threading.Thread]::Sleep(1200)
        $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'LOAD_MISSION_AND_ARRIVE'; $null = Wait-Qa $qaDir 'host' 'MISSION_ARRIVE' 8 $nh

        $arrived = $false
        $sw = [Diagnostics.Stopwatch]::StartNew()
        while ($sw.Elapsed.TotalSeconds -lt 25) {
            [System.Threading.Thread]::Sleep(1500)
            $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'STATUS'
            $sh = Wait-Qa $qaDir 'host' 'STATUS' 4 $nh
            if ($sh -match 'Arrived=true' -and $sh -match 'Raccoons=3\b') { $arrived = $true; break }
        }
        if (-not $arrived) { throw "SessionA: Exterminator arrival timeout" }

        # Takeover a Client slot as Exterminator
        $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'EXEC dgex list'; $null = Wait-Qa $qaDir 'host' 'EXEC\[' 4 $nh
        [System.Threading.Thread]::Sleep(250)
        $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'EXEC dgex next'; $null = Wait-Qa $qaDir 'host' 'EXEC\[' 4 $nh
        [System.Threading.Thread]::Sleep(250)
        $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'EXEC dgex toggle'; $null = Wait-Qa $qaDir 'host' 'EXEC\[' 4 $nh
        [System.Threading.Thread]::Sleep(3500)

        $exSlot = $null
        foreach ($sl in @('client1', 'client2')) {
            $ns = Get-ResLen $qaDir $sl; Send-Qa $qaDir $sl 'M3_AUDIT_STEALTH'
            $sa = Wait-Qa $qaDir $sl 'M3_STEALTH' 4 $ns
            if ($sa -and $sa -match 'isDriver=true') { $exSlot = $sl; break }
        }
        if (-not $exSlot) { throw "SessionA: Client takeover did not activate" }
        $survSlot = if ($exSlot -eq 'client1') { 'client2' } else { 'client1' }
        $survMirror = if ($survSlot -eq 'client1') { 'Client' } else { 'Client2' }

        # Baseline 3P 1v2 scaling check
        $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'M3_DUMP_SCALING'
        $preScale = Wait-Qa $qaDir 'host' 'M3_SCALING' 5 $nh
        $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'M4_EXTERM_STATE PRE_DC'
        $preEx = Wait-Qa $qaDir 'host' 'M4_EXTERM_STATE\[PRE_DC\]' 5 $nh
        Write-Host ("  [SessionA] Pre-DC exSlot={0} survSlot={1} | {2}" -f $exSlot, $survSlot, $preEx) -ForegroundColor DarkCyan

        # REAL hard kill of Exterminator Client process!
        $killPid = $procMap[$exSlot].Id
        Stop-Process -Id $killPid -Force -ErrorAction SilentlyContinue
        Write-Host ("  [SessionA] Killed {0} (PID={1}), waiting Host disconnect detection..." -f $exSlot, $killPid) -ForegroundColor Yellow

        $dcSec = Wait-HostPlayerCount -QaDir $qaDir -TargetPlayers 2 -TimeoutSec 50
        if ($dcSec -lt 0) { throw "SessionA: Host did not observe Players=2 within 50s after killing $exSlot" }
        [System.Threading.Thread]::Sleep(1800)

        $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'M4_EXTERM_STATE POST_DC_T0'
        $postT0 = Wait-Qa $qaDir 'host' 'M4_EXTERM_STATE\[POST_DC_T0\]' 6 $nh
        $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'M3_DUMP_SCALING'
        $postScaleH = Wait-Qa $qaDir 'host' 'M3_SCALING' 6 $nh
        $ns = Get-ResLen $qaDir $survSlot; Send-Qa $qaDir $survSlot 'M3_DUMP_SCALING'
        $postScaleC = Wait-Qa $qaDir $survSlot 'M3_SCALING' 6 $ns

        # Wait 4.5s to confirm native AI resumes patrolling / moves!
        [System.Threading.Thread]::Sleep(4500)
        $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'M4_EXTERM_STATE POST_DC_T1'
        $postT1 = Wait-Qa $qaDir 'host' 'M4_EXTERM_STATE\[POST_DC_T1\]' 6 $nh

        # Screenshot Host + Surviving Client
        $shotStart = [DateTime]::UtcNow.AddSeconds(-1)
        Send-Qa $qaDir 'host' 'SHOT'
        Send-Qa $qaDir $survSlot 'SHOT'
        [System.Threading.Thread]::Sleep(2500)
        $hShot = Find-NewestShot -UserDir (Join-Path $MirrorRoot 'UserData\Multi_Host') -SinceUtc $shotStart
        $cShot = Find-NewestShot -UserDir (Join-Path $MirrorRoot ("UserData\Multi_{0}" -f $survMirror)) -SinceUtc $shotStart
        $collage = Join-Path $sDir '01_exterm_dc_ai_handoff.png'
        $null = [V081Collage]::StitchRow(
            @($(if ($hShot) { $hShot.FullName } else { '' }), $(if ($cShot) { $cShot.FullName } else { '' })),
            @("HOST (Raccoon, AI Resumed)", "$($survSlot.ToUpper()) (Surviving Raccoon)"),
            $collage
        )

        $pPre = Parse-Pos $preEx
        $p0 = Parse-Pos $postT0
        $p1 = Parse-Pos $postT1
        $aiMove01 = -1.0
        $aiMovePre = -1.0
        if ($p0 -and $p1) {
            $aiMove01 = [math]::Round([math]::Sqrt([math]::Pow($p1.X - $p0.X, 2) + [math]::Pow($p1.Y - $p0.Y, 2)), 1)
        }
        if ($pPre -and $p1) {
            $aiMovePre = [math]::Round([math]::Sqrt([math]::Pow($p1.X - $pPre.X, 2) + [math]::Pow($p1.Y - $pPre.Y, 2)), 1)
        }
        $aiMoveDist = [math]::Max($aiMove01, $aiMovePre)

        $hLogTxt = Read-SharedUtf8Text -Path (Join-Path $MirrorRoot 'Host\RaccoonGame\Binaries\Win64\ue4ss\UE4SS.log')
        $sLogTxt = Read-SharedUtf8Text -Path (Join-Path $MirrorRoot ("{0}\RaccoonGame\Binaries\Win64\ue4ss\UE4SS.log" -f $survMirror))

        $hostDcLogOk = ($hLogTxt -match '\[Disconnect\] 灭杀员 \[.+\] 掉线 .+ -> 已无损交还原生 AI 接管，剩余浣熊=2 \(extermValid=true aiResumed=true\)')
        $hostVanillaOk = ($hLogTxt -match '\[CoOpScale\] 灭杀员掉线回退合作，已将人数与合作门重平衡为 2 名浣熊')
        $clientNotifyOk = ($sLogTxt -match '\[Disconnect\]\[Client\] 收到灭杀员掉线 AI 接管通知，已同步本地合作门人数=2')
        # Note: Do NOT forbid carried!=nil at T0 because native AI wakes up so quickly it may already have grabbed a raccoon on its way to the cage!
        $extermPhysOk = ($postT0 -match 'valid=true' -and $postT0 -match 'att=nil' -and $postT0 -match 'grav=1\.00' -and $postT0 -match 'mm=1\b' -and $postT0 -match 'cmcTick=true' -and $postT0 -match 'rep=true' -and $postT0 -match 'brain=true' -and $postT0 -match 'numP=2\b')
        $doorsOk = ($postScaleH -match 'NumP=2\b' -and $postScaleH -match 'isCoop=true,needCust=true,cust=2' -and $postScaleC -match 'isCoop=true,needCust=true,cust=2')
        $aiAliveOk = ($aiMoveDist -ge 15.0 -and $postT1 -match 'brain=true' -and $postT1 -match 'att=nil')

        $res['A1_ExtermDC_LogAndNotify'] = if ($hostDcLogOk -and $hostVanillaOk -and $clientNotifyOk) {
            "PASS (detect=${dcSec}s, hostDc=$hostDcLogOk, vanilla=$hostVanillaOk, clientNotify=$clientNotifyOk)"
        } else {
            "FAIL (detect=${dcSec}s, hostDc=$hostDcLogOk, vanilla=$hostVanillaOk, clientNotify=$clientNotifyOk)"
        }
        $res['A2_ExtermDC_AIPhysicsAndMove'] = if ($extermPhysOk -and $aiAliveOk) {
            "PASS (aiMove=${aiMoveDist}cm | T0=$postT0)"
        } else {
            "FAIL (physOk=$extermPhysOk aiMove=${aiMoveDist}cm | T0=$postT0 | T1=$postT1)"
        }
        $res['A3_ExtermDC_VanillaDoors'] = if ($doorsOk) {
            "PASS (Host=$postScaleH | Surv=$postScaleC)"
        } else {
            "FAIL (Host=$postScaleH | Surv=$postScaleC)"
        }
    } catch {
        $res['A_Exception'] = "FAIL ($($_.Exception.Message))"
    } finally {
        Stop-MirrorProcs
        [System.Threading.Thread]::Sleep(700)
        $chk = Check-LogsAndDumps -SessionDir $sDir -SessionStartUtc $tStart
        $res['A4_Health'] = if ($chk.LuaErrors -eq 0 -and $chk.DmpCount -eq 0 -and $chk.VerMatch) {
            "PASS (LuaErr=0 DMP=0 $($chk.VersText))"
        } else {
            "FAIL (LuaErr=$($chk.LuaErrors) DMP=$($chk.DmpCount) VerMatch=$($chk.VerMatch) $($chk.VersText) | $($chk.ErrSample))"
        }
    }
    return $res
}

function Invoke-SessionB-RaccoonDisconnect {
    param([string]$RunDir)
    $sDir = Join-Path $RunDir 'SessionB_RaccoonDC'
    $qaDir = Join-Path $sDir 'qa_ipc'
    New-Item -ItemType Directory -Path $qaDir -Force | Out-Null
    $tStart = [DateTime]::UtcNow
    $res = [ordered]@{}

    try {
        $procMap = Launch-ThreePlayers -QaDir $qaDir
        $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' ("DEPART {0}" -f $MapName); $null = Wait-Qa $qaDir 'host' 'DEPART_' 8 $nh
        if (-not (Wait-AllInMap -QaDir $qaDir -Slots @('host','client1','client2') -MapName $MapName -ExpectedPlayers 3)) {
            throw "SessionB: Travel timeout to $MapName"
        }
        [System.Threading.Thread]::Sleep(3000)
        $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'SPAWN_RACCOONS'; $null = Wait-Qa $qaDir 'host' 'SPAWN_RACCOONS=' 8 $nh
        [System.Threading.Thread]::Sleep(1200)
        $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'LOAD_MISSION_AND_ARRIVE'; $null = Wait-Qa $qaDir 'host' 'MISSION_ARRIVE' 8 $nh

        $arrived = $false
        $sw = [Diagnostics.Stopwatch]::StartNew()
        while ($sw.Elapsed.TotalSeconds -lt 25) {
            [System.Threading.Thread]::Sleep(1500)
            $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'STATUS'
            $sh = Wait-Qa $qaDir 'host' 'STATUS' 4 $nh
            if ($sh -match 'Arrived=true' -and $sh -match 'Raccoons=3\b') { $arrived = $true; break }
        }
        if (-not $arrived) { throw "SessionB: Exterminator arrival timeout" }

        # Host takes over as Exterminator -> client1 & client2 are 2 enemy Raccoons!
        $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'EXEC dgex toggle'; $null = Wait-Qa $qaDir 'host' 'EXEC\[' 4 $nh
        [System.Threading.Thread]::Sleep(3500)

        $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'M3_DUMP_SCALING'
        $preScaleH = Wait-Qa $qaDir 'host' 'M3_SCALING' 5 $nh
        $nc = Get-ResLen $qaDir 'client1'; Send-Qa $qaDir 'client1' 'M3_DUMP_SCALING'
        $preScaleC = Wait-Qa $qaDir 'client1' 'M3_SCALING' 5 $nc
        $preOk = ($preScaleH -match 'NumP=2\b' -and $preScaleH -match 'isCoop=true,needCust=true,cust=2' -and $preScaleC -match 'isCoop=true,needCust=true,cust=2')
        Write-Host ("  [SessionB] Pre-DC 1v2 scaling ok={0} | Host={1}" -f $preOk, $preScaleH) -ForegroundColor DarkCyan

        # REAL hard kill of enemy Raccoon client2!
        $killPid = $procMap['client2'].Id
        Stop-Process -Id $killPid -Force -ErrorAction SilentlyContinue
        Write-Host ("  [SessionB] Killed enemy Raccoon client2 (PID={0}), waiting Host disconnect detection..." -f $killPid) -ForegroundColor Yellow

        $dcSec = Wait-HostPlayerCount -QaDir $qaDir -TargetPlayers 2 -TimeoutSec 50
        if ($dcSec -lt 0) { throw "SessionB: Host did not observe Players=2 within 50s after killing client2" }
        [System.Threading.Thread]::Sleep(1800)

        $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'M3_DUMP_SCALING'
        $postScaleH = Wait-Qa $qaDir 'host' 'M3_SCALING' 6 $nh
        $nc = Get-ResLen $qaDir 'client1'; Send-Qa $qaDir 'client1' 'M3_DUMP_SCALING'
        $postScaleC = Wait-Qa $qaDir 'client1' 'M3_SCALING' 6 $nc

        # Escape the sole remaining enemy Raccoon (client1) -> must immediately trigger RaccoonsWonTheLevel=true without stalling!
        $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'M3_ESCAPE_ENEMY 1'
        $escRes = Wait-Qa $qaDir 'host' 'M3_ESCAPE' 6 $nh
        [System.Threading.Thread]::Sleep(2500)
        $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'M4_EXTERM_STATE POST_ESC'
        $postEsc = Wait-Qa $qaDir 'host' 'M4_EXTERM_STATE\[POST_ESC\]' 6 $nh

        $shotStart = [DateTime]::UtcNow.AddSeconds(-1)
        Send-Qa $qaDir 'host' 'SHOT'
        Send-Qa $qaDir 'client1' 'SHOT'
        [System.Threading.Thread]::Sleep(2500)
        $hShot = Find-NewestShot -UserDir (Join-Path $MirrorRoot 'UserData\Multi_Host') -SinceUtc $shotStart
        $cShot = Find-NewestShot -UserDir (Join-Path $MirrorRoot 'UserData\Multi_Client') -SinceUtc $shotStart
        $collage = Join-Path $sDir '02_raccoon_dc_rescale_and_win.png'
        $null = [V081Collage]::StitchRow(
            @($(if ($hShot) { $hShot.FullName } else { '' }), $(if ($cShot) { $cShot.FullName } else { '' })),
            @("HOST (Exterm after Raccoon DC)", "CLIENT1 (Surviving Raccoon -> Escaped)"),
            $collage
        )

        $hLogTxt = Read-SharedUtf8Text -Path (Join-Path $MirrorRoot 'Host\RaccoonGame\Binaries\Win64\ue4ss\UE4SS.log')
        $cLogTxt = Read-SharedUtf8Text -Path (Join-Path $MirrorRoot 'Client\RaccoonGame\Binaries\Win64\ue4ss\UE4SS.log')

        $hostDcOk = ($hLogTxt -match '\[Disconnect\] 敌方浣熊掉线 \(3 -> 2\) -> 剩余敌方浣熊=1，已重算人数缩放、合作门并复核胜负')
        $clientNotifyOk = ($cLogTxt -match '\[Disconnect\]\[Client\] 收到浣熊掉线人数变更通知，已同步本地合作门敌方浣熊数=1')
        $rescaleOk = ($preOk -and $postScaleH -match 'NumP=1\b' -and $postScaleH -match 'isCoop=false,needCust=true,cust=1' -and $postScaleC -match 'isCoop=false,needCust=true,cust=1')
        $winOk = ($postEsc -match 'won=true' -or $hLogTxt -match '\[MatchEnd\].*全体敌方浣熊已逃脱')

        $res['B1_RaccoonDC_LogAndNotify'] = if ($hostDcOk -and $clientNotifyOk) {
            "PASS (detect=${dcSec}s, hostDc=$hostDcOk, clientNotify=$clientNotifyOk)"
        } else {
            "FAIL (detect=${dcSec}s, hostDc=$hostDcOk, clientNotify=$clientNotifyOk)"
        }
        $res['B2_RaccoonDC_CoopDoorDownscale'] = if ($rescaleOk) {
            "PASS (Pre=$preScaleH | PostH=$postScaleH | PostC=$postScaleC)"
        } else {
            "FAIL (preOk=$preOk | PostH=$postScaleH | PostC=$postScaleC)"
        }
        $res['B3_RaccoonDC_MatchEndNoStall'] = if ($winOk) {
            "PASS (esc=$escRes | state=$postEsc)"
        } else {
            "FAIL (esc=$escRes | state=$postEsc)"
        }
    } catch {
        $res['B_Exception'] = "FAIL ($($_.Exception.Message))"
    } finally {
        Stop-MirrorProcs
        [System.Threading.Thread]::Sleep(700)
        $chk = Check-LogsAndDumps -SessionDir $sDir -SessionStartUtc $tStart
        $res['B4_Health'] = if ($chk.LuaErrors -eq 0 -and $chk.DmpCount -eq 0 -and $chk.VerMatch) {
            "PASS (LuaErr=0 DMP=0 $($chk.VersText))"
        } else {
            "FAIL (LuaErr=$($chk.LuaErrors) DMP=$($chk.DmpCount) VerMatch=$($chk.VerMatch) $($chk.VersText) | $($chk.ErrSample))"
        }
    }
    return $res
}

function Invoke-SessionC-PreWaitDisconnect {
    param([string]$RunDir)
    $sDir = Join-Path $RunDir 'SessionC_PreWaitDC'
    $qaDir = Join-Path $sDir 'qa_ipc'
    New-Item -ItemType Directory -Path $qaDir -Force | Out-Null
    $tStart = [DateTime]::UtcNow
    $res = [ordered]@{}

    try {
        $procMap = Launch-ThreePlayers -QaDir $qaDir

        # Pick Client #2 via Lobby Mission Board -> Depart Map_Farm_01 (do NOT force van arrival!)
        $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'M4_TOGGLE_MISSION_BOARD'; $null = Wait-Qa $qaDir 'host' 'M4_MISSION_BOARD' 8 $nh
        [System.Threading.Thread]::Sleep(700)
        $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'EXEC dgex num 2'; $null = Wait-Qa $qaDir 'host' 'EXEC\[' 5 $nh
        [System.Threading.Thread]::Sleep(400)
        $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'EXEC dgex num 2'; $null = Wait-Qa $qaDir 'host' 'EXEC\[' 5 $nh
        [System.Threading.Thread]::Sleep(400)
        $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'M4_TOGGLE_MISSION_BOARD'; $null = Wait-Qa $qaDir 'host' 'M4_MISSION_BOARD' 8 $nh
        [System.Threading.Thread]::Sleep(500)

        $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' ("DEPART {0}" -f $MapName); $null = Wait-Qa $qaDir 'host' 'DEPART_' 8 $nh
        if (-not (Wait-AllInMap -QaDir $qaDir -Slots @('host','client1','client2') -MapName $MapName -ExpectedPlayers 3)) {
            throw "SessionC: Travel timeout to $MapName"
        }
        [System.Threading.Thread]::Sleep(2500)
        $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'SPAWN_RACCOONS'; $null = Wait-Qa $qaDir 'host' 'SPAWN_RACCOONS=' 8 $nh

        # Wait until one client enters PreMatchWait
        $pwSlot = $null
        $sw = [Diagnostics.Stopwatch]::StartNew()
        while ($sw.Elapsed.TotalSeconds -lt 22) {
            [System.Threading.Thread]::Sleep(1000)
            foreach ($pair in @(
                @{ Slot = 'client1'; Mirror = 'Client' },
                @{ Slot = 'client2'; Mirror = 'Client2' }
            )) {
                $txt = Read-SharedUtf8Text -Path (Join-Path $MirrorRoot ("{0}\RaccoonGame\Binaries\Win64\ue4ss\UE4SS.log" -f $pair.Mirror))
                if ($txt -match '\[PreWait\]\[Client\] 客机已进入灭杀员开局等待预览') {
                    $pwSlot = $pair.Slot; break
                }
            }
            if ($pwSlot) { break }
        }
        if (-not $pwSlot) { throw "SessionC: Picked client did not enter PreMatchWait" }
        $otherClient = if ($pwSlot -eq 'client1') { 'client2' } else { 'client1' }
        Write-Host ("  [SessionC] PreWait active on {0}; killing {0} (3P -> 2P redraw test)..." -f $pwSlot) -ForegroundColor Yellow

        # Kill #1: Kill PreWait Exterminator client (3P -> 2P must redraw!)
        Stop-Process -Id $procMap[$pwSlot].Id -Force -ErrorAction SilentlyContinue
        $dc1Sec = Wait-HostPlayerCount -QaDir $qaDir -TargetPlayers 2 -TimeoutSec 50
        if ($dc1Sec -lt 0) { throw "SessionC: Host did not observe Players=2 within 50s" }
        [System.Threading.Thread]::Sleep(2000)

        $hLog1 = Read-SharedUtf8Text -Path (Join-Path $MirrorRoot 'Host\RaccoonGame\Binaries\Win64\ue4ss\UE4SS.log')
        $pickFallbackOk = ($hLog1 -match '\[Disconnect\]\[PreWait\] 指定的备战灭杀员掉线 -> 已回退为随机抽选')
        $redrawOk = ($hLog1 -match '\[Disconnect\]\[PreWait\] 备战灭杀员掉线 -> 已自动重抽 \[.+\] 接替')

        # Kill #2: Kill remaining client (2P -> 1P must cleanly exit PreWait & restore vanilla count = 1!)
        Write-Host ("  [SessionC] Killing remaining client {0} (2P -> 1P vanilla fallback test)..." -f $otherClient) -ForegroundColor Yellow
        Stop-Process -Id $procMap[$otherClient].Id -Force -ErrorAction SilentlyContinue
        $dc2Sec = Wait-HostPlayerCount -QaDir $qaDir -TargetPlayers 1 -TimeoutSec 50
        if ($dc2Sec -lt 0) { throw "SessionC: Host did not observe Players=1 within 50s" }
        [System.Threading.Thread]::Sleep(2000)

        $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'EXEC dgex waitstatus'; $null = Wait-Qa $qaDir 'host' 'EXEC\[' 5 $nh
        [System.Threading.Thread]::Sleep(400)
        $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'M3_DUMP_SCALING'
        $soloScale = Wait-Qa $qaDir 'host' 'M3_SCALING' 6 $nh

        $hLog2 = Read-SharedUtf8Text -Path (Join-Path $MirrorRoot 'Host\RaccoonGame\Binaries\Win64\ue4ss\UE4SS.log')
        $soloFallbackOk = (
            ($hLog2 -match '\[Disconnect\]\[PreWait\] 备战灭杀员掉线且剩余人数<2 -> 已平滑回退原版合作') -or
            ($hLog2 -match '\[Disconnect\]\[PreWait\] 等待期对手全部掉线 -> 已退出备战并恢复自由浣熊')
        )
        $waitExitedOk = ($hLog2 -match '\[PreWait\] host waiting=false.*active=false.*camMode=none') -and ($soloScale -match 'NumP=1\b')

        $res['C1_PreWaitDC_3Pto2P_Redraw'] = if ($pickFallbackOk -and $redrawOk) {
            "PASS (detect=${dc1Sec}s, pickFallback=$pickFallbackOk, redraw=$redrawOk)"
        } else {
            "FAIL (detect=${dc1Sec}s, pickFallback=$pickFallbackOk, redraw=$redrawOk)"
        }
        $res['C2_PreWaitDC_2Pto1P_Vanilla'] = if ($soloFallbackOk -and $waitExitedOk) {
            "PASS (detect=${dc2Sec}s, soloFallback=$soloFallbackOk, scale=$soloScale)"
        } else {
            "FAIL (detect=${dc2Sec}s, soloFallback=$soloFallbackOk, waitExited=$waitExitedOk, scale=$soloScale)"
        }
    } catch {
        $res['C_Exception'] = "FAIL ($($_.Exception.Message))"
    } finally {
        Stop-MirrorProcs
        [System.Threading.Thread]::Sleep(700)
        $chk = Check-LogsAndDumps -SessionDir $sDir -SessionStartUtc $tStart
        $res['C3_Health'] = if ($chk.LuaErrors -eq 0 -and $chk.DmpCount -eq 0 -and $chk.VerMatch) {
            "PASS (LuaErr=0 DMP=0 $($chk.VersText))"
        } else {
            "FAIL (LuaErr=$($chk.LuaErrors) DMP=$($chk.DmpCount) VerMatch=$($chk.VerMatch) $($chk.VersText) | $($chk.ErrSample))"
        }
    }
    return $res
}

$allPass = $true
$summaryLines = @()
$summaryLines += "=== v$Version M4-3 Disconnect Fallback Verification ($Repeat x 3 sessions on $MapName) ==="
$summaryLines += "SuiteDir: $SuiteDir"

try {
    for ($r = 1; $r -le $Repeat; $r++) {
        Write-Host ""
        Write-Host ("================ REPEAT $r / $Repeat ================") -ForegroundColor Cyan
        $runDir = Join-Path $SuiteDir ("Run_{0}" -f $r)
        New-Item -ItemType Directory -Path $runDir -Force | Out-Null

        $resA = Invoke-SessionA-ExtermDisconnect -RunDir $runDir
        $resB = Invoke-SessionB-RaccoonDisconnect -RunDir $runDir
        $resC = Invoke-SessionC-PreWaitDisconnect -RunDir $runDir

        $summaryLines += ""
        $summaryLines += "--- Run $r ---"
        foreach ($tbl in @($resA, $resB, $resC)) {
            foreach ($k in $tbl.Keys) {
                $v = $tbl[$k]
                $isPass = $v.StartsWith('PASS')
                if (-not $isPass) { $allPass = $false }
                $color = if ($isPass) { 'Green' } else { 'Red' }
                Write-Host ("  [{0}] {1}" -f $k, $v) -ForegroundColor $color
                $summaryLines += ("  [{0}] {1}" -f $k, $v)
            }
        }
    }
} finally {
    Stop-MirrorProcs
    Cleanup-AllQaProbes
}

$summaryLines += ""
$summaryLines += ("OVERALL: {0}" -f $(if ($allPass) { "ALL PASS ($Repeat/$Repeat)" } else { "FAILED" }))
$summaryPath = Join-Path $SuiteDir 'SUMMARY.txt'
Set-Content -Path $summaryPath -Value ($summaryLines -join "`r`n") -Encoding UTF8

Write-Host ""
Write-Host ("SUMMARY written to: {0}" -f $summaryPath) -ForegroundColor Cyan
Write-Host ("OVERALL: {0}" -f $(if ($allPass) { "ALL PASS ($Repeat/$Repeat)" } else { "FAILED" })) -ForegroundColor $(if ($allPass) { 'Green' } else { 'Red' })
if (-not $allPass) { exit 1 }
exit 0
