# DGExterminatorPlay 全地图支持矩阵（maps_support.md）

> **当前基线版本**：`v0.78`（M2 13/13 常规图验收通过 + M3 `1v2/1v3` 134/134 全绿，Gitee 测试分支 `v0.78-test`）  
> **覆盖范围**：全游戏 **15 张** 可选正式任务/劫案地图（13 张常规图 + 2 张 Boss 图，不含 `Map_Lobby` 与 `Map_Tutorial_01`）  
> **测试方法**：同机双开（Steam AppID `2870790` 原生 NetDriverEOS `127.0.0.1:7777`），每张常规图主/客双角色执行完整 `MapAudit` 17 格回归（接管与沉地/相机、笼子与地洞、合作大门缩放、楼层警报 `↑楼上`、手电主客同步、踢门、动作菜单、跑动/冲刺/被扑脸、暴怒挣脱、投掷、原生攻击、倒地抓捕、1 帧入笼、1v1 自救后再抓、胜负两种结算、结算后重试、灭杀员退回菜单再进）+ `log_check.ps1` 审计（`0 DMP / 0 Lua Err / VersionCheck`）+ 双屏 `HighResShot 960x540` 实机截图人工视觉验收。

---

## 1. 总体结论

| 支持分级 | 数量 | 地图列表 | 说明 |
|---|---:|---|---|
| **支持（全绿）** | **13 / 15** | `Map_House_01`, `Map_House_01B`, `Map_House_02`, `Map_Farm_01`, `Map_Farm_02`, `Map_Farm_02B`, `Map_Office_01`, `Map_Office_01B`, `Map_Office_02`, `Map_School_01`, `Map_School_01B`, `Map_School_02`, `Map_Hideout_01` | 全部 13 张常规可选图主客双端均达成全绿 PASS，`0 DMP / 0 Lua 异常`，截图零陷地/零穿模/零睡眠悬空（超额满足 M2「至少 10 张支持并全绿」验收线）。 |
| **有限支持** | **0 / 15** | 无 | 此前发现的 3 个跨图 P1（无缝换图 60.7s 冻结、开局睡眠姿态/手电隐藏、钉耙/近战自伤与抢位空挥）已在 `v0.74` / `v0.75` / `v0.76` 全部根治并通过连续 3 次回归验证。 |
| **不支持（过渡期自动回退原版合作；M6 后扩展方案 C2）** | **2 / 15** | `Map_Hideout_02`（单 Boss John）, `Map_Hideout_1B`（双 Boss John + Joe） | 人类已拍板：M3~M6 过渡期通过 `config.fallbackVanillaOnBossMaps = true`（`v0.78` 已实测 4/4 PASS）进图自动提示并回退原版合作，避免卡死；待 M6 正式版后立项实施 **方案 C2**（单 Boss 适配 + `Map_Hideout_1B` 4 人 2v2 双灭杀员 John & Joe）。详见 [tests/BOSS_MAPS_PROPOSAL.md](tests/BOSS_MAPS_PROPOSAL.md)。 |

---

## 2. 全量 15 张地图实测总表

| # | 地图名 | Mission ID | 分级 | Host | Client | 原版追击速 / 特殊武器 | 摆动门类（踹门已测） | 合作大门人数缩放（实测） | 铁笼 / 地洞坐标 | 室内相机 / 沉地 `sinkCm` | 地图警报源与特性 | 核心证据路径（`tests/evidence/`） |
|---:|---|---|---|---|---|---:|---|---|---|---|---|---|
| 1 | **`Map_House_01`** | `house_1` | **支持** | PASS (17/17 + M1 0ms/120ms) | PASS (M1 0ms/120ms) | `525` / 徒手 | `BP_Door_C`(12), `BP_Door_Shed_C`(1), `BP_OneWayDoor_C`(1) | 无 | 笼 `(4314,-4112,25)`<br>洞 `(4900,260,29)` | `Arm=400`, `Cam=412`<br>`sink=-2.2cm` | `Mousetrap`(17)；楼层警报 `↑楼上` PASS | `v0.75/m2_v075_close_m1audit_20261209_091222/Host_Map_House_01_r1`<br>`v0.73/m1_v073_120ms_20261209_073830/` |
| 2 | **`Map_House_01B`** | `heist_house` | **支持** | PASS (17/17, `v0.75`) | PASS (17/17, `v0.76`) | `625` / 徒手（圣诞老人） | `BP_Door_C`(12) | 无 | 笼 `(5074,463,25)`<br>洞 `(-97,-5638,29)` | `Arm=400`, `Cam=135(室)/412(外)`<br>`sink=-2.1~-2.2cm` | **开局睡眠态**：`v0.75` 自动唤醒站立+手电恢复；楼层警报 PASS | `v0.75/v075_p1_wakeup_4x_20261209_085035/Host_Map_House_01B_r1`<br>`v0.76/MapAudit_20261209_093849/Client_Map_House_01B_r1` |
| 3 | **`Map_House_02`** | `house_2` | **支持** | PASS (17/17, `v0.76`) | PASS (17/17, `v0.76`) | `600` / 徒手 | `BP_Door_C`(10) | 无 | 笼 `(4544,313,25)`<br>洞 `(5109,-2194,29)` | `Arm=400`, `Cam=412`<br>`sink=-2.1~-2.2cm` | 无 `BurrowController`，地洞锚点与撤离判定均正常；楼层警报 PASS | `v0.76/MapAudit_20261209_101423/Host_Map_House_02_r1`<br>`v0.76/MapAudit_20261209_100159/Client_Map_House_02_r1` |
| 4 | **`Map_Farm_01`** | `farm_1` | **支持** | PASS (17/17 + M1 0ms/120ms) | PASS (M1 0ms/120ms) | `550` / 徒手 | `BP_Door_C`(3), `BP_Door_Greenhouse_C`(3), `BP_FarmhouseDoor_C`(8) | **`BP_BarnDoors_C`(1)**<br>H+C 双端 `isCoop=false, cust=1` | 笼 `(-300,731,25)`<br>洞 `(4724,-58,29)` | `Arm=400`, `Cam=412`<br>`sink=-2.1cm` | `MilkCow`(1), `Chicken`(11)；楼层警报 PASS | `v0.73/m2_harness_smoke_host_20261209_075308/Host_Map_Farm_01_r1`<br>`v0.73/m1_v073_120ms_20261209_073830/` |
| 5 | **`Map_Farm_02`** | `farm_2` | **支持** | PASS (17/17, `v0.73`) | PASS (17/17 ×2, `v0.74`) | `625` / 徒手 | `BP_FarmhouseDoor_C`(4), `BP_HouseBasementDoor_C`(1) | 无 | 笼 `(-1079,-2181,100)`<br>洞 `(5694,477,104)` | `Arm=400`, `Cam=119(门)/412(外)`<br>`sink=-2.1~-2.2cm` | `Chicken`(7)；`v0.74` 修复客机无缝换图恢复 `60.7s -> 5.0s` | `v0.73/m2_batchA_5maps_20261209_080732/Host_Map_Farm_02_r1`<br>`v0.74/v074_p1_travelguard_3x_20261209_084223/` |
| 6 | **`Map_Farm_02B`** | `heist_farm` | **支持** | PASS (17/17, `v0.73`) | PASS (17/17 ×3, `v0.76`) | `650` / **钉耙 (`gadget=1`)** | `BP_Door_C`(4), `BP_FarmhouseDoor_C`(8), `BP_HouseBasementDoor_C`(1) | 无 | 笼 `(3041,2789,100)`<br>洞 `(-101,-4171,104)` | `Arm=400`, `Cam=412`<br>`sink=-2.2cm` | `Chicken`(19)；**`v0.76` 彻底根治钉耙自伤（双端 `RagdollGuard=0`）** | `v0.73/m2_batchA_5maps_20261209_080732/Host_Map_Farm_02B_r1`<br>`v0.76/MapAudit_20261209_093144/` |
| 7 | **`Map_Office_01`** | `office_1` | **支持** | PASS (17/17 + M1 0ms/120ms) | PASS (M1 0ms/120ms) | `600` / 徒手 | `BP_Door_C`(10), `BP_Door_Office_01_C`(10) | 无 | 笼 `(3020,-2159,25)`<br>洞 `(8935,-2738,29)` | `Arm=400`, `Cam=412`<br>`sink=-2.1cm` | 多层办公楼；楼层警报 `↑楼上` PASS | `v0.75/m2_v075_close_m1audit_20261209_091222/Host_Map_Office_01_r1`<br>`v0.73/m1_v073_120ms_20261209_073830/` |
| 8 | **`Map_Office_01B`** | `heist_office` | **支持** | PASS (17/17, `v0.76`) | PASS (17/17, `v0.76`) | `675` / 徒手（后室） | `BP_Door_C`(12), `BP_Door_Office_01_C`(12) | 无 | **2F 笼** `(6130,-8009,625)`<br>1F 洞 `(9150,-8697,29)` | `Arm=400`, `Cam=412`<br>`sink=-2.2cm` | `SecurityCamera`(7)；高楼层 2F 铁笼入笼与跨层警报均 PASS | `v0.76/MapAudit_20261209_100159/Host_Map_Office_01B_r1`<br>`v0.76/MapAudit_20261209_102734/Client_Map_Office_01B_r1` |
| 9 | **`Map_Office_02`** | `office_2` | **支持** | PASS (17/17, `v0.73`) | PASS (17/17, `v0.76`) | `625` / 徒手 | `BP_Door_C`(13), `BP_Door_Office_01_C`(13), `BP_ToiletDoor_C`(2) | **`BP_SecurityWingDoors_C`(3)**<br>H+C 双端 `isCoop=false, cust=1` | 笼 `(8045,-869,25)`<br>洞 `(6682,1024,29)` | `Arm=400`, `Cam=136(室)/412`<br>`sink=-2.1~-2.2cm` | `MotionSensor`(10)；3 扇安全翼合作门缩放主客实测通过 | `v0.73/m2_batchB_5maps_20261209_082428/Host_Map_Office_02_r1`<br>`v0.76/MapAudit_20261209_094528/Client_Map_Office_02_r1` |
| 10 | **`Map_School_01`** | `school_1` | **支持** | PASS (17/17, `v0.73`) | PASS (17/17, `v0.73`) | `575` / 徒手 | `BP_Door_C`(19), `BP_Door_Office_01_C`(19) | 无 | 笼 `(3039,-4676,100)`<br>洞 `(2817,-1115,104)` | `Arm=400`, `Cam=76~117(门框)`<br>`sink=-2.1~-2.2cm` | 室内走廊密集，弹簧臂防穿墙拉近无穿模；楼层警报 PASS | `v0.73/m2_batchB_5maps_20261209_082428/Host_Map_School_01_r1`<br>`v0.73/m2_batchB_5maps_20261209_082428/Client_Map_School_01_r1` |
| 11 | **`Map_School_01B`** | `heist_school` | **支持** | PASS (17/17, `v0.73`) | PASS (17/17, `v0.73`) | `675` / 徒手 | `BP_Door_C`(19), `BP_Door_Office_01_C`(19) | 无 | **高层笼** `(914,-4901,1000)`<br>1F 洞 `(2452,-8526,104)` | `Arm=400`, `Cam=76(门)/412`<br>`sink=-2.1~-2.2cm` | `SecurityCamera`(5)；Z=1000 顶层笼入笼与跨层警报 PASS | `v0.73/m2_batchB_5maps_20261209_082428/Host_Map_School_01B_r1`<br>`v0.73/m2_batchB_5maps_20261209_082428/Client_Map_School_01B_r1` |
| 12 | **`Map_School_02`** | `school_2` | **支持** | PASS (17/17, `v0.76`) | PASS (17/17, `v0.76`) | `625` / 徒手 | `BP_Door_C`(12), `BP_Door_Office_01_C`(12) | 无 | 笼 `(8100,1064,101)`<br>洞 `(33,2551,104)` | `Arm=400`, `Cam=412`<br>`sink=-2.1~-2.2cm` | `FireAlarmSwitch`(4) + 室内陷阱；眩晕硬直锁/恢复与楼层警报 PASS | `v0.76/MapAudit_20261209_102156/Host_Map_School_02_r1`<br>`v0.76/MapAudit_20261209_102338/Client_Map_School_02_r1` |
| 13 | **`Map_Hideout_01`** | `hideout_1` | **支持** | PASS (17/17, `v0.75`) | PASS (17/17, `v0.75`) | `650` / 徒手 | `BP_Door_C`(15), `BP_Door_Hideout_C`(1), `BP_OneWayDoor_C`(1), `BP_OneWayDoor_DoubleDoor_C`(1) | **`BP_HideoutDoors_C`(1) + `BP_VaultDoor_C`(1)**<br>H+C 双端 `isCoop=false, cust=1` | 笼 `(3929,-6345,100)`<br>洞 `(-1953,242,104)` | `Arm=400`, `Cam=221~226(室)`<br>`sink=-2.2cm` | **开局睡眠态**（`v0.75` 自动唤醒）；含 8 只 NPC 笼中浣熊未误扫；`Mousetrap`(10) | `v0.75/v075_p1_wakeup_4x_20261209_085035/Host_Map_Hideout_01_r1`<br>`v0.75/v075_p1_wakeup_4x_20261209_085035/Client_Map_Hideout_01_r1` |
| 14 | **`Map_Hideout_02`** | `hideout_2` | **不支持** | 只读评估 | 只读评估 | Boss John (`BossHP=100/150`) | `BP_Door_C`(5), `BP_HideoutDoor_Apartment_C`(1) | `BP_VaultDoor_C`(1, CoOp) | 含 Boss 竞技场传送点 | 只读评估 | Boss 战机制与附身/败北态存在规则冲突，详见 [BOSS_MAPS_PROPOSAL.md](tests/BOSS_MAPS_PROPOSAL.md) | `tests/BOSS_MAPS_PROPOSAL.md` |
| 15 | **`Map_Hideout_1B`** | `heist_hideout` | **不支持** | 只读评估 | 只读评估 | **双 Boss** John + Joe (`BossHP=75/100`) | `BP_Door_Office_01_C`(1) | `BP_HideoutDoors_C`(1, CoOp) | 非货车进场（`BP_BossArenaTrigger_C`） | 只读评估 | 66% 血量衣柜召唤副 Boss Joe（持钉耙），存在 2vN 平衡与归属冲突，待人类决策 | `tests/BOSS_MAPS_PROPOSAL.md` |

---

## 3. 五大跨图专项核查结论

1. **门类与踹门（Door Classes）**：
   - `Scripts/skills.lua` 的 `SWING_DOOR_CLASSES` 完整覆盖全 9 类可踹摆动门（`BP_Door_C`, `BP_Door_Office_01_C`, `BP_Door_Greenhouse_C`, `BP_Door_Shed_C`, `BP_Door_Hideout_C`, `BP_FarmhouseDoor_C`, `BP_HouseBasementDoor_C`, `BP_ToiletDoor_C`, `BP_HideoutDoor_Apartment_C`）。
   - 全 13 张常规图均通过实机 `PLACE_NEAR_DOOR` + `dgex kick` 踹门测试（主客双端均能正确调用 `InteractWithDoor_Int` / `TriggerDoor` 开门，且 `v0.76` 将幽灵 `driverPawn` 胶囊设为 `ECC_Vehicle(6)`，与 `BP_Door.cpp:L2180` 挥门忽略通道一致）。
2. **合作大门人数缩放（Co-op Mega-Doors）**：
   - 全 13 张常规图中共有 3 张含多人合作大门：`Map_Farm_01`（`BP_OneWayDoor_BarnDoor_C_0`）、`Map_Office_02`（`BP_SecurityWingDoors_C_1/2/3`）、`Map_Hideout_01`（`BP_HideoutDoors_C_1` + `BP_VaultDoor_C_1`）。
   - `coopscale.lua` 在 3 张图均成功将 `BP_GameState_C.NumOfPlayers` 由 `2 -> 1` 并将全部合作大门缩放为 `isCoop=false, needCust=true, cust=1`；当房主当灭杀员、客机当浣熊时，`client.lua` 同步镜像全部合作门属性，保证单人浣熊可直接拉动合作大门，无软锁。
3. **铁笼、地洞与特殊 NPC（Cage, Burrow & NPCs）**：
   - 全 13 张常规图均检测到唯一的 `BP_Cage_C`（含高楼层笼：`Map_Office_01B` Z=625、`Map_School_01B` Z=1000）与 `BP_RaccoonBurrow_C`（含无 `BurrowController` 的 `Map_House_02`）。
   - `Map_Hideout_01` 存在 8 只 `BP_MinorAICage_Raccoon_C`（NPC 笼中浣熊），实测 `FindAllOf("BP_Raccoon_C")` 与攻击/抓捕/胜负结算完全免疫干扰，0 误锁。
   - 全部 13 图的 1 帧原生入笼（`instantCageJail`）与 1v1 自救后再抓、双结局胜负结算均通过实测。
4. **室内相机与胶囊体防陷地（Indoor Camera & Capsule Guard）**：
   - 全 13 图主客双端接管后 `CameraDistance=400.0`, `TargetArmLength=400.0`, `ProbeSize=20.0`, `relZ=5.6`, **`sinkCm=-2.1 ~ -2.2 cm`**，实机截图零陷地、零悬空。
   - 在室内窄门框或贴墙出生点（`Map_House_01B`、`Map_Farm_02`、`Map_Office_02`、`Map_School_01`、`Map_School_01B`、`Map_Hideout_01`），弹簧臂 `ProbeSize=20.0` 自动平滑贴墙拉近（`CamToEx=76–226 cm`），无镜头穿墙黑屏；离开门框即平滑回弹至 `412 cm`。
5. **楼层警报与跨图专项缺陷闭环（Floor Alerts & Fixed P1s）**：
   - 全 13 图均实测验证三级空间警报跨层判定（`TEST_FLOOR_ALERT` 在灭杀员上方 `+380 cm` 触发，100% 准确输出 `↑楼上` 标记与方向提示）。
   - M2 扫描期间共发现并根治 **3 个真实跨图 P1**，每个均带独立 `config.lua` 开关并达成连续 3 次+ 全绿：
     - **`v0.74`（`useWorldGameStateForTravel`）**：修复 `FindFirstOf("BP_GameState_C")` 命中未 GC 旧关卡导致客机换图冻结 `60.7s`（修复后 `5.0s` 恢复，6/6 次通过）。
     - **`v0.75`（`wakeSleepingExtermOnTakeover`）**：修复 `Map_House_01B` / `Map_Hideout_01` 开局睡眠态灭杀员悬空飘浮与手电被强制隐藏（4/4 次唤醒/手电全绿）。
     - **`v0.76`（`preventWeaponSelfHitDriver`）**：修复 `HandleExterminatorDamageTrace` 扫描命中重合 `driverPawn` 导致 `Map_Farm_02B` 钉耙挥击必自伤（`RagdollGuard` 6次/局 -> 0次/局）及全图普通攻击偶发抢位空挥，同步修复正东 `(0°, 0°)` `clientAim` 丢包（3/3 连续 `MapAudit` 51/51 全绿）。

---

## 4. Boss 地图评估摘要与人类已定路线

两张 Boss 地图（`Map_Hideout_02`、`Map_Hideout_1B`）已完成逐行反编译源码拆解，详细机制冲突与三套方案请见 [tests/BOSS_MAPS_PROPOSAL.md](tests/BOSS_MAPS_PROPOSAL.md)：

- **人类已拍板路线**：
  1. **M3~M6 过渡期**：已于 `v0.78` 落地 `config.fallbackVanillaOnBossMaps = true`（`Map_Hideout_02` ×2、`Map_Hideout_1B` ×2 实测 4/4 PASS），进图弹出通知并自动回退原版合作模式，同时修复 `Map_Hideout_01` 常规图正常触发开局选人菜单。
  2. **M6 正式版后扩展里程碑**：实施 **方案 C2**（适配 `Map_Hideout_02` 单 Boss 战 + `Map_Hideout_1B` 4 人局 2v2 双灭杀员 John & Joe）。

---

## 5. M2 阶段收集的 P2 平衡/体验观察（仅记录，未擅自改动）

1. **高难度图原版追击速差异**：常规图原版 `ChaseSpeed_` 跨度 `525`（`Map_House_01`）至 `675`（`Map_Office_01B` / `Map_School_01B`），经当前 `dynamicSpeed.chaseMult = 0.90` 后实际移速为 `472.5 ~ 607.5`；实测室内大图（后室 `Map_Office_01B`、顶层笼 `Map_School_01B`）空间极大，可在 M5 平衡调优期结合胜率决定是否微调 `chaseMult` 或 `carryMult`。
2. **`Map_Farm_02B` 钉耙攻击范围**：`BP_Exterminator.cpp:L12718-12732` 证实钉耙（`LastAttackType=2`）为 `RightHandAttackSocket` 前向 `200 cm` 胶囊扫掠、`TraceRadius = 140 cm`，相比徒手判定更长更宽，但前摇略长；M5 可采样对比其对局胜率。
3. **室内窄门框相机贴近**：`Map_School_01` / `Map_School_01B` / `Map_Office_02` 窄门框处 `CamToEx` 会瞬时贴近至 `76–136 cm`（属于 UE 原生防穿墙碰撞球正常行为），目前无穿模；若朋友反馈室内视野偏近，M5 可评估微调 `cameraOffsetZ` / `cameraProbeSize` 方案并交人类审批。
