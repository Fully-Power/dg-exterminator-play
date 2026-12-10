param(
    [int]$Rounds = 3
)
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
$ErrorActionPreference = 'Stop'

$Ws         = 'C:\Users\Administrator\Documents\deepseek-harness\default-workspace\DGExterminatorPlay'
$TestsDir   = Join-Path $Ws 'tests'
$QaSrc      = Join-Path $TestsDir 'DualAutoQA\Scripts\main.lua'
$GuardPs1   = Join-Path $TestsDir 'autopilot\autopilot_guard.ps1'
$MirrorRoot = 'F:\DumpsterGangTools\DualTest'
$SteamDir   = 'F:\Program Files (x86)\Steam\steamapps\common\Dumpster Gang'
$ReportRoot = Join-Path $TestsDir ('v136_live_bugs_' + (Get-Date -Format 'yyyyMMdd_HHmmss'))
$Utf8NoBom  = New-Object System.Text.UTF8Encoding($false)
New-Item -ItemType Directory -Path $ReportRoot -Force | Out-Null

foreach ($p in (Get-Process -Name 'RaccoonGame-Win64-Shipping' -ErrorAction SilentlyContinue)) {
    $pp = $null; try { $pp = $p.Path } catch {}
    if ($pp -and $pp.StartsWith($SteamDir, [System.StringComparison]::OrdinalIgnoreCase)) { throw 'Real Steam game running!' }
}

function Stop-Mirrors {
    foreach ($p in (Get-Process -Name 'RaccoonGame-Win64-Shipping' -ErrorAction SilentlyContinue)) {
        $pp = $null; try { $pp = $p.Path } catch {}
        if ($pp -and $pp.StartsWith($MirrorRoot, [System.StringComparison]::OrdinalIgnoreCase)) { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue }
    }
    Start-Sleep -Milliseconds 700
}

function Send-Qa([string]$QaDir, [string]$Slot, [string]$Cmd) {
    $tmp = Join-Path $QaDir ("cmd_{0}_{1}.tmp" -f $Slot, ([Guid]::NewGuid().ToString('N').Substring(0,6)))
    $dst = Join-Path $QaDir ("cmd_{0}.txt" -f $Slot)
    [System.IO.File]::WriteAllText($tmp, ($Cmd + "`n"), $Utf8NoBom)
    if (Test-Path $dst) { Remove-Item $dst -Force -ErrorAction SilentlyContinue }
    [System.IO.File]::Move($tmp, $dst)
}

function Get-ResLines([string]$QaDir, [string]$Slot) {
    $f = Join-Path $QaDir ("res_{0}.txt" -f $Slot)
    if (-not (Test-Path $f)) { return ,@() }
    for ($try = 0; $try -lt 4; $try++) {
        try {
            $fs = [System.IO.File]::Open($f, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
            try {
                $sr = New-Object System.IO.StreamReader($fs, [System.Text.Encoding]::UTF8)
                $list = New-Object System.Collections.Generic.List[string]
                while (-not $sr.EndOfStream) { $list.Add($sr.ReadLine()) }
                return ,($list.ToArray())
            } finally { $fs.Dispose() }
        } catch {
            Start-Sleep -Milliseconds 40
        }
    }
    return ,@()
}

function Wait-Qa([string]$QaDir, [string]$Slot, [string]$Pat, [int]$Sec = 15, [int]$From = 0) {
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while ($sw.Elapsed.TotalSeconds -lt $Sec) {
        $ls = Get-ResLines $QaDir $Slot
        for ($i = $From; $i -lt $ls.Length; $i++) {
            if ($ls[$i] -match $Pat) { return $ls[$i] }
        }
        Start-Sleep -Milliseconds 120
    }
    return "TIMEOUT($Pat)"
}

& $GuardPs1 -Action sync-dualtest

$roundResults = @()
$allPass = $true

for ($round = 1; $round -le $Rounds; $round++) {
    Write-Host "`n================ ROUND $round / $Rounds ================" -ForegroundColor Cyan
    Stop-Mirrors

    $OutDir = Join-Path $ReportRoot ("round_{0}" -f $round)
    $qaDir  = Join-Path $OutDir 'ipc'
    New-Item -ItemType Directory -Path $qaDir -Force | Out-Null

    foreach ($role in @('Host','Client')) {
        $modsDir = Join-Path $MirrorRoot "$role\RaccoonGame\Binaries\Win64\ue4ss\Mods"
        $qaDirR  = Join-Path $modsDir 'DualAutoQA\Scripts'
        New-Item -ItemType Directory -Path $qaDirR -Force | Out-Null
        Copy-Item $QaSrc (Join-Path $qaDirR 'main.lua') -Force
        Set-Content -Path (Join-Path $modsDir 'DualAutoQA\enabled.txt') -Value '' -Encoding ASCII
        Set-Content -Path (Join-Path $modsDir 'mods.txt') -Value "DGExterminatorPlay : 1`r`nDualAutoQA : 1`r`n" -Encoding ASCII
        Remove-Item (Join-Path $MirrorRoot "$role\RaccoonGame\Binaries\Win64\ue4ss\UE4SS.log") -Force -ErrorAction SilentlyContinue
    }

    $readyFile  = Join-Path $MirrorRoot 'host_ready.txt'
    Remove-Item $readyFile -Force -ErrorAction SilentlyContinue
    $hostBin    = Join-Path $MirrorRoot 'Host\RaccoonGame\Binaries\Win64'
    $clientBin  = Join-Path $MirrorRoot 'Client\RaccoonGame\Binaries\Win64'
    $hostUser   = Join-Path $MirrorRoot 'UserData\Host'
    $clientUser = Join-Path $MirrorRoot 'UserData\Client'
    $HostLog    = Join-Path $MirrorRoot 'Host\RaccoonGame\Binaries\Win64\ue4ss\UE4SS.log'
    $ClientLog  = Join-Path $MirrorRoot 'Client\RaccoonGame\Binaries\Win64\ue4ss\UE4SS.log'

    $checks = [ordered]@{
        Round           = $round
        BootSchool02    = $false
        Bug1_CapSync    = $false
        Bug1_WalkFree   = $false
        Bug2_Close35m   = $false
        Bug2_Locked6m   = $false
        Bug2_Free12m    = $false
        Bug3_StrafeCent = $false
        Bug3_PoisonHeal = $false
        Bug3_InputBlock = $false
        ZeroLuaErrors   = $false
        Proto112Match   = $false
    }

    try {
        $env:SteamAppId = '2870790'
        $env:SteamGameId = '2870790'
        $env:DGEX_DUAL_AUTO = '1'
        $env:DGEX_DUAL_MAP = 'Map_School_02'
        $env:DGEX_DUAL_READY_FILE = $readyFile
        $env:DGEX_DUAL_ADDR = '127.0.0.1:7777'
        $env:DGEX_QA_DIR = $qaDir

        $env:DGEX_DUAL_ROLE = 'HOST'
        $env:DGEX_QA_SLOT = 'host'
        Start-Process -FilePath (Join-Path $hostBin 'RaccoonGame-Win64-Shipping.exe') -ArgumentList "-windowed -ResX=960 -ResY=540 -WinX=10 -WinY=10 -nosound -UserDir=`"$hostUser`"" -WorkingDirectory $hostBin | Out-Null

        $env:DGEX_DUAL_ROLE = 'CLIENT'
        $env:DGEX_QA_SLOT = 'client'
        Start-Process -FilePath (Join-Path $clientBin 'RaccoonGame-Win64-Shipping.exe') -ArgumentList "-windowed -ResX=960 -ResY=540 -WinX=980 -WinY=10 -nosound -UserDir=`"$clientUser`"" -WorkingDirectory $clientBin | Out-Null

        foreach ($k in @('DGEX_DUAL_ROLE','DGEX_DUAL_AUTO','DGEX_DUAL_MAP','DGEX_DUAL_READY_FILE','DGEX_DUAL_ADDR','DGEX_QA_DIR','DGEX_QA_SLOT')) {
            Remove-Item "Env:$k" -ErrorAction SilentlyContinue
        }

        $sw = [Diagnostics.Stopwatch]::StartNew()
        while ($sw.Elapsed.TotalSeconds -lt 75) {
            if ((Test-Path $readyFile) -and (Test-Path $ClientLog) -and (Select-String -Path $ClientLog -Pattern 'client_SetPosition|已连接到' -Quiet -ErrorAction SilentlyContinue)) {
                Send-Qa $qaDir 'host' 'STATUS'; Send-Qa $qaDir 'client' 'STATUS'
                Start-Sleep -Milliseconds 1200
                $hl = (Get-ResLines $qaDir 'host') | Select-Object -Last 1
                $cl = (Get-ResLines $qaDir 'client') | Select-Object -Last 1
                if ($hl -match 'Map_School_02' -and $cl -match 'Map_School_02') {
                    $checks.BootSchool02 = $true; break
                }
            }
            Start-Sleep -Milliseconds 500
        }
        if (-not $checks.BootSchool02) { throw "Round $round Map_School_02 boot timeout" }
        Write-Host "[R$round] Both in Map_School_02" -ForegroundColor Green

        # Real PreWait -> Van Arrival -> Client Takeover on Map_School_02
        $fH = (Get-ResLines $qaDir 'host').Length
        Send-Qa $qaDir 'host' 'SPAWN_RACCOONS'
        Write-Host ("  SPAWN: " + (Wait-Qa $qaDir 'host' 'SPAWN_RACCOONS=' 10 $fH))
        Start-Sleep -Milliseconds 1500
        Send-Qa $qaDir 'host' 'EXEC dgex menu'
        Start-Sleep -Milliseconds 300
        Send-Qa $qaDir 'host' 'EXEC dgex num 2'
        Start-Sleep -Milliseconds 300
        Send-Qa $qaDir 'host' 'EXEC dgex num 2'
        Start-Sleep -Milliseconds 1000
        $fH = (Get-ResLines $qaDir 'host').Length
        Send-Qa $qaDir 'host' 'M4_FORCE_VAN_ARRIVAL'
        Write-Host ("  VAN:   " + (Wait-Qa $qaDir 'host' 'M4_VAN_ARRIVAL' 10 $fH))

        $sw2 = [Diagnostics.Stopwatch]::StartNew()
        $capSynced = $false
        while ($sw2.Elapsed.TotalSeconds -lt 45) {
            if ((Test-Path $ClientLog) -and (Select-String -Path $ClientLog -Pattern '\[ClientCapSync\]' -Quiet)) {
                $capSynced = $true; break
            }
            Start-Sleep -Milliseconds 400
        }
        Start-Sleep -Milliseconds 1800

        # Check Bug 1: natural standing height & free movement right at arrival spot
        $fC = (Get-ResLines $qaDir 'client').Length
        Send-Qa $qaDir 'client' 'V136_DIAG_STATE SCHOOL02_NATURAL'
        $diagNat = Wait-Qa $qaDir 'client' 'V136_DIAG\[SCHOOL02_NATURAL\]' 10 $fC
        Write-Host "  NAT_DIAG: $diagNat"

        $myZNat = 0.0; $capHNat = 0.0; $lagNat = '?'
        if ($diagNat -match 'my=\([^,]+,[^,]+,(-?\d+\.?\d*)\).*cap=\([^,]+,(\d+\.?\d*)\).*lag=(\w+)\(') {
            $myZNat = [double]$Matches[1]
            $capHNat = [double]$Matches[2]
            $lagNat = $Matches[3]
        }
        $checks.Bug1_CapSync = ($capSynced -and $capHNat -ge 125.0 -and $myZNat -ge 228.0 -and $myZNat -le 260.0)

        if ($round -eq 1) {
            Send-Qa $qaDir 'client' 'V134_SHOT_UI'
            Start-Sleep -Milliseconds 1100
        }

        # Natural movement check right at Map_School_02 arrival spot (MOVESAMPLE auto-turns around van/fence obstacles)
        $fC = (Get-ResLines $qaDir 'client').Length
        Send-Qa $qaDir 'client' 'MOVE_SAMPLE'
        $msLine = Wait-Qa $qaDir 'client' 'MOVESAMPLE ' 12 $fC
        Write-Host "  WALK_NAT_MS: $msLine"
        $natTotalDist = 0.0
        if ($msLine -match 'totalDist=(\d+\.?\d*)') { $natTotalDist = [double]$Matches[1] }
        $checks.Bug1_WalkFree = ($natTotalDist -ge 140.0)

        # Move to open school courtyard for unobstructed Bug 3 strafe & Bug 2 throw verification
        $fC = (Get-ResLines $qaDir 'client').Length
        Send-Qa $qaDir 'client' 'TELEPORT_LOCAL 2250 1933 255'
        $null = Wait-Qa $qaDir 'client' 'TELEPORT_LOCAL' 8 $fC
        Start-Sleep -Milliseconds 500

        # Bug 3A: Strafe F/L/R lateral offset check (must stay centered: maxAbsLat <= 6.0 cm)
        $maxLatAll = 0.0
        foreach ($d in @('F','L','R')) {
            $fC = (Get-ResLines $qaDir 'client').Length
            Send-Qa $qaDir 'client' "V136_TEST_WALK $d 750"
            $wLine = Wait-Qa $qaDir 'client' "V136_WALK\[$d\]" 10 $fC
            Write-Host "  WALK_OPEN_${d}: $wLine"
            if ($wLine -match 'maxAbsLat=(\d+\.?\d*)') {
                $v = [double]$Matches[1]
                if ($v -gt $maxLatAll) { $maxLatAll = $v }
            }
            Start-Sleep -Milliseconds 250
        }
        $checks.Bug3_StrafeCent = ($lagNat -eq 'false' -and $maxLatAll -le 6.0)

        # Bug 3B: Poison camera & verify 16ms guard self-heals immediately
        $fC = (Get-ResLines $qaDir 'client').Length
        Send-Qa $qaDir 'client' 'V136_POISON_CAM'
        $null = Wait-Qa $qaDir 'client' 'V136_POISON_CAM' 8 $fC
        Start-Sleep -Milliseconds 250
        $fC = (Get-ResLines $qaDir 'client').Length
        Send-Qa $qaDir 'client' 'V136_DIAG_STATE AFTER_POISON'
        $diagHeal = Wait-Qa $qaDir 'client' 'V136_DIAG\[AFTER_POISON\]' 8 $fC
        Write-Host "  HEAL_DIAG: $diagHeal"
        $checks.Bug3_PoisonHeal = (
            $diagHeal -match 'ori=true' -and
            $diagHeal -match 'armRel=\(0\.0,0\.0,0\.0\)' -and
            $diagHeal -match 'armSock=\(0\.0,0\.0,60\.0\)' -and
            $diagHeal -match 'lag=false\('
        )

        # Bug 3C: Client calls stopAll (U / dgex stop) -> InputBlock must remain active!
        Send-Qa $qaDir 'client' 'EXEC dgex stop'
        Start-Sleep -Milliseconds 300
        $fC = (Get-ResLines $qaDir 'client').Length
        Send-Qa $qaDir 'client' 'V136_CHECK_INPUTBLOCK'
        $ibLine = Wait-Qa $qaDir 'client' 'V136_INPUTBLOCK' 8 $fC
        Write-Host "  INPUTBLOCK_AFTER_STOP: $ibLine"
        $checks.Bug3_InputBlock = ($ibLine -match 'readOk=true.*lmbMappings=0.*blocked=true')

        # Bug 2: Ballistic throw at 350cm (close), 600cm (locked cone), and 1200cm (free throw > throwRange 1050)
        foreach ($dist in @(350, 600, 1200)) {
            $fH = (Get-ResLines $qaDir 'host').Length
            Send-Qa $qaDir 'host' "V136_STAGE_THROW $dist"
            $stLine = Wait-Qa $qaDir 'host' 'V136_THROW_STAGED' 10 $fH
            Write-Host "  THROW_STAGE_${dist}: $stLine"
            if ($stLine -match 'aimYaw=(-?\d+\.?\d*) aimPitch=(-?\d+\.?\d*)') {
                $ay = $Matches[1]; $ap = $Matches[2]
                $fC = (Get-ResLines $qaDir 'client').Length
                Send-Qa $qaDir 'client' "V136_AIM_LOCAL $ay $ap"
                $null = Wait-Qa $qaDir 'client' 'V136_AIM_LOCAL' 8 $fC
                Start-Sleep -Milliseconds 250
            }
            $fHT = (Get-ResLines $qaDir 'host').Length
            Send-Qa $qaDir 'host' 'V136_TRACK_THROW'
            Start-Sleep -Milliseconds 120
            Send-Qa $qaDir 'client' 'EXEC dgex throw'
            Write-Host ("  THROW_TRACK_${dist}: " + (Wait-Qa $qaDir 'host' 'V136_TRACK ' 10 $fHT))
            $fH = (Get-ResLines $qaDir 'host').Length
            Send-Qa $qaDir 'host' 'V136_CHECK_ENEMY_HIT'
            $hitLine = Wait-Qa $qaDir 'host' 'V136_ENEMY_HIT' 8 $fH
            Write-Host "  THROW_HIT_${dist}: $hitLine"
            if ($dist -eq 350)  { $checks.Bug2_Close35m = ($hitLine -match 'rag=true') }
            if ($dist -eq 600)  { $checks.Bug2_Locked6m = ($hitLine -match 'rag=true') }
            if ($dist -eq 1200) { $checks.Bug2_Free12m  = ($hitLine -match 'rag=true') }
            Start-Sleep -Milliseconds 900
        }

        Copy-Item $HostLog   (Join-Path $OutDir 'Host_UE4SS.log') -Force -ErrorAction SilentlyContinue
        Copy-Item $ClientLog (Join-Path $OutDir 'Client_UE4SS.log') -Force -ErrorAction SilentlyContinue
        $cShots = Get-ChildItem -Path $clientUser -Recurse -Filter '*.png' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
        foreach ($s in $cShots) { Copy-Item $s.FullName (Join-Path $OutDir ("client_shot_" + $s.Name)) -Force }

        $hErr = (Select-String -Path (Join-Path $OutDir 'Host_UE4SS.log') -Pattern 'Lua error|执行异常|attempt to ' -ErrorAction SilentlyContinue).Count
        $cErr = (Select-String -Path (Join-Path $OutDir 'Client_UE4SS.log') -Pattern 'Lua error|执行异常|attempt to ' -ErrorAction SilentlyContinue).Count
        $checks.ZeroLuaErrors = (($hErr + $cErr) -eq 0)

        $pMatch = Select-String -Path (Join-Path $OutDir 'Host_UE4SS.log') -Pattern '\[VersionCheck\] 客机 \[.*\] 版本一致 \(proto=112\)' -Quiet -ErrorAction SilentlyContinue
        $checks.Proto112Match = ($pMatch -eq $true)

        Write-Host "  [R$round] Key Client CapSync/InputBlock:" -ForegroundColor Yellow
        Select-String -Path (Join-Path $OutDir 'Client_UE4SS.log') -Pattern 'ClientCapSync|ClientCapDiag|InputBlock|hostLiftWarp' | ForEach-Object { Write-Host "    $($_.Line)" }
        Write-Host "  [R$round] Key Host Handshake/Throw:" -ForegroundColor Yellow
        Select-String -Path (Join-Path $OutDir 'Host_UE4SS.log') -Pattern 'VersionCheck|RPC 握手|TRACE Y' | ForEach-Object { Write-Host "    $($_.Line)" }
    } catch {
        Write-Host "  [R$round] EXCEPTION: $($_.Exception.Message)" -ForegroundColor Red
        Copy-Item $HostLog   (Join-Path $OutDir 'Host_UE4SS.log') -Force -ErrorAction SilentlyContinue
        Copy-Item $ClientLog (Join-Path $OutDir 'Client_UE4SS.log') -Force -ErrorAction SilentlyContinue
    } finally {
        Stop-Mirrors
        foreach ($role in @('Host','Client')) {
            $modsDir = Join-Path $MirrorRoot "$role\RaccoonGame\Binaries\Win64\ue4ss\Mods"
            $qaDirR  = Join-Path $modsDir 'DualAutoQA'
            if (Test-Path $qaDirR) { Remove-Item $qaDirR -Recurse -Force -ErrorAction SilentlyContinue }
            Set-Content -Path (Join-Path $modsDir 'mods.txt') -Value "DGExterminatorPlay : 1`r`n" -Encoding ASCII
        }
    }

    $roundOk = $true
    foreach ($k in $checks.Keys) {
        if ($k -ne 'Round' -and -not $checks[$k]) { $roundOk = $false }
    }
    if (-not $roundOk) { $allPass = $false }
    $roundResults += [PSCustomObject]$checks
    $rLabel = if ($roundOk) { 'PASS' } else { 'FAIL' }
    $rColor = if ($roundOk) { 'Green' } else { 'Red' }
    Write-Host ("  ROUND $round SUMMARY: $rLabel") -ForegroundColor $rColor
}

Write-Host "`n================ FINAL SUMMARY ($ReportRoot) ================" -ForegroundColor Cyan
$roundResults | Format-Table -AutoSize
$summaryPath = Join-Path $ReportRoot 'summary.txt'
($roundResults | Format-Table -AutoSize | Out-String) | Set-Content -Path $summaryPath -Encoding UTF8
Write-Host "REPORT_ROOT=$ReportRoot"
if (-not $allPass) { exit 1 }
exit 0
