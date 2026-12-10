# DGExterminatorPlay — 工程交接文档（Handoff）

> 更新时间：2026-12-10 15:06  
> 当前 Gitee `master` 正式发布版本：**`DGExterminatorPlay` v1.00**（Tag `v1.00` / Release `v1.00` / 本地 `GoldMaster` 冷备，未动）；当前研发主干分支：**`dev`（Tag `v1.3.2-beta`）**（在 `v1.3.1` 之上完成 **`T08` 常规图特色机制深度适配巡检**——新增 `config.mapFeatures` 5 项独立开关，在 `Scripts/skills.lua` 为 `Map_House_01` `BP_OneWayDoor_C` 与 `Map_Hideout_01` `BP_OneWayDoor_DoubleDoor_C` 接入 `H` 键原生破门、在 `Scripts/alerts.lua` 阻止监控摄像头/红外传感器/警犬误检隐藏 `driverPawn` 引发自触发假警报（850cm 内有真实浣熊绝不误拦），并修复 `Map_Office_02` 安保区大门/`Map_Farm_01` 谷仓大门原版蓝图遗漏 `GetController()` 导致不报警与 `Map_School_02` 火警警报拉响联动；同时修复 `tests/pc2_qa_node/pc2_qa_poller.ps1` 路径重写剥离 `.ps1` UTF-8 BOM 与 `$qaBranch?` 变量解析两项 PC2 工具链 P1 缺陷；共 26 个 Lua 脚本，`protocolVersion=110` 向下兼容，已通过 `verify_v132_map_features.ps1` 10/10 全绿（单次双开跨 5 图 6 轮测试 + `-NoGameSync` 黄金烟雾 14/14 PASS）及 4 张实机截屏审阅，Steam 目录零触碰，已写入推荐人类试玩清单）

---

## 1. 项目概览与环境

- **目标游戏**：*Dumpster Gang*（`RaccoonGame-Win64-Shipping.exe`，Steam AppID `2870790`，UE 5.8 Shipping）
- **注入框架**：UE4SS v4.0.0（`dwmapi.dll` + `ue4ss\UE4SS.dll`）
- **玩法目标**：在原版合作游戏内实现 **1vN 非对称对抗玩法**——开局房主三选一（随机 / 指定 / 正常游戏），等灭杀员货车与笼子进场、灭杀员下车后，自动让 1 名玩家（房主或客机）接管操作 `BP_Exterminator_C`，其余玩家继续扮演浣熊完成任务并撤离。
- **两个严格隔离的独立插件**：
  1. **`DGLocalControls`（源码位于 `DGControls`）**：已完成且**严禁修改**，只负责原版 `B / N / M` 按键，与本项目完全独立。
  2. **`DGExterminatorPlay`（本项目）**：房主 + 客机统一安装包，自动识别房主（监听服务器/单机）与客机身份。

### 关键路径
- **开发工作区**：`C:\Users\Administrator\Documents\deepseek-harness\default-workspace\DGExterminatorPlay\`
- **一键校验/同步/打包脚本**：`C:\Users\Administrator\Documents\deepseek-harness\default-workspace\DGExterminatorPlay\deploy.ps1`
- **一键发布到 Gitee 脚本**：`C:\Users\Administrator\Documents\deepseek-harness\default-workspace\DGExterminatorPlay\publish_gitee.ps1`（好友万能更新脚本：`C:\Users\Administrator\Documents\deepseek-harness\default-workspace\一键安装更新灭杀员Mod.bat`）
- **Gitee 云端仓库**：`jqpl/dg-exterminator-play`（`master` 上 `latest.json`、`dist/scripts_latest.zip` 与历史不可变包 `dist/archive/DGExterminatorPlay_ScriptsUpdate_v1.00.zip` 已正式发布至 **`v1.00`**；完整源码+文档归档位于分支 **`release/v1.00`**、不可变 **Tag `v1.00`** 与 **Gitee Release `v1.00`**；API 路径必须使用小写 `jqpl/dg-exterminator-play`）
- **FModel 蓝图反编译源码**：`F:\DumpsterGangTools\FModel\Output\Exports\RaccoonGame\Content\BP\`
- **游戏部署目录**：`F:\Program Files (x86)\Steam\steamapps\common\Dumpster Gang\RaccoonGame\Binaries\Win64\ue4ss\Mods\DGExterminatorPlay\`
- **运行时日志**：`F:\Program Files (x86)\Steam\steamapps\common\Dumpster Gang\RaccoonGame\Binaries\Win64\ue4ss\UE4SS.log`
- **最新轻量脚本更新包（171.4 KB，已装过旧包直接覆盖 `Win64\`）**：`C:\Users\Administrator\Documents\deepseek-harness\default-workspace\DGExterminatorPlay_ScriptsUpdate_v1.00.zip`
- **最新好友完整安装包（8.5 MB，首次安装解压到 `Win64\` 即用）**：`C:\Users\Administrator\Documents\deepseek-harness\default-workspace\DGExterminatorPlay_FriendPack_v1.00.zip`
- **本地黄金冷存档母盘**：`C:\Users\Administrator\Documents\deepseek-harness\default-workspace\Archives\DGExterminatorPlay_v1.00_GoldMaster\`（含脱敏源码、60 帧全图审计图、双 zip、安装器、`SHA256SUMS.txt` 与 `MANIFEST.json`）
- **最新好友更新与试玩说明**：`C:\Users\Administrator\Documents\deepseek-harness\default-workspace\DGExterminatorPlay\RELEASE_NOTES_v1.00.md`

---

## 2. 模块清单与架构（26 个 Lua 脚本 + `deploy.ps1` + `tests\` 自动回归套件 + Codex 协作桥）

> 注：`v1.1.0` 新增 5 个独立工程模块：`compatcheck.lua`（151 行，19 契约防游戏更新自检）、`exterm_body.lua`（474 行，主客共用 17 个物理/相机/SmoothSync/布娃娃/唤醒/弹窗底层工具）、`travelguard.lua`（197 行，无缝换图冻结与恢复守卫）、`lobbyflow.lua`（549 行，大厅选图联动/跨局记忆/玩法与动作菜单）、`dcfallback.lua`（246 行，局中掉线与等待期重抽状态机）；`v1.1.1` 新增 `telemetry.lua`（263 行，M5 房主权威 19 列 CSV 遥测 + 战后战报 HUD + `dgex stats`）；`v1.2.0` 新增 `huntfeel.lua`（360 行，房主权威原生语音/头顶反应粒子、手电光锥侦测 vs 关灯潜行听觉增益、奔跑/声源余波青色追踪微弧与 `dgex huntfeel`）；`v1.2.2` 新增 `tactical.lua`（412 行，房主权威现场布设原生捕鼠夹、四大公平护栏、满额 FIFO 静默回收与主客共用预检/`dgex trap`/`dgex tactical`）；`v1.3.0` 新增 `bossfight.lua`（173 行，单 Boss 图 `Map_Hideout_02` 1vN 适配：1/2/3 敌方浣熊血量缩放 `60/90/120`、防 Boss 自拾炸药、`bossP2` 移速曲线、战败冻结等撤离及 `dgex boss`）；`puppet.lua` 4,823 行、`client.lua` 2,902+ 行。

| 文件 | 行数 | 职责 |
| --- | ---: | --- |
| `alerts.lua` | 810 | **灭杀员三级空间警报系统**：Hook `BP_HumanAIController` 5 个警觉接口与 `AISense_Hearing:ReportNoiseEvent`，通过原生 `OC_ExecutePingAtLocation(Only_Local_Client=true)` 单播给灭杀员本人（自动拦截敌方浣熊队友标点），并驱动 `driverPawn.BP_CircleDamageIndicatorComponent:DmgTaken` 绘制红/橙/白 360° 准星方向弧、楼层距离文字提示及耳机 `NOSOUND` 听觉静默；`v0.89` 新增事件驱动 3D 标点文案改写（`监控警报 / 入侵警报 / 有人撬笼 / 动物示警 / 可疑动静`，不改写距离控件且不影响普通浣熊视角） |
| `main.lua` | 375 | 入口、延迟启动、原生 `LoopInGameThreadWithDelay` 16ms 主循环、LoadMap Pre/Post 钩子、热键绑定（含 `P/O/L/K/U/0/F1/SPACE`、左键/`I`/`H`/`Q`/`Y`/`T`/`G`/`X`+`1-8`）、控制台 `dgex` 命令（含 `help`/`menu`/`num`/`setmode`/`nextcam`/`waitstatus`/`emote`） |
| `config.lua` | 264 | 全局配置（`version="1.00"`、`preMatchWait.{cinematicFlythrough,autoCycleShots,shotDurationSec}`、`fixHeldItemDesync=true`、`respectOneWayDoorBreach=true`、`alerts.rewritePingLabels=true` + `alerts.pingLabels`、`disableExtermSmoothSyncOnAttach=true`、`guardExtermAIWakeup=true`、`keepLobbyModePromptAfterMapSelect=true`、`preMatchWait.{clearBurrowPrompt,skipUndergroundVanStart}=true`、`syncRemoteSpawnToExterm=true`、`detectNativeExtermArrived=true`、`disconnectFallback`、`lobbyModeSelection=true`、`rememberRoundMode=true`、`contextualHints=true`、`fallbackVanillaOnBossMaps=true`、`uniformRandomSelection=true`、`fixMultiPlayerScaling=true`、`preventWeaponSelfHitDriver=true`、`useWorldGameStateForTravel=true`、`wakeSleepingExtermOnTakeover=true`、`syncFlashlightVisual=true`、`preventAttackDoubleHit=true`、`logNativeMatchEnd=true`、`syncMode="attach"`、`controlSpeed=480`、`cameraArmLength=400`） |
| `hints.lua` | 150 | **灭杀员键位速查与克制情境微提示（v0.79）**：开局简明键位卡、`F1` 一键显隐键位表（带 `hud.getSeq()` 防误关覆盖保护）、单局限次带冷却的拾取/扛人/被扑脸暴怒微提示 |
| `previewcam.lua` | 580 | **灭杀员开局等待期全地图有效区域电影运镜引擎（v0.80 / v0.87 / v0.91）**：纯本地不复制 `CameraActor`，消费 `previewpresets.lua` 与原生 `BP_EndOfMatchCamera_C` / `BP_VanPath_C` 末段车道，采用 `easeInOutSine` 平滑缓动 + 真实挂钟 `os.clock()` 1.0x 速自动连播 + 干净电影直切（绝不跨墙飞跃）+ 空格切镜；警报触发后按地图类型切可玩车道货车追焦或封闭室内图大厅慢推 `endcam_push`，彻底根绝虚空 |
| `previewpresets.lua` | 328 | **全 13 张正式图电影运镜剧本（v0.91）**：经 13 图 × 60 帧实机截屏逐帧校准的 47 段精调运镜（7 张室外庄园/雪地校园高空航拍+车道，6 张室内场馆/后室/总部大厅内横推，零虚空零穿墙零树冠遮挡）与逐图警报追焦配置 |
| `dualtest.lua` | 417 | **同机双开/多开联机支持**：识别 `DGEX_DUAL_ROLE=host/client` 自动开启原生 EOS 局域网大厅（`?bIsLanMatch=1?listen`）或直连 `127.0.0.1:7777`（`F9` 可手动重试），启用前台窗口焦点防串键并在房主 Slate UI 鼠标模式（`bShowMouseCursor=true`）放行 `0/1-8` 玩法菜单键（`v0.86`） |
| `tests\` | — | **自动化回归与 Codex 派单体系**：`codex_worker.ps1`（Codex CLI 编码派单桥）、`launch_dual_test.ps1`、`run_matrix.ps1`、`run_m3_matrix.ps1`、`run_m4_loop.ps1`、`run_smoothness_qa.ps1`、`verify_v079_lobby_hints.ps1`、`verify_v080_prewait.ps1`、`verify_v081_disconnect.ps1`、`verify_v085_ai_guard.ps1`、`verify_v086_lobby_mode.ps1`、`verify_v087_prewait_burrow.ps1`、`verify_v088_oneway_door.ps1`、`verify_v089_ping_labels.ps1`、`verify_v090_client_pickup.ps1`、`DualAutoQA`、`log_check.ps1`、`push_test_branch.ps1`、`ITERATION_LOG.md` |
| `puppet.lua` | 5636 | **房主核心控制**：大厅/结算选任务联动与关板后玩法保留（`Server_SetMissionInLobby` + `v0.86`）、跨局 `sessionPref` 记忆、开局等待期隔离与地洞弹窗清理（`v0.87`）、挂载期停用 `exterm.SmoothSync`（`v0.84`）、逐帧 AI 复活守卫防扑脸后抽搐（`v0.85`）、原生 `Arrived=true` 就位识别、`HandlePlayerLeftMidMission` + `PlayerArray` 全链路掉线兜底、Host-First 胶囊体握手、室内相机、入笼托管与 RPC 分发 |
| `client.lua` | 3039 | **客机伴随模式**：`OC_ExterminatorAlert` 备战/掉线信号、等待期锁定交互射线与逐字段清理地洞弹窗（`v0.87`）、客机本地预览镜头、挂载期停用控制端与观战端 `exterm.SmoothSync` + 平滑速度过渡（`v0.84`）、进场点 `client_SetPosition` 传送刷新（`v0.83`）、Host-First 胶囊体握手、本地直写 `AnimBP_Human_C.Speed`、本地脱帽/手电/投掷/手部显示同步（`v0.90` 禁用 `0.22s` 预测清空防眩晕打断失步）/键位提示、`X`+`1-8` 动作菜单、反守门与合作门客机镜像 |
| `skills.lua` | 2412 | **灭杀员技能实现**：抓捕/攻击（过滤已入笼/已逃脱浣熊、清抓捕内冷/锁死、含空挥 `UpperSlap` 与 `[AttackDiag]` 含 `dz` 诊断）、二连踢（踢浣熊破爬墙/击飞 + 踢道具 + `v0.88` 原版单向门门控踹门）、拾取（`v0.90` 同步 `PickUpItem_Int(item, true)` + 实测 `hasMesh` 验真 + 过滤销毁态/CoOp/隐藏道具并按距尝试前 3 候选）、自由瞄准投掷（`v0.90` `1300ms` 打断回同步 + 清卡死 `Throwing=true` + 无条件 `ForceClearHeldItem_Int()`）、手电、暴怒挣脱（`AI_DropAllAttackAttachedRaccoons_Int(true, 1.2)` + `Attack_SpinGetOffMe(true)` + 强拆击飞 + 解眩晕）、8 种嘲讽/互动动作 |
| `coopscale.lua` | 1250 | **人数缩放（N → N-1）+ 掉线合作回退 + 胜负排除灭杀员**：自动缩放 `BP_GameState_C.NumOfPlayers`、合作门及协作机关，支持 `applyVanillaCount` / `applyClientVanillaMirror` 掉线后回退原生合作人数；`checkMatchEnd` 按独立 `PlayerState` 统计敌方浣熊 `Escaped?`/`HasBeenCaptured?`，全员逃脱/被抓直接触发 `RaccoonsWinThisLevel`/`RaccoonsLoseThisLevel` |
| `anticamp.lua` | 408 | **反守门机制**：识别 `BP_RaccoonBurrow_C`、`BP_TaskOverlapActor_C` 等锚点；5s 警告、8s 减速 30% + 禁抓捕、12s 暴露位置；入笼交接期间暂停计时（`breakout.enabled = false`） |
| `stealth.lua` | 348 | **灭杀员视角信息遮蔽**：仅在灭杀员本机隐藏敌方浣熊名字、透视描边、标点/求救控件；左上角任务进度文字隐藏具体数字（`0 / 5` → `未完成`/`已完成`） |
| `inputblock.lua` | 246 | **输入源头屏蔽**：变身灭杀员期间临时移除本机浣熊左键映射（`Legacy:Pickup Item / Stand`、`Legacy:Placement Place`），退出/换图恢复；启动与变身前自动 `repair()` |
| `hud.lua` | 265 | **Shipping 屏幕文字提示**：借用游戏已加载的 `UI_TutorialTextLine_C` / `UI_TaskFeedReadout_C` 控件显示屏幕上方通知，支持可选时长 `durationSec`、`hide()`、`isVisible()` 与覆盖序号 `getSeq()` |
| `netbridge.lua` | 199 | **客机 → 房主 RPC 桥**：复用 `/Script/Engine.PlayerController:ServerSetSpectatorLocation`（`MAGIC_X = 91827.0` + 技能码 + 序号 3 连幂等重发去重），支持全部技能、8 动作及 `clientReady(99)` 握手 |
| `util.lua` | 94 | 日志输出（`[DGExtermPlay]` 前缀）、屏幕通知封装、`runQuietNotify(fn)` 静默包装（确保客机技能不在房主左上角弹提示）、`findLocalPC`、对象短名截取 |
| `deploy.ps1` | 312 | **一键工程脚本**：读取 `config.lua` 版本号 → 17 脚本 UTF-8 词法括号/块平衡 + 禁调扫描 → 同步游戏目录并校验 SHA-256 → 生成 `ScriptsUpdate` 与 `FriendPack` 双 zip |

---

## 3. 近期版本更新记录（v0.56 → v0.69）

- **v0.56 – v0.57（工具链与门交互探针）**
  - 引入一键校验/同步/打包脚本 `deploy.ps1` 与轻量 `ScriptsUpdate` zip，将每轮迭代压缩到秒级。
  - `K` 键加入近距离交互门/机关与状态探针，定位农场图双人门类 `BP_OneWayDoor_BarnDoor_C`（父类 `BP_BarnDoors_C`）与常规门 `BP_FarmhouseDoor_C` / `BP_Door_C`。
- **v0.58 – v0.59（踹门闭环 + 双人门缩放 + 客机动作/技能可用性修复）**
  - 灭杀员 `H` 踢门与多人协作门（2 人局 1 灭杀员时单浣熊开门）实测打通：`BP_OneWayDoor_BarnDoor_C_0` 自动降为单人可开，`BP_FarmhouseDoor_C` / `BP_Door_C` 可正常踹开。
  - 客机支持 `X` + `1~8` 动作菜单与 `T` 键本地调用 `HideUnhideFlashlight`（原版该函数非复制），并补齐客机端技能冷却与 `netbridge` 映射。
- **v0.60（对局胜负排除灭杀员 + 客机动画加固 + 抓捕连点修复）**
  - `coopscale.lua` 新增 `checkMatchEnd` / `resetMatchEnd`，遍历 `gs.PlayerArray` 排除灭杀员 `PlayerState`，按敌方浣熊的 `Escaped?` / `HasBeenCaptured?` 直接结算 `RaccoonsWinThisLevel` / `RaccoonsLoseThisLevel`。
  - `client.lua` 直写 `AnimBP_Human_C.Speed` / `IsInAir?` 并在挂载期关闭本地 `SetReplicateMovement(false)`（入笼交接与退出时恢复），解决客机动作僵硬平移。
  - `skills.lua` 抓捕过滤已入笼/已逃脱目标，并在攻击前清理 `EndChaseGrabInterCooldown()` / `EndChaseGrabLockout()`，消除左键需连按多次才触发的问题。
- **v0.61（4 项联机实测打磨）**
  - **投掷残留幽灵手部 + 远程投掷歪方向**：新增 `clearHeldItemVisualAndState`（清空并隐藏 `PickedUpItemRightHand` 与 `PickedUpItemRightHandGlow`），客机投掷后延迟 `0.22s` 本地清理；远程自由投掷改用 `GetBaseAimRotation()` / Actor 朝向，修复服务器读未复制 `GetControlRotation()` 导致永远朝固定方向扔的问题。
  - **HUD 提示严格归属灭杀员本人**：`util.runQuietNotify` 静默包裹房主执行的所有远程客机技能与入笼交接通知，客机端自行在本地弹出对应提示。
  - **室内相机卡房顶/透墙**：移除绕过弹簧臂碰撞的 `Camera:K2_SetRelativeLocation({ X = -extra })`；`cameraOffsetZ` 降至 `155`、`ProbeSize >= 20`、强制 `bDoCollisionTest = true`，并动态读取 `arm.ProbeChannel`（实测为 `16`）仅对灭杀员自身胶囊体与网格忽略该通道。
  - **脱帽 + 清空体力加成**：接管时重置 `PlayerState.BonusMaxStamina = 0`、`MaximumStamina = 100`、`CurrentStamina <= 100` 并隐藏 `HatMesh`；`coopscale.lua` 将 `"currentcount"` 加入排除词，避免误改 `BP_CoffeeMaker_C.CurrentCount`。
- **v0.62（修复 `G` 键暴怒挣脱 + 胜负自愈兜底）**
  - 修复 `ctrl:Attack_SpinGetOffMe(true)`（此前漏传必需的 `Force: bool` 参数导致静默失败），叠加 `ctrl:AI_DropAllAttackAttachedRaccoons_Int(true, 1.2)`、强拆挂载+击飞、清眩晕状态与打断蒙太奇。**2 人联机实测 3/3 次成功挣脱（9ms 解除硬直）**。
  - 胜负结算增加 0.65s 自愈兜底与 `[MatchEnd][PSProps]` 字段核对。**2 人联机实测 1 浣熊进地洞立即判定 `RaccoonsWinThisLevel` 胜利**。
- **v0.63（Host-First 胶囊体握手防客机陷地 + 脱帽误伤修复）**
  - **修复客机灭杀员腿陷地底 110cm 导致 6 次贴脸攻击全被地形射线挡住**：将 `clientReady` 改为 **Host-First 握手**——客机先发 `clientReady` 暂不本地放大；房主收到后先 `UnCrouch(false)` → `SetCapsuleSize(..., true)` → 抬高客机 Z `+addedH + 14cm` 并将 `exterm.RelZ` 调回 `5.6`；客机检测到 `RelZ < 45` 或服务器已抬高后再本地放大，彻底避免 `ClientAdjustPosition` 把大胶囊体按进地底。双端胶囊体防缩小守卫恢复高度时同步补抬 Z。
  - **修复主机按 `P` 切换后行动偶发异常**：移除 `v0.61` 脱帽逻辑中危险的 `"hat"` 子串扫描（曾误匹配 `RecentlyAttac`+`hAt`+`tacked` 破坏动作锁），替换为实测确认的官方函数 `Server_ClearWornHat()` / `HandleClearWornHat()` / `TogglePassiveHatPerk(false)`。
- **v0.64（基于 FModel 全量蓝图反编译的源码直通大升级，待联机实测）**
  - **1 帧原生直通入笼取代 4 秒 AI 托管**：按 `BP_HumanAIController.cpp:L1926` 原生逻辑实现 `skills.tryInstantJailCarried`（`CarriedRaccoon:CaptureRaccoon(exterm)` + `exterm:ClearCarriedRaccoon_Int()`），扛人靠近铁笼 `380cm` 内自动/按 `Q`/`I` 瞬时入笼（严格过滤扑脸攻击中的浣熊防误抓），彻底消除 4 秒失控与 AI 卡墙；远距离按 `Q`/`I` 给出距离提示。
  - **近战攻击反“静默拒打”兜底**：按 `BP_Exterminator.cpp:L6354-L6430` 源码在攻击躲藏浣熊前先调用 `SetIsHiding_Int(false)` 解除纸箱/躲藏免疫；对躲藏或 `<=185cm` 贴脸被 AI LOS 门控静默拦截的情况，120ms 后自动补调原生 `KnockOutRaccoon(...)` 与同步挥击蒙太奇。
  - **开局官方 `GameStateDebugID_Int("ForcePlayersN")` 任务表精准缩放**：房主在开局选完模式 1/2 且尚无任务进度（`StartGameCurrent <= 0`）时自动调用原版 `ForcePlayers(N-1)`，同步重载对应人数任务表、Boss 血量、关闭多余的 `DT_4Player`（防 1v3 误触 4P 移速与笼警报）。
  - **1v1 保留单人笼中自救（房主/客机均生效）**：`config.soloSelfRescueLives = 1`；1v1 首次入笼不立即判负，改为调用跨端复制的 `gs:SetRaccoonsCanSelfEscape_Int(true)` 触发笼中自救 QTE，出笼后扣减次数并在二次入笼时正常判负。
  - **动态移速平衡曲线（主客 1:1 零拉扯）**：常态跟随每张图原版 `ChaseSpeed_ * 0.90`（`[460, 760]`，Boss 二阶段 `×1.25`），扛人自动切至折中减速（`[320, 520]`，且锁定不可靠 Shift 绕过），仅剩最后 1 只浣熊时触发 `×1.35` 冲笼；房主通过 `SetMaxWalkSpeed_Int` 复制 `CurrentWalkSpeed`，客机直接读取镜像保证零回弹。
  - **全 15 图门类 + 双 Boss `BP_Exterminator_Joe_C` + 逃脱条 `?` 头像清理**：补齐 `BP_Door_Office_01_C`、`BP_HideoutDoor_Apartment_C` 等 15 图全部摆动门并将 `InteractWithDoor_Int` 第 2 参数按源码改为 `nil`；主客均兼容 `Map_Hideout_1B` 双灭杀员 Joe；主客均通过 `UI_QuotaSuccess_C -> UI_PlayersReady_Child_C`（匹配 `Owning Player State`）折叠灭杀员多余 `?` 逃脱头像框。
- **v0.65（灭杀员三级空间警报系统 + 耳机失聪联动，2 人联机已实测）**
  - 新增独立模块 `alerts.lua`，Hook 灭杀员控制器的 `CageAlarmForceToLocation_Int`、`ForceExterminatorToLocation_Int`、`ForceExterminatorToLocationIfNearby_Int`、`ForceSoundHearAtLocation_Int`、`AI_HidingRaccoonMoved_Int` 以及 `/Script/AIModule.AISense_Hearing:ReportNoiseEvent`（零轮询开销）。
  - **一级强警报（红，6.5~7.5s）**：监控摄像头发现、红外传感器、铁笼撬锁警报、安保/谷仓/秘密基地大门开启 → 精确触发坐标快照 3D 标点 + 屏边指向箭头 + 红色 360° 准星方向弧 + `↑楼上/↓楼下/同层 · Xm` 提示。
  - **二级声源爆点（橙，3.5s）**：警犬狂吠、奶牛/家禽惊叫、火警/破窗/电箱、捕鼠夹/地雷/重物砸地/浣熊大叫 → 橙色 360° 方向弧 + `±2.4m` 随机模糊偏移 3D 标点（不锁死精确位置）。
  - **三级近距微线索（白，仅 `<=10.5m`）**：躲在纸箱/隐藏点内的浣熊乱动 → 不出 3D 图标，仅在准星边缘轻闪白色方向弧与 `"附近有沙沙声…"`。
  - **耳机 `NOSOUND` 失聪联动 + 敌方标点拦截**：检测 `IsHeadgearEffectActive_Int("NOSOUND")` 为真时自动屏蔽全部二级/三级听觉线索（保留摄像头/撬笼电子警报）；同时通过 `OC_ExecutePingAtLocation` 的 `Only_Local_Client` 区分 Mod 警报与敌方浣熊队友标点，彻底清除泄露给灭杀员的敌方 3D 标点。
- **v0.66（彻底修复 `v0.65` 联机实测发现的 3 项回归：客机抽搐、第三人称转圈、持物靠近浣熊自动扔出 + 2 项日志打磨）**
  - **根除“范围内有浣熊自动扔手里物品”（`skills.lua` + `puppet.lua`）**：`v0.65` 日志与 `BP_Exterminator.cpp:L4796/L5197/L6010` 源码证实，此前 `skills.attack` 写入了 `ctrl:SetTargetActor_Int(target)` 且从未清除，导致灭杀员 `ForwardTrace`（50ms 定时器）只要扫到前方浣熊就自动调用 `Server_AttemptToAttackRaccoon` → 0.15 秒内将 `TimesAttackedWhenCarryingAnItem` 累至 `>2` → 自动触发 `ThrowItemAtActor_Int`。现已停止写入 `ctrl.TargetActor`/`CurrentlyTargetedActor`/`RaccoonToChase`（原版 `Server_AttemptToAttackRaccoon` 自行设置 `CurrentAttackTarget`），在 `attack`/`kick`/`checkKickOverlap` 前后及每 5 帧清零 `TimesAttackedWhenCarryingAnItem`、锁定 `ctrl.FilmingHoldThrow = true`、关闭 `BossDynamiteFetchArmed = false` 并在投掷后 120ms 清目标。
  - **根除“第三人称也在转圈”（`puppet.lua` + `skills.lua`）**：全面加固 `pauseExtermAI` 与周期静默——停用 `ctrl.AIPerception:Deactivate()`（6 个 `alerts.lua` Hook 均为直接蓝图调用或静态噪音事件，100% 不受影响）、停止 `RotateToActorTimeline`/`MoveInDirection`/`Timeline`/`DogPetTurn` 四个 AI 时间轴、调用 `StopRotateToActor()`/`K2_ClearFocus()`/`ClearTargetActor_Int(true)`、禁用灭杀员 `bOrientRotationToMovement`/`bUseControllerDesiredRotation`/`bUseControllerRotationYaw`（释放/入笼交接时无损还原）；同时严禁服务器端对远程客机的 `driverPawn`（AutonomousProxy）调用 `K2_SetActorRotation`（仅本机操纵时执行）。
  - **根除“客机灭杀员又开始抽搐”（`puppet.lua` + `client.lua` + `skills.lua`）**：
    1. 停掉 `BP_Raccoon::Timeline_8`（原版 `UpdateCapsuleHeight` 插值），主客 16ms/400ms 胶囊体守卫改回静默 `SetCapsuleSize(..., false)` 并**彻底移除循环 `K2_SetActorLocation(Z + liftZ)` 瞬移**（仅保留 `clientReady`/`waitingHostCapSync` 一次性初始抬高），消除主客错拍瞬移引发的 UE5 `ClientAdjustPosition` 拉扯。
    2. 房主收到 `clientReady` 后同帧 `Detach -> 对齐新 Z -> ReAttach + FlushNetDormancy()`，强制刷新 UE5 `AttachmentReplication.LocationOffset` 到 `5.6`；客机完成胶囊体同步后也立即校准并守护本地 `exterm.RelZ = expectedRelZ`。
    3. 修复 `skills.getCarriedRaccoon` 把扑脸攻击中的浣熊（`CurrentlyAttachedAttacking == true`）误判为扛人的 Bug（此前曾 6 次误切 `carryLast` 导致房主锁速 `462` 而客机冲刺 `855`）；将客机 `exterm.CurrentWalkSpeed` 读取与扛人/守门上限钳制由 160ms 提升至 **16ms 与房主逐帧对称**，并在 `syncDynamicSpeed` 将非模式切换更新阈值放宽至 `8.0`。
  - **两项日志打磨**：`alerts.lua` 新增 `notifySelfAction` 在灭杀员自行投掷（1.8s）或踢击（1.0s）后短时屏蔽 9.5m 内非动物类二级误报声源；修复 `TogglePassiveHatPerk("")` 参数签名（源码接收 `FString` 而非 `bool`）。
- **v0.67（视角原生拉远 + 客机极速丝滑化 + 物理道具碰飞与捕鼠夹/地雷回归）**
  - **拉远灭杀员第三人称视角且零抖动/零穿墙（`config.lua` + `puppet.lua` + `client.lua`）**：源码 `BP_Raccoon.cpp:L32659-L32773` 显示 `LerpCamera` 每帧将 `SpringArm.TargetArmLength` 插值到 `driverPawn.CameraDistance`（默认仅 `200cm`）。现改为直接驱动 `driverPawn.CameraDistance = 400.0`（并在退出时无损恢复），配合 `SpringArm.bDoCollisionTest = true`，视野拉远一倍且完全零抖动、室内零穿墙。
  - **恢复碰开垃圾桶等物理道具 + 恢复捕鼠夹/地雷夹中灭杀员（`puppet.lua` + `client.lua` + `skills.lua`）**：
    1. `BP_PhysicsItem.cpp:L6119` 证实地面静止物理道具（垃圾桶/箱子/瓶子）碰撞通道为 `ECC_PhysicsBody (5)`，而被浣熊扔出的投掷物会切为通道 `15`（`0xF`）。主客双端 `driverPawn.CapsuleComponent` 新增放行 `SetCollisionResponseToChannel(5, 2)`（`Block`），同时修正 `ECC_Pawn` 枚举误写（应为 `2` 而非 `3=ECC_Visibility`），使灭杀员自然碰飞地面道具，同时扔出的道具仍穿透驱动者直击灭杀员本人。
    2. `BP_Mousetrap.cpp:L304-L343` 与 `BP_Trap_Landmine.cpp:L259-L274` 证实原版陷阱仅在 `exterm.CurrentlyTargetedActor != nullptr`（或扛人时）才会触发。改为将 `exterm.CurrentlyTargetedActor` 设为非浣熊哨兵 `exterm` 自身（并静音 `vol_BroomSweep`），同时保持 `AIController.TargetActor = nil`、`FilmingHoldThrow = true`、`TimesAttackedWhenCarryingAnItem = 0`——捕鼠夹/地雷 100% 正常夹中炸晕灭杀员，且仍绝不自动攻击/自动扔道具。
  - **根除“主机丝滑、客机卡卡的”（`client.lua` + `puppet.lua`）**：
    1. `v0.66` 客机日志 `[ClientAnimDiag #2]` 抓获确凿证据：挂载期调用 `ecmc:SetMovementMode(...)` 会在 UE5 底层重新开启 `SimulatedProxy` 的 `CMC Tick`，导致 `SimulateMovement` 每渲染帧把 `exterm:GetVelocity()` 归零、使 `AnimBP_Human_C.Speed` 在 `350 <-> 0` 间高频闪烁！现改为直接写 `ecmc.MovementMode = syncMoveMode`、每帧守护 `ecmc:SetComponentTickEnabled(false)` 与 `NetworkSmoothingMode = 0 (Disabled)`（消除模拟代理网格拖尾插值）。
    2. 移除房主 `16ms` 循环里的 60Hz `FindAllOf("BP_Raccoon_C")`（改用 O(1) `isHostRealCarryingFast`）；移除客机每 16ms 无条件调用 `root:SetUsingAbsoluteRotation(true)`；房主守门惩罚同步复制 `exterm.CantGrabRaccoons`，客机改读该复制布尔替代独立本地计时，消除主客守门限速错拍引发的 `ClientAdjustPosition` 回弹。
- **v0.68（彻底修复 `v0.67` 联机实测全部 4 项问题：客机瞬移飞天、倒地浣熊无法抓起、重试任务崩溃、客机视角偏近）**
  - **根除“客机人物瞬移/飞天 316 米”（`puppet.lua` + `client.lua`）**：
    1. `v0.67` 日志（`19:45:31`）与 `BP_Raccoon.cpp:L10185-10221` 证实：玩家在被击倒布娃娃（`KnockoutParticle`）状态下被接管时，接管逻辑未先退出布娃娃便调用 `Mesh:SetCollisionEnabled(0)`，导致物理模拟中的 `Mesh` 失控飞出，而 `BP_Raccoon::ReceiveTick` 每帧将 `CapsuleComponent` 传送至 `Mesh->GetSocketLocation("Pelvis")` 并发送 `Server_RagdollPelvis`，将客机连同灭杀员一起瞬移至 `Z=+31630`。现新增 `forceExitDriverRagdoll` / `forceExitLocalRagdoll`，接管前与运行期强制退出布娃娃、`SetAllBodiesSimulatePhysics(false)`、`SetSimulatePhysics(false)`、清零异常速度并归位 `SpringArm`。
    2. `BP_Exterminator.cpp:L2262-2266` 证实 `exterm.Mesh` 自身 ObjectType 即为 `ECC_PhysicsBody (5)`（原版 `BP_Exterminator.CapsuleComponent` 明确忽略通道 5）。撤回 `v0.67` 在 `driverPawn.CapsuleComponent` 上新增的 `channel 5 = Block`，消除与 `exterm.Mesh` 的 Chaos 穿模弹射及客机延迟物理道具回弹（捕鼠夹/地雷仍 100% 通过 `exterm.CapsuleComponent` 与 `CurrentlyTargetedActor = exterm` 正常触发）。
  - **根除“1v1 自救后倒地浣熊无法抓起，试很多次又突然成功”（`skills.lua`）**：
    1. `v0.67` 日志（`19:51:42` → `19:57:22`）与 `BP_Exterminator.cpp:L5677 / L7958 / L9650 / L12210` 证实：向前自由投掷使用的 `ForceThrowItem_Int`（内部调 `SpawnThrowItem`）**只生成飞行道具却不会清空 `ItemHeldRightHand` 结构体**；而 `skills.lua` 旧清理函数只隐藏了静态网格，导致 `ItemHeldRightHand.ItemID` 一直残留，使原版抓取分支 `IsEmpty(ItemHeldRightHand.ItemID)` 持续判定失败拒绝抓人（直到后来重新捡物并用 `Server_ThrowItem` 砸浣熊才清空结构体，突然恢复可抓）。
    2. 现改由原生零参网络复制接口 **`exterm:ForceClearHeldItem_Int()`**（`BP_Exterminator.cpp:L2689-2694`，清空结构体 + PushModel 标脏 + `OnRep_ItemHeldRightHand`）彻底清空右手状态；攻击前若视觉空手或近身抓倒地目标时自动清理并重置残留 `NoAttack`/`PlayingMontage`；并新增 220ms 倒地抓捕兜底（`[GrabFallback]` 直接执行 `BP_Exterminator.cpp:L1276-1288` 原生 `CarriedRaccoon = target` + `HandleRaccoonCarried(true, exterm, false)`）。
  - **根除“灭杀员获胜后重试任务（Retry Mission）游戏崩溃”（`puppet.lua` + `client.lua` + `inputblock.lua` + `alerts.lua` + `netbridge.lua` + `main.lua`）**：
    1. `v0.67` 日志（`19:57:51` → `19:57:54`）与 `BP_GameState.cpp:L2115-2170` 证实：Retry Mission 使用 UE5 **SeamlessTravel（`ServerTravel Map?listen`）**，**不会触发 `RegisterLoadMapPreHook` / `PostHook`**！导致换图销毁世界期间 `S.mapLoading` 仍为 `false`，`puppet.tick()` / `FindAllOf` / Hook 回调持续访问半销毁对象，且 `detach(true)` 误调 `inputblock.reset() -> restore() -> AddActionMapping(..., bForceRebuildKeymaps=true)` 直接触发崩溃。
    2. 现挂接多播函数 `BP_GameState_C:MC_ShowTravelLoading`（主客双端在 `ServerTravel` 前 **1.8 秒**同步触发）并辅以 `gs.TravelPending / TravelCommitted` 周期巡检：在世界销毁前 1.8 秒即提前正常 `detach(false)` 恢复 `gs.NumOfPlayers` 与键位映射、置位 `_G.DGEX_MAP_LOADING = true` 冻结全部主循环/热键/Hook 回调、`inputblock.reset()` 不再在卸载期重建键位；静默冷却 4.5 秒后低频轻探新关卡 `BP_GameState_C` 与本地 `Pawn` 连续两次稳定后自动恢复。
  - **加固客机灭杀员相机距离与防近距遮挡（`client.lua` + `puppet.lua`）**：主客统一将灭杀员全部 11 个碰撞组件（含 `HeadHitZone`、`Broom`、`Flashlight`、`HeadgearMesh`、`PickedUpItemRightHand`、`vol_Interaction` 等，而不仅限于胶囊体和 Mesh）对 `SpringArm.ProbeChannel` 设为 `Ignore` 并在 25 帧守卫及 `clientReady` 同步后持续维持（防 `UpdateHeadHitZone()` 重新启用碰撞拉近弹簧臂）；16ms 守卫同步锁定 `CameraDistance = 400.0`、`CameraOffset = (0,0,60)` 及漂移超过 10cm 时的 `SpringArm.TargetArmLength`，并新增 `[ClientCam]` / `[ClientCamDiag]` 实测距离日志。
- **v0.69（合并 Gitee `v0.69-test` 分支至 `master`：客机网络手感优化 + 版本握手 + EnhancedInput 硬换图补回 + 审计加固）**
  - **协议向下兼容扩展与镜头朝向上送（`netbridge.lua` + `skills.lua` + `puppet.lua`）**：复用 `ServerSetSpectatorLocation` 原先闲置的 `Rotator` 参数，用 `Pitch/Yaw` 携带客机按键瞬间的 `ControlRotation`、用 `Roll` 携带协议版本号（`config.version * 100`，旧版为 `0` 自动回退），使房主对客机攻击选敌与投掷方向与客机真实镜头完全一致。
  - **客机攻击蒙太奇本地预测与进度对齐（`client.lua` + `skills.lua`）**：`enterClientMode` 预热攻击蒙太奇缓存；按下攻击键同帧本地先播 `Anim_Exterm_UpperSlap_Montage`，当房主 `MC` 广播从 `0s` 重播同一挥击且落后超 `0.12s` 时由 `reconcileAttackPrediction` 跳回预测进度（被抓取/命中等其他蒙太奇替换时自动让位）；全部特性可通过 `config.netComp.enabled = false` 一键关闭。
  - **远程延迟攻击距离补偿与版本握手（`puppet.lua` + `skills.lua` + `config.lua`）**：房主读取远程客机 `GetPingInMilliseconds()`（回退 `CompressedPing * 4`）为攻击距离补偿 `+0.25cm/ms`（上限 `+60cm`）；`clientReady` 握手比对双方版本并在不一致时于房主屏幕告警（不阻断游玩）。
  - **EnhancedInput 硬换图补回与合并审计修复（`inputblock.lua` + `client.lua` + `skills.lua`）**：`inputblock.reset()` 暂存已移除的 EnhancedInput 映射到 `B.eiPendingRepair`，新图就绪后由 `repair()` 去重补回，避免硬换图后浣熊左键失效；合并审计顺手修复 `client.lua` 退出模式时未清空 `C.predict` / `C.extermSavedCamComps` 残留引用以及 `skills.resetCache()` 未清空 `remoteHint` 的隐患，并通过 `deploy.ps1` 13/13 校验后推送至 Gitee `master`。

- **v0.70（M1 P1-1 修复：客机灭杀员双腿半陷地板 — 3/3 连续 PASS，分支 `v0.70-test`）**
  - `client.lua` 修复初次接管时 `initRelZ < 45` 误入热重载分支跳过房主抬升的根因（仅在本地胶囊已放大 `>= 80` 时走热重载），保留 Host-First 握手与 `initRelWasLow` 防误触发，完成同步时执行一次性上抬并清零 `Velocity.Z`；`puppet.lua` 上抬后 `ForceNetUpdate()`；`main.lua` 修复 UE4SS v4.0 `dgex` 命令解析并新增 `dgex emote [1-8]`。实测客机 `sinkCm` 由 `+110 cm` 降至 **`-2.2 cm`**、`ArmLen=400.0`。
- **v0.71（M1 P1-2 修复：关手电后光束常亮、蒙太奇结束复亮及跨端不同步 — 6/6 连续 PASS，分支 `v0.71-test`）**
  - `BP_Exterminator.cpp:L7932/L12339/L14247/L47152` 证实 `HideUnhideFlashlight` 仅隐藏静态网格而不熄灭 `USpotLightComponent* FlashlightLight`、蒙太奇结束会无条件复亮、且函数非复制。新增 `config.syncFlashlightVisual = true` 与 `skills.applyFlashlightVisual` / `enforceFlashlightDrift` / `broadcastFlashlightState`（借原生 `MC_PlayMontageAnimation` 魔数 `PlayRate=-991/-992` 可靠广播）+ `HideUnhideFlashlight` 后置钩子，主客灭杀员与客机浣熊观察者三路径全同步；6/6 实测关灯后 `lightVis=false, intensity=0.0` 且放技能不复亮。
- **v0.72（M1 P1-3 修复 + M1 首次 84/84 全绿 — 分支 `v0.72-test`）**
  - 证实 `puppet.lua:L3082` 自动踢击守卫在 16ms 帧强杀玩家主动触发的 `Anim_Exterm_AttackKick_Montage`，导致中距变空挥、贴脸被迫走 `AttackFallback` 触发二次击飞；同时 `LastAttackType` 需置有效枚举 `e_ExterminatorAttackType::e_MAX = 4`（命中 `BP_Exterminator.cpp:L12569` 跳过二次伤害）。新增 `config.preventAttackDoubleHit = true`、`S.attackWindowTicks = 65` 白名单、`CurrentlyTargetedActor = exterm` 时序修复、`[AttackDiag]` 门控遥测与 `GrabFallback` `extraRange`；Host 6/6 + Client 3/3 专项全绿，且 M1 全量 `0ms` 回归矩阵 **84/84（6/6 局）100% 全绿**。
- **v0.73（M1 连续第 2 个 84/84 全绿版本 + `120ms + 1%` 丢包补齐 — 分支 `v0.73-test`）**
  - `config.lua` 新增 `logNativeMatchEnd = true` 开关，`coopscale.lua` 在原版提前触发 `RaccoonsLostTheLevel / RaccoonsWonTheLevel` 时补打 `[MatchEnd]` 日志与 HUD 胜负提示；M1 `0ms` 84/84 连续第 2 版全绿，且升级 `WinDivert v2.2.2` 后 `clumsy` `120ms + 1%` 丢包矩阵一次 84/84 全绿（M1 168/168 完结）。
- **v0.74（M2 P1-1 修复：`[TravelGuard]` 60.7s 客机换图冻结 — 3/3 连续 PASS，分支 `v0.74-test` / `5e93806d`）**
  - 证实 `puppet.lua` 3 处 `FindFirstOf("BP_GameState_C")` 在 SeamlessTravel 后命中尚未 GC 的旧关卡 `TravelCommitted=true` 实例，导致客机冻结长达 `60.7s`。新增 `config.useWorldGameStateForTravel = true` 与 `getActiveWorldGameState()`（直读 `pc:GetWorld().GameState`），6/6 次换图恢复全部由 `60.7s` 降至 **`5.0s`**。
- **v0.75（M2 P1-2 修复：初始睡眠态灭杀员唤醒与手电同步 — 4/4 连续 PASS，分支 `v0.75-test` / `d07c7df2`）**
  - 证实 `Map_House_01B`（圣诞屋）与 `Map_Hideout_01` 开局灭杀员处于 `e_ExterminatorStates::Asleep (0)` 导致悬空横躺、Zzz/打呼残留及手电隐藏。新增 `config.wakeSleepingExtermOnTakeover = true`、`puppet.lua` `wakeUpExterminatorIfAsleep()` 与 `client.lua` 镜像唤醒，4/4 实测站姿端正、镜头回正、手电开关正常。
- **v0.76（M2 P1-3 修复：原生近战扫描防 `driverPawn` 自伤/抢位空挥 + 零度瞄准保留 — 3/3 连续 PASS & M2 13/13 全绿，分支 `v0.76-test` / `5b0f2acf`）**
  - 证实 `BP_Exterminator.cpp:L12643-12831` `HandleExterminatorDamageTrace` 的 `SphereTraceMultiForObjects([WorldStatic, Pawn])` 仅忽略 `[this]`，导致重合 `driverPawn` 恒占 `OutHits[0]`（钉耙/扫帚 `LastAttackType=1/2` 击倒自身并 `return` 吞掉敌方命中；普攻 `LastAttackType=0` 在 `driverPawn` 偏后 1cm 时提前 `return` 导致贴脸空挥），且 `netbridge.lua:L212` 丢弃正东水平 `(0°, 0°)` 瞄准。新增 `config.preventWeaponSelfHitDriver = true`，在 `setDriverGhostPhysics` 接管期将 `driverPawn.CapsuleComponent` 切为 `ECC_Vehicle(6)`（既不在近战/物品/挡墙扫描通道内，又与 `BP_Door.cpp:L2180` 挥门忽略通道一致；退出时完整恢复）并修复零度 `clientAim`。`Client@Map_Farm_02B` 连续 3/3 17/17 全绿（`HostRagdollGuard=0 / ClientRagdollExit=0`），并达成 **13/13 张常规正式地图主客双端全绿**，产出 `maps_support.md` 与 `tests\BOSS_MAPS_PROPOSAL.md`。
- **v0.77（M3 P1-1 修复：4P `1v3` 关闭 `FourPlayerOverridesActive` + 保护 `MaxLobbyPlayers` + 混合胜负去重计数 + 客机权威 `PlayerArray` 镜像 — 4/4 连续 PASS，分支 `v0.77-test` / `544f1ae5`）**
  - 证实 4 人局 `coopscale.lua` 存在 4 项 P1：`NEGATIVE_KWS` 漏了 `"maxlobby"`/`"lobby"` 误将 `BP_GameMode_C.MaxLobbyPlayers` 由 `4 -> 3`；`scaleGameStatePlayers` 未清除 `BP_GameState_C.FourPlayerOverridesActive` 并调用 `RepushCageParams()` 导致 1v3 仍残留 `DT_4Player` 加成；`checkMatchEnd` 用 `enemyEscaped + enemyCaptured >= enemyTotal` 对同时带两标记的浣熊重复计数；客机合作门镜像未优先读 `GameState.PlayerArray:GetArrayNum()`。新增 `config.fixMultiPlayerScaling = true` 彻底修复，`1v3` 连续 4/4 PASS（`FourPAct=false`, `noLobbyMut=True`, 全端合作门 `cust=3`）。
- **v0.78（M3 P1-2 修复：`Map_Hideout_01` 开局菜单误屏蔽修复 + 人类已批 Boss 图过渡保护 + 均匀单次高熵随机抽选 + M3 `1v2/1v3` 134/134 全绿 — 分支 `v0.78-test`）**
  - 证实 `puppet.lua:L2281` `isMissionMapName` 误用 `"hideout"` 子串屏蔽常规图 `Map_Hideout_01` 导致不弹开局模式菜单，且每次抽选重置低熵 `math.randomseed` 引发同秒偏倚。新增 `config.fallbackVanillaOnBossMaps = true`（仅精确匹配 `Map_Hideout_02`、`Map_Hideout_1B` 弹出通知并自动回退原版合作，方案 C2 双灭杀员延至 M6 后扩展）与 `config.uniformRandomSelection = true`（Lua 5.4 xoshiro256** 单次双参高熵播种）。`1v2`（67/67）+ `1v3`（67/67）= **12/12 场、134/134 格 100% 全绿**（`Map_Farm_01`、`Map_Office_02`、`Map_Hideout_01` × 主/客），随机抽选 32 次分布 `1v2: 10/10/12`、`1v3: 9/7/10/6`，Boss 过渡保护 4/4 PASS，`0 DMP / 0 UECrash / 0 Lua 异常`。
- **v0.79（M4-1：大厅/结算选任务联动玩法选择 + 跨局记忆 + `hints.lua` 情境微提示与 `F1` 键位卡 — 3/3 连续 PASS + 1v1 28/28 全绿，分支 `v0.79-test` / `4422c20b`）**
  - 监听 `pc.MissionSelect_UI`（`UI_WorldMapSelection_C`）与 `pc.w_RoguelikeMissions` 在选任务时直接弹出顶部不挡鼠标的玩法选择条（随时按 `0` 也可改），通过纯数据跨局 `sessionPref`（零 UObject 缓存）自动沿用下局/重试玩法（保持纯随机）；新建 `Scripts/hints.lua` 提供开局键位速查、`F1` 键位卡（带 `hud.getSeq()` 覆盖保护）与单局限次拾取/扛人/暴怒微提示。经 Codex 交叉审查修复 3 项边界漏洞与 1 项日志契约，`verify_v079_lobby_hints.ps1` 3/3 连续全绿（45/45）且主客标准回归 28/28 全绿。
- **v0.80（M4-2：沿用原版到达节奏 + 开局等待期隔离与 `previewcam.lua` 本地地图/货车预览镜头 — 3/3 连续 PASS + 开局在场图 17/17 全绿，分支 `v0.80-test` / `0aa23971`）**
  - 按人类拍板完整保留原版货车到达节奏，延迟到达图进图后提前锁定并安全隔离准灭杀员，新建 `Scripts/previewcam.lua` 生成纯本地不复制 `CameraActor` 提供地图/铁笼/货车轨道预览（空格切机位、等待期可按 `F1`、货车驶入自动追踪、下车无缝恢复移速并交接控制），通过原生 `OC_ExterminatorAlert` 单播 `[灭杀员备战]`/`[备战取消]`/`[备战接管]` 同步客机。`verify_v080_prewait.ps1` 3/3 连续全绿（`ArmLen=400.0, sinkCm=-2.2cm`），`Map_Hideout_01` 17/17 全绿。
- **v0.81（M4-3：局中掉线全链路兜底 — 灭杀员→AI + 敌方浣熊降配结算 + 等待期重抽/回退 — 3/3 连续 PASS 33/33，分支 `v0.81-test` / `19b636ca`）**
  - 修复旧版驱动者失效时 `detach(true)` 跳过物理与 AI 恢复导致灭杀员变雕像的根因；挂接 `BP_GameState_C:HandlePlayerLeftMidMission` + `PlayerArray` 轮询（`config.disconnectFallback`），实现灭杀员掉线释放 `CarriedRaccoon` 并无损恢复原生 AI + `coopscale.applyVanillaCount` 重平衡、敌方浣熊掉线实时降配合作门与复核胜负（广播 `[AI接管|N]` / `[人数变更|N]` 同步客机）、等待期掉线 3P→2P 自动重抽 / 2P→1P 回退原版合作。三实例真实 `Stop-Process -Force` 强杀 3 轮共 9 场 **33/33 连续全绿**（1.1s 检出，AI 唤醒移动 >8m 主动追捕入笼）。
- **v0.82（M4-4：修复开局在场/睡眠图原生 `Arrived=true` 自动接管 P1 + M4 5 局连续闭环 3/3 连续全绿，分支 `v0.82-test` / `64fcf5ef`）**
  - 在 5 局连续闭环测试中捕获并证实：`Map_Hideout_01` 等 `ExterminatorSpawnStatus==1/2` 睡眠图跳过 `LeavesVan` 且 `spdXY==0`，原版 `BP_GameState.cpp:L4103` 在到位后置位 `Arrived=true`。新增 `config.detectNativeExtermArrived = true`，在 `isExtermReadyAfterVanArrival` 识别原生 `Arrived=true` 自动放行接管。`tests\run_m4_loop.ps1` 连续 3 轮 × 5 局（15 场对局，覆盖大厅选玩法、重试、局中强杀掉线含 `ExtermDC->AI->下局恢复` 与 `RaccoonDC`、3 次跨图切换含 `Map_Hideout_01`）**3/3 连续全绿**，0 重启、0 人工修状态、0 崩溃、0 Lua 异常。
- **v0.83（方案 A：客机灭杀员同步至货车/沙发进场点 + 第 1 层 60Hz 丝滑度遥测与 MP4 录制上线 — 12/12 方案 A 全绿，分支 `v0.83-test`）**
  - 利用原版 `BP_Raccoon_C:Warp Raccoon to Position Int`（`NetReliable NetClient client_SetPosition`）与客机 `client_SetPosition` 钩子刷新 `SmoothSync` + `C.capSyncInitZ`（开关 `config.syncRemoteSpawnToExterm = true`），彻底解决客机接管后留在浣熊出生点的问题；新建 `tests\run_smoothness_qa.ps1` 提供 60Hz 逐帧丝滑度 CSV 分析及 UE5 原生 `Shot`→`ffmpeg` MP4 短视频录制。12/12 方案 A 全绿、11/12 60Hz 零缺陷、`0 DMP / 0 Lua 异常`。
- **v0.84（P1 修复：挂载期停用灭杀员 SmoothSync + 平滑客机走/跑/停动画 — 6/6 全绿 + 人类实机验收通过，分支 `v0.84-test` / `8719f9c0`）**
  - 实录 30fps 视频与客机日志 `[ClientAnimDiag]` 证实 `BP_Exterminator_C` 默认通过 `USmoothSync* SmoothSync` 同步位移，未禁用时每渲染帧把客机灭杀员拉回并把 `Velocity` 归零（`preVel=(0,0,0), preSpd=0.0`），导致脚步定格滑行。新增 `config.disableExtermSmoothSyncOnAttach = true`，在挂载期于房主/客机控制端/客机观战端暂停 `exterm.SmoothSync`（`enableSmoothSync(false) + Deactivate() + clearBuffer() + SetComponentTickEnabled(false)`，入笼交接/退出/掉线时完整恢复），并移除客机本机硬死区截断。`Map_Farm_01` `{0ms, 120ms+1%} × 3` 6/6 全绿（`ssTick=false`, `preSpd=494.99 == Speed`），**人类双开实测明确验收客机移动与动画完全丝滑正常**。
- **v0.85（P1 修复：接管期间灭杀员 AI 复活守卫，根除被扑脸恢复后持续左右 45° 抽搐 — 3/3 + `[ReleaseAI]` 全绿，分支 `v0.85-test` / `877cad05`）**
  - 30fps 实录视频与 `BP_Exterminator.cpp:L1673-1698` / `BP_HumanAIController.cpp` 证实被扑脸结束进入 `RecoveringFromAttach` 1.05s 后，原版蓝图无条件调用 `BrainComponent->RestartLogic()` 与 3s 转向时间轴（`Timeline` / `MoveInDirection` / `RotateToActorTimeline`）抢夺旋转。新增 `config.guardExtermAIWakeup = true` 与逐帧零反射守卫 `guardExtermAIWakeup()`（位于 `jailHandoffTicks > 0` 放行之后），一经发现 `BrainComponent:IsRunning()`、任意时间轴播放或旋转标志变脏当帧立即重停并打 `[AIGuard]` 日志。真原版扑脸 `SetExterminatorAttackAttached_Int` 3/3（主×2+客×1）全绿（`maxYawDelta=0.00°, brainTrue=0, tlTrue=0`）且退出后原生 AI 正常恢复（`brain=true`），人类 `v0.85` 实机试玩中 `[AIGuard]` 实测 7 次精准拦截零抽搐。
- **v0.86（P1/UX 修复：大厅选完地图后保留玩法选择条 + 双开房主 UI 鼠标模式数字键放行 — 3/3 + E2E 全绿，分支 `v0.86-test` / `66ba949b`）**
  - 证实旧版 `tickLobbyModeWatcher` 在 `MissionSelect_UI` 关闭时立即清空 `S.menuState = nil`，且 `dualtest.lua` Layer 2 在房主开板（`bShowMouseCursor=true`、Slate 消费按键）时丢弃 `0/1-8`。新增 `config.keepLobbyModePromptAfterMapSelect = true`，挂接 `BP_PlayerController_C:Server_SetMissionInLobby`，关板且 `sessionPref.mode == nil` 时保持 `S.menuState = "mode"` 持续提示按 `1/2/3` 直到选定，并在 `dualtest.lua` 放行房主 UI 鼠标模式菜单键。`verify_v086_lobby_mode.ps1` 3/3 轮 + 切图 `Map_Farm_01` `[ModeCarry]` 端到端全绿，`0 LuaErr / 0 DMP`。
- **v0.87（P1/UX 修复：开局等待期清理并抑制“钻入地洞”交互弹窗 + 预览跳过地下待命货车 — 3/3 全绿，分支 `v0.87-test`）**
  - 证实玩家开局出生在 `BP_RaccoonBurrow_C_0` 上/旁，`IsToollessInteractible_Int`（`PopupContext=0x15`）先于等待期生成 `w_ContextPopup` 与 3D `InteractPrompt.Widget`；旧版客机等待期未锁 `DisableInteractionTrace` 且双端均未调用 `ClearPopupContexts_Int()` / `ToggleBurrowControls_Int(false)`。新增 `preMatchWait.clearBurrowPrompt = true` 与 `skipUndergroundVanStart = true`，在 `puppet.lua` 与 `client.lua` 新增 `clearLocalPreWaitPrompts` 及逐字段独立 `pcall` 的 `hasVisiblePreWaitPrompt`（防带空格属性 `W Context Popup Hint` 短路 `w_BurrowControls`），进入等待、周期巡检与本地接管时清弹窗/禁射线/隐 3D 提示，退出等待完整恢复；`previewcam.lua` 过滤 `Z <= -2000` 地下待命货车。`verify_v087_prewait_burrow.ps1` 主客 3/3 轮（含局中重注入自愈与货车到达接管/解除）全绿并肉眼核验截图，`0 LuaErr / 0 DMP`。

---

## 4. 核心技术方案与已确认的游戏蓝图事实

1. **移动与附身同步（`attach` 模式）**：
   - 隐藏驱动者浣熊（`driverPawn`）作为移动载体，`BP_Exterminator_C` 通过 `K2_AttachToActor(driverPawn)` 跟随移动，关闭灭杀员自身 `CMC Tick` 与 `GravityScale = 0`。
   - 灭杀员根组件开启 `SetUsingAbsoluteRotation(true)` 仅同步水平 `Yaw`；速度经静止死区（35/70）+ 低通平滑（`a=0.35`）+ 6 帧下落迟滞后写入 `ecmc.Velocity` / `Acceleration` / `LastUpdateVelocity`，客机端同时直写 `AnimBP_Human_C.Speed` 与 `IsInAir?` 并关闭本地 `SetReplicateMovement(false)`（`AttachmentReplication` 仍独立同步）。
2. **Host-First 胶囊体同步（v0.63 核心机制）**：
   - 房主接管远程客机时保持客机原 `(16, 24)` 胶囊体、`exterm.RelZ = 116`。
   - 客机 `enterClientMode` 记录 `capSyncInitZ`，先发 `clientReady(99)` 并不急着本地改尺寸。
   - 房主收到 `clientReady` 后先 `UnCrouch(false)` → 放大为 `(38.0, 134.4)` → 抬高 `driverPawn.Z` `+addedH + 14cm` → 把 `exterm.RelZ` 降至 `5.6`。
   - 房主通过 `AttachmentReplication`（`RelZ: 116 → 5.6`）和 `ClientAdjustPosition`（把客机抬至地面上方）通知客机；客机检测到 `RelZ < 45` 或 `Z - capSyncInitZ > 80`（超时 1.2s 兜底）后再执行本地 `UnCrouch` + `SetCapsuleSize(..., true)`，若尚未被服务器抬高则补抬 `+addH + 14cm`，并在 1.5s 后打印 `[ClientCapDiag]`。
3. **室内相机拉远、防穿墙与无抖动（v0.67–v0.68）**：
   - 通过原生属性 `driverPawn.CameraDistance = 400.0`、`CameraOffset = (0,0,60)` 驱动 `BP_Raccoon::LerpCamera`（并在 16ms 守卫中兜底校准漂移超过 `10cm` 的 `SpringArm.TargetArmLength`），绝不后移子组件 `Camera.RelativeLocation.X`（会绕过弹簧臂碰撞导致室内透墙/卡房顶）。
   - 调整 `SpringArm.TargetOffset.Z` 使枢轴维持在灭杀员肩部（`~200cm`），强制 `bDoCollisionTest = true`、`ProbeSize >= 20.0`，动态读取 `arm.ProbeChannel`（实测为 `16`）并将灭杀员全部 11 个碰撞组件（`CapsuleComponent`、`Mesh`、`HeadHitZone`、`Broom`、`Flashlight`、`HeadgearMesh`、`PickedUpItemRightHand`、`PickedUpItemRightHandGlow`、`BeltItemMesh`、`ChestItemMesh`、`vol_Interaction`）对该通道设为 `Ignore` 且每 25 帧与 `clientReady` 后持续维护。
4. **已通过实机日志与反编译确认的游戏 UFunction / UProperty**：
   - `BP_PlayerState_C` 胜负/状态/延迟字段：`HasBeenCaptured?`、`Escaped?`、`BonusMaxStamina`、`OnRep_BonusMaxStamina()`、`RecentlyCaptured`、`GetPingInMilliseconds()` / `CompressedPing`。
   - `BP_GameState_C` 胜负与换图入口：`RaccoonsWinThisLevel` / `RaccoonsLoseThisLevel`、`PlayerArray`、`NumOfPlayers`、`MC_ShowTravelLoading`（NetMulticast，SeamlessTravel 前 `1.8s` 双端同步触发）、`TravelPending` / `TravelCommitted`。
   - `BP_Raccoon_C` 接口：`Server_ClearWornHat()`、`HandleClearWornHat()`、`TogglePassiveHatPerk("")`（参数为 `FString`）、`HatMesh`、`CameraDistance`、`CameraOffset`、`ExitKnockedOutState_Int()` / `HandleEndRagdoll()`。
   - `BP_Exterminator_C` 及 AIController 接口：`Server_AttemptToAttackRaccoon`、`EndChaseGrabInterCooldown()`、`EndChaseGrabLockout()`、`ForceClearHeldItem_Int()`（原生零参清空 `ItemHeldRightHand` 并标脏复制）、`HideUnhideFlashlight(bool)`（非复制，须本地调）、`AI_DropAllAttackAttachedRaccoons_Int(bool Stun, float StunLength)`、`Attack_SpinGetOffMe(bool Force)`；`ItemHeldRightHand` 为 `StructProperty`（严禁直写）。
   - `netbridge.lua` v0.69 协议：复用 `ServerSetSpectatorLocation` 的 `Rotator` 参数（`Pitch/Yaw` = 客机 `ControlRotation`，`Roll` = `version * 100`；旧版 `Roll = 0` 自动兼容）。
   - 地图门类：双人门 `BP_OneWayDoor_BarnDoor_C`（父类 `BP_BarnDoors_C`）、普通可踹门 `BP_FarmhouseDoor_C` / `BP_Door_C` 及全 15 图摆动门（`InteractWithDoor_Int(nil, true)`）。

---

## 5. 踩坑记录与硬性红线（接手必读）

- **严禁修改 `DGLocalControls`（`DGControls`）**：与本项目彻底隔离。
- **严禁在任何输出、日志或文档中泄露 `gitee_config.json` 私人 `token`**：调用 Gitee API 时仓库路径须使用小写 `jqpl/dg-exterminator-play`。
- **严禁使用 `LoopAsync` 做主循环**：UE4SS 4.0 + Lua 5.4 在跨线程 `LoopAsync` + `ExecuteInGameThread` 下会触发 `UE4SS.dll` Lua GC 崩溃；必须坚持 `LoopInGameThreadWithDelay` + `ExecuteInGameThreadWithDelay`。
- **严禁调用 `FindAllOf("Actor")`、`IsHoldingThrowableItem_Int`、`SpawnThrowItem`**：存在崩溃或异常刷物风险；禁止向 UFunction 传入 `StructProperty`/`ArrayProperty` 输出参数；禁止直写 `ItemHeldRightHand`（清空右手必须调用原生 `ForceClearHeldItem_Int()`）。
- **严禁给 `driverPawn.CapsuleComponent` 设置通道 5（`ECC_PhysicsBody`）为 `Block`**：`exterm.Mesh` 自身 ObjectType 就是通道 5，且客机端物理道具与服务器存在延迟差，阻挡通道 5 会触发 Chaos 穿模弹射飞天与 `ClientAdjustPosition` 回弹；`driverPawn` 仅阻挡 `0 (WorldStatic)` 和 `1 (WorldDynamic)`。
- **禁用 `driverPawn.Mesh` 碰撞前必须先退出布娃娃并关闭模拟物理**：若接管时玩家处于布娃娃状态（`Ragdolled == true` / `IsSimulatingPhysics() == true`），必须先调 `forceExitDriverRagdoll` / `forceExitLocalRagdoll` 关闭 `SetSimulatePhysics(false)`，否则 `Pelvis` 飞天并由 `Server_RagdollPelvis` 将角色连同灭杀员瞬移至数百米高空。
- **严禁在挂载期 16ms 循环内调用 `ecmc:SetMovementMode(...)`**：UE5 底层会重新激活 `SimulatedProxy` 的 CMC Tick，导致每帧把 `Velocity` 归零、动画在 `350 <-> 0` 间抽搐；只能直接写 `ecmc.MovementMode = ...` 并保持 `SetComponentTickEnabled(false)` 与 `NetworkSmoothingMode = 0`。
- **严禁在 16ms/400ms 胶囊体守卫里循环调用 `K2_SetActorLocation` 上抬 Z，严禁在服务器端改写远程客机 `driverPawn` 的旋转，也严禁写入 AI Controller 的 `TargetActor`**：前两者会与 `BP_Raccoon::Timeline_8` / 客户端移动预测打架导致客机抽搐和第三人称转圈；后者会解锁 `BP_Exterminator::ForwardTrace` 50ms 定时器导致持物靠近浣熊 0.15s 内自动扔出（仅将 `exterm.CurrentlyTargetedActor = exterm` 设为非浣熊哨兵以维持捕鼠夹/地雷触发，同时保持 `ctrl.TargetActor = nil`）。
- **严禁在 `_G.DGEX_MAP_LOADING`（换图 / SeamlessTravel / Retry Mission）期间访问 UObject、执行 `FindAllOf` 或重建键位映射**：Retry Mission 走 SeamlessTravel 不会触发 `LoadMap Pre/Post`，必须由 `MC_ShowTravelLoading` + `TravelPending` 提前 `1.8s` 干净 `detach(false)` 并冻结全部循环/热键/Hook 回调；`inputblock.reset()` 卸载期绝不调用 `AddActionMapping(..., true)` 或 `RequestRebuildControlMappings`。
- **严禁在客机比房主更早放大胶囊体**：会触发 UE5 `ClientAdjustPosition` 把大胶囊体按回 `Z_ground + 24` 导致腿埋地底 110cm 且所有近战攻击被 `IsDamageHitBlockedByWorld` 挡掉；必须维持 Host-First 握手，且 `UnCrouch(false)` 必须在 `SetCapsuleSize` 之前调用；房主 `clientReady` 放大后须同帧重挂以刷新 `AttachmentReplication.LocationOffset`。
- **严禁使用宽泛子串扫描改写 Actor 属性**：例如 `"hat"` 会误匹配 `RecentlyAttachAttacked`（`attac`+`hat`+`tacked`），`"currentcount"` 会误匹配 `BP_CoffeeMaker_C.CurrentCount`；必须使用精确属性/函数名或严格白名单。
- **严禁后移 `CameraComponent.RelativeLocation.X` 绕过弹簧臂碰撞**：会导致室内卡房顶/穿墙透视；必须通过原生 `CameraDistance` + `bDoCollisionTest = true` 控距。
- **严禁对 `driverPawn.Mesh` 调用 `SetVisibility(..., true)` / `SetHiddenInGame(..., true)`（`bPropagateToChildren = true`）**：会连带显形 `Arrow1`、`ClimbVector`、`ItemThrowVector` 等内部隐藏子组件，必须传 `false`。
- **严禁对 `BP_PhysicsItem_C`、`BP_InteractionPrompt_C` 做周期反射扫描**：单次耗时可达 1.2s 导致严重掉帧。
- **远程玩家视角不能读服务器侧 `GetControlRotation()`**：该属性不从客机复制到服务器，现已通过 `v0.69` `netbridge` `Rotator` 上送（旧客机自动回退 `GetBaseAimRotation()` 或 Actor Yaw）。
- **严禁在换图恢复守卫里调用 `FindFirstOf("BP_GameState_C")`**：SeamlessTravel 后旧关卡已标记 `TravelCommitted=true` 的 `BP_GameState_C` 会在 `GUObjectArray` 中排在新实例之前并存活至 60s GC 周期，必须通过 `util.findLocalPC():GetWorld().GameState` 获取当前活跃世界实例（`v0.74`）。
- **UE4SS 蓝图脚本钩子（`Registered script hook (id, id)`）不保证执行 Pre-hook 返回的后置闭包，且回调可能落在蓝图主体之后**：切勿依赖蓝图脚本 Hook 在单次函数调用前后临时切换物理碰撞；对隐藏幽灵 `driverPawn.CapsuleComponent` 直接在 `setDriverGhostPhysics` 接管期设为 `ECC_Vehicle (6)` 并在 `detach` 恢复原值（`v0.76`），零钩子开销且彻底防自伤与吞命中。
- **注意 Lua 词法作用域顺序**：`puppet.lua` 超过 4200 行，`local function` 必须在调用点之前声明或前置声明。
- **环境说明**：本机无 `git` / `luac` / `python`，使用 **Windows PowerShell 5.1**（不支持 `&&` / `||`，须用 `;`，执行脚本加 `-ExecutionPolicy Bypass`）；每次改动必跑 `deploy.ps1` 校验同步，测试分支用 `tests\push_test_branch.ps1` 推送至 `v<ver>-test`（**严禁**推送或修改 `master` 与 `latest.json`）；**已实现同机双开联机测试**（保持本机 Steam 登录，通过 `launch_dual_test.ps1` 启动零拷贝镜像 `F:\DumpsterGangTools\DualTest\{Host,Client}`，走游戏原生 NetDriverEOS `?bIsLanMatch=1?listen` + `127.0.0.1:7777` 直连，具备前台焦点防串键与 `HighResShot` 自动截图）；**延迟/丢包模拟已打通并集成**：`F:\DumpsterGangTools\clumsy\`（已升级至官方签名 `WinDivert v2.2.2` 修复 `code:31`），`tests\run_matrix.ps1 -NetProfile 120ms` 自动以严格过滤 `outbound and loopback and (udp.DstPort == 7777 or udp.SrcPort == 7777)` 启停（`--lag-time 60 --drop-chance 1.0` 双向，实测游戏内平均 Ping `148–166ms`，非 7777 端口 `0.1ms` 零影响）。

---

## 6. 当前未解决问题 / 已知坑点与下一步任务（Next Steps）

### 当前状态（`v1.00` 正式里程碑已封板并严格存档上线，好友双击 `一键安装更新灭杀员Mod.bat` 即可秒更）
1. **已正式封板归档（`v1.00` on Gitee `master` + `release/v1.00` + Tag `v1.00` + Release `v1.00` + 本地 `GoldMaster` 冷备）**：基于实测全绿的 `v0.91` 严格零逻辑冻结升版为 `v1.00`（`proto=100`）；同步更新 `installer_template.bat`（`-ge 17` 脚本完整性校验与 `0`/`空格`/`F1` 按键提示）、撰写 `RELEASE_NOTES_v1.00.md`，关闭旧 PR #2，并归拢历史 `v0.53–v0.91` 旧包至 `Archives\legacy_zips\`。
2. **发布后热修 `v0.88`（方案 A：单向门严格遵循原版规则）— 3/3 + 3 场景全绿 PASS**：
   - `config.respectOneWayDoorBreach = true`（`Scripts/skills.lua`）；封锁侧不可突破单向门播放 `LockedShake()` + 向本机/客机灭杀员提示“单向门无法从这一侧踹开”（不再跌落 `TriggerDoor` 破坏门状态），可解锁侧按 H 干净解锁并开门，原版允许突破的单向门走 `InteractWithDoor_Int` 正常破除。
   - 证据：`tests\evidence\v0.88\v088_oneway_door_20261209_210853\REPORT.txt`；测试分支 `v0.88-test`（`108003aa`）。
3. **发布后热修 `v0.89`（灭杀员 3D 警报标点文案改写）— 16/16 全绿 PASS**：
   - `config.alerts.rewritePingLabels = true` + `config.alerts.pingLabels`（`Scripts/alerts.lua`）；事件驱动改写 `WBP_SPS_Icon_C.Text`（`监控警报 / 入侵警报 / 有人撬笼 / 动物示警 / 可疑动静`），取代原版浣熊视角“灭杀员 / 好友在监狱”；距离控件 `TextBlock_11` 与普通浣熊视角完全不受影响。
   - 证据：`tests\evidence\v0.89\v089_ping_labels_20261209_211731\REPORT.txt`、`round1_host_sound_noise_hud.png`；测试分支 `v0.89-test`（`7611207b`）。
4. **发布后热修 `v0.90`（客机灭杀员投掷被眩晕打断后按 Q 永久无法拾取 & 销毁态道具过滤，已上线 `master`）— 2 遍 × 3 轮全绿 PASS**：
   - `config.fixHeldItemDesync = true`（`Scripts/client.lua` + `Scripts/skills.lua` + `Scripts/puppet.lua`）；禁用客机 `0.22s` 预测清空手部网格（防投掷被扑脸/眩晕打断后主客状态永久失步且 `OnRep_ItemHeldRightHand` 不再重发）、始终维持 `PickedUpItemRightHand` 可见标志、补齐 `1300ms` 投掷打断回同步与残留 `Throwing=true` 清理、`PickUpItem_Int(item, true)` 同步拾取验真，并过滤 `IsActorBeingDestroyed()` / 失根 / 隐藏 / `CoOpCarry` / `NeverPickUp` 道具（解决 60s GC 前僵尸道具重复被选中问题）。
   - 证据：`tests\evidence\v0.90\v090_client_pickup_20261209_222700\REPORT.txt`、`tests\evidence\v0.90\v090_client_pickup_20261209_223108\REPORT.txt`、`round1_client_holding_visible.png`、`round3_host_holding_visible.png`；测试分支 `v0.90-test`（`b8c621ad`）。
5. **已知延后/可选小项**：
   - `Scripts/skills.lua` 踢击命中时误调 `server_SpawnHitFX()` / `MC_SpawnHitFX()` 冒金星（人类明确决定暂不修，直接上 RC）；
   - M5 平衡 CSV 与数值微调（待人类与好友真实开黑反馈后再按需定向调整 `config.lua`）；
   - Boss 图双灭杀员方案 C2（延至 M6 正式发布后扩展）。
6. **可见双开与 30fps 实录工具经验**：`run_command` 位于隔离桌面 `WinSta0\exebox-*` 且退出即杀子进程；如需在用户真实桌面可见启动双开或录屏，须通过 `cua-driver:launch_app` 调 `powershell.exe -NoProfile -ExecutionPolicy Bypass -File ...\launch_dual_test.ps1 -NoVerify` 或 `F:\Program Files\EVCapture\ffmpeg.exe -nostdin -f gdigrab ... -movflags +faststart`。
7. **协作分工纪律（用户明确要求）**：Antigravity 负责构思、架构、审查、部署与自动化实测；`Scripts\*.lua` 业务代码修改统一通过 `tests\codex_worker.ps1` 派单给 Codex CLI 执行，若 Codex 派单失败须立即停下汇报人类，不得私自接管写业务代码。

### 已通过验证的核心能力清单（M1~M4 全绿）
- 大厅/结算选任务联动玩法选择（`UI_WorldMapSelection_C` 不挡鼠标）+ 跨局会话记忆（保持纯随机）+ 开局 3 模式菜单（含 `Map_Hideout_01`）+ Boss 图过渡保护（`Map_Hideout_02` / `Map_Hideout_1B` 自动回退原版合作）
- 沿用原版到达节奏的开局等待期预览（`previewcam.lua` 纯本地 `CameraActor` + 空格切机位 + `F1` 键位卡 + 货车驶入自动追踪 + 下车无缝接管）+ 开局在场睡眠图 `Arrived=true` 自动唤醒接管
- 局中掉线全链路兜底（灭杀员掉线 1.1s 内无损交还原生 AI 且 AI 主动追捕入笼、敌方浣熊掉线实时降配合作门并正常结算、等待期掉线自动重抽或回退原版合作）+ 连续 5 局无重启跨图/重试/掉线状态完全干净
- `ForcePlayers` 任务表与 `1v1/1v2/1v3` 合作大门缩放、1v3 关闭 `FourPlayerOverridesActive` 且保留 `MaxLobbyPlayers=4`、Host-First 客机胶囊体（`sinkCm=-2.1~-2.2cm`）与 `ArmLen=400.0` 防穿墙室内相机、手电跨端同步、全武器零自伤
- 多人同时扑脸 + 暴怒全员甩飞、多浣熊入笼与解救、混合胜负去重统计、并发多源空间警报与单播隔离、多人视角信息遮蔽、`hints.lua` 键位卡与克制情境微提示

### 下一阶段具体任务（M5 平衡数据，待人类验收 M4 后启动）
1. 在 Mod 中新增可选配置开关控制的对局遥测记录（每局一行写入 CSV：地图、人数、阵营/房主或客机、灭杀员进场用时、抓捕/救援/挣脱次数、对局时长、胜方）；
2. 结合自动化批量对局与/或人类实际联机对局积累平衡数据样本；
3. 输出带原版对照值（移速、冷却、反守门、自救次数等）的平衡报告与调参建议，由人类拍板采纳哪些 P2 调整后再回归验证；
4. （M6）整理好友发布包、更新说明与 `v<版本>-rc` 候选分支，交人类与好友实机联机后决定是否合并 `master`；（M6 之后扩展）Boss 方案 C2。

---

## 7. 日常开发、双开回归与测试分支命令

修改 `DGExterminatorPlay\Scripts\*.lua` 并递增 `config.lua` 中的 `version` 后，在 PowerShell 5.1 中执行：

```powershell
# 1) 本地静态校验 + 同步游戏目录 + SHA-256 校验（快测加 -NoZip）
powershell -ExecutionPolicy Bypass -File 'C:\Users\Administrator\Documents\deepseek-harness\default-workspace\DGExterminatorPlay\deploy.ps1' -NoZip

# 2) 全自动双开矩阵回归（支持 -NetProfile 0ms|120ms 及 -Mode Full|MapAudit -MapPreset M1|M2New10|M2Regular13）
powershell -ExecutionPolicy Bypass -File 'C:\Users\Administrator\Documents\deepseek-harness\default-workspace\DGExterminatorPlay\tests\run_matrix.ps1' -Mode Full -MapPreset M1 -Roles 'Host,Client' -NetProfile 120ms -RunLabel 'm1_120ms'

# 2b) M2 逐图体检批量跑通（剩余 10 张常规图，自动采集门类/合作门缩放/笼与地洞/室内相机/楼层警报）
powershell -ExecutionPolicy Bypass -File 'C:\Users\Administrator\Documents\deepseek-harness\default-workspace\DGExterminatorPlay\tests\run_matrix.ps1' -Mode MapAudit -MapPreset M2New10 -Roles 'Host,Client' -NetProfile 0ms -RunLabel 'm2_audit'

# 3) 推送测试分支到 Gitee（严禁直接推 master 或改 latest.json）
powershell -ExecutionPolicy Bypass -File 'C:\Users\Administrator\Documents\deepseek-harness\default-workspace\DGExterminatorPlay\tests\push_test_branch.ps1' -Branch 'v0.73-test' -Message '变更说明'

# 4) 仅在人类明确批准正式发布后，才执行 publish_gitee.ps1 推 master 与 latest.json
powershell -ExecutionPolicy Bypass -File 'C:\Users\Administrator\Documents\deepseek-harness\default-workspace\DGExterminatorPlay\publish_gitee.ps1' -Changelog '变更说明'
```

- `deploy.ps1` 常用可选参数：
  - `-NoZip`：仅校验并同步到本机游戏目录（不重新打 zip，适合快速迭代）。
  - `-ScriptsOnly`：校验、同步并只打轻量 `DGExterminatorPlay_ScriptsUpdate_vX.XX.zip`。
- **正式发布后好友验证方式**：双击 `一键安装更新灭杀员Mod.bat` 从 Gitee `master` 自动拉取最新版，进主菜单后查看 `Win64\ue4ss\UE4SS.log` 确认版本号一致（严禁向 zip 打入 `crash_*.dmp`、`UE4SS.log` 或 `DGLocalControls`，`deploy.ps1` 已自动排除）。
