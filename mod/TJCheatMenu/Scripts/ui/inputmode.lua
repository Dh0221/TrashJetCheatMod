-- ui/inputmode.lua: UE5.8 安全的输入模式、防穿透锁与原状态精确还原
local Util = require("core.util")

local M = {}

local cachedFlushArity = nil -- "withFlush" | "noFlush" | nil
local savedState = {
    captured         = false,
    wasAlreadyCursor = false,
    showCursor       = false,
    clickEvents      = false,
    hoverEvents      = false,
    lookBumped       = false,
    moveBumped       = false,
}

M.LastAction = nil -- 便于测试追踪最近一次输入模式调用

local function getWidgetLib()
    local cls = StaticFindObject and StaticFindObject("/Script/UMG.WidgetBlueprintLibrary") or nil
    if not Util.IsValid(cls) then
        return nil
    end
    local cdo = nil
    pcall(function()
        cdo = cls:GetClassDefaultObject()
    end)
    return Util.IsValid(cdo) and cdo or nil
end

local function callUIOnly(lib, pc, focusWidget)
    if cachedFlushArity == "withFlush" then
        lib:SetInputMode_UIOnlyEx(pc, focusWidget, 0, false)
        return
    elseif cachedFlushArity == "noFlush" then
        lib:SetInputMode_UIOnlyEx(pc, focusWidget, 0)
        return
    end
    local ok = pcall(function()
        lib:SetInputMode_UIOnlyEx(pc, focusWidget, 0, false)
    end)
    if ok then
        cachedFlushArity = "withFlush"
        return
    end
    local ok2 = pcall(function()
        lib:SetInputMode_UIOnlyEx(pc, focusWidget, 0)
        cachedFlushArity = "noFlush"
    end)
    if not ok2 then
        -- 兜底 GameAndUIEx
        pcall(function()
            lib:SetInputMode_GameAndUIEx(pc, focusWidget, 0, false, false)
        end)
    end
end

local function callGameOnly(lib, pc)
    if cachedFlushArity == "withFlush" then
        lib:SetInputMode_GameOnly(pc, false)
        return
    elseif cachedFlushArity == "noFlush" then
        lib:SetInputMode_GameOnly(pc)
        return
    end
    local ok = pcall(function()
        lib:SetInputMode_GameOnly(pc, false)
    end)
    if ok then
        cachedFlushArity = "withFlush"
        return
    end
    pcall(function()
        lib:SetInputMode_GameOnly(pc)
        cachedFlushArity = "noFlush"
    end)
end

function M.EnterUI(focusWidget)
    local pc = Util.GetLocalPC()
    if not Util.IsValid(pc) then
        return false
    end
    if not savedState.captured then
        local curCursor = Util.SafeGet(pc, "bShowMouseCursor", false) == true
        savedState.wasAlreadyCursor = curCursor
        savedState.showCursor       = curCursor
        savedState.clickEvents      = Util.SafeGet(pc, "bEnableClickEvents", false) == true
        savedState.hoverEvents      = Util.SafeGet(pc, "bEnableMouseOverEvents", false) == true
        savedState.captured         = true
    end

    Util.SafeSet(pc, "bShowMouseCursor", true)
    Util.SafeSet(pc, "bEnableClickEvents", true)
    Util.SafeSet(pc, "bEnableMouseOverEvents", true)

    -- 锁视角与移动，防止开面板时按键穿透到角色与游戏物体
    local lookIgnored = false
    pcall(function() lookIgnored = pc:IsLookInputIgnored() == true end)
    if not lookIgnored and not savedState.lookBumped then
        if pcall(function() pc:SetIgnoreLookInput(true) end) then
            savedState.lookBumped = true
        end
    end

    local moveIgnored = false
    pcall(function() moveIgnored = pc:IsMoveInputIgnored() == true end)
    if not moveIgnored and not savedState.moveBumped then
        if pcall(function() pc:SetIgnoreMoveInput(true) end) then
            savedState.moveBumped = true
        end
    end

    local lib = getWidgetLib()
    if lib then
        pcall(function()
            callUIOnly(lib, pc, focusWidget)
        end)
    end
    M.LastAction = "EnterUI"
    return true
end

function M.ExitUI()
    local pc = Util.GetLocalPC()
    if Util.IsValid(pc) and savedState.captured then
        if savedState.lookBumped then
            pcall(function() pc:SetIgnoreLookInput(false) end)
        end
        if savedState.moveBumped then
            pcall(function() pc:SetIgnoreMoveInput(false) end)
        end
        Util.SafeSet(pc, "bShowMouseCursor", savedState.showCursor)
        Util.SafeSet(pc, "bEnableClickEvents", savedState.clickEvents)
        Util.SafeSet(pc, "bEnableMouseOverEvents", savedState.hoverEvents)

        -- 关键保护：如果打开我方面板前原本就在游戏自己的菜单（鼠标本来就显示），绝不强行切回 GameOnly
        if not savedState.wasAlreadyCursor then
            local lib = getWidgetLib()
            if lib then
                pcall(function()
                    callGameOnly(lib, pc)
                end)
            end
            M.LastAction = "ExitUI:GameOnly"
        else
            M.LastAction = "ExitUI:PreservedExistingMenu"
        end
    end
    M.ResetCache()
end

function M.ResetCache()
    savedState.captured = false
    savedState.wasAlreadyCursor = false
    savedState.lookBumped = false
    savedState.moveBumped = false
end

return M
