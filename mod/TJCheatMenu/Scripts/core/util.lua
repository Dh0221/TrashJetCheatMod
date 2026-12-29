-- core/util.lua: UE5.8 / TrashJet 安全对象访问与实例查找工具
local M = {}

local PHASE_NAMES = {
    [0] = "大厅/准备",
    [1] = "登机装货",
    [2] = "起飞中",
    [3] = "高空巡航",
    [4] = "进近降落",
    [5] = "已着陆",
    [6] = "结算面板",
    [7] = "游戏结束",
}

local HAZARD_NAMES = {
    [0] = "起火",
    [1] = "结冰",
    [2] = "破洞",
    [3] = "积水",
    [4] = "呕吐物",
    [5] = "漏水",
    [6] = "溢出",
}

--- 打印带前缀的日志到 UE4SS.log
function M.Log(msg)
    print("[TJCheatMenu] " .. tostring(msg) .. "\n")
end

--- 安全检查 UObject 是否有效
function M.IsValid(obj)
    if obj == nil then
        return false
    end
    local ok, res = pcall(function()
        return obj:IsValid()
    end)
    return ok and res == true
end

--- 安全读取属性
function M.SafeGet(obj, field, default)
    if not M.IsValid(obj) then
        return default
    end
    local ok, val = pcall(function()
        return obj[field]
    end)
    if ok and val ~= nil then
        return val
    end
    return default
end

--- 安全写入属性
function M.SafeSet(obj, field, value)
    if not M.IsValid(obj) then
        return false
    end
    local ok = pcall(function()
        obj[field] = value
    end)
    return ok == true
end

--- 安全获取对象完整路径或名称
function M.GetFullName(obj)
    if not M.IsValid(obj) then
        return ""
    end
    local ok, s = pcall(function()
        return obj:GetFullName()
    end)
    return ok and tostring(s) or ""
end

--- 查找 GameInstance
function M.GetGameInstance()
    local gi = nil
    pcall(function()
        gi = FindFirstOf("TJGameInstance")
    end)
    if M.IsValid(gi) then
        return gi
    end
    pcall(function()
        gi = FindFirstOf("GameInstance")
    end)
    return M.IsValid(gi) and gi or nil
end

--- 查找本地玩家控制器 (优先 IsLocalController)
function M.GetLocalPC()
    local list = nil
    pcall(function()
        list = FindAllOf("TJPlayerController")
    end)
    if list then
        for _, pc in ipairs(list) do
            if M.IsValid(pc) then
                local isLocal = false
                pcall(function()
                    isLocal = pc:IsLocalController() == true
                end)
                if isLocal then
                    return pc
                end
            end
        end
    end
    local fallback = nil
    pcall(function()
        fallback = FindFirstOf("TJPlayerController")
    end)
    if M.IsValid(fallback) then
        return fallback
    end
    pcall(function()
        fallback = FindFirstOf("PlayerController")
    end)
    return M.IsValid(fallback) and fallback or nil
end

--- 查找当前 TJGameState
function M.GetGameState()
    local gs = nil
    pcall(function()
        gs = FindFirstOf("TJGameState")
    end)
    return M.IsValid(gs) and gs or nil
end

--- 查找当前飞机 TJPlane (优先取 GameState.Plane，过滤主菜单背景机)
function M.GetPlane(gs)
    gs = gs or M.GetGameState()
    if M.IsValid(gs) then
        local p = M.SafeGet(gs, "Plane", nil)
        if M.IsValid(p) then
            return p
        end
    end
    local fallback = nil
    pcall(function()
        fallback = FindFirstOf("TJPlane")
    end)
    return M.IsValid(fallback) and fallback or nil
end

--- 查找本地玩家操控的机组角色 TJCrew
function M.GetLocalCrew(pc)
    pc = pc or M.GetLocalPC()
    if M.IsValid(pc) then
        local pawn = M.SafeGet(pc, "Pawn", nil)
        if M.IsValid(pawn) then
            local full = M.GetFullName(pawn)
            if string.find(full, "TJCrew", 1, true) or string.find(full, "Character", 1, true) then
                return pawn
            end
        end
    end
    local fallback = nil
    pcall(function()
        fallback = FindFirstOf("TJCrew")
    end)
    return M.IsValid(fallback) and fallback or nil
end

--- 获取角色移动组件 TJMoveComponent
function M.GetMoveComp(crew)
    crew = crew or M.GetLocalCrew()
    if not M.IsValid(crew) then
        return nil
    end
    local mc = M.SafeGet(crew, "CharacterMovement", nil)
    return M.IsValid(mc) and mc or nil
end

--- 调用游戏内置 ServerCheat(Cmd) 服务端指令，失败时兜底 TJ(Cmd)
function M.RunServerCheat(cmd)
    local pc = M.GetLocalPC()
    if not M.IsValid(pc) then
        return false, "未找到本地玩家控制器"
    end
    local ok = pcall(function()
        pc:ServerCheat(cmd)
    end)
    if ok then
        return true, nil
    end
    local okFallback = pcall(function()
        pc:TJ(cmd)
    end)
    if okFallback then
        return true, nil
    end
    return false, "ServerCheat 调用失败"
end

--- 获取阶段中文名
function M.GetPhaseName(phaseVal)
    if type(phaseVal) ~= "number" then
        return "未知"
    end
    return PHASE_NAMES[phaseVal] or ("阶段" .. tostring(phaseVal))
end

--- 获取灾害中文名
function M.GetHazardName(kindVal)
    if type(kindVal) ~= "number" then
        return "未知"
    end
    return HAZARD_NAMES[kindVal] or ("灾害" .. tostring(kindVal))
end

--- 获取当前高分辨率时间（秒）
function M.Now()
    return os.clock()
end

return M
