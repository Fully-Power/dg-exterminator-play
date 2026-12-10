-- DGExterminatorPlay :: previewpresets.lua
-- 世界坐标使用厘米，机位局部偏移以关卡原生结算镜头为基准。
local M = {}

function M.extractMapKey(worldFullName)
    if type(worldFullName) ~= "string" then return nil end
    local shortName = worldFullName:lower():match("([%w_]+)%s*$")
    if not shortName then return nil end
    shortName = shortName:gsub("^uedpie_%d+_", "")
    return shortName:match("^map_[%w_]+$")
end

function M.getPreset(worldFullName)
    return M.MAPS[M.extractMapKey(worldFullName)]
end

M.MAPS = {
    map_house_01 = {
        indoor = false,
        vanTrack = { mode = "spline", back = 580, side = 320, height = 260 },
        shots = {
            {
                id = "endcam_glide", label = "住宅主景 · 夜景推镜", mode = "endcam_glide", duration = 7.0,
                offsetFrom = { right = -180, forward = -40, up = 20 }, offsetTo = { right = 180, forward = 180, up = 0 },
                yawDelta = { -5, 5 }, pitchDelta = { 0, -1 },
            },
            {
                id = "rail_1", label = "庄园全貌 · 高空环掠", mode = "rail", duration = 7.5,
                from = { X = 5200, Y = -5200, Z = 1450 }, to = { X = 4900, Y = -1000, Z = 1380 },
                lookFrom = { X = 1900, Y = -2800, Z = 300 }, lookTo = { X = 1900, Y = -2600, Z = 320 },
            },
            {
                id = "rail_2", label = "后院全景 · 俯瞰横移", mode = "rail", duration = 7.5,
                from = { X = -1200, Y = -5000, Z = 1320 }, to = { X = -1100, Y = -800, Z = 1360 },
                lookFrom = { X = 2100, Y = -2900, Z = 300 }, lookTo = { X = 2100, Y = -2500, Z = 320 },
            },
            {
                id = "van_approach", label = "正门车道 · 入场路线", mode = "van_approach", duration = 6.5,
                distStartFromEnd = 1500, distEndFromEnd = 350,
                heightFrom = 320, heightTo = 220, sideOffset = -180, lookAhead = 260,
            },
        },
    },
    map_house_01b = {
        indoor = false,
        shots = {
            {
                id = "endcam_glide", label = "圣诞雪屋 · 夜景推镜", mode = "endcam_glide", duration = 7.0,
                offsetFrom = { right = -180, forward = -40, up = 20 }, offsetTo = { right = 180, forward = 180, up = 0 },
                yawDelta = { -5, 5 }, pitchDelta = { 0, -1 },
            },
            {
                id = "rail_1", label = "雪景庄园 · 高空掠影", mode = "rail", duration = 7.5,
                from = { X = 5300, Y = -4800, Z = 1450 }, to = { X = 5100, Y = -600, Z = 1400 },
                lookFrom = { X = 2200, Y = -2200, Z = 320 }, lookTo = { X = 2200, Y = -1800, Z = 320 },
            },
            {
                id = "rail_2", label = "庭院侧翼 · 雪夜俯拍", mode = "rail", duration = 7.5,
                from = { X = -900, Y = -4200, Z = 1280 }, to = { X = -200, Y = 400, Z = 1320 },
                lookFrom = { X = 2200, Y = -2200, Z = 300 }, lookTo = { X = 2300, Y = -1600, Z = 300 },
            },
            {
                id = "van_approach", label = "正门雪道 · 入场路线", mode = "van_approach", duration = 6.5,
                distStartFromEnd = 1500, distEndFromEnd = 350,
                heightFrom = 280, heightTo = 190, sideOffset = 220, lookAhead = 260,
            },
        },
    },
    map_house_02 = {
        indoor = false,
        shots = {
            {
                id = "endcam_glide", label = "豪宅主景 · 公路推镜", mode = "endcam_glide", duration = 7.0,
                offsetFrom = { right = -220, forward = -60, up = 20 }, offsetTo = { right = 220, forward = 200, up = 0 },
                yawDelta = { -6, 6 }, pitchDelta = { 0, -2 },
            },
            {
                id = "rail_1", label = "豪宅全貌 · 东侧航拍", mode = "rail", duration = 7.5,
                from = { X = 6400, Y = -4800, Z = 1750 }, to = { X = 6200, Y = 1400, Z = 1650 },
                lookFrom = { X = 1500, Y = -1900, Z = 240 }, lookTo = { X = 1500, Y = -1400, Z = 260 },
            },
            {
                id = "rail_2", label = "庭院北翼 · 高空横移", mode = "rail", duration = 7.5,
                from = { X = 5400, Y = 2600, Z = 1480 }, to = { X = 800, Y = 2900, Z = 1420 },
                lookFrom = { X = 2200, Y = -1200, Z = 260 }, lookTo = { X = 1200, Y = -1600, Z = 260 },
            },
            {
                id = "van_approach", label = "正门车道 · 入场路线", mode = "van_approach", duration = 6.5,
                distStartFromEnd = 1600, distEndFromEnd = 380,
                heightFrom = 290, heightTo = 190, sideOffset = 220, lookAhead = 260,
            },
        },
    },
    map_farm_01 = {
        indoor = false,
        shots = {
            {
                id = "endcam_glide", label = "农场主景 · 星空谷仓", mode = "endcam_glide", duration = 7.0,
                offsetFrom = { right = -220, forward = -40, up = 30 }, offsetTo = { right = 220, forward = 220, up = 10 },
                yawDelta = { -6, 6 }, pitchDelta = { -1, -3 },
            },
            {
                id = "rail_1", label = "农场全貌 · 高空俯瞰", mode = "rail", duration = 7.5,
                from = { X = 6000, Y = -3800, Z = 1600 }, to = { X = 5800, Y = 2600, Z = 1550 },
                lookFrom = { X = 1600, Y = -1000, Z = 220 }, lookTo = { X = 1600, Y = 400, Z = 220 },
            },
            {
                id = "rail_2", label = "谷仓院落 · 侧翼航拍", mode = "rail", duration = 7.5,
                from = { X = 1200, Y = 4800, Z = 1400 }, to = { X = -1800, Y = 2400, Z = 1320 },
                lookFrom = { X = 2200, Y = 800, Z = 240 }, lookTo = { X = 1400, Y = 200, Z = 240 },
            },
            {
                id = "van_approach", label = "农场土路 · 货车路线", mode = "van_approach", duration = 6.5,
                distStartFromEnd = 1600, distEndFromEnd = 350,
                heightFrom = 290, heightTo = 190, sideOffset = 240, lookAhead = 260,
            },
        },
    },
    map_farm_02 = {
        indoor = false,
        shots = {
            {
                id = "endcam_glide", label = "农庄主景 · 林荫推镜", mode = "endcam_glide", duration = 7.0,
                offsetFrom = { right = -160, forward = -40, up = 20 }, offsetTo = { right = 160, forward = 200, up = 10 },
                yawDelta = { -5, 5 }, pitchDelta = { -1, -2 },
            },
            {
                id = "rail_1", label = "农庄全貌 · 东侧航拍", mode = "rail", duration = 7.5,
                from = { X = 5800, Y = -3400, Z = 1550 }, to = { X = 5600, Y = 2600, Z = 1550 },
                lookFrom = { X = 2000, Y = -500, Z = 220 }, lookTo = { X = 2000, Y = 300, Z = 220 },
            },
            {
                id = "rail_2", label = "农舍院落 · 西侧俯拍", mode = "rail", duration = 7.5,
                from = { X = -2000, Y = -3600, Z = 1450 }, to = { X = -1600, Y = 2600, Z = 1500 },
                lookFrom = { X = 2200, Y = -500, Z = 220 }, lookTo = { X = 2200, Y = 400, Z = 220 },
            },
            {
                id = "van_approach", label = "进场小道 · 货车路线", mode = "van_approach", duration = 6.5,
                distStartFromEnd = 1500, distEndFromEnd = 350,
                heightFrom = 280, heightTo = 190, sideOffset = 220, lookAhead = 260,
            },
        },
    },
    map_farm_02b = {
        indoor = false,
        shots = {
            {
                id = "endcam_glide", label = "暮色农场 · 庭院推镜", mode = "endcam_glide", duration = 7.0,
                offsetFrom = { right = -180, forward = -40, up = 20 }, offsetTo = { right = 180, forward = 200, up = 0 },
                yawDelta = { -6, 6 }, pitchDelta = { 0, -2 },
            },
            {
                id = "rail_1", label = "农场全貌 · 东北航拍", mode = "rail", duration = 7.5,
                from = { X = 4200, Y = 4000, Z = 1480 }, to = { X = 4800, Y = -3200, Z = 1750 },
                lookFrom = { X = 2000, Y = 600, Z = 240 }, lookTo = { X = 1800, Y = -600, Z = 240 },
            },
            {
                id = "rail_2", label = "农场西翼 · 高空横移", mode = "rail", duration = 7.5,
                from = { X = -2000, Y = -3800, Z = 1500 }, to = { X = -1800, Y = 3200, Z = 1550 },
                lookFrom = { X = 2200, Y = -200, Z = 240 }, lookTo = { X = 2200, Y = 600, Z = 240 },
            },
            {
                id = "van_approach", label = "入口通道 · 货车路线", mode = "van_approach", duration = 6.5,
                distStartFromEnd = 1500, distEndFromEnd = 350,
                heightFrom = 280, heightTo = 190, sideOffset = 220, lookAhead = 260,
            },
        },
    },
    map_school_02 = {
        indoor = false,
        vanTrack = { mode = "spline", back = 480, side = -180, height = 300 },
        shots = {
            {
                id = "endcam_glide", label = "雪地校园 · 走廊主景", mode = "endcam_glide", duration = 7.0,
                offsetFrom = { right = -140, forward = -40, up = 20 }, offsetTo = { right = 140, forward = 240, up = 0 },
                yawDelta = { -5, 5 }, pitchDelta = { 0, -2 },
            },
            {
                id = "rail_1", label = "校园北翼 · 雪景航拍", mode = "rail", duration = 7.5,
                from = { X = 9600, Y = 3000, Z = 1450 }, to = { X = 1800, Y = 3200, Z = 1450 },
                lookFrom = { X = 5600, Y = 400, Z = 360 }, lookTo = { X = 3600, Y = 400, Z = 360 },
            },
            {
                id = "rail_2", label = "校园东口 · 广场俯瞰", mode = "rail", duration = 7.5,
                from = { X = 10400, Y = 3200, Z = 1250 }, to = { X = 10200, Y = -1200, Z = 1300 },
                lookFrom = { X = 7200, Y = 800, Z = 340 }, lookTo = { X = 6600, Y = -200, Z = 340 },
            },
            {
                id = "van_approach", label = "校门雪道 · 货车路线", mode = "van_approach", duration = 6.5,
                distStartFromEnd = 1500, distEndFromEnd = 350,
                heightFrom = 280, heightTo = 190, sideOffset = 220, lookAhead = 260,
            },
        },
    },
    map_office_01 = {
        indoor = true,
        vanTrack = { mode = "endcam_push" },
        shots = {
            {
                id = "endcam_glide", label = "办公大厅 · 二层横移", mode = "endcam_glide", duration = 7.0,
                offsetFrom = { right = -220, forward = -40, up = 0 }, offsetTo = { right = 220, forward = 260, up = -20 },
                yawDelta = { -8, 8 }, pitchDelta = { -2, -4 },
            },
            {
                id = "rail_1", label = "办公中庭 · 低空穿行", mode = "rail", duration = 7.5,
                from = { X = 5900, Y = -4100, Z = 380 }, to = { X = 4500, Y = -5500, Z = 290 },
                lookFrom = { X = 4000, Y = -5900, Z = 200 }, lookTo = { X = 3300, Y = -6500, Z = 210 },
            },
            {
                id = "rail_2", label = "中庭回望 · 阶梯全景", mode = "rail", duration = 7.5,
                from = { X = 4100, Y = -5800, Z = 320 }, to = { X = 5400, Y = -4600, Z = 460 },
                lookFrom = { X = 6000, Y = -3900, Z = 280 }, lookTo = { X = 6300, Y = -3600, Z = 360 },
            },
            {
                id = "rail_3", label = "办公东翼 · 俯瞰全局", mode = "rail", duration = 7.5,
                from = { X = 5900, Y = -3450, Z = 540 }, to = { X = 4500, Y = -3950, Z = 520 },
                lookFrom = { X = 4200, Y = -6000, Z = 200 }, lookTo = { X = 5400, Y = -5500, Z = 220 },
            },
        },
    },
    map_office_01b = {
        indoor = true,
        vanTrack = { mode = "endcam_push" },
        shots = {
            {
                id = "endcam_glide", label = "后室大厅 · 阶梯推进", mode = "endcam_glide", duration = 7.0,
                offsetFrom = { right = -160, forward = -40, up = 0 }, offsetTo = { right = 160, forward = 280, up = 10 },
                yawDelta = { -8, 8 }, pitchDelta = { 0, 1 },
            },
            {
                id = "rail_1", label = "后室阶梯 · 穿行巡礼", mode = "rail", duration = 7.5,
                from = { X = 4000, Y = -2400, Z = 230 }, to = { X = 4650, Y = -2150, Z = 300 },
                lookFrom = { X = 5200, Y = -2150, Z = 230 }, lookTo = { X = 5350, Y = -2050, Z = 280 },
            },
            {
                id = "rail_2", label = "后室大堂 · 逆向巡视", mode = "rail", duration = 7.5,
                from = { X = 4650, Y = -2150, Z = 250 }, to = { X = 3950, Y = -2550, Z = 240 },
                lookFrom = { X = 3150, Y = -2450, Z = 210 }, lookTo = { X = 3650, Y = -2150, Z = 220 },
            },
        },
    },
    map_office_02 = {
        indoor = true,
        vanTrack = { mode = "endcam_push" },
        shots = {
            {
                id = "endcam_glide", label = "总部大厅 · 监控横移", mode = "endcam_glide", duration = 7.0,
                offsetFrom = { right = -220, forward = -40, up = 0 }, offsetTo = { right = 220, forward = 260, up = -15 },
                yawDelta = { -9, 9 }, pitchDelta = { 0, -2 },
            },
            {
                id = "rail_1", label = "激光办公区 · 低空推进", mode = "rail", duration = 7.5,
                from = { X = 6650, Y = -3250, Z = 240 }, to = { X = 6150, Y = -4550, Z = 220 },
                lookFrom = { X = 5700, Y = -5400, Z = 170 }, lookTo = { X = 5300, Y = -6000, Z = 180 },
            },
            {
                id = "rail_2", label = "办公中区 · 激光回望", mode = "rail", duration = 7.5,
                from = { X = 6100, Y = -4650, Z = 260 }, to = { X = 6550, Y = -3650, Z = 310 },
                lookFrom = { X = 6750, Y = -2900, Z = 240 }, lookTo = { X = 5600, Y = -3400, Z = 220 },
            },
        },
    },
    map_school_01 = {
        indoor = true,
        vanTrack = { mode = "spline", back = 520, side = 220, height = 280 },
        shots = {
            {
                id = "endcam_glide", label = "教学楼中庭 · 高空俯拍", mode = "endcam_glide", duration = 7.0,
                offsetFrom = { right = -240, forward = -40, up = 0 }, offsetTo = { right = 240, forward = 320, up = -30 },
                yawDelta = { -8, 8 }, pitchDelta = { -2, -4 },
            },
            {
                id = "rail_1", label = "校园大厅 · 中庭穿梭", mode = "rail", duration = 7.5,
                from = { X = 6150, Y = -1950, Z = 340 }, to = { X = 5650, Y = -2850, Z = 380 },
                lookFrom = { X = 4800, Y = -4100, Z = 260 }, lookTo = { X = 4300, Y = -4500, Z = 320 },
            },
            {
                id = "van_approach", label = "校园正门 · 货车通道", mode = "van_approach", duration = 6.5,
                distStartFromEnd = 1400, distEndFromEnd = 350,
                heightFrom = 340, heightTo = 240, sideOffset = 120, lookAhead = 260,
            },
        },
    },
    map_school_01b = {
        indoor = true,
        vanTrack = { mode = "spline", back = 520, side = 220, height = 280 },
        shots = {
            {
                id = "endcam_glide", label = "校园大厅 · 阶梯推进", mode = "endcam_glide", duration = 7.0,
                offsetFrom = { right = -140, forward = -20, up = 0 }, offsetTo = { right = 140, forward = 260, up = 10 },
                yawDelta = { -8, 8 }, pitchDelta = { 0, 2 },
            },
            {
                id = "rail_1", label = "校园中庭 · 上层俯瞰", mode = "rail", duration = 7.5,
                from = { X = 4350, Y = -1950, Z = 1350 }, to = { X = 5300, Y = -3400, Z = 1120 },
                lookFrom = { X = 5900, Y = -4400, Z = 520 }, lookTo = { X = 6500, Y = -5200, Z = 480 },
            },
            {
                id = "van_approach", label = "校园入口 · 货车通道", mode = "van_approach", duration = 6.5,
                distStartFromEnd = 1400, distEndFromEnd = 350,
                heightFrom = 340, heightTo = 240, sideOffset = 120, lookAhead = 260,
            },
        },
    },
    map_hideout_01 = {
        indoor = true,
        vanTrack = { mode = "endcam_push" },
        shots = {
            {
                id = "endcam_glide", label = "灭杀总部 · 街景横移", mode = "endcam_glide", duration = 7.0,
                offsetFrom = { right = -300, forward = -30, up = 20 }, offsetTo = { right = 300, forward = 140, up = 10 },
                yawDelta = { -7, 7 }, pitchDelta = { 0, -1 },
            },
            {
                id = "rail_1", label = "总部街区 · 沿街高扫", mode = "rail", duration = 7.5,
                from = { X = 6200, Y = 2300, Z = 700 }, to = { X = 2000, Y = 2300, Z = 680 },
                lookFrom = { X = 3600, Y = -400, Z = 280 }, lookTo = { X = 2800, Y = -600, Z = 280 },
            },
            {
                id = "rail_2", label = "总部街口 · 远景推镜", mode = "rail", duration = 7.5,
                from = { X = 2200, Y = 2100, Z = 480 }, to = { X = 4600, Y = 2200, Z = 560 },
                lookFrom = { X = 4200, Y = -200, Z = 260 }, lookTo = { X = 3600, Y = -400, Z = 260 },
            },
        },
    },
    map_hideout_1b = {
        indoor = true,
        vanTrack = { mode = "endcam_push" },
        shots = {
            {
                id = "endcam_glide", label = "灭杀总部 · 竞技场入口", mode = "endcam_glide", duration = 7.0,
                offsetFrom = { right = -160, forward = -30, up = 20 }, offsetTo = { right = 160, forward = 100, up = 10 },
                yawDelta = { -7, 7 }, pitchDelta = { 0, -1 },
            },
            {
                id = "rail_1", label = "Boss 竞技场 · 高空俯瞰", mode = "rail", duration = 7.5,
                from = { X = 715, Y = -285, Z = 540 }, to = { X = 715, Y = -2200, Z = 650 },
                lookFrom = { X = 715, Y = -2600, Z = 320 }, lookTo = { X = 715, Y = -3600, Z = 420 },
            },
        },
    },
}

return M
