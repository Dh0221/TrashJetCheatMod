-- core/cheats.lua: 统一反馈与权限、原值恢复、轻量 F6/F7、导演冲突检测、预设与核心作弊逻辑
local Util = require("core.util")
local Items = require("core.items")
local Prefs = require("core.preferences")
local Flight = require("core.flight")

local M = {}

local toastHook = nil
local lastSpawnAt = 0.0

M.TOGGLE_LABELS = {
    infMoney         = "锁无限资金",
    noQuotaStress    = "配额自动达标",
    freeShop         = "商店零元购",
    lockFiveStars    = "锁五星防辞退",
    freezeTimers     = "冻结倒计时",
    godPlane         = "飞机无敌",
    infFuel          = "无限燃油",
    autoDeice        = "自动除冰",
    calmWeather      = "晴空无颠簸",
    autoClearHazards = "秒清全部灾害",
    fastFlight       = "巡航加速",
    maxSatisfaction  = "锁满满意度",
    infPatience      = "需求无限耐心",
    noVomitOrChaos   = "禁呕吐闹事",
    keepSeated       = "飞行中安坐",
    instantGalley    = "备餐零冷却",
    infToolCharge    = "道具无限充能",
    creativeFly      = "创造飞行",
    noclip           = "穿墙无碰撞",
    noRagdoll        = "免疫摔倒眩晕",
    farGrab          = "超远抓取交互",
}

M.DANGEROUS_ACTIONS = {
    force_fly = {
        id    = "force_fly",
        title = "确认强制起飞？",
        desc  = "将直接触发服务端起飞/飞行阶段，未登机的乘客或未固定货物可能被跳过。此操作不可撤销。",
    },
    go_results = {
        id    = "go_results",
        title = "确认立即进入结算？",
        desc  = "将跳过当前航班剩余流程并直接计算本趟营收。此操作不可撤销。",
    },
    next_day = {
        id    = "next_day",
        title = "确认跳至下一天？",
        desc  = "将直接推进天数与周期配额。此操作不可撤销。",
    },
}

M.State = {
    toggles = {
        -- 1. 经济与进度
        infMoney       = false,
        noQuotaStress  = false,
        freeShop       = false,
        lockFiveStars  = false,
        freezeTimers   = false,
        -- 2. 飞机安全
        godPlane         = false,
        infFuel          = false,
        autoDeice        = false,
        calmWeather      = false,
        autoClearHazards = false,
        fastFlight       = false,
        -- 3. 客舱服务
        maxSatisfaction = false,
        infPatience     = false,
        noVomitOrChaos  = false,
        keepSeated      = false,
        instantGalley   = false,
        infToolCharge   = false,
        -- 5. 角色状态 (creativeFly 与 noclip 状态在 Flight.State 同步)
        noRagdoll = false,
        farGrab   = false,
    },
    spawnItemId   = 1,
    spawnCount    = 1,
    lastMsg       = "就绪: 按 F8 打开悬浮面板",
    lastStatus    = "ok",
    sessionKey    = "",
    pendingRpcs   = {},
    cache = {
        maxHull           = 100.0,
        maxFuel           = 1.0,
        maxSat            = 1.0,
        frozenStartAt     = nil,
        frozenTurnAt      = nil,
        shopOriginalPrice = {}, -- [objKey] = { obj, price }
        patienceOriginals = {}, -- [paxKey] = { pax, need, needStart, origDeadline }
        farGrabOriginal   = nil, -- { key, dist }
    },
}

function M.SetToastCallback(fn)
    toastHook = fn
end

local function emit(res, recordId, recordLabel, recordKind)
    M.State.lastMsg = res.message
    M.State.lastStatus = res.status
    Util.Log(string.format("[%s] %s", tostring(res.status), tostring(res.message)))
    if res.ok and recordId then
        Prefs.RecordRecent(recordId, recordLabel or recordId, recordKind or "action")
        Prefs.Save()
    end
    if toastHook then
        pcall(toastHook, res.message, res.status)
    end
    return res
end

local function requireHost(actionLabel)
    local auth = Util.GetAuthorityInfo()
    if not auth.isInGame then
        return false, nil, emit(Util.Result(false, "failed",
            string.format("%s 失败: 当前未进入机场或航班", actionLabel)))
    end
    if not auth.isHost then
        return false, auth, emit(Util.Result(false, "denied",
            string.format("%s 不可用: 当前为客户端(客机)，仅房主或单人可用", actionLabel)))
    end
    return true, auth, nil
end

local function queueRpcConfirm(desc, checkFn)
    table.insert(M.State.pendingRpcs, {
        desc       = desc,
        checkFn    = checkFn,
        ticksLeft  = 10,
    })
end

function M.IsToggleOn(key)
    if key == "creativeFly" then
        return Flight.State.creativeFly == true
    elseif key == "noclip" then
        return Flight.State.noclip == true
    end
    return M.State.toggles[key] == true
end

function M.GetActiveToggles()
    local out = {}
    for k, label in pairs(M.TOGGLE_LABELS) do
        if M.IsToggleOn(k) then
            table.insert(out, { key = k, label = label })
        end
    end
    table.sort(out, function(a, b) return a.label < b.label end)
    return out
end

-- 原值恢复辅助函数
local function restoreShopPrices()
    for key, rec in pairs(M.State.cache.shopOriginalPrice) do
        if Util.IsValid(rec.obj) and Util.SafeGet(rec.obj, "Price", -1) == 0 then
            Util.SafeSet(rec.obj, "Price", rec.price)
        end
        M.State.cache.shopOriginalPrice[key] = nil
    end
end

local function restorePatienceSingle(key, rec)
    if Util.IsValid(rec.pax) then
        local curNeed = Util.SafeGet(rec.pax, "Need", 0)
        local curStart = Util.SafeGet(rec.pax, "NeedStart", -1)
        -- 只有同一需求依然生效时才安全恢复，避免把旧截止时间回写到新需求或已完成需求
        if curNeed ~= 0 and curNeed == rec.need and curStart == rec.needStart then
            Util.SafeSet(rec.pax, "NeedDeadline", rec.origDeadline)
        end
    end
    M.State.cache.patienceOriginals[key] = nil
end

local function restoreAllPatience()
    for key, rec in pairs(M.State.cache.patienceOriginals) do
        restorePatienceSingle(key, rec)
    end
end

local function applyFarGrab(on)
    local crew = Util.GetLocalCrew()
    if not Util.IsValid(crew) then
        return false, "当前无本地角色，无法修改抓取距离"
    end
    local key = Util.GetObjectKey(crew)
    if on then
        if not M.State.cache.farGrabOriginal or M.State.cache.farGrabOriginal.key ~= key then
            local cur = Util.SafeGet(crew, "HoldDist", 180.0)
            M.State.cache.farGrabOriginal = {
                key  = key,
                dist = (type(cur) == "number" and cur >= 60.0 and cur <= 500.0) and cur or 180.0,
            }
        end
        local ok = pcall(function()
            crew:ServerHoldDist(1200.0)
        end)
        if not ok then
            return false, "调用 ServerHoldDist 失败"
        end
        return true, nil
    else
        local origDist = 180.0
        if M.State.cache.farGrabOriginal and M.State.cache.farGrabOriginal.key == key then
            origDist = M.State.cache.farGrabOriginal.dist
        end
        M.State.cache.farGrabOriginal = nil
        local ok = pcall(function()
            crew:ServerHoldDist(origDist)
        end)
        return ok, ok and nil or "恢复抓取距离失败"
    end
end

local HOST_TOGGLES = {
    infMoney = true, noQuotaStress = true, freeShop = true, lockFiveStars = true, freezeTimers = true,
    godPlane = true, infFuel = true, autoDeice = true, calmWeather = true, autoClearHazards = true,
    fastFlight = true, maxSatisfaction = true, infPatience = true, noVomitOrChaos = true,
    keepSeated = true, instantGalley = true, infToolCharge = true,
}

function M.SetToggle(key, nextVal, opts)
    opts = opts or {}
    local label = M.TOGGLE_LABELS[key] or key

    if key == "creativeFly" then
        local res = Flight.SetCreativeFly(nextVal)
        return emit(res, nextVal and "toggle:creativeFly" or nil, label, "toggle")
    elseif key == "noclip" then
        local res = Flight.SetNoclip(nextVal)
        return emit(res, nextVal and "toggle:noclip" or nil, label, "toggle")
    end

    if nextVal and HOST_TOGGLES[key] then
        local okHost, _, errRes = requireHost(label)
        if not okHost then
            M.State.toggles[key] = false
            return errRes
        end
    end

    if key == "farGrab" then
        local okGrab, errGrab = applyFarGrab(nextVal)
        if not okGrab then
            M.State.toggles[key] = false
            return emit(Util.Result(false, "failed", errGrab))
        end
    elseif key == "noRagdoll" and nextVal then
        if not Util.IsValid(Util.GetLocalCrew()) then
            M.State.toggles[key] = false
            return emit(Util.Result(false, "failed", "当前无本地角色，无法开启防摔倒"))
        end
    elseif key == "freezeTimers" then
        local gs = Util.GetGameState()
        if nextVal then
            if not Util.IsValid(gs) then
                M.State.toggles[key] = false
                return emit(Util.Result(false, "failed", "未在局内，无法冻结倒计时"))
            end
            M.State.cache.frozenStartAt = Util.SafeGet(gs, "StartAt", nil)
            M.State.cache.frozenTurnAt  = Util.SafeGet(gs, "TurnAt", nil)
        else
            M.State.cache.frozenStartAt = nil
            M.State.cache.frozenTurnAt  = nil
        end
    elseif key == "freeShop" and not nextVal then
        restoreShopPrices()
    elseif key == "infPatience" and not nextVal then
        restoreAllPatience()
    end

    M.State.toggles[key] = nextVal == true
    local res = Util.Result(true, "ok", string.format("%s: %s", label, nextVal and "已开启" or "已关闭"))
    if opts.silent then
        return res
    end
    return emit(res, nextVal and ("toggle:" .. key) or nil, label, "toggle")
end

function M.Toggle(key)
    return M.SetToggle(key, not M.IsToggleOn(key))
end

-- ============================================================================
-- 1. 经济与进度类
-- ============================================================================

function M.AddMoney(delta)
    local okHost, auth, errRes = requireHost("调整资金")
    if not okHost then return errRes end
    local gs = auth.gs
    local cur = Util.SafeGet(gs, "Money", 0)
    local target = math.max(0, cur + delta)
    local okWrite, actual = Util.SafeSetVerified(gs, "Money", target)
    if not okWrite then
        local shown = type(actual) == "number" and actual or cur
        return emit(Util.Result(false, "failed",
            string.format("资金写入失败或被拒绝: 当前仍为 $%d", shown),
            { expected = target, actual = shown }))
    end
    return emit(Util.Result(true, "ok", string.format("资金已调整: $%d -> $%d", cur, actual)),
        delta > 0 and "action:add_money" or nil, "调整资金", "action")
end

function M.CompleteQuota()
    local okHost, auth, errRes = requireHost("完成配额")
    if not okHost then return errRes end
    local gs = auth.gs
    local quota = Util.SafeGet(gs, "Quota", 0)
    local earned = Util.SafeGet(gs, "QuotaEarned", 0)
    if quota <= earned then
        return emit(Util.Result(true, "skipped", string.format("配额已达标: $%d / $%d", earned, quota)))
    end
    local okWrite, actual = Util.SafeSetVerified(gs, "QuotaEarned", quota)
    if not okWrite then
        return emit(Util.Result(false, "failed", string.format("配额写入失败: 仍为 $%d / $%d", actual or earned, quota)))
    end
    return emit(Util.Result(true, "ok", string.format("已完成本期配额: $%d / $%d", actual, quota)),
        "action:complete_quota", "完成本期配额", "action")
end

function M.AddFlights(n)
    local okHost, auth, errRes = requireHost("调整航班数")
    if not okHost then return errRes end
    local gs = auth.gs
    local cur = Util.SafeGet(gs, "FlightsLeft", 0)
    local target = math.max(0, cur + n)
    local okWrite, actual = Util.SafeSetVerified(gs, "FlightsLeft", target)
    if not okWrite then
        return emit(Util.Result(false, "failed", string.format("航班数写入失败: 仍为 %d", actual or cur)))
    end
    return emit(Util.Result(true, "ok", string.format("剩余航班数: %d -> %d", cur, actual)))
end

function M.UnlockAllUpgrades()
    local okHost, auth, errRes = requireHost("解锁设备升级")
    if not okHost then return errRes end
    local okWrite, actual = Util.SafeSetVerified(auth.gs, "Upgrades", 255)
    if not okWrite then
        return emit(Util.Result(false, "failed", string.format("解锁升级失败: 当前值 %s", tostring(actual))))
    end
    return emit(Util.Result(true, "ok", "已解锁全部设备升级 (救援线保持独立控制)"),
        "action:unlock_upgrades", "解锁设备升级", "action")
end

function M.SetRescueLines(count)
    local okHost, auth, errRes = requireHost("设置救援线")
    if not okHost then return errRes end
    local okWrite, actual = Util.SafeSetVerified(auth.gs, "RescueLines", count)
    if not okWrite then
        return emit(Util.Result(false, "failed", string.format("救援线设置失败: 仍为 %s", tostring(actual))))
    end
    if count <= 0 then
        return emit(Util.Result(true, "ok", "救援线已清空 (0 条): 走出机外不会被拉回厕所门口"))
    end
    return emit(Util.Result(true, "ok", string.format("救援线已设为 %d 条", actual)))
end

function M.NextDay()
    local okHost, auth, errRes = requireHost("跳至下一天")
    if not okHost then return errRes end
    local prevDay = Util.SafeGet(auth.gs, "Day", 1)
    local sent, err = Util.RunServerCheat("nextday")
    if not sent then
        return emit(Util.Result(false, "failed", "跳天指令发送失败: " .. tostring(err)))
    end
    queueRpcConfirm("跳至下一天", function()
        local gs = Util.GetGameState()
        return Util.IsValid(gs) and Util.SafeGet(gs, "Day", prevDay) > prevDay
    end)
    return emit(Util.Result(true, "pending", "已请求跳至下一天，等待服务端确认..."))
end

function M.GoResults()
    local okHost, auth, errRes = requireHost("立即进入结算")
    if not okHost then return errRes end
    local prevPhase = Util.SafeGet(auth.gs, "Phase", 0)
    if prevPhase == 6 then
        return emit(Util.Result(true, "skipped", "当前已处于结算面板"))
    end
    local sent, err = Util.RunServerCheat("results")
    if not sent then
        return emit(Util.Result(false, "failed", "结算指令发送失败: " .. tostring(err)))
    end
    queueRpcConfirm("进入结算", function()
        local gs = Util.GetGameState()
        return Util.IsValid(gs) and Util.SafeGet(gs, "Phase", prevPhase) == 6
    end)
    return emit(Util.Result(true, "pending", "已请求进入结算，等待确认..."))
end

-- ============================================================================
-- 2. 飞机安全、单项维修与轻量 F6
-- ============================================================================

local function getFlightStruct()
    local gs = Util.GetGameState()
    local plane = Util.GetPlane(gs)
    if not Util.IsValid(plane) then
        return nil, nil
    end
    local f = Util.SafeGet(plane, "F", nil)
    if f == nil then
        return plane, nil
    end
    return plane, f
end

function M.RepairWindowsOnly()
    local okHost, _, errRes = requireHost("修复破窗")
    if not okHost then return errRes end
    local plane = Util.GetPlane()
    if not Util.IsValid(plane) then
        return emit(Util.Result(false, "failed", "当前不存在有效飞机，无法修窗"))
    end
    local wb = Util.SafeGet(plane, "WindowBroken", 0)
    if wb == 0 then
        return emit(Util.Result(true, "skipped", "窗户完好，无需修复"))
    end
    local okWrite = Util.SafeSetVerified(plane, "WindowBroken", 0)
    if not okWrite then
        return emit(Util.Result(false, "failed", "破窗修复写入失败"))
    end
    pcall(function() plane:OnRep_Windows() end)
    return emit(Util.Result(true, "ok", "已修复全部破损舷窗"))
end

function M.RepairEnginesOnly()
    local okHost, _, errRes = requireHost("修复双引擎与机身")
    if not okHost then return errRes end
    local plane, f = getFlightStruct()
    if not plane or not f then
        return emit(Util.Result(false, "failed", "当前不存在有效飞机或飞行数据"))
    end
    local h = Util.SafeGet(f, "Hull", 100.0)
    if type(h) == "number" and h > M.State.cache.maxHull then
        M.State.cache.maxHull = h
    end
    local okH = Util.SafeSetVerified(f, "Hull", M.State.cache.maxHull)
    local ok0 = Util.SafeSetVerified(f, "bEng0", true)
    local ok1 = Util.SafeSetVerified(f, "bEng1", true)
    Util.SafeSet(f, "bStall", false)
    Util.SafeSet(f, "bCrashed", false)
    Util.SafeSet(f, "bDitched", false)
    Util.SafeSet(f, "bGpws", false)
    if not (okH and ok0 and ok1) then
        return emit(Util.Result(false, "failed", "引擎/耐久修复部分失败"))
    end
    return emit(Util.Result(true, "ok", string.format("双引擎已重启，机身耐久已恢复至 %.0f", M.State.cache.maxHull)))
end

function M.RepairPowerOnly()
    local okHost, _, errRes = requireHost("恢复全机供电")
    if not okHost then return errRes end
    local plane, f = getFlightStruct()
    if not plane or not f then
        return emit(Util.Result(false, "failed", "当前不存在有效飞机"))
    end
    if Util.SafeGet(f, "bPower", true) == true then
        return emit(Util.Result(true, "skipped", "供电系统当前正常"))
    end
    local okP = Util.SafeSetVerified(f, "bPower", true)
    return emit(Util.Result(okP, okP and "ok" or "failed", okP and "已恢复飞机供电" or "供电写入失败"))
end

local function clearHazardsWithCount(onlyKinds)
    local list = nil
    pcall(function() list = FindAllOf("TJHazard") end)
    if not list then
        return 0, 0, 0
    end
    local okCount, failCount, skipCount = 0, 0, 0
    for _, h in ipairs(list) do
        if Util.IsValid(h) then
            local k = Util.SafeGet(h, "Kind", -1)
            if onlyKinds == nil or onlyKinds[k] then
                Util.SafeSet(h, "Level", 0.0)
                Util.SafeSet(h, "Progress", 1.0)
                local destroyed = pcall(function() h:K2_DestroyActor() end)
                if destroyed then
                    okCount = okCount + 1
                else
                    failCount = failCount + 1
                end
            else
                skipCount = skipCount + 1
            end
        end
    end
    return okCount, failCount, skipCount
end

function M.ExtinguishFiresOnly()
    local okHost, _, errRes = requireHost("消除机舱灾害")
    if not okHost then return errRes end
    local plane = Util.GetPlane()
    if not Util.IsValid(plane) then
        return emit(Util.Result(false, "failed", "当前不存在有效飞机"))
    end
    local okC, failC = clearHazardsWithCount({ [0] = true, [2] = true, [5] = true })
    if okC == 0 and failC == 0 then
        return emit(Util.Result(true, "skipped", "当前无着火/破洞/漏水灾害"))
    end
    return emit(Util.Result(failC == 0, failC == 0 and "ok" or "failed",
        string.format("灭火/堵漏完成: 成功 %d 处, 失败 %d 处", okC, failC)))
end

function M.DeiceOnly()
    local okHost, _, errRes = requireHost("机翼除冰")
    if not okHost then return errRes end
    local plane, f = getFlightStruct()
    if not plane or not f then
        return emit(Util.Result(false, "failed", "当前不存在有效飞机"))
    end
    clearHazardsWithCount({ [1] = true })
    local okL = Util.SafeSetVerified(f, "IceL", 0.0)
    local okR = Util.SafeSetVerified(f, "IceR", 0.0)
    return emit(Util.Result(okL and okR, (okL and okR) and "ok" or "failed",
        (okL and okR) and "已完成机翼除冰" or "除冰写入失败"))
end

function M.RefuelOnly()
    local okHost, _, errRes = requireHost("补满燃油")
    if not okHost then return errRes end
    local plane, f = getFlightStruct()
    if not plane or not f then
        return emit(Util.Result(false, "failed", "当前不存在有效飞机"))
    end
    local fl = Util.SafeGet(f, "Fuel", 0.0)
    if type(fl) == "number" and fl > M.State.cache.maxFuel then
        M.State.cache.maxFuel = fl
    end
    local okF = Util.SafeSetVerified(f, "Fuel", M.State.cache.maxFuel)
    return emit(Util.Result(okF, okF and "ok" or "failed",
        okF and string.format("燃油已补满至 %.2f", M.State.cache.maxFuel) or "补油失败"))
end

function M.ClearWeatherOnly()
    local okHost, _, errRes = requireHost("清除恶劣天气")
    if not okHost then return errRes end
    local plane, f = getFlightStruct()
    if not plane or not f then
        return emit(Util.Result(false, "failed", "当前不存在有效飞机"))
    end
    local okT = Util.SafeSetVerified(f, "Turb", 0.0)
    Util.SafeSet(f, "Weather", 0)
    Util.SafeSet(f, "WeatherPower", 0.0)
    Util.SafeSet(f, "GLoad", 1.0)
    Util.SafeSet(f, "GFeel", 0.0)
    Util.SafeSet(f, "bSmooth", true)
    Util.RunServerCheat("calm")
    return emit(Util.Result(okT, okT and "ok" or "failed", okT and "已请求晴空并清除颠簸" or "天气重置失败"))
end

function M.RunF6Combo()
    local okHost, _, errRes = requireHost("F6 组合维护")
    if not okHost then return errRes end
    local plane = Util.GetPlane()
    if not Util.IsValid(plane) then
        return emit(Util.Result(false, "failed", "当前不存在有效飞机，无法执行维护"))
    end
    local opts = Prefs.Data.f6Options
    local steps = {
        { key = "windows", label = "修窗", fn = M.RepairWindowsOnly },
        { key = "engines", label = "引擎耐久", fn = M.RepairEnginesOnly },
        { key = "power",   label = "供电", fn = M.RepairPowerOnly },
        { key = "fire",    label = "灭火堵漏", fn = M.ExtinguishFiresOnly },
        { key = "deice",   label = "除冰", fn = M.DeiceOnly },
        { key = "fuel",    label = "补油", fn = M.RefuelOnly },
        { key = "weather", label = "晴空", fn = M.ClearWeatherOnly },
    }
    local doneList, skipList, failList = {}, {}, {}
    local prevToast = toastHook
    toastHook = nil
    for _, st in ipairs(steps) do
        if opts[st.key] then
            local r = st.fn()
            if not r.ok then
                table.insert(failList, st.label)
            elseif r.status == "skipped" then
                table.insert(skipList, st.label)
            else
                table.insert(doneList, st.label)
            end
        end
    end
    toastHook = prevToast

    if #doneList == 0 and #skipList == 0 and #failList == 0 then
        return emit(Util.Result(false, "skipped", "F6 未勾选任何维护项"))
    end
    local msg = string.format("F6维护: 成功[%s] 跳过[%s] 失败[%s]",
        #doneList > 0 and table.concat(doneList, "/") or "无",
        #skipList > 0 and table.concat(skipList, "/") or "无",
        #failList > 0 and table.concat(failList, "/") or "无")
    return emit(Util.Result(#failList == 0, #failList == 0 and "ok" or "failed", msg,
        { succeeded = doneList, skipped = skipList, failed = failList }),
        "action:fix_all", "F6 飞机维护", "action")
end

-- 兼容保留原名接口
M.FixAllNow = M.RunF6Combo

function M.SetAllF6(checked)
    for k in pairs(Prefs.Data.f6Options) do
        Prefs.Data.f6Options[k] = checked == true
    end
    Prefs.Save()
    return emit(Util.Result(true, "ok", checked and "F6 已勾选全部项目" or "F6 已取消全选"))
end

function M.ResetF6Default()
    local def = Prefs.CreateDefaults().f6Options
    Prefs.Data.f6Options = def
    Prefs.Save()
    return emit(Util.Result(true, "ok", "F6 已恢复轻量默认（仅修窗/引擎/供电/灭火）"))
end

function M.SkipToApproach()
    local okHost, auth, errRes = requireHost("跳至降落进近")
    if not okHost then return errRes end
    local gs = auth.gs
    local phase = Util.SafeGet(gs, "Phase", 0)
    if phase ~= 2 and phase ~= 3 and phase ~= 4 then
        return emit(Util.Result(false, "failed",
            string.format("当前阶段为「%s」，仅起飞/巡航/进近可跳至进近", Util.GetPhaseName(phase))))
    end
    local plane, f = getFlightStruct()
    if not plane or not f then
        return emit(Util.Result(false, "failed", "未找到有效飞机或飞行结构"))
    end
    if Util.SafeGet(f, "bAirborne", false) ~= true then
        return emit(Util.Result(false, "failed", "飞机尚未离地升空"))
    end
    local destX = Util.SafeGet(f, "DestX", 0.0)
    local curX = Util.SafeGet(f, "X", 0.0)
    if type(destX) ~= "number" or destX <= 0 then
        return emit(Util.Result(false, "failed", "当前无有效航线目标距离"))
    end
    local progress = curX / destX
    if progress >= 0.92 then
        return emit(Util.Result(true, "skipped",
            string.format("航程已达 %.0f%%（已进入进近阶段），保持当前位置不变", progress * 100.0)))
    end
    local targetX = destX * 0.92
    local okWrite, actual = Util.SafeSetVerified(f, "X", targetX, 5.0)
    if not okWrite then
        return emit(Util.Result(false, "failed", "航程写入失败"))
    end
    return emit(Util.Result(true, "ok", string.format("已推进至 92%% 进近阶段 (X=%.0f)", actual or targetX)))
end

function M.ForceFly()
    local okHost, auth, errRes = requireHost("强制起飞")
    if not okHost then return errRes end
    local prevPhase = Util.SafeGet(auth.gs, "Phase", 0)
    local sent, err = Util.RunServerCheat("fly")
    if not sent then
        return emit(Util.Result(false, "failed", "强制起飞发送失败: " .. tostring(err)))
    end
    queueRpcConfirm("强制起飞", function()
        local gs = Util.GetGameState()
        return Util.IsValid(gs) and Util.SafeGet(gs, "Phase", prevPhase) >= 2
    end)
    return emit(Util.Result(true, "pending", "已请求强制起飞，等待确认..."))
end

function M.ForceBoard()
    local okHost, auth, errRes = requireHost("开始登机")
    if not okHost then return errRes end
    local prevPhase = Util.SafeGet(auth.gs, "Phase", 0)
    if prevPhase == 1 then
        return emit(Util.Result(true, "skipped", "当前已处于登机阶段"))
    end
    local sent, err = Util.RunServerCheat("board")
    if not sent then
        return emit(Util.Result(false, "failed", "开始登机发送失败: " .. tostring(err)))
    end
    queueRpcConfirm("开始登机", function()
        local gs = Util.GetGameState()
        return Util.IsValid(gs) and Util.SafeGet(gs, "Phase", prevPhase) == 1
    end)
    return emit(Util.Result(true, "pending", "已请求开始登机，等待确认..."))
end

-- ============================================================================
-- 3. 客舱服务与轻量 F7
-- ============================================================================

function M.CleanTrashOnly()
    local okHost, _, errRes = requireHost("清理垃圾")
    if not okHost then return errRes end
    local list = nil
    pcall(function() list = FindAllOf("TJItem") end)
    local okCount, failCount = 0, 0
    if list then
        for _, item in ipairs(list) do
            if Util.IsValid(item) and Items.TRASH_ITEM_SET[Util.SafeGet(item, "Kind", 0)] then
                if pcall(function() item:K2_DestroyActor() end) then
                    okCount = okCount + 1
                else
                    failCount = failCount + 1
                end
            end
        end
    end
    if okCount == 0 and failCount == 0 then
        return emit(Util.Result(true, "skipped", "客舱内暂无散落垃圾"))
    end
    return emit(Util.Result(failCount == 0, failCount == 0 and "ok" or "failed",
        string.format("垃圾清理: 成功 %d 件, 失败 %d 件", okCount, failCount)))
end

function M.CleanSpillsOnly()
    local okHost, _, errRes = requireHost("清理污渍与呕吐物")
    if not okHost then return errRes end
    local okC, failC = clearHazardsWithCount({ [3] = true, [4] = true, [6] = true })
    if okC == 0 and failC == 0 then
        return emit(Util.Result(true, "skipped", "客舱内暂无呕吐物或积水"))
    end
    return emit(Util.Result(failC == 0, failC == 0 and "ok" or "failed",
        string.format("污渍清理: 成功 %d 处, 失败 %d 处", okC, failC)))
end

function M.FulfillNeedsOnly()
    local okHost, _, errRes = requireHost("清空乘客需求")
    if not okHost then return errRes end
    local paxList = nil
    pcall(function() paxList = FindAllOf("TJPassenger") end)
    local count, failCount = 0, 0
    if paxList then
        for _, pax in ipairs(paxList) do
            if Util.IsValid(pax) and Util.SafeGet(pax, "Need", 0) ~= 0 then
                if Util.SafeSetVerified(pax, "Need", 0) then
                    count = count + 1
                else
                    failCount = failCount + 1
                end
            end
        end
    end
    if count == 0 and failCount == 0 then
        return emit(Util.Result(true, "skipped", "当前没有待满足的乘客需求"))
    end
    return emit(Util.Result(failCount == 0, failCount == 0 and "ok" or "failed",
        string.format("满足乘客需求: 成功 %d 人, 失败 %d 人", count, failCount)))
end

function M.RestoreSatisfactionOnly()
    local okHost, _, errRes = requireHost("补满乘客满意度")
    if not okHost then return errRes end
    local paxList = nil
    pcall(function() paxList = FindAllOf("TJPassenger") end)
    local count, failCount = 0, 0
    if paxList then
        for _, pax in ipairs(paxList) do
            if Util.IsValid(pax) then
                local sat = Util.SafeGet(pax, "Satisfaction", 1.0)
                if type(sat) == "number" and sat > 1.5 and sat > M.State.cache.maxSat then
                    M.State.cache.maxSat = 100.0
                end
                if Util.SafeSetVerified(pax, "Satisfaction", M.State.cache.maxSat) then
                    Util.SafeSet(pax, "Mood", 1)
                    count = count + 1
                else
                    failCount = failCount + 1
                end
            end
        end
    end
    if count == 0 and failCount == 0 then
        return emit(Util.Result(true, "skipped", "当前无在场乘客"))
    end
    return emit(Util.Result(failCount == 0, failCount == 0 and "ok" or "failed",
        string.format("补满满意度: 成功 %d 人, 失败 %d 人", count, failCount)))
end

function M.DisarmAndCalmOnly()
    local okHost, _, errRes = requireHost("安抚与缴械乘客")
    if not okHost then return errRes end
    local paxList = nil
    pcall(function() paxList = FindAllOf("TJPassenger") end)
    local count = 0
    if paxList then
        for _, pax in ipairs(paxList) do
            if Util.IsValid(pax) then
                local changed = false
                if Util.SafeGet(pax, "bArmed", false) == true then
                    Util.SafeSet(pax, "bArmed", false)
                    changed = true
                end
                local act = Util.SafeGet(pax, "Action", 0)
                if act == 10 or act == 11 or act == 12 or act == 15 then
                    Util.SafeSet(pax, "Action", 0)
                    changed = true
                end
                local mood = Util.SafeGet(pax, "Mood", 0)
                if mood == 2 or mood == 3 or mood == 4 then
                    Util.SafeSet(pax, "Mood", 1)
                    changed = true
                end
                if changed then count = count + 1 end
            end
        end
    end
    if count == 0 then
        return emit(Util.Result(true, "skipped", "当前无持枪或暴躁闹事乘客"))
    end
    return emit(Util.Result(true, "ok", string.format("已安抚并解除 %d 名乘客威胁", count)))
end

function M.RunF7Combo()
    local okHost, _, errRes = requireHost("F7 客舱清理")
    if not okHost then return errRes end
    local opts = Prefs.Data.f7Options
    local steps = {
        { key = "trash",        label = "清垃圾", fn = M.CleanTrashOnly },
        { key = "spills",       label = "清污渍", fn = M.CleanSpillsOnly },
        { key = "needs",        label = "清需求", fn = M.FulfillNeedsOnly },
        { key = "satisfaction", label = "满满意", fn = M.RestoreSatisfactionOnly },
        { key = "calmPax",      label = "安抚缴械", fn = M.DisarmAndCalmOnly },
    }
    local doneList, skipList, failList = {}, {}, {}
    local prevToast = toastHook
    toastHook = nil
    for _, st in ipairs(steps) do
        if opts[st.key] then
            local r = st.fn()
            if not r.ok then
                table.insert(failList, st.label)
            elseif r.status == "skipped" then
                table.insert(skipList, st.label)
            else
                table.insert(doneList, st.label)
            end
        end
    end
    toastHook = prevToast

    if #doneList == 0 and #skipList == 0 and #failList == 0 then
        return emit(Util.Result(false, "skipped", "F7 未勾选任何项目"))
    end
    local msg = string.format("F7客舱: 成功[%s] 跳过[%s] 失败[%s]",
        #doneList > 0 and table.concat(doneList, "/") or "无",
        #skipList > 0 and table.concat(skipList, "/") or "无",
        #failList > 0 and table.concat(failList, "/") or "无")
    return emit(Util.Result(#failList == 0, #failList == 0 and "ok" or "failed", msg),
        "action:clean_cabin", "F7 客舱整理", "action")
end

M.SatisfyAllAndClean = M.RunF7Combo
M.CleanAllTrash = M.CleanTrashOnly

function M.SetAllF7(checked)
    for k in pairs(Prefs.Data.f7Options) do
        Prefs.Data.f7Options[k] = checked == true
    end
    Prefs.Save()
    return emit(Util.Result(true, "ok", checked and "F7 已勾选全部项目" or "F7 已取消全选"))
end

function M.ResetF7Default()
    Prefs.Data.f7Options = Prefs.CreateDefaults().f7Options
    Prefs.Save()
    return emit(Util.Result(true, "ok", "F7 已恢复轻量默认（仅清理垃圾与污渍）"))
end

-- ============================================================================
-- 4. 地勤、安检与行李（带目标绑定核对与白名单）
-- ============================================================================

function M.GetGateIntel()
    local gs = Util.GetGameState()
    local contrabands, devices = 0, 0
    pcall(function()
        local items = FindAllOf("TJItem")
        if items then
            for _, it in ipairs(items) do
                if Util.IsValid(it) then
                    local k = Util.SafeGet(it, "Kind", 0)
                    if k == 38 then contrabands = contrabands + 1
                    elseif k == 37 then devices = devices + 1 end
                end
            end
        end
    end)

    if not Util.IsValid(gs) then
        return {
            text = string.format("安检透视: 未进局 | 违禁:%d 装置:%d", contrabands, devices),
            paxKey = nil, paxName = nil, armed = false,
            contrabands = contrabands, devices = devices,
        }
    end

    local gatePax = Util.SafeGet(gs, "GatePax", nil)
    if not Util.IsValid(gatePax) then
        return {
            text = string.format("登机口空闲 | 违禁品:%d 可疑装置:%d", contrabands, devices),
            paxKey = nil, paxName = nil, armed = false,
            contrabands = contrabands, devices = devices,
        }
    end

    local paxKey = Util.GetObjectKey(gatePax)
    local name = Util.SafeGet(gatePax, "DisplayName", "未知乘客")
    local armed = Util.SafeGet(gatePax, "bArmed", false) == true
    local bag = Util.SafeGet(gatePax, "BagKind", 0)
    local freight = Util.SafeGet(gatePax, "FreightLot", -1)
    local stage = Util.SafeGet(gatePax, "GateStage", 0)
    local fare = Util.SafeGet(gatePax, "FareOverride", 0)
    local warn = armed and "【高危持枪!】" or "安全"

    return {
        text = string.format("目标:%s (%s) | 阶段:%d 行李:%d 货位:%d 票价:%d | 违禁:%d",
            tostring(name), warn, stage, bag, freight, fare, contrabands),
        paxKey = paxKey,
        paxName = tostring(name),
        armed = armed,
        contrabands = contrabands,
        devices = devices,
    }
end

local function verifyGateTarget(actionLabel, expectedPaxKey)
    local okHost, auth, errRes = requireHost(actionLabel)
    if not okHost then return false, nil, nil, errRes end
    local crew = auth.crew
    if not Util.IsValid(crew) then
        return false, nil, nil, emit(Util.Result(false, "failed", "未找到本地操控角色"))
    end
    local pax = Util.SafeGet(auth.gs, "GatePax", nil)
    if not Util.IsValid(pax) then
        return false, nil, nil, emit(Util.Result(false, "failed", "当前登机口已无乘客，已刷新"))
    end
    local currentKey = Util.GetObjectKey(pax)
    if expectedPaxKey and expectedPaxKey ~= "" and currentKey ~= expectedPaxKey then
        local newName = Util.SafeGet(pax, "DisplayName", "新乘客")
        return false, nil, nil, emit(Util.Result(false, "conflict",
            string.format("登机口乘客已更换为「%s」，已刷新列表并取消对旧目标的操作", tostring(newName))))
    end
    return true, crew, pax, nil
end

function M.GateReject(expectedPaxKey)
    local ok, crew, pax, errRes = verifyGateTarget("拒绝登机", expectedPaxKey)
    if not ok then return errRes end
    local oldKey = Util.GetObjectKey(pax)
    local name = Util.SafeGet(pax, "DisplayName", "乘客")
    local sent = pcall(function() crew:ServerGateNo(pax) end)
    if not sent then
        return emit(Util.Result(false, "failed", "拒绝登机指令调用失败"))
    end
    queueRpcConfirm("拒绝乘客 " .. tostring(name), function()
        local gs = Util.GetGameState()
        local nowPax = gs and Util.SafeGet(gs, "GatePax", nil) or nil
        return not Util.IsValid(nowPax) or Util.GetObjectKey(nowPax) ~= oldKey
    end)
    return emit(Util.Result(true, "pending", string.format("已请求拒载「%s」，等待确认...", tostring(name))))
end

function M.GateToFreight(expectedPaxKey)
    local ok, crew, pax, errRes = verifyGateTarget("转为托运", expectedPaxKey)
    if not ok then return errRes end
    local oldKey = Util.GetObjectKey(pax)
    local name = Util.SafeGet(pax, "DisplayName", "乘客")
    local sent = pcall(function() crew:ServerGateFreight(pax) end)
    if not sent then
        return emit(Util.Result(false, "failed", "转托运指令调用失败"))
    end
    queueRpcConfirm("转托运 " .. tostring(name), function()
        local gs = Util.GetGameState()
        local nowPax = gs and Util.SafeGet(gs, "GatePax", nil) or nil
        return not Util.IsValid(nowPax) or Util.GetObjectKey(nowPax) ~= oldKey
    end)
    return emit(Util.Result(true, "pending", string.format("已请求将「%s」转托运，等待确认...", tostring(name))))
end

function M.SecureAllCargo()
    local okHost, _, errRes = requireHost("固定行李与货箱")
    if not okHost then return errRes end
    local list = nil
    pcall(function() list = FindAllOf("TJItem") end)
    local okCount, failCount, skipCount = 0, 0, 0
    if list then
        for _, item in ipairs(list) do
            if Util.IsValid(item) then
                local kind = Util.SafeGet(item, "Kind", 0)
                if Items.CARGO_WHITELIST[kind] then
                    local holder = Util.SafeGet(item, "Holder", nil)
                    if Util.IsValid(holder) or Util.SafeGet(item, "bSecured", false) == true then
                        skipCount = skipCount + 1
                    else
                        local wrote = Util.SafeSetVerified(item, "bSecured", true)
                        if wrote then
                            pcall(function() item:OnRep_Secured() end)
                            okCount = okCount + 1
                        else
                            failCount = failCount + 1
                        end
                    end
                end
            end
        end
    end
    if okCount == 0 and failCount == 0 then
        return emit(Util.Result(true, "skipped",
            string.format("无可固定的白名单行李/货箱 (已跳过手持或已固定 %d 件)", skipCount)))
    end
    return emit(Util.Result(failCount == 0, failCount == 0 and "ok" or "failed",
        string.format("固定行李货箱: 成功 %d, 跳过 %d, 失败 %d", okCount, skipCount, failCount)))
end

function M.RepairAllCrates()
    local okHost, _, errRes = requireHost("修复破损货箱")
    if not okHost then return errRes end
    local list = nil
    pcall(function() list = FindAllOf("TJItem") end)
    local okCount, failCount = 0, 0
    if list then
        for _, item in ipairs(list) do
            if Util.IsValid(item) and Util.SafeGet(item, "Kind", 0) == 26 then
                if Util.SafeSetVerified(item, "Kind", 25) then
                    pcall(function() item:OnRep_Kind() end)
                    okCount = okCount + 1
                else
                    failCount = failCount + 1
                end
            end
        end
    end
    if okCount == 0 and failCount == 0 then
        return emit(Util.Result(true, "skipped", "当前无破损易碎货箱"))
    end
    return emit(Util.Result(failCount == 0, failCount == 0 and "ok" or "failed",
        string.format("修复货箱: 成功 %d, 失败 %d", okCount, failCount)))
end

function M.TeleportTo(spotId, label)
    local okHost, _, errRes = requireHost("快捷传送")
    if not okHost then return errRes end
    local sent, err = Util.RunServerCheat("tp " .. tostring(spotId))
    if not sent then
        return emit(Util.Result(false, "failed", "传送发送失败: " .. tostring(err)))
    end
    return emit(Util.Result(true, "pending", string.format("已发送传送请求: %s", label or spotId)))
end

-- ============================================================================
-- 5. 角色移动、创造飞行、安全回舱与物理免疫（转发至 core/flight.lua）
-- ============================================================================

function M.CycleWalkMult()
    local res = Flight.CycleWalkMult()
    return emit(res)
end

function M.CycleFlyMult()
    local res = Flight.CycleFlyMult()
    return emit(res)
end

function M.CycleJumpMult()
    local res = Flight.CycleJumpMult()
    return emit(res)
end

function M.ToggleCreativeFly()
    local res = Flight.ToggleCreativeFly()
    return emit(res, Flight.State.creativeFly and "toggle:creativeFly" or nil, "创造飞行", "toggle")
end

function M.ToggleNoclip()
    local res = Flight.ToggleNoclip()
    return emit(res, Flight.State.noclip and "toggle:noclip" or nil, "穿墙无碰撞", "toggle")
end

function M.ReturnToCabin()
    local res = Flight.ReturnToCabin()
    return emit(res, res.ok and "action:return_cabin" or nil, "安全回舱", "action")
end

function M.BreakFree()
    local crew = Util.GetLocalCrew()
    if not Util.IsValid(crew) then
        return emit(Util.Result(false, "failed", "未找到本地角色"))
    end
    pcall(function() crew:ServerBreakFree() end)
    Util.SafeSet(crew, "CuffedUntil", 0.0)
    Util.SafeSet(crew, "bRagdoll", false)
    Util.SafeSet(crew, "bLost", false)
    return emit(Util.Result(true, "ok", "已解除摔倒/束缚状态"))
end

-- ============================================================================
-- 6. 道具生成器与导演冲突检测
-- ============================================================================

function M.SetSpawnBatch(count)
    if count == 1 or count == 3 or count == 5 then
        M.State.spawnCount = count
        return emit(Util.Result(true, "ok", string.format("生成数量已设为 %d 件", count)))
    end
    return emit(Util.Result(false, "failed", "仅支持 1/3/5 小批量生成"))
end

function M.SpawnItem(id, batchCount)
    local okHost, _, errRes = requireHost("生成道具")
    if not okHost then return errRes end
    local now = Util.Now()
    if (now - lastSpawnAt) < 0.35 then
        return emit(Util.Result(false, "skipped", "生成过于频繁，请稍候片刻再试"))
    end
    local targetId = tonumber(id or M.State.spawnItemId) or 1
    local count = math.max(1, math.min(5, tonumber(batchCount or M.State.spawnCount) or 1))
    M.State.spawnItemId = targetId

    local function countKind(k)
        local c = 0
        pcall(function()
            local list = FindAllOf("TJItem")
            if list then
                for _, it in ipairs(list) do
                    if Util.IsValid(it) and Util.SafeGet(it, "Kind", 0) == k then
                        c = c + 1
                    end
                end
            end
        end)
        return c
    end

    local before = countKind(targetId)
    local sentOk = 0
    for _ = 1, count do
        local sent = Util.RunServerCheat("give " .. tostring(targetId))
        if sent then sentOk = sentOk + 1 end
    end
    if sentOk == 0 then
        return emit(Util.Result(false, "failed", "生成道具指令发送失败"))
    end
    lastSpawnAt = now

    local name = Items.GetItemName(targetId)
    queueRpcConfirm(string.format("生成 %s x%d", name, count), function()
        return countKind(targetId) > before
    end)
    return emit(Util.Result(true, "pending",
        string.format("已请求生成 [%d] %s x%d，等待确认...", targetId, name, sentOk)),
        "item:" .. tostring(targetId), "道具:" .. name, "item")
end

function M.CheckDirectorConflicts(cmd)
    local ev = Items.DIRECTOR_BY_CMD[cmd]
    if not ev then
        return {}
    end
    local conflicts = {}
    for _, tKey in ipairs(ev.conflicts or {}) do
        if M.IsToggleOn(tKey) then
            table.insert(conflicts, { key = tKey, label = M.TOGGLE_LABELS[tKey] or tKey })
        end
    end
    return conflicts
end

function M.TriggerDirector(cmd, opts)
    opts = opts or {}
    local ev = Items.DIRECTOR_BY_CMD[cmd]
    local label = ev and ev.label or cmd
    local okHost, _, errRes = requireHost("导演事件(" .. label .. ")")
    if not okHost then return errRes end

    local conflicts = M.CheckDirectorConflicts(cmd)
    if #conflicts > 0 and not opts.pauseConflicts and not opts.force then
        local names = {}
        for _, c in ipairs(conflicts) do
            table.insert(names, c.label)
        end
        return emit(Util.Result(false, "conflict",
            string.format("「%s」与已开启的保护冲突: %s", label, table.concat(names, "、")),
            { cmd = cmd, label = label, conflicts = conflicts }))
    end

    if #conflicts > 0 and opts.pauseConflicts then
        for _, c in ipairs(conflicts) do
            M.SetToggle(c.key, false, { silent = true })
        end
    end

    local sent, err = Util.RunServerCheat(cmd)
    if not sent then
        return emit(Util.Result(false, "failed", string.format("触发「%s」失败: %s", label, tostring(err))))
    end
    local suffix = (#conflicts > 0 and opts.pauseConflicts) and "（已暂停对应冲突保护）" or ""
    return emit(Util.Result(true, "pending", string.format("已请求触发事件「%s」%s", label, suffix)),
        "director:" .. cmd, "导演:" .. label, "action")
end

-- ============================================================================
-- 7. 4 套可编辑预设（预览差异、冲突检查、仅改涉及项）
-- ============================================================================

function M.PreviewPreset(presetId)
    local preset = Prefs.GetPreset(presetId)
    if not preset then
        return nil
    end
    local toEnable, toDisable, conflicts = {}, {}, {}
    for k, targetVal in pairs(preset.toggles) do
        local curVal = M.IsToggleOn(k)
        if targetVal ~= curVal then
            local item = { key = k, label = M.TOGGLE_LABELS[k] or k }
            if targetVal then
                table.insert(toEnable, item)
                if HOST_TOGGLES[k] then
                    local auth = Util.GetAuthorityInfo()
                    if auth.isInGame and not auth.isHost then
                        table.insert(conflicts, item.label .. "（需房主）")
                    end
                end
            else
                table.insert(toDisable, item)
            end
        end
    end
    table.sort(toEnable, function(a, b) return a.label < b.label end)
    table.sort(toDisable, function(a, b) return a.label < b.label end)
    return {
        preset    = preset,
        toEnable  = toEnable,
        toDisable = toDisable,
        conflicts = conflicts,
    }
end

function M.ApplyPreset(presetId)
    local preview = M.PreviewPreset(presetId)
    if not preview then
        return emit(Util.Result(false, "failed", "未找到指定预设"))
    end
    local preset = preview.preset
    local okCount, failCount, skipCount = 0, 0, 0

    for k, targetVal in pairs(preset.toggles) do
        local cur = M.IsToggleOn(k)
        if cur == targetVal then
            skipCount = skipCount + 1
        else
            local r = M.SetToggle(k, targetVal, { silent = true })
            if r.ok then
                okCount = okCount + 1
            else
                failCount = failCount + 1
            end
        end
    end

    local msg = string.format("预设「%s」: 变更 %d 项, 未变 %d 项, 跳过/受限 %d 项",
        preset.name, okCount, skipCount, failCount)
    return emit(Util.Result(failCount == 0 or okCount > 0,
        failCount == 0 and "ok" or "conflict", msg),
        "preset:" .. presetId, "预设:" .. preset.name, "action")
end

function M.UpdatePresetToggle(presetId, toggleKey, value)
    local preset = Prefs.GetPreset(presetId)
    if not preset then
        return Util.Result(false, "failed", "未找到预设")
    end
    preset.toggles[toggleKey] = value
    Prefs.Save()
    return emit(Util.Result(true, "ok",
        string.format("已更新预设「%s」: %s -> %s", preset.name, M.TOGGLE_LABELS[toggleKey] or toggleKey,
            value == nil and "不改动" or (value and "开" or "关"))))
end

-- ============================================================================
-- 8. 状态摘要、跨局重置与周期 Tick
-- ============================================================================

function M.GetStatusSummary()
    local auth = Util.GetAuthorityInfo()
    if not auth.isInGame then
        return string.format("身份:%s | 进入机场或航班后可用", auth.roleLabel)
    end
    local gs = auth.gs
    local phase = Util.SafeGet(gs, "Phase", 0)
    local day = Util.SafeGet(gs, "Day", 1)
    local money = Util.SafeGet(gs, "Money", 0)
    local quotaEarned = Util.SafeGet(gs, "QuotaEarned", 0)
    local quota = Util.SafeGet(gs, "Quota", 0)
    local plane = Util.GetPlane(gs)

    local hullStr, fuelStr = "--", "--"
    if Util.IsValid(plane) then
        local f = Util.SafeGet(plane, "F", nil)
        if f ~= nil then
            hullStr = string.format("%.0f", tonumber(Util.SafeGet(f, "Hull", 0.0)) or 0.0)
            fuelStr = string.format("%.2f", tonumber(Util.SafeGet(f, "Fuel", 0.0)) or 0.0)
        end
    end

    local hazardCount = 0
    pcall(function()
        local list = FindAllOf("TJHazard")
        if list then hazardCount = #list end
    end)

    return string.format("[%s|%s] 第%d天 | $%d | 配额$%d/$%d\n耐久:%s | 燃油:%s | 灾害:%d",
        auth.roleLabel, Util.GetPhaseName(phase), day, money, quotaEarned, quota, hullStr, fuelStr, hazardCount)
end

function M.OnSessionChanged(newKey)
    -- 跨局清零一切活跃作弊开关与局内缓存，保留用户偏好与收藏
    for k in pairs(M.State.toggles) do
        M.State.toggles[k] = false
    end
    M.State.pendingRpcs = {}
    M.State.cache.frozenStartAt = nil
    M.State.cache.frozenTurnAt = nil
    M.State.cache.shopOriginalPrice = {}
    M.State.cache.patienceOriginals = {}
    M.State.cache.farGrabOriginal = nil
    M.State.sessionKey = newKey or ""
    Flight.ResetForNewSession()
    Util.Log("检测到切换对局/地图，已重置活跃作弊开关并保留偏好")
end

local function processPendingRpcs()
    local list = M.State.pendingRpcs
    for i = #list, 1, -1 do
        local item = list[i]
        local confirmed = false
        pcall(function() confirmed = item.checkFn() == true end)
        if confirmed then
            table.remove(list, i)
            emit(Util.Result(true, "ok", string.format("%s: 已确认生效", item.desc)))
        else
            item.ticksLeft = item.ticksLeft - 1
            if item.ticksLeft <= 0 then
                table.remove(list, i)
                emit(Util.Result(false, "failed", string.format("%s: 超时未收到游戏确认（未重复发送）", item.desc)))
            end
        end
    end
end

function M.Tick()
    processPendingRpcs()

    local auth = Util.GetAuthorityInfo()
    local t = M.State.toggles

    if auth.isInGame and auth.isHost then
        local gs = auth.gs
        if t.infMoney and Util.SafeGet(gs, "Money", 0) < 99999 then
            Util.SafeSet(gs, "Money", 99999)
        end
        if t.noQuotaStress then
            local quota = Util.SafeGet(gs, "Quota", 0)
            if quota > Util.SafeGet(gs, "QuotaEarned", 0) then
                Util.SafeSet(gs, "QuotaEarned", quota)
            end
        end
        if t.lockFiveStars then
            Util.SafeSet(gs, "ResultStars", 5)
            Util.SafeSet(gs, "bFired", false)
        end
        if t.freezeTimers then
            if M.State.cache.frozenStartAt and Util.SafeGet(gs, "StartAt", 0.0) > 0 then
                Util.SafeSet(gs, "StartAt", M.State.cache.frozenStartAt)
            end
            if M.State.cache.frozenTurnAt and Util.SafeGet(gs, "TurnAt", 0.0) > 0 then
                Util.SafeSet(gs, "TurnAt", M.State.cache.frozenTurnAt)
            end
        end

        local plane, f = getFlightStruct()
        if plane and f then
            if t.godPlane then
                local h = Util.SafeGet(f, "Hull", 100.0)
                if type(h) == "number" and h > M.State.cache.maxHull then
                    M.State.cache.maxHull = h
                end
                Util.SafeSet(f, "Hull", M.State.cache.maxHull)
                Util.SafeSet(f, "bEng0", true)
                Util.SafeSet(f, "bEng1", true)
                Util.SafeSet(f, "bPower", true)
                Util.SafeSet(f, "bStall", false)
                Util.SafeSet(f, "bCrashed", false)
                Util.SafeSet(f, "bDitched", false)
                Util.SafeSet(f, "bGpws", false)
                if Util.SafeGet(plane, "WindowBroken", 0) ~= 0 then
                    Util.SafeSet(plane, "WindowBroken", 0)
                    pcall(function() plane:OnRep_Windows() end)
                end
            end
            if t.infFuel then
                local fl = Util.SafeGet(f, "Fuel", 0.0)
                if type(fl) == "number" and fl > M.State.cache.maxFuel then
                    M.State.cache.maxFuel = fl
                end
                Util.SafeSet(f, "Fuel", M.State.cache.maxFuel)
            end
            if t.autoDeice then
                Util.SafeSet(f, "IceL", 0.0)
                Util.SafeSet(f, "IceR", 0.0)
            end
            if t.calmWeather then
                Util.SafeSet(f, "Turb", 0.0)
                Util.SafeSet(f, "Weather", 0)
                Util.SafeSet(f, "WeatherPower", 0.0)
                Util.SafeSet(f, "GLoad", 1.0)
                Util.SafeSet(f, "GFeel", 0.0)
                Util.SafeSet(f, "bSmooth", true)
            end
            if t.fastFlight then
                local airborne = Util.SafeGet(f, "bAirborne", false)
                local destX = Util.SafeGet(f, "DestX", 0.0)
                local curX = Util.SafeGet(f, "X", 0.0)
                if airborne and type(destX) == "number" and destX > 0 and curX < destX * 0.94 then
                    local step = math.max(150.0, destX * 0.012)
                    Util.SafeSet(f, "X", math.min(destX * 0.94, curX + step))
                    Util.SafeSet(f, "bBoost", true)
                end
            end
        end

        if t.autoClearHazards then
            clearHazardsWithCount(nil)
        elseif t.noVomitOrChaos then
            clearHazardsWithCount({ [3] = true, [4] = true })
        end

        if t.maxSatisfaction or t.infPatience or t.noVomitOrChaos or t.keepSeated then
            local phase = Util.SafeGet(gs, "Phase", 0)
            local inFlight = (phase == 2 or phase == 3 or phase == 4)
            pcall(function()
                local paxList = FindAllOf("TJPassenger")
                if not paxList then return end
                for _, pax in ipairs(paxList) do
                    if Util.IsValid(pax) then
                        local paxKey = Util.GetObjectKey(pax)
                        if t.maxSatisfaction then
                            local sat = Util.SafeGet(pax, "Satisfaction", 1.0)
                            if type(sat) == "number" and sat > 1.5 and sat > M.State.cache.maxSat then
                                M.State.cache.maxSat = 100.0
                            end
                            Util.SafeSet(pax, "Satisfaction", M.State.cache.maxSat)
                            Util.SafeSet(pax, "Mood", 1)
                        end
                        if t.infPatience then
                            local need = Util.SafeGet(pax, "Need", 0)
                            local needStart = Util.SafeGet(pax, "NeedStart", 0.0)
                            if need ~= 0 then
                                local saved = M.State.cache.patienceOriginals[paxKey]
                                if not saved or saved.need ~= need or saved.needStart ~= needStart then
                                    M.State.cache.patienceOriginals[paxKey] = {
                                        pax = pax, need = need, needStart = needStart,
                                        origDeadline = Util.SafeGet(pax, "NeedDeadline", needStart + 30.0),
                                    }
                                end
                                Util.SafeSet(pax, "NeedDeadline", needStart + 9999.0)
                            else
                                M.State.cache.patienceOriginals[paxKey] = nil
                            end
                        end
                        if t.noVomitOrChaos then
                            local mood = Util.SafeGet(pax, "Mood", 0)
                            if mood == 2 or mood == 3 or mood == 4 then Util.SafeSet(pax, "Mood", 1) end
                            local act = Util.SafeGet(pax, "Action", 0)
                            if act == 10 or act == 11 or act == 12 or act == 15 then Util.SafeSet(pax, "Action", 0) end
                            Util.SafeSet(pax, "bArmed", false)
                        end
                        if t.keepSeated and inFlight and Util.SafeGet(pax, "PState", 0) == 4 then
                            Util.SafeSet(pax, "PState", 3)
                        end
                    end
                end
            end)
        end

        if t.freeShop or t.instantGalley then
            pcall(function()
                local stations = FindAllOf("TJStation")
                if not stations then return end
                for _, st in ipairs(stations) do
                    if Util.IsValid(st) then
                        local kind = Util.SafeGet(st, "Kind", 0)
                        if t.freeShop and kind == 25 then
                            local sKey = Util.GetObjectKey(st)
                            local p = Util.SafeGet(st, "Price", 0)
                            if not M.State.cache.shopOriginalPrice[sKey] then
                                M.State.cache.shopOriginalPrice[sKey] = { obj = st, price = p }
                            end
                            if p ~= 0 then
                                Util.SafeSet(st, "Price", 0)
                            end
                        end
                        if t.instantGalley and (kind == 11 or kind == 14 or kind == 28) then
                            if (tonumber(Util.SafeGet(st, "Timer", 0.0)) or 0.0) > 0.0 then
                                Util.SafeSet(st, "Timer", 0.0)
                            end
                            local pr = tonumber(Util.SafeGet(st, "Progress", 0.0)) or 0.0
                            if pr > 0.0 and pr < 1.0 then
                                Util.SafeSet(st, "Progress", 1.0)
                            end
                        end
                    end
                end
            end)
        end

        if t.infToolCharge then
            pcall(function()
                local items = FindAllOf("TJItem")
                if not items then return end
                for _, it in ipairs(items) do
                    if Util.IsValid(it) then
                        local ch = tonumber(Util.SafeGet(it, "Charge", 1.0)) or 1.0
                        if ch < 1.0 then Util.SafeSet(it, "Charge", 1.0) end
                        if Util.SafeGet(it, "Kind", 0) == 7 then
                            Util.SafeSet(it, "Kind", 6)
                            pcall(function() it:OnRep_Kind() end)
                        end
                    end
                end
            end)
        end
    end

    -- 本地角色维持
    if auth.hasLocalCrew then
        if Flight.GetWalkMult() ~= 1.0 or Flight.GetJumpMult() ~= 1.0 then
            Flight.ApplyWalkParams()
        end
        if t.noRagdoll then
            Util.SafeSet(auth.crew, "bRagdoll", false)
            Util.SafeSet(auth.crew, "bLost", false)
            Util.SafeSet(auth.crew, "CuffedUntil", 0.0)
        end
    end
end

return M
