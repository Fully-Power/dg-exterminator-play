param(
    [int]$SmokeRepeat = 1,
    [string]$RunLabel = 'v133_balance'
)

Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
$ErrorActionPreference = 'Stop'

$TestsDir     = Split-Path -Parent $MyInvocation.MyCommand.Path
$Ws           = Split-Path -Parent $TestsDir
$SrcScripts   = Join-Path $Ws 'Scripts'
$QaSrc        = Join-Path $TestsDir 'DualAutoQA\Scripts\main.lua'
$GuardPs1     = Join-Path $TestsDir 'autopilot\autopilot_guard.ps1'
$GoldenPs1    = Join-Path $TestsDir 'run_v1_golden_smoke.ps1'
$GameRoot     = 'F:\Program Files (x86)\Steam\steamapps\common\Dumpster Gang'
$GameWin64    = Join-Path $GameRoot 'RaccoonGame\Binaries\Win64'
$GameUe4ss    = Join-Path $GameWin64 'ue4ss'
$MirrorRoot   = 'F:\DumpsterGangTools\DualTest'
$SteamModDir  = Join-Path $GameWin64 'ue4ss\Mods\DGExterminatorPlay'
$Utf8NoBom    = New-Object System.Text.UTF8Encoding($false)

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
    Start-Sleep -Milliseconds 700
}

function Test-RealSteamGameRunning {
    $procs = Get-Process -Name 'RaccoonGame-Win64-Shipping' -ErrorAction SilentlyContinue
    foreach ($p in $procs) {
        $pPath = $null
        try { $pPath = $p.Path } catch {}
        if ($pPath -and $pPath.StartsWith($GameRoot, [System.StringComparison]::OrdinalIgnoreCase)) {
            return $true
        }
    }
    return $false
}

function Write-LowGraphicsIni {
    param([string]$UserDir, [int]$W = 480, [int]$H = 270, [int]$Fps = 20, [int]$ResQual = 40)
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

function Stage-FourMirrors {
    $roles = @('Host','Client','Client2','Client3')
    foreach ($role in $roles) {
        $gDir     = Join-Path $MirrorRoot $role
        $rgDir    = Join-Path $gDir 'RaccoonGame'
        $binDir   = Join-Path $rgDir 'Binaries\Win64'
        $ue4ssDir = Join-Path $binDir 'ue4ss'
        $modsDir  = Join-Path $ue4ssDir 'Mods'
        $userDir  = Join-Path $MirrorRoot ("UserData\Multi_{0}" -f $role)
        New-Item -ItemType Directory -Path $gDir, $rgDir, $binDir, $ue4ssDir, $modsDir, $userDir -Force | Out-Null
        Write-LowGraphicsIni -UserDir $userDir -W 480 -H 270 -Fps 20 -ResQual 40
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
        $modDir = Join-Path $modsDir 'DGExterminatorPlay'
        New-Item -ItemType Directory -Path $modDir -Force | Out-Null
        Copy-Item -Path (Join-Path $Ws 'enabled.txt') -Destination (Join-Path $modDir 'enabled.txt') -Force

        $qaDir = Join-Path $modsDir 'DualAutoQA\Scripts'
        New-Item -ItemType Directory -Path $qaDir -Force | Out-Null
        Copy-Item $QaSrc (Join-Path $qaDir 'main.lua') -Force
        Set-Content -Path (Join-Path $modsDir 'DualAutoQA\enabled.txt') -Value '' -Encoding ASCII
        Set-Content -Path (Join-Path $modsDir 'mods.txt') -Value "DGExterminatorPlay : 1`r`nDualAutoQA : 1`r`n" -Encoding ASCII
        Remove-Item (Join-Path $ue4ssDir 'UE4SS.log') -Force -ErrorAction SilentlyContinue
        Get-ChildItem -Path $binDir -Filter '*.dmp' -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
        $shotDir = Join-Path $userDir 'Saved\Screenshots\Windows'
        if (Test-Path $shotDir) { Remove-Item (Join-Path $shotDir '*.png') -Force -ErrorAction SilentlyContinue }
    }
}

function Clean-AllDualAutoQA {
    foreach ($role in @('Host','Client','Client2','Client3')) {
        $modsDir = Join-Path $MirrorRoot "$role\RaccoonGame\Binaries\Win64\ue4ss\Mods"
        $qaDir   = Join-Path $modsDir 'DualAutoQA'
        if (Test-Path $qaDir) { Remove-Item $qaDir -Recurse -Force -ErrorAction SilentlyContinue }
        $modsTxt = Join-Path $modsDir 'mods.txt'
        if (Test-Path $modsTxt) { Set-Content -Path $modsTxt -Value "DGExterminatorPlay : 1`r`n" -Encoding ASCII }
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
    param([string]$QaDir, [string]$Slot, [string]$Pattern, [int]$TimeoutSec = 12, [int]$FromLine = 0)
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

function Parse-V133State {
    param([string]$Line)
    $o = @{ Enemies = -1; Free = -1; Cap = -1; Esc = -1; Cws = -1.0; DMax = -1.0; RawChase = -1.0; RawCarry = -1.0; NumP = -1; FourP = '?'; TrapAct = -1 }
    if (-not $Line) { return $o }
    if ($Line -match 'enemies=(\d+)') { $o.Enemies = [int]$Matches[1] }
    if ($Line -match 'free=(\d+)') { $o.Free = [int]$Matches[1] }
    if ($Line -match 'cap=(\d+)') { $o.Cap = [int]$Matches[1] }
    if ($Line -match 'esc=(\d+)') { $o.Esc = [int]$Matches[1] }
    if ($Line -match 'cws=(-?[\d\.]+)') { $o.Cws = [double]$Matches[1] }
    if ($Line -match 'dMax=(-?[\d\.]+)') { $o.DMax = [double]$Matches[1] }
    if ($Line -match 'rawChase=(-?[\d\.]+)') { $o.RawChase = [double]$Matches[1] }
    if ($Line -match 'rawCarry=(-?[\d\.]+)') { $o.RawCarry = [double]$Matches[1] }
    if ($Line -match 'numP=(-?\d+)') { $o.NumP = [int]$Matches[1] }
    if ($Line -match 'fourP=(\S+)') { $o.FourP = $Matches[1] }
    if ($Line -match 'trapAct=(\d+)') { $o.TrapAct = [int]$Matches[1] }
    return $o
}

function Get-V133State {
    param([string]$QaDir, [string]$Slot)
    $from = (Get-ResLines $QaDir $Slot).Length
    Send-Qa $QaDir $Slot 'V133_STATE'
    $r = Wait-QaPattern $QaDir $Slot 'V133_STATE' 10 $from
    if (-not $r) { return (Parse-V133State '') }
    return (Parse-V133State $r.Line)
}

Write-Host "================================================================" -ForegroundColor Cyan
Write-Host "  DGExterminatorPlay v$Version (proto=$Proto) T09 1v2/1v3 Balance Verification" -ForegroundColor Cyan
Write-Host "================================================================" -ForegroundColor Cyan

if (Test-RealSteamGameRunning) {
    throw "ABORT: Real Steam Dumpster Gang process is running! Refusing to launch DualTest."
}

$steamBefore = Get-SteamSnapshot
$results = New-Object System.Collections.Generic.List[object]

# Step 0: Static Verify + Sync all 4 DualTest mirrors
Write-Host "`n[Step 0] Static verify-only + 4-mirror DualTest sync..." -ForegroundColor Yellow
$global:LASTEXITCODE = 0
& $GuardPs1 -Action verify-only
if (-not $? -or ($LASTEXITCODE -and $LASTEXITCODE -ne 0)) { throw "verify-only failed (exit=$LASTEXITCODE)!" }
$global:LASTEXITCODE = 0
& $GuardPs1 -Action sync-dualtest
if (-not $? -or ($LASTEXITCODE -and $LASTEXITCODE -ne 0)) { throw "sync-dualtest failed (exit=$LASTEXITCODE)!" }
$results.Add([PSCustomObject]@{ Case = '0_StaticAndMirrorSync'; Status = 'PASS'; Detail = "v$Version proto=$Proto synced to 4 mirrors (Steam untouched)" })

# Phase 1: Single-Boot 4-Instance (1v3 -> 1v3 Endgame Relief -> Client 1v3 -> 1v2 Disconnect)
Write-Host "`n[Phase 1] Live 4-Instance T09 Balance Probe (Map_Farm_01: 1v3 -> Endgame -> Client 1v3 -> 1v2)..." -ForegroundColor Yellow
$QaDir      = Join-Path $SuiteDir 'probe_qa_ipc'
New-Item -ItemType Directory -Path $QaDir -Force | Out-Null
$HostLog    = Join-Path $MirrorRoot 'Host\RaccoonGame\Binaries\Win64\ue4ss\UE4SS.log'
$ClientLog  = Join-Path $MirrorRoot 'Client\RaccoonGame\Binaries\Win64\ue4ss\UE4SS.log'
$Client2Log = Join-Path $MirrorRoot 'Client2\RaccoonGame\Binaries\Win64\ue4ss\UE4SS.log'
$Client3Log = Join-Path $MirrorRoot 'Client3\RaccoonGame\Binaries\Win64\ue4ss\UE4SS.log'
$readyFile  = Join-Path $MirrorRoot 'host_ready.txt'

Stop-DualMirrorsOnly
Stage-FourMirrors
Remove-Item $readyFile -Force -ErrorAction SilentlyContinue

$mirrorRoles = @('Host','Client','Client2','Client3')
$slotNames   = @('host','client1','client2','client3')
$positions   = @(@{X=10;Y=10}, @{X=500;Y=10}, @{X=10;Y=300}, @{X=500;Y=300})
$procs       = @{}
$hShotSaved  = $false
$cShotSaved  = $false
$dmpBefore   = @(Get-ChildItem -Path $MirrorRoot -Recurse -Filter '*.dmp' -ErrorAction SilentlyContinue).Count

try {
    $env:SteamAppId = '2870790'
    $env:SteamGameId = '2870790'
    $env:DGEX_DUAL_AUTO = '1'
    $env:DGEX_DUAL_MAP = 'Map_Farm_01'
    $env:DGEX_DUAL_READY_FILE = $readyFile
    $env:DGEX_DUAL_ADDR = '127.0.0.1:7777'
    $env:DGEX_QA_DIR = $QaDir

    for ($i = 0; $i -lt 4; $i++) {
        $r = $mirrorRoles[$i]; $sl = $slotNames[$i]; $pos = $positions[$i]
        $binDir  = Join-Path $MirrorRoot "$r\RaccoonGame\Binaries\Win64"
        $userDir = Join-Path $MirrorRoot "UserData\Multi_$r"
        $env:DGEX_DUAL_ROLE = if ($i -eq 0) { 'HOST' } else { 'CLIENT' }
        $env:DGEX_QA_SLOT   = $sl
        $procs[$sl] = Start-Process -FilePath (Join-Path $binDir 'RaccoonGame-Win64-Shipping.exe') -ArgumentList "-windowed -ResX=480 -ResY=270 -WinX=$($pos.X) -WinY=$($pos.Y) -nosound -UserDir=`"$userDir`"" -WorkingDirectory $binDir -PassThru
        if ($i -eq 0) {
            $swReady = [Diagnostics.Stopwatch]::StartNew()
            while ($swReady.Elapsed.TotalSeconds -lt 35 -and -not (Test-Path $readyFile)) {
                Start-Sleep -Milliseconds 300
            }
        } else {
            Start-Sleep -Milliseconds 1500
        }
    }

    foreach ($k in @('DGEX_DUAL_ROLE','DGEX_DUAL_AUTO','DGEX_DUAL_MAP','DGEX_DUAL_READY_FILE','DGEX_DUAL_ADDR','DGEX_QA_DIR','DGEX_QA_SLOT')) {
        Remove-Item "Env:$k" -ErrorAction SilentlyContinue
    }

    Write-Host "  [Boot] Waiting for all 4 instances on Map_Farm_01..."
    $swBoot = [Diagnostics.Stopwatch]::StartNew()
    $bootOk = $false
    while ($swBoot.Elapsed.TotalSeconds -lt 90) {
        $c1Ok = (Test-Path $ClientLog)  -and (Select-String -Path $ClientLog  -Pattern 'client_SetPosition' -Quiet -ErrorAction SilentlyContinue)
        $c2Ok = (Test-Path $Client2Log) -and (Select-String -Path $Client2Log -Pattern 'client_SetPosition' -Quiet -ErrorAction SilentlyContinue)
        $c3Ok = (Test-Path $Client3Log) -and (Select-String -Path $Client3Log -Pattern 'client_SetPosition' -Quiet -ErrorAction SilentlyContinue)
        if ((Test-Path $readyFile) -and $c1Ok -and $c2Ok -and $c3Ok) {
            $bootOk = $true; break
        }
        Start-Sleep -Milliseconds 400
    }
    if (-not $bootOk) { throw "4-instance DualTest boot timeout on Map_Farm_01" }
    Start-Sleep -Seconds 2

    Send-Qa $QaDir 'host' 'EXEC dgex setmode normal'
    Start-Sleep -Milliseconds 600
    Send-Qa $QaDir 'host' 'SPAWN_RACCOONS'
    Start-Sleep -Seconds 3
    Send-Qa $QaDir 'host' 'LOAD_MISSION_AND_ARRIVE'
    Start-Sleep -Seconds 5

    # ------------------------------------------------------------------
    # 1A: 1v3 Host Takeover -> Chase & Carry Speed Scaling -> dgex balance
    # ------------------------------------------------------------------
    Write-Host "  [1A] 1v3 Host Takeover: Chase/Carry speed curves & dgex balance..."
    Send-Qa $QaDir 'host' 'EXEC dgex list'
    Start-Sleep -Milliseconds 500
    Send-Qa $QaDir 'host' 'EXEC dgex toggle'
    Start-Sleep -Seconds 2
    Send-Qa $QaDir 'host' 'EXEC dgex balance'
    Start-Sleep -Milliseconds 600

    $stChase1v3 = Get-V133State $QaDir 'host'
    $bal1v3Log  = Count-LogMatches $HostLog '\[MultiBalance\]\[Status\].*tier=1v3\s+enemies=3\s+free=3.*chase=1\.10x.*carry=1\.12x.*trapDelta=\+1.*antiCamp=1\.30x'
    $dyn1v3Log  = Count-LogMatches $HostLog '\[DynSpeed\].*chase@1v3'

    # Stage Carry in 1v3 -> verify carry speed scaled up (not baseline 420-450)
    $fromH = (Get-ResLines $QaDir 'host').Length
    Send-Qa $QaDir 'host' 'V120_STAGE_CARRY'
    $null = Wait-QaPattern $QaDir 'host' 'V120_STAGE_CARRY' 8 $fromH
    Start-Sleep -Milliseconds 900
    $stCarry1v3 = Get-V133State $QaDir 'host'
    $dynCarry1v3 = Count-LogMatches $HostLog '\[DynSpeed\].*carry@1v3'

    $fromH = (Get-ResLines $QaDir 'host').Length
    Send-Qa $QaDir 'host' 'V133_DROP_CARRY'
    $null = Wait-QaPattern $QaDir 'host' 'V133_DROP_CARRY' 8 $fromH
    Start-Sleep -Milliseconds 900

    # Compute expected 1v1 chase vs 1v3 chase
    $base1v1 = [Math]::Min(760.0, [Math]::Max(460.0, $stChase1v3.RawChase * 0.90))
    $p1A = ($stChase1v3.Enemies -eq 3 -and $stChase1v3.Free -eq 3 -and $stChase1v3.FourP -eq 'false' -and $stChase1v3.NumP -eq 3 -and $stChase1v3.Cws -gt ($base1v1 + 25.0) -and $stCarry1v3.Cws -lt $stChase1v3.Cws -and $stCarry1v3.Cws -gt 350.0 -and $bal1v3Log -ge 1 -and $dynCarry1v3 -ge 1)
    $results.Add([PSCustomObject]@{
        Case   = '1A_1v3_Host_Speed_Carry_Balance'
        Status = $(if ($p1A) { 'PASS' } else { 'FAIL' })
        Detail = ("en={0} free={1} numP={2} fourP={3} chase1v3={4:N1}(1v1={5:N1}) carry1v3={6:N1} balLog={7} dyn1v3={8}/{9}" -f $stChase1v3.Enemies, $stChase1v3.Free, $stChase1v3.NumP, $stChase1v3.FourP, $stChase1v3.Cws, $base1v1, $stCarry1v3.Cws, $bal1v3Log, $dyn1v3Log, $dynCarry1v3)
    })

    # Capture Host 1v3 screenshot
    $fromH = (Get-ResLines $QaDir 'host').Length
    Send-Qa $QaDir 'host' 'SHOT'
    $null = Wait-QaPattern $QaDir 'host' 'SHOT ok=' 8 $fromH
    Start-Sleep -Milliseconds 600
    $hPng = Get-ChildItem (Join-Path $MirrorRoot 'UserData\Multi_Host\Saved\Screenshots\Windows') -Filter '*.png' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($hPng) { Copy-Item $hPng.FullName (Join-Path $SuiteDir 'shot_v133_host_1v3.png') -Force; $hShotSaved = $true }

    # ------------------------------------------------------------------
    # 1B: 1v3 Trap Cooldown (14.04s < 14.8s < 18.0s) & Cap=4 (3+1) + Rage Scaled Cooldown
    # ------------------------------------------------------------------
    Write-Host "  [1B] 1v3 Trap cooldown (14.0s) & active cap=4 (3+1)..."
    # Move enemy raccoons clear of open yard
    foreach ($cSlot in @('client1','client2','client3')) {
        $fromC = (Get-ResLines $QaDir $cSlot).Length
        Send-Qa $QaDir $cSlot 'V120_MOVE_SELF 600 731 95'
        $null = Wait-QaPattern $QaDir $cSlot 'V120_MOVE_SELF' 8 $fromC
    }
    $trapSpots = @(
        '-350 -2450 215 0',
        '-350 -2190 215 0',
        '-610 -2450 215 0',
        '-610 -2190 215 0'
    )
    $fromH = (Get-ResLines $QaDir 'host').Length
    Send-Qa $QaDir 'host' ("V122_MOVE_OPEN_SPOT {0}" -f $trapSpots[0])
    $null = Wait-QaPattern $QaDir 'host' 'V122_MOVE_OPEN' 8 $fromH
    Start-Sleep -Milliseconds 400
    Send-Qa $QaDir 'host' 'EXEC dgex trap'
    Start-Sleep -Milliseconds 700
    $trapAfter1 = Count-LogMatches $HostLog '\[Tactical\]\[TrapPlaced\].*active=1/4'

    # Verify early reject before 14s and success at 14.8s (well under 1v1's 18.0s!)
    Send-Qa $QaDir 'host' 'EXEC dgex trap'
    Start-Sleep -Milliseconds 400
    $trapEarlyRej = Count-LogMatches $HostLog '\[Tactical\]\[TrapReject\].*reason=cooldown'

    for ($step = 1; $step -le 3; $step++) {
        Start-Sleep -Milliseconds 14800
        $fromH = (Get-ResLines $QaDir 'host').Length
        Send-Qa $QaDir 'host' ("V122_MOVE_OPEN_SPOT {0}" -f $trapSpots[$step])
        $null = Wait-QaPattern $QaDir 'host' 'V122_MOVE_OPEN' 8 $fromH
        Start-Sleep -Milliseconds 300
        Send-Qa $QaDir 'host' 'EXEC dgex trap'
        Start-Sleep -Milliseconds 800
    }
    $trap4of4 = Count-LogMatches $HostLog '\[Tactical\]\[TrapPlaced\].*active=4/4'
    $trapRec0 = Count-LogMatches $HostLog '\[Tactical\]\[TrapRecycle\]'
    $p1B = ($trapAfter1 -ge 1 -and $trapEarlyRej -ge 1 -and $trap4of4 -ge 1 -and $trapRec0 -eq 0)
    $results.Add([PSCustomObject]@{
        Case   = '1B_1v3_Trap_Scaled14s_Cap4'
        Status = $(if ($p1B) { 'PASS' } else { 'FAIL' })
        Detail = ("p1={0} cdRej={1} p4of4={2} recycle={3}" -f $trapAfter1, $trapEarlyRej, $trap4of4, $trapRec0)
    })

    # ------------------------------------------------------------------
    # 1C: Endgame Pressure Relief (capture 2 -> free=1 -> 1v3->1v1 -> rescue -> 1v3)
    # ------------------------------------------------------------------
    Write-Host "  [1C] 1v3 Endgame convergence (free=3 -> free=1 -> rescue back to free=3)..."
    $fromH = (Get-ResLines $QaDir 'host').Length
    Send-Qa $QaDir 'host' 'M3_CAPTURE_ENEMY 1'
    $null = Wait-QaPattern $QaDir 'host' 'M3_CAPTURE' 8 $fromH
    $fromH = (Get-ResLines $QaDir 'host').Length
    Send-Qa $QaDir 'host' 'M3_CAPTURE_ENEMY 2'
    $null = Wait-QaPattern $QaDir 'host' 'M3_CAPTURE' 8 $fromH
    Start-Sleep -Milliseconds 1200
    Send-Qa $QaDir 'host' 'EXEC dgex balance'
    Start-Sleep -Milliseconds 500
    $stEndgame = Get-V133State $QaDir 'host'
    $balEndLog = Count-LogMatches $HostLog '\[MultiBalance\]\[Status\].*tier=1v3->1v1.*enemies=3\s+free=1'
    $dynEndLog = Count-LogMatches $HostLog '\[DynSpeed\].*chase@1v3->1v1'

    $fromH = (Get-ResLines $QaDir 'host').Length
    Send-Qa $QaDir 'host' 'M3_RESCUE_CAGE 3'
    $null = Wait-QaPattern $QaDir 'host' 'M3_RESCUE' 8 $fromH
    Start-Sleep -Milliseconds 1200
    $stRestored = Get-V133State $QaDir 'host'

    $p1C = ($stEndgame.Enemies -eq 3 -and $stEndgame.Free -eq 1 -and $stEndgame.Cws -lt ($stChase1v3.Cws - 20.0) -and $stEndgame.Cws -ge ($base1v1 - 2.0) -and $balEndLog -ge 1 -and $dynEndLog -ge 1 -and $stRestored.Free -eq 3 -and $stRestored.Cws -ge ($stChase1v3.Cws - 5.0))
    $results.Add([PSCustomObject]@{
        Case   = '1C_1v3_Endgame_Relief_And_Rescue'
        Status = $(if ($p1C) { 'PASS' } else { 'FAIL' })
        Detail = ("c1v3={0:N1} cEnd={1:N1}(free={2}) cRes={3:N1}(free={4}) balEnd={5} dynEnd={6}" -f $stChase1v3.Cws, $stEndgame.Cws, $stEndgame.Free, $stRestored.Cws, $stRestored.Free, $balEndLog, $dynEndLog)
    })

    # ------------------------------------------------------------------
    # 2: RETRY_MISSION -> Client1 1v3 Takeover Parity & Remote Trap
    # ------------------------------------------------------------------
    Write-Host "  [2] RETRY_MISSION -> Client 1v3 Takeover & Balance Parity..."
    $tgBefore = Count-LogMatches $HostLog '\[TravelGuard\] 无缝换图新关卡已就绪'
    $fromH = (Get-ResLines $QaDir 'host').Length
    Send-Qa $QaDir 'host' 'RETRY_MISSION'
    $null = Wait-QaPattern $QaDir 'host' 'RETRY_CALLED' 12 $fromH
    Start-Sleep -Seconds 6

    $swReload = [Diagnostics.Stopwatch]::StartNew()
    $reloadOk = $false
    while ($swReload.Elapsed.TotalSeconds -lt 45) {
        $tgNow = Count-LogMatches $HostLog '\[TravelGuard\] 无缝换图新关卡已就绪'
        if ($tgNow -gt $tgBefore) {
            $fromH = (Get-ResLines $QaDir 'host').Length
            Send-Qa $QaDir 'host' 'STATUS'
            $rChk = Wait-QaPattern $QaDir 'host' 'STATUS' 4 $fromH
            if ($rChk -and $rChk.Line -match 'Players=4') { $reloadOk = $true; break }
        }
        Start-Sleep -Milliseconds 700
    }
    if (-not $reloadOk) { throw "RETRY_MISSION reload failed to settle 4 players" }

    Send-Qa $QaDir 'host' 'EXEC dgex setmode normal'
    Start-Sleep -Milliseconds 600
    Send-Qa $QaDir 'host' 'SPAWN_RACCOONS'
    Start-Sleep -Seconds 3
    Send-Qa $QaDir 'host' 'LOAD_MISSION_AND_ARRIVE'
    Start-Sleep -Seconds 5

    # Cycle target to a Client and detect which client slot became active driver
    Send-Qa $QaDir 'host' 'EXEC dgex next'
    Start-Sleep -Milliseconds 400
    Send-Qa $QaDir 'host' 'EXEC dgex toggle'
    Start-Sleep -Seconds 3

    $actualSlot = 'client1'
    foreach ($sl in @('client1','client2','client3')) {
        $fromS = (Get-ResLines $QaDir $sl).Length
        Send-Qa $QaDir $sl 'M3_AUDIT_STEALTH'
        $sa = Wait-QaPattern $QaDir $sl 'M3_STEALTH' 5 $fromS
        if ($sa -and $sa.Line -match 'isDriver=true') { $actualSlot = $sl; break }
    }
    $slotToMirror = @{ client1 = 'Client'; client2 = 'Client2'; client3 = 'Client3' }
    $slotToLog    = @{ client1 = $ClientLog; client2 = $Client2Log; client3 = $Client3Log }
    $actualMirror = $slotToMirror[$actualSlot]
    $actualCLog   = $slotToLog[$actualSlot]

    Send-Qa $QaDir $actualSlot 'EXEC dgex balance'
    Start-Sleep -Milliseconds 600
    $stClient1v3 = Get-V133State $QaDir $actualSlot
    $cBal1v3Log = Count-LogMatches $actualCLog '\[MultiBalance\]\[Status\].*tier=1v3\s+enemies=3\s+free=3'

    # Move other client raccoons aside & active client to open yard -> place trap remotely
    foreach ($cSlot in @('client1','client2','client3')) {
        if ($cSlot -ne $actualSlot) {
            $fromO = (Get-ResLines $QaDir $cSlot).Length
            Send-Qa $QaDir $cSlot 'V120_MOVE_SELF 600 731 95'
            $null = Wait-QaPattern $QaDir $cSlot 'V120_MOVE_SELF' 8 $fromO
        }
    }
    $cTrapBefore = Count-LogMatches $HostLog '\[Tactical\]\[TrapPlaced\].*active=1/4'
    $fromC = (Get-ResLines $QaDir $actualSlot).Length
    Send-Qa $QaDir $actualSlot 'V122_MOVE_OPEN_SPOT -350 -2450 215 0'
    $null = Wait-QaPattern $QaDir $actualSlot 'V122_MOVE_OPEN' 8 $fromC
    Start-Sleep -Milliseconds 400
    Send-Qa $QaDir $actualSlot 'EXEC dgex trap'
    Start-Sleep -Milliseconds 1200
    $cTrapHostPlaced = (Count-LogMatches $HostLog '\[Tactical\]\[TrapPlaced\].*active=1/4') - $cTrapBefore

    $fromC = (Get-ResLines $QaDir $actualSlot).Length
    Send-Qa $QaDir $actualSlot 'SHOT'
    $null = Wait-QaPattern $QaDir $actualSlot 'SHOT ok=' 8 $fromC
    Start-Sleep -Milliseconds 600
    $cPng = Get-ChildItem (Join-Path $MirrorRoot ("UserData\Multi_{0}\Saved\Screenshots\Windows" -f $actualMirror)) -Filter '*.png' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($cPng) { Copy-Item $cPng.FullName (Join-Path $SuiteDir 'shot_v133_client_1v3.png') -Force; $cShotSaved = $true }

    $p2 = ($stClient1v3.Enemies -eq 3 -and $stClient1v3.Free -eq 3 -and [Math]::Abs($stClient1v3.Cws - $stClient1v3.DMax) -le 5.0 -and $stClient1v3.Cws -ge ($stChase1v3.Cws - 5.0) -and $cBal1v3Log -ge 1 -and $cTrapHostPlaced -ge 1)
    $results.Add([PSCustomObject]@{
        Case   = '2_Client_1v3_Parity_And_RemoteTrap'
        Status = $(if ($p2) { 'PASS' } else { 'FAIL' })
        Detail = ("slot={0} en={1} free={2} cws={3:N1} dMax={4:N1} cBal={5} cTrap1of4={6}" -f $actualSlot, $stClient1v3.Enemies, $stClient1v3.Free, $stClient1v3.Cws, $stClient1v3.DMax, $cBal1v3Log, $cTrapHostPlaced)
    })

    # ------------------------------------------------------------------
    # 3: Disconnect non-driver client -> Automatic Rebalance to 1v2 (1.05x) on Host & Client
    # ------------------------------------------------------------------
    $victimSlot = if ($actualSlot -ne 'client3') { 'client3' } else { 'client2' }
    Write-Host "  [3] Killing $victimSlot -> Live Rebalance 1v3 -> 1v2 (1.05x) on Host & $actualSlot..."
    if ($procs[$victimSlot] -and -not $procs[$victimSlot].HasExited) {
        Stop-Process -Id $procs[$victimSlot].Id -Force -ErrorAction SilentlyContinue
    }
    Start-Sleep -Seconds 4
    Send-Qa $QaDir 'host' 'EXEC dgex balance'
    Send-Qa $QaDir $actualSlot 'EXEC dgex balance'
    Start-Sleep -Milliseconds 700

    $stHost1v2   = Get-V133State $QaDir 'host'
    $stClient1v2 = Get-V133State $QaDir $actualSlot
    $hBal1v2Log  = Count-LogMatches $HostLog   '\[MultiBalance\]\[Status\].*tier=1v2\s+enemies=2\s+free=2.*chase=1\.05x.*carry=1\.06x.*antiCamp=1\.15x'
    $cBal1v2Log  = Count-LogMatches $actualCLog '\[MultiBalance\]\[Status\].*tier=1v2\s+enemies=2\s+free=2.*chase=1\.05x'

    $p3 = ($stHost1v2.Enemies -eq 2 -and $stClient1v2.Enemies -eq 2 -and $stHost1v2.Cws -gt ($base1v1 + 10.0) -and $stHost1v2.Cws -lt ($stChase1v3.Cws - 10.0) -and [Math]::Abs($stClient1v2.Cws - $stClient1v2.DMax) -le 5.0 -and $hBal1v2Log -ge 1 -and $cBal1v2Log -ge 1)
    $results.Add([PSCustomObject]@{
        Case   = '3_Live_1v3_To_1v2_Balance_Parity'
        Status = $(if ($p3) { 'PASS' } else { 'FAIL' })
        Detail = ("victim={0} hEn={1} cEn={2} hCws={3:N1} cCws={4:N1} dMax={5:N1} (1v1={6:N1}, 1v3={7:N1}) logs={8}/{9}" -f $victimSlot, $stHost1v2.Enemies, $stClient1v2.Enemies, $stHost1v2.Cws, $stClient1v2.Cws, $stClient1v2.DMax, $base1v1, $stChase1v3.Cws, $hBal1v2Log, $cBal1v2Log)
    })

    # ------------------------------------------------------------------
    # 4: Probe Health + Version + Shots (save Phase 1 logs before Golden Smoke)
    # ------------------------------------------------------------------
    $probeHLog = Join-Path $SuiteDir 'Probe_Host_UE4SS.log'
    $probeC1Log = Join-Path $SuiteDir 'Probe_Client1_UE4SS.log'
    $probeC2Log = Join-Path $SuiteDir 'Probe_Client2_UE4SS.log'
    $probeC3Log = Join-Path $SuiteDir 'Probe_Client3_UE4SS.log'
    if (Test-Path $HostLog)    { Copy-Item $HostLog    $probeHLog  -Force -ErrorAction SilentlyContinue }
    if (Test-Path $ClientLog)  { Copy-Item $ClientLog  $probeC1Log -Force -ErrorAction SilentlyContinue }
    if (Test-Path $Client2Log) { Copy-Item $Client2Log $probeC2Log -Force -ErrorAction SilentlyContinue }
    if (Test-Path $Client3Log) { Copy-Item $Client3Log $probeC3Log -Force -ErrorAction SilentlyContinue }
    $slotToProbeLog = @{ client1 = $probeC1Log; client2 = $probeC2Log; client3 = $probeC3Log }
    $probeActiveCLog = $slotToProbeLog[$actualSlot]

    $hErr  = Count-LuaErrors $probeHLog
    $c1Err = Count-LuaErrors $probeC1Log
    $c2Err = Count-LuaErrors $probeC2Log
    $c3Err = Count-LuaErrors $probeC3Log
    $dmpAfter = @(Get-ChildItem -Path $MirrorRoot -Recurse -Filter '*.dmp' -ErrorAction SilentlyContinue).Count
    $dmpDelta = $dmpAfter - $dmpBefore
    $hVerOk = ((Count-LogMatches $probeHLog "DGExterminatorPlay v$([regex]::Escape($Version)) \(proto=$Proto\)") -ge 1) -and ((Count-LogMatches $probeHLog "\[VersionCheck\].*proto=$Proto") -ge 1)
    $cVerOk = (Count-LogMatches $probeActiveCLog "DGExterminatorPlay v$([regex]::Escape($Version)) \(proto=$Proto\)") -ge 1
    $p4 = ($hErr -eq 0 -and $c1Err -eq 0 -and $c2Err -eq 0 -and $c3Err -eq 0 -and $dmpDelta -eq 0 -and $hVerOk -and $cVerOk -and $hShotSaved -and $cShotSaved)
    $results.Add([PSCustomObject]@{
        Case   = '4_ProbeHealth_Version_Shots'
        Status = $(if ($p4) { 'PASS' } else { 'FAIL' })
        Detail = ("LuaErr={0}/{1}/{2}/{3} DMP={4} verOk={5}/{6} shots={7}/{8}" -f $hErr, $c1Err, $c2Err, $c3Err, $dmpDelta, $hVerOk, $cVerOk, $hShotSaved, $cShotSaved)
    })
} finally {
    Stop-DualMirrorsOnly
    Clean-AllDualAutoQA
}

# Phase 2: -NoGameSync Golden Smoke Regression (verifies 1v1 1.00x baseline!)
for ($g = 1; $g -le $SmokeRepeat; $g++) {
    Write-Host "`n[Phase 2.$g/$SmokeRepeat] Running -NoGameSync Golden Smoke (v$Version)..." -ForegroundColor Yellow
    $smokeLabel = "${RunLabel}_g${g}"
    $global:LASTEXITCODE = 0
    & $GoldenPs1 -NoGameSync -NetProfile 0ms -RunLabel $smokeLabel
    $gExit = $LASTEXITCODE
    $gPass = ($gExit -eq 0)
    $gCoreDir = Get-ChildItem (Join-Path $TestsDir "evidence\v$Version") -Directory -Filter "${smokeLabel}_core14_*" -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($gCoreDir) {
        $gShot = Get-ChildItem $gCoreDir.FullName -Recurse -Filter 'shot_01_takeover_camcap.png' -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($gShot) { Copy-Item $gShot.FullName (Join-Path $SuiteDir "shot_smoke_g${g}_camcap.png") -Force }
    }
    $results.Add([PSCustomObject]@{
        Case   = "5_${g}_GoldenSmoke_1v1Baseline"
        Status = $(if ($gPass) { 'PASS' } else { 'FAIL' })
        Detail = ("exit={0} dir={1}" -f $gExit, $(if ($gSmokeDir) { $gSmokeDir.Name } else { 'none' }))
    })
}

# Phase 3: Steam Untouched
$steamAfter = Get-SteamSnapshot
$steamUnchanged = ($steamBefore -eq $steamAfter)
$results.Add([PSCustomObject]@{
    Case   = '9Z_SteamDirUntouched'
    Status = $(if ($steamUnchanged) { 'PASS' } else { 'FAIL' })
    Detail = $(if ($steamUnchanged) { 'Steam mod folder byte-for-byte identical' } else { 'STEAM MOD CHANGED!' })
})

$allPass = (@($results | Where-Object { $_.Status -ne 'PASS' }).Count -eq 0)
$reportLines = New-Object System.Collections.Generic.List[string]
$reportLines.Add("# v$Version T09 1v2/1v3 Balance Verification Report ($ts)")
$reportLines.Add("")
$reportLines.Add("- Verdict: **$(if ($allPass) { 'ALL PASS' } else { 'FAIL' })** ($(@($results | Where-Object { $_.Status -eq 'PASS' }).Count)/$($results.Count))")
$reportLines.Add("- Version / Protocol: v$Version / proto=$Proto")
$reportLines.Add("")
$reportLines.Add("| Case | Status | Detail |")
$reportLines.Add("| --- | --- | --- |")
foreach ($r in $results) {
    $reportLines.Add("| $($r.Case) | **$($r.Status)** | $($r.Detail) |")
}
$reportPath = Join-Path $SuiteDir 'REPORT.md'
[System.IO.File]::WriteAllText($reportPath, ($reportLines -join "`r`n"), $Utf8NoBom)

Write-Host "`n================ v$Version T09 VERIFY SUMMARY ================" -ForegroundColor Cyan
$results | Format-Table -AutoSize
Write-Host ("Report: {0}" -f $reportPath) -ForegroundColor Cyan
if (-not $allPass) { exit 1 }
exit 0
