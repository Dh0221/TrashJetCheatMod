-- main.lua: TJCheatMenu 入口 - 热键注册、创造飞行驱动、Tick 维持与切图恢复
do
    local info = debug.getinfo(1, "S")
    if info and type(info.source) == "string" then
        local dir = info.source:match("^@?(.*)[/\\][^/\\]+$")
        if dir and dir ~= "" then
            package.path = dir .. "\\?.lua;" .. dir .. "\\?\\init.lua;" .. package.path
        end
    end
end

local Util = require("core.util")
local Cheats = require("core.cheats")
local Panel = require("ui.panel")

local lastPcName = ""
local tickCounter = 0
local lastSpaceTapAt = 0.0

-- 热键绑定 (在游戏线程安全执行)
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

bindKeySafe(Key.F8, "F8开关面板", function()
    Panel.Toggle()
end)

bindKeySafe(Key.INS, "Insert开关面板", function()
    Panel.Toggle()
end)

bindKeySafe(Key.F6, "F6一键全修", function()
    Cheats.FixAllNow()
end)

bindKeySafe(Key.F7, "F7满满意度清垃圾", function()
    Cheats.SatisfyAllAndClean()
end)

bindKeySafe(Key.F9, "F9创造模式飞行", function()
    Cheats.ToggleCreativeFly()
end)

bindKeySafe(Key.SPACE, "双击空格切换创造飞行", function()
    if not Cheats.State.toggles.doubleTapFly then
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

-- 25ms 高频循环: 驱动创造飞行 + 轮询面板按钮 + 每 8 次 (~200ms) 执行 Cheats.Tick 与切图检查
LoopAsync(25, function()
    tickCounter = tickCounter + 1
    local doMaint = (tickCounter % 8 == 0)
    local needPoll = Panel.IsOpen()
    local needFly = Cheats.State.toggles.creativeFly and (not needPoll)

    if needPoll or needFly or doMaint then
        ExecuteInGameThread(function()
            if doMaint then
                local pc = Util.GetLocalPC()
                local curPcName = Util.IsValid(pc) and Util.GetFullName(pc) or ""
                if curPcName ~= lastPcName then
                    if lastPcName ~= "" then
                        Panel.OnLevelChanged()
                    end
                    lastPcName = curPcName
                end

                local okTick, errTick = pcall(Cheats.Tick)
                if not okTick then
                    Util.Log("Cheats.Tick 异常: " .. tostring(errTick))
                end
            end

            if Cheats.State.toggles.creativeFly and not Panel.IsOpen() then
                local okFly, errFly = pcall(Cheats.TickFlight)
                if not okFly then
                    Util.Log("Cheats.TickFlight 异常: " .. tostring(errFly))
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

Util.Log("TJCheatMenu 已加载！按 F8 或 Insert 打开悬浮修改器面板。")
