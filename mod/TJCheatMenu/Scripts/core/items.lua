-- core/items.lua: 53 种道具全分类检索、行李白名单、传送点与导演事件冲突矩阵
local M = {}

M.CATEGORIES = { "维修", "餐饮", "行李货物", "整活", "特殊", "杂物" }

-- 完整 53 种 ETJItem 枚举 (严格对应 /Script/TrashJet.ETJItem)
M.CATALOG = {
    { id = 1,  name = "灭火器",     en = "Extinguisher",   cat = "维修" },
    { id = 2,  name = "锤子",       en = "Hammer",         cat = "维修" },
    { id = 3,  name = "胶带",       en = "Tape",           cat = "维修" },
    { id = 4,  name = "拖把",       en = "Mop",            cat = "维修" },
    { id = 5,  name = "冷餐盒",     en = "MealBox",        cat = "餐饮" },
    { id = 6,  name = "热餐盒",     en = "MealHot",        cat = "餐饮" },
    { id = 7,  name = "烤焦餐",     en = "MealBurnt",      cat = "餐饮" },
    { id = 8,  name = "咖啡",       en = "Coffee",         cat = "餐饮" },
    { id = 9,  name = "苏打水",     en = "Soda",           cat = "餐饮" },
    { id = 10, name = "呕吐袋",     en = "BarfBag",        cat = "餐饮" },
    { id = 11, name = "枕头",       en = "Pillow",         cat = "餐饮" },
    { id = 12, name = "垃圾桶",     en = "TrashCan",       cat = "杂物" },
    { id = 13, name = "垃圾瓶",     en = "TrashBottle",    cat = "杂物" },
    { id = 14, name = "垃圾杯",     en = "TrashCup",       cat = "杂物" },
    { id = 15, name = "废纸",       en = "TrashPaper",     cat = "杂物" },
    { id = 16, name = "包装纸",     en = "TrashWrapper",   cat = "杂物" },
    { id = 17, name = "苹果核",     en = "TrashApple",     cat = "杂物" },
    { id = 18, name = "披萨渣",     en = "TrashPizza",     cat = "杂物" },
    { id = 19, name = "臭袜子",     en = "TrashSock",      cat = "杂物" },
    { id = 20, name = "行李箱A",    en = "SuitcaseA",      cat = "行李货物" },
    { id = 21, name = "行李箱B",    en = "SuitcaseB",      cat = "行李货物" },
    { id = 22, name = "行李箱C",    en = "SuitcaseC",      cat = "行李货物" },
    { id = 23, name = "旅行提包",   en = "Duffel",         cat = "行李货物" },
    { id = 24, name = "双肩背包",   en = "Backpack",       cat = "行李货物" },
    { id = 25, name = "易碎货箱",   en = "CrateFragile",   cat = "行李货物" },
    { id = 26, name = "破损货箱",   en = "CrateBroken",    cat = "行李货物" },
    { id = 27, name = "保险箱",     en = "Safe",           cat = "行李货物" },
    { id = 28, name = "鸡笼",       en = "CrateChickens",  cat = "行李货物" },
    { id = 29, name = "活鸡",       en = "Chicken",        cat = "整活" },
    { id = 30, name = "烟花箱",     en = "CrateFireworks", cat = "行李货物" },
    { id = 31, name = "烟花火箭",   en = "Rocket",         cat = "整活" },
    { id = 32, name = "气球箱",     en = "CrateBalloons",  cat = "行李货物" },
    { id = 33, name = "气球",       en = "Balloon",        cat = "整活" },
    { id = 34, name = "油桶",       en = "Barrel",         cat = "行李货物" },
    { id = 35, name = "餐车",       en = "Trolley",        cat = "特殊" },
    { id = 36, name = "钢琴",       en = "Piano",          cat = "特殊" },
    { id = 37, name = "神秘装置",   en = "Device",         cat = "特殊" },
    { id = 38, name = "违禁品",     en = "Contraband",     cat = "特殊" },
    { id = 39, name = "自行车",     en = "Bicycle",        cat = "整活" },
    { id = 40, name = "沙滩球",     en = "BeachBall",      cat = "整活" },
    { id = 41, name = "足球",       en = "Football",       cat = "整活" },
    { id = 42, name = "救生圈",     en = "LifeRing",       cat = "特殊" },
    { id = 43, name = "香蕉皮",     en = "TrashBanana",    cat = "杂物" },
    { id = 44, name = "破泰迪熊",   en = "TrashTeddy",     cat = "杂物" },
    { id = 45, name = "扫帚",       en = "Broom",          cat = "维修" },
    { id = 46, name = "爆破枪",     en = "Blaster",        cat = "整活" },
    { id = 47, name = "强力磁铁",   en = "Magnet",         cat = "特殊" },
    { id = 48, name = "蜜蜂箱",     en = "BeeCrate",       cat = "行李货物" },
    { id = 49, name = "舱门补丁",   en = "DoorPatch",      cat = "维修" },
    { id = 50, name = "扫地机器人", en = "RoboVac",        cat = "维修" },
    { id = 51, name = "吹风机",     en = "Blower",         cat = "维修" },
    { id = 52, name = "麻醉枪",     en = "DartGun",        cat = "整活" },
    { id = 53, name = "扩音器",     en = "Megaphone",      cat = "整活" },
}

M.ITEMS = {}
M.BY_ID = {}
for _, entry in ipairs(M.CATALOG) do
    M.ITEMS[entry.id] = entry.name
    M.BY_ID[entry.id] = entry
end

M.MAX_ITEM_ID = 53

-- 垃圾物品集合 (仅清垃圾，不含垃圾桶 12)
M.TRASH_ITEM_SET = {
    [13] = true, [14] = true, [15] = true, [16] = true,
    [17] = true, [18] = true, [19] = true, [43] = true, [44] = true,
}

-- 严格行李与货箱白名单 (仅真行李和货箱，绝不把活鸡29、餐车35、钢琴36、足球41等一起固定)
M.CARGO_WHITELIST = {
    [20] = true, -- 行李箱A
    [21] = true, -- 行李箱B
    [22] = true, -- 行李箱C
    [23] = true, -- 旅行提包
    [24] = true, -- 双肩背包
    [25] = true, -- 易碎货箱
    [26] = true, -- 破损货箱
    [27] = true, -- 保险箱
    [28] = true, -- 鸡笼
    [30] = true, -- 烟花箱
    [32] = true, -- 气球箱
    [34] = true, -- 油桶
    [48] = true, -- 蜜蜂箱
}

-- 快捷传送点
M.TELEPORT_POINTS = {
    { id = "cockpit", label = "传驾驶舱" },
    { id = "galley",  label = "传备餐区" },
    { id = "cargo",   label = "传货舱" },
    { id = "wing",    label = "传机翼" },
    { id = "roof",    label = "传机顶" },
    { id = "yard",    label = "传停机坪" },
}

-- 全部 20 个导演事件及冲突的自动保护开关
M.DIRECTOR_EVENTS = {
    { cmd = "fire",       label = "客舱着火",   conflicts = { "autoClearHazards" } },
    { cmd = "enginefire", label = "引擎起火",   conflicts = { "autoClearHazards", "godPlane" } },
    { cmd = "wingfire",   label = "机翼起火",   conflicts = { "autoClearHazards", "godPlane" } },
    { cmd = "breach",     label = "机身破洞",   conflicts = { "autoClearHazards", "godPlane" } },
    { cmd = "ice",        label = "机翼结冰",   conflicts = { "autoClearHazards", "autoDeice" } },
    { cmd = "storm",      label = "暴风雨",     conflicts = { "calmWeather" } },
    { cmd = "jolt",       label = "剧烈颠簸",   conflicts = { "calmWeather" } },
    { cmd = "pocket",     label = "气穴下坠",   conflicts = { "calmWeather" } },
    { cmd = "birds",      label = "撞击飞鸟",   conflicts = { "godPlane" } },
    { cmd = "leak",       label = "管路漏水",   conflicts = { "autoClearHazards" } },
    { cmd = "lav",        label = "厕所故障",   conflicts = { "autoClearHazards" } },
    { cmd = "flameout",   label = "引擎熄火",   conflicts = { "godPlane" } },
    { cmd = "bees",       label = "释放蜂群",   conflicts = {} },
    { cmd = "chickens",   label = "释放鸡群",   conflicts = {} },
    { cmd = "fireworks",  label = "燃放烟花",   conflicts = {} },
    { cmd = "fear",       label = "全员恐慌",   conflicts = { "noVomitOrChaos", "maxSatisfaction" } },
    { cmd = "roam",       label = "全员乱跑",   conflicts = { "noVomitOrChaos", "keepSeated" } },
    { cmd = "arm",        label = "乘客掏枪",   conflicts = { "noVomitOrChaos" } },
    { cmd = "pax 6",      label = "加刷乘客",   conflicts = {} },
    { cmd = "calm",       label = "恢复晴空",   conflicts = {} },
}

M.DIRECTOR_BY_CMD = {}
for _, ev in ipairs(M.DIRECTOR_EVENTS) do
    M.DIRECTOR_BY_CMD[ev.cmd] = ev
end

function M.GetItemName(id)
    local e = M.BY_ID[id]
    return e and e.name or ("道具#" .. tostring(id))
end

function M.GetByCategory(cat)
    local out = {}
    for _, entry in ipairs(M.CATALOG) do
        if cat == nil or cat == "全部" or entry.cat == cat then
            table.insert(out, entry)
        end
    end
    return out
end

function M.Search(query)
    local q = tostring(query or ""):match("^%s*(.-)%s*$")
    if q == "" then
        return M.GetByCategory("全部")
    end
    local numId = tonumber(q)
    local qLow = string.lower(q)
    local out = {}
    for _, entry in ipairs(M.CATALOG) do
        if (numId and entry.id == numId)
            or string.find(entry.name, q, 1, true)
            or string.find(string.lower(entry.en), qLow, 1, true)
            or string.find(entry.cat, q, 1, true) then
            table.insert(out, entry)
        end
    end
    return out
end

return M
