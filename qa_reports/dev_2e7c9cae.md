VERDICT: PASS

# PC2 (RTX 3090) 隐藏桌面正式重测验收单 — `dev` @ `2e7c9cae`（v1.3.1 T07b 双 Boss `Map_Hideout_1B` John+Joe 接力 1vN）

## 1. 节点与目标信息

| 项目 | 值 |
| --- | --- |
| QA 节点 | `DESKTOP-MQGP5PP`（PC2 RTX 3090 Heavy QA Node） |
| 硬件配置 | `NVIDIA GeForce RTX 3090` / `32 GB RAM`（管理员权限，已启用 `clumsy` WinDivert v2.2.2） |
| 执行方式 | **Win32 隐藏隔离桌面 `WinSta0\DGExQA_Hidden`**（全部套件经 `pc2_hidden_desktop_run.ps1` 运行，零弹窗、零抢前台、零模拟键鼠） |
| 目标分支 | `dev` |
| 目标 Commit | `2e7c9caea5211872db3af04cee4630916da43b73` (`2e7c9cae`) |
| 提交说明 | `v1.3.1: T07b dual-boss Map_Hideout_1B John+Joe relay 1vN support` |
| Mod 版本 / 协议 | `v1.3.1` / `proto=110`（26 个 Lua 脚本） |
| 验收时间 | `2026-12-10 01:21 (UTC-06:00)` / `2026-12-10 07:21 UTC` |
| 最终结论 | **`VERDICT: PASS`**（T07b `Map_Hideout_1B` 双 Boss 3 轮接力实机 7/7 全绿、黄金烟雾 Core14 实机 14/14 全绿、`0ms` & `120ms+1%` 60Hz 丝滑度压测 4/4 ALL PASS、M4 5 局连续无重启闭环 8/8 ALL PASS；15 份 UE4SS 日志 `0 LuaErr` / `0 DMP` / `0 UECrash` / Steam 游戏目录 100% 零修改） |

---

## 2. 验证套件执行汇总

| 序号 | 验证套件（均在 `WinSta0\DGExQA_Hidden` 执行） | 状态 | 耗时 | 核心结果 |
| :---: | --- | :---: | :---: | --- |
| 0 | 静态校验（`deploy.ps1 -NoZip -NoGameSync` + `autopilot_guard.ps1 -Action verify-only`） | **PASS** | `< 2s` | `26/26` Lua 脚本全部 `[OK]`（词法平衡全 `0`、`0` 违禁 API、UTF-8 无 BOM、`proto=110`），核心 `.ps1` 语法解析 `0` 错。 |
| 1 | T07b 双 Boss `Map_Hideout_1B` 专项（`verify_v131_boss_hideout1b.ps1` Phase 1） | **PASS (7/7 实机全绿)** *(注1)* | `206.3s`（含黄金烟雾） | 3 轮双 Boss 接力闭环全 PASS：R1 房主 John `HP=50/50`、`BossGuard=0`、门缩放 `hideDoor=false/1, keyDoor=req=2/2`、顺序衣柜 `closet=0.0/false`、反炸药拦截 `dyn=True`、John 进 P2(`22/50`) 时 Joe 保持衣柜未出、击杀 John 自动接力 Joe `HP=45/45 (rake=true)`、双击败冻结禁放夹 + 营救 Jimothy + 逃脱胜；R2 Retry 客机 John→Joe 接力（`tkDelta=2, cRelay=2, cBlk=True`）+ 逃脱胜；R3 房主重开接力 Joe + 存活布夹（`trapR3=1`）；`HostLuaErr=0 / ClientLuaErr=0 / DMP=0 / verOk=True / shots=3/3`。 |
| 2 | `-NoGameSync` 黄金烟雾 0ms（`run_v1_golden_smoke.ps1`） | **PASS (14/14 实机全绿)** *(注2)* | 内含于上项 | 14/14 核心玩法全 PASS（接管 `sinkCm=-2.2`、手电、踢门、动作菜单、跑动/冲刺/被扑脸、暴怒挣脱、投掷、攻击、抓起、入笼、1v1 自救后再抓、结算重试、双胜负结算、中途退回重连），双端 `CompatCheck=11/11 clean=True`、`VersionCheck=True`、`9Z_SteamDirUntouched=PASS`。 |
| 3 | Option-A + 60Hz 丝滑度压测（`run_smoothness_qa.ps1`，`Map_Farm_01,Map_Hideout_01` × `0ms,120ms+1%`） | **ALL PASS (4/4)** | `181.0s` | PC2 隐藏桌面成功启用 `clumsy`（WinDivert v2.2.2，`lag=60ms/dir, drop=1.0%/dir`）：4 组全部 `OptionA PASS`（`d2Target=5.6~11.2cm, sinkCm=-2.2`）与 `60Hz PASS`（`58.8Hz`，`rubberband=0 / zOsc=0 / armSpikes=0 / yawSpikes=0 / animFlicker=0 / relZDrift=0cm`），`0 LuaErr / 0 DMP`。 |
| 4 | M4 3P 5 局连续无重启闭环（`run_m4_loop.ps1`） | **ALL PASS (8/8, 5/5 局)** | `173.4s` | 大厅任务板选随机模式 → Match 1 `Map_Farm_01` 3P 1v2 PreWait+客机自动接管 → Match 2 Retry + 中途强杀 `client2`（`1.1s` 检测掉线，合作门回退 `isCoop=false,cust=1`，`NumP=1`，正常逃脱胜）→ Match 3 `Map_House_01` 切图 → Match 4 `Map_Office_01` 切图 → Match 5 `Map_Hideout_01` 原生在位接管 + 移动采样（`dist=1316.9cm, maxStep=23.4, maxZJump=6.0`）；Host/Client1 贯穿 5 局零重启，3 端全 `v1.3.1`，`0 LuaErr / 0 DMP`。 |
| 5 | Steam 游戏目录零修改 & 崩溃/残留审计 | **PASS** | `< 1s` | Steam `DGExterminatorPlay` 目录测前测后快照完全一致（`count=18`, `config.lua SHA256=C5B7EF142C80899C`, `mtime=2026-12-10T06:13:54.0000000Z`）；`TOTAL_DMP=0`、`REAL_SAVED_CRASHES_COUNT=0`、`RESIDUAL_GAME_PROCS=0`、`RESIDUAL_CLUMSY=0`。 |

> **注 1**：`verify_v131_boss_hideout1b.ps1` 第 1 次运行在 0 秒并发拉起 Host/Client 时，Client 偶发已知的 UE4SS 原生初始化竞态（`Fatal Error: Post-initialization: Was unable to find 'Engine.Default__GameModeBase'`，Mod Lua 未及加载，0 DMP），导致 60s boot timeout；立即重跑第 2 次全流程一次通过（7/7 实机全绿）。建议在脚本拉起 Host/Client 间增加 2~3 秒错峰延迟（见第 5 节）。  
> **注 2**：`run_v1_golden_smoke.ps1` 的 `0C_InstallerSandbox5x` 在 PC2 独立检出目录上层因无 `DGExterminatorPlay_FriendPack_v*.zip` 离线包而报 `FAIL`，属脚手架环境假设，非 Mod 缺陷（与上版 `dev_6dea30c6` 一致）。

---

## 3. 关键指标汇总

### 3.1 总体核心指标

| 指标 | 实测值 | 结论 |
| --- | --- | :---: |
| 版本与协议一致 | Host / Client / Client2 全部 15 份有效日志均为 `v1.3.1 (proto=110)`，所有 Host `[VersionCheck]` 一致 | **PASS** |
| `[CompatCheck]` | 全部 15 份有效日志均为 `scope=always passed=11/11 critFail=0 warnFail=0 degraded=false` | **PASS** |
| T07b `Map_Hideout_1B` 双 Boss 接力 | John `HP=50/50` → 反炸药拦截 → P2(`22/50`) 衣柜不提前出 → 击败自动接力 Joe `HP=45/45 (rake=true)` → 双击败冻结禁放夹/禁技能 → 营救+逃脱胜（房主 & 客机 3 轮全过） | **PASS** |
| 接管落地精度（`sinkCm` / `ArmLen`） | 全图一致：`ArmLen=400.0`、`relZ=5.6`、`sinkCm=-2.1 ~ -2.2cm`（Farm / House / Office / Hideout） | **PASS** |
| 5 局连续闭环与掉线恢复 | `client2` 强杀 `1.1s` 感知、合作门动态缩回 `cust=1`、`Host PID=41660 / Client1 PID=35044` 跨 5 局零重启 | **PASS** |
| 稳定性与洁净度 | `LuaErr=0`、`DMP=0`、`Saved\Crashes=0`、`RESIDUAL_GAME_PROCS=0`、`RESIDUAL_CLUMSY=0`、Steam 目录零修改 | **PASS** |

### 3.2 60Hz 丝滑度压测明细（`0ms` vs `120ms + 1% 丢包`）

| 地图 | 网络配置 | Option-A (`d2Target` / `sinkCm`) | 采样率 & `dt` (P50/95/99/Max) | 移动距离 / `maxStepXY` / `p95StepZ` | 异常计数 (`rubberband`/`zOsc`/`arm`/`yaw`/`anim`/`relZDrift`) | `HC_Drift` (P50/P95) | 结论 |
| --- | :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| `Map_Farm_01` | `0ms` | `11.2cm` / `-2.2cm` | `n=353 (58.8Hz)` · `17/20/26/29ms` | `2870.6cm` / `15.2cm` / `0cm` | `0 / 0 / 0 / 0 / 0 / 0cm` | `48.58 / 50.85cm` | **PASS** |
| `Map_Hideout_01` | `0ms` | `5.9cm` / `-2.2cm` | `n=355 (58.8Hz)` · `17/21/26/27ms` | `2679.9cm` / `17.6cm` / `0cm` | `0 / 0 / 0 / 0 / 0 / 0cm` | `48.65 / 50.33cm` | **PASS** |
| `Map_Farm_01` | `120ms + 1%` | `5.6cm` / `-2.2cm` | `n=355 (58.8Hz)` · `17/21/26/27ms` | `2517.4cm` / `15.0cm` / `2.65cm` | `0 / 0 / 0 / 0 / 0 / 0cm` | `73.73 / 75.92cm` | **PASS** |
| `Map_Hideout_01` | `120ms + 1%` | `5.9cm` / `-2.2cm` | `n=356 (58.8Hz)` · `17/20/25/30ms` | `2685.8cm` / `19.0cm` / `0cm` | `0 / 0 / 0 / 0 / 0 / 0cm` | `115.08 / 121.80cm` | **PASS** |

---

## 4. HighResShot 肉眼视觉审阅结论

全部 12 张关键 HighResShot 均已通过 `read_file` 人工审阅（均由隐藏桌面内 UE5 原生截屏产出，零弹窗遮挡）：

1. **`v131_boss_hideout1b_20261210_010853\shot_v131_host_john_takeover.png`**：房主接管 Boss John 立于 `Map_Hideout_1B` 砖墙外侧进场位置，双黄靴踩地无陷地/悬空，腰间手电明亮自然。
2. **`v131_boss_hideout1b_20261210_010853\shot_v131_host_joe_relay.png`**：房主自动接力至蓝衣 Boss Joe，因刚从窄衣柜门出来紧贴门框触发 SpringArm 正常推近，右侧可见室内木地板、木箱与手电光束，无穿模/陷地。
3. **`v131_boss_hideout1b_20261210_010853\shot_v131_client_joe_relay.png`**：客机接力至蓝衣白胡子 Boss Joe，稳立于 `Map_Hideout_1B` 室内木地板（衣柜禁入标志门旁），右手发光白色钉耙（`rake=true`）与左手手电清晰可见，脚前正下方清晰同框已被击败跪地、头顶金色眩晕星星的橙衣 John，渲染与双 Boss 接力态完美。
4. **`v131_boss_hideout1b_g1_core14_20261210_011027\Client_Map_Farm_01_r1\shot_01_takeover_camcap.png`**：黄金烟雾双屏拼接正常，右侧 Client 灭杀员立于农场草垛前双靴贴地（`sinkCm=-2.2`）、手电光束自然，左侧 Host 浣熊室内渲染正常。
5. **`v131_boss_hideout1b_g1_core14_20261210_011027\Client_Map_Farm_01_r1\shot_06_caged.png`**：入笼双屏拼接正常，左侧 Host 浣熊位于笼内可见笼外灭杀员双靴稳踩笼外地面与手电照明。
6. **`pc2_v131_smooth_20261210_011244\Map_Farm_01_120ms_r1\01_client_at_exterm_spawn.png`**：120ms+1% 丢包下 Client 传送接管至农场灭杀员进场点，站姿端正、渲染清晰、零悬空。
7. **`pc2_v131_smooth_20261210_011244\Map_Hideout_01_120ms_r1\01_client_at_exterm_spawn.png`**：120ms+1% 丢包下 Client 传送接管至 `Map_Hideout_01` 办公室室内，双脚落地稳定，远处铁笼、办公桌、文件柜光照自然。
8. **`pc2_v131_m4_20261210_011610\01_match1_farm_3p.png`**：M4 Match 1 三屏拼接清晰，Client1 灭杀员立于货车旁双靴贴地（`sinkCm=-2.2`），两侧浣熊视角与队友同框正常。
9. **`pc2_v131_m4_20261210_011610\02_match2_retry_dc.png`**：M4 Match 2 Retry 强杀 `client2` 后，Host 与 Client1 同步呈现农场夜景逃脱胜利结算镜头。
10. **`pc2_v131_m4_20261210_011610\03_match3_house_2p.png`**：M4 Match 3 `Map_House_01` 双屏拼接清晰，Host 灭杀员车库门前双靴贴地（`sinkCm=-2.1`），Client1 浣熊木露台渲染正常。
11. **`pc2_v131_m4_20261210_011610\04_match4_office_2p.png`**：M4 Match 4 `Map_Office_01` 双屏拼接清晰，Host 灭杀员办公室走廊双靴贴地（`sinkCm=-2.1`）手电光斑自然，Client1 浣熊工位桌面无穿模。
12. **`pc2_v131_m4_20261210_011610\05_match5_hideout_2p.png`**：M4 Match 5 `Map_Hideout_01` 双屏拼接清晰，Host 灭杀员室内越肩视角自然、远处铁笼可见，Client1 浣熊可见停放货车与合作大门。

---

## 5. 观察记录与给 PC1 的脚手架改进建议（无 Mod 代码缺陷）

1. **`tests/verify_v131_boss_hideout1b.ps1` 第 190~194 行（建议错峰启动）**：当前 0 秒连续拉起 Host 与 Client 两个 UE5+UE4SS 进程，首跑时 Client 偶发 UE4SS 原生初始化竞态（`Fatal Error: Post-initialization: Was unable to find 'Engine.Default__GameModeBase'`）；建议在 `Start-Process` Host 后增加 `Start-Sleep -Seconds 3`（与 `run_smoothness_qa.ps1` / `run_m4_loop.ps1` 一致），可显著降低并发初始化竞态。
2. **`tests/run_v1_golden_smoke.ps1` (`0C_InstallerSandbox5x`)**：在 `-NoGameSync` 且上层目录不存在 `DGExterminatorPlay_FriendPack_v*.zip`（如 PC2 独立检出目录）时，建议标记 `SKIP` 而非 `FAIL`，避免触发 `verify_v131_boss_hideout1b.ps1` Phase 2 的总退出码为 1。
3. **无 Mod 侧回归或缺陷**：本轮覆盖的 T07b 双 Boss `Map_Hideout_1B` 接力、黄金烟雾 14 项核心玩法、`0ms` 与 `120ms+1% 丢包` 60Hz 丝滑度压测、以及 M4 5 局连续闭环均 100% 实机通过。
