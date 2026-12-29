-- main.lua: TJCheatMenu 入口 - 单 F8 开关、Esc 逐层退出、Toast 提示、飞行驱动与跨局重置
local scriptDir = nil
do
    local info = debug.getinfo(1, "S")
    if info and type(info.source) == "string" then
        local dir = info.source:match("^@?(.*)[/\\][^/\\]+$")
        if dir and dir ~= "" then
            scriptDir = dir
            package.path = dir .. "\\?.lua;" .. dir .. "\\?\\init.lua;" .. package.path
        end
    end
end

local Util = require("core.util")
Util.SetBaseDir(scriptDir)

local Prefs = require("core.preferences")
local _, prefMsg = Prefs.Load()
Util.Log(prefMsg)

local Flight = require("core.flight")
local Cheats = require("core.cheats")
local Toast = require("ui.toast")
local Panel = require("ui.panel")

Cheats.SetToastCallback(function(msg, status)
    -- 面板关闭后也能看见短反馈；面板打开时底栏回执和短提示都保持最新
    if not Panel.IsOpen() then
        Toast.Show(msg, status)
    end
end)

local lastSessionKey = ""
local tickCounter = 0
local lastSpaceTapAt = 0.0

local function bindKeySafe(keyCode, name, fn)
    if keyCode == nil then
        Util.Log("跳过无效热键 (" .. name .. "): keyCode 为 nil")
        return
    end
    local ok, err = pcall(function()
        RegisterKeyBind(keyCode, function()
            ExecuteInGameThread(function()
                local runOk, runErr = pcall(fn)
                if not runOk then
                    Util.Log(name .. " 执行错误: " .. tostring(runErr))
                end
            end)
        end)
    end)
    if not ok then
        Util.Log("注册热键失败 (" .. name .. "): " .. tostring(err))
    end
end

-- 单一主开关 F8（不注册 Insert，不做长按/双击切换层）
bindKeySafe(Key.F8, "F8开关面板", function()
    Panel.Toggle()
end)

-- Esc：仅面板打开时优先收起弹层再关闭面板
bindKeySafe(Key.ESCAPE, "Esc收起面板", function()
    Panel.HandleEscape()
end)

bindKeySafe(Key.F6, "F6飞机维护", function()
    Cheats.RunF6Combo()
end)

bindKeySafe(Key.F7, "F7客舱清理", function()
    Cheats.RunF7Combo()
end)

bindKeySafe(Key.F9, "F9创造飞行", function()
    Cheats.ToggleCreativeFly()
end)

-- 双击空格默认关闭，仅当玩家在面板「角色」页手动开启后生效
bindKeySafe(Key.SPACE, "双击空格切飞行", function()
    if not Prefs.Data.doubleTapFly then
        return
    end
    if Panel.IsOpen() then
        return
    end
    if not Util.IsValid(Util.GetLocalCrew()) then
        return
    end
    local now = Util.Now()
    local dt = now - lastSpaceTapAt
    if dt >= 0.05 and dt <= 0.35 then
        lastSpaceTapAt = 0.0
        Cheats.ToggleCreativeFly()
    else
        lastSpaceTapAt = now
    end
end)

-- 25ms 高频循环：关闭面板时零 UI 轮询；飞行开启时高频驱动；每 ~200ms 维持与跨局检测
LoopAsync(25, function()
    tickCounter = tickCounter + 1
    local doMaint = (tickCounter % 8 == 0)
    local open = Panel.IsOpen()
    local needFly = Flight.State.creativeFly and (not open)

    if open or needFly or doMaint then
        ExecuteInGameThread(function()
            if doMaint then
                local curSession = Util.GetSessionKey()
                if curSession ~= "" and curSession ~= lastSessionKey then
                    if lastSessionKey ~= "" then
                        Panel.OnLevelChanged()
                        Toast.OnLevelChanged()
                        Cheats.OnSessionChanged(curSession)
                    else
                        Cheats.State.sessionKey = curSession
                    end
                    lastSessionKey = curSession
                end

                local okTick, errTick = pcall(Cheats.Tick)
                if not okTick then
                    Util.Log("Cheats.Tick 异常: " .. tostring(errTick))
                end

                Toast.Tick()
            end

            -- 无论是否开启飞行，只要没在穿墙就由 Flight.Tick() 在需要时更新机舱锚点或驱动飞行
            if (Flight.State.creativeFly or doMaint) and not Panel.IsOpen() then
                local okFly, errFly = pcall(Flight.Tick)
                if not okFly then
                    Util.Log("Flight.Tick 异常: " .. tostring(errFly))
                end
            end

            if Panel.IsOpen() then
                local okPoll, errPoll = pcall(Panel.Poll)
                if not okPoll then
                    Util.Log("Panel.Poll 异常: " .. tostring(errPoll))
                end
            end
        end)
    end
    return false
end)

Util.Log("TJCheatMenu 1.1.0 已加载！单按 F8 打开/关闭面板（Esc 优先收起弹层）。")
