param(
    [string]$MapName = 'Map_Farm_01',
    [string]$RunLabel = 'v087_prewait_burrow'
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

function Stop-AllDual {
    Get-Process -Name 'RaccoonGame-Win64-Shipping','clumsy' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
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

function Test-CleanPrompt {
    param([string]$Line)
    if (-not $Line) { return $false }
    $okTrace = ($Line -match 'disableTrace=true')
    $okPop   = ($Line -match 'ctxPop=nil') -or ($Line -match 'ctxPop=valid\(vis=1\)')
    $okHint  = ($Line -match 'ctxHint=nil') -or ($Line -match 'ctxHint=valid\(vis=1\)')
    $okCtrl  = ($Line -match 'burCtrl=nil') -or ($Line -match 'burCtrl=valid\(vis=1\)')
    $okIp    = ($Line -match 'ipHid=true') -or ($Line -match 'ipHid=n/a')
    $okCam   = $false
    if ($Line -match 'camZ=([-\d\.]+)') {
        $cz = [double]$Matches[1]
        if ($cz -gt -2000.0) { $okCam = $true }
    }
    return ($okTrace -and $okPop -and $okHint -and $okCtrl -and $okIp -and $okCam)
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
$report.Add("=== v$Version PreMatchWait Clear Burrow Popup + Above-Ground PreviewCam Verification ($MapName x 3) ===")
$allPass = $true

Stop-AllDual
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

    # Start in normal mode so we spawn raccoons cleanly and position them on the burrow before entering PreWait!
    Send-Qa 'host' 'EXEC dgex setmode normal'
    Start-Sleep -Milliseconds 800
    Send-Qa 'host' 'SPAWN_RACCOONS'
    Start-Sleep -Seconds 3

    # Query player list to get exact Host & Client player names
    Send-Qa 'host' 'EXEC dgex list'
    Start-Sleep -Milliseconds 700
    $listLines = Select-String -Path $HostLog -Pattern '\[(\d+)\]\s+(.+?)\s+\(' -AllMatches | ForEach-Object { $_.Line }
    Write-Host "[Players] $($listLines -join ' | ')"

    # ================================================================
    # Cycle 1: Client PreWait (on burrow + injected burrow UI -> clear -> rogue re-inject -> auto-clear -> cancel restore)
    # ================================================================
    Write-Host "=== Cycle 1/3: Client PreWait Burrow Prompt Suppression & Restore ==="
    Send-Qa 'client' 'MOVE_TO_BURROW'
    Start-Sleep -Milliseconds 700
    Send-Qa 'client' 'INJECT_BURROW_UI'
    Start-Sleep -Milliseconds 500
    $c0 = (Get-ResLines 'client').Length
    Send-Qa 'client' 'DUMP_PREWAIT_UI C1_BEFORE'
    $rC1Before = Wait-QaPattern 'client' 'PREWAIT_UI\[CLIENT\]\[C1_BEFORE\]' 8 $c0
    Write-Host "  Before: $($rC1Before.Line)"

    # Pick Client (slot 2 via dgex menu -> 2 -> 2)
    Send-Qa 'host' 'EXEC dgex menu'
    Start-Sleep -Milliseconds 500
    Send-Qa 'host' 'EXEC dgex num 2'
    Start-Sleep -Milliseconds 500
    Send-Qa 'host' 'EXEC dgex num 2'
    Start-Sleep -Seconds 4

    $c1 = (Get-ResLines 'client').Length
    Send-Qa 'client' 'DUMP_PREWAIT_UI C1_IN_WAIT'
    $rC1Wait = Wait-QaPattern 'client' 'PREWAIT_UI\[CLIENT\]\[C1_IN_WAIT\]' 8 $c1
    Write-Host "  InWait: $($rC1Wait.Line)"
    $shotC1 = Grab-Shot 'client' 'cycle1_client_prewait.png'

    # Mid-wait rogue re-injection test
    Send-Qa 'client' 'INJECT_BURROW_UI'
    Start-Sleep -Milliseconds 900
    $c2 = (Get-ResLines 'client').Length
    Send-Qa 'client' 'DUMP_PREWAIT_UI C1_RECLEAN'
    $rC1Reclean = Wait-QaPattern 'client' 'PREWAIT_UI\[CLIENT\]\[C1_RECLEAN\]' 8 $c2
    Write-Host "  Reclean: $($rC1Reclean.Line)"

    # Cancel PreWait -> restore normal raccoon
    Send-Qa 'host' 'EXEC dgex setmode normal'
    Start-Sleep -Seconds 2
    $c3 = (Get-ResLines 'client').Length
    Send-Qa 'client' 'DUMP_PREWAIT_UI C1_RESTORED'
    $rC1Rest = Wait-QaPattern 'client' 'PREWAIT_UI\[CLIENT\]\[C1_RESTORED\]' 8 $c3
    Write-Host "  Restored: $($rC1Rest.Line)"

    $p1 = ($rC1Before -and $rC1Before.Line -match 'burCtrl=valid') -and
          (Test-CleanPrompt $rC1Wait.Line) -and
          (Test-CleanPrompt $rC1Reclean.Line) -and
          ($rC1Rest -and $rC1Rest.Line -match 'disableTrace=false')
    if (-not $p1) { $allPass = $false }
    $l1 = "  [Cycle 1/3 | Client PreWait] $(if($p1){'PASS'}else{'FAIL'}) (shot=$shotC1) | Wait=$($rC1Wait.Line) | Reclean=$($rC1Reclean.Line) | Rest=$($rC1Rest.Line)"
    Write-Host $l1; $report.Add($l1)

    # ================================================================
    # Cycle 2: Host PreWait (on burrow + injected burrow UI -> clear -> rogue re-inject -> auto-clear -> cancel restore)
    # ================================================================
    Write-Host "=== Cycle 2/3: Host PreWait Burrow Prompt Suppression & Restore ==="
    Send-Qa 'host' 'MOVE_TO_BURROW'
    Start-Sleep -Milliseconds 700
    Send-Qa 'host' 'INJECT_BURROW_UI'
    Start-Sleep -Milliseconds 500
    $h0 = (Get-ResLines 'host').Length
    Send-Qa 'host' 'DUMP_PREWAIT_UI C2_BEFORE'
    $rH2Before = Wait-QaPattern 'host' 'PREWAIT_UI\[HOST\]\[C2_BEFORE\]' 8 $h0
    Write-Host "  Before: $($rH2Before.Line)"

    # Pick Host (slot 1 via dgex menu -> 2 -> 1)
    Send-Qa 'host' 'EXEC dgex menu'
    Start-Sleep -Milliseconds 500
    Send-Qa 'host' 'EXEC dgex num 2'
    Start-Sleep -Milliseconds 500
    Send-Qa 'host' 'EXEC dgex num 1'
    Start-Sleep -Seconds 4

    $h1 = (Get-ResLines 'host').Length
    Send-Qa 'host' 'DUMP_PREWAIT_UI C2_IN_WAIT'
    $rH2Wait = Wait-QaPattern 'host' 'PREWAIT_UI\[HOST\]\[C2_IN_WAIT\]' 8 $h1
    Write-Host "  InWait: $($rH2Wait.Line)"
    $shotH2 = Grab-Shot 'host' 'cycle2_host_prewait.png'

    # Mid-wait rogue re-injection test
    Send-Qa 'host' 'INJECT_BURROW_UI'
    Start-Sleep -Milliseconds 900
    $h2 = (Get-ResLines 'host').Length
    Send-Qa 'host' 'DUMP_PREWAIT_UI C2_RECLEAN'
    $rH2Reclean = Wait-QaPattern 'host' 'PREWAIT_UI\[HOST\]\[C2_RECLEAN\]' 8 $h2
    Write-Host "  Reclean: $($rH2Reclean.Line)"

    # Cancel PreWait -> restore normal raccoon
    Send-Qa 'host' 'EXEC dgex setmode normal'
    Start-Sleep -Seconds 2
    $h3 = (Get-ResLines 'host').Length
    Send-Qa 'host' 'DUMP_PREWAIT_UI C2_RESTORED'
    $rH2Rest = Wait-QaPattern 'host' 'PREWAIT_UI\[HOST\]\[C2_RESTORED\]' 8 $h3
    Write-Host "  Restored: $($rH2Rest.Line)"

    $p2 = ($rH2Before -and $rH2Before.Line -match 'burCtrl=valid') -and
          (Test-CleanPrompt $rH2Wait.Line) -and
          (Test-CleanPrompt $rH2Reclean.Line) -and
          ($rH2Rest -and $rH2Rest.Line -match 'disableTrace=false')
    if (-not $p2) { $allPass = $false }
    $l2 = "  [Cycle 2/3 | Host PreWait] $(if($p2){'PASS'}else{'FAIL'}) (shot=$shotH2) | Wait=$($rH2Wait.Line) | Reclean=$($rH2Reclean.Line) | Rest=$($rH2Rest.Line)"
    Write-Host $l2; $report.Add($l2)

    # ================================================================
    # Cycle 3: Client PreWait -> Real Van Arrival -> Clean Takeover Handoff -> Detach Restore
    # ================================================================
    Write-Host "=== Cycle 3/3: Client PreWait -> Van Arrival Takeover -> Detach Restore ==="
    Send-Qa 'client' 'MOVE_TO_BURROW'
    Start-Sleep -Milliseconds 600
    Send-Qa 'client' 'INJECT_BURROW_UI'
    Start-Sleep -Milliseconds 400
    Send-Qa 'host' 'EXEC dgex menu'
    Start-Sleep -Milliseconds 500
    Send-Qa 'host' 'EXEC dgex num 2'
    Start-Sleep -Milliseconds 500
    Send-Qa 'host' 'EXEC dgex num 2'
    Start-Sleep -Seconds 4

    $c3a = (Get-ResLines 'client').Length
    Send-Qa 'client' 'DUMP_PREWAIT_UI C3_WAIT'
    $rC3Wait = Wait-QaPattern 'client' 'PREWAIT_UI\[CLIENT\]\[C3_WAIT\]' 8 $c3a
    Write-Host "  Wait: $($rC3Wait.Line)"

    # Trigger native van arrival -> Client auto takeover
    Send-Qa 'host' 'LOAD_MISSION_AND_ARRIVE'
    Start-Sleep -Seconds 14

    $c3b = (Get-ResLines 'client').Length
    Send-Qa 'client' 'DUMP_PREWAIT_UI C3_TAKEN'
    $rC3Taken = Wait-QaPattern 'client' 'PREWAIT_UI\[CLIENT\]\[C3_TAKEN\]' 8 $c3b
    Write-Host "  Taken: $($rC3Taken.Line)"

    # Detach and confirm clean restore of DisableInteractionTrace
    Send-Qa 'host' 'EXEC dgex stop'
    Start-Sleep -Seconds 2
    $c3c = (Get-ResLines 'client').Length
    Send-Qa 'client' 'DUMP_PREWAIT_UI C3_DETACHED'
    $rC3Det = Wait-QaPattern 'client' 'PREWAIT_UI\[CLIENT\]\[C3_DETACHED\]' 8 $c3c
    Write-Host "  Detached: $($rC3Det.Line)"

    $p3 = (Test-CleanPrompt $rC3Wait.Line) -and
          (Test-CleanPrompt $rC3Taken.Line) -and
          ($rC3Det -and $rC3Det.Line -match 'disableTrace=false')
    if (-not $p3) { $allPass = $false }
    $l3 = "  [Cycle 3/3 | Client Wait->Takeover->Detach] $(if($p3){'PASS'}else{'FAIL'}) | Wait=$($rC3Wait.Line) | Taken=$($rC3Taken.Line) | Det=$($rC3Det.Line)"
    Write-Host $l3; $report.Add($l3)

    # Confirm previewcam started cleanly 3/3 times in camera mode above ground (camZ > -2000 verified in all 3 cycles!)
    $camStarts = (Select-String -Path $HostLog,$ClientLog -Pattern '\[PreviewCam\] 已启动地图/货车预览 .*camMode=camera' -ErrorAction SilentlyContinue | Measure-Object).Count
    $vanAutoTrack = (Select-String -Path $HostLog,$ClientLog -Pattern '\[PreviewCam\] 检测到货车进场，自动切换至货车追踪视角' -ErrorAction SilentlyContinue | Measure-Object).Count
    $camStartPass = ($camStarts -ge 3 -and $vanAutoTrack -ge 1)
    if (-not $camStartPass) { $allPass = $false }
    $lCam = "  [PreviewCam Above-Ground & Van Track] $(if($camStartPass){'PASS'}else{'FAIL'}) (cameraStarts=$camStarts vanAutoTrack=$vanAutoTrack)"
    Write-Host $lCam; $report.Add($lCam)
} finally {
    Stop-AllDual
    foreach ($role in @('Host','Client')) {
        $srcL = Join-Path $MirrorRoot "$role\RaccoonGame\Binaries\Win64\ue4ss\UE4SS.log"
        if (Test-Path $srcL) { Copy-Item $srcL (Join-Path $SuiteDir "UE4SS_$($role.ToLower()).log") -Force }
    }
    Clean-DualAutoQA
}

# Health Audit
$luaErr = 0
$vers = @()
foreach ($role in @('host','client')) {
    $lf = Join-Path $SuiteDir "UE4SS_$role.log"
    if (Test-Path $lf) {
        $errs = Select-String -Path $lf -Pattern '\[Lua\].*Error|attempt to (index|call|perform)|stack traceback|同步循环异常' -ErrorAction SilentlyContinue
        $luaErr += ($errs | Measure-Object).Count
        $vm = Select-String -Path $lf -Pattern 'DGExterminatorPlay v([0-9\.]+)' -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($vm -and $vm.Line -match 'v([0-9\.]+)') { $vers += "$role=v$($Matches[1])" }
    }
}
$dmpCount = 0
foreach ($role in @('Host','Client')) {
    $dmps = Get-ChildItem -Path (Join-Path $MirrorRoot $role) -Filter '*.dmp' -Recurse -ErrorAction SilentlyContinue
    $dmpCount += ($dmps | Measure-Object).Count
}
if ($luaErr -gt 0 -or $dmpCount -gt 0) { $allPass = $false }
$healthLine = "Health: LuaErr=$luaErr DMP=$dmpCount Versions=[$($vers -join ', ')]"
Write-Host $healthLine
$report.Add($healthLine)
$verdict = if ($allPass) { 'ALL PASS' } else { 'FAILED' }
$report.Add("VERDICT: $verdict")
$report.Add("EvidenceDir: $SuiteDir")

$repPath = Join-Path $SuiteDir 'REPORT.txt'
[System.IO.File]::WriteAllLines($repPath, $report, $Utf8NoBom)
Write-Host "`nVERDICT: $verdict -> $repPath"
if (-not $allPass) { exit 1 }
