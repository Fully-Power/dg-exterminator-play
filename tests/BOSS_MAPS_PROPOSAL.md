# 双 Boss 地图只读拆解与规则设计提案（`Map_Hideout_02` & `Map_Hideout_1B`）

> 状态：**只读源码拆解完成 · 尚未实施任何 Boss 关代码修改（待人类拍板是否支持及选定规则方案）**  
> 源码依据：`BP_Exterminator.cpp`、`BP_Exterminator_Joe.cpp`、`BP_BossArenaTrigger.cpp`、`BP_BossNPCCloset.cpp`、`BP_GameState.cpp`、`DT_Missions_{1,2,3}Player.json`、`DT_Heist_{1,2,3}Player.json`、`Map_Hideout_02.json`、`Map_Hideout_1B.json`

---

## 1. 原版机制逐行拆解（全部已证实）

### 1.1 `Map_Hideout_02`（Campaign `hideout_2` · *Belly of the Beast* · 难度 100）
- **地图实体**：`BP_Exterminator_C`(1)、`BP_Cage_C`(1)、`BP_Van_C`(1)、`BP_GarageVan_NoTires_C`(1)、`BP_RaccoonBurrow_C`(1)、`BP_VaultDoor_C`(1, CoOp)、`BP_HideoutDoor_Apartment_C`(1)、`BP_Door_C`(5)、`BP_BasementAudioGate_C`(1)、`BP_AlarmLightOrchestrator_C`(1)、`BP_Mousetrap_C`(10)。
- **原版任务**：
  1. `Vault`（`hideout_2_vault`）：打开金库合作大门（`BP_VaultDoor_C`）。
  2. `BigTeddy`（`hideout_2_bigteddy`）：夺取大熊 / 击败 Boss John 后撤离。
- **Boss 战斗数值与阶段（`BP_Exterminator.cpp:L39-L987`, `DT_Missions_*`）**：
  - 血量：`BossHP = 100`（1P）/ `150`（2P/3P），受近战伤害倍率 `BossMeleeDamageMultiplier = 0.5`，主要靠炸药/砸物扣血。
  - 进场：`BP_GameState.cpp:L1546-L1576` 的 `StartBossFight()` 置位 `gs.InBossFight = true` 与 `ExterminatorRef.InBossFight = true`，将 John 瞬移至 `"Boss_Exterminator"`（`+100Z`），并把所有浣熊玩家拉入竞技场出生点（`Boss_Raccoon1..4`），装备 Boss 武器（`BossGadget = NewEnumerator1`）。
  - 阶段触发：
    - `<= 60% HP`：AI 开始拾取 `DynamiteBox` 扔炸药（1 发 / 25s）。
    - `<= 50% HP`：`TryEnterBossPhase2()` 置位 **`BossPhase2Active = true`**，播放咆哮动画 + 甩落骑脸浣熊（`BossPhase2RoarFlingsRiders = true`），**移速 × `1.25`**。
    - `<= 30% HP`：`BossFrenzyActive = true`（AI 狂暴连扔 3 发炸药 / 12s）。
    - `BossHP <= 0`：`BP_Exterminator.cpp:L1873-L1905` 置位 **`Defeated = true`**、调用 `AI_SetExterminatorDead_Int(true)`、`AddMissionState_Int("JohnDefeated")`、`MC_BossDefeated()` 与慢动作演出，随后 `BP_GameState.cpp:L9682-L9702` 关闭 `InBossFight` 并调用 **`OpenEscapeForRaccoons()`** 开启逃脱。

### 1.2 `Map_Hideout_1B`（Heist `heist_hideout` · 难度 100 · **双 Boss 战**）
- **地图实体**：**`BP_Exterminator_C`(1, John) + `BP_Exterminator_Joe_C`(1, Joe)**、`BP_BossArenaTrigger_C`(1)、`BP_BossNPCCloset_C`(2)、`BP_HideoutDoors_C`(1, CoOp)、`BP_VaultKeyDoor_C`(1) + `BP_VaultKeyhole_C`(2)、`BP_Door_Office_01_C`(1)、`BP_Cage_C`(1)、`BP_RaccoonBurrow_C`(1)。
- **原版任务（`DT_Heist_*`）**：
  1. `BossHP`（`heist_hideout_defeatjohn`）：击败主 Boss John（`BossHP = 75` [1P] / `100` [2P/3P]，`BossRedEyes = true`）。
  2. `CagedRaccoon`（`heist_hideout_jimothy`）：解救笼中的 Jimothy。
  3. **隐藏增援任务**：`BP_BossNPCCloset.cpp:L8-L152` 持续监测主 Boss 血量，当 John 血量 **`<= 66%`**（`TriggerHPPercent = 66`）或被击败时，打开衣柜门、`RevealHiddenTask_Int` 揭示隐藏任务、唤醒副 Boss **`BP_Exterminator_Joe_C`**（`RegisterAsMainExterminator = false`, `BossTaskTag = "BossHP_Joe"`, `DefeatedMissionState = "JoeDefeated"`, `UseRakeGadget = true` 持钉耙），并**临时把 `gs.ExterminatorRef` 切换为 Joe 调用 `ActivateExterminator()` + `StartBossFight_Int()`，再切回 John**！
- **非货车进场（`BP_BossArenaTrigger.cpp:L15-L78`）**：本图灭杀员不走货车 `LeavesVan` 流程，而是由浣熊触发 `BP_BossArenaTrigger_C` 后直接 `SetExterminatorReference(Boss)` + `Arrived = true` + `SetHasArrived_Int()`。

---

## 2. 1vN 人类操控灭杀员的核心技术冲突（已证实）

1. **`attach` 附身与 Boss 竞技场传送冲突**：`StartBossFight()` 直接瞬移 `ExterminatorRef`，但附身模式下灭杀员挂载在隐藏 `driverPawn` 上，若不拦截并将 `driverPawn` 同步传送到 `"Boss_Exterminator"`（同时排除 `driverPawn` 不被拉进 `Boss_Raccoon1..4`），会导致灭杀员被拉回原点或错位卡死。
2. **Boss 战败后（`Defeated == true`）控制权未交出**：原版 Boss 归零血量后仍需让浣熊跑回地洞撤离（`OpenEscapeForRaccoons`）。若不监听 `exterm.Defeated == true` 并在战败瞬间自动锁定/解除控制播放败北动画，已“死亡”的人类灭杀员仍能继续抓捕逃跑浣熊，破坏规则。
3. **`Map_Hideout_1B` 触发器与双 Boss 归属冲突**：
   - 不走货车 `LeavesVan`，需要监听 `BP_BossArenaTrigger_C` / `exterm.Arrived` 变化来触发自动接管。
   - `BP_BossNPCCloset_C` 在 66% 血量时临时切换 `gs.ExterminatorRef` 并激活 AI Joe，导致场上同时出现「人类操控 John + AI 操控 Joe」围攻 1–3 只浣熊，强度严重失衡。
4. **人类 Boss 生存率与平衡性**：人类会主动躲避炸药/投掷物，原版面向站桩 AI 设计的 `BossHP = 100~150` 与 `0.5x` 近战减伤会导致人类 Boss 几乎无法被正面击杀。

---

## 3. 备选方案（请人类拍板）

### 方案 A（推荐 · 稳健优先）：**M2 暂将两张 Boss 图标记为「暂不支持（保留原版合作体验）」**
- **做法**：在进图检测到 `Map_Hideout_02` / `Map_Hideout_1B` 时，自动提示“当前为 Boss 关卡，已自动切换为原版合作模式”，不弹出灭杀员接管，保证朋友开黑绝不卡死或破坏剧情 Boss 战。
- **优点**：零侵入、零失衡风险，13 张常规图（House/Farm/Office/School/Hideout_01 含 Heist B 面）已提供极丰富的 1vN 图池，可集中精力推进 M3 多人局、M4 流程闭环与 M5 平衡调优。

### 方案 B（仅支持单 Boss 图 `Map_Hideout_02`，暂不支持双 Boss 图 `Map_Hideout_1B`）
- **规则设计**：
  1. 挂接 `StartBossFight` 同步瞬移 `driverPawn` 至 `"Boss_Exterminator"`（跳过 `Boss_Raccoon` 传送列表）。
  2. 监听 `exterm.Defeated == true`：血量归零立即剥夺操控并触发败北演出（或直接按任务完成放行浣熊撤离），防止死后继续抓人。
  3. 仅在 `Map_Hideout_02` 下调可配置 `bossHpScale`（建议 1v1=50、1v2=75、1v3=100）并保留二阶段 `1.25x` 提速（已内置 `dynamicSpeed.bossPhase2Mult = 1.25`），同时禁止人类 Boss 主动利用 `DynamiteBox` 炸毁自身或刷无限炸药。

### 方案 C（完整支持两张 Boss 图，含 `Map_Hideout_1B` 接力/双人玩法）
- 在方案 B 基础上，对 `Map_Hideout_1B` 额外提供两种可选规则（需人类指定其一）：
  - **C1（单人接力 Boss 制，适合 1v1~1v3）**：开局人类接管 John（`Arrived` 触发）；`66% HP` 时 Joe 出柜仍由 AI 辅助（或仅在 1v3 开启 AI Joe，1v1/1v2 关闭衣柜避免 2打1 碾压）；若 John 先 `Defeated`，人类自动无缝接管存活的 Joe 进入二阶段决战。
  - **C2（4 人局专属 2v2 双灭杀员模式）**：4 人进入 `Map_Hideout_1B` 时抽 2 名玩家分别扮演 John 与 Joe 对抗 2 只浣熊（需独立 UI 与双驱动者状态机，改动量最大，建议放 M6 后作为扩展 DLC）。

---

> **决策建议**：建议当前阶段采纳 **方案 A**（M2 将 13 张常规正式图全部打磨成「支持」，两张 Boss 图清晰标注「不支持（自动回退原版合作）」并附本拆解文档），待 M6 正式发布后再视朋友联机反馈决定是否立项 **方案 B / C**。
