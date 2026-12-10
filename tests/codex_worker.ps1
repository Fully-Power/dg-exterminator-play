param(
    [ValidateSet('ReadOnly', 'Write', 'Review')]
    [string]$Mode = 'ReadOnly',

    [string]$Prompt = '',

    [string]$BriefFile = '',

    [string[]]$AllowedFiles = @(),

    [string]$Model = '',

    [ValidateSet('', 'low', 'medium', 'high', 'xhigh')]
    [string]$ReasoningEffort = 'high',

    [string]$RunLabel = 'task',

    [int]$TimeoutSec = 600,

    [switch]$KeepDesktopPlugins,

    [switch]$Ephemeral,

    [string]$RollbackRunDir = ''
)

$ErrorActionPreference = 'Stop'

$TestsDir     = Split-Path -Parent $MyInvocation.MyCommand.Path
$WorkspaceDir = Split-Path -Parent $TestsDir
$RunsRoot     = Join-Path $TestsDir 'codex_runs'

# ------------------------------------------------------------------
# 0. Optional instant rollback from a previous run's backup folder
# ------------------------------------------------------------------
if (-not [string]::IsNullOrWhiteSpace($RollbackRunDir)) {
    $bkDir = Join-Path $RollbackRunDir 'backup'
    if (-not (Test-Path $bkDir)) {
        throw "Backup directory not found: $bkDir"
    }
    $restored = 0
    Get-ChildItem -Path $bkDir -Recurse -File | ForEach-Object {
        $rel = $_.FullName.Substring($bkDir.Length).TrimStart('\')
        $dst = Join-Path $WorkspaceDir $rel
        $dstParent = Split-Path -Parent $dst
        if (-not (Test-Path $dstParent)) {
            $null = New-Item -ItemType Directory -Path $dstParent -Force
        }
        Copy-Item -Path $_.FullName -Destination $dst -Force
        Write-Host "  [ROLLBACK] Restored $rel" -ForegroundColor Yellow
        $restored++
    }
    Write-Host "[OK] Rolled back $restored file(s) from $bkDir" -ForegroundColor Green
    exit 0
}

# ------------------------------------------------------------------
# 1. Locate codex.exe automatically
# ------------------------------------------------------------------
function Find-CodexExe {
    $cmd = Get-Command 'codex' -ErrorAction SilentlyContinue
    if ($cmd -and $cmd.Source -and (Test-Path $cmd.Source)) {
        return $cmd.Source
    }
    $candidates = @()
    $appBinRoot = Join-Path $env:LOCALAPPDATA 'OpenAI\Codex\bin'
    if (Test-Path $appBinRoot) {
        Get-ChildItem -Path $appBinRoot -Recurse -Filter 'codex.exe' -ErrorAction SilentlyContinue |
            Sort-Object LastWriteTime -Descending |
            ForEach-Object { $candidates += $_.FullName }
    }
    $sandboxBin = Join-Path $env:USERPROFILE '.codex\.sandbox-bin\codex.exe'
    if (Test-Path $sandboxBin) {
        $candidates += $sandboxBin
    }
    $winApps = Join-Path $env:ProgramFiles 'WindowsApps'
    if (Test-Path $winApps) {
        Get-ChildItem -Path $winApps -Directory -Filter 'OpenAI.Codex_*' -ErrorAction SilentlyContinue |
            Sort-Object Name -Descending |
            ForEach-Object {
                $p = Join-Path $_.FullName 'app\resources\codex.exe'
                if (Test-Path $p) { $candidates += $p }
            }
    }
    foreach ($c in $candidates) {
        if (Test-Path $c) { return $c }
    }
    throw 'codex.exe not found! Please install Codex CLI or Codex Desktop app and sign in.'
}

$CodexExe = Find-CodexExe
$CodexVer = (& $CodexExe --version 2>&1 | Out-String).Trim()

# ------------------------------------------------------------------
# 2. Read prompt text (UTF-8) and prepare run directory
# ------------------------------------------------------------------
if (-not [string]::IsNullOrWhiteSpace($BriefFile)) {
    if (-not (Test-Path $BriefFile)) { throw "BriefFile not found: $BriefFile" }
    $Prompt = [System.IO.File]::ReadAllText($BriefFile, [System.Text.Encoding]::UTF8)
}
if ([string]::IsNullOrWhiteSpace($Prompt)) {
    throw 'Provide either -Prompt or -BriefFile.'
}

# Normalize AllowedFiles to forward-slash relative paths
$normAllowed = @()
foreach ($af in $AllowedFiles) {
    foreach ($part in ($af -split ',')) {
        $t = ($part.Trim() -replace '\\', '/').TrimStart('/')
        if ($t.Length -gt 0) { $normAllowed += $t }
    }
}

$safeLabel = ($RunLabel -replace '[^a-zA-Z0-9_\-]', '_')
$stamp     = Get-Date -Format 'yyyyMMdd_HHmmss'
$RunDir    = Join-Path $RunsRoot ("{0}_{1}_{2}" -f $stamp, $Mode, $safeLabel)
$BackupDir = Join-Path $RunDir 'backup'
$null      = New-Item -ItemType Directory -Path $BackupDir -Force

# ------------------------------------------------------------------
# 3. Pre-run SHA-256 snapshot + backup (since no git CLI exists)
# ------------------------------------------------------------------
function Get-WorkspaceSnapshot {
    param([string]$Root)
    $map = @{}
    $skipDirs = @('\tests\evidence\', '\tests\codex_runs\', '\.git\')
    Get-ChildItem -Path $Root -Recurse -File -ErrorAction SilentlyContinue | ForEach-Object {
        $full = $_.FullName
        if ($_.Extension -eq '.zip' -or $_.Extension -eq '.dmp' -or $_.Extension -eq '.png') { return }
        $skip = $false
        foreach ($sd in $skipDirs) {
            if ($full.IndexOf($sd, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
                $skip = $true; break
            }
        }
        if ($skip) { return }
        $rel = ($full.Substring($Root.Length).TrimStart('\') -replace '\\', '/')
        try {
            $h = (Get-FileHash -Path $full -Algorithm SHA256).Hash
            $map[$rel] = $h
        } catch {
            $map[$rel] = 'ERR'
        }
    }
    return $map
}

$preSnap = Get-WorkspaceSnapshot -Root $WorkspaceDir

if ($Mode -eq 'Write') {
    $toBackup = New-Object System.Collections.Generic.HashSet[string] ([System.StringComparer]::OrdinalIgnoreCase)
    Get-ChildItem -Path (Join-Path $WorkspaceDir 'Scripts') -Filter '*.lua' -ErrorAction SilentlyContinue | ForEach-Object {
        $null = $toBackup.Add(("Scripts/{0}" -f $_.Name))
    }
    foreach ($af in $normAllowed) { $null = $toBackup.Add($af) }
    foreach ($rel in $toBackup) {
        $src = Join-Path $WorkspaceDir ($rel -replace '/', '\')
        if (Test-Path $src) {
            $dst = Join-Path $BackupDir ($rel -replace '/', '\')
            $dp  = Split-Path -Parent $dst
            if (-not (Test-Path $dp)) { $null = New-Item -ItemType Directory -Path $dp -Force }
            Copy-Item -Path $src -Destination $dst -Force
        }
    }
}

# ------------------------------------------------------------------
# 4. Build final worker brief with explicit scope & redlines
# ------------------------------------------------------------------
$allowedStr = if ($normAllowed.Count -gt 0) { $normAllowed -join ', ' } else { '（只读模式，禁止修改任何文件）' }
$wrappedPrompt = @"
[SUPERVISOR DISPATCH | Mode=$Mode | Run=$safeLabel]
工作区: $WorkspaceDir
请先遵循工作区根目录的 AGENTS.md 规范与 8 条硬性红线。
本机为 Windows PowerShell 5.1，无 rg / git / python / luac，请直接用 Get-Content / Select-String 读写文件；不要扫描工作区外目录（如 F:\）。
授权修改文件白名单: $allowedStr
严禁修改白名单以外的任何文件；严禁读取或修改 gitee_config.json、latest.json、DGLocalControls；严禁启动游戏或推送远端分支。

--- 任务指令 ---
$Prompt
"@

$briefOut = Join-Path $RunDir 'brief.md'
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
[System.IO.File]::WriteAllText($briefOut, $wrappedPrompt, $utf8NoBom)

# ------------------------------------------------------------------
# 5. Build codex exec arguments & run with timeout + UTF-8 stdin
# ------------------------------------------------------------------
$sandboxArg = if ($Mode -eq 'Write') { 'workspace-write' } else { 'read-only' }
$lastMsgFile = Join-Path $RunDir 'last_message.md'
$stdoutFile  = Join-Path $RunDir 'stdout.log'
$stderrFile  = Join-Path $RunDir 'stderr.log'

$argList = New-Object System.Collections.Generic.List[string]
$argList.Add('exec')
$argList.Add('--skip-git-repo-check')
$argList.Add('-C')
$argList.Add($WorkspaceDir)
$argList.Add('-s')
$argList.Add($sandboxArg)
if ($Ephemeral) {
    $argList.Add('--ephemeral')
}
$argList.Add('--color')
$argList.Add('never')
$argList.Add('-o')
$argList.Add($lastMsgFile)

# Silence desktop toast notification hook and heavy desktop MCP when running headless
$argList.Add('-c')
$argList.Add('notify=[]')
$argList.Add('-c')
$argList.Add('approval_policy="never"')
if (-not $KeepDesktopPlugins) {
    $argList.Add('-c')
    $argList.Add('mcp_servers.node_repl.enabled=false')
}
if (-not [string]::IsNullOrWhiteSpace($Model)) {
    $argList.Add('-m')
    $argList.Add($Model)
}
if (-not [string]::IsNullOrWhiteSpace($ReasoningEffort)) {
    $argList.Add('-c')
    $argList.Add("model_reasoning_effort=`"$ReasoningEffort`"")
}
$argList.Add('-') # read prompt from UTF-8 stdin

function Quote-Arg([string]$a) {
    if ($a -match '[\s"]') {
        return '"' + ($a -replace '(\\*)"', '$1$1\"') + '"'
    }
    return $a
}
$argString = ($argList | ForEach-Object { Quote-Arg $_ }) -join ' '

Write-Host "==== Codex Worker Dispatch ($Mode | $safeLabel) ====" -ForegroundColor Cyan
Write-Host "  Binary  : $CodexExe ($CodexVer)"
Write-Host "  Sandbox : $sandboxArg | Reasoning=$ReasoningEffort | Timeout=${TimeoutSec}s"
Write-Host "  RunDir  : $RunDir"

# Pre-flight proxy check: if WinINET proxy is enabled, verify local proxy port is reachable and sync HTTP(S)_PROXY
$detectedProxyUrl = $null
try {
    $inet = Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' -ErrorAction SilentlyContinue
    if ($inet -and $inet.ProxyEnable -eq 1 -and -not [string]::IsNullOrWhiteSpace($inet.ProxyServer)) {
        $psRaw = $inet.ProxyServer.Trim()
        if ($psRaw -match '^(?:https?://)?([^:;]+):(\d+)$') {
            $pHost = $Matches[1]
            $pPort = [int]$Matches[2]
            $tcp = New-Object System.Net.Sockets.TcpClient
            $ar = $tcp.BeginConnect($pHost, $pPort, $null, $null)
            $okConn = $ar.AsyncWaitHandle.WaitOne(1500, $false)
            if ($okConn -and $tcp.Connected) {
                $tcp.EndConnect($ar)
                $tcp.Close()
                $detectedProxyUrl = "http://${pHost}:${pPort}"
            } else {
                try { $tcp.Close() } catch {}
                throw "System proxy ${pHost}:${pPort} is enabled in Windows Internet Settings but NOT reachable (os error 10061). Please start/restore your proxy before dispatching Codex."
            }
        }
    }
} catch {
    if ($_.Exception.Message -match 'NOT reachable') { throw }
}

$psi = New-Object System.Diagnostics.ProcessStartInfo
$psi.FileName = $CodexExe
$psi.Arguments = $argString
$psi.WorkingDirectory = $WorkspaceDir
$psi.UseShellExecute = $false
$psi.CreateNoWindow = $true
$psi.RedirectStandardInput = $true
$psi.RedirectStandardOutput = $true
$psi.RedirectStandardError = $true
$psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
$psi.StandardErrorEncoding  = [System.Text.Encoding]::UTF8
if ($detectedProxyUrl) {
    if (-not $psi.EnvironmentVariables.ContainsKey('HTTP_PROXY') -or [string]::IsNullOrWhiteSpace($psi.EnvironmentVariables['HTTP_PROXY'])) {
        $psi.EnvironmentVariables['HTTP_PROXY'] = $detectedProxyUrl
    }
    if (-not $psi.EnvironmentVariables.ContainsKey('HTTPS_PROXY') -or [string]::IsNullOrWhiteSpace($psi.EnvironmentVariables['HTTPS_PROXY'])) {
        $psi.EnvironmentVariables['HTTPS_PROXY'] = $detectedProxyUrl
    }
}

$proc = New-Object System.Diagnostics.Process
$proc.StartInfo = $psi
$sw = [System.Diagnostics.Stopwatch]::StartNew()
$null = $proc.Start()

# Async read stdout/stderr to prevent pipe deadlock, plus fail-fast monitor for network stall
$outTask = $proc.StandardOutput.ReadToEndAsync()
$errSb = New-Object System.Text.StringBuilder
$errWriter = New-Object System.IO.StreamWriter($stderrFile, $false, $utf8NoBom)
$errWriter.AutoFlush = $true
$netStallCount = 0
$netStallFirstSec = -1.0

# Feed UTF-8 prompt via stdin and close
$inWriter = New-Object System.IO.StreamWriter($proc.StandardInput.BaseStream, $utf8NoBom)
$inWriter.Write($wrappedPrompt)
$inWriter.Flush()
$inWriter.Close()

$timedOut = $false
$netAborted = $false
$errLineTask = $proc.StandardError.ReadLineAsync()
while ($true) {
    if ($errLineTask.IsCompleted) {
        $line = $null
        try { $line = $errLineTask.GetAwaiter().GetResult() } catch { $line = $null }
        if ($null -eq $line) {
            if ($proc.HasExited) { break }
            [System.Threading.Thread]::Sleep(100)
        } else {
            [void]$errSb.AppendLine($line)
            $errWriter.WriteLine($line)
            if ($line -match 'waiting for network|os error 10061') {
                $netStallCount++
                if ($netStallFirstSec -lt 0) { $netStallFirstSec = $sw.Elapsed.TotalSeconds }
                if ($netStallCount -ge 4 -and ($sw.Elapsed.TotalSeconds - $netStallFirstSec) -ge 25.0) {
                    $netAborted = $true
                    try { $proc.Kill() } catch {}
                    Write-Warning "Codex worker hit sustained network disconnect ($netStallCount retries); failing fast instead of waiting ${TimeoutSec}s."
                    break
                }
            }
            $errLineTask = $proc.StandardError.ReadLineAsync()
        }
    } else {
        if ($sw.Elapsed.TotalSeconds -ge $TimeoutSec) {
            $timedOut = $true
            try { $proc.Kill() } catch {}
            Write-Warning "Codex worker timed out after ${TimeoutSec}s and was terminated."
            break
        }
        if ($proc.HasExited) {
            $null = $errLineTask.Wait(500)
            if (-not $errLineTask.IsCompleted) { break }
        } else {
            [System.Threading.Thread]::Sleep(100)
        }
    }
}
try { $errWriter.Dispose() } catch {}
$sw.Stop()

$stdoutText = ''
$stderrText = $errSb.ToString()
try { $stdoutText = $outTask.GetAwaiter().GetResult() } catch {}

[System.IO.File]::WriteAllText($stdoutFile, $stdoutText, $utf8NoBom)

$exitCode = if ($netAborted) { 125 } elseif ($timedOut) { 124 } else { $proc.ExitCode }

# ------------------------------------------------------------------
# 6. Post-run SHA-256 diff audit & Redline protection
# ------------------------------------------------------------------
$postSnap = Get-WorkspaceSnapshot -Root $WorkspaceDir
$added    = @()
$modified = @()
$deleted  = @()

foreach ($k in $postSnap.Keys) {
    if (-not $preSnap.ContainsKey($k)) {
        $added += $k
    } elseif ($preSnap[$k] -ne $postSnap[$k]) {
        $modified += $k
    }
}
foreach ($k in $preSnap.Keys) {
    if (-not $postSnap.ContainsKey($k)) {
        $deleted += $k
    }
}

$allChanged = @($added + $modified + $deleted) | Sort-Object -Unique
$protectedHits = @()
$outOfScopeHits = @()

foreach ($f in $allChanged) {
    if ($f -match '(?i)(gitee_config\.json|latest\.json|publish_gitee\.ps1|DGLocalControls|DGControls)') {
        $protectedHits += $f
    }
    if ($Mode -ne 'Write') {
        $outOfScopeHits += $f
    } elseif ($normAllowed.Count -gt 0) {
        $okAllow = $false
        foreach ($af in $normAllowed) {
            if ($f.Equals($af, [System.StringComparison]::OrdinalIgnoreCase)) { $okAllow = $true; break }
        }
        if (-not $okAllow) { $outOfScopeHits += $f }
    }
}

# Non-destructive static Lua check on modified/added Scripts/*.lua
$luaCheckLines = @()
$luaFailed = $false
$forbiddenPatterns = @(
    @{ Name = 'LoopAsync'; Pattern = '\bLoopAsync\s*\(' },
    @{ Name = 'FindAllOf("Actor")'; Pattern = 'FindAllOf\s*\(\s*["'']Actor["'']\s*\)' },
    @{ Name = 'IsHoldingThrowableItem_Int'; Pattern = 'IsHoldingThrowableItem_Int' },
    @{ Name = 'SpawnThrowItem'; Pattern = 'SpawnThrowItem' }
)
foreach ($f in @($added + $modified)) {
    if ($f -match '^Scripts/.+\.lua$') {
        $fp = Join-Path $WorkspaceDir ($f -replace '/', '\')
        if (Test-Path $fp) {
            $txt = [System.IO.File]::ReadAllText($fp, [System.Text.Encoding]::UTF8)
            $hits = @()
            foreach ($pat in $forbiddenPatterns) {
                if ($txt -match $pat.Pattern) { $hits += $pat.Name }
            }
            if ($hits.Count -gt 0) {
                $luaFailed = $true
                $luaCheckLines += "[FAIL] $f forbidden=[$($hits -join ', ')]"
            } else {
                $luaCheckLines += "[OK]   $f forbidden=[]"
            }
        }
    }
}

# Auto-rollback if protected files were touched!
if ($protectedHits.Count -gt 0) {
    Write-Warning "REDLINE VIOLATION: Protected file(s) modified: $($protectedHits -join ', ')! Rolling back..."
    foreach ($pf in $protectedHits) {
        $bk = Join-Path $BackupDir ($pf -replace '/', '\')
        $dst = Join-Path $WorkspaceDir ($pf -replace '/', '\')
        if (Test-Path $bk) { Copy-Item -Path $bk -Destination $dst -Force }
    }
}

$diffReport = New-Object System.Text.StringBuilder
$null = $diffReport.AppendLine("# Codex Worker Run Report")
$null = $diffReport.AppendLine("- Mode: $Mode | Label: $safeLabel | ExitCode: $exitCode | Elapsed: $([Math]::Round($sw.Elapsed.TotalSeconds, 1))s")
$null = $diffReport.AppendLine("- Added ($($added.Count)): $($added -join ', ')")
$null = $diffReport.AppendLine("- Modified ($($modified.Count)): $($modified -join ', ')")
$null = $diffReport.AppendLine("- Deleted ($($deleted.Count)): $($deleted -join ', ')")
$null = $diffReport.AppendLine("- ProtectedViolations ($($protectedHits.Count)): $($protectedHits -join ', ')")
$null = $diffReport.AppendLine("- OutOfScope ($($outOfScopeHits.Count)): $($outOfScopeHits -join ', ')")
if ($luaCheckLines.Count -gt 0) {
    $null = $diffReport.AppendLine("- LuaQuickScan:")
    foreach ($l in $luaCheckLines) { $null = $diffReport.AppendLine("  $l") }
}
$diffReportPath = Join-Path $RunDir 'diff_report.txt'
[System.IO.File]::WriteAllText($diffReportPath, $diffReport.ToString(), $utf8NoBom)

Write-Host ""
Write-Host $diffReport.ToString()
if (Test-Path $lastMsgFile) {
    Write-Host "---- Codex Last Message ----" -ForegroundColor Green
    Get-Content -Path $lastMsgFile -Encoding UTF8 | ForEach-Object { Write-Host $_ }
} else {
    Write-Host "---- No last_message.md written (check stderr.log) ----" -ForegroundColor Yellow
    if ($stderrText.Length -gt 0) {
        Write-Host ($stderrText.Substring(0, [Math]::Min(1200, $stderrText.Length)))
    }
}

if ($protectedHits.Count -gt 0 -or $luaFailed) {
    exit 2
}
exit $exitCode
