# AGENTS.md — DGExterminatorPlay 协作开发规范（Codex 执行端必读）

> **协作分工**：本项目采用 **Antigravity（总管 / 架构 / 审校 / 实机测试验收） + Codex（代码执行 / 方案初稿 / 独立审查）** 双代理协作模式。  
> 在本仓库内工作时，必须严格遵守以下范围约束、硬性红线与工程事实。

---

## 1. 工作区与职责边界

- **工作区**：`C:\Users\Administrator\Documents\deepseek-harness\default-workspace\DGExterminatorPlay\`
- **项目性质**：*Dumpster Gang*（UE 5.8 Shipping，Steam AppID `2870790`）的 UE4SS v4.0.0（Lua 5.4，28 个脚本）1vN 非对称对抗 Mod。
- **核心参考文档**（动笔前按需阅读）：
  - 当前状态交接：`HANDOFF.md`
  - 全地图支持矩阵：`maps_support.md`
  - 近期迭代日志：`tests\ITERATION_LOG.md`（历史归档在 `tests\archive\`）
  - FModel 反编译蓝图源码：`F:\DumpsterGangTools\FModel\Output\Exports\RaccoonGame\Content\BP\`
  - CXXHeaderDump 引擎头：`C:\Users\Administrator\Documents\deepseek-harness\default-workspace\GameDump\CXXHeaderDump\`
- **执行端纪律（严格遵守）**：
  1. **只改授权文件**：仅修改派单 `AllowedFiles` 中明确列出的文件（或明确要求新建的文件），严禁顺手重构无关文件。
  2. **不启动游戏、不推远端**：严禁运行游戏、`launch_dual_test.ps1`、`run_matrix.ps1`、`publish_gitee.ps1`、`push_test_branch.ps1`、`git_fast_push.ps1`；部署与实机测试由总管统一执行。
  3. **不动版本与文档（除非明确派单）**：未经明确要求，不要修改 `Scripts/config.lua` 中的 `version` / `protocolVersion`、`HANDOFF.md` 或 `tests/ITERATION_LOG.md`。
  4. **严禁触碰机密与发布文件**：严禁读取、打印、复制或修改 `gitee_config.json` 与 `latest.json`。

---

## 2. 八条硬性红线（违背即打回）

1. **严禁修改 `DGLocalControls` / `DGControls`**（完全隔离的独立插件）。
2. **严禁推送或修改 Gitee `master` 分支及 `latest.json`**。
3. **严禁使用 `LoopAsync` 作为主循环**（必须用 `LoopInGameThreadWithDelay` / `ExecuteInGameThreadWithDelay`）；**严禁调用** `FindAllOf("Actor")`、`IsHoldingThrowableItem_Int`、`SpawnThrowItem`、`LineTraceSingle`；**严禁**对 `BP_PhysicsItem_C`、`BP_InteractionPrompt_C` 做周期性反射扫描。
4. **严禁**在胶囊体守卫里循环调用 `K2_SetActorLocation`；**严禁**在服务器端改写远程客机 `driverPawn` 的旋转；**严禁**写入 AI Controller 的 `TargetActor`；**必须保留** Host-First 胶囊体握手（`clientReady`）。
5. **严禁**使用宽泛子串扫描去改写 Actor 属性（如 `"hat"`、`"currentcount"`）；**严禁**每帧无条件覆写 `SpringArm.TargetArmLength` / `SocketOffset`（仅在偏差超阈值时纠偏）。
6. **配置开关与默认关闭纪律**：每个新功能/修复必须带 `Scripts/config.lua` 开关；**未经人类批准的新实验性玩法/机制默认必须为 `false`**；严禁删除或绕过已实测功能。
7. **协议号与平衡规则**：
   - 凡新增/修改 `netbridge` 技能码、`OC_ExterminatorAlert` 信号契约、`MC_PlayMontageAnimation` 魔数或双端状态机，**必须提醒或按派单递增 `config.protocolVersion`（+1）**；
   - 未经明确批准，严禁改动 P2 平衡数值或核心玩法规则。
8. **脚本兼容性约束**：
   - Lua 5.4（UTF-8 无 BOM）；注意 `Scripts/puppet.lua` 近 5,000 行，`local function` 必须在调用点前声明或前置声明。
   - Shell 为 **Windows PowerShell 5.1**（禁用 `&&` / `||`，须用 `;` 与 `$LASTEXITCODE`；检索文本用 `Select-String` / `Get-Content`）。
   - 总管简报中已给出源码结论时，无需再去递归扫描 `F:\` 或工作区外目录。

---

## 3. 已证实的关键 UE5 / UE4SS 工程事实（避免重复踩坑）

- **无缝换图（SeamlessTravel / Retry Mission）**：不触发 `LoadMap Pre/Post`，须尊重 `_G.DGEX_MAP_LOADING` 冻结标志，且在置位冻结前先清理 `emotewheel` / `alerts` 本地 UI；获取活跃 `BP_GameState_C` 必须用 `travelguard.getActiveWorldGameState()`（`pc:GetWorld().GameState`），**绝不可**用 `FindFirstOf("BP_GameState_C")`。
- **幽灵物理与近战防自伤**：接管期 `driverPawn.CapsuleComponent` 仅阻挡 `ECC_WorldStatic(0)` 与 `ECC_WorldDynamic(1)`（绝不设 `ECC_PhysicsBody(5)` 为 `Block`），`ObjectType` 切为 `ECC_Vehicle(6)`，退出时恢复原值；隐藏驱动者静音脚步用 UE 5.8 `VisibilityBasedAnimTickOption = 4`（`OnlyTickPoseWhenRendered`，不是 `3`）。
- **联机复制与可靠 RPC**：
  - 服务端 `ACharacter::LaunchCharacter` 不复制到远程客机浣熊，必须调用原生可靠 RPC `BP_Raccoon_C:OC_LaunchCharacter_Int(vel)`。
  - `HideUnhideFlashlight` 非网络复制且不熄灭聚光灯，手电同步走 `skills.broadcastFlashlightState`（魔数 `PlayRate=-991/-992`）。
  - 远程玩家 `GetControlRotation()` 在服务端不复制，须读 `netbridge` 透传的 `remoteHint.aimYaw / aimPitch`。
  - `ItemHeldRightHand` 为结构体不可直写，清空必须调原生 `exterm:ForceClearHeldItem_Int()`。
- **UE4SS 蓝图脚本钩子限制**：蓝图脚本 Hook 不保证执行 Pre-hook 返回的后置闭包，且可能晚于蓝图主体回调，勿用于单次调用前后的临时碰撞切换。
- **方向弧与轮盘 UI**：方向弧必须独立创建 `UI_DamageIndicator_C` 并在 `AddToViewport(5)` 之后设置颜色（避开 `BP_Raccoon::ReceiveTick` 的每帧 `DeAggro()` 与 `Construct()` 重置）；原生 `V` 轮盘左键确认须在 `main.lua` `attackMouse` 最前部由 `emotewheel.handleLeftClick()` 接管。

---

## 4. 每次任务完成后必须输出的汇报格式

- **Write 模式**：输出 4 项——(1) 改动摘要与源码依据；(2) 文件与行号清单；(3) 新增配置开关（名/默认值/回退行为）及是否需要递增 `protocolVersion`；(4) 风险与边界待验证点。
- **Review 模式**：按 `Blocker / High / Medium / Low` 列出跨模块耦合、协议兼容、红线合规与测试有效性问题（明确指出是否存在“弱化断言/改测试凑通过”）。
