param(
    [int]$Repeat = 3,
    [string]$MapName = 'Map_Farm_01'
)

Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
$ErrorActionPreference = 'Continue'

$TestsDir   = Split-Path -Parent $MyInvocation.MyCommand.Path
$Ws         = Split-Path -Parent $TestsDir
$SrcScripts = Join-Path $Ws 'Scripts'
$QaSrc      = Join-Path $TestsDir 'DualAutoQA\Scripts\main.lua'
$MirrorRoot = 'F:\DumpsterGangTools\DualTest'

$cfgText = [System.IO.File]::ReadAllText((Join-Path $Ws 'Scripts\config.lua'), [System.Text.Encoding]::UTF8)
$Version = if ($cfgText -match 'version\s*=\s*"([^"]+)"') { $Matches[1] } else { 'unknown' }
$ts = Get-Date -Format 'yyyyMMdd_HHmmss'
$SuiteDir = Join-Path $TestsDir "evidence\v${Version}\v079_lobby_hints_${Repeat}x_${ts}"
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

function Grab-Shot {
    param([string]$QaDir, [string]$Slot, [string]$UserDir, [string]$DestPng)
    $shotDir = Join-Path $UserDir 'Saved\Screenshots\Windows'
    $before = @{}
    if (Test-Path $shotDir) {
        Get-ChildItem -Path $shotDir -Filter '*.png' -ErrorAction SilentlyContinue | ForEach-Object { $before[$_.FullName] = $true }
    }
    $n = Get-ResLen $QaDir $Slot
    Send-Qa $QaDir $Slot 'SHOT'
    $null = Wait-Qa $QaDir $Slot 'SHOT_' 5 $n
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while ($sw.Elapsed.TotalSeconds -lt 6) {
        if (Test-Path $shotDir) {
            $newPng = Get-ChildItem -Path $shotDir -Filter '*.png' -ErrorAction SilentlyContinue |
                Where-Object { -not $before.ContainsKey($_.FullName) } |
                Sort-Object LastWriteTime -Descending | Select-Object -First 1
            if ($newPng -and $newPng.Length -gt 1024) {
                Copy-Item -Path $newPng.FullName -Destination $DestPng -Force
                return $true
            }
        }
        [System.Threading.Thread]::Sleep(200)
    }
    return $false
}

$passAll = 0; $failAll = 0
for ($rep = 1; $rep -le $Repeat; $rep++) {
    $runDir = Join-Path $SuiteDir ("run_{0}" -f $rep)
    $qaDir  = Join-Path $runDir 'qa_ipc'
    New-Item -ItemType Directory -Path $qaDir -Force | Out-Null
    $readyFile = Join-Path $MirrorRoot 'host_ready.txt'

    Stop-MirrorProcs
    [System.Threading.Thread]::Sleep(600)
    Remove-Item $readyFile -Force -ErrorAction SilentlyContinue

    $hUsr = Join-Path $MirrorRoot 'UserData\Host'
    $cUsr = Join-Path $MirrorRoot 'UserData\Client'
    $hLog = Join-Path $MirrorRoot 'Host\RaccoonGame\Binaries\Win64\ue4ss\UE4SS.log'
    $cLog = Join-Path $MirrorRoot 'Client\RaccoonGame\Binaries\Win64\ue4ss\UE4SS.log'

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
        $null = Start-Process -FilePath (Join-Path $hBin 'RaccoonGame-Win64-Shipping.exe') -ArgumentList "-windowed -ResX=640 -ResY=360 -WinX=10 -WinY=20 -nosound -UserDir=`"$hUsr`"" -WorkingDirectory $hBin -PassThru
        Start-Sleep -Seconds 3

        $env:DGEX_DUAL_ROLE = 'CLIENT'; $env:DGEX_QA_SLOT = 'CLIENT'
        $cBin = Join-Path $MirrorRoot 'Client\RaccoonGame\Binaries\Win64'
        $null = Start-Process -FilePath (Join-Path $cBin 'RaccoonGame-Win64-Shipping.exe') -ArgumentList "-windowed -ResX=640 -ResY=360 -WinX=670 -WinY=20 -nosound -UserDir=`"$cUsr`"" -WorkingDirectory $cBin -PassThru
        foreach ($k in @('DGEX_DUAL_ROLE','DGEX_QA_SLOT','DGEX_DUAL_AUTO','DGEX_DUAL_MAP','DGEX_DUAL_READY_FILE','DGEX_DUAL_ADDR','DGEX_QA_DIR')) { Remove-Item "Env:$k" -ErrorAction SilentlyContinue }

        # 1. Wait for both in Map_Lobby
        $sw = [Diagnostics.Stopwatch]::StartNew()
        $lobOk = $false
        while ($sw.Elapsed.TotalSeconds -lt 55) {
            $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'STATUS'
            $st = Wait-Qa $qaDir 'host' 'STATUS' 4 $nh
            if ($st -and $st -match 'Map_Lobby' -and $st -match 'Players=2\b') { $lobOk = $true; break }
            Start-Sleep -Milliseconds 1200
        }
        if (-not $lobOk) { throw "Lobby timeout" }
        Start-Sleep -Seconds 2

        # 2. Open Mission Board in Lobby -> verify [LobbyMode] prompt + screenshot
        $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'M4_TOGGLE_MISSION_BOARD'
        $mb1 = Wait-Qa $qaDir 'host' 'M4_MISSION_BOARD' 8 $nh
        Start-Sleep -Milliseconds 1200
        $shot1 = Grab-Shot $qaDir 'host' $hUsr (Join-Path $runDir 'shot_01_lobby_board.png')

        # 3. Select [1] random, then change mind while board still open -> [2] -> [2] (pick Client!)
        $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'EXEC dgex num 1'; $null = Wait-Qa $qaDir 'host' 'EXEC\[' 5 $nh
        Start-Sleep -Milliseconds 400
        $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'EXEC dgex num 2'; $null = Wait-Qa $qaDir 'host' 'EXEC\[' 5 $nh
        Start-Sleep -Milliseconds 400
        $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'EXEC dgex num 2'; $null = Wait-Qa $qaDir 'host' 'EXEC\[' 5 $nh
        Start-Sleep -Milliseconds 400

        # Close Mission Board and depart to Map_Farm_01
        $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'M4_TOGGLE_MISSION_BOARD'
        $null = Wait-Qa $qaDir 'host' 'M4_MISSION_BOARD' 8 $nh
        Start-Sleep -Milliseconds 800

        $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' "DEPART $MapName"
        $null = Wait-Qa $qaDir 'host' 'DEPART_' 8 $nh

        $sw2 = [Diagnostics.Stopwatch]::StartNew()
        $inMap = $false
        while ($sw2.Elapsed.TotalSeconds -lt 45) {
            Start-Sleep -Seconds 2
            $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'STATUS'
            $sh = Wait-Qa $qaDir 'host' 'STATUS' 4 $nh
            if ($sh -and $sh -match [regex]::Escape($MapName) -and $sh -match 'Players=2\b') { $inMap = $true; break }
        }
        if (-not $inMap) { throw "Travel timeout to $MapName" }

        Start-Sleep -Seconds 2
        $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'SPAWN_RACCOONS'; $null = Wait-Qa $qaDir 'host' 'SPAWN_RACCOONS=' 6 $nh
        Start-Sleep -Seconds 3

        # 4. Trigger mission arrival (without pressing any mode menu key in mission!) -> should auto-carry Lobby pick (Client)!
        $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'LOAD_MISSION_AND_ARRIVE'
        $null = Wait-Qa $qaDir 'host' 'LOAD_MISSION' 8 $nh

        $sw3 = [Diagnostics.Stopwatch]::StartNew()
        $clientActive = $false
        while ($sw3.Elapsed.TotalSeconds -lt 45) {
            Start-Sleep -Seconds 2
            $cTxtTmp = Read-SharedUtf8Text -Path $cLog
            if ($cTxtTmp -match '客机伴随模式已激活') { $clientActive = $true; break }
        }
        if (-not $clientActive) { throw "Auto-carry client takeover timeout" }
        Start-Sleep -Seconds 2

        # 5. Client F1 keycard toggle off & on + screenshot
        $nc = Get-ResLen $qaDir 'client'; Send-Qa $qaDir 'client' 'EXEC dgex help'; $null = Wait-Qa $qaDir 'client' 'EXEC\[' 5 $nc
        Start-Sleep -Milliseconds 400
        $nc = Get-ResLen $qaDir 'client'; Send-Qa $qaDir 'client' 'EXEC dgex help'; $null = Wait-Qa $qaDir 'client' 'EXEC\[' 5 $nc
        Start-Sleep -Milliseconds 600
        $shot2 = Grab-Shot $qaDir 'client' $cUsr (Join-Path $runDir 'shot_02_client_keycard.png')

        # 6. Client contextual hints: pickup -> carry -> rage
        $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'PLACE_NEAR_ITEM'; $null = Wait-Qa $qaDir 'host' 'PLACE_NEAR_ITEM' 8 $nh
        Start-Sleep -Milliseconds 500
        $nc = Get-ResLen $qaDir 'client'; Send-Qa $qaDir 'client' 'EXEC dgex pickup'; $null = Wait-Qa $qaDir 'client' 'EXEC\[' 5 $nc
        Start-Sleep -Milliseconds 1200
        $nc = Get-ResLen $qaDir 'client'; Send-Qa $qaDir 'client' 'EXEC dgex throw'; $null = Wait-Qa $qaDir 'client' 'EXEC\[' 5 $nc
        Start-Sleep -Milliseconds 800

        # Knockdown -> APPROACH_ENEMY (keeps enemy knocked out) -> grab to carry!
        $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'PLACE_ENEMY 95'; $null = Wait-Qa $qaDir 'host' 'PLACE_ENEMY' 8 $nh
        Start-Sleep -Milliseconds 500
        $nc = Get-ResLen $qaDir 'client'; Send-Qa $qaDir 'client' 'EXEC dgex attack'; $null = Wait-Qa $qaDir 'client' 'EXEC\[' 5 $nc
        Start-Sleep -Milliseconds 900
        $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'APPROACH_ENEMY 65'; $null = Wait-Qa $qaDir 'host' 'APPROACH_ENEMY' 8 $nh
        Start-Sleep -Milliseconds 600
        $nc = Get-ResLen $qaDir 'client'; Send-Qa $qaDir 'client' 'EXEC dgex attack'; $null = Wait-Qa $qaDir 'client' 'EXEC\[' 5 $nc
        Start-Sleep -Milliseconds 1500
        $shot3 = Grab-Shot $qaDir 'client' $cUsr (Join-Path $runDir 'shot_03_client_carry.png')

        # Face latch for rage hint
        $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'SIMULATE_FACE_LATCH'; $null = Wait-Qa $qaDir 'host' 'FACE_LATCH' 8 $nh
        Start-Sleep -Milliseconds 1200
        $nc = Get-ResLen $qaDir 'client'; Send-Qa $qaDir 'client' 'EXEC dgex rage'; $null = Wait-Qa $qaDir 'client' 'EXEC\[' 5 $nc
        Start-Sleep -Milliseconds 800

        # 7. Retry Mission -> spawn raccoons in round 2 -> verify second round auto-carries [ModeCarry] again cleanly!
        $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'RETRY_MISSION'; $null = Wait-Qa $qaDir 'host' 'RETRY_' 8 $nh
        Start-Sleep -Seconds 7
        $nh = Get-ResLen $qaDir 'host'; Send-Qa $qaDir 'host' 'SPAWN_RACCOONS'; $null = Wait-Qa $qaDir 'host' 'SPAWN_RACCOONS=' 8 $nh
        $sw4 = [Diagnostics.Stopwatch]::StartNew()
        $retryCarried = $false
        while ($sw4.Elapsed.TotalSeconds -lt 25) {
            Start-Sleep -Seconds 2
            $hTxtTmp = Read-SharedUtf8Text -Path $hLog
            if (([regex]::Matches($hTxtTmp, '\[ModeCarry\] 进图自动沿用玩法')).Count -ge 2) { $retryCarried = $true; break }
        }
        Start-Sleep -Seconds 1

        Copy-Item $hLog (Join-Path $runDir 'UE4SS_host.log') -Force -ErrorAction SilentlyContinue
        Copy-Item $cLog (Join-Path $runDir 'UE4SS_client.log') -Force -ErrorAction SilentlyContinue
        $hTxt = Read-SharedUtf8Text -Path $hLog
        $cTxt = Read-SharedUtf8Text -Path $cLog

        $cLobbyOpen   = ($hTxt -match '\[LobbyMode\] 检测到任务选择界面打开')
        $cLobbyRand   = ($hTxt -match '\[LobbyMode\] 选任务/大厅已设定玩法: mode=random')
        $cLobbyPick   = ($hTxt -match '\[LobbyMode\] 选任务/大厅已指定灭杀员:')
        $cCarryCount  = ([regex]::Matches($hTxt, '\[ModeCarry\] 进图自动沿用玩法: mode=pick')).Count
        $cNoOldMenu   = -not ($hTxt -match '开局模式选择:')
        $cVerOk       = ($hTxt -match '\[VersionCheck\].*proto=79')
        $cHintStart   = ($cTxt -match '\[Hints\] 接管核心键位速查已展示 \(client=true\)')
        $cHintToggle  = ($cTxt -match '\[Hints\] 显示键位速查卡') -and ($cTxt -match '\[Hints\] 手动关闭键位速查卡')
        $cHintPickup  = ($cTxt -match '\[Hints\] 情境提示触发: pickup')
        $cHintCarry   = ($cTxt -match '\[Hints\] 情境提示触发: carry')
        $cHintRage    = ($cTxt -match '\[Hints\] 情境提示触发: rage')
        $hErr = ([regex]::Matches($hTxt, 'Lua Error|Execution Error|stack traceback')).Count
        $cErr = ([regex]::Matches($cTxt, 'Lua Error|Execution Error|stack traceback')).Count
        $dmps = @(Get-ChildItem (Join-Path $MirrorRoot 'Host\RaccoonGame\Binaries\Win64') -Filter '*.dmp' -ErrorAction SilentlyContinue).Count +
                @(Get-ChildItem (Join-Path $MirrorRoot 'Client\RaccoonGame\Binaries\Win64') -Filter '*.dmp' -ErrorAction SilentlyContinue).Count

        $ok = ($cLobbyOpen -and $cLobbyRand -and $cLobbyPick -and ($cCarryCount -ge 2) -and $cNoOldMenu -and $cVerOk -and
               $cHintStart -and $cHintToggle -and $cHintPickup -and $cHintCarry -and $cHintRage -and
               $hErr -eq 0 -and $cErr -eq 0 -and $dmps -eq 0)

        $summary = ("r{0}: Open={1} Rand={2} Pick={3} Carry={4} NoOldMenu={5} Ver79={6} StartHint={7} F1={8} Pickup={9} CarryH={10} RageH={11} Shots={12}/{13}/{14} Err={15}/{16} DMP={17}" -f
            $rep, $cLobbyOpen, $cLobbyRand, $cLobbyPick, $cCarryCount, $cNoOldMenu, $cVerOk,
            $cHintStart, $cHintToggle, $cHintPickup, $cHintCarry, $cHintRage,
            $shot1, $shot2, $shot3, $hErr, $cErr, $dmps)
        if ($ok) { $passAll++; Write-Host "[PASS] $summary" -ForegroundColor Green }
        else { $failAll++; Write-Host "[FAIL] $summary" -ForegroundColor Red }
    } catch {
        $failAll++
        Write-Host ("[FAIL] r{0} exception: {1}" -f $rep, $_.Exception.Message) -ForegroundColor Red
        Copy-Item $hLog (Join-Path $runDir 'UE4SS_host.log') -Force -ErrorAction SilentlyContinue
        Copy-Item $cLog (Join-Path $runDir 'UE4SS_client.log') -Force -ErrorAction SilentlyContinue
    } finally {
        Stop-MirrorProcs
        [System.Threading.Thread]::Sleep(600)
        Cleanup-Qa
    }
}

Write-Host ("==== v0.79 LobbyMode + Hints Summary: PASS={0} FAIL={1} Evidence={2} ====" -f $passAll, $failAll, $SuiteDir) -ForegroundColor Cyan
if ($failAll -gt 0) { exit 1 } else { exit 0 }
