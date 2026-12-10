# DGExterminatorPlay — 当前状态交接文档（Handoff）

> **维护规则**：本文档只记录**当前状态、架构、引擎事实、红线与命令**，不堆叠版本流水账（历史记录见 `tests/ITERATION_LOG.md` 及 `tests/archive/ITERATION_LOG_v069_v133.md`）。  
> **最后更新**：2026-12-10  
> **正式发布基线（`master`）**：`v1.3.5`（`protocolVersion=111`，`latest.json` 与 `dist/scripts_latest.zip` 已按人类确认上线供好友联机试玩；历史 `v1.00` 保留于 `release/v1.00` 与本地 `GoldMaster` 冷备）  
> **当前研发主干（`dev`）**：`v1.3.6`（Tag `v1.3.6-beta`，`protocolVersion=112`，28 个 Lua 脚本；PC1 本机 Steam 目录保持 `v1.3.5` 未触碰，待人类确认发布）

---

## 1. 项目概览与关键路径

- **目标游戏**：*Dumpster Gang*（`RaccoonGame-Win64-Shipping.exe`，UE 5.8 Shipping，Steam AppID `2870790`）
- **注入框架**：UE4SS v4.0.0（Lua 5.4，UTF-8 无 BOM）
- **核心玩法**：1vN 非对称对抗（2–4 人；房主或客机接管 `BP_Exterminator_C` / `BP_Exterminator_Joe_C`，其余玩家扮演浣熊完成任务并撤离；常规 13 图全支持 + `Map_Hideout_02` 单 Boss + `Map_Hideout_1B` 双 Boss 接力）
- **严格隔离**：`DGLocalControls`（`DGControls`）与本项目完全独立，**严禁修改**。

### 关键路径
- **工作区**：`C:\Users\Administrator\Documents\deepseek-harness\default-workspace\DGExterminatorPlay\`
- **PC1 Steam 游戏目录**：`F:\Program Files (x86)\Steam\steamapps\common\Dumpster Gang\RaccoonGame\Binaries\Win64\ue4ss\Mods\DGExterminatorPlay\`
- **隔离双开/四开镜像**：`F:\DumpsterGangTools\DualTest\{Host,Client,Client2,Client3}`（独立 `UserData` 与 `UE4SS.log`，隐藏桌面启动不抢前台）
- **弱网模拟**：`F:\DumpsterGangTools\clumsy\`（WinDivert v2.2.2，过滤严格限定 `outbound and loopback and (udp.DstPort == 7777 or udp.SrcPort == 7777)`）
- **FModel 蓝图导出**：`F:\DumpsterGangTools\FModel\Output\Exports\RaccoonGame\Content\`
- **CXXHeaderDump**：`C:\Users\Administrator\Documents\deepseek-harness\default-workspace\GameDump\CXXHeaderDump\`
- **本地冷备母盘**：`C:\Users\Administrator\Documents\deepseek-harness\default-workspace\Archives\DGExterminatorPlay_v1.00_GoldMaster\`
- **Gitee 仓库**：`jqpl/dg-exterminator-play`（必须小写；4 个主分支：`master` 正式版、`dev` 研发主干、`qa-reports` PC2 3090 验收单、`release/v1.00` 归档）
- **Shell 与工具链**：Windows PowerShell 5.1（禁用 `&&`/`||`，用 `;` 与 `$LASTEXITCODE`，脚本加 `-NoProfile -ExecutionPolicy Bypass`）；本机已安装 Git CLI（`C:\Program Files\Git\cmd\git.exe`），无 `luac`/`python`。

---

## 2. 架构与模块清单（28 个 Lua 脚本）

| 脚本 | 行数 | 职责 |
| --- | ---: | --- |
| `main.lua` | 444 | 入口、`LoopInGameThreadWithDelay` 16ms 主循环、LoadMap 钩子、热键与左键 `V` 轮盘拦截（客机忽略 `U` 防误解左键屏蔽）、`dgex` 控制台命令 |
| `config.lua` | 443 | 全局分层配置（当前 `version="1.3.6"`, `protocolVersion=112`；上段玩法与弹道开关，下段内部稳定/网络/镜头居中开关） |
| `puppet.lua` | 5013 | 房主权威核心：接管/释放、Host-First 胶囊体握手（`proto>=112` 补发可靠上抬 Warp）、动态移速、AI 复活守卫、RPC 分发、Boss 接力、相机与入笼托管 |
| `client.lua` | 3047 | 客机伴随模式：胶囊握手期锁速与 `hostLiftWarp` 即刻对齐、`OC_ExterminatorAlert` 信号同步、平滑动画驱动、`SmoothSync` 挂载暂停、本地技能预测与左键屏蔽自动补锁 |
| `skills.lua` | 2905 | 灭杀员技能：攻击/抓捕/瞬时入笼、二连踢与原生 `OC_LaunchCharacter_Int` 踢飞/单向门踹门、拾取与 `3920 cm/s²` 重力精确弹道投掷（前置 95cm 出球+防自撞）、手电跨端同步 + 关灯静步、暴怒挣脱、8 动作 |
| `coopscale.lua` | 1273 | 人数缩放（`N -> N-1`）、`ForcePlayersN` 任务表重载、合作门缩放、掉线原版回退、独立 `PlayerState` 胜负结算 |
| `alerts.lua` | 1233 | 三级空间警报（红/橙/白）与青色追踪余波：独立 `UI_DamageIndicator_C` 方向弧、3D 标点文案改写、耳机 `NOSOUND` 静默、监控/红外/警犬防假警报、门与火警联动 |
| `previewcam.lua` | 1020 | 等待期本地预览相机（1 巡礼/暂停、2 铁笼、3 地洞、4 落客点、空格切镜、警报倒计时 HUD、货车驶入自动追焦） |
| `lobbyflow.lua` | 715 | 大厅/结算任务面板玩法联动、跨局纯数据 `sessionPref` 记忆、大厅 `0` 菜单（含 `4/5` 免存档直通单/双 Boss 图）、旧 `X+1~8` 动作菜单 |
| `exterm_body.lua` | 661 | 主客共用底层：胶囊体/幽灵物理/镜头居中锁与延迟清零/SmoothSync/布娃娃退出/睡眠唤醒/弹窗清理/隐藏驱动者动画冻结 |
| `stealth.lua` | 429 | 灭杀员本机信息遮蔽：隐藏敌方名字/描边/队友标点、隐藏任务数字、抑制 `UI_LastPlayerLeft_C`（“你是仅存的”） |
| `dualtest.lua` | 425 | 同机多开联机自动建房/直连（EOS LAN `?bIsLanMatch=1?listen` + `127.0.0.1:7777`）与前台焦点防串键 |
| `anticamp.lua` | 416 | 反守门惩罚（5s 警告 / 8s 减速禁抓 / 12s 暴露；入笼交接暂停）与可选突围读条（默认关闭） |
| `tactical.lua` | 416 | 局内主动技能：按 `C`（原 `V`）现场布设原生 `BP_Mousetrap_C`，含 18s 冷却、4m 笼洞禁区、1.6m 防叠夹、满额 FIFO 回收 |
| `huntfeel.lua` | 360 | 狩猎感官：开灯 `LineOfSightTo` 光锥侦测与原生语音/`!`/`?` 粒子、关灯听觉增益与语音静默、奔跑/声源 8s 青色余波 |
| `previewpresets.lua` | 344 | 全 13 常规图 + `Map_Hideout_1B` 逐帧校准电影运镜剧本与警报追焦配置 |
| `bossfight.lua` | 334 | Boss 图 1vN 适配：`Map_Hideout_02` 单 Boss John 与 `Map_Hideout_1B` John→Joe 顺序接力、按人数缩放 HP、防自拾炸药、战败冻结 |
| `emotewheel.lua` | 309 | 原生 `V` 表情轮盘适配：将 `UMG_TestInventoryMenu_C` 改写为 8 槽中文灭杀员动作，隐藏浣熊图标，左键确认/死区取消 |
| `netbridge.lua` | 292 | 客机→房主 RPC 桥：复用 `ServerSetSpectatorLocation`（`MAGIC_X=91827` + 技能码 + 序号去重 + `Pitch/Yaw` 镜头瞄准 + `Roll` 协议号） |
| `inputblock.lua` | 291 | 接管期屏蔽本机浣熊左键映射（`Legacy` + `EnhancedInput`），退出与硬换图自动修复 |
| `hud.lua` | 267 | Shipping 屏幕文字提示（借用 `UI_TutorialTextLine_C` / `UI_TaskFeedReadout_C`），带时长与覆盖序号保护 |
| `telemetry.lua` | 264 | M5 对局遥测：每局结算追加 19 列 CSV（`dgex_match_telemetry.csv`）并向房主输出简明战报 HUD、`dgex stats` |
| `dcfallback.lua` | 246 | 局中掉线与等待期重抽：灭杀员掉线交还 AI、浣熊掉线重算人数与胜负、等待期自动重抽或回退合作 |
| `balance.lua` | 199 | 多人局动态平衡（1v1 恒 `1.00x`；1v2/1v3 调整移速/冷却/4 夹上限/反守门；剩 1 自由浣熊收敛 75% 回 1v1），`dgex balance` |
| `travelguard.lua` | 199 | SeamlessTravel / Retry Mission 冻结守卫：`MC_ShowTravelLoading` 提前 1.8s 清理 UI/detach/冻结，读活跃 `World.GameState` 恢复 |
| `compatcheck.lua` | 151 | 游戏更新防崩自检：核验 19 项关键蓝图类/函数契约，缺失关键契约时自动降级原版合作并告警 |
| `hints.lua` | 129 | 开局简明键位卡、`F1` 键位表显隐（含 `C` 布夹、`V` 轮盘）、单局限次情境微提示 |
| `util.lua` | 94 | 日志（`[DGExtermPlay]`）、`runQuietNotify` 静默包装、`findLocalPC`、短名工具 |

**结构债务提示**：`puppet.lua`（4,957 行）、`client.lua`（2,984 行）与 `skills.lua`（2,802 行）体量偏大，已排入 `AUTOPILOT_BACKLOG.md` 债务轮逐步拆分。

---

## 3. 当前状态、协议审计与待人类拍板项

- **人类试玩状态**：当前 `master` 为 `v1.3.5`（`proto=111`），`dev` 已更新至 `v1.3.6`（`v1.3.6-beta`, `proto=112`，修复 Match 3 真机 3 项 P1）；人工闸门保持开启，待人类确认是否向好友推送 `v1.3.6` 并在 `AUTOPILOT_BACKLOG.md` 标记「已试玩」。
- **跨版本协议兼容审计结论（`v1.2.2` / `v1.3.1` → `v1.3.6`）**：
  - `v1.3.4` 已将 `protocolVersion` 升至 `111` 与旧 `proto=110` 隔离；`v1.3.6` 扩展了 `clientReady -> hostLiftWarp` 握手契约，按红线递增至 **`112`**，且房主严格仅对 `remoteProto >= 112` 补发上抬 Warp，向下兼容 `proto=111`。
- **待人类拍板项**：
  1. `config.skills.kickStunSec`：当前默认 `0.0`（`H` 踢仅做原生 `850 cm/s` 联机击飞），是否改为 `0.8–1.2s` 短暂击晕？
  2. 现有 `v1.2.x–v1.3.4` 玩法开关（`huntFeel`、`tactical`、`bossMaps.hideout02/hideout1B`、`multiBalance`、`lobbyBossShortcut`）目前均为 `true` 以便联机实测；如需将某项改回默认关闭，告知即可。**今后新增实验性功能一律默认 `false`**。
  3. 后续多人平衡数值调参（`T09b` / M5）：保留已完成的 `v1.3.3` 基线不回退，后续调参冻结至积累足够真人联机 CSV 遥测后再开展。

---

## 4. 已证实的 UE5 / UE4SS 核心技术事实

1. **附身同步（`attach`）与 `SmoothSync`**：隐藏 `driverPawn` 驱动移动，`exterm` 通过 `K2_AttachToActor` 附着；挂载期必须停用 `exterm.SmoothSync`（`enableSmoothSync(false) + Deactivate() + clearBuffer() + SetComponentTickEnabled(false)`）且禁止在 16ms 循环调用 `ecmc:SetMovementMode(...)`（会重启 SimulatedProxy Tick 把 `Velocity` 清零导致动画抽搐），只能直写 `ecmc.MovementMode` 与 `AnimBP_Human_C.Speed`；退出/入笼交接/掉线时恢复。
2. **Host-First 胶囊体握手（`proto=112` 可靠上抬 Warp）**：客机 `enterClientMode` 先发 `clientReady(99)` 并在 `waitingHostCapSync` 期间锁定 `MaxWalkSpeed=0`；房主收到后 `UnCrouch(false) -> SetCapsuleSize(38, 134.4, true)`、按灭杀员原站立高度计算精确上抬坐标、同帧重挂 `RelZ=5.6`，并对 `remoteProto >= 112` 补发一次可靠 `Warp Raccoon to Position Int(liftedPos)`；客机 `client_SetPosition` 校验 `wf.clock >= capSyncStartClock` 后立刻完成放大、对齐并解锁移速（`0.04~0.08s`）。
3. **幽灵物理与投掷物理**：`driverPawn.CapsuleComponent` 仅阻挡 `0 (WorldStatic)` 与 `1 (WorldDynamic)`（绝不阻挡 `5 (ECC_PhysicsBody)`），且接管期 `ObjectType` 切为 `ECC_Vehicle(6)`，退出时恢复；禁碰撞前须退出布娃娃并关闭 `SetSimulatePhysics(false)`。**实测物理重力为 `3920 cm/s²`（4 倍标准重力）**，弹道投掷须按 `3920` 解算并在前方 `95cm` 胸口出球点校准位置与忽略自身碰撞，避免长柄道具在帧 0 腰侧 `RightHandNull` 自撞弹回。
4. **室内相机与居中锁**：通过原生 `driverPawn.CameraDistance = 400.0`、`CameraOffset = (0,0,60)` 驱动 `LerpCamera`，`bDoCollisionTest = true`、`ProbeSize >= 20`，将灭杀员 11 个碰撞组件对 `SpringArm.ProbeChannel`（实测 `16`）设为 `Ignore`；接管期间关闭原生 `SpringArm.bEnableCameraLag` 并清零 `CameraLagMaxDistance` / `Camera Lag Max Distance`（防高速 `825–1211 cm/s` 横移偏心），按阈值守卫 `SpringArm.RelativeLocation`、`SocketOffset`、`TargetOffset` 与 `bOrientRotationToMovement=true`，退出时全部还原；严禁后移 `Camera.RelativeLocation.X`。
5. **AI 复活守卫与不自动扔物**：扑脸恢复后蓝图会调用 `BrainComponent->RestartLogic()` 与转向时间轴，须由逐帧 `guardExtermAIWakeup()` 拦截（入笼交接期放行）；严禁写 `ctrl.TargetActor`（会解锁 50ms `ForwardTrace` 导致持物自动扔出），仅设 `exterm.CurrentlyTargetedActor = exterm` 哨兵维持原版捕鼠夹/地雷触发。
6. **联机可靠接口与 UE 5.8 枚举**：
   - 清空右手物品必须调用原生 `exterm:ForceClearHeldItem_Int()`（禁止直写 `ItemHeldRightHand` 结构体）。
   - 踢飞/甩飞远程客机浣熊必须调用原生可靠 RPC **`BP_Raccoon_C:OC_LaunchCharacter_Int(vel)`**（服务端 `LaunchCharacter` 不复制到客机）。
   - 手电 `HideUnhideFlashlight` 非复制且不熄灭 `USpotLightComponent`，须经 `MC_PlayMontageAnimation` 魔数 `PlayRate=-991/-992` 跨端同步；关灯潜行静步设 `AnimBP_Human.ninjaSocks = true`、`FootstepShakeMaxScale = 0.0` 及隐藏驱动者 `VisibilityBasedAnimTickOption = 4`（UE 5.8 `OnlyTickPoseWhenRendered`，不是 `3`）。
   - 方向弧必须独立生成 `UI_DamageIndicator_C` 绕过 `BP_Raccoon::ReceiveTick` 的每帧 `DeAggro()`，且在 `AddToViewport(5)` 之后重设颜色；截屏含 UMG HUD 用 `Shot ShowUI`（`HighResShot` 不含 UMG）。
   - 无缝换图/重开走 SeamlessTravel，不触发 `LoadMap Pre/Post`：由 `MC_ShowTravelLoading` 提前 1.8s 清理轮盘/方向弧并 `detach(false)` 置位 `_G.DGEX_MAP_LOADING = true`；恢复期必须读 `pc:GetWorld().GameState`，严禁 `FindFirstOf("BP_GameState_C")`（会命中未 GC 旧实例长达 60s）。
   - 原版 `V` 表情轮盘靠左键 `Pickup Item / Stand` 确认，因 `inputblock.lua` 已解绑左键，须在 `main.lua` `attackMouse` 最前部由 `emotewheel.handleLeftClick()` 接管。
   - 大厅 Boss 直通走原生 `ServerAdvanceToNextMap_Int` + 到达后 `GameStateDebugID_Int("LoadMapMission")`，零进度存档修改。

---

## 5. 八条硬性红线（接手必读）

1. **绝不修改 `DGLocalControls` / `DGControls`**。
2. **绝不未经人类明确确认推送/合并 Gitee `master` 或修改 `latest.json`**；日常提交只推 `dev`；绝不泄露 `gitee_config.json` 令牌。
3. **协作分工**：Antigravity 负责调研、设计、审查与实机测试；**所有 `Scripts\*.lua` 业务修改必须通过 `tests\codex_worker.ps1 -Mode Write` 派单给 Codex 执行**（失败即停并汇报人类，绝不私自代写）。
4. **绝不违反 UE4SS/引擎红线**：禁 `LoopAsync` 主循环（`dualtest.lua` 外）；禁 `FindAllOf("Actor")`、`IsHoldingThrowableItem_Int`、`SpawnThrowItem`、`LineTraceSingle`；禁周期反射扫描 `BP_PhysicsItem_C` / `BP_InteractionPrompt_C`；禁胶囊守卫循环 `K2_SetActorLocation`；禁服务端改远程 `driverPawn` 旋转；禁写 AI `TargetActor`；禁宽泛子串扫描改属性；禁每帧无条件覆写 `SpringArm.TargetArmLength` / `SocketOffset`。
5. **新功能必带 `config.lua` 开关**，且**新实验性功能默认 `false`**；不得删除已验证功能来“消除”问题。
6. **协议号纪律**：涉及网络消息/信号契约/双端状态机变动必须递增 `protocolVersion`（1..359）。
7. **绝不未经批准改动 P2 平衡数值或核心玩法规则**。
8. **绝不误杀用户 Steam 游戏进程或私自覆写 Steam 目录**：自动化测试仅清理 `F:\DumpsterGangTools\DualTest` 镜像进程，且必先检查 `STEAM_GAME_RUNNING`；无人值守严禁直接运行无 `-NoGameSync` 的 `deploy.ps1`。

---

## 6. 常用开发与验证命令（PowerShell 5.1）

```powershell
$Ws = 'C:\Users\Administrator\Documents\deepseek-harness\default-workspace\DGExterminatorPlay'

# 1) 环境状态门禁与纯静态校验（不触碰 Steam 目录）
powershell -NoProfile -ExecutionPolicy Bypass -File "$Ws\tests\autopilot\autopilot_exec.ps1" -Op guard -Action status
powershell -NoProfile -ExecutionPolicy Bypass -File "$Ws\tests\autopilot\autopilot_exec.ps1" -Op guard -Action verify-only

# 2) 派单 Codex 改代码 / 独立审查（使用 -Command 传数组参数）
powershell -NoProfile -ExecutionPolicy Bypass -Command "& '$Ws\tests\codex_worker.ps1' -Mode Write -ReasoningEffort medium -RunLabel 'task_name' -BriefFile '<brief.md>' -AllowedFiles @('Scripts/xxx.lua')"
powershell -NoProfile -ExecutionPolicy Bypass -Command "& '$Ws\tests\codex_worker.ps1' -Mode Review -ReasoningEffort high -RunLabel 'review_name' -BriefFile '<review.md>'"

# 3) 隐藏桌面双开/多开专项验证（不抢前台）
powershell -NoProfile -ExecutionPolicy Bypass -File "$Ws\tests\pc2_qa_node\pc2_hidden_desktop_run.ps1" -ScriptPath "$Ws\tests\verify_v136_live_bugs.ps1" -ScriptArgs "-Rounds 3" -DesktopName "DGExQA_Hidden" -TimeoutSec 600

# 4) 仅在人类明确要求同步本机 Steam 测试时运行（确认 STEAM_GAME_RUNNING=False）
powershell -NoProfile -ExecutionPolicy Bypass -File "$Ws\deploy.ps1" -NoZip

# 5) 原子推送研发主干 dev（-Tag none 仅推提交不打 Beta Tag）
powershell -NoProfile -ExecutionPolicy Bypass -File "$Ws\tests\autopilot\autopilot_exec.ps1" -Op fast-push -Branch dev -Message '说明'

# 6) 仅在人类明确批准正式发布给好友后，才推 master 与 latest.json
powershell -NoProfile -ExecutionPolicy Bypass -File "$Ws\publish_gitee.ps1" -Changelog '更新说明'
```
