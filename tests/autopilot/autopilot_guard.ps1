param(
    [Parameter(Mandatory=$true)]
    [ValidateSet('status','acquire','release','verify-only','sync-dualtest')]
    [string]$Action,
    [string]$TaskName = 'hourly-iteration',
    [int]$StaleMinutes = 90,
    [switch]$ForceStale
)

Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
$ErrorActionPreference = 'Stop'

$AutopilotDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$TestsDir     = Split-Path -Parent $AutopilotDir
$Ws           = Split-Path -Parent $TestsDir
$SrcScripts   = Join-Path $Ws 'Scripts'
$LockFile     = Join-Path $AutopilotDir 'AUTOPILOT.lock'
$MirrorRoot   = 'F:\DumpsterGangTools\DualTest'
$SteamGameDir = 'F:\Program Files (x86)\Steam\steamapps\common\Dumpster Gang'
$SteamConfig  = Join-Path $SteamGameDir 'RaccoonGame\Binaries\Win64\ue4ss\Mods\DGExterminatorPlay\Scripts\config.lua'
$Utf8NoBom    = New-Object System.Text.UTF8Encoding($false)

function Read-ConfigMeta {
    param([string]$CfgPath)
    if (-not (Test-Path $CfgPath)) { return @{ Version = 'missing'; Proto = 0 } }
    $txt = [System.IO.File]::ReadAllText($CfgPath, [System.Text.Encoding]::UTF8)
    $ver = if ($txt -match 'version\s*=\s*"([^"]+)"') { $Matches[1] } else { 'unknown' }
    $pro = if ($txt -match 'protocolVersion\s*=\s*(\d+)') { [int]$Matches[1] } else { 0 }
    return @{ Version = $ver; Proto = $pro }
}

function Get-EnvProbe {
    $now = Get-Date
    # 1. Lock state
    $lockState = 'FREE'
    $lockObj = $null
    $lockAgeMin = 0.0
    if (Test-Path $LockFile) {
        try {
            $lockObj = [System.IO.File]::ReadAllText($LockFile, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
            $started = [DateTime]::Parse($lockObj.startedAt)
            $lockAgeMin = [Math]::Round(($now - $started).TotalMinutes, 1)
            if ($lockAgeMin -ge $StaleMinutes) {
                $lockState = "STALE(age=${lockAgeMin}m task=$($lockObj.taskName))"
            } else {
                $lockState = "ACTIVE(age=${lockAgeMin}m task=$($lockObj.taskName) runId=$($lockObj.runId))"
            }
        } catch {
            $lockState = 'STALE(corrupt)'
        }
    }

    # 2. Codex CLI worker busy?
    # Exclude Codex Desktop App (ChatGPT.exe) resident daemons (app-server / exec-server / mcp-server)
    # so having the Codex desktop app open never false-triggers SKIP_BUSY overnight.
    $codexWorkerProcs = @()
    $codexDaemonProcs = @()
    $wmiProcs = @(Get-CimInstance Win32_Process -Filter "Name='codex.exe' OR Name='codex-code-mode-host.exe' OR Name='powershell.exe' OR Name='pwsh.exe'" -ErrorAction SilentlyContinue)
    $procCmdByPid = @{}
    foreach ($wp in $wmiProcs) {
        $procCmdByPid[[int]$wp.ProcessId] = if ($wp.CommandLine) { [string]$wp.CommandLine } else { '' }
    }
    $desktopParentPids = @{}
    foreach ($cp in @(Get-Process -Name 'ChatGPT' -ErrorAction SilentlyContinue)) {
        $desktopParentPids[[int]$cp.Id] = $true
    }
    $daemonPidSet = @{}
    foreach ($wp in $wmiProcs) {
        if ($wp.Name -ine 'codex.exe') { continue }
        $pidInt = [int]$wp.ProcessId
        $cmd = $procCmdByPid[$pidInt]
        $isDaemonCmd = ($cmd -match '(?i)(^|\s)(app-server|exec-server|mcp-server)(\s|$)')
        $isExecCmd   = ($cmd -match '(?i)(^|\s)exec(\s|$)')
        $parentIsDesktop = $desktopParentPids.ContainsKey([int]$wp.ParentProcessId)
        if ($isDaemonCmd -or ($parentIsDesktop -and -not $isExecCmd)) {
            $codexDaemonProcs += $wp
            $daemonPidSet[$pidInt] = $true
        } else {
            $codexWorkerProcs += $wp
        }
    }
    foreach ($wp in $wmiProcs) {
        $pidInt = [int]$wp.ProcessId
        $cmd = $procCmdByPid[$pidInt]
        if ($wp.Name -ieq 'codex-code-mode-host.exe') {
            $ppid = [int]$wp.ParentProcessId
            if ($daemonPidSet.ContainsKey($ppid) -or $desktopParentPids.ContainsKey($ppid)) {
                $codexDaemonProcs += $wp
            } else {
                $codexWorkerProcs += $wp
            }
        } elseif ($wp.Name -imatch '^(powershell|pwsh)\.exe$') {
            if ($pidInt -ne $PID -and ($cmd -match '(?i)codex_worker\.ps1' -or $cmd -match '(?i)autopilot_exec\.ps1.*-Op\s+codex\b')) {
                $codexWorkerProcs += $wp
            }
        }
    }
    $codexBusy = ($codexWorkerProcs.Count -gt 0)

    # 3. Game processes: separate DualTest mirrors vs user's real Steam game
    $dualProcs = @()
    $steamGameProcs = @()
    $gameProcs = @(Get-Process -Name 'RaccoonGame-Win64-Shipping' -ErrorAction SilentlyContinue)
    foreach ($gp in $gameProcs) {
        $p = ''
        try { $p = $gp.Path } catch {}
        if ($p -and $p.StartsWith($MirrorRoot, [System.StringComparison]::OrdinalIgnoreCase)) {
            $dualProcs += $gp
        } else {
            $steamGameProcs += $gp
        }
    }
    $dualBusy = ($dualProcs.Count -gt 0)
    $steamGameRunning = ($steamGameProcs.Count -gt 0)
    $steamClientRunning = (@(Get-Process -Name 'steam' -ErrorAction SilentlyContinue).Count -gt 0)

    # 4. Recent workspace Lua or codex_runs modification within 5 min (sibling multi-pass gap guard)
    $recentEdit = $false
    $recentFile = ''
    $newestLua = Get-ChildItem -Path $SrcScripts -Filter '*.lua' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($newestLua -and (($now - $newestLua.LastWriteTime).TotalMinutes -lt 5.0)) {
        $recentEdit = $true
        $recentFile = "$($newestLua.Name)@$($newestLua.LastWriteTime.ToString('HH:mm:ss'))"
    }
    if (-not $recentEdit) {
        $codexRunsDir = Join-Path $TestsDir 'codex_runs'
        if (Test-Path $codexRunsDir) {
            $newestRun = Get-ChildItem -Path $codexRunsDir -Directory -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
            if ($newestRun -and (($now - $newestRun.LastWriteTime).TotalMinutes -lt 5.0)) {
                $recentEdit = $true
                $recentFile = "codex_runs/$($newestRun.Name)@$($newestRun.LastWriteTime.ToString('HH:mm:ss'))"
            }
        }
    }

    # 5. Sibling V110 refactor tracker check (if still in_progress)
    $v110Path = Join-Path $TestsDir 'V110_REFACTOR_PROGRESS.md'
    $siblingInProgress = $false
    if (Test-Path $v110Path) {
        $v110Txt = [System.IO.File]::ReadAllText($v110Path, [System.Text.Encoding]::UTF8)
        if ($v110Txt -match '\|\s*`in_progress`\s*\|') { $siblingInProgress = $true }
    }

    $wsMeta = Read-ConfigMeta (Join-Path $SrcScripts 'config.lua')
    $stMeta = Read-ConfigMeta $SteamConfig

    $mode = 'PROCEED'
    if ($lockState -like 'ACTIVE*' -or $codexBusy -or $dualBusy -or $recentEdit) {
        $mode = 'SKIP_BUSY'
    } elseif ($steamGameRunning) {
        $mode = 'READONLY_PLAN_ONLY'
    }

    return [PSCustomObject]@{
        LockState          = $lockState
        LockObj            = $lockObj
        CodexBusy          = $codexBusy
        CodexPids          = (($codexWorkerProcs | ForEach-Object { $_.ProcessId }) -join ',')
        CodexDaemonPids    = (($codexDaemonProcs | ForEach-Object { $_.ProcessId }) -join ',')
        DualTestBusy       = $dualBusy
        SteamGameRunning   = $steamGameRunning
        SteamClientRunning = $steamClientRunning
        RecentLuaEdit      = $recentEdit
        RecentLuaFile      = $recentFile
        SiblingV110Active  = $siblingInProgress
        WorkspaceVersion   = $wsMeta.Version
        WorkspaceProto     = $wsMeta.Proto
        SteamDirVersion    = $stMeta.Version
        RecommendedMode    = $mode
    }
}

function Invoke-StaticVerifyOnly {
    $wsMeta = Read-ConfigMeta (Join-Path $SrcScripts 'config.lua')
    Write-Host ("==== Autopilot Verify-Only (NO Steam sync) | v{0} (proto={1}) ====" -f $wsMeta.Version, $wsMeta.Proto) -ForegroundColor Cyan

    $luaFiles = Get-ChildItem -Path $SrcScripts -Filter '*.lua' | Sort-Object Name
    if ($luaFiles.Count -lt 16) {
        throw "Expected at least 16 .lua scripts, found $($luaFiles.Count)"
    }

    $forbiddenPatterns = @(
        @{ Name = 'FindAllOf("Actor")'; Pattern = 'FindAllOf\s*\(\s*["'']Actor["'']\s*\)' },
        @{ Name = 'IsHoldingThrowableItem_Int'; Pattern = '\bIsHoldingThrowableItem_Int\b' },
        @{ Name = 'SpawnThrowItem'; Pattern = '\bSpawnThrowItem\b' },
        @{ Name = 'LineTraceSingle'; Pattern = '\bLineTraceSingle\b' }
    )

    $failed = $false
    foreach ($f in $luaFiles) {
        $raw = [System.IO.File]::ReadAllBytes($f.FullName)
        $hasBom = ($raw.Length -ge 3 -and $raw[0] -eq 0xEF -and $raw[1] -eq 0xBB -and $raw[2] -eq 0xBF)

        $text = [System.IO.File]::ReadAllText($f.FullName, [System.Text.Encoding]::UTF8)
        $len = $text.Length
        $i = 0; $depth = 0; $parens = 0; $braces = 0; $brackets = 0
        $codeOnly = New-Object System.Text.StringBuilder

        while ($i -lt $len) {
            $ch = $text[$i]
            if ($ch -eq '-' -and ($i + 1) -lt $len -and $text[$i + 1] -eq '-') {
                $i += 2
                if ($i -lt $len -and $text[$i] -eq '[') {
                    $eq = 0; $j = $i + 1
                    while ($j -lt $len -and $text[$j] -eq '=') { $eq++; $j++ }
                    if ($j -lt $len -and $text[$j] -eq '[') {
                        $closeTag = ']' + ('=' * $eq) + ']'
                        $endIdx = $text.IndexOf($closeTag, $j + 1, [System.StringComparison]::Ordinal)
                        if ($endIdx -lt 0) { throw "Unclosed long comment in $($f.Name)" }
                        $i = $endIdx + $closeTag.Length
                        continue
                    }
                }
                while ($i -lt $len -and $text[$i] -ne "`n") { $i++ }
                [void]$codeOnly.Append("`n")
                continue
            }
            if ($ch -eq '[') {
                $eq = 0; $j = $i + 1
                while ($j -lt $len -and $text[$j] -eq '=') { $eq++; $j++ }
                if ($j -lt $len -and $text[$j] -eq '[') {
                    $closeTag = ']' + ('=' * $eq) + ']'
                    $endIdx = $text.IndexOf($closeTag, $j + 1, [System.StringComparison]::Ordinal)
                    if ($endIdx -lt 0) { throw "Unclosed long string in $($f.Name)" }
                    $i = $endIdx + $closeTag.Length
                    [void]$codeOnly.Append('""')
                    continue
                }
            }
            if ($ch -eq '"' -or $ch -eq "'") {
                $quote = $ch; $start = $i; $i++
                while ($i -lt $len) {
                    $c = $text[$i]
                    if ($c -eq '\') { $i += 2; continue }
                    if ($c -eq $quote) { $i++; break }
                    $i++
                }
                [void]$codeOnly.Append($text.Substring($start, $i - $start))
                continue
            }
            if ($ch -eq '(') { $parens++ }
            elseif ($ch -eq ')') { $parens-- }
            elseif ($ch -eq '{') { $braces++ }
            elseif ($ch -eq '}') { $braces-- }
            elseif ($ch -eq '[') { $brackets++ }
            elseif ($ch -eq ']') { $brackets-- }

            if ($ch -match '[A-Za-z_]') {
                $start = $i
                while ($i -lt $len -and $text[$i] -match '[A-Za-z0-9_]') { $i++ }
                $word = $text.Substring($start, $i - $start)
                [void]$codeOnly.Append($word)
                $p = $start - 1
                while ($p -ge 0 -and ($text[$p] -eq ' ' -or $text[$p] -eq "`t")) { $p-- }
                $isMember = ($p -ge 0 -and ($text[$p] -eq '.' -or $text[$p] -eq ':'))
                if (-not $isMember) {
                    if ($word -eq 'function' -or $word -eq 'if' -or $word -eq 'do' -or $word -eq 'repeat') { $depth++ }
                    elseif ($word -eq 'end' -or $word -eq 'until') { $depth-- }
                }
                continue
            }
            [void]$codeOnly.Append($ch)
            $i++
        }

        $codeStr = $codeOnly.ToString()
        $badHits = @()
        foreach ($fp in $forbiddenPatterns) {
            if ($codeStr -match $fp.Pattern) { $badHits += $fp.Name }
        }
        if ($f.Name -ne 'dualtest.lua' -and $codeStr -match '\bLoopAsync\s*\(') {
            $badHits += 'LoopAsync'
        }
        if ($hasBom) { $badHits += 'UTF8-BOM' }

        $ok = ($depth -eq 0 -and $parens -eq 0 -and $braces -eq 0 -and $brackets -eq 0 -and $badHits.Count -eq 0)
        $st = if ($ok) { 'OK' } else { 'FAIL' }
        Write-Host ("  [{0}] {1,-20} depth={2} parens={3} braces={4} brackets={5} issues=[{6}]" -f $st, $f.Name, $depth, $parens, $braces, $brackets, ($badHits -join ', '))
        if (-not $ok) { $failed = $true }
    }

    if ($wsMeta.Proto -gt 0 -and ($wsMeta.Proto -lt 1 -or $wsMeta.Proto -gt 359)) {
        Write-Host "  [FAIL] protocolVersion out of range (1..359): $($wsMeta.Proto)" -ForegroundColor Red
        $failed = $true
    }
    if ($failed) { throw "Verify-Only FAILED!" }
    Write-Host "[OK] Verify-Only PASSED ($($luaFiles.Count) scripts, Steam game directory untouched)." -ForegroundColor Green
}

switch ($Action) {
    'status' {
        $p = Get-EnvProbe
        Write-Host "LOCK_STATE=$($p.LockState)"
        Write-Host "CODEX_BUSY=$($p.CodexBusy) PIDS=$($p.CodexPids) DAEMON_PIDS=$($p.CodexDaemonPids)"
        Write-Host "DUALTEST_BUSY=$($p.DualTestBusy)"
        Write-Host "STEAM_GAME_RUNNING=$($p.SteamGameRunning)"
        Write-Host "STEAM_CLIENT_RUNNING=$($p.SteamClientRunning)"
        Write-Host "RECENT_LUA_EDIT=$($p.RecentLuaEdit) FILE=$($p.RecentLuaFile)"
        Write-Host "SIBLING_V110_IN_PROGRESS=$($p.SiblingV110Active)"
        Write-Host "WORKSPACE_VERSION=$($p.WorkspaceVersion) PROTO=$($p.WorkspaceProto)"
        Write-Host "STEAM_DIR_VERSION=$($p.SteamDirVersion)"
        Write-Host "RECOMMENDED_MODE=$($p.RecommendedMode)"
    }
    'acquire' {
        $p = Get-EnvProbe
        if ($p.CodexBusy) {
            Write-Host "[BUSY] Active Codex process detected (PIDs=$($p.CodexPids)). Refusing to acquire lock." -ForegroundColor Yellow
            exit 2
        }
        if ($p.DualTestBusy) {
            Write-Host "[BUSY] Active DualTest game mirror detected. Refusing to acquire lock." -ForegroundColor Yellow
            exit 2
        }
        if ($p.RecentLuaEdit) {
            Write-Host "[BUSY] Workspace Lua/codex_runs edited <5m ago ($($p.RecentLuaFile)). Refusing to acquire lock." -ForegroundColor Yellow
            exit 2
        }
        if ($p.LockState -like 'ACTIVE*') {
            Write-Host "[BUSY] Existing active autopilot lock: $($p.LockState). Refusing to acquire." -ForegroundColor Yellow
            exit 2
        }
        if ($p.LockState -like 'STALE*') {
            if (-not $ForceStale) {
                Write-Host "[STALE] Removing stale lock: $($p.LockState)" -ForegroundColor Yellow
            }
            Remove-Item $LockFile -Force -ErrorAction SilentlyContinue
        }
        $runId = (Get-Date -Format 'yyyyMMdd_HHmmss') + '_' + ([Guid]::NewGuid().ToString('N').Substring(0,6))
        $obj = @{
            runId      = $runId
            startedAt  = (Get-Date -Format 'o')
            taskName   = $TaskName
            pid        = $PID
            wsVersion  = $p.WorkspaceVersion
        }
        [System.IO.File]::WriteAllText($LockFile, ($obj | ConvertTo-Json -Depth 3), $Utf8NoBom)
        Write-Host "[LOCKED] runId=$runId task=$TaskName steamGameRunning=$($p.SteamGameRunning) recommendedMode=$($p.RecommendedMode)" -ForegroundColor Green
    }
    'release' {
        if (Test-Path $LockFile) {
            Remove-Item $LockFile -Force -ErrorAction SilentlyContinue
            Write-Host "[RELEASED] Removed $LockFile" -ForegroundColor Green
        } else {
            Write-Host "[RELEASED] No lock file present." -ForegroundColor Gray
        }
    }
    'verify-only' {
        Invoke-StaticVerifyOnly
    }
    'sync-dualtest' {
        Invoke-StaticVerifyOnly
        $luaFiles = Get-ChildItem -Path $SrcScripts -Filter '*.lua' | Sort-Object Name
        $srcNames = @{}
        foreach ($lf in $luaFiles) { $srcNames[$lf.Name] = $true }
        foreach ($role in @('Host','Client','Client2','Client3')) {
            $roleRoot = Join-Path $MirrorRoot $role
            if (-not (Test-Path $roleRoot)) { continue }
            $dstDir = Join-Path $roleRoot 'RaccoonGame\Binaries\Win64\ue4ss\Mods\DGExterminatorPlay\Scripts'
            New-Item -ItemType Directory -Path $dstDir -Force | Out-Null
            # Clean stale lua files in mirror that no longer exist in workspace
            Get-ChildItem -Path $dstDir -Filter '*.lua' -ErrorAction SilentlyContinue | ForEach-Object {
                if (-not $srcNames.ContainsKey($_.Name)) {
                    Remove-Item $_.FullName -Force -ErrorAction SilentlyContinue
                }
            }
            foreach ($lf in $luaFiles) {
                $dst = Join-Path $dstDir $lf.Name
                Copy-Item -Path $lf.FullName -Destination $dst -Force
                $h1 = (Get-FileHash -Path $lf.FullName -Algorithm SHA256).Hash
                $h2 = (Get-FileHash -Path $dst -Algorithm SHA256).Hash
                if ($h1 -ne $h2) { throw "DualTest mirror SHA-256 mismatch: $role/$($lf.Name)" }
            }
            Write-Host "[OK] Synced $($luaFiles.Count) scripts to DualTest\$role (SHA-256 matched; Steam untouched)." -ForegroundColor Green
        }
    }
}
