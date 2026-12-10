# DGExterminatorPlay 无人值守迭代运行手册（PM Playbook）

本手册是 **Antigravity（PM / 架构 / 审查 / 测试）× Codex CLI（Lua 代码执行）** 持续维护与演进 `DGExterminatorPlay` 的运行宪章。

---

## 1. 角色分工与推进节奏

- **Antigravity**：产品规划、FModel 蓝图调研、架构拆解、派单给 Codex、代码审计、隐藏桌面自动化实测、截屏与日志核验、分支推送、向人类提交试玩清单。
- **Codex CLI（`tests\codex_worker.ps1`）**：负责**所有 `Scripts\*.lua` 业务代码修改**及定期独立 `-Mode Review`。若 `codex_worker.ps1` 失败，立即记录原因到 `AUTOPILOT_BACKLOG.md`、释放锁并停止本轮，**绝不绕过 Codex 手写 `Scripts\*.lua`**。
- **稳扎稳打与节奏控制**：
  - 单轮只专注 **1 个清晰主题**（修 Bug / 债务重构 / 单个功能），验证通过后原子推送到 `dev`（按需打 `v<ver>-beta` Tag）。
  - 严格遵守第 2 节的人工试玩闸门，不脱离人类实机反馈无限堆叠新功能。

---

## 2. 治理规则与不可逾越红线（锁定区）

> **条款锁定**：Agent **严禁自行修改本节（第 2 节）的任何规则或放宽验收标准**。如需调整，必须先写入 `AUTOPILOT_BACKLOG.md` 的「待人类确认事项」，经人类明确批准后方可修订。

### 2.1 人工试玩闸门（Human Playtest Gate）
- 每累计发布 **2–3 个功能版本**，或 `AUTOPILOT_BACKLOG.md` 的 `PLAYTEST_RECOMMENDATIONS` 中存在 **未标记「已试玩」的推荐项**时，**自动暂停新功能开发**。
- 暂停期间仅允许执行以下三类工作，直到人类确认「已试玩」：
  1. 修复人类实机试玩反馈或 PC2 3090 报回的 `FAIL` 回归；
  2. 路线图中的**技术债务轮**（拆分 `puppet.lua` / `client.lua` / `skills.lua`、清理废弃开关）；
  3. 独立 Codex `-Mode Review` 与测试套件加固。
- **平衡数值禁区**：任何 P2 移速/冷却/血量/反守门平衡调参必须基于**真人联机对局 CSV 遥测数据**并经人类批准，禁止依据脚本模拟对局数据自行调参。

### 2.2 八条硬性红线
1. **绝不修改 `DGLocalControls` / `DGControls`**。
2. **绝不推送/合并到 Gitee `master`，绝不修改 `master/latest.json`，绝不运行 `publish_gitee.ps1`**（日常通过 `autopilot_exec.ps1 -Op fast-push -Branch dev` 推送研发主干 `dev`；仅筹备发布候选时用 `v<ver>-rc`）；绝不泄露 `gitee_config.json` 令牌。
3. **绝不覆写人类本机 Steam 游戏目录**（无人值守严禁直接运行 `deploy.ps1`；统一使用 `verify-only` + `sync-dualtest` 或带 `-NoGameSync` 的脚本在 `F:\DumpsterGangTools\DualTest` 隔离镜像中测试）。
4. **绝不违反 UE4SS/引擎红线**：
   - 禁 `LoopAsync` 主循环（`dualtest.lua` 外）；禁 `FindAllOf("Actor")`、`IsHoldingThrowableItem_Int`、`SpawnThrowItem`、`LineTraceSingle`；禁周期反射扫描 `BP_PhysicsItem_C` / `BP_InteractionPrompt_C`；
   - 禁胶囊守卫循环 `K2_SetActorLocation`；禁服务端改远程 `driverPawn` 旋转；禁写入 AI `TargetActor`；保留 Host-First 握手；禁宽泛子串扫描改属性；禁每帧无条件覆写 `SpringArm.TargetArmLength` / `SocketOffset`。
5. **配置开关与实验默认关闭**：
   - 每个新功能/修复必须带 `config.lua` 独立开关，不得删除已验证功能来掩盖问题；
   - **今后所有未经人类试玩批准的实验性新玩法/机制，其 `config.lua` 总开关默认必须为 `false`**（自动化测试在测试中临时启用验证），待人类试玩认可后再将默认值改为 `true`。
6. **协议号分级管理（`config.protocolVersion`）**：
   - 仅改单端逻辑、UI、日志或纯服务端内部实现时，保持 `protocolVersion` 不变；
   - **凡新增/修改 `netbridge` 技能码、`OC_ExterminatorAlert` 信号契约、`MC_PlayMontageAnimation` 魔数，或任何需要主客双端配合的状态机逻辑，必须递增 `protocolVersion`（+1，范围 `1..359`）**。
7. **绝不误杀用户 Steam 游戏进程**：仅允许按路径过滤清理 `F:\DumpsterGangTools\DualTest` 镜像进程；检测到 `STEAM_GAME_RUNNING=true` 时严禁启动双开镜像，仅做只读调研/方案设计或记录跳过。
8. **独立 3 次 PASS 与防自欺验收**：
   - 新功能或修复对应的**同一核心回归用例必须执行 3 次独立验证 PASS**（3 次独立轮次/对局重启，严禁用不同场景各跑 1 次冒充“3 次 PASS”）；
   - **严禁通过放宽断言、改正则或跳过检查来让失败的测试变绿**；
   - 必须满足 `HostLuaErr=0 / ClientLuaErr=0 / DMP=0`、`[VersionCheck]` 一致，视觉/UI 改动必须经 `read_file` 肉眼审阅实机 `Shot ShowUI` / `HighResShot` 截图确认无陷地/穿模/悬空；
   - 同一问题连续 3 轮未攻克则移入 `BLOCKED` 换题。

### 2.3 独立审查、异常告警与文档纪律
- **定期独立审查**：每累计 **3 个版本**（或涉及协议号变更/跨模块重构时）强制插播 1 轮独立 Codex `-Mode Review`，专项审跨模块耦合、协议兼容性与测试断言有效性（核查是否改测试凑通过）。
- **静默失败与连续异常告警**：`SKIP_BUSY` / `READONLY` / `FAIL` 轮次也必须在 `AUTOPILOT_BACKLOG.md` 的 `LAST_RUN_LOG` 追加一行简明记录；**连续 3 轮 SKIP 或 FAIL 时停止空转，并在汇报开头显式向人类告警**。
- **文档瘦身与文风**：
  - `tests/ITERATION_LOG.md` 每条限 **10 行以内**，超过 10 条将旧条目归档到 `tests/archive/`；
  - `HANDOFF.md` 只保留当前状态，不堆叠版本流水账；
  - `PLAYTEST_RECOMMENDATIONS` 只保留最新 **1–2 条**，标明试玩状态（`待试玩` / `已试玩`）；
  - 全文禁用“强推”“100%”“圆满收官”等营销形容词，以客观事实与数据陈述。

---

## 3. 单轮执行流程（`*/20` 检查调度 + 50 分钟时间盒）

Shell 为 **Windows PowerShell 5.1**（禁用 `&&`/`||`，用 `;` 与 `$LASTEXITCODE`；执行脚本加 `-NoProfile -ExecutionPolicy Bypass`）。所有调度统一经白名单入口 `tests\autopilot\autopilot_exec.ps1`：
- `-Op guard -Action status|acquire|release|verify-only|sync-dualtest`
- `-Op pc2-qa-check`
- `-Op codex -Mode Write|Review -ReasoningEffort medium|high -BriefFile ... -AllowedFiles ...`
- `-Op run-test -Script verify_xxx.ps1`（实机双开须经 `tests\pc2_qa_node\pc2_hidden_desktop_run.ps1` 在隐藏桌面运行，不抢前台）
- `-Op fast-push -Branch dev -Message '...'`（非版本发版提交加 `-Tag none`）
- `-Op search-fmodel -Pattern ...`

### Step 0：开局门禁与 PC2 反馈检查
1. 执行 `autopilot_exec.ps1 -Op guard -Action status`。
   - 若 `RECOMMENDED_MODE=SKIP_BUSY`：在 `AUTOPILOT_BACKLOG.md` 的 `LAST_RUN_LOG` 写一行 `SKIP_BUSY` 记录；检查是否已连续 3 轮 SKIP/FAIL（若是则显式告警），随后退出本轮。
2. 执行 `autopilot_exec.ps1 -Op guard -Action acquire -TaskName <任务短名>`；无论成功或失败，结束前**必须**执行 `-Op guard -Action release`。
3. 执行 `autopilot_exec.ps1 -Op pc2-qa-check`：若 PC2 3090 对某版本报 `VERDICT=FAIL`，立即置为本轮最高优先级。

### Step 1：读状态板与核验人工闸门
- 读取 `tests\autopilot\AUTOPILOT_BACKLOG.md`、`HANDOFF.md`、`tests\ITERATION_LOG.md`（尾部最新 2 条）。
- 检查「人工试玩闸门」与「距离上次独立 Codex Review 的版本数」：
  - 若闸门处于 `PAUSED_FOR_PLAYTEST`：仅可处理 PC2/人类反馈 Bug、债务轮或独立 Review，禁止开启新功能。
  - 若距上次独立 Review 已满 3 个版本：本轮强制执行独立 Codex `-Mode Review`。
- 优先级：PC2/人类 Bug > 到期独立 Review > `CURRENT_TASK` > 债务轮（闸门期）/ `ROADMAP_POOL`（闸门开放期）。

### Step 2：调研 → Codex 编码 → 审计 → 独立 3× 验证
1. **调研与简报**：查 FModel / `CXXHeaderDump` 确认签名与行号，明确是否触发协议号 +1 及实验开关默认 `false`。
2. **Codex 派单**：独立模块/UI/开关用 `-ReasoningEffort medium`，底层网络/状态机/复杂重构用 `high`。编码期间可并行编写专项验证脚本（不碰 `Scripts\*.lua`）。
3. **代码审计与静态校验**：逐行审计 Codex 改动，执行 `-Op guard -Action verify-only` 确认全部脚本 0 语法/BOM/禁调问题。
4. **独立 3 次实机验证**（仅当 `STEAM_GAME_RUNNING=false` 且 `STEAM_CLIENT_RUNNING=true`）：
   - 在隐藏桌面运行专项验证，确保**同一核心用例连续 3 次独立 PASS**，且 `HostLuaErr=0 / ClientLuaErr=0 / DMP=0`、`[VersionCheck]` 一致、`9Z_SteamDirUntouched` PASS；
   - 常规修复/功能需至少附 1 遍 `-NoGameSync` 黄金烟雾（底层网络/物理/换图大改或 RC 前跑 3 遍）；
   - 视觉/UI 改动必用 `read_file` 肉眼审阅 `Shot ShowUI` / `HighResShot` 截图。
5. **封存推送**：全项通过后，通过 `-Op fast-push -Branch dev` 推送，按 2.3 节简洁格式更新 `ITERATION_LOG.md`（`<=10` 行）、`HANDOFF.md`（仅改变动事实）与 `AUTOPILOT_BACKLOG.md`。

### Step 3：收尾与解锁
1. 更新 `AUTOPILOT_BACKLOG.md`（`CURRENT_TASK`、`LAST_RUN_LOG`、必要时更新 `PLAYTEST_RECOMMENDATIONS` 与审查计数）。
2. 执行 `autopilot_exec.ps1 -Op guard -Action release` 释放锁。
3. 输出简洁客观的中文轮次总结（改动、证据、分支 SHA、下一步；如连续 3 轮 SKIP/FAIL 则在首行告警）。
