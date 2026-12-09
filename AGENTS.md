# AGENTS.md — DGExterminatorPlay 协作开发规范（Codex 执行端必读）

> **协作分工**：本项目采用 **Antigravity（总管 / 架构 / 审校 / 实机测试验收） + Codex（代码执行 / 方案初稿 / 交叉审查）** 双代理协作模式。  
> 在本仓库内工作时，你必须严格遵守以下范围约束、硬性红线与工程事实。

---

## 1. 工作区与职责边界

- **工作区**：`C:\Users\Administrator\Documents\deepseek-harness\default-workspace\DGExterminatorPlay\`
- **项目性质**：*Dumpster Gang*（UE 5.8 Shipping，Steam AppID `2870790`）的 UE4SS v4.0.0（Lua 5.4）1vN 非对称对抗 Mod。
- **核心参考文档**（动笔前优先阅读相关段落）：
  - 工程交接文档：`HANDOFF.md`
  - 全地图支持矩阵：`maps_support.md`
  - 迭代日志：`tests\ITERATION_LOG.md`
  - Boss 地图拆解：`tests\BOSS_MAPS_PROPOSAL.md`
  - FModel 反编译蓝图源码：`F:\DumpsterGangTools\FModel\Output\Exports\RaccoonGame\Content\BP\`
  - CXXHeaderDump 引擎头：`C:\Users\Administrator\Documents\deepseek-harness\default-workspace\GameDump\CXXHeaderDump\`
- **执行端纪律（严格遵守）**：
  1. **只改授权文件**：仅修改派单 `AllowedFiles` 中明确列出的文件（或明确要求新建的文件），严禁顺手重构无关文件。
  2. **不启动游戏、不推远端**：严禁运行游戏、`launch_dual_test.ps1`、`run_matrix.ps1`、`publish_gitee.ps1`、`push_test_branch.ps1`；实机部署与回归测试由总管（Antigravity）统一执行。
  3. **不动版本与文档（除非明确派单）**：未经明确要求，不要修改 `Scripts/config.lua` 中的 `version`、`HANDOFF.md` 或 `tests/ITERATION_LOG.md`。
  4. **严禁触碰机密与发布文件**：严禁读取、打印、复制或修改 `gitee_config.json` 与 `latest.json`。

---

## 2. 八条硬性红线（违背即打回）

1. **严禁修改 `DGLocalControls` / `DGControls`**（完全隔离的独立插件）。
2. **严禁推送或修改 Gitee `master` 分支及 `latest.json`**。
3. **严禁使用 `LoopAsync` 作为主循环**（必须用 `LoopInGameThreadWithDelay` / `ExecuteInGameThreadWithDelay`）；**严禁调用** `FindAllOf("Actor")`、`IsHoldingThrowableItem_Int`、`SpawnThrowItem`；**严禁**对 `BP_PhysicsItem_C`、`BP_InteractionPrompt_C` 做周期性反射扫描。
4. **严禁**在胶囊体守卫里循环调用 `K2_SetActorLocation`；**严禁**在服务器端改写远程客机 `driverPawn` 的旋转；**严禁**写入 AI Controller 的 `TargetActor`；**必须保留** Host-First 胶囊体握手（`clientReady`）。
5. **严禁**使用宽泛子串扫描去改写 Actor 属性（如 `"hat"`、`"currentcount"`）；**严禁**每帧无条件覆写 `SpringArm.TargetArmLength` / `SocketOffset`（仅在偏差超阈值时纠偏）。
6. **每个新功能/修复必须带 `Scripts/config.lua` 开关**（可一键关闭回退）；严禁删除或绕过已经实测通过的功能。
7. **未经明确批准，严禁改动 P2 平衡数值或核心玩法规则**。
8. **脚本兼容性约束**：
   - Lua 5.4（UTF-8 无 BOM）；注意 `Scripts/puppet.lua` 超过 4200 行，`local function` 必须在调用点前声明或前置声明。
   - 本机无 `rg` / `git` / `luac` / `python`，Shell 为 **Windows PowerShell 5.1**（严禁使用 `&&` / `||`，须用 `;` 与 `$LASTEXITCODE`；检索文本请直接用 `Select-String` / `Get-Content`）。
   - 总管简报中已给出源码结论时，无需再去递归扫描 `F:\` 或工作区外目录，以节省耗时并降低网络长连接中断风险。

---

## 3. 已证实的关键 UE5 / UE4SS 工程事实（避免重复踩坑）

- **无缝换图（SeamlessTravel / Retry Mission）**：不触发 `LoadMap Pre/Post`，须尊重 `_G.DGEX_MAP_LOADING` 冻结标志；获取当前活跃 `BP_GameState_C` 必须使用 `getActiveWorldGameState()`（`pc:GetWorld().GameState`），**绝不可**在换图守卫里用 `FindFirstOf("BP_GameState_C")`（会命中未 GC 的旧关卡实例长达 60s）。
- **幽灵物理与近战防自伤**：接管期 `driverPawn.CapsuleComponent` 仅阻挡 `ECC_WorldStatic(0)` 与 `ECC_WorldDynamic(1)`（**绝不可**把 `ECC_PhysicsBody(5)` 设为 `Block`），且 `ObjectType` 已设为 `ECC_Vehicle(6)`（兼顾避开近战扫描 `[WorldStatic, Pawn]` 与匹配 `BP_Door` 挥门忽略通道），退出接管时恢复原值。
- **UE4SS 蓝图脚本钩子限制**：`RegisterHook` 挂接蓝图函数（`Registered script hook (id, id)`）不保证执行 Pre-hook 返回的后置闭包，且可能晚于蓝图主体回调，勿用于单次调用前后的临时碰撞切换。
- **StructProperty 与原生接口**：`ItemHeldRightHand` 为结构体不可直写，清空必须调 `exterm:ForceClearHeldItem_Int()`；UE4SS `LineTraceSingle` 等不可读取 `FHitResult` 输出结构体字段，只能依赖布尔返回值；`HideUnhideFlashlight` 非网络复制，手电同步走 `skills.broadcastFlashlightState`。
- **客户端视角**：远程玩家 `GetControlRotation()` 在服务器端不复制，须通过 `netbridge.lua` 透传的 `remoteHint.aimYaw / aimPitch` 读取。

---

## 4. 每次任务完成后必须输出的汇报格式

完成派单后，请用简洁中文输出以下 4 项，方便总管审校与接管测试：
1. **改动摘要**：一句话说明实现方案及对应源码/需求依据。
2. **文件与行号清单**：列出每个新增/修改文件的相对路径与关键改动行号范围。
3. **新增配置开关**：列出在 `Scripts/config.lua` 中新增的开关名、默认值及回退行为（若无则写“无”）。
4. **风险与待验证点**：列出需要总管在实机双开/多开中重点验证的边界条件或假设。
