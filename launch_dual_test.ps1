param(
    [string]$Map = 'Map_Lobby',
    [switch]$NoAutoConnect,
    [switch]$ClientSound,
    [switch]$MuteBoth,
    [int]$ResX = 0,
    [int]$ResY = 0,
    [switch]$CleanMirror,
    [switch]$NoVerify,
    [switch]$NoGameSync,
    [switch]$ReturnPids
)

$ErrorActionPreference = 'Stop'

$WorkspaceMod = Split-Path -Parent $MyInvocation.MyCommand.Path
$SrcScripts   = Join-Path $WorkspaceMod 'Scripts'
$GameRoot     = 'F:\Program Files (x86)\Steam\steamapps\common\Dumpster Gang'
$GameWin64    = Join-Path $GameRoot 'RaccoonGame\Binaries\Win64'
$GameUe4ss    = Join-Path $GameWin64 'ue4ss'

if (-not (Test-Path (Join-Path $GameWin64 'RaccoonGame-Win64-Shipping.exe'))) {
    throw "未找到游戏主程序: $GameWin64\RaccoonGame-Win64-Shipping.exe"
}

# 1. 检查 Steam 是否已登录运行（通过官方 SteamAppId=2870790 连接本地 Steam 鉴权）
$steamProc = Get-Process -Name 'steam' -ErrorAction SilentlyContinue
if (-not $steamProc) {
    Write-Warning '未检测到正在运行的 Steam 客户端！请先启动并登录 Steam（需拥有 Dumpster Gang）再运行本脚本。'
}

# 2. 静态校验最新 Lua 脚本（可选跳过 -NoVerify；携带 -NoGameSync 时绝不覆写 Steam 游戏目录）
if (-not $NoVerify) {
    $deployPs1 = Join-Path $WorkspaceMod 'deploy.ps1'
    if (Test-Path $deployPs1) {
        Write-Host '[1/4] 校验最新脚本...' -ForegroundColor Cyan
        & $deployPs1 -NoZip -NoGameSync:$NoGameSync | Out-Host
    }
}

# 3. 确定同盘轻量镜像目录（同盘 NTFS 硬链接 + 目录联接 = 几乎 0 额外硬盘占用，且 Host/Client 各自独立 UE4SS.log）
$gameDrive = Split-Path -Qualifier $GameRoot
$toolsParent = Join-Path $gameDrive '\DumpsterGangTools'
if (Test-Path $toolsParent) {
    $MirrorRoot = Join-Path $toolsParent 'DualTest'
} else {
    $MirrorRoot = Join-Path $gameDrive '\DumpsterGangDualTest'
}

# 仅关闭之前由本双开镜像启动的残留进程，绝不误杀正常 Steam 游玩窗口
$existing = Get-Process -Name 'RaccoonGame-Win64-Shipping' -ErrorAction SilentlyContinue
foreach ($p in $existing) {
    $pPath = $null
    try { $pPath = $p.Path } catch {}
    if ($pPath -and $pPath.StartsWith($MirrorRoot, [System.StringComparison]::OrdinalIgnoreCase)) {
        Write-Host "  关闭上次双开残留进程 PID=$($p.Id)..." -ForegroundColor DarkYellow
        Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
    }
}

function Remove-ReparseSafe {
    param([string]$TargetDir)
    if (-not (Test-Path $TargetDir)) { return }
    Get-ChildItem -Path $TargetDir -Recurse -Force -ErrorAction SilentlyContinue |
        Where-Object { $_.Attributes -band [IO.FileAttributes]::ReparsePoint } |
        Sort-Object { $_.FullName.Length } -Descending |
        ForEach-Object {
            if ($_.PSIsContainer) {
                cmd /c "rmdir `"$($_.FullName)`"" | Out-Null
            } else {
                Remove-Item $_.FullName -Force -ErrorAction SilentlyContinue
            }
        }
    Remove-Item $TargetDir -Recurse -Force -ErrorAction SilentlyContinue
}

if ($CleanMirror -and (Test-Path $MirrorRoot)) {
    Write-Host "[2/4] 清理旧镜像目录: $MirrorRoot" -ForegroundColor Yellow
    Remove-ReparseSafe -TargetDir $MirrorRoot
}

$sameDrive = ((Split-Path -Qualifier $MirrorRoot).ToUpper() -eq $gameDrive.ToUpper())

function Ensure-Junction {
    param([string]$LinkPath, [string]$TargetPath)
    if (Test-Path $LinkPath) { return }
    cmd /c "mklink /J `"$LinkPath`" `"$TargetPath`"" | Out-Null
    if (-not (Test-Path $LinkPath)) {
        throw "创建目录联接失败: $LinkPath -> $TargetPath"
    }
}

function Ensure-ExeOrDll {
    param([string]$DstPath, [string]$SrcPath)
    if (Test-Path $DstPath) {
        $srcLen = (Get-Item $SrcPath).Length
        $dstLen = (Get-Item $DstPath).Length
        if ($srcLen -eq $dstLen) { return }
        Remove-Item $DstPath -Force
    }
    if ($sameDrive) {
        cmd /c "mklink /H `"$DstPath`" `"$SrcPath`"" | Out-Null
        if (Test-Path $DstPath) { return }
    }
    Copy-Item -Path $SrcPath -Destination $DstPath -Force
}

Write-Host "[2/4] 准备 Host / Client 双开隔离镜像 ($MirrorRoot)..." -ForegroundColor Cyan
New-Item -ItemType Directory -Path $MirrorRoot -Force | Out-Null

$luaFiles = Get-ChildItem -Path $SrcScripts -Filter '*.lua' | Sort-Object Name

foreach ($roleName in @('Host', 'Client')) {
    $gDir     = Join-Path $MirrorRoot $roleName
    $rgDir    = Join-Path $gDir 'RaccoonGame'
    $binDir   = Join-Path $rgDir 'Binaries\Win64'
    $ue4ssDir = Join-Path $binDir 'ue4ss'
    $modsDir  = Join-Path $ue4ssDir 'Mods'
    $modDir   = Join-Path $modsDir 'DGExterminatorPlay'
    $scrDir   = Join-Path $modDir 'Scripts'
    $userDir  = Join-Path $MirrorRoot ("UserData\{0}" -f $roleName)

    New-Item -ItemType Directory -Path $scrDir -Force | Out-Null
    New-Item -ItemType Directory -Path $userDir -Force | Out-Null

    # 多 GB 游戏资源目录用 NTFS Junction（0 MB 占用）
    Ensure-Junction -LinkPath (Join-Path $gDir 'Engine') -TargetPath (Join-Path $GameRoot 'Engine')
    Ensure-Junction -LinkPath (Join-Path $rgDir 'Content') -TargetPath (Join-Path $GameRoot 'RaccoonGame\Content')
    Ensure-Junction -LinkPath (Join-Path $rgDir 'Plugins') -TargetPath (Join-Path $GameRoot 'RaccoonGame\Plugins')
    Ensure-Junction -LinkPath (Join-Path $binDir 'D3D12') -TargetPath (Join-Path $GameWin64 'D3D12')

    # 主程序与 TBB 库用同盘 NTFS 硬链接（0 MB 占用，且 Windows 加载器按本目录加载独立 dwmapi.dll / UE4SS.log）
    foreach ($f in @('RaccoonGame-Win64-Shipping.exe', 'tbb12.dll', 'tbbmalloc.dll')) {
        Ensure-ExeOrDll -DstPath (Join-Path $binDir $f) -SrcPath (Join-Path $GameWin64 $f)
    }

    # 独立轻量 UE4SS 运行时（确保 Host / Client 各自独立写 UE4SS.log）
    foreach ($uf in @('dwmapi.dll')) {
        $srcF = Join-Path $GameWin64 $uf
        $dstF = Join-Path $binDir $uf
        if (-not (Test-Path $dstF) -or ((Get-Item $srcF).Length -ne (Get-Item $dstF).Length)) {
            Copy-Item -Path $srcF -Destination $dstF -Force
        }
    }
    foreach ($uf in @('UE4SS.dll', 'UE4SS-settings.ini')) {
        $srcF = Join-Path $GameUe4ss $uf
        $dstF = Join-Path $ue4ssDir $uf
        if (-not (Test-Path $dstF) -or ((Get-Item $srcF).LastWriteTimeUtc -ne (Get-Item $dstF).LastWriteTimeUtc)) {
            Copy-Item -Path $srcF -Destination $dstF -Force
        }
    }

    # 同步 shared 依赖（UEHelpers 等）
    $srcShared = Join-Path $GameUe4ss 'Mods\shared'
    $dstShared = Join-Path $modsDir 'shared'
    if (Test-Path $srcShared) {
        Ensure-Junction -LinkPath $dstShared -TargetPath $srcShared
    }

    # 双开测试环境只启用 DGExterminatorPlay，避免其他热键 Mod 干扰
    Set-Content -Path (Join-Path $modsDir 'mods.txt') -Value "DGExterminatorPlay : 1`r`n" -Encoding ASCII
    Copy-Item -Path (Join-Path $WorkspaceMod 'enabled.txt') -Destination (Join-Path $modDir 'enabled.txt') -Force

    # 同步最新全部 Lua 脚本（并清理已删除的旧脚本）
    $existingLua = Get-ChildItem -Path $scrDir -Filter '*.lua' -ErrorAction SilentlyContinue
    $srcNames = @{}
    foreach ($lf in $luaFiles) { $srcNames[$lf.Name] = $true }
    foreach ($el in $existingLua) {
        if (-not $srcNames.ContainsKey($el.Name)) { Remove-Item $el.FullName -Force }
    }
    foreach ($lf in $luaFiles) {
        Copy-Item -Path $lf.FullName -Destination (Join-Path $scrDir $lf.Name) -Force
    }

    # 清理上次测试日志，方便本次从头排查
    Remove-Item (Join-Path $ue4ssDir 'UE4SS.log') -Force -ErrorAction SilentlyContinue
}

# 4. 计算左右分屏窗口大小（自动适配主显示器分辨率）
$winW = $ResX
$winH = $ResY
$hostX = 20
$clientX = 960
$winY = 40

if ($winW -le 0 -or $winH -le 0) {
    try {
        Add-Type -AssemblyName System.Windows.Forms
        $area = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
        $winW = [Math]::Max(640, [Math]::Floor(($area.Width - 30) / 2))
        $winH = [Math]::Max(420, [Math]::Min([Math]::Floor($winW * 9 / 16) + 80, $area.Height - 60))
        $hostX = $area.X + 10
        $clientX = $area.X + $winW + 20
        $winY = $area.Y + 30
    } catch {
        $winW = 940
        $winH = 600
        $hostX = 10
        $clientX = 965
        $winY = 40
    }
}

$readyFile = Join-Path $MirrorRoot 'host_ready.txt'
Remove-Item $readyFile -Force -ErrorAction SilentlyContinue

Write-Host "[3/4] 启动左右分屏双开实例（地图=$Map, 自动直连=$(-not $NoAutoConnect), 窗口=${winW}x${winH}）..." -ForegroundColor Cyan

# 设置官方 Steam 启动环境变量与双开角色变量（子进程各自独立继承快照）
$env:SteamAppId           = '2870790'
$env:SteamGameId          = '2870790'
$env:DGEX_DUAL_AUTO       = if ($NoAutoConnect) { '0' } else { '1' }
$env:DGEX_DUAL_MAP        = $Map
$env:DGEX_DUAL_READY_FILE = $readyFile
$env:DGEX_DUAL_ADDR       = '127.0.0.1:7777'

$hostBin  = Join-Path $MirrorRoot 'Host\RaccoonGame\Binaries\Win64'
$hostUser = Join-Path $MirrorRoot 'UserData\Host'
$hostSoundArg = if ($MuteBoth) { '-nosound' } else { '' }
$hostArgs = "-windowed -ResX=$winW -ResY=$winH -WinX=$hostX -WinY=$winY $hostSoundArg -UserDir=`"$hostUser`""

$env:DGEX_DUAL_ROLE = 'HOST'
$pHost = Start-Process -FilePath (Join-Path $hostBin 'RaccoonGame-Win64-Shipping.exe') -ArgumentList $hostArgs -WorkingDirectory $hostBin -PassThru

$clientBin  = Join-Path $MirrorRoot 'Client\RaccoonGame\Binaries\Win64'
$clientUser = Join-Path $MirrorRoot 'UserData\Client'
$clientSoundArg = if ($MuteBoth -or (-not $ClientSound)) { '-nosound' } else { '' }
$clientArgs = "-windowed -ResX=$winW -ResY=$winH -WinX=$clientX -WinY=$winY $clientSoundArg -UserDir=`"$clientUser`""

$env:DGEX_DUAL_ROLE = 'CLIENT'
$pClient = Start-Process -FilePath (Join-Path $clientBin 'RaccoonGame-Win64-Shipping.exe') -ArgumentList $clientArgs -WorkingDirectory $clientBin -PassThru

# 清理父 Shell 临时环境变量
foreach ($k in @('DGEX_DUAL_ROLE','DGEX_DUAL_AUTO','DGEX_DUAL_MAP','DGEX_DUAL_READY_FILE','DGEX_DUAL_ADDR')) {
    Remove-Item "Env:$k" -ErrorAction SilentlyContinue
}

$hostLog   = Join-Path $hostBin 'ue4ss\UE4SS.log'
$clientLog = Join-Path $clientBin 'ue4ss\UE4SS.log'

Write-Host ''
Write-Host '[4/4] 双开测试实例已启动！' -ForegroundColor Green
Write-Host "  左窗 [HOST]   PID=$($pHost.Id)   日志: $hostLog" -ForegroundColor White
Write-Host "  右窗 [CLIENT] PID=$($pClient.Id) 日志: $clientLog" -ForegroundColor White
Write-Host ''
Write-Host '【操作说明】' -ForegroundColor Yellow
Write-Host '  1. 约 10~15 秒后，房主会自动开启局域网大厅，客机自动直连 127.0.0.1:7777 进入同一房间。'
Write-Host '  2. 已开启前台焦点防串键：点中左窗按键只控房主，点中右窗按键只控客机，互不串键。'
Write-Host '  3. 如果退回主菜单，按 F9 可随时重新建房（左窗）或重新直连（右窗）。'
Write-Host '  4. 如需跳过大厅直接进某关卡测试，可运行: .\launch_dual_test.ps1 -Map Map_House_01'
Write-Host '  5. 想模拟真实公网延迟/丢包（例如 80ms），可用 Windows 工具 clumsy 过滤: udp.DstPort == 7777 or udp.SrcPort == 7777'

if ($ReturnPids) {
    return [PSCustomObject]@{
        HostPid   = $pHost.Id
        ClientPid = $pClient.Id
        HostLog   = $hostLog
        ClientLog = $clientLog
        MirrorRoot = $MirrorRoot
    }
}
