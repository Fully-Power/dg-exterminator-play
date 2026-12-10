param(
    [ValidateSet('poll','run-branch','publish-verdict','status')]
    [string]$Action = 'poll',
    [string]$Branch = '',
    [ValidateSet('standard','full','1v3','120ms')]
    [string]$Profile = 'standard',
    [string]$VerdictFile = '',
    [string]$VerdictBranch = '',
    [string]$VerdictSha = ''
)

Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$NodeDir    = Split-Path -Parent $MyInvocation.MyCommand.Path
$TestsDir   = Split-Path -Parent $NodeDir
$Ws         = Split-Path -Parent $TestsDir
$LocalCfgF  = Join-Path $NodeDir 'pc2_local.json'
$StateFile  = Join-Path $NodeDir 'pc2_tested_state.json'
$GiteeCfgF  = Join-Path $Ws 'gitee_config.json'
$Utf8NoBom  = New-Object System.Text.UTF8Encoding($false)

function Load-JsonOrNull {
    param([string]$Path)
    if (-not (Test-Path $Path)) { return $null }
    return ([System.IO.File]::ReadAllText($Path, [System.Text.Encoding]::UTF8) | ConvertFrom-Json)
}

function Save-Json {
    param([string]$Path, $Obj)
    [System.IO.File]::WriteAllText($Path, ($Obj | ConvertTo-Json -Depth 6), $Utf8NoBom)
}

$gCfg = Load-JsonOrNull $GiteeCfgF
$Owner = if ($gCfg) { $gCfg.owner.Trim().ToLower() } else { 'jqpl' }
$Repo  = if ($gCfg) { $gCfg.repo.Trim() } else { 'dg-exterminator-play' }
$Token = if ($gCfg) { $gCfg.token.Trim() } else { '' }
$ApiBase = "https://gitee.com/api/v5/repos/$Owner/$Repo"

function Get-RemoteTestBranches {
    $uri = "$ApiBase/branches?per_page=100"
    if (-not [string]::IsNullOrWhiteSpace($Token)) {
        $uri += "&access_token=$([Uri]::EscapeDataString($Token))"
    }
    $branches = Invoke-RestMethod -Uri $uri -Method Get -TimeoutSec 20
    $list = @()
    foreach ($b in $branches) {
        if ($b.name -eq 'dev') {
            # Unified development trunk is ALWAYS highest priority target!
            $list += [PSCustomObject]@{
                Name     = 'dev'
                Sha      = $b.commit.sha
                ShortSha = $b.commit.sha.Substring(0, 8)
                SortKey  = 999999999
            }
        } elseif ($b.name -match '^v([0-9]+)\.([0-9]+)(?:\.([0-9]+))?-(test|rc)$') {
            $maj = [int]$Matches[1]
            $minRaw = $Matches[2]
            $patRaw = $Matches[3]
            if ([string]::IsNullOrEmpty($patRaw) -and $minRaw.StartsWith('0')) {
                $min = 0
                $pat = [int]$minRaw
            } else {
                $min = [int]$minRaw
                $pat = if ($patRaw) { [int]$patRaw } else { 0 }
            }
            $list += [PSCustomObject]@{
                Name     = $b.name
                Sha      = $b.commit.sha
                ShortSha = $b.commit.sha.Substring(0, 8)
                SortKey  = ($maj * 1000000 + $min * 1000 + $pat)
            }
        }
    }
    return @($list | Sort-Object SortKey -Descending)
}

function Get-State {
    $st = Load-JsonOrNull $StateFile
    if (-not $st) { return [PSCustomObject]@{ tested = @{} } }
    $ht = @{}
    if ($st.tested) {
        $st.tested.PSObject.Properties | ForEach-Object { $ht[$_.Name] = $_.Value }
    }
    return [PSCustomObject]@{ tested = $ht }
}

function Get-GitExe {
    $c = Get-Command git -ErrorAction SilentlyContinue
    if ($c) { return $c.Source }
    if (Test-Path 'C:\Program Files\Git\cmd\git.exe') { return 'C:\Program Files\Git\cmd\git.exe' }
    return $null
}

switch ($Action) {
    'status' {
        $local = Load-JsonOrNull $LocalCfgF
        $st = Get-State
        $branches = Get-RemoteTestBranches
        $latest = $branches | Select-Object -First 1
        $untested = @()
        foreach ($b in $branches | Select-Object -First 5) {
            $rec = $st.tested[$b.Name]
            if (-not $rec -or $rec.sha -ne $b.Sha) {
                $untested += "$($b.Name)@$($b.ShortSha)"
            }
        }
        Write-Host "PC2_CONFIGURED=$($null -ne $local)"
        Write-Host "GIT_AVAILABLE=$($null -ne (Get-GitExe))"
        Write-Host "STEAM_RUNNING=$((@(Get-Process -Name 'steam' -ErrorAction SilentlyContinue).Count) -gt 0)"
        Write-Host "LATEST_TEST_BRANCH=$(if($latest){"$($latest.Name)@$($latest.ShortSha)"}else{'none'})"
        Write-Host "UNTESTED_TOP5=$($untested -join ',')"
    }

    'poll' {
        $st = Get-State
        $branches = Get-RemoteTestBranches
        if ($branches.Count -eq 0) {
            Write-Host "POLL_RESULT=NO_TEST_BRANCHES"
            exit 0
        }
        $latest = $branches[0]
        $prev = $st.tested[$latest.Name]
        if ($prev -and $prev.sha -eq $latest.Sha) {
            Write-Host "POLL_RESULT=UP_TO_DATE branch=$($latest.Name) sha=$($latest.ShortSha) verdict=$($prev.verdict)"
            exit 0
        }
        Write-Host "POLL_RESULT=NEW_TARGET branch=$($latest.Name) sha=$($latest.Sha) shortSha=$($latest.ShortSha)"
    }

    'run-branch' {
        if ([string]::IsNullOrWhiteSpace($Branch)) {
            $branches = Get-RemoteTestBranches
            if ($branches.Count -eq 0) { throw "No v*-test branches found on remote." }
            $Branch = $branches[0].Name
        }
        $local = Load-JsonOrNull $LocalCfgF
        if (-not $local) { throw "Missing $LocalCfgF. Run pc2_bootstrap.ps1 first!" }
        $git = Get-GitExe
        if (-not $git) { throw "Git not installed! Install Git for Windows first." }

        $qaRepoDir = Join-Path $NodeDir 'qa_checkout'
        $repoUrl = "https://gitee.com/$Owner/$Repo.git"
        if (-not (Test-Path (Join-Path $qaRepoDir '.git'))) {
            Write-Host "[Git] Cloning $repoUrl into $qaRepoDir ..." -ForegroundColor Cyan
            & $git clone --no-checkout $repoUrl $qaRepoDir
        }
        Push-Location $qaRepoDir
        try {
            & $git fetch origin $Branch --depth 1
            & $git checkout -f FETCH_HEAD
            $sha = (& $git rev-parse HEAD).Trim()
            $shortSha = $sha.Substring(0, 8)
            Write-Host "[Git] Checked out $Branch @ $shortSha" -ForegroundColor Green
        } finally {
            Pop-Location
        }

        # Sync ONLY into PC2's DualTest mirrors (NEVER touch PC2's Steam game dir!)
        $srcScripts = Join-Path $qaRepoDir 'Scripts'
        if (-not (Test-Path $srcScripts)) { throw "Branch $Branch does not contain Scripts/ directory!" }
        $luaFiles = Get-ChildItem -Path $srcScripts -Filter '*.lua' | Sort-Object Name
        $srcNames = @{}
        foreach ($lf in $luaFiles) { $srcNames[$lf.Name] = $true }
        foreach ($role in $local.instanceRoles) {
            $dstDir = Join-Path $local.mirrorRoot "$role\RaccoonGame\Binaries\Win64\ue4ss\Mods\DGExterminatorPlay\Scripts"
            New-Item -ItemType Directory -Path $dstDir -Force | Out-Null
            Get-ChildItem -Path $dstDir -Filter '*.lua' -ErrorAction SilentlyContinue | ForEach-Object {
                if (-not $srcNames.ContainsKey($_.Name)) { Remove-Item $_.FullName -Force -ErrorAction SilentlyContinue }
            }
            foreach ($lf in $luaFiles) {
                Copy-Item $lf.FullName (Join-Path $dstDir $lf.Name) -Force
            }
            Write-Host "[Sync] Updated DualTest\$role with $($luaFiles.Count) scripts from $Branch@$shortSha" -ForegroundColor Green
        }

        # Auto-rewrite hardcoded PC1 F:\ paths inside PC2's isolated qa_checkout test scripts so PC2 works on ANY drive (e.g. G:\)!
        $clumsyDirLocal = if ($local.clumsyPath -and (Test-Path $local.clumsyPath)) { Split-Path -Parent $local.clumsyPath } else { '' }
        $rewriteTargets = @()
        foreach ($topPs in @('deploy.ps1','launch_dual_test.ps1')) {
            $tp = Join-Path $qaRepoDir $topPs
            if (Test-Path $tp) { $rewriteTargets += Get-Item $tp }
        }
        $qaTestsDir = Join-Path $qaRepoDir 'tests'
        if (Test-Path $qaTestsDir) {
            $rewriteTargets += Get-ChildItem -Path $qaTestsDir -Filter '*.ps1' -File -ErrorAction SilentlyContinue
        }
        $rewrittenCnt = 0
        foreach ($tf in $rewriteTargets) {
            $raw = [System.IO.File]::ReadAllText($tf.FullName, [System.Text.Encoding]::UTF8)
            $upd = $raw.Replace('F:\DumpsterGangTools\DualTest', $local.mirrorRoot)
            $upd = $upd.Replace('F:\Program Files (x86)\Steam\steamapps\common\Dumpster Gang', $local.steamGameRoot)
            if (-not [string]::IsNullOrWhiteSpace($clumsyDirLocal)) {
                $upd = $upd.Replace('F:\DumpsterGangTools\clumsy', $clumsyDirLocal)
            }
            if ($upd -ne $raw) {
                $encOut = if ($tf.Extension -ieq '.ps1') { New-Object System.Text.UTF8Encoding($true) } else { $Utf8NoBom }
                [System.IO.File]::WriteAllText($tf.FullName, $upd, $encOut)
                $rewrittenCnt++
            }
        }
        Write-Host "[Patch] Adapted $rewrittenCnt checkout test script(s) for PC2 paths (mirror=$($local.mirrorRoot), steam=$($local.steamGameRoot))." -ForegroundColor Cyan

        Write-Host "QA_CHECKOUT_READY=true branch=$Branch sha=$sha shortSha=$shortSha checkoutDir=$qaRepoDir scripts=$($luaFiles.Count) profile=$Profile"
    }

    'publish-verdict' {
        if ([string]::IsNullOrWhiteSpace($Token)) { throw "Missing Gitee token in $GiteeCfgF to publish QA verdict." }
        if (-not (Test-Path $VerdictFile)) { throw "Verdict file not found: $VerdictFile" }
        if ([string]::IsNullOrWhiteSpace($VerdictBranch) -or [string]::IsNullOrWhiteSpace($VerdictSha)) {
            throw "Specify -VerdictBranch and -VerdictSha"
        }
        $shortSha = if ($VerdictSha.Length -ge 8) { $VerdictSha.Substring(0, 8) } else { $VerdictSha }
        $qaBranch = 'qa-reports'

        # Ensure qa-reports branch exists (NEVER touches master or v*-test!)
        $exists = $false
        try {
            $null = Invoke-RestMethod -Uri "$ApiBase/branches/${qaBranch}?access_token=$([Uri]::EscapeDataString($Token))" -Method Get -TimeoutSec 20
            $exists = $true
        } catch { $exists = $false }
        if (-not $exists) {
            Write-Host "[Gitee] Creating dedicated '$qaBranch' branch from master..." -ForegroundColor Cyan
            $bodyJson = (@{ access_token = $Token; refs = 'master'; branch_name = $qaBranch } | ConvertTo-Json -Depth 3)
            $null = Invoke-RestMethod -Uri "$ApiBase/branches" -Method Post -ContentType 'application/json; charset=utf-8' -Body ([System.Text.Encoding]::UTF8.GetBytes($bodyJson)) -TimeoutSec 20
        }

        $remoteRel = "qa_reports/${VerdictBranch}_${shortSha}.md"
        $encPath = ($remoteRel.Split('/') | ForEach-Object { [Uri]::EscapeDataString($_) }) -join '/'
        $contentBytes = [System.IO.File]::ReadAllBytes($VerdictFile)
        $b64 = [Convert]::ToBase64String($contentBytes)

        # Check if file exists on qa-reports
        $existingSha = $null
        try {
            $cur = Invoke-RestMethod -Uri "$ApiBase/contents/${encPath}?ref=$qaBranch&access_token=$([Uri]::EscapeDataString($Token))" -Method Get -TimeoutSec 20
            if ($cur -and $cur.sha) { $existingSha = $cur.sha }
        } catch {}

        $msg = "QA verdict [$($env:COMPUTERNAME)]: $VerdictBranch @ $shortSha"
        if ($existingSha) {
            $bodyJson = (@{ access_token = $Token; content = $b64; sha = $existingSha; message = $msg; branch = $qaBranch } | ConvertTo-Json -Depth 4)
            $null = Invoke-RestMethod -Uri "$ApiBase/contents/$encPath" -Method Put -ContentType 'application/json; charset=utf-8' -Body ([System.Text.Encoding]::UTF8.GetBytes($bodyJson)) -TimeoutSec 30
        } else {
            $bodyJson = (@{ access_token = $Token; content = $b64; message = $msg; branch = $qaBranch } | ConvertTo-Json -Depth 4)
            $null = Invoke-RestMethod -Uri "$ApiBase/contents/$encPath" -Method Post -ContentType 'application/json; charset=utf-8' -Body ([System.Text.Encoding]::UTF8.GetBytes($bodyJson)) -TimeoutSec 30
        }

        # Update local tested state
        $st = Get-State
        $txt = [System.IO.File]::ReadAllText($VerdictFile, [System.Text.Encoding]::UTF8)
        $verdictTag = if ($txt -match 'VERDICT:\s*(PASS|FAIL|WARN)') { $Matches[1] } else { 'DONE' }
        $st.tested[$VerdictBranch] = @{
            sha       = $VerdictSha
            shortSha  = $shortSha
            verdict   = $verdictTag
            testedAt  = (Get-Date -Format 'o')
            report    = $remoteRel
        }
        Save-Json $StateFile $st
        Write-Host "[OK] Published QA verdict to https://gitee.com/$Owner/$Repo/blob/$qaBranch/$remoteRel (verdict=$verdictTag)" -ForegroundColor Green
    }
}
