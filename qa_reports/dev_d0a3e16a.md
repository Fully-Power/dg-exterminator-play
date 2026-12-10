VERDICT: WARN

# PC2 (RTX 3090) 重测 QA 验收单 — `dev` @ `d0a3e16a`

## 1. 节点与目标信息

| 项目 | 值 |
| --- | --- |
| QA 节点 | `DESKTOP-MQGP5PP`（PC2 Heavy QA Node） |
| 硬件配置 | `NVIDIA GeForce RTX 3090` / `31.9 GB RAM` |
| 目标分支 | `dev`（主追踪开发干线） |
| 目标 Commit | `d0a3e16ac498227f4780d618193ad2079a7ebc73` (`d0a3e16a`) |
| 提交说明 | `chore(pc2): track unified dev branch as primary QA target` |
| 检出目录 | `G:\DGExterminatorPlay\tests\pc2_qa_node\qa_checkout` |
| 镜像根目录 | `G:\DumpsterGangTools\DualTest`（`Host / Client / Client2 / Client3`） |
| 验收时间 | `2026-12-10 00:29 (UTC-06:00)` / `2026-12-10 06:29 UTC` |
| 历史已测计数 | `1`（前次 `v1.2.2-test@e5ecea4a`，本轮为第 2 轮、触发多人重测检查） |
| 最终结论 | **`VERDICT: WARN`**（Mod 静态校验与 RTX 3090 实机客机灭杀员接管全链路零报错，但 `dev` 分支仍缺失全部核心自动化测试脚本导致 (a)/(b)/(c) 套件被迫 `SKIP`；同时新捕获 1 项 P1 工具链缺陷：`pc2_qa_poller.ps1:198` 重写路径时剥离了 `launch_dual_test.ps1` 的 UTF-8 BOM，导致中文 PowerShell 5.1 解析失败） |

---

## 2. 套件执行汇总

| 序号 | 验证套件 | 状态 | 耗时 | 说明与结果 |
| --- | --- | --- | --- | --- |
| 0 | 前置门禁 + 隔离检出 + 4 镜像同步 | **PASS** | `~6s` | `gitee_config.json`（含非空 token）与 `steam` 进程就绪；Windows 防火墙已放行 4 个 DualTest 实例（TCP/UDP）；浅拉取 `dev@d0a3e16a` 并同步 25 个 `.lua` 至 `Host / Client / Client2 / Client3` 镜像，补齐 `enabled.txt`。 |
| 1 | 静态 Lua 校验（`deploy.ps1 -NoZip -NoGameSync`） | **PASS** | `1.39s` | `25/25` 脚本全部 `[OK]`：`depth=0, parens=0, braces=0, brackets=0, forbidden=[]`，解析版本 `v1.2.2`，`-NoGameSync` 零触碰 Steam 游戏目录。 |
| 2 | 检出脚本冒烟（`qa_checkout\launch_dual_test.ps1 -NoGameSync`） | **FAIL（工具链缺陷，非 Mod 代码缺陷）** | `2.1s` | `pc2_qa_poller.ps1:198` 用 `$Utf8NoBom` 覆写已改写路径的 `.ps1`，将 Git 原版带 UTF-8 BOM（`EF BB BF`）的 `launch_dual_test.ps1` 剥离为无 BOM UTF-8，中文 Windows PowerShell 5.1 触发 `ParserError: TerminatorExpectedAtEndOfString`（`launch_dual_test.ps1:251`）。 |
| 3 | (a) `-NoGameSync` 黄金烟雾（0ms）与当版专项验证（`tests\verify_v*.ps1`） | **SKIP** | `0s` | **`dev@d0a3e16a` 分支 `tests\` 目录仅含 `ITERATION_LOG.md` 与 `pc2_qa_node\`**，未包含 `tests\verify_v122_tactical.ps1`、黄金烟雾脚本与 `tests\DualAutoQA\`，按规记录 `SKIP`、不伪造结果。 |
| 4 | (b) `120ms + 1%` 丢包 60Hz 丝滑度压测（`tests\run_smoothness_qa.ps1`） | **SKIP** | `0s` | 双重阻塞：① `dev` 分支缺失 `tests\run_smoothness_qa.ps1`；② `G:\DumpsterGangTools\clumsy\clumsy.exe`（含 `WinDivert64.sys`）虽已部署，但 PC2 定时 QA 任务以非管理员权限运行（`IS_ADMIN=False`，`sc query WinDivert` 返回 `1060` 未安装驱动服务），实测启动 `clumsy.exe` 立即退出、无法加载 WinDivert 内核驱动。 |
| 5 | (c) 多人重压测（`tests\run_m3_matrix.ps1` / `tests\run_m4_loop.ps1`） | **SKIP** | `0s` | 本轮为第 2 个版本，触发多人压测规则，但 `dev` 分支缺失 `tests\run_m3_matrix.ps1` 与 `tests\run_m4_loop.ps1`，按规记录 `SKIP`。 |
| 6 | 补充实机重测：RTX 3090 多实例 `Map_House_01B` 联机 + 客机灭杀员接管全链路（2 轮共 4+4 实例） | **PASS（Mod 核心联机与接管全绿）** | `164.8s + 133.9s` | 第 1 轮 4/4 实例全部连入 `Map_House_01B` 并通过 `CompatCheck (11/11 + 8/8)`，`0 LuaErr / 0 DMP`；第 2 轮错峰启动后 3 实例（Host + Client + Client2，1v2 实战）完整跑通出地洞 → 房主 `O/P` 移交客机灭杀员 → `Map_House_01B` 睡眠唤醒 → `[VersionCheck] proto=110` 握手 → Host-First 胶囊体上抬同步 → `HuntFeel` 光锥侦测/语音/`!` 粒子 → `CoOpScale (3->2)` → `Telemetry` 开局 → `AntiCamp` 0→1→2→3 阶段暴露，`0 LuaErr / 0 ModWarn / 0 DMP`。（注：`Client3` 在 UE4SS v4.0.0 冷启动并发中偶发原生 `Fatal Error: Post-initialization: Was unable to find 'Engine.Default__GameModeBase'`，属 UE4SS 启动期竞态而非 Mod 脚本错误。） |
| 7 | Steam 游戏目录零触碰审计 | **PASS** | `< 1s` | `G:\Steam\steamapps\common\Dumpster Gang` 测前测后文件数（`53`）与最新修改时间戳（`config.lua @ 2026-12-10T06:13:54.0000000Z`）逐项一致。 |

---

## 3. 关键指标审计

| 指标 | 实测结果 | 备注 |
| --- | --- | --- |
| Mod 版本 / 协议号 | `v1.2.2` / `proto=110`（全活跃实例一致） | Host、Client、Client2、Client3（第 1 轮 4/4）均确认 `DGExterminatorPlay v1.2.2 (proto=110) 已加载` |
| `[VersionCheck]` 实机握手 | **PASS** (`proto=110` 一致) | Host 日志实证：`[RPC 技能] 客机 [黄桐蔡] 触发 clientReady (proto=110)` → `[VersionCheck] 客机 [黄桐蔡] 版本一致 (proto=110)` |
| `[CompatCheck]`（全端） | **ALL PASS** (`always=11/11, mission=8/8, critFail=0, warnFail=0, degraded=false`) | 第 1 轮 4/4（Host/Client/Client2/Client3）与第 2 轮 3/3（Host/Client/Client2）全绿 |
| 胶囊体同步 & 落地稳定（`ClientCapSync` / `ClientCapDiag`） | **PASS**（`relZ=5.6`, `capScaledH=134.39`, `IsInAir?=false`） | 房主先行上抬 `Z=-50899.8->-50791.4 (zOffset=5.6)`；客机 `0.14s` 完成同步，稳定态 `myZ=161.5, exZ=167.1, relZ=5.60, TargetArmLength=400.0, actualDist=237.1`（室内门框防穿墙收缩），`AnimBP_Human_C [IsInAir?=false, Speed=118.13, Crouching=false]` |
| `sinkCm`（自动化地面射线指标） | `N/A（SKIP，视觉确认无陷地/悬空）` | 分支缺失 `DualAutoQA` 探针，无法输出自动化 `sinkCm` 数值；由日志 `relZ=5.6 / IsInAir?=false` 及截图肉眼确认落地正常 |
| 60Hz 丝滑度 / FPS（120ms + 1%） | `N/A（SKIP）` | 分支缺失 `run_smoothness_qa.ps1` 且 PC2 定时进程为非管理员权限（无法加载 `WinDivert64.sys`） |
| 战术感官 & 对局机制（实机日志实证） | **PASS** | `HuntFeel`（`Voice key=spot ok=true`, `Particle type=exclamation ok=true`, `Spotlight d2=46cm dot=0.70 los=true`）、`CoOpScale`（`NumOfPlayers: 3 -> 2`）、`Telemetry`（`[Telemetry][Start] map=Map_House_01B players=3 role=client`）、`AntiCamp`（`0->1->2->3`, `[DynSpeed] chase+camp -> 378`, 房主 HUD 实时显示 `灭杀员守门已暴露：距你约 2 米`）全部正常触发 |
| Lua 报错数（`LuaErr`） | **0**（Host `0` / Client `0` / Client2 `0` / Client3 `0`） | 两轮共审计 8 份 `UE4SS.log`（第 1 轮 `3,132` 行 + 第 2 轮 `2,601` 行），`ModWarn=0` |
| 崩溃转储（`DMP`） | **0**（`before=0, after=0, delta=0`） | 审计 `%LOCALAPPDATA%\RaccoonGame\Saved\Crashes` 及 4 个 `DualTest\UserData\*\Saved\Crashes`，全部为 0 |
| Steam 游戏目录零修改 | **PASS** | `G:\Steam\steamapps\common\Dumpster Gang` 测前后 `count=53`，最新文件时间戳 `2026-12-10T06:13:54.0000000Z` 零变化 |

---

## 4. 视觉审阅结论

已使用 `read_file` 肉眼审阅本轮 RTX 3090 实机截图（与前轮相比，**Windows 防火墙弹窗已彻底消失**）：
- `G:\DGExterminatorPlay\tests\pc2_qa_node\reports\dev_d0a3e16a_1v3_house01b_client_zoom.png`（客机灭杀员主视角特写）
- `G:\DGExterminatorPlay\tests\pc2_qa_node\reports\dev_d0a3e16a_1v3_house01b_client_takeover.png`（2×2 四窗口总览）
- `G:\DGExterminatorPlay\tests\pc2_qa_node\reports\dev_d0a3e16a_1v3_house01b_host_takeover.png`（房主视角 + AntiCamp 提示）

**审阅结果**：
1. **客机灭杀员落地与姿态正常（`dev_d0a3e16a_1v3_house01b_client_zoom.png`）**：`Map_House_01B` 初始睡眠灭杀员被客机接管后正确唤醒直立站于门廊内，双肩与帽子清晰无水平悬空、无陷地、无穿墙、无 Zzz 粒子残留；左手手电筒光束清晰照亮门外雪地与右侧敌方浣熊（`Client2`）；中屏中文提示 `你已成为灭杀员！左键/I抓捕 | H踹门 | Q捡/Y扔 | G挣脱 | T手电 | V捕鼠夹 | X动作 | F1键位表` 完整清晰（含 v1.2.2 新增 `V捕鼠夹`），无乱码花屏。
2. **多端联机与 AntiCamp HUD 正常（`client_takeover.png` & `host_takeover.png`）**：左上角房主窗口清晰显示 `已将 [黄桐蔡] 接管为灭杀员 (BP_Exterminator_C_1)！按 P 恢复` 与后续守门暴露提示 `灭杀员守门已暴露：距你约 2 米`；左下角 `Client2` 浣熊正常出洞站在门外雪地并可见灭杀员手电光斑。
3. **未覆盖的 HighResShot 项**：因分支缺少 `DualAutoQA` 与 `verify_v122_tactical.ps1`，本轮未能生成自动化 `HighResShot` 全身双靴特写与 v1.2.2 捕鼠夹落位/踩夹对比截图（在外部切窗测试中 Windows 开始菜单弹出抢占了 Client 后续 `V` 键焦点），待 PC1 补推自动化测试套件后即可无人值守完成全量 HighResShot 审阅。

---

## 5. 问题定位与下轮修复建议（置顶给 PC1 / PC2 运维）

### 给 PC1（导致本轮 `VERDICT: WARN` 的核心项，建议下轮置顶修复）
1. **[P0 阻塞] 将自动化测试套件推送到 `dev` 分支**：当前 `dev@d0a3e16a` 的 `tests\` 仅包含 `ITERATION_LOG.md` 与 `pc2_qa_node\*`，缺失 PC2 重测依赖的全部脚本：
   - 黄金烟雾脚本与 `tests\DualAutoQA\` 探针模块
   - 当版专项验证脚本（如 `tests\verify_v122_tactical.ps1`）
   - `tests\run_smoothness_qa.ps1`、`tests\run_m3_matrix.ps1`、`tests\run_m4_loop.ps1`
2. **[P1 新发现缺陷] 修复 `tests/pc2_qa_node/pc2_qa_poller.ps1:198` 剥离 UTF-8 BOM 导致 PowerShell 5.1 解析崩溃**：
   - **定位**：`qa_checkout\tests\pc2_qa_node\pc2_qa_poller.ps1:198` 使用 `[System.IO.File]::WriteAllText($tf.FullName, $upd, $Utf8NoBom)` 覆写路径适配后的 `.ps1` 文件。Git 中的 `launch_dual_test.ps1` 原文件带 UTF-8 BOM（`EF BB BF`），被剥离 BOM 后在中文区域 Windows PowerShell 5.1 下按 GBK 解析，导致 `launch_dual_test.ps1:251` 报 `TerminatorExpectedAtEndOfString`（未来所有含中文的 `tests\*.ps1` 经路径重写后都会触发同类解析崩溃）。
   - **修复**：新增 `$Utf8WithBom = New-Object System.Text.UTF8Encoding($true)`，在 `pc2_qa_poller.ps1:198` 仅对 `.ps1` 重写使用 `$Utf8WithBom`（`.json` / `enabled.txt` 保持 `$Utf8NoBom`）。
3. **[P1 待合入] 修复 `dev` 分支内 `tests/pc2_qa_node/pc2_qa_poller.ps1:219` 变量解析 Bug**：
   - **定位**：`"$ApiBase/branches/$qaBranch?access_token=..."` 在 PowerShell 5.1 中会把 `$qaBranch?` 吞掉导致 `GET` 永远 404（PC2 本地副本已热修为 `${qaBranch}?`，`dev` 源码尚未合入）。
4. **[P2 健壮性建议] 4 实例并发启动增加 UE4SS 初始化错峰校验**：
   - 在 `run_m3_matrix.ps1` 启动 4 个 DualTest 实例时，UE4SS v4.0.0 在高并发冷启动下偶发 `Fatal Error: Post-initialization: Was unable to find 'Engine.Default__GameModeBase'`（本轮 `Client3` 出现 1 次）。建议逐实例等待前一实例 `UE4SS.log` 出现 `Event loop start` 后再启动下一实例，或检测该错误时单实例自动重启一次。

### 给 PC2 本机环境（一次性可选增强）
1. **解锁 `120ms + 1%` 丢包 WinDivert 驱动权限**：`G:\DumpsterGangTools\clumsy\clumsy.exe` 与 `WinDivert64.sys` 已部署完毕，但当前 T3 定时轮询进程为非管理员权限（`IS_ADMIN=False`），无法动态安装/启动内核驱动 `WinDivert`。如需无人值守自动跑 `120ms` 丝滑度压测，需以管理员身份运行 T3/轮询节点，或提前通过受控提权计划任务/服务预注册 `WinDivert` 驱动权限。
