-- DGExterminatorPlay :: config.lua
-- 独立插件配置：房主一键将任意玩家（自己或队友）接管为灭杀员（BP_Exterminator_C）。
local config = {
    -- ======================================================================
    -- 第一部分：房主 / 玩家常用玩法配置（可按开黑习惯自由调整）
    -- ======================================================================

    version = "1.3.6",

    protocolVersion = 112, -- 联机握手使用的 FRotator.Roll 协议号（1..359）。

    -- 进入任务关卡时弹出玩法选择（1 随机、2 指定、3 原版合作）。
    promptModeOnMissionStart = true,

    -- 灭杀员到达后按所选玩法接管。关闭进图菜单时直接随机抽选。
    autoRandomOnArrival = true,

    -- 大厅或结算打开任务面板时显示玩法选择条，房主也可在大厅按 0 呼出。
    lobbyModeSelection = true,

    -- 房主可在大厅玩法菜单按 4/5 免存档直通单 Boss / 双 Boss 关。
    lobbyBossShortcut = true,

    -- 关闭任务面板后保留未完成的玩法选择，直到房主按 1/2/3 或钻洞发车。
    keepLobbyModePromptAfterMapSelect = true,

    -- 发车、重试和换图时沿用已选玩法。随机模式每局重新抽选。
    rememberRoundMode = true,

    -- 显示开局键位速查与局内提示，F1 可切换键位表。
    contextualHints = true,

    nativeEmoteWheel = true, -- 灭杀员按原生 V 打开表情轮盘，适配全部 8 个灭杀员动作并隐藏浣熊表情；仍保留 X+1~8 兼容入口
    nativeEmoteWheelLeftClick = true, -- V 轮盘打开时由 Mod 接管左键确认或死区取消

    -- 未启用对抗支持的 Boss 图进图时回退原版合作。
    fallbackVanillaOnBossMaps = true,
    -- Boss 图的非对称对抗配置
    bossMaps = {
        enabled = true,
        hideout02 = true,
        hideout1B = true,               -- 设为 false 时由 BossGuard 回退原版合作
        hideout1BRelayToJoe = true,     -- John 战败后自动接管存活的副 Boss Joe
        hideout1BSequentialRelay = true, -- 仅 John 倒下时放出 Joe，设为 false 沿用原版 66% 血量同场
        hideout1BRelayDelaySec = 0.65,  -- Joe 激活后等待原生柜门动画的接管延迟（秒）
        hideout1BJohnHpByRaccoons = { [1] = 50, [2] = 75, [3] = 100 }, -- John 按敌方浣熊人数缩放血量
        hideout1BJoeHpByRaccoons = { [1] = 45, [2] = 70, [3] = 90 }, -- Joe 按敌方浣熊人数缩放血量
        arrivalWaitSec = 1.0,
        bossHpByRaccoons = {            -- 非正数或 nil 沿用原版血量
            [1] = 60,
            [2] = 90,
            [3] = 120,
        },
        freezeOnDefeat = true,
        preventBossSelfDynamite = true,
    },

    arrivalWaitSec = 3.0,    -- 检测到灭杀员后等待几秒（等所有客机人物就绪且下车）

    arrivalMaxWaitSec = 7.0, -- 最长等待秒数上限
    filterArrivalPCsByWorld = true,

    -- 1v1 中敌方浣熊的笼中自救次数，房主和客机均适用。设为 0 时一次入笼即判负。
    soloSelfRescueLives = 1,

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

    -- 多人局平衡曲线（T09）。1v1 或总开关关闭时沿用原倍率。
    multiBalance = {
        enabled = true,
        scaleDynamicSpeed = true,      -- 调整追击与扛人移速
        scaleCooldowns = true,         -- 调整抓捕、踢击、暴怒和布夹冷却
        scaleTrapCap = true,           -- 1v3 允许多布设 1 枚捕鼠夹
        scaleAntiCamp = true,          -- 调整反守门阈值和突围读条速率
        endgamePressureRelief = true,  -- 至多 1 名自由浣熊且未扛人时，向 1v1 收敛
        endgameBlendToSolo = 0.75,     -- 收敛 75%，保留 25% 的倍率差
        tiers = {
            [1] = {
                chaseMult = 1.00,
                carryMult = 1.00,
                attackCdMult = 1.00,
                kickCdMult = 1.00,
                rageCdMult = 1.00,
                trapCdMult = 1.00,
                maxActiveTrapsDelta = 0,
                antiCampTimeMult = 1.00,
                breakoutFillMult = 1.00,
            },
            [2] = {
                chaseMult = 1.05,
                carryMult = 1.06,
                attackCdMult = 0.94,
                kickCdMult = 0.92,
                rageCdMult = 0.85,
                trapCdMult = 0.88,
                maxActiveTrapsDelta = 0,
                antiCampTimeMult = 1.15,
                breakoutFillMult = 1.08,
            },
            [3] = {
                chaseMult = 1.10,
                carryMult = 1.12,
                attackCdMult = 0.88,
                kickCdMult = 0.85,
                rageCdMult = 0.75,
                trapCdMult = 0.78,
                maxActiveTrapsDelta = 1,
                antiCampTimeMult = 1.30,
                breakoutFillMult = 1.20,
            },
        },
    },

    -- 技能参数（1v3 竞技平衡预设）
    skills = {
        ballisticThrow      = true,   -- 使用右手重力抛物线投掷，取消固定抬头、强制上抛和 AI 过顶散射
        throwSpeed          = 3200.0, -- 锁敌与自由投掷的弹道基准速度（厘米/秒）
        throwGravity        = 3920.0, -- 游戏物理实测重力加速度（cm/s²，用于精确弹道解算）
        throwIgnoreSelfCollision = true, -- 脱手道具忽略灭杀员与驱动者的移动碰撞
        attackRange         = 310.0,  -- 抓捕/攻击有效水平距离（厘米，兼容联机延迟）
        attackConeDeg       = 80.0,   -- 抓捕/攻击前方扇形半角（±80°，贴脸 <=150cm 360° 必锁）
        kickRange           = 260.0,  -- 踢击有效距离（厘米）
        kickConeDeg         = 75.0,   -- 踢击前方扇形半角（±75°，贴脸 <=120cm 必中）
        useReplicatedKickLaunch = true, -- 踢击/暴怒甩飞使用原生可靠 RPC OC_LaunchCharacter_Int，确保客机浣熊在联机中真正被踢飞并脱离爬墙
        kickStunSec = 0.0, -- 可选：踢中浣熊时的额外短暂击晕秒数，默认 0.0 仅击飞不改平衡，由玩家确认后再调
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

    -- 扛着浣熊靠近铁笼时调用 CaptureRaccoon 和 ClearCarriedRaccoon_Int，立即入笼。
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

    -- 第三人称相机抬升高度、碰撞球半径与臂长（厘米）。通过 CameraDistance 驱动原生弹簧臂。
    cameraOffsetZ = 155.0,

    cameraProbeSize = 20.0,

    cameraArmLength = 400.0,

    -- 成为灭杀员后，在本机屏蔽其余浣熊的位置、名字、透视描边、求救/标记点 UI
    hideOtherRaccoonsUI = true,

    -- 灭杀员本机屏蔽原版“你是仅存的，快去救朋友”提示（UI_LastPlayerLeft_C）。
    suppressLastRaccoonAlertForExterm = true,

    -- 灭杀员视角：左上角任务只显示“已完成/未完成”，隐藏进度数字与进度条
    hideTaskProgress = true,

    -- 三级警报：监控、核心机关及撬笼用红标和箭头，动物与噪音用橙弧和模糊标，近距纸箱动静用白弧。
    -- 戴耳机（NOSOUND）时屏蔽听觉线索。
    alerts = {
        enabled = true,
        standaloneDirectionalArcs = true, -- 独立方向弧绕过隐藏浣熊每帧 DeAggro 清除，保留青/红/橙/白提示。
        rewritePingLabels = true,   -- 使用灭杀员专属的 3D 警报标点文案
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

    -- 常规图特色机制适配开关（T08）
    mapFeatures = {
        enabled = true,
        oneWayDoubleDoorKick = true,         -- H 踹开 BP_OneWayDoor_C（House_01）与 BP_OneWayDoor_DoubleDoor_C（Hideout_01）
        preventDriverTrapFalseAlarms = true, -- 阻止监控摄像头/红外传感器/警犬误检隐藏 driverPawn 产生假警报
        coopDoorAndFireAlarmAlerts = true,   -- 补齐 Farm_01 谷仓大门、Office_02 安保大门与 School_02 火警警报联动
        clearSecurityCamSelfTrackSec = 0.15, -- 监控摄像头清零对隐藏 driverPawn 锁定的周期（秒）
    },

    -- 延迟到达地图选定对抗玩法后，提前隔离灭杀员。等待期可按空格切换预览镜头，下车后正式接管。
    preMatchWait = {
        cinematicFlythrough = true,    -- 启用各地图预设的电影运镜路线
        autoCycleShots = true,         -- 等待期自动连播各运镜镜头（空格仍可随时切下一镜）
        tacticalViews = true,          -- 1 巡礼/暂停、2 铁笼、3 地洞、4 落客点
        showArrivalRhythm = true,      -- 显示警报进度、倒计时和距落客点提示
        autoCutToVanOnMove = true,      -- 货车实际驶入时自动切换入场追焦
        shotDurationSec = 7.0,         -- 单个运镜镜头默认播放时长（秒）
        enabled = true,
        clearBurrowPrompt = true,      -- 等待及接管时清理地洞/交互提示
        skipUndergroundVanStart = true, -- 预览跳过地下待命的货车
        orbitSpeedDeg = 16.0,  -- 预览环绕角速度（度/秒）
        minReadyWaitSec = 1.8, -- 进图后等待客机 Pawn 齐备的最短缓冲秒数
        maxReadyWaitSec = 4.5, -- 等待客机 Pawn 齐备的上限秒数
        hudRefreshSec = 4.2,   -- 等待期顶部提示刷新间隔
    },

    -- M5 对局数据遥测：每局结束自动记录一行 CSV，并在结算时向房主展示简明战报
    telemetry = {
        enabled = true,
        writeCsv = true,          -- 追加写入 CSV（默认在 Mod 根目录 dgex_match_telemetry.csv，可用环境变量 DGEX_TELEMETRY_CSV 覆盖）
        showPostMatchHud = true,  -- 结算时向房主屏幕输出简明战报
        hudDurationSec = 7.0,     -- 战后摘要 HUD 显示秒数
        csvFileName = "dgex_match_telemetry.csv",
    },

    -- 灭杀员战术感官：原生语音与头顶粒子、手电光锥与潜行听觉、奔跑与声源余波
    huntFeel = {
        enabled = true,
        stealthQuietFootsteps = true,  -- 关灯启用忍者袜并归零脚步震动，接管期间静音隐藏浣熊的脚步动画通知。
        voiceAndReactions = true,       -- 抓起、入笼、暴怒、光锥发现、沙沙声的原生多播语音与 !/? 粒子
        flashlightTactics = true,       -- 开灯侦测光锥内目标，关灯静默自动语音并增强听觉
        scentTrailPulse = true,         -- 冲刺与二级声源留下短暂余波，接近时闪青色方向弧
        spotCheckIntervalSec = 0.32,    -- 感官巡检周期（秒）
        spotMaxDist = 1500.0,           -- 开灯侦测最大水平距离（厘米）
        spotConeHalfDeg = 24.0,         -- 光锥半角（度）
        spotCooldownSec = 12.0,         -- 光锥发现冷却（秒）
        grabVoiceCooldownSec = 3.0,     -- 抓起成功语音冷却（秒）
        jailVoiceCooldownSec = 3.0,     -- 入笼完成语音冷却（秒）
        rageVoiceCooldownSec = 6.0,     -- 暴怒挣脱语音冷却（秒）
        rustleVoiceCooldownSec = 8.0,   -- 沙沙声可疑语音与 ? 粒子冷却（秒）
        stealthRustleMaxDist = 1450.0,  -- 关灯沙沙声感知半径（厘米，开灯默认 1050）
        stealthSoundBlurRadius = 160.0, -- 关灯二级声源模糊半径（厘米，开灯默认 240）
        sprintSpeedThreshold = 420.0,   -- 逃窜余波采样的最低水平速度（cm/s）
        trailTtlSec = 8.0,              -- 逃窜和声源余波保留时间（秒）
        trailMinDist = 450.0,          -- 青色余波微弧的最小水平距离（厘米）
        trailMaxDist = 1400.0,         -- 青色余波微弧的最大水平距离（厘米）
        trailCooldownSec = 6.0,        -- 青色余波微弧冷却（秒）
    },

    -- 灭杀员局内主动战术技能：按 C 现场布设原生捕鼠夹（主客对等，带禁区/间距/上限护栏）
    tactical = {
        enabled = true,
        placeMousetrap = true,          -- 允许按 C 现场布设原生捕鼠夹
        maxActiveTraps = 3,             -- 场上同时存活的玩家主动布设捕鼠夹上限
        cooldownSec = 18.0,             -- 布设捕鼠夹冷却（秒）
        placeDistanceCm = 115.0,        -- 灭杀员正前方的水平布设距离（厘米）
        noTrapNearCageBurrowCm = 400.0, -- 同层铁笼和地洞的禁布半径（厘米）
        minTrapSpacingCm = 160.0,       -- 与已有未触发捕鼠夹的最小间距（厘米）
        sameFloorMaxDzCm = 220.0,       -- 同层高度差阈值（厘米）
        playMontage = true,             -- 同步播放原生蹲下布夹动画
        playVfx = true,                 -- 布夹点播放原生烟尘粒子
        playVoice = true,               -- 尝试播放原生语音，关灯潜行时静默
        replaceOldestAtCap = true,      -- 满额时静默回收最早一枚（false 则拒绝并提示）
        cleanupOnDetach = false,        -- 退出接管或掉线时清理主动布设的夹子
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
        placeTrap   = "C", -- C：灭杀员现场布设捕鼠夹
        emoteMenu   = "X", -- X：打开灭杀员嘲讽/互动动作菜单（再按 1-8 播放）
        modeMenu    = "ZERO", -- 0（大键盘0）：房主随时（含大厅与任务图）打开 1/2/3 玩法选择菜单
        helpHint    = "F1", -- F1：随时显示/隐藏灭杀员键位速查卡
        previewNextCam = "SPACE_BAR", -- 仅在灭杀员等待预览期间切机位
    },

    -- ======================================================================
    -- 第二部分：内部稳定性与同步保护开关（一般无需改动，仅用于排障回退）
    -- ======================================================================

    compatCheck = {
        enabled = true,
        autoDegradeOnCritical = true, -- 关键蓝图接口缺失时自动降级为原版合作并告警。
        notifyOnPass = false,         -- 校验通过时仅记录日志。
    },

    -- 灭杀员掉线后交还原生 AI，按在线浣熊数重平衡任务人数与合作门。
    -- 敌方浣熊掉线后重平衡并复核胜负，无对手时退出对抗。
    -- 备战时准灭杀员掉线，至少两人在线则重抽，否则回退原版合作。
    disconnectFallback = {
        enabled = true,
        pollIntervalTicks = 30, -- 约 0.48s，HandlePlayerLeftMidMission 可提前触发巡检
    },

    -- 客机输入预测、攻击距离补偿与版本握手。各项可单独关闭，enabled 控制整组。
    netComp = {
        enabled = true,
        sendAim = true,                -- 客机技能包携带本地镜头朝向，房主用它选攻击目标/决定投掷方向（与房主本机手感一致）
        predictAttackMontage = true,   -- 客机按攻击键瞬间本地先播挥击动画，不再等一个网络往返
        predictKickMontage = true,     -- 客机按 H 瞬间本地先播踢击动画
        predictThrowMontage = true,    -- 客机持物按 Y 时本地先播投掷动画，并对齐房主重播的进度
        fixKickComboAnim = true,       -- 立即停止上一脚，原版 DoOnce 抑制第二脚时补播同步踢击
        compensateActionRange = true,  -- 踢击、踹门使用镜头朝向，交互与贴脸攻击兜底使用距离补偿
        grabWakeGrace = true,          -- 倒地抓捕兜底允许贴脸目标刚起身，有距离补偿时提前到 170ms
        kickGlobalJitterSlack = true,  -- 房主踢击全局冷却允许已有的远程抖动容差
        predictMaxSec = 1.2,           -- 本地预测动画的最长对齐窗口（秒）
        predictResyncSlackSec = 0.12,  -- 房主广播的同一动画被从头重播、且落后超过该值时，跳回预测进度
        rangePerPingMs = 0.25,         -- 远程灭杀员攻击判定距离补偿：每 1ms 延迟 +0.25cm（120ms -> +30cm）
        maxExtraRange = 60.0,          -- 距离补偿上限（厘米）
        warnVersionMismatch = true,    -- 客机 clientReady 握手时比对版本，不一致在房主屏幕提示
        decoupleProtocolVersion = true, -- 关闭时从显示版本推导协议号。
    },

    -- 随机抽选仅播种一次，避免同秒或固定 tick 重复播种造成偏倚。
    uniformRandomSelection = true,

    -- 保护 MaxLobbyPlayers。1v3 接管后关闭 FourPlayerOverridesActive 并重推铁笼参数。
    -- 胜负按独立 PlayerState 计数，客机合作门优先采用 GameState.PlayerArray 人数。
    fixMultiPlayerScaling = true,

    -- 有玩家控制灭杀员时，自动将多人合作任务/机关所需人数从 N 降为 N - 1
    scaleCoopTasks = true,

    -- 1vN 任务开始前，以原生 ForcePlayersN 按实际浣熊数重载任务表，关闭多余的四人覆盖。
    autoForceMissionPlayerCount = true,

    -- 逃脱提示条中折叠隐藏灭杀员玩家的 "?" 头像框
    pruneEscapeHUD = true,

    -- 接管时将隐藏 driverPawn 胶囊设为 ECC_Vehicle，避开原生近战扫描并沿用挥门忽略通道。
    -- 退出接管后恢复原碰撞对象类型。
    preventWeaponSelfHitDriver = true,

    -- 无缝换图和重试时读取活跃 World.GameState，避免命中旧关卡实例导致客机冻结。
    useWorldGameStateForTravel = true,

    -- 接管时唤醒休眠灭杀员，清除打呼和 Zzz 粒子，恢复站姿与手电。
    wakeSleepingExtermOnTakeover = true,

    -- 按原版规则踹门，仅突破原版允许的门或从可解锁侧开门。
    respectOneWayDoorBreach = true,

    -- 客机采用 ItemHeldRightHand 的复制结果。同步拾取并排除附着、隐藏、合作及禁捡物品。
    -- 清理卡住的 Throwing 和自由投掷后的手持残留，向远程操作者提示拾取失败。
    fixHeldItemDesync = true,

    -- 同步拾取成功后补播原生弯腰拾物蒙太奇。
    pickupPlayAnimation = true,

    -- 同步手电模型与聚光灯，动作蒙太奇结束后保持原先的开关状态。
    syncFlashlightVisual = true,

    -- 手动击倒及空挥期间屏蔽动画伤害扫描，避免近距重复击飞。
    preventAttackDoubleHit = true,

    -- 原版提前结算胜负时补齐日志与 HUD 通知。
    logNativeMatchEnd = true,

    -- 读取原生 Arrived 识别无下车动画的就位情况。关闭时沿用位移与步行判定。
    detectNativeExtermArrived = true,

    -- 客机接管时用原生 Warp 和 SmoothSync:Teleport() 同步至灭杀员下车点或沙发位。
    syncRemoteSpawnToExterm = true,
    reliableClientCapLift = true, -- 客机等待胶囊体握手时锁速，房主收到 clientReady 后补发可靠上抬 Warp

    lockCameraCenter = true, -- 接管时关闭弹簧臂延迟并守卫偏移和朝向，防止误按 U 后解除客机左键屏蔽

    -- 接管挂载期间暂停灭杀员的 SmoothSync 插值，避免卡顿与动画闪烁。退出、入笼交接或掉线时恢复。
    disableExtermSmoothSyncOnAttach = true,

    -- 接管期间阻止扑脸、眩晕或暴怒恢复时原生 AI 抢回转向和移动。入笼交接或掉线时放行。
    guardExtermAIWakeup = true,

    -- 附身控制期间调度游戏线程同步的间隔（毫秒）。
    syncIntervalMs = 16,

    -- 使用原生父子挂载模式。
    syncMode = "attach",

    -- 接管时将隐藏驱动者的胶囊匹配到灭杀员尺寸，使其无法钻小洞。
    matchExtermCapsule = true,

    -- 按胶囊高度差补偿挂载高度。
    useCapsuleZOffset = true,

    defaultZOffset = 45.0,

    -- 角色蓝图类名，额外灭杀员类用于识别 Map_Hideout_1B 的 Joe。
    raccoonClass = "BP_Raccoon_C",

    exterminatorClass = "BP_Exterminator_C",

    extraExterminatorClasses = { "BP_Exterminator_Joe_C" },
}

return config
