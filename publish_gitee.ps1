param(
    [switch]$UploadBase,
    [switch]$ForceChunks,
    [string]$Changelog = ""
)

$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem
Add-Type -AssemblyName System.Net.Http

$WorkspaceMod  = Split-Path -Parent $MyInvocation.MyCommand.Path
$WorkspaceRoot = Split-Path -Parent $WorkspaceMod
$ConfigFile    = Join-Path $WorkspaceMod 'gitee_config.json'
$DeployScript  = Join-Path $WorkspaceMod 'deploy.ps1'
$TemplateBat   = Join-Path $WorkspaceMod 'installer_template.bat'
$OutFriendBat  = Join-Path $WorkspaceRoot '一键安装更新灭杀员Mod.bat'

$GameWin64     = 'F:\Program Files (x86)\Steam\steamapps\common\Dumpster Gang\RaccoonGame\Binaries\Win64'
$GameUe4ss     = Join-Path $GameWin64 'ue4ss'

# 1. Load & validate Gitee config
if (-not (Test-Path $ConfigFile)) {
    throw "Missing $ConfigFile"
}
$cfg = [System.IO.File]::ReadAllText($ConfigFile, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
if ([string]::IsNullOrWhiteSpace($cfg.owner) -or $cfg.owner -eq 'YOUR_GITEE_USERNAME' -or
    [string]::IsNullOrWhiteSpace($cfg.repo) -or
    [string]::IsNullOrWhiteSpace($cfg.token) -or $cfg.token -eq 'YOUR_GITEE_PRIVATE_TOKEN') {
    Write-Host "请先编辑 $ConfigFile 填入你的 Gitee 用户名、公开仓库名和私人令牌：" -ForegroundColor Yellow
    Write-Host "  1. 登录 https://gitee.com 新建一个【公开】仓库（勾选使用 Readme 初始化仓库，默认分支 master）" -ForegroundColor Gray
    Write-Host "  2. 打开 https://gitee.com/profile/personal_access_tokens 生成一个私人令牌（勾选 projects 权限）" -ForegroundColor Gray
    Write-Host "  3. 把 owner、repo、token 填入 $ConfigFile 后重新运行本脚本" -ForegroundColor Gray
    exit 1
}

$Owner  = $cfg.owner.Trim()
$Repo   = $cfg.repo.Trim()
$Branch = if ([string]::IsNullOrWhiteSpace($cfg.branch)) { 'master' } else { $cfg.branch.Trim() }
$Token  = $cfg.token.Trim()
$ApiBase = "https://gitee.com/api/v5/repos/$Owner/$Repo"

# 2. Run local static verify + sync + build scripts zip
Write-Host "==== [1/5] 本地静态校验与构建增量脚本包 ====" -ForegroundColor Cyan
& $DeployScript -ScriptsOnly

$configLua = [System.IO.File]::ReadAllText((Join-Path $WorkspaceMod 'Scripts\config.lua'), [System.Text.Encoding]::UTF8)
if ($configLua -match 'version\s*=\s*"([^"]+)"') {
    $Version = $Matches[1]
} else {
    throw "无法从 config.lua 解析版本号"
}
$ScriptsZip = Join-Path $WorkspaceRoot ("DGExterminatorPlay_ScriptsUpdate_v{0}.zip" -f $Version)
if (-not (Test-Path $ScriptsZip)) {
    throw "找不到增量包: $ScriptsZip"
}
$ScriptsSha256 = (Get-FileHash -Path $ScriptsZip -Algorithm SHA256).Hash
$ScriptsSize   = (Get-Item $ScriptsZip).Length

# Helper: Gitee Contents API upsert (GET existing sha -> POST or PUT)
function Publish-GiteeContentBytes {
    param(
        [string]$RepoPath,
        [byte[]]$Bytes,
        [string]$Message
    )
    $encodedPath = ($RepoPath.Split('/') | ForEach-Object { [Uri]::EscapeDataString($_) }) -join '/'
    $getUrl = "$ApiBase/contents/$encodedPath`?ref=$([Uri]::EscapeDataString($Branch))&access_token=$([Uri]::EscapeDataString($Token))"
    $existingSha = $null
    try {
        $existing = Invoke-RestMethod -Uri $getUrl -Method Get -TimeoutSec 30
        if ($existing -and $existing.sha) {
            $existingSha = $existing.sha
        }
    } catch {
        # 404 means file does not exist yet
        $existingSha = $null
    }

    $b64 = [Convert]::ToBase64String($Bytes)
    $payload = @{
        access_token = $Token
        content      = $b64
        message      = $Message
        branch       = $Branch
    }
    $putUrl = "$ApiBase/contents/$encodedPath"
    if ($existingSha) {
        $payload.sha = $existingSha
        $json = $payload | ConvertTo-Json -Depth 4
        $utf8 = [System.Text.Encoding]::UTF8.GetBytes($json)
        $resp = Invoke-RestMethod -Uri $putUrl -Method Put -ContentType 'application/json; charset=utf-8' -Body $utf8 -TimeoutSec 60
        return $resp
    } else {
        $json = $payload | ConvertTo-Json -Depth 4
        $utf8 = [System.Text.Encoding]::UTF8.GetBytes($json)
        $resp = Invoke-RestMethod -Uri $putUrl -Method Post -ContentType 'application/json; charset=utf-8' -Body $utf8 -TimeoutSec 60
        return $resp
    }
}

function Get-RemoteLatestManifest {
    $url = "$ApiBase/contents/latest.json?ref=$([Uri]::EscapeDataString($Branch))&access_token=$([Uri]::EscapeDataString($Token))"
    try {
        $resp = Invoke-RestMethod -Uri $url -Method Get -TimeoutSec 20
        if ($resp -and $resp.content) {
            $raw = [System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String(($resp.content -replace '\s', '')))
            return ($raw | ConvertFrom-Json)
        }
    } catch {
        return $null
    }
    return $null
}

# Helper: Build clean UE4SSBase.zip (~8.3 MB, runtime only, no scripts/logs/DGLocalControls)
function Build-Ue4ssBaseZip {
    param([string]$OutPath)
    if (Test-Path $OutPath) { Remove-Item $OutPath -Force }
    $z = [System.IO.Compression.ZipFile]::Open($OutPath, [System.IO.Compression.ZipArchiveMode]::Create)
    try {
        [void][System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($z, (Join-Path $GameWin64 'dwmapi.dll'), 'dwmapi.dll', [System.IO.Compression.CompressionLevel]::Optimal)
        [void][System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($z, (Join-Path $GameUe4ss 'UE4SS.dll'), 'ue4ss\UE4SS.dll', [System.IO.Compression.CompressionLevel]::Optimal)
        [void][System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($z, (Join-Path $GameUe4ss 'UE4SS-settings.ini'), 'ue4ss\UE4SS-settings.ini', [System.IO.Compression.CompressionLevel]::Optimal)
        $lic = Join-Path $GameUe4ss 'LICENSE'
        if (Test-Path $lic) {
            [void][System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($z, $lic, 'ue4ss\LICENSE', [System.IO.Compression.CompressionLevel]::Optimal)
        }
        $sharedDir = Join-Path $GameUe4ss 'Mods\shared'
        if (Test-Path $sharedDir) {
            foreach ($sf in (Get-ChildItem -Path $sharedDir -Recurse -File)) {
                $rel = $sf.FullName.Substring($sharedDir.Length).TrimStart('\')
                [void][System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($z, $sf.FullName, ("ue4ss\Mods\shared\{0}" -f $rel), [System.IO.Compression.CompressionLevel]::Optimal)
            }
        }
    } finally {
        $z.Dispose()
    }
}

# Helper: Upload file to Gitee Release tag 'ue4ss-base' using HttpClient MultipartFormDataContent
function Publish-GiteeBaseRelease {
    param([string]$BaseZipPath)
    $tag = 'ue4ss-base'
    $rel = $null
    try {
        $rel = Invoke-RestMethod -Uri "$ApiBase/releases/tags/$tag`?access_token=$([Uri]::EscapeDataString($Token))" -Method Get -TimeoutSec 30
    } catch {
        $rel = $null
    }

    if (-not $rel) {
        Write-Host "  创建 Gitee Release ($tag)..." -ForegroundColor Gray
        $relBody = @{
            access_token     = $Token
            tag_name         = $tag
            name             = 'UE4SS Base Runtime (4.0.0)'
            body             = 'UE4SS v4.0.0 base files for DGExterminatorPlay (downloaded once for new players).'
            target_commitish = $Branch
            prerelease       = $false
        } | ConvertTo-Json -Depth 4
        $rel = Invoke-RestMethod -Uri "$ApiBase/releases" -Method Post -ContentType 'application/json; charset=utf-8' -Body ([System.Text.Encoding]::UTF8.GetBytes($relBody)) -TimeoutSec 30
    }

    $relId = $rel.id
    $fileName = [System.IO.Path]::GetFileName($BaseZipPath)

    # Remove old attachment with same name if present
    try {
        $attachList = Invoke-RestMethod -Uri "$ApiBase/releases/$relId/attach_files?access_token=$([Uri]::EscapeDataString($Token))" -Method Get -TimeoutSec 30
        foreach ($a in $attachList) {
            if ($a.name -eq $fileName) {
                Invoke-RestMethod -Uri "$ApiBase/releases/$relId/attach_files/$($a.id)?access_token=$([Uri]::EscapeDataString($Token))" -Method Delete -TimeoutSec 30 | Out-Null
            }
        }
    } catch {}

    Write-Host "  上传 UE4SS 底座附件到 Gitee Release ($fileName)..." -ForegroundColor Gray
    $client = New-Object System.Net.Http.HttpClient
    $client.Timeout = [TimeSpan]::FromMinutes(5)
    try {
        $mp = New-Object System.Net.Http.MultipartFormDataContent
        $mp.Add((New-Object System.Net.Http.StringContent($Token)), 'access_token')
        $fs = [System.IO.File]::OpenRead($BaseZipPath)
        try {
            $sc = New-Object System.Net.Http.StreamContent($fs)
            $sc.Headers.ContentType = [System.Net.Http.Headers.MediaTypeHeaderValue]::Parse('application/octet-stream')
            $mp.Add($sc, 'file', $fileName)
            $respMsg = $client.PostAsync("$ApiBase/releases/$relId/attach_files", $mp).GetAwaiter().GetResult()
            $respTxt = $respMsg.Content.ReadAsStringAsync().GetAwaiter().GetResult()
            if (-not $respMsg.IsSuccessStatusCode) {
                throw "Release attachment upload failed ($($respMsg.StatusCode)): $respTxt"
            }
            $attach = $respTxt | ConvertFrom-Json
            return $attach.browser_download_url
        } finally {
            $fs.Dispose()
            $mp.Dispose()
        }
    } finally {
        $client.Dispose()
    }
}

# Helper: Self-test whether an unauthenticated client can download a valid ZIP (PK header) from URL
function Test-PublicZipUrl {
    param([string]$Url)
    if ([string]::IsNullOrWhiteSpace($Url)) { return $false }
    try {
        $req = [System.Net.HttpWebRequest]::Create($Url)
        $req.Method = 'GET'
        $req.Timeout = 15000
        $req.AllowAutoRedirect = $true
        $req.UserAgent = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64)'
        $req.AddRange(0, 3)
        $resp = $req.GetResponse()
        try {
            $st = $resp.GetResponseStream()
            $buf = New-Object byte[] 4
            $read = $st.Read($buf, 0, 4)
            $st.Dispose()
            return ($read -ge 2 -and $buf[0] -eq 0x50 -and $buf[1] -eq 0x4B)
        } finally {
            $resp.Dispose()
        }
    } catch {
        return $false
    }
}

# Helper: Upload UE4SSBase.zip split into 800KB chunks via Contents API (100% exempt from Gitee login wall)
function Publish-GiteeBaseChunks {
    param([string]$BaseZipPath)
    $allBytes = [System.IO.File]::ReadAllBytes($BaseZipPath)
    $chunkSize = 800 * 1024
    $parts = @()
    $idx = 0
    $offset = 0
    $totalParts = [Math]::Ceiling($allBytes.Length / [double]$chunkSize)
    while ($offset -lt $allBytes.Length) {
        $idx++
        $take = [Math]::Min($chunkSize, $allBytes.Length - $offset)
        $slice = New-Object byte[] $take
        [Array]::Copy($allBytes, $offset, $slice, 0, $take)
        $partPath = ("dist/base_parts/ue4ss_base.part{0:D2}" -f $idx)
        Write-Host ("  上传底座分片 [{0}/{1}] {2} ({3} KB)..." -f $idx, $totalParts, $partPath, [Math]::Round($take / 1024.0, 1)) -ForegroundColor Gray
        Publish-GiteeContentBytes -RepoPath $partPath -Bytes $slice -Message ("Upload UE4SS base part {0}/{1}" -f $idx, $totalParts) | Out-Null
        $parts += $partPath
        $offset += $take
    }
    return $parts
}

# 3. Check remote manifest & upload UE4SS base if needed
Write-Host "==== [2/5] 检查云端底座与版本清单 ====" -ForegroundColor Cyan
$prevManifest = Get-RemoteLatestManifest
$baseMode   = if ($prevManifest -and $prevManifest.baseMode) { $prevManifest.baseMode } else { $null }
$baseUrl    = if ($prevManifest -and $prevManifest.baseUrl) { $prevManifest.baseUrl } else { '' }
$baseParts  = if ($prevManifest -and $prevManifest.baseParts) { @($prevManifest.baseParts) } else { @() }
$baseSha256 = if ($prevManifest -and $prevManifest.baseSha256) { $prevManifest.baseSha256 } else { '' }
$baseSize   = if ($prevManifest -and $prevManifest.baseSizeBytes) { [long]$prevManifest.baseSizeBytes } else { 0 }

$needBaseUpload = $UploadBase -or $ForceChunks -or [string]::IsNullOrWhiteSpace($baseSha256) -or [string]::IsNullOrWhiteSpace($baseMode)
if ($needBaseUpload) {
    $BaseZip = Join-Path $WorkspaceRoot 'DGExterminatorPlay_UE4SSBase.zip'
    Write-Host "  打包 UE4SS 公共底座 ($BaseZip)..." -ForegroundColor Gray
    Build-Ue4ssBaseZip -OutPath $BaseZip
    $baseSha256 = (Get-FileHash -Path $BaseZip -Algorithm SHA256).Hash
    $baseSize   = (Get-Item $BaseZip).Length

    $releaseOk = $false
    if (-not $ForceChunks) {
        try {
            $dlUrl = Publish-GiteeBaseRelease -BaseZipPath $BaseZip
            Write-Host "  自检底座公网免登录下载: $dlUrl" -ForegroundColor Gray
            if (Test-PublicZipUrl -Url $dlUrl) {
                $baseMode  = 'release'
                $baseUrl   = $dlUrl
                $baseParts = @()
                $releaseOk = $true
                Write-Host "  [OK] Gitee Release 底座公网免登录下载验证通过！" -ForegroundColor Green
            } else {
                Write-Warning "Gitee Release 附件检测到登录墙或非 ZIP 响应，自动切换为 API 分片免登录方案..."
            }
        } catch {
            Write-Warning ("Gitee Release 上传失败 ({0})，自动切换为 API 分片免登录方案..." -f $_.Exception.Message)
        }
    }

    if (-not $releaseOk) {
        $baseParts = Publish-GiteeBaseChunks -BaseZipPath $BaseZip
        $baseMode  = 'chunks'
        $baseUrl   = ''
        Write-Host "  [OK] UE4SS 底座已通过 API 分片上传完成（共 $($baseParts.Count) 片，100% 免登录直下）" -ForegroundColor Green
    }
} else {
    Write-Host "  [SKIP] 云端已存在 UE4SS 底座 (mode=$baseMode, sha256=$($baseSha256.Substring(0,12))...)，本次仅发布 80KB 脚本更新！" -ForegroundColor Green
}

# 4. Upload latest 80KB scripts zip & latest.json via Contents API
Write-Host "==== [3/5] 上传最新脚本包 (v$Version, $([Math]::Round($ScriptsSize/1024.0, 1)) KB) ====" -ForegroundColor Cyan
$scriptsBytes = [System.IO.File]::ReadAllBytes($ScriptsZip)
Publish-GiteeContentBytes -RepoPath 'dist/scripts_latest.zip' -Bytes $scriptsBytes -Message "Release DGExterminatorPlay v$Version scripts" | Out-Null
Write-Host "  [OK] dist/scripts_latest.zip 上传完成" -ForegroundColor Green

Write-Host "==== [4/5] 更新云端版本清单 latest.json ====" -ForegroundColor Cyan
$manifestObj = [ordered]@{
    version          = $Version
    updatedAt        = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
    changelog        = $Changelog
    scriptsPath      = 'dist/scripts_latest.zip'
    scriptsSha256    = $ScriptsSha256
    scriptsSizeBytes = $ScriptsSize
    baseMode         = $baseMode
    baseUrl          = $baseUrl
    baseParts        = $baseParts
    baseSha256       = $baseSha256
    baseSizeBytes    = $baseSize
}
$manifestJson = $manifestObj | ConvertTo-Json -Depth 5
Publish-GiteeContentBytes -RepoPath 'latest.json' -Bytes ([System.Text.Encoding]::UTF8.GetBytes($manifestJson)) -Message "Update latest.json to v$Version" | Out-Null
Write-Host "  [OK] latest.json 已更新为 v$Version" -ForegroundColor Green

# 5. Stamp universal friend installer .bat with public repo info (NEVER includes token!)
Write-Host "==== [5/5] 生成朋友万能安装/更新脚本 ====" -ForegroundColor Cyan
if (-not (Test-Path $TemplateBat)) {
    throw "缺少模板文件: $TemplateBat"
}
$tplText = [System.IO.File]::ReadAllText($TemplateBat, [System.Text.Encoding]::UTF8)
$stamped = $tplText.Replace('__GITEE_OWNER__', $Owner).Replace('__GITEE_REPO__', $Repo).Replace('__GITEE_BRANCH__', $Branch)
$stamped = ($stamped -replace "`r?`n", "`r`n")
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
[System.IO.File]::WriteAllText($OutFriendBat, $stamped, $utf8NoBom)

Write-Host ""
Write-Host "==== 发布完成！v$Version 已上线 Gitee ($Owner/$Repo) ====" -ForegroundColor Green
Write-Host "  朋友万能脚本（只需发给朋友一次，以后双击自动更新）:" -ForegroundColor Cyan
Write-Host "  $OutFriendBat" -ForegroundColor White
