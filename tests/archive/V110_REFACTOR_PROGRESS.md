# DGExterminatorPlay v1.01 → v1.1.0 五项高价值工程改进进度追踪（已全部收官）

> **起点基线**：`v1.00`（Gitee `master` + `release/v1.00` + Tag `v1.00` + Release `v1.00` + 本地 `GoldMaster`）  
> **收官状态**：**5/5 全部完成并通过 Codex 独立审查 + 真机双开/三开实机全绿回归**，已推送测试分支 `v1.1.0-test`（`master` 保持 `v1.00` 未动，待人类审批后决定是否正式上线）。

## 进度总览

| 序号 | 改进项 | 目标版本 | 状态 | 实机验证与测试分支 |
| :-: | --- | :---: | :---: | --- |
| 1 | **项 2：版本展示与网络协议解耦** | `v1.01 → v1.1.0` | **DONE** | `v1.01-test` (`b3b03d87`) + `v1.1.0` 实机 `[VersionCheck] proto=110` 握手通过 |
| 2 | **项 3：游戏版本更新防崩自检层** | `v1.02 → v1.1.0` | **DONE** | `v1.02-test` (`8fa78bc0`) + Codex 审查加固 + 实机双端 `always 11/11` + `mission 8/8` (`critFail=0, degraded=false`) |
| 3 | **项 4：`config.lua` 分层 + 安装器修复/卸载升级** | `v1.03 → v1.1.0` | **DONE** | `v1.03-test` (`30d1a706`) — 55 顶层键/99 子键零失真分层；安装器 5/5 沙盒用例（含保护 `DGLocalControls` 与纯净还原）全绿 |
| 4 | **项 5：收敛单一“黄金烟雾测试”套件** | `v1.03 → v1.1.0` | **DONE** | `tests/run_v1_golden_smoke.ps1` — 离线门禁 + 实机 14 场景 + `CompatCheck` 连续 2 轮全绿 |
| 5 | **项 1：拆分 `puppet.lua` 与抽取双端公共底层** | `v1.1.0` | **DONE** | `puppet.lua` 5,766 → **4,493 行**（-1,273 行），`client.lua` 3,039 → **2,737 行**；拆出 `exterm_body.lua`(474) / `travelguard.lua`(194) / `lobbyflow.lua`(549) / `dcfallback.lua`(239)；Codex 独立 Review 0 P0；实机 `run_v1_golden_smoke` (14/14 ×2) + `verify_v086_lobby_mode` (4/4) + `verify_v081_disconnect` (3实例 11/11) 全部全绿 |
