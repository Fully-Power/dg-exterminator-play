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
    return ($count -ge 17)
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
$win64 = Find-GameWin64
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
Write-Host ("  [状态] 当前本地 Mod 版本: {0}" -f $(if ($localVer) { "v$localVer" } else { "未安装" })) -ForegroundColor Cyan

if ($DRY_RUN) {
    Write-Host ""
    Write-Host "[DRY-RUN] 环境自检通过（未修改任何游戏文件）。" -ForegroundColor Green
    exit 0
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

        # Step 4: Scripts install/update (~80 KB)
        Write-Host ""
        if ($localVer -eq $remoteVer -and $scriptsOk) {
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
Write-Host "  0            ：大厅/局内随时打开玩法菜单（1=随机1vN / 2=指定灭杀员 / 3=原版合作）"
Write-Host "  空格         ：灭杀员开局等待期电影运镜切换机位（货车下车后自动接管）"
Write-Host "【变身灭杀员后的按键（随时按 F1 显示/隐藏键位卡）】" -ForegroundColor Cyan
Write-Host "  鼠标左键 / I ：抓捕 / 攻击（扛着浣熊靠近铁笼自动/按左键、I、Q 一键入笼）"
Write-Host "  H            ：二连踢（踢浣熊 / 踢道具 / 踹门）"
Write-Host "  Q            ：捡起附近物品"
Write-Host "  Y            ：向前投掷物品"
Write-Host "  T            ：开关手电筒"
Write-Host "  G            ：暴怒吼叫 / 被扑脸时挣脱"
Write-Host "  X 再按 1~8   ：嘲讽 / 互动动作"
Write-Host "  F1           ：随时显示 / 隐藏键位速查卡"
if ($gameProc) {
    Write-Host ""
    Write-Host "[提示] 游戏正在运行中：在主菜单按 Ctrl+R 即可热重载生效，或重启游戏。" -ForegroundColor Yellow
} else {
    Write-Host ""
    $launch = Read-Host '是否立即通过 Steam 启动 Dumpster Gang？(输入 Y 回车启动，直接回车退出)'
    if ($launch -match '^[Yy]') {
        Start-Process ("steam://rungameid/$STEAM_APPID")
        Write-Host "已发起 Steam 启动请求，祝开黑愉快！" -ForegroundColor Green
    }
}
