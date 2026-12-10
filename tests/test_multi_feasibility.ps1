param(
    [int]$TotalInstances = 4,
    [string]$Map = 'Map_Lobby',
    [string]$TravelToMap = 'Map_Farm_01',
    [int]$ResX = 400,
    [int]$ResY = 225,
    [int]$MaxFps = 20,
    [int]$TimeoutSec = 130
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

if ($TotalInstances -lt 2 -or $TotalInstances -gt 4) {
    throw "TotalInstances must be between 2 and 4"
}

$roles = @('Host')
for ($i = 1; $i -lt $TotalInstances; $i++) {
    if ($i -eq 1) { $roles += 'Client' } else { $roles += ("Client{0}" -f $i) }
}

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
    if (-not (Test-Path $DstPath)) {
        Copy-Item -Path $SrcPath -Destination $DstPath -Force
    }
}

function Write-LowGraphicsIni {
    param([string]$UserDir, [int]$W, [int]$H, [int]$Fps)
    $cfgDir = Join-Path $UserDir 'Saved\Config\Windows'
    New-Item -ItemType Directory -Path $cfgDir -Force | Out-Null
    $iniPath = Join-Path $cfgDir 'GameUserSettings.ini'
    $content = @"
[ScalabilityGroups]
sg.ResolutionQuality=50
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

function Cleanup-QaProbe {
    param([string[]]$RoleList)
    foreach ($r in $RoleList) {
        $modsDir = Join-Path $MirrorRoot ("{0}\RaccoonGame\Binaries\Win64\ue4ss\Mods" -f $r)
        $qaDir = Join-Path $modsDir 'DualAutoQA'
        if (Test-Path $qaDir) { Remove-Item $qaDir -Recurse -Force -ErrorAction SilentlyContinue }
        $modsTxt = Join-Path $modsDir 'mods.txt'
        if (Test-Path $modsTxt) { Set-Content -Path $modsTxt -Value "DGExterminatorPlay : 1`r`n" -Encoding ASCII }
    }
}

function Get-ResourceSnapshot {
    param([hashtable]$ProcMap)
    $os = Get-CimInstance Win32_OperatingSystem
    $freeRamGB = [math]::Round($os.FreePhysicalMemory / 1MB, 2)
    $vram = 'n/a'
    try {
        $vram = (nvidia-smi --query-gpu=memory.used,memory.free,utilization.gpu --format=csv,noheader 2>$null) -join '; '
    } catch {}
    $procParts = @()
    $totalWsMB = 0
    foreach ($k in $ProcMap.Keys) {
        $p = Get-Process -Id $ProcMap[$k].Id -ErrorAction SilentlyContinue
        if ($p) {
            $wsMB = [math]::Round($p.WorkingSet64 / 1MB, 0)
            $pmMB = [math]::Round($p.PrivateMemorySize64 / 1MB, 0)
            $totalWsMB += $wsMB
            $procParts += ("{0}(PID={1},WS={2}MB,PM={3}MB)" -f $k, $p.Id, $wsMB, $pmMB)
        } else {
            $procParts += ("{0}(EXITED)" -f $k)
        }
    }
    return ("FreeRAM={0}GB | TotalGameWS={1}MB | GPU=[{2}] | {3}" -f $freeRamGB, $totalWsMB, $vram, ($procParts -join ', '))
}

Stop-MirrorProcs
Start-Sleep -Milliseconds 500

$ts = Get-Date -Format 'yyyyMMdd_HHmmss'
$evDir = Join-Path $TestsDir ("evidence\m3_feasibility_{0}P_{1}" -f $TotalInstances, $ts)
$qaWorkDir = Join-Path $evDir 'qa_ipc'
New-Item -ItemType Directory -Path $qaWorkDir -Force | Out-Null

$luaFiles = Get-ChildItem -Path $SrcScripts -Filter '*.lua' | Sort-Object Name
$procMap = [ordered]@{}
$logMap  = [ordered]@{}
$readyFile = Join-Path $MirrorRoot 'host_ready.txt'
Remove-Item $readyFile -Force -ErrorAction SilentlyContinue

try {
    Write-Host ("=== M3 Feasibility Test: {0} Instances on {1} ({2}x{3} @{4}fps, low gfx) ===" -f $TotalInstances, $Map, $ResX, $ResY, $MaxFps) -ForegroundColor Cyan

    # 1. Stage mirrors
    foreach ($r in $roles) {
        $gDir     = Join-Path $MirrorRoot $r
        $rgDir    = Join-Path $gDir 'RaccoonGame'
        $binDir   = Join-Path $rgDir 'Binaries\Win64'
        $ue4ssDir = Join-Path $binDir 'ue4ss'
        $modsDir  = Join-Path $ue4ssDir 'Mods'
        $modDir   = Join-Path $modsDir 'DGExterminatorPlay'
        $scrDir   = Join-Path $modDir 'Scripts'
        $userDir  = Join-Path $MirrorRoot ("UserData\Multi_{0}" -f $r)

        New-Item -ItemType Directory -Path $scrDir -Force | Out-Null
        New-Item -ItemType Directory -Path $userDir -Force | Out-Null
        Write-LowGraphicsIni -UserDir $userDir -W $ResX -H $ResY -Fps $MaxFps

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
        foreach ($lf in $luaFiles) {
            Copy-Item -Path $lf.FullName -Destination (Join-Path $scrDir $lf.Name) -Force
        }

        if ($r -eq 'Host') {
            $qaModDir = Join-Path $modsDir 'DualAutoQA\Scripts'
            New-Item -ItemType Directory -Path $qaModDir -Force | Out-Null
            Copy-Item -Path $QaSrc -Destination (Join-Path $qaModDir 'main.lua') -Force
            Set-Content -Path (Join-Path $modsDir 'DualAutoQA\enabled.txt') -Value '' -Encoding ASCII
            Set-Content -Path (Join-Path $modsDir 'mods.txt') -Value "DGExterminatorPlay : 1`r`nDualAutoQA : 1`r`n" -Encoding ASCII
        } else {
            Set-Content -Path (Join-Path $modsDir 'mods.txt') -Value "DGExterminatorPlay : 1`r`n" -Encoding ASCII
        }

        Remove-Item (Join-Path $ue4ssDir 'UE4SS.log') -Force -ErrorAction SilentlyContinue
        Get-ChildItem -Path $binDir -Filter '*.dmp' -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
        $logMap[$r] = Join-Path $ue4ssDir 'UE4SS.log'
    }

    Write-Host ("[PRE-LAUNCH] " + (Get-ResourceSnapshot -ProcMap $procMap)) -ForegroundColor Gray

    # 2. Launch instances staggered slightly to avoid simultaneous shader/Steam spike
    $env:SteamAppId           = '2870790'
    $env:SteamGameId          = '2870790'
    $env:DGEX_DUAL_AUTO       = '1'
    $env:DGEX_DUAL_MAP        = $Map
    $env:DGEX_DUAL_READY_FILE = $readyFile
    $env:DGEX_DUAL_ADDR       = '127.0.0.1:7777'
    $env:DGEX_QA_DIR          = $qaWorkDir

    $positions = @(
        @{ X = 10;  Y = 20  },
        @{ X = 510; Y = 20  },
        @{ X = 10;  Y = 330 },
        @{ X = 510; Y = 330 }
    )

    for ($idx = 0; $idx -lt $roles.Count; $idx++) {
        $r = $roles[$idx]
        $binDir  = Join-Path $MirrorRoot ("{0}\RaccoonGame\Binaries\Win64" -f $r)
        $userDir = Join-Path $MirrorRoot ("UserData\Multi_{0}" -f $r)
        $pos = $positions[$idx]
        $argsStr = "-windowed -ResX=$ResX -ResY=$ResY -WinX=$($pos.X) -WinY=$($pos.Y) -nosound -UserDir=`"$userDir`""
        $env:DGEX_DUAL_ROLE = if ($r -eq 'Host') { 'HOST' } else { 'CLIENT' }
        $p = Start-Process -FilePath (Join-Path $binDir 'RaccoonGame-Win64-Shipping.exe') -ArgumentList $argsStr -WorkingDirectory $binDir -PassThru
        $procMap[$r] = $p
        Write-Host ("  Launched {0} PID={1} ({2}x{3} @ {4},{5})" -f $r, $p.Id, $ResX, $ResY, $pos.X, $pos.Y)
        Start-Sleep -Seconds 3
    }

    foreach ($k in @('DGEX_DUAL_ROLE','DGEX_DUAL_AUTO','DGEX_DUAL_MAP','DGEX_DUAL_READY_FILE','DGEX_DUAL_ADDR','DGEX_QA_DIR')) {
        Remove-Item "Env:$k" -ErrorAction SilentlyContinue
    }

    # 3. Poll Host ready + dualstatus PlayerCount until all $TotalInstances join or timeout
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $cmdHost = Join-Path $qaWorkDir 'cmd_host.txt'
    $resHost = Join-Path $qaWorkDir 'res_host.txt'
    $joinedMaxPlayers = 0
    $joinedMaxRaccoons = 0
    $lastSnap = 0
    $allJoined = $false

    while ($sw.Elapsed.TotalSeconds -lt $TimeoutSec) {
        Start-Sleep -Seconds 3
        $sec = [int]$sw.Elapsed.TotalSeconds

        # Check if any process died early
        $alive = 0
        foreach ($r in $roles) {
            if (Get-Process -Id $procMap[$r].Id -ErrorAction SilentlyContinue) { $alive++ }
        }
        if ($alive -lt $roles.Count) {
            Write-Host ("[WARN t={0}s] Process exited early! Alive={1}/{2}" -f $sec, $alive, $roles.Count) -ForegroundColor Red
            Write-Host ("[SNAP t={0}s] {1}" -f $sec, (Get-ResourceSnapshot -ProcMap $procMap))
            break
        }

        if ($sec -ge $lastSnap + 9) {
            $lastSnap = $sec
            Write-Host ("[SNAP t={0}s] {1}" -f $sec, (Get-ResourceSnapshot -ProcMap $procMap))
        }

        if (Test-Path $readyFile) {
            # Query Host dualstatus
            Set-Content -Path $cmdHost -Value "EXEC dgex dualstatus" -Encoding ASCII
            Start-Sleep -Seconds 2
            if (Test-Path $logMap['Host']) {
                $hLines = Get-Content $logMap['Host'] -Tail 40 -ErrorAction SilentlyContinue
                $statusLine = ($hLines | Where-Object { $_ -match '\[DualTest\]\[STATUS\]' } | Select-Object -Last 1)
                if ($statusLine) {
                    Write-Host ("[HOST STATUS t={0}s] {1}" -f $sec, $statusLine.Trim()) -ForegroundColor Green
                    if ($statusLine -match 'Players=(\d+)\s*\|\s*Raccoons=(\d+)') {
                        $pc = [int]$Matches[1]
                        $rc = [int]$Matches[2]
                        if ($pc -gt $joinedMaxPlayers) { $joinedMaxPlayers = $pc }
                        if ($rc -gt $joinedMaxRaccoons) { $joinedMaxRaccoons = $rc }
                        if ($pc -ge $TotalInstances) {
                            $allJoined = $true
                            Write-Host ("[LOBBY READY t={0}s] All {1} players (Raccoons={2}) joined! {3}" -f $sec, $pc, $rc, (Get-ResourceSnapshot -ProcMap $procMap)) -ForegroundColor Cyan
                            if (-not [string]::IsNullOrWhiteSpace($TravelToMap) -and $Map -eq 'Map_Lobby') {
                                Write-Host ("[TRAVEL] DEPART {0} with {1} players..." -f $TravelToMap, $TotalInstances) -ForegroundColor Magenta
                                Set-Content -Path $cmdHost -Value ("DEPART {0}" -f $TravelToMap) -Encoding ASCII
                                $travelDone = $false
                                $arrivedOk = $false
                                $tSw = [System.Diagnostics.Stopwatch]::StartNew()
                                while ($tSw.Elapsed.TotalSeconds -lt 55) {
                                    Start-Sleep -Seconds 3
                                    $alive2 = 0
                                    foreach ($r in $roles) {
                                        if (Get-Process -Id $procMap[$r].Id -ErrorAction SilentlyContinue) { $alive2++ }
                                    }
                                    if ($alive2 -lt $roles.Count) {
                                        Write-Host ("[WARN travel] Process died! Alive={0}/{1}" -f $alive2, $roles.Count) -ForegroundColor Red
                                        break
                                    }
                                    Set-Content -Path $cmdHost -Value "EXEC dgex dualstatus" -Encoding ASCII
                                    Start-Sleep -Seconds 2
                                    $hlT = Get-Content $logMap['Host'] -Tail 35 -ErrorAction SilentlyContinue
                                    $stT = ($hlT | Where-Object { $_ -match '\[DualTest\]\[STATUS\]' } | Select-Object -Last 1)
                                    if ($stT) {
                                        Write-Host ("[MISSION STATUS +{0}s] {1}" -f [int]$tSw.Elapsed.TotalSeconds, $stT.Trim()) -ForegroundColor Green
                                        if ($stT -match [regex]::Escape($TravelToMap) -and $stT -match 'Players=(\d+)') {
                                            $mpc = [int]$Matches[1]
                                            if ($mpc -ge $TotalInstances) {
                                                $travelDone = $true
                                                Start-Sleep -Seconds 3
                                                Set-Content -Path $cmdHost -Value "SPAWN_RACCOONS" -Encoding ASCII
                                                Start-Sleep -Seconds 2
                                                Set-Content -Path $cmdHost -Value "LOAD_MISSION_AND_ARRIVE" -Encoding ASCII
                                                Start-Sleep -Seconds 8
                                                Set-Content -Path $cmdHost -Value "EXEC dgex dualstatus" -Encoding ASCII
                                                Start-Sleep -Seconds 2
                                                $hlF = Get-Content $logMap['Host'] -Tail 40 -ErrorAction SilentlyContinue
                                                $stF = ($hlF | Where-Object { $_ -match '\[DualTest\]\[STATUS\]' } | Select-Object -Last 1)
                                                if ($stF) {
                                                    Write-Host ("[MISSION SPAWNED] " + $stF.Trim()) -ForegroundColor Green
                                                    if ($stF -match 'Raccoons=(\d+)') {
                                                        $joinedMaxRaccoons = [int]$Matches[1]
                                                    }
                                                }
                                                Write-Host ("[MISSION STEADY] " + (Get-ResourceSnapshot -ProcMap $procMap)) -ForegroundColor Cyan
                                                break
                                            }
                                        }
                                    }
                                }
                                Write-Host ("MissionTravelOK={0} | SpawnedRaccoons={1}/{2}" -f $travelDone, $joinedMaxRaccoons, $TotalInstances) -ForegroundColor Yellow
                            } else {
                                Start-Sleep -Seconds 8
                                Write-Host ("[STEADY +8s] " + (Get-ResourceSnapshot -ProcMap $procMap)) -ForegroundColor Cyan
                            }
                            break
                        }
                    }
                }
            }
        }
    }

    # 4. Inspect logs & DMPs
    Write-Host ''
    Write-Host "=== RESULT SUMMARY (${TotalInstances}P) ===" -ForegroundColor Yellow
    Write-Host ("AllJoined={0} | MaxPlayers={1}/{2} | MaxRaccoons={3}/{2} | Elapsed={4}s" -f $allJoined, $joinedMaxPlayers, $TotalInstances, $joinedMaxRaccoons, [int]$sw.Elapsed.TotalSeconds)

    foreach ($r in $roles) {
        $binDir = Join-Path $MirrorRoot ("{0}\RaccoonGame\Binaries\Win64" -f $r)
        $dmps = @(Get-ChildItem -Path $binDir -Filter '*.dmp' -ErrorAction SilentlyContinue)
        $lPath = $logMap[$r]
        $dstLog = Join-Path $evDir ("UE4SS_{0}.log" -f $r)
        $luaErrs = 0
        $verLine = 'none'
        $joinLine = 'none'
        if (Test-Path $lPath) {
            Copy-Item -Path $lPath -Destination $dstLog -Force
            $txt = Get-Content $lPath -ErrorAction SilentlyContinue
            $luaErrs = @($txt | Where-Object { $_ -match 'Lua Error|Execution Error|stack traceback' }).Count
            $vMatch = ($txt | Where-Object { $_ -match 'DGExterminatorPlay v' } | Select-Object -First 1)
            if ($vMatch) { $verLine = $vMatch.Trim() }
            $jMatch = ($txt | Where-Object { $_ -match '执行控制台命令: open|已进入关卡|检测到灭杀员|客户端伴随|已就绪' } | Select-Object -Last 1)
            if ($jMatch) { $joinLine = $jMatch.Trim() }
        }
        Write-Host ("  [{0}] DMP={1} | LuaErr={2} | LastEvent={3}" -f $r, $dmps.Count, $luaErrs, $joinLine)
    }
    Write-Host ("Evidence saved to: $evDir")
} finally {
    Stop-MirrorProcs
    Start-Sleep -Milliseconds 600
    Cleanup-QaProbe -RoleList $roles
}
