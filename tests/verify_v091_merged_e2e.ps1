Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
$ErrorActionPreference = 'Continue'

$TestsDir   = Split-Path -Parent $MyInvocation.MyCommand.Path
$Ws         = Split-Path -Parent $TestsDir
$SrcScripts = Join-Path $Ws 'Scripts'
$QaSrc      = Join-Path $TestsDir 'DualAutoQA\Scripts\main.lua'
$MirrorRoot = 'F:\DumpsterGangTools\DualTest\PreviewLab'
$GameRoot   = 'F:\Program Files (x86)\Steam\steamapps\common\Dumpster Gang'
$GameWin64  = Join-Path $GameRoot 'RaccoonGame\Binaries\Win64'
$GameUe4ss  = Join-Path $GameWin64 'ue4ss'

$ts = Get-Date -Format 'yyyyMMdd_HHmmss'
$SuiteDir = Join-Path $TestsDir ("evidence\v0.91\e2e_dual_flythrough_{0}" -f $ts)
$QaDir    = Join-Path $SuiteDir 'qa_ipc'
New-Item -ItemType Directory -Path $QaDir -Force | Out-Null
$Utf8NoBom = New-Object System.Text.UTF8Encoding($false)

function Stop-LabOnly {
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

function Ensure-LabRole {
    param([string]$Role)
    $gDir = Join-Path $MirrorRoot $Role
    $rgDir = Join-Path $gDir 'RaccoonGame'
    $binDir = Join-Path $rgDir 'Binaries\Win64'
    $ue4ssDir = Join-Path $binDir 'ue4ss'
    $modsDir = Join-Path $ue4ssDir 'Mods'
    $scrDir = Join-Path $modsDir 'DGExterminatorPlay\Scripts'
    $qaDirM = Join-Path $modsDir 'DualAutoQA\Scripts'
    New-Item -ItemType Directory -Path $binDir, $ue4ssDir, $scrDir, $qaDirM -Force | Out-Null
    if (-not (Test-Path (Join-Path $gDir 'Engine'))) { cmd /c "mklink /J `"$(Join-Path $gDir 'Engine')`" `"$(Join-Path $GameRoot 'Engine')`"" | Out-Null }
    if (-not (Test-Path (Join-Path $rgDir 'Content'))) { cmd /c "mklink /J `"$(Join-Path $rgDir 'Content')`" `"$(Join-Path $GameRoot 'RaccoonGame\Content')`"" | Out-Null }
    if ((Test-Path (Join-Path $GameRoot 'RaccoonGame\Plugins')) -and -not (Test-Path (Join-Path $rgDir 'Plugins'))) {
        cmd /c "mklink /J `"$(Join-Path $rgDir 'Plugins')`" `"$(Join-Path $GameRoot 'RaccoonGame\Plugins')`"" | Out-Null
    }
    foreach ($f in (Get-ChildItem $GameWin64 -File)) {
        $dst = Join-Path $binDir $f.Name
        if (-not (Test-Path $dst)) { cmd /c "mklink /H `"$dst`" `"$($f.FullName)`"" | Out-Null }
    }
    foreach ($f in (Get-ChildItem $GameUe4ss -File)) {
        if ($f.Name -match '^UE4SS\.log|\.dmp$') { continue }
        $dst = Join-Path $ue4ssDir $f.Name
        if (-not (Test-Path $dst)) { Copy-Item $f.FullName $dst -Force }
    }
    foreach ($d in (Get-ChildItem $GameUe4ss -Directory)) {
        if ($d.Name -eq 'Mods') { continue }
        $dst = Join-Path $ue4ssDir $d.Name
        if (-not (Test-Path $dst)) { cmd /c "mklink /J `"$dst`" `"$($d.FullName)`"" | Out-Null }
    }
    if ((Test-Path (Join-Path $GameUe4ss 'Mods\shared')) -and -not (Test-Path (Join-Path $modsDir 'shared'))) {
        cmd /c "mklink /J `"$(Join-Path $modsDir 'shared')`" `"$(Join-Path $GameUe4ss 'Mods\shared')`"" | Out-Null
    }
    Get-ChildItem $scrDir -Filter '*.lua' -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
    foreach ($lf in (Get-ChildItem $SrcScripts -Filter '*.lua')) { Copy-Item $lf.FullName (Join-Path $scrDir $lf.Name) -Force }
    Copy-Item $QaSrc (Join-Path $qaDirM 'main.lua') -Force
    Set-Content -Path (Join-Path $modsDir 'DGExterminatorPlay\enabled.txt') -Value '' -Encoding ASCII
    Set-Content -Path (Join-Path $modsDir 'DualAutoQA\enabled.txt') -Value '' -Encoding ASCII
    Set-Content -Path (Join-Path $modsDir 'mods.txt') -Value "DGExterminatorPlay : 1`r`nDualAutoQA : 1`r`n" -Encoding ASCII
    Remove-Item (Join-Path $ue4ssDir 'UE4SS.log') -Force -ErrorAction SilentlyContinue
}

function Clean-LabQA {
    foreach ($role in @('Host','Client')) {
        $modsDir = Join-Path $MirrorRoot "$role\RaccoonGame\Binaries\Win64\ue4ss\Mods"
        $qaDirM  = Join-Path $modsDir 'DualAutoQA'
        if (Test-Path $qaDirM) { Remove-Item $qaDirM -Recurse -Force -ErrorAction SilentlyContinue }
        Set-Content -Path (Join-Path $modsDir 'mods.txt') -Value "DGExterminatorPlay : 1`r`n" -Encoding ASCII
    }
}

function Send-Qa {
    param([string]$Slot, [string]$Cmd)
    $tmp = Join-Path $QaDir ("cmd_{0}_{1}.tmp" -f $Slot, ([Guid]::NewGuid().ToString('N').Substring(0,6)))
    $dst = Join-Path $QaDir ("cmd_{0}.txt" -f $Slot)
    [System.IO.File]::WriteAllText($tmp, ($Cmd + "`n"), $Utf8NoBom)
    if (Test-Path $dst) { Remove-Item $dst -Force -ErrorAction SilentlyContinue }
    [System.IO.File]::Move($tmp, $dst)
}

function Get-LastWaitStatus {
    param([string]$LogPath)
    if (-not (Test-Path $LogPath)) { return '' }
    $hit = Select-String -Path $LogPath -Pattern 'active=(true|false) idx=\d+/\d+ vanOnWay=(true|false) camMode=\w+' -ErrorAction SilentlyContinue | Select-Object -Last 1
    if ($hit) { return $hit.Line }
    return ''
}

$HostLog   = Join-Path $MirrorRoot 'Host\RaccoonGame\Binaries\Win64\ue4ss\UE4SS.log'
$ClientLog = Join-Path $MirrorRoot 'Client\RaccoonGame\Binaries\Win64\ue4ss\UE4SS.log'
$readyFile = Join-Path $MirrorRoot 'preview_dual_ready.txt'

$rep = New-Object System.Collections.Generic.List[string]
$rep.Add("=== v0.91 Real Multiplayer PreMatchWait Flythrough E2E (Host + Client | AutoCycle + Space + VanArrival + Restore) ===")
$allPass = $true

Stop-LabOnly
Ensure-LabRole 'Host'
Ensure-LabRole 'Client'
Remove-Item $readyFile -Force -ErrorAction SilentlyContinue

$hostBin   = Join-Path $MirrorRoot 'Host\RaccoonGame\Binaries\Win64'
$clientBin = Join-Path $MirrorRoot 'Client\RaccoonGame\Binaries\Win64'
$hostUser  = Join-Path $MirrorRoot 'UserData\Host'
$clientUser = Join-Path $MirrorRoot 'UserData\Client'

$env:SteamAppId = '2870790'
$env:SteamGameId = '2870790'
$env:DGEX_DUAL_AUTO = '1'
$env:DGEX_DUAL_MAP = 'Map_Farm_01'
$env:DGEX_DUAL_READY_FILE = $readyFile
$env:DGEX_DUAL_ADDR = '127.0.0.1:7789'
$env:DGEX_QA_DIR = $QaDir

try {
    $env:DGEX_DUAL_ROLE = 'HOST'
    $env:DGEX_QA_SLOT = 'host'
    $pH = Start-Process -FilePath (Join-Path $hostBin 'RaccoonGame-Win64-Shipping.exe') -ArgumentList "-windowed -ResX=640 -ResY=360 -WinX=10 -WinY=10 -nosound -Port=7789 -UserDir=`"$hostUser`"" -WorkingDirectory $hostBin -PassThru

    $env:DGEX_DUAL_ROLE = 'CLIENT'
    $env:DGEX_QA_SLOT = 'client'
    $pC = Start-Process -FilePath (Join-Path $clientBin 'RaccoonGame-Win64-Shipping.exe') -ArgumentList "-windowed -ResX=640 -ResY=360 -WinX=660 -WinY=10 -nosound -UserDir=`"$clientUser`"" -WorkingDirectory $clientBin -PassThru

    foreach ($k in @('DGEX_DUAL_ROLE','DGEX_DUAL_AUTO','DGEX_DUAL_MAP','DGEX_DUAL_READY_FILE','DGEX_DUAL_ADDR','DGEX_QA_DIR','DGEX_QA_SLOT')) {
        Remove-Item "Env:$k" -ErrorAction SilentlyContinue
    }

    Write-Host "[Boot] Waiting for PreviewLab Host & Client on Map_Farm_01 (UDP 7789)..."
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $bootOk = $false
    while ($sw.Elapsed.TotalSeconds -lt 45) {
        if ((Test-Path $readyFile) -and (Test-Path $ClientLog) -and (Select-String -Path $ClientLog -Pattern 'client_SetPosition' -Quiet -ErrorAction SilentlyContinue)) {
            $bootOk = $true; break
        }
        Start-Sleep -Milliseconds 350
    }
    if (-not $bootOk) { throw "Boot/Connect timeout on PreviewLab UDP 7789" }
    Start-Sleep -Seconds 2

    Send-Qa 'host' 'EXEC dgex setmode normal'
    Start-Sleep -Milliseconds 600
    Send-Qa 'host' 'SPAWN_RACCOONS'
    Start-Sleep -Seconds 3

    # Cycle 1: Client enters real PreMatchWait on Map_Farm_01 -> poll until active=true idx=1/4 -> wait 8.0s for auto-cycle to 2/4 -> manual nextcam to 3/4
    Write-Host "=== Cycle 1/3: Client PreMatchWait (Map_Farm_01) AutoCycle + Manual NextCam ==="
    Send-Qa 'host' 'EXEC dgex menu'
    Start-Sleep -Milliseconds 500
    Send-Qa 'host' 'EXEC dgex num 2'
    Start-Sleep -Milliseconds 500
    Send-Qa 'host' 'EXEC dgex num 2'
    $st1Start = ''
    for ($w = 0; $w -lt 10; $w++) {
        Start-Sleep -Milliseconds 700
        Send-Qa 'client' 'EXEC dgex waitstatus'
        Start-Sleep -Milliseconds 300
        $st1Start = Get-LastWaitStatus $ClientLog
        if ($st1Start -match 'active=true idx=1/4') { break }
    }
    Write-Host "  [C1 Start] $st1Start"

    # Wait 8.2s (> 7.0s shotDurationSec) to prove autoCycleShots advances 1/4 -> 2/4 automatically!
    Start-Sleep -Milliseconds 8200
    Send-Qa 'client' 'EXEC dgex waitstatus'
    Start-Sleep -Milliseconds 500
    $st1Auto = Get-LastWaitStatus $ClientLog
    Write-Host "  [C1 AutoCycle +8.2s] $st1Auto"

    # Press Space equivalent (dgex nextcam) -> advances to 3/4
    Send-Qa 'client' 'EXEC dgex nextcam'
    Start-Sleep -Milliseconds 600
    Send-Qa 'client' 'EXEC dgex waitstatus'
    Start-Sleep -Milliseconds 500
    $st1Next = Get-LastWaitStatus $ClientLog
    Write-Host "  [C1 NextCam] $st1Next"

    $okC1 = ($st1Start -match 'active=true idx=1/4 vanOnWay=false camMode=camera') -and
            ($st1Auto  -match 'active=true idx=2/4 vanOnWay=false camMode=camera') -and
            ($st1Next  -match 'active=true idx=3/4 vanOnWay=false camMode=camera')
    $rep.Add("Cycle 1 (Client PreWait Map_Farm_01): $(if($okC1){'PASS'}else{'FAIL';$allPass=$false}) | start=[$st1Start] auto=[$st1Auto] next=[$st1Next]")

    # Cancel back to normal
    Send-Qa 'host' 'EXEC dgex menu'
    Start-Sleep -Milliseconds 400
    Send-Qa 'host' 'EXEC dgex num 3'
    Start-Sleep -Milliseconds 1200

    # Cycle 2: Host enters real PreMatchWait on Map_Farm_01 -> starts 1/4 -> nextcam 2/4 -> cancel
    Write-Host "=== Cycle 2/3: Host PreMatchWait (Map_Farm_01) Start + NextCam ==="
    Send-Qa 'host' 'EXEC dgex menu'
    Start-Sleep -Milliseconds 500
    Send-Qa 'host' 'EXEC dgex num 2'
    Start-Sleep -Milliseconds 500
    Send-Qa 'host' 'EXEC dgex num 1'
    Start-Sleep -Milliseconds 1500
    Send-Qa 'host' 'EXEC dgex waitstatus'
    Start-Sleep -Milliseconds 500
    $st2Start = Get-LastWaitStatus $HostLog
    Write-Host "  [C2 Start] $st2Start"

    Send-Qa 'host' 'EXEC dgex nextcam'
    Start-Sleep -Milliseconds 500
    Send-Qa 'host' 'EXEC dgex waitstatus'
    Start-Sleep -Milliseconds 500
    $st2Next = Get-LastWaitStatus $HostLog
    Write-Host "  [C2 NextCam] $st2Next"

    $okC2 = ($st2Start -match 'active=true idx=1/4 vanOnWay=false camMode=camera') -and
            ($st2Next  -match 'active=true idx=2/4 vanOnWay=false camMode=camera')
    $rep.Add("Cycle 2 (Host PreWait Map_Farm_01): $(if($okC2){'PASS'}else{'FAIL';$allPass=$false}) | start=[$st2Start] next=[$st2Next]")

    # Cancel then enter Cycle 3 on Client -> trigger van arrival -> verify vanOnWay=true -> full takeover -> stop restore!
    Send-Qa 'host' 'EXEC dgex menu'
    Start-Sleep -Milliseconds 400
    Send-Qa 'host' 'EXEC dgex num 3'
    Start-Sleep -Milliseconds 1200

    Write-Host "=== Cycle 3/3: Client PreMatchWait -> Van Arrival Tracking -> Seamless Takeover -> Restore ==="
    Send-Qa 'host' 'EXEC dgex menu'
    Start-Sleep -Milliseconds 500
    Send-Qa 'host' 'EXEC dgex num 2'
    Start-Sleep -Milliseconds 500
    Send-Qa 'host' 'EXEC dgex num 2'
    Start-Sleep -Milliseconds 1600
    Send-Qa 'client' 'EXEC dgex waitstatus'
    Start-Sleep -Milliseconds 400
    $st3Pre = Get-LastWaitStatus $ClientLog
    Write-Host "  [C3 PreWait] $st3Pre"

    Send-Qa 'host' 'M4_FORCE_VAN_ARRIVAL'

    # Poll up to 16s: verify vanOnWay=true triggers during arrival, then active=false on seamless takeover!
    $sawVanOnWay = $false
    $st3Van = ''
    $st3Post = ''
    for ($w = 0; $w -lt 16; $w++) {
        Start-Sleep -Seconds 1
        Send-Qa 'client' 'EXEC dgex waitstatus'
        Start-Sleep -Milliseconds 250
        $curSt = Get-LastWaitStatus $ClientLog
        if ($curSt -match 'vanOnWay=true') {
            $sawVanOnWay = $true
            $st3Van = $curSt
        }
        if ($curSt -match 'active=false') {
            $st3Post = $curSt
            break
        }
    }
    Write-Host "  [C3 VanOnWay] saw=$sawVanOnWay $st3Van"
    Write-Host "  [C3 PostTakeover] $st3Post"

    Start-Sleep -Seconds 1
    $tookOver = (Select-String -Path $ClientLog -Pattern 'clientReady 握手' -Quiet -ErrorAction SilentlyContinue)
    Send-Qa 'host' 'EXEC dgex stop'
    Start-Sleep -Seconds 2
    $exitedClean = (Select-String -Path $ClientLog -Pattern '已退出预览视角' -Quiet -ErrorAction SilentlyContinue)
    $okC3 = ($st3Pre -match 'active=true idx=1/4 vanOnWay=false camMode=camera') -and
            $sawVanOnWay -and
            ($st3Post -match 'active=false') -and $tookOver -and $exitedClean
    $rep.Add("Cycle 3 (Client PreWait -> VanArrival -> Takeover -> Stop): $(if($okC3){'PASS'}else{'FAIL';$allPass=$false}) | pre=[$st3Pre] van=[$st3Van] post=[$st3Post] tookOver=$tookOver exitedClean=$exitedClean")

} finally {
    if (Test-Path $HostLog)   { Copy-Item $HostLog   (Join-Path $SuiteDir 'Host_UE4SS.log')   -Force }
    if (Test-Path $ClientLog) { Copy-Item $ClientLog (Join-Path $SuiteDir 'Client_UE4SS.log') -Force }
    Stop-LabOnly
    Clean-LabQA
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

$rep.Add("Health: HostLuaErr=$hErr ClientLuaErr=$cErr DMP=$($dmps.Count)")
$rep.Add("VersionCheck: $verCheck")
$rep.Add("OVERALL: $(if ($allPass) { 'PASS' } else { 'FAIL' })")
[System.IO.File]::WriteAllLines((Join-Path $SuiteDir 'REPORT.txt'), $rep, $Utf8NoBom)
$rep | ForEach-Object { Write-Host $_ }
if (-not $allPass) { exit 1 }
