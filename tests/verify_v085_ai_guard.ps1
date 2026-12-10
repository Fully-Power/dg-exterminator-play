param(
    [int]$Repeat = 3,
    [string]$MapName = 'Map_Farm_01',
    [string]$RunLabel = 'v085_ai_guard'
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

# STRICTLY stop ONLY DualTest mirror processes + clumsy — NEVER touch user's Steam game!
function Stop-AllDual {
    $procs = Get-Process -Name 'RaccoonGame-Win64-Shipping' -ErrorAction SilentlyContinue
    foreach ($p in $procs) {
        $pPath = $null
        try { $pPath = $p.Path } catch {}
        if ($pPath -and $pPath.StartsWith($MirrorRoot, [System.StringComparison]::OrdinalIgnoreCase)) {
            Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
        }
    }
    Get-Process -Name 'clumsy' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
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
$ResFile = Join-Path $QaDir 'res_host.txt'
$Utf8NoBom = New-Object System.Text.UTF8Encoding($false)

function Send-Qa {
    param([string]$Slot, [string]$Cmd)
    $tmp = Join-Path $QaDir ("cmd_{0}_{1}.tmp" -f $Slot, ([Guid]::NewGuid().ToString('N').Substring(0,6)))
    $dst = Join-Path $QaDir ("cmd_{0}.txt" -f $Slot)
    [System.IO.File]::WriteAllText($tmp, ($Cmd + "`n"), $Utf8NoBom)
    if (Test-Path $dst) { Remove-Item $dst -Force -ErrorAction SilentlyContinue }
    [System.IO.File]::Move($tmp, $dst)
}

function Wait-QaPattern {
    param([string]$Pattern, [int]$TimeoutSec = 25, [int]$FromLine = 0)
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while ($sw.Elapsed.TotalSeconds -lt $TimeoutSec) {
        if (Test-Path $ResFile) {
            $lines = [System.IO.File]::ReadAllLines($ResFile, [System.Text.Encoding]::UTF8)
            for ($i = $FromLine; $i -lt $lines.Length; $i++) {
                if ($lines[$i] -match $Pattern) { return @{ Line = $lines[$i]; Index = $i + 1 } }
            }
        }
        Start-Sleep -Milliseconds 150
    }
    return $null
}

function Get-ResLineCount {
    if (-not (Test-Path $ResFile)) { return 0 }
    return ([System.IO.File]::ReadAllLines($ResFile, [System.Text.Encoding]::UTF8)).Length
}

function Count-HostLogMatches {
    param([string]$Pattern)
    $p = Join-Path $MirrorRoot 'Host\RaccoonGame\Binaries\Win64\ue4ss\UE4SS.log'
    if (-not (Test-Path $p)) { return 0 }
    return (Select-String -Path $p -Pattern $Pattern -ErrorAction SilentlyContinue | Measure-Object).Count
}

function Wait-HostLogPattern {
    param([string]$Pattern, [int]$TimeoutSec = 25)
    $p = Join-Path $MirrorRoot 'Host\RaccoonGame\Binaries\Win64\ue4ss\UE4SS.log'
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while ($sw.Elapsed.TotalSeconds -lt $TimeoutSec) {
        if ((Test-Path $p) -and (Select-String -Path $p -Pattern $Pattern -Quiet -ErrorAction SilentlyContinue)) {
            return $true
        }
        Start-Sleep -Milliseconds 250
    }
    return $false
}

$report = New-Object System.Collections.Generic.List[string]
$report.Add("=== v$Version Post-Pounce AI Wakeup Guard Verification ($MapName x $Repeat) ===")
$allPass = $true

Stop-AllDual
Prepare-Mirrors

$readyFile = Join-Path $MirrorRoot 'host_ready.txt'
Remove-Item $readyFile -Force -ErrorAction SilentlyContinue
Remove-Item $ResFile -Force -ErrorAction SilentlyContinue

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
    $clientLog = Join-Path $MirrorRoot 'Client\RaccoonGame\Binaries\Win64\ue4ss\UE4SS.log'
    $swBoot = [Diagnostics.Stopwatch]::StartNew()
    $bootOk = $false
    while ($swBoot.Elapsed.TotalSeconds -lt 45) {
        if ((Test-Path $readyFile) -and (Test-Path $clientLog) -and (Select-String -Path $clientLog -Pattern 'client_SetPosition' -Quiet -ErrorAction SilentlyContinue)) {
            $bootOk = $true; break
        }
        Start-Sleep -Milliseconds 400
    }
    if (-not $bootOk) { throw "Boot/Connect timeout on $MapName" }
    Start-Sleep -Seconds 3

    # Set normal mode first so we control Host vs Client takeover explicitly, spawn raccoons & arrive exterminator
    Send-Qa 'host' 'EXEC dgex setmode normal'
    Start-Sleep -Seconds 1
    Send-Qa 'host' 'SPAWN_RACCOONS'
    Start-Sleep -Seconds 2
    Send-Qa 'host' 'LOAD_MISSION_AND_ARRIVE'
    Start-Sleep -Seconds 9

    # Wait until Exterminator exists
    $n0 = Get-ResLineCount
    Send-Qa 'host' 'M4_EXTERM_STATE'
    $exSt = Wait-QaPattern 'M4_EXTERM_STATE' 10 $n0
    Write-Host "[Init] $($exSt.Line)"

    # 3 Cycles: Cycle 1 = Host Exterm, Cycle 2 = Host Exterm, Cycle 3 = Client Exterm
    $roles = @('HOST','HOST','CLIENT')
    for ($c = 1; $c -le $Repeat; $c++) {
        $targetRole = $roles[($c - 1) % $roles.Length]
        Write-Host "=== Cycle $c/$Repeat (Role=$targetRole) ==="

        # Ensure clean takeover for targetRole
        if ($c -eq 1) {
            Send-Qa 'host' 'EXEC dgex toggle'
            Start-Sleep -Seconds 2
        } elseif ($targetRole -eq 'CLIENT') {
            # Switch from Host to Client
            Send-Qa 'host' 'EXEC dgex toggle'
            Start-Sleep -Seconds 1
            Send-Qa 'host' 'EXEC dgex next'
            Start-Sleep -Seconds 1
            Send-Qa 'host' 'EXEC dgex toggle'
            Start-Sleep -Seconds 3
        }

        $guardBefore = Count-HostLogMatches '\[AIGuard\]'

        # Trigger native pounce start (SetExterminatorAttackAttached_Animation_Int(true))
        $n1 = Get-ResLineCount
        Send-Qa 'host' 'NATIVE_POUNCE_START'
        $rStart = Wait-QaPattern 'NATIVE_POUNCE_START' 8 $n1
        Start-Sleep -Milliseconds 1200

        # Trigger native pounce end -> BP_Exterminator Label_4415 -> RecoveringFromAttach=true -> 1.05s -> Label_4557 -> BrainComponent->RestartLogic()!
        $n2 = Get-ResLineCount
        Send-Qa 'host' 'NATIVE_POUNCE_END'
        $rEnd = Wait-QaPattern 'NATIVE_POUNCE_END' 8 $n2
        Start-Sleep -Milliseconds 2200

        # Sample idle Yaw + BrainComponent:IsRunning() + Timelines over 2.5s!
        $n3 = Get-ResLineCount
        Send-Qa 'host' 'SAMPLE_IDLE_YAW 2.5'
        $rYaw = Wait-QaPattern 'SAMPLE_IDLE_YAW_DONE' 12 $n3

        $guardAfter = Count-HostLogMatches '\[AIGuard\]'
        $guardDelta = $guardAfter - $guardBefore

        $yawDelta = 999.0; $brainTrue = 999; $tlTrue = 999; $samples = 0
        if ($rYaw -and $rYaw.Line -match 'samples=(\d+)\s+maxYawDelta=([\d\.]+)\s+brainTrue=(\d+)\s+tlTrue=(\d+)') {
            $samples = [int]$Matches[1]
            $yawDelta = [double]$Matches[2]
            $brainTrue = [int]$Matches[3]
            $tlTrue = [int]$Matches[4]
        }

        $pass = ($rStart -and $rStart.Line -match 'ok=true') -and
                ($rEnd -and $rEnd.Line -match 'ok=true') -and
                ($guardDelta -ge 1) -and
                ($samples -ge 20) -and
                ($yawDelta -lt 1.0) -and
                ($brainTrue -eq 0) -and
                ($tlTrue -eq 0)

        $statusStr = if ($pass) { 'PASS' } else { 'FAIL'; $allPass = $false }
        $line = "  [Cycle $c/$Repeat | $targetRole] $statusStr (AIGuardFired=+$guardDelta samples=$samples maxYawDelta=${yawDelta}deg brainTrue=$brainTrue tlTrue=$tlTrue)"
        Write-Host $line
        $report.Add($line)
    }

    # Release control check: dgex toggle -> confirm native AI resumes (brainRun=true) cleanly!
    Send-Qa 'host' 'EXEC dgex toggle'
    Start-Sleep -Seconds 2
    $n4 = Get-ResLineCount
    Send-Qa 'host' 'M4_EXTERM_STATE'
    $rRel = Wait-QaPattern 'M4_EXTERM_STATE' 10 $n4
    $relPass = ($rRel -and $rRel.Line -match 'brain=true')
    if (-not $relPass) { $allPass = $false }
    $relLine = "  [ReleaseAI] $(if($relPass){'PASS'}else{'FAIL'}) ($($rRel.Line))"
    Write-Host $relLine
    $report.Add($relLine)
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
    $lp = Join-Path $SuiteDir "UE4SS_$role.log"
    if (Test-Path $lp) {
        $txt = [System.IO.File]::ReadAllText($lp, [System.Text.Encoding]::UTF8)
        if ($txt -match 'DGExterminatorPlay v([0-9\.]+)') { $vers += "$role=v$($Matches[1])" }
        $errs = [regex]::Matches($txt, 'Lua.*error|attempt to |stack traceback', 'IgnoreCase')
        $luaErr += $errs.Count
    }
}
$dmps = (Get-ChildItem -Path $MirrorRoot -Recurse -Filter '*.dmp' -ErrorAction SilentlyContinue | Measure-Object).Count
$healthOk = ($luaErr -eq 0) -and ($dmps -eq 0) -and (($vers -join ',') -match "host=v$Version" -and ($vers -join ',') -match "client=v$Version")
if (-not $healthOk) { $allPass = $false }
$report.Add("  [Health] $(if($healthOk){'PASS'}else{'FAIL'}) (LuaErr=$luaErr DMP=$dmps $($vers -join ','))")
$report.Add("OVERALL: $(if($allPass){'ALL PASS'}else{'FAIL'})")

$repFile = Join-Path $SuiteDir 'REPORT.txt'
Set-Content -Path $repFile -Value ($report -join "`r`n") -Encoding UTF8
Write-Host ""
Write-Host "REPORT: $repFile"
Write-Host "OVERALL: $(if($allPass){'ALL PASS'}else{'FAIL'})"
if (-not $allPass) { exit 1 }
