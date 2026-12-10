param(
    [Parameter(Mandatory=$true)]
    [ValidateSet('guard','codex','push-test','fast-push','pc2-qa-check','run-test','search-fmodel')]
    [string]$Op,

    # For guard
    [string]$Action = 'status',
    [string]$TaskName = 'hourly-iteration',
    [switch]$ForceStale,

    # For codex / push-test / fast-push / run-test
    [string]$Script = '',
    [string]$Branch = '',
    [string]$BaseBranch = '',
    [string]$Tag = '',
    [string]$Message = '',
    [string]$BriefFile = '',
    [ValidateSet('ReadOnly','Write','Review')]
    [string]$Mode = 'Write',
    [ValidateSet('','low','medium','high','xhigh')]
    [string]$ReasoningEffort = 'high',
    [string[]]$AllowedFiles = @(),
    [string]$RunLabel = 'autopilot',
    [int]$TimeoutSec = 600,
    [string]$RollbackRunDir = '',
    [string[]]$Files = @(),
    [string[]]$ExtraArgs = @(),

    # For search-fmodel
    [string]$Pattern = '',
    [string]$SubDir = 'BP',
    [int]$MaxMatches = 40
)

Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
$ErrorActionPreference = 'Stop'

$AutopilotDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$TestsDir     = Split-Path -Parent $AutopilotDir
$Ws           = Split-Path -Parent $TestsDir
$FModelRoot   = 'F:\DumpsterGangTools\FModel\Output\Exports\RaccoonGame\Content'
$HeaderRoot   = 'C:\Users\Administrator\Documents\deepseek-harness\default-workspace\GameDump\CXXHeaderDump'

function ConvertTo-NamedSplat {
    param([string[]]$Tokens)
    $map = @{}
    if (-not $Tokens -or $Tokens.Count -eq 0) { return $map }
    $flat = New-Object System.Collections.Generic.List[string]
    foreach ($t in $Tokens) {
        if (-not [string]::IsNullOrWhiteSpace($t)) { $flat.Add($t) }
    }
    $i = 0
    while ($i -lt $flat.Count) {
        $tok = $flat[$i]
        if ($tok -match '^-([A-Za-z][A-Za-z0-9_]*)=(.+)$') {
            $k = $Matches[1]; $v = $Matches[2]
            if ($v -match '^(true|\$true)$') { $map[$k] = $true }
            elseif ($v -match '^(false|\$false)$') { $map[$k] = $false }
            elseif ($v -match '^-?\d+$') { $map[$k] = [int]$v }
            else { $map[$k] = $v }
            $i++
        } elseif ($tok -match '^-([A-Za-z][A-Za-z0-9_]*)(?::(true|false|\$true|\$false))?$') {
            $k = $Matches[1]
            if ($Matches[2]) {
                $map[$k] = ($Matches[2] -match 'true')
                $i++
            } elseif (($i + 1) -lt $flat.Count -and $flat[$i + 1] -notmatch '^-[A-Za-z]') {
                $map[$k] = $flat[$i + 1]
                $i += 2
            } else {
                $map[$k] = $true
                $i++
            }
        } else {
            $i++
        }
    }
    return $map
}

switch ($Op) {
    'guard' {
        $guardScript = Join-Path $AutopilotDir 'autopilot_guard.ps1'
        $p = @{ Action = $Action; TaskName = $TaskName }
        if ($ForceStale) { $p.ForceStale = $true }
        & $guardScript @p
        exit $LASTEXITCODE
    }

    'codex' {
        $codexScript = Join-Path $TestsDir 'codex_worker.ps1'
        if (-not (Test-Path $codexScript)) { throw "Missing $codexScript" }
        $p = ConvertTo-NamedSplat -Tokens $ExtraArgs
        $p['Mode'] = $Mode
        $p['RunLabel'] = $RunLabel
        $p['TimeoutSec'] = $TimeoutSec
        if (-not $p.ContainsKey('ReasoningEffort') -and -not [string]::IsNullOrWhiteSpace($ReasoningEffort)) {
            $p['ReasoningEffort'] = $ReasoningEffort
        }
        if (-not [string]::IsNullOrWhiteSpace($BriefFile)) { $p['BriefFile'] = $BriefFile }
        if ($AllowedFiles.Count -gt 0) {
            $p['AllowedFiles'] = @($AllowedFiles | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' })
        }
        if (-not [string]::IsNullOrWhiteSpace($RollbackRunDir)) { $p['RollbackRunDir'] = $RollbackRunDir }
        & $codexScript @p
        exit $LASTEXITCODE
    }

    'fast-push' {
        $fastScript = Join-Path $AutopilotDir 'git_fast_push.ps1'
        $p = @{ Branch = $(if ([string]::IsNullOrWhiteSpace($Branch)) { 'dev' } else { $Branch }) }
        if (-not [string]::IsNullOrWhiteSpace($Message)) { $p['Message'] = $Message }
        if (-not [string]::IsNullOrWhiteSpace($BaseBranch)) { $p['BaseBranch'] = $BaseBranch }
        if (-not [string]::IsNullOrWhiteSpace($Tag)) { $p['Tag'] = $Tag }
        & $fastScript @p
        exit $LASTEXITCODE
    }

    'pc2-qa-check' {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        $cfgFile = Join-Path $Ws 'gitee_config.json'
        $owner = 'jqpl'; $repo = 'dg-exterminator-play'; $token = ''
        if (Test-Path $cfgFile) {
            $g = [System.IO.File]::ReadAllText($cfgFile, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
            $owner = $g.owner.Trim().ToLower(); $repo = $g.repo.Trim(); $token = $g.token.Trim()
        }
        $uri = "https://gitee.com/api/v5/repos/$owner/$repo/contents/qa_reports?ref=qa-reports"
        if (-not [string]::IsNullOrWhiteSpace($token)) { $uri += "&access_token=$([Uri]::EscapeDataString($token))" }
        try {
            $items = Invoke-RestMethod -Uri $uri -Method Get -TimeoutSec 15
            $mdFiles = @($items | Where-Object { $_.name -like '*.md' -and $_.name -ne 'README.md' } | Sort-Object name -Descending | Select-Object -First 5)
            Write-Host "PC2_QA_REPORTS_COUNT=$($mdFiles.Count)"
            foreach ($f in $mdFiles) {
                $encP = ($f.path.Split('/') | ForEach-Object { [Uri]::EscapeDataString($_) }) -join '/'
                $fu = "https://gitee.com/api/v5/repos/$owner/$repo/contents/${encP}?ref=qa-reports"
                if (-not [string]::IsNullOrWhiteSpace($token)) { $fu += "&access_token=$([Uri]::EscapeDataString($token))" }
                $fc = Invoke-RestMethod -Uri $fu -Method Get -TimeoutSec 15
                $txt = [System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($fc.content))
                $verdict = if ($txt -match 'VERDICT:\s*(PASS|FAIL|WARN)') { $Matches[1] } else { 'UNKNOWN' }
                Write-Host "  [PC2-QA] $($f.name) -> VERDICT=$verdict"
                if ($verdict -eq 'FAIL') {
                    $preview = ($txt -split "`r?`n" | Select-Object -First 12) -join "`n"
                    Write-Host $preview
                }
            }
        } catch {
            Write-Host "PC2_QA_REPORTS=NONE (qa-reports branch not yet populated by PC2)"
        }
        exit 0
    }

    'push-test' {
        if ($Branch -match '^(master|main)$') {
            throw "BLOCKED BY REDLINE: Cannot push to '$Branch'."
        }
        if ($Branch -notmatch '^v[0-9]+\.[0-9]+(\.[0-9]+)?-(test|rc)$') {
            throw "Invalid branch '$Branch'. Must match v<ver>-test or v<ver>-rc."
        }
        $pushScript = Join-Path $TestsDir 'push_test_branch.ps1'
        $p = ConvertTo-NamedSplat -Tokens $ExtraArgs
        $p['Branch'] = $Branch
        if (-not [string]::IsNullOrWhiteSpace($Message)) { $p['Message'] = $Message }
        if ($Files.Count -gt 0) { $p['Files'] = $Files }
        & $pushScript @p
        exit $LASTEXITCODE
    }

    'run-test' {
        if ($Script -notmatch '^(run_|verify_|test_|log_check)[A-Za-z0-9_]+\.ps1$') {
            throw "BLOCKED: Script '$Script' is not an allowlisted tests\\ script name (must match run_/verify_/test_/log_check*.ps1)."
        }
        $p = ConvertTo-NamedSplat -Tokens $ExtraArgs
        if ($Script -eq 'run_v1_golden_smoke.ps1') {
            $smokePath = Join-Path $TestsDir $Script
            $smokeTxt = [System.IO.File]::ReadAllText($smokePath, [System.Text.Encoding]::UTF8)
            if ($smokeTxt -notmatch '\[switch\]\$NoGameSync') {
                throw "BLOCKED: run_v1_golden_smoke.ps1 does not yet support -NoGameSync (would overwrite Steam dir!). Add -NoGameSync first."
            }
            $p['NoGameSync'] = $true
        }
        $target = Join-Path $TestsDir $Script
        if (-not (Test-Path $target)) { throw "Test script not found: $target" }
        & $target @p
        exit $LASTEXITCODE
    }

    'search-fmodel' {
        if ([string]::IsNullOrWhiteSpace($Pattern)) { throw 'Missing -Pattern' }
        $roots = @()
        if ($SubDir -eq 'CXXHeaderDump') {
            if (Test-Path $HeaderRoot) { $roots += $HeaderRoot }
        } else {
            $sub = Join-Path $FModelRoot $SubDir
            if (Test-Path $sub) { $roots += $sub }
        }
        if ($roots.Count -eq 0) { throw "Search root not found for SubDir=$SubDir" }
        $hits = Get-ChildItem -Path $roots[0] -Recurse -File -Include '*.cpp','*.hpp','*.json' -ErrorAction SilentlyContinue |
            Select-String -Pattern $Pattern -ErrorAction SilentlyContinue |
            Select-Object -First $MaxMatches
        foreach ($h in $hits) {
            Write-Host ("{0}:{1}: {2}" -f $h.Filename, $h.LineNumber, $h.Line.Trim())
        }
        Write-Host ("[OK] Returned {0} match(es) under {1}" -f @($hits).Count, $roots[0])
    }
}
