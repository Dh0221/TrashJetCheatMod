-- core/preferences.lua: 版本化用户偏好、轻量 F6/F7 选项、收藏/最近与 4 套可编辑预设
local Util = require("core.util")

local M = {}

M.VERSION = 1

local PRESET_ORDER = { "casual", "explore", "creative", "director" }

local DEFAULT_PRESETS = {
    casual = {
        id = "casual",
        name = "休闲",
        desc = "稳健护航：无敌、无限油、无颠簸、乘客满满意且无限耐心",
        toggles = {
            godPlane        = true,
            infFuel         = true,
            calmWeather     = true,
            maxSatisfaction = true,
            infPatience     = true,
        },
    },
    explore = {
        id = "explore",
        name = "探索",
        desc = "自由巡游：开启创造飞行与防摔倒，飞机保持无敌",
        toggles = {
            creativeFly = true,
            noRagdoll   = true,
            godPlane    = true,
        },
    },
    creative = {
        id = "creative",
        name = "创造",
        desc = "全能建造：无敌、无限资金、零元购、配额无忧、备餐秒熟、创造飞行",
        toggles = {
            creativeFly   = true,
            infMoney      = true,
            freeShop      = true,
            noQuotaStress = true,
            godPlane      = true,
            infFuel       = true,
            instantGalley = true,
        },
    },
    director = {
        id = "director",
        name = "导演",
        desc = "整活专用：保底不坠机但放开灾害、天气与乘客闹事限制",
        toggles = {
            godPlane         = true,
            infFuel          = true,
            noQuotaStress    = true,
            autoClearHazards = false,
            calmWeather      = false,
            noVomitOrChaos   = false,
        },
    },
}

local function deepCopy(val)
    if type(val) ~= "table" then
        return val
    end
    local out = {}
    for k, v in pairs(val) do
        out[k] = deepCopy(v)
    end
    return out
end

function M.CreateDefaults()
    return {
        version        = M.VERSION,
        lastTab        = "common",
        scrollOffsets  = {},
        panelPos       = "right",   -- "right" | "left" | "center"
        panelSize      = "medium",  -- "small" | "medium" | "large"
        walkSpeedMult  = 1.0,
        flySpeedMult   = 1.0,
        jumpMult       = 1.0,
        doubleTapFly   = false,     -- 默认关闭
        scrollFlySpeed = false,     -- 默认关闭
        altTempNoclip  = false,     -- 默认关闭
        favorites      = { "fix_all", "clean_cabin", "creative_fly", "return_cabin" },
        recent         = {},
        f6Options      = {
            windows = true,
            engines = true,
            power   = true,
            fire    = true,
            deice   = false,
            fuel    = false,
            weather = false,
        },
        f7Options      = {
            trash        = true,
            spills       = true,
            needs        = false,
            satisfaction = false,
            calmPax      = false,
        },
        presets        = deepCopy(DEFAULT_PRESETS),
    }
end

M.Data = M.CreateDefaults()
local customConfigPath = nil

function M.SetConfigPath(path)
    customConfigPath = path
end

function M.GetConfigPath()
    if customConfigPath and customConfigPath ~= "" then
        return customConfigPath
    end
    local base = Util.GetBaseDir()
    if base and base ~= "" then
        return base .. "\\..\\config.lua"
    end
    return "config.lua"
end

local function serializeLua(val, indent)
    indent = indent or 0
    local pad = string.rep("  ", indent)
    local t = type(val)
    if t == "number" or t == "boolean" then
        return tostring(val)
    elseif t == "string" then
        return string.format("%q", val)
    elseif t == "table" then
        local keys = {}
        local isArray = true
        local count = 0
        for k in pairs(val) do
            count = count + 1
            if type(k) ~= "number" or k < 1 or k > count or math.floor(k) ~= k then
                isArray = false
            end
            table.insert(keys, k)
        end
        if isArray and count == #val then
            local parts = {}
            for i = 1, #val do
                table.insert(parts, serializeLua(val[i], indent + 1))
            end
            return "{ " .. table.concat(parts, ", ") .. " }"
        end
        table.sort(keys, function(a, b)
            return tostring(a) < tostring(b)
        end)
        local lines = { "{" }
        for _, k in ipairs(keys) do
            local keyExpr
            if type(k) == "string" and k:match("^[A-Za-z_][A-Za-z0-9_]*$") then
                keyExpr = k
            else
                keyExpr = "[" .. serializeLua(k, 0) .. "]"
            end
            table.insert(lines, string.format("%s  %s = %s,", pad, keyExpr, serializeLua(val[k], indent + 1)))
        end
        table.insert(lines, pad .. "}")
        return table.concat(lines, "\n")
    end
    return "nil"
end

local VALID_POS = { right = true, left = true, center = true }
local VALID_SIZE = { small = true, medium = true, large = true }
local VALID_TABS = { common = true, economy = true, plane = true, cabin = true, ground = true, player = true, director = true }

local function sanitize(raw)
    local def = M.CreateDefaults()
    if type(raw) ~= "table" or raw.version ~= M.VERSION then
        return def, true
    end

    if type(raw.lastTab) == "string" and VALID_TABS[raw.lastTab] then
        def.lastTab = raw.lastTab
    end
    if type(raw.panelPos) == "string" and VALID_POS[raw.panelPos] then
        def.panelPos = raw.panelPos
    end
    if type(raw.panelSize) == "string" and VALID_SIZE[raw.panelSize] then
        def.panelSize = raw.panelSize
    end

    if type(raw.walkSpeedMult) == "number" and raw.walkSpeedMult >= 0.5 and raw.walkSpeedMult <= 5.0 then
        def.walkSpeedMult = raw.walkSpeedMult
    end
    if type(raw.flySpeedMult) == "number" and raw.flySpeedMult >= 0.5 and raw.flySpeedMult <= 5.0 then
        def.flySpeedMult = raw.flySpeedMult
    end
    if type(raw.jumpMult) == "number" and raw.jumpMult >= 0.5 and raw.jumpMult <= 4.0 then
        def.jumpMult = raw.jumpMult
    end

    if type(raw.doubleTapFly) == "boolean" then def.doubleTapFly = raw.doubleTapFly end
    if type(raw.scrollFlySpeed) == "boolean" then def.scrollFlySpeed = raw.scrollFlySpeed end
    if type(raw.altTempNoclip) == "boolean" then def.altTempNoclip = raw.altTempNoclip end

    if type(raw.scrollOffsets) == "table" then
        for k, v in pairs(raw.scrollOffsets) do
            if type(k) == "string" and type(v) == "number" and v >= 0 then
                def.scrollOffsets[k] = v
            end
        end
    end

    if type(raw.favorites) == "table" then
        local favs = {}
        local seen = {}
        for _, id in ipairs(raw.favorites) do
            if type(id) == "string" and id ~= "" and not seen[id] then
                seen[id] = true
                table.insert(favs, id)
            end
        end
        def.favorites = favs
    end

    if type(raw.recent) == "table" then
        local rec = {}
        for i = 1, math.min(6, #raw.recent) do
            local item = raw.recent[i]
            if type(item) == "table" and type(item.id) == "string" and type(item.label) == "string" then
                table.insert(rec, {
                    id    = item.id,
                    label = item.label,
                    kind  = type(item.kind) == "string" and item.kind or "action",
                })
            end
        end
        def.recent = rec
    end

    if type(raw.f6Options) == "table" then
        for k in pairs(def.f6Options) do
            if type(raw.f6Options[k]) == "boolean" then
                def.f6Options[k] = raw.f6Options[k]
            end
        end
    end

    if type(raw.f7Options) == "table" then
        for k in pairs(def.f7Options) do
            if type(raw.f7Options[k]) == "boolean" then
                def.f7Options[k] = raw.f7Options[k]
            end
        end
    end

    if type(raw.presets) == "table" then
        for _, pid in ipairs(PRESET_ORDER) do
            local rp = raw.presets[pid]
            if type(rp) == "table" and type(rp.toggles) == "table" then
                local cleanToggles = {}
                for tk, tv in pairs(rp.toggles) do
                    if type(tk) == "string" and type(tv) == "boolean" then
                        cleanToggles[tk] = tv
                    end
                end
                def.presets[pid].toggles = cleanToggles
            end
        end
    end

    return def, false
end

function M.Load()
    local path = M.GetConfigPath()
    local f = io.open(path, "r")
    if not f then
        M.Data = M.CreateDefaults()
        return true, "使用默认偏好"
    end
    local content = f:read("*a")
    f:close()
    if type(content) ~= "string" or content == "" then
        M.Data = M.CreateDefaults()
        return false, "配置文件为空，已回退默认偏好"
    end

    local fn, loadErr = load(content, "tjcheat_config", "t", {})
    if not fn then
        M.Data = M.CreateDefaults()
        return false, "配置语法损坏，已回退默认偏好: " .. tostring(loadErr)
    end

    local ok, parsed = pcall(fn)
    if not ok or type(parsed) ~= "table" then
        M.Data = M.CreateDefaults()
        return false, "配置执行异常，已回退默认偏好"
    end

    local clean, fellBack = sanitize(parsed)
    M.Data = clean
    if fellBack then
        return false, "配置版本或结构不匹配，已回退默认偏好"
    end
    return true, "已加载用户偏好"
end

function M.Save()
    local path = M.GetConfigPath()
    local f, err = io.open(path, "w")
    if not f then
        return false, "写入偏好失败: " .. tostring(err)
    end
    f:write("-- TJCheatMenu 用户偏好配置 (自动生成，损坏时将自动回退默认值)\nreturn ")
    f:write(serializeLua(M.Data, 0))
    f:write("\n")
    f:flush()
    f:close()
    return true, nil
end

function M.IsFavorite(id)
    for _, fid in ipairs(M.Data.favorites) do
        if fid == id then
            return true
        end
    end
    return false
end

function M.ToggleFavorite(id)
    for idx, fid in ipairs(M.Data.favorites) do
        if fid == id then
            table.remove(M.Data.favorites, idx)
            M.Save()
            return false
        end
    end
    table.insert(M.Data.favorites, id)
    M.Save()
    return true
end

function M.RecordRecent(id, label, kind)
    if type(id) ~= "string" or id == "" then
        return
    end
    local rec = M.Data.recent
    for idx = #rec, 1, -1 do
        if rec[idx].id == id then
            table.remove(rec, idx)
        end
    end
    table.insert(rec, 1, { id = id, label = tostring(label or id), kind = kind or "action" })
    while #rec > 6 do
        table.remove(rec)
    end
end

function M.GetPresetOrder()
    return PRESET_ORDER
end

function M.GetPreset(id)
    return M.Data.presets[id]
end

function M.ResetDefaults()
    M.Data = M.CreateDefaults()
    M.Save()
end

return M
