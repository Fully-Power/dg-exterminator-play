param(
    [int]$Repeat = 3,
    [string]$RunLabel = 'v086_lobby_mode'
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
$ResFile = Join-Path $QaDir 'res_host.txt'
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

function Wait-QaPattern {
    param([string]$Pattern, [int]$TimeoutSec = 15, [int]$FromLine = 0)
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while ($sw.Elapsed.TotalSeconds -lt $TimeoutSec) {
        if (Test-Path $ResFile) {
            $lines = [System.IO.File]::ReadAllLines($ResFile, [System.Text.Encoding]::UTF8)
            for ($i = $FromLine; $i -lt $lines.Length; $i++) {
                if ($lines[$i] -match $Pattern) { return @{ Line = $lines[$i]; Index = $i + 1 } }
            }
        }
        Start-Sleep -Milliseconds 120
    }
    return $null
}

function Get-ResLineCount {
    if (-not (Test-Path $ResFile)) { return 0 }
    return ([System.IO.File]::ReadAllLines($ResFile, [System.Text.Encoding]::UTF8)).Length
}

function Count-HostLog {
    param([string]$Pattern)
    if (-not (Test-Path $HostLog)) { return 0 }
    return (Select-String -Path $HostLog -Pattern $Pattern -ErrorAction SilentlyContinue | Measure-Object).Count
}

function Wait-HostLogIncrease {
    param([string]$Pattern, [int]$Before, [int]$TimeoutSec = 10)
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while ($sw.Elapsed.TotalSeconds -lt $TimeoutSec) {
        $cur = Count-HostLog $Pattern
        if ($cur -gt $Before) { return $cur }
        Start-Sleep -Milliseconds 150
    }
    return (Count-HostLog $Pattern)
}

$report = New-Object System.Collections.Generic.List[string]
$report.Add("=== v$Version Lobby Post-Map-Select Mode Selection Verification (Map_Lobby x $Repeat + Depart Map_Farm_01) ===")
$allPass = $true

Stop-AllDual
Prepare-Mirrors

$readyFile = Join-Path $MirrorRoot 'host_ready.txt'
Remove-Item $readyFile -Force -ErrorAction SilentlyContinue
Remove-Item $ResFile -Force -ErrorAction SilentlyContinue

$env:SteamAppId = '2870790'
$env:SteamGameId = '2870790'
$env:DGEX_DUAL_AUTO = '1'
$env:DGEX_DUAL_MAP = 'Map_Lobby'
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

    Write-Host "[Boot] Waiting for Host & Client connected in Map_Lobby..."
    $swBoot = [Diagnostics.Stopwatch]::StartNew()
    $bootOk = $false
    while ($swBoot.Elapsed.TotalSeconds -lt 45) {
        if ((Test-Path $readyFile) -and (Test-Path $ClientLog) -and (Select-String -Path $ClientLog -Pattern 'client_SetPosition' -Quiet -ErrorAction SilentlyContinue)) {
            $bootOk = $true; break
        }
        Start-Sleep -Milliseconds 350
    }
    if (-not $bootOk) { throw "Boot/Connect timeout in Map_Lobby" }
    Start-Sleep -Seconds 3

    $cases = @(
        @{ Label = 'random (key 1)'; Keys = @('EXEC dgex num 1'); ExpectPattern = '选任务/大厅已设定玩法: mode=random' },
        @{ Label = 'pick Host (key 2 -> 1)'; Keys = @('EXEC dgex num 2', 'EXEC dgex num 1'); ExpectPattern = '选任务/大厅已指定灭杀员:' },
        @{ Label = 'normal (key 3)'; Keys = @('EXEC dgex num 3'); ExpectPattern = '选任务/大厅已设定玩法: mode=normal' }
    )

    for ($c = 1; $c -le $Repeat; $c++) {
        $case = $cases[($c - 1) % $cases.Length]
        Write-Host "=== Cycle $c/$Repeat ($($case.Label)) ==="

        # 1. Clear prior mode preference
        Send-Qa 'host' 'EXEC dgex setmode clear'
        Start-Sleep -Milliseconds 800

        $openBefore = Count-HostLog '检测到任务选择界面打开，已激活玩法选择条'
        $keepBefore = Count-HostLog '任务面板已关闭且尚未选定玩法，继续保留大厅玩法选择条等待 1/2/3'
        $pickBefore = Count-HostLog $case.ExpectPattern

        # 2. Open MissionSelect_UI
        $n1 = Get-ResLineCount
        Send-Qa 'host' 'M4_TOGGLE_MISSION_BOARD'
        $rOpen = Wait-QaPattern 'M4_MISSION_BOARD' 10 $n1
        $openAfter = Wait-HostLogIncrease '检测到任务选择界面打开，已激活玩法选择条' $openBefore 6

        # 3. Close MissionSelect_UI WITHOUT choosing mode while open
        $n2 = Get-ResLineCount
        Send-Qa 'host' 'M4_TOGGLE_MISSION_BOARD'
        $rClose = Wait-QaPattern 'M4_MISSION_BOARD' 10 $n2
        $keepAfter = Wait-HostLogIncrease '任务面板已关闭且尚未选定玩法，继续保留大厅玩法选择条等待 1/2/3' $keepBefore 6

        # 4. Wait 1.5s to ensure post-map-select mode menu stays alive, then send mode key(s)
        Start-Sleep -Milliseconds 1500
        foreach ($kCmd in $case.Keys) {
            Send-Qa 'host' $kCmd
            Start-Sleep -Milliseconds 700
        }
        $pickAfter = Wait-HostLogIncrease $case.ExpectPattern $pickBefore 6

        $pass = ($rOpen -and $rOpen.Line -match 'open=true') -and
                ($openAfter -gt $openBefore) -and
                ($rClose -and $rClose.Line -match 'open=false') -and
                ($keepAfter -gt $keepBefore) -and
                ($pickAfter -gt $pickBefore)

        $st = if ($pass) { 'PASS' } else { 'FAIL'; $allPass = $false }
        $line = "  [Cycle $c/$Repeat | $($case.Label)] $st (uiOpen=$($rOpen.Line) openLog=+$($openAfter-$openBefore) uiClose=$($rClose.Line) keepLog=+$($keepAfter-$keepBefore) pickLog=+$($pickAfter-$pickBefore))"
        Write-Host $line
        $report.Add($line)
    }

    # 5. End-to-end carry-over check: select random AFTER closing MissionSelect_UI, then travel to Map_Farm_01 -> expect [ModeCarry] without re-prompting!
    Write-Host "=== E2E Carry-Over (Lobby post-close key 1 -> ServerTravel Map_Farm_01) ==="
    Send-Qa 'host' 'EXEC dgex setmode clear'
    Start-Sleep -Milliseconds 800
    $keepB = Count-HostLog '任务面板已关闭且尚未选定玩法，继续保留大厅玩法选择条等待 1/2/3'
    $pickB = Count-HostLog '选任务/大厅已设定玩法: mode=random'
    $carryB = Count-HostLog '\[ModeCarry\] 进图自动沿用玩法: mode=random fromLobby=true'

    Send-Qa 'host' 'M4_TOGGLE_MISSION_BOARD'
    Start-Sleep -Milliseconds 900
    Send-Qa 'host' 'M4_TOGGLE_MISSION_BOARD'
    $keepA = Wait-HostLogIncrease '任务面板已关闭且尚未选定玩法，继续保留大厅玩法选择条等待 1/2/3' $keepB 6
    Start-Sleep -Milliseconds 800
    Send-Qa 'host' 'EXEC dgex num 1'
    $pickA = Wait-HostLogIncrease '选任务/大厅已设定玩法: mode=random' $pickB 6

    Send-Qa 'host' 'EXEC servertravel Map_Farm_01'
    Start-Sleep -Seconds 5
    Send-Qa 'host' 'SPAWN_RACCOONS'
    $carryA = Wait-HostLogIncrease '\[ModeCarry\] 进图自动沿用玩法: mode=random fromLobby=true' $carryB 20

    $e2ePass = ($keepA -gt $keepB) -and ($pickA -gt $pickB) -and ($carryA -gt $carryB)
    if (-not $e2ePass) { $allPass = $false }
    $e2eLine = "  [E2E Carry-Over -> Map_Farm_01] $(if($e2ePass){'PASS'}else{'FAIL'}) (keepLog=+$($keepA-$keepB) pickLog=+$($pickA-$pickB) modeCarryLog=+$($carryA-$carryB))"
    Write-Host $e2eLine
    $report.Add($e2eLine)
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
