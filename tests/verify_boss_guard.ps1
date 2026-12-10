param(
    [string[]]$BossMaps = @('Map_Hideout_02', 'Map_Hideout_1B'),
    [int]$Repeat = 2
)

Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
$ErrorActionPreference = 'Continue'

$TestsDir   = Split-Path -Parent $MyInvocation.MyCommand.Path
$Ws         = Split-Path -Parent $TestsDir
$SrcScripts = Join-Path $Ws 'Scripts'
$QaSrc      = Join-Path $TestsDir 'DualAutoQA\Scripts\main.lua'
$GameRoot   = 'F:\Program Files (x86)\Steam\steamapps\common\Dumpster Gang'
$GameWin64  = Join-Path $GameRoot 'RaccoonGame\Binaries\Win64'
$GameUe4ss  = Join-Path $GameWin64 'ue4ss'
$MirrorRoot = 'F:\DumpsterGangTools\DualTest'

$cfgText = [System.IO.File]::ReadAllText((Join-Path $Ws 'Scripts\config.lua'), [System.Text.Encoding]::UTF8)
$Version = if ($cfgText -match 'version\s*=\s*"([^"]+)"') { $Matches[1] } else { 'unknown' }
$ts = Get-Date -Format 'yyyyMMdd_HHmmss'
$SuiteDir = Join-Path $TestsDir "evidence\v${Version}\boss_guard_4x_${ts}"
New-Item -ItemType Directory -Path $SuiteDir -Force | Out-Null

function Read-SharedUtf8Text {
    param([string]$Path)
    if (-not (Test-Path $Path)) { return '' }
    try {
        $fs = New-Object System.IO.FileStream($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
        try {
            $sr = New-Object System.IO.StreamReader($fs, [System.Text.Encoding]::UTF8)
            try { return $sr.ReadToEnd() } finally { $sr.Dispose() }
        } finally { $fs.Dispose() }
    } catch { return '' }
}

function Stop-MirrorProcs {
    Get-Process -Name 'RaccoonGame-Win64-Shipping' -ErrorAction SilentlyContinue | ForEach-Object {
        $pPath = $null; try { $pPath = $_.Path } catch {}
        if ($pPath -and $pPath.StartsWith($MirrorRoot, [System.StringComparison]::OrdinalIgnoreCase)) {
            Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue
        }
    }
}

function Cleanup-Qa {
    foreach ($r in @('Host', 'Client')) {
        $modsDir = Join-Path $MirrorRoot ("{0}\RaccoonGame\Binaries\Win64\ue4ss\Mods" -f $r)
        $qaDir = Join-Path $modsDir 'DualAutoQA'
        if (Test-Path $qaDir) { Remove-Item $qaDir -Recurse -Force -ErrorAction SilentlyContinue }
        $modsTxt = Join-Path $modsDir 'mods.txt'
        if (Test-Path $modsTxt) { Set-Content -Path $modsTxt -Value "DGExterminatorPlay : 1`r`n" -Encoding ASCII }
    }
}

function Send-Qa { param([string]$QaDir, [string]$Slot, [string]$Cmd); [System.IO.File]::WriteAllText((Join-Path $QaDir "cmd_$Slot.txt"), $Cmd + "`n", [System.Text.Encoding]::ASCII) }
function Get-ResLen { param([string]$QaDir, [string]$Slot); $f = Join-Path $QaDir "res_$Slot.txt"; if (-not (Test-Path $f)) { return 0 }; return (Get-Content $f -ErrorAction SilentlyContinue | Measure-Object -Line).Lines }
function Wait-Qa {
    param([string]$QaDir, [string]$Slot, [string]$Pattern, [int]$TimeoutSec, [int]$AfterLine)
    $f = Join-Path $QaDir "res_$Slot.txt"
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while ($sw.Elapsed.TotalSeconds -lt $TimeoutSec) {
        if (Test-Path $f) {
            $lines = @(Get-Content $f -ErrorAction SilentlyContinue)
            if ($lines.Count -gt $AfterLine) {
                for ($i = $AfterLine; $i -lt $lines.Count; $i++) { if ($lines[$i] -match $Pattern) { return $lines[$i] } }
            }
        }
        [System.Threading.Thread]::Sleep(150)
    }
    return $null
}

$passAll = 0; $failAll = 0
foreach ($bm in $BossMaps) {
    for ($rep = 1; $rep -le $Repeat; $rep++) {
        $runDir = Join-Path $SuiteDir ("{0}_r{1}" -f $bm, $rep)
        $qaDir  = Join-Path $runDir 'qa_ipc'
        New-Item -ItemType Directory -Path $qaDir -Force | Out-Null
        $runStartUtc = [DateTime]::UtcNow
        $readyFile = Join-Path $MirrorRoot 'host_ready.txt'

        Stop-MirrorProcs
        [System.Threading.Thread]::Sleep(500)
        Remove-Item $readyFile -Force -ErrorAction SilentlyContinue

        try {
            $luaFiles = Get-ChildItem -Path $SrcScripts -Filter '*.lua' | Sort-Object Name
            foreach ($m in @('Host', 'Client')) {
                $binDir = Join-Path $MirrorRoot ("{0}\RaccoonGame\Binaries\Win64" -f $m)
                $ue4ssDir = Join-Path $binDir 'ue4ss'
                $modsDir = Join-Path $ue4ssDir 'Mods'
                $scrDir = Join-Path $modsDir 'DGExterminatorPlay\Scripts'
                foreach ($lf in $luaFiles) { Copy-Item -Path $lf.FullName -Destination (Join-Path $scrDir $lf.Name) -Force }
                $qaModDir = Join-Path $modsDir 'DualAutoQA\Scripts'
                New-Item -ItemType Directory -Path $qaModDir -Force | Out-Null
                Copy-Item -Path $QaSrc -Destination (Join-Path $qaModDir 'main.lua') -Force
                Set-Content -Path (Join-Path $modsDir 'DualAutoQA\enabled.txt') -Value '' -Encoding ASCII
                Set-Content -Path (Join-Path $modsDir 'mods.txt') -Value "DGExterminatorPlay : 1`r`nDualAutoQA : 1`r`n" -Encoding ASCII
                Remove-Item (Join-Path $ue4ssDir 'UE4SS.log') -Force -ErrorAction SilentlyContinue
                Get-ChildItem -Path $binDir -Filter '*.dmp' -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
            }

            $env:SteamAppId = '2870790'; $env:SteamGameId = '2870790'
            $env:DGEX_DUAL_AUTO = '1'; $env:DGEX_DUAL_MAP = 'Map_Lobby'
            $env:DGEX_DUAL_READY_FILE = $readyFile; $env:DGEX_DUAL_ADDR = '127.0.0.1:7777'; $env:DGEX_QA_DIR = $qaDir

            $env:DGEX_DUAL_ROLE = 'HOST'; $env:DGEX_QA_SLOT = 'HOST'
            $hBin = Join-Path $MirrorRoot 'Host\RaccoonGame\Binaries\Win64'
            $hUsr = Join-Path $MirrorRoot 'UserData\Multi_Host'
            $null = Start-Process -FilePath (Join-Path $hBin 'RaccoonGame-Win64-Shipping.exe') -ArgumentList "-windowed -ResX=480 -ResY=270 -WinX=10 -WinY=20 -nosound -UserDir=`"$hUsr`"" -WorkingDirectory $hBin -PassThru
            Start-Sleep -Seconds 3

            $env:DGEX_DUAL_ROLE = 'CLIENT'; $env:DGEX_QA_SLOT = 'CLIENT'
            $cBin = Join-Path $MirrorRoot 'Client\RaccoonGame\Binaries\Win64'
            $cUsr = Join-Path $MirrorRoot 'UserData\Multi_Client'
            $null = Start-Process -FilePath (Join-Path $cBin 'RaccoonGame-Win64-Shipping.exe') -ArgumentList "-windowed -ResX=480 -ResY=270 -WinX=510 -WinY=20 -nosound -UserDir=`"$cUsr`"" -WorkingDirectory $cBin -PassThru
            foreach ($k in @('DGEX_DUAL_ROLE','DGEX_QA_SLOT','DGEX_DUAL_AUTO','DGEX_DUAL_MAP','DGEX_DUAL_READY_FILE','DGEX_DUAL_ADDR','DGEX_QA_DIR')) { Remove-Item "Env:$k" -ErrorAction SilentlyContinue }

            $sw = [Diagnostics.Stopwatch]::StartNew()
            $lobOk = $false
            while ($sw.Elapsed.TotalSeconds -lt 55) {
                $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'STATUS'
                $st = Wait-Qa $qaDir 'host' 'STATUS' 4 $nh
                if ($st -and $st -match 'Map_Lobby' -and $st -match 'Players=2\b') { $lobOk = $true; break }
                Start-Sleep -Milliseconds 1200
            }
            if (-not $lobOk) { throw "Lobby timeout" }

            $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' "DEPART $bm"; $null = Wait-Qa $qaDir 'host' 'DEPART_' 8 $nh
            $sw2 = [Diagnostics.Stopwatch]::StartNew()
            $inMap = $false
            while ($sw2.Elapsed.TotalSeconds -lt 45) {
                Start-Sleep -Seconds 2
                $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'STATUS'
                $sh = Wait-Qa $qaDir 'host' 'STATUS' 4 $nh
                if ($sh -and $sh -match [regex]::Escape($bm) -and $sh -match 'Players=2\b') { $inMap = $true; break }
            }
            if (-not $inMap) { throw "Travel timeout to $bm" }

            Start-Sleep -Seconds 3
            $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'SPAWN_RACCOONS'; $null = Wait-Qa $qaDir 'host' 'SPAWN_RACCOONS=' 6 $nh
            Start-Sleep -Seconds 4

            $hLog = Join-Path $MirrorRoot 'Host\RaccoonGame\Binaries\Win64\ue4ss\UE4SS.log'
            $cLog = Join-Path $MirrorRoot 'Client\RaccoonGame\Binaries\Win64\ue4ss\UE4SS.log'
            $hTxt = Read-SharedUtf8Text -Path $hLog
            $guardCount = ([regex]::Matches($hTxt, '\[BossGuard\]')).Count
            $menuShown  = ($hTxt -match '开局模式选择:')
            $takenOver  = ($hTxt -match '接管为灭杀员')

            Copy-Item $hLog (Join-Path $runDir 'UE4SS_host.log') -Force -ErrorAction SilentlyContinue
            Copy-Item $cLog (Join-Path $runDir 'UE4SS_client.log') -Force -ErrorAction SilentlyContinue
            $cTxt = Read-SharedUtf8Text -Path $cLog
            $hErr = ([regex]::Matches($hTxt, 'Lua Error|Execution Error|stack traceback')).Count
            $cErr = ([regex]::Matches($cTxt, 'Lua Error|Execution Error|stack traceback')).Count
            $dmps = @(Get-ChildItem (Join-Path $MirrorRoot 'Host\RaccoonGame\Binaries\Win64') -Filter '*.dmp' -ErrorAction SilentlyContinue).Count +
                    @(Get-ChildItem (Join-Path $MirrorRoot 'Client\RaccoonGame\Binaries\Win64') -Filter '*.dmp' -ErrorAction SilentlyContinue).Count

            $ok = ($guardCount -eq 1 -and (-not $menuShown) -and (-not $takenOver) -and $hErr -eq 0 -and $cErr -eq 0 -and $dmps -eq 0)
            if ($ok) { $passAll++; Write-Host ("[PASS] {0} r{1}: BossGuard={2} Menu={3} Takeover={4} Err={5}/{6} DMP={7}" -f $bm, $rep, $guardCount, $menuShown, $takenOver, $hErr, $cErr, $dmps) -ForegroundColor Green }
            else { $failAll++; Write-Host ("[FAIL] {0} r{1}: BossGuard={2} Menu={3} Takeover={4} Err={5}/{6} DMP={7}" -f $bm, $rep, $guardCount, $menuShown, $takenOver, $hErr, $cErr, $dmps) -ForegroundColor Red }
        } catch {
            $failAll++
            Write-Host ("[FAIL] {0} r{1}: {2}" -f $bm, $rep, $_.Exception.Message) -ForegroundColor Red
        } finally {
            Stop-MirrorProcs
            Start-Sleep -Milliseconds 500
            Cleanup-Qa
        }
    }
}
Write-Host ("=== BOSS GUARD SUMMARY: PASS=$passAll FAIL=$failAll | Evidence=$SuiteDir ===") -ForegroundColor Yellow
