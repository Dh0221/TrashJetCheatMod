-- ui/toast.lua: 面板关闭后依然可见的游戏内短提示条 (自动折叠，零常驻开销)
local Util = require("core.util")

local M = {}

local STATUS_COLORS = {
    ok       = { R = 0.08, G = 0.48, B = 0.34, A = 0.92 },
    pending  = { R = 0.14, G = 0.34, B = 0.62, A = 0.92 },
    skipped  = { R = 0.22, G = 0.26, B = 0.34, A = 0.90 },
    conflict = { R = 0.68, G = 0.40, B = 0.10, A = 0.94 },
    denied   = { R = 0.64, G = 0.18, B = 0.20, A = 0.94 },
    failed   = { R = 0.64, G = 0.18, B = 0.20, A = 0.94 },
}

local S = {
    gen        = 0,
    root       = nil,
    bg         = nil,
    lbl        = nil,
    visible    = false,
    hideAt     = 0.0,
    lastText   = "",
    lastStatus = "",
}

local function construct(classPath, outer, name)
    local cls = StaticFindObject(classPath)
    if not Util.IsValid(cls) then return nil end
    local obj = StaticConstructObject(cls, outer, FName(name))
    return Util.IsValid(obj) and obj or nil
end

local function ensureWidget()
    if Util.IsValid(S.root) then
        return true
    end
    local outer = Util.GetGameInstance() or Util.GetLocalPC()
    if not Util.IsValid(outer) then
        return false
    end
    S.gen = S.gen + 1
    local ok = pcall(function()
        local root = construct("/Script/UMG.UserWidget", outer, "TJToast_Root_" .. S.gen)
        local tree = construct("/Script/UMG.WidgetTree", root, "TJToast_Tree_" .. S.gen)
        if not root or not tree then return end
        root.WidgetTree = tree

        local canvas = construct("/Script/UMG.CanvasPanel", tree, "TJToast_Canvas_" .. S.gen)
        tree.RootWidget = canvas

        local border = construct("/Script/UMG.Border", canvas, "TJToast_Bg_" .. S.gen)
        border:SetBrushColor(STATUS_COLORS.ok)
        border:SetPadding({ Left = 14, Top = 8, Right = 14, Bottom = 8 })

        local lbl = construct("/Script/UMG.TextBlock", border, "TJToast_Lbl_" .. S.gen)
        pcall(function()
            if lbl.Font then lbl.Font.Size = 13 end
            lbl:SetColorAndOpacity({ SpecifiedColor = { R = 1, G = 1, B = 1, A = 1 }, ColorUseRule = 0 })
            lbl:SetJustification(1)
            lbl:SetAutoWrapText(true)
        end)
        border:SetContent(lbl)

        local slot = canvas:AddChildToCanvas(border)
        pcall(function()
            slot:SetAnchors({ Minimum = { X = 0.5, Y = 0.0 }, Maximum = { X = 0.5, Y = 0.0 } })
            slot:SetAlignment({ X = 0.0, Y = 0.0 })
            slot:SetOffsets({ Left = -240.0, Top = 22.0, Right = 480.0, Bottom = 48.0 })
            slot:SetAutoSize(false)
        end)

        root:AddToViewport(10500)
        root:SetVisibility(1) -- Collapsed
        S.root = root
        S.bg = border
        S.lbl = lbl
    end)
    return ok and Util.IsValid(S.root)
end

function M.Show(message, status, duration)
    S.lastText = tostring(message or "")
    S.lastStatus = tostring(status or "ok")
    S.hideAt = Util.Now() + (duration or 2.6)
    S.visible = true

    if not ensureWidget() then
        return false
    end
    pcall(function()
        if S.bg then
            S.bg:SetBrushColor(STATUS_COLORS[S.lastStatus] or STATUS_COLORS.ok)
        end
        if S.lbl then
            S.lbl:SetText(FText(S.lastText))
        end
        if S.root then
            S.root:SetVisibility(0)
        end
    end)
    return true
end

function M.Hide()
    S.visible = false
    if Util.IsValid(S.root) then
        pcall(function() S.root:SetVisibility(1) end)
    end
end

function M.Tick()
    if not S.visible then
        return
    end
    if Util.Now() >= S.hideAt then
        M.Hide()
    end
end

function M.OnLevelChanged()
    if Util.IsValid(S.root) then
        pcall(function() S.root:RemoveFromParent() end)
        pcall(function() S.root:RemoveFromViewport() end)
    end
    S.root = nil
    S.bg = nil
    S.lbl = nil
    S.visible = false
end

function M.GetLast()
    return S.lastText, S.lastStatus, S.visible
end

return M
