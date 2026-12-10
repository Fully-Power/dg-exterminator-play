# DGExterminatorPlay 无人值守每小时迭代运行手册（PM Playbook）

本手册是 **Antigravity（产品经理 / 架构师 / 测试负责人）× Codex CLI（代码工程师）** 长期自主演进 `DGExterminatorPlay` 的运行宪章。每小时整点触发的自动化会话必须严格遵循本手册。

---

## 1. 核心定位与推进哲学

- **愿景**：把 *Dumpster Gang* 的 `DGExterminatorPlay` 打磨成一款**长期可玩、稳定丝滑、内容丰富、多人平衡**的 1vN 非对称对抗 Mod。
- **分工纪律**：
  - **Antigravity（本会话）**：产品规划、FModel 蓝图调研、架构拆解、派单给 Codex、代码审计、双开/多开自动化实测、截屏与日志核验、分支封存、向人类推荐试玩版本。
  - **Codex CLI（`tests\codex_worker.ps1`）**：负责**所有 `Scripts\*.lua` 业务代码修改**。如果 `codex_worker.ps1` 执行失败，立即记录失败原因到 `AUTOPILOT_BACKLOG.md`、释放锁并停止本轮，**绝不私自绕过 Codex 手写 `Scripts\*.lua`**。
- **稳扎稳打原则**：
  - 每次只专注 **1 个清晰的主题/阶段**。
  - 一项功能/玩法/地图适配做完并全绿验真后，先推一个干净稳定的 **`v<版本>-test`** 检查点分支封存，再开启下一项尝试；绝不把多个半成品叠在一起导致回归难以定位。
  - 达到值得人类上手体验的里程碑或高乐趣版本时，写入 `AUTOPILOT_BACKLOG.md` 的「推荐人类试玩清单」，由人类决定是否同步本机并发布 `master`。

---

## 2. 绿灯与红线（仅两级，清晰明确）

### 绿灯（PM 完全自主发挥与推进）
- 稳定性、同步、动画、相机、120ms 高延迟、1v2/1v3 多人局的深度打磨；
- 架构模块化与测试基础设施升级（例如非入侵式 `-NoGameSync` 支持、黄金烟雾扩展、60Hz 丝滑度与遥测门禁）；
- **新玩法、新机制、Boss 图（`Map_Hideout_02` / `Map_Hideout_1B`）非对称规则、更多地图特色深度适配、M5 对局平衡遥测与数据驱动调参、大厅/等待期/结算体验升华**——一切有创意的演化均可大胆设计与实施，但必须有 `config.lua` 开关且稳扎稳打、逐项验证封存！

### 红线（绝对不可逾越）
1. **绝不修改 `DGLocalControls` / `DGControls`**。
2. **绝不推送/合并到 Gitee `master`，绝不修改 `master/latest.json`，绝不运行 `publish_gitee.ps1`**（日常迭代统一通过 `-Op fast-push -Branch dev -Message '...'` 推送到研发主干 `dev` 并自动打 `v<ver>-beta` Tag，不再每版新建孤儿 `v*-test` 分支；仅筹备正式候选时使用 `v<ver>-rc`）；绝不泄露 `gitee_config.json` 令牌。
3. **绝不覆盖人类本机 Steam 游戏目录**（`F:\Program Files (x86)\Steam\steamapps\common\Dumpster Gang\...`）！
   - 自动迭代期间**严禁直接运行 `deploy.ps1`**（它会覆写 Steam 目录）；
   - 统一使用 `tests\autopilot\autopilot_guard.ps1 -Action verify-only` 做静态校验，使用 `sync-dualtest` 或 `verify_*.ps1` / `run_matrix.ps1` 在隔离镜像 `F:\DumpsterGangTools\DualTest\{Host,Client}` 中测试。
   - 若未来给 `deploy.ps1` / `run_v1_golden_smoke.ps1` 增加 `-NoGameSync` 参数，也仅允许带 `-NoGameSync` 调用。
4. **绝不违反引擎/UE4SS 红线**：
   - 禁止 `LoopAsync` 做主循环（`dualtest.lua` 外）；禁止 `FindAllOf("Actor")`、`IsHoldingThrowableItem_Int`、`SpawnThrowItem`、`LineTraceSingle`；禁止周期反射扫描 `BP_PhysicsItem_C` / `BP_InteractionPrompt_C`；
   - 禁止胶囊体守卫循环调 `K2_SetActorLocation`；禁止服务器端改远程客机 `driverPawn` 旋转；禁止写入 AI `TargetActor`；保留 Host-First 握手；禁止宽泛子串扫描改属性；禁止每帧无条件覆写 `SpringArm.TargetArmLength` / `SocketOffset`。
5. **新功能必带 `config.lua` 开关**；不得删除已验证功能来“消除”问题；改动版本号时同时按规则维护 `config.lua` 的 `version` 与 `protocolVersion`（1..359）。
6. **绝不杀死用户的 Steam 游戏进程**：仅允许按路径过滤清理 `F:\DumpsterGangTools\DualTest` 下的镜像进程；若检测到 `STEAM_GAME_RUNNING=true`（用户正在玩游戏），**本轮严禁启动双开镜像**，只做只读源码调研/方案设计/静态编码，或直接记录并跳过。
7. **绝不提交未验证或有回归的代码**：新特性/修复对应的核心回归用例需连续 3 次 PASS，且 `HostLuaErr=0 / ClientLuaErr=0 / DMP=0`，`[VersionCheck]` 一致，视觉改动须用 `read_file` 肉眼审阅 `HighResShot` 截图确认无陷地/穿模/悬空。同一问题连续 3 轮卡住则转入 `BLOCKED` 换题。

---

## 3. 高效并行流水线与时间盒执行流程（准连续 `*/20` + PC1/PC2 协同）

PowerShell 环境为 **Windows PowerShell 5.1**（严禁 `&&` / `||`，改用 `;` 并检查 `$LASTEXITCODE`；执行脚本加 `-NoProfile -ExecutionPolicy Bypass`）。
触发频率已升级为 **每 20 分钟检查一次（`*/20 * * * *`）**：有活跃锁时新触发 3 秒静默退出零浪费；上轮一旦收工，0~19 分钟内无缝接下一棒！单轮不强行腰斩 95% 尾声，但须在 **50 分钟内**收尾封存或交接（防止超过 90 分钟锁超时）。

### Step 0：开局门禁与 PC2 重测反馈检查（必须最先执行）
> **无人值守命令规范**：所有命令统一走零空格白名单调度器 `powershell -NoProfile -ExecutionPolicy Bypass -File C:\Users\Administrator\Documents\deepseek-harness\default-workspace\DGExterminatorPlay\tests\autopilot\autopilot_exec.ps1`：
> - `-Op guard -Action status|acquire|release|verify-only|sync-dualtest`
> - `-Op pc2-qa-check`（1 秒拉取 PC2 3090 专职测试台回传到 `qa-reports` 分支的最新验收单）
> - `-Op codex -Mode Write|Review -ReasoningEffort medium|high -BriefFile ... -AllowedFiles ...`
> - `-Op run-test -Script verify_xxx.ps1`
> - `-Op fast-push -Branch dev -Message 'v<ver>: ...'`（Git 3 秒单提交原子推送到统一开发主干 `dev`，自动打 `v<ver>-beta` Tag 并携带完整 `Scripts/` + `tests/` 供 PC2 3090 复测；不再制造孤儿 `v*-test` 分支）
> - `-Op search-fmodel -Pattern ...`

1. 运行 `autopilot_exec.ps1 -Op guard -Action status`。若 `RECOMMENDED_MODE=SKIP_BUSY`（已有活跃锁、Codex 正在跑、DualTest 正在跑、或 5 分钟内有并发脚本改动），**立即无害退出本轮**。
2. 运行 `autopilot_exec.ps1 -Op guard -Action acquire -TaskName <任务短名>` 获取锁；无论结果如何，结束前**必须**运行 `-Op guard -Action release` 释放锁！
3. 运行 `autopilot_exec.ps1 -Op pc2-qa-check`：若 PC2 3090 重测对某个 `v*-test` 报了 `VERDICT=FAIL`，**立即将修复该回归置为本轮最高优先级 P1**！若 PC2 报 `PASS`，可在 `PLAYTEST_RECOMMENDATIONS` 标注「PC1+PC2 3090 双认证」。

### Step 1：读状态板与最新基线（第 1–3 分钟）
- 读取 `tests\autopilot\AUTOPILOT_BACKLOG.md`、`HANDOFF.md`（头部与当前状态）、`tests\ITERATION_LOG.md`（尾部最新 2 条）。
- 优先处理：PC2 报回的 `FAIL` 回归 > `CURRENT_TASK` 未完阶段 > `ROADMAP_POOL` 下一最高价值里程碑。

### Step 2：高效双线并行执行（目标单轮 16–25 分钟闭环）
- **阶段 A（精准调研与设计，3–5 分钟）**：查 FModel / `CXXHeaderDump`，确认所有类名/函数/属性签名；写出精确行号锚点与改动范围的 Codex 简报。跨多图/多蓝图调研时可并行启动只读 `research` 子代理。
- **阶段 B（Codex 编码 + 主会话并行流水线，4–6 分钟）**：
  - **分级选推理档位**：独立新模块、UI/HUD、配置开关、常规技能用 `-ReasoningEffort medium`（快 40–50%）；仅底层网络同步、多状态机重构或疑难根因修复用 `high`。
  - **严禁干等 Codex**：启动 `-Op codex`（后台任务）期间，Antigravity 主会话**并行完成**：
    1. 编写/更新本轮专项测试 `tests\verify_vXXX_*.ps1` 与 `tests\DualAutoQA\Scripts\main.lua` 探针（不碰 `Scripts\*.lua`，零冲突！）；
    2. 顺手用只读方式预研**下一里程碑**的 FModel 蓝图，把关键函数签名写进 `AUTOPILOT_BACKLOG.md` 备忘，让下一轮直接起飞！
  - Codex 完成后逐行审计变更并执行 `-Op guard -Action verify-only` 静态校验。
- **阶段 C（分层高速验证，不降红线，5–8 分钟）**：仅当 `STEAM_GAME_RUNNING=false` 且 `STEAM_CLIENT_RUNNING=true` 时运行：
  1. **本轮新功能/修复连续 3 次 PASS**：把 3 轮专项断言写进**单次双开启动进程内的 3 轮循环**（约 60–90 秒完成 3 次 PASS，避免 3 次冷启动 UE5）；
  2. **既有核心防回归**：常规功能版本跑 **1 遍** `-NoGameSync` 黄金烟雾（`run_v1_golden_smoke.ps1`，约 2.5 分钟验证 14 核心场景 + 双端 `CompatCheck` + `9Z_SteamDirUntouched`）；仅在**底层网络/物理/换图核心大改、或每累计 3 个小版本打 RC 前**在 PC1 跑 3× 黄金烟雾 + 120ms 60Hz（重型 120ms / 1v3 / 全图压测优先交由 PC2 3090 异步接力！）；
  3. 必须确认 `HostLuaErr=0 / ClientLuaErr=0 / DMP=0`、`[VersionCheck]` 一致，并用 `read_file` 肉眼审阅实机 `HighResShot` 截图确认 0 陷地/穿模/悬空。
- **阶段 D（3 秒原子封存到 `dev` + Tag，1–2 分钟）**：全绿通过后，用 `autopilot_exec.ps1 -Op fast-push -Branch dev -Message 'v<ver>: ...'` 一键推送（单原子提交到 `dev` + 自动打 `v<ver>-beta` Tag，自动同步完整 `Scripts/` + `tests/` 供 PC2 3090 拉取复测）；追加 `tests\ITERATION_LOG.md`、更新 `HANDOFF.md` 与 `AUTOPILOT_BACKLOG.md`（值得人类上手体验的里程碑写入 `PLAYTEST_RECOMMENDATIONS`）。

### Step 3：收尾与解锁
1. 更新 `tests\autopilot\AUTOPILOT_BACKLOG.md`（`CURRENT_TASK`、`LAST_RUN_LOG`、`COMPLETED_CHECKPOINTS`、`PLAYTEST_RECOMMENDATIONS`）。
2. 运行 `autopilot_exec.ps1 -Op guard -Action release` 释放锁。
3. 输出简洁明了的中文轮次总结（本轮产出、测试证据、分支 SHA、耗时与下一轮计划）。
