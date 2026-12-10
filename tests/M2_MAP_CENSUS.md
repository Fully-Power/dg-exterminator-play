# M2 全地图覆盖 — FModel 全量 15 张可选关卡静态普查清单（Pre-Flight Census）

> 生成时间：2026-12-09  
> 数据来源：`F:\DumpsterGangTools\FModel\Output\Exports\RaccoonGame\Content\Maps\`、`BP\DataTables\Missions\DT_Missions_1Player.json`、`Heist\DT_Heist_1Player.json`、`BP\*.json`、`BP_Exterminator_Joe.cpp`、`BP_BossArenaTrigger.cpp`  
> 用途：作为 **M2（全地图覆盖）** 正式逐图双开实测与产出 `maps_support.md` 的前置资产基线（不含 `Map_Lobby` 与 `Map_Tutorial_01`）。

---

## 1. 全量 15 张可选关卡总表（13 张常规正式图 + 2 张 Boss 图）

| # | 地图名 | Mission ID | 类型 | 原版难度 | 任务数 | 常规摆动门类（`SWING_DOOR_CLASSES` 覆盖情况） | 合作大门 / 特殊门 | 灭杀员 / 铁笼 / 地洞 | 警报与机关触发源 |
|---:|---|---|---|---:|---:|---|---|---|---|
| 1 | **`Map_House_01`** | `house_1` | 常规（M1 已绿） | 20 | 5 | `BP_Door_C`(11), `BP_Door_Shed_C`(1) — 已全覆盖 | `BP_OneWayDoor_C`(1) + `Interact`(1) | `Exterm`(1), `Cage`(1), `Van`(1), `Burrow`(1) | `Mousetrap`(17), `PhysicsItem_CoOp`(6) |
| 2 | **`Map_House_01B`** | `heist_house` | 常规（Heist） | 80 | 4 | `BP_Door_C`(12) — 已全覆盖 | 无 | `Exterm`(1), `Cage`(1), `Van`(1), `Burrow`(1) | `PhysicsItem_CoOp`(2) |
| 3 | **`Map_House_02`** | `house_2` | 常规 | 60 | 4 | `BP_Door_C`(10) — 已全覆盖 | 无 | `Exterm`(1), `Cage`(1), `Van`(1), `Burrow`(1)（注：无 `BurrowController`） | `PhysicsItem_CoOp`(10), `TrapSpawn`(31) |
| 4 | **`Map_Farm_01`** | `farm_1` | 常规（M1 已绿） | 30 | 4 | `BP_FarmhouseDoor_C`(8), `BP_Door_Greenhouse_C`(3) — 已全覆盖 | `BP_BarnDoors_C`(1, CoOp), `BP_BarnLockedDoor_C`(1) | `Exterm`(1), `Cage`(1), `Van`(1), `Burrow`(1) | `MilkCow`(1), `Chicken`(11), `PhysicsItem_CoOp`(3), `TrapSpawn`(66) |
| 5 | **`Map_Farm_02`** | `farm_2` | 常规 | 60 | 5 | `BP_FarmhouseDoor_C`(4), `BP_HouseBasementDoor_C`(1) — 已全覆盖 | 无 | `Exterm`(1), `Cage`(1), `Van`(1), `Burrow`(1) | `Chicken`(4), `PhysicsItem_CoOp`(3), `TrapSpawn`(85) |
| 6 | **`Map_Farm_02B`** | `heist_farm` | 常规（Heist） | 80 | 4 | `BP_FarmhouseDoor_C`(8), `BP_Door_C`(4), `BP_HouseBasementDoor_C`(1) — 已全覆盖 | 无 | `Exterm`(1), `Cage`(1), `Van`(1), `Burrow`(1) | `Chicken`(9), `PhysicsItem_CoOp`(3), `TrapSpawn`(74) |
| 7 | **`Map_Office_01`** | `office_1` | 常规（M1 已绿） | 40 | 5 | `BP_Door_Office_01_C`(10) — 已全覆盖 | 无 | `Exterm`(1), `Cage`(1), `Van`(1), `Burrow`(1) | `SecurityMonitor`(4), `PhysicsItem_CoOp`(11) |
| 8 | **`Map_Office_01B`** | `heist_office` | 常规（Heist） | 100 | 4 | `BP_Door_Office_01_C`(12) — 已全覆盖 | 无 | `Exterm`(1), `Cage`(1), `Van`(1), `Burrow`(1) | `Trap_SecurityCamera`(7), `SecurityMonitor`(6), `PhysicsItem_CoOp`(1), `TrapSpawn`(45) |
| 9 | **`Map_Office_02`** | `office_2` | 常规 | 80 | 4 | `BP_Door_Office_01_C`(13), `BP_ToiletDoor_C`(2) — 已全覆盖 | **`BP_SecurityWingDoors_OneDoor_C`(3, CoOp)** | `Exterm`(1), `Cage`(1), `Van`(1), `Burrow`(1) | `Trap_MotionSensor`(10), `SecurityServersWaterOnly`(76), `PhysicsItem_CoOp`(14), `TrapSpawn`(77) |
| 10 | **`Map_School_01`** | `school_1` | 常规 | 40 | 4 | `BP_Door_Office_01_C`(19) — 已全覆盖 | 无 | `Exterm`(1), `Cage`(1), `Van`(1), `Burrow`(1), `MinorAICage_Frogs`(3) | `TrapSpawn`(98) |
| 11 | **`Map_School_01B`** | `heist_school` | 常规（Heist） | 90 | 5 | `BP_Door_Office_01_C`(19) — 已全覆盖 | 无 | `Exterm`(1), `Cage`(1), `Van`(1), `Burrow`(1), `MinorAI_Frog_Escaped`(6) | `Trap_SecurityCamera`(5), `SecurityServersWaterOnly`(36), `PhysicsItem_CoOp`(8), `TrapSpawn`(98) |
| 12 | **`Map_School_02`** | `school_2` | 常规 | 70 | 4 | `BP_Door_Office_01_C`(12) — 已全覆盖 | 无 | `Exterm`(1), `Cage`(1), `Van`(1), `Burrow`(1) | `FireAlarmSwitch`(4), `DestructibleWindow_FireAlarmGlass`(4), `PhysicsItem_CoOp`(4), `TrapSpawn`(93) |
| 13 | **`Map_Hideout_01`** | `hideout_1` | 常规 | 90 | 4 | `BP_Door_C`(14), `BP_Door_Hideout_C`(1) — 已全覆盖 | **`BP_HideoutDoors_C`(1, CoOp)**, **`BP_VaultDoor_C`(1, CoOp)**, `BP_OneWayDoor_DoubleDoor_C`(1) | `Exterm`(1), `Cage`(1), `Van`(1), `GarageVan`(1), `Burrow`(1), `MinorAICage_Raccoon`(8) | `AIPatrolPoints_Dog`(7), `Mousetrap`(10), `RatTrap`(8), `PhysicsItem_CoOp`(9), `TrapSpawn`(80) |
| 14 | **`Map_Hideout_02`** | `hideout_2` | **Boss 图 #1**（M2 只读评估） | 100 | 2 | `BP_Door_C`(5), `BP_HideoutDoor_Apartment_C`(1) | `BP_VaultDoor_C`(1, CoOp), `BP_BasementAudioGate_C`(1) | `Exterm`(1, **`BossHP=100`**), `Cage`(1), `Van`(1), `GarageVan_NoTires`(1), `Burrow`(1) | `AlarmLightOrchestrator`(1), `Mousetrap`(10), `PhysicsItem_CoOp`(9), `TrapSpawn`(80) |
| 15 | **`Map_Hideout_1B`** | `heist_hideout` | **Boss 图 #2**（M2 只读评估） | 100 | 2 | `BP_Door_Office_01_C`(1) | `BP_HideoutDoors_C`(1, CoOp), `BP_VaultKeyDoor_C`(1) + `Keyhole`(2) | **`BP_Exterminator_C`(1) + `BP_Exterminator_Joe_C`(1)**（**`BossHP=75`**，`BossArenaTrigger`(1), `BossNPCCloset`(2)）, `Cage`(1), `Van`(1), `Burrow`(1) | `TrapController`(1) |

> 备注：`DT_Missions_1Player.json` 中另有一条 `house_3`（`Map_House_01B`, `Disabled=True`），属于已禁用的旧测试行，正式入口由 `DT_Heist_*` 的 `heist_house` 承载。

---

## 2. 蓝图继承链与现有 Mod 覆盖静态预检

1. **全 9 种可踹摆动门类均已在 `Scripts/skills.lua` 的 `SWING_DOOR_CLASSES` 白名单中**：
   - `BP_Door_C`, `BP_Door_Office_01_C`, `BP_Door_Greenhouse_C`, `BP_Door_Shed_C`, `BP_Door_Hideout_C`, `BP_FarmhouseDoor_C`, `BP_HouseBasementDoor_C`, `BP_ToiletDoor_C`, `BP_HideoutDoor_Apartment_C`。
   - **M2 需实测核对项**：`BP_OneWayDoor_C` / `BP_OneWayDoor_DoubleDoor_C`（`Map_House_01`、`Map_Hideout_01`）在关门状态下的踹门/突破行为。
2. **全 4 种多人合作大门全部继承自 `BP_InteractableActor_C` 且默认 `IsCoOpInteractible = true`**：
   - `BP_BarnDoors_C`（`Map_Farm_01`）
   - `BP_SecurityWingDoors_C` / `BP_SecurityWingDoors_OneDoor_C`（`Map_Office_02`）
   - `BP_HideoutDoors_C`（`Map_Hideout_01`, `Map_Hideout_1B`）
   - `BP_VaultDoor_C`（`Map_Hideout_01`, `Map_Hideout_02`）
   - 现有 `Scripts/coopscale.lua:scaleCoOpInteractables()` 通过 `FindAllOf("BP_InteractableActor_C")` 精准检查 `IsCoOpInteractible == true` 进行缩放（2 人局 1 浣熊自动置为单人可开；3–4 人局降至 `N-1`），**M2 需在 `Map_Office_02` 与 `Map_Hideout_01` 实机验证缩放是否主客同步且不卡任务链**。
3. **跨图重点关注项（供 M2 逐图实测重点核查）**：
   - **`Map_House_02`**：地图内有 `BP_RaccoonBurrow_C`(1) 但无 `BP_BurrowController_C`，需实测反守门锚点与浣熊逃脱判定是否正常。
   - **`Map_Hideout_01`**：地图含 `BP_MinorAICage_Raccoon_C`(8) 与警犬 `BP_AIPatrolPoints_Dog_C`(7)，需实测：① `FindAllOf("BP_Raccoon_C")` / 抓捕是否会误扫 NPC 笼中浣熊；② `BP_HideoutDoors_C` + `BP_VaultDoor_C` 合作缩放；③ 警犬狂吠二级警报触发与楼层提示。
   - **`Map_Office_01B` / `Map_Office_02` / `Map_School_01B` / `Map_School_02`**：多楼层室内密集隔断 + 监控摄像头 / 红外感应器 / 火警开关，需重点核查室内弹簧臂防穿墙距离、三级空间警报与 `↑楼上 / ↓楼下` 楼层提示准确度。
   - **`BP_PhysicsItem_CoOp_C`**（出现在 11 张常规图中）：需确认 1v1（单浣熊）时任务表经 `ForcePlayers1` 重载后是否不再强依赖双人抬物。
   - **双 Boss 图（`Map_Hideout_02`、`Map_Hideout_1B`）**：M2 阶段仅做只读代码拆解与规则设计提案（不擅自实现），已确认 `Map_Hideout_02` 为单 Boss John（`BossHP=100`）、`Map_Hideout_1B` 为双 Boss John + Joe（`BP_Exterminator_Joe_C`，`RegisterAsMainExterminator=false`，`UseRakeGadget=true`，`BossHP=75`，由 `BP_BossArenaTrigger_C` 激活）。
