param(
    [string]$MapName = 'Map_Hideout_1B',
    [int]$SmokeRepeat = 1,
    [string]$RunLabel = 'v131_boss_hideout1b'
)

Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
$ErrorActionPreference = 'Stop'

$TestsDir   = Split-Path -Parent $MyInvocation.MyCommand.Path
$Ws         = Split-Path -Parent $TestsDir
$SrcScripts = Join-Path $Ws 'Scripts'
$QaSrc      = Join-Path $TestsDir 'DualAutoQA\Scripts\main.lua'
$GuardPs1   = Join-Path $TestsDir 'autopilot\autopilot_guard.ps1'
$GoldenPs1  = Join-Path $TestsDir 'run_v1_golden_smoke.ps1'
$MirrorRoot = 'F:\DumpsterGangTools\DualTest'
$SteamGameDir = 'F:\Program Files (x86)\Steam\steamapps\common\Dumpster Gang'
$SteamModDir  = Join-Path $SteamGameDir 'RaccoonGame\Binaries\Win64\ue4ss\Mods\DGExterminatorPlay'
$Utf8NoBom  = New-Object System.Text.UTF8Encoding($false)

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
    Start-Sleep -Milliseconds 600
}

function Test-RealSteamGameRunning {
    $procs = Get-Process -Name 'RaccoonGame-Win64-Shipping' -ErrorAction SilentlyContinue
    foreach ($p in $procs) {
        $pPath = $null
        try { $pPath = $p.Path } catch {}
        if ($pPath -and $pPath.StartsWith($SteamGameDir, [System.StringComparison]::OrdinalIgnoreCase)) {
            return $true
        }
    }
    return $false
}

function Stage-DualAutoQA {
    foreach ($role in @('Host','Client')) {
        $modsDir = Join-Path $MirrorRoot "$role\RaccoonGame\Binaries\Win64\ue4ss\Mods"
        $qaDir   = Join-Path $modsDir 'DualAutoQA\Scripts'
        New-Item -ItemType Directory -Path $qaDir -Force | Out-Null
        Copy-Item $QaSrc (Join-Path $qaDir 'main.lua') -Force
        Set-Content -Path (Join-Path $modsDir 'DualAutoQA\enabled.txt') -Value '' -Encoding ASCII
        Set-Content -Path (Join-Path $modsDir 'mods.txt') -Value "DGExterminatorPlay : 1`r`nDualAutoQA : 1`r`n" -Encoding ASCII
        Remove-Item (Join-Path $MirrorRoot "$role\RaccoonGame\Binaries\Win64\ue4ss\UE4SS.log") -Force -ErrorAction SilentlyContinue
        $shotDir = Join-Path $MirrorRoot "UserData\$role\Saved\Screenshots\Windows"
        if (Test-Path $shotDir) { Remove-Item (Join-Path $shotDir '*.png') -Force -ErrorAction SilentlyContinue }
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
    param([string]$QaDir, [string]$Slot, [string]$Pattern, [int]$TimeoutSec = 10, [int]$FromLine = 0)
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

function Query-V131State {
    param([string]$QaDir, [string]$Slot = 'host')
    $from = (Get-ResLines $QaDir $Slot).Length
    Send-Qa $QaDir $Slot 'V131_STATE'
    $r = Wait-QaPattern $QaDir $Slot 'V131_STATE' 8 $from
    return $(if ($r) { $r.Line } else { '' })
}

Write-Host "================================================================" -ForegroundColor Cyan
Write-Host "  DGExterminatorPlay v$Version (proto=$Proto) T07b Dual-Boss Map_Hideout_1B" -ForegroundColor Cyan
Write-Host "================================================================" -ForegroundColor Cyan

if (Test-RealSteamGameRunning) {
    throw "ABORT: Real Steam Dumpster Gang process is running! Refusing to launch DualTest."
}

$steamBefore = Get-SteamSnapshot
$results = New-Object System.Collections.Generic.List[object]

# Step 0: Verify-Only + Sync-DualTest
Write-Host "`n[Step 0] Static verify-only + DualTest mirror sync..." -ForegroundColor Yellow
$global:LASTEXITCODE = 0
& $GuardPs1 -Action verify-only
if (-not $? -or ($LASTEXITCODE -and $LASTEXITCODE -ne 0)) { throw "verify-only failed (exit=$LASTEXITCODE)!" }
$global:LASTEXITCODE = 0
& $GuardPs1 -Action sync-dualtest
if (-not $? -or ($LASTEXITCODE -and $LASTEXITCODE -ne 0)) { throw "sync-dualtest failed (exit=$LASTEXITCODE)!" }
$results.Add([PSCustomObject]@{ Case = '0_StaticAndMirrorSync'; Status = 'PASS'; Detail = "v$Version proto=$Proto synced to DualTest (Steam untouched)" })

# Phase 1: Single-process 3-Round Dual-Boss Map_Hideout_1B Verification (Host Relay -> Client Relay -> Host Relay)
Write-Host "`n[Phase 1] Live DualTest T07b Map_Hideout_1B 3-Round Dual-Boss Relay Loop..." -ForegroundColor Yellow
$QaDir = Join-Path $SuiteDir 'probe_qa_ipc'
New-Item -ItemType Directory -Path $QaDir -Force | Out-Null
$HostLog   = Join-Path $MirrorRoot 'Host\RaccoonGame\Binaries\Win64\ue4ss\UE4SS.log'
$ClientLog = Join-Path $MirrorRoot 'Client\RaccoonGame\Binaries\Win64\ue4ss\UE4SS.log'
$readyFile = Join-Path $MirrorRoot 'host_ready.txt'

Stop-DualMirrorsOnly
Stage-DualAutoQA
Remove-Item $readyFile -Force -ErrorAction SilentlyContinue

$hostBin    = Join-Path $MirrorRoot 'Host\RaccoonGame\Binaries\Win64'
$clientBin  = Join-Path $MirrorRoot 'Client\RaccoonGame\Binaries\Win64'
$hostUser   = Join-Path $MirrorRoot 'UserData\Host'
$clientUser = Join-Path $MirrorRoot 'UserData\Client'
$hShotJohn = $false
$hShotJoe  = $false
$cShotJoe  = $false

$dmpBefore = @(Get-ChildItem -Path $MirrorRoot -Recurse -Filter '*.dmp' -ErrorAction SilentlyContinue).Count

try {
    $env:SteamAppId = '2870790'
    $env:SteamGameId = '2870790'
    $env:DGEX_DUAL_AUTO = '1'
    $env:DGEX_DUAL_MAP = $MapName
    $env:DGEX_DUAL_READY_FILE = $readyFile
    $env:DGEX_DUAL_ADDR = '127.0.0.1:7777'
    $env:DGEX_QA_DIR = $QaDir

    $env:DGEX_DUAL_ROLE = 'HOST'
    $env:DGEX_QA_SLOT = 'host'
    $pH = Start-Process -FilePath (Join-Path $hostBin 'RaccoonGame-Win64-Shipping.exe') -ArgumentList "-windowed -ResX=960 -ResY=540 -WinX=10 -WinY=10 -nosound -UserDir=`"$hostUser`"" -WorkingDirectory $hostBin -PassThru

    $env:DGEX_DUAL_ROLE = 'CLIENT'
    $env:DGEX_QA_SLOT = 'client'
    $pC = Start-Process -FilePath (Join-Path $clientBin 'RaccoonGame-Win64-Shipping.exe') -ArgumentList "-windowed -ResX=960 -ResY=540 -WinX=980 -WinY=10 -nosound -UserDir=`"$clientUser`"" -WorkingDirectory $clientBin -PassThru

    foreach ($k in @('DGEX_DUAL_ROLE','DGEX_DUAL_AUTO','DGEX_DUAL_MAP','DGEX_DUAL_READY_FILE','DGEX_DUAL_ADDR','DGEX_QA_DIR','DGEX_QA_SLOT')) {
        Remove-Item "Env:$k" -ErrorAction SilentlyContinue
    }

    Write-Host "  [Boot] Waiting for Host & Client connection on $MapName..."
    $swBoot = [Diagnostics.Stopwatch]::StartNew()
    $bootOk = $false
    while ($swBoot.Elapsed.TotalSeconds -lt 55) {
        if ((Test-Path $readyFile) -and (Test-Path $ClientLog) -and (Select-String -Path $ClientLog -Pattern 'client_SetPosition' -Quiet -ErrorAction SilentlyContinue)) {
            $bootOk = $true; break
        }
        Start-Sleep -Milliseconds 350
    }
    if (-not $bootOk) { throw "DualTest boot timeout on $MapName" }
    Start-Sleep -Seconds 2

    # ======================== ROUND 1: HOST JOHN -> RELAY JOE ========================
    Write-Host "  [1A] Round 1 Host John: Load mission -> Pick Host -> John Takeover + HP=50/50 + DoorScale + SequentialCloset..."
    Send-Qa $QaDir 'host' 'EXEC dgex setmode normal'
    Start-Sleep -Milliseconds 350
    Send-Qa $QaDir 'host' 'SPAWN_RACCOONS'
    Start-Sleep -Seconds 3
    $fromH = (Get-ResLines $QaDir 'host').Length
    Send-Qa $QaDir 'host' 'V131_LOAD_MISSION'
    $null = Wait-QaPattern $QaDir 'host' 'V131_LOAD_MISSION' 8 $fromH
    Start-Sleep -Seconds 2
    Send-Qa $QaDir 'host' 'EXEC dgex menu'
    Start-Sleep -Milliseconds 400
    Send-Qa $QaDir 'host' 'EXEC dgex num 2'
    Start-Sleep -Milliseconds 400
    Send-Qa $QaDir 'host' 'EXEC dgex num 1'
    Start-Sleep -Seconds 4

    $st1A = Query-V131State $QaDir 'host'
    Send-Qa $QaDir 'host' 'EXEC dgex boss'
    Start-Sleep -Milliseconds 400
    Send-Qa $QaDir 'host' 'SHOT'
    Start-Sleep -Milliseconds 1300
    $hShotDir = Join-Path $MirrorRoot 'UserData\Host\Saved\Screenshots\Windows'
    $s1 = Get-ChildItem -Path $hShotDir -Filter '*.png' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($s1) { Copy-Item $s1.FullName (Join-Path $SuiteDir 'shot_v131_host_john_takeover.png') -Force; $hShotJohn = $true }

    $bossGuardCnt = Count-LogMatches $HostLog '\[BossGuard\]'
    $pass1A = ($bossGuardCnt -eq 0 -and $st1A -match 'inBoss=true' -and $st1A -match 'numP=1' `
        -and $st1A -match 'hideDoor=false/1' -and $st1A -match 'keyDoor=req=2/2' `
        -and $st1A -match 'closet=0(\.0)?/false' -and $st1A -match 'john=\[arr=true,inB=true,hp=50/50,.*par=BP_Raccoon_C\]' `
        -and $st1A -match 'joe=\[arr=false,inB=false')
    $results.Add([PSCustomObject]@{ Case = '1A_R1_HostJohn_HP50_Doors_Closet0'; Status = $(if ($pass1A) {'PASS'} else {'FAIL'}); Detail = "bossGuard=$bossGuardCnt state=[$st1A]" })
    Write-Host ("    -> {0}: bossGuard={1} {2}" -f $(if ($pass1A) {'PASS'} else {'FAIL'}), $bossGuardCnt, $st1A) -ForegroundColor $(if ($pass1A) {'Green'} else {'Red'})

    Write-Host "  [1B] Round 1 Host John: Anti-Dynamite + Damage 28 (<=50% Joe still in closet!) -> Kill John -> Auto Relay to Joe..."
    $fromH = (Get-ResLines $QaDir 'host').Length
    Send-Qa $QaDir 'host' 'V130_PLACE_DYNAMITE'
    $rDyn = Wait-QaPattern $QaDir 'host' 'V130_PLACE_DYNAMITE' 8 $fromH
    Start-Sleep -Milliseconds 300
    Send-Qa $QaDir 'host' 'EXEC dgex pickup'
    Start-Sleep -Milliseconds 600
    $dynBlockOk = ($rDyn -and $rDyn.Line -match 'ok=true' -and ((Count-LogMatches $HostLog '已阻止 Boss John 拾取炸药') -ge 1))

    $fromH = (Get-ResLines $QaDir 'host').Length
    Send-Qa $QaDir 'host' 'V131_DAMAGE_TARGET john 28'
    $null = Wait-QaPattern $QaDir 'host' 'V131_DAMAGE_TARGET' 8 $fromH
    Start-Sleep -Milliseconds 900
    $stMid = Query-V131State $QaDir 'host'

    $fromH = (Get-ResLines $QaDir 'host').Length
    Send-Qa $QaDir 'host' 'V131_DAMAGE_TARGET john 30'
    $null = Wait-QaPattern $QaDir 'host' 'V131_DAMAGE_TARGET' 8 $fromH
    Start-Sleep -Seconds 3

    $stJoe = Query-V131State $QaDir 'host'
    Send-Qa $QaDir 'host' 'SHOT'
    Start-Sleep -Milliseconds 1300
    $s2 = Get-ChildItem -Path $hShotDir -Filter '*.png' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($s2) { Copy-Item $s2.FullName (Join-Path $SuiteDir 'shot_v131_host_joe_relay.png') -Force; $hShotJoe = $true }

    $relayLogOk = (Count-LogMatches $HostLog '\[BossFight\].*接力切换完成') -ge 1
    $pass1B = ($dynBlockOk -and $stMid -match 'john=\[.*hp=22/50,p2=true' -and $stMid -match 'joe=\[arr=false,inB=false' `
        -and $relayLogOk -and $stJoe -match 'john=\[.*def=true,.*par=nil\]' `
        -and $stJoe -match 'joe=\[arr=true,inB=true,hp=45/45,.*rake=true,par=BP_Raccoon_C\]')
    $results.Add([PSCustomObject]@{ Case = '1B_R1_AntiDyn_SeqCloset_RelayJoe_HP45'; Status = $(if ($pass1B) {'PASS'} else {'FAIL'}); Detail = "dyn=$dynBlockOk relay=$relayLogOk mid=[$stMid] joe=[$stJoe]" })
    Write-Host ("    -> {0}: dyn=$dynBlockOk relay=$relayLogOk joe=[{1}]" -f $(if ($pass1B) {'PASS'} else {'FAIL'}), $stJoe) -ForegroundColor $(if ($pass1B) {'Green'} else {'Red'})

    Write-Host "  [1C] Round 1 Host Joe: Kill Joe -> Both Defeated Freeze + Rescue Jimothy -> EscapeOpen -> Win..."
    $fromH = (Get-ResLines $QaDir 'host').Length
    Send-Qa $QaDir 'host' 'V131_DAMAGE_TARGET joe 50'
    $null = Wait-QaPattern $QaDir 'host' 'V131_DAMAGE_TARGET' 8 $fromH
    Start-Sleep -Seconds 2

    $trapBefore = Count-LogMatches $HostLog '\[Tactical\]\[TrapPlaced\]'
    Send-Qa $QaDir 'host' 'EXEC dgex attack'
    Start-Sleep -Milliseconds 300
    Send-Qa $QaDir 'host' 'EXEC dgex trap'
    Start-Sleep -Milliseconds 400
    $noTrapAfterDef = ((Count-LogMatches $HostLog '\[Tactical\]\[TrapPlaced\]') -eq $trapBefore)

    $fromH = (Get-ResLines $QaDir 'host').Length
    Send-Qa $QaDir 'host' 'V131_COMPLETE_RESCUE'
    $null = Wait-QaPattern $QaDir 'host' 'V131_COMPLETE_RESCUE' 8 $fromH
    Start-Sleep -Milliseconds 900
    $stPreEsc = Query-V131State $QaDir 'host'

    $fromH = (Get-ResLines $QaDir 'host').Length
    Send-Qa $QaDir 'host' 'V130_ESCAPE_ENEMY'
    $null = Wait-QaPattern $QaDir 'host' 'V130_ESCAPE_ENEMY' 8 $fromH
    Start-Sleep -Seconds 2
    $st1CWin = Query-V131State $QaDir 'host'

    $pass1C = ($noTrapAfterDef -and $stPreEsc -match 'escOpen=true' -and $stPreEsc -match 'joe=\[.*def=true' -and $st1CWin -match 'won=true')
    $results.Add([PSCustomObject]@{ Case = '1C_R1_BothDefeated_Freeze_Rescue_Win'; Status = $(if ($pass1C) {'PASS'} else {'FAIL'}); Detail = "noTrap=$noTrapAfterDef preEsc=[$stPreEsc] win=[$st1CWin]" })
    Write-Host ("    -> {0}: noTrap=$noTrapAfterDef win=[{1}]" -f $(if ($pass1C) {'PASS'} else {'FAIL'}), $st1CWin) -ForegroundColor $(if ($pass1C) {'Green'} else {'Red'})

    # ======================== ROUND 2: CLIENT JOHN -> CLIENT JOE ========================
    Write-Host "  [2_R2] Round 2 Client Boss: RETRY_MISSION -> Client John -> Kill John -> Client Auto Relay to Joe + Shot..."
    Send-Qa $QaDir 'host' 'EXEC dgex setmode normal'
    Start-Sleep -Milliseconds 300
    Send-Qa $QaDir 'host' 'RETRY_MISSION'
    Start-Sleep -Seconds 6

    $takeoverBefore = Count-LogMatches $HostLog '已将 .* 接管为灭杀员'
    $cRelayBefore = Count-LogMatches $ClientLog '\[BossFight\]\[Client\] 检测到 Boss 接力切换|客机伴随模式已激活: exterm=BP_Exterminator_Joe_C'
    Send-Qa $QaDir 'host' 'SPAWN_RACCOONS'
    Start-Sleep -Seconds 3
    $fromH = (Get-ResLines $QaDir 'host').Length
    Send-Qa $QaDir 'host' 'V131_LOAD_MISSION'
    $null = Wait-QaPattern $QaDir 'host' 'V131_LOAD_MISSION' 8 $fromH
    Start-Sleep -Seconds 2
    Send-Qa $QaDir 'host' 'EXEC dgex menu'
    Start-Sleep -Milliseconds 400
    Send-Qa $QaDir 'host' 'EXEC dgex num 2'
    Start-Sleep -Milliseconds 400
    Send-Qa $QaDir 'host' 'EXEC dgex num 2'
    Start-Sleep -Seconds 4

    $stR2John = Query-V131State $QaDir 'host'
    $fromH = (Get-ResLines $QaDir 'host').Length
    Send-Qa $QaDir 'host' 'V131_DAMAGE_TARGET john 55'
    $null = Wait-QaPattern $QaDir 'host' 'V131_DAMAGE_TARGET' 8 $fromH
    Start-Sleep -Seconds 3

    $stR2Joe = Query-V131State $QaDir 'host'
    Send-Qa $QaDir 'client' 'SHOT'
    Start-Sleep -Milliseconds 1300
    $cShotDir = Join-Path $MirrorRoot 'UserData\Client\Saved\Screenshots\Windows'
    $sc = Get-ChildItem -Path $cShotDir -Filter '*.png' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($sc) { Copy-Item $sc.FullName (Join-Path $SuiteDir 'shot_v131_client_joe_relay.png') -Force; $cShotJoe = $true }

    $fromH = (Get-ResLines $QaDir 'host').Length
    Send-Qa $QaDir 'host' 'V131_DAMAGE_TARGET joe 50'
    $null = Wait-QaPattern $QaDir 'host' 'V131_DAMAGE_TARGET' 8 $fromH
    Start-Sleep -Seconds 2

    $cSendAtDef = Count-LogMatches $ClientLog '\[ClientSkill\] 发送'
    Send-Qa $QaDir 'client' 'EXEC dgex attack'
    Start-Sleep -Milliseconds 300
    Send-Qa $QaDir 'client' 'EXEC dgex trap'
    Start-Sleep -Milliseconds 400
    $cSendAfterDef = Count-LogMatches $ClientLog '\[ClientSkill\] 发送'

    $fromH = (Get-ResLines $QaDir 'host').Length
    Send-Qa $QaDir 'host' 'V131_COMPLETE_RESCUE'
    $null = Wait-QaPattern $QaDir 'host' 'V131_COMPLETE_RESCUE' 8 $fromH
    Start-Sleep -Milliseconds 900
    $fromH = (Get-ResLines $QaDir 'host').Length
    Send-Qa $QaDir 'host' 'V130_ESCAPE_ENEMY'
    $null = Wait-QaPattern $QaDir 'host' 'V130_ESCAPE_ENEMY' 8 $fromH
    Start-Sleep -Seconds 2
    $stR2Win = Query-V131State $QaDir 'host'

    $tkDeltaR2 = (Count-LogMatches $HostLog '已将 .* 接管为灭杀员') - $takeoverBefore
    $cRelayDelta = (Count-LogMatches $ClientLog '\[BossFight\]\[Client\] 检测到 Boss 接力切换|客机伴随模式已激活: exterm=BP_Exterminator_Joe_C') - $cRelayBefore
    $cBlkDef = ($cSendAfterDef -eq $cSendAtDef)
    $pass2 = ($tkDeltaR2 -ge 2 -and $cRelayDelta -ge 1 -and $stR2John -match 'john=\[.*hp=50/50' `
        -and $stR2Joe -match 'joe=\[arr=true,inB=true,hp=45/45,.*rake=true,par=BP_Raccoon_C\]' `
        -and $cBlkDef -and $stR2Win -match 'won=true')
    $results.Add([PSCustomObject]@{ Case = '2_R2_ClientRelay_JohnToJoe_Defeat_Win'; Status = $(if ($pass2) {'PASS'} else {'FAIL'}); Detail = "tkDelta=$tkDeltaR2 cRelay=$cRelayDelta cBlk=$cBlkDef r2John=[$stR2John] r2Joe=[$stR2Joe] win=[$stR2Win]" })
    Write-Host ("    -> {0}: tkDelta=$tkDeltaR2 cRelay=$cRelayDelta cBlk=$cBlkDef win=[{1}]" -f $(if ($pass2) {'PASS'} else {'FAIL'}), $stR2Win) -ForegroundColor $(if ($pass2) {'Green'} else {'Red'})

    # ======================== ROUND 3: HOST STABILITY + RELAY + TRAP ========================
    Write-Host "  [3_R3] Round 3 Host Stability: RETRY_MISSION -> John HP=50 -> Relay Joe HP=45 + Alive Trap..."
    Send-Qa $QaDir 'host' 'EXEC dgex setmode normal'
    Start-Sleep -Milliseconds 300
    Send-Qa $QaDir 'host' 'RETRY_MISSION'
    Start-Sleep -Seconds 6

    $tkBefore3 = Count-LogMatches $HostLog '已将 .* 接管为灭杀员'
    Send-Qa $QaDir 'host' 'SPAWN_RACCOONS'
    Start-Sleep -Seconds 3
    $fromH = (Get-ResLines $QaDir 'host').Length
    Send-Qa $QaDir 'host' 'V131_LOAD_MISSION'
    $null = Wait-QaPattern $QaDir 'host' 'V131_LOAD_MISSION' 8 $fromH
    Start-Sleep -Seconds 2
    Send-Qa $QaDir 'host' 'EXEC dgex menu'
    Start-Sleep -Milliseconds 400
    Send-Qa $QaDir 'host' 'EXEC dgex num 2'
    Start-Sleep -Milliseconds 400
    Send-Qa $QaDir 'host' 'EXEC dgex num 1'
    Start-Sleep -Seconds 4

    $fromH = (Get-ResLines $QaDir 'host').Length
    Send-Qa $QaDir 'host' 'V131_DAMAGE_TARGET john 55'
    $null = Wait-QaPattern $QaDir 'host' 'V131_DAMAGE_TARGET' 8 $fromH
    Start-Sleep -Seconds 3

    $stR3Joe = Query-V131State $QaDir 'host'
    $trapBeforeR3 = Count-LogMatches $HostLog '\[Tactical\]\[TrapPlaced\]'
    Send-Qa $QaDir 'host' 'EXEC dgex trap'
    Start-Sleep -Milliseconds 900
    $trapDeltaR3 = (Count-LogMatches $HostLog '\[Tactical\]\[TrapPlaced\]') - $trapBeforeR3
    $tkDeltaR3 = (Count-LogMatches $HostLog '已将 .* 接管为灭杀员') - $tkBefore3
    $pass3 = ($tkDeltaR3 -ge 2 -and $stR3Joe -match 'joe=\[arr=true,inB=true,hp=45/45,.*par=BP_Raccoon_C\]' -and $trapDeltaR3 -ge 1)
    $results.Add([PSCustomObject]@{ Case = '3_R3_HostCycle_RelayJoe_And_Trap'; Status = $(if ($pass3) {'PASS'} else {'FAIL'}); Detail = "tkDelta=$tkDeltaR3 trapR3=$trapDeltaR3 r3Joe=[$stR3Joe]" })
    Write-Host ("    -> {0}: tkDelta=$tkDeltaR3 trapR3=$trapDeltaR3" -f $(if ($pass3) {'PASS'} else {'FAIL'})) -ForegroundColor $(if ($pass3) {'Green'} else {'Red'})

} finally {
    Stop-DualMirrorsOnly
    if (Test-Path $HostLog)   { Copy-Item $HostLog   (Join-Path $SuiteDir 'Probe_Host_UE4SS.log')   -Force -ErrorAction SilentlyContinue }
    if (Test-Path $ClientLog) { Copy-Item $ClientLog (Join-Path $SuiteDir 'Probe_Client_UE4SS.log') -Force -ErrorAction SilentlyContinue }
    Clean-DualAutoQA
}

$dmpAfter = @(Get-ChildItem -Path $MirrorRoot -Recurse -Filter '*.dmp' -ErrorAction SilentlyContinue).Count
$hErr = Count-LuaErrors (Join-Path $SuiteDir 'Probe_Host_UE4SS.log')
$cErr = Count-LuaErrors (Join-Path $SuiteDir 'Probe_Client_UE4SS.log')
$verOk = (Count-LogMatches (Join-Path $SuiteDir 'Probe_Host_UE4SS.log') "\[VersionCheck\].*proto=$Proto") -ge 1
$healthPass = ($hErr -eq 0 -and $cErr -eq 0 -and ($dmpAfter - $dmpBefore) -eq 0 -and $verOk -and $hShotJohn -and $hShotJoe -and $cShotJoe)
$results.Add([PSCustomObject]@{ Case = '4_ProbeHealth_Version_Shots'; Status = $(if ($healthPass) {'PASS'} else {'FAIL'}); Detail = "HostLuaErr=$hErr ClientLuaErr=$cErr DMP=$($dmpAfter - $dmpBefore) verOk=$verOk shots=$hShotJohn/$hShotJoe/$cShotJoe" })
Write-Host ("  [4] {0}: HostLuaErr={1} ClientLuaErr={2} DMP={3} verOk={4} shots={5}/{6}/{7}" -f $(if ($healthPass) {'PASS'} else {'FAIL'}), $hErr, $cErr, ($dmpAfter - $dmpBefore), $verOk, $hShotJohn, $hShotJoe, $cShotJoe) -ForegroundColor $(if ($healthPass) {'Green'} else {'Red'})

# Phase 2: -NoGameSync Golden Smoke Regression
Write-Host "`n[Phase 2] Running ${SmokeRepeat}x -NoGameSync Golden Smoke..." -ForegroundColor Yellow
for ($r = 1; $r -le $SmokeRepeat; $r++) {
    $lbl = "${RunLabel}_g${r}"
    Write-Host "  ---- Golden Smoke $r/$SmokeRepeat ($lbl) ----" -ForegroundColor Cyan
    $smokeExit = 1
    try {
        $global:LASTEXITCODE = 0
        & $GoldenPs1 -NoGameSync -RunLabel $lbl
        $smokeExit = if ($null -eq $LASTEXITCODE) { 0 } else { [int]$LASTEXITCODE }
    } catch {
        Write-Host "  [ERR] Golden smoke $r threw: $_" -ForegroundColor Red
        $smokeExit = 1
    }
    $results.Add([PSCustomObject]@{ Case = "5_${r}_GoldenSmoke"; Status = $(if ($smokeExit -eq 0) {'PASS'} else {'FAIL'}); Detail = "exit=$smokeExit label=$lbl" })
}

# Final Steam Dir Untouched Check
$steamAfter = Get-SteamSnapshot
$steamOk = ($steamBefore -eq $steamAfter)
$results.Add([PSCustomObject]@{ Case = '9Z_SteamDirUntouched'; Status = $(if ($steamOk) {'PASS'} else {'FAIL'}); Detail = $(if ($steamOk) {'Steam snapshot identical before/after'} else {"CHANGED! before=$steamBefore after=$steamAfter"}) })

$allPass = (@($results | Where-Object { $_.Status -ne 'PASS' }).Count -eq 0)

$repPath = Join-Path $SuiteDir 'REPORT.md'
$rep = New-Object System.Collections.Generic.List[string]
[void]$rep.Add("# DGExterminatorPlay v$Version (proto=$Proto) T07b Dual-Boss Map_Hideout_1B Verification Report")
[void]$rep.Add("")
[void]$rep.Add("- Timestamp: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')")
[void]$rep.Add("- Overall: **$(if ($allPass) {'PASS'} else {'FAIL'})**")
[void]$rep.Add("")
[void]$rep.Add("| Case | Status | Detail |")
[void]$rep.Add("| --- | :---: | --- |")
foreach ($row in $results) {
    [void]$rep.Add("| $($row.Case) | **$($row.Status)** | $($row.Detail) |")
}
[System.IO.File]::WriteAllLines($repPath, $rep.ToArray(), $Utf8NoBom)

Write-Host "`n================================================================" -ForegroundColor $(if ($allPass) {'Green'} else {'Red'})
Write-Host "  T07b v$Version VERIFICATION FINISHED: Overall=$(if ($allPass) {'PASS'} else {'FAIL'})" -ForegroundColor $(if ($allPass) {'Green'} else {'Red'})
Write-Host "  Report: $repPath" -ForegroundColor Cyan
Write-Host "================================================================" -ForegroundColor $(if ($allPass) {'Green'} else {'Red'})

if (-not $allPass) { exit 1 }
exit 0
