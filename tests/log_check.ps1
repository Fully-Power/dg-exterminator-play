param(
    [Parameter(Mandatory=$true)][string]$RunDir,
    [string]$MirrorRoot = 'F:\DumpsterGangTools\DualTest',
    [string]$ExpectedVersion = '',
    [switch]$RequireVersionCheck
)

$ErrorActionPreference = 'Stop'

$hostLog   = Join-Path $RunDir 'Host_UE4SS.log'
$clientLog = Join-Path $RunDir 'Client_UE4SS.log'

$issues = New-Object System.Collections.Generic.List[string]
$checks = [ordered]@{
    DmpCount            = 0
    HostLuaErrors       = 0
    ClientLuaErrors     = 0
    HostVersion         = ''
    ClientVersion       = ''
    VersionCheckMatched = $false
    Passed              = $false
}

# 1. Check .dmp crash dumps under MirrorRoot
$dmps = @(Get-ChildItem -Path $MirrorRoot -Recurse -Filter '*.dmp' -ErrorAction SilentlyContinue)
$checks.DmpCount = $dmps.Count
if ($dmps.Count -gt 0) {
    $issues.Add("Found $($dmps.Count) .dmp crash dump(s): $(($dmps | Select-Object -ExpandProperty Name) -join ', ')")
}

# 2. Scan Host & Client logs for Lua exceptions / runtime errors
$errPattern = '执行异常|Lua.*error|stack traceback:|attempt to (index|call|perform)|运行时失败|同步循环异常|QuietNotify 异常|轮询异常'

function Audit-LogFile {
    param([string]$Path, [string]$Label)
    if (-not (Test-Path $Path)) {
        $issues.Add("$Label log missing: $Path")
        return @{ ErrCount = 1; Ver = ''; VerMatched = $false }
    }
    $lines = Get-Content -Path $Path -Encoding UTF8 -ErrorAction SilentlyContinue
    $errHits = @()
    $ver = ''
    $verMatched = $false
    foreach ($ln in $lines) {
        if ($ln -match 'DGExterminatorPlay v([0-9]+\.[0-9]+(?:\.[0-9]+)?)') {
            $ver = $Matches[1]
        }
        if ($ln -match '\[VersionCheck\].*版本一致') {
            $verMatched = $true
        }
        if ($ln -match '\[VersionCheck\].*版本不一致') {
            $issues.Add("$Label version mismatch: $ln")
        }
        if ($ln -match $errPattern -and $ln -notmatch 'FArchiveState::ArIsError|ArIsCriticalError|bKismetScriptError') {
            $errHits += $ln
        }
    }
    if ($errHits.Count -gt 0) {
        $sample = ($errHits | Select-Object -First 3) -join ' || '
        $issues.Add("$Label has $($errHits.Count) Lua/runtime error(s): $sample")
    }
    return @{ ErrCount = $errHits.Count; Ver = $ver; VerMatched = $verMatched }
}

$hRes = Audit-LogFile -Path $hostLog -Label 'HOST'
$cRes = Audit-LogFile -Path $clientLog -Label 'CLIENT'

$checks.HostLuaErrors = $hRes.ErrCount
$checks.ClientLuaErrors = $cRes.ErrCount
$checks.HostVersion = $hRes.Ver
$checks.ClientVersion = $cRes.Ver
$checks.VersionCheckMatched = ($hRes.VerMatched -or $cRes.VerMatched)

if (-not [string]::IsNullOrWhiteSpace($ExpectedVersion)) {
    if ($hRes.Ver -ne $ExpectedVersion) { $issues.Add("HOST version '$($hRes.Ver)' != expected '$ExpectedVersion'") }
    if ($cRes.Ver -ne $ExpectedVersion) { $issues.Add("CLIENT version '$($cRes.Ver)' != expected '$ExpectedVersion'") }
}
if ($hRes.Ver -ne $cRes.Ver -or [string]::IsNullOrWhiteSpace($hRes.Ver)) {
    $issues.Add("Host/Client version mismatch or missing: Host='$($hRes.Ver)' Client='$($cRes.Ver)'")
}
if ($RequireVersionCheck -and (-not $checks.VersionCheckMatched)) {
    $issues.Add("Missing '[VersionCheck] ... 版本一致' handshake in logs")
}

$checks.Passed = ($issues.Count -eq 0)

Write-Host "==== log_check.ps1 ($RunDir) ====" -ForegroundColor Cyan
Write-Host ("  DMP={0} | HostErr={1} | ClientErr={2} | HostVer={3} | ClientVer={4} | VersionCheck={5} | PASS={6}" -f `
    $checks.DmpCount, $checks.HostLuaErrors, $checks.ClientLuaErrors, $checks.HostVersion, $checks.ClientVersion, $checks.VersionCheckMatched, $checks.Passed)
if ($issues.Count -gt 0) {
    foreach ($iss in $issues) { Write-Host "  [FAIL] $iss" -ForegroundColor Red }
}

return [PSCustomObject]@{
    Checks = $checks
    Issues = $issues.ToArray()
    Passed = $checks.Passed
}
