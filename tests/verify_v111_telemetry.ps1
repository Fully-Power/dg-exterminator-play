param(
    [int]$Repeat = 3,
    [string]$RunLabel = 'v111_telemetry'
)

Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
$ErrorActionPreference = 'Stop'

$TestsDir   = Split-Path -Parent $MyInvocation.MyCommand.Path
$Ws         = Split-Path -Parent $TestsDir
$MirrorRoot = 'F:\DumpsterGangTools\DualTest'
$DefaultCsv = Join-Path $MirrorRoot 'Host\RaccoonGame\Binaries\Win64\ue4ss\Mods\DGExterminatorPlay\dgex_match_telemetry.csv'
$GoldenPs1  = Join-Path $TestsDir 'run_v1_golden_smoke.ps1'

$cfgText = [System.IO.File]::ReadAllText((Join-Path $Ws 'Scripts\config.lua'), [System.Text.Encoding]::UTF8)
$Version = if ($cfgText -match 'version\s*=\s*"([^"]+)"') { $Matches[1] } else { 'unknown' }

$ts = Get-Date -Format 'yyyyMMdd_HHmmss'
$SuiteDir = Join-Path $TestsDir ("evidence\v{0}\{1}_{2}" -f $Version, $RunLabel, $ts)
New-Item -ItemType Directory -Path $SuiteDir -Force | Out-Null

$ExpectedHeader = 'timestamp,version,map,mode,total_players,enemy_raccoons,exterm_role,exterm_name,arrival_sec,first_grab_sec,match_sec,grabs,jails,rescues,self_rescues,rage_breaks,face_latches,winner,end_reason'

function Validate-CsvFile {
    param([string]$Path, [int]$ExpectedDataRows, [int]$StartRowIdx = 0)
    if (-not (Test-Path $Path)) {
        return @{ Ok = $false; Detail = "CSV missing: $Path"; Rows = @() }
    }
    $lines = @([System.IO.File]::ReadAllLines($Path, [System.Text.Encoding]::UTF8) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    if ($lines.Count -lt 1) {
        return @{ Ok = $false; Detail = "CSV empty"; Rows = @() }
    }
    if ($lines[0] -ne $ExpectedHeader) {
        return @{ Ok = $false; Detail = "Header mismatch: $($lines[0])"; Rows = @() }
    }
    $headerCount = @($lines | Where-Object { $_ -eq $ExpectedHeader }).Count
    if ($headerCount -ne 1) {
        return @{ Ok = $false; Detail = "Duplicate header count=$headerCount"; Rows = @() }
    }
    $dataCount = $lines.Count - 1
    if ($dataCount -ne $ExpectedDataRows) {
        return @{ Ok = $false; Detail = "Expected $ExpectedDataRows data rows, got $dataCount"; Rows = @() }
    }

    $csvRows = @(Import-Csv -Path $Path -Encoding UTF8)
    $slice = @()
    for ($i = $StartRowIdx; $i -lt $csvRows.Count; $i++) { $slice += $csvRows[$i] }
    if ($slice.Count -ne 2) {
        return @{ Ok = $false; Detail = "Expected 2 new rows in slice, got $($slice.Count)"; Rows = $csvRows }
    }

    $r1 = $slice[0]
    $r2 = $slice[1]
    $errs = New-Object System.Collections.Generic.List[string]

    # Row 1: Exterminator Win (1v1 full combat + face latch + rage + 2 grabs + 2 jails + 1 self rescue)
    if ($r1.version -ne $Version)              { $errs.Add("r1.version=$($r1.version)") }
    if ($r1.map -ne 'Map_Farm_01')             { $errs.Add("r1.map=$($r1.map)") }
    if ([int]$r1.total_players -ne 2)          { $errs.Add("r1.total_players=$($r1.total_players)") }
    if ([int]$r1.enemy_raccoons -ne 1)         { $errs.Add("r1.enemy_raccoons=$($r1.enemy_raccoons)") }
    if ($r1.exterm_role -ne 'client')          { $errs.Add("r1.exterm_role=$($r1.exterm_role)") }
    if ([double]$r1.first_grab_sec -lt 0.0)    { $errs.Add("r1.first_grab_sec=$($r1.first_grab_sec)") }
    if ([double]$r1.match_sec -le 0.0)         { $errs.Add("r1.match_sec=$($r1.match_sec)") }
    if ([int]$r1.grabs -lt 2)                  { $errs.Add("r1.grabs=$($r1.grabs)") }
    if ([int]$r1.jails -ne 2)                  { $errs.Add("r1.jails=$($r1.jails)") }
    if ([int]$r1.rescues -ne 0)                { $errs.Add("r1.rescues=$($r1.rescues)") }
    if ([int]$r1.self_rescues -ne 1)           { $errs.Add("r1.self_rescues=$($r1.self_rescues)") }
    if ([int]$r1.rage_breaks -lt 1)            { $errs.Add("r1.rage_breaks=$($r1.rage_breaks)") }
    if ([int]$r1.face_latches -lt 1)           { $errs.Add("r1.face_latches=$($r1.face_latches)") }
    if ($r1.winner -ne 'exterminator')         { $errs.Add("r1.winner=$($r1.winner)") }

    # Row 2: Raccoon Win after Retry Mission
    if ($r2.version -ne $Version)              { $errs.Add("r2.version=$($r2.version)") }
    if ($r2.map -ne 'Map_Farm_01')             { $errs.Add("r2.map=$($r2.map)") }
    if ([int]$r2.total_players -ne 2)          { $errs.Add("r2.total_players=$($r2.total_players)") }
    if ($r2.exterm_role -ne 'client')          { $errs.Add("r2.exterm_role=$($r2.exterm_role)") }
    if ($r2.winner -ne 'raccoons')             { $errs.Add("r2.winner=$($r2.winner)") }

    $r1Sum = "r1[win=$($r1.winner)/$($r1.end_reason) g=$($r1.grabs) j=$($r1.jails) res=$($r1.rescues) sr=$($r1.self_rescues) rb=$($r1.rage_breaks) fl=$($r1.face_latches) fg=$($r1.first_grab_sec)s dur=$($r1.match_sec)s]"
    $r2Sum = "r2[win=$($r2.winner)/$($r2.end_reason) dur=$($r2.match_sec)s]"
    if ($errs.Count -gt 0) {
        return @{ Ok = $false; Detail = ("FAIL({0}) | {1} | {2}" -f ($errs -join '; '), $r1Sum, $r2Sum); Rows = $csvRows }
    }
    return @{ Ok = $true; Detail = ("OK(rows={0}) | {1} | {2}" -f $dataCount, $r1Sum, $r2Sum); Rows = $csvRows }
}

Write-Host "================================================================" -ForegroundColor Cyan
Write-Host "  DGExterminatorPlay v$Version T02 Telemetry 3x Live Verification" -ForegroundColor Cyan
Write-Host "================================================================" -ForegroundColor Cyan

# Start fresh for default CSV so Round 1 tests creation + header and Round 2 tests append
if (Test-Path $DefaultCsv) { Remove-Item $DefaultCsv -Force -ErrorAction SilentlyContinue }
$OverrideCsv = Join-Path $SuiteDir 'override_telemetry.csv'
$roundResults = New-Object System.Collections.Generic.List[object]

try {
    for ($r = 1; $r -le $Repeat; $r++) {
        $lbl = "${RunLabel}_r${r}"
        $useOverride = ($r -eq $Repeat -and $Repeat -ge 3)
        if ($useOverride) {
            $env:DGEX_TELEMETRY_CSV = $OverrideCsv
            if (Test-Path $OverrideCsv) { Remove-Item $OverrideCsv -Force -ErrorAction SilentlyContinue }
        } else {
            $env:DGEX_TELEMETRY_CSV = $null
        }

        Write-Host "`n---- Round $r/$Repeat (OverrideEnv=$useOverride) ----" -ForegroundColor Yellow
        $smokeExit = 1
        try {
            & $GoldenPs1 -NoGameSync -RunLabel $lbl
            $smokeExit = $LASTEXITCODE
        } catch {
            Write-Host "  [ERR] Golden smoke threw: $_" -ForegroundColor Red
            $smokeExit = 1
        }

        # Locate latest host log from this round's core14 run
        $evDir = Join-Path $TestsDir "evidence\v$Version"
        $matDir = Get-ChildItem -Path $evDir -Directory -Filter "${lbl}_core14_*" -ErrorAction SilentlyContinue |
            Sort-Object LastWriteTime -Descending | Select-Object -First 1
        $hostLog = if ($matDir) { Join-Path $matDir.FullName 'Client_Map_Farm_01_r1\Host_UE4SS.log' } else { '' }

        $startCnt = 0; $matchCnt = 0; $csvCnt = 0; $warnCnt = 0
        if ($hostLog -and (Test-Path $hostLog)) {
            $startCnt = @(Select-String -Path $hostLog -Pattern '\[Telemetry\]\[Start\]').Count
            $matchCnt = @(Select-String -Path $hostLog -Pattern '\[Telemetry\]\[Match\]').Count
            $csvCnt   = @(Select-String -Path $hostLog -Pattern '\[Telemetry\]\[CSV\]').Count
            $warnCnt  = @(Select-String -Path $hostLog -Pattern '\[Telemetry\]\[WARN\]').Count
        }
        $logOk = ($startCnt -ge 2 -and $matchCnt -eq 2 -and $csvCnt -eq 2 -and $warnCnt -eq 0)

        if ($useOverride) {
            $csvCheck = Validate-CsvFile -Path $OverrideCsv -ExpectedDataRows 2 -StartRowIdx 0
            # Verify default CSV stayed untouched at (Repeat - 1) * 2 rows
            $defLines = if (Test-Path $DefaultCsv) { @([System.IO.File]::ReadAllLines($DefaultCsv, [System.Text.Encoding]::UTF8) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }).Count - 1 } else { -1 }
            $expectedDef = ($Repeat - 1) * 2
            if ($defLines -ne $expectedDef) {
                $csvCheck.Ok = $false
                $csvCheck.Detail += " | DefaultCsvChanged($defLines != $expectedDef)"
            }
        } else {
            $expectedRows = $r * 2
            $startIdx = ($r - 1) * 2
            $csvCheck = Validate-CsvFile -Path $DefaultCsv -ExpectedDataRows $expectedRows -StartRowIdx $startIdx
        }

        $passed = ($smokeExit -eq 0 -and $logOk -and $csvCheck.Ok)
        $detail = "smokeExit=$smokeExit log(start=$startCnt match=$matchCnt csv=$csvCnt warn=$warnCnt) | $($csvCheck.Detail)"
        $roundResults.Add([PSCustomObject]@{ Round = $r; Override = $useOverride; Passed = $passed; Detail = $detail; MatDir = $(if ($matDir) { $matDir.Name } else { 'none' }) })
        Write-Host ("  [ROUND {0}] {1} : {2}" -f $r, $(if ($passed) { 'PASS' } else { 'FAIL' }), $detail) -ForegroundColor $(if ($passed) { 'Green' } else { 'Red' })
    }
} finally {
    $env:DGEX_TELEMETRY_CSV = $null
    if (Test-Path $DefaultCsv) {
        Copy-Item $DefaultCsv (Join-Path $SuiteDir 'default_dgex_match_telemetry.csv') -Force -ErrorAction SilentlyContinue
    }
}

$allPass = (@($roundResults | Where-Object { -not $_.Passed }).Count -eq 0)
$repPath = Join-Path $SuiteDir 'REPORT.md'
$rep = New-Object System.Collections.Generic.List[string]
[void]$rep.Add("# T02 Telemetry 3x Live Verification Report (v$Version)")
[void]$rep.Add("")
[void]$rep.Add("- Timestamp: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')")
[void]$rep.Add("- Overall: **$(if ($allPass) { 'PASS' } else { 'FAIL' })**")
[void]$rep.Add("")
[void]$rep.Add("| Round | EnvOverride | Status | MatrixDir | Detail |")
[void]$rep.Add("| :---: | :---: | :---: | --- | --- |")
foreach ($rr in $roundResults) {
    [void]$rep.Add("| $($rr.Round) | $($rr.Override) | **$(if ($rr.Passed) { 'PASS' } else { 'FAIL' })** | $($rr.MatDir) | $($rr.Detail) |")
}
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
[System.IO.File]::WriteAllLines($repPath, $rep.ToArray(), $utf8NoBom)

Write-Host "`n==== T02 TELEMETRY 3x VERIFICATION FINISHED: Overall=$(if ($allPass) { 'PASS' } else { 'FAIL' }) ====" -ForegroundColor $(if ($allPass) { 'Green' } else { 'Red' })
Write-Host "Report: $repPath" -ForegroundColor Cyan
if (-not $allPass) { exit 1 }
exit 0
