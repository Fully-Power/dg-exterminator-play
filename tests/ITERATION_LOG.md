# DGExterminatorPlay 迭代回归日志（ITERATION_LOG）

> 遵循北极星目标与硬性红线：每轮只改一个主题，先用日志/源码证实根因，再改动并执行双开矩阵回归；仅推 `v<版本>-test` / `v<版本>-rc` 分支，不触碰 `master` 与 `latest.json`。

---

## v0.69（基线摸底 — 2026-12-08）
- **里程碑**：M1 前导摸底
- **主题**：搭建同机双开 + `HighResShot` 自动 QA 探针，摸底 1v1 客机灭杀员全链路
- **已证实问题清单**：
  1. **[P1-1 已证实] 客机灭杀员双腿半陷地板**：`client.lua:L1121` 在 `initRelZ < 45.0` 时提前走热重载分支放大胶囊体（`24 -> 134.4`）且未上抬 `myPawn.Z`，导致客机 `myZ=676.2` 卡死在木地板下方 `110 cm`（`sinkCm ≈ 110 cm`）。
  2. **[P1-2 已证实] 客机关闭手电筒后光束未灭**：`BP_Exterminator.cpp:L1092-1093, L2793-2798, L7906-7934` 证实 `HideUnhideFlashlight` 仅隐藏 `Flashlight` 网格，且 `skills.lua:L383/L388` 每次 `playSyncedMontage` 硬编码 `HideFlashlight=false` 强制把手电重新打开；`FlashlightLight`（`USpotLightComponent`）未同步关闭。
  3. **[P1-3 已证实] 近距攻击 `AttackFallback` 双重击飞**：`skills.lua:L635-639` 在手动调用 `KnockOutRaccoon(420.0)` 后紧接着播放 `Anim_Exterm_UpperSlap_Montage`，后者内置 AnimNotify（`BP_Exterminator.cpp:L12805-12821`）对已布娃娃化的浣熊二次施加 `1900.0` 向上冲量，将其轰飞 `19 m`（抛高 `9 m`）。
  4. **[P1-4 已修复] `main.lua` `dgex` 控制台命令解析失效**：UE4SS v4.0.0 回调第一参数为完整命令串，已改为优先读取 `params` 并在回退路径剥离首词 `"dgex"`。
- **证据路径**：`C:\Users\Administrator\.gemini\antigravity\brain\79bf1391-1990-4507-a79b-638867282a9d\dual_qa_report.md`、`qa_01_lobby.png` ~ `qa_06_after_retry.png`

---

## v0.70（M1 P1-1 修复 — 2026-12-08）
- **主题**：修复客机灭杀员双腿半陷地板（P1-1）
- **根因（已证实）**：`client.lua:L1121` 在初次接管时，若 `exterm.RelativeLocation.Z` 尚未同步完成（`< 45.0`）会误入热重载分支，未经房主抬升即在原地 `Z=676.2` 放大本地胶囊体（`24.0 -> 134.4`），使胶囊底部卡进地板 `110 cm` 并通过 `ServerMove` 把双端压死在 `myZ=676.2 / exZ=681.8`（`sinkCm ≈ +110 cm`）。
- **改动文件**：`Scripts/config.lua`（`0.69 -> 0.70`）、`Scripts/client.lua`（仅在本地胶囊已放大 `>= 80` 时走热重载分支；严格保留 Host-First 握手、`serverLift` 优先与 `initRelWasLow` 防误触发，完成同步时执行一次性上抬并清零 `Velocity.Z`）、`Scripts/puppet.lua`（`clientReady` 上抬后 `ForceNetUpdate` 加速复制到客机）、`Scripts/main.lua`（新增 `dgex emote [1-8]` 控制台命令）。
- **回归结果**：
  - `deploy.ps1 -NoZip`：14/14 `[OK]`，SHA-256 100% 匹配
  - `tests\run_matrix.ps1 -Mode CapZ -Roles Client -Maps Map_House_01 -Repeat 3`：**连续 3/3 PASS**
  - 修复前：`myZ=676.2`, `exZ=681.8`, `sinkCm ≈ +110 cm`（双腿膝盖以下陷进木板）
  - 修复后（3 轮一致）：`myZ=786.5`, `exZ=792.1`, `relZ=5.6`, `floorZ=650.0`, **`sinkCm=-2.2 cm`**，`ArmLen=400.0`, `CamToEx=412.1`，`DMP=0`, `HostErr=0`, `ClientErr=0`, `[VersionCheck] proto=70` 一致；肉眼复查实机截图双靴稳踩露台木板，零陷地、零悬空。
- **证据路径**：`tests\evidence\v0.70\v070_p1_capz_20261208_223205\`（含 `SUMMARY.md`、3 轮 `shot_01_takeover_camcap.png` 与双端 `UE4SS.log`）


---

## v0.71（M1 P1-2 修复 — 2026-12-08）
- **主题**：修复关闭手电筒后光束仍亮、动作蒙太奇结束复亮及主客跨端灯光不同步（P1-2）
- **根因（已证实）**：
  1. `BP_Exterminator.cpp:L7932` 的 `HideUnhideFlashlight(Hide)` 仅对 `Flashlight` 静态网格调用 `SetHiddenInGame(Hide, true)`，UE5 中 `USpotLightComponent* FlashlightLight` 不受 `bHiddenInGame` 熄灭控制，需显式 `SetVisibility(false)` / `SetIntensity(0.0)`（同原版 `L12339` / `L14247`）。
  2. `BP_Exterminator.cpp:L2793-2798` 与 `L47152` 在任意蒙太奇结束时无条件调用 `HideUnhideFlashlight(false)`，且 `skills.lua:L383/L388` 的 `playSyncedMontage` 硬编码 `HideFlashlight=false`，导致使用暴怒/攻击/动作等技能后关掉的手电立即重新点亮。
  3. `HideUnhideFlashlight` 是非复制本地函数，房主开关手电时客机浣熊端不会同步熄灭/点亮。
- **改动文件**：`Scripts/config.lua`（`0.70 -> 0.71`，新增 `syncFlashlightVisual = true` 开关）、`Scripts/skills.lua`（新增 `applyFlashlightVisual`、`enforceFlashlightDrift`、`broadcastFlashlightState`、`installFlashlightHooks`，统一控制 `Flashlight` 与 `FlashlightLight` 的 `Visibility/HiddenInGame/Intensity`，利用原生 `MC_PlayMontageAnimation` 魔数 `PlayRate=-991/-992` 可靠广播至全员，`HideUnhideFlashlight` 后置钩子防止蒙太奇结束复亮，`playSyncedMontage` 透传期望手电隐藏状态）、`Scripts/puppet.lua`（接管/退出恢复手电、同步循环轻守卫）、`Scripts/client.lua`（客机灭杀员与客机浣熊观察者双路径安装钩子与漂移轻守卫）、`tests/run_matrix.ps1`（修正逗号分隔参数解析）。
- **回归结果**：
  - `deploy.ps1 -NoZip`：14/14 `[OK]`，SHA-256 100% 匹配
  - `tests\run_matrix.ps1 -Mode Flashlight -Roles "Client,Host" -Maps "Map_House_01" -Repeat 3`：**6/6 连续 PASS（Client 3/3 + Host 3/3）**
  - 修复前（`v0.70`）：关手电 + `dgex rage` 后 `OffH/OffC` 均为 `meshVis=true meshHid=false lightVis=true lightHid=false intensity=0.5`，实机截图手电光束常亮。
  - 修复后（`v0.71` 全 6 轮一致）：关手电 + `dgex rage` 后双端均为 `meshVis=false meshHid=true lightVis=false lightHid=true intensity=0.0`，再开手电双端恢复 `meshVis=true meshHid=false lightVis=true lightHid=false intensity=0.5`；`DMP=0`, `HostErr=0`, `ClientErr=0`，`HostVer=0.71 / ClientVer=0.71`；肉眼复查 `Client` 与 `Host` 开关对比截图光束彻底熄灭/正常恢复。
- **证据路径**：
  - 修复前：`tests\evidence\v0.70\v070_p1_flashlight_before_20261208_224030\`
  - 修复后：`tests\evidence\v0.71\v071_p1_flashlight_20261208_224340\`
- **Gitee 测试分支**：`v0.71-test`（commit `048ec5e8`）

---

## v0.72（M1 P1-3 修复 — 2026-12-09）
- **主题**：修复近/中距原生攻击蒙太奇 16ms 自杀、`AttackFallback` 与空挥双重击飞隐患，并验证倒地抓捕 / 入笼 / 1v1 自救后再抓全链路（P1-3）
- **根因（已证实）**：
  1. `puppet.lua:L3082` 的自动踢击清理守卫（`S.kickWindowTicks <= 0 and mName:find("attackkick")`）在玩家主动发动原生 `Server_AttemptToAttackRaccoon` 并成功播放 `Anim_Exterm_AttackKick_Montage` 后的下一个 16ms 帧立即调用 `Montage_Stop` + `MC_InterruptMontage`，把 186~310cm 中距攻击直接抹杀为零伤害空挥，并迫使 `<=185cm` 贴脸攻击落入 `AttackFallback` 兜底。
  2. `skills.lua:L636-642` 的 `AttackFallback` 在已调用 `KnockOutRaccoon(420.0)` 后紧接着播放 `Anim_Exterm_UpperSlap_Montage`，其内置 AnimNotify 触发 `HandleExterminatorDamageTrace()`（`LastAttackType=0`）对已倒地浣熊施加第二次 `1900.0` 向上冲量；同时 `LastAttackType=255` 为非法枚举值被 UE4SS 忽略，应设为有效枚举 `e_ExterminatorAttackType::e_MAX = 4`（命中 `BP_Exterminator.cpp:L12569 -> return` 跳过二次伤害判定）。
  3. `skills.lua:L547-555` 将 `CurrentlyTargetedActor = exterm` 写在 `ctrl:ClearTargetActor_Int(true)` 之前且未在 `Server_AttemptToAttackRaccoon` 前确保 `HasTarget=true`（`BP_Exterminator.cpp:L6376`）。
- **改动文件**：`Scripts/config.lua`（`0.71 -> 0.72`，新增 `preventAttackDoubleHit = true` 开关）、`Scripts/puppet.lua`（新增 `S.attackWindowTicks = 65` 白名单保护玩家主动触发的 `Anim_Exterm_AttackKick_Montage`）、`Scripts/skills.lua`（攻击前及 `ClearTargetActor_Int` 后保障 `CurrentlyTargetedActor = exterm`、`[AttackDiag]` 增加 `playAfter/los/canAtk/jail/gadget` 门控遥测、`GrabFallback` 支持 `extraRange`、`AttackFallback` 与空挥蒙太奇期间临时置 `LastAttackType = 4` 并 650ms 恢复）。
- **回归结果**：
  - `deploy.ps1 -NoZip`：14/14 `[OK]`，SHA-256 100% 匹配
  - Host 战斗回归（`v072_p1_combat_3x_final` + `v072_p1_combat_6x`）：**连续 6/6 全绿**（`接管 / 攻击 nativeNoFallback / 抓起倒地浣熊 / 入笼 / 1v1 自救后再抓` 全 PASS）
  - Client 战斗回归（`v072_p1_combat_client_3x_allgreen`）：**连续 3/3 全绿（15/15 格子全 PASS）**；`AttackFallback` 触发次数由修复前必触降至 **0 次（100% `nativeNoFallback`）**，`DMP=0`, `HostErr=0`, `ClientErr=0`, `[VersionCheck] proto=72` 一致；肉眼复查 `shot_05_grab_carry.png` 与 `shot_06_caged.png` 确认双脚稳踩地面、扛人/入笼画面清晰无穿模无悬空。
  - **P2 数值观察（未擅自改动，留待 M1 里程碑汇报请人类拍板）**：`BP_Exterminator.cpp:L12805-12821` 与 `BP_Raccoon.cpp:L3415-3467` 证实原版单次原生攻击默认以 `LaunchPower = 1900.0`（乘 `2 * 4.5 = 9x`）击飞浣熊 ~12–20m（腾空 ~1.8s，位于 `3.25s` 眩晕窗口内），属于原版物理特性。
- **证据路径**：
  - Host 6/6：`tests\evidence\v0.72\v072_p1_combat_3x_final_20261208_232524\`、`tests\evidence\v0.72\v072_p1_combat_6x_20261208_233138\`
  - Client 3/3：`tests\evidence\v0.72\v072_p1_combat_client_3x_allgreen_20261209_003036\`
  - **M1 全量 0ms 回归（84/84 全绿，6/6 局 PASS）**：`tests\evidence\v0.72\m1_v072_full_allgreen_20261209_011723\`（`DMP=0`, `HostErr=0`, `ClientErr=0`, `[VersionCheck] proto=72` 一致；肉眼复查三图截图零陷地/零穿模）
- **Gitee 测试分支**：`v0.72-test`（HEAD `8e86b879`）

---

## v0.73（M1 连续第 2 个全绿版本 + P3 原版结算日志/HUD 补齐 — 2026-12-09）
- **主题**：补齐 1v1 二次入笼等原版立即结算场景下的 `[MatchEnd]` 日志与 HUD 通知（P3），并完成 M1 连续第 2 个版本的完整 84 格 `0ms` 全绿验收
- **根因（已证实）**：`coopscale.lua:L898-908` 此前在检测到原版 `CaptureRaccoon` 已提前将 `gs.RaccoonsLostTheLevel` 或 `gs.RaccoonsWonTheLevel` 置为 `true` 时直接静默返回，未输出 `[MatchEnd]` 结算日志或 HUD 胜负横幅。
- **改动文件**：`Scripts/config.lua`（`0.72 -> 0.73`，新增 `logNativeMatchEnd = true` 开关）、`Scripts/coopscale.lua`（首次检测到 `nativeWon / nativeLost` 时记录 `[MatchEnd] 检测到原版胜负结算已生效 (won=..., lost=...)` 并推送对应胜负 HUD 提示）。
- **回归结果**：
  - `deploy.ps1 -NoZip`：14/14 `[OK]`，SHA-256 100% 匹配
  - **M1 全量 `0ms` 回归矩阵（`m1_v073_full_allgreen`）**：**84/84 格子（6/6 局：`{Host, Client} × {Map_House_01, Map_Farm_01, Map_Office_01} × 14 场景`）100% 全绿 PASS**；6/6 局均触发 `[MatchEnd] 检测到原版胜负结算已生效 (won=false, lost=true)` 与 `RaccoonsWinThisLevel ok=true`；`DMP=0`, `HostErr=0`, `ClientErr=0`, `[VersionCheck] proto=73` 一致；肉眼复查三张地图实机截图零陷地、零穿模、零悬空；120ms 格子标记「待 clumsy 就绪」。
- **证据路径**：`tests\evidence\v0.73\m1_v073_full_allgreen_20261209_012842\`（含 `SUMMARY.md`、6 局 48 张双屏对比截图与 12 份双端 `UE4SS.log`）
- **Gitee 测试分支**：`v0.73-test`（HEAD `93aefbf9`）

---

## v0.73（M1 `120ms + 1%` 丢包补齐 + M2 启动前置就绪 — 2026-12-09）
- **主题**：修复本机 `clumsy` 驱动 `code:31` 并补跑 M1 完整 84 格 `120ms + 1%` 丢包回归（零代码回归）；完成 M2 全量 15 张地图 FModel 静态普查与 `MapAudit` 自动化测试脚手架升级
- **关键工程事实（已证实）**：
  1. `F:\DumpsterGangTools\clumsy\` 原随包自带的 2019 年 `WinDivert 2.2.0` 驱动在 Windows 10 22H2 (19045) 上触发 `StartService FAILED 31 (ERROR_GEN_FAILURE)`，升级为官方签名 `WinDivert v2.2.2`（原文件备份于 `backup_220\`）后恢复正常；且 `clumsy 0.3` 须正常显示窗口触发 IUP `SHOW_CB` 自动开始过滤，过滤条件严格限定为 `outbound and loopback and (udp.DstPort == 7777 or udp.SrcPort == 7777)`（实测非 7777 端口 `0.1ms / 0%` 丢包零影响）。
  2. `run_matrix.ps1` 集成 `-NetProfile 0ms|120ms`（`--lag-time 60 --drop-chance 1.0` 双向，在 `try/finally` 中安全启停并校验 `Started filtering`）与 `-Mode MapAudit` / `-MapPreset M1|M2New10|M2Regular13`；`DualAutoQA` 新增 `STATUS` 内 `PingMs` 实测采集、`MAP_SCAN`（全 16 类门/合作门缩放/笼与地洞坐标/警报源）与 `TEST_FLOOR_ALERT`（`↑楼上` 楼层警报端到端验证）。
- **回归结果**：
  - **M1 完整 `120ms + 1%` 丢包回归矩阵（`m1_v073_120ms`）**：**84/84 格子（6/6 局）一次 100% 全绿 PASS**！实测游戏内平均 Ping **`148.2–165.9ms`**（丢包重传峰值 `318ms`），`netComp` 远程攻击距离补偿（`extraRange=36–38cm`）与 `[Predict]` 挥击本地预测对齐（`0.02s -> 0.16–0.18s`）均自动生效；`DMP=0`, `HostErr=0`, `ClientErr=0`, `[VersionCheck] proto=73` 一致；肉眼复查三图 120ms 实机截图零陷地/零穿模。至此 **M1 完整 168/168（`0ms` 双版全绿 + `120ms+1%` 全绿）零缺口完结**。
  - **M2 `MapAudit` 脚手架冒烟验证（`Host@Map_Farm_01`）**：**17/17 全绿 PASS**（含 `笼子与地洞`、`合作大门缩放` 主客双向镜像 `BP_OneWayDoor_BarnDoor_C_0(isCoop=false,needCust=true,cust=1)`、`楼层警报 ↑楼上`）。
- **新增/更新测试文件（未改 Mod `Scripts/`，版本号保持 `v0.73`）**：`tests/run_matrix.ps1`、`tests/DualAutoQA/Scripts/main.lua`、`tests/M2_MAP_CENSUS.md`
- **证据路径**：
  - M1 `120ms + 1%` 84/84 全绿：`tests\evidence\v0.73\m1_v073_120ms_20261209_073830\`
  - M2 `MapAudit` 17/17 冒烟：`tests\evidence\v0.73\m2_harness_smoke_host_20261209_075308\`
  - 全量 15 图 FModel 静态普查：`tests\M2_MAP_CENSUS.md`

---

## v0.74（M2 P1-1 修复：`[TravelGuard]` 60.7s 客机换图冻结 — 3/3 连续 PASS — 2026-12-09）
- **主题**：修复客机在 `Map_Farm_02 / Map_Farm_02B`（及任意关卡 SeamlessTravel）换图后被 `[TravelGuard]` 冻结 `60.7s` 导致无法激活客机伴随模式的 P1 缺陷
- **根因（已证实）**：`Scripts/puppet.lua:L2948, L3827, L3877` 三处均调用 `FindFirstOf("BP_GameState_C")`。UE5 SeamlessTravel 后，旧关卡（如 `Map_Lobby`）的 `BP_GameState_C`（其 `TravelCommitted=true`）在 `GUObjectArray` 中位于新关卡实例之前且会存活至默认 GC 周期（`60.0–61.1s`），导致 `pollSeamlessTravelResume()` 持续命中旧 `TravelCommitted=true` 对象、使客机 `_G.DGEX_MAP_LOADING` 卡死长达 `60.7s` 错过整局接管。
- **改动文件**：`Scripts/config.lua`（`0.73 -> 0.74`，新增 `useWorldGameStateForTravel = true` 开关）、`Scripts/puppet.lua`（新增 `getActiveWorldGameState()` 通过 `util.findLocalPC():GetWorld().GameState` 直接获取当前活跃世界的 `BP_GameState_C`，替换全部三处 `FindFirstOf("BP_GameState_C")`）。
- **回归结果**：
  - `deploy.ps1 -NoZip`：14/14 `[OK]`，SHA-256 100% 匹配
  - `Client@Map_Farm_02 / Map_Farm_02B / Map_Farm_02` 连续 3 局验证（`v074_p1_travelguard_3x`）：**6/6 次 SeamlessTravel 全部由 `60.7s` 降至 `5.0s` 自动恢复**，3/3 次客机接管细胞全 PASS（`sinkCm=-2.2cm`, `ArmLen=400.0`, `[VersionCheck] proto=74` 一致，`DMP=0 / HostErr=0 / ClientErr=0`），其中 `Client@Map_Farm_02` 2/2 局 **17/17 全绿**（注：`Client@Map_Farm_02B` 接管/手电/踢门/投掷/重试/退回再进全 PASS，仅因 `heist_farm` 灭杀员手持钉耙 `EquippedGadget=1` 挥击前摇长于 QA 320ms 采样点）。
- **证据路径**：
  - 修复前：`tests\evidence\v0.73\m2_batchA_5maps_20261209_080732\Client_Map_Farm_02_r1\`（`耗时 60.7s`）
  - 修复后：`tests\evidence\v0.74\v074_p1_travelguard_3x_20261209_084223\`（6/6 次 `耗时 5.0s`）
- **Gitee 测试分支**：`v0.74-test`（HEAD `5e93806d`）

---

## v0.75（M2 P1-2 修复：初始睡眠灭杀员唤醒与手电同步 — 4/4 连续 PASS — 2026-12-09）
- **主题**：修复 `Map_House_01B`（圣诞屋）与 `Map_Hideout_01` 开局灭杀员处于 `e_ExterminatorStates::Asleep (0)` 睡眠态，导致水平悬空飘浮、打呼/Zzz 粒子残留、镜头被挡（`CamToEx=135cm`）及手电被强制隐藏的 P1 缺陷
- **根因（已证实）**：`BP_Exterminator.cpp:L7911-7932`、`L46677` 与 `L10144` 证实两张图开局灭杀员默认处于 `Asleep (0)` 态，播放睡眠动画并使 `HideUnhideFlashlight(false)` 被睡眠分支截断而保持手电不可见。
- **改动文件**：`Scripts/config.lua`（`0.74 -> 0.75`，新增 `wakeSleepingExtermOnTakeover = true` 开关）、`Scripts/puppet.lua`（新增 `wakeUpExterminatorIfAsleep()`，接管时调用 `SetExterminatorStates_Int({}, false, true)` + `HandleStateChanges()` + `SetExterminatorAsleepStirred_Int(false)` + `HandleExterminatorAsleepInteract(false)` + `HideUnhideFlashlight(false)` + `MC_InterruptMontage(0.1)`，销毁 `SnoringSound`/`SleepyZzzParticle`，清零 `ctrl.IsExterminatorAsleep` 与 `AnimBP_Human.Asleep/Stirred` 并 `ForceNetUpdate()`）、`Scripts/client.lua`（`enterClientMode` 镜像唤醒并在动画守卫中保持 `animInst.Asleep = false`）。
- **回归结果**：
  - `deploy.ps1 -NoZip`：14/14 `[OK]`，SHA-256 100% 匹配
  - `v075_p1_wakeup_4x`（`{Host, Client} × {Map_House_01B, Map_Hideout_01}`）：**4/4 唤醒/手电/视角细胞连续 PASS**；其中 `Host@Map_House_01B`、`Host@Map_Hideout_01`、`Client@Map_Hideout_01` 三局 **17/17 全绿**（`Client@Map_House_01B` 唤醒/手电/视角/踢门/投掷/抓捕入笼均 PASS，复抓暴露与 `Map_Farm_02B` 同源的 P1-3）；`DMP=0`, `HostErr=0`, `ClientErr=0`, `[VersionCheck] proto=75` 一致；肉眼复查修复前后截图：站姿端正、无 Zzz 粒子、镜头回正 `ArmLen=400 / CamToEx=407–412cm`、手电光束明亮且开关自如。
  - 同时补齐 M1 地图 `Host@Map_House_01` 与 `Host@Map_Office_01` 的 `MapAudit` 扩展 17/17 全绿（`m2_v075_close_m1audit`）。
- **证据路径**：
  - 修复前：`tests\evidence\v0.73\m2_batchA_5maps_20261209_080732\Host_Map_House_01B_r1\`、`tests\evidence\v0.73\m2_batchB_5maps_20261209_082428\Host_Map_Hideout_01_r1\`
  - 修复后：`tests\evidence\v0.75\v075_p1_wakeup_4x_20261209_085035\`、`tests\evidence\v0.75\m2_v075_close_m1audit_20261209_091222\`
- **Gitee 测试分支**：`v0.75-test`（HEAD `d07c7df2`）

---

## v0.76（M2 P1-3 修复：原生近战扫描防 driverPawn 自伤/抢位 + 正东零度瞄准保留 — 3/3 连续 PASS — 2026-12-09）
- **主题**：修复 `Map_Farm_02B` 钉耙（`EquippedGadget=1`、`LastAttackType=2`）每次挥击自伤击倒隐藏 `driverPawn` 并吞掉敌方命中，以及全图普通攻击（`LastAttackType=0`）在 `driverPawn` 偏后 1cm 时提前 `return` 导致贴脸空挥的 P1 缺陷；同时修复客机正东水平瞄准 `(Yaw=0, Pitch=0)` 在网络桥被误判为无瞄准的边界缺陷
- **根因（已证实）**：
  1. `BP_Exterminator.cpp:L12643-12831` 证实 `HandleExterminatorDamageTrace` 的 `SphereTraceMultiForObjects` 仅扫描 `ObjectTypes = [0x0 WorldStatic, 0x2 Pawn]` 且只排除 `[this]`。与灭杀员重合且 `ObjectType = ECC_Pawn(2)` 的 `driverPawn` 恒占 `OutHits[0]`：
     - `LastAttackType=1/2`（扫帚/钉耙，`Map_Farm_02B`）：直接满足 `Not_PreBool`，首帧击倒 `driverPawn`（触发 `[RagdollGuard] wasRag=true`）并加入 `AlreadyHitActors` 后直接 `return`，后续帧再次在 `OutHits[0]` 命中 `AlreadyHitActors` 继续提前 `return`，彻底吞掉位于 `OutHits[1]` 的敌方浣熊。
     - `LastAttackType=0`（普通挥击，`Map_House_01B` 等全图）：当 `driverPawn` 位于灭杀员背后 1cm 时 `GetDotProductTo <= 0.15`，直接命中 `if (!BooleanOR) return;` 导致 57cm 贴脸空挥。
  2. `Scripts/netbridge.lua:L212` 用 `|Yaw|>0.001 or |Pitch|>0.001` 作为 `sendAim=false` 哨兵，导致真实正东水平 `(0°, 0°)` 瞄准被静默丢弃（`clientAim=false`）。
- **改动文件**：`Scripts/config.lua`（`0.75 -> 0.76`，新增 `preventWeaponSelfHitDriver = true` 开关）、`Scripts/puppet.lua`（在 `setDriverGhostPhysics` 接管期保存 `S.driverSavedCapObjectType` 并将 `driverPawn.CapsuleComponent` 切为 `ECC_Vehicle (6)`——既排除在近战 `[WorldStatic, Pawn]`、物品 `[PhysicsBody]`、挡墙 `[WorldStatic]` 扫描之外，又与 `BP_Door.cpp:L2174-2180` 挥门忽略通道一致；退出接管时完整恢复原值）、`Scripts/netbridge.lua`（`sendPacket` 对真实 `(0°, 0°)` 瞄准施加 `0.005°` 微偏置保留 `clientAim=true`）。
- **回归结果**：
  - `deploy.ps1 -NoZip`：14/14 `[OK]`，SHA-256 100% 匹配
  - `Client@Map_Farm_02B` 连续 3 轮全量 `MapAudit`（`MapAudit_20261209_093144`）：**3/3 连续 17/17 全绿 PASS（51/51 格子全绿）**！
  - 修复前（`v0.75`）：单局触发 **6 次 `[RagdollGuard] wasRag=true`**（含 4/4 战斗挥击全自伤），首击 110cm 落空且 `攻击/抓起/入笼/自救后再抓` 全部 FAIL；正东攻击 `clientAim=false`。
  - 修复后（`v0.76` 全 3 轮一致）：`capObjType=2->6`，**双端 `HostRagdollGuard=0`、`ClientRagdollExit=0`**（全程 0 次自伤），全部战斗挥击 **100% 一击原生击倒（`nativeNoFallback`）+ `clientAim=true`**；`DMP=0`, `HostErr=0`, `ClientErr=0`, `[VersionCheck] proto=76` 一致；肉眼复查 `shot_01` 与 `shot_05` 截图站姿端正、手电/钉耙/扛人画面清晰无穿模无陷地。
- **证据路径**：
  - 修复前：`tests\evidence\v0.75\m2_v075_close_part1_20261209_085754\Client_Map_Farm_02B_r1\`
  - 修复后：`tests\evidence\v0.76\MapAudit_20261209_093144\`
- **M2 全地图收尾全绿验证（`v0.76`，零 Mod 改动，补齐剩余全部常规图并产出 `maps_support.md`）**：
  - `Client@Map_House_01B`：17/17 PASS（`tests\evidence\v0.76\MapAudit_20261209_093849\`）
  - `Client@Map_Office_02`：17/17 PASS（`tests\evidence\v0.76\MapAudit_20261209_094528\`，3 扇 `BP_SecurityWingDoors_C` 缩放全通）
  - `Host/Client@Map_House_02`：17/17 + 17/17 PASS（`MapAudit_20261209_101423`、`MapAudit_20261209_100159`）
  - `Host/Client@Map_Office_01B`：17/17 + 17/17 PASS（`MapAudit_20261209_100159`、`MapAudit_20261209_102734`，后室 2F 笼 Z=625 全通）
  - `Host/Client@Map_School_02`：17/17 + 17/17 PASS（`MapAudit_20261209_102156`、`MapAudit_20261209_102338`）
  - **M2 里程碑总成绩**：**13 / 13 常规正式地图全部标记为「支持」且主客双端全绿**（超额达成「至少 10 张支持并全绿」验收线），**2 / 2 Boss 地图**（`Map_Hideout_02`、`Map_Hideout_1B`）完成只读源码拆解与三套规则提案（`tests\BOSS_MAPS_PROPOSAL.md`），全量清单固化于 `maps_support.md`，全程 `0 DMP / 0 Lua 异常`、实机截图视觉验收全部通过。
- **Gitee 测试分支**：`v0.76-test`（HEAD `5b0f2acf`）

---

## v0.77（M3 P1-1 修复：4P `1v3` 关闭 FourPlayerOverridesActive、保护 MaxLobbyPlayers、消除混合胜负重复计数与客机权威人数镜像 — 连续 4/4 PASS — 2026-12-09）
- **主题**：本机 3~4 开可行性实测通过后（`400×225 @ 20fps` 4 实例 31s 稳定入局 `Players=4 / Raccoons=4`，显存 `4673/6144 MiB`，GPU 10%，`0 DMP / 0 Lua 异常`），在 `v0.76` `1v3` 三图基线扫描中发现并根治 4 项多人局人数缩放与胜负统计 P1 缺陷
- **根因（全部已证实）**：
  1. `Scripts/coopscale.lua:L70` 的 `NEGATIVE_KWS` 仅含 `"maxplayer"` 而未含 `"maxlobby"` / `"lobby"`，导致 `scanClassList` 在 4P（`1v3`）对局中将 `BP_GameMode_C.MaxLobbyPlayers` 从 `4` 误改为 **`3`**（实测日志：`[CoOpScale] 调整 BP_GameMode_C_*.MaxLobbyPlayers: 4 -> 3`）。
  2. `BP_GameState.cpp:L14001-14027` 证实 4 人进图时 `ResolveFourPlayerOverrides` 置位 `FourPlayerOverridesActive = true`（启用 `DT_4Player` 移速/警报/击倒倍率）；`Scripts/coopscale.lua:L330-341` 的 `scaleGameStatePlayers` 仅写了 `DebugForce4POff = true`，未清除 `FourPlayerOverridesActive` 且未调 `RepushCageParams()`，导致三张图 `1v3` 实测全部残留 `FourPAct=true`。
  3. `Scripts/coopscale.lua:L1007-1010 & L1075` 按 `enemyEscaped + enemyCaptured >= enemyTotal` 判胜，若单只浣熊同时存在 `Escaped?=true` 与 `HasBeenCaptured?=true` 会被重复计作 2 人（实测 `1v3` 出现 `total=3 escaped=1 captured=2` 在第 3 只浣熊仍自由时即满足 `1+2>=3` 触发计时器）。
  4. `Scripts/client.lua:L1962-1968` 的客机合作门镜像统计 `FindAllOf("BP_Raccoon_C")` 未过滤 `Default__` 且受远距裁剪/逃脱影响，未读取权威 `GameState.PlayerArray:GetArrayNum()`。
- **改动文件**：`Scripts/config.lua`（`0.76 -> 0.77`，新增 `fixMultiPlayerScaling = true` 开关）、`Scripts/coopscale.lua`（`NEGATIVE_KWS` 加入 `"maxlobby"`/`"lobby"`；`scaleGameStatePlayers` 清除 `FourPlayerOverridesActive = false` 并调用 `RepushCageParams()` 且在 `restore()` 无损还原；`checkMatchEnd` 改为按独立 `PlayerState` 统计 `enemyResolved`）、`Scripts/client.lua`（`smoothObservedExterms` 过滤 `Default__` 并优先读取 `GameState.PlayerArray:GetArrayNum()`）。
- **回归结果**：
  - `deploy.ps1 -NoZip`：14/14 `[OK]`，SHA-256 100% 匹配
  - `1v3` 目标格子 `3_人数缩放与合作大门` **连续 4/4 PASS**（`Map_Farm_01` 主机 ×2 + 客机 + `Map_Office_02` 主机）：全端 `FourPAct=false`、`noLobbyMut=True`（0 次误改 `MaxLobbyPlayers`）、全端合作大门 `cust=3` 且 3 只敌方浣熊实测激活大门进度；低显存 4 开隔离配置下 `1v3 Host @ Map_Farm_01` **12/12 全绿**、`1v3 Host @ Map_Office_02` **11/11 全绿**，`DMP=0 / UECrash=0 / LuaErr=0`。
- **证据路径**：
  - 修复前：`tests\evidence\v0.76\m3_v076_1v3_host3maps_20261209_115318\`
  - 修复后：`tests\evidence\v0.77\m3_v077_verify_farm2x_20261209_120518\`、`tests\evidence\v0.77\m3_v077_verify_office3rd_20261209_121234\`、`tests\evidence\v0.77\m3_v077_farm_lowvram_20261209_121538\`
- **Gitee 测试分支**：`v0.77-test`（HEAD `544f1ae5`）

---

## v0.78（M3 P1-2 修复 + 人类已批 Boss 过渡保护 + 单次高熵均匀随机抽选 + M3 全量 134/134 全绿 — 2026-12-09）
- **主题**：修复 `Map_Hideout_01` 因宽泛 `"hideout"` 子串被误判为非任务图跳过开局选人菜单的 P1；按人类批准加入两张 Boss 图（`Map_Hideout_02`、`Map_Hideout_1B`）过渡期自动回退原版合作保护（方案 C2 双灭杀员延至 M6 后扩展）；升级灭杀员随机抽选为 Lua 5.4 xoshiro256** 单次高熵播种消除同秒重复偏倚；完成 M3 完整 `1v2` + `1v3` 三图主客双角色全量验收矩阵
- **根因（全部已证实）**：
  1. `Scripts/puppet.lua:L2281` 的 `isMissionMapName` 误写 `lo:find("hideout", 1, true)` 返回 `false`，导致常规地图 `Map_Hideout_01` 进图后既不记录 `[ArrivalBaseline]` 也不弹 `开局模式选择:`（`v0.76` 4P 实测 `ModeMenuShown=False`）。
  2. `Scripts/puppet.lua:L2689 & L2994` 每次抽选均重设低熵单参数 `math.randomseed(os.time() + idleTickCount*97 + #players*13)`，`v0.77` 4P 24 次抽样出现同秒碰撞与 `P3=12/24`（$\chi^2=9.0$）。
- **改动文件**：`Scripts/config.lua`（`0.77 -> 0.78`，新增 `fallbackVanillaOnBossMaps = true`、`uniformRandomSelection = true`）、`Scripts/puppet.lua`（移除 `isMissionMapName` 中的 `"hideout"` 误判，仅排除 `lobby`/`mainmenu`/`travelmap`/`tutorial`；新增 `isBossMapName` 仅精确匹配 `map_hideout_02` 与 `map_hideout_1b` 并在 `tickArrivalWatcher` / `openModeMenu` 触发一次 `[BossGuard]` 提示并回退原版合作；新增 `drawUniformPlayerIdx` 单次双参高熵播种）。
- **回归结果**：
  - `deploy.ps1 -NoZip`：14/14 `[OK]`，SHA-256 100% 匹配
  - **M3 `1v2`（3P）全量矩阵**（`Map_Farm_01`、`Map_Office_02`、`Map_Hideout_01` × `{Host, Client}` 共 6 场 + 32 次随机抽选）：**6/6 场、67/67 格 100% 全绿 PASS**，3 人随机抽选 32 次分布 **`P1=10, P2=10, P3=12`**（$\chi^2=0.25$）！
  - **M3 `1v3`（4P）全量矩阵**（`Map_Farm_01`、`Map_Office_02`、`Map_Hideout_01` × `{Host, Client}` 共 6 场 + 32 次随机抽选）：**6/6 场、67/67 格 100% 全绿 PASS**，4 人随机抽选 32 次分布 **`P1=9, P2=7, P3=10, P4=6`**（$\chi^2=1.25$）！
  - **`Map_Hideout_01` 开局模式菜单修复验证**：4/4 场连续 `ModeMenuShown=True` PASS（修复前 0/2）。
  - **Boss 图过渡保护验证（`verify_boss_guard.ps1`）**：`Map_Hideout_02` ×2 + `Map_Hideout_1B` ×2 **4/4 连续 PASS**（`BossGuard=1, Menu=False, Takeover=False, Err=0/0, DMP=0`）。
  - **崩溃、异常与视觉审计**：全部 16 场实测 `DMP=0 / UECrash=0 / LuaErr=0`，全员 `[VersionCheck]` 一致 `v0.78`，3 屏/4 屏 `HighResShot 960x540` 拼接图人工视觉核对零陷地、零穿模、零悬空。
- **证据路径**：
  - 本机多开可行性：`tests\evidence\m3_feasibility_3P_20261209_105959\`、`tests\evidence\m3_feasibility_4P_20261209_110353\`
  - 修复前（`Map_Hideout_01` `ModeMenuShown=False`）：`tests\evidence\v0.76\m3_v076_1v3_host3maps_20261209_115318\1v3_Host_Map_Hideout_01\`
  - M3 全绿验收（`1v2` 67/67）：`tests\evidence\v0.78\m3_v078_full_1v2_20261209_121856\`
  - M3 全绿验收（`1v3` 67/67）：`tests\evidence\v0.78\m3_v078_full_1v3_20261209_122728\`
  - Boss 过渡保护 4/4：`tests\evidence\v0.78\boss_guard_4x_20261209_123723\`
- **Gitee 测试分支**：`v0.78-test`（HEAD `4b0f13cc`）


---

## v0.79（M4-1：大厅/结算选任务联动玩法选择 + 跨局会话记忆 + `hints.lua` 情境微提示与 `F1` 键位卡 — 3/3 连续 PASS + 1v1 28/28 全绿 — 2026-12-09）
- **主题**：落地 M4 第一阶段（人类已验收 M3 并拍板 M4 方案）：房主在大厅打开任务板或结算选新任务时顺便选玩法，跨局记忆偏好（保持纯随机不干预抽选），新增独立模块 `Scripts/hints.lua` 提供灭杀员开局核心键位速查、`F1` 一键呼出/隐藏键位卡与克制情境微提示（拾取/扛人/被扑脸）；经 Codex 交叉审查并由 Codex 完成 3 项边界漏洞与 1 项日志契约修复
- **实现与审查修复（已证实）**：
  1. `Scripts/hud.lua` 支持可选显示时长 `durationSec`、`M.hide()`、`M.isVisible()` 及覆盖序号 `M.getSeq()`；
  2. 新建 `Scripts/hints.lua`（`config.contextualHints = true` 开关），开局速查 + `F1` 键位卡（带 `cardHudSeq` 覆盖保护防误关其他提示）+ 单局限次带冷却的拾取/扛人/暴怒情境提示；
  3. `Scripts/puppet.lua` 新增纯数据跨局 `sessionPref`（零 UObject 缓存），`tickLobbyModeWatcher` 无论是否处于接管激活态均每 15 帧巡检 `pc.MissionSelect_UI` / `pc.w_RoguelikeMissions`，支持任务板打开期间随时按 `1/2/3` 切换与指定玩家（`normalizePlayerName` 统一剥离 `(房主)` 后缀，进图享 3s/8s 慢客机宽限与离房随机回退），关闭任务板时自动清空由面板触发的数字菜单；`takeoverPlayer` 保持 `已将 [...] 接管为灭杀员` 日志契约。
- **改动文件**：`Scripts/config.lua`（`0.78 -> 0.79`，新增 `lobbyModeSelection`、`rememberRoundMode`、`contextualHints` 与 `keys.helpHint = "F1"`）、`Scripts/hud.lua`、`Scripts/hints.lua`（新建）、`Scripts/main.lua`（`F1`、`dgex help/menu/num/setmode`）、`Scripts/puppet.lua`、`Scripts/client.lua`、`deploy.ps1`（脚本计数更新至 15）。
- **回归结果**：
  - `deploy.ps1 -NoZip`：15/15 `[OK]`，SHA-256 100% 匹配
  - `v0.79` 专项双开 3 轮全闭环（`verify_v079_lobby_hints.ps1 -Repeat 3`）：**3/3 连续全绿 PASS（45/45 子项全绿）**（`Open=True Rand=True Pick=True Carry=2 NoOldMenu=True Ver79=True StartHint=True F1=True Pickup=True CarryH=True RageH=True Shots=3/3 Err=0/0 DMP=0`）；肉眼抽检 `shot_03_client_carry.png` 客机拎浣熊站姿端正零陷地零穿模。
  - 标准 1v1 主客全量回归（`run_matrix.ps1 -Mode Full -Maps Map_Farm_01 -Roles Host,Client`）：**Host 14/14（`sinkCm=-2.1`）+ Client 14/14（`sinkCm=-2.2`）= 28/28 全绿 PASS**，`DMP=0 / HostErr=0 / ClientErr=0 / VersionCheck=True (v0.79)`。
- **证据路径**：
  - 3 轮专项全绿：`tests\evidence\v0.79\v079_lobby_hints_3x_20261209_143438\`
  - 主客 28/28 回归全绿：`tests\evidence\v0.79\v079_reg_final_20261209_144458\`
  - Codex 审查与修复记录：`tests\codex_runs\20261209_142905_Review_v079_review\`、`tests\codex_runs\20261209_143150_Write_v079_review_fixes\`、`tests\codex_runs\20261209_144404_Write_v079_logfix\`
- **Gitee 测试分支**：`v0.79-test`


---

## v0.80（M4-2：沿用原版到达节奏 + 灭杀员开局等待期隔离与本地地图/货车预览镜头 `previewcam.lua` — 3/3 连续 PASS + 开局在场图 17/17 全绿 — 2026-12-09）
- **主题**：落地 M4 第二阶段（完全按人类拍板并由 Codex 编写）：保留原版灭杀员到达触发节奏（绝不篡改 `StartGameCurrent` / `ExterminatorArrivalDelay`），对延迟到达图在选定对抗模式且玩家齐备后提前锁定灭杀员身份并安全隔离，通过纯本地不复制的 `CameraActor`（带 `smoothstep` 插值与零崩溃 Actor 视角降级）提供地图/货车轨道预览镜头，支持空格切机位、等待期 `F1` 查键位、警报触发自动切货车追踪视角、货车下车后无缝恢复原速并交接现有接管流程；同时不阻塞开局已在场图
- **改动文件**：`Scripts/config.lua`（`0.79 -> 0.80`，新增 `preMatchWait` 配置段与 `keys.previewNextCam = "SPACE_BAR"`）、`Scripts/previewcam.lua`（新建，Codex 编写）、`Scripts/puppet.lua`（`enterPreMatchWait` / `exitPreMatchWait` / 原始移速保护 / 货车到达无缝交接）、`Scripts/client.lua`（挂接 `OC_ExterminatorAlert` 接收 `[灭杀员备战]`/`[备战取消]`/`[备战接管]` 信号）、`Scripts/main.lua`（绑定 `SPACE_BAR` 仅在等待期切机位 + `dgex nextcam` / `dgex waitstatus`，并清理旧 `LoopAsync` 降级）、`deploy.ps1`（脚本计数更新至 16）。
- **回归结果**：
  - `deploy.ps1 -NoZip`：16/16 `[OK]`，SHA-256 100% 匹配
  - `v0.80` 专项双开 3 轮全闭环（`verify_v080_prewait.ps1 -Repeat 3`）：**3/3 连续全绿 PASS**（客机预览 `camMode=camera, anchors=4`、空格切机位、`F1` 键位卡、货车驶入自动追踪、无缝接管零陷地 `ArmLen=400.0, sinkCm=-2.2cm`、重试切换房主本地预览与取消恢复均全绿，`DMP=0 / Err=0/0 / VersionCheck proto=80`）；肉眼复查 5 组高清截屏（货车特写、铁笼俯瞰、货车侧身驶入追踪、接管室内站姿、房主夜幕大门预览）画面清晰无穿模无陷地。
  - 开局在场图回归（`run_matrix.ps1 -Mode MapAudit -Maps Map_Hideout_01 -Roles Client`）：**17/17 100% 全绿 PASS**（`sinkCm=-2.2cm`，睡眠唤醒、合作门缩放、楼层警报、重试与重连均零回归）。
- **证据路径**：
  - 3 轮专项全绿：`tests\evidence\v0.80\v080_prewait_3x_20261209_150257\`
  - 开局在场图 17/17 回归：`tests\evidence\v0.80\v080_hideout_present_20261209_150749\`
  - Codex 编码记录：`tests\codex_runs\20261209_145041_Write_v080_m4_2_preview\`
- **Gitee 测试分支**：`v0.80-test`


---

## v0.81（M4-3：局中掉线全链路兜底 — 灭杀员掉线 AI 无损接管 + 敌方浣熊掉线合作门重算与结算 + 等待期掉线重抽/回退 — 3/3 连续 PASS — 2026-12-09）
- **主题**：落地 M4 第三阶段（由 Codex 编写代码、Antigravity 审计并完成三实例真实进程强杀回归）：覆盖灭杀员局中掉线交还原生 AI 接管、敌方浣熊局中掉线动态重算 `NumOfPlayers`/合作门人数与胜负复核、以及开局等待期掉线自动重抽或回退原版合作全部分支
- **根因与修复（已证实）**：
  1. 旧版在 `S.driverPawn` 失效时调用 `M.detach(true)`（`skipWrites=true`），跳过了 `leaveAttachMode`、重力/碰撞/CMC Tick 恢复及 `resumeExtermAI`，导致灭杀员掉线后变成无重力僵直雕像。
  2. `Scripts/puppet.lua` 挂接 `BP_GameState_C:HandlePlayerLeftMidMission` 并辅以 `PlayerArray` 定时巡检（`config.disconnectFallback.pollIntervalTicks = 30`）：灭杀员掉线时先安全释放 `CarriedRaccoon`，经 `M.detach(false, true)` 完整恢复挂载/复制/物理与原生 AI 感知+大脑逻辑，并调用 `coopscale.applyVanillaCount(remCount)` 重平衡合作人数与门，经 `OC_ExterminatorAlert` 广播 `[AI接管|<rem>]`；敌方浣熊掉线时实时下调 `coopscale.apply(onlineCount)`、广播 `[人数变更|<enemyNow>]` 并立即复核 `coopscale.checkMatchEnd`（若全部对手掉线则平滑退出控制）；等待期掉线时在 `>=2` 人下自动回退随机重抽接替、`<2` 人下平滑退出预览并恢复自由浣熊。
  3. `Scripts/coopscale.lua` 新增 `applyVanillaCount` / `applyClientVanillaMirror` 并在人数变化时重置结算诊断键；`Scripts/client.lua` 扩展 `OC_ExterminatorAlert` 钩子同步客机本地合作门人数并清理已断线操纵者的平滑状态。
- **改动文件**：`Scripts/config.lua`（`0.80 -> 0.81`，新增 `disconnectFallback` 配置段）、`Scripts/coopscale.lua`、`Scripts/puppet.lua`、`Scripts/client.lua`。
- **回归结果**：
  - `deploy.ps1 -NoZip`：16/16 `[OK]`，SHA-256 100% 匹配
  - `v0.81` 三实例真实进程强杀 3 轮连续回归（`verify_v081_disconnect.ps1 -Repeat 3`，每轮 3 场独立三实例强杀测试，共 9 场）：**3/3 连续全绿 PASS（33/33 子项全绿）**
    - **SessionA（3P `1v2` 客机灭杀员强杀）**：3/3 检测延迟 `1.1s`，房主日志 `extermValid=true aiResumed=true`，`grav=1.00 / mm=1 / cmcTick=true / rep=true / att=nil / brain=true / numP=2`，原生 AI 唤醒后立即主动追捕移动 `813.8cm / 820.9cm / 816.5cm` 并成功抓起/入笼；存活客机收到 `[AI接管|2]` 且双端合作门均同步为 `cust=2`。
    - **SessionB（3P `1v2` 敌方浣熊强杀）**：3/3 检测延迟 `1.1s`，双端 `BP_OneWayDoor_BarnDoor_C_0` 从 `isCoop=true,cust=2` 动态降级为 `isCoop=false,needCust=true,cust=1`，仅剩的 1 名浣熊逃脱后立即触发 `won=true` 零卡死。
    - **SessionC（开局等待期强杀）**：3P→2P 强杀指定备战客机自动回退随机并重抽接替；2P→1P 强杀最后一名客机自动退出预览（`waiting=false active=false camMode=none`）并恢复 `NumP=1` 单人可开门。
    - **健康度**：全部 9 场测试 `LuaErr=0 / DMP=0 / Crashes=0`，三端 `[VersionCheck]` 全部一致 `v0.81`；肉眼复查截图画面无陷地无穿模无悬空。
- **证据路径**：
  - 3 轮连续全绿：`tests\evidence\v0.81\v081_disconnect_3x_20261209_152521\`
  - 首轮烟雾实证：`tests\evidence\v0.81\v081_smoke_20261209_152209\`
  - Codex 编码记录：`tests\codex_runs\20261209_151046_Write_v081_m4_3_disconnect\`
- **Gitee 测试分支**：`v0.81-test`（完整 M4 脚本树）


---

## v0.82（M4-4：修复开局在场/睡眠灭杀员地图原生 `Arrived=true` 自动接管 P1 + M4 连续 5 局无重启闭环 3/3 连续全绿 — 2026-12-09）
- **主题**：落地 M4 最终闭环验收（由 Codex 编写修复代码、Antigravity 审计并执行连续 3 轮 × 5 局不重启闭环测试）：在 5 局连续换图测试中发现 `Map_Hideout_01` 等开局在场/睡眠灭杀员地图无法自动接管的真实 P1 并彻底修复，最终达成连续 3 轮 × 5 局（共 15 场对局）0 重启、0 人工修状态、0 崩溃、0 Lua 异常 100% 全绿
- **根因与修复（已证实）**：
  1. 日志（`M4_5MatchLoop_R2`）与 FModel 源码 `BP_GameState.cpp:L4098-4218` 双重证实：原版 `ExterminatorSpawnStatus == 1/2`（非货车进场，如 `Map_Hideout_01`、`Map_House_01B`、`Map_Office_01B`）会把预置灭杀员从场外 `(25000,-25000,-1943)` 直接瞬移至地图睡眠位并置 `ExterminatorRef->Arrived = true`，跳过 `LeavesVan` 动画且进入睡眠态（`spdXY == 0.0`）；而货车进场图（`Status == 0`）严格在 `MC_PlayVanExitMontage()` + `VanExitStepClear()` 完成后才置位 `Arrived = true`。旧版 `isExtermReadyAfterVanArrival` 仅检测 `LeavesVan` 或连续 6 次 `spdXY > 25.0`，从未读取原生 `actor.Arrived == true`，导致在睡眠图上跨局沿用随机/指定模式时永远不会自动接管。
  2. `Scripts/config.lua` 递增版本至 `"0.82"`，新增 `detectNativeExtermArrived = true` 开关。
  3. `Scripts/puppet.lua` 的 `isExtermReadyAfterVanArrival(e)` 在保留原有隐藏、挂载及 `isExtermLeavingVan` 保护后，安全读取 `actor.Arrived == true`（且要求离初始点 `>=350cm` 或初始点已在地图有效区域内），首次命中输出 `[ArrivalBaseline] 检测到灭杀员 ... 原生 Arrived=true 已就位` 日志并立即放行自动接管；关闭开关自动回退旧版位移+步行采样。
- **改动文件**：`Scripts/config.lua`（`0.81 -> 0.82`，新增 `detectNativeExtermArrived = true`）、`Scripts/puppet.lua`（`isExtermReadyAfterVanArrival` 原生 `Arrived` 判定与日志）。
- **回归结果**：
  - `deploy.ps1 -NoZip`：16/16 `[OK]`，SHA-256 100% 匹配
  - **M4 5 局连续无重启闭环验收（`tests\run_m4_loop.ps1` 连续 3 轮，共 15 场对局）**：**3/3 连续全绿 PASS（15/15 场 100% 全绿）**
    - 每轮固定单次连续流程（全程 0 重启游戏、0 手动 `dgex toggle`、Host 与 Client1 PID 从第 1 局贯穿至第 5 局）：
      - **Lobby**：3P `Map_Lobby` 打开原生任务板选 `[1] random`（`[LobbyMode]`）；
      - **Match 1（`Map_Farm_01` 3P `1v2`）**：`[ModeCarry]` + `PreMatchWait` 预览 + 货车到达自动接管 + 双浣熊逃脱结算（`won=true`）；
      - **Match 2（`Map_Farm_01` `RETRY_MISSION` + 局中真实强杀 `client2`）**：`[TravelGuard]` 5s 恢复 + `[ModeCarry]` + 真实 `Stop-Process -Force` 掉线兜底（C1 命中 **`ExtermDC -> AI 接管`** 且第 3 局自动清回对抗模式；C2/C3 命中 **`RaccoonDC 3->2`** 合作门降配至单人可开 + `won=true`）；
      - **Match 3（`Map_House_01` 2P 换图 #1）**：`[ModeCarry]` + `PreMatchWait` + 自动接管 + `F1` 键位卡 + `won=true`；
      - **Match 4（`Map_Office_01` 2P 换图 #2）**：`[ModeCarry]` + `PreMatchWait` + 自动接管 + `won=true`；
      - **Match 5（`Map_Hideout_01` 2P 换图 #3，开局在场睡眠图）**：**3/3 连续命中 `noPreWait=True` + `[ArrivalBaseline] 原生 Arrived=true 已就位` 自动唤醒接管** + `ArmLen=400.0, sinkCm=-2.2cm` + `MOVESAMPLE` 平滑移动 `1011.9cm (maxStep=23.5~23.6cm)` + `BP_HideoutDoors_C / BP_VaultDoor_C` 单人可开 + `won=true`。
    - **全会话健康度**：3/3 轮（15 场）全部 **`LuaErr=0 / DMP=0 / Crashes=0`**，三端 `[VersionCheck]` 一致 `v0.82`，肉眼复查 C1/C3 拼接截屏全部清晰无陷地无穿模。
- **证据路径**：
  - 连续第 1 轮全绿（含 `ExtermDC -> AI -> 下局恢复`）：`tests\evidence\v0.82\M4_5MatchLoop_v082_C1_20261209_155435\`
  - 连续第 2 轮全绿（含 `RaccoonDC`）：`tests\evidence\v0.82\M4_5MatchLoop_v082_C2_20261209_155733\`
  - 连续第 3 轮全绿（含 `RaccoonDC`）：`tests\evidence\v0.82\M4_5MatchLoop_v082_C3_20261209_160030\`
  - Codex 编码记录：`tests\codex_runs\20261209_154211_Write_task\`
- **Gitee 测试分支**：`v0.82-test`（完整 M4 16 脚本树）


---

## v0.83（M4 收尾方案 A：客机灭杀员接管同步至货车/沙发进场点 + 第 1 层 60Hz 丝滑度遥测与 UE5 `Shot`→MP4 录制套件上线 — 2026-12-09）
- **主题**：落地人类拍板的方案 A（由 Codex 编写代码、Antigravity 审计）并同步建立第 1 层 60Hz 运动/相机/动画丝滑度遥测与 UE5 原生序列帧 MP4 短视频录制套件（[run_smoothness_qa.ps1](tests/run_smoothness_qa.ps1)），在 `0ms` 与 `clumsy 120ms + 1%` 丢包下对货车图（`Map_Farm_01`）与睡眠图（`Map_Hideout_01`）跑完 12 场 3 轮连续验收
- **根因与实现（已证实）**：
  1. `BP_Raccoon.cpp:L22477-22499 / L24388 / L24497` 证实原版 `BP_Raccoon_C` 提供服务器→客机可靠瞬移 `Warp Raccoon to Position Int(FVector)`（内调 `StopMovementImmediately()` + `server_SetPosition` + `NetReliable NetClient client_SetPosition`），配合 `USmoothSync` 的 `clearBuffer() / Teleport() / forceStateSendNextFrame()` 可彻底防止客机被 `SmoothSync` 拉回浣熊出生点。
  2. `Scripts/config.lua` 递增至 `"0.83"`，新增 `syncRemoteSpawnToExterm = true` 开关。
  3. `Scripts/puppet.lua` 在接管远程客机时通过 `driverPawn["Warp Raccoon to Position Int"](driverPawn, targetPos)` 将客机小胶囊体传送至 `exterm` 脚底并记录 `S.remoteSpawnTarget`，`clientReady` 握手阶段若因高延迟导致服务端坐标尚未刷新（`dist3D > 160cm`）则以 `S.remoteSpawnTarget` 为基准执行 Host-First 上抬，完整保留现有胶囊体握手与同帧重挂。
  4. `Scripts/client.lua` 挂接 `BP_Raccoon_C:client_SetPosition`，在 `pendingWarpFlush` 中刷新 `SmoothSync` 并同步更新 `C.capSyncInitZ`（防跨楼层传送误判 `alreadyLifted`）及处理极低概率迟到传送补抬。
- **改动文件**：`Scripts/config.lua`（`0.82 -> 0.83`，新增 `syncRemoteSpawnToExterm = true`）、`Scripts/puppet.lua`、`Scripts/client.lua`；测试套件新增 `tests\run_smoothness_qa.ps1` 及 `tests\DualAutoQA\Scripts\main.lua` 的 `GET_EXTERM_SPAWN` / `SMOOTH_SAMPLE`（8ms 逐帧 60Hz 采样）/ `CLIP_CAPTURE`（UE5 原生 `Shot`→`ffmpeg` 合成 MP4，规避隔离桌面 `gdigrab Error 5`）。
- **回归结果**：
  - `deploy.ps1 -NoZip`：16/16 `[OK]`，SHA-256 100% 匹配
  - **`v0.83` 方案 A + 60Hz 丝滑度全量 12 场验证**（`{Map_Farm_01, Map_Hideout_01} × {0ms, 120ms+1%} × Repeat 3`）：
    - **方案 A 客机进场传送**：**12/12 连续全绿 PASS**（`Map_Farm_01`: `d2Target=0.0~1.2cm`，距原二楼浣熊点 `36.9~59.5m`；`Map_Hideout_01`: `d2Target=0.0~5.9cm`，距原桌面浣熊点 `15.0m`；全部 12 场 `ArmLen=400.0, relZ=5.6, sinkCm=-2.2cm` 零陷地零回弹）。
    - **60Hz 丝滑度遥测（每场 359~360 帧全速奔跑 `25.4~29.0m` + 连续转向 + 攻/手电/踢）**：**11/12 场全项零缺陷 PASS**（`dtP50/95/99 = 17/18/22ms`，`rubberband=0 / zOsc=0 / armSpikes=0 / yawSpikes=0 / animFlicker=0 / relZDrift=0.0cm`，`vel_xy=495.0` vs `anim_spd=494.1~494.9`，主客坐标差 P95 `48~128cm` 处于 `SmoothSync` 正常缓冲范围）。
    - **60Hz 新抓出的动态细节（`Map_Farm_01_0ms_r1`）**：客机爬上 3m 高谷仓斜坡后半空跌落（`mm=3`，`Z=450->161`）经过距地 `73cm`/`24cm` 时，出现 **2 个单帧（`32ms`）** `exterm.Z` 贴地至 `167.1` 并在下一帧被 `relOff>12` 守卫立即拉回（`rubberband=0 / animFlicker=0 / armSpikes=0`），记为待观测 P3 细节。
    - **MP4 短视频录制**：**4/4 PASS**（`Farm 0ms` 349KB、`Farm 120ms` 337KB、`Hideout 0ms` 258KB、`Hideout 120ms` 263KB，肉眼复查 120ms 农场与基地视频均流畅无黑屏）。
    - **健康度**：全部 12 场 **`LuaErr=0 / DMP=0 / Crashes=0`**，主客 `[VersionCheck]` 一致 `v0.83`。
- **证据路径**：
  - 12 场全量报告与 4 段 MP4：`tests\evidence\v0.83\v083_full_3x_20261209_162807\`
  - 首轮验证与视频：`tests\evidence\v0.83\v083_smoke2_20261209_162536\`
  - Codex 编码记录：`tests\codex_runs\20261209_161736_Write_task\`
- **Gitee 测试分支**：`v0.83-test`（完整 16 脚本树）


---

## v0.84（P1 修复：挂载接管期关闭灭杀员自身 SmoothSync + 平滑客机走/跑/停动画过渡 — 2026-12-09）
- **主题**：修复人类实机试玩反馈的客机灭杀员走路像平移卡顿、走/跑/停动画切换不流畅 P1 问题（单主题修复，由 Codex 实施、Antigravity 审计并验证）
- **根因（已证实）**：
  1. FModel `BP_Exterminator.cpp:L1070, L1110` 与 `SmoothSyncPlugin.hpp:L28-59` 证实 `BP_Exterminator_C` 默认 `bReplicateMovement = false`，位置/朝向/速度均通过 `USmoothSync* SmoothSync` 同步；此前 `puppet.lua` 与 `client.lua` 仅关闭 `bReplicateMovement` 与 `CharacterMovement` Tick，遗漏了 `exterm.SmoothSync`。
  2. 实机客机日志（`17:53:46` `[ClientAnimDiag #1/#2]`）与 30fps 实录视频（`client_move_before.mp4`）双证：连续满速奔跑 `dSpd=460` 时，每帧进入同步前 `preVel=(0,0,0)`、`preSpd=0.0`，说明 `exterm.SmoothSync::TickComponent` 每渲染帧回拉灭杀员位置并将速度归零，紧接着 `AnimBP_Human_C::BlueprintUpdateAnimation` 把动画 `Speed` 重置为 `0.0`，与 16ms Lua 写入高频打架导致脚步定格滑行。
  3. 次级叠加：`client.lua:syncExtermAnimFromDriver` 对客机本机已平滑的 AutonomousProxy `dcmc.Velocity` 仍套用 `>70/<35` 硬门限与 `<25` 归零截断，造成起跑/刹停台阶感。
- **改动文件**：`Scripts/config.lua`（`0.83 -> 0.84`，新增 `disableExtermSmoothSyncOnAttach = true`）、`Scripts/puppet.lua`（挂载期暂停/恢复 `exterm.SmoothSync`，含入笼交接与掉线 AI 兜底，远端速度零值位置差分补足）、`Scripts/client.lua`（控制端与观战端暂停/恢复 `exterm.SmoothSync`、本机客机去硬死区 `a=0.65` 平滑、`[ClientAnimDiag]` 新增 `ssTick` 诊断）。
- **回归结果**：
  - `deploy.ps1 -NoZip`：16/16 `[OK]`，SHA-256 100% 匹配
  - **`v0.84` `Map_Farm_01` `{0ms, 120ms+1%} × Repeat 3`（6/6 连续全绿 PASS）**：
    - 全部 6 场房主日志 `enterAttachMode: ok=true (ReplicateMovement=false SmoothSync=off)`，`[VersionCheck]` 一致 `proto=84`
    - 全部 6 场客机日志 `[ClientAnimDiag #1/#2]` 彻底逆转：**`ssTick=false`**，`preVel` 从 `(0,0,0)` 恢复为 `(-449,209,0)`（与 `ecmcVel` 完全一致），**`preSpd` 从 `0.0` 恢复为 `494.99`**（与 `Speed=494.99` 精确匹配），起跑渐变 `44.4 -> 104.3 -> 495.0` 连续无断层
    - 6/6 `OptionA` PASS + 6/6 `60Hz Smoothness` PASS（`rubberband=0 / zOsc=0 / armSpikes=0 / yawSpikes=0 / animFlicker=0 / relZDrift=0cm`），**`LuaErr=0 / DMP=0 / Crashes=0`**
  - **人类实机双开试玩验收（2026-12-09 18:44）**：**通过** — 人类亲测确认 `v0.84` 客机灭杀员移动及走/跑/停动画已完全丝滑正常，彻底消除了此前 `v0.83` 的平移卡顿与脚步抽搐；同次试玩新发现被扑脸恢复后房主/灭杀员持续抽搐 P1（归入 `v0.85` 单主题修复）。
- **证据路径**：
  - 修复前 30fps 视频与逐帧表：`brain/ea441847-ac3c-460d-a316-902055b97700/scratch/client_move_before.mp4`、`client_move_sheet.png`
  - `v0.84` 6 场全量报告与双端日志：`tests\evidence\v0.84\v084_smoothsync_20261209_181241\SMOOTHNESS_REPORT.txt`
  - Codex 编码记录：`tests\codex_runs\20261209_180802_Write_task\`
- **Gitee 测试分支**：`v0.84-test`（HEAD `8719f9c0`，完整 16 脚本树）


---

## v0.85（P1 修复：接管期间灭杀员 AI 复活守卫，消除被扑脸/眩晕恢复后持续抽搐 — 2026-12-09）
- **主题**：修复人类 `v0.84` 实机双开试玩新发现的“灭杀员被浣熊扑脸恢复后站立不动也会持续左右 45° 抽搐” P1 问题（单主题修复，由 Codex 实施、Antigravity 审计并验证）
- **根因（已证实）**：
  1. 30fps 实录视频（`host_pounce_jitter.mp4`、`host_pounce_sheet.png`）与房主实时日志（`18:33:34.449 ExterminatorIsAttackAttached` → `18:33:39.378` 结束）证实被扑脸结束后灭杀员反复被猛拧左转 ~45° 并被 16ms 朝向同步拉回。
  2. FModel `BP_Exterminator.cpp:L1673-1698` 证实：`ExterminatorIsAttackAttached` 结束进入 `RecoveringFromAttach` 延迟 `1.05s` 后，原版蓝图无条件调用 `GetAIController(this)->BrainComponent->RestartLogic()` 和 `TryKickAgain()`；同时 `BP_HumanAIController.cpp` 存在 8 处类似 `RestartLogic()` 及独立 3 秒循环触发的 `Timeline`（`RandomRotation`）/ `MoveInDirection` / `RotateToActorTimeline`（`L3936-3944` 每帧 `K2_SetActorRotation`）。
  3. `CXXHeaderDump/AIModule.hpp:L1555-1565` 证实 `UBrainComponent` 仅暴露 `StopLogic / StartLogic / RestartLogic / IsRunning / IsPaused`；此前 `puppet.lua` 仅在接管瞬间停过一次 AI，运行期未监控 `BrainComponent:IsRunning()`，且 25 tick 清理间隔无法拦截被原版事件重新拉起的行为树与转向时间轴。
- **改动文件**：`Scripts/config.lua`（`0.84 -> 0.85`，新增 `guardExtermAIWakeup = true`）、`Scripts/puppet.lua`（扩展 `pauseExtermAI` 覆盖全部 7 条控制器时间轴 + 2 条灭杀员时间轴并校验 `StopLogic`；新增逐帧零反射守卫 `guardExtermAIWakeup()` 挂在 `jailHandoff` 分支之后，检测到 `BrainComponent:IsRunning()`、任意转向/移动时间轴播放或 AI 旋转标志被改脏时当帧立即 `StopLogic` + `StopMovement` + `ClearFocus` + 停时间轴并输出 `[AIGuard]` 日志）。
- **回归结果**：
  - `deploy.ps1 -NoZip`：16/16 `[OK]`，SHA-256 100% 匹配
  - **`v0.85` 真原版扑脸恢复专项 3 轮回归**（`tests\verify_v085_ai_guard.ps1`，`Map_Farm_01`，真调 `SetExterminatorAttackAttached_Int(true/false, enemy)` 覆盖房主×2 + 客机×1）：
    - **3/3 轮全部 PASS**：每轮 `[AIGuard]` 均精准截获 `brainWoke=true` 以及 `MoveInDirection / Timeline`；站立 2.5s 采样（每轮 42~43 帧）**`maxYawDelta = 0.00°`**、**`brainTrue = 0`**、**`tlTrue = 0`**
    - **退出接管 AI 恢复 `[ReleaseAI]` PASS**：`dgex toggle` 退出后 `grav=1.00 mm=1 spd=550.0 cmcTick=true rep=true att=nil brain=true`（原生 AI 正常恢复）
    - **健康度**：**`LuaErr=0 / DMP=0 / Crashes=0`**，`host=v0.85, client=v0.85` 一致
- **证据路径**：
  - 修复前 30fps 实录与逐帧表：`brain/ea441847-ac3c-460d-a316-902055b97700/scratch/host_pounce_jitter.mp4`、`host_pounce_sheet.png`
  - `v0.85` 3 轮专项报告与日志：`tests\evidence\v0.85\v085_ai_guard_20261209_185941\REPORT.txt`
  - Codex 编码记录：`tests\codex_runs\20261209_184625_Write_task\`
- **Gitee 测试分支**：`v0.85-test`（完整 16 脚本树）


---

## v0.86（P1/UX 修复：大厅选完地图后保留玩法选择条并放行房主 UI 鼠标模式数字键 — 2026-12-09）
- **主题**：修复人类实机试玩反馈的“在大厅选完地图后无法选择模式，还是进图之后才选”问题（单主题修复，由 Codex 实施、Antigravity 审计并验证）
- **根因（已证实）**：
  1. `Scripts/puppet.lua` 旧版 `tickLobbyModeWatcher` 在检测到 `MissionSelect_UI` 关闭时无条件将 `S.menuState` 清零（`S.menuState = nil`）；玩家在任务面板点击选定地图后，游戏立即自动关闭任务面板，导致关板后按 `1/2/3` 全部无效、只能等到进图才再次弹窗。
  2. `Scripts/dualtest.lua` 的 Layer 2 前台防串键在双开启动尚未 Alt-Tab 时 `D.hasFocusSignal == false`；房主打开 `MissionSelect_UI` 处于 Slate UI 模式（`pc.bShowMouseCursor == true`）时按键被 Slate 消费，`pc:IsInputKeyDown()` 返回 `false`，导致房主开板期间按 `0/1/2/3` 被误判为后台串键丢弃。
- **改动文件**：`Scripts/config.lua`（`0.85 -> 0.86`，新增 `keepLobbyModePromptAfterMapSelect = true`）、`Scripts/puppet.lua`（挂接 `BP_PlayerController_C:Server_SetMissionInLobby` 并改造 `tickLobbyModeWatcher`：大厅任务面板关闭或捕获选定地图后若 `sessionPref.mode == nil`，保持 `S.menuState = "mode"` 与 `S.lobbyPostSelectWaitMode = true` 并循环提示 `[已选定地图！请按 1/2/3 选本局玩法再进地洞]` 直到选定）、`Scripts/dualtest.lua`（在 `ROLE == "HOST"`、`D.appFocused ~= false`、`pc.bShowMouseCursor == true` 时对非左键的 `modeMenu` 与 `num1..8` 放行）。
- **回归结果**：
  - `deploy.ps1 -NoZip`：16/16 `[OK]`，SHA-256 100% 匹配
  - **`v0.86` 大厅选图后玩法选择 3 轮 + 跨图沿用端到端回归**（`tests\verify_v086_lobby_mode.ps1`）：
    - **3/3 轮全部 PASS**：`Cycle 1 (random 1)`、`Cycle 2 (pick Host 2->1)`、`Cycle 3 (normal 3)` 均在 `MissionSelect_UI` 打开→未选关闭后连续命中 `任务面板已关闭且尚未选定玩法，继续保留大厅玩法选择条等待 1/2/3`，随后 1.5s 按键全部成功写入 `sessionPref.mode`
    - **端到端进图沿用 `[E2E Carry-Over -> Map_Farm_01]` PASS**：大厅关板后按 `1` 选随机并切图至 `Map_Farm_01`，自动触发 `[ModeCarry] 进图自动沿用玩法: mode=random fromLobby=true` 零二次弹窗
    - **健康度**：**`LuaErr=0 / DMP=0 / Crashes=0`**，`host=v0.86, client=v0.86` 一致
- **证据路径**：
  - `v0.86` 3 轮 + 端到端报告与双端日志：`tests\evidence\v0.86\v086_lobby_mode_20261209_192559\REPORT.txt`
  - Codex 编码记录：`tests\codex_runs\20261209_191843_Write_task\`
- **Gitee 测试分支**：`v0.86-test`（完整 16 脚本树）


---

## v0.87（P1/UX 修复：灭杀员开局等待期清理并持续抑制“钻入地洞”交互弹窗 + 预览跳过地下待命货车 — 2026-12-09）
- **主题**：修复人类实机试玩反馈的“灭杀员等待的时候显示钻入地洞” P1/UX 问题（单主题修复，由 Codex 实施、Antigravity 审计并验证）
- **根因（已证实）**：
  1. FModel `BP_RaccoonBurrow.cpp:L1652-1670` 证实 `IsToollessInteractible_Int` 返回 `ShowPopupContext = true, PopupContext = 0x15`（“钻入地洞”）；任务开局 0–1.8s 玩家出生在地洞正上方/旁，`BP_Raccoon_C` 交互射线会立刻生成 `pc.w_ContextPopup`（`UI_Popup_InteractPrompt_C`）并显形 3D `pawn.InteractPrompt.Widget`。
  2. `Scripts/client.lua` 旧版 `enterClientPreMatchWait` 从未调用 `setLocalActionLocked(myPawn, true)`（`DisableInteractionTrace = true`）、`ClearPopupContexts_Int()`、`ToggleBurrowControls_Int(false)` 或隐藏 `InteractPrompt.Widget`，导致客机等待期间持续命中地洞且弹窗常驻屏幕。
  3. `Scripts/puppet.lua` 旧版 `enterPreMatchWait` 虽设了 `DisableInteractionTrace = true` 阻止后续射线，但从未对本机房主调用 `pc:ClearPopupContexts_Int()` / `ToggleBurrowControls_Int(false)` 或隐藏 `InteractPrompt.Widget`，导致进入等待前已生成的“钻入地洞”弹窗一直冻在屏幕上；同时首轮实测抓出 `tickPreMatchWait` 单层 `pcall` 读取带空格字段 `pc["W Context Popup Hint"]` 时短路跳过 `pc.w_BurrowControls` 的缺陷，二轮改为逐字段独立 `pcall` 的 `hasVisiblePreWaitPrompt(pc)` + `RemoveFromParent()` 彻底修复。
  4. `Scripts/previewcam.lua` 同步收口：`anchorLocation` 与 `buildAnchors` 在 `skipUndergroundVanStart = true` 时按 `loc.Z <= -2000` 过滤地下待命货车（与 `trackVan()` 阈值对齐），防止预览起点或全景质心被地下货车拉偏。
- **改动文件**：`Scripts/config.lua`（`0.86 -> 0.87`，`preMatchWait` 新增 `clearBurrowPrompt = true` 与 `skipUndergroundVanStart = true`）、`Scripts/puppet.lua`、`Scripts/client.lua`（新增 `clearLocalPreWaitPrompts` 与逐字段 `pcall` 的 `hasVisiblePreWaitPrompt`，在进入等待、周期巡检与本地接管时清弹窗/禁射线/隐 3D 提示，并在退出等待时完整恢复 `DisableInteractionTrace`）、`Scripts/previewcam.lua`。
- **回归结果**：
  - `deploy.ps1 -NoZip`：16/16 `[OK]`，SHA-256 100% 匹配
  - **`v0.87` 主客双端地洞弹窗抑制 + 重注入自愈 + 货车到达接管/解除恢复 3 轮回归**（`tests\verify_v087_prewait_burrow.ps1`，`Map_Farm_01`）：
    - **Cycle 1（客机等待）PASS**：地洞出生前实测 `ctxPop=valid(vis=4) ipHid=false` → 进入等待后 **`disableTrace=true ctxPop=nil ctxHint=nil burCtrl=valid(vis=1) ipHid=true camZ=285.0`** → 局中重注入自愈 PASS → 取消等待恢复 `disableTrace=false`（`ctxPop` 正常重现）；已采集并肉眼核验 `cycle1_client_prewait.png`。
    - **Cycle 2（房主等待）PASS**：进入等待与局中重注入 `ToggleBurrowControls_Int(true)` + `InteractPrompt` 全部自动清理回 **`disableTrace=true ctxPop=nil burCtrl=valid(vis=1) ipHid=true camZ=285.0`**，取消等待恢复 `disableTrace=false`；已采集并肉眼核验 `cycle2_host_prewait.png`。
    - **Cycle 3（客机等待 → 原生货车到达自动接管 → `dgex stop` 解除）PASS**：等待期与接管后全程零弹窗、`disableTrace=true`，解除接管后无损恢复 `disableTrace=false`。
    - **预览与健康度**：`PreviewCam` 3/3 地面机位启动 + 1/1 货车自动追踪 PASS，**`LuaErr=0 / DMP=0 / Crashes=0`**，`host=v0.87, client=v0.87` 一致。
- **证据路径**：
  - `v0.87` 3 轮全绿报告、双端日志与截图：`tests\evidence\v0.87\v087_prewait_burrow_20261209_193701\REPORT.txt`
  - Codex 编码记录：`tests\codex_runs\20261209_192803_Write_task\`、`tests\codex_runs\20261209_193519_Write_task\`
- **Gitee 测试分支**：`v0.87-test`（完整 16 脚本树）


---

## v0.87-rc（M6 发布候选：全套最终回归全绿 + 好友双安装包与更新说明打包 + 推送 `v0.87-rc` — 2026-12-09）
- **主题**：经人类决定暂不修踢击冒金星小项并跳过重型 M5、直接进入 M6 发布候选；对 `v0.87` 执行最终多维度 RC 回归全绿验证，更新 `deploy.ps1` 内置安装说明，生成并通过审计 `FriendPack_v0.87.zip`（8.49 MB）与 `ScriptsUpdate_v0.87.zip`（162.8 KB），编写 `RELEASE_NOTES_v0.87.md`，同步更新 `HANDOFF.md` 并推送 Gitee **`v0.87-rc`** 分支（严守红线未触碰 `master` / `latest.json`）
- **最终 RC 回归矩阵结果（全部 `v0.87`，`0 LuaErr / 0 DMP`）**：
  - **M1 核心 0ms 全矩阵**（`Map_House_01` / `Map_Farm_01` / `Map_Office_01` × `{Host, Client}`）：**84/84 全绿 PASS**（`tests\evidence\v0.87\m6_rc_m1_0ms_20261209_195334\SUMMARY.md`）
  - **M4 5 局不重启连续闭环**（3P 大厅选玩法 → `Map_Farm_01` 1v2 → 重试 + 局中真实强杀掉线 → `Map_House_01` → `Map_Office_01` → `Map_Hideout_01` 睡眠图，肉眼核验拼图无陷地穿模）：**5/5 全绿 PASS**（`tests\evidence\v0.87\m6_rc_m4_recheck_20261209_200918\SUMMARY.txt`；注：此前首跑第 1 局获胜结算瞬间偶发一次 3 开主机无响应、`0 DMP / 0 LuaErr`，独立复跑一次性 5/5 全绿）
  - **`clumsy 120ms + 1%` 丢包 + 60Hz 丝滑度**（`Map_Farm_01`）：**ALL PASS**（`OptionA d2Target=1.9cm, sinkCm=-2.2cm`，`60Hz 358 frames, rubberband=0 / zOsc=0 / armSpikes=0 / yawSpikes=0 / animFlicker=0 / relZDrift=0cm`，`tests\evidence\v0.87\m6_rc_120ms_smooth_20261209_200603\SMOOTHNESS_REPORT.txt`）
  - **专项防回退**：`v0.85` 扑脸 AI 守卫（`m6_rc_aiguard_20261209_200651`）PASS、`v0.86` 大厅选图保留玩法 + 切图沿用（`m6_rc_lobby_20261209_200730`）PASS、`v0.87` 等待期清理地洞弹窗（`v087_prewait_burrow_20261209_193701`）3/3 PASS
- **打包产物与审计**：
  - `DGExterminatorPlay_FriendPack_v0.87.zip`（8.49 MB，24 项，16/16 Lua 脚本，0 违禁文件）
  - `DGExterminatorPlay_ScriptsUpdate_v0.87.zip`（162.8 KB，18 项，16/16 Lua 脚本，0 违禁文件）
  - `RELEASE_NOTES_v0.87.md`（好友安装、操作速查、自 `v0.69` 起变更说明与试玩反馈点）
- **Gitee 发布候选分支**：`v0.87-rc`（等待人类与好友实机联机验收后决定是否合并发布至 `master` + `latest.json`）


---

## v0.88（方案 A：单向门踹门严格遵循原版 `ExterminatorCanBreachOneWay` 与可解锁侧规则 — 2026-12-09）
- **主题**：修复玩家实机反馈的“无法从其中一面打开的单向门状态异常”问题；经人类批准采用**方案 A**（严格遵循原版 `ExterminatorCanBreachOneWay` 突破规则，同时支持站在单向门可解锁一侧时按 H 干净解锁并开门，禁止对不可突破单向门跌落到 `TriggerDoor` 破坏门状态）。由 Codex 实施，Antigravity 审计并验证。
- **根因（已证实）**：
  1. FModel `BP_Door.cpp:L73, L85, L776-812, L1175-1186, L1209-1267` 与实机日志（`Map_Office_01` 上 `BP_Door_Office_01_C_1`）证实：原版 `BP_Door_C` 仅当 `ExterminatorCanBreachOneWay && IsOneWayDoor` 时允许灭杀员通过 `InteractWithDoor_Int(exterm, nil, true)` 破除单向门（`Label_7809`）；若 `ExterminatorCanBreachOneWay == false`，原版拒开并播放 `LockedShake()`（`Label_7093`）。
  2. `Scripts/skills.lua` 旧版 `M.kickDoorsNear` 未检查 `d.IsOneWayDoor == true`，导致 `InteractWithDoor_Int` 正确拒开后跌落到 `d:TriggerDoor(0.25, ctrl, true)` 强写 `doorIsOpen=true` 却遗留 `IsOneWayDoor=true` 与单向门阻挡子组件，造成后续再踢异常；且 `M.kick` 末尾无命中提示会覆盖门阻挡提示。
- **改动文件**：`Scripts/config.lua`（`0.87 -> 0.88`，新增 `respectOneWayDoorBreach = true`）、`Scripts/skills.lua`（`M.kickDoorsNear` 增加 `IsOneWayDoor`、`ExterminatorCanBreachOneWay` 与 `OneWayDoorInteract.ChildActor:IsOnUnlockSide` 判定；不可从该侧踹开时调用 `LockedShake()` 并返回 `blockedReason="oneway"` 交由 `M.kick` 经 `notifyKickFeedback` 向本机/客机灭杀员提示“单向门无法从这一侧踹开”；可解锁侧通过 `DeactivateObstacle_Int` + `MC_OneWayDoorUnlocked` + `UnlockDoubleDoorPartner` + `InteractWithDoor_Int` 干净开启；可突破单向门仅走 `InteractWithDoor_Int` 不再跌落 `TriggerDoor`）。
- **回归结果**（`tests\verify_v088_oneway_door.ps1`，`Map_Office_01`）：
  - `deploy.ps1 -NoZip`：16/16 `[OK]`，SHA-256 100% 匹配
  - **封锁侧不可突破单向门（`BP_Door_Office_01_C_2`，`ow=true, cb=false, onUnlock=false`）连续 3 轮（Host × 2 + Client × 1）PASS**：`doorIsOpen=false`、`IsOneWayDoor=true`、`跳过不可从该侧踹开的单向门` 日志每次 `+1`，`round1_oneway_blocked_host.png` / `round3_oneway_blocked_client.png` 肉眼确认门保持关闭且无陷地穿模。
  - **同扇门可解锁侧（`onUnlock=true`）PASS**：`doorIsOpen=true`、`IsOneWayDoor=false`、`从可解锁侧打开单向门` 日志 `+1`，`testA_oneway_unlockside_opened.png` 确认门完全推开。
  - **原版允许突破的单向门（`BP_Door_Office_01_C_4`，`cb=true`）PASS**：`doorIsOpen=true`、`IsOneWayDoor=false`、`已破除并踹开单向门` 日志 `+1`。
  - **普通未锁门（`BP_Door_Office_01_C_0`）PASS**：正常踹开 `doorIsOpen=true`。
  - **健康度与版本**：`HostLuaErr=0 / ClientLuaErr=0 / DMP=0`，`[VersionCheck]` 主客机 `proto=88` 一致。
- **证据路径**：
  - 报告、双端日志与截图：`tests\evidence\v0.88\v088_oneway_door_20261209_210853\REPORT.txt`
  - Codex 编码记录：`tests\codex_runs\20261209_210140_Write_task\`
- **Gitee 测试分支**：`v0.88-test`（`HEAD=108003aa404aeb9ae572f7e55295c83388b723bf`，完整 16 脚本树）


---

## v0.89（UX 修复：灭杀员空间警报 3D 标点文案改写，取代原版浣熊视角的“灭杀员 / 好友在监狱” — 2026-12-09）
- **主题**：响应人类实机试玩反馈（“灭杀员发现浣熊的动静的时候，提示标记上面写的还是灭杀员是不是不太合适，换一种表达”），在灭杀员本机事件驱动改写 3D 警报标点标题文案，且不触碰距离文本控件、不影响普通浣熊玩家视角。由 Codex 实施，Antigravity 审计并验证。
- **根因（已证实）**：
  1. FModel（`BP_PlayerController.cpp:L3514-3735`、`BP_SPS_WidgetActor.hpp`、`WBP_SPS_Icon.hpp`、`S_SPS_IconSettings.hpp`）与 `Map_Office_01` 实机探针证实：`Scripts/alerts.lua` 复用了原版 `DT_SPS_DefaultIcons` 的 `e_PingType = 5`（`Exterminator`）、`14`（`Exterminator_Long`）与 `13`（`Jailbreak`），原版面向浣熊队友分别显示 **`"灭杀员"`**、**`"灭杀员"`**、**`"好友在监狱"`**。
  2. 实机控件探针进一步证实：`BP_SPS_WidgetActor_C.SmartPingWidget`（`WBP_SPS_Icon_C`）中 `w.Text` 为标题控件、`w.TextBlock_11` 为距离绑定控件；在标点生成后改写 `w.Text:SetText(FText(...))` 与 `a.Settings` / `w.Settings` 的 `DisplayName_28_33BE8D9443778996E4507E85D0BEC6D2` 后可长期保持不被 `Tick` 覆写。
- **改动文件**：`Scripts/config.lua`（`0.88 -> 0.89`，`alerts` 新增 `rewritePingLabels = true` 与可自定义文案表 `pingLabels`：`监控警报 / 入侵警报 / 有人撬笼 / 动物示警 / 可疑动静`）、`Scripts/alerts.lua`（新增纯事件驱动的 `resolvePingLabel`、`applyLocalPingLabels` 与 `scheduleRewritePingLabel`，在房主本机 `emitHostAlert` 及主客通用 `onClientPingReceived` 收到 `onlyLocal=true` 警报后 16/80/220ms 改写灭杀员本机 `BP_SPS_WidgetActor_C` 标题与 `Settings.DisplayName`，带 `labelsAtSchedule` 表引用校验防换图/退接管陈旧回调，去重记录 `[Alerts][PingLabel]` 日志，绝不改写 `TextBlock_11` 且普通浣熊 `A.localActive=false` 零干预）。
- **回归结果**（`tests\verify_v089_ping_labels.ps1`，`Map_Farm_01`）：
  - `deploy.ps1 -NoZip`：16/16 `[OK]`，SHA-256 100% 匹配
  - **连续 3 轮 × 5 类警报（Round 1 房主灭杀员 / Round 2 客机灭杀员 / Round 3 房主灭杀员）15/15 全绿 PASS**：
    - `sound_noise`（`pt=14, subFlag=false`）→ **`可疑动静`**（3/3 PASS）
    - `sound_animal`（`pt=14, subFlag=true`）→ **`动物示警`**（3/3 PASS）
    - `strong_other`（`pt=5, subFlag=false`）→ **`入侵警报`**（3/3 PASS）
    - `strong_elec`（`pt=5, subFlag=true`）→ **`监控警报`**（3/3 PASS）
    - `cage`（`pt=13`）→ **`有人撬笼`**（3/3 PASS）
    - `TextBlock_11`（距离控件）全部保持未改写；主屏带 HUD 实机截屏 `round1_host_sound_noise_hud.png` 肉眼确认红色标点图标正上方清晰显示 **`可疑动静`**。
  - **负向防误伤测试（退出接管后普通浣熊视角 `pt=5`）PASS**：保持原版 **`灭杀员`**。
  - **健康度与版本**：`HostLuaErr=0 / ClientLuaErr=0 / DMP=0`，`[VersionCheck]` 主客机 `proto=89` 一致。
- **证据路径**：
  - 报告、双端日志与 HUD 截屏：`tests\evidence\v0.89\v089_ping_labels_20261209_211731\REPORT.txt`、`round1_host_sound_noise_hud.png`
  - Codex 编码记录：`tests\codex_runs\20261209_211205_Write_task\`
- **Gitee 测试分支**：`v0.89-test`（`HEAD=7611207bc64daf8d0e3bb0791ef3e195e03f89e9`，完整 16 脚本树）


---

## v0.89 正式发布（Gitee `master` + `latest.json` — 2026-12-09 21:21:55）
- **批准状态**：人类明确下达「发布」指令后执行 `publish_gitee.ps1` 正式上线 `master`。
- **产物与校验**：
  - `DGExterminatorPlay_ScriptsUpdate_v0.89.zip`（164.9 KB，18 项，16/16 Lua 脚本，0 违禁文件，SHA-256 `BD3C34DDB4D008D9EF72E32C234AAE70F79516DE907764CE4C8D17573E1C9B84`）
  - `DGExterminatorPlay_FriendPack_v0.89.zip`（8.5 MB，24 项，16/16 Lua 脚本，0 违禁文件）
  - 免登录公开 Gitee v5 API 校验：`latest.json` `version="0.89"`、`scriptsSha256` 与远端 `dist/scripts_latest.zip` SHA-256 100% 匹配（`168847` bytes，`baseMode=chunks` 11 分片）；`一键安装更新灭杀员Mod.bat` `DGEX_DRYRUN=1` 退出码 `0`。


---

## v0.90（P1 修复：客机灭杀员投掷被眩晕打断后按 Q 永久无法拾取 & 销毁态道具干扰过滤 — 2026-12-09）
- **主题**：响应人类好友实机联机反馈（「客机作灭杀员前面一切正常，后面突然按 Q 无法拿起东西」），依据实机 `UE4SS.log` 与 FModel `BP_Exterminator.cpp/.json` 完整证实 5 环根因并修复；全流程 3 轮 Codex 编码、Antigravity 审计与双开自动实测。
- **根因（全部已证实）**：
  1. **客机预测清空制造“永久空手幽灵失步”**（实机 `UE4SS.log:L976-1169` + `BP_Exterminator.json:L2176`）：`exterm.Throwing` 无 `Net` 复制标志（客机恒为 `false`）；客机按 `Y` 投掷后 `client.lua:L2075/L2901` 仅过 `0.22s` 便无条件本地清空 `PickedUpItemRightHand:SetStaticMesh(nil)`。当投掷在 `0.64s` 后被浣熊扑脸/眩晕打断时（实机 `22:05:29.950 -> 22:05:30.594`），原版 `OnInterrupted_982C0D88` 仅清 `Throwing=false` 而保留 `ItemHeldRightHand`，房主仍认为满手、而客机网格已被清空且因 `ItemHeldRightHand` 无变更不会重发 `OnRep_ItemHeldRightHand()`。此后 30+ 次按 `Q` 全部在房主端被 `holdingItem/hasMesh` 拦截且 `util.runQuietNotify` 吞掉了提示，客机按 `Y` 也误报“手里没有可投掷的物品”；直到 `22:09:34` 抓捕浣熊触发 `ForceClearHeldItem_Int()` 才意外恢复。
  2. **原版 `Throwing` 6 秒看门狗死代码 + 自由投掷清理分支漏网**（`BP_Exterminator.cpp:L1640` + `skills.lua:L1651/L1785`）：原版看门狗算成 `LastThrowStart - UtcNow > 5.8`（恒为 `-6.0`），若 `Throwing` 卡住 `true`，`skills.throwItem` 因 `if not after.throwing` 跳过 `clearHeldItemVisualAndState`。
  3. **异步拾取蒙太奇盲置 `holdingItem=true` 且静默失败**（`BP_Exterminator.cpp:L6665-6718` + `skills.lua:L875-929`）：原 `PickUpItem_Int(item, false)` 依赖动画 `AnimNotify("PickUp")` 异步生效，却立刻盲置 `state.holdingItem=true`；改用原版 `SkipAnimation=true`（`Label_61491` 同帧执行 `Server_HandlePickUpItem` + `TryPutOnHeldHeadwear` + `ClearMovingToItem_Int`）并以实际 `hasMesh` 验证结果。
  4. **拾取候选道具未过滤无效/不可拾取道具**（`skills.lua:L823-860`）：未过滤 `Default__`、已附加、隐藏、`CoOpCarry` 及 `NeverPickUp` 标签道具。
  5. **UE5 `K2_DestroyActor()` 销毁态僵尸 `BP_PhysicsItem_C` 60s 内仍被选作最近候选（首轮 `v0.90` 实测抓获）**：`Server_HandlePickUpItem` 销毁已拾取道具后，`item:IsValid()` 在 60s GC 前仍返回 `true`（仅 `IsActorBeingDestroyed()==true` 且 `RootComponent=nil` 坐标坍缩为 `(0,0,0)`），导致二次拾取持续选中已销毁的 `BP_PhysicsItem_C_0`。
- **改动文件**：
  - `Scripts/config.lua`：`version = "0.89" -> "0.90"`，新增开关 `fixHeldItemDesync = true`。
  - `Scripts/client.lua`：新增 `resyncClientHandVisual(exterm)`（始终维持 `PickedUpItemRightHand` `HiddenInGame=false / Visibility=true` 以防原生 `OnRep_ItemHeldRightHand` 不恢复可见性，空手仅隐藏 `PickedUpItemRightHandGlow`）；启用开关时禁用破坏性的 `+0.22s pendingClearHandAt` 预测清空；在 `Q`/`Y` 与眩晕结束时触发手部显示同步，不再仅靠本地空网拦截客机按 `Y`。
  - `Scripts/skills.lua`：新增 `clearStaleThrowingIfIdle`、`isPickupCandidate`（含 `IsActorBeingDestroyed()`、`K2_GetRootComponent()`、`IsHidden()`、`GetWorld()`、`CoOpCarry`、`NeverPickUp` 过滤）、`findNearbyItemCandidates`（按距离排序尝试前 3 个有效候选）、`notifyDriverFeedback`；`pickUpItem` 改为同步 `PickUpItem_Int(item, true)` + 实测 `hasMesh` 验真 + 残留手部状态先行清理；`throwItem` 补齐 `1300ms` 打断回同步回调与 `ForceThrowItem_Int` 后无条件 `ForceClearHeldItem_Int()`；`clearHeldItemVisualAndState` 同样保持 `PickedUpItemRightHand` 可见标志为开。
  - `Scripts/puppet.lua`：向 `skills.pickUpItem` 透传 `S.driverPawn` 作为第 3 参数以供反馈/校验。
- **回归结果**（`tests\verify_v090_client_pickup.ps1`，`Map_Farm_01`，连续 2 遍 × 3 轮 = 6 轮全绿 PASS）：
  - `deploy.ps1 -NoZip`：16/16 `[OK]`（`forbidden=[]`），SHA-256 100% 同步至本机游戏目录。
  - **Run 1（`22:27:00`）& Run 2（`22:31:08`）全部 PASS**：
    - **Round 1（客机灭杀员：拾取 → 瞄准投掷 120ms 后眩晕打断 → 手部同步 → 自由投掷清空 → 二次拾取）**：2/2 **PASS**（打断后主客双端均保持 `SM_Env_Plant_Cabbage_01 vis=true hid=false`，日志 `[TRACE Y] 投掷疑似被打断，已将 holdingItem 恢复同步为 true`；随后自由投掷双端同步归空；再次按 Q 跳过已销毁 `BP_PhysicsItem_C_0` 成功拾起 `BP_PhysicsItem_C_1`）。
    - **Round 2（客机灭杀员：注入卡死 `Throwing=true` → 按 Y 清空 + 再次注入卡死 → 按 Q 自愈拾取 → 投掷）**：2/2 **PASS**（`[HeldSync] 清理残留 Throwing=true 标志` 两次准确触发，主客同步拾起 `SM_Env_Plant_Carrot_01` 并 cleanly 投出）。
    - **Round 3（房主灭杀员：拾取 `SM_Prop_Plant_09` → 投掷 → 二次拾取 `SM_Prop_DeskLamp_07`）**：2/2 **PASS**。
  - **视觉与相机审计**：Run 2 开阔空地 `HighResShot`（`camDist=423.6`, `armLen=400.0`）肉眼确认客机右手清晰持绿卷心菜（`round1_client_holding_visible.png`）、房主右手清晰持台灯（`round3_host_holding_visible.png`），双脚稳踩地面，0 陷地、0 穿模、0 悬空。
  - **健康度与版本**：2 遍均 `HostLuaErr=0 / ClientLuaErr=0 / DMP=0`，`[VersionCheck]` 主客机 `proto=90` 一致。
- **证据路径**：
  - 报告、双端日志与开阔空地手持截屏：`tests\evidence\v0.90\v090_client_pickup_20261209_222700\REPORT.txt`、`tests\evidence\v0.90\v090_client_pickup_20261209_223108\REPORT.txt`、`round1_client_holding_visible.png`、`round3_host_holding_visible.png`
  - Codex 编码记录：`tests\codex_runs\20261209_221548_Write_task\`、`20261209_221953_Write_task\`、`20261209_222424_Write_task\`
- **Gitee 测试分支**：`v0.90-test`（`HEAD=b8c621adac80dcb654b1ef1bd07681c752232ea8`）


---

## v0.90 正式发布（Gitee `master` + `latest.json` — 2026-12-09 22:36）
- **批准状态**：人类明确下达「正式发布」指令后执行 `publish_gitee.ps1` 正式上线 `master`。
- **产物与校验**：
  - `DGExterminatorPlay_ScriptsUpdate_v0.90.zip`（166.8 KB，18 项，16/16 Lua 脚本，0 违禁文件，SHA-256 `126064A85319A831D723DD02B7B430EB1C0901A9F59F0DD490FE1B36E97460F8`）
  - 免登录公开 Gitee v5 API 校验：`latest.json` `version="0.90"`、`scriptsSha256` 与远端 `dist/scripts_latest.zip`（`170799` bytes）SHA-256 100% 匹配；`一键安装更新灭杀员Mod.bat` `DGEX_DRYRUN=1` 识别 `v0.90` 并通过自检。


---

## v0.91（合并 `v0.90` + 全 13 图有效地图全貌电影运镜巡礼并正式发布至 `master` — 2026-12-09 22:56:57）
- **主题**：将独立特性分支 `feat-preview-flythrough`（全 13 张正式图 47 段有效区域电影运镜 + 13 段警报追焦）无损合并到正式版 `v0.90`（客机投掷被打断手部防失步与拾取验真）之上，升版为 **`v0.91`** 并经人类明确批准正式发布至 Gitee `master` + `latest.json`。由 Codex 实施，Antigravity 逐帧视觉审计、双开 E2E 回归与发布核验。
- **根因（已证实）**：
  1. FModel 全 13 图实机普查证实，旧版 `previewcam.lua` 默认第 1 机位对准地图边界外 **50~155m 的虚空待命货车**（`Z=+25~+125`，未被 `Z<=-2000` 过滤），“场地全景”又将地图外货车纳入中心点且 `Z+820` 在 6 张室内封顶图穿出灰色平顶，“铁笼/大门”盲目 360° 穿墙旋转。
  2. 全 13 图实机 60 帧首审进一步发现 4 张封闭室内图（`Map_Office_01 / 01B / 02`、`Map_Hideout_01`）的原版 `BP_VanPath` 本身藏在未贴图外墙虚空盒内，以及 `Map_Farm_02B` 树冠、`Map_School_01` 二层隔墙、`Map_School_02` 铁丝网、`Map_House_01` 车库、`Map_House_02` 屋顶 5 处遮挡/构图瑕疵，二轮全部精修并肉眼复审通过。
  3. 双开 E2E 顺手抓出固定 `dtSec = 0.016` 在低帧/后台窗口导致运镜半速慢放的问题，在 `previewcam.lua` 内改用 `os.clock()` 真实挂钟差彻底根治。
- **改动文件**：
  - `Scripts/config.lua`：`version = "0.90" -> "0.91"`，完整保留 `v0.90` 的 `fixHeldItemDesync = true`，在 `preMatchWait` 新增 `cinematicFlythrough = true`、`autoCycleShots = true`、`shotDurationSec = 7.0`。
  - `Scripts/previewpresets.lua`（新增第 17 脚本）：13 张正式图共 47 段实机校准运镜剧本 + 逐图警报追焦配置（7 张室外图航拍+正门车道；6 张室内图明亮大厅/中庭/街景内横推；4 张封闭室内图警报改用 `endcam_push` 大厅慢推）。
  - `Scripts/previewcam.lua`：重构为 `easeInOutSine` + 真实挂钟 `os.clock()` 自动连播 + 电影直切 + `endcam_push` / 样条末段追焦引擎，100% 兼容原有外部接口。
  - `deploy.ps1`：更新校验脚本计数 `16 -> 17` 与内置安装说明。
- **回归与发布校验结果**：
  - **全 13 图 × 60 帧实机视觉终审（`feat-preview-flythrough`）**：**60/60 PASS**，0 虚空、0 穿墙、0 树冠遮挡、`HostLuaErr=0 / DMP=0`（`DGExterminatorPlay_feat_preview\tests\evidence\v0.90\audit_13maps_20261209_224243\sheet_A_outdoor_7maps.png`、`sheet_B_indoor_6maps.png`）。
  - **合并后 `v0.91` 双开 E2E 回归（`tests\verify_v091_merged_e2e.ps1`，`Map_Farm_01`）**：**3/3 PASS**（Cycle 1 客机 8.2s 真实挂钟自动切镜 `1/4 -> 2/4` + 空格切 `3/4`；Cycle 2 房主 `1/4 -> 2/4`；Cycle 3 客机 `vanOnWay=true` 追焦 → 无缝接管 → `dgex stop` 释放），`HostLuaErr=0 / ClientLuaErr=0 / DMP=0`，`[VersionCheck] proto=91` 一致。
  - **打包与公开 API 核验**：
    - `deploy.ps1`：17/17 `[OK]`，SHA-256 100% 同步至本机 Steam 游戏目录；
    - `DGExterminatorPlay_ScriptsUpdate_v0.91.zip`（171.4 KB，`175541` bytes，19 项，17/17 Lua 含 `previewpresets.lua`，0 违禁文件）与 `DGExterminatorPlay_FriendPack_v0.91.zip`（8.5 MB，25 项，17/17 Lua，0 违禁文件）；
    - 免登录公开 Gitee v5 API 核验：`latest.json` `version="0.91"`（`updatedAt="2026-12-09 22:56:57"`）、`manifestShaMatch=True`、`remoteZipShaMatch=True`、`remoteLuas=17`、`hasPresets=True`、`baseMode=chunks`（11 分片）；`一键安装更新灭杀员Mod.bat` `DGEX_DRYRUN=1` 退出码 `0`（识别 `v0.91`）。
- **分支与证据**：
  - Gitee 特性分支：`feat-preview-flythrough`（`9e435fcf`）
  - Gitee 合并源码快照分支：`v0.91-test`（`70ee6d9b`，完整 17 脚本 + `deploy.ps1`）
  - Gitee 正式发布：`master` (`latest.json` + `dist/scripts_latest.zip`)
  - 合并 E2E 证据：`tests\evidence\v0.91\e2e_dual_flythrough_20261209_225539\REPORT.txt`


---

## v1.00 正式里程碑封板与严格归档（2026-12-10）
- **主题**：经人类拍板方案 A，基于已验证全绿的 `v0.91` 实行严格零逻辑冻结，升级版本号至 **`"1.00"`**（`netbridge.PROTO = 100`，保持与 `v%.2f` 及 `log_check.ps1` 100% 兼容），补齐云端完整源码归档、不可变 Git Tag / Gitee Release、历史独立归档包与本地 `GoldMaster` 带 SHA-256 冷备母盘。
- **改动文件**：
  - `Scripts/config.lua`（由 Codex 派单 `20261210_001333_Write_v100_bump` 执行）：仅第 4 行 `version = "0.91" -> "1.00"`（其余 16 个 Lua 脚本逐字节与 `v0.91` 一致）。
  - `installer_template.bat`：脚本完整性校验下限由 `12` 提升至 `17`，并补齐 `0`（玩法菜单）、`空格`（等待期运镜切机位）、`F1`（键位速查卡）提示。
  - `RELEASE_NOTES_v1.00.md`（新建）：正式版安装/操作/全特性发布说明。
  - `HANDOFF.md`：更新至 `v1.00` 归档与发布状态。
- **校验与归档**：
  - `deploy.ps1`：17/17 脚本 `[OK]`、0 违禁 API、本机游戏目录 SHA-256 100% 同步；生成 `DGExterminatorPlay_ScriptsUpdate_v1.00.zip`（171.4 KB）与 `DGExterminatorPlay_FriendPack_v1.00.zip`（8.5 MB）。
  - 双开加载校验：Host/Client 均成功加载 `DGExterminatorPlay v1.00 已加载`、`0 DMP / 0 Lua 异常`（因本机 Steam 当时未启动，经人类确认跳过在线联机冒烟，直接执行严格存档发布）。
  - 云端归档与发布：Gitee `release/v1.00` 完整源码+文档快照分支 + 不可变 Tag `v1.00` + Gitee Release `v1.00` + 关闭旧 PR #2 + `master` 正式发布（`latest.json`、`dist/scripts_latest.zip` 与历史只读包 `dist/archive/DGExterminatorPlay_ScriptsUpdate_v1.00.zip`）。
  - 本地冷备母盘：`default-workspace\Archives\DGExterminatorPlay_v1.00_GoldMaster\`（含脱敏源码、60 帧全图审计图、双安装包、安装器、`SHA256SUMS.txt`、`MANIFEST.json`），历史 `v0.53–v0.91` 旧 zip 无损归拢至 `Archives\legacy_zips\`。


---

## v1.01 → v1.1.0 五项高价值工程改进全量闭环（分支 `v1.1.0-test` — 2026-12-10）
- **主题**：按既定架构演进计划完成全部 5 项工程底层升级（零玩法破坏、零 `master` 变更）：
  1. **版本与网络协议解耦（`v1.01`）**：`config.protocolVersion`（`110`）与三段语义版本 `config.version`（`"1.1.0"`）解耦，`netbridge.computeProtoFor/formatProto`、`log_check.ps1`、`push_test_branch.ps1` 全链路支持 SemVer；
  2. **游戏版本更新防崩自检层（`v1.02` + Review 加固）**：新增 `Scripts/compatcheck.lua`（19 条 `StaticFindObject` 契约，区分 `always` 11 条与 `mission` 8 条，零 `FindAllOf` 开销），支持 `dgex compat` 强制复检恢复、3.5s 灭杀员类更名超时主动报错，以及主/客双端自动安全降级原版合作（含 `client.onCompatDegraded()`）；
  3. **配置分层与安装器升级（`v1.03`）**：`config.lua` 清晰分为“玩家常用玩法配置 / 内部稳定性开关”两区（55 顶层键/99 子键零失真）；`installer_template.bat` 新增一键修复与安全卸载模式（存在 `DGLocalControls` 等其他 Mod 时自动保留底座仅卸本插件，无其他 Mod 时一键还原纯净原版）；
  4. **单一黄金烟雾测试套件（`v1.03`）**：新增 `tests/run_v1_golden_smoke.ps1`（串联 `deploy` + UTF-8/红线/协议扫描 + 5 项安装器沙盒 + 实机 14 场景 + `CompatCheck` + 可选 `-Extended`）；
  5. **拆解 `puppet.lua` / `client.lua` 单体（`v1.1.0`）**：4 步渐进由 Codex 拆出 `Scripts/exterm_body.lua`（474 行，双端 17 个共用物理/相机/SmoothSync/布娃娃/唤醒/弹窗工具）、`Scripts/travelguard.lua`（194 行）、`Scripts/lobbyflow.lua`（549 行）、`Scripts/dcfallback.lua`（239 行）；`puppet.lua` 由 5,766 行瘦身至 **4,493 行**（-1,273 行），`client.lua` 由 3,039 行降至 **2,737 行**，总脚本 22 个，无循环依赖。
- **审查与真机回归证据（全部全绿，`0 DMP / 0 Lua 异常`）**：
  - **Codex 独立只读审查**（`tests\codex_runs\20261210_005649_Review_v110_audit_review`）：0 P0、0 循环 `require`、0 未定义局部引用、0 API 失配；顺带发现并由 Codex 立即修复 `compatcheck.lua` 2 项边界漏洞 + `netComp.enabled=false` 误报守卫（`20261210_010410_Write_v110_p5_compat_polish`）。
  - **实机双开黄金烟雾回归 ×2**（`tests\evidence\v1.1.0\v110_live_golden_20261210_005708\GOLDEN_SMOKE_REPORT.md` & `v110_final_golden_20261210_010548\GOLDEN_SMOKE_REPORT.md`）：22/22 同步 + 5/5 安装器沙盒 + `Map_Farm_01` 客机 14/14 场景全绿，`sinkCm=-2.1cm`、`ArmLen=400.0`、`[VersionCheck] proto=110` 一致、双端 `[CompatCheck] always 11/11 + mission 8/8 (critFail=0, degraded=false)`，截图核验双脚稳踩地面。
  - **实机大厅选模式专项**（`tests\evidence\v1.1.0\v086_lobby_mode_20261210_010318\REPORT.txt`）：`lobbyflow.lua` 3/3 + 跨图沿用全绿（`LuaErr=0 / DMP=0`）。
  - **实机三实例强杀掉线专项**（`tests\evidence\v1.1.0\v110_dcfallback_20261210_010749\SUMMARY.txt`）：`dcfallback.lua` 11/11 全绿（1.1s 检出，AI 接管追击移动 32.6m，合作门实时降配 `2->1`，等待期 3P→2P 重抽与 2P→1P 回退正常，`LuaErr=0 / DMP=0`）。
- **分支**：`v1.01-test` (`b3b03d87`)、`v1.02-test` (`8fa78bc0`)、`v1.03-test` (`30d1a706`)、`v1.1.0-test`（`master` 仍保持 `v1.00` 正式版未动）。


---

## v1.1.0 工具链安全隔离加固（T00 + T01：`-NoGameSync` 零入侵黄金烟雾 — 2026-12-10）
- **主题**：接管 `v1.1.0` 基线后完成无人值守工程基座加固（纯工具脚本层，22 个 Lua 业务脚本零变更），确保所有自动校验与实机回归绝对零触碰人类 Steam 游戏目录。
- **改动文件**：
  - `deploy.ps1`：新增可选 `[switch]$NoGameSync`（默认保持原行为；携带 `-NoGameSync` 时执行完整 22 脚本静态词法与禁调校验并跳过 Steam 同步，补齐尾部 `exit 0`）。
  - `launch_dual_test.ps1`：新增可选 `[switch]$NoGameSync`（透传给 `deploy.ps1`）。
  - `tests/run_v1_golden_smoke.ps1`：新增 `[switch]$NoGameSync`、Steam 目录前后只读快照比对步骤 `9Z_SteamDirUntouched`、`-NoGameSync` 下自动联动 `deploy.ps1 -NoZip -NoGameSync` + `autopilot_guard.ps1 -Action sync-dualtest`、运行前检测人类 Steam 游戏防误启双开，并升级 `1A_LiveDualCore14_Compat` 同时验真主客双端 `[CompatCheck]`（`H=True, C=True`）。
  - `tests/verify_v085_ai_guard.ps1`：`Stop-AllDual` 改为严格按 `F:\DumpsterGangTools\DualTest` 路径过滤清理镜像进程，绝不误杀 Steam 游玩进程。
  - `tests/autopilot/autopilot_exec.ps1`：修复 PowerShell 5.1 字符串数组 `@ExtraArgs` / `@callArgs` Splatting 导致 `-NoGameSync` 等开关被位置绑定的缺陷，统一改为 `ConvertTo-NamedSplat` 哈希表命名参数展开，并新增 `-Files` 参数支持。
- **实机验证证据**：
  - 通过 `autopilot_exec.ps1 -Op run-test -Script run_v1_golden_smoke.ps1` 自动注入 `-NoGameSync` 全绿通关（`tests\evidence\v1.1.0\golden_smoke_20261210_013315\GOLDEN_SMOKE_REPORT.md`）：
    - `0A_DeployStaticSync` **PASS**（22 脚本静态通过 + DualTest 4 槽位 SHA-256 同步，Steam 零触碰）
    - `0B_EncodingRedlinesProto` **PASS**（`bomFails=0, redlineFails=0, proto=110`）
    - `0C_InstallerSandbox5x` **PASS**（5/5 沙盒用例）
    - `1A_LiveDualCore14_Compat` **PASS**（`Map_Farm_01` 客机灭杀员 14/14 场景全绿，`HostErr=0 / ClientErr=0 / DMP=0`，`[VersionCheck] proto=110`，主客双端 `CompatCheck` 均 `critFail=0, degraded=false`，`sinkCm=-2.2cm, ArmLen=400.0`，截图 `shot_01_takeover_camcap.png` 肉眼审阅双脚稳踩地面）
    - `9Z_SteamDirUntouched` **PASS**（Steam 目录前后快照完全一致）
- **分支**：`v1.1.0-test`（`620f9a2e`，`master` 保持 `v1.00` 未动）。


---

## v1.1.1（T02：M5 对局数据遥测系统 — 19 列 CSV + 战后战报 HUD + `dgex stats` — 2026-12-10）
- **主题**：新增房主权威、零额外轮询开销的 M5 对局数据遥测模块 `Scripts/telemetry.lua`（协议号保持 `protocolVersion=110` 与 `v1.1.0` 向下兼容），为后续 120ms / Boss 图 / 1v2–1v3 平衡调参提供真实结构化数据底座。由 Codex CLI 编码，Antigravity 审计并完成实机 3 轮双开 + 三实例掉线全绿回归。
- **改动文件**（Codex 派单 `tests\codex_runs\20261210_013814_Write_t02_telemetry_v111`）：
  - `Scripts/telemetry.lua`（新建，263 行，第 23 脚本）：仅依赖 `config`/`util`/`hud`（零循环依赖）；记录 19 列 CSV（`timestamp,version,map,mode,total_players,enemy_raccoons,exterm_role,exterm_name,arrival_sec,first_grab_sec,match_sec,grabs,jails,rescues,self_rescues,rage_breaks,face_latches,winner,end_reason`），支持 `DGEX_TELEMETRY_CSV` 环境变量覆盖、首次自动建表头与跨局续写、幂等封账、结算简明中文战报 HUD 与 `dgex stats` 查询。
  - `Scripts/config.lua`：`version="1.1.0" -> "1.1.1"`（`protocolVersion=110` 不变），在玩家配置区新增 `telemetry.{enabled, writeCsv, showPostMatchHud, hudDurationSec, csvFileName}` 开关。
  - `Scripts/puppet.lua`：接管触发 `telemetry.startMatch`；复用 `syncDynamicSpeed` 的扛人结果与扑脸状态完成 `sampleCarrier` / `sampleFaceLatch` 采样（零新增查询）；换图清理当前对局同时保留上一局战报供大厅查看。
  - `Scripts/coopscale.lua`：`checkMatchEnd` 内采样敌方 `HasBeenCaptured?` 边沿（含原生先结算兜底采样）、接入 `onSelfRescue`（避免把 1v1 自救误计为队友解救）及全部胜负分支 `finishMatch`。
  - `Scripts/skills.lua`：`tryInstantJailCarried` 即时入笼写入 `onJailEvent(psFull)`（与 `coopscale` 去重，防末帧原生结算漏记），`rage` 挣脱成功写入 `onRageBreak`。
  - `Scripts/dcfallback.lua`：灭杀员掉线接入 `finishMatch("ai_fallback", "exterm_dc_...")`，敌方全员掉线延迟展示战报 `finishMatch("aborted", "all_enemies_dc", true)` + `showLastReport()`。
  - `Scripts/main.lua`：新增控制台命令 `dgex stats` 并更新帮助文案。
  - `tests/verify_v111_telemetry.ps1`（新建）：连续 3 轮 `-NoGameSync` 黄金烟雾 + CSV 表头/续写/环境变量覆盖 + 19 列全指标实机核验脚本。
- **实机验证证据（全部全绿，`0 DMP / 0 Lua 异常`，Steam 目录零触碰）**：
  - **静态校验**：`autopilot_guard.ps1 -Action verify-only` 23/23 脚本 `[OK]`（UTF-8 无 BOM、0 违禁 API、`proto=110`）。
  - **3 轮连续 `-NoGameSync` 黄金烟雾 + CSV 全指标验收**（`tests\evidence\v1.1.1\v111_telemetry_20261210_014611\REPORT.md`）：**3/3 连续 PASS**（每轮 14/14 场景 + 主客 `CompatCheck` 零报错 + `VersionCheck` 一致 + `9Z_SteamDirUntouched` PASS）；实盘 CSV 精确记录灭杀员胜（`grabs=2, jails=2, rescues=0, self_rescues=1, rage_breaks=1, face_latches=1, winner=exterminator, end_reason=all_captured`）与重试后浣熊胜（`winner=raccoons, end_reason=all_escaped`），Round 1 建表头 2 行 → Round 2 无重复表头续写至 4 行 → Round 3 `DGEX_TELEMETRY_CSV` 路径覆盖独立落盘 2 行且默认文件不变；截图 `shot_01_takeover_camcap.png` 核验双脚稳踩地面（`sinkCm=-2.2cm, ArmLen=400.0`）。
  - **三实例掉线专项回归**（`tests\evidence\v1.1.1\v081_disconnect_20261210_015237\SUMMARY.txt`）：**11/11 全部 PASS**（3 槽位 `v1.1.1`，`LuaErr=0 / DMP=0`），宿主机 CSV 准确追加 `1v2` 灭杀员掉线行（`3,2,client,...,ai_fallback,exterm_dc_ps_left_array`）与房主灭杀员行（`3,2,host,...,raccoons,all_escaped`）。
- **分支**：`v1.1.1-test`（`master` 仍保持 `v1.00` 正式版未动，本机 Steam 游戏目录零修改）。


---

## v1.1.2（T03：120ms + 1% 丢包高延迟客机手感极限打磨 — 2026-12-10）
- **主题**：针对客机灭杀员在 `clumsy 120ms RTT + 1% 丢包` 下的真实追击、二连踢、踹门、拾取、投掷与抓起手感进行 60Hz 遥测摸底与 6 项定向延迟补偿打磨（协议号保持 `protocolVersion=110` 向下兼容），全部经 Codex CLI 编码、Antigravity 审计并完成全套 120ms 自动化验收封存至 `v1.1.2-test`。
- **改动文件**（Codex 派单 `083039_t03_120ms_polish_v112`、`084728_t03_120ms_patch2_v112`、`093355_t03_kick_doonce_fix`、`094627_t03_kick_doonce_v2`）：
  - `Scripts/config.lua`：`version="1.1.1" -> "1.1.2"`（`protocolVersion=110` 不变），在 `netComp` 下新增 6 个独立可回退开关：`predictKickMontage`、`predictThrowMontage`、`fixKickComboAnim`、`compensateActionRange`、`grabWakeGrace`、`kickGlobalJitterSlack`（默认全 `true`）。
  - `Scripts/client.lua`：新增客机按 `H` 本地预测踢击与持物按 `Y` 本地预测投掷，并在收到房主多播重播时自动对齐进度（消除 120ms 下按键发呆与动画回退抽搐）。
  - `Scripts/puppet.lua`：在房主踢击全局防连发冷却中放行既有远程网络抖动容差（`kickGlobalJitterSlack`），消除客机连按被高延迟抖动误拒。
  - `Scripts/skills.lua`：
    1. 将 `extraRange` 与客机 `aimYaw` 补偿扩展至踢击、踹门、拾取、手动入笼与贴脸攻击兜底（`compensateActionRange`）；
    2. 倒地抓捕兜底新增贴脸刚起身宽限并在存在远程补偿时提前至 `170ms`（`grabWakeGrace`），根除 120ms 倒地末尾抓起漏判；
    3. 根治原版 `KickItemOutOfWayAnimation()` 1s `DoOnce` 吞掉二连踢第二脚动画问题（`fixKickComboAnim`）：针对 `Anim_Exterm_AttackKick_Montage`（0.70s，尾段 0.25s 自动淡出）在 450–555ms 二连踢时 `GetCurrentActiveMontage()` 已为 `nil` 而 `IsAnyMontagePlaying()` 仍持续返回 `true` 的 UE5 机制，改用 `getActiveMontage()`（活跃蒙太奇检测 + 停旧踢击 + 45ms 兜底与单调序号防跨图重入）实现第二脚同帧零延迟同步补播，且第一/三脚与原版踹门/受击蒙太奇零误补播。
  - `tests/verify_v112_120ms_feel.ps1`（新建）：一体化 120ms + 1% 丢包验收套件（Phase 1 交互手感探针 1A–1D + Phase 2 连续 3 轮 `-NoGameSync -NetProfile 120ms` 黄金烟雾 + Phase 3 双图 120ms 60Hz 丝滑度 QA + `9Z_SteamDirUntouched`）。
- **实机验证证据（全部全绿，`0 DMP / 0 Lua 异常`，Steam 目录零触碰）**：
  - **静态校验**：`autopilot_guard.ps1 -Action verify-only` 23/23 脚本 `[OK]`（UTF-8 无 BOM、0 违禁 API、`proto=110`）。
  - **一体化 120ms 全量套件一次全绿**（`tests\evidence\v1.1.2\v112_120ms_feel_20261210_094809\REPORT.md`）：
    - `1A_KickCombo_Predict_DoOnce` **PASS**（`cPredKick=True, cKicks=True/True, hRpcKicks=3, hKickMeta=True, hDoOnceFix=True, hDoorOpen=True`；日志证实二连踢第 2 脚 `+555ms` 到达时同帧补播 `ok=true via=Server8`）
    - `1B_Pickup_Throw_Predict` **PASS**（`hPickupEx=True, pickOk=True, cPredThrow=True, throwClrOk=True`）
    - `1C_Attack_KickJitterSlack` **PASS**（`cPredAtk=True, hRpcKicks=3, hKickReject=0`）
    - `1D_ProbeHealth_Cam_Shot` **PASS**（`LuaErr=0, DMP=0, verOk=True, shotOk=True, sinkCm=-2.2, ArmLen=400.0`）
    - `2_1 / 2_2 / 2_3_GoldenSmoke120ms` **连续 3/3 PASS**（每轮 14/14 场景 + 主客 `CompatCheck` + `VersionCheck proto=110` + `9Z_SteamDirUntouched`）
    - `3_Smoothness60Hz_120ms_2Maps` **ALL PASS**（`Map_Farm_01`：`58.8Hz, rubberband=0, zOsc=0, armSpikes=0, animFlicker=0, relZDrift=0cm, sinkCm=-2.2`；`Map_Hideout_01`：`58.8Hz, rubberband=0, zOsc=0, armSpikes=0, animFlicker=0, relZDrift=0cm, sinkCm=-2.2`）
    - `9Z_SteamDirUntouched` **PASS**（本机 Steam 目录前后快照逐字节一致）
  - **视觉审阅**：肉眼复核 `probe_120ms\shot_client_120ms_probe.png` 与 `v112_120ms_feel_g3_core14_20261210_095304\Client_Map_Farm_01_r1\shot_01_takeover_camcap.png`，灭杀员双靴稳踩地面、手电清晰、零陷地穿模悬空。
- **分支**：`v1.1.2-test`（`master` 仍保持 `v1.00` 正式版未动，本机 Steam 游戏目录零修改）。


---

## v1.2.0（T04：灭杀员战术感官与狩猎沉浸升级 — 原生语音/头顶反应粒子 + 手电光锥/关灯潜行听觉切换 + 奔跑/声源余波脉动 — 2026-12-10）
- **主题**：围绕 1vN 狩猎沉浸感与非对称博弈深度，推出独立模块 `Scripts/huntfeel.lua`（第 24 脚本，协议号保持 `protocolVersion=110` 零破坏），全部特性由 `config.huntFeel` 独立开关控制；经 Codex CLI 编码、Antigravity 逐行审计、双开专测与 6/6 连续 `-NoGameSync` 黄金烟雾全绿验证封存至 `v1.2.0-test`。
- **改动文件**（Codex 派单 `tests\codex_runs\20261210_103625_Write_t04_huntfeel_v120`）：
  - `Scripts/huntfeel.lua`（新建，360 行，仅依赖 `config`/`util`/`alerts`，零循环依赖）：
    1. **原生多播语音与 `!`/`?` 头顶反应粒子（`voiceAndReactions`）**：复用 `BP_Exterminator:HandlePlayExterminatorSound_Int`（按 `VoiceSetName` 适配 John/Joe 声线并走 `SC_Exterminator_VO` 防叠音）与 `ServerSpawnReactionParticle_Int`，在抓起（`grab`）、入笼（`jail`）、暴怒挣脱（`rage` + `!`）、手电照中（`spot` + `!`）及三级沙沙声（`hmm` + `?`）触发原版演出，关灯潜行时自动静默自动语音并保留主动暴怒反馈。
    2. **开手电光锥侦测 vs 关灯潜行听觉增益二元切换（`flashlightTactics`）**：开灯每 0.32s 对未躲藏/未入笼敌方浣熊做前方光锥（`<=1500cm, ±24°`）+ `AController:LineOfSightTo` 防穿墙视线检测（严禁使用禁用射线 API）；关灯自动停用光锥语音并联动 `alerts.lua` 增强听觉（三级沙沙声感知 `1050cm -> 1450cm`，二级声源模糊收敛 `240cm -> 160cm`，戴耳机 `NOSOUND` 时自动静默）。
    3. **奔跑/声源余波脉动（`scentTrailPulse`）**：房主端轻量采样敌方冲刺（水平速度 `>=420cm/s`）与二级声源留下的 `8s` 短暂余温点；灭杀员距余温 `4.5m..14m` 时通过 `alerts.emitTrailPulse` 单播青色微弧 `COLOR_CYAN`（不打 3D 标点、绝不暴露静止躲箱浣熊、6s 冷却）。
  - `Scripts/config.lua`：`version="1.1.2" -> "1.2.0"`（`protocolVersion=110` 不变），玩家配置区新增 `huntFeel` 整组开关与调参项。
  - `Scripts/alerts.lua`：新增 `COLOR_CYAN`、关灯听觉增益状态接口 `setStealthListening`、房主警报轻量观察回调 `setOnHostAlertCallback` 与 `emitTrailPulse`（复用 `PING_TYPE_RUSTLE_SILENT=3, subFlag=true` 单播，客机 `onClientPingReceived` 解码渲染 `[Alerts][LocalT4]`）。
  - `Scripts/skills.lua` / `Scripts/puppet.lua` / `Scripts/client.lua` / `Scripts/main.lua`：轻接入笼/暴怒/手电战术提示、接管/退出/换图清理、扛人边沿采样及 `dgex huntfeel` 状态命令。
  - `tests/verify_v120_huntfeel.ps1`（新建）与 `tests/DualAutoQA/Scripts/main.lua`（新增 `V120_*` 探针）：覆盖躲藏豁免、光锥清视线侦测、关灯听觉增强与语音静默、暴怒/抓起/入笼语音、客机奔跑余波青色弧单播、截图及连续 `-NoGameSync` 黄金烟雾。
- **实机验证证据（全部全绿，`0 DMP / 0 Lua 异常`，Steam 目录零触碰）**：
  - **静态校验**：`autopilot_guard.ps1 -Action verify-only` 24/24 脚本 `[OK]`（UTF-8 无 BOM、0 禁调、`proto=110`）。
  - **T04 专项双开探针**（`tests\evidence\v1.2.0\v120_huntfeel_20261210_110220\REPORT.md`）：**7/7 100% ALL PASS**——`1A_Spotlight_HideExempt_Voice_Particle`（`hideSpot=0, spot=1, voiceSpot=1, excl=1, warn=0`）、`1B_StealthAcoustic_And_Hmm`（`stealthOn=1, t3S=1 [maxDist=1450], t2S=1 [blur=160], sndSample=1, hmmOff=0, t3N=1 [maxDist=1050], hmmOn=1, quest=1`）、`1C_Rage_Grab_Jail_Voices`（`rage=1, grab=1, jail=1`）、`1D_Client_SprintTrail_CyanUnicast`（`sprint=1, pulse=2, hT4Remote=1, cLocalT4=1, status=1, warn=0`）、`1E_ProbeHealth_Version_Shots`（`HostLuaErr=0, ClientLuaErr=0, DMP=0, verOk=True, hShot=True, cShot=True`）、`9Z_SteamDirUntouched` PASS。
  - **连续 `-NoGameSync` 黄金烟雾回归**（`tests\evidence\v1.2.0\v120_huntfeel_20261210_105426\REPORT.md`，同版 24 脚本零改动连续 3/3 PASS，累计 6/6 PASS）：每轮 14/14 核心场景 + 双端 `CompatCheck` 零报错 + `VersionCheck proto=110` + `sinkCm=-2.2cm / ArmLen=400.0` + `9Z_SteamDirUntouched` 全部 PASS，并在真实对局日志中自然触发光锥发现、抓起/入笼/暴怒语音与声源余波。
  - **视觉审阅**：肉眼确认 `shot_v120_host_spotlight.png`（灭杀员头顶清晰浮现原生发光 `!` 粒子与前方手电光束）、`shot_v120_client_huntfeel.png` 与 `shot_01_takeover_camcap.png`（双靴稳踩地面、零陷地穿模悬空）。
- **分支**：`v1.2.0-test`（`master` 仍保持 `v1.00` 正式版未动，本机 Steam 游戏目录零修改）。


---

## v1.2.1（T05：等待期战术预览再进化 — 1–4 快捷战术地标视角 + 巡礼暂停 + `MC_ExtermOnHisWay` 警报节奏与倒计时 HUD + 落客点空间距离提示 — 2026-12-10）
- **主题**：在全 13 图 60 帧实机校准电影巡礼运镜（`previewcam.lua` / `previewpresets.lua`）基础上，全面升级开局灭杀员等待期的战术可读性与交互体验（房主与客机 100% 对等，协议号保持 `protocolVersion=110` 向下兼容），所有新增能力均由 `config.preMatchWait` 独立开关控制；经 FModel 蓝图复制属性核验、Codex CLI 编码、Antigravity 逐行审计、双开主客专项探针与连续 3 轮 `-NoGameSync` 黄金烟雾全绿验收封存至 `v1.2.1-test`。
- **FModel 蓝图发现与修复**：
  - 证实 `BP_GameState_C:MC_ExtermOnHisWay` 为 `NetMulticast`（警报触发时同步通知主客双端，随后 `Delay(ExterminatorArrivalDelay)` 默认 20s 才调用 `CallVanMove`），而 `StartGameThreshold` 未带 `Net` 标记（客机恒为 CDO `10`）。据此修复客机不再因未复制的 `StartGameThreshold` 误判警报触发，改由 `MC_ExtermOnHisWay` 热重载安全钩子 + `OC_ExterminatorAlert("EXTERMINATOR IS COMING")` + `vanHasMoved` 协同驱动，并在潜入期按 `DifficultyLevel` 公式估算客机警戒百分比。
  - 复用 `BP_Cage_C.WalkToCageSpot`（铁笼门正前方可通行空地）与 `BP_RaccoonBurrow_C.CameraStartDirection`（地洞原生开局空旷朝向）区分室内/室外安全机位参数，零穿墙零虚空。
- **改动文件**（Codex 派单 `tests\codex_runs\20261210_113709_Write_t05_preview_v121`）：
  - `Scripts/config.lua`：`version="1.2.0" -> "1.2.1"`（`protocolVersion=110` 不变），在 `preMatchWait` 新增 `tacticalViews = true`、`showArrivalRhythm = true`、`autoCutToVanOnMove = true`。
  - `Scripts/previewcam.lua`（1,002 行）：新增 `1` 巡礼/暂停恢复、`2` 铁笼方位（未现身标“铁笼落位”）、`3` 地洞撤离（多地洞连按循环 `1/N`）、`4` 货车落客/大厅进场区、`空格` 巡礼顺切/战术点循环与 `dgex cam <tour|cage|burrow|van|pause>`；新增 `MC_ExtermOnHisWay` 热重载安全钩子与四阶段到达节奏/倒计时 HUD（`pre_alarm` 警戒%或限时倒计时 / `alarm_delay` 1s 刷新抵达倒计时 / `van_moving` 下车倒计时 / `van_arrived`）；新增战术点距落客点水平距离与楼层差提示（如 `距落客点51m 同层`）；货车真正移动时自动切回入场追焦（倒计时期间仍允许自由查 1–4 战术点）；`getStatusString()` 保留既有前缀 100% 兼容。
  - `Scripts/puppet.lua` & `Scripts/client.lua`：接入等待期 `1–4` 数字键路由、`previewSelectMode`、客机 `OC_ExterminatorAlert` 原版 `"EXTERMINATOR IS COMING"` 警报联动及备战提示更新。
  - `Scripts/main.lua` & `Scripts/dualtest.lua`：新增 `dgex cam` 控制台命令与帮助说明；`dualtest.lua` 补充 `SPACE_BAR = "SpaceBar"` 并将兜底定时器统一为 `ExecuteInGameThreadWithDelay`（彻底消除残留 `LoopAsync`）。
  - `tests/verify_v121_preview.ps1`（新建）与 `tests/DualAutoQA/Scripts/main.lua`（新增 `V121_ADD_ALARM_PROGRESS`、`V121_TRIGGER_ALARM_DELAY`、`V121_DUMP_HUD`）。
- **实机验证证据（全部全绿，`0 DMP / 0 Lua 异常`，Steam 目录零触碰）**：
  - **静态校验**：`autopilot_guard.ps1 -Action verify-only` 24/24 脚本 `[OK]`（UTF-8 无 BOM、0 禁调、`proto=110`）。
  - **T05 主客等待期专项探针**（`tests\evidence\v1.2.1\v121_preview_20261210_120217\REPORT.md`）：**6/6 100% ALL PASS**——`1A_Host_PreWait_Tactical_Parity`（房主巡礼/暂停/铁笼/地洞/落客点全通）、`1B_Client_PreWait_Tactical_Views_And_Shots`（客机巡礼 `1/4` + 暂停恢复 + 铁笼/地洞/落客点 + `SPACE` 战术循环 + `cam tour` + 三视角截屏）、`1C_Client_AlarmRhythm_Countdown_AutoCut_Takeover`（`AddToStartGameThreshold(4)` 客机精确显示 `警戒 16%` 且不提前误触警报 → `server_StartGame(false)` 触发 `MC_ExtermOnHisWay` 进入 `phase=alarm_delay` 与 `警报已响 · 约20s抵达` → 倒计时内仍可切 `3` 查看地洞 → 货车驶入自动切追焦 `autoCut=True` → 无缝接管 `tookOver=True` 并干净退出）、`1D_ProbeHealth_And_Version`（`HostLuaErr=0 / ClientLuaErr=0 / DMP=0 / proto=110`）、`9Z_SteamDirUntouched` PASS。
  - **连续 3 轮 `-NoGameSync` 黄金烟雾回归**（`tests\evidence\v1.2.1\v121_preview_20261210_114942\REPORT.md`，同版 24 脚本零改动连续 3/3 PASS）：每轮 14/14 场景 + 主客 `CompatCheck` 零报错 + `VersionCheck proto=110` + `sinkCm=-2.2cm / ArmLen=400.0` + `9Z_SteamDirUntouched` 全部 PASS。
  - **视觉审阅**：肉眼确认 `shot_v121_client_burrow.png`（地洞居中、视野开阔无遮挡）、`shot_v121_client_cage.png`（铁笼落位红谷仓前院开阔无穿墙）、`shot_v121_client_dropoff.png`（货车落客车道构图自然）及烟雾第 3 轮 `shot_01_takeover_camcap.png`（双靴稳踩地面 `sinkCm=-2.2cm`、手电清晰、0 陷地穿模悬空）。
- **分支**：`v1.2.1-test`（`HEAD=33c840f2`，`master` 仍保持 `v1.00` 正式版未动，本机 Steam 游戏目录零修改）。


---

## v1.2.2（T06：灭杀员局内主动战术技能「现场布设捕鼠夹」 — `Scripts/tactical.lua` 第 25 脚本 + 双向博弈与四大公平护栏 + 6/6 连续黄金烟雾全绿 — 2026-12-10）
- **主题**：围绕 1vN 非对称主动战术博弈与公平反制空间，在保持 `protocolVersion=110` 向下兼容的前提下，新增独立模块 `Scripts/tactical.lua`（第 25 脚本，412 行），赋予房主与客机灭杀员 100% 对等的局内主动技能——**按 `V` 键（或 `dgex trap`）现场布设原生捕鼠夹（`BP_Mousetrap_C`）**，全功能由 `config.tactical` 独立开关可控；经 FModel 蓝图核验、Codex CLI 编码、Antigravity 逐行审计、双开主客全场景探针与连续 6/6 `-NoGameSync` 黄金烟雾全绿验收封存至 `v1.2.2-test`。
- **FModel 蓝图依据与双向反制设计**：
  - 证实 `/Game/BP/Gameplay/Traps/BP_Mousetrap.BP_Mousetrap_C` 被 `BP_Raccoon.cpp:L21085` 硬引用全图常驻，原生 `bReplicates=true`（房主生成后 UE5 自动复制到所有客机），`TriggerVolume` 对 `ECC_Vehicle(6)` 忽略（自动避开隐藏 `driverPawn`）、对 `Pawn / PhysicsBody / ThrownItem` 重叠触发，有效半长 `28cm×16.8cm`（前方 `115cm` 落位距灭杀员 `CapsuleRadius=40cm` 留有 `39cm` 安全净空，刚放绝不自踩）。
  - 浣熊具备完整原版反制空间：可见原生红色发光轮廓 `GlowMesh`、可扔物或近战安全拆夹、戴谨慎帽享 1s 警告，且灭杀员若后续追击/扛人踩中自己布设的夹子同样会被原生 `StunAndDropRaccoon_Int` 夹晕 5s 并摔下扛着的浣熊（请君入瓮反转博弈）；浣熊踩中后原生触发 2.25s 击倒 + `sfx_mousetrap_Cue` + `NS_SetOffTrap` + `ReportNoiseEvent(8000)` 无缝联动现有 `alerts.lua` 二级声源警报。
  - 内置四大公平护栏：`18s` 冷却、同层铁笼/地洞 `400cm` 禁区（`|dz|<=220cm` 不误拦不同楼层）、已有未触发捕鼠夹 `160cm` 间距、场上活跃上限 `3` 枚（满额先确认新夹生成成功再静默回收最早一枚，不制造假噪音）；硬直/扛人/入笼交接/滞空/反守门惩罚期禁止布设；任意前置失败零冷却消耗（客机本地共用预检 + 房主拒绝 `[捕鼠夹失败]` 回退 + 3s 旧房主超时回退）。
- **改动文件**（Codex 派单 `tests\codex_runs\20261210_123837_Write_t06_tactical_v122`）：
  - `Scripts/tactical.lua`（新建，412 行，第 25 脚本，仅依赖 `config`/`util`/`alerts`/`anticamp` 零循环依赖）：实现 `checkPlacementZone`（主客共用）、`placeMousetrap`（`BeginDeferredActorSpawnFromClass` + `Instigator=exterm` + `FinishSpawningActor` 及 `world:SpawnActor` 兜底、`FlushNetDormancy/ForceNetUpdate`、原生 `Anim_Take_From_Floor1-trap_Montage` 1.35x 同步播放且尊重手电隐藏态、`NS_LittlePuff_02` 烟尘粒子、非静默态语音、热重载安全 `server_DeactivateTrap` 钩子记录 `[Tactical][TrapTriggered]`）、`onDetach`、`reset`、`logStatus`。
  - `Scripts/config.lua`：`version="1.2.1" -> "1.2.2"`（`protocolVersion=110` 不变），新增 `tactical` 整组 12 项开关/调参与 `keys.placeTrap = "V"`。
  - `Scripts/netbridge.lua`：新增技能码 `placeTrap = 7` 双向映射（旧版房主自动忽略，零协议破坏）。
  - `Scripts/puppet.lua` / `Scripts/client.lua` / `Scripts/main.lua` / `Scripts/hints.lua`：接入房主 `M.skillPlaceTrap(hint)` 与客机 `triggerPlaceTrap` 零假冷却预检/确认回退、绑定 `V` 键与 `dgex trap` / `dgex tactical`、更新 `F1` 键位卡与开局速查。
  - `tests/verify_v122_tactical.ps1`（新建）与 `tests/DualAutoQA/Scripts/main.lua`（新增 `V122_COUNT_TRAPS`、`V122_MOVE_OPEN_SPOT`、`V122_STEP_ON_NEAREST_TRAP`、`V122_ENEMY_STATE`）。
- **实机验证证据（全部全绿，`0 DMP / 0 Lua 异常`，Steam 目录零触碰）**：
  - **静态校验**：`autopilot_guard.ps1 -Action verify-only` 25/25 脚本 `[OK]`（UTF-8 无 BOM、0 禁调、`proto=110`）。
  - **T06 一体化专项探针 + 连续 3 轮 `-NoGameSync` 黄金烟雾**（`tests\evidence\v1.2.2\v122_tactical_20261210_125524\REPORT.md`，**10/10 100% ALL PASS**；连同首轮同版 25 脚本 3/3 烟雾累计连续 **6/6 PASS**）：
    - `1A_Host_AntiCamp_Place_Replicate_Cooldown` **PASS**（铁笼 4m 禁区拦截 `nearRej=1` 且 `cdRem=0.0s` → 开阔地立即布设 `placed=1`、`montage=true vfx=true`、主客同步递增 `hAct=8/base7, cAct=8/base7` → 紧接按 `V` 触发 `cdRej=1`）
    - `1B_Raccoon_Trigger_Knockout_And_AlertT2` **PASS**（敌方浣熊踩中玩家新布夹 `BP_Mousetrap_C_2147480523` → 原生击倒 `rag=True` + `[Tactical][TrapTriggered] active=0/3` `trigDelta=1` + `[Alerts][T2] 捕鼠夹触发` `t2Delta=1` + 活跃回落 `7/base7`）
    - `1C_SpacingZeroCd_Cap3_And_FifoRecycle` **PASS**（18s 真实冷却自然到期 → 同位叠夹拒绝 `spaceRej=1` 零冷却消耗 → 侧移立即补放 `active=2/3` → `active=3/3` → 第 4 枚触发 `[Tactical][TrapRecycle]` 静默回收最老夹子 `active=3/3 recycled=true`、`liveAct=10/base7`）
    - `1D_Client_ZeroFalseCd_RemotePlace_Shot` **PASS**（`RETRY_MISSION` 重置干净 → 客机铁笼旁本地预检拦截零发包 `cNoSpamCage=True` → 移至空地立即 `cSend=1` → 房主生成 `hPlaced=1` `active=1/3` → 客机复制 `cLiveAct=8`）
    - `1E_ProbeHealth_Version_Shots` **PASS**（`HostLuaErr=0 / ClientLuaErr=0 / DMP=0 / proto=110 / hShot=True / cShot=True`）
    - `2_1 / 2_2 / 2_3_GoldenSmoke` **连续 3/3 PASS**（14/14 场景 + 双端 `CompatCheck` + `sinkCm=-2.2cm / ArmLen=400.0`）+ `9Z_SteamDirUntouched` **PASS**。
  - **视觉审阅**：肉眼确认 `shot_v122_host_trap.png`、`shot_v122_client_trap.png`（主客视角下新布设的红光捕鼠夹紧贴农场地表位于双靴正前方，零悬空零陷地零自踩）及烟雾第 3 轮 `shot_01_takeover_camcap.png`（双靴稳踩地面 `sinkCm=-2.2cm`、手电清晰、0 穿模悬空）。
- **分支**：`v1.2.2-test`（`HEAD=bc871c52`，`master` 仍保持 `v1.00` 正式版未动，本机 Steam 游戏目录零修改）。


---

## v1.3.0（T07：单 Boss 图 `Map_Hideout_02` 1vN 非对称模式原型 — `Scripts/bossfight.lua` 第 26 脚本 + 炸药反自拾/二阶段狂暴/战败冻结撤离 win + `PlayerArray` 重开加速修复 — 2026-12-10）
- **主题**：将原本回退原版合作的 `Map_Hideout_02`（*Belly of the Beast*，单 Boss John）接入 1vN 对抗玩法（`Map_Hideout_1B` 双 Boss 仍精确走 `[BossGuard]` 合作回退），在保持 `protocolVersion=110` 向下兼容的前提下新增第 26 个 Lua 脚本 `Scripts/bossfight.lua`（173 行）；全部行为由 `config.bossMaps` 独立开关控制。经 FModel 反编译核验、Codex CLI 编码、Antigravity 审校、`verify_v130_boss_hideout02.ps1` 单进程 3 轮 Boss 循环与 `-NoGameSync` 黄金烟雾 10/10 全绿验收封存至 `v1.3.0-test`。
- **FModel 蓝图发现与关键工程修复**：
  1. `BP_TreasurePedestal.cpp` 触发流程：`TriggerBossSequence()` 先激活藏身衣柜中的 John 并启动 `StartBossFight_Int()`，随后延迟 `RevealTaskDelay = 10s` 显露隐藏任务 `hideout2_defeatjohn`（`BossHP`）；当 `Vault` + `BigTeddy` + `hideout2_defeatjohn` 三项齐完成时 `BP_GameState` 原生调用 `OpenEscapeForRaccoons()`。
  2. **修复 `RETRY_MISSION` 同图重开 7 秒等待隐患（`Scripts/puppet.lua:L3294-3320` + `config.filterArrivalPCsByWorld = true`）**：证实同图 `SeamlessTravel` 后新旧世界 `World:GetFullName()` 相同且未 GC 旧 `PlayerController` 仍有效，导致 `FindAllOf("PlayerController")` 误计 4 个控制器（实际 2 人）拖满 `maxWaitSec = 7.0s`。改为优先读取活跃世界 `GameState.PlayerArray:GetArrayNum()`，使同图重开后按配 `arrivalWaitSec = 1.0s` 准时接管。
  3. **修复 `skills.lua` Shipping 环境 `IsHidden()` 异常中断日志问题**：`isDynamiteBlocked` 将 `bHiddenInGame`、`IsHidden()` 与 `GetAttachParentActor()` 拆分为独立 `pcall`，确保稳定输出 `[BossFight] 已阻止 Boss John 拾取炸药` 并拦截自拾炸药。
- **改动文件**：
  - `Scripts/bossfight.lua`（新建，173 行，第 26 脚本）：地图判别/双 Boss 回退门控、`scaleBossHealth`（1/2/3 敌方浣熊分别缩放 Boss HP `60/90/120` 含首轮满血回填纠偏）、`isDynamiteActor`（类与 `ItemID` 双识别）、`isBossDefeated`、主客战败清除扛人/双端告警与状态诊断 `dgex boss`。
  - `Scripts/config.lua`：`version="1.2.2" -> "1.3.0"`（`protocolVersion=110` 不变），新增 `filterArrivalPCsByWorld = true` 与 `config.bossMaps`（`enabled=true`, `hideout02=true`, `hideout1B=false`, `arrivalWaitSec=1.0`, `bossHpByRaccoons={[1]=60,[2]=90,[3]=120}`, `freezeOnDefeat=true`, `preventBossSelfDynamite=true`）。
  - `Scripts/lobbyflow.lua` / `Scripts/previewcam.lua` / `Scripts/puppet.lua` / `Scripts/skills.lua` / `Scripts/client.lua` / `Scripts/main.lua`：接入 `Map_Hideout_02` 放行与开局 `VaultDoor` 合作缩放、等待期 Boss HUD 文案、Boss 觉醒延迟到场 `1.0s` 接管、`bossP2` 狂暴移速曲线（实测 `518 -> 647`）、禁止 Boss 自拾炸药、战败（`Defeated`/`Dead`）原地冻结并双端禁技能直至浣熊撤离胜利，以及 `dgex boss` 查询命令。
  - `tests/verify_v130_boss_hideout02.ps1`（新建）与 `tests/DualAutoQA/Scripts/main.lua`（新增 `V130_LOAD_MISSION`、`V130_BOSS_STATE`、`V130_TRIGGER_BOSS`、`V130_DAMAGE_BOSS`、`V130_PLACE_DYNAMITE`、`V130_ESCAPE_ENEMY`）。
- **实机验证证据（10/10 ALL PASS，`HostLuaErr=0 / ClientLuaErr=0 / DMP=0`，Steam 目录零触碰）**：
  - **静态校验**：`autopilot_exec.ps1 -Op guard -Action verify-only` **26/26 脚本 `[OK]`**（UTF-8 无 BOM、0 违禁 API、`proto=110`）。
  - **T07 `verify_v130_boss_hideout02.ps1` 全量报告**（`tests\evidence\v1.3.0\v130_boss_hideout02_20261210_135832\REPORT.md`，**10/10 100% ALL PASS**）：
    - `0_StaticAndMirrorSync` **PASS**（`26` 脚本校验及双开四镜像 SHA-256 同步）
    - `1A_R1_Mode_VaultScale_PreWait` **PASS**（`bossGuard=0, numP=1, vaultCoop=false/1, hp=100 maxHp=100`）
    - `1B_R1_TriggerBoss_Takeover_HP60` **PASS**（触发 `BP_TreasurePedestal_C_0` → `1.0s` 自动接管房主 Boss John → `150/150 -> 60/60`，`hp=60 maxHp=60, inBoss=true, arrived=true`）
    - `1C_R1_AntiDynamite_Phase2_Speed` **PASS**（投放 `dynamite_01` 并清场尝试 `dgex pickup` → 日志 `[BossFight] 已阻止 Boss John 拾取炸药` 且零误拾；造成 35 伤 → `hp=25 maxHp=60, phase2=true`，触发 `[DynSpeed] 模式切换 bossP2 -> target=647 synced=647`）
    - `1D_R1_BossDefeatFreeze_RaccoonEscapeWin` **PASS**（击杀至 `hp=-5, def=true, dead=true` → 原生开启逃脱 `escOpen=true`，`immobilized=true reason=exterm.Defeated`，攻/夹/暴怒全部受阻 `noTrap=True` → 浣熊撤离判定 `won=true`）
    - `2_R2_ClientBoss_Takeover_Defeat_Win` **PASS**（`RETRY_MISSION` → 客机接管 Boss John `tkDelta=1, hp=60 maxHp=60` → 战败后客机技能拦截 `cBlk=True` → 逃脱 `won=true`）
    - `3_R3_HostBoss_Cycle_And_Trap` **PASS**（二连 `RETRY_MISSION` → 房主再次接管 `tkDelta=1, hp=60/60` → 存活期布设捕鼠夹 `trapR3=1`）
    - `4_ProbeHealth_Version_Shots` **PASS**（`HostLuaErr=0 / ClientLuaErr=0 / DMP=0 / verOk=True / shots=True/True/True`）
    - `5_1_GoldenSmoke` **PASS**（`-NoGameSync` `Map_Farm_01` 14/14 核心 + 双端 `CompatCheck`，`v130_boss_hideout02_g1_20261210_140008`）
    - `9Z_SteamDirUntouched` **PASS**（本机 Steam 目录前后快照逐字节一致）
  - **视觉审阅**：肉眼确认 `shot_v130_host_boss_takeover.png`（房主接管 Boss John 持发光电扫帚稳踩地面）、`shot_v130_host_boss_defeated.png`（战败跪地头顶眩晕金星且面前 `dynamite_01` 未被拾取）、`shot_v130_client_boss_takeover.png`（客机接管同款 Boss 外观与手电正常）及黄金烟雾 `shot_01_takeover_camcap.png`（`sinkCm=-2.1cm / ArmLen=400.0`），均无穿模、陷地或视觉故障。
- **分支**：`v1.3.0-test`（基于 `v1.2.2-test`，`master` 仍保持 `v1.00` 正式版未动，本机 Steam 游戏目录零修改）。


---

## v1.3.1（T07b：双 Boss 图 `Map_Hideout_1B` John→Joe 顺序接力 1vN 原型 — 2026-12-10）
- **主题**：在保持 `protocolVersion=110` 向下兼容的前提下，将双 Boss 图 `Map_Hideout_1B`（*Operation: Jimothy* / `heist_hideout`）接入 1vN 对抗玩法：Phase 1 由房主/客机接管 Boss John（`BP_Exterminator_C_0`），禁止 Boss 自拾炸药并保留双锁孔金库门 `req=2/2`；通过压制 `WatchMainBossHP` 衣柜 `TriggerHPPercent -> 0` 实现受控**顺序接力（Sequential Relay）**——在 John 战败后保留其跪地遗体与眩晕金星、`delay=0.65s` 后唤醒并无缝将控制权移交至持钉耙 Boss Joe（`BP_Exterminator_Joe_C_0`），直至双 Boss 皆败 + 救出 Jimothy 后开启逃脱结算。全部能力由 `config.bossMaps.hideout1B` 及子开关独立可控。
- **FModel 蓝图发现与关键工程实现**：
  1. `DT_Heist_1Player.json` / `BP_VaultKeyDoor.cpp` / `BP_HideoutDoors.cpp` / `BP_BossNPCCloset.cpp` / `BP_Exterminator_Joe.cpp` 核验：`Map_Hideout_1B` 无货车，`BP_VaultKeyDoor_C_0` 需两把 Boss 掉落钥匙（`RequiredCount=2, RequiredKeyholes=2`），`BP_BossNPCCloset_C_1` 原生默认 `WatchMainBossHP=true, TriggerHPPercent=66` 会在 John 66% 血同时放出 AI Joe 导致双线并发，且 `BP_Exterminator.cpp:L7401` 要求 `InBossFight=true` 才可正常受击。
  2. `coopscale.lua` 从 `TARGET_CLASSES` 中移除 `"BP_VaultKeyDoor_C"`，精确保留 `Map_Hideout_1B` 双钥匙开门闭环，同时保持 `BP_HideoutDoors_C`（`IsCoOpInteractible=false / CustomPlayerCount=1`）按敌方浣熊数缩放。
  3. `bossfight.lua`（扩展至 `334` 行）新增 `isHideout1BEnabled`、`isJoeBoss`、`shouldFreezeOnDefeat`、`configureHideout1BClosets`、`findNextRelayBoss`、`ensureRelayBossActivated` 与按 Actor 独立记账的 `scaledByActor` HP 缩放（John `50/75/100`、Joe `45/70/90`）。
  4. `puppet.lua` 与 `client.lua` 实现接力状态机：`tickDefeatedBoss()` 在 `hideout1BRelayDelaySec=0.65` 后使战败 John 执行 `AI_SetExterminatorDead_Int(true)`、`opts.isBossRelay` 脱离，再以 `opts.preserveSession` 无缝挂载到激活的 `BP_Exterminator_Joe_C_0`；客机 `client.lua` 检测到 `attachedNow ~= S.exterm` 时自动 `exitClientMode(false, true) -> enterClientMode(..., attachedNow, true)` 完成零断线交接。
  5. `previewpresets.lua` / `previewcam.lua` / `skills.lua` / `lobbyflow.lua` 泛化 Boss 图准入与动态 Boss 文案，并补齐 `map_hideout_1b` 等待期预览机位。
- **改动文件**：
  - `Scripts/config.lua`：`version="1.3.0" -> "1.3.1"`（`protocolVersion=110`），开启 `bossMaps.hideout1B = true` 并新增 `hideout1BRelayToJoe`、`hideout1BSequentialRelay`、`hideout1BRelayDelaySec = 0.65`、`hideout1BJohnHpByRaccoons = {[1]=50,[2]=75,[3]=100}`、`hideout1BJoeHpByRaccoons = {[1]=45,[2]=70,[3]=90}`。
  - `Scripts/bossfight.lua` / `Scripts/coopscale.lua` / `Scripts/puppet.lua` / `Scripts/client.lua` / `Scripts/skills.lua` / `Scripts/lobbyflow.lua` / `Scripts/previewpresets.lua` / `Scripts/previewcam.lua`。
  - `tests/verify_v131_boss_hideout1b.ps1`（新建）与 `tests/DualAutoQA/Scripts/main.lua`（新增 `V131_LOAD_MISSION`、`V131_STATE`、`V131_DAMAGE_TARGET`、`V131_COMPLETE_RESCUE`）。
- **实机验证证据（ALL PASS，`HostLuaErr=0 / ClientLuaErr=0 / DMP=0`，Steam 目录零触碰）**：
  - **静态校验**：`autopilot_exec.ps1 -Op guard -Action verify-only` **26/26 脚本 `[OK]`**（UTF-8 无 BOM、0 违禁 API、`proto=110`）。
  - **T07b `verify_v131_boss_hideout1b.ps1` 全量报告**（`tests\evidence\v1.3.1\v131_boss_hideout1b_20261210_143509\REPORT.md`，**9/9 100% ALL PASS**）：
    - `0_StaticAndMirrorSync` **PASS**（26 脚本校验及 DualTest 四镜像 SHA-256 一致同步）
    - `1A_R1_HostJohn_HP50_Doors_Closet0` **PASS**（`bossGuard=0, numP=1, hideDoor=false/1, keyDoor=req=2/2, closet=0.0/false, john=[arr=true,inB=true,hp=50/50], joe=[arr=false,inB=false,rake=true]`）
    - `1B_R1_AntiDyn_SeqCloset_RelayJoe_HP45` **PASS**（`dyn=True` 防自拾炸药生效；John `22/50 (p2=true)` 时 `closet=0.0/false`、Joe 未提前放出；John 阵亡 `-8/50` 掉落钥匙 `keys=1` 后 `closet=0.0/true`，自动接力切至 `joe=[arr=true,inB=true,hp=45/45,rake=true,par=BP_Raccoon_C]` `relay=True`）
    - `1C_R1_BothDefeated_Freeze_Rescue_Win` **PASS**（Joe 击杀 `-5/45 def=true dead=true, keys=2` → 战败冻结 `noTrap=True` → 补全任务 `escOpen=true, inBoss=false` → 浣熊撤离胜利 `won=true`）
    - `2_R2_ClientRelay_JohnToJoe_Defeat_Win` **PASS**（`RETRY_MISSION` → 客机接管 John → 阵亡接力 Joe `[BossFight][Client] 检测到 Boss 接力切换 -> BP_Exterminator_Joe_C_0`，`tkDelta=2, cRelay=2` → Joe 战败客机技能冻结 `cBlk=True` → 逃脱 `won=true`）
    - `3_R3_HostCycle_RelayJoe_And_Trap` **PASS**（二连 `RETRY_MISSION` → 房主 John→Joe 接力 `tkDelta=2` → Joe 存活期布设捕鼠夹 `trapR3=1`）
    - `4_ProbeHealth_Version_Shots` **PASS**（`HostLuaErr=0 / ClientLuaErr=0 / DMP=0 / verOk=True / shots=True/True/True`）
    - `5_1_GoldenSmoke` **PASS**（`-NoGameSync` `Map_Farm_01` 14/14 核心场景 + 双端 `CompatCheck`，`v131_boss_hideout1b_g1_core14_20261210_143642`）
    - `9Z_SteamDirUntouched` **PASS**（本机 Steam 目录前后快照精确一致）
  - **视觉审阅**：肉眼审阅 `shot_v131_host_john_takeover.png`（房主接管 John 双靴稳踩地面、手电点亮）、`shot_v131_client_joe_relay.png`（客机接力切换至持钉耙 Joe、近旁跪地眩晕金星 John 同框且双靴稳踩木地板）、`shot_v131_host_joe_relay.png`（房主切 Joe 后仓内手电正常、零陷地）及黄金烟雾 `shot_01_takeover_camcap.png`（`sinkCm=-2.2cm / ArmLen=400.0`），均无穿模、陷地或悬空故障。
- **推送分支与 Tag**：研发主干 `dev` / 自动 Tag `v1.3.1-beta`（`master` 保持 `v1.00` 正式版未动，本机 Steam 目录零修改）。


---

## v1.3.2（T08：常规图特色机制深度适配巡检 + PC2 工具链 P1 修复 — 2026-12-10）
- **主题**：针对 M2 13 张常规地图的特殊门、传感器、监控摄像头、警犬及火警开关开展 FModel 蓝图深度巡检与全开关可控升级（协议号保持 `protocolVersion=110` 不变），同步修复 PC2 3090 测试台反馈的两项 `pc2_qa_poller.ps1` P1 工具链缺陷；全流程经 Codex CLI 编码、Antigravity 审计与单次双开跨 5 图 6 轮实机回归验收封存至 `dev`（Tag `v1.3.2-beta`）。
- **FModel 根因与方案依据**：
  1. **`BP_OneWayDoor_C` / `BP_OneWayDoor_DoubleDoor_C` 踹门漏接**：FModel `BP_OneWayDoor.cpp:L228-235, L404-441` 与 `BP_OneWayDoor_DoubleDoor.cpp:L1-173` 证实两者继承自 `BP_InteractableActor_C` 而非 `BP_Door_C`，故此前 `Scripts/skills.lua` `SWING_DOOR_CLASSES` 漏掉两类特殊单向门；且 `IsRequestorOnOpenSide` 显式放行非 `i_Raccoon_C` 角色。
  2. **隐藏 `driverPawn` 误触陷阱与动物假警报**：FModel `BP_Trap_SecurityCamera.cpp:L1091, L1148-1157` 扫描 `[0x2 Pawn, 0x6 Vehicle]` 并检测 `!GetIsHiding_Int` 的 `i_Raccoon_C`；`BP_Trap_MotionSensor.cpp:L383, L901-911` 扫描 `[0x2 Pawn, 0x6 Vehicle, 0x3 Visibility]` 并检测 `!i_Human_C && VSize(Velocity) > 100`；`BP_MinorAI_Dog.cpp:L126` / `BP_HumanAIController.cpp:L9146` 传第 10 蓝图参数 `MinorAITarget`。由于 `driverPawn.CapsuleComponent` 需保持 `ObjectType=6 (ECC_Vehicle)` 与行走碰撞以避开近战自伤，改在 `alerts.lua` 对监控自瞄周期清零并对仅因 `driverPawn` 触发的监控/红外/动物警报精确拦截（850cm 内存在非驱动真实浣熊时绝不误拦）。
  3. **原生遗漏 `GetController()` 的大门与火警警报修复**：FModel `BP_SecurityWingDoors.cpp:L78` 与 `BP_BarnDoors.cpp:L80` 存在原版蓝图漏调 `GetController()` 的 Bug（`Cast<IBPI_HumanAIController_C*>(Exterminator)` 恒失败），导致打开安保区大门（`Map_Office_02`）与谷仓大门（`Map_Farm_01`）从不通知灭杀员；`BP_FireAlarmSwitch.cpp:L99`（`Map_School_02`）仅发 `2000cm` 通用噪音。现均在 `alerts.lua` 挂接并支持主客双端专用中文来源提示。
- **改动文件**：
  - `Scripts/config.lua`：`version="1.3.1" -> "1.3.2"`（`protocolVersion=110`），新增 `config.mapFeatures` 5 项配置（`enabled`、`oneWayDoubleDoorKick`、`preventDriverTrapFalseAlarms`、`coopDoorAndFireAlarmAlerts`、`clearSecurityCamSelfTrackSec=0.15`）。
  - `Scripts/skills.lua`：新增 `SPECIAL_ONEWAY_DOOR_CLASSES`，在 `kickDoorsNear` 复用距离/锥角判定调用 `MeleeBreakOpen_Int(nil)`（兜底 `Server_GenericToollessInteraction(nil)`）破除单向特殊门且不误计浣熊任务进度。
  - `Scripts/alerts.lua`：扩展 `registerOnce` 转发至第 11 参数 `a11`（`MinorAITarget`），新增 `suppressDriverTrapFalseAlarm`、每 `0.15s` 监控摄像头自瞄清零巡检、`BP_SecurityWingDoors_C` / `BP_BarnDoors_C` / `BP_FireAlarmSwitch_C` 挂接与按开关/门每局防抖（含客机 `actorParam` 来源识别）。
  - `tests/pc2_qa_node/pc2_qa_poller.ps1`：修复 PC2 报告的 `.ps1` 路径重写剥离 UTF-8 BOM 导致中文 PowerShell 5.1 解析失败（改写 `.ps1` 保留 BOM）及 `${qaBranch}?` 变量吞问号 Bug。
  - `tests/verify_v132_map_features.ps1`（新建）与 `tests/DualAutoQA/Scripts/main.lua`（新增 `V132_TRAVEL`、`V132_PLACE_SPECIAL_DOOR`、`V132_SPECIAL_DOOR_STATE`、`V132_TEST_DOG_ALERT`、`V132_TEST_SECURITY_WING_DOOR`、`V132_TEST_MOTION_SENSOR`、`V132_TEST_FIREALARM`、`V132_TEST_SECURITY_CAM`、`V132_TEST_BARN_DOOR`）。
- **实机验证证据（ALL PASS，`HostLuaErr=0 / ClientLuaErr=0 / DMP=0`，Steam 目录零触碰）**：
  - **静态校验**：`autopilot_exec.ps1 -Op guard -Action verify-only` **26/26 脚本 `[OK]`**（UTF-8 无 BOM、0 违禁 API、`proto=110`）。
  - **T08 `verify_v132_map_features.ps1` 全量报告**（`tests\evidence\v1.3.2\v132_map_features_20261210_150101\REPORT.md`）：**10/10 100% ALL PASS**（单次双开跨 5 张地图 6 轮测试 + 黄金烟雾）：
    - `0_StaticAndMirrorSync` **PASS**（26 脚本校验及 DualTest 四镜像 SHA-256 同步）
    - `1A_R1_Hideout01_Host_DoubleDoor_Dog` **PASS**（`kick=1, BP_OneWayDoor_DoubleDoor_C act=1, dogSup=1, dogFalse=0, dogReal=1`）
    - `1B_R2_Hideout01_Client_DoubleDoor_Dog` **PASS**（`RETRY_MISSION` 客机破双扇单向门 `kickDelta=1, act=1, dogSup=1`）
    - `1C_R3_Office02_WingDoor_MotionSensor` **PASS**（`BP_SecurityWingDoors_OneDoor_C total=3 scaled=3, wingAlert=1, msSup=1, msFalse=0, msReal=1`）
    - `1D_R4_School02_Client_FireAlarm` **PASS**（`tripped=true, hT2=1, cLocalT2=1` 客机收到 `【声源】火警警报拉响`）
    - `1E_R5_Office01B_SecurityCam` **PASS**（`prog=0.00, trk=false, trkNil=true, camSup=1, camFalse=0, camReal=1`）
    - `1F_R6_Farm01_BarnDoors` **PASS**（`BP_BarnDoors_C` `barnAlert=1`）
    - `2_ProbeHealth_Version_Shots` **PASS**（`HostLuaErr=0 / ClientLuaErr=0 / DMP=0 / verOk=True / shots=True/True/True`）
    - `3_1_GoldenSmoke` **PASS**（`-NoGameSync` `Map_Farm_01` 14/14 核心场景 + 双端 `CompatCheck`，`v132_map_features_g1_core14_20261210_150322`）
    - `9Z_SteamDirUntouched` **PASS**（本机 Steam 目录前后快照精确一致）
  - **视觉审阅**：肉眼审阅 `shot_v132_host_doubledoor.png`、`shot_v132_client_doubledoor.png`、`shot_v132_host_office02.png` 与黄金烟雾 `shot_01_takeover_camcap.png`（`sinkCm=-2.1cm / ArmLen=400.0`），`BP_OneWayDoor_DoubleDoor_C` 已完全敞开，双靴稳踩地面、手电光束正常，零穿模/陷地/悬空。
- **推送分支与 Tag**：研发主干 `dev` / 自动 Tag `v1.3.2-beta`（`master` 保持 `v1.00` 正式版未动，本机 Steam 目录零修改）。


---

## v1.3.3（T09：1v2 / 1v3 多人派对局动态平衡曲线 — 2026-12-10）
- **主题**：落地阶段四 `T09`，在保持 `protocolVersion=110` 向下兼容与 **1v1 全数值严格 `1.00×` 不变** 的前提下，新增第 27 脚本 `Scripts/balance.lua` 与 `config.multiBalance` 全开关平衡曲线配置，按活跃世界 `GameState.PlayerArray` 中的敌方浣熊总人数（`1/2/3`）与实时自由浣熊数（`free`）动态调整追击/扛人移速、抓捕/踢击/暴怒挣脱/捕鼠夹冷却、捕鼠夹活跃上限及反守门/突围宽限，并引入“减员尾盘收敛”防止 1v3 满额加成在仅剩 1 名自由浣熊时过度碾压。经 Codex CLI 编码、Antigravity 逐行审计、单次 4 实例（`1v3` → `1v3->1v1` 尾盘收敛与救人还原 → 客机 `1v3` 对等 → 实时掉线重平衡 `1v2`）+ `-NoGameSync` 黄金烟雾 9/9 全绿验收封存至 `dev`（Tag `v1.3.3-beta`）。
- **核心设计（主客 100% 确定性对称，零协议破坏）**：
  1. `Scripts/balance.lua`（新建，199 行）：基于 `travelguard.getActiveWorldGameState()`（`PlayerArray`，排除灭杀员 `PlayerState` 与 `bIsInactive`）每 `0.25s` 采样敌方总人数 `total` 与未入笼未逃脱人数 `free`；1v1 或 `multiBalance.enabled=false` 恒返 `1.00× / +0`。
  2. **分人数平衡档位（全开关独立可控）**：
     - `1v2`：`chaseMult=1.05`、`carryMult=1.06`、`attackCdMult=0.94`、`kickCdMult=0.92`、`rageCdMult=0.85`、`trapCdMult=0.88`（`15.84s`）、`maxActiveTrapsDelta=+0`、`antiCampTimeMult=1.15`、`breakoutFillMult=1.08`；
     - `1v3`：`chaseMult=1.10`、`carryMult=1.12`、`attackCdMult=0.88`、`kickCdMult=0.85`、`rageCdMult=0.75`（`9.0s`）、`trapCdMult=0.78`（`14.04s`）、`maxActiveTrapsDelta=+1`（上限 `4` 枚）、`antiCampTimeMult=1.30`、`breakoutFillMult=1.20`。
  3. **减员尾盘收敛（`endgamePressureRelief`）**：当初始为 `1v2`/`1v3` 且当前仅剩 `<=1` 名自由浣熊且未处于扛人状态时，按 `endgameBlendToSolo=0.75` 将移速、冷却与反守门倍率平滑收敛 75% 回归 `1v1`（如 `1v3->1v1` `chase=1.02x`）；队友被救出后立即实时还原至 `1v3` 曲线。
  4. **主客同步与控制台诊断**：移速继续由房主权威通过 `exterm:SetMaxWalkSpeed_Int()` 复制 `CurrentWalkSpeed` 给客机；技能冷却、捕鼠夹上限/冷却与反守门阈值由主客双方调用同一 `balance.lua` 公式；新增 `dgex balance` 实时打印当前档位与全倍率，`telemetry.lua` 保持 19 列 CSV 不变仅在 `[Telemetry][Match]` 日志附加 `balance_tier`。
- **改动文件**：
  - `Scripts/balance.lua`（新建，199 行，第 27 脚本）
  - `Scripts/config.lua`：`version="1.3.2" -> "1.3.3"`（`protocolVersion=110`），新增 `config.multiBalance`（6 项独立开关 + `endgameBlendToSolo` + 3 档 `tiers`）。
  - `Scripts/puppet.lua` / `Scripts/client.lua` / `Scripts/anticamp.lua` / `Scripts/tactical.lua` / `Scripts/telemetry.lua` / `Scripts/main.lua`。
  - `tests/verify_v133_balance.ps1`（新建）与 `tests/DualAutoQA/Scripts/main.lua`（新增 `V133_STATE`、`V133_DROP_CARRY`）。
- **实机验证证据（9/9 ALL PASS，`LuaErr=0/0/0/0`、`DMP=0`，Steam 目录零触碰）**：
  - **静态校验**：`autopilot_exec.ps1 -Op guard -Action verify-only` **27/27 脚本 `[OK]`**（UTF-8 无 BOM、0 违禁 API、`proto=110`）。
  - **T09 4 实例 + 黄金烟雾报告**（`tests\evidence\v1.3.3\v133_balance_20261210_152405\REPORT.md`）：**9/9 100% ALL PASS**：
    - `0_StaticAndMirrorSync` **PASS**（27 脚本校验并同步 4 镜像）
    - `1A_1v3_Host_Speed_Carry_Balance` **PASS**（`en=3 free=3 numP=3 fourP=false chase1v3=711.6(1v1=562.5) carry1v3=572.4 balLog=2 dyn1v3=1/1`）
    - `1B_1v3_Trap_Scaled14s_Cap4` **PASS**（`14.04s` 冷却在 `14.8s` 实测连续放满 `active=4/4` 且 `cdRej=1 recycle=0`）
    - `1C_1v3_Endgame_Relief_And_Rescue` **PASS**（抓捕 2 只浣熊后 `free=1` 触发 `tier=1v3->1v1` 与 `chase@1v3->1v1` `711.6 -> 663.0`；救出后 `free=3` 立即还原 `711.6`）
    - `2_Client_1v3_Parity_And_RemoteTrap` **PASS**（`RETRY_MISSION` 切客机 `client3` 接管 `1v3`，`cws=711.6 == dMax=711.6`，客机 `dgex balance` 一致 `tier=1v3`，远程布夹 `active=1/4`）
    - `3_Live_1v3_To_1v2_Balance_Parity` **PASS**（强杀 `client2` 后主客双端自动切为 `tier=1v2 enemies=2 free=2 chase=1.05x`，`hCws=679.2 cCws=679.2 dMax=679.2`）
    - `4_ProbeHealth_Version_Shots` **PASS**（`LuaErr=0/0/0/0 DMP=0 verOk=True/True shots=True/True`）
    - `5_1_GoldenSmoke_1v1Baseline` **PASS**（`-NoGameSync` `Map_Farm_01` 1v1 基线 14/14 核心 + 双端 `CompatCheck`，`v133_balance_g1_core14_20261210_152629`）
    - `9Z_SteamDirUntouched` **PASS**（本机 Steam 目录前后快照逐字节一致）
  - **视觉审阅**：肉眼审阅 `shot_v133_host_1v3.png`（4 人局房主灭杀员稳踩农场地表、手电与 `!` 粒子正常）、`shot_v133_client_1v3.png`（`client3` 灭杀员脚旁新布捕鼠夹清晰可见、双靴贴地）及黄金烟雾 `shot_01_takeover_camcap.png`（双端角色无穿模/陷地/悬空）。
- **推送分支与 Tag**：研发主干 `dev` / 自动 Tag `v1.3.3-beta`（`master` 保持 `v1.00` 正式版未动，本机 Steam 目录零修改）。

## v1.3.4 (proto=111) — 2026-12-10 Match 1 联机实测修复 + 原生 V 轮盘 + 大厅 Boss 直通
- 主题：修复实测 6 项问题（屏蔽灭杀员端 `UI_LastPlayerLeft_C`、独立 `UI_DamageIndicator_C` 修复青/红/橙/白方向弧被每帧 `DeAggro` 清除、恢复拾取弯腰蒙太奇、关灯静步 `ninjaSocks` + 震动归零 + 隐藏驱动者 `VisibilityBasedAnimTickOption=4`、新增 `emotewheel.lua` 适配原版 `V` 轮盘 8 槽并改绑布夹至 `C` 键、大厅 `0` 菜单新增 `4/5` 免存档直通单/双 Boss 关）；协议号 `110 -> 111`。
- 根因（均已证实）：`BP_Raccoon::ReceiveTick` 在 `ExterminatorRef==nil` 时每帧调 `DeAggro()` 60ms 内销毁指示器且 `AddToViewport` 内 `Construct()` 覆盖颜色；`BP_GameState::AlertLastRaccoonIfNecessary` 把灭杀员隐藏驱动者计为最后 1 名未抓浣熊；原版 `V` 绑定 `Emote Wheel` 与旧布夹冲突而 `C` 键完全空闲。
- 审查：独立 Codex `-Mode Review` 捕获 4 项问题（UE 5.8 枚举值 `4`、换图冻结前清理 UI、空槽 4–8 选区宽限期、Boss 直通失败回滚）并全部修复。
- 改动文件：`Scripts/{config,stealth,alerts,skills,exterm_body,lobbyflow,emotewheel,hints,travelguard,puppet,client,main}.lua`，`tests/{DualAutoQA/Scripts/main.lua,verify_v134_playtest_fixes.ps1}`。
- 验收：`verify_v134_playtest_fixes.ps1` 27/27 PASS（3 轮独立主/客机 + 大厅直通 `Map_Hideout_02`/`Map_Hideout_1B` + 进度存档零改动 + 0 Lua 异常 + 0 新增 `.dmp`），实机 `Shot ShowUI` 截屏已核验亮青/橙弧与 8 槽中文 `V` 轮盘。
- 证据：`tests/evidence/v1.3.4/v134_playtest_fixes_20261210_170319/REPORT.md`

## v1.3.5 (proto=111) — 2026-12-10 修复 V 轮盘左键确认与 H/G 客机浣熊联机踢飞
- 主题：修复 Match 2 实测 2 项 P1（`V` 表情轮盘左键点选动作无响应；`H` 踢客机浣熊及 `G` 暴怒甩飞在联机下无位移）。
- 根因（已证实）：原版 `V` 轮盘靠左键 `Pickup Item / Stand` 确认选区（`BP_Raccoon.cpp:L2888`），被 `inputblock.lua` 与 `main.lua` 光标判断双重吞掉；`skills.lua` 在服务端直接调 `LaunchCharacter` 不会同步到远程客机浣熊，原版可靠 RPC 为 `OC_LaunchCharacter_Int`（`BP_Raccoon.cpp:L25936`）。
- 改动：`Scripts/{config,emotewheel,main,dualtest,skills}.lua`，`tests/{DualAutoQA/Scripts/main.lua,verify_v135_wheel_and_kick.ps1}`；新增开关 `nativeEmoteWheelLeftClick = true`、`skills.useReplicatedKickLaunch = true`、`skills.kickStunSec = 0.0`（不擅改平衡）。
- 审查与验收：独立 Codex `-Mode Review` 无 Blocker/High；`verify_v135_wheel_and_kick.ps1` 3 轮独立双开 **12/12 ALL_PASS**（主/客机 `V` 轮盘左键选空槽 5 与死区取消、0 误挥，`OC_LaunchCharacter_Int` 在客机与房主端实测瞬时水平初速均精确达 `850 cm/s`，0 Lua 异常，0 新增 `.dmp`）。
- 证据：`tests/evidence/v1.3.5/v135_wheel_and_kick_20261210_182206/REPORT.md`
