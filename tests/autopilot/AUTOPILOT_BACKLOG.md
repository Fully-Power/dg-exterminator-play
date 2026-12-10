# DGExterminatorPlay 自主迭代产品路线图与状态板（PM Backlog）

> 维护者：Antigravity（PM / 架构 / QA）× Codex CLI（编码）  
> 调度频率：每小时整点（`Asia/Shanghai 0 * * * *`），单轮硬时间盒 40–45 分钟  
> 策略：稳扎稳打、逐项全绿推 `v<ver>-test` 封存；**绝不覆写本机 Steam 目录，绝不自动推 `master` / `latest.json`**

---

## 1. CURRENT_TASK（当前唯一进行中任务）

- **状态**：`IDLE（阶段三 T08 常规图特色机制深度适配巡检已全绿验收并封存推送 dev / Tag v1.3.2-beta，同时已为 T09 预研 computeDynamicSpeed 与 1v2/1v3 移速曲线，下一轮进入阶段四 T09 1v2 / 1v3 多人平衡打磨）`
- **推荐下一里程碑**：`T09`（`v1.3.3` 1v2 / 1v3 派对局深度打磨与自动平衡曲线：已预研 `Scripts/puppet.lua:1714` `computeDynamicSpeed`、`Scripts/coopscale.lua` `ForcePlayersN` 与 `Scripts/telemetry.lua` 19 列 CSV，基于不同人数按 `config.lua` 独立可调开关细化移速/技能冷却/反守门或突围调参曲线，并通过 1v2 / 1v3 多实例实机验证）。

---

## 2. PLAYTEST_RECOMMENDATIONS（推荐人类试玩的稳定检查点）

> 当某个里程碑在 `v<ver>-test` 上全绿封存、且带来了明显可感知的新玩法/手感/体验提升时，记录于此推荐人类试玩；人类认可后再由人工确认同步 Steam 或发布 `master`。

- **`dev` (`v1.3.2-beta`)**（`2026-12-10` | 协议 `proto=110` | `master` 保持 `v1.00` 未动）：
  - **推荐理由**：**当前最新全绿强推试玩里程碑（阶段三 `T08` 常规图特色机制深度适配巡检 + `v1.3.1` 双 Boss 全量超集！）**——在 `v1.3.1` 全功能之上，新增 `config.mapFeatures` 5 项独立开关（`enabled` / `oneWayDoubleDoorKick` / `preventDriverTrapFalseAlarms` / `coopDoorAndFireAlarmAlerts` / `clearSecurityCamSelfTrackSec=0.15`）：① `Map_House_01` `BP_OneWayDoor_C` 与 `Map_Hideout_01` `BP_OneWayDoor_DoubleDoor_C` 支持灭杀员按 `H` 破门开启；② 彻底隔离 `Map_Office_01B` / `Map_School_01B` 监控摄像头、`Map_Office_02` 红外传感器与 `Map_Hideout_01` 警犬误检隐藏 `driverPawn` 导致的自触发假警报（850cm 内有真实敌方浣熊时照常报警）；③ 修复 `Map_Office_02` 安保区大门与 `Map_Farm_01` 谷仓大门原版蓝图遗漏 `GetController()` 导致不报警的缺陷，并接入 `Map_School_02` 跨层火警拉响专属中文警报。
  - **实测质量**：`verify_v132_map_features.ps1` **10/10 100% ALL PASS**（单次双开跨 `Map_Hideout_01` ×2、`Map_Office_02`、`Map_School_02`、`Map_Office_01B`、`Map_Farm_01` 6 轮实测 + `-NoGameSync` 黄金烟雾 14/14 PASS + `HostLuaErr=0 / ClientLuaErr=0 / DMP=0 / proto=110` + `9Z_SteamDirUntouched`），4 张实机截屏肉眼审计通过。

- **`v1.3.1-beta`**（`2026-12-10` | 协议 `proto=110` | `master` 保持 `v1.00` 未动）：
  - **推荐理由**：**当前最新全绿强推试玩里程碑（阶段三双 Boss 图《Operation: Jimothy》`Map_Hideout_1B` John→Joe 接力 1vN 正式上线！）**——在 `v1.3.0` 全功能之上，开启 `config.bossMaps.hideout1B` 顺序双 Boss 接力模式（全开关可控）：开局优先由房主或客机接管 Boss John（`50/75/100 HP`），保留双钥匙金库门（`req=2/2`）与半血狂暴曲线并防自拾炸药；压制原版 66% 血同时放出 AI Joe 的衣柜触发（`TriggerHPPercent -> 0`），待 John 战败掉落第 1 把钥匙、跪地眩晕后间隔 `0.65s` 自动唤醒并无缝将主/客机控权接力交给手持钉耙的 Boss Joe（`45/70/90 HP`），直至双 Boss 均被击败、救出 Jimothy 并从逃脱点撤离结算，双端均支持原版动作/抓捕/捕鼠夹与 `map_hideout_1b` 等待期镜头！
  - **实测质量**：`verify_v131_boss_hideout1b.ps1` **9/9 100% ALL PASS**（`1A` 门缩放与衣柜归零、`1B` 防自拾炸药+二阶段+John→Joe 接力 `HP=45`、`1C` 双败冻结与救人撤离 `won=true`、`2_R2` 客机 John→Joe 接力与战败禁技能 `cRelay=2, cBlk=True`、`3_R3` 房主重开接力与 Joe 存活布夹、`HostLuaErr=0 / ClientLuaErr=0 / DMP=0 / proto=110`、`-NoGameSync` 黄金烟雾 `14/14` PASS + `9Z_SteamDirUntouched`），4 张实机截屏（含 Joe 持钉耙与战败 John 同框）肉眼审计通过。

- **`v1.3.0-test`**（`2026-12-10` | 协议 `proto=110` | `master` 保持 `v1.00` 未动）：
  - **推荐理由**：**当前最新全绿强推试玩里程碑（阶段三 `T07` 首张 Boss 图 1vN 上线！）**——在 `v1.2.2-test` 全部能力之上，新增第 26 脚本 `Scripts/bossfight.lua`（`config.bossMaps` 全开关可控），正式解锁《Belly of the Beast》（`Map_Hideout_02`）单 Boss John 1vN 非对称对抗体验：开局金库门按残存浣熊数自动降配、Boss 觉醒延迟 `1.0s` 后由房主/客机接管持发光电扫帚 Boss John、按 `1/2/3` 名敌方浣熊动态缩放 Boss HP `60/90/120`、半血自动切换 `bossP2` 狂暴移速曲线（`518->647`）、严禁 Boss 自拾炸药防送人头、战败（`Defeated/Dead`）跪地冻结等撤离胜利；`Map_Hideout_1B` 双 Boss 仍走 `[BossGuard]` 原版合作回退；同步修复同图 `RETRY_MISSION` 后旧 `PlayerController` 拖慢接管 7s 的隐患（`config.filterArrivalPCsByWorld = true`）。
  - **实测质量**：`verify_v130_boss_hideout02.ps1` **10/10 100% ALL PASS**（R1 房主 Boss + 禁拾炸药 + 2 阶段狂暴 + 战败冻结与逃脱胜利、R2 客机 Boss 接管 + 战败禁技能 + 逃脱胜利、R3 二连重开 + 存活布设捕鼠夹、`HostLuaErr=0 / ClientLuaErr=0 / DMP=0 / proto=110`、`-NoGameSync` 黄金烟雾 14/14 PASS + `9Z_SteamDirUntouched`），4 张实机截屏肉眼审计通过。

- **`v1.2.2-test`**（`2026-12-10` | `HEAD=bc871c52` | 协议 `proto=110` | `master` 保持 `v1.00` 未动）：
  - **推荐理由**：**当前最新全绿强推试玩里程碑（阶段二完整集大成版！）**——完整超集包含 `v1.1.0` 五项工程底座 + `v1.1.1` M5 遥测战报 + `v1.1.2` 120ms 高延迟客机手感 + `v1.2.0` 狩猎感官（原生多播语音/头顶 `!`/`?` 粒子/手电光锥与关灯潜行听觉切换/青色逃窜余波）+ `v1.2.1` 等待期 `1–4` 战术地标预览与警报倒计时节奏 HUD + 本轮全新 **`T06` 灭杀员局内主动战术技能「现场布设捕鼠夹」**（`Scripts/tactical.lua` 第 25 脚本）：房主与客机灭杀员均可按 **`V`**（或 `dgex trap`）在正前方 `1.15m` 现场布设原生复制的发光 `BP_Mousetrap_C`（带原版蹲下布夹动画与烟尘粒子），浣熊踩中后原生击倒 2.25s 并自动触发 `alerts.lua` 二级声源警报；同时内置**四大公平护栏**（`18s` 冷却、同层铁笼/地洞 `4m` 禁区防堵点、`1.6m` 防叠夹间距、最多同时存在 `3` 枚且满额先建后收静默回收最老一枚、校验失败零冷却消耗）并保留**完整浣熊反制空间**（红光预警、扔物/近战安全拆夹，甚至可把灭杀员反向诱入自己布设的夹子将其夹晕 5s 摔下扛着的队友！），全部由 `config.tactical` 独立可控！
  - **实测质量**：`verify_v122_tactical.ps1` 一体化验收 **10/10 100% ALL PASS**（`1A` 房主 4m 禁区拦截零冷却 + 空地布设主客双端复制 + 冷却拦截、`1B` 敌方浣熊踩中玩家新布夹原生击倒 + `[Tactical][TrapTriggered]` + `[Alerts][T2]`、`1C` 18s 真实冷却到期 + 叠夹拒绝零冷却 + 3/3 满额 FIFO 静默回收、`1D` `RETRY_MISSION` 重置 + 客机铁笼旁本地预检零发包 + 远程布夹主客复制、`1E` `HostLuaErr=0 / ClientLuaErr=0 / DMP=0 / proto=110` + 连续 3/3 `-NoGameSync` 黄金烟雾，累计同版 25 脚本连续 **6/6 PASS** + `9Z_SteamDirUntouched`），肉眼审阅主客布夹与双靴 3 张实机截屏均贴地自然、零悬空零陷地零自踩。

- **`v1.2.1-test`**（`2026-12-10` | `HEAD=728d220a` | 协议 `proto=110` | `master` 保持 `v1.00` 未动）：
  - **推荐理由**：完整包含 `v1.1.0`–`v1.2.0` + `T05` 等待期战术预览再进化（已被 `v1.2.2-test` 完全超集包含）。
  - **实测质量**：`verify_v121_preview.ps1` 6/6 + 连续 3/3 `-NoGameSync` 黄金烟雾全绿。

- **`v1.2.0-test`**（`2026-12-10` | `HEAD=006facf4` | 协议 `proto=110` | `master` 保持 `v1.00` 未动）：
  - **推荐理由**：完整包含 `v1.1.0`–`v1.1.2` + `T04` 灭杀员战术感官与狩猎沉浸升级（已被 `v1.2.1-test` 完全超集包含）。
  - **实测质量**：`verify_v120_huntfeel.ps1` T04 专项双开探针 7/7 + 连续 6/6 `-NoGameSync` 黄金烟雾全绿。

- **`v1.1.2-test`**（`2026-12-10` | `HEAD=8c224ee7` | 协议 `proto=110` | `master` 保持 `v1.00` 未动）：
  - **推荐理由**：**当前最新全绿推荐试玩版**——完整囊括 `v1.1.0` 五项工程大升级（防崩自检 `compatcheck.lua`、安装器一键修复/安全卸载、模块解耦瘦身）+ `v1.1.1` M5 对局遥测 CSV 与战后战报 HUD + 本轮 **`T03` 120ms 高延迟客机手感极限打磨**（客机按挥击/踢击/投掷瞬间本地预测并无感对齐房主重播、二连踢第 2 脚原版 DoOnce 抑制同帧零延迟同步补播、全动作 `extraRange+aimYaw` 补偿、`170ms` 倒地末尾起身抓起宽限与冷却抖动容差，6 项 `config.netComp` 均可独立开关）。异地联机当客机灭杀员的手感提升非常直观！
  - **实测质量**：`verify_v112_120ms_feel.ps1` 一次性 100% ALL PASS（`clumsy 120ms + 1%` 丢包下 1A–1D 手感探针 + 3/3 连续 120ms 黄金烟雾 14/14 场景与双端 `CompatCheck` + 双图 120ms 60Hz 丝滑度 `rubberband=0 / animFlicker=0 / relZDrift=0cm` + `9Z_SteamDirUntouched`），`HostLuaErr=0 / ClientLuaErr=0 / DMP=0`，`sinkCm=-2.2cm`，截图肉眼审阅正常。

- **`v1.1.1-test`**（`2026-12-10` | 协议 `proto=110` | `master` 保持 `v1.00` 未动）：
  - **推荐理由**：完整包含 `v1.1.0` 五项工程大升级 + `T02` M5 对局数据遥测与战后简明战报（已被 `v1.1.2-test` 完全超集包含）。
  - **实测质量**：3/3 连续 `-NoGameSync` 黄金烟雾 + 19 列 CSV 全指标 + 三实例掉线 11/11 全绿。

---

## 3. ROADMAP_POOL（长期产品演进蓝图池 — PM 可动态增删重排）

> 遵循“稳扎稳打”原则：每个里程碑拆分为清晰的子版本，逐个全绿推 `v<ver>-test` 封存，再进入下一个大方向。

### 阶段二：核心玩法与对抗深度拓展（高乐趣、强重玩性 — 已全部封存！）
- ~~**`T04` 灭杀员战术感官与狩猎沉浸升级**~~（**已完成并封存至 `v1.2.0-test`**）
- ~~**`T05` 等待期体验再进化**~~（**已完成并封存至 `v1.2.1-test`**）
- ~~**`T06` 灭杀员局内战术技能与反制博弈探索**~~（**已完成并封存至 `v1.2.2-test`**）

### 阶段三：全地图与 Boss 图大拓展（已全部封存！）
- ~~**`T07` Boss 图非对称对抗模式原型（`Map_Hideout_02` 单 Boss）**~~（**已完成并封存至 `v1.3.0-test`**）
- ~~**`T07b` 双 Boss 图 `Map_Hideout_1B`（John + Joe 顺序接力 1vN）**~~（**已完成并封存至 `dev` / Tag `v1.3.1-beta`**）
- ~~**`T08` 常规图特色机制深度适配巡检**~~（**已完成并封存至 `dev` / Tag `v1.3.2-beta`**）

### 阶段四：多人局（1v2 / 1v3）平衡与派对体验
- **`T09` 1v2 / 1v3 派对局深度打磨与自动平衡建议**：用 `T02` 遥测数据跑多轮 1v1 / 1v2 / 1v3 自动化对抗与拟人追逐样本，针对不同人数给出精细化的移速/冷却/反守门/自救动态曲线（全配置可调），持续打磨公平性。
- **`T10` 局间连打派对流打磨**：连打多局的轮换防连庄选项（可选伪随机“保底轮换”开关，与原纯随机并存）、战绩记分板（连打 5 局谁抓得最多/谁逃得最秀）。

---

## 4. COMPLETED_CHECKPOINTS（已封存的稳定检查点）

- `dev` / `v1.3.2-beta`（`2026-12-10`）：`T08` 常规图特色机制深度适配巡检（`config.lua` `v1.3.2` / `proto=110` 新增 `config.mapFeatures` 5 项独立开关；`skills.lua` 为 `BP_OneWayDoor_C` 与 `BP_OneWayDoor_DoubleDoor_C` 补齐 `H` 键破门；`alerts.lua` 清零监控自瞄并精确拦截隐藏 `driverPawn` 引发的监控/红外/动物误报、修补 `BP_SecurityWingDoors_C` / `BP_BarnDoors_C` 原版缺失警报并接入 `BP_FireAlarmSwitch_C` 火警；同步修复 `tests/pc2_qa_node/pc2_qa_poller.ps1` `.ps1` BOM 剥离与 `${qaBranch}?` 两项 P1 工具链缺陷）；`verify_v132_map_features.ps1` 10/10 全绿（单次双开跨 5 图 6 轮实测 + `-NoGameSync` 黄金烟雾 14/14 PASS + `9Z_SteamDirUntouched` + 4 张截屏肉眼审计）。
- `v1.3.1-beta`（`2026-12-10`）：`T07b` 双 Boss 图 `Map_Hideout_1B`（*Operation: Jimothy*）John→Joe 顺序接力 1vN 原型（`config.lua` `v1.3.1` / `proto=110` 开启 `bossMaps.hideout1B` 与接力 HP/延时开关，`coopscale.lua` 保留 `BP_VaultKeyDoor_C` `req=2/2`、`bossfight.lua` `334` 行扩展 `WatchMainBossHP` 归零与分 Boss HP 缩放 `John=50/75/100`、`Joe=45/70/90`、`puppet.lua` 与 `client.lua` 实现 John 战败 `0.65s` 后主/客机无缝接力切换持钉耙 Joe、`previewpresets.lua` 新增 `map_hideout_1b`、`skills/lobbyflow/previewcam` 泛化 Boss 图支持）；`verify_v131_boss_hideout1b.ps1` 9/9 全绿（含 3 轮接力 + `-NoGameSync` 黄金烟雾 14/14 PASS + `9Z_SteamDirUntouched` + 4 张截屏肉眼审计）。
- `v1.3.0-test`（`2026-12-10`）：`T07` 单 Boss 图 `Map_Hideout_02` 1vN 非对称对抗原型（新建 `Scripts/bossfight.lua` 第 26 脚本 173 行 + 7 文件轻接线 + `filterArrivalPCsByWorld` 优化，协议保持 `proto=110`：全 `config.bossMaps` 开关可控、`Map_Hideout_02` 放行 + `VaultDoor` 缩放、觉醒 1.0s 接管、1/2/3 浣熊动态 HP `60/90/120`、`bossP2` 狂暴移速、禁止 Boss 自拾炸药、战败冻结等撤离胜利、`Map_Hideout_1B` 仍走 `[BossGuard]` 回退、`GameState.PlayerArray` 消除同图 `RETRY_MISSION` 7s 等待）；`verify_v130_boss_hideout02.ps1` 10/10 全绿（含 `-NoGameSync` 黄金烟雾 14/14 PASS、`9Z_SteamDirUntouched` 与 4 张实机截屏审阅）封存。
- `v1.2.2-test`（`2026-12-10` | `HEAD=bc871c52`）：`T06` 灭杀员局内主动战术技能「现场布设捕鼠夹」（新建 `Scripts/tactical.lua` 第 25 脚本 412 行 + 6 文件轻接线，协议保持 `proto=110`：`config.tactical` 12 项开关/调参与 `keys.placeTrap="V"`、`netbridge` 技能码 `7`、主客 100% 对等按 `V`/`dgex trap` 布设原生复制 `BP_Mousetrap_C` + 同步蹲下布夹动画与烟尘粒子 + 无缝联动 `alerts.lua` 二级声源警报，内置 18s 冷却/同层 4m 笼洞禁区/1.6m 防叠夹/3 枚上限先建后收 FIFO 静默回收/失败零冷却消耗与客机 3s 旧房主超时回退）；`verify_v122_tactical.ps1` 10/10 全绿（含累计连续 6/6 `-NoGameSync` 黄金烟雾、`9Z_SteamDirUntouched` 与 3 张实机截屏审阅）封存。
- `v1.2.1-test`（`2026-12-10` | `HEAD=728d220a`）：`T05` 等待期战术预览再进化（升级 `Scripts/previewcam.lua` 等 6 文件，协议保持 `proto=110`：`config.preMatchWait.{tacticalViews, showArrivalRhythm, autoCutToVanOnMove}` 开关、`1` 巡礼/暂停、`2` 铁笼、`3` 地洞循环、`4` 落客点/大厅进场区、`dgex cam`、挂接 `MC_ExtermOnHisWay` 与原版 `OC_ExterminatorAlert` 修复客机不误触并驱动四阶段到达节奏/倒计时 HUD、距落客点水平距离与楼层差、货车驶入自动切追焦）；`verify_v121_preview.ps1` 主客等待期专项探针 6/6 + 连续 3/3 `-NoGameSync` 黄金烟雾 + `9Z_SteamDirUntouched` + 地洞/铁笼/落客点与双靴 4 截屏全绿封存。
- `v1.2.0-test`（`2026-12-10` | `HEAD=006facf4`）：`T04` 灭杀员战术感官与狩猎沉浸升级（新建 `Scripts/huntfeel.lua` 第 24 脚本，协议保持 `proto=110`：`config.huntFeel` 整组开关、原版多播语音与 `!`/`?` 头顶反应粒子、开灯 `LineOfSightTo` 光锥侦测 vs 关灯潜行听觉增强与静默语音、冲刺/二级声源 `8s` 余温单播青色微弧 `COLOR_CYAN`、`dgex huntfeel`）；`verify_v120_huntfeel.ps1` 7/7 专项探针 + 6/6 连续 `-NoGameSync` 黄金烟雾 + `9Z_SteamDirUntouched` + 头顶 `!` 粒子与双靴截图全绿封存。
- `v1.1.2-test`（`2026-12-10` | `HEAD=8c224ee7`）：`T03` 120ms + 1% 丢包高延迟客机手感极限打磨（6 项 `config.netComp` 开关：踢击/投掷本地预测与进度对齐、全动作 `extraRange+aimYaw` 补偿、`grabWakeGrace` 170ms 起身抓起宽限、`kickGlobalJitterSlack` 冷却容差、`fixKickComboAnim` 活跃蒙太奇同帧补播二连踢，协议保持 `proto=110`）；`verify_v112_120ms_feel.ps1` 1A–1D + 3/3 连续 120ms 黄金烟雾 + 双图 120ms 60Hz 丝滑度 + `9Z_SteamDirUntouched` 全部全绿封存。
- `v1.1.1-test`（`2026-12-10` | `HEAD=fed83528`）：`T02` M5 对局数据遥测系统（`Scripts/telemetry.lua` 263 行，19 列 CSV 自动首建/续写/`DGEX_TELEMETRY_CSV` 覆盖 + 结算中文战报 HUD + `dgex stats` + `config.telemetry` 全开关，协议保持 `proto=110`）；3/3 `-NoGameSync` 黄金烟雾 + CSV 全指标 + 三实例掉线 11/11 全绿封存。
- `v1.1.0-test`（`2026-12-10` | `HEAD=620f9a2e`）：五项工程改进全量收官（协议解耦、`compatcheck.lua`、`config.lua` 分层+安装器修复卸载、`run_v1_golden_smoke.ps1`、拆分 `exterm_body/travelguard/lobbyflow/dcfallback`）+ `T00/T01` 工具链 `-NoGameSync` 零入侵隔离与 `9Z_SteamDirUntouched` 快照门禁全绿封存。
- `v1.00`（`2026-12-10`）：正式里程碑封板与严格归档（Gitee `master` + `release/v1.00` + Tag/Release `v1.00` + 本地 `GoldMaster` 冷备母盘）。
- `v0.90`（`2026-12-09`）：修复客机灭杀员投掷被眩晕打断后按 Q 永久无法拾取 & 销毁态道具过滤；已正式发布至 Gitee `master` + `v0.90-test`（`b8c621ad`）。

---

## 5. BLOCKED（阻塞挂起池 — 连续 3 轮未攻克自动移入）

- *（空）*

---

## 6. LAST_RUN_LOG（最近运行记录，保留最新 15 条）

- `2026-12-10 00:48` | **INIT** | 创建 `tests\autopilot\`（`autopilot_guard.ps1`、`autopilot_exec.ps1`、`AUTOPILOT_PLAYBOOK.md`、`AUTOPILOT_BACKLOG.md`）与每小时整点定时自动化配置。
- `2026-12-10 00:53` | **TEST_RUN_PASS** | 完成权限与安全护栏实测：`guard status` 正确识别另一会话 `v1.1.0`（`CODEX_BUSY=True`, `SIBLING_V110_IN_PROGRESS=True`）并补强 5 分钟多轮间隙保护；`verify-only` 21/21 脚本 PASS 且 Steam 目录零触碰；`search-fmodel`（BP + CXXHeaderDump）正常；`push-test master`、`run-test deploy.ps1`、`run-test run_v1_golden_smoke.ps1`（未加 `-NoGameSync`）全部被红线拦截；测试锁已清理释放。等待另一会话 `v1.1.0` 完结后由下一整点正式接棒。
- `2026-12-10 01:56` | **T00+T01+T02_DONE** | 经用户确认清理残留锁后接管 `v1.1.0` 基线：(1) 完成 `T00+T01`（`deploy.ps1` / `launch_dual_test.ps1` / `run_v1_golden_smoke.ps1` `-NoGameSync` 与 `9Z_SteamDirUntouched` 快照门禁、`verify_v085_ai_guard.ps1` 镜像隔离清理、`autopilot_exec.ps1` 命名参数 Splatting 修复），实机 `-NoGameSync` 黄金烟雾 5/5 全绿封存至 `v1.1.0-test`（`620f9a2e`）；(2) 委派 Codex 完成 `T02`（`v1.1.1` `Scripts/telemetry.lua` 19 列 CSV + 战后战报 HUD + `dgex stats` + `config.telemetry`），审计通过后跑通 `verify_v111_telemetry.ps1` 3/3 全绿 + `verify_v081_disconnect.ps1` 11/11 全绿，双脚截图核验正常，封存推送 `v1.1.1-test` 并推荐人类试玩；Steam 目录全程零修改。下一轮切入 `T03`（120ms 高延迟打磨）。
- `2026-12-10 08:22` | **GUARD_FIX** | 排查并修复整夜（02:31–07:31 连续 6 轮）`SKIP_BUSY` 误报根因：01:40 启动的 Codex 桌面客户端（`ChatGPT.exe`）常驻两个后台守护进程 `codex.exe`（`app-server` / `exec-server`），导致 `autopilot_guard.ps1` 旧版仅按进程名 `^codex` 匹配持续误判 `CODEX_BUSY=True`。已升级为按命令行与父进程精确区分活跃 CLI worker（`codex exec` / `codex_worker.ps1` / `-Op codex`）与桌面端常驻守护进程（`DAEMON_PIDS`），自测 `status / acquire / release` 恢复 `RECOMMENDED_MODE=PROCEED`。
- `2026-12-10 09:00` | **T03_95PCT_HANDOFF** | 完成 `T03`（`v1.1.2` / `proto=110`）120ms+1% 丢包摸底与核心实现：(1) 基线摸底证实 60Hz 移动/相机已零回弹零闪烁但 `HC_DriftP95 = 61–109cm`；(2) 两轮委派 Codex 实现 6 项 `config.netComp` 开关（客机踢击/投掷本地预测与进度对齐、`extraRange+aimYaw` 覆盖踢击/踹门/拾取/手动入笼/贴脸攻击兜底、`kickGlobalJitterSlack` 全局冷却容差、`grabWakeGrace` 170ms 倒地末尾起身抓起宽限、`fixKickComboAnim` 二连踢补播），`verify-only` 23/23 全绿；(3) 新建 `tests\verify_v112_120ms_feel.ps1` 并跑出 **3/3 连续 120ms 黄金烟雾 PASS**（14/14 场景 + 主客 `CompatCheck` + `9Z_SteamDirUntouched`）与 **双图 120ms 60Hz 丝滑度 ALL PASS**（`LuaErr=0 / DMP=0 / sinkCm=-2.2cm`，4 张截图肉眼核验通过）；(4) 唯一待收尾项为 UE5 `Montage_Stop(0.0)` 后同帧 `IsAnyMontagePlaying()` 未刷新导致 `1A` 的 `hDoOnceFix=False`，因临近 38 分钟硬停线秉持严审原则暂不推 `v1.1.2-test`，交接下一轮用 30ms 次帧复查收官并封存 `v1.1.2-test`。Steam 目录与 `master` 全程零触碰。
- `2026-12-10 10:05` | **T03_SEALED_AND_T04_DESIGNED** | (1) 精准定位并收官 `T03` 二连踢 DoOnce 补播遗留：查 FModel `BP_Exterminator.cpp:L4573-4593` 与实机时间戳证实 `Anim_Exterm_AttackKick_Montage`（0.70s，尾部 0.25s 淡出）在第 2 脚 0.549s 到达时 `GetCurrentActiveMontage()` 已为 `nil` 而 `IsAnyMontagePlaying()` 仍返回 `true` 超过 150ms；两轮派单 Codex 改用 `getActiveMontage()`（活跃蒙太奇检测 + 45ms 兜底 + 单调序号防跨图重入），`verify-only` 23/23 全绿；(2) 全量重跑 `verify_v112_120ms_feel.ps1` **一次性 100% ALL PASS**（1A–1D 含 `hDoOnceFix=True` 同帧零延迟补播 + 3/3 连续 120ms 黄金烟雾 + 双图 120ms 60Hz 丝滑度 + `9Z_SteamDirUntouched`，`LuaErr=0 / DMP=0 / sinkCm=-2.2cm`，双截图肉眼审阅正常），更新 `ITERATION_LOG.md` / `HANDOFF.md`，正式封存推送 **`v1.1.2-test`**（`HEAD=8c224ee7`，26 文件）并写入 `PLAYTEST_RECOMMENDATIONS`；(3) 完成 `T04`（`v1.2.0` 灭杀员战术感官与狩猎沉浸升级）阶段 A 全部 FModel 调研（验证原生 `HandlePlayExterminatorSound_Int` + 5 条 `vo_exterm_*`、`ServerSpawnReactionParticle_Int`、`LineOfSightTo` 与 `alerts.lua` `subFlag=true` 青色追踪余波零协议破坏设计），下一轮直接进入 `T04` 阶段 B 编码。Steam 目录与 `master` 全程零触碰。
- `2026-12-10 11:05` | **T04_V120_SEALED** | 单轮全量闭环 `T04`（`v1.2.0` / `proto=110` 灭杀员战术感官与狩猎沉浸升级）：(1) 核对 FModel `ForceLocation` 与 `alerts`/`skills`/`puppet`/`client`/`main` 接线后一次派单 Codex（`20261210_103625_Write_t04_huntfeel_v120`）新建 `Scripts/huntfeel.lua`（360 行，第 24 脚本）并完成 6 文件轻接线，`verify-only` 24/24 脚本 0 禁调全绿；(2) 新建 `tests\verify_v120_huntfeel.ps1` 与 `DualAutoQA` `V120_*` 探针，双开实机全绿验证：`1A` 躲藏豁免 + 光锥清视线发现 + `vo_exterm_aggroonly_cue` + `!` 粒子、`1B` 关灯听觉增益（`maxDist=1450 / blur=160`）+ 自动语音静默 + 开灯 `hmm`/`?`、`1C` 暴怒/抓起/入笼语音、`1D` 客机奔跑余波单播青色弧 `LocalT4` + `dgex huntfeel`、`1E` `HostLuaErr=0 / ClientLuaErr=0 / DMP=0 / proto=110`，连同同版 24 脚本连续 6/6 `-NoGameSync` 黄金烟雾与 `9Z_SteamDirUntouched` 全部 PASS；(3) 肉眼审阅 `shot_v120_host_spotlight.png`（头顶原生发光 `!` 粒子清晰可见）、`shot_v120_client_huntfeel.png` 与 `shot_01_takeover_camcap.png`（双靴稳踩地面 `sinkCm=-2.2cm`）；(4) 更新 `ITERATION_LOG.md`、`HANDOFF.md` 与 `AUTOPILOT_BACKLOG.md`，正式封存推送 **`v1.2.0-test`**（`HEAD=006facf4`，27 文件）并写入 `PLAYTEST_RECOMMENDATIONS` 推荐人类试玩；Steam 目录与 `master` 全程零触碰，下一轮切入 `T05`（等待期战术预览再进化）。
- `2026-12-10 12:05` | **T05_V121_SEALED** | 单轮全量闭环 `T05`（`v1.2.1` / `proto=110` 等待期战术预览再进化）：(1) FModel 核验 `BP_GameState.json` / `BP_Cage.cpp` / `BP_RaccoonBurrow.cpp` 证实 `MC_ExtermOnHisWay` 为 `NetMulticast` 而 `StartGameThreshold` 未复制、`WalkToCageSpot` 与 `CameraStartDirection` 为原生无遮挡正前方组件，据此派单 Codex（`20261210_113709_Write_t05_preview_v121`）升级 `previewcam.lua` 等 6 文件（保留全 13 图 60 帧巡礼预设与既有 `getStatusString` 前缀，新增 `1` 巡礼/暂停、`2` 铁笼、`3` 地洞循环、`4` 落客点、`dgex cam`、四阶段警报/倒计时节奏 HUD、距落客点水平距离与楼层差、货车驶入自动切追焦与 3 项 `config.preMatchWait` 开关，并清理 `dualtest.lua` 兜底 `LoopAsync`），`verify-only` 24/24 脚本全绿；(2) 新建 `tests\verify_v121_preview.ps1` 与 `DualAutoQA` `V121_*` 探针，双开实机全绿验证：`1A` 房主巡礼/暂停/三地标、`1B` 客机巡礼/暂停/三地标/`SPACE` 循环/`cam tour`/三视角截屏、`1C` 客机 `警戒 16%` 不提前误触 → `server_StartGame(false)` 触发 `MC_ExtermOnHisWay` 与 `警报已响 · 约20s抵达` → 倒计时内切地洞查点 → 货车驶入自动切追焦 `autoCut=True` → 无缝接管、`1D` `HostLuaErr=0 / ClientLuaErr=0 / DMP=0 / proto=110`，连同同版 24 脚本连续 3/3 `-NoGameSync` 黄金烟雾与 `9Z_SteamDirUntouched` 全部 PASS；(3) 肉眼审阅 `shot_v121_client_burrow.png`、`shot_v121_client_cage.png`、`shot_v121_client_dropoff.png` 与 `shot_01_takeover_camcap.png`（地洞/铁笼/落客点零穿墙零虚空，双靴稳踩地面 `sinkCm=-2.2cm`）；(4) 更新 `ITERATION_LOG.md`、`HANDOFF.md` 与 `AUTOPILOT_BACKLOG.md`，正式封存推送 **`v1.2.1-test`**（`HEAD=728d220a`，27 文件）并写入 `PLAYTEST_RECOMMENDATIONS` 推荐人类试玩；Steam 目录与 `master` 全程零触碰，下一轮顺位切入 `T06`（灭杀员局内主动战术技能与反制博弈）。
- `2026-12-10 13:05` | **T06_V122_SEALED** | 单轮全量闭环 `T06`（`v1.2.2` / `proto=110` 灭杀员局内主动战术技能「现场布设捕鼠夹」）：(1) FModel 核验 `BP_Mousetrap.cpp/json`、`BP_TrapSpawnPoint.cpp`、`BP_Raccoon.cpp:L21085`、`BP_Exterminator.json` 与 `DT_ExterminatorVoiceSets.json` 证实 `BP_Mousetrap_C` 全图常驻且原生复制、`TriggerVolume` 忽略 `ECC_Vehicle(6)`（完美避开隐藏 `driverPawn`）、前方 `115cm` 落位净空 `39cm` 零自踩且保留完整浣熊扔物/近战/引诱自踩反制博弈；(2) 一次派单 Codex（`20261210_123837_Write_t06_tactical_v122`）新建 `Scripts/tactical.lua`（412 行，第 25 脚本，零循环依赖）并完成 6 文件轻接线（`config.tactical` 12 项开关/调参、`keys.placeTrap="V"`、`netbridge` 技能码 `7`、主客共用预检与客机零假冷却+3s 超时回退、先建后收 FIFO 静默回收、同步蹲下动画与烟尘粒子、`dgex trap`/`dgex tactical`、`F1` 键位卡），逐行审计通过且 `verify-only` 25/25 脚本全绿；(3) 新建 `tests\verify_v122_tactical.ps1` 与 `DualAutoQA` `V122_*` 探针，双开实机验收 **10/10 100% ALL PASS**（`1A` 房主 4m 笼洞禁区零冷却拦截 + 布夹主客双端复制 `hAct=8/cAct=8` + 冷却拦截、`1B` 敌方浣熊踩中玩家新布夹原生击倒 `rag=True` + `[Tactical][TrapTriggered]` + `[Alerts][T2]`、`1C` 18s 真实冷却到期 + 叠夹拒绝零冷却 + 3/3 满额静默 FIFO 回收、`1D` `RETRY_MISSION` 重置 + 客机铁笼旁本地预检零发包 + 远程布夹主客复制、`1E` `HostLuaErr=0 / ClientLuaErr=0 / DMP=0 / proto=110` + 连续 3/3 黄金烟雾，累计同版连续 **6/6 PASS** + `9Z_SteamDirUntouched`）；(4) 肉眼审阅 `shot_v122_host_trap.png`、`shot_v122_client_trap.png` 与烟雾 `shot_01_takeover_camcap.png`（主客视角红光捕鼠夹紧贴地表、双靴稳踩地面 `sinkCm=-2.2cm`、零悬空零陷地零自踩）；(5) 更新 `ITERATION_LOG.md`、`HANDOFF.md` 与 `AUTOPILOT_BACKLOG.md`，正式封存推送 **`v1.2.2-test`**（`HEAD=bc871c52`，28 文件）并写入 `PLAYTEST_RECOMMENDATIONS` 推荐人类试玩；Steam 目录与 `master` 全程零触碰，阶段二圆满收官，下一轮顺位切入阶段三 `T07`（单 Boss 图 `Map_Hideout_02` 非对称对抗原型）。
- `2026-12-10 14:40` | **T07b_V131_SEALED** | 高速流水线全量闭环 `T07b`（`v1.3.1` / `proto=110` 双 Boss 图 `Map_Hideout_1B` John→Joe 顺序接力 1vN 原型）：(1) 检查 PC2 `qa-reports` 零 `FAIL` 后核验 `DT_Heist` / `BP_VaultKeyDoor` / `BP_BossNPCCloset` / `BP_Exterminator_Joe`（双锁孔钥匙 + 66% 衣柜并发风险），Codex 完成 `bossfight.lua`（334 行）与 `config/coopscale/puppet/client/skills/lobbyflow/previewpresets/previewcam` 接线，保留 `BP_VaultKeyDoor_C` `req=2/2`、将 `WatchMainBossHP` 归零、实现 John(`50/75/100`)→`0.65s`→Joe(`45/70/90` 钉耙) 主客机无缝接力，同时并行写就 `verify_v131_boss_hideout1b.ps1`、`DualAutoQA` `V131_*` 探针与完成 `T08`（`BP_OneWayDoor_DoubleDoor`/`MotionSensor`/`Dog`）预研；(2) 修复 `1A` `0.0` 正则及 `V131_COMPLETE_RESCUE` 全任务补齐后，实机 `verify_v131_boss_hideout1b.ps1` **9/9 100% ALL PASS**（3 轮主/客/重开 John→Joe 接力 + 防自拾炸药 + 战败冻结 + 救出 Jimothy 逃脱胜利 + Joe 布夹 + `HostLuaErr=0 / ClientLuaErr=0 / DMP=0` + `-NoGameSync` 黄金烟雾 `14/14` + `9Z_SteamDirUntouched`）；(3) 肉眼审阅 `shot_v131_host_john_takeover.png`、`shot_v131_client_joe_relay.png`、`shot_v131_host_joe_relay.png` 与 `shot_01_takeover_camcap.png` 均无穿模/陷地；(4) 更新文档与推荐试玩并推送 **`dev`（Tag `v1.3.1-beta`）**，Steam 与 `master` 全程零触碰，下一轮切入 **`T08`**（常规图特色机制深度适配巡检）。
- `2026-12-10 15:06` | **T08_V132_SEALED** | 高速流水线单轮全量闭环 `T08`（`v1.3.2` / `proto=110` 常规图特色机制深度适配巡检）：(1) 检查 PC2 `qa-reports` 无 `FAIL`（2 条 `WARN` 提示 `pc2_qa_poller.ps1` 两项工具链 Bug）并研读 FModel `BP_OneWayDoor`/`BP_OneWayDoor_DoubleDoor`、`BP_Trap_MotionSensor`、`BP_Trap_SecurityCamera`、`BP_MinorAI_Dog`、`BP_SecurityWingDoors`、`BP_BarnDoors`、`BP_FireAlarmSwitch` 后，派单 Codex（`t08_map_features_v132` `-ReasoningEffort medium`）修改 `config.lua` / `skills.lua` / `alerts.lua`，同时并行修复 `pc2_qa_poller.ps1`（`.ps1` 保留 UTF-8 BOM + `${qaBranch}?`）、新增 `DualAutoQA` `V132_*` 探针、`verify_v132_map_features.ps1` 并完成 `T09` `computeDynamicSpeed` 预研；(2) `verify-only` 26/26 全绿，实机 `verify_v132_map_features.ps1` **10/10 100% ALL PASS**（单次双开跨 `Map_Hideout_01` ×2、`Map_Office_02`、`Map_School_02`、`Map_Office_01B`、`Map_Farm_01` 6 轮实测：`BP_OneWayDoor_DoubleDoor_C` 主客破门、监控自瞄清零与监控/红外/警犬隐藏驱动体假警报拦截且保留真实浣熊报警、`BP_SecurityWingDoors_OneDoor_C` 3/3 缩放与开门警报、`BP_FireAlarmSwitch_C` 主客双端火警与 `BP_BarnDoors_C` 谷仓警报、`HostLuaErr=0 / ClientLuaErr=0 / DMP=0` + `-NoGameSync` 黄金烟雾 `14/14` + `9Z_SteamDirUntouched`）；(3) 肉眼审阅 `shot_v132_host_doubledoor.png`、`shot_v132_client_doubledoor.png`、`shot_v132_host_office02.png` 与 `shot_01_takeover_camcap.png`（`sinkCm=-2.1cm`）均无穿模/陷地/悬空；(4) 更新文档与推荐试玩并推送 **`dev`（Tag `v1.3.2-beta`）**，Steam 与 `master` 全程零触碰，下一轮切入阶段四 **`T09`**（1v2 / 1v3 多人平衡打磨）。
