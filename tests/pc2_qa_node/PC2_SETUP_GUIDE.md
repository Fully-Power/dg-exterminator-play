# PC2（RTX 3090 + 独立 Steam 账号）专职 QA / 重压测节点部署指南

> **双机架构总览（零代码冲突，效率 2.5~4×，且不打扰 PC1 玩游戏/办公）**
> - **PC1（研发机）**：专注 PM 规划 + FModel 调研 + Codex 编码 + 轻量快速冒烟 → 推 `v<ver>-test` 分支 → 立刻做下一版本。
> - **PC2（RTX 3090 专职测试台）**：每 15 分钟自动轮询 Gitee 新推的 `v<ver>-test` 分支 → 拉取到独立隔离目录 → 在 3090 上跑全套重型回归（`120ms + 1%` 60Hz 丝滑度、**1v3 四开多人局**、13 张图深度巡检、截屏视觉审计）→ 将验收报告写回独立分支 **`qa-reports`**（绝不碰 `master` 和 `v*-test`）！
> - **闭环反馈**：PC1 每轮开局自动读取 `qa-reports`，若 PC2 抓到任何回归，PC1 下一轮立刻置顶修复；若 PC2 全绿认证，直接升级为「双机认证强推试玩版」。

---

## 一、PC2 一次性初始化（约 5 分钟）

1. **登录第二个 Steam 账号并安装 *Dumpster Gang***（并双击运行一次 `一键安装更新灭杀员Mod.bat` 装好 UE4SS 底座）。
2. **安装 Git for Windows**（管理员 PowerShell）：
   ```powershell
   winget install --id Git.Git -e --source winget --accept-package-agreements --accept-source-agreements --silent
   ```
3. **克隆仓库到 PC2 本地**（建议无空格路径，例如 `C:\DGExterminatorPlay`）：
   ```powershell
   git clone https://gitee.com/jqpl/dg-exterminator-play.git C:\DGExterminatorPlay
   ```
   *(若尚未把 `tests\pc2_qa_node\` 推上远端，可先直接从 PC1 拷贝 `DGExterminatorPlay\tests\pc2_qa_node\` 和 `gitee_config.json` 到 PC2 对应位置；**切记 `gitee_config.json` 含私人令牌，绝不提交到仓库**！)*
4. **运行一键零拷贝 4 实例镜像初始化**（在 Steam 同盘建 `Host / Client / Client2 / Client3` 硬链接，几乎零额外硬盘占用）：
   ```powershell
   powershell -NoProfile -ExecutionPolicy Bypass -File C:\DGExterminatorPlay\tests\pc2_qa_node\pc2_bootstrap.ps1 -InstanceCount 4
   ```
5. **（可选，强烈推荐）拷贝 `clumsy`（带签名 WinDivert v2.2.2）** 到 `<Steam同盘>:\DumpsterGangTools\clumsy\`，用于跑 `120ms + 1%` 丢包 60Hz 丝滑度压测。

---

## 二、让 PC2 的 Antigravity 一键配好定时 QA 节点

在 PC2 打开 Antigravity，直接把下面这段话发给它即可（它会按 `automation` 技能配好每 15 分钟自动轮询与 Windows 正则权限）：

```text
请读取 C:\DGExterminatorPlay\tests\pc2_qa_node\PC2_SETUP_GUIDE.md 和 pc2_qa_poller.ps1，
帮我创建一个常驻定时自动化（display_name: "DGExterminatorPlay PC2 3090 Heavy QA"），
按 Asia/Shanghai 时区每 15 分钟触发（*/15 * * * *），并使用 Windows PowerShell regex: 权限规则。

每轮触发执行以下闭环：
1. 先运行 pc2_qa_poller.ps1 -Action poll 检查 Gitee 是否有未测的新 v*-test 分支；
   若返回 UP_TO_DATE 或 NO_TEST_BRANCHES，直接 3 秒安静退出（不跑游戏、不写报告）。
2. 若返回 NEW_TARGET（有 PC1 新推的 v<ver>-test）：
   - 运行 pc2_qa_poller.ps1 -Action run-branch -Branch <branch> 拉取代码并同步到 PC2 的 DualTest 4 镜像（绝不改 PC2 的 Steam 游戏目录）；
   - 在 qa_checkout 目录下**全程通过 `pc2_hidden_desktop_run.ps1` 在隐藏隔离桌面 `WinSta0\DGExQA_Hidden` 中执行官方测试套件**（严禁在默认桌面直接拉起游戏，严禁自己手写 `SetForegroundWindow` / 模拟按键绕路脚本！）：
     - 示例：`powershell -NoProfile -ExecutionPolicy Bypass -File G:\DGExterminatorPlay\tests\pc2_qa_node\pc2_hidden_desktop_run.ps1 -ScriptPath G:\DGExterminatorPlay\tests\pc2_qa_node\qa_checkout\tests\run_v1_golden_smoke.ps1 -ScriptArgs "-NoGameSync"`
     (a) `-NoGameSync` 黄金烟雾（0ms，`run_v1_golden_smoke.ps1`）；
     (b) 若 `clumsy` 就绪，跑 120ms + 1% 丢包 60Hz 丝滑度（`run_smoothness_qa.ps1`）；
     (c) 逢小版本末尾或每第 2 个版本，用 3090 跑 1v3 四人局矩阵（`run_m3_matrix.ps1`）或 5 局连续闭环（`run_m4_loop.ps1`）；
   - 用 read_file 肉眼审阅关键 HighResShot 截图（确认无陷地/穿模/悬空），审计 Host/Client 日志确认 0 LuaErr / 0 DMP / VersionCheck 一致；
   - 生成结构化验收报告（首行写明 VERDICT: PASS 或 VERDICT: FAIL，附每个套件耗时、关键指标、失败日志定位与修复建议），
     然后调用 pc2_qa_poller.ps1 -Action publish-verdict 推送到独立分支 qa-reports！
3. 硬红线：PC2 严禁修改 Scripts\*.lua，严禁推 master 或覆盖 v*-test 分支，严禁修改 PC2 的 Steam 游戏目录。
```

---

## 三、双机真联机试玩（彩蛋用法）

需要你自己一个人扮演 2 个人实测手感，或真双机跑 1v3 时：
- PC1 登 Steam 账号 #1 开房，PC2 登 Steam 账号 #2 走原生 Steam 好友邀请或局域网直连 PC1 的局域网 IP（如 `192.168.x.x:7777`）；
- 两台机器各自独立 GPU、独立键鼠、独立 Steam 账号，5 分钟即可测出单机 `127.0.0.1` 测不出来的真实跨机同步与手感问题！
