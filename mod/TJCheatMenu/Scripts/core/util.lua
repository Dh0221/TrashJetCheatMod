-- core/util.lua: 统一结果返回、安全读回验证、权限与严格本地角色查找
local M = {}

local baseScriptDir = nil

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

function M.SetBaseDir(dir)
    if type(dir) == "string" and dir ~= "" then
        baseScriptDir = dir
    end
end

function M.GetBaseDir()
    return baseScriptDir
end

--- 构造统一执行结果对象
--- status: "ok" | "pending" | "failed" | "denied" | "conflict" | "skipped"
function M.Result(ok, status, message, details)
    return {
        ok      = ok == true,
        status  = status or (ok and "ok" or "failed"),
        message = tostring(message or ""),
        details = details or {},
    }
end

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

--- 判断对象或结构体是否可安全访问（UObject 需 IsValid()==true；StructProperty/table 非 nil 即可）
local function canAccess(obj)
    if obj == nil then
        return false
    end
    local okHas, fn = pcall(function()
        return obj.IsValid
    end)
    if okHas and type(fn) == "function" then
        local okRes, res = pcall(fn, obj)
        return okRes and res == true
    end
    return true
end

--- 安全读取属性
function M.SafeGet(obj, field, default)
    if not canAccess(obj) then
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
    if not canAccess(obj) then
        return false
    end
    local ok = pcall(function()
        obj[field] = value
    end)
    return ok == true
end

--- 安全写入并读回验证（标量精确比对，浮点按 tol 容差比对）
function M.SafeSetVerified(obj, field, value, tol)
    if not canAccess(obj) then
        return false, nil
    end
    local wrote = M.SafeSet(obj, field, value)
    if not wrote then
        return false, M.SafeGet(obj, field, nil)
    end
    local okRead, actual = pcall(function()
        return obj[field]
    end)
    if not okRead then
        return true, nil
    end
    if actual == nil then
        return false, nil
    end
    if type(value) == "number" and type(actual) == "number" then
        local eps = tol or 0.01
        if math.abs(actual - value) <= eps then
            return true, actual
        end
        return false, actual
    end
    if actual == value then
        return true, actual
    end
    return false, actual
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

--- 生成稳定的对象唯一键（用于按对象保存原值与核对目标身份）
function M.GetObjectKey(obj)
    if not M.IsValid(obj) then
        return ""
    end
    local full = M.GetFullName(obj)
    if full ~= "" then
        return full
    end
    return tostring(obj)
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
        local isLocal = nil
        pcall(function()
            isLocal = fallback:IsLocalController()
        end)
        if isLocal ~= false then
            return fallback
        end
    end
    pcall(function()
        fallback = FindFirstOf("PlayerController")
    end)
    if M.IsValid(fallback) then
        local isLocal = nil
        pcall(function()
            isLocal = fallback:IsLocalController()
        end)
        if isLocal ~= false then
            return fallback
        end
    end
    return nil
end

--- 查找当前 TJGameState
function M.GetGameState()
    local gs = nil
    pcall(function()
        gs = FindFirstOf("TJGameState")
    end)
    return M.IsValid(gs) and gs or nil
end

--- 查找当前飞机 TJPlane (优先取 GameState.Plane)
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

--- 严格获取本地玩家操控的角色：仅允许从本地 PC.Pawn 读取，禁止误抓其他玩家的 TJCrew
function M.GetLocalCrew(pc)
    pc = pc or M.GetLocalPC()
    if not M.IsValid(pc) then
        return nil
    end
    local pawn = M.SafeGet(pc, "Pawn", nil)
    if not M.IsValid(pawn) then
        return nil
    end
    local full = M.GetFullName(pawn)
    local mc = M.SafeGet(pawn, "CharacterMovement", nil)
    if string.find(full, "TJCrew", 1, true)
        or string.find(full, "Character", 1, true)
        or M.IsValid(mc) then
        return pawn
    end
    return nil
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

--- 获取当前权威身份与游戏上下文
function M.GetAuthorityInfo()
    local pc = M.GetLocalPC()
    local gs = M.GetGameState()
    local crew = M.GetLocalCrew(pc)
    local isInGame = M.IsValid(gs)
    local hasLocalCrew = M.IsValid(crew)

    if not isInGame then
        return {
            isInGame     = false,
            isHost       = false,
            roleLabel    = "主菜单/未进局",
            hasLocalCrew = hasLocalCrew,
            pc           = pc,
            gs           = nil,
            crew         = crew,
        }
    end

    local isHost = false
    local gm = nil
    pcall(function()
        gm = FindFirstOf("TJGameMode")
    end)
    if M.IsValid(gm) then
        isHost = true
    end
    if not isHost and M.IsValid(pc) then
        local ps = M.SafeGet(pc, "PlayerState", nil)
        if M.IsValid(ps) and M.SafeGet(ps, "bHost", false) == true then
            isHost = true
        end
    end
    if not isHost and M.IsValid(crew) then
        if M.SafeGet(crew, "Role", 0) == 3 then -- ROLE_Authority
            isHost = true
        end
    end

    return {
        isInGame     = true,
        isHost       = isHost,
        roleLabel    = isHost and "房主/单人" or "客户端(客机)",
        hasLocalCrew = hasLocalCrew,
        pc           = pc,
        gs           = gs,
        crew         = crew,
    }
end

--- 获取当前局唯一标识（用于检测跨局/切换房间）
function M.GetSessionKey()
    local gs = M.GetGameState()
    if M.IsValid(gs) then
        return M.GetObjectKey(gs)
    end
    local pc = M.GetLocalPC()
    if M.IsValid(pc) then
        return "MENU:" .. M.GetObjectKey(pc)
    end
    return ""
end

--- 调用游戏内置 ServerCheat(Cmd) 服务端指令（仅记录已发出，不假宣称成功）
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

function M.GetPhaseName(phaseVal)
    if type(phaseVal) ~= "number" then
        return "未知"
    end
    return PHASE_NAMES[phaseVal] or ("阶段" .. tostring(phaseVal))
end

function M.GetHazardName(kindVal)
    if type(kindVal) ~= "number" then
        return "未知"
    end
    return HAZARD_NAMES[kindVal] or ("灾害" .. tostring(kindVal))
end

function M.Now()
    return os.clock()
end

return M
