param(
    [switch]$ScriptsOnly,
    [switch]$NoZip,
    [switch]$NoGameSync
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem

$WorkspaceMod  = Split-Path -Parent $MyInvocation.MyCommand.Path
$WorkspaceRoot = Split-Path -Parent $WorkspaceMod
$SrcScripts    = Join-Path $WorkspaceMod 'Scripts'

$GameWin64     = 'F:\Program Files (x86)\Steam\steamapps\common\Dumpster Gang\RaccoonGame\Binaries\Win64'
$GameUe4ss     = Join-Path $GameWin64 'ue4ss'
$GameModDir    = Join-Path $GameUe4ss 'Mods\DGExterminatorPlay'
$GameScripts   = Join-Path $GameModDir 'Scripts'

# 1. Read version from config.lua
$configPath = Join-Path $SrcScripts 'config.lua'
$configText = [System.IO.File]::ReadAllText($configPath, [System.Text.Encoding]::UTF8)
if ($configText -match 'version\s*=\s*"([^"]+)"') {
    $Version = $Matches[1]
} else {
    throw "Cannot parse version from $configPath"
}

$modeTag = if ($NoGameSync) { ' [NoGameSync]' } else { '' }
Write-Host "==== DGExterminatorPlay v$Version Verify & Deploy$modeTag ====" -ForegroundColor Cyan

# 2. Static check: Lua lexical block/bracket balance + forbidden API scan
$luaFiles = Get-ChildItem -Path $SrcScripts -Filter '*.lua' | Sort-Object Name
if ($luaFiles.Count -lt 28) {
    Write-Warning "Expected at least 28 .lua scripts, found $($luaFiles.Count)"
}

$forbiddenPatterns = @(
    @{ Name = 'FindAllOf("Actor")'; Pattern = 'FindAllOf\s*\(\s*["'']Actor["'']\s*\)' },
    @{ Name = 'IsHoldingThrowableItem_Int'; Pattern = 'IsHoldingThrowableItem_Int' },
    @{ Name = 'SpawnThrowItem'; Pattern = 'SpawnThrowItem' }
)

function Test-LuaFile {
    param([string]$FilePath)
    $text = [System.IO.File]::ReadAllText($FilePath, [System.Text.Encoding]::UTF8)
    $len = $text.Length
    $i = 0
    $depth = 0
    $parens = 0
    $braces = 0
    $brackets = 0
    $codeOnly = New-Object System.Text.StringBuilder

    while ($i -lt $len) {
        $ch = $text[$i]

        # Comments: --[[ ... ]] or -- ...
        if ($ch -eq '-' -and ($i + 1) -lt $len -and $text[$i + 1] -eq '-') {
            $i += 2
            if ($i -lt $len -and $text[$i] -eq '[') {
                $eq = 0
                $j = $i + 1
                while ($j -lt $len -and $text[$j] -eq '=') { $eq++; $j++ }
                if ($j -lt $len -and $text[$j] -eq '[') {
                    $closeTag = ']' + ('=' * $eq) + ']'
                    $endIdx = $text.IndexOf($closeTag, $j + 1, [System.StringComparison]::Ordinal)
                    if ($endIdx -lt 0) { throw "Unclosed long comment in $FilePath" }
                    $i = $endIdx + $closeTag.Length
                    continue
                }
            }
            while ($i -lt $len -and $text[$i] -ne "`n") { $i++ }
            [void]$codeOnly.Append("`n")
            continue
        }

        # Long string: [[ ... ]] or [=[ ... ]=]
        if ($ch -eq '[') {
            $eq = 0
            $j = $i + 1
            while ($j -lt $len -and $text[$j] -eq '=') { $eq++; $j++ }
            if ($j -lt $len -and $text[$j] -eq '[') {
                $closeTag = ']' + ('=' * $eq) + ']'
                $endIdx = $text.IndexOf($closeTag, $j + 1, [System.StringComparison]::Ordinal)
                if ($endIdx -lt 0) { throw "Unclosed long string in $FilePath" }
                $i = $endIdx + $closeTag.Length
                [void]$codeOnly.Append('""')
                continue
            }
        }

        # Quoted strings
        if ($ch -eq '"' -or $ch -eq "'") {
            $quote = $ch
            $start = $i
            $i++
            while ($i -lt $len) {
                $c = $text[$i]
                if ($c -eq '\') {
                    $i += 2
                    continue
                }
                if ($c -eq $quote) {
                    $i++
                    break
                }
                $i++
            }
            [void]$codeOnly.Append($text.Substring($start, $i - $start))
            continue
        }

        # Delimiters
        if ($ch -eq '(') { $parens++ }
        elseif ($ch -eq ')') { $parens-- }
        elseif ($ch -eq '{') { $braces++ }
        elseif ($ch -eq '}') { $braces-- }
        elseif ($ch -eq '[') { $brackets++ }
        elseif ($ch -eq ']') { $brackets-- }

        # Identifiers / keywords
        if ($ch -match '[A-Za-z_]') {
            $start = $i
            while ($i -lt $len -and $text[$i] -match '[A-Za-z0-9_]') { $i++ }
            $word = $text.Substring($start, $i - $start)
            [void]$codeOnly.Append($word)

            # Check previous non-whitespace char to ignore member names after . or :
            $p = $start - 1
            while ($p -ge 0 -and ($text[$p] -eq ' ' -or $text[$p] -eq "`t")) { $p-- }
            $isMember = ($p -ge 0 -and ($text[$p] -eq '.' -or $text[$p] -eq ':'))

            if (-not $isMember) {
                if ($word -eq 'function' -or $word -eq 'if' -or $word -eq 'do' -or $word -eq 'repeat') {
                    $depth++
                } elseif ($word -eq 'end' -or $word -eq 'until') {
                    $depth--
                }
            }
            continue
        }

        [void]$codeOnly.Append($ch)
        $i++
    }

    $codeStr = $codeOnly.ToString()
    $badHits = @()
    foreach ($fp in $forbiddenPatterns) {
        if ($codeStr -match $fp.Pattern) {
            $badHits += $fp.Name
        }
    }

    return [PSCustomObject]@{
        File      = [System.IO.Path]::GetFileName($FilePath)
        Depth     = $depth
        Parens    = $parens
        Braces    = $braces
        Brackets  = $brackets
        Forbidden = ($badHits -join ', ')
    }
}

$checkFailed = $false
foreach ($f in $luaFiles) {
    $res = Test-LuaFile -FilePath $f.FullName
    $ok = ($res.Depth -eq 0 -and $res.Parens -eq 0 -and $res.Braces -eq 0 -and $res.Brackets -eq 0 -and [string]::IsNullOrEmpty($res.Forbidden))
    $status = if ($ok) { 'OK' } else { 'FAIL' }
    Write-Host ("  [{0}] {1,-16} depth={2} parens={3} braces={4} brackets={5} forbidden=[{6}]" -f $status, $res.File, $res.Depth, $res.Parens, $res.Braces, $res.Brackets, $res.Forbidden)
    if (-not $ok) { $checkFailed = $true }
}
if ($checkFailed) {
    throw "Static Lua verification failed! Aborting deploy."
}

# 3. Sync to local game directory & verify SHA-256 (skipped when -NoGameSync)
if ($NoGameSync) {
    Write-Host "[OK] Skipped Steam game directory sync (-NoGameSync; $($luaFiles.Count)/$($luaFiles.Count) scripts statically verified, Steam untouched)." -ForegroundColor Yellow
} else {
    if (-not (Test-Path $GameScripts)) {
        New-Item -ItemType Directory -Path $GameScripts -Force | Out-Null
    }
    Copy-Item -Path (Join-Path $WorkspaceMod 'enabled.txt') -Destination (Join-Path $GameModDir 'enabled.txt') -Force
    foreach ($f in $luaFiles) {
        $dst = Join-Path $GameScripts $f.Name
        Copy-Item -Path $f.FullName -Destination $dst -Force
        $hSrc = (Get-FileHash -Path $f.FullName -Algorithm SHA256).Hash
        $hDst = (Get-FileHash -Path $dst -Algorithm SHA256).Hash
        if ($hSrc -ne $hDst) {
            throw "SHA-256 mismatch after copy for $($f.Name)"
        }
    }
    Write-Host "[OK] Synced $($luaFiles.Count)/$($luaFiles.Count) scripts to game directory (SHA-256 100% matched)." -ForegroundColor Green
}

if ($NoZip) {
    Write-Host "Skipped zip generation (-NoZip)." -ForegroundColor Yellow
    exit 0
}

function Add-ZipFileEntry {
    param(
        [System.IO.Compression.ZipArchive]$Zip,
        [string]$SourceFile,
        [string]$EntryName
    )
    [void][System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($Zip, $SourceFile, $EntryName, [System.IO.Compression.CompressionLevel]::Optimal)
}

function Add-ZipTextEntry {
    param(
        [System.IO.Compression.ZipArchive]$Zip,
        [string]$EntryName,
        [string]$Content
    )
    $entry = $Zip.CreateEntry($EntryName, [System.IO.Compression.CompressionLevel]::Optimal)
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    $sw = New-Object System.IO.StreamWriter($entry.Open(), $utf8NoBom)
    $sw.Write($Content)
    $sw.Dispose()
}

# 4. Build ~40KB scripts-only hot-update zip
$scriptsZipPath = Join-Path $WorkspaceRoot ("DGExterminatorPlay_ScriptsUpdate_v{0}.zip" -f $Version)
if (Test-Path $scriptsZipPath) { Remove-Item $scriptsZipPath -Force }

$updateGuide = @"
=== Dumpster Gang 灭杀员联机插件 (DGExterminatorPlay v$Version) 脚本增量更新包 ===

【适用对象】之前已经安装过完整 FriendPack（UE4SS.dll / dwmapi.dll）的朋友。

【极速更新步骤（5 秒完成）】
1. Steam 右键 Dumpster Gang -> 管理 -> 浏览本地文件 -> 进入 RaccoonGame\Binaries\Win64
2. 将本压缩包直接解压覆盖到 Win64 文件夹（仅更新 $($luaFiles.Count) 个 Lua 脚本）
3. 重启游戏（或在主菜单按 Ctrl+R 重载），打开 Win64\ue4ss\UE4SS.log 搜 v$Version 确认生效
"@

$zScripts = [System.IO.Compression.ZipFile]::Open($scriptsZipPath, [System.IO.Compression.ZipArchiveMode]::Create)
try {
    Add-ZipFileEntry -Zip $zScripts -SourceFile (Join-Path $WorkspaceMod 'enabled.txt') -EntryName 'ue4ss\Mods\DGExterminatorPlay\enabled.txt'
    foreach ($f in $luaFiles) {
        Add-ZipFileEntry -Zip $zScripts -SourceFile $f.FullName -EntryName ("ue4ss\Mods\DGExterminatorPlay\Scripts\{0}" -f $f.Name)
    }
    Add-ZipTextEntry -Zip $zScripts -EntryName '更新说明.txt' -Content $updateGuide
} finally {
    $zScripts.Dispose()
}
$scriptsSizeKB = [Math]::Round((Get-Item $scriptsZipPath).Length / 1024.0, 1)
Write-Host "[OK] Built scripts update zip: $scriptsZipPath ($scriptsSizeKB KB)" -ForegroundColor Green

# 5. Build full FriendPack zip (unless -ScriptsOnly)
if (-not $ScriptsOnly) {
    $fullZipPath = Join-Path $WorkspaceRoot ("DGExterminatorPlay_FriendPack_v{0}.zip" -f $Version)
    if (Test-Path $fullZipPath) { Remove-Item $fullZipPath -Force }

    $installGuide = @"
=== Dumpster Gang 灭杀员联机插件 (DGExterminatorPlay v$Version) 好友完整安装包 ===

【安装/更新步骤（房主和所有好友均需安装同一版本）】
1. Steam 右键 Dumpster Gang -> 管理 -> 浏览本地文件 -> 进入 RaccoonGame\Binaries\Win64
2. 将本压缩包内全部文件直接解压覆盖到 Win64 文件夹，重启游戏
3. 进入主菜单后，可打开 Win64\ue4ss\UE4SS.log 搜索 v$Version 确认加载成功
   （若之前已装过完整包，后续可用轻量 ScriptsUpdate 包直接覆盖，或双击“一键安装更新灭杀员Mod.bat”自动更新）

【开局玩法选择（房主操作）】
- 大厅打开任务板选地图（或选完关板后）：顶部自动弹出玩法条，按 1=随机1vN / 2=指定灭杀员 / 3=原版合作
- 大厅任意时刻 / 进图未开打前：按 0 随时打开玩法菜单（含 4=单Boss图 Map_Hideout_02 / 5=双Boss图 Map_Hideout_1B 免存档直通）
- 开局等待期（延迟到达地图）：按 1=巡礼/暂停 / 2=铁笼 / 3=地洞 / 4=落客点 / 空格=切机位，警报触发自动切入场追焦
- 支持地图：13 张常规正式图 + 单/双 Boss 图（1v2/1v3 含动态人数平衡曲线与对局战报）

【变身灭杀员后的按键（随时按 F1 显示/隐藏键位卡）】
- 鼠标左键 / I ：抓捕 / 攻击（扛着浣熊靠近铁笼自动/按左键、I、Q 一键入笼）
- H            ：二连踢（踹门 / 联机踢飞浣熊 / 踢物品）
- Q            ：捡起附近物品（含弯腰动画）
- Y            ：向前投掷物品
- T            ：开关手电筒（开灯前锥侦测；关灯潜行静步+听觉增强）
- G            ：暴怒吼叫 / 被扑脸时全员甩飞挣脱
- C            ：现场布设捕鼠夹（冷却 18s，最多 3 枚 / 1v3 最多 4 枚）
- V            ：打开原生 8 槽灭杀员表情轮盘（鼠标左键确认，中心取消；兼容旧 X+1~8）
- F1           ：打开 / 关闭按键提示卡
"@

    $modsTxt = "DGExterminatorPlay : 1`r`n"

    $zFull = [System.IO.Compression.ZipFile]::Open($fullZipPath, [System.IO.Compression.ZipArchiveMode]::Create)
    try {
        Add-ZipFileEntry -Zip $zFull -SourceFile (Join-Path $GameWin64 'dwmapi.dll') -EntryName 'dwmapi.dll'
        Add-ZipFileEntry -Zip $zFull -SourceFile (Join-Path $GameUe4ss 'UE4SS.dll') -EntryName 'ue4ss\UE4SS.dll'
        Add-ZipFileEntry -Zip $zFull -SourceFile (Join-Path $GameUe4ss 'UE4SS-settings.ini') -EntryName 'ue4ss\UE4SS-settings.ini'
        $licPath = Join-Path $GameUe4ss 'LICENSE'
        if (Test-Path $licPath) {
            Add-ZipFileEntry -Zip $zFull -SourceFile $licPath -EntryName 'ue4ss\LICENSE'
        }

        $sharedDir = Join-Path $GameUe4ss 'Mods\shared'
        if (Test-Path $sharedDir) {
            $sharedFiles = Get-ChildItem -Path $sharedDir -Recurse -File
            foreach ($sf in $sharedFiles) {
                $rel = $sf.FullName.Substring($sharedDir.Length).TrimStart('\')
                Add-ZipFileEntry -Zip $zFull -SourceFile $sf.FullName -EntryName ("ue4ss\Mods\shared\{0}" -f $rel)
            }
        }

        Add-ZipTextEntry -Zip $zFull -EntryName 'ue4ss\Mods\mods.txt' -Content $modsTxt
        Add-ZipFileEntry -Zip $zFull -SourceFile (Join-Path $WorkspaceMod 'enabled.txt') -EntryName 'ue4ss\Mods\DGExterminatorPlay\enabled.txt'
        foreach ($f in $luaFiles) {
            Add-ZipFileEntry -Zip $zFull -SourceFile $f.FullName -EntryName ("ue4ss\Mods\DGExterminatorPlay\Scripts\{0}" -f $f.Name)
        }
        Add-ZipTextEntry -Zip $zFull -EntryName '安装说明.txt' -Content $installGuide
    } finally {
        $zFull.Dispose()
    }
    $fullSizeMB = [Math]::Round((Get-Item $fullZipPath).Length / 1MB, 2)
    Write-Host "[OK] Built full FriendPack zip: $fullZipPath ($fullSizeMB MB)" -ForegroundColor Green
}

Write-Host "==== Deploy Complete (v$Version) ====" -ForegroundColor Cyan
exit 0
