param(
    [switch]$SkipLive,
    [switch]$Extended,
    [switch]$NoGameSync,
    [ValidateSet('0ms','120ms')][string]$NetProfile = '0ms',
    [string]$RunLabel = 'golden_smoke'
)

Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
$ErrorActionPreference = 'Stop'

$TestsDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$Ws       = Split-Path -Parent $TestsDir
$WsRoot   = Split-Path -Parent $Ws
$SrcDir   = Join-Path $Ws 'Scripts'
$SteamModDir = 'F:\Program Files (x86)\Steam\steamapps\common\Dumpster Gang\RaccoonGame\Binaries\Win64\ue4ss\Mods\DGExterminatorPlay'
$MirrorRoot  = 'F:\DumpsterGangTools\DualTest'

function Get-SteamModSnapshot {
    if (-not (Test-Path $SteamModDir)) { return 'MISSING' }
    $items = Get-ChildItem -Path $SteamModDir -Recurse -File -ErrorAction SilentlyContinue | Sort-Object FullName
    $parts = @()
    foreach ($it in $items) {
        $rel = $it.FullName.Substring($SteamModDir.Length).TrimStart('\')
        $parts += ("{0}|{1}|{2}" -f $rel, $it.Length, $it.LastWriteTimeUtc.Ticks)
    }
    $cfgP = Join-Path $SteamModDir 'Scripts\config.lua'
    $cfgH = if (Test-Path $cfgP) { (Get-FileHash -Path $cfgP -Algorithm SHA256).Hash } else { 'NONE' }
    return ("COUNT={0};CFG={1};{2}" -f $items.Count, $cfgH, ($parts -join ';'))
}

$steamSnapBefore = if ($NoGameSync) { Get-SteamModSnapshot } else { $null }

# Parse version & protocolVersion from Scripts/config.lua
$cfgText = [System.IO.File]::ReadAllText((Join-Path $SrcDir 'config.lua'), [System.Text.Encoding]::UTF8)
$Version = if ($cfgText -match 'version\s*=\s*"([^"]+)"') { $Matches[1] } else { 'unknown' }
$Proto   = if ($cfgText -match 'protocolVersion\s*=\s*(\d+)') { [int]$Matches[1] } else { 0 }

$ts      = Get-Date -Format 'yyyyMMdd_HHmmss'
$OutDir  = Join-Path $TestsDir ("evidence\v{0}\{1}_{2}" -f $Version, $RunLabel, $ts)
New-Item -ItemType Directory -Path $OutDir -Force | Out-Null

$results = New-Object System.Collections.Generic.List[object]
function Add-Result {
    param([string]$Step, [bool]$Passed, [string]$Detail)
    $results.Add([PSCustomObject]@{ Step = $Step; Status = $(if ($Passed) { 'PASS' } else { 'FAIL' }); Detail = $Detail })
    $color = if ($Passed) { 'Green' } else { 'Red' }
    Write-Host ("  [{0}] {1,-28} : {2}" -f $(if ($Passed) { 'PASS' } else { 'FAIL' }), $Step, $Detail) -ForegroundColor $color
}

Write-Host "================================================================" -ForegroundColor Cyan
Write-Host ("  DGExterminatorPlay Golden Smoke Suite | v{0} (proto={1}) | NoGameSync={2}" -f $Version, $Proto, $NoGameSync) -ForegroundColor Cyan
Write-Host "================================================================" -ForegroundColor Cyan

# ------------------------------------------------------------------
# Phase 0A: Static deploy.ps1 verification + sync (Steam or DualTest-only)
# ------------------------------------------------------------------
$depOk = $false
$depDetail = ''
try {
    $luaCount = (Get-ChildItem -Path $SrcDir -Filter '*.lua').Count
    if ($NoGameSync) {
        & (Join-Path $Ws 'deploy.ps1') -NoZip -NoGameSync | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "deploy.ps1 -NoZip -NoGameSync exited with $LASTEXITCODE" }
        & (Join-Path $TestsDir 'autopilot\autopilot_guard.ps1') -Action sync-dualtest | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "autopilot_guard.ps1 -Action sync-dualtest exited with $LASTEXITCODE" }
        $depOk = $true
        $depDetail = "deploy.ps1 -NoGameSync OK + DualTest synced ($luaCount scripts, Steam untouched)"
    } else {
        & (Join-Path $Ws 'deploy.ps1') -NoZip | Out-Null
        $depOk = ($LASTEXITCODE -eq 0)
        $depDetail = "deploy.ps1 OK ($luaCount scripts synced, SHA-256 matched)"
    }
} catch {
    $depOk = $false
    $depDetail = $_.Exception.Message
}
Add-Result -Step '0A_DeployStaticSync' -Passed $depOk -Detail $depDetail

# ------------------------------------------------------------------
# Phase 0B: UTF-8 No-BOM + Protocol Range + Hard Redline Static Scan
# ------------------------------------------------------------------
$bomFails = @()
$redlineFails = @()
$luaFiles = Get-ChildItem -Path $SrcDir -Filter '*.lua' | Sort-Object Name
foreach ($lf in $luaFiles) {
    $raw = [System.IO.File]::ReadAllBytes($lf.FullName)
    if ($raw.Length -ge 3 -and $raw[0] -eq 0xEF -and $raw[1] -eq 0xBB -and $raw[2] -eq 0xBF) {
        $bomFails += $lf.Name
    }
    $txt = [System.IO.File]::ReadAllText($lf.FullName, [System.Text.Encoding]::UTF8)
    # Strip single-line Lua comments so explanatory comments never false-positive
    $codeLines = ($txt -split "`r?`n") | ForEach-Object { $_ -replace '--.*$', '' }
    $codeOnly  = $codeLines -join "`n"
    if ($lf.Name -ne 'dualtest.lua' -and $codeOnly -match '\bLoopAsync\s*\(') { $redlineFails += "$($lf.Name):LoopAsync" }
    if ($codeOnly -match 'FindAllOf\s*\(\s*["'']Actor["'']\s*\)') { $redlineFails += "$($lf.Name):FindAllOf(Actor)" }
    if ($codeOnly -match '\bIsHoldingThrowableItem_Int\b') { $redlineFails += "$($lf.Name):IsHoldingThrowableItem_Int" }
    if ($codeOnly -match '\bSpawnThrowItem\b') { $redlineFails += "$($lf.Name):SpawnThrowItem" }
    if ($codeOnly -match '\bLineTraceSingle\b') { $redlineFails += "$($lf.Name):LineTraceSingle" }
}
$protoOk = ($Proto -ge 1 -and $Proto -le 359)
$staticOk = ($bomFails.Count -eq 0 -and $redlineFails.Count -eq 0 -and $protoOk)
$staticDetail = "bomFails=$($bomFails.Count) redlineFails=$($redlineFails.Count) proto=$Proto"
if (-not $staticOk) {
    $staticDetail += " [$($bomFails -join ','); $($redlineFails -join ',')]"
}
Add-Result -Step '0B_EncodingRedlinesProto' -Passed $staticOk -Detail $staticDetail

# ------------------------------------------------------------------
# Phase 0C: Installer Template Sandbox Verification (5 cases)
# ------------------------------------------------------------------
$instOk = $false
$instDetail = ''
$sandbox = Join-Path $env:TEMP ('dgex_golden_inst_' + [Guid]::NewGuid().ToString('N').Substring(0,8))
try {
    $mockWin = Join-Path $sandbox 'MockGame\RaccoonGame\Binaries\Win64'
    $batDir  = Join-Path $sandbox 'Dist'
    New-Item -ItemType Directory -Path $mockWin, $batDir -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $mockWin 'RaccoonGame-Win64-Shipping.exe'), 'mock')

    $friendZip = Get-ChildItem -Path $WsRoot -Filter 'DGExterminatorPlay_FriendPack_v*.zip' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if (-not $friendZip) { throw 'No DGExterminatorPlay_FriendPack_v*.zip found in workspace root' }
    Copy-Item $friendZip.FullName (Join-Path $batDir $friendZip.Name) -Force
    $testBat = Join-Path $batDir 'test_installer.bat'
    Copy-Item (Join-Path $Ws 'installer_template.bat') $testBat -Force

    $env:DGEX_NOPAUSE = '1'
    $env:DGEX_TARGET_WIN64 = $mockWin

    # Dry-run
    $env:DGEX_DRYRUN = '1'; $env:DGEX_ACTION = ''
    cmd /c "`"$testBat`"" | Out-Null
    if ($LASTEXITCODE -ne 0 -or (Test-Path (Join-Path $mockWin 'dwmapi.dll'))) { throw 'DRYRUN failed' }

    # Install
    $env:DGEX_DRYRUN = '0'; $env:DGEX_ACTION = 'install'
    cmd /c "`"$testBat`"" | Out-Null
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path (Join-Path $mockWin 'ue4ss\Mods\DGExterminatorPlay\Scripts\puppet.lua'))) { throw 'INSTALL failed' }

    # Repair
    Remove-Item (Join-Path $mockWin 'ue4ss\Mods\DGExterminatorPlay\Scripts\puppet.lua') -Force
    $env:DGEX_ACTION = 'repair'
    cmd /c "`"$testBat`"" | Out-Null
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path (Join-Path $mockWin 'ue4ss\Mods\DGExterminatorPlay\Scripts\puppet.lua'))) { throw 'REPAIR failed' }

    # Uninstall preserving DGLocalControls
    $dgl = Join-Path $mockWin 'ue4ss\Mods\DGLocalControls\Scripts'
    New-Item -ItemType Directory -Path $dgl -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $dgl 'main.lua'), '-- mock')
    $env:DGEX_ACTION = 'uninstall'
    cmd /c "`"$testBat`"" | Out-Null
    if ($LASTEXITCODE -ne 0 -or (Test-Path (Join-Path $mockWin 'ue4ss\Mods\DGExterminatorPlay')) -or -not (Test-Path (Join-Path $dgl 'main.lua'))) { throw 'UNINSTALL_PROTECT failed' }

    # Pure vanilla uninstall
    Remove-Item (Join-Path $mockWin 'ue4ss\Mods\DGLocalControls') -Recurse -Force
    $env:DGEX_ACTION = 'install'
    cmd /c "`"$testBat`"" | Out-Null
    $env:DGEX_ACTION = 'uninstall'
    cmd /c "`"$testBat`"" | Out-Null
    if ($LASTEXITCODE -ne 0 -or (Test-Path (Join-Path $mockWin 'dwmapi.dll')) -or (Test-Path (Join-Path $mockWin 'ue4ss'))) { throw 'UNINSTALL_VANILLA failed' }

    $instOk = $true
    $instDetail = "5/5 sandbox cases PASS (using $($friendZip.Name))"
} catch {
    $instOk = $false
    $instDetail = $_.Exception.Message
} finally {
    $env:DGEX_DRYRUN = $null; $env:DGEX_ACTION = $null; $env:DGEX_TARGET_WIN64 = $null; $env:DGEX_NOPAUSE = $null
    if (Test-Path $sandbox) { Remove-Item -Path $sandbox -Recurse -Force -ErrorAction SilentlyContinue }
}
Add-Result -Step '0C_InstallerSandbox5x' -Passed $instOk -Detail $instDetail

# ------------------------------------------------------------------
# Phase 1: Live Dual-Instance Golden Regression (unless -SkipLive)
# ------------------------------------------------------------------
if ($SkipLive) {
    Add-Result -Step '1A_LiveDualCore14' -Passed $true -Detail 'SKIPPED (-SkipLive specified; offline gate only)'
} else {
    $steamProc = Get-Process -Name 'steam' -ErrorAction SilentlyContinue
    $realSteamGame = @(Get-Process -Name 'RaccoonGame-Win64-Shipping' -ErrorAction SilentlyContinue | Where-Object {
        $p = ''; try { $p = $_.Path } catch {}
        -not ($p -and $p.StartsWith($MirrorRoot, [System.StringComparison]::OrdinalIgnoreCase))
    })
    if ($NoGameSync -and $realSteamGame.Count -gt 0) {
        Add-Result -Step '1A_SteamGameGuard' -Passed $false -Detail 'User Steam game is currently running! Refusing to launch DualTest mirrors in -NoGameSync mode.'
    } elseif (-not $steamProc) {
        Add-Result -Step '1A_SteamPreflight' -Passed $false -Detail 'Steam client is NOT running! Start and sign in to Steam before live dual-instance golden smoke.'
    } else {
        # Run core 14-scene matrix on Client Exterminator @ Map_Farm_01
        $matLabel = "${RunLabel}_core14"
        $matOk = $false
        $matDetail = ''
        try {
            & (Join-Path $TestsDir 'run_matrix.ps1') -Mode Full -Roles 'Client' -Maps 'Map_Farm_01' -NetProfile $NetProfile -RunLabel $matLabel
            $matOk = ($LASTEXITCODE -eq 0)
            $latestMat = Get-ChildItem -Path (Join-Path $TestsDir "evidence\v$Version") -Directory -Filter "${matLabel}_*" -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
            if ($latestMat) {
                $hLog = Join-Path $latestMat.FullName 'Client_Map_Farm_01_r1\Host_UE4SS.log'
                $cLog = Join-Path $latestMat.FullName 'Client_Map_Farm_01_r1\Client_UE4SS.log'
                $hCompatLine = ''
                $cCompatLine = ''
                if (Test-Path $hLog) {
                    $hit = Select-String -Path $hLog -Pattern '\[CompatCheck\] scope=' | Select-Object -Last 1
                    if ($hit) { $hCompatLine = $hit.Line.Trim() }
                }
                if (Test-Path $cLog) {
                    $hitC = Select-String -Path $cLog -Pattern '\[CompatCheck\] scope=' | Select-Object -Last 1
                    if ($hitC) { $cCompatLine = $hitC.Line.Trim() }
                }
                $hClean = ($hCompatLine -match 'critFail=0' -and $hCompatLine -match 'degraded=false')
                $cClean = ($cCompatLine -match 'critFail=0' -and $cCompatLine -match 'degraded=false')
                $compatClean = ($hClean -and $cClean)
                if (-not $compatClean) { $matOk = $false }
                $matDetail = "matrixOk=$matOk compatClean=$compatClean(H=$hClean,C=$cClean) dir=$($latestMat.Name)"
            } else {
                $matDetail = "matrixExit=$LASTEXITCODE"
            }
        } catch {
            $matOk = $false
            $matDetail = $_.Exception.Message
        }
        Add-Result -Step '1A_LiveDualCore14_Compat' -Passed $matOk -Detail $matDetail

        if ($Extended) {
            foreach ($pair in @(
                @{ Name = '2A_AIGuard_v085';     File = 'verify_v085_ai_guard.ps1' },
                @{ Name = '2B_OneWayDoor_v088';  File = 'verify_v088_oneway_door.ps1' },
                @{ Name = '2C_PingLabels_v089';  File = 'verify_v089_ping_labels.ps1' },
                @{ Name = '2D_ClientPickup_v090';File = 'verify_v090_client_pickup.ps1' },
                @{ Name = '2E_Flythrough_v091';  File = 'verify_v091_merged_e2e.ps1' }
            )) {
                $sp = Join-Path $TestsDir $pair.File
                if (-not (Test-Path $sp)) {
                    Add-Result -Step $pair.Name -Passed $false -Detail "Missing script: $sp"
                    continue
                }
                $sOk = $false
                $sDet = ''
                try {
                    & $sp
                    $sOk = ($LASTEXITCODE -eq 0)
                    $sDet = "exit=$LASTEXITCODE"
                } catch {
                    $sOk = $false
                    $sDet = $_.Exception.Message
                }
                Add-Result -Step $pair.Name -Passed $sOk -Detail $sDet
            }
        }
    }
}

# ------------------------------------------------------------------
# Phase 9Z: Verify Steam Mod Directory Untouched (when -NoGameSync)
# ------------------------------------------------------------------
if ($NoGameSync) {
    $steamSnapAfter = Get-SteamModSnapshot
    $untouched = ($steamSnapBefore -eq $steamSnapAfter)
    Add-Result -Step '9Z_SteamDirUntouched' -Passed $untouched -Detail $(if ($untouched) { 'Steam DGExterminatorPlay dir 100% unchanged (snapshot exact match)' } else { 'STEAM DIR MUTATED DURING -NoGameSync RUN!' })
}

# ------------------------------------------------------------------
# Write GOLDEN_SMOKE_REPORT.md
# ------------------------------------------------------------------
$allPass = (@($results | Where-Object { $_.Status -ne 'PASS' }).Count -eq 0)
$reportPath = Join-Path $OutDir 'GOLDEN_SMOKE_REPORT.md'
$lines = New-Object System.Collections.Generic.List[string]
[void]$lines.Add("# DGExterminatorPlay Golden Smoke Report (v$Version / proto=$Proto)")
[void]$lines.Add("")
[void]$lines.Add("- Timestamp: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')")
[void]$lines.Add("- Mode: $(if ($SkipLive) { 'OfflineGate (-SkipLive)' } elseif ($Extended) { 'Full + Extended Live' } else { 'Core14 Live' }) | NetProfile=$NetProfile | NoGameSync=$NoGameSync")
[void]$lines.Add("- Overall: **$(if ($allPass) { 'PASS' } else { 'FAIL' })**")
[void]$lines.Add("")
[void]$lines.Add("| Step | Status | Detail |")
[void]$lines.Add("| --- | :---: | --- |")
foreach ($r in $results) {
    [void]$lines.Add("| $($r.Step) | **$($r.Status)** | $($r.Detail) |")
}
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
[System.IO.File]::WriteAllLines($reportPath, $lines.ToArray(), $utf8NoBom)

Write-Host ""
Write-Host ("==== GOLDEN SMOKE FINISHED: Overall={0} ====" -f $(if ($allPass) { 'PASS' } else { 'FAIL' })) -ForegroundColor $(if ($allPass) { 'Green' } else { 'Red' })
Write-Host "Report: $reportPath" -ForegroundColor Cyan
if (-not $allPass) { exit 1 }
exit 0
