VERDICT: PASS

# PC2 (RTX 3090) 隐藏桌面正式重测验收单 — `dev` @ `6dea30c6`（v1.3.0 Boss 图原型 / Tag `v1.3.0-beta`）

## 1. 节点与目标信息

| 项目 | 值 |
| --- | --- |
| QA 节点 | `DESKTOP-MQGP5PP`（PC2 RTX 3090 Heavy QA Node） |
| 硬件配置 | `NVIDIA GeForce RTX 3090` / `31.9 GB RAM` |
| 执行方式 | **Win32 隐藏隔离桌面 `WinSta0\DGExQA_Hidden`**（全程零弹窗、零抢前台、零模拟键鼠） |
| 目标分支 | `dev`（Tag: `v1.3.0-beta`） |
| 目标 Commit | `6dea30c69c09eaf2a93f25f248e9bdda49114395` (`6dea30c6`) |
| 提交说明 | `sync(dev): v1.3.0 + full tests/ & DualAutoQA suite + PC2 Win32 hidden-desktop runner` |
| Mod 版本 / 协议 | `v1.3.0` / `proto=110`（26 个 Lua 脚本，含新模块 `bossfight.lua`） |
| 验收时间 | `2026-12-10 00:49 (UTC-06:00)` / `2026-12-10 06:49 UTC` |
| 最终结论 | **`VERDICT: PASS`**（v1.3.0 Boss 图原型 8/8、黄金烟雾核心 14/14、1v3 四人局玩法全绿、60Hz 丝滑度 ALL PASS，0 LuaErr / 0 DMP / Steam 零修改；文末附 5 项测试脚手架跨机改进建议，无 Mod 代码回归） |

---

## 2. 验证套件执行汇总

| 序号 | 验证套件（均在 `WinSta0\DGExQA_Hidden` 执行） | 状态 | 耗时 | 核心结果 |
| :---: | --- | :---: | :---: | --- |
| 0 | 静态校验（`deploy.ps1 -NoZip -NoGameSync` + `autopilot_guard.ps1`） | **PASS** | `< 2s` | `26/26` Lua 脚本全部 `[OK]`（词法平衡全 `0`，0 违禁 API，`proto=110`，BOM 检查 `0` 错）。 |
| 1 | T07 Boss 图原型专项（`verify_v130_boss_hideout02.ps1`） | **PASS (8/8 游戏用例全绿)** | `217.5s`（含黄金烟雾） | `Map_Hideout_02` 房主接管 Boss（HP=60）、反炸药拦截 + 二阶段加速、Boss 击败冻结 + 逃脱胜、客机接管 Boss、三轮循环布夹全部 PASS，`HostLuaErr=0 / ClientLuaErr=0 / DMP=0`。 |
| 2 | `-NoGameSync` 黄金烟雾 0ms（`run_v1_golden_smoke.ps1`） | **PASS (14/14 实机全绿)** *(注1)* | 内含于上项 | 14/14 实机核心场景全 PASS（接管 `sinkCm=-2.2`、手电、踢门、动作菜单、冲刺扑脸、暴怒挣脱、投掷、攻击、抓起、入笼、1v1 自救再抓、重试、胜负结算、中途退回重连），双端 `CompatCheck` 全绿、`VersionCheck=True`。 |
| 3 | RTX 3090 1v3 四人局矩阵（`run_m3_matrix.ps1`，`4P × Host/Client × Map_Farm_01,Map_Hideout_01`） | **PASS (玩法全绿)** *(注2)* | `352.0s` | Client 灭杀员两张图（`Map_Farm_01` / `Map_Hideout_01`）全部核心 1v3 玩法 **10/10 PASS**：4/4 入房、客机接管 `sinkCm=-2.2`、3 人合作大门缩放（`NumP=3, reqCust=3`）、灭杀员/浣熊信息遮蔽（`hiddenNt=3, visNt=2`）、多源并发警报单播隔离、3 浣熊同时扑脸+暴怒全甩飞（`3/3 -> 0/3`）、禁自救+同伴救援、混合胜负与重试全过，4 端全 `v1.3.0`，`0 DMP / 0 LuaErr`。 |
| 4 | Option-A + 60Hz 丝滑度压测（`run_smoothness_qa.ps1`，`Map_Farm_01 | 0ms`） | **ALL PASS** | `51.3s` | Option-A `d2Target=2.1cm, dzAdj=7.7cm, sinkCm=-2.2`；60Hz `n=352 (58.8Hz), dtP50/95/99/Max=17/21/27/34ms, dist=2474.6cm, maxStepXY=16.9cm, p95StepZ=0cm, rubberband=0, zOsc=0, armSpikes=0, yawSpikes=0, animFlicker=0, relZDrift=0cm, HC_DriftP50/95=47.5/51.73cm`。 |
| 5 | 120ms + 1% 丢包 60Hz 压测（`clumsy` + `WinDivert v2.2.2`） | **SKIP（权限）** | `0s` | PC2 已部署 `clumsy 0.3` 并升级官方签名 `WinDivert-2.2.2-A`（`SigStatus=Valid`），因当前 T3 Code 以非管理员权限运行，为避免触发 UAC 弹窗打扰用户暂跳过 `120ms`；以管理员运行 T3 Code 后即可无交互解锁。 |
| 6 | Steam 游戏目录零修改 & 崩溃/残留审计 | **PASS** | `< 1s` | 测前测后快照完全一致（`count=53`，最新 `config.lua` 时间戳 `2026-12-10T06:13:54.0000000Z`）；`TOTAL_DMP=0`，`RESIDUAL_GAME_PROCS=0`。 |

> **注 1**：`run_v1_golden_smoke.ps1` 的 `0C_InstallerSandbox5x` 子项在 PC2 独立检出目录因上层不存在 `DGExterminatorPlay_FriendPack_v*.zip` 离线包而报 `FAIL`，属脚手架环境假设，非 Mod 缺陷。  
> **注 2**：`run_m3_matrix.ps1` 中 `2b_开局模式菜单触发` 仍匹配旧文案 `'开局模式选择:'`（未同步新版 `lobbyflow.lua`）；前两场 `1v3_Host_*` 4 实例 0 秒同时拉起时 `client2` 偶发 UE4SS 原生初始化竞态（`Fatal Error: Post-initialization: Was unable to find 'Engine.Default__GameModeBase'`，Mod Lua 未及加载），详见第 5 节脚手架建议。

---

## 3. 关键指标汇总

| 指标 | 实测值 | 结论 |
| --- | --- | :---: |
| 版本与协议一致 | Host / Client / Client2 / Client3 全 `v1.3.0 (proto=110)`，`VersionCheck=True` | **PASS** |
| `[CompatCheck]` | Host / Client 全部 `clean=True` | **PASS** |
| 接管落地精度（`sinkCm` / `ArmLen` / `CamDist`） | `sinkCm=-2.2cm` / `ArmLen=400.0` / `CamDist=400.0`（Farm / Hideout 全部一致） | **PASS** |
| 60Hz 丝滑度（`0ms` `Map_Farm_01`） | `58.8Hz`、`dtP50/95/99=17/21/27ms`、`rubberband=0`、`zOsc=0`、`armSpikes=0`、`yawSpikes=0`、`animFlicker=0`、`relZDrift=0cm` | **PASS** |
| Boss 图原型（`Map_Hideout_02`） | `HP=60/60`、反炸药拦截 `True`、二阶段加速 `True`、击败冻结+逃脱开启 `True`、客机/房主 3 轮闭环全过 | **PASS** |
| 1v3 四人局核心同步 | 3 浣熊同时扑脸+暴怒全甩飞 `3/3 -> 0/3`、3 人合作门 `reqCust=3`、单播警报隔离 `0` 泄露 | **PASS** |
| 稳定性与洁净度 | `LuaErr=0`、`DMP=0`、`UECrash=0`、`RESIDUAL_GAME_PROCS=0`、Steam 目录 100% 未修改 | **PASS** |

---

## 4. HighResShot 肉眼视觉审阅结论

全部 6 张关键 HighResShot 均已使用 `read_file` 人工核验（均由隐藏桌面内 UE5 原生截屏产出，零弹窗遮挡）：
1. `v130_boss_hideout02_20261210_003724\shot_v130_host_boss_takeover.png`：房主接管 Boss 灭杀员稳立于 `Map_Hideout_02` 室内木地板，双靴贴地零陷地/悬空，手持发光拖把与腰间手电光照自然，无穿模。
2. `v130_boss_hideout02_20261210_003724\shot_v130_host_boss_defeated.png`：Boss 击败跪地眩晕态清晰（头顶金色星星特效 + 地面红色雷管），膝靴贴合木地板，无浮空或模型异常。
3. `v130_boss_hideout02_20261210_003724\shot_v130_client_boss_takeover.png`：客机接管 Boss 视角端正，墙面手电光斑与收音机剪影清晰，无穿模。
4. `v130_boss_hideout02_g1_core14_20261210_003906\Client_Map_Farm_01_r1\shot_01_takeover_camcap.png`：双屏拼接正常，Client 灭杀员立于农场草垛前双靴踩地（`sinkCm=-2.2`）、手电光束清晰。
5. `pc2_v130_1v3_20261210_004206\1v3_Client_Map_Farm_01\01_takeover_collage.png`：1v3 四屏同步拼接全清晰，3 只浣熊屋内互见、Client3 灭杀员农场夜空双靴贴地，零穿模/悬空。
6. `pc2_v130_1v3_20261210_004206\1v3_Client_Map_Hideout_01\01_takeover_collage.png`：1v3 四屏同步拼接全清晰，Client2 灭杀员越肩视角室内照明自然、远处铁笼可见，3 浣熊视角渲染正常。

---

## 5. 给 PC1 的跨机测试脚手架改进建议（均非 Mod 代码 Bug）

1. **`tests/pc2_qa_node/pc2_qa_poller.ps1:198`（重要）**：改写 `F:\ -> G:\` 写回 `.ps1` 时使用了 `$Utf8NoBom`，在中文 Windows（GBK）的 PowerShell 5.1 中会令含中文的 `.ps1` 解析报 `ParserError`（如 `verify_v130_boss_hideout02.ps1:317`）；请改为 `New-Object System.Text.UTF8Encoding($true)`（UTF-8 with BOM）写回 `.ps1`（PC2 本地已热修）。
2. **`tests/pc2_qa_node/pc2_qa_poller.ps1:219`（重要）**：`"$ApiBase/branches/$qaBranch?access_token=..."` 在 PS 5.1 中需写为 `${qaBranch}?`，否则 `GET` 永远 404 并误触建分支报错（PC2 本地已热修）。
3. **`tests/pc2_qa_node/pc2_bootstrap.ps1:98`**：请将 `dwmapi.dll` 与 `UE4SS.dll` 从 `New-Item -ItemType HardLink` 改为 `Copy-Item`，否则 `run_m3_matrix.ps1` / `run_smoothness_qa.ps1` 无条件 `Copy-Item` 覆写同 inode 会报「文件正由另一进程使用」（PC2 本地已解链并热修）。
4. **`tests/run_v1_golden_smoke.ps1` (`0C_InstallerSandbox5x`)**：当携带 `-NoGameSync` 且上层目录不存在 `DGExterminatorPlay_FriendPack_v*.zip`（如 PC2 独立 git 检出环境）时，建议标 `SKIP` 而非 `FAIL`，避免独立 QA 节点误判黄金烟雾失败。
5. **`tests/run_m3_matrix.ps1`**：
   - 第 415 行 `2b_开局模式菜单触发` 建议同步适配新版 `lobbyflow.lua` 大厅选模式文案/流程；
   - 拉起 4 个镜像实例时建议每个实例错峰 `1.5s`（或对 UE4SS `Default__GameModeBase` 启动竞态自动重试 1 次），消除 4 进程 0 秒齐发时的偶发 UE4SS 初始化失败。
