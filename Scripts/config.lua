-- DGExterminatorPlay :: config.lua
-- 独立插件配置：房主一键将任意玩家（自己或队友）接管为灭杀员（BP_Exterminator_C）。
local config = {
    version = "1.00",

    -- 中途掉线全链路兜底（v0.81）：
    -- 1) 灭杀员掉线：交还原生 AI，按剩余在线浣熊数重平衡人数与合作门；
    -- 2) 敌方浣熊掉线：降配人数与合作门并复核胜负，无对手时退出对抗；
    -- 3) 开局等待期掉线：准灭杀员掉线且仍有至少两人时重抽，人数不足则回退原版合作。
    disconnectFallback = {
        enabled = true,
        pollIntervalTicks = 30, -- 约 0.48s，HandlePlayerLeftMidMission 可提前触发巡检
    },

    -- 灭杀员开局等待期地图/货车预览（v0.80）：沿用原版货车到达时机。
    -- 延迟到达图选定对抗模式后，提前锁定并隔离灭杀员，空格切换预览机位，下车后正式接管。
    preMatchWait = {
        cinematicFlythrough = true,    -- 启用全地图有效区域电影运镜巡礼（逐图精调路线，零虚空，v0.91）
        autoCycleShots = true,         -- 等待期自动连播各运镜镜头（空格仍可随时切下一镜）
        shotDurationSec = 7.0,         -- 单个运镜镜头默认播放时长（秒）
        enabled = true,
        clearBurrowPrompt = true,      -- 等待及接管时清理地洞/交互提示
        skipUndergroundVanStart = true, -- 预览跳过地下待命的货车
        orbitSpeedDeg = 16.0,  -- 预览环绕角速度（度/秒）
        minReadyWaitSec = 1.8, -- 进图后等待客机 Pawn 齐备的最短缓冲秒数
        maxReadyWaitSec = 4.5, -- 等待客机 Pawn 齐备的上限秒数
        hudRefreshSec = 4.2,   -- 等待期顶部提示刷新间隔
    },

    -- 大厅/结算选任务联动玩法选择（v0.79）：房主打开任务选择面板时顶部自动展示不挡鼠标的玩法选择条，大厅任意时刻也可按 0 切换下局玩法
    lobbyModeSelection = true,
    -- 大厅选完地图关闭任务面板后，若尚未选定玩法则继续保留玩法选择条（直到房主按 1/2/3 选好或钻洞发车），并兼容双开 UI 聚焦时的数字键输入（v0.86）
    keepLobbyModePromptAfterMapSelect = true,

    -- 跨局玩法会话记忆（v0.79）：记住选任务/局内已设定的玩法（随机/指定玩家名/原版合作），发车进图、重试或切下一关自动沿用（纯随机抽选保持不变）
    rememberRoundMode = true,

    -- 灭杀员开局核心键位速查 + 局内克制情境微提示 + F1 一键呼出/关闭键位表（v0.79）
    contextualHints = true,

    -- Boss 地图过渡期自动回退原版合作模式（v0.78，人类已批准）：
    -- 1) 修复 isMissionMapName 误用 "hideout" 子串屏蔽常规图 Map_Hideout_01 导致不弹开局模式菜单的问题；
    -- 2) 仅对两张 Boss 地图（Map_Hideout_02、Map_Hideout_1B）在进图时弹出通知并自动跳过灭杀员接管，待后续方案 C2 上线后切换开启
    fallbackVanillaOnBossMaps = true,

    -- 多人局灭杀员随机抽选单次高熵播种（v0.78）：避免每次抽选重置 randomseed 在同秒/固定 tick 下引发同号偏倚
    uniformRandomSelection = true,

    -- 多人局（1v2 / 1v3）人数缩放与胜负统计加固（v0.77）：
    -- 1) 保护 BP_GameMode_C.MaxLobbyPlayers 不被扫改降为 3；
    -- 2) 1v3 接管后强制关闭 BP_GameState_C.FourPlayerOverridesActive 并重推铁笼参数 RepushCageParams()；
    -- 3) 胜负结算按独立 PlayerState 统计 enemyResolved，杜绝单只浣熊同时 Escaped+Captured 重复计数提前判胜；
    -- 4) 客机合作门镜像优先读 GameState.PlayerArray 权威人数，避免远距裁剪/逃脱导致人数漂移
    fixMultiPlayerScaling = true,

    -- 防止原生近战武器/挥击扫描命中隐藏的 driverPawn（v0.76，BP_Exterminator.cpp:L12644-12830）：
    -- HandleExterminatorDamageTrace 仅扫 ObjectTypes=[WorldStatic, Pawn]，并在 OutHits[0] 命中已打中/背面浣熊时直接 return；
    -- 接管期将幽灵 driverPawn 胶囊 ObjectType 切为 ECC_Vehicle(6)（兼容 BP_Door.cpp:L2180 挥门忽略通道，退出接管恢复原值），彻底消除钉耙自伤与贴脸空挥吞命中
    preventWeaponSelfHitDriver = true,

    -- 无缝换图/重试恢复守卫优先读当前活跃 World.GameState（v0.74）：避免 FindFirstOf 命中未 GC 的旧关卡 TravelCommitted 实例导致客机冻结 60s
    useWorldGameStateForTravel = true,

    -- 接管休眠态灭杀员自动唤醒（v0.75，如 Map_House_01B 圣诞劫案与 Map_Hideout_01 基地）：清空 Asleep 状态、停止打呼/Zzz 粒子、恢复站立姿态与手电筒
    wakeSleepingExtermOnTakeover = true,

    -- 单向门踹门遵循原版突破规则（v0.88，方案 A）：仅允许突破原版许可的门或从可解锁侧开门，严格路径不强制 TriggerDoor。
    respectOneWayDoorBreach = true,

    -- 修复投掷中断后的手持与拾取脱同步（v0.90）：
    -- 客机跟随 ItemHeldRightHand 的复制结果，不再于投掷后 0.22 秒抹空本地网格。
    -- 同步拾取并校验手持结果，过滤附着、隐藏、合作及禁捡物品。
    -- 清理卡死的 Throwing 和自由投掷后的手持残留，向远程操作者发送拾取失败提示。
    fixHeldItemDesync = true,

    -- 手电筒开关视觉与跨端同步（v0.71）：同步关闭/恢复 FlashlightLight 聚光灯光源与手电筒模型，并在动作蒙太奇结束后保持关灯状态
    syncFlashlightVisual = true,

    -- 近距攻击防双重击飞（v0.72）：AttackFallback 手动击倒与空挥期间屏蔽动画伤害扫描，避免对已倒地浣熊二次施加 1900 向上冲量
    preventAttackDoubleHit = true,

    -- 原版提前触发胜负结算时补齐日志与 HUD 通知（v0.73，如 1v1 二次入笼后原版 CaptureRaccoon 立即判负）
    logNativeMatchEnd = true,

    -- 客机灭杀员网络手感（v0.69）：全部可单独关闭，关掉 enabled 即完全回到 v0.68 行为
    netComp = {
        enabled = true,
        sendAim = true,                -- 客机技能包携带本地镜头朝向，房主用它选攻击目标/决定投掷方向（与房主本机手感一致）
        predictAttackMontage = true,   -- 客机按攻击键瞬间本地先播挥击动画，不再等一个网络往返
        predictMaxSec = 1.2,           -- 本地预测动画的最长对齐窗口（秒）
        predictResyncSlackSec = 0.12,  -- 房主广播的同一动画被从头重播、且落后超过该值时，跳回预测进度
        rangePerPingMs = 0.25,         -- 远程灭杀员攻击判定距离补偿：每 1ms 延迟 +0.25cm（120ms -> +30cm）
        maxExtraRange = 60.0,          -- 距离补偿上限（厘米）
        warnVersionMismatch = true,    -- 客机 clientReady 握手时比对版本，不一致在房主屏幕提示
    },

    -- 进入任务关卡后，是否弹出 3 选 1 模式选择（1=随机一人变灭杀员 2=指定一人变灭杀员 3=正常游戏）
    promptModeOnMissionStart = true,

    -- 灭杀员到达关卡后，是否自动按所选模式接管（若 promptModeOnMissionStart=false 则直接随机抽人）
    autoRandomOnArrival = true,
    -- 读取原生 BP_Exterminator_C.Arrived，识别开局在场或睡眠图等无 LeavesVan 动画的就位情况。
    -- 关闭时回退到旧版位移与步行判定。
    detectNativeExtermArrived = true,
    -- 远程客机接管时用原生 Warp Raccoon to Position Int 与 SmoothSync:Teleport() 同步至货车下车点/沙发位；关闭时回退旧版。
    syncRemoteSpawnToExterm = true,
    -- 挂载接管期间暂停灭杀员自身的 SmoothSync 网络插值（v0.84）：防止与父子挂载打架、每帧把客机灭杀员速度归零导致平移卡顿与走/跑/停动画闪烁；退出接管/入笼交接/掉线交还 AI 时完整恢复
    disableExtermSmoothSyncOnAttach = true,
    -- 接管期间持续守卫灭杀员 AI 休眠（v0.85）：拦截被扑脸恢复（RecoveringFromAttach）或眩晕/暴怒后原版 BrainComponent->RestartLogic() 与转向/移动时间轴偷偷复活抢转向抽搐；入笼交接与掉线交还 AI 时自动放行
    guardExtermAIWakeup = true,
    arrivalWaitSec = 3.0,    -- 检测到灭杀员后等待几秒（等所有客机人物就绪且下车）
    arrivalMaxWaitSec = 7.0, -- 最长等待秒数上限

    -- 成为灭杀员后，在本机屏蔽其余浣熊的位置、名字、透视描边、求救/标记点 UI
    hideOtherRaccoonsUI = true,

    -- 灭杀员视角：左上角任务只显示“已完成/未完成”，隐藏进度数字与进度条
    hideTaskProgress = true,

    -- 有玩家控制灭杀员时，自动将多人合作任务/机关所需人数从 N 降为 N - 1
    scaleCoopTasks = true,

    -- 开局选完 1vN 模式且任务未开始时，调用原版 GameStateDebugID_Int("ForcePlayersN") 按真实浣熊数重载任务表并关闭多余 4P 覆写
    autoForceMissionPlayerCount = true,

    -- 1v1 模式（仅 1 只敌方浣熊）保留的笼中自救次数（默认 1 次，支持房主与客机浣熊；设为 0 则一抓定胜负）
    soloSelfRescueLives = 1,

    -- 逃脱提示条中折叠隐藏灭杀员玩家的 "?" 头像框
    pruneEscapeHUD = true,

    -- 三级空间警报系统（摄像头/红外/撬笼/大门 -> 红标+箭头；警犬/噪音/陷阱 -> 橙弧+模糊标；纸箱乱动 -> 近距白弧；戴耳机 NOSOUND 自动屏蔽听觉线索）
    alerts = {
        enabled = true,
        rewritePingLabels = true,   -- 灭杀员视角改写 3D 警报标点文案（取代原版浣熊视角的“灭杀员/好友在监狱”，v0.89）
        pingLabels = {
            strongElectronic = "监控警报", -- 摄像头 / 红外传感器触发（PingType=5, subFlag=true）
            strongOther      = "入侵警报", -- 核心机关 / 大门被触发（PingType=5, subFlag=false）
            cageAlarm        = "有人撬笼", -- 铁笼正在被撬锁（PingType=13）
            soundAnimal      = "动物示警", -- 警犬 / 奶牛 / 家禽受惊（PingType=14, subFlag=true）
            soundNoise       = "可疑动静", -- 捕鼠夹 / 破窗 / 声响 / 浣熊动静（PingType=14, subFlag=false）
        },
        listenHearingEvents = true,  -- 监听 AISense_Hearing 噪音事件（捕鼠夹/地雷/破窗/砸物/叫声）
        tier1DurationSec = 6.5,      -- 一级强警报（摄像头/红外/核心门）3D 标点持续秒数
        cageAlarmDurationSec = 7.5,  -- 撬笼警报 3D 标点持续秒数
        tier2DurationSec = 3.5,      -- 二级声源模糊 3D 标点持续秒数
        soundBlurRadius = 240.0,     -- 二级声源水平模糊偏移半径（厘米，防透视锁死）
        rustleMaxDist = 1050.0,      -- 三级纸箱/躲藏乱动最大感知距离（厘米）
        minNoiseLoudness = 0.9,      -- 噪音最小响度阈值（过滤轻微杂音）
        maxNoiseHearDist = 4500.0,   -- 噪音最大可闻半径上限（厘米）
        defaultNoiseHearDist = 2600.0,
        tier1CooldownSec = 2.0,      -- 一级同类节流间隔（不同位置 >9m 仍立即刷新）
        tier2CooldownSec = 3.0,      -- 二级声源节流间隔
        tier3CooldownSec = 3.5,      -- 三级沙沙声节流间隔
    },

    -- 1 帧原生入笼：扛着浣熊靠近铁笼指定半径内直接调用 CaptureRaccoon + ClearCarriedRaccoon_Int（取代 4 秒 AI 托管）
    instantCageJail = true,
    cageJailRadius = 380.0,       -- 靠近铁笼自动/手动瞬时入笼半径（厘米）

    -- 反守门：灭杀员在撤离/任务锚点半径内累计停留过久时逐级惩罚
    antiCamp = {
        enabled = true,
        radius = 1200.0,          -- 锚点判定半径（厘米，约 12 米）
        coreRadius = 700.0,       -- 核心半径（灭杀员在此范围内会让突围读条减速）
        warnSec = 5.0,            -- 累计 5 秒：警告
        penaltySec = 8.0,         -- 累计 8 秒：减速 + 禁止抓捕
        revealSec = 12.0,         -- 累计 12 秒：位置暴露给浣熊
        decayRate = 0.5,          -- 离开区域后计时按 0.5 倍速回落
        penaltySpeedMult = 0.7,   -- 惩罚期间移速倍率
        anchorClasses = {         -- 视为浣熊目标点的类（不含灭杀员自己的货车，可按日志 [AntiCamp] 结果增删）
            "BP_RaccoonBurrow_C",     -- 地洞：“前往地洞以开始任务”/撤离等全员到达目标
            "BP_TaskOverlapActor_C",  -- 任务交付区
        },
    },

    -- 突围读条：灭杀员守在锚点附近时，区域内浣熊累积进度（灭杀员贴近只减速、不清零），满后获得短暂免抓
    breakout = {
        enabled = false,          -- 默认关闭（反守门已足够；需要时改为 true）
        fillSec = 25.0,           -- 正常情况下填满所需秒数
        slowMult = 0.4,           -- 灭杀员在核心半径内时读条速度倍率
        immuneSec = 10.0,         -- 突围成功后区域内浣熊免抓秒数
    },

    -- 同步间隔（毫秒）：16ms ≈ 60Hz 丝滑同步；仅在处于附身控制状态时才调度游戏线程，平时零开销
    syncIntervalMs = 16,

    -- 控制时的保底默认移动速度（当 dynamicSpeed.enabled = false 或读不到原版 ChaseSpeed_ 时使用）
    controlSpeed = 480.0,

    -- 动态移速平衡曲线：跟随每张图/人数的原版 ChaseSpeed_ 与 CarryToCageSpeed（主机/客机双端公式一致，防拉扯）
    dynamicSpeed = {
        enabled = true,
        chaseMult = 0.90,            -- 常态追击倍率（人类走位强于 AI，乘 0.90 保持拉扯感）
        minSpeed = 460.0,            -- 常态最低移速（1v1 住宅不僵硬）
        maxSpeed = 760.0,            -- 常态最高移速（1v3 办公室/秘密基地/后室追得上）
        carryMult = 0.78,            -- 扛人时的相对移速倍率（与原版 CarryToCageSpeed 折中，给队友砸晕救人窗口）
        carryMin = 320.0,            -- 扛人最低移速
        carryMax = 520.0,            -- 扛人最高移速
        lastRaccoonCarryMult = 1.35, -- 场上已无其他自由浣熊时扛人冲笼提速倍率
        bossPhase2Mult = 1.25,       -- Boss 二阶段（BossPhase2Active）追击提速
    },

    -- 同步模式：固定使用 "attach"（UE 原生父子绑定，最丝滑零卡顿）
    syncMode = "attach",

    -- 胶囊体碰撞体积与高度差补偿（开启后将隐藏驱动者的碰撞体放大到与灭杀员一致，无法钻小洞）
    matchExtermCapsule = true,
    useCapsuleZOffset = true,
    defaultZOffset = 45.0,

    -- 第三人称视角抬高、原生臂长与防穿墙碰撞球半径（通过 BP_Raccoon.CameraDistance 原生驱动 SpringArm.TargetArmLength，零抖动且保留室内防穿墙碰撞）
    cameraOffsetZ = 155.0,
    cameraProbeSize = 20.0,
    cameraArmLength = 400.0,

    -- 角色类名称（extraExterminatorClasses 兼容 Map_Hideout_1B 双 Boss 灭杀员 Joe）
    raccoonClass = "BP_Raccoon_C",
    exterminatorClass = "BP_Exterminator_C",
    extraExterminatorClasses = { "BP_Exterminator_Joe_C" },

    -- 技能参数（1v3 竞技平衡预设）
    skills = {
        attackRange         = 310.0,  -- 抓捕/攻击有效水平距离（厘米，兼容联机延迟）
        attackConeDeg       = 80.0,   -- 抓捕/攻击前方扇形半角（±80°，贴脸 <=150cm 360° 必锁）
        kickRange           = 260.0,  -- 踢击有效距离（厘米）
        kickConeDeg         = 75.0,   -- 踢击前方扇形半角（±75°，贴脸 <=120cm 必中）
        throwRange          = 1050.0, -- 扔道具前方辅助锁敌距离（厘米）
        throwConeDeg        = 38.0,   -- 扔道具前方辅助锁敌半角（±38°；范围外按朝向直线投掷）
        attackType          = 0,      -- AttackType 枚举值（0/1/2 可按需调）
        cooldownTicks       = 20,     -- 全局防连发间隔（约 0.32 秒）
        attackCooldownTicks = 85,     -- I 抓捕/攻击独立冷却（约 1.36 秒）
        kickCooldownTicks   = 110,    -- H 二连踢完成后的冷却（约 1.76 秒）
        kickComboMax        = 2,      -- H 连续踢击次数（二连踢）
        kickComboGapTicks   = 22,     -- H 连踢两脚之间的最短间隔（约 0.35 秒）
        kickComboWindowTicks = 125,   -- H 第一脚后可接第二脚的窗口（约 2.0 秒，超时重置）
        pickUpCooldownTicks = 40,     -- Q 捡起/入笼独立冷却（约 0.64 秒）
        throwCooldownTicks  = 60,     -- Y 投掷独立冷却（约 0.96 秒）
        rageCooldownTicks   = 750,    -- G 暴怒/挣脱独立冷却（约 12.0 秒）
        teammateTriggers    = false,  -- 房主与客机安装同一份插件，各自直接按 I/H/Q/Y/T/G 释放技能，关闭蹲下/动作误触
    },

    -- 键位绑定（主键盘字母键，不受 NumLock 影响，与 DGLocalControls 完全错开）
    keys = {
        cyclePlayer = "O", -- O：切换目标玩家（房主 / 队友）
        toggle      = "P", -- P：一键附身 / 退出灭杀员
        cycleExterm = "L", -- L：切换要接管的灭杀员
        dumpInfo    = "K", -- K：扫描灭杀员函数与组件写入 UE4SS.log
        stopAll     = "U", -- U：紧急全部恢复原状
        attack      = "I", -- I / 鼠标左键：抓捕 / 攻击最近浣熊（无人时空挥）
        attackMouse = "LEFT_MOUSE_BUTTON", -- 鼠标左键：同 I，灭杀员抓捕 / 攻击
        kick        = "H", -- H：踢障碍 / 踢击动画
        pickUp      = "Q",   -- Q：捡起附近地图上的物品
        throwItem   = "Y", -- Y：扔出手里已拿的物品（不再刷足球）
        flashlight  = "T", -- T：开关灭杀员手电筒
        rage        = "G", -- G：暴怒吼叫 / 警觉特效
        emoteMenu   = "X", -- X：打开灭杀员嘲讽/互动动作菜单（再按 1-8 播放）
        modeMenu    = "ZERO", -- 0（大键盘0）：房主随时（含大厅与任务图）打开 1/2/3 玩法选择菜单
        helpHint    = "F1", -- F1：随时显示/隐藏灭杀员键位速查卡
        previewNextCam = "SPACE_BAR", -- 仅在灭杀员等待预览期间切机位
    },
}

return config
