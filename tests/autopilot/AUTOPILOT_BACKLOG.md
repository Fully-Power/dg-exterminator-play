# DGExterminatorPlay 迭代状态板与路线图（PM Backlog）

> 维护者：Antigravity（PM / 架构 / QA）× Codex CLI（编码 / 独立审查）  
> 调度频率：`*/20 * * * *`（锁冲突 3 秒记录退出；单轮时间盒 50 分钟）  
> 分支规范：日常推 `dev`（按需打 `v<ver>-beta` Tag）；**严禁覆写 Steam 目录，严禁自动推 `master` / `latest.json`**

---

## 0. GOVERNANCE_STATUS（人工闸门与审查计数）

| 门禁项 | 当前值 | 说明 |
| --- | --- | --- |
| `HUMAN_PLAYTEST_GATE` | **`PAUSED_FOR_PLAYTEST`** | `v1.3.6`（`dev`）待人类确认是否推 `master` 并实机试玩；期间暂停新功能，仅允许修 Bug、债务轮与独立审查 |
| `VERSIONS_SINCE_LAST_REVIEW` | `0 / 3` | `v1.3.4`、`v1.3.5` 与 `v1.3.6` 均已做独立 Codex `-Mode Review`；满 3 版（`v1.3.9`）或协议大改时强制再审 |
| `CONSECUTIVE_SKIP_OR_FAIL` | `0 / 3` | 每次 `SKIP_BUSY` / `READONLY` / `FAIL` 须写入 `LAST_RUN_LOG`；连续 3 次向人类告警 |
| `PROTOCOL_AUDIT` | `DONE (proto=112)` | `v1.3.6` 扩展 `clientReady -> hostLiftWarp` 握手契约并递增 `protocolVersion` 至 `112`，房主仅对 `remoteProto>=112` 补发上抬 Warp |

---

## 1. CURRENT_TASK

- **状态**：`PAUSED_FOR_PLAYTEST`（`dev` 主干已推进至 `v1.3.6` / `proto=112` 修复 Match 3 真机 3 项 P1；`master` 与 PC1 Steam 仍保持 `v1.3.5` 未触碰，待人类确认后决定是否发版）。
- **无人值守下一优先项**（闸门未解除前严禁开启新功能）：
  1. 若 PC2 3090 `qa-reports` 报 `FAIL` 或人类报新 Bug → 优先修复；
  2. 否则执行技术债务轮 **`D01`**（拆分 `puppet.lua` 4,957 行，零行为变更 + 独立 3× 回归 + Codex Review）。

---

## 2. PLAYTEST_RECOMMENDATIONS（仅保留最新 1–2 条）

- **`dev` (`v1.3.6`, Tag `v1.3.6-beta`)** | 日期：`2026-12-10` | 协议：`proto=112` | 状态：**`待人类确认是否推 master 联机更新`**
  - **修复清单（对应 Match 3 四人局 `Map_School_02` 实测反馈）**：
    1. **雪天学校客机开局半身陷地**：握手期锁速 + 房主对 `proto>=112` 补发可靠上抬 Warp（`reliableClientCapLift=true`），实测 `0.04~0.08s` 精准站立 `myZ=236.5/exZ=242.0`。
    2. **灭杀员瞄准浣熊投掷打不到**：改用实测游戏重力 `3920 cm/s²` + 前置 `95cm` 胸口出球 + 忽略自身碰撞（`skills.ballisticThrow=true`），实测 3.5m/6m/12m 无锁自由投掷均直接击倒浣熊。
    3. **客机前进居中但按左右人物偏离屏幕中心**：接管期关闭原生 `SpringArm` 延迟并阈值守卫偏移/朝向（`lockCameraCenter=true`），客机忽略邻键 `U` 防误解左键屏蔽并自动补锁，横移偏移实测 `<=0.5cm`。
  - **验证数据**：独立 Codex Review 1 Blocker + 4 Medium 均已闭环修复；`Map_Farm_01` 黄金烟雾 14/14 PASS + `9Z_SteamDirUntouched` PASS；`Map_School_02` 多轮独立实测 0 Lua 异常、0 `.dmp`。

- **`master` (`v1.3.5`)** | 日期：`2026-12-10` | 协议：`proto=111` | 状态：**`好友联机试玩版（已发现上述 3 项 P1，建议更新至 v1.3.6）`**

---

## 3. ROADMAP_POOL

### A. 技术债务与质量加固轮（人工闸门暂停期可正常推进）
- **`D01` 拆分 `Scripts/puppet.lua`（当前 4,957 行）**：将高内聚子块（如室内相机与碰撞忽略、AI 复活守卫、RPC 技能分发）抽离为独立子模块，保持零行为变更，配套独立 3× 黄金烟雾 + Codex `-Mode Review`。
- **`D02` 拆分 `Scripts/client.lua`（当前 2,984 行）与开关审计**：梳理并精简 `client.lua` 职责边界，审计 `config.lua` 是否存在已废弃/冗余开关并列清单供人类确认。
- **`D03` 自动化测试有效性审查**：盘点 `tests/verify_v13*.ps1`，清查强设状态探针与单轮冒充多轮的问题，统一对齐“独立 3 次 PASS”红线。
- **`D04` 替换历史动作锁宽泛子串反射扫描**（`v1.3.6` Codex Review 检出）：将 `puppet.lua:setDriverActionLocked` 与 `client.lua:setLocalActionLocked` 中历史遗留的 `ForEachProperty` 子串匹配改为显式白名单属性表，彻底对齐红线 #5。

### B. 新功能队列（须待 `HUMAN_PLAYTEST_GATE` 解除后启动，新实验开关默认 `false`）
- **`T10` 局间连打派对流打磨**：在 `lobbyflow.lua` 纯数据 `sessionPref` 维护连打场次与个人胜场/抓捕/逃脱统计，提供默认 `false` 的可选“防连庄保底轮换”开关（与纯随机并存）及 `dgex scoreboard`。

---

## 4. BLOCKED 与待人类决定事项

| 编号 | 事项 | 状态 | 解锁 / 决定条件 |
| --- | --- | --- | --- |
| `T09b` | M5 后续多人平衡数值调参（移速/冷却/血量/反守门） | `BLOCKED` | 保留 `v1.3.3` 已完成基线不回退；须先积累真人联机对局 CSV 遥测数据并经人类审批后才允许二次调参 |
| `P2-Kick` | `config.skills.kickStunSec`（`H` 踢中浣熊是否附带短暂眩晕） | `待人类决定` | 当前默认 `0.0` 仅联机击飞；待人类试玩 `v1.3.5` 后决定维持 `0.0` 或调整为 `0.8–1.2s` |
| `GOV-Exp` | 现有 `v1.2.x–v1.3.4` 实验功能默认值核对 | `待人类确认` | `huntFeel` / `tactical` / `bossMaps` / `multiBalance` / `lobbyBossShortcut` 当前默认 `true` 以便试玩，如需改回默认 `false` 告知即可；此后所有新增实验开关一律默认 `false` |

---

## 5. COMPLETED_CHECKPOINTS（简明台账）

| 版本 / Tag | 协议 | 日期 | 一句话摘要 |
| --- | :---: | :---: | --- |
| `v1.00` (`master`) | `100` | 2026-12-10 | 正式里程碑封板 + `release/v1.00` + GoldMaster 冷备（17 脚本） |
| `v1.1.0-test` | `110` | 2026-12-10 | 五项工程底座（协议解耦、`compatcheck`、`config` 分层、黄金烟雾、模块拆出）+ `-NoGameSync` 隔离 |
| `v1.1.1-test` | `110` | 2026-12-10 | `telemetry.lua` 19 列 CSV 对局遥测 + 战后战报 HUD + `dgex stats` |
| `v1.1.2-test` | `110` | 2026-12-10 | `config.netComp` 120ms+1% 客机手感优化（踢/投本地预测、二连踢补播、抓起宽限） |
| `v1.2.0-test` | `110` | 2026-12-10 | `huntfeel.lua` 原生语音/`!`/`?` 粒子、手电光锥 vs 关灯听觉、青色追踪余波 |
| `v1.2.1-test` | `110` | 2026-12-10 | `previewcam.lua` 1–4 快捷战术视角、警报倒计时 HUD、货车驶入自动切追焦 |
| `v1.2.2-test` | `110` | 2026-12-10 | `tactical.lua` 现场布设原生捕鼠夹（4m 禁区、1.6m 间距、3 枚 FIFO 上限） |
| `v1.3.0-test` | `110` | 2026-12-10 | `bossfight.lua` 单 Boss 图 `Map_Hideout_02` 1vN + 活跃世界 `PlayerArray` 重开加速 |
| `v1.3.1-beta` (`dev`) | `110` | 2026-12-10 | 双 Boss 图 `Map_Hideout_1B` John→Joe 顺序接力 1vN |
| `v1.3.2-beta` (`dev`) | `110` | 2026-12-10 | `config.mapFeatures` 单向双开门踹门、防隐藏驱动者假警报、门与火警联动 |
| `v1.3.3-beta` (`dev`) | `110` | 2026-12-10 | `balance.lua` 1v2/1v3 动态平衡曲线与剩 1 自由浣熊尾盘收敛（后续调参冻结） |
| `v1.3.4-beta` (`dev`) | `111` | 2026-12-10 | Match 1 实测 6 项修复 + `emotewheel.lua` 原生 `V` 轮盘 + `C` 键布夹 + 大厅 Boss 直通 |
| `v1.3.5` (`master` / `dev`) | `111` | 2026-12-10 | Match 2 修复：`V` 轮盘左键确认/死区取消 + `H/G` 原生 `OC_LaunchCharacter_Int` 客机击飞（已推好友试玩） |
| `v1.3.6-beta` (`dev`) | `112` | 2026-12-10 | Match 3 修复：`Map_School_02` 可靠上抬 Warp 防陷地、`3920g` 弹道投掷+防自撞、镜头居中锁与防客机误按 `U` 解锁左键 |

---

## 6. LAST_RUN_LOG（保留最新 15 条；SKIP / FAIL 必记录）

| 时间 | 结果 | 简明摘要 |
| --- | --- | --- |
| `2026-12-10 01:56` | `PASS` | `v1.1.0` `-NoGameSync` 隔离封存 + `v1.1.1` `telemetry.lua` 遥测上线 |
| `2026-12-10 08:22` | `FIX` | 修复 `autopilot_guard.ps1` 将 Codex 桌面守护进程误判 `SKIP_BUSY` 的问题（此前 02:31–07:31 连续 6 轮误跳过） |
| `2026-12-10 10:05` | `PASS` | `v1.1.2` 120ms 客机手感收官并推 `v1.1.2-test` |
| `2026-12-10 11:05` | `PASS` | `v1.2.0` `huntfeel.lua` 狩猎感官上线并推 `v1.2.0-test` |
| `2026-12-10 12:05` | `PASS` | `v1.2.1` 等待期 1–4 战术视角与警报倒计时上线并推 `v1.2.1-test` |
| `2026-12-10 13:05` | `PASS` | `v1.2.2` `tactical.lua` 现场布捕鼠夹上线并推 `v1.2.2-test` |
| `2026-12-10 14:00` | `PASS` | `v1.3.0` `bossfight.lua` 单 Boss 图 `Map_Hideout_02` 1vN 上线并推 `v1.3.0-test`（补录） |
| `2026-12-10 14:40` | `PASS` | `v1.3.1` 双 Boss 图 `Map_Hideout_1B` John→Joe 接力上线并推 `dev` (`v1.3.1-beta`) |
| `2026-12-10 15:06` | `PASS` | `v1.3.2` 常规图特色机制适配 + `pc2_qa_poller.ps1` 修复，推 `dev` (`v1.3.2-beta`) |
| `2026-12-10 15:30` | `PASS` | `v1.3.3` `balance.lua` 1v2/1v3 动态平衡曲线上线并推 `dev` (`v1.3.3-beta`) |
| `2026-12-10 17:15` | `PASS` | `v1.3.4` (`proto=111`) Match 1 实测 6 项修复 + 原生 `V` 轮盘 + 大厅 Boss 直通，Codex Review 后 27/27 PASS，推 `dev` (`v1.3.4-beta`) |
| `2026-12-10 18:25` | `PASS` | `v1.3.5` (`proto=111`) 修复 `V` 轮盘左键确认与 `H/G` `OC_LaunchCharacter_Int` 客机击飞，Codex Review 后 3 轮 12/12 PASS，推 `dev` (`v1.3.5-beta`) |
| `2026-12-10 21:05` | `CHORE` | 文档瘦身与治理加固：归档 `ITERATION_LOG` (`v0.69–v1.3.3`) 与 `V110` 台账、瘦身 `HANDOFF` / `BACKLOG`、锁定 Playbook 第 2 节、启用人工试玩闸门（`PAUSED_FOR_PLAYTEST`）与债务轮队列 |
| `2026-12-10 21:45` | `RELEASE` | 经人类明确批准将 `v1.3.5` (`proto=111`, 28 脚本) 发布至 Gitee `master`（`dist/scripts_latest.zip` + `latest.json`）供好友联机试玩，安装器 5/5 沙盒与公网免登录 SHA-256 回拉校验通过 |
| `2026-12-10 22:55` | `TOOL` | 在 `installer_template.bat` 新增 `[4]` 一键热采集诊断日志（打包 `diag_summary.txt` + `UE4SS.log` + 遥测 CSV + `mods.txt` 到桌面并自动复制文件到剪贴板/打开选中，6/6 沙盒与锁文件实测 PASS），重生成 `一键安装更新灭杀员Mod.bat` |
| `2026-12-10 23:58` | `PASS` | `v1.3.6` (`proto=112`) 修复 Match 3 四人局 3 项 P1（`Map_School_02` 客机陷地、`3920g` 弹道投掷与自撞、高速横移偏心与客机 `U` 键误解左键屏蔽）；Codex Review 闭环 + 黄金烟雾 14/14 PASS + `Map_School_02` 多轮实测全中，推 `dev` (`v1.3.6-beta`)，Steam 目录未触碰 |
