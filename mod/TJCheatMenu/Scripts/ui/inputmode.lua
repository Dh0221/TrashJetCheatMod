-- ui/inputmode.lua: UE5.8 安全的鼠标光标与 InputMode 切换管理
local Util = require("core.util")

local M = {}

local cachedFlushArity = nil -- "withFlush" | "noFlush" | nil
local savedState = {
    captured = false,
    showCursor = false,
    clickEvents = false,
    hoverEvents = false,
    lookBumped = false,
}

local function getWidgetLib()
    local cls = StaticFindObject("/Script/UMG.WidgetBlueprintLibrary")
    if not Util.IsValid(cls) then
        return nil
    end
    local cdo = nil
    pcall(function()
        cdo = cls:GetClassDefaultObject()
    end)
    return Util.IsValid(cdo) and cdo or nil
end

local function callGameAndUI(lib, pc, focusWidget)
    if cachedFlushArity == "withFlush" then
        lib:SetInputMode_GameAndUIEx(pc, focusWidget, 0, false, false)
        return
    elseif cachedFlushArity == "noFlush" then
        lib:SetInputMode_GameAndUIEx(pc, focusWidget, 0, false)
        return
    end
    local ok = pcall(function()
        lib:SetInputMode_GameAndUIEx(pc, focusWidget, 0, false, false)
    end)
    if ok then
        cachedFlushArity = "withFlush"
        return
    end
    pcall(function()
        lib:SetInputMode_GameAndUIEx(pc, focusWidget, 0, false)
        cachedFlushArity = "noFlush"
    end)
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
        return
    end
    if not savedState.captured then
        savedState.showCursor = Util.SafeGet(pc, "bShowMouseCursor", false) == true
        savedState.clickEvents = Util.SafeGet(pc, "bEnableClickEvents", false) == true
        savedState.hoverEvents = Util.SafeGet(pc, "bEnableMouseOverEvents", false) == true
        savedState.captured = true
    end

    Util.SafeSet(pc, "bShowMouseCursor", true)
    Util.SafeSet(pc, "bEnableClickEvents", true)
    Util.SafeSet(pc, "bEnableMouseOverEvents", true)

    local ignored = false
    pcall(function()
        ignored = pc:IsLookInputIgnored() == true
    end)
    if not ignored and not savedState.lookBumped then
        local ok = pcall(function()
            pc:SetIgnoreLookInput(true)
        end)
        if ok then
            savedState.lookBumped = true
        end
    end

    local lib = getWidgetLib()
    if lib then
        pcall(function()
            callGameAndUI(lib, pc, focusWidget)
        end)
    end
end

function M.ExitUI()
    local pc = Util.GetLocalPC()
    if Util.IsValid(pc) then
        local lib = getWidgetLib()
        if lib then
            pcall(function()
                callGameOnly(lib, pc)
            end)
        end
        if savedState.lookBumped then
            pcall(function()
                pc:SetIgnoreLookInput(false)
            end)
        end
        if savedState.captured then
            Util.SafeSet(pc, "bShowMouseCursor", savedState.showCursor)
            Util.SafeSet(pc, "bEnableClickEvents", savedState.clickEvents)
            Util.SafeSet(pc, "bEnableMouseOverEvents", savedState.hoverEvents)
        end
    end
    M.ResetCache()
end

function M.ResetCache()
    savedState.captured = false
    savedState.lookBumped = false
end

return M
