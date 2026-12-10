param(
    [string[]]$PlayerCounts = @('3', '4'),
    [string[]]$ExtermRoles = @('Host', 'Client'),
    [string[]]$Maps = @('Map_Farm_01', 'Map_Office_02', 'Map_Hideout_01'),
    [switch]$IncludeRandomFairness,
    [int]$RandomDraws = 24,
    [string]$RunLabel = ''
)

Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
$ErrorActionPreference = 'Continue'

# Normalize comma-separated args when invoked via powershell -File
$PlayerCountsInt = @($PlayerCounts | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' } | ForEach-Object { [int]$_ })
foreach ($nChk in $PlayerCountsInt) {
    if ($nChk -lt 2 -or $nChk -gt 4) { throw "Invalid PlayerCount=$nChk (must be 2..4)" }
}
$ExtermRoles = @($ExtermRoles | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' })
$Maps        = @($Maps        | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' })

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
$tag = if ([string]::IsNullOrWhiteSpace($RunLabel)) { "M3_${ts}" } else { "${RunLabel}_${ts}" }
$SuiteDir = Join-Path $TestsDir "evidence\v${Version}\${tag}"
New-Item -ItemType Directory -Path $SuiteDir -Force | Out-Null

Add-Type -ReferencedAssemblies @('System.Drawing') -TypeDefinition @"
using System;
using System.Drawing;
using System.Drawing.Imaging;

public class M3Collage {
    public static bool StitchGrid(string[] paths, string[] titles, string outPath) {
        try {
            int n = paths.Length;
            if (n == 0) return false;
            Bitmap[] bmps = new Bitmap[n];
            int cellW = 0, cellH = 0;
            for (int i = 0; i < n; i++) {
                if (System.IO.File.Exists(paths[i])) {
                    bmps[i] = new Bitmap(paths[i]);
                    if (bmps[i].Width > cellW) cellW = bmps[i].Width;
                    if (bmps[i].Height > cellH) cellH = bmps[i].Height;
                }
            }
            if (cellW == 0 || cellH == 0) return false;
            int cols = 2;
            int rows = (n + 1) / 2;
            int pad = 10, hdr = 26;
            int totalW = cols * cellW + (cols + 1) * pad;
            int totalH = rows * (cellH + hdr) + (rows + 1) * pad;
            using (var dst = new Bitmap(totalW, totalH))
            using (var g = Graphics.FromImage(dst)) {
                g.Clear(Color.FromArgb(18, 20, 24));
                using (var font = new Font("Segoe UI", 11, FontStyle.Bold))
                using (var br = new SolidBrush(Color.FromArgb(130, 225, 255))) {
                    for (int i = 0; i < n; i++) {
                        int c = i % cols;
                        int r = i / cols;
                        int x = pad + c * (cellW + pad);
                        int y = pad + r * (cellH + hdr + pad);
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
    param([string]$UserDir, [int]$W, [int]$H, [int]$Fps, [int]$ResQual = 50)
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
    # Cap texture streaming pool & disable heavy Lumen/VSM passes in isolated multi-instance UserData to avoid 6GB VRAM RenderThread timeout on 4P reloads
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

function Read-SharedUtf8Lines {
    param([string]$Path)
    $txt = Read-SharedUtf8Text -Path $Path
    if ([string]::IsNullOrEmpty($txt)) { return @() }
    return @($txt -split "`r?`n")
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

function Stage-MultiMirrors {
    param([string[]]$MirrorNames, [int]$W, [int]$H, [int]$Fps)
    $luaFiles = Get-ChildItem -Path $SrcScripts -Filter '*.lua' | Sort-Object Name
    foreach ($m in $MirrorNames) {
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
        Write-LowGraphicsIni -UserDir $userDir -W $W -H $H -Fps $Fps -ResQual $(if ($W -le 360) { 35 } else { 50 })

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

        # Stage DualAutoQA on ALL N mirrors so every client can audit stealth/scaling/pings/shots!
        $qaModDir = Join-Path $modsDir 'DualAutoQA\Scripts'
        New-Item -ItemType Directory -Path $qaModDir -Force | Out-Null
        Copy-Item -Path $QaSrc -Destination (Join-Path $qaModDir 'main.lua') -Force
        Set-Content -Path (Join-Path $modsDir 'DualAutoQA\enabled.txt') -Value '' -Encoding ASCII
        Set-Content -Path (Join-Path $modsDir 'mods.txt') -Value "DGExterminatorPlay : 1`r`nDualAutoQA : 1`r`n" -Encoding ASCII

        Remove-Item (Join-Path $ue4ssDir 'UE4SS.log') -Force -ErrorAction SilentlyContinue
        Get-ChildItem -Path $binDir -Filter '*.dmp' -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
    }
}

function Invoke-M3Run {
    param([int]$TotalPlayers, [string]$ExtermRole, [string]$MapName, [bool]$DoRandomTest)

    $enemyCount = $TotalPlayers - 1
    $modeTag = "1v$enemyCount"
    $runDir = Join-Path $SuiteDir ("{0}_{1}_{2}" -f $modeTag, $ExtermRole, $MapName)
    $qaDir  = Join-Path $runDir 'qa_ipc'
    New-Item -ItemType Directory -Path $qaDir -Force | Out-Null

    $mirrorNames = @('Host')
    $slots       = @('host')
    for ($i = 1; $i -lt $TotalPlayers; $i++) {
        $mirrorNames += if ($i -eq 1) { 'Client' } else { "Client$i" }
        $slots       += "client$i"
    }

    # Pick which slot becomes Exterminator: Host = slot 1; Client = last client slot (Client2 in 1v2, Client3 in 1v3)
    $extermSlotIdx = if ($ExtermRole -eq 'Host') { 0 } else { $TotalPlayers - 1 }
    $extermSlotName = $slots[$extermSlotIdx]
    $resW = if ($TotalPlayers -ge 4) { 320 } else { 480 }
    $resH = if ($TotalPlayers -ge 4) { 180 } else { 270 }
    $fps  = if ($TotalPlayers -ge 4) { 18 } else { 24 }
    $runStartUtc = [DateTime]::UtcNow

    $cells = [ordered]@{}
    $procMap = [ordered]@{}
    $readyFile = Join-Path $MirrorRoot 'host_ready.txt'

    Write-Host ''
    Write-Host ("================================================================") -ForegroundColor Cyan
    Write-Host ("  M3 RUN: {0} ({1}P) | Exterm={2} ({3}) | Map={4}" -f $modeTag, $TotalPlayers, $ExtermRole, $extermSlotName, $MapName) -ForegroundColor Cyan
    Write-Host ("================================================================") -ForegroundColor Cyan

    Stop-MirrorProcs
    [System.Threading.Thread]::Sleep(600)
    Remove-Item $readyFile -Force -ErrorAction SilentlyContinue

    try {
        Stage-MultiMirrors -MirrorNames $mirrorNames -W $resW -H $resH -Fps $fps

        $env:SteamAppId           = '2870790'
        $env:SteamGameId          = '2870790'
        $env:DGEX_DUAL_AUTO       = '1'
        $env:DGEX_DUAL_MAP        = 'Map_Lobby'
        $env:DGEX_DUAL_READY_FILE = $readyFile
        $env:DGEX_DUAL_ADDR       = '127.0.0.1:7777'
        $env:DGEX_QA_DIR          = $qaDir

        $positions = @(
            @{ X = 10;  Y = 20  },
            @{ X = 510; Y = 20  },
            @{ X = 10;  Y = 330 },
            @{ X = 510; Y = 330 }
        )

        for ($i = 0; $i -lt $TotalPlayers; $i++) {
            $m = $mirrorNames[$i]
            $sl = $slots[$i]
            $binDir  = Join-Path $MirrorRoot ("{0}\RaccoonGame\Binaries\Win64" -f $m)
            $userDir = Join-Path $MirrorRoot ("UserData\Multi_{0}" -f $m)
            $pos = $positions[$i]
            $argsStr = "-windowed -ResX=$resW -ResY=$resH -WinX=$($pos.X) -WinY=$($pos.Y) -nosound -UserDir=`"$userDir`""
            $env:DGEX_DUAL_ROLE = if ($i -eq 0) { 'HOST' } else { 'CLIENT' }
            $env:DGEX_QA_SLOT   = $sl.ToUpper()
            $procMap[$sl] = Start-Process -FilePath (Join-Path $binDir 'RaccoonGame-Win64-Shipping.exe') -ArgumentList $argsStr -WorkingDirectory $binDir -PassThru
            Start-Sleep -Seconds 3
        }
        foreach ($k in @('DGEX_DUAL_ROLE','DGEX_QA_SLOT','DGEX_DUAL_AUTO','DGEX_DUAL_MAP','DGEX_DUAL_READY_FILE','DGEX_DUAL_ADDR','DGEX_QA_DIR')) {
            Remove-Item "Env:$k" -ErrorAction SilentlyContinue
        }

        # 1. Wait for Lobby Players == TotalPlayers
        $lobbyOk = $false
        $sw = [Diagnostics.Stopwatch]::StartNew()
        while ($sw.Elapsed.TotalSeconds -lt 70) {
            $nh = Get-ResLen $qaDir 'host'
            Send-Qa $qaDir 'host' 'STATUS'
            $st = Wait-Qa $qaDir 'host' 'STATUS' 4 $nh
            if ($st -and $st -match 'Map_Lobby' -and $st -match ("Players={0}\b" -f $TotalPlayers)) {
                $lobbyOk = $true; break
            }
            [System.Threading.Thread]::Sleep(1500)
        }
        if (-not $lobbyOk) { throw "Timeout waiting for Map_Lobby Players=$TotalPlayers" }
        [System.Threading.Thread]::Sleep(800)

        # 2. Depart to target Map + Spawn Raccoons + Force Exterminator Arrival
        $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' ("DEPART {0}" -f $MapName); $null = Wait-Qa $qaDir 'host' 'DEPART_' 8 $nh
        $inMap = $false
        $sw2 = [Diagnostics.Stopwatch]::StartNew()
        while ($sw2.Elapsed.TotalSeconds -lt 50) {
            [System.Threading.Thread]::Sleep(2000)
            $allIn = $true
            foreach ($sl in $slots) {
                $ns = Get-ResLen $qaDir $sl; Send-Qa $qaDir $sl 'STATUS'
                $ss = Wait-Qa $qaDir $sl 'STATUS' 4 $ns
                if (-not ($ss -and $ss -match [regex]::Escape($MapName) -and $ss -match ("Players={0}\b" -f $TotalPlayers))) {
                    $allIn = $false; break
                }
            }
            if ($allIn) { $inMap = $true; break }
        }
        if (-not $inMap) { throw "Timeout SeamlessTravel to $MapName for all $TotalPlayers instances" }

        [System.Threading.Thread]::Sleep(3500)
        $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'SPAWN_RACCOONS'; $null = Wait-Qa $qaDir 'host' 'SPAWN_RACCOONS=' 8 $nh
        [System.Threading.Thread]::Sleep(1500)
        $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'LOAD_MISSION_AND_ARRIVE'; $null = Wait-Qa $qaDir 'host' 'MISSION_ARRIVE' 8 $nh

        $arrived = $false
        $sw3 = [Diagnostics.Stopwatch]::StartNew()
        while ($sw3.Elapsed.TotalSeconds -lt 25) {
            [System.Threading.Thread]::Sleep(1800)
            $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'STATUS'
            $sh = Wait-Qa $qaDir 'host' 'STATUS' 4 $nh
            if ($sh -match 'Arrived=true' -and $sh -match ("Raccoons={0}\b" -f $TotalPlayers)) { $arrived = $true; break }
        }
        $cells['1_入房换图与全员出生'] = if ($arrived) { "PASS ($TotalPlayers/$TotalPlayers in $MapName)" } else { "FAIL (arrived=$arrived)" }

        # Install ping spy on ALL instances before takeover/alerts
        foreach ($sl in $slots) {
            $ns = Get-ResLen $qaDir $sl; Send-Qa $qaDir $sl 'M3_INSTALL_PING_SPY'
            $null = Wait-Qa $qaDir $sl 'M3_PING_SPY' 4 $ns
        }

        # 3. Takeover target slot (Host or Client) & check opening mode menu / ForcePlayers scaling
        # Check if opening mode menu appeared in Host log (important for Map_Hideout_01!)
        $hostLogPath = Join-Path $MirrorRoot 'Host\RaccoonGame\Binaries\Win64\ue4ss\UE4SS.log'
        $hostTxtPre = Read-SharedUtf8Text -Path $hostLogPath
        $modeMenuShown = ($hostTxtPre -match '开局模式选择:')

        # List players and select desired slot
        $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'EXEC dgex list'; $null = Wait-Qa $qaDir 'host' 'EXEC\[' 4 $nh
        [System.Threading.Thread]::Sleep(300)

        # For Client role: advance selectedPlayerIdx $extermSlotIdx times (Host=0, Client1=1, Client2=2, Client3=3)
        for ($step = 0; $step -lt $extermSlotIdx; $step++) {
            $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'EXEC dgex next'; $null = Wait-Qa $qaDir 'host' 'EXEC\[' 4 $nh
            [System.Threading.Thread]::Sleep(200)
        }
        $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'EXEC dgex toggle'; $null = Wait-Qa $qaDir 'host' 'EXEC\[' 4 $nh
        [System.Threading.Thread]::Sleep(3800)

        # Determine which client slot actually became driver (since listPlayers sorts clients by PC FullName)
        $actualExtermSlot = $extermSlotName
        foreach ($sl in $slots) {
            $ns = Get-ResLen $qaDir $sl; Send-Qa $qaDir $sl 'M3_AUDIT_STEALTH'
            $sa = Wait-Qa $qaDir $sl 'M3_STEALTH' 4 $ns
            if ($sa -and $sa -match 'isDriver=true') { $actualExtermSlot = $sl; break }
        }
        Write-Host ("  [Takeover] TargetRole={0} | ActualExtermSlot={1} | ModeMenuShown={2}" -f $ExtermRole, $actualExtermSlot, $modeMenuShown) -ForegroundColor DarkCyan

        # 3a. Takeover camera & capsule check + 3-up/4-up visual screenshot!
        $ne = Get-ResLen $qaDir $actualExtermSlot; Send-Qa $qaDir $actualExtermSlot 'CAMCAP M3_TAKEOVER'
        $cc = Wait-Qa $qaDir $actualExtermSlot 'CAMCAP\[M3_TAKEOVER\]' 6 $ne
        $capOk = ($cc -and $cc -match 'armLen=400\.0' -and $cc -match 'relZ=5\.6' -and $cc -match 'sinkCm=([\-0-9\.]+)' -and ([double]$Matches[1] -le 15.0))
        $roleMatchOk = if ($ExtermRole -eq 'Host') { $actualExtermSlot -eq 'host' } else { $actualExtermSlot -ne 'host' }
        $cells['2_接管与胶囊相机'] = if ($capOk -and $roleMatchOk) { "PASS (slot=$actualExtermSlot | $cc)" } else { "FAIL (slot=$actualExtermSlot, roleOk=$roleMatchOk | $cc)" }
        $cells['2b_开局模式菜单触发'] = if ($modeMenuShown) { "PASS (ModeMenuShown=True on $MapName)" } else { "FAIL (ModeMenuShown=False on $MapName)" }

        # Capture synchronized multi-view collage right after takeover
        $shotStart = [DateTime]::UtcNow.AddSeconds(-1)
        foreach ($sl in $slots) { Send-Qa $qaDir $sl 'SHOT' }
        [System.Threading.Thread]::Sleep(2800)
        $shotPaths = @(); $shotTitles = @()
        for ($i = 0; $i -lt $TotalPlayers; $i++) {
            $m = $mirrorNames[$i]; $sl = $slots[$i]
            $uDir = Join-Path $MirrorRoot ("UserData\Multi_{0}" -f $m)
            $sf = Find-NewestShot -UserDir $uDir -SinceUtc $shotStart
            $tagRole = if ($sl -eq $actualExtermSlot) { 'EXTERM' } else { 'RACCOON' }
            $shotTitles += ("{0} [{1}] ({2} {3})" -f $sl.ToUpper(), $tagRole, $modeTag, $MapName)
            $shotPaths += if ($sf) { $sf.FullName } else { '' }
        }
        $collageOut = Join-Path $runDir '01_takeover_collage.png'
        $null = [M3Collage]::StitchGrid($shotPaths, $shotTitles, $collageOut)

        # 4. Scaling & Co-Op Mega-Door check across ALL N instances!
        $scaleLines = @()
        $hostScaleOk = $false
        $allClientDoorsOk = $true
        $hasCoopDoors = $false
        foreach ($sl in $slots) {
            $ns = Get-ResLen $qaDir $sl; Send-Qa $qaDir $sl 'M3_DUMP_SCALING'
            $scLine = Wait-Qa $qaDir $sl 'M3_SCALING' 6 $ns
            $scaleLines += $scLine
            if ($sl -eq 'host') {
                $npOk = ($scLine -match ("NumP={0}\b" -f $enemyCount))
                $f4Ok = ($scLine -match 'Dbg4Off=true' -and $scLine -match 'FourPAct=false')
                $hostScaleOk = ($npOk -and $f4Ok)
            }
            if ($scLine -and $scLine -match 'CoOp=\[([^\]]+)\]') {
                $coopBody = $Matches[1]
                if ($coopBody.Length -gt 0) {
                    $hasCoopDoors = $true
                    # Every CoOp door in 1v2/1v3 must have isCoop=true,needCust=true,cust=$enemyCount
                    $doorEntries = $coopBody -split ';'
                    foreach ($de in $doorEntries) {
                        if ($de -notmatch ("isCoop=true,needCust=true,cust={0}\)" -f $enemyCount)) {
                            if ($sl -ne $actualExtermSlot) {
                                $allClientDoorsOk = $false
                            } elseif ($sl -eq 'host') {
                                $allClientDoorsOk = $false
                            }
                        }
                    }
                }
            }
        }
        # Test actual N-1 enemy raccoons activating CoOp door on Host!
        $coopOpenRes = 'no_coop_door'
        $coopOpenOk = $true
        if ($hasCoopDoors) {
            $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'M3_TEST_COOP_DOOR_OPEN'
            $coopOpenRes = Wait-Qa $qaDir 'host' 'M3_COOP_DOOR_OPEN' 6 $nh
            $coopOpenOk = ($coopOpenRes -and $coopOpenRes -match ("enemies={0}\b" -f $enemyCount) -and $coopOpenRes -match ("reqCust={0}\b" -f $enemyCount) -and $coopOpenRes -match 'needCust=true' -and $coopOpenRes -match ("attLen={0}\b" -f $enemyCount))
        }
        $hostLogScale = Read-SharedUtf8Text -Path $hostLogPath
        $noLobbyMut = ($hostLogScale -notmatch 'MaxLobbyPlayers:')
        $cells['3_人数缩放与合作大门'] = if ($hostScaleOk -and $allClientDoorsOk -and $coopOpenOk -and $noLobbyMut) {
            "PASS (menu=$modeMenuShown | hostOk=$hostScaleOk doorsOk=$allClientDoorsOk noLobbyMut=$noLobbyMut open=[$coopOpenRes] | $($scaleLines -join ' || '))"
        } else {
            "FAIL (menu=$modeMenuShown | hostOk=$hostScaleOk doorsOk=$allClientDoorsOk noLobbyMut=$noLobbyMut open=[$coopOpenRes] | $($scaleLines -join ' || '))"
        }

        # 5. Stealth UI masking audit across ALL N instances!
        $stealthLines = @()
        $stealthExOk = $false
        $stealthRacOk = $true
        foreach ($sl in $slots) {
            $ns = Get-ResLen $qaDir $sl; Send-Qa $qaDir $sl 'M3_AUDIT_STEALTH'
            $stL = Wait-Qa $qaDir $sl 'M3_STEALTH' 6 $ns
            $stealthLines += $stL
            if ($sl -eq $actualExtermSlot) {
                # Exterminator must see ALL N-1 enemy raccoons hidden (hiddenNt == enemyCount AND cdOff == enemyCount)
                if ($stL -and $stL -match ("others={0}\b" -f $enemyCount) -and $stL -match ("hiddenNt={0}\b" -f $enemyCount) -and $stL -match ("cdOff={0}\b" -f $enemyCount)) {
                    $stealthExOk = $true
                }
            } else {
                # Non-exterminator Raccoon clients must NOT have stealth hiding their teammates (visNt >= 1 when others >= 1)
                if ($stL -and $stL -match 'others=(\d+)' -and [int]$Matches[1] -ge 1) {
                    if ($stL -notmatch 'visNt=(\d+)' -or [int]$Matches[1] -lt 1) {
                        $stealthRacOk = $false
                    }
                }
            }
        }
        $cells['4_多人视角信息遮蔽'] = if ($stealthExOk -and $stealthRacOk) {
            "PASS ($($stealthLines -join ' || '))"
        } else {
            "FAIL (exOk=$stealthExOk racOk=$stealthRacOk | $($stealthLines -join ' || '))"
        }

        # 6. Concurrent Multi-Source Alerts & Unicast Isolation!
        $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'M3_TEST_CONCURRENT_ALERTS'
        $alTrig = Wait-Qa $qaDir 'host' 'M3_CONCURRENT_ALERTS' 6 $nh
        [System.Threading.Thread]::Sleep(1800)
        $pingLines = @()
        $exPingOk = $false
        $racLeakZero = $true
        foreach ($sl in $slots) {
            $ns = Get-ResLen $qaDir $sl; Send-Qa $qaDir $sl 'M3_PING_STATS'
            $pl = Wait-Qa $qaDir $sl 'M3_PING_STATS' 4 $ns
            $pingLines += $pl
            if ($sl -eq $actualExtermSlot) {
                if ($pl -and $pl -match 'localOnly=(\d+)' -and [int]$Matches[1] -ge 2) { $exPingOk = $true }
            } else {
                if ($pl -and $pl -match 'localOnly=(\d+)' -and [int]$Matches[1] -gt 0) { $racLeakZero = $false }
            }
        }
        # Also verify Host logged 2x [Alerts][T1]
        $hostTxtAl = Read-SharedUtf8Lines -Path $hostLogPath
        $t1Count = @($hostTxtAl | Where-Object { $_ -match '\[Alerts\]\[T1\]' }).Count
        $cells['5_多源并发警报与单播隔离'] = if ($exPingOk -and $racLeakZero -and $t1Count -ge 2) {
            "PASS (HostT1=$t1Count | $($pingLines -join ' || '))"
        } else {
            "FAIL (HostT1=$t1Count exPingOk=$exPingOk racLeakZero=$racLeakZero | $($pingLines -join ' || '))"
        }

        # 7. Simultaneous Multi-Raccoon Face-Latch (2 or 3 raccoons!) + G Rage Fling ALL!
        $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'M3_MULTI_FACE_LATCH'
        $ml = Wait-Qa $qaDir 'host' 'M3_MULTI_LATCH' 6 $nh
        [System.Threading.Thread]::Sleep(400)
        $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'M3_CHECK_MULTI_FACE_LATCH'
        $mlPre = Wait-Qa $qaDir 'host' 'M3_LATCH_STATE' 5 $nh

        # Fire G rage from Exterminator slot!
        $ne = Get-ResLen $qaDir $actualExtermSlot; Send-Qa $qaDir $actualExtermSlot 'EXEC dgex rage'
        $null = Wait-Qa $qaDir $actualExtermSlot 'EXEC\[' 5 $ne
        [System.Threading.Thread]::Sleep(1200)
        $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'M3_CHECK_MULTI_FACE_LATCH'
        $mlPost = Wait-Qa $qaDir 'host' 'M3_LATCH_STATE' 5 $nh

        $latchPreOk  = ($mlPre -and $mlPre -match 'exAtt=true' -and $mlPre -match ("stillAtt={0}/{0}\b" -f $enemyCount))
        $latchPostOk = ($mlPost -and $mlPost -match 'exAtt=false' -and $mlPost -match ("stillAtt=0/{0}\b" -f $enemyCount))
        $cells['6_多人同时扑脸与暴怒全甩飞'] = if ($latchPreOk -and $latchPostOk) {
            "PASS (pre=[$mlPre] -> post=[$mlPost])"
        } else {
            "FAIL (pre=[$mlPre] -> post=[$mlPost])"
        }

        # 8. Multi-Raccoon Capture (verify 1v1 self-rescue stays OFF!) + Teammate Cage Rescue (freeing 1 in 1v2, 2 in 1v3!)
        $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'M3_CAPTURE_ENEMY 1'
        $cap1 = Wait-Qa $qaDir 'host' 'M3_CAPTURE' 6 $nh
        [System.Threading.Thread]::Sleep(1200)
        $cap2 = 'skip_1v2'
        if ($enemyCount -ge 3) {
            $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'M3_CAPTURE_ENEMY 2'
            $cap2 = Wait-Qa $qaDir 'host' 'M3_CAPTURE' 6 $nh
            [System.Threading.Thread]::Sleep(1200)
        }
        $capPreOk = ($cap1 -and $cap1 -match 'cap=1\b' -and $cap1 -match 'selfEsc=false' -and $cap1 -match 'lost=false')
        if ($enemyCount -ge 3) {
            $capPreOk = $capPreOk -and ($cap2 -and $cap2 -match 'cap=2\b' -and $cap2 -match 'selfEsc=false' -and $cap2 -match 'lost=false')
        }

        # Free rescuer (last enemy raccoon) unlocks cage -> frees ALL captured teammates!
        $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' ("M3_RESCUE_CAGE {0}" -f $enemyCount)
        $resOut = Wait-Qa $qaDir 'host' 'M3_RESCUE' 6 $nh
        [System.Threading.Thread]::Sleep(1200)
        # Re-verify capture count dropped to 0
        $resOk = ($resOut -and $resOut -match 'ok=true' -and $resOut -match 'remainCap=0\b' -and $resOut -match 'cageLen=0\b')
        $cells['7_多浣熊抓捕禁自救与同伴救人'] = if ($capPreOk -and $resOk) {
            "PASS (cap1=[$cap1] cap2=[$cap2] rescue=[$resOut])"
        } else {
            "FAIL (capPreOk=$capPreOk resOk=$resOk | cap1=[$cap1] cap2=[$cap2] rescue=[$resOut])"
        }

        # 9. Mixed Win Accounting (1 captured + remaining escaped; in 1v3 verify partial-still-free does NOT win early!)
        $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'M3_CAPTURE_ENEMY 1'
        $mCap = Wait-Qa $qaDir 'host' 'M3_CAPTURE' 6 $nh
        [System.Threading.Thread]::Sleep(800)

        $prematureWin = $false
        $escDetails = @()
        for ($ei = 2; $ei -le $enemyCount; $ei++) {
            $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' ("M3_ESCAPE_ENEMY {0}" -f $ei)
            $eOut = Wait-Qa $qaDir 'host' 'M3_ESCAPE' 6 $nh
            $escDetails += $eOut
            if ($ei -lt $enemyCount) {
                # Still free raccoon(s) remaining -> MUST NOT win yet!
                [System.Threading.Thread]::Sleep(1800)
                $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'MATCH_END_STATE'
                $meMid = Wait-Qa $qaDir 'host' 'MATCH_END' 5 $nh
                if ($meMid -and $meMid -match 'won=true') { $prematureWin = $true }
            }
        }
        # Wait up to 6s for partialEscaped (2.5s hold) -> RaccoonsWinThisLevel
        $mixedWinOk = $false
        $meWin = ''
        $swW = [Diagnostics.Stopwatch]::StartNew()
        while ($swW.Elapsed.TotalSeconds -lt 7.0) {
            [System.Threading.Thread]::Sleep(700)
            $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'MATCH_END_STATE'
            $meWin = Wait-Qa $qaDir 'host' 'MATCH_END' 4 $nh
            if ($meWin -and $meWin -match 'won=true') { $mixedWinOk = $true; break }
        }
        $cells['8_混合胜负统计_部分逃脱获胜'] = if ($mixedWinOk -and (-not $prematureWin)) {
            "PASS (premature=$prematureWin | $meWin | $($escDetails -join '; '))"
        } else {
            "FAIL (mixedWinOk=$mixedWinOk premature=$prematureWin | $meWin | cap=[$mCap] esc=[$($escDetails -join '; ')])"
        }

        # 10. Retry Mission SeamlessTravel with all N players -> All-Captured Loss!
        [System.Threading.Thread]::Sleep(1500)
        $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'RETRY_MISSION'
        $null = Wait-Qa $qaDir 'host' 'RETRY_OK' 6 $nh
        [System.Threading.Thread]::Sleep(7500)
        $retryOk = $false
        $swR = [Diagnostics.Stopwatch]::StartNew()
        while ($swR.Elapsed.TotalSeconds -lt 35) {
            $allBack = $true
            foreach ($sl in $slots) {
                $ns = Get-ResLen $qaDir $sl; Send-Qa $qaDir $sl 'STATUS'
                $ss = Wait-Qa $qaDir $sl 'STATUS' 4 $ns
                if (-not ($ss -and $ss -match [regex]::Escape($MapName) -and $ss -match ("Players={0}\b" -f $TotalPlayers))) {
                    $allBack = $false; break
                }
            }
            if ($allBack) { $retryOk = $true; break }
            [System.Threading.Thread]::Sleep(1500)
        }

        $allCapLoseOk = $false
        $meLose = 'retry_failed'
        if ($retryOk) {
            [System.Threading.Thread]::Sleep(2500)
            $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'SPAWN_RACCOONS'; $null = Wait-Qa $qaDir 'host' 'SPAWN_RACCOONS=' 8 $nh
            [System.Threading.Thread]::Sleep(1200)
            $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'LOAD_MISSION_AND_ARRIVE'; $null = Wait-Qa $qaDir 'host' 'MISSION_ARRIVE' 8 $nh
            [System.Threading.Thread]::Sleep(4500)
            # Re-possess Exterminator (Host) cleanly for All-Captured Loss test
            $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'EXEC dgex toggle'; $null = Wait-Qa $qaDir 'host' 'EXEC\[' 4 $nh
            [System.Threading.Thread]::Sleep(2500)
            for ($ci = 1; $ci -le $enemyCount; $ci++) {
                $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' ("M3_CAPTURE_ENEMY {0}" -f $ci)
                $null = Wait-Qa $qaDir 'host' 'M3_CAPTURE' 6 $nh
                [System.Threading.Thread]::Sleep(500)
            }
            $swL = [Diagnostics.Stopwatch]::StartNew()
            while ($swL.Elapsed.TotalSeconds -lt 6.0) {
                [System.Threading.Thread]::Sleep(700)
                $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'MATCH_END_STATE'
                $meLose = Wait-Qa $qaDir 'host' 'MATCH_END' 4 $nh
                if ($meLose -and $meLose -match 'lost=true') { $allCapLoseOk = $true; break }
            }
        }
        $cells['9_多人重试与全员抓捕结算'] = if ($retryOk -and $allCapLoseOk) {
            "PASS (retry=true | $meLose)"
        } else {
            "FAIL (retry=$retryOk loseOk=$allCapLoseOk | $meLose)"
        }

        # 11. Optional: Random Selection Fairness distribution test ($RandomDraws draws of dgex random!)
        if ($DoRandomTest) {
            $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'EXEC dgex stop'; $null = Wait-Qa $qaDir 'host' 'EXEC\[' 4 $nh
            [System.Threading.Thread]::Sleep(500)
            $beforeLines = (Read-SharedUtf8Lines -Path $hostLogPath).Count
            for ($d = 1; $d -le $RandomDraws; $d++) {
                $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'EXEC dgex random'; $null = Wait-Qa $qaDir 'host' 'EXEC\[' 4 $nh
                [System.Threading.Thread]::Sleep(260)
                $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'EXEC dgex stop'; $null = Wait-Qa $qaDir 'host' 'EXEC\[' 4 $nh
                [System.Threading.Thread]::Sleep(200)
            }
            $allHostLines = Read-SharedUtf8Lines -Path $hostLogPath
            $counts = @{}
            for ($p = 1; $p -le $TotalPlayers; $p++) { $counts[$p] = 0 }
            $totalParsed = 0
            for ($li = $beforeLines; $li -lt $allHostLines.Count; $li++) {
                if ($allHostLines[$li] -match '随机抽取灭杀员玩家:.*\((\d+)/(\d+)\)') {
                    $picked = [int]$Matches[1]
                    if ($counts.ContainsKey($picked)) { $counts[$picked]++; $totalParsed++ }
                }
            }
            $distStr = ((1..$TotalPlayers | ForEach-Object { "P$_=$($counts[$_])" }) -join ', ')
            $minHit = ($counts.Values | Measure-Object -Minimum).Minimum
            $maxHit = ($counts.Values | Measure-Object -Maximum).Maximum
            # Fairness sanity: all N slots hit at least once, and no single slot hogs >60% of draws
            $fairOk = ($totalParsed -ge [Math]::Floor($RandomDraws * 0.9) -and $minHit -ge 1 -and $maxHit -le [Math]::Ceiling($RandomDraws * 0.6))
            $cells['10_灭杀员随机抽选公平性'] = if ($fairOk) {
                "PASS (n=$totalParsed/$RandomDraws | $distStr)"
            } else {
                "FAIL (n=$totalParsed/$RandomDraws | $distStr)"
            }
        }
    } catch {
        $cells['FATAL_ERR'] = "FAIL ($($_.Exception.Message))"
    } finally {
        Stop-MirrorProcs
        [System.Threading.Thread]::Sleep(600)
        Cleanup-AllQaProbes
    }

    # Audit logs, DMPs & UE5 Saved\Crashes across ALL N instances!
    $totalDmp = 0
    $totalUeCrashes = 0
    $totalLuaErr = 0
    $verSet = @{}
    $auditParts = @()
    for ($i = 0; $i -lt $TotalPlayers; $i++) {
        $m = $mirrorNames[$i]; $sl = $slots[$i]
        $binDir = Join-Path $MirrorRoot ("{0}\RaccoonGame\Binaries\Win64" -f $m)
        $dmps = @(Get-ChildItem -Path $binDir -Filter '*.dmp' -ErrorAction SilentlyContinue)
        $totalDmp += $dmps.Count
        $uCrashDir = Join-Path $MirrorRoot ("UserData\Multi_{0}\Saved\Crashes" -f $m)
        $newCrashes = if (Test-Path $uCrashDir) {
            @(Get-ChildItem -Path $uCrashDir -Directory -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTimeUtc -ge $runStartUtc })
        } else { @() }
        $totalUeCrashes += $newCrashes.Count
        $lSrc = Join-Path $binDir 'ue4ss\UE4SS.log'
        $lDst = Join-Path $runDir ("UE4SS_{0}.log" -f $sl)
        $lErr = 0; $ver = 'missing'
        if (Test-Path $lSrc) {
            Copy-Item -Path $lSrc -Destination $lDst -Force
            $lines = @(Get-Content $lSrc -ErrorAction SilentlyContinue)
            $lErr = @($lines | Where-Object { $_ -match 'Lua Error|Execution Error|stack traceback' }).Count
            $vLine = ($lines | Where-Object { $_ -match 'DGExterminatorPlay v([0-9\.]+)' } | Select-Object -First 1)
            if ($vLine -and $vLine -match 'DGExterminatorPlay v([0-9\.]+)') { $ver = $Matches[1] }
        }
        $totalLuaErr += $lErr
        $verSet[$ver] = $true
        $auditParts += ("{0}(v={1},dmp={2},uec={3},err={4})" -f $sl, $ver, $dmps.Count, $newCrashes.Count, $lErr)
    }
    $verConsistent = ($verSet.Keys.Count -eq 1 -and $verSet.ContainsKey($Version))
    $cells['日志与崩溃审计'] = if ($totalDmp -eq 0 -and $totalUeCrashes -eq 0 -and $totalLuaErr -eq 0 -and $verConsistent) {
        "PASS (DMP=0 UECrash=0 LuaErr=0 Ver=$Version | $($auditParts -join ' '))"
    } else {
        "FAIL (DMP=$totalDmp UECrash=$totalUeCrashes LuaErr=$totalLuaErr VerOK=$verConsistent | $($auditParts -join ' '))"
    }

    $passCnt = 0; $failCnt = 0
    foreach ($k in $cells.Keys) {
        $v = $cells[$k]
        if ($v -like 'PASS*') { $passCnt++; Write-Host ("  [PASS] {0}: {1}" -f $k, $v) -ForegroundColor Green }
        else { $failCnt++; Write-Host ("  [FAIL] {0}: {1}" -f $k, $v) -ForegroundColor Red }
    }

    return [PSCustomObject]@{
        Mode   = $modeTag
        Role   = $ExtermRole
        Map    = $MapName
        Pass   = $passCnt
        Fail   = $failCnt
        Cells  = $cells
        RunDir = $runDir
    }
}

$results = @()
$firstForCount = @{}
foreach ($pc in $PlayerCountsInt) {
    foreach ($role in $ExtermRoles) {
        foreach ($m in $Maps) {
            $doRand = $false
            if ($IncludeRandomFairness -and (-not $firstForCount.ContainsKey($pc)) -and $role -eq 'Host') {
                $firstForCount[$pc] = $true
                $doRand = $true
            }
            $results += Invoke-M3Run -TotalPlayers $pc -ExtermRole $role -MapName $m -DoRandomTest $doRand
        }
    }
}

Write-Host ''
Write-Host "================ M3 SUITE SUMMARY (v$Version) ================" -ForegroundColor Yellow
$summaryLines = @("# M3 Matrix Summary (v$Version, $ts)", "")
foreach ($r in $results) {
    $line = ("{0} | {1,-6} | {2,-15} | PASS={3} FAIL={4} | {5}" -f $r.Mode, $r.Role, $r.Map, $r.Pass, $r.Fail, $r.RunDir)
    Write-Host $line -ForegroundColor $(if ($r.Fail -eq 0) { 'Green' } else { 'Red' })
    $summaryLines += ("- " + $line)
    foreach ($k in $r.Cells.Keys) {
        $summaryLines += ("  - **{0}**: {1}" -f $k, $r.Cells[$k])
    }
}
Set-Content -Path (Join-Path $SuiteDir 'SUMMARY.md') -Value ($summaryLines -join "`r`n") -Encoding UTF8
Write-Host ("Summary written to: {0}\SUMMARY.md" -f $SuiteDir) -ForegroundColor Cyan
