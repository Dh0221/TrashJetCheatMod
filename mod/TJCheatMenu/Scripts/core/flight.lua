-- core/flight.lua: 《我的世界》创造模式飞行、步行/飞行分离调速、安全穿墙与相对机舱锚点回舱
local Util = require("core.util")
local Prefs = require("core.preferences")

local M = {}

local WALK_STEPS = { 1.0, 1.5, 2.0, 3.0, 5.0 }
local FLY_STEPS  = { 0.5, 1.0, 1.5, 2.0, 3.0, 5.0 }
local JUMP_STEPS = { 1.0, 1.5, 2.0, 3.0 }

M.State = {
    creativeFly       = false,
    noclip            = false,
    altHoldingNoclip  = false,
    menuHolding       = false,
    lastFlyTick       = nil,
    savedMove         = nil,
    cabinAnchor       = nil, -- { sessionKey, planeKey, relLoc = { X, Y, Z } }
    preAltLoc         = nil, -- { sessionKey, loc = { X, Y, Z } }
}

local function isKeyDown(pc, keyName)
    local down = false
    pcall(function()
        down = pc:IsInputKeyDown({ KeyName = FName(keyName) }) == true
    end)
    return down
end

local function cloneVec(v)
    return {
        X = tonumber(v and v.X) or 0.0,
        Y = tonumber(v and v.Y) or 0.0,
        Z = tonumber(v and v.Z) or 0.0,
    }
end

-- UE 欧拉角转局部基向量 (X=Forward, Y=Right, Z=Up)
local function getAxesFromRotator(rot)
    local pitch = math.rad(tonumber(rot and rot.Pitch) or 0.0)
    local yaw   = math.rad(tonumber(rot and rot.Yaw) or 0.0)
    local roll  = math.rad(tonumber(rot and rot.Roll) or 0.0)

    local cp, sp = math.cos(pitch), math.sin(pitch)
    local cy, sy = math.cos(yaw), math.sin(yaw)
    local cr, sr = math.cos(roll), math.sin(roll)

    local fwd = { X = cp * cy, Y = cp * sy, Z = sp }
    local right = {
        X = sr * sp * cy - cr * sy,
        Y = sr * sp * sy + cr * cy,
        Z = -sr * cp,
    }
    local up = {
        X = -(cr * sp * cy + sr * sy),
        Y = cy * sr - cr * sp * sy,
        Z = cr * cp,
    }
    return fwd, right, up
end

local function dot(a, b)
    return a.X * b.X + a.Y * b.Y + a.Z * b.Z
end

local function worldToPlaneLocal(plane, worldLoc)
    local origin = nil
    local rot = nil
    pcall(function()
        origin = plane:K2_GetActorLocation()
        rot = plane:K2_GetActorRotation()
    end)
    if not origin then
        return nil
    end
    local delta = {
        X = worldLoc.X - (tonumber(origin.X) or 0.0),
        Y = worldLoc.Y - (tonumber(origin.Y) or 0.0),
        Z = worldLoc.Z - (tonumber(origin.Z) or 0.0),
    }
    local fwd, right, up = getAxesFromRotator(rot or { Pitch = 0, Yaw = 0, Roll = 0 })
    return {
        X = dot(delta, fwd),
        Y = dot(delta, right),
        Z = dot(delta, up),
    }
end

local function planeLocalToWorld(plane, relLoc)
    local origin = nil
    local rot = nil
    pcall(function()
        origin = plane:K2_GetActorLocation()
        rot = plane:K2_GetActorRotation()
    end)
    if not origin then
        return nil
    end
    local fwd, right, up = getAxesFromRotator(rot or { Pitch = 0, Yaw = 0, Roll = 0 })
    return {
        X = (tonumber(origin.X) or 0.0) + fwd.X * relLoc.X + right.X * relLoc.Y + up.X * relLoc.Z,
        Y = (tonumber(origin.Y) or 0.0) + fwd.Y * relLoc.X + right.Y * relLoc.Y + up.Y * relLoc.Z,
        Z = (tonumber(origin.Z) or 0.0) + fwd.Z * relLoc.X + right.Z * relLoc.Y + up.Z * relLoc.Z,
    }
end

local function isWithinSafeCabinEnvelope(relLoc)
    if not relLoc then
        return false
    end
    return math.abs(relLoc.X) <= 1600.0
        and math.abs(relLoc.Y) <= 320.0
        and relLoc.Z >= -120.0
        and relLoc.Z <= 320.0
end

local function isGroundSafe(mc)
    local onGround = false
    pcall(function()
        onGround = mc:IsMovingOnGround() == true
    end)
    return onGround
end

local function isLocationBlocked(crew, loc)
    if not Util.IsValid(crew) then
        return false
    end
    local blocked = false
    pcall(function()
        if type(crew.IsOverlappingBlocked) == "function" then
            blocked = crew:IsOverlappingBlocked(loc) == true
        end
    end)
    if blocked then
        return true
    end
    local plane = Util.GetPlane()
    if Util.IsValid(plane) and loc then
        local rel = worldToPlaneLocal(plane, loc)
        if rel then
            -- 若紧贴机舱隔板/底板下陷或离机过远，也视为需保护
            if rel.Z < -180.0 or math.abs(rel.Y) > 1200.0 or math.abs(rel.X) > 3000.0 then
                return false
            end
        end
    end
    return false
end

local function captureMoveDefaults(mc)
    if not Util.IsValid(mc) then
        return
    end
    local key = Util.GetObjectKey(mc)
    if M.State.savedMove and M.State.savedMove.key == key then
        return
    end
    local walk = Util.SafeGet(mc, "MaxWalkSpeed", 500.0)
    local accel = Util.SafeGet(mc, "MaxAcceleration", 2048.0)
    local jump = Util.SafeGet(mc, "JumpZVelocity", 420.0)
    local grav = Util.SafeGet(mc, "GravityScale", 1.0)
    local brake = Util.SafeGet(mc, "BrakingDecelerationFlying", 0.0)
    local maxFly = Util.SafeGet(mc, "MaxFlySpeed", 600.0)
    M.State.savedMove = {
        key      = key,
        maxWalk  = (type(walk) == "number" and walk > 50.0) and walk or 500.0,
        maxAccel = (type(accel) == "number" and accel > 100.0) and accel or 2048.0,
        jumpZ    = (type(jump) == "number" and jump > 50.0) and jump or 420.0,
        gravity  = (type(grav) == "number") and grav or 1.0,
        braking  = (type(brake) == "number") and brake or 0.0,
        maxFly   = (type(maxFly) == "number" and maxFly > 50.0) and maxFly or 600.0,
    }
end

function M.GetWalkMult()
    return Prefs.Data.walkSpeedMult or 1.0
end

function M.GetFlyMult()
    return Prefs.Data.flySpeedMult or 1.0
end

function M.GetJumpMult()
    return Prefs.Data.jumpMult or 1.0
end

--- 更新步行与跳跃参数（完全独立于飞行速度）
function M.ApplyWalkParams()
    local crew = Util.GetLocalCrew()
    local mc = Util.GetMoveComp(crew)
    if not Util.IsValid(mc) then
        return false
    end
    captureMoveDefaults(mc)
    local s = M.State.savedMove
    local walkMult = M.GetWalkMult()
    local jumpMult = M.GetJumpMult()

    Util.SafeSet(mc, "MaxWalkSpeed", s.maxWalk * walkMult)
    Util.SafeSet(mc, "MaxAcceleration", s.maxAccel * math.max(1.0, walkMult))
    Util.SafeSet(mc, "JumpZVelocity", s.jumpZ * jumpMult)
    return true
end

function M.CycleWalkMult()
    local cur = M.GetWalkMult()
    local idx = 1
    for i, v in ipairs(WALK_STEPS) do
        if math.abs(v - cur) < 0.05 then
            idx = i
            break
        end
    end
    local nextVal = WALK_STEPS[(idx % #WALK_STEPS) + 1]
    Prefs.Data.walkSpeedMult = nextVal
    Prefs.Save()
    M.ApplyWalkParams()
    return Util.Result(true, "ok", string.format("步行速度倍率: %.1fx", nextVal))
end

function M.CycleFlyMult()
    local cur = M.GetFlyMult()
    local idx = 1
    for i, v in ipairs(FLY_STEPS) do
        if math.abs(v - cur) < 0.05 then
            idx = i
            break
        end
    end
    local nextVal = FLY_STEPS[(idx % #FLY_STEPS) + 1]
    Prefs.Data.flySpeedMult = nextVal
    Prefs.Save()
    local crew = Util.GetLocalCrew()
    local mc = Util.GetMoveComp(crew)
    if Util.IsValid(mc) and M.State.creativeFly then
        Util.SafeSet(mc, "MaxFlySpeed", 700.0 * nextVal)
    end
    return Util.Result(true, "ok", string.format("飞行速度倍率: %.1fx", nextVal))
end

function M.CycleJumpMult()
    local cur = M.GetJumpMult()
    local idx = 1
    for i, v in ipairs(JUMP_STEPS) do
        if math.abs(v - cur) < 0.05 then
            idx = i
            break
        end
    end
    local nextVal = JUMP_STEPS[(idx % #JUMP_STEPS) + 1]
    Prefs.Data.jumpMult = nextVal
    Prefs.Save()
    M.ApplyWalkParams()
    return Util.Result(true, "ok", string.format("跳跃高度倍率: %.1fx", nextVal))
end

--- 滚轮调节飞行速度（仅当飞行开启、菜单关闭且未抓取物体时生效）
function M.HandleFlightWheel(delta, menuOpen)
    if not Prefs.Data.scrollFlySpeed or not M.State.creativeFly or menuOpen then
        return false
    end
    local crew = Util.GetLocalCrew()
    if not Util.IsValid(crew) then
        return false
    end
    local held = Util.SafeGet(crew, "Held", nil)
    if Util.IsValid(held) then
        return false
    end
    local step = (delta > 0) and 0.5 or -0.5
    local nextVal = math.max(0.5, math.min(5.0, M.GetFlyMult() + step))
    Prefs.Data.flySpeedMult = nextVal
    Prefs.Save()
    local mc = Util.GetMoveComp(crew)
    if Util.IsValid(mc) then
        Util.SafeSet(mc, "MaxFlySpeed", 700.0 * nextVal)
    end
    return true, nextVal
end

--- 每帧/定期记录同局同飞机安全机舱锚点
function M.UpdateCabinAnchor()
    if M.State.noclip or M.State.altHoldingNoclip then
        return
    end
    local crew = Util.GetLocalCrew()
    local mc = Util.GetMoveComp(crew)
    local plane = Util.GetPlane()
    if not Util.IsValid(crew) or not Util.IsValid(mc) or not Util.IsValid(plane) then
        return
    end
    if Util.SafeGet(crew, "bRagdoll", false) == true then
        return
    end
    if not isGroundSafe(mc) then
        return
    end
    local crewLoc = nil
    pcall(function()
        crewLoc = crew:K2_GetActorLocation()
    end)
    if not crewLoc then
        return
    end
    local rel = worldToPlaneLocal(plane, crewLoc)
    if not isWithinSafeCabinEnvelope(rel) then
        return
    end
    M.State.cabinAnchor = {
        sessionKey = Util.GetSessionKey(),
        planeKey   = Util.GetObjectKey(plane),
        relLoc     = rel,
    }
end

--- 退出穿墙并安全恢复碰撞（先校验位置安全，必要时先回到安全点）
local function exitNoclipSafely(crew, mc)
    if not Util.IsValid(crew) then
        M.State.noclip = false
        M.State.altHoldingNoclip = false
        M.State.preAltLoc = nil
        return true, "ok"
    end

    local curLoc = nil
    pcall(function()
        curLoc = crew:K2_GetActorLocation()
    end)

    local movedSafety = false
    if curLoc and isLocationBlocked(crew, curLoc) then
        local sessionKey = Util.GetSessionKey()
        if M.State.preAltLoc and M.State.preAltLoc.sessionKey == sessionKey then
            pcall(function()
                crew:K2_SetActorLocation(M.State.preAltLoc.loc, false, {}, true)
            end)
            movedSafety = true
        elseif M.State.cabinAnchor and M.State.cabinAnchor.sessionKey == sessionKey then
            local plane = Util.GetPlane()
            if Util.IsValid(plane) and Util.GetObjectKey(plane) == M.State.cabinAnchor.planeKey then
                local safeWorld = planeLocalToWorld(plane, M.State.cabinAnchor.relLoc)
                if safeWorld then
                    pcall(function()
                        crew:K2_SetActorLocation(safeWorld, false, {}, true)
                    end)
                    movedSafety = true
                end
            end
        end
    end

    local okCol = pcall(function()
        crew:SetActorEnableCollision(true)
    end)
    M.State.noclip = false
    M.State.altHoldingNoclip = false
    M.State.preAltLoc = nil

    if Util.IsValid(mc) then
        Util.SafeSet(mc, "Velocity", { X = 0.0, Y = 0.0, Z = 0.0 })
    end
    return okCol, movedSafety and "repositioned" or "ok"
end

function M.SetCreativeFly(on)
    local crew = Util.GetLocalCrew()
    local mc = Util.GetMoveComp(crew)
    if on then
        if not Util.IsValid(crew) or not Util.IsValid(mc) then
            M.State.creativeFly = false
            return Util.Result(false, "failed", "当前无本地角色，无法开启创造模式飞行")
        end
        captureMoveDefaults(mc)
        local okMode = pcall(function()
            mc:SetMovementMode(5, 0) -- MOVE_Flying
        end)
        local okGrav = Util.SafeSetVerified(mc, "GravityScale", 0.0)
        Util.SafeSet(mc, "BrakingDecelerationFlying", 4000.0)
        Util.SafeSet(mc, "MaxFlySpeed", 700.0 * M.GetFlyMult())
        Util.SafeSet(mc, "Velocity", { X = 0.0, Y = 0.0, Z = 0.0 })
        if not okMode and not okGrav then
            M.State.creativeFly = false
            return Util.Result(false, "failed", "设置飞行模式失败")
        end
        M.State.creativeFly = true
        M.State.lastFlyTick = Util.Now()
        pcall(function()
            crew:SetActorEnableCollision(not M.State.noclip)
        end)
        return Util.Result(true, "ok", "创造模式飞行已开启 (WASD水平 / 空格上升 / Ctrl下降 / Shift加速)")
    else
        -- 关飞行必须同步安全退出穿墙
        local wasNoclip = M.State.noclip or M.State.altHoldingNoclip
        local _, safetyNote = exitNoclipSafely(crew, mc)

        if Util.IsValid(mc) then
            local s = M.State.savedMove or { gravity = 1.0, braking = 0.0, maxFly = 600.0 }
            Util.SafeSet(mc, "GravityScale", s.gravity)
            Util.SafeSet(mc, "BrakingDecelerationFlying", s.braking)
            Util.SafeSet(mc, "MaxFlySpeed", s.maxFly)
            local targetMode = isGroundSafe(mc) and 1 or 3 -- 在空中必须切 MOVE_Falling(3)，禁止硬切 WALK(1)
            pcall(function()
                mc:SetMovementMode(targetMode, 0)
            end)
        end
        M.State.creativeFly = false
        M.State.lastFlyTick = nil
        M.State.menuHolding = false

        local msg = "创造模式飞行已关闭"
        if wasNoclip then
            msg = msg .. (safetyNote == "repositioned" and "（已退回安全点并恢复碰撞）" or "（已同步退出穿墙并恢复碰撞）")
        end
        return Util.Result(true, "ok", msg)
    end
end

function M.ToggleCreativeFly()
    return M.SetCreativeFly(not M.State.creativeFly)
end

function M.SetNoclip(on)
    local crew = Util.GetLocalCrew()
    local mc = Util.GetMoveComp(crew)
    if on then
        if not Util.IsValid(crew) or not Util.IsValid(mc) then
            M.State.noclip = false
            return Util.Result(false, "failed", "当前无本地角色，无法开启穿墙")
        end
        if not M.State.creativeFly then
            local flyRes = M.SetCreativeFly(true)
            if not flyRes.ok then
                M.State.noclip = false
                return flyRes
            end
        end
        pcall(function()
            crew:SetActorEnableCollision(false)
        end)
        M.State.noclip = true
        return Util.Result(true, "ok", "穿墙无碰撞已开启 (已联动创造飞行)")
    else
        local okCol, safetyNote = exitNoclipSafely(crew, mc)
        if not okCol then
            return Util.Result(false, "failed", "恢复碰撞失败")
        end
        local msg = safetyNote == "repositioned"
            and "穿墙已关闭（检测到障碍，已退回安全点并恢复碰撞）"
            or "穿墙无碰撞已关闭"
        return Util.Result(true, "ok", msg)
    end
end

function M.ToggleNoclip()
    return M.SetNoclip(not M.State.noclip)
end

--- 安全返回机舱（使用同一局同一架飞机的相对局部坐标）
function M.ReturnToCabin()
    local crew = Util.GetLocalCrew()
    local mc = Util.GetMoveComp(crew)
    local plane = Util.GetPlane()
    if not Util.IsValid(crew) or not Util.IsValid(mc) then
        return Util.Result(false, "failed", "未找到本地角色，无法回舱")
    end
    if not Util.IsValid(plane) then
        return Util.Result(false, "failed", "未找到当前飞机，保持悬停")
    end
    local anchor = M.State.cabinAnchor
    local curSession = Util.GetSessionKey()
    local curPlaneKey = Util.GetObjectKey(plane)
    if not anchor or anchor.sessionKey ~= curSession or anchor.planeKey ~= curPlaneKey then
        return Util.Result(false, "failed", "缺少本局当前飞机的安全回舱锚点，已保持空中悬停")
    end

    local targetWorld = planeLocalToWorld(plane, anchor.relLoc)
    if not targetWorld then
        return Util.Result(false, "failed", "飞机坐标转换失败，已保持空中悬停")
    end

    exitNoclipSafely(crew, mc)
    local okTp = pcall(function()
        crew:K2_SetActorLocation(targetWorld, false, {}, true)
    end)
    Util.SafeSet(mc, "Velocity", { X = 0.0, Y = 0.0, Z = 0.0 })
    if not okTp then
        return Util.Result(false, "failed", "传送回舱失败")
    end
    return Util.Result(true, "ok", "已安全返回机舱内锚点")
end

--- 开菜单时原地悬停（避免打开菜单瞬间掉出机舱）
function M.HoldInPlace()
    M.State.menuHolding = true
    local crew = Util.GetLocalCrew()
    local mc = Util.GetMoveComp(crew)
    if not Util.IsValid(mc) then
        return
    end
    Util.SafeSet(mc, "Velocity", { X = 0.0, Y = 0.0, Z = 0.0 })
    if M.State.creativeFly then
        pcall(function()
            mc:SetMovementMode(5, 0)
        end)
        Util.SafeSet(mc, "GravityScale", 0.0)
    end
end

--- 关菜单时清理滞留输入与时间差
function M.OnMenuClosed()
    M.State.menuHolding = false
    M.State.lastFlyTick = Util.Now()
    local crew = Util.GetLocalCrew()
    local mc = Util.GetMoveComp(crew)
    if Util.IsValid(mc) and M.State.creativeFly then
        Util.SafeSet(mc, "Velocity", { X = 0.0, Y = 0.0, Z = 0.0 })
    end
end

--- 飞行高频 Tick：单一位移路径 + Alt 临时穿墙 + 悬停
function M.Tick()
    if not M.State.creativeFly then
        M.UpdateCabinAnchor()
        return
    end
    if M.State.menuHolding then
        return
    end

    local pc = Util.GetLocalPC()
    local crew = Util.GetLocalCrew(pc)
    local mc = Util.GetMoveComp(crew)
    if not Util.IsValid(pc) or not Util.IsValid(crew) or not Util.IsValid(mc) then
        M.State.creativeFly = false
        M.State.noclip = false
        M.State.altHoldingNoclip = false
        return
    end

    local now = Util.Now()
    local dt = 0.025
    if M.State.lastFlyTick then
        dt = math.min(0.08, math.max(0.005, now - M.State.lastFlyTick))
    end
    M.State.lastFlyTick = now

    -- Alt 临时穿墙处理（仅当设置开启且未永久打开 noclip）
    if Prefs.Data.altTempNoclip and not M.State.noclip then
        local altDown = isKeyDown(pc, "LeftAlt")
        if altDown and not M.State.altHoldingNoclip then
            local loc = nil
            pcall(function() loc = crew:K2_GetActorLocation() end)
            if loc then
                M.State.preAltLoc = { sessionKey = Util.GetSessionKey(), loc = cloneVec(loc) }
            end
            M.State.altHoldingNoclip = true
            pcall(function() crew:SetActorEnableCollision(false) end)
        elseif (not altDown) and M.State.altHoldingNoclip then
            exitNoclipSafely(crew, mc)
        end
    elseif M.State.altHoldingNoclip and not M.State.noclip then
        exitNoclipSafely(crew, mc)
    end

    pcall(function()
        mc:SetMovementMode(5, 0) -- MOVE_Flying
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
        - (isKeyDown(pc, "LeftControl") and 1.0 or 0.0)

    local hx = fx * fwd + rx * right
    local hy = fy * fwd + ry * right
    local hLen = math.sqrt(hx * hx + hy * hy)
    if hLen > 0.001 then
        hx = hx / hLen
        hy = hy / hLen
    end

    local boost = isKeyDown(pc, "LeftShift") and 1.8 or 1.0
    local mult = M.GetFlyMult() * boost
    local vx = hx * 650.0 * mult
    local vy = hy * 650.0 * mult
    local vz = up * 520.0 * mult

    local hasNoclip = M.State.noclip or M.State.altHoldingNoclip
    if hasNoclip then
        -- 穿墙模式单一位移路径：速度归零，仅通过 K2_SetActorLocation 位移，避免双重叠加
        Util.SafeSet(mc, "Velocity", { X = 0.0, Y = 0.0, Z = 0.0 })
        if math.abs(vx) > 0.1 or math.abs(vy) > 0.1 or math.abs(vz) > 0.1 then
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
    else
        -- 常规碰撞飞行单一位移路径：仅设置 Velocity，由引擎推进物理碰撞
        Util.SafeSet(mc, "Velocity", { X = vx, Y = vy, Z = vz })
    end
end

--- 跨局重置：清空飞行、穿墙、参数缓存与机舱锚点
function M.ResetForNewSession()
    local crew = Util.GetLocalCrew()
    local mc = Util.GetMoveComp(crew)
    if M.State.creativeFly or M.State.noclip or M.State.altHoldingNoclip then
        exitNoclipSafely(crew, mc)
        if Util.IsValid(mc) and M.State.savedMove then
            Util.SafeSet(mc, "GravityScale", M.State.savedMove.gravity)
            Util.SafeSet(mc, "BrakingDecelerationFlying", M.State.savedMove.braking)
            Util.SafeSet(mc, "MaxFlySpeed", M.State.savedMove.maxFly)
        end
    end
    M.State.creativeFly = false
    M.State.noclip = false
    M.State.altHoldingNoclip = false
    M.State.menuHolding = false
    M.State.lastFlyTick = nil
    M.State.savedMove = nil
    M.State.cabinAnchor = nil
    M.State.preAltLoc = nil
end

return M
