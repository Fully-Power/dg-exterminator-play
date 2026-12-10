param(
    [string]$MapName = 'Map_Office_01',
    [string]$RunLabel = 'v088_oneway_door'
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
        Start-Sleep -Milliseconds 120
    }
    return $null
}

function Grab-Shot {
    param([string]$Slot, [string]$OutName)
    $userRole = if ($Slot -eq 'host') { 'Host' } else { 'Client' }
    $candDirs = @(
        (Join-Path $MirrorRoot "UserData\$userRole\Saved\Screenshots\Windows"),
        (Join-Path $MirrorRoot "UserData\$userRole\RaccoonGame\Saved\Screenshots\Windows"),
        (Join-Path $MirrorRoot "$userRole\RaccoonGame\Saved\Screenshots\Windows")
    )
    $before = @{}
    foreach ($d in $candDirs) {
        if (Test-Path $d) { Get-ChildItem $d -Filter '*.png' | ForEach-Object { $before[$_.FullName] = $true } }
    }
    Send-Qa $Slot 'EXEC HighResShot 960x540'
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while ($sw.Elapsed.TotalSeconds -lt 6) {
        foreach ($d in $candDirs) {
            if (Test-Path $d) {
                $newF = Get-ChildItem $d -Filter '*.png' | Where-Object { -not $before.ContainsKey($_.FullName) } | Sort-Object LastWriteTime -Descending | Select-Object -First 1
                if ($newF) {
                    Start-Sleep -Milliseconds 250
                    Copy-Item $newF.FullName (Join-Path $SuiteDir $OutName) -Force
                    return $true
                }
            }
        }
        Start-Sleep -Milliseconds 200
    }
    return $false
}

function Get-LogCount {
    param([string]$LogPath, [string]$Pattern)
    if (-not (Test-Path $LogPath)) { return 0 }
    return (Select-String -Path $LogPath -Pattern $Pattern -ErrorAction SilentlyContinue | Measure-Object).Count
}

$report = New-Object System.Collections.Generic.List[string]
$report.Add("=== v$Version One-Way Door Strict Breach Verification ($MapName x 3) + v0.89 Ping UI Probe ===")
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

try {
    $env:DGEX_DUAL_ROLE = 'HOST'
    $env:DGEX_QA_SLOT = 'host'
    $pH = Start-Process -FilePath (Join-Path $hostBin 'RaccoonGame-Win64-Shipping.exe') -ArgumentList "-windowed -ResX=640 -ResY=360 -WinX=10 -WinY=10 -nosound -UserDir=`"$hostUser`"" -WorkingDirectory $hostBin -PassThru

    $env:DGEX_DUAL_ROLE = 'CLIENT'
    $env:DGEX_QA_SLOT = 'client'
    $pC = Start-Process -FilePath (Join-Path $clientBin 'RaccoonGame-Win64-Shipping.exe') -ArgumentList "-windowed -ResX=640 -ResY=360 -WinX=660 -WinY=10 -nosound -UserDir=`"$clientUser`"" -WorkingDirectory $clientBin -PassThru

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

    # Spawn raccoons first, then force van arrival so Exterminator is live on map
    Send-Qa 'host' 'EXEC dgex setmode normal'
    Start-Sleep -Milliseconds 600
    Send-Qa 'host' 'SPAWN_RACCOONS'
    Start-Sleep -Seconds 3
    Send-Qa 'host' 'LOAD_MISSION_AND_ARRIVE'
    Start-Sleep -Seconds 5

    # Attach Host as Exterminator first (index 1 via dgex toggle)
    Send-Qa 'host' 'EXEC dgex list'
    Start-Sleep -Milliseconds 600
    Send-Qa 'host' 'EXEC dgex toggle'
    Start-Sleep -Seconds 2

    # Scan doors on Map_Office_01
    $fromH = (Get-ResLines 'host').Length
    Send-Qa 'host' 'V088_SCAN_DOORS'
    $scanR = Wait-QaPattern 'host' 'V088_SCAN_DOORS' 10 $fromH
    Write-Host "[Scan] $($scanR.Line)"
    $report.Add("Doors: $($scanR.Line)")

    # Helper to test 3 consecutive locked-side kicks + unlock-side kick + breachable kick + normal door kick
    # Cycle 1-3: Locked side non-breachable one-way door must STAY CLOSED (3 consecutive times: Host, Host, Client!)
    $lockedDoorName = $null

    for ($round = 1; $round -le 3; $round++) {
        $roleName = if ($round -eq 3) { 'Client' } else { 'Host' }
        if ($round -eq 3) {
            Send-Qa 'host' 'EXEC dgex stop'
            Start-Sleep -Milliseconds 1200
            Send-Qa 'host' 'EXEC dgex next'
            Start-Sleep -Milliseconds 400
            Send-Qa 'host' 'EXEC dgex toggle'
            Start-Sleep -Seconds 3
        }
        Write-Host "=== Round $round/3 ($roleName as Exterminator): Non-breachable One-Way Door Locked Side ==="
        $fromH = (Get-ResLines 'host').Length
        $placeCmd = if ($lockedDoorName) { "V088_PLACE_ONEWAY locked $lockedDoorName" } else { 'V088_PLACE_ONEWAY locked' }
        Send-Qa 'host' $placeCmd
        $pRes = Wait-QaPattern 'host' 'V088_PLACE' 10 $fromH
        Write-Host "  [Place] $($pRes.Line)"
        if ($pRes.Line -match 'door=(\S+)') { $lockedDoorName = $Matches[1] }

        $beforeSkip = Get-LogCount $HostLog '跳过不可从该侧踹开的单向门'
        # Wait cooldown then kick!
        Start-Sleep -Milliseconds 1900
        if ($roleName -eq 'Client') {
            $posLine = $pRes.Line
            if ($posLine -match 'pos=([-\d\.]+),([-\d\.]+),([-\d\.]+)\s+yaw=([-\d\.]+)') {
                Send-Qa 'client' ("TELEPORT_LOCAL {0} {1} {2} {3}" -f $Matches[1], $Matches[2], $Matches[3], $Matches[4])
                Start-Sleep -Milliseconds 600
            }
            Send-Qa 'client' 'EXEC dgex kick'
        } else {
            Send-Qa 'host' 'EXEC dgex kick'
        }
        Start-Sleep -Milliseconds 900
        $fromH = (Get-ResLines 'host').Length
        Send-Qa 'host' "V088_CHECK_DOOR $lockedDoorName"
        $cRes = Wait-QaPattern 'host' 'V088_DOOR' 10 $fromH
        $afterSkip = Get-LogCount $HostLog '跳过不可从该侧踹开的单向门'
        Write-Host "  [Check] $($cRes.Line) skipDelta=$($afterSkip - $beforeSkip)"

        $okLocked = ($cRes.Line -match 'isOp=false') -and ($cRes.Line -match 'isOW=true') -and (($afterSkip - $beforeSkip) -ge 1)
        if ($round -eq 1) {
            $shot1 = Grab-Shot 'host' 'round1_oneway_blocked_host.png'
            Write-Host "  [Shot1] $shot1"
        }
        if ($round -eq 3) {
            $shot3 = Grab-Shot 'client' 'round3_oneway_blocked_client.png'
            Write-Host "  [Shot3] $shot3"
        }
        $tag = if ($okLocked) { 'PASS' } else { 'FAIL'; $allPass = $false }
        $report.Add("Round $round ($roleName LockedSide): $tag | place=$($pRes.Line) | after=$($cRes.Line) | skipLog=+$($afterSkip - $beforeSkip)")
    }

    # Switch back to Host for Unlock-Side, Breachable-OneWay, Normal Door, and v0.89 Ping UI Probe
    Send-Qa 'host' 'EXEC dgex stop'
    Start-Sleep -Milliseconds 1200
    Send-Qa 'host' 'EXEC dgex next'
    Start-Sleep -Milliseconds 400
    Send-Qa 'host' 'EXEC dgex toggle'
    Start-Sleep -Seconds 2

    # Test A: Unlock side of the SAME one-way door should cleanly unlock & open (IsOneWayDoor -> false, doorIsOpen -> true)
    Write-Host "=== Test A: Unlock Side of One-Way Door ($lockedDoorName) ==="
    $fromH = (Get-ResLines 'host').Length
    Send-Qa 'host' "V088_PLACE_ONEWAY unlock $lockedDoorName"
    $pUnlock = Wait-QaPattern 'host' 'V088_PLACE' 10 $fromH
    Write-Host "  [PlaceUnlock] $($pUnlock.Line)"
    $beforeUnlock = Get-LogCount $HostLog '从可解锁侧打开单向门'
    Start-Sleep -Milliseconds 1900
    Send-Qa 'host' 'EXEC dgex kick'
    Start-Sleep -Milliseconds 900
    $fromH = (Get-ResLines 'host').Length
    Send-Qa 'host' "V088_CHECK_DOOR $lockedDoorName"
    $cUnlock = Wait-QaPattern 'host' 'V088_DOOR' 10 $fromH
    $afterUnlock = Get-LogCount $HostLog '从可解锁侧打开单向门'
    Write-Host "  [CheckUnlock] $($cUnlock.Line) unlockLog=+$($afterUnlock - $beforeUnlock)"
    $okUnlock = (($cUnlock.Line -match 'isOp=true') -or ($cUnlock.Line -match 'opCl=true')) -and ($cUnlock.Line -match 'isOW=false') -and (($afterUnlock - $beforeUnlock) -ge 1)
    $shotUnlock = Grab-Shot 'host' 'testA_oneway_unlockside_opened.png'
    $tagA = if ($okUnlock) { 'PASS' } else { 'FAIL'; $allPass = $false }
    $report.Add("TestA (UnlockSide): $tagA | place=$($pUnlock.Line) | after=$($cUnlock.Line) | unlockLog=+$($afterUnlock - $beforeUnlock) shot=$shotUnlock")

    # Test B: Breachable One-Way Door (ExterminatorCanBreachOneWay=true) on locked side -> cleanly breaches via InteractWithDoor_Int!
    Write-Host "=== Test B: Breachable One-Way Door (ExterminatorCanBreachOneWay=true) ==="
    $fromH = (Get-ResLines 'host').Length
    Send-Qa 'host' 'V088_PLACE_ONEWAY breach'
    $pBreach = Wait-QaPattern 'host' 'V088_PLACE' 10 $fromH
    Write-Host "  [PlaceBreach] $($pBreach.Line)"
    $breachDoorName = if ($pBreach.Line -match 'door=(\S+)') { $Matches[1] } else { '' }
    $beforeBreach = Get-LogCount $HostLog '已破除并踹开单向门'
    Start-Sleep -Milliseconds 1900
    Send-Qa 'host' 'EXEC dgex kick'
    Start-Sleep -Milliseconds 900
    $fromH = (Get-ResLines 'host').Length
    Send-Qa 'host' "V088_CHECK_DOOR $breachDoorName"
    $cBreach = Wait-QaPattern 'host' 'V088_DOOR' 10 $fromH
    $afterBreach = Get-LogCount $HostLog '已破除并踹开单向门'
    Write-Host "  [CheckBreach] $($cBreach.Line) breachLog=+$($afterBreach - $beforeBreach)"
    $okBreach = (($cBreach.Line -match 'isOp=true') -or ($cBreach.Line -match 'opCl=true')) -and ($cBreach.Line -match 'isOW=false') -and (($afterBreach - $beforeBreach) -ge 1)
    $tagB = if ($okBreach) { 'PASS' } else { 'FAIL'; $allPass = $false }
    $report.Add("TestB (BreachableOneWay): $tagB | place=$($pBreach.Line) | after=$($cBreach.Line) | breachLog=+$($afterBreach - $beforeBreach)")

    # Test C: Normal unlocked non-one-way door still kicks open cleanly!
    Write-Host "=== Test C: Normal Door Still Kicks Open ==="
    $fromH = (Get-ResLines 'host').Length
    Send-Qa 'host' 'V088_PLACE_ONEWAY normal'
    $pNorm = Wait-QaPattern 'host' 'V088_PLACE' 10 $fromH
    Write-Host "  [PlaceNormal] $($pNorm.Line)"
    $normDoorName = if ($pNorm.Line -match 'door=(\S+)') { $Matches[1] } else { '' }
    $beforeNorm = Get-LogCount $HostLog '已踹开门'
    Start-Sleep -Milliseconds 1900
    Send-Qa 'host' 'EXEC dgex kick'
    Start-Sleep -Milliseconds 900
    $fromH = (Get-ResLines 'host').Length
    Send-Qa 'host' "V088_CHECK_DOOR $normDoorName"
    $cNorm = Wait-QaPattern 'host' 'V088_DOOR' 10 $fromH
    $afterNorm = Get-LogCount $HostLog '已踹开门'
    Write-Host "  [CheckNormal] $($cNorm.Line) normalLog=+$($afterNorm - $beforeNorm)"
    $okNorm = (($cNorm.Line -match 'isOp=true') -or ($cNorm.Line -match 'opCl=true')) -and (($afterNorm - $beforeNorm) -ge 1)
    $tagC = if ($okNorm) { 'PASS' } else { 'FAIL'; $allPass = $false }
    $report.Add("TestC (NormalDoor): $tagC | place=$($pNorm.Line) | after=$($cNorm.Line) | normalLog=+$($afterNorm - $beforeNorm)")

    # ================================================================
    # Bonus Read-Only Research Probe for v0.89: Inspect live WBP_SPS_Icon_C on PingType 5, 14, 13!
    # ================================================================
    Write-Host "=== Bonus Probe (v0.89 Research): Live WBP_SPS_Icon_C Inspect (Ping 5, 14, 13) ==="
    foreach ($pt in @(5, 14, 13)) {
        $fromH = (Get-ResLines 'host').Length
        Send-Qa 'host' "V089_PROBE_PING $pt"
        $pInsp = Wait-QaPattern 'host' 'V089_PING_INSPECT' 6 $fromH
        $pAft  = Wait-QaPattern 'host' 'V089_PING_AFTER600' 6 $fromH
        Write-Host "  [Ping $pt Inspect] $($pInsp.Line)"
        Write-Host "  [Ping $pt After600] $($pAft.Line)"
        $report.Add("v089Probe[pt=$pt]: $($pInsp.Line)")
        $report.Add("v089ProbeAfter[pt=$pt]: $($pAft.Line)")
        if ($pt -eq 5) {
            $shotPing = Grab-Shot 'host' 'v089_probe_ping5_mutated.png'
            Write-Host "  [Ping5 Shot] $shotPing"
        }
        Start-Sleep -Milliseconds 400
    }

} finally {
    # Save logs before closing mirrors
    if (Test-Path $HostLog)   { Copy-Item $HostLog   (Join-Path $SuiteDir 'Host_UE4SS.log')   -Force }
    if (Test-Path $ClientLog) { Copy-Item $ClientLog (Join-Path $SuiteDir 'Client_UE4SS.log') -Force }
    Stop-DualMirrorsOnly
    Clean-DualAutoQA
}

# Log audit
$hostSaved = Join-Path $SuiteDir 'Host_UE4SS.log'
$clientSaved = Join-Path $SuiteDir 'Client_UE4SS.log'
$errPat = 'Lua error|Error running|attempt to|stack traceback|Unhandled Exception'
$hErr = if (Test-Path $hostSaved) { (Select-String -Path $hostSaved -Pattern $errPat | Measure-Object).Count } else { -1 }
$cErr = if (Test-Path $clientSaved) { (Select-String -Path $clientSaved -Pattern $errPat | Measure-Object).Count } else { -1 }
$verH = if (Test-Path $hostSaved) { (Select-String -Path $hostSaved -Pattern 'v\d+\.\d+' | Select-Object -First 1).Line } else { 'none' }
$verC = if (Test-Path $clientSaved) { (Select-String -Path $clientSaved -Pattern 'v\d+\.\d+' | Select-Object -First 1).Line } else { 'none' }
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
