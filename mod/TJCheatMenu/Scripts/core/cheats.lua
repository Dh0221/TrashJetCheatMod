-- core/cheats.lua: 6 大类作弊功能实现与 Tick 状态维持
local Util = require("core.util")
local Items = require("core.items")

local M = {}

local SPEED_STEPS = { 1.0, 1.5, 2.0, 3.0, 5.0 }
local JUMP_STEPS  = { 1.0, 1.5, 2.0, 3.0 }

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
        -- 5. 角色移动
        creativeFly  = false,
        doubleTapFly = true,
        noclip       = false,
        noRagdoll    = false,
        farGrab      = false,
    },
    speedIdx    = 1,
    jumpIdx     = 1,
    spawnItemId = 1,
    lastMsg     = "就绪: 按 F8 或 Insert 打开/隐藏面板",
    cache = {
        maxHull       = 100.0,
        maxFuel       = 1.0,
        maxSat        = 1.0,
        baseWalkSpeed = nil,
        baseJumpZ     = nil,
        baseAccel     = nil,
        baseGravity   = nil,
        baseBraking   = nil,
        lastFlyTick   = nil,
        frozenStartAt = nil,
        frozenTurnAt  = nil,
    },
}

local function setMsg(msg)
    M.State.lastMsg = tostring(msg)
    Util.Log(msg)
end

function M.GetSpeedMult()
    return SPEED_STEPS[M.State.speedIdx] or 1.0
end

function M.GetJumpMult()
    return JUMP_STEPS[M.State.jumpIdx] or 1.0
end

--- 通用布尔开关切换
function M.Toggle(key, label)
    local cur = M.State.toggles[key] == true
    local nextVal = not cur
    M.State.toggles[key] = nextVal

    -- 特殊开关切换时的初始化/还原处理
    if key == "freezeTimers" then
        local gs = Util.GetGameState()
        if nextVal and gs then
            M.State.cache.frozenStartAt = Util.SafeGet(gs, "StartAt", nil)
            M.State.cache.frozenTurnAt  = Util.SafeGet(gs, "TurnAt", nil)
        else
            M.State.cache.frozenStartAt = nil
            M.State.cache.frozenTurnAt  = nil
        end
    elseif key == "farGrab" then
        local crew = Util.GetLocalCrew()
        if Util.IsValid(crew) then
            pcall(function()
                crew:ServerHoldDist(nextVal and 1200.0 or 180.0)
            end)
        end
    elseif key == "creativeFly" then
        M.ApplyCreativeFly(nextVal)
    elseif key == "noclip" then
        M.ApplyNoclip(nextVal)
    end

    setMsg(string.format("%s: %s", label or key, nextVal and "已开启" or "已关闭"))
    return nextVal
end

-- ============================================================================
-- 1. 经济与进度类
-- ============================================================================

function M.AddMoney(delta)
    local gs = Util.GetGameState()
    if not Util.IsValid(gs) then
        setMsg("未进入局内（找不到 TJGameState）")
        return false
    end
    local cur = Util.SafeGet(gs, "Money", 0)
    local target = math.max(0, cur + delta)
    Util.SafeSet(gs, "Money", target)
    setMsg(string.format("资金已调整: $%d -> $%d", cur, target))
    return true
end

function M.CompleteQuota()
    local gs = Util.GetGameState()
    if not Util.IsValid(gs) then
        setMsg("未进入局内（找不到 TJGameState）")
        return false
    end
    local quota = Util.SafeGet(gs, "Quota", 0)
    local earned = Util.SafeGet(gs, "QuotaEarned", 0)
    if quota > earned then
        Util.SafeSet(gs, "QuotaEarned", quota)
        setMsg(string.format("已完成本期配额: $%d / $%d", quota, quota))
    else
        setMsg(string.format("配额已达标: $%d / $%d", earned, quota))
    end
    return true
end

function M.AddFlights(n)
    local gs = Util.GetGameState()
    if not Util.IsValid(gs) then
        setMsg("未进入局内（找不到 TJGameState）")
        return false
    end
    local cur = Util.SafeGet(gs, "FlightsLeft", 0)
    local target = math.max(0, cur + n)
    Util.SafeSet(gs, "FlightsLeft", target)
    setMsg(string.format("剩余航班数: %d -> %d", cur, target))
    return true
end

function M.UnlockAllUpgrades()
    local gs = Util.GetGameState()
    if not Util.IsValid(gs) then
        setMsg("未进入局内（找不到 TJGameState）")
        return false
    end
    Util.SafeSet(gs, "Upgrades", 255)
    setMsg("已解锁全部设备升级 (救援线保持独立控制)")
    return true
end

function M.SetRescueLines(count)
    local gs = Util.GetGameState()
    if not Util.IsValid(gs) then
        setMsg("未进入局内（找不到 TJGameState）")
        return false
    end
    Util.SafeSet(gs, "RescueLines", count)
    if count <= 0 then
        setMsg("救援线已清空 (0 条): 走出机外不会被拉回厕所门口")
    else
        setMsg(string.format("救援线已设为 %d 条", count))
    end
    return true
end

function M.NextDay()
    local ok, err = Util.RunServerCheat("nextday")
    setMsg(ok and "已执行: 跳至下一天" or ("跳天失败: " .. tostring(err)))
    return ok
end

function M.GoResults()
    local ok, err = Util.RunServerCheat("results")
    setMsg(ok and "已执行: 立即进入结算" or ("结算失败: " .. tostring(err)))
    return ok
end

-- ============================================================================
-- 2. 飞机安全与飞行控制类
-- ============================================================================

local function repairFlightStruct(plane, opts)
    if not Util.IsValid(plane) then
        return false
    end
    local f = Util.SafeGet(plane, "F", nil)
    if f == nil then
        return false
    end

    if opts.hull then
        local h = Util.SafeGet(f, "Hull", 0.0)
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

        local wb = Util.SafeGet(plane, "WindowBroken", 0)
        if wb ~= 0 then
            Util.SafeSet(plane, "WindowBroken", 0)
            pcall(function()
                plane:OnRep_Windows()
            end)
        end
    end

    if opts.fuel then
        local fl = Util.SafeGet(f, "Fuel", 0.0)
        if type(fl) == "number" and fl > M.State.cache.maxFuel then
            M.State.cache.maxFuel = fl
        end
        Util.SafeSet(f, "Fuel", M.State.cache.maxFuel)
    end

    if opts.deice then
        Util.SafeSet(f, "IceL", 0.0)
        Util.SafeSet(f, "IceR", 0.0)
    end

    if opts.calm then
        Util.SafeSet(f, "Turb", 0.0)
        Util.SafeSet(f, "Weather", 0)
        Util.SafeSet(f, "WeatherPower", 0.0)
        Util.SafeSet(f, "GLoad", 1.0)
        Util.SafeSet(f, "GFeel", 0.0)
        Util.SafeSet(f, "bSmooth", true)
    end
    return true
end

local function clearHazards(onlyKinds)
    local list = nil
    pcall(function()
        list = FindAllOf("TJHazard")
    end)
    if not list then
        return 0
    end
    local count = 0
    for _, h in ipairs(list) do
        if Util.IsValid(h) then
            local k = Util.SafeGet(h, "Kind", -1)
            if onlyKinds == nil or onlyKinds[k] then
                Util.SafeSet(h, "Level", 0.0)
                Util.SafeSet(h, "Progress", 1.0)
                pcall(function()
                    h:K2_DestroyActor()
                end)
                count = count + 1
            end
        end
    end
    return count
end

function M.FixAllNow()
    local plane = Util.GetPlane()
    local repaired = repairFlightStruct(plane, { hull = true, fuel = true, deice = true, calm = true })
    local cleared = clearHazards(nil)
    Util.RunServerCheat("calm")
    setMsg(string.format("一键全修完成: 清除灾害 %d 处, 飞机状态%s", cleared, repaired and "已满修复" or "未找到飞机"))
    return true
end

function M.SkipToApproach()
    local plane = Util.GetPlane()
    if not Util.IsValid(plane) then
        setMsg("未找到飞机实例")
        return false
    end
    local f = Util.SafeGet(plane, "F", nil)
    local destX = Util.SafeGet(f, "DestX", 0.0)
    if type(destX) == "number" and destX > 0 then
        Util.SafeSet(f, "X", destX * 0.92)
        setMsg("已将航程推进至 92% 进近阶段")
        return true
    end
    setMsg("当前未在飞行航程中 (DestX <= 0)")
    return false
end

function M.ForceFly()
    local ok, err = Util.RunServerCheat("fly")
    setMsg(ok and "已执行: 强制起飞/巡航" or ("指令失败: " .. tostring(err)))
    return ok
end

function M.ForceBoard()
    local ok, err = Util.RunServerCheat("board")
    setMsg(ok and "已执行: 开始登机" or ("指令失败: " .. tostring(err)))
    return ok
end

-- ============================================================================
-- 3. 客舱服务与乘客类
-- ============================================================================

function M.CleanAllTrash()
    local list = nil
    pcall(function()
        list = FindAllOf("TJItem")
    end)
    local removed = 0
    if list then
        for _, item in ipairs(list) do
            if Util.IsValid(item) then
                local kind = Util.SafeGet(item, "Kind", 0)
                if Items.TRASH_ITEM_SET[kind] then
                    pcall(function()
                        item:K2_DestroyActor()
                    end)
                    removed = removed + 1
                end
            end
        end
    end
    local puddles = clearHazards({ [3] = true, [4] = true })
    setMsg(string.format("客舱清理完成: 清除垃圾 %d 件, 呕吐/积水 %d 处", removed, puddles))
    return removed + puddles
end

function M.SatisfyAllAndClean()
    local paxList = nil
    pcall(function()
        paxList = FindAllOf("TJPassenger")
    end)
    local count = 0
    if paxList then
        for _, pax in ipairs(paxList) do
            if Util.IsValid(pax) then
                local sat = Util.SafeGet(pax, "Satisfaction", 1.0)
                if type(sat) == "number" and sat > 1.5 and sat > M.State.cache.maxSat then
                    M.State.cache.maxSat = 100.0
                end
                Util.SafeSet(pax, "Need", 0)
                Util.SafeSet(pax, "Mood", 1)
                Util.SafeSet(pax, "Satisfaction", M.State.cache.maxSat)
                Util.SafeSet(pax, "bArmed", false)
                Util.SafeSet(pax, "Action", 0)
                count = count + 1
            end
        end
    end
    local cleaned = M.CleanAllTrash()
    setMsg(string.format("一键客舱全清: 满足 %d 名乘客并清理 %d 处垃圾/污渍", count, cleaned))
    return true
end

-- ============================================================================
-- 4. 地勤、安检与行李类
-- ============================================================================

function M.GetGateIntel()
    local gs = Util.GetGameState()
    local contrabands = 0
    local devices = 0
    pcall(function()
        local items = FindAllOf("TJItem")
        if items then
            for _, it in ipairs(items) do
                if Util.IsValid(it) then
                    local k = Util.SafeGet(it, "Kind", 0)
                    if k == 38 then
                        contrabands = contrabands + 1
                    elseif k == 37 then
                        devices = devices + 1
                    end
                end
            end
        end
    end)

    if not Util.IsValid(gs) then
        return string.format("安检透视: 未进入机场 | 场上违禁品:%d 装置:%d", contrabands, devices)
    end

    local gatePax = Util.SafeGet(gs, "GatePax", nil)
    if not Util.IsValid(gatePax) then
        return string.format("登机口空闲 | 场上违禁品:%d 可疑装置:%d", contrabands, devices)
    end

    local name = Util.SafeGet(gatePax, "DisplayName", "未知乘客")
    local armed = Util.SafeGet(gatePax, "bArmed", false)
    local bag = Util.SafeGet(gatePax, "BagKind", 0)
    local freight = Util.SafeGet(gatePax, "FreightLot", -1)
    local stage = Util.SafeGet(gatePax, "GateStage", 0)
    local fare = Util.SafeGet(gatePax, "FareOverride", 0)
    local warn = armed and "【高危持枪!】" or "安全"

    return string.format(
        "当前乘客:%s (%s) | 阶段:%d 行李:%d 货位:%d 票价:%d | 违禁:%d",
        tostring(name), warn, stage, bag, freight, fare, contrabands
    )
end

function M.GateReject()
    local gs = Util.GetGameState()
    local crew = Util.GetLocalCrew()
    local pax = gs and Util.SafeGet(gs, "GatePax", nil) or nil
    if not (Util.IsValid(crew) and Util.IsValid(pax)) then
        setMsg("当前登机口没有可拒载乘客")
        return false
    end
    local ok = pcall(function()
        crew:ServerGateNo(pax)
    end)
    setMsg(ok and "已执行: 拒绝该乘客登机" or "拒载调用失败")
    return ok
end

function M.GateToFreight()
    local gs = Util.GetGameState()
    local crew = Util.GetLocalCrew()
    local pax = gs and Util.SafeGet(gs, "GatePax", nil) or nil
    if not (Util.IsValid(crew) and Util.IsValid(pax)) then
        setMsg("当前登机口没有可转运乘客")
        return false
    end
    local ok = pcall(function()
        crew:ServerGateFreight(pax)
    end)
    setMsg(ok and "已执行: 行李/乘客转托运" or "转运调用失败")
    return ok
end

function M.SecureAllCargo()
    local list = nil
    pcall(function()
        list = FindAllOf("TJItem")
    end)
    local count = 0
    if list then
        for _, item in ipairs(list) do
            if Util.IsValid(item) then
                local holder = Util.SafeGet(item, "Holder", nil)
                local kind = Util.SafeGet(item, "Kind", 0)
                if not Util.IsValid(holder) and kind >= 20 and kind <= 42 then
                    Util.SafeSet(item, "bSecured", true)
                    pcall(function()
                        item:OnRep_Secured()
                    end)
                    count = count + 1
                end
            end
        end
    end
    setMsg(string.format("已一键固定 %d 件行李与货箱", count))
    return count
end

function M.RepairAllCrates()
    local list = nil
    pcall(function()
        list = FindAllOf("TJItem")
    end)
    local count = 0
    if list then
        for _, item in ipairs(list) do
            if Util.IsValid(item) and Util.SafeGet(item, "Kind", 0) == 26 then
                Util.SafeSet(item, "Kind", 25)
                pcall(function()
                    item:OnRep_Kind()
                end)
                count = count + 1
            end
        end
    end
    setMsg(string.format("已修复 %d 个破损易碎货箱", count))
    return count
end

function M.TeleportTo(spotId, label)
    local ok, err = Util.RunServerCheat("tp " .. tostring(spotId))
    setMsg(ok and ("已执行: " .. (label or spotId)) or ("传送失败: " .. tostring(err)))
    return ok
end

-- ============================================================================
-- 5. 角色移动与物理类
-- ============================================================================

local function applyMoveParams()
    local crew = Util.GetLocalCrew()
    local mc = Util.GetMoveComp(crew)
    if not Util.IsValid(mc) then
        return
    end
    local speedMult = M.GetSpeedMult()
    local jumpMult = M.GetJumpMult()

    local curSpeed = Util.SafeGet(mc, "MaxWalkSpeed", 500.0)
    local curJump = Util.SafeGet(mc, "JumpZVelocity", 420.0)
    local curAccel = Util.SafeGet(mc, "MaxAcceleration", 2048.0)

    if M.State.cache.baseWalkSpeed == nil then
        if speedMult == 1.0 and type(curSpeed) == "number" and curSpeed >= 150.0 and curSpeed <= 900.0 then
            M.State.cache.baseWalkSpeed = curSpeed
        else
            M.State.cache.baseWalkSpeed = 500.0
        end
    end
    if M.State.cache.baseJumpZ == nil then
        if jumpMult == 1.0 and type(curJump) == "number" and curJump >= 150.0 and curJump <= 900.0 then
            M.State.cache.baseJumpZ = curJump
        else
            M.State.cache.baseJumpZ = 420.0
        end
    end
    if M.State.cache.baseAccel == nil then
        if speedMult == 1.0 and type(curAccel) == "number" and curAccel >= 400.0 and curAccel <= 5000.0 then
            M.State.cache.baseAccel = curAccel
        else
            M.State.cache.baseAccel = 2048.0
        end
    end

    if speedMult ~= 1.0 or M.State.cache.baseWalkSpeed ~= nil then
        Util.SafeSet(mc, "MaxWalkSpeed", M.State.cache.baseWalkSpeed * speedMult)
        Util.SafeSet(mc, "MaxAcceleration", M.State.cache.baseAccel * math.max(1.0, speedMult))
        Util.SafeSet(mc, "MaxFlySpeed", 1200.0 * speedMult)
    end
    if jumpMult ~= 1.0 or M.State.cache.baseJumpZ ~= nil then
        Util.SafeSet(mc, "JumpZVelocity", M.State.cache.baseJumpZ * jumpMult)
    end
end

function M.CycleSpeedMult()
    M.State.speedIdx = (M.State.speedIdx % #SPEED_STEPS) + 1
    applyMoveParams()
    local val = M.GetSpeedMult()
    setMsg(string.format("移动速度倍率: %.1fx", val))
    return val
end

function M.CycleJumpMult()
    M.State.jumpIdx = (M.State.jumpIdx % #JUMP_STEPS) + 1
    applyMoveParams()
    local val = M.GetJumpMult()
    setMsg(string.format("跳跃高度倍率: %.1fx", val))
    return val
end

local function isKeyDown(pc, keyName)
    local down = false
    pcall(function()
        down = pc:IsInputKeyDown({ KeyName = FName(keyName) }) == true
    end)
    return down
end

function M.ApplyCreativeFly(on)
    local crew = Util.GetLocalCrew()
    local mc = Util.GetMoveComp(crew)
    if not Util.IsValid(crew) or not Util.IsValid(mc) then
        return false
    end
    if on then
        if M.State.cache.baseGravity == nil then
            M.State.cache.baseGravity = Util.SafeGet(mc, "GravityScale", 1.0)
        end
        if M.State.cache.baseBraking == nil then
            M.State.cache.baseBraking = Util.SafeGet(mc, "BrakingDecelerationFlying", 0.0)
        end
        pcall(function()
            mc:SetMovementMode(5, 0) -- MOVE_Flying
        end)
        Util.SafeSet(mc, "GravityScale", 0.0)
        Util.SafeSet(mc, "BrakingDecelerationFlying", 4000.0)
        Util.SafeSet(mc, "MaxFlySpeed", 700.0 * M.GetSpeedMult())
        M.State.cache.lastFlyTick = Util.Now()
        pcall(function()
            crew:SetActorEnableCollision(not M.State.toggles.noclip)
        end)
    else
        Util.SafeSet(mc, "GravityScale", M.State.cache.baseGravity or 1.0)
        Util.SafeSet(mc, "BrakingDecelerationFlying", M.State.cache.baseBraking or 0.0)
        pcall(function()
            mc:SetMovementMode(1, 0) -- MOVE_Walking
        end)
        M.State.cache.lastFlyTick = nil
        if not M.State.toggles.noclip then
            pcall(function()
                crew:SetActorEnableCollision(true)
            end)
        end
    end
    return true
end

function M.ApplyNoclip(on)
    local crew = Util.GetLocalCrew()
    if on and not M.State.toggles.creativeFly then
        M.State.toggles.creativeFly = true
        M.ApplyCreativeFly(true)
    end
    if Util.IsValid(crew) then
        pcall(function()
            crew:SetActorEnableCollision(not on)
        end)
    end
    return true
end

function M.ToggleCreativeFly()
    return M.Toggle("creativeFly", "创造模式飞行")
end

function M.ToggleNoclip()
    return M.Toggle("noclip", "穿墙无碰撞 (Noclip)")
end

--- 《我的世界》创造模式飞行高频驱动: WASD 水平视角移动, 空格上升, Shift/Ctrl 下降, 松键悬停
function M.TickFlight()
    if not M.State.toggles.creativeFly then
        return
    end
    local pc = Util.GetLocalPC()
    local crew = Util.GetLocalCrew(pc)
    local mc = Util.GetMoveComp(crew)
    if not Util.IsValid(pc) or not Util.IsValid(crew) or not Util.IsValid(mc) then
        return
    end

    local now = Util.Now()
    local dt = 0.025
    if M.State.cache.lastFlyTick then
        dt = math.min(0.1, math.max(0.005, now - M.State.cache.lastFlyTick))
    end
    M.State.cache.lastFlyTick = now

    pcall(function()
        mc:SetMovementMode(5, 0)
    end)
    Util.SafeSet(mc, "GravityScale", 0.0)
    Util.SafeSet(mc, "BrakingDecelerationFlying", 4000.0)

    local yawDeg = 0.0
    pcall(function()
        local rot = pc:GetControlRotation()
        if rot and type(rot.Yaw) == "number" then
            yawDeg = rot.Yaw
        end
    end)
    local rad = math.rad(yawDeg)
    local fx = math.cos(rad)
    local fy = math.sin(rad)
    local rx = -fy
    local ry = fx

    local fwd = (isKeyDown(pc, "W") and 1.0 or 0.0) - (isKeyDown(pc, "S") and 1.0 or 0.0)
    local right = (isKeyDown(pc, "D") and 1.0 or 0.0) - (isKeyDown(pc, "A") and 1.0 or 0.0)
    local up = (isKeyDown(pc, "SpaceBar") and 1.0 or 0.0)
        - ((isKeyDown(pc, "LeftShift") or isKeyDown(pc, "LeftControl")) and 1.0 or 0.0)

    local hx = fx * fwd + rx * right
    local hy = fy * fwd + ry * right
    local hLen = math.sqrt(hx * hx + hy * hy)
    if hLen > 0.001 then
        hx = hx / hLen
        hy = hy / hLen
    end

    local speedMult = M.GetSpeedMult()
    local vx = hx * 650.0 * speedMult
    local vy = hy * 650.0 * speedMult
    local vz = up * 520.0 * speedMult

    Util.SafeSet(mc, "Velocity", { X = vx, Y = vy, Z = vz })

    if M.State.toggles.noclip and (math.abs(vx) > 0.1 or math.abs(vy) > 0.1 or math.abs(vz) > 0.1) then
        pcall(function()
            local loc = crew:K2_GetActorLocation()
            if loc then
                crew:K2_SetActorLocation({
                    X = loc.X + vx * dt,
                    Y = loc.Y + vy * dt,
                    Z = loc.Z + vz * dt,
                }, false, {}, true)
            end
        end)
    end
end

function M.BreakFree()
    local crew = Util.GetLocalCrew()
    if not Util.IsValid(crew) then
        setMsg("未找到本地角色")
        return false
    end
    pcall(function()
        crew:ServerBreakFree()
    end)
    Util.SafeSet(crew, "CuffedUntil", 0.0)
    Util.SafeSet(crew, "bRagdoll", false)
    Util.SafeSet(crew, "bLost", false)
    setMsg("已解除摔倒/束缚状态")
    return true
end

-- ============================================================================
-- 6. 导演、刷物与整活类
-- ============================================================================

function M.StepSpawnItem(delta)
    local nextId = M.State.spawnItemId + delta
    if nextId < 1 then
        nextId = Items.MAX_ITEM_ID
    elseif nextId > Items.MAX_ITEM_ID then
        nextId = 1
    end
    M.State.spawnItemId = nextId
    return nextId
end

function M.SpawnItem(id)
    local targetId = id or M.State.spawnItemId
    local ok, err = Util.RunServerCheat("give " .. tostring(targetId))
    local name = Items.GetItemName(targetId)
    setMsg(ok and string.format("已生成道具: [%d] %s", targetId, name) or ("刷物失败: " .. tostring(err)))
    return ok
end

function M.TriggerDirector(cmd, label)
    local ok, err = Util.RunServerCheat(cmd)
    setMsg(ok and ("已触发导演事件: " .. (label or cmd)) or ("触发失败: " .. tostring(err)))
    return ok
end

-- ============================================================================
-- 状态仪表盘摘要与 200ms 维持循环
-- ============================================================================

function M.GetStatusSummary()
    local gs = Util.GetGameState()
    if not Util.IsValid(gs) then
        return "状态: 处于主菜单或加载中 | 进入机场/航班后实时数据可用"
    end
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
            local hull = Util.SafeGet(f, "Hull", 0.0)
            local fuel = Util.SafeGet(f, "Fuel", 0.0)
            hullStr = string.format("%.2f", tonumber(hull) or 0.0)
            fuelStr = string.format("%.2f", tonumber(fuel) or 0.0)
        end
    end

    local hazardCount = 0
    pcall(function()
        local list = FindAllOf("TJHazard")
        if list then
            hazardCount = #list
        end
    end)

    return string.format(
        "[%s] 第%d天 | 资金:$%d | 配额:$%d/$%d | 耐久:%s 燃油:%s | 灾害:%d",
        Util.GetPhaseName(phase), day, money, quotaEarned, quota, hullStr, fuelStr, hazardCount
    )
end

function M.Tick()
    local t = M.State.toggles
    local gs = Util.GetGameState()

    -- 1. 经济与进度维持
    if Util.IsValid(gs) then
        if t.infMoney then
            local cur = Util.SafeGet(gs, "Money", 0)
            if cur < 99999 then
                Util.SafeSet(gs, "Money", 99999)
            end
        end
        if t.noQuotaStress then
            local quota = Util.SafeGet(gs, "Quota", 0)
            local earned = Util.SafeGet(gs, "QuotaEarned", 0)
            if quota > earned then
                Util.SafeSet(gs, "QuotaEarned", quota)
            end
        end
        if t.lockFiveStars then
            Util.SafeSet(gs, "ResultStars", 5)
            Util.SafeSet(gs, "bFired", false)
        end
        if t.freezeTimers then
            local st = Util.SafeGet(gs, "StartAt", 0.0)
            local tn = Util.SafeGet(gs, "TurnAt", 0.0)
            if M.State.cache.frozenStartAt and st > 0 then
                Util.SafeSet(gs, "StartAt", M.State.cache.frozenStartAt)
            end
            if M.State.cache.frozenTurnAt and tn > 0 then
                Util.SafeSet(gs, "TurnAt", M.State.cache.frozenTurnAt)
            end
        end
    end

    -- 2. 飞机安全与飞行维持
    local plane = Util.GetPlane(gs)
    if Util.IsValid(plane) then
        if t.godPlane or t.infFuel or t.autoDeice or t.calmWeather then
            repairFlightStruct(plane, {
                hull  = t.godPlane,
                fuel  = t.infFuel,
                deice = t.autoDeice,
                calm  = t.calmWeather,
            })
        end
        if t.fastFlight then
            local f = Util.SafeGet(plane, "F", nil)
            if f ~= nil then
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
    end

    if t.autoClearHazards then
        clearHazards(nil)
    elseif t.noVomitOrChaos then
        clearHazards({ [3] = true, [4] = true })
    end

    -- 3. 客舱乘客与设备维持
    if t.maxSatisfaction or t.infPatience or t.noVomitOrChaos or t.keepSeated then
        local phase = Util.IsValid(gs) and Util.SafeGet(gs, "Phase", 0) or 0
        local inFlightPhase = (phase == 2 or phase == 3 or phase == 4)
        pcall(function()
            local paxList = FindAllOf("TJPassenger")
            if not paxList then
                return
            end
            for _, pax in ipairs(paxList) do
                if Util.IsValid(pax) then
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
                        if need ~= 0 then
                            local ns = Util.SafeGet(pax, "NeedStart", 0.0)
                            Util.SafeSet(pax, "NeedDeadline", ns + 9999.0)
                        end
                    end
                    if t.noVomitOrChaos then
                        local mood = Util.SafeGet(pax, "Mood", 0)
                        if mood == 2 or mood == 3 or mood == 4 then
                            Util.SafeSet(pax, "Mood", 1)
                        end
                        local act = Util.SafeGet(pax, "Action", 0)
                        if act == 10 or act == 11 or act == 12 or act == 15 then
                            Util.SafeSet(pax, "Action", 0)
                        end
                        Util.SafeSet(pax, "bArmed", false)
                    end
                    if t.keepSeated and inFlightPhase then
                        local ps = Util.SafeGet(pax, "PState", 0)
                        if ps == 4 then -- ETJPaxState::Roaming
                            Util.SafeSet(pax, "PState", 3) -- Seated
                        end
                    end
                end
            end
        end)
    end

    if t.freeShop or t.instantGalley then
        pcall(function()
            local stations = FindAllOf("TJStation")
            if not stations then
                return
            end
            for _, st in ipairs(stations) do
                if Util.IsValid(st) then
                    local kind = Util.SafeGet(st, "Kind", 0)
                    if t.freeShop and kind == 25 then
                        Util.SafeSet(st, "Price", 0)
                    end
                    if t.instantGalley and (kind == 11 or kind == 14 or kind == 28) then
                        local tm = Util.SafeGet(st, "Timer", 0.0)
                        local pr = Util.SafeGet(st, "Progress", 0.0)
                        if type(tm) == "number" and tm > 0.0 then
                            Util.SafeSet(st, "Timer", 0.0)
                        end
                        if type(pr) == "number" and pr > 0.0 and pr < 1.0 then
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
            if not items then
                return
            end
            for _, it in ipairs(items) do
                if Util.IsValid(it) then
                    local ch = Util.SafeGet(it, "Charge", 0.0)
                    if type(ch) == "number" and ch < 1.0 then
                        Util.SafeSet(it, "Charge", 1.0)
                    end
                    if Util.SafeGet(it, "Kind", 0) == 7 then -- MealBurnt -> MealHot
                        Util.SafeSet(it, "Kind", 6)
                        pcall(function()
                            it:OnRep_Kind()
                        end)
                    end
                end
            end
        end)
    end

    -- 5. 角色移动与防摔倒维持
    local crew = Util.GetLocalCrew()
    if Util.IsValid(crew) then
        if M.GetSpeedMult() ~= 1.0 or M.GetJumpMult() ~= 1.0 then
            applyMoveParams()
        end
        if t.noclip then
            pcall(function()
                crew:SetActorEnableCollision(false)
            end)
        end
        if t.noRagdoll then
            Util.SafeSet(crew, "bRagdoll", false)
            Util.SafeSet(crew, "bLost", false)
            Util.SafeSet(crew, "CuffedUntil", 0.0)
        end
    end
end

return M
