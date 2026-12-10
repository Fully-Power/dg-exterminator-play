# DGExterminatorPlay 迭代回归日志（ITERATION_LOG）

> **格式规范**：每条版本记录限 **10 行以内**，仅写事实（主题、已证实根因、改动文件、验证结果、证据路径），禁用营销修饰词。超过 10 条时将旧记录归档至 `tests/archive/`。  
> **历史归档**：`v0.69` – `v1.3.3` 完整原始记录位于 `tests/archive/ITERATION_LOG_v069_v133.md`；`v1.01–v1.1.0` 五项工程改进台账位于 `tests/archive/V110_REFACTOR_PROGRESS.md`。

---

## v1.3.0 (proto=110) — 2026-12-10 T07 单 Boss 图 `Map_Hideout_02` 1vN 原型
- 主题：新增第 26 脚本 `Scripts/bossfight.lua`，为单 Boss 图 `Map_Hideout_02` 启用 1vN 对抗（`VaultDoor` 缩放、Boss HP 按敌方人数 `60/90/120`、`bossP2` 移速、禁自拾炸药、战败冻结等撤离），并按活跃世界 `PlayerArray` 修复同图重开慢接管（`filterArrivalPCsByWorld`）。
- 改动：`Scripts/{bossfight,config,coopscale,puppet,client,skills,lobbyflow,main}.lua`，`tests/{verify_v130_boss_hideout02.ps1,DualAutoQA/Scripts/main.lua}`。
- 验证：`verify_v130_boss_hideout02.ps1` 10/10 PASS + 黄金烟雾 14/14 PASS，0 Lua 异常，0 新增 `.dmp`，4 张截屏已核验；推送 `v1.3.0-test`。
- 证据：`tests/evidence/v1.3.0/v130_boss_hideout02_20261210_135832/REPORT.md`

## v1.3.1 (proto=110) — 2026-12-10 T07b 双 Boss 图 `Map_Hideout_1B` 顺序接力 1vN
- 主题：扩展 `bossfight.lua` 与 `puppet/client`，为 `Map_Hideout_1B` 实现 John (`50/75/100 HP`) 战败 `0.65s` 后无缝接力至 Joe (`45/70/90 HP`)，保留双钥匙门 `req=2/2` 并压制 66% 衣柜提前触发（`WatchMainBossHP -> 0`）。
- 改动：`Scripts/{bossfight,config,coopscale,puppet,client,skills,lobbyflow,previewpresets,previewcam}.lua`，`tests/{verify_v131_boss_hideout1b.ps1,DualAutoQA/Scripts/main.lua}`。
- 验证：`verify_v131_boss_hideout1b.ps1` 9/9 PASS + 黄金烟雾 14/14 PASS，0 Lua 异常，0 新增 `.dmp`，4 张截屏已核验；推送 `dev` (`v1.3.1-beta`)。注：本次涉及双端接力，历史遗留未升 `proto`，已在 `v1.3.4` 补升至 `111`。
- 证据：`tests/evidence/v1.3.1/v131_boss_hideout1b_20261210_143509/REPORT.md`

## v1.3.2 (proto=110) — 2026-12-10 T08 常规图特色机制适配巡检
- 主题：新增 `config.mapFeatures` 5 开关：支持 `BP_OneWayDoor_C` / `BP_OneWayDoor_DoubleDoor_C` 踹门，隔离监控/红外/警犬对隐藏 `driverPawn` 假警报（保留真浣熊报警），补齐谷仓大门/安保大门/学校火警警报；修复 `pc2_qa_poller.ps1` BOM 与正则缺陷。
- 改动：`Scripts/{config,skills,alerts}.lua`，`tests/{verify_v132_map_features.ps1,DualAutoQA/Scripts/main.lua,pc2_qa_node/pc2_qa_poller.ps1}`。
- 验证：`verify_v132_map_features.ps1` 10/10 PASS（跨 5 图 6 轮）+ 黄金烟雾 14/14 PASS，0 Lua 异常，0 新增 `.dmp`，4 张截屏已核验；推送 `dev` (`v1.3.2-beta`)。
- 证据：`tests/evidence/v1.3.2/v132_map_features_20261210_150101/REPORT.md`

## v1.3.3 (proto=110) — 2026-12-10 T09 多人局动态平衡曲线（后续调参待真人 CSV）
- 主题：新增第 27 脚本 `Scripts/balance.lua` 与 `config.multiBalance`：1v1 保持 `1.00x`，1v2/1v3 按敌方人数调整移速、技能冷却、捕鼠夹上限（1v3 允许 4 枚）与反守门宽限，仅剩 1 名自由浣熊时收敛 75% 回 1v1；新增 `dgex balance`。
- 改动：`Scripts/{balance,config,puppet,client,anticamp,tactical,telemetry,main}.lua`，`tests/{verify_v133_balance.ps1,DualAutoQA/Scripts/main.lua}`。
- 验证：`verify_v133_balance.ps1` 4 实例 9/9 PASS（1v3 / 尾盘收敛 / 客机对等 / 实时掉线切 1v2）+ 黄金烟雾 14/14 PASS，0 Lua 异常，0 新增 `.dmp`，3 张截屏已核验；推送 `dev` (`v1.3.3-beta`)。注：保留此基线不回退，后续调参冻结至积累真人对局 CSV 后再议。
- 证据：`tests/evidence/v1.3.3/v133_balance_20261210_152405/REPORT.md`

## v1.3.4 (proto=111) — 2026-12-10 Match 1 联机实测修复 + 原生 V 轮盘 + 大厅 Boss 直通
- 主题：修复实测 6 项问题（屏蔽灭杀员端 `UI_LastPlayerLeft_C`、独立 `UI_DamageIndicator_C` 修复方向弧被每帧 `DeAggro` 清除、恢复拾取弯腰蒙太奇、关灯静步 `ninjaSocks` + 震动归零 + 隐藏驱动者 `VisibilityBasedAnimTickOption=4`、新增 `emotewheel.lua` 第 28 脚本适配原生 `V` 轮盘 8 槽并改绑布夹至 `C` 键、大厅 `0` 菜单新增 `4/5` 免存档直通单/双 Boss 关）；协议号 `110 -> 111`。
- 根因（已证实）：`BP_Raccoon::ReceiveTick` 每帧 `DeAggro()` 在 60ms 内销毁指示器且 `AddToViewport` 内 `Construct()` 重置颜色；`BP_GameState::AlertLastRaccoonIfNecessary` 将灭杀员隐藏驱动者计为最后 1 只未抓浣熊；原版 `V` 绑定 `Emote Wheel` 与旧布夹冲突而 `C` 键空闲。
- 审查：独立 Codex `-Mode Review` 捕获 4 项缺陷（UE 5.8 枚举值 `4`、换图冻结前清理 UI、空槽 4–8 选区宽限期、Boss 直通失败回滚）并全部修复。
- 改动：`Scripts/{config,stealth,alerts,skills,exterm_body,lobbyflow,emotewheel,hints,travelguard,puppet,client,main}.lua`，`tests/{DualAutoQA/Scripts/main.lua,verify_v134_playtest_fixes.ps1}`。
- 验证：`verify_v134_playtest_fixes.ps1` 27/27 PASS（3 轮独立主/客机 + 大厅直通 `Map_Hideout_02`/`Map_Hideout_1B` + 进度存档零改动 + 0 Lua 异常 + 0 新增 `.dmp`），`Shot ShowUI` 已核验青/橙弧与 8 槽中文 `V` 轮盘；推送 `dev` (`v1.3.4-beta`)。
- 证据：`tests/evidence/v1.3.4/v134_playtest_fixes_20261210_170319/REPORT.md`

## v1.3.5 (proto=111) — 2026-12-10 修复 V 轮盘左键确认与 H/G 客机浣熊联机踢飞
- 主题：修复 Match 2 实测 2 项 P1（`V` 表情轮盘左键点选动作无响应；`H` 踢客机浣熊及 `G` 暴怒甩飞在联机下无位移）。
- 根因（已证实）：原版 `V` 轮盘依赖左键 `Pickup Item / Stand` 确认选区（`BP_Raccoon.cpp:L2888`），被 `inputblock.lua` 与 `main.lua` 光标判断双重拦截；`skills.lua` 在服务端直接调 `LaunchCharacter` 不复制到远程客机浣熊，原生可靠 RPC 为 `OC_LaunchCharacter_Int`（`BP_Raccoon.cpp:L25936`）。
- 改动：`Scripts/{config,emotewheel,main,dualtest,skills}.lua`，`tests/{DualAutoQA/Scripts/main.lua,verify_v135_wheel_and_kick.ps1}`；新增开关 `nativeEmoteWheelLeftClick = true`、`skills.useReplicatedKickLaunch = true`、`skills.kickStunSec = 0.0`（待人类确认后再决定是否启用眩晕）。
- 审查与验证：独立 Codex `-Mode Review` 无 Blocker/High；`verify_v135_wheel_and_kick.ps1` 3 轮独立双开 12/12 PASS（主/客机 `V` 轮盘左键选空槽 5 与死区取消、0 误挥，`OC_LaunchCharacter_Int` 在客机与房主端实测瞬时水平初速均达 `850 cm/s`，0 Lua 异常，0 新增 `.dmp`）；推送 `dev` (`v1.3.5-beta`)。
- 证据：`tests/evidence/v1.3.5/v135_wheel_and_kick_20261210_182206/REPORT.md`
- 好友发布（2026-12-10 21:45）：经人类明确确认，通过 `publish_gitee.ps1` 将 `v1.3.5`（28 脚本，224.2 KB，`SHA-256=E453E20D...051EA8`）发布至 `master`（`dist/scripts_latest.zip` + `latest.json`），安装器 5/5 沙盒通过且公网免登录回拉校验一致。

## v1.3.6 (proto=112) — 2026-12-10 Match 3 四人联机实测 3 项 P1 修复
- 主题：修复 4 人局 `Map_School_02` 真机实测 3 项 P1（客机灭杀员开局半身陷地走不动；瞄准浣熊投掷打不到；前进居中但按左右人物偏离屏幕中心），协议号 `111 -> 112`（保留对旧 `proto=111` 客/主兼容）。
- 根因（已证实）：① `clientReady` 握手期客机未锁速且房主未重发上抬 `Warp`，同帧重挂 `RelZ=5.6` 延迟 `1.07s` 期间小胶囊走上台阶触发误判 `alreadyLifted=true` 导致在 `myZ=203.9`（低 `32.5cm`）放大胶囊陷地；② 自由投掷强加 `+12°` 抬头与 `vel.Z>=320` 全程高飞 18m，原版 AI `Server_ThrowItem` 存在 `+50cm` 过顶与 `±40cm` 散射，且游戏实测物理重力为 `3920 cm/s²`（4 倍标准重力），长柄物在帧 0 腰侧 `RightHandNull` 脱手会自撞灭杀员；③ 客机误触邻键 `U` 触发 `puppet.detach` 无条件 `inputblock.restore()`，且 `SpringArm` 原生 `CameraLag`（高速 `825–1211 cm/s` 横移滞后 `25–55cm`）及 `RelativeLocation`/`SocketOffset`/`bOrientRotationToMovement` 缺少每帧阈值守卫。
- 改动：`Scripts/{config,main,exterm_body,puppet,client,skills}.lua`，`tests/{DualAutoQA/Scripts/main.lua,verify_v136_live_bugs.ps1}`；新增开关 `reliableClientCapLift=true`、`skills.ballisticThrow=true`、`skills.throwSpeed=3200.0`、`skills.throwGravity=3920.0`、`skills.throwIgnoreSelfCollision=true`、`lockCameraCenter=true`。
- 审查与验证：独立 Codex `-Mode Review` 捕获 1 项 Blocker（握手期灭杀员失效跳过 `MaxWalkSpeed` 恢复）与 4 项边界问题并全部修复；黄金烟雾 `Map_Farm_01` 14/14 PASS + `9Z_SteamDirUntouched` PASS；`verify_v136_live_bugs.ps1` 在 `Map_School_02` 累计多轮独立实测确认 `hostLiftWarp` `0.04~0.08s` 精准站立 `myZ=236.5/exZ=242.0`、3.5m/6m（`SM_crutch_001`）/12m 无锁自由投掷全数直接击倒、横移偏心 `<=0.5cm` 与污染自愈、`U`/`stop` 后左键保持锁定，0 Lua 异常，0 新增 `.dmp`；推送 `dev` (`v1.3.6-beta`)。
- 证据：`tests/evidence/v1.3.6/v136_smoke_final_20261210_234934/GOLDEN_SMOKE_REPORT.md`、`tests/v136_live_bugs_20261210_235458/summary.txt`、`tests/v136_live_bugs_20261210_232837/round_1/client_shot_ScreenShot00000.png`
