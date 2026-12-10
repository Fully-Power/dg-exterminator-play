param(
    [string]$SteamGameRoot = '',
    [string]$MirrorRoot = '',
    [string]$ClumsyDir = '',
    [ValidateRange(2,4)]
    [int]$InstanceCount = 4,
    [string]$WorkspaceRoot = ''
)

Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
$ErrorActionPreference = 'Stop'

$NodeDir  = Split-Path -Parent $MyInvocation.MyCommand.Path
$TestsDir = Split-Path -Parent $NodeDir
$Ws       = if ([string]::IsNullOrWhiteSpace($WorkspaceRoot)) { Split-Path -Parent $TestsDir } else { $WorkspaceRoot }

Write-Host "================================================================" -ForegroundColor Cyan
Write-Host "  DGExterminatorPlay PC2 (RTX 3090) Dedicated QA Node Bootstrap " -ForegroundColor Cyan
Write-Host "================================================================" -ForegroundColor Cyan

# 1. Check Git
$gitPath = $null
$gitCmd = Get-Command git -ErrorAction SilentlyContinue
if ($gitCmd) {
    $gitPath = $gitCmd.Source
} elseif (Test-Path 'C:\Program Files\Git\cmd\git.exe') {
    $gitPath = 'C:\Program Files\Git\cmd\git.exe'
}
if ($gitPath) {
    $gver = & $gitPath --version
    Write-Host "[OK] Git found: $gver ($gitPath)" -ForegroundColor Green
} else {
    Write-Host "[WARN] Git not installed yet. Run: winget install --id Git.Git -e --source winget --silent" -ForegroundColor Yellow
}

# 2. Auto-detect Dumpster Gang Steam install across drives
if ([string]::IsNullOrWhiteSpace($SteamGameRoot)) {
    $candidates = @()
    foreach ($drv in @('C','D','E','F','G','H')) {
        $candidates += "${drv}:\Program Files (x86)\Steam\steamapps\common\Dumpster Gang"
        $candidates += "${drv}:\SteamLibrary\steamapps\common\Dumpster Gang"
        $candidates += "${drv}:\Steam\steamapps\common\Dumpster Gang"
        $candidates += "${drv}:\Games\Steam\steamapps\common\Dumpster Gang"
    }
    foreach ($c in $candidates) {
        if (Test-Path (Join-Path $c 'RaccoonGame\Binaries\Win64\RaccoonGame-Win64-Shipping.exe')) {
            $SteamGameRoot = $c
            break
        }
    }
}
if ([string]::IsNullOrWhiteSpace($SteamGameRoot) -or -not (Test-Path (Join-Path $SteamGameRoot 'RaccoonGame\Binaries\Win64\RaccoonGame-Win64-Shipping.exe'))) {
    throw "Cannot locate Dumpster Gang install. Pass -SteamGameRoot '<path to Dumpster Gang>'."
}
Write-Host "[OK] Steam Dumpster Gang: $SteamGameRoot" -ForegroundColor Green

# 3. Check UE4SS base inside Steam dir (needed to clone into mirrors)
$steamWin64 = Join-Path $SteamGameRoot 'RaccoonGame\Binaries\Win64'
$hasUe4ss = (Test-Path (Join-Path $steamWin64 'dwmapi.dll')) -and (Test-Path (Join-Path $steamWin64 'ue4ss\UE4SS.dll'))
if (-not $hasUe4ss) {
    Write-Host "[WARN] UE4SS base not found in $steamWin64! Run 一键安装更新灭杀员Mod.bat once on PC2 first to install UE4SS base." -ForegroundColor Yellow
} else {
    Write-Host "[OK] UE4SS base verified in Steam Win64." -ForegroundColor Green
}

# 4. Choose MirrorRoot on the SAME drive as SteamGameRoot (required for zero-copy NTFS hardlinks!)
$steamDrive = [System.IO.Path]::GetPathRoot($SteamGameRoot)
if ([string]::IsNullOrWhiteSpace($MirrorRoot)) {
    $MirrorRoot = Join-Path $steamDrive 'DumpsterGangTools\DualTest'
}
$mirrorDrive = [System.IO.Path]::GetPathRoot($MirrorRoot)
if (-not $steamDrive.Equals($mirrorDrive, [System.StringComparison]::OrdinalIgnoreCase)) {
    throw "MirrorRoot ($MirrorRoot) MUST be on the same NTFS volume as SteamGameRoot ($SteamGameRoot) for zero-copy hardlinks!"
}
New-Item -ItemType Directory -Path $MirrorRoot -Force | Out-Null
Write-Host "[OK] MirrorRoot (same drive $steamDrive): $MirrorRoot" -ForegroundColor Green

# 5. Create NTFS zero-copy mirrors (Host, Client, Client2, Client3)
$roles = @('Host','Client','Client2','Client3')[0..($InstanceCount - 1)]
function Sync-HardlinkTree {
    param([string]$SrcDir, [string]$DstDir, [string[]]$CopyInsteadDirs)
    New-Item -ItemType Directory -Path $DstDir -Force | Out-Null
    $items = Get-ChildItem -Path $SrcDir -Force
    foreach ($it in $items) {
        $dstPath = Join-Path $DstDir $it.Name
        if ($it.PSIsContainer) {
            if ($it.Name -in @('Saved','Logs','Crashes')) { continue }
            $mustCopy = ($CopyInsteadDirs -contains $it.Name)
            if ($mustCopy) {
                if (Test-Path $dstPath) { Remove-Item $dstPath -Recurse -Force -ErrorAction SilentlyContinue }
                Copy-Item -Path $it.FullName -Destination $dstPath -Recurse -Force
            } else {
                Sync-HardlinkTree -SrcDir $it.FullName -DstDir $dstPath -CopyInsteadDirs $CopyInsteadDirs
            }
        } else {
            if (Test-Path $dstPath) { continue }
            $ext = $it.Extension.ToLower()
            if ($ext -in @('.log','.ini','.txt','.lua','.json')) {
                Copy-Item -Path $it.FullName -Destination $dstPath -Force
            } else {
                # Hardlink large binaries/paks (0 extra disk space!)
                New-Item -ItemType HardLink -Path $dstPath -Target $it.FullName | Out-Null
            }
        }
    }
}

foreach ($role in $roles) {
    $roleDir = Join-Path $MirrorRoot $role
    $userDir = Join-Path $MirrorRoot ("UserData\" + $role)
    New-Item -ItemType Directory -Path $userDir -Force | Out-Null
    Write-Host "[Mirror] Preparing zero-copy mirror: $roleDir ..." -ForegroundColor Cyan
    Sync-HardlinkTree -SrcDir $SteamGameRoot -DstDir $roleDir -CopyInsteadDirs @('Mods')
    # Ensure isolated UE4SS.log does not hardlink to Steam
    $mLog = Join-Path $roleDir 'RaccoonGame\Binaries\Win64\ue4ss\UE4SS.log'
    if (Test-Path $mLog) { Remove-Item $mLog -Force -ErrorAction SilentlyContinue }
    Write-Host "[OK] Mirror ready: $roleDir (UserDir=$userDir)" -ForegroundColor Green
}

# 6. Check Steam & Clumsy & GPU
$steamRunning = (@(Get-Process -Name 'steam' -ErrorAction SilentlyContinue).Count -gt 0)
$clumsyCandidates = @()
if (-not [string]::IsNullOrWhiteSpace($ClumsyDir)) {
    $clumsyCandidates += (Join-Path $ClumsyDir 'clumsy.exe')
    if ($ClumsyDir -like '*clumsy.exe') { $clumsyCandidates += $ClumsyDir }
}
$clumsyCandidates += @(
    (Join-Path $steamDrive 'DumpsterGangTools\clumsy\clumsy.exe'),
    (Join-Path $Ws 'clumsy\clumsy.exe'),
    'C:\DumpsterGangTools\clumsy\clumsy.exe',
    'G:\DumpsterGangTools\clumsy\clumsy.exe',
    'F:\DumpsterGangTools\clumsy\clumsy.exe'
)
$clumsyPath = $clumsyCandidates | Where-Object { Test-Path $_ } | Select-Object -First 1
$gpu = try { (Get-CimInstance Win32_VideoController | Select-Object -ExpandProperty Name) -join '; ' } catch { 'unknown' }
$ramGb = try { [Math]::Round((Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory / 1GB, 1) } catch { 0 }

# 7. Save local machine profile (ignored by Gitee pushes!)
$localCfg = [ordered]@{
    nodeRole      = 'PC2_HEAVY_QA'
    hostname      = $env:COMPUTERNAME
    gpu           = $gpu
    ramGb         = $ramGb
    gitPath       = $gitPath
    steamGameRoot = $SteamGameRoot
    mirrorRoot    = $MirrorRoot
    instanceRoles = $roles
    clumsyPath    = $(if ($clumsyPath) { $clumsyPath } else { '' })
    workspaceRoot = $Ws
    createdAt     = (Get-Date -Format 'o')
}
$cfgOut = Join-Path $NodeDir 'pc2_local.json'
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
[System.IO.File]::WriteAllText($cfgOut, ($localCfg | ConvertTo-Json -Depth 4), $utf8NoBom)

Write-Host ""
Write-Host "================ PC2 BOOTSTRAP SUMMARY ================" -ForegroundColor Green
Write-Host "  Host/GPU/RAM : $($env:COMPUTERNAME) | $gpu | ${ramGb}GB"
Write-Host "  Steam Client : $(if($steamRunning){'RUNNING (OK)'}else{'NOT RUNNING - please sign in Steam Account #2'})"
Write-Host "  Mirrors      : $($roles -join ', ') under $MirrorRoot"
Write-Host "  Clumsy 120ms : $(if($clumsyPath){$clumsyPath}else{'NOT FOUND (optional, needed for 120ms smoothness QA)'})"
Write-Host "  Local Config : $cfgOut"
Write-Host "=======================================================" -ForegroundColor Green
