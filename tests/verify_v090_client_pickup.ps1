param(
    [string]$MapName = 'Map_Farm_01',
    [string]$RunLabel = 'v090_client_pickup'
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

function Query-Hand {
    param([string]$Slot, [string]$Tag)
    $from = (Get-ResLines $Slot).Length
    Send-Qa $Slot "V090_HAND_STATE $Tag"
    $r = Wait-QaPattern $Slot ("V090_HAND\[.*\]\[" + [regex]::Escape($Tag) + "\]") 8 $from
    if ($r) { return $r.Line }
    return 'TIMEOUT'
}

function Place-NearItem {
    param([string]$DriverRole, [bool]$WithEnemy)
    $fromH = (Get-ResLines 'host').Length
    $arg = if ($WithEnemy) { 'V090_PLACE_ITEM enemy' } else { 'V090_PLACE_ITEM' }
    Send-Qa 'host' $arg
    $pRes = Wait-QaPattern 'host' 'V090_PLACE_ITEM' 8 $fromH
    if ($DriverRole -eq 'client' -and $pRes -and $pRes.Line -match 'pos=([-\d\.]+),([-\d\.]+),([-\d\.]+)\s+yaw=([-\d\.]+)') {
        Send-Qa 'client' ("TELEPORT_LOCAL {0} {1} {2} {3}" -f $Matches[1], $Matches[2], $Matches[3], $Matches[4])
        Start-Sleep -Milliseconds 500
    }
    return $(if ($pRes) { $pRes.Line } else { 'TIMEOUT' })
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

$report = New-Object System.Collections.Generic.List[string]
$report.Add("=== v$Version Client/Host Held-Item Sync & Stun-Mid-Throw Pickup Verification ($MapName x 3 Rounds) ===")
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

    Send-Qa 'host' 'EXEC dgex setmode normal'
    Start-Sleep -Milliseconds 600
    Send-Qa 'host' 'SPAWN_RACCOONS'
    Start-Sleep -Seconds 3
    Send-Qa 'host' 'LOAD_MISSION_AND_ARRIVE'
    Start-Sleep -Seconds 5

    # Attach Client (index 2) as Exterminator!
    Send-Qa 'host' 'EXEC dgex list'
    Start-Sleep -Milliseconds 500
    Send-Qa 'host' 'EXEC dgex next'
    Start-Sleep -Milliseconds 500
    Send-Qa 'host' 'EXEC dgex toggle'
    Start-Sleep -Seconds 3

    # ================================================================
    # Round 1: Client as Exterminator — Exact Stun-Mid-Throw Repro & Recovery!
    # ================================================================
    Write-Host "=== Round 1/3 (Client Exterm): PickUp -> Targeted Throw Interrupted by Stun -> Hand Sync -> Re-Throw -> Re-PickUp ==="
    $p1 = Place-NearItem 'client' $true
    Write-Host "  [Place1] $p1"
    Start-Sleep -Milliseconds 500
    Send-Qa 'client' 'EXEC dgex pickup'
    Start-Sleep -Milliseconds 800
    $h1a = Query-Hand 'host' 'R1_PICK1'
    $c1a = Query-Hand 'client' 'R1_PICK1'
    Write-Host "  [After Pick1] H=$h1a | C=$c1a"
    $ok1a = ($h1a -match 'hasMesh=true') -and ($c1a -match 'hasMesh=true') -and ($c1a -match 'vis=true') -and ($c1a -match 'hid=false')
    # Take a clear open-yard screenshot on Client right after R1_REPICK (before R2) instead of inside the tight planter corner
    $shot1 = $false

    # Trigger targeted throw (enemy 280cm in front), then interrupt with Stun 120ms later!
    Start-Sleep -Milliseconds 1200
    Send-Qa 'client' 'EXEC dgex throw'
    Start-Sleep -Milliseconds 120
    Send-Qa 'host' 'V090_INTERRUPT_THROW_STUN'
    # Wait past old 0.22s client wipe + 0.85s stun end + 1.3s host resync check!
    Start-Sleep -Milliseconds 1900
    $h1b = Query-Hand 'host' 'R1_AFTER_STUN'
    $c1b = Query-Hand 'client' 'R1_AFTER_STUN'
    Write-Host "  [After Stun-Mid-Throw] H=$h1b | C=$c1b"
    # Key invariant: Client visual MUST match Host authoritative holding state (no ghost desync!)
    $hHas1b = ($h1b -match 'hasMesh=true')
    $cHas1b = ($c1b -match 'hasMesh=true') -and ($c1b -match 'vis=true') -and ($c1b -match 'hid=false')
    $ok1b = ($hHas1b -eq $cHas1b)

    # Move enemy away, free-throw (if still holding) -> BOTH must clear cleanly!
    $p1c = Place-NearItem 'client' $false
    Start-Sleep -Milliseconds 1100
    if ($hHas1b) {
        Send-Qa 'client' 'EXEC dgex throw'
        Start-Sleep -Milliseconds 900
    }
    $h1c = Query-Hand 'host' 'R1_AFTER_THROW'
    $c1c = Query-Hand 'client' 'R1_AFTER_THROW'
    Write-Host "  [After FreeThrow] H=$h1c | C=$c1c"
    $ok1c = ($h1c -match 'hasMesh=false') -and ($h1c -match 'throwing=false') -and ($c1c -match 'hasMesh=false')

    # Re-pickup next item -> MUST succeed on BOTH Host & Client!
    Start-Sleep -Milliseconds 900
    Send-Qa 'client' 'EXEC dgex pickup'
    Start-Sleep -Milliseconds 800
    $h1d = Query-Hand 'host' 'R1_REPICK'
    $c1d = Query-Hand 'client' 'R1_REPICK'
    Write-Host "  [After Re-PickUp] H=$h1d | C=$c1d"
    $ok1d = ($h1d -match 'hasMesh=true') -and ($c1d -match 'hasMesh=true') -and ($c1d -match 'vis=true') -and ($c1d -match 'hid=false')
    # Move to open yard near van to visually capture Client POV holding the item with clear 3rd-person framing!
    Send-Qa 'host' 'V090_OPEN_VIEW'
    Send-Qa 'client' 'V090_OPEN_VIEW'
    Start-Sleep -Milliseconds 600
    $c1shot = Query-Hand 'client' 'R1_SHOT_CAM'
    Write-Host "  [Shot1 Cam] $c1shot"
    $shot1 = Grab-Shot 'client' 'round1_client_holding_visible.png'

    $okR1 = $ok1a -and $ok1b -and $ok1c -and $ok1d
    if (-not $okR1) { $allPass = $false }
    $report.Add("Round 1 (Client Stun-Mid-Throw Repro & Recovery): $(if($okR1){'PASS'}else{'FAIL'}) | pick1=$ok1a stunSync=$ok1b freeThrowClr=$ok1c repick=$ok1d shot=$shot1")
    $report.Add("  R1 Details: pick1(H=$h1a | C=$c1a) | stun(H=$h1b | C=$c1b) | throw(H=$h1c | C=$c1c) | repick(H=$h1d | C=$c1d)")

    # ================================================================
    # Round 2: Client as Exterminator — Inject Stuck Throwing=true + FreeThrow Clear + Re-PickUp!
    # ================================================================
    Write-Host "=== Round 2/3 (Client Exterm): Stuck Throwing=true Recovery -> FreeThrow Clear -> Re-PickUp ==="
    Send-Qa 'host' 'V090_INJECT_STALE_THROWING'
    Start-Sleep -Milliseconds 400
    $p2 = Place-NearItem 'client' $false
    Start-Sleep -Milliseconds 1100
    # Client presses Y while exterm.Throwing=true was stuck on Host -> must clear Throwing & ForceClearHeldItem_Int!
    Send-Qa 'client' 'EXEC dgex throw'
    Start-Sleep -Milliseconds 900
    $h2a = Query-Hand 'host' 'R2_THROW_STALE'
    $c2a = Query-Hand 'client' 'R2_THROW_STALE'
    Write-Host "  [After StaleThrow Clear] H=$h2a | C=$c2a"
    $ok2a = ($h2a -match 'hasMesh=false') -and ($h2a -match 'throwing=false') -and ($c2a -match 'hasMesh=false')

    # Now pick up again + inject stale Throwing=true while empty + press Q again!
    Start-Sleep -Milliseconds 900
    Send-Qa 'host' 'V090_INJECT_STALE_THROWING'
    Start-Sleep -Milliseconds 300
    Send-Qa 'client' 'EXEC dgex pickup'
    Start-Sleep -Milliseconds 800
    $h2b = Query-Hand 'host' 'R2_PICK_AFTER_STALE'
    $c2b = Query-Hand 'client' 'R2_PICK_AFTER_STALE'
    Write-Host "  [After PickUp Clear Stale] H=$h2b | C=$c2b"
    $ok2b = ($h2b -match 'hasMesh=true') -and ($h2b -match 'throwing=false') -and ($c2b -match 'hasMesh=true') -and ($c2b -match 'vis=true') -and ($c2b -match 'hid=false')

    # Clean throw so Round 3 starts fresh
    Start-Sleep -Milliseconds 1100
    Send-Qa 'client' 'EXEC dgex throw'
    Start-Sleep -Milliseconds 800
    $h2c = Query-Hand 'host' 'R2_FINAL_THROW'
    $c2c = Query-Hand 'client' 'R2_FINAL_THROW'
    $ok2c = ($h2c -match 'hasMesh=false') -and ($c2c -match 'hasMesh=false')

    $okR2 = $ok2a -and $ok2b -and $ok2c
    if (-not $okR2) { $allPass = $false }
    $report.Add("Round 2 (Client Stale Throwing=true & Re-PickUp): $(if($okR2){'PASS'}else{'FAIL'}) | staleThrowClr=$ok2a pickAfterStale=$ok2b finalThrow=$ok2c")
    $report.Add("  R2 Details: throwStale(H=$h2a | C=$c2a) | pick(H=$h2b | C=$c2b) | final(H=$h2c | C=$c2c)")

    # ================================================================
    # Round 3: Host as Exterminator — PickUp -> Throw -> Re-PickUp (3rd consecutive pass!)
    # ================================================================
    Write-Host "=== Round 3/3 (Host Exterm): PickUp -> FreeThrow -> Re-PickUp ==="
    Send-Qa 'host' 'EXEC dgex stop'
    Start-Sleep -Milliseconds 1200
    Send-Qa 'host' 'EXEC dgex next'
    Start-Sleep -Milliseconds 400
    Send-Qa 'host' 'EXEC dgex toggle'
    Start-Sleep -Seconds 2

    $p3 = Place-NearItem 'host' $false
    Write-Host "  [Place3] $p3"
    Start-Sleep -Milliseconds 500
    Send-Qa 'host' 'EXEC dgex pickup'
    Start-Sleep -Milliseconds 700
    $h3a = Query-Hand 'host' 'R3_PICK1'
    $ok3a = ($h3a -match 'hasMesh=true') -and ($h3a -match 'vis=true') -and ($h3a -match 'hid=false')

    Start-Sleep -Milliseconds 1100
    Send-Qa 'host' 'EXEC dgex throw'
    Start-Sleep -Milliseconds 700
    $h3b = Query-Hand 'host' 'R3_THROW1'
    $ok3b = ($h3b -match 'hasMesh=false') -and ($h3b -match 'throwing=false')

    $p3b = Place-NearItem 'host' $false
    Start-Sleep -Milliseconds 900
    Send-Qa 'host' 'EXEC dgex pickup'
    Start-Sleep -Milliseconds 700
    $h3c = Query-Hand 'host' 'R3_PICK2'
    $ok3c = ($h3c -match 'hasMesh=true') -and ($h3c -match 'vis=true') -and ($h3c -match 'hid=false')
    Send-Qa 'host' 'V090_OPEN_VIEW'
    Start-Sleep -Milliseconds 600
    $h3shot = Query-Hand 'host' 'R3_SHOT_CAM'
    Write-Host "  [Shot3 Cam] $h3shot"
    $shot3 = Grab-Shot 'host' 'round3_host_holding_visible.png'

    $okR3 = $ok3a -and $ok3b -and $ok3c
    if (-not $okR3) { $allPass = $false }
    $report.Add("Round 3 (Host PickUp -> Throw -> Re-PickUp): $(if($okR3){'PASS'}else{'FAIL'}) | pick1=$ok3a throw1=$ok3b pick2=$ok3c shot=$shot3")
    $report.Add("  R3 Details: pick1=$h3a | throw1=$h3b | pick2=$h3c")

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
