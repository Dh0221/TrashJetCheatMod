-- core/items.lua: TrashJet 道具枚举、导演灾难事件、传送坐标定义
local M = {}

-- 完整 53 种 ETJItem 枚举 (严格对应 /Script/TrashJet.ETJItem)
M.ITEMS = {
    [1]  = "灭火器",
    [2]  = "锤子",
    [3]  = "胶带",
    [4]  = "拖把",
    [5]  = "冷餐盒",
    [6]  = "热餐盒",
    [7]  = "烤焦餐",
    [8]  = "咖啡",
    [9]  = "苏打水",
    [10] = "呕吐袋",
    [11] = "枕头",
    [12] = "垃圾桶",
    [13] = "垃圾瓶",
    [14] = "垃圾杯",
    [15] = "废纸",
    [16] = "包装纸",
    [17] = "苹果核",
    [18] = "披萨渣",
    [19] = "臭袜子",
    [20] = "行李箱A",
    [21] = "行李箱B",
    [22] = "行李箱C",
    [23] = "旅行提包",
    [24] = "双肩背包",
    [25] = "易碎货箱",
    [26] = "破损货箱",
    [27] = "保险箱",
    [28] = "鸡笼",
    [29] = "活鸡",
    [30] = "烟花箱",
    [31] = "烟花火箭",
    [32] = "气球箱",
    [33] = "气球",
    [34] = "油桶",
    [35] = "餐车",
    [36] = "钢琴",
    [37] = "神秘装置",
    [38] = "违禁品",
    [39] = "自行车",
    [40] = "沙滩球",
    [41] = "足球",
    [42] = "救生圈",
    [43] = "香蕉皮",
    [44] = "破泰迪熊",
    [45] = "扫帚",
    [46] = "爆破枪",
    [47] = "强力磁铁",
    [48] = "蜜蜂箱",
    [49] = "舱门补丁",
    [50] = "扫地机器人",
    [51] = "吹风机",
    [52] = "麻醉枪",
    [53] = "扩音器",
}

M.MAX_ITEM_ID = 53

-- 属于可清理垃圾的 ETJItem 集合
M.TRASH_ITEM_SET = {
    [13] = true,
    [14] = true,
    [15] = true,
    [16] = true,
    [17] = true,
    [18] = true,
    [19] = true,
    [43] = true,
    [44] = true,
}

-- 常用与整活道具快捷生成清单
M.QUICK_SPAWN_IDS = {
    1, 2, 3, 4, 6, 8, 9, 10, 11,
    46, 47, 50, 51, 52, 53,
    48, 30, 29, 36, 27, 38,
}

-- 快捷传送点 (对应 ServerCheat "tp <spot>")
M.TELEPORT_POINTS = {
    { id = "cockpit", label = "传送: 驾驶舱" },
    { id = "galley",  label = "传送: 备餐区" },
    { id = "cargo",   label = "传送: 货舱" },
    { id = "wing",    label = "传送: 机翼" },
    { id = "roof",    label = "传送: 机顶" },
    { id = "yard",    label = "传送: 停机坪" },
}

-- 导演整活事件清单 (对应 ServerCheat 事件指令)
M.DIRECTOR_EVENTS = {
    { cmd = "fire",       label = "客舱着火" },
    { cmd = "enginefire", label = "引擎起火" },
    { cmd = "wingfire",   label = "机翼起火" },
    { cmd = "breach",     label = "机身破洞" },
    { cmd = "ice",        label = "机翼结冰" },
    { cmd = "storm",      label = "暴风雨" },
    { cmd = "jolt",       label = "剧烈颠簸" },
    { cmd = "pocket",     label = "气穴下坠" },
    { cmd = "birds",      label = "撞击飞鸟" },
    { cmd = "leak",       label = "管路漏水" },
    { cmd = "lav",        label = "厕所故障" },
    { cmd = "flameout",   label = "引擎熄火" },
    { cmd = "bees",       label = "释放蜂群" },
    { cmd = "chickens",   label = "释放鸡群" },
    { cmd = "fireworks",  label = "燃放烟花" },
    { cmd = "fear",       label = "全员恐慌" },
    { cmd = "roam",       label = "全员乱跑" },
    { cmd = "arm",        label = "乘客掏枪" },
    { cmd = "pax 6",      label = "加刷乘客" },
    { cmd = "calm",       label = "恢复风平浪静" },
}

function M.GetItemName(id)
    return M.ITEMS[id] or ("未知道具#" .. tostring(id))
end

return M
