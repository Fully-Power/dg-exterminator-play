param(
    [Parameter(Mandatory=$true)][string]$Branch,
    [string]$Message = '',
    [string[]]$Files = @()
)

$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

# HARD REDLINE GUARD: NEVER push to master and NEVER touch latest.json!
if ($Branch -match '^(master|main)$') {
    throw "BLOCKED BY REDLINE #2: Refusing to push to protected branch '$Branch'! Use v<version>-test or v<version>-rc."
}
if ($Branch -notmatch '^v[0-9]+\.[0-9]+(\.[0-9]+)?-(test|rc)$') {
    throw "Invalid branch name '$Branch'. Expected format: v<version>-test or v<version>-rc."
}

$WorkspaceMod = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$ConfigFile   = Join-Path $WorkspaceMod 'gitee_config.json'
if (-not (Test-Path $ConfigFile)) { throw "Missing $ConfigFile" }

$cfg   = [System.IO.File]::ReadAllText($ConfigFile, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
$Owner = $cfg.owner.Trim().ToLower()
$Repo  = $cfg.repo.Trim()
$Token = $cfg.token.Trim()
$ApiBase = "https://gitee.com/api/v5/repos/$Owner/$Repo"

# 1. Ensure target test/rc branch exists (branch off master if not found)
$branchExists = $false
try {
    $null = Invoke-RestMethod -Uri "$ApiBase/branches/$([Uri]::EscapeDataString($Branch))?access_token=$([Uri]::EscapeDataString($Token))" -Method Get -TimeoutSec 20
    $branchExists = $true
} catch {
    $branchExists = $false
}

if (-not $branchExists) {
    Write-Host "Creating branch '$Branch' from 'master' on $Owner/$Repo..." -ForegroundColor Cyan
    $body = @{
        access_token = $Token
        refs         = 'master'
        branch_name  = $Branch
    } | ConvertTo-Json -Depth 3
    $null = Invoke-RestMethod -Uri "$ApiBase/branches" -Method Post -ContentType 'application/json; charset=utf-8' -Body ([System.Text.Encoding]::UTF8.GetBytes($body)) -TimeoutSec 30
}

# 2. Default file set: all Scripts/*.lua + deploy.ps1 + launch_dual_test.ps1 + tests/ITERATION_LOG.md (NEVER latest.json or gitee_config.json!)
if ($Files -and $Files.Count -gt 0) {
    $Files = @($Files | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' })
}
if (-not $Files -or $Files.Count -eq 0) {
    $Files = @()
    Get-ChildItem -Path (Join-Path $WorkspaceMod 'Scripts') -Filter '*.lua' | Sort-Object Name | ForEach-Object {
        $Files += ("Scripts/{0}" -f $_.Name)
    }
    foreach ($extra in @('deploy.ps1', 'launch_dual_test.ps1', 'tests/ITERATION_LOG.md')) {
        if (Test-Path (Join-Path $WorkspaceMod $extra)) { $Files += $extra }
    }
}

$commitMsg = if ([string]::IsNullOrWhiteSpace($Message)) { "Update $Branch" } else { $Message }
$lastSha = ''
$pushedCount = 0

foreach ($rel in $Files) {
    $norm = ($rel -replace '\\', '/').TrimStart('/')
    if ($norm -match 'latest\.json$' -or $norm -match 'gitee_config\.json$') {
        throw "BLOCKED BY REDLINE #2 / SECURITY: Refusing to push '$norm'!"
    }
    $localPath = Join-Path $WorkspaceMod ($norm -replace '/', '\')
    if (-not (Test-Path $localPath)) {
        Write-Warning "Skipping missing file: $localPath"
        continue
    }

    $bytes = [System.IO.File]::ReadAllBytes($localPath)
    $localB64 = [Convert]::ToBase64String($bytes)

    $encPath = ($norm.Split('/') | ForEach-Object { [Uri]::EscapeDataString($_) }) -join '/'
    $getUrl = "$ApiBase/contents/$encPath`?ref=$([Uri]::EscapeDataString($Branch))&access_token=$([Uri]::EscapeDataString($Token))"
    $existingSha = $null
    $sameContent = $false
    try {
        $ex = Invoke-RestMethod -Uri $getUrl -Method Get -TimeoutSec 20
        if ($ex -and $ex.sha) {
            $existingSha = $ex.sha
            if ($ex.content -and (($ex.content -replace '\s', '') -eq $localB64)) {
                $sameContent = $true
            }
        }
    } catch {
        $existingSha = $null
    }

    if ($sameContent) {
        Write-Host "  [SKIP] $norm (unchanged)" -ForegroundColor DarkGray
        continue
    }

    $payload = @{
        access_token = $Token
        content      = $localB64
        message      = "$commitMsg ($norm)"
        branch       = $Branch
    }
    $url = "$ApiBase/contents/$encPath"
    if ($existingSha) {
        $payload.sha = $existingSha
        $resp = Invoke-RestMethod -Uri $url -Method Put -ContentType 'application/json; charset=utf-8' -Body ([System.Text.Encoding]::UTF8.GetBytes(($payload | ConvertTo-Json -Depth 4))) -TimeoutSec 45
    } else {
        $resp = Invoke-RestMethod -Uri $url -Method Post -ContentType 'application/json; charset=utf-8' -Body ([System.Text.Encoding]::UTF8.GetBytes(($payload | ConvertTo-Json -Depth 4))) -TimeoutSec 45
    }
    if ($resp -and $resp.commit -and $resp.commit.sha) { $lastSha = $resp.commit.sha }
    $pushedCount++
    Write-Host "  [PUSH] $norm -> $Branch ($($lastSha.Substring(0, [Math]::Min(8, $lastSha.Length))))" -ForegroundColor Green
}

Write-Host "[OK] Pushed $pushedCount changed file(s) to https://gitee.com/$Owner/$Repo/tree/$Branch (HEAD=$lastSha)" -ForegroundColor Cyan
return [PSCustomObject]@{
    Branch      = $Branch
    PushedCount = $pushedCount
    CommitSha   = $lastSha
    Url         = "https://gitee.com/$Owner/$Repo/tree/$Branch"
}
