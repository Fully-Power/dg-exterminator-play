param(
    [string]$Branch = 'dev',
    [string]$Message = '',
    [string]$BaseBranch = '',
    [string]$Tag = ''
)

Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
$ErrorActionPreference = 'Continue'

# HARD REDLINE GUARD: NEVER push to master/main and NEVER touch latest.json or gitee_config.json!
if ($Branch -match '^(master|main)$') {
    throw "BLOCKED BY REDLINE #2: Refusing to push to protected branch '$Branch'! Use 'dev' or 'v<version>-rc'."
}
if ($Branch -ne 'dev' -and $Branch -notmatch '^v[0-9]+\.[0-9]+(\.[0-9]+)?-(test|rc)$') {
    throw "Invalid branch name '$Branch'. Allowed: 'dev', 'v<version>-test', or 'v<version>-rc'."
}

$AutopilotDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$TestsDir     = Split-Path -Parent $AutopilotDir
$Ws           = Split-Path -Parent $TestsDir
$ConfigFile   = Join-Path $Ws 'gitee_config.json'
if (-not (Test-Path $ConfigFile)) { throw "Missing $ConfigFile" }

$git = 'C:\Program Files\Git\cmd\git.exe'
if (-not (Test-Path $git)) {
    $gc = Get-Command git -ErrorAction SilentlyContinue
    if ($gc) { $git = $gc.Source } else { throw 'Git not found!' }
}

$cfg   = [System.IO.File]::ReadAllText($ConfigFile, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
$Owner = $cfg.owner.Trim().ToLower()
$Repo  = $cfg.repo.Trim()
$Token = $cfg.token.Trim()

function Invoke-GitSafe {
    param([string[]]$GitArgs)
    $out = & $git @GitArgs 2>&1
    $code = $LASTEXITCODE
    if ($code -ne 0) {
        $safe = ($out | ForEach-Object { "$_" }) -join "`n"
        if (-not [string]::IsNullOrEmpty($Token)) { $safe = $safe.Replace($Token, '***') }
        throw "git failed (exit=$code): $safe"
    }
    return $out
}

# Auto-derive v<ver>-beta tag when pushing to dev and -Tag not explicitly disabled ('none')
if ($Branch -eq 'dev' -and [string]::IsNullOrWhiteSpace($Tag)) {
    $cfgLua = Join-Path $Ws 'Scripts\config.lua'
    if (Test-Path $cfgLua) {
        $luaTxt = [System.IO.File]::ReadAllText($cfgLua, [System.Text.Encoding]::UTF8)
        if ($luaTxt -match 'version\s*=\s*"([^"]+)"') {
            $Tag = "v$($Matches[1])-beta"
        }
    }
}
if ($Tag -eq 'none') { $Tag = '' }

# Temporary GIT_ASKPASS (NEVER persist token in .git/config or stdout!)
$askPassFile = Join-Path $env:TEMP ("dgex_askpass_" + [Guid]::NewGuid().ToString('N').Substring(0,8) + '.cmd')
[System.IO.File]::WriteAllText($askPassFile, "@echo off`r`necho $Token`r`n", [System.Text.Encoding]::ASCII)

$stageDir  = Join-Path $AutopilotDir '.git_staging'
$remoteUrl = "https://$Owner@gitee.com/$Owner/$Repo.git"
$cleanUrl  = "https://gitee.com/$Owner/$Repo.git"

$oldAskPass = $env:GIT_ASKPASS
$oldPrompt  = $env:GIT_TERMINAL_PROMPT
$env:GIT_ASKPASS = $askPassFile
$env:GIT_TERMINAL_PROMPT = '0'

try {
    if (-not (Test-Path (Join-Path $stageDir '.git'))) {
        New-Item -ItemType Directory -Path $stageDir -Force | Out-Null
        Push-Location $stageDir
        try {
            Invoke-GitSafe @('init','-q') | Out-Null
            Invoke-GitSafe @('remote','add','origin',$cleanUrl) | Out-Null
            Invoke-GitSafe @('config','user.name','DGExterminatorPlay Autopilot') | Out-Null
            Invoke-GitSafe @('config','user.email','autopilot@dgex.local') | Out-Null
            Invoke-GitSafe @('config','core.autocrlf','false') | Out-Null
        } finally { Pop-Location }
    }

    Push-Location $stageDir
    try {
        Invoke-GitSafe @('remote','set-url','origin',$cleanUrl) | Out-Null

        # Pick base ref: target branch if exists, else BaseBranch, else dev, else master
        $baseRef = 'master'
        $lsTarget = & $git -c "credential.helper=" ls-remote --heads $remoteUrl $Branch 2>$null
        if ($lsTarget) {
            $baseRef = $Branch
        } elseif (-not [string]::IsNullOrWhiteSpace($BaseBranch) -and (& $git -c "credential.helper=" ls-remote --heads $remoteUrl $BaseBranch 2>$null)) {
            $baseRef = $BaseBranch
        } elseif (& $git -c "credential.helper=" ls-remote --heads $remoteUrl dev 2>$null) {
            $baseRef = 'dev'
        }

        Write-Host "[GitFastPush] Fetching base '$baseRef'..." -ForegroundColor Cyan
        Invoke-GitSafe @('-c','credential.helper=','fetch','--depth','1',$remoteUrl,"+refs/heads/${baseRef}:refs/remotes/origin/${baseRef}") | Out-Null
        Invoke-GitSafe @('checkout','-B',$Branch,"refs/remotes/origin/${baseRef}",'-q') | Out-Null

        # 1) All Scripts/*.lua
        $dstScripts = Join-Path $stageDir 'Scripts'
        New-Item -ItemType Directory -Path $dstScripts -Force | Out-Null
        $srcLuas = Get-ChildItem -Path (Join-Path $Ws 'Scripts') -Filter '*.lua' | Sort-Object Name
        $srcLuaSet = @{}
        foreach ($f in $srcLuas) {
            $srcLuaSet[$f.Name] = $true
            Copy-Item $f.FullName (Join-Path $dstScripts $f.Name) -Force
        }
        Get-ChildItem -Path $dstScripts -Filter '*.lua' -ErrorAction SilentlyContinue | ForEach-Object {
            if (-not $srcLuaSet.ContainsKey($_.Name)) { Remove-Item $_.FullName -Force }
        }

        # 2) Top-level safe scripts & docs (strictly exclude latest.json & gitee_config.json)
        foreach ($top in @('AGENTS.md','deploy.ps1','launch_dual_test.ps1','installer_template.bat','HANDOFF.md','enabled.txt','maps_support.md')) {
            $sp = Join-Path $Ws $top
            if (Test-Path $sp) { Copy-Item $sp (Join-Path $stageDir $top) -Force }
        }

        # 3) Safe tests/ scripts & docs (so PC2 3090 can run exact tests for this commit!)
        $dstTests = Join-Path $stageDir 'tests'
        New-Item -ItemType Directory -Path $dstTests -Force | Out-Null
        $srcTestSet = @{}
        Get-ChildItem -Path $TestsDir -File | Where-Object {
            ($_.Extension -in @('.ps1','.md')) -and ($_.Name -notmatch 'gitee_config|secret|token')
        } | ForEach-Object {
            $srcTestSet[$_.Name] = $true
            Copy-Item $_.FullName (Join-Path $dstTests $_.Name) -Force
        }
        Get-ChildItem -Path $dstTests -File -ErrorAction SilentlyContinue | Where-Object {
            $_.Extension -in @('.ps1','.md')
        } | ForEach-Object {
            if (-not $srcTestSet.ContainsKey($_.Name)) { Remove-Item $_.FullName -Force }
        }

        # 4) tests/DualAutoQA/Scripts/main.lua
        $qaMain = Join-Path $TestsDir 'DualAutoQA\Scripts\main.lua'
        if (Test-Path $qaMain) {
            $dstQa = Join-Path $stageDir 'tests\DualAutoQA\Scripts'
            New-Item -ItemType Directory -Path $dstQa -Force | Out-Null
            Copy-Item $qaMain (Join-Path $dstQa 'main.lua') -Force
        }

        # 5) tests/autopilot/, tests/pc2_qa_node/ & tests/archive/ (ONLY .ps1 & .md — NEVER .lock, .json, .git_staging!)
        foreach ($sub in @('autopilot','pc2_qa_node','archive')) {
            $srcSub = Join-Path $TestsDir $sub
            if (Test-Path $srcSub) {
                $dstSub = Join-Path $dstTests $sub
                New-Item -ItemType Directory -Path $dstSub -Force | Out-Null
                $subSet = @{}
                Get-ChildItem -Path $srcSub -File | Where-Object { $_.Extension -in @('.ps1','.md') } | ForEach-Object {
                    $subSet[$_.Name] = $true
                    Copy-Item $_.FullName (Join-Path $dstSub $_.Name) -Force
                }
                Get-ChildItem -Path $dstSub -File -ErrorAction SilentlyContinue | Where-Object {
                    $_.Extension -in @('.ps1','.md')
                } | ForEach-Object {
                    if (-not $subSet.ContainsKey($_.Name)) { Remove-Item $_.FullName -Force }
                }
            }
        }

        # Hard security guard: remove any runtime/secret files if accidentally present
        foreach ($forbid in @('gitee_config.json','tests/autopilot/AUTOPILOT.lock','tests/pc2_qa_node/pc2_local.json','tests/pc2_qa_node/pc2_tested_state.json')) {
            $fp = Join-Path $stageDir ($forbid -replace '/', '\')
            if (Test-Path $fp) { Remove-Item $fp -Force -ErrorAction SilentlyContinue }
        }

        & $git add -A -- Scripts AGENTS.md deploy.ps1 launch_dual_test.ps1 installer_template.bat HANDOFF.md enabled.txt maps_support.md tests 2>$null
        & $git reset -- latest.json gitee_config.json 2>$null

        $staged = & $git diff --cached --name-only
        if (-not $staged) {
            $headSha = (& $git rev-parse HEAD).Trim()
            Write-Host "[GitFastPush] No changes to commit on '$Branch' ($($headSha.Substring(0,8)))." -ForegroundColor Yellow
        } else {
            $commitMsg = if ([string]::IsNullOrWhiteSpace($Message)) { "Update $Branch" } else { $Message }
            Invoke-GitSafe @('commit','-q','-m',$commitMsg) | Out-Null
            $headSha = (& $git rev-parse HEAD).Trim()
            Write-Host "[GitFastPush] Committed $(@($staged).Count) file(s) -> $($headSha.Substring(0,8))" -ForegroundColor Green
        }

        Invoke-GitSafe @('-c','credential.helper=','push','-q',$remoteUrl,"refs/heads/${Branch}:refs/heads/${Branch}") | Out-Null
        if (-not [string]::IsNullOrWhiteSpace($Tag)) {
            Invoke-GitSafe @('tag','-f',$Tag,'HEAD') | Out-Null
            Invoke-GitSafe @('-c','credential.helper=','push','-q','-f',$remoteUrl,"refs/tags/${Tag}") | Out-Null
            Write-Host "[GitFastPush] Tagged '$Tag' -> $($headSha.Substring(0,8))" -ForegroundColor Cyan
        }
        Write-Host "[OK] Fast-pushed '$Branch' (1 atomic commit, HEAD=$headSha, tag=$Tag) -> https://gitee.com/$Owner/$Repo/tree/$Branch" -ForegroundColor Green
        return [PSCustomObject]@{
            Branch       = $Branch
            Tag          = $Tag
            ChangedCount = @($staged).Count
            CommitSha    = $headSha
            Url          = "https://gitee.com/$Owner/$Repo/tree/$Branch"
        }
    } finally { Pop-Location }
} finally {
    if (Test-Path $askPassFile) { Remove-Item $askPassFile -Force -ErrorAction SilentlyContinue }
    $env:GIT_ASKPASS = $oldAskPass
    $env:GIT_TERMINAL_PROMPT = $oldPrompt
}
