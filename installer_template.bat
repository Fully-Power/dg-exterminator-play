@echo off
chcp 65001 >nul
setlocal
set "DGEX_BAT=%~f0"
powershell -NoProfile -ExecutionPolicy Bypass -Command "$c=[IO.File]::ReadAllText($env:DGEX_BAT,[Text.Encoding]::UTF8); $m='#==='+'DGEX_PS_BEGIN==='; $i=$c.IndexOf($m); if($i -lt 0){Write-Host 'Script marker missing'; exit 1}; & ([ScriptBlock]::Create($c.Substring($i+$m.Length))) $env:DGEX_BAT"
set "EC=%ERRORLEVEL%"
if "%DGEX_NOPAUSE%"=="1" exit /b %EC%
echo.
pause
exit /b %EC%
#===DGEX_PS_BEGIN===
param([string]$BatPath)

$ErrorActionPreference = 'Stop'
[Console]::InputEncoding  = [System.Text.Encoding]::UTF8
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem

$GITEE_OWNER  = '__GITEE_OWNER__'
$GITEE_REPO   = '__GITEE_REPO__'
$GITEE_BRANCH = '__GITEE_BRANCH__'
$STEAM_APPID  = '2870790'
$GAME_EXE     = 'RaccoonGame-Win64-Shipping.exe'
$DRY_RUN      = ($env:DGEX_DRYRUN -eq '1')
$REQ_ACTION   = if ($env:DGEX_ACTION) { $env:DGEX_ACTION.Trim().ToLower() } else { '' }
$OVERRIDE_DIR = if ($env:DGEX_TARGET_WIN64) { $env:DGEX_TARGET_WIN64.Trim() } else { '' }
$LOG_OUTDIR   = if ($env:DGEX_LOG_OUTDIR) { $env:DGEX_LOG_OUTDIR.Trim() } else { '' }
$NO_EXPLORER  = ($env:DGEX_NOEXPLORER -eq '1') -or ($env:DGEX_NOPAUSE -eq '1')
$BatDir       = if ($BatPath) { Split-Path -Parent $BatPath } else { (Get-Location).Path }

Write-Host "============================================================" -ForegroundColor Cyan
Write-Host "   Dumpster Gang 灭杀员联机 Mod - 万能一键安装 / 自动更新器" -ForegroundColor Cyan
Write-Host "============================================================" -ForegroundColor Cyan
Write-Host ""

function Resolve-Win64FromCandidate {
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { return $null }
    $p = $Path.Trim().Trim('"').TrimEnd('\', '/')
    $checks = @(
        $p,
        (Join-Path $p 'RaccoonGame\Binaries\Win64'),
        (Join-Path $p 'Binaries\Win64'),
        (Join-Path $p 'Win64')
    )
    foreach ($c in $checks) {
        $exe = Join-Path $c $GAME_EXE
        if (Test-Path $exe) { return $c }
    }
    return $null
}

function Find-GameWin64 {
    $steamRoots = New-Object System.Collections.Generic.List[string]
    $regPaths = @(
        @{ Path = 'HKCU:\Software\Valve\Steam'; Name = 'SteamPath' },
        @{ Path = 'HKLM:\SOFTWARE\WOW6432Node\Valve\Steam'; Name = 'InstallPath' },
        @{ Path = 'HKLM:\SOFTWARE\Valve\Steam'; Name = 'InstallPath' }
    )
    foreach ($rp in $regPaths) {
        try {
            $val = (Get-ItemProperty -Path $rp.Path -Name $rp.Name -ErrorAction SilentlyContinue).($rp.Name)
            if (-not [string]::IsNullOrWhiteSpace($val)) {
                $norm = $val.Replace('/', '\').TrimEnd('\')
                if ((Test-Path $norm) -and (-not $steamRoots.Contains($norm))) {
                    [void]$steamRoots.Add($norm)
                }
            }
        } catch {}
    }

    $libDirs = New-Object System.Collections.Generic.List[string]
    foreach ($sr in $steamRoots) {
        if (-not $libDirs.Contains($sr)) { [void]$libDirs.Add($sr) }
        $vdf = Join-Path $sr 'steamapps\libraryfolders.vdf'
        if (Test-Path $vdf) {
            try {
                $vdfText = [System.IO.File]::ReadAllText($vdf, [System.Text.Encoding]::UTF8)
                $matches = [regex]::Matches($vdfText, '"path"\s*"([^"]+)"')
                foreach ($m in $matches) {
                    $lp = $m.Groups[1].Value.Replace('\\', '\').TrimEnd('\')
                    if ((Test-Path $lp) -and (-not $libDirs.Contains($lp))) {
                        [void]$libDirs.Add($lp)
                    }
                }
            } catch {}
        }
    }

    foreach ($ld in $libDirs) {
        $hit = Resolve-Win64FromCandidate (Join-Path $ld 'steamapps\common\Dumpster Gang')
        if ($hit) { return $hit }
    }

    # Scan common Steam paths on all fixed drives
    try {
        $drives = [System.IO.DriveInfo]::GetDrives() | Where-Object { $_.DriveType -eq 'Fixed' -and $_.IsReady }
        foreach ($d in $drives) {
            $root = $d.Name
            $guesses = @(
                (Join-Path $root 'Program Files (x86)\Steam\steamapps\common\Dumpster Gang'),
                (Join-Path $root 'Program Files\Steam\steamapps\common\Dumpster Gang'),
                (Join-Path $root 'Steam\steamapps\common\Dumpster Gang'),
                (Join-Path $root 'SteamLibrary\steamapps\common\Dumpster Gang'),
                (Join-Path $root 'Games\Steam\steamapps\common\Dumpster Gang'),
                (Join-Path $root 'Games\SteamLibrary\steamapps\common\Dumpster Gang')
            )
            foreach ($g in $guesses) {
                $hit = Resolve-Win64FromCandidate $g
                if ($hit) { return $hit }
            }
        }
    } catch {}

    return $null
}

function Prompt-SelectGameWin64 {
    Write-Host "未自动找到 Dumpster Gang 游戏目录，请在弹窗中选择游戏文件夹（Dumpster Gang 或 Win64）：" -ForegroundColor Yellow
    try {
        Add-Type -AssemblyName System.Windows.Forms
        $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
        $dlg.Description = '请选择 Dumpster Gang 游戏根目录（或 RaccoonGame\Binaries\Win64）'
        $dlg.ShowNewFolderButton = $false
        if ($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
            $hit = Resolve-Win64FromCandidate $dlg.SelectedPath
            if ($hit) { return $hit }
        }
    } catch {}
    $manual = Read-Host '也可以直接把 Win64 文件夹拖进来或粘贴路径后回车'
    return (Resolve-Win64FromCandidate $manual)
}

function Get-LocalInstalledVersion {
    param([string]$Win64Dir)
    $cfgPath = Join-Path $Win64Dir 'ue4ss\Mods\DGExterminatorPlay\Scripts\config.lua'
    if (-not (Test-Path $cfgPath)) { return $null }
    try {
        $txt = [System.IO.File]::ReadAllText($cfgPath, [System.Text.Encoding]::UTF8)
        if ($txt -match 'version\s*=\s*"([^"]+)"') {
            return $Matches[1]
        }
    } catch {}
    return $null
}

function Test-Ue4ssBasePresent {
    param([string]$Win64Dir)
    $req = @(
        (Join-Path $Win64Dir 'dwmapi.dll'),
        (Join-Path $Win64Dir 'ue4ss\UE4SS.dll'),
        (Join-Path $Win64Dir 'ue4ss\Mods\shared\UEHelpers\UEHelpers.lua')
    )
    foreach ($f in $req) {
        if (-not (Test-Path $f)) { return $false }
    }
    return $true
}

function Test-AllScriptsPresent {
    param([string]$Win64Dir)
    $scriptsDir = Join-Path $Win64Dir 'ue4ss\Mods\DGExterminatorPlay\Scripts'
    if (-not (Test-Path $scriptsDir)) { return $false }
    $count = (Get-ChildItem -Path $scriptsDir -Filter '*.lua' -ErrorAction SilentlyContinue).Count
    if ($count -lt 28) { return $false }
    foreach ($reqFile in @('main.lua', 'config.lua', 'puppet.lua', 'client.lua', 'netbridge.lua')) {
        if (-not (Test-Path (Join-Path $scriptsDir $reqFile))) { return $false }
    }
    return $true
}

function Invoke-UninstallMod {
    param([string]$Win64Dir)
    Write-Host ""
    Write-Host "[卸载] 正在检查当前已安装的 Mod 与 UE4SS 组件..." -ForegroundColor Yellow
    $gp = Get-Process -Name 'RaccoonGame-Win64-Shipping' -ErrorAction SilentlyContinue
    if ($gp -and [string]::IsNullOrWhiteSpace($OVERRIDE_DIR)) {
        Write-Host "[提示] 检测到游戏正在运行，卸载 DLL 前请先关闭游戏..." -ForegroundColor Yellow
        Read-Host '关闭游戏后按回车继续' | Out-Null
    }
    $modsRoot = Join-Path $Win64Dir 'ue4ss\Mods'
    $dgexDir  = Join-Path $modsRoot 'DGExterminatorPlay'
    $modsTxt  = Join-Path $modsRoot 'mods.txt'

    if (Test-Path $dgexDir) {
        Remove-Item -Path $dgexDir -Recurse -Force
        Write-Host "  [OK] 已移除 DGExterminatorPlay 插件目录" -ForegroundColor Green
    } else {
        Write-Host "  [跳过] 未发现 DGExterminatorPlay 目录" -ForegroundColor Gray
    }

    # Check whether any OTHER non-shared mods exist (e.g. DGLocalControls) — NEVER touch other mods!
    $otherMods = @()
    if (Test-Path $modsRoot) {
        $otherMods = @(Get-ChildItem -Path $modsRoot -Directory -ErrorAction SilentlyContinue | Where-Object {
            $_.Name -ine 'shared' -and $_.Name -ine 'DGExterminatorPlay'
        })
    }

    if ($otherMods.Count -gt 0) {
        if (Test-Path $modsTxt) {
            $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
            $kept = @([System.IO.File]::ReadAllLines($modsTxt, [System.Text.Encoding]::UTF8) | Where-Object {
                $_ -notmatch '^\s*DGExterminatorPlay\s*:'
            })
            [System.IO.File]::WriteAllLines($modsTxt, $kept, $utf8NoBom)
        }
        $names = ($otherMods | Select-Object -ExpandProperty Name) -join ', '
        Write-Host "  [保护] 检测到其他 Mod ($names)，已保留 UE4SS 底座，仅卸载 DGExterminatorPlay！" -ForegroundColor Cyan
    } else {
        $dwm = Join-Path $Win64Dir 'dwmapi.dll'
        $ue4 = Join-Path $Win64Dir 'ue4ss'
        if (Test-Path $dwm) { Remove-Item -Path $dwm -Force; Write-Host "  [OK] 已移除 dwmapi.dll" -ForegroundColor Green }
        if (Test-Path $ue4) { Remove-Item -Path $ue4 -Recurse -Force; Write-Host "  [OK] 已移除 ue4ss 目录（已还原纯净原版游戏）" -ForegroundColor Green }
    }
    Write-Host ""
    Write-Host "============================================================" -ForegroundColor Green
    Write-Host "  卸载完成！如需重新游玩灭杀员模式，随时再次双击本脚本即可。" -ForegroundColor Green
    Write-Host "============================================================" -ForegroundColor Green
}

function Read-SharedFileBytes {
    param(
        [string]$Path,
        [int]$MaxBytes = 12582912
    )
    $share = [System.IO.FileShare]::ReadWrite -bor [System.IO.FileShare]::Delete
    $fs = New-Object System.IO.FileStream($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, $share)
    try {
        $total = $fs.Length
        if ($total -le 0) { return (New-Object byte[] 0) }
        if ($total -le $MaxBytes) {
            $buf = New-Object byte[] ([int]$total)
            $off = 0
            while ($off -lt $buf.Length) {
                $r = $fs.Read($buf, $off, $buf.Length - $off)
                if ($r -le 0) { break }
                $off += $r
            }
            if ($off -lt $buf.Length) {
                $trimmed = New-Object byte[] $off
                [Array]::Copy($buf, 0, $trimmed, 0, $off)
                return $trimmed
            }
            return $buf
        }
        # Large log: keep first 64 KB (startup CompatCheck/VersionCheck) + tail
        $headSize = 65536
        $markerBytes = [System.Text.Encoding]::UTF8.GetBytes("`r`n`r`n... [DGEx Log Truncated: original $total bytes; kept first 64KB + tail] ...`r`n`r`n")
        $tailSize = [Math]::Max(65536, $MaxBytes - $headSize - $markerBytes.Length)
        $headBuf = New-Object byte[] $headSize
        $hr = $fs.Read($headBuf, 0, $headSize)
        [void]$fs.Seek([Math]::Max([long]$hr, $total - $tailSize), [System.IO.SeekOrigin]::Begin)
        $tailBuf = New-Object byte[] $tailSize
        $tr = 0
        while ($tr -lt $tailSize) {
            $r = $fs.Read($tailBuf, $tr, $tailSize - $tr)
            if ($r -le 0) { break }
            $tr += $r
        }
        $ms = New-Object System.IO.MemoryStream
        try {
            $ms.Write($headBuf, 0, $hr)
            $ms.Write($markerBytes, 0, $markerBytes.Length)
            $ms.Write($tailBuf, 0, $tr)
            return $ms.ToArray()
        } finally {
            $ms.Dispose()
        }
    } finally {
        $fs.Dispose()
    }
}

function Add-ZipEntryBytes {
    param(
        [System.IO.Compression.ZipArchive]$Zip,
        [string]$EntryName,
        [byte[]]$Bytes
    )
    $entry = $Zip.CreateEntry($EntryName, [System.IO.Compression.CompressionLevel]::Optimal)
    $st = $entry.Open()
    try {
        if ($Bytes -and $Bytes.Length -gt 0) {
            $st.Write($Bytes, 0, $Bytes.Length)
        }
    } finally {
        $st.Dispose()
    }
}

function Protect-LogPath {
    param([string]$Text)
    if ([string]::IsNullOrEmpty($Text)) { return '' }
    $out = $Text
    if (-not [string]::IsNullOrWhiteSpace($env:USERPROFILE)) {
        $out = $out.Replace($env:USERPROFILE, 'C:\Users\<USER>')
    }
    return $out
}

function Invoke-CollectLogs {
    param([string]$Win64Dir)
    Write-Host ""
    Write-Host "[收集日志] 正在热采集 UE4SS 日志、环境信息与对局遥测（游戏运行中也可直接采集）..." -ForegroundColor Yellow

    $note = ''
    if ([string]::IsNullOrWhiteSpace($REQ_ACTION)) {
        $note = (Read-Host '可选：简单描述遇到的问题或你的昵称（直接回车跳过）').Trim()
    } elseif ($env:DGEX_LOG_NOTE) {
        $note = $env:DGEX_LOG_NOTE.Trim()
    }

    $ue4ssDir    = Join-Path $Win64Dir 'ue4ss'
    $modsDir     = Join-Path $ue4ssDir 'Mods'
    $dgexDir     = Join-Path $modsDir 'DGExterminatorPlay'
    $scriptsDir  = Join-Path $dgexDir 'Scripts'
    $ue4ssLog    = Join-Path $ue4ssDir 'UE4SS.log'
    $modsTxt     = Join-Path $modsDir 'mods.txt'
    $telemetryCsv = Join-Path $dgexDir 'dgex_match_telemetry.csv'
    $cfgPath     = Join-Path $scriptsDir 'config.lua'

    $ver = Get-LocalInstalledVersion -Win64Dir $Win64Dir
    if (-not $ver) { $ver = 'unknown' }
    $proto = 'unknown'
    if (Test-Path $cfgPath) {
        try {
            $cfgTxt = [System.IO.File]::ReadAllText($cfgPath, [System.Text.Encoding]::UTF8)
            if ($cfgTxt -match 'protocolVersion\s*=\s*(\d+)') { $proto = $Matches[1] }
        } catch {}
    }

    $gameRunning = (@(Get-Process -Name 'RaccoonGame-Win64-Shipping' -ErrorAction SilentlyContinue).Count -gt 0)
    $luaFiles = if (Test-Path $scriptsDir) { @(Get-ChildItem -Path $scriptsDir -Filter '*.lua' -ErrorAction SilentlyContinue | Sort-Object Name) } else { @() }
    $otherMods = if (Test-Path $modsDir) {
        @(Get-ChildItem -Path $modsDir -Directory -ErrorAction SilentlyContinue | Where-Object {
            $_.Name -ine 'shared' -and $_.Name -ine 'DGExterminatorPlay'
        } | ForEach-Object { $_.Name })
    } else { @() }

    # Scan .dmp crash dumps (metadata only — never zip huge 34MB+ dumps!)
    $dmpList = @()
    foreach ($scanDir in @($ue4ssDir, $Win64Dir)) {
        if (Test-Path $scanDir) {
            $dmpList += @(Get-ChildItem -Path $scanDir -Filter '*.dmp' -File -ErrorAction SilentlyContinue)
        }
    }
    $dmpList = @($dmpList | Sort-Object LastWriteTime -Descending)
    $recentDmpCount = @($dmpList | Where-Object { ((Get-Date) - $_.LastWriteTime).TotalHours -le 24.0 }).Count

    # Read UE4SS.log safely even while game holds an open write handle
    $ue4ssBytes = $null
    $errLines = New-Object System.Collections.Generic.List[string]
    $keyLines = New-Object System.Collections.Generic.List[string]
    $tailLines = @()
    $ue4ssSize = 0
    if (Test-Path $ue4ssLog) {
        try {
            $ue4ssSize = (Get-Item $ue4ssLog).Length
            $ue4ssBytes = Read-SharedFileBytes -Path $ue4ssLog -MaxBytes 12582912
            $logText = [System.Text.Encoding]::UTF8.GetString($ue4ssBytes)
            $allLines = $logText -split "`r?`n"
            foreach ($ln in $allLines) {
                if ($ln -match '\[Lua\]\s*Error|Lua error|stack traceback|attempt to |Execution error|FATAL|Unhandled Exception|EXCEPTION_ACCESS_VIOLATION|\[DGExtermPlay\].*(错误|异常|失败|崩溃)') {
                    [void]$errLines.Add($ln)
                }
                if ($ln -match '\[VersionCheck\]|\[CompatCheck\]|\[MatchEnd\]|\[BossFight\]|\[Balance\]|\[EmoteWheel\]|\[Tactical\]|\[Telemetry\]\[Match\]|\[AIGuard\]|\[TravelGuard\]') {
                    [void]$keyLines.Add($ln)
                }
            }
            $takeTail = [Math]::Min(80, $allLines.Length)
            if ($takeTail -gt 0) {
                $tailLines = $allLines[($allLines.Length - $takeTail)..($allLines.Length - 1)]
            }
        } catch {
            Write-Host ("  [警告] 读取 UE4SS.log 失败: {0}" -f $_.Exception.Message) -ForegroundColor Yellow
        }
    }

    # Build diag_summary.txt
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine("=== DGExterminatorPlay 诊断日志摘要 ===")
    [void]$sb.AppendLine(("收集时间      : {0}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')))
    [void]$sb.AppendLine(("玩家备注      : {0}" -f $(if ([string]::IsNullOrWhiteSpace($note)) { '(无)' } else { $note })))
    [void]$sb.AppendLine(("Mod 版本      : v{0} (protocolVersion={1})" -f $ver, $proto))
    [void]$sb.AppendLine(("游戏运行中    : {0}" -f $gameRunning))
    [void]$sb.AppendLine(("UE4SS 底座    : {0}" -f (Test-Ue4ssBasePresent -Win64Dir $Win64Dir)))
    [void]$sb.AppendLine(("脚本数量      : {0} (完整性校验={1})" -f $luaFiles.Count, (Test-AllScriptsPresent -Win64Dir $Win64Dir)))
    [void]$sb.AppendLine(("其他已装 Mod  : {0}" -f $(if ($otherMods.Count -gt 0) { $otherMods -join ', ' } else { '(无)' })))
    [void]$sb.AppendLine(("游戏路径(脱敏): {0}" -f (Protect-LogPath $Win64Dir)))
    [void]$sb.AppendLine(("UE4SS.log     : 存在={0}, 原始大小={1} bytes" -f (Test-Path $ue4ssLog), $ue4ssSize))
    [void]$sb.AppendLine(("崩溃转储 .dmp : 总计={0}, 近24小时={1}" -f $dmpList.Count, $recentDmpCount))
    [void]$sb.AppendLine(("报错/异常行   : {0} 条" -f $errLines.Count))
    [void]$sb.AppendLine("")

    [void]$sb.AppendLine("--- [1] 脚本清单与校验 (SHA-256 前8位) ---")
    foreach ($lf in $luaFiles) {
        $h8 = '????????'
        try { $h8 = (Get-FileHash -Path $lf.FullName -Algorithm SHA256).Hash.Substring(0, 8) } catch {}
        [void]$sb.AppendLine(("  {0,-22} {1,7} bytes  sha256={2}" -f $lf.Name, $lf.Length, $h8))
    }
    [void]$sb.AppendLine("")

    [void]$sb.AppendLine("--- [2] mods.txt ---")
    if (Test-Path $modsTxt) {
        try {
            $mtRaw = Read-SharedFileBytes -Path $modsTxt -MaxBytes 65536
            foreach ($ml in ([System.Text.Encoding]::UTF8.GetString($mtRaw) -split "`r?`n")) {
                [void]$sb.AppendLine("  $ml")
            }
        } catch { [void]$sb.AppendLine("  (读取失败)") }
    } else {
        [void]$sb.AppendLine("  (未找到 mods.txt)")
    }
    [void]$sb.AppendLine("")

    [void]$sb.AppendLine("--- [3] 最近崩溃转储 .dmp（仅清单，不打包正文） ---")
    if ($dmpList.Count -gt 0) {
        foreach ($d in ($dmpList | Select-Object -First 10)) {
            [void]$sb.AppendLine(("  {0}  {1,10} bytes  {2}" -f $d.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss'), $d.Length, $d.Name))
        }
    } else {
        [void]$sb.AppendLine("  (无 .dmp)")
    }
    [void]$sb.AppendLine("")

    [void]$sb.AppendLine("--- [4] 关键事件摘录（最多最新 120 条） ---")
    $kStart = [Math]::Max(0, $keyLines.Count - 120)
    for ($ki = $kStart; $ki -lt $keyLines.Count; $ki++) {
        [void]$sb.AppendLine((Protect-LogPath $keyLines[$ki]))
    }
    [void]$sb.AppendLine("")

    [void]$sb.AppendLine("--- [5] 报错/异常行摘录（最多最新 120 条） ---")
    if ($errLines.Count -gt 0) {
        $eStart = [Math]::Max(0, $errLines.Count - 120)
        for ($ei = $eStart; $ei -lt $errLines.Count; $ei++) {
            [void]$sb.AppendLine((Protect-LogPath $errLines[$ei]))
        }
    } else {
        [void]$sb.AppendLine("  (未检出 Lua 报错或异常行)")
    }
    [void]$sb.AppendLine("")

    [void]$sb.AppendLine("--- [6] UE4SS.log 尾部 80 行 ---")
    foreach ($tl in $tailLines) {
        [void]$sb.AppendLine((Protect-LogPath $tl))
    }

    # Resolve output directory (Desktop by default, or DGEX_LOG_OUTDIR for tests)
    $outDir = $LOG_OUTDIR
    if ([string]::IsNullOrWhiteSpace($outDir)) {
        try { $outDir = [Environment]::GetFolderPath('Desktop') } catch { $outDir = '' }
    }
    if ([string]::IsNullOrWhiteSpace($outDir) -or (-not (Test-Path $outDir))) {
        $outDir = $BatDir
    }
    if (-not (Test-Path $outDir)) {
        New-Item -ItemType Directory -Path $outDir -Force | Out-Null
    }

    $safeVer = ($ver -replace '[^0-9A-Za-z._-]', '')
    if ([string]::IsNullOrWhiteSpace($safeVer)) { $safeVer = 'unknown' }
    $stamp = Get-Date -Format 'yyyyMMdd_HHmmss'
    $zipPath = Join-Path $outDir ("DGEx_BugLog_v{0}_{1}.zip" -f $safeVer, $stamp)
    if (Test-Path $zipPath) { Remove-Item -Path $zipPath -Force }

    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    $included = New-Object System.Collections.Generic.List[string]
    $z = [System.IO.Compression.ZipFile]::Open($zipPath, [System.IO.Compression.ZipArchiveMode]::Create)
    try {
        Add-ZipEntryBytes -Zip $z -EntryName 'diag_summary.txt' -Bytes ($utf8NoBom.GetBytes($sb.ToString()))
        [void]$included.Add('diag_summary.txt')

        if ($ue4ssBytes -and $ue4ssBytes.Length -gt 0) {
            Add-ZipEntryBytes -Zip $z -EntryName 'UE4SS.log' -Bytes $ue4ssBytes
            [void]$included.Add('UE4SS.log')
        }
        if (Test-Path $telemetryCsv) {
            try {
                $csvBytes = Read-SharedFileBytes -Path $telemetryCsv -MaxBytes 4194304
                Add-ZipEntryBytes -Zip $z -EntryName 'dgex_match_telemetry.csv' -Bytes $csvBytes
                [void]$included.Add('dgex_match_telemetry.csv')
            } catch {}
        }
        if (Test-Path $modsTxt) {
            try {
                $mtBytes = Read-SharedFileBytes -Path $modsTxt -MaxBytes 65536
                Add-ZipEntryBytes -Zip $z -EntryName 'mods.txt' -Bytes $mtBytes
                [void]$included.Add('mods.txt')
            } catch {}
        }
        # Optional: include UE5 RaccoonGame.log if present (usually only written in non-shipping/logging runs)
        if (-not [string]::IsNullOrWhiteSpace($env:LOCALAPPDATA) -and [string]::IsNullOrWhiteSpace($OVERRIDE_DIR)) {
            $ueLogDir = Join-Path $env:LOCALAPPDATA 'RaccoonGame\Saved\Logs'
            if (Test-Path $ueLogDir) {
                $ueLog = Get-ChildItem -Path $ueLogDir -Filter '*.log' -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
                if ($ueLog -and $ueLog.Length -gt 0) {
                    try {
                        $ulBytes = Read-SharedFileBytes -Path $ueLog.FullName -MaxBytes 8388608
                        Add-ZipEntryBytes -Zip $z -EntryName ("SavedLogs\{0}" -f $ueLog.Name) -Bytes $ulBytes
                        [void]$included.Add("SavedLogs\$($ueLog.Name)")
                    } catch {}
                }
            }
        }
    } finally {
        $z.Dispose()
    }

    $zipKB = [Math]::Round((Get-Item $zipPath).Length / 1024.0, 1)
    $clipOk = $false
    if (-not $NO_EXPLORER) {
        try {
            Set-Clipboard -LiteralPath $zipPath -ErrorAction Stop
            $clipOk = $true
        } catch {}
        try {
            Start-Process 'explorer.exe' -ArgumentList ("/select,`"{0}`"" -f $zipPath) | Out-Null
        } catch {}
    }

    Write-Host ""
    Write-Host "============================================================" -ForegroundColor Green
    Write-Host ("  诊断日志已打包完成！（仅 {0} KB）" -f $zipKB) -ForegroundColor Green
    Write-Host "============================================================" -ForegroundColor Green
    Write-Host ("  文件位置 : {0}" -f $zipPath) -ForegroundColor White
    Write-Host ("  包含内容 : {0}" -f ($included -join ', ')) -ForegroundColor Cyan
    Write-Host ("  快速体检 : v{0} (proto={1}) | 脚本={2} | 异常行={3} | 近24h崩溃={4}" -f $ver, $proto, $luaFiles.Count, $errLines.Count, $recentDmpCount) -ForegroundColor Cyan
    if ($clipOk) {
        Write-Host "  [极速发送] 已自动复制该压缩包到剪贴板，去 QQ/微信 聊天框直接按 Ctrl+V 即可发送！" -ForegroundColor Yellow
    } else {
        Write-Host "  [发送方法] 已打开桌面并选中该压缩包，直接拖进 QQ/微信 群发给房主即可！" -ForegroundColor Yellow
    }
}

function Ensure-ModsTxtEnabled {
    param([string]$Win64Dir)
    $modsDir = Join-Path $Win64Dir 'ue4ss\Mods'
    if (-not (Test-Path $modsDir)) { New-Item -ItemType Directory -Path $modsDir -Force | Out-Null }
    $modsTxt = Join-Path $modsDir 'mods.txt'
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    if (-not (Test-Path $modsTxt)) {
        [System.IO.File]::WriteAllText($modsTxt, "DGExterminatorPlay : 1`r`n", $utf8NoBom)
        Write-Host "  [OK] 已创建 mods.txt 并启用 DGExterminatorPlay" -ForegroundColor Green
        return
    }
    $lines = [System.IO.File]::ReadAllLines($modsTxt, [System.Text.Encoding]::UTF8)
    $found = $false
    $changed = $false
    $out = New-Object System.Collections.Generic.List[string]
    foreach ($ln in $lines) {
        if ($ln -match '^\s*DGExterminatorPlay\s*:\s*(\d+)\s*$') {
            $found = $true
            if ($Matches[1] -ne '1') {
                [void]$out.Add('DGExterminatorPlay : 1')
                $changed = $true
            } else {
                [void]$out.Add($ln)
            }
        } else {
            [void]$out.Add($ln)
        }
    }
    if (-not $found) {
        [void]$out.Add('DGExterminatorPlay : 1')
        $changed = $true
    }
    if ($changed) {
        [System.IO.File]::WriteAllLines($modsTxt, $out.ToArray(), $utf8NoBom)
        Write-Host "  [OK] 已在 mods.txt 中启用 DGExterminatorPlay（原有其他 Mod 保持不变）" -ForegroundColor Green
    }
}

function Expand-ZipFiltered {
    param(
        [string]$ZipPath,
        [string]$TargetWin64,
        [string]$OnlyPrefix = ''
    )
    $z = [System.IO.Compression.ZipFile]::OpenRead($ZipPath)
    try {
        foreach ($entry in $z.Entries) {
            if ([string]::IsNullOrEmpty($entry.Name)) { continue }
            $norm = $entry.FullName.Replace('/', '\')
            # Never overwrite user's existing mods.txt directly; Ensure-ModsTxtEnabled merges safely
            if ($norm -ieq 'ue4ss\Mods\mods.txt') { continue }
            if ($norm -like '*.txt' -and ($norm -notlike 'ue4ss\*')) { continue }
            if (-not [string]::IsNullOrEmpty($OnlyPrefix) -and (-not $norm.StartsWith($OnlyPrefix, [System.StringComparison]::OrdinalIgnoreCase))) {
                continue
            }
            $dst = Join-Path $TargetWin64 $norm
            $dstDir = Split-Path -Parent $dst
            if (-not (Test-Path $dstDir)) {
                New-Item -ItemType Directory -Path $dstDir -Force | Out-Null
            }
            [System.IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $dst, $true)
        }
    } finally {
        $z.Dispose()
    }
}

function Get-GiteeContentBytes {
    param([string]$RepoPath)
    $encodedPath = ($RepoPath.Split('/') | ForEach-Object { [Uri]::EscapeDataString($_) }) -join '/'
    $ts = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
    $url = "https://gitee.com/api/v5/repos/$GITEE_OWNER/$GITEE_REPO/contents/$encodedPath`?ref=$([Uri]::EscapeDataString($GITEE_BRANCH))&_t=$ts"
    $resp = Invoke-RestMethod -Uri $url -Method Get -TimeoutSec 30 -Headers @{ 'User-Agent' = 'DGExterminatorPlay-Updater/1.0' }
    if (-not $resp -or -not $resp.content) {
        throw "Gitee API 未返回文件内容: $RepoPath"
    }
    return [Convert]::FromBase64String(($resp.content -replace '\s', ''))
}

function Download-UrlToFile {
    param([string]$Url, [string]$OutFile)
    $wc = New-Object System.Net.WebClient
    $wc.Headers.Add('User-Agent', 'Mozilla/5.0 (Windows NT 10.0; Win64; x64)')
    try {
        $wc.DownloadFile($Url, $OutFile)
    } finally {
        $wc.Dispose()
    }
}

function Test-ValidZipFile {
    param([string]$FilePath, [string]$ExpectedSha256 = '')
    if (-not (Test-Path $FilePath)) { return $false }
    $len = (Get-Item $FilePath).Length
    if ($len -lt 22) { return $false }
    $fs = [System.IO.File]::OpenRead($FilePath)
    try {
        $hdr = New-Object byte[] 2
        [void]$fs.Read($hdr, 0, 2)
        if ($hdr[0] -ne 0x50 -or $hdr[1] -ne 0x4B) { return $false }
    } finally {
        $fs.Dispose()
    }
    if (-not [string]::IsNullOrWhiteSpace($ExpectedSha256)) {
        $actual = (Get-FileHash -Path $FilePath -Algorithm SHA256).Hash
        if ($actual -ine $ExpectedSha256) {
            throw "SHA-256 校验不通过！期望=$ExpectedSha256 实际=$actual"
        }
    }
    return $true
}

# 1. Locate game folder
Write-Host "[1/4] 正在自动定位 Dumpster Gang 游戏目录..." -ForegroundColor Yellow
$win64 = if (-not [string]::IsNullOrWhiteSpace($OVERRIDE_DIR)) { Resolve-Win64FromCandidate $OVERRIDE_DIR } else { Find-GameWin64 }
if (-not $win64 -and (-not $DRY_RUN)) {
    $win64 = Prompt-SelectGameWin64
}
if (-not $win64) {
    Write-Host "[错误] 未找到 $GAME_EXE，请确认已通过 Steam 安装 Dumpster Gang。" -ForegroundColor Red
    exit 1
}
Write-Host "  [OK] 游戏目录: $win64" -ForegroundColor Green

$hasBase    = Test-Ue4ssBasePresent -Win64Dir $win64
$localVer   = Get-LocalInstalledVersion -Win64Dir $win64
$scriptsOk  = Test-AllScriptsPresent -Win64Dir $win64
$roleStr    = if ($hasBase) { "老朋友（已装 UE4SS 底座，仅需秒更脚本）" } else { "新朋友（将自动安装完整 UE4SS 底座 + 最新脚本）" }
Write-Host "  [状态] 识别为: $roleStr" -ForegroundColor Cyan
Write-Host ("  [状态] 当前本地 Mod 版本: {0}（脚本完整={1}）" -f $(if ($localVer) { "v$localVer" } else { "未安装" }), $scriptsOk) -ForegroundColor Cyan

if ($DRY_RUN) {
    Write-Host ""
    Write-Host "[DRY-RUN] 环境自检通过（未修改任何游戏文件）。" -ForegroundColor Green
    exit 0
}

# Action selection: new friends install directly; existing users can press Enter for Update, 2=Repair, 3=Uninstall
$action = $REQ_ACTION
if ([string]::IsNullOrWhiteSpace($action)) {
    if ($hasBase -or $localVer) {
        Write-Host ""
        Write-Host "请选择操作（直接回车默认为 [1] 一键更新）：" -ForegroundColor Cyan
        Write-Host "  [1] 安装 / 更新至最新版本（推荐）"
        Write-Host "  [2] 校验并强制重新拉取修复全部脚本与 mods.txt"
        Write-Host "  [3] 一键卸载 / 还原纯净原版（游戏大更新排查时使用）"
        Write-Host "  [4] 收集本局诊断日志（打包到桌面并复制，报 Bug 直接发群里）"
        $pick = (Read-Host '请输入 1 / 2 / 3 / 4 后回车（默认 1）').Trim()
        if ($pick -eq '2') { $action = 'repair' }
        elseif ($pick -eq '3') { $action = 'uninstall' }
        elseif ($pick -eq '4') { $action = 'collectlog' }
        else { $action = 'install' }
    } else {
        $action = 'install'
    }
}

if ($action -eq 'collectlog' -or $action -eq 'logs' -or $action -eq 'log') {
    Invoke-CollectLogs -Win64Dir $win64
    exit 0
}

if ($action -eq 'uninstall') {
    if ([string]::IsNullOrWhiteSpace($REQ_ACTION)) {
        $confirm = (Read-Host '确认卸载 DGExterminatorPlay？输入 Y 回车确认，其他键取消').Trim()
        if ($confirm -notmatch '^[Yy]$') {
            Write-Host "已取消卸载。" -ForegroundColor Yellow
            exit 0
        }
    }
    Invoke-UninstallMod -Win64Dir $win64
    exit 0
}
$forceRepair = ($action -eq 'repair')
if ($forceRepair) {
    Write-Host "  [模式] 强制修复校验：将跳过版本缓存，重新部署全部脚本与启用项。" -ForegroundColor Yellow
}

# Check if game is running
$gameProc = Get-Process -Name 'RaccoonGame-Win64-Shipping' -ErrorAction SilentlyContinue
if ($gameProc -and (-not $hasBase)) {
    Write-Host ""
    Write-Host "[提示] 检测到游戏正在运行，首次安装底座需要替换 DLL，请先关闭游戏后按任意键继续..." -ForegroundColor Yellow
    Read-Host '关闭游戏后按回车继续' | Out-Null
}

# 2. Check offline local zip next to .bat OR online Gitee mode
$localFullZip    = Get-ChildItem -Path $BatDir -Filter 'DGExterminatorPlay_FriendPack_v*.zip' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
$localScriptsZip = Get-ChildItem -Path $BatDir -Filter 'DGExterminatorPlay_ScriptsUpdate_v*.zip' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
$placeholderOwner = '__GITEE_' + 'OWNER__'
$onlineConfigured = ($GITEE_OWNER -ne $placeholderOwner -and (-not [string]::IsNullOrWhiteSpace($GITEE_OWNER)))

if (-not $onlineConfigured) {
    Write-Host ""
    Write-Host "[2/4] 检测到尚未绑定在线 Gitee 仓库，尝试同目录离线安装..." -ForegroundColor Yellow
    if (-not $hasBase) {
        if ($localFullZip) {
            Write-Host "  使用本地完整包安装: $($localFullZip.Name)" -ForegroundColor Cyan
            Expand-ZipFiltered -ZipPath $localFullZip.FullName -TargetWin64 $win64
            Ensure-ModsTxtEnabled -Win64Dir $win64
        } else {
            Write-Host "[错误] 未配置在线仓库，且同目录下未找到 DGExterminatorPlay_FriendPack_*.zip。" -ForegroundColor Red
            Write-Host "请向房主获取已绑定仓库的最新《一键安装更新灭杀员Mod.bat》，或将完整包放在同一文件夹。" -ForegroundColor Yellow
            exit 1
        }
    } elseif ($localScriptsZip) {
        Write-Host "  使用本地增量包更新: $($localScriptsZip.Name)" -ForegroundColor Cyan
        Expand-ZipFiltered -ZipPath $localScriptsZip.FullName -TargetWin64 $win64 -OnlyPrefix 'ue4ss\Mods\DGExterminatorPlay\'
        Ensure-ModsTxtEnabled -Win64Dir $win64
    } elseif ($localFullZip) {
        Write-Host "  使用本地完整包更新脚本: $($localFullZip.Name)" -ForegroundColor Cyan
        Expand-ZipFiltered -ZipPath $localFullZip.FullName -TargetWin64 $win64 -OnlyPrefix 'ue4ss\Mods\DGExterminatorPlay\'
        Ensure-ModsTxtEnabled -Win64Dir $win64
    } else {
        Write-Host "[错误] 未配置在线仓库，且同目录下没有找到 Mod 压缩包。" -ForegroundColor Red
        exit 1
    }
} else {
    # Online Gitee auto-update flow
    $tmpDir = Join-Path $env:TEMP ("dgex_upd_" + [Guid]::NewGuid().ToString('N').Substring(0, 8))
    New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
    try {
        Write-Host ""
        Write-Host "[2/4] 正在连接 Gitee ($GITEE_OWNER/$GITEE_REPO) 获取最新版本信息..." -ForegroundColor Yellow
        $manifestBytes = Get-GiteeContentBytes -RepoPath 'latest.json'
        $manifest = ([System.Text.Encoding]::UTF8.GetString($manifestBytes)) | ConvertFrom-Json
        $remoteVer = $manifest.version
        Write-Host "  [OK] 云端最新版本: v$remoteVer （发布于 $($manifest.updatedAt)）" -ForegroundColor Green
        if (-not [string]::IsNullOrWhiteSpace($manifest.changelog)) {
            Write-Host "  [更新说明] $($manifest.changelog)" -ForegroundColor Gray
        }

        # Step 3: Base runtime installation (ONLY for new friends!)
        Write-Host ""
        if (-not $hasBase) {
            Write-Host "[3/4] 首次安装：正在下载 UE4SS 底座（仅本次需要，约 $([Math]::Round(($manifest.baseSizeBytes)/1MB, 1)) MB）..." -ForegroundColor Yellow
            $baseZipTmp = Join-Path $tmpDir 'ue4ss_base.zip'
            $baseReady = $false

            if ($localFullZip) {
                Write-Host "  发现同目录完整包 $($localFullZip.Name)，直接本地解压底座..." -ForegroundColor Cyan
                Expand-ZipFiltered -ZipPath $localFullZip.FullName -TargetWin64 $win64
                $baseReady = $true
            }

            if (-not $baseReady -and $manifest.baseMode -eq 'release' -and (-not [string]::IsNullOrWhiteSpace($manifest.baseUrl))) {
                try {
                    Write-Host "  从 Gitee Release 直链下载底座..." -ForegroundColor Gray
                    Download-UrlToFile -Url $manifest.baseUrl -OutFile $baseZipTmp
                    if (Test-ValidZipFile -FilePath $baseZipTmp -ExpectedSha256 $manifest.baseSha256) {
                        $baseReady = $true
                    } else {
                        Write-Warning "直链返回非 ZIP 内容，尝试分片下载通道..."
                    }
                } catch {
                    Write-Warning ("直链下载失败 ({0})，尝试分片下载通道..." -f $_.Exception.Message)
                }
            }

            if (-not $baseReady -and $manifest.baseParts -and $manifest.baseParts.Count -gt 0) {
                $totalP = $manifest.baseParts.Count
                $fsOut = [System.IO.File]::Create($baseZipTmp)
                try {
                    for ($idx = 0; $idx -lt $totalP; $idx++) {
                        $partPath = $manifest.baseParts[$idx]
                        Write-Host ("  下载底座分片 [{0}/{1}]..." -f ($idx + 1), $totalP) -ForegroundColor Gray
                        $chunk = Get-GiteeContentBytes -RepoPath $partPath
                        $fsOut.Write($chunk, 0, $chunk.Length)
                    }
                } finally {
                    $fsOut.Dispose()
                }
                if (Test-ValidZipFile -FilePath $baseZipTmp -ExpectedSha256 $manifest.baseSha256) {
                    $baseReady = $true
                }
            }

            if (-not $baseReady) {
                throw "无法下载 UE4SS 底座，请检查网络连接或联系房主重新发布底座。"
            }

            if (Test-Path $baseZipTmp) {
                Write-Host "  校验通过，正在解压 UE4SS 底座到游戏目录..." -ForegroundColor Gray
                Expand-ZipFiltered -ZipPath $baseZipTmp -TargetWin64 $win64
            }
            Write-Host "  [OK] UE4SS 底座安装完成！" -ForegroundColor Green
        } else {
            Write-Host "[3/4] 已检测到 UE4SS 底座，跳过底座下载（极速模式）。" -ForegroundColor Green
        }

        # Step 4: Scripts install/update (~175 KB)
        Write-Host ""
        if (-not $forceRepair -and $localVer -eq $remoteVer -and $scriptsOk) {
            Write-Host "[4/4] 本地脚本已是最新 v$remoteVer，无需重复下载！" -ForegroundColor Green
            Ensure-ModsTxtEnabled -Win64Dir $win64
        } else {
            $kb = [Math]::Round(($manifest.scriptsSizeBytes) / 1024.0, 1)
            Write-Host "[4/4] 正在拉取最新脚本 v$remoteVer（仅 $kb KB，SHA-256 校验）..." -ForegroundColor Yellow
            $scriptsPath = if ($manifest.scriptsPath) { $manifest.scriptsPath } else { 'dist/scripts_latest.zip' }
            $scriptsBytes = Get-GiteeContentBytes -RepoPath $scriptsPath
            $scriptsZipTmp = Join-Path $tmpDir 'scripts_latest.zip'
            [System.IO.File]::WriteAllBytes($scriptsZipTmp, $scriptsBytes)
            if (-not (Test-ValidZipFile -FilePath $scriptsZipTmp -ExpectedSha256 $manifest.scriptsSha256)) {
                throw "下载的脚本包格式损坏"
            }
            Expand-ZipFiltered -ZipPath $scriptsZipTmp -TargetWin64 $win64 -OnlyPrefix 'ue4ss\Mods\DGExterminatorPlay\'
            Ensure-ModsTxtEnabled -Win64Dir $win64
            Write-Host "  [OK] 脚本已更新至 v$remoteVer！" -ForegroundColor Green
        }
    } finally {
        if (Test-Path $tmpDir) {
            Remove-Item -Path $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

$finalVer = Get-LocalInstalledVersion -Win64Dir $win64
Write-Host ""
Write-Host "============================================================" -ForegroundColor Green
Write-Host ("  全部就绪！当前已安装版本: DGExterminatorPlay v{0}" -f $(if ($finalVer) { $finalVer } else { '未知' })) -ForegroundColor Green
Write-Host "============================================================" -ForegroundColor Green
Write-Host "【房主开局选模式】" -ForegroundColor Cyan
Write-Host "  0            ：大厅/局内打开玩法菜单（1=随机1vN / 2=指定 / 3=原版 / 4=单Boss / 5=双Boss）"
Write-Host "  1~4 / 空格   ：等待期切换巡礼/铁笼/地洞/落客点视角（货车驶入自动追焦，下车自动接管）"
Write-Host "【变身灭杀员后的按键（随时按 F1 显示/隐藏键位卡）】" -ForegroundColor Cyan
Write-Host "  鼠标左键 / I ：抓捕 / 攻击（扛着浣熊靠近铁笼自动/按左键、I、Q 一键入笼）"
Write-Host "  H            ：二连踢（联机踢飞浣熊 / 踢道具 / 踹门）"
Write-Host "  Q            ：捡起附近物品"
Write-Host "  Y            ：向前投掷物品"
Write-Host "  T            ：开关手电筒（开灯侦测光锥 / 关灯潜行静步）"
Write-Host "  G            ：暴怒吼叫 / 被扑脸时全员甩飞挣脱"
Write-Host "  C            ：现场布设捕鼠夹"
Write-Host "  V            ：原生 8 槽灭杀员表情轮盘（左键选动作，中心取消；兼容 X+1~8）"
Write-Host "  F1           ：随时显示 / 隐藏键位速查卡"
Write-Host "  排障反馈     ：如遇 Bug，随时双击本脚本输入 4 回车即可自动打包并复制日志压缩包" -ForegroundColor Yellow
if ($gameProc -and [string]::IsNullOrWhiteSpace($OVERRIDE_DIR)) {
    Write-Host ""
    Write-Host "[提示] 游戏正在运行中：在主菜单按 Ctrl+R 即可热重载生效，或重启游戏。" -ForegroundColor Yellow
} elseif ([string]::IsNullOrWhiteSpace($REQ_ACTION)) {
    Write-Host ""
    $launch = Read-Host '是否立即通过 Steam 启动 Dumpster Gang？(输入 Y 回车启动，直接回车退出)'
    if ($launch -match '^[Yy]') {
        Start-Process ("steam://rungameid/$STEAM_APPID")
        Write-Host "已发起 Steam 启动请求，祝开黑愉快！" -ForegroundColor Green
    }
}
