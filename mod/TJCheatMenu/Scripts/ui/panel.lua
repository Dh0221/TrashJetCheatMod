-- ui/panel.lua: 单 F8 延迟构造复用面板、精准可见页轮询、布局钳位、Esc 逐层关闭与弹层交互
local Util = require("core.util")
local Items = require("core.items")
local Prefs = require("core.preferences")
local Flight = require("core.flight")
local Cheats = require("core.cheats")
local InputMode = require("ui.inputmode")

local M = {}

local COLORS = {
    outline     = { R = 0.20, G = 0.54, B = 0.88, A = 0.90 },
    panelBg     = { R = 0.06, G = 0.08, B = 0.12, A = 0.94 },
    headerBg    = { R = 0.10, G = 0.14, B = 0.21, A = 0.97 },
    cardBg      = { R = 0.09, G = 0.12, B = 0.18, A = 0.92 },
    modalDim    = { R = 0.02, G = 0.03, B = 0.05, A = 0.72 },
    modalBg     = { R = 0.09, G = 0.12, B = 0.18, A = 0.98 },
    btnOff      = { R = 0.14, G = 0.18, B = 0.26, A = 1.0 },
    btnOn       = { R = 0.09, G = 0.56, B = 0.39, A = 1.0 },
    btnAction   = { R = 0.14, G = 0.32, B = 0.58, A = 1.0 },
    btnDanger   = { R = 0.58, G = 0.18, B = 0.20, A = 1.0 },
    btnWarn     = { R = 0.62, G = 0.38, B = 0.10, A = 1.0 },
    tabActive   = { R = 0.12, G = 0.48, B = 0.82, A = 1.0 },
    tabInactive = { R = 0.13, G = 0.16, B = 0.23, A = 1.0 },
    textPrimary = { R = 0.95, G = 0.97, B = 1.00, A = 1.0 },
    textAccent  = { R = 0.42, G = 0.82, B = 1.00, A = 1.0 },
    textWarn    = { R = 1.00, G = 0.78, B = 0.32, A = 1.0 },
    textOk      = { R = 0.45, G = 0.96, B = 0.65, A = 1.0 },
    textDim     = { R = 0.68, G = 0.74, B = 0.82, A = 1.0 },
}

local TABS = {
    { id = "common",   title = "常用" },
    { id = "economy",  title = "经济" },
    { id = "plane",    title = "飞机" },
    { id = "cabin",    title = "客舱" },
    { id = "ground",   title = "地勤" },
    { id = "player",   title = "角色" },
    { id = "director", title = "导演" },
}

local POS_LABELS  = { right = "靠右", left = "靠左", center = "居中" }
local POS_ORDER   = { "right", "left", "center" }
local SIZE_LABELS = { small = "小窗", medium = "中窗", large = "大窗" }
local SIZE_ORDER  = { "small", "medium", "large" }

local SIZE_DIMS = {
    small  = { w = 440, h = 540 },
    medium = { w = 520, h = 640 },
    large  = { w = 600, h = 740 },
}

local S = {
    gen            = 0,
    isOpen         = false,
    activeTab      = "common",
    root           = nil,
    panelSlot      = nil,
    scroll         = nil,
    pagesRoot      = nil,
    statusLbl      = nil,
    footerLbl      = nil,
    intelLbl       = nil,
    gatePaxKey     = nil,
    searchEdit     = nil,
    itemCat        = "维修",
    itemQuery      = "",
    itemGridBox    = nil,
    commonDynBox   = nil,
    modalOverlay   = nil,
    modalBox       = nil,
    activeModal    = nil,
    commonButtons  = {},
    tabButtons     = {},
    tabPages       = {},
    builtPages     = {},
    pageButtons    = {},
    modalButtons   = {},
    lastStatusAt   = 0,
    lastSearchText = "",
}

-- ============================================================================
-- 纯几何布局计算（支持 1280x720 / 1920x1080 / 高 DPI 越界钳位）
-- ============================================================================

function M.ComputePanelGeometry(viewportW, viewportH, posMode, sizeMode)
    local vw = math.max(640, tonumber(viewportW) or 1280)
    local vh = math.max(480, tonumber(viewportH) or 720)
    local margin = 16
    local sideMargin = 20
    local dims = SIZE_DIMS[sizeMode] or SIZE_DIMS.medium

    local w = math.min(dims.w, math.max(300, vw - margin * 2))
    local h = math.min(dims.h, math.max(360, vh - margin * 2))

    local left, anchorX, offsetLeft
    if posMode == "left" then
        left = sideMargin
        anchorX = 0.0
        offsetLeft = sideMargin
    elseif posMode == "center" then
        left = math.floor((vw - w) / 2)
        anchorX = 0.5
        offsetLeft = -math.floor(w / 2)
    else
        left = vw - w - sideMargin
        anchorX = 1.0
        offsetLeft = -(w + sideMargin)
    end
    left = math.max(margin, math.min(left, vw - w - margin))

    local top = math.max(margin, math.min(24, vh - h - margin))
    return {
        left       = left,
        top        = top,
        width      = w,
        height     = h,
        anchorX    = anchorX,
        anchorY    = 0.0,
        offsetLeft = offsetLeft,
    }
end

local function getViewportLogicalSize()
    -- 保守兜底 1280x720；水平位置由 UMG 原生 Anchors(0/0.5/1) 锁定，不依赖猜视口宽
    local vw, vh = 1280, 720
    pcall(function()
        local pc = Util.GetLocalPC()
        if not Util.IsValid(pc) then return end
        local cdo = StaticFindObject("/Script/UMG.Default__WidgetLayoutLibrary")
        if not Util.IsValid(cdo) then
            local libCls = StaticFindObject("/Script/UMG.WidgetLayoutLibrary")
            if Util.IsValid(libCls) and type(libCls.GetClassDefaultObject) == "function" then
                cdo = libCls:GetClassDefaultObject()
            end
        end
        if Util.IsValid(cdo) then
            local sz = cdo:GetViewportSize(pc)
            local scale = cdo:GetViewportScale(pc)
            if sz and type(sz.X) == "number" and type(sz.Y) == "number" and sz.X > 100 and sz.Y > 100 then
                scale = (type(scale) == "number" and scale > 0.2) and scale or 1.0
                vw = sz.X / scale
                vh = sz.Y / scale
            end
        end
    end)
    return vw, vh
end

local function applyPanelLayout()
    if not Util.IsValid(S.panelSlot) then
        return
    end
    local vw, vh = getViewportLogicalSize()
    local geo = M.ComputePanelGeometry(vw, vh, Prefs.Data.panelPos, Prefs.Data.panelSize)
    pcall(function()
        S.panelSlot:SetAnchors({ Minimum = { X = geo.anchorX, Y = geo.anchorY }, Maximum = { X = geo.anchorX, Y = geo.anchorY } })
        S.panelSlot:SetAlignment({ X = 0.0, Y = 0.0 })
        S.panelSlot:SetOffsets({ Left = geo.offsetLeft, Top = geo.top, Right = geo.width, Bottom = geo.height })
        S.panelSlot:SetAutoSize(false)
    end)
end

-- ============================================================================
-- UMG 控件构建基础工具
-- ============================================================================

local function construct(classPath, outer, name)
    local cls = StaticFindObject(classPath)
    if not Util.IsValid(cls) then
        error("StaticFindObject failed: " .. classPath)
    end
    local obj = StaticConstructObject(cls, outer, FName(name))
    if not Util.IsValid(obj) then
        error("StaticConstructObject failed: " .. classPath .. " as " .. name)
    end
    return obj
end

local function setText(tb, str)
    if tb == nil then return end
    pcall(function()
        tb:SetText(FText(tostring(str)))
    end)
end

local function styleText(tb, size, color, bold)
    if tb == nil then return end
    color = color or COLORS.textPrimary
    pcall(function()
        if tb.Font then
            tb.Font.Size = size or 12
            if bold then
                tb.Font.TypefaceFontName = FName("Bold")
            end
        end
    end)
    pcall(function()
        tb:SetColorAndOpacity({ SpecifiedColor = color, ColorUseRule = 0 })
    end)
    pcall(function()
        tb:SetAutoWrapText(true)
    end)
end

local function addSectionTitle(vbox, tag, text)
    local lbl = construct("/Script/UMG.TextBlock", vbox, "TJCM_Sec_" .. tag .. "_" .. S.gen)
    styleText(lbl, 12, COLORS.textAccent, true)
    setText(lbl, "■ " .. text)
    local slot = vbox:AddChildToVerticalBox(lbl)
    pcall(function()
        slot:SetPadding({ Left = 2, Top = 6, Right = 2, Bottom = 3 })
    end)
    return lbl
end

local function makeRow(vbox, tag)
    local row = construct("/Script/UMG.HorizontalBox", vbox, "TJCM_Row_" .. tag .. "_" .. S.gen)
    local slot = vbox:AddChildToVerticalBox(row)
    pcall(function()
        slot:SetHorizontalAlignment(0)
        slot:SetPadding({ Left = 0, Top = 2, Right = 0, Bottom = 2 })
    end)
    return row
end

local function addButtonToBucket(bucket, parent, isHBox, tag, initialText, bgColor, onClick, refreshFn, opts)
    opts = opts or {}
    S.gen = S.gen + 1
    local btn = construct("/Script/UMG.Button", parent, "TJCM_Btn_" .. tag .. "_" .. S.gen)
    local lbl = construct("/Script/UMG.TextBlock", btn, "TJCM_Lbl_" .. tag .. "_" .. S.gen)

    pcall(function()
        btn:SetBackgroundColor(bgColor or COLORS.btnAction)
    end)
    styleText(lbl, opts.fontSize or 12, opts.textColor or COLORS.textPrimary, opts.bold ~= false)
    setText(lbl, initialText)
    pcall(function() lbl:SetJustification(1) end)
    pcall(function() btn:AddChild(lbl) end)

    local slot
    if isHBox then
        slot = parent:AddChildToHorizontalBox(btn)
        pcall(function()
            slot:SetSize({ SizeRule = opts.sizeRule or 1, Value = opts.fillWeight or 1.0 })
            slot:SetPadding({
                Left = opts.padLeft or 2, Top = opts.padTop or 1,
                Right = opts.padRight or 2, Bottom = opts.padBottom or 1,
            })
            slot:SetVerticalAlignment(2)
        end)
    else
        slot = parent:AddChildToVerticalBox(btn)
        pcall(function()
            slot:SetHorizontalAlignment(0)
            slot:SetPadding({ Left = 2, Top = 2, Right = 2, Bottom = 2 })
        end)
    end

    local entry = {
        widget     = btn,
        label      = lbl,
        wasDown    = false,
        lastFireAt = 0,
        debounce   = opts.debounce == true,
        onClick    = onClick,
        refresh    = refreshFn,
    }
    table.insert(bucket, entry)
    if refreshFn then
        pcall(refreshFn, entry)
    end
    return entry
end

local function addPageToggle(pageId, row, tag, title, toggleKey, allowFav)
    local bucket = S.pageButtons[pageId]
    local entry = addButtonToBucket(bucket, row, true, tag, title, COLORS.btnOff, function(e)
        Cheats.Toggle(toggleKey)
        if e.refresh then e.refresh(e) end
    end, function(e)
        local on = Cheats.IsToggleOn(toggleKey)
        pcall(function() e.widget:SetBackgroundColor(on and COLORS.btnOn or COLORS.btnOff) end)
        setText(e.label, string.format("[%s] %s", on and "开" or "关", title))
    end)

    if allowFav then
        local favId = "toggle:" .. toggleKey
        addButtonToBucket(bucket, row, true, tag .. "_fav", "☆", COLORS.tabInactive, function(fe)
            Prefs.ToggleFavorite(favId)
            if fe.refresh then fe.refresh(fe) end
        end, function(fe)
            local starred = Prefs.IsFavorite(favId)
            pcall(function() fe.widget:SetBackgroundColor(starred and COLORS.btnWarn or COLORS.tabInactive) end)
            setText(fe.label, starred and "★" or "☆")
        end, { sizeRule = 0, fillWeight = 0.0, fontSize = 11 })
    end
    return entry
end

local function addPageAction(pageId, row, tag, title, fn, color, opts)
    local bucket = S.pageButtons[pageId]
    return addButtonToBucket(bucket, row, true, tag, title, color or COLORS.btnAction, function()
        fn()
    end, nil, opts)
end

-- ============================================================================
-- 可复用模态弹层（危险动作确认 / 导演保护冲突 / 预设差异预览）
-- ============================================================================

local function closeModal()
    S.activeModal = nil
    S.modalButtons = {}
    if Util.IsValid(S.modalBox) then
        pcall(function() S.modalBox:ClearChildren() end)
    end
    if Util.IsValid(S.modalOverlay) then
        pcall(function() S.modalOverlay:SetVisibility(1) end)
    end
end

local function openModal(title, bodyLines, buttonsDef)
    if not Util.IsValid(S.modalOverlay) or not Util.IsValid(S.modalBox) then
        return
    end
    S.modalButtons = {}
    pcall(function() S.modalBox:ClearChildren() end)
    S.activeModal = title

    local tLbl = construct("/Script/UMG.TextBlock", S.modalBox, "TJCM_ModTitle_" .. S.gen)
    styleText(tLbl, 14, COLORS.textWarn, true)
    setText(tLbl, title)
    local ts = S.modalBox:AddChildToVerticalBox(tLbl)
    pcall(function() ts:SetPadding({ Left = 2, Top = 2, Right = 2, Bottom = 6 }) end)

    for idx, line in ipairs(bodyLines) do
        local bLbl = construct("/Script/UMG.TextBlock", S.modalBox, "TJCM_ModBody_" .. idx .. "_" .. S.gen)
        styleText(bLbl, 12, COLORS.textPrimary, false)
        setText(bLbl, line)
        local bs = S.modalBox:AddChildToVerticalBox(bLbl)
        pcall(function() bs:SetPadding({ Left = 2, Top = 2, Right = 2, Bottom = 4 }) end)
    end

    local btnRow = makeRow(S.modalBox, "modal_btns")
    for idx, b in ipairs(buttonsDef) do
        addButtonToBucket(S.modalButtons, btnRow, true, "mb_" .. idx, b.label, b.color or COLORS.btnAction, function()
            local cb = b.onClick
            closeModal()
            if cb then cb() end
        end, nil, { debounce = true })
    end

    pcall(function() S.modalOverlay:SetVisibility(0) end)
end

local function confirmDangerousAction(actionId, fn)
    local info = Cheats.DANGEROUS_ACTIONS[actionId]
    if not info then
        fn()
        return
    end
    openModal(info.title, { info.desc }, {
        { label = "确认执行", color = COLORS.btnDanger, onClick = fn },
        { label = "取消", color = COLORS.btnOff, onClick = nil },
    })
end

local function triggerDirectorWithConflictUI(cmd)
    local res = Cheats.TriggerDirector(cmd)
    if res.status == "conflict" and res.details and res.details.conflicts then
        local names = {}
        for _, c in ipairs(res.details.conflicts) do
            table.insert(names, c.label)
        end
        openModal("保护冲突: " .. tostring(res.details.label), {
            "当前已开启的以下自动保护会立即抵消该导演事件：",
            "冲突项: " .. table.concat(names, "、"),
            "选择「仅暂停冲突保护并触发」不会关闭你的其他设置。",
        }, {
            {
                label = "暂停冲突项并触发",
                color = COLORS.btnWarn,
                onClick = function()
                    Cheats.TriggerDirector(cmd, { pauseConflicts = true })
                end,
            },
            {
                label = "强行触发",
                color = COLORS.btnDanger,
                onClick = function()
                    Cheats.TriggerDirector(cmd, { force = true })
                end,
            },
            { label = "取消", color = COLORS.btnOff },
        })
    end
end

local function openPresetPreviewModal(presetId)
    local preview = Cheats.PreviewPreset(presetId)
    if not preview then return end
    local enList, disList = {}, {}
    for _, x in ipairs(preview.toEnable) do table.insert(enList, x.label) end
    for _, x in ipairs(preview.toDisable) do table.insert(disList, x.label) end

    local lines = {
        preview.preset.desc,
        "将开启: " .. (#enList > 0 and table.concat(enList, "、") or "无变更"),
        "将关闭: " .. (#disList > 0 and table.concat(disList, "、") or "无变更"),
    }
    if #preview.conflicts > 0 then
        table.insert(lines, "权限/冲突提示: " .. table.concat(preview.conflicts, "、"))
    end
    openModal("预览预设 · " .. preview.preset.name, lines, {
        {
            label = "应用此预设",
            color = COLORS.btnOn,
            onClick = function()
                Cheats.ApplyPreset(presetId)
            end,
        },
        {
            label = "编辑预设开关",
            color = COLORS.btnAction,
            onClick = function()
                local editLines = { "点击下方开关可切换该项在预设「" .. preview.preset.name .. "」中的目标状态：" }
                local editBtns = {}
                local keys = { "godPlane", "infFuel", "calmWeather", "autoClearHazards", "maxSatisfaction", "infPatience", "noVomitOrChaos", "creativeFly", "infMoney", "freeShop", "instantGalley", "noRagdoll" }
                openModal("编辑预设 · " .. preview.preset.name, editLines, {
                    { label = "完成", color = COLORS.btnOn },
                })
                if Util.IsValid(S.modalBox) then
                    for i = 1, #keys, 2 do
                        local r = makeRow(S.modalBox, "pedit_" .. i)
                        for j = i, math.min(i + 1, #keys) do
                            local tk = keys[j]
                            addButtonToBucket(S.modalButtons, r, true, "pe_" .. tk, tk, COLORS.btnOff, function(e)
                                local cur = preview.preset.toggles[tk]
                                local nxt
                                if cur == nil then nxt = true elseif cur == true then nxt = false else nxt = nil end
                                Cheats.UpdatePresetToggle(presetId, tk, nxt)
                                if e.refresh then e.refresh(e) end
                            end, function(e)
                                local v = preview.preset.toggles[tk]
                                local tag = v == nil and "未设" or (v and "开" or "关")
                                pcall(function()
                                    e.widget:SetBackgroundColor(v == true and COLORS.btnOn or (v == false and COLORS.btnDanger or COLORS.btnOff))
                                end)
                                setText(e.label, string.format("[%s] %s", tag, Cheats.TOGGLE_LABELS[tk] or tk))
                            end, { fontSize = 11 })
                        end
                    end
                end
            end,
        },
        { label = "取消", color = COLORS.btnOff },
    })
end

-- ============================================================================
-- 常用动作注册（供收藏/最近区直接执行）
-- ============================================================================

local QUICK_ACTION_MAP = {
    fix_all         = { label = "F6 飞机维护", fn = function() Cheats.RunF6Combo() end },
    clean_cabin     = { label = "F7 客舱清理", fn = function() Cheats.RunF7Combo() end },
    creative_fly    = { label = "创造飞行 [F9]", fn = function() Cheats.ToggleCreativeFly() end },
    return_cabin    = { label = "安全回舱", fn = function() Cheats.ReturnToCabin() end },
    add_money       = { label = "+$10,000", fn = function() Cheats.AddMoney(10000) end },
    complete_quota  = { label = "完成配额", fn = function() Cheats.CompleteQuota() end },
    unlock_upgrades = { label = "解锁升级", fn = function() Cheats.UnlockAllUpgrades() end },
}

local function executeQuickId(favId)
    if string.sub(favId, 1, 7) == "toggle:" then
        local tk = string.sub(favId, 8)
        Cheats.Toggle(tk)
    elseif string.sub(favId, 1, 7) == "action:" then
        local ak = string.sub(favId, 8)
        local entry = QUICK_ACTION_MAP[ak]
        if entry then entry.fn() end
    elseif string.sub(favId, 1, 5) == "item:" then
        local itemId = tonumber(string.sub(favId, 6))
        if itemId then Cheats.SpawnItem(itemId) end
    elseif string.sub(favId, 1, 9) == "director:" then
        triggerDirectorWithConflictUI(string.sub(favId, 10))
    elseif string.sub(favId, 1, 7) == "preset:" then
        openPresetPreviewModal(string.sub(favId, 8))
    elseif QUICK_ACTION_MAP[favId] then
        QUICK_ACTION_MAP[favId].fn()
    end
end

local function formatQuickIdLabel(favId)
    if string.sub(favId, 1, 7) == "toggle:" then
        local tk = string.sub(favId, 8)
        return string.format("[%s] %s", Cheats.IsToggleOn(tk) and "开" or "关", Cheats.TOGGLE_LABELS[tk] or tk)
    elseif string.sub(favId, 1, 7) == "action:" then
        local ak = string.sub(favId, 8)
        return QUICK_ACTION_MAP[ak] and QUICK_ACTION_MAP[ak].label or ak
    elseif string.sub(favId, 1, 5) == "item:" then
        local itemId = tonumber(string.sub(favId, 6))
        return "刷:" .. Items.GetItemName(itemId)
    elseif string.sub(favId, 1, 9) == "director:" then
        local cmd = string.sub(favId, 10)
        local ev = Items.DIRECTOR_BY_CMD[cmd]
        return "事件:" .. (ev and ev.label or cmd)
    elseif string.sub(favId, 1, 7) == "preset:" then
        local pid = string.sub(favId, 8)
        local pr = Prefs.GetPreset(pid)
        return "预设:" .. (pr and pr.name or pid)
    elseif QUICK_ACTION_MAP[favId] then
        return QUICK_ACTION_MAP[favId].label
    end
    return favId
end

-- ============================================================================
-- 7 个页面构建函数（延迟按需构建）
-- ============================================================================

local function rebuildCommonDynamic()
    if not Util.IsValid(S.commonDynBox) then return end
    S.pageButtons.common = {}
    pcall(function() S.commonDynBox:ClearChildren() end)

    local auth = Util.GetAuthorityInfo()
    local active = Cheats.GetActiveToggles()

    local infoLbl = construct("/Script/UMG.TextBlock", S.commonDynBox, "TJCM_ComInfo_" .. S.gen)
    styleText(infoLbl, 12, COLORS.textWarn, false)
    setText(infoLbl, string.format("本局身份: %s | 已开启持续功能: %d 项", auth.roleLabel, #active))
    local is = S.commonDynBox:AddChildToVerticalBox(infoLbl)
    pcall(function() is:SetPadding({ Left = 2, Top = 2, Right = 2, Bottom = 4 }) end)

    if #active > 0 then
        addSectionTitle(S.commonDynBox, "com_active", "已开启功能（点击立即关闭）")
        for idx = 1, #active, 2 do
            local row = makeRow(S.commonDynBox, "com_act_" .. idx)
            for j = idx, math.min(idx + 1, #active) do
                local item = active[j]
                addPageAction("common", row, "off_" .. item.key, "[开] 点此关闭: " .. item.label, function()
                    Cheats.SetToggle(item.key, false)
                    rebuildCommonDynamic()
                end, COLORS.btnOn)
            end
        end
    end

    addSectionTitle(S.commonDynBox, "com_preset", "玩法预设（预览后应用 / 支持编辑）")
    local pRow = makeRow(S.commonDynBox, "com_prow")
    for _, pid in ipairs(Prefs.GetPresetOrder()) do
        local pr = Prefs.GetPreset(pid)
        addPageAction("common", pRow, "pr_" .. pid, pr.name, function()
            openPresetPreviewModal(pid)
        end, COLORS.btnAction)
    end

    addSectionTitle(S.commonDynBox, "com_fav", "我的收藏（快捷常用）")
    local favs = Prefs.Data.favorites
    if #favs == 0 then
        local emptyLbl = construct("/Script/UMG.TextBlock", S.commonDynBox, "TJCM_FavEmp_" .. S.gen)
        styleText(emptyLbl, 11, COLORS.textDim, false)
        setText(emptyLbl, "暂无收藏，可在各页点击「☆」或道具收藏")
        S.commonDynBox:AddChildToVerticalBox(emptyLbl)
    else
        for idx = 1, #favs, 2 do
            local row = makeRow(S.commonDynBox, "com_fav_" .. idx)
            for j = idx, math.min(idx + 1, #favs) do
                local fid = favs[j]
                addPageAction("common", row, "fav_" .. j, formatQuickIdLabel(fid), function()
                    executeQuickId(fid)
                    rebuildCommonDynamic()
                end, COLORS.btnAction)
            end
        end
    end

    local recent = Prefs.Data.recent
    if #recent > 0 then
        addSectionTitle(S.commonDynBox, "com_rec", "最近使用")
        for idx = 1, #recent, 2 do
            local row = makeRow(S.commonDynBox, "com_rec_" .. idx)
            for j = idx, math.min(idx + 1, #recent) do
                local rItem = recent[j]
                addPageAction("common", row, "rec_" .. j, rItem.label, function()
                    executeQuickId(rItem.id)
                    rebuildCommonDynamic()
                end, COLORS.btnOff)
            end
        end
    end
end

local function buildCommonPage(page)
    S.commonDynBox = page
    rebuildCommonDynamic()
end

local function buildEconomyPage(page)
    addSectionTitle(page, "eco_cash", "公司资金与配额")
    local r1 = makeRow(page, "eco_r1")
    addPageAction("economy", r1, "add1k", "+$1,000", function() Cheats.AddMoney(1000) end)
    addPageAction("economy", r1, "add10k", "+$10,000", function() Cheats.AddMoney(10000) end)
    addPageAction("economy", r1, "sub500", "-$500", function() Cheats.AddMoney(-500) end, COLORS.btnOff)

    local r2 = makeRow(page, "eco_r2")
    addPageToggle("economy", r2, "infMoney", "锁无限资金", "infMoney", true)
    addPageAction("economy", r2, "doneQuota", "完成本期配额", function() Cheats.CompleteQuota() end, COLORS.btnOn)

    local r3 = makeRow(page, "eco_r3")
    addPageToggle("economy", r3, "noQuota", "配额自动达标", "noQuotaStress", true)
    addPageToggle("economy", r3, "freeShop", "商店零元购", "freeShop", true)

    addSectionTitle(page, "eco_prog", "进度、升级与救援线")
    local r4 = makeRow(page, "eco_r4")
    addPageAction("economy", r4, "fl1", "航班 +1", function() Cheats.AddFlights(1) end)
    addPageAction("economy", r4, "fl5", "航班 +5", function() Cheats.AddFlights(5) end)
    addPageAction("economy", r4, "upg", "解锁设备升级", function() Cheats.UnlockAllUpgrades() end, COLORS.btnOn)

    local r5 = makeRow(page, "eco_r5")
    addPageAction("economy", r5, "res3", "救援线设为 3", function() Cheats.SetRescueLines(3) end)
    addPageAction("economy", r5, "res0", "清空救援线(防传回)", function() Cheats.SetRescueLines(0) end, COLORS.btnOff)

    local r6 = makeRow(page, "eco_r6")
    addPageToggle("economy", r6, "stars", "锁五星防辞退", "lockFiveStars", false)
    addPageToggle("economy", r6, "frz", "冻结阶段计时", "freezeTimers", false)

    addSectionTitle(page, "eco_danger", "⚠ 危险操作（不可撤销，需二次确认）")
    local r7 = makeRow(page, "eco_r7")
    addPageAction("economy", r7, "goRes", "立即进入结算", function()
        confirmDangerousAction("go_results", function() Cheats.GoResults() end)
    end, COLORS.btnDanger, { debounce = true })
    addPageAction("economy", r7, "nxtDay", "跳至下一天", function()
        confirmDangerousAction("next_day", function() Cheats.NextDay() end)
    end, COLORS.btnDanger, { debounce = true })
end

local function addF6OptionBtn(row, key, label)
    addButtonToBucket(S.pageButtons.plane, row, true, "f6opt_" .. key, label, COLORS.btnOff, function(e)
        Prefs.Data.f6Options[key] = not Prefs.Data.f6Options[key]
        Prefs.Save()
        if e.refresh then e.refresh(e) end
    end, function(e)
        local on = Prefs.Data.f6Options[key] == true
        pcall(function() e.widget:SetBackgroundColor(on and COLORS.btnOn or COLORS.btnOff) end)
        setText(e.label, string.format("[%s] %s", on and "选" or "否", label))
    end, { fontSize = 11 })
end

local function buildPlanePage(page)
    addSectionTitle(page, "pln_f6", "F6 飞机维护组合（默认轻量）")
    local r1 = makeRow(page, "pln_r1")
    addPageAction("plane", r1, "runF6", "执行 F6 维护 [F6]", function() Cheats.RunF6Combo() end, COLORS.btnOn)
    addPageAction("plane", r1, "f6All", "勾选全部", function() Cheats.SetAllF6(true) end, COLORS.btnAction, { sizeRule = 0 })
    addPageAction("plane", r1, "f6Def", "轻量默认", function() Cheats.ResetF6Default() end, COLORS.btnOff, { sizeRule = 0 })

    local rOpt1 = makeRow(page, "pln_o1")
    addF6OptionBtn(rOpt1, "windows", "修窗")
    addF6OptionBtn(rOpt1, "engines", "引擎耐久")
    addF6OptionBtn(rOpt1, "power", "供电")
    addF6OptionBtn(rOpt1, "fire", "灭火堵漏")

    local rOpt2 = makeRow(page, "pln_o2")
    addF6OptionBtn(rOpt2, "deice", "除冰")
    addF6OptionBtn(rOpt2, "fuel", "补油")
    addF6OptionBtn(rOpt2, "weather", "晴空")

    addSectionTitle(page, "pln_single", "单项独立执行")
    local rs1 = makeRow(page, "pln_s1")
    addPageAction("plane", rs1, "sWin", "仅修窗", function() Cheats.RepairWindowsOnly() end)
    addPageAction("plane", rs1, "sEng", "修引擎", function() Cheats.RepairEnginesOnly() end)
    addPageAction("plane", rs1, "sPwr", "修供电", function() Cheats.RepairPowerOnly() end)
    addPageAction("plane", rs1, "sFir", "仅灭火", function() Cheats.ExtinguishFiresOnly() end)

    local rs2 = makeRow(page, "pln_s2")
    addPageAction("plane", rs2, "sIce", "仅除冰", function() Cheats.DeiceOnly() end)
    addPageAction("plane", rs2, "sFul", "仅补油", function() Cheats.RefuelOnly() end)
    addPageAction("plane", rs2, "sWth", "仅晴空", function() Cheats.ClearWeatherOnly() end)

    addSectionTitle(page, "pln_tog", "持续自动保护")
    local rt1 = makeRow(page, "pln_t1")
    addPageToggle("plane", rt1, "godPlane", "飞机无敌", "godPlane", true)
    addPageToggle("plane", rt1, "infFuel", "无限燃油", "infFuel", true)

    local rt2 = makeRow(page, "pln_t2")
    addPageToggle("plane", rt2, "autoDeice", "自动除冰", "autoDeice", false)
    addPageToggle("plane", rt2, "calmWeather", "晴空无颠簸", "calmWeather", true)

    local rt3 = makeRow(page, "pln_t3")
    addPageToggle("plane", rt3, "autoClr", "秒清全部灾害", "autoClearHazards", false)
    addPageToggle("plane", rt3, "fastFly", "巡航加速", "fastFlight", false)

    local rt4 = makeRow(page, "pln_t4")
    addPageAction("plane", rt4, "skipAppr", "跳至降落进近(92%)", function() Cheats.SkipToApproach() end)
    addPageAction("plane", rt4, "board", "开始登机", function() Cheats.ForceBoard() end)

    addSectionTitle(page, "pln_danger", "⚠ 危险操作（需二次确认）")
    local rd = makeRow(page, "pln_rd")
    addPageAction("plane", rd, "flyNow", "强制起飞/进入飞行", function()
        confirmDangerousAction("force_fly", function() Cheats.ForceFly() end)
    end, COLORS.btnDanger, { debounce = true })
end

local function addF7OptionBtn(row, key, label)
    addButtonToBucket(S.pageButtons.cabin, row, true, "f7opt_" .. key, label, COLORS.btnOff, function(e)
        Prefs.Data.f7Options[key] = not Prefs.Data.f7Options[key]
        Prefs.Save()
        if e.refresh then e.refresh(e) end
    end, function(e)
        local on = Prefs.Data.f7Options[key] == true
        pcall(function() e.widget:SetBackgroundColor(on and COLORS.btnOn or COLORS.btnOff) end)
        setText(e.label, string.format("[%s] %s", on and "选" or "否", label))
    end, { fontSize = 11 })
end

local function buildCabinPage(page)
    addSectionTitle(page, "cab_f7", "F7 客舱整理组合（默认仅清洁）")
    local r1 = makeRow(page, "cab_r1")
    addPageAction("cabin", r1, "runF7", "执行 F7 清理 [F7]", function() Cheats.RunF7Combo() end, COLORS.btnOn)
    addPageAction("cabin", r1, "f7All", "勾选全部", function() Cheats.SetAllF7(true) end, COLORS.btnAction, { sizeRule = 0 })
    addPageAction("cabin", r1, "f7Def", "轻量默认", function() Cheats.ResetF7Default() end, COLORS.btnOff, { sizeRule = 0 })

    local ro1 = makeRow(page, "cab_o1")
    addF7OptionBtn(ro1, "trash", "清垃圾")
    addF7OptionBtn(ro1, "spills", "清污渍")
    addF7OptionBtn(ro1, "needs", "清需求")
    addF7OptionBtn(ro1, "satisfaction", "满满意")
    addF7OptionBtn(ro1, "calmPax", "安抚缴械")

    addSectionTitle(page, "cab_single", "单项独立执行")
    local rs1 = makeRow(page, "cab_s1")
    addPageAction("cabin", rs1, "cTr", "仅清垃圾", function() Cheats.CleanTrashOnly() end)
    addPageAction("cabin", rs1, "cSp", "仅清污渍", function() Cheats.CleanSpillsOnly() end)
    addPageAction("cabin", rs1, "cNd", "清需求", function() Cheats.FulfillNeedsOnly() end)

    local rs2 = makeRow(page, "cab_s2")
    addPageAction("cabin", rs2, "cSat", "补满满意度", function() Cheats.RestoreSatisfactionOnly() end)
    addPageAction("cabin", rs2, "cClm", "安抚与缴械", function() Cheats.DisarmAndCalmOnly() end)

    addSectionTitle(page, "cab_tog", "持续托管开关")
    local rt1 = makeRow(page, "cab_t1")
    addPageToggle("cabin", rt1, "maxSat", "锁满满意度", "maxSatisfaction", true)
    addPageToggle("cabin", rt1, "infPat", "需求无限耐心", "infPatience", true)

    local rt2 = makeRow(page, "cab_t2")
    addPageToggle("cabin", rt2, "noVom", "禁呕吐闹事", "noVomitOrChaos", false)
    addPageToggle("cabin", rt2, "keepSeat", "飞行中安坐", "keepSeated", false)

    local rt3 = makeRow(page, "cab_t3")
    addPageToggle("cabin", rt3, "instGal", "备餐零冷却", "instantGalley", true)
    addPageToggle("cabin", rt3, "infChg", "道具无限充能", "infToolCharge", false)
end

local function buildGroundPage(page)
    addSectionTitle(page, "grd_intel", "安检与登机口透视（绑定目标核对）")
    local intel = construct("/Script/UMG.TextBlock", page, "TJCM_GateIntel_" .. S.gen)
    styleText(intel, 12, COLORS.textWarn, false)
    local info = Cheats.GetGateIntel()
    S.gatePaxKey = info.paxKey
    setText(intel, info.text)
    local islot = page:AddChildToVerticalBox(intel)
    pcall(function() islot:SetPadding({ Left = 4, Top = 2, Right = 4, Bottom = 6 }) end)
    S.intelLbl = intel

    local r1 = makeRow(page, "grd_r1")
    addPageAction("ground", r1, "refInt", "刷新目标", function()
        local g = Cheats.GetGateIntel()
        S.gatePaxKey = g.paxKey
        setText(S.intelLbl, g.text)
    end)
    addPageAction("ground", r1, "gRej", "拒绝当前乘客", function()
        local res = Cheats.GateReject(S.gatePaxKey)
        if res.status == "conflict" then
            local g = Cheats.GetGateIntel()
            S.gatePaxKey = g.paxKey
            setText(S.intelLbl, g.text)
        end
    end, COLORS.btnDanger)
    addPageAction("ground", r1, "gFrt", "转为托运", function()
        local res = Cheats.GateToFreight(S.gatePaxKey)
        if res.status == "conflict" then
            local g = Cheats.GetGateIntel()
            S.gatePaxKey = g.paxKey
            setText(S.intelLbl, g.text)
        end
    end)

    addSectionTitle(page, "grd_cargo", "货舱行李（仅白名单行李/货箱）")
    local r2 = makeRow(page, "grd_r2")
    addPageAction("ground", r2, "secC", "固定行李货箱", function() Cheats.SecureAllCargo() end, COLORS.btnOn)
    addPageAction("ground", r2, "repC", "修复破损货箱", function() Cheats.RepairAllCrates() end)

    addSectionTitle(page, "grd_tp", "快捷传送")
    for idx = 1, #Items.TELEPORT_POINTS, 3 do
        local row = makeRow(page, "grd_tp_" .. idx)
        for j = idx, math.min(idx + 2, #Items.TELEPORT_POINTS) do
            local pt = Items.TELEPORT_POINTS[j]
            addPageAction("ground", row, "tp_" .. pt.id, pt.label, function()
                Cheats.TeleportTo(pt.id, pt.label)
            end)
        end
    end
end

local function buildPlayerPage(page)
    addSectionTitle(page, "ply_spd", "步行与飞行分离调速")
    local r1 = makeRow(page, "ply_r1")
    addButtonToBucket(S.pageButtons.player, r1, true, "walkM", "步行倍率", COLORS.btnOff, function(e)
        Cheats.CycleWalkMult()
        if e.refresh then e.refresh(e) end
    end, function(e)
        local m = Flight.GetWalkMult()
        pcall(function() e.widget:SetBackgroundColor(m > 1.0 and COLORS.btnOn or COLORS.btnOff) end)
        setText(e.label, string.format("步行速度: %.1fx", m))
    end)
    addButtonToBucket(S.pageButtons.player, r1, true, "flyM", "飞行倍率", COLORS.btnOff, function(e)
        Cheats.CycleFlyMult()
        if e.refresh then e.refresh(e) end
    end, function(e)
        local m = Flight.GetFlyMult()
        pcall(function() e.widget:SetBackgroundColor(m ~= 1.0 and COLORS.btnOn or COLORS.btnOff) end)
        setText(e.label, string.format("飞行速度: %.1fx", m))
    end)
    addButtonToBucket(S.pageButtons.player, r1, true, "jmpM", "跳跃倍率", COLORS.btnOff, function(e)
        Cheats.CycleJumpMult()
        if e.refresh then e.refresh(e) end
    end, function(e)
        local m = Flight.GetJumpMult()
        pcall(function() e.widget:SetBackgroundColor(m > 1.0 and COLORS.btnOn or COLORS.btnOff) end)
        setText(e.label, string.format("跳跃高度: %.1fx", m))
    end)

    addSectionTitle(page, "ply_fly", "创造飞行、安全回舱与穿墙")
    local r2 = makeRow(page, "ply_r2")
    addPageToggle("player", r2, "cFly", "创造飞行 [F9]", "creativeFly", true)
    addPageAction("player", r2, "retCab", "安全回舱", function() Cheats.ReturnToCabin() end, COLORS.btnOn)

    local r3 = makeRow(page, "ply_r3")
    addPageToggle("player", r3, "noclip", "穿墙无碰撞", "noclip", false)
    addButtonToBucket(S.pageButtons.player, r3, true, "dblSp", "双击空格", COLORS.btnOff, function(e)
        Prefs.Data.doubleTapFly = not Prefs.Data.doubleTapFly
        Prefs.Save()
        if e.refresh then e.refresh(e) end
    end, function(e)
        local on = Prefs.Data.doubleTapFly == true
        pcall(function() e.widget:SetBackgroundColor(on and COLORS.btnOn or COLORS.btnOff) end)
        setText(e.label, string.format("[%s] 双击空格起飞", on and "开" or "关"))
    end)

    local r4 = makeRow(page, "ply_r4")
    addButtonToBucket(S.pageButtons.player, r4, true, "whlSpd", "滚轮调速", COLORS.btnOff, function(e)
        Prefs.Data.scrollFlySpeed = not Prefs.Data.scrollFlySpeed
        Prefs.Save()
        if e.refresh then e.refresh(e) end
    end, function(e)
        local on = Prefs.Data.scrollFlySpeed == true
        pcall(function() e.widget:SetBackgroundColor(on and COLORS.btnOn or COLORS.btnOff) end)
        setText(e.label, string.format("[%s] 滚轮调飞速", on and "开" or "关"))
    end)
    addButtonToBucket(S.pageButtons.player, r4, true, "altNc", "Alt穿墙", COLORS.btnOff, function(e)
        Prefs.Data.altTempNoclip = not Prefs.Data.altTempNoclip
        Prefs.Save()
        if e.refresh then e.refresh(e) end
    end, function(e)
        local on = Prefs.Data.altTempNoclip == true
        pcall(function() e.widget:SetBackgroundColor(on and COLORS.btnOn or COLORS.btnOff) end)
        setText(e.label, string.format("[%s] 按Alt临时穿墙", on and "开" or "关"))
    end)

    local flyHint = construct("/Script/UMG.TextBlock", page, "TJCM_FlyHint_" .. S.gen)
    styleText(flyHint, 11, COLORS.textDim, false)
    setText(flyHint, "操控: WASD 水平视角移动 | 空格 上升 | Ctrl 下降 | Shift 加速 | 松手悬停")
    local hs = page:AddChildToVerticalBox(flyHint)
    pcall(function() hs:SetPadding({ Left = 2, Top = 2, Right = 2, Bottom = 4 }) end)

    addSectionTitle(page, "ply_imm", "物理与交互")
    local r5 = makeRow(page, "ply_r5")
    addPageToggle("player", r5, "noRag", "免疫摔倒眩晕", "noRagdoll", true)
    addPageToggle("player", r5, "farGrab", "超远抓取交互", "farGrab", false)
    addPageAction("player", r5, "brkF", "解除束缚", function() Cheats.BreakFree() end)
end

local function rebuildItemGrid()
    if not Util.IsValid(S.itemGridBox) then return end
    -- 清理旧道具按钮，保留目录页固定按钮
    local kept = {}
    for _, b in ipairs(S.pageButtons.director) do
        if not b.isItemBtn then table.insert(kept, b) end
    end
    S.pageButtons.director = kept
    pcall(function() S.itemGridBox:ClearChildren() end)

    local list
    if S.itemQuery ~= "" then
        list = Items.Search(S.itemQuery)
    elseif S.itemCat == "收藏" then
        list = {}
        for _, fid in ipairs(Prefs.Data.favorites) do
            if string.sub(fid, 1, 5) == "item:" then
                local id = tonumber(string.sub(fid, 6))
                if id and Items.BY_ID[id] then table.insert(list, Items.BY_ID[id]) end
            end
        end
    elseif S.itemCat == "最近" then
        list = {}
        for _, rec in ipairs(Prefs.Data.recent) do
            if string.sub(rec.id, 1, 5) == "item:" then
                local id = tonumber(string.sub(rec.id, 6))
                if id and Items.BY_ID[id] then table.insert(list, Items.BY_ID[id]) end
            end
        end
    else
        list = Items.GetByCategory(S.itemCat)
    end

    if #list == 0 then
        local emp = construct("/Script/UMG.TextBlock", S.itemGridBox, "TJCM_ItEmp_" .. S.gen)
        styleText(emp, 11, COLORS.textDim, false)
        setText(emp, "该分类或搜索条件下暂无道具")
        S.itemGridBox:AddChildToVerticalBox(emp)
        return
    end

    for idx = 1, #list, 3 do
        local row = makeRow(S.itemGridBox, "itg_" .. idx)
        for j = idx, math.min(idx + 2, #list) do
            local it = list[j]
            local label = string.format("[%d]%s", it.id, it.name)
            local btnEntry = addButtonToBucket(S.pageButtons.director, row, true, "it_" .. it.id, label, COLORS.btnAction, function()
                Cheats.SpawnItem(it.id)
            end, nil, { fontSize = 11 })
            btnEntry.isItemBtn = true

            local favId = "item:" .. tostring(it.id)
            local favEntry = addButtonToBucket(S.pageButtons.director, row, true, "itf_" .. it.id, "☆", COLORS.tabInactive, function(fe)
                Prefs.ToggleFavorite(favId)
                if fe.refresh then fe.refresh(fe) end
            end, function(fe)
                local st = Prefs.IsFavorite(favId)
                pcall(function() fe.widget:SetBackgroundColor(st and COLORS.btnWarn or COLORS.tabInactive) end)
                setText(fe.label, st and "★" or "☆")
            end, { sizeRule = 0, fillWeight = 0.0, fontSize = 10 })
            favEntry.isItemBtn = true
        end
    end
end

local function buildDirectorPage(page)
    addSectionTitle(page, "dir_items", "道具分类生成（点击即生成，默认 1 件）")
    local rBatch = makeRow(page, "dir_batch")
    for _, n in ipairs({ 1, 3, 5 }) do
        addButtonToBucket(S.pageButtons.director, rBatch, true, "bat_" .. n, "数量 x" .. n, COLORS.btnOff, function()
            Cheats.SetSpawnBatch(n)
        end, function(e)
            local active = Cheats.State.spawnCount == n
            pcall(function() e.widget:SetBackgroundColor(active and COLORS.btnOn or COLORS.btnOff) end)
        end, { fontSize = 11 })
    end

    local rSearch = makeRow(page, "dir_srch")
    local editOk, edit = pcall(function()
        return construct("/Script/UMG.EditableTextBox", rSearch, "TJCM_Search_" .. S.gen)
    end)
    if editOk and Util.IsValid(edit) then
        pcall(function()
            edit:SetHintText(FText("输入编号或中文名筛选(如: 28 或 鸡笼)"))
        end)
        local es = rSearch:AddChildToHorizontalBox(edit)
        pcall(function()
            es:SetSize({ SizeRule = 1, Value = 1.0 })
            es:SetVerticalAlignment(2)
        end)
        S.searchEdit = edit
        addPageAction("director", rSearch, "clrSrch", "清空筛选", function()
            S.itemQuery = ""
            S.lastSearchText = ""
            pcall(function() edit:SetText(FText("")) end)
            rebuildItemGrid()
        end, COLORS.btnOff, { sizeRule = 0, fontSize = 11 })
    end

    local catTabs = { "维修", "餐饮", "行李货物", "整活", "特殊", "杂物", "收藏", "最近" }
    for idx = 1, #catTabs, 4 do
        local rCat = makeRow(page, "dir_cat_" .. idx)
        for j = idx, math.min(idx + 3, #catTabs) do
            local cat = catTabs[j]
            addButtonToBucket(S.pageButtons.director, rCat, true, "cat_" .. j, cat, COLORS.tabInactive, function()
                S.itemCat = cat
                S.itemQuery = ""
                S.lastSearchText = ""
                if Util.IsValid(S.searchEdit) then
                    pcall(function() S.searchEdit:SetText(FText("")) end)
                end
                rebuildItemGrid()
            end, function(e)
                local active = (S.itemQuery == "" and S.itemCat == cat)
                pcall(function() e.widget:SetBackgroundColor(active and COLORS.tabActive or COLORS.tabInactive) end)
            end, { fontSize = 11 })
        end
    end

    local gridBox = construct("/Script/UMG.VerticalBox", page, "TJCM_ItGrid_" .. S.gen)
    local gs = page:AddChildToVerticalBox(gridBox)
    pcall(function() gs:SetHorizontalAlignment(0) end)
    S.itemGridBox = gridBox
    rebuildItemGrid()

    addSectionTitle(page, "dir_ev", "导演灾难事件（自动检查保护冲突）")
    for idx = 1, #Items.DIRECTOR_EVENTS, 3 do
        local row = makeRow(page, "dir_ev_" .. idx)
        for j = idx, math.min(idx + 2, #Items.DIRECTOR_EVENTS) do
            local ev = Items.DIRECTOR_EVENTS[j]
            local col = (ev.cmd == "calm") and COLORS.btnOn or COLORS.btnDanger
            addPageAction("director", row, "ev_" .. ev.cmd, ev.label, function()
                triggerDirectorWithConflictUI(ev.cmd)
            end, col, { fontSize = 11 })
        end
    end
end

local PAGE_BUILDERS = {
    common   = buildCommonPage,
    economy  = buildEconomyPage,
    plane    = buildPlanePage,
    cabin    = buildCabinPage,
    ground   = buildGroundPage,
    player   = buildPlayerPage,
    director = buildDirectorPage,
}

-- ============================================================================
-- 可见页刷新 & 延迟页构造
-- ============================================================================

local function refreshVisibleButtons()
    for _, entry in ipairs(S.commonButtons) do
        if entry.refresh then pcall(entry.refresh, entry) end
    end
    for _, tb in ipairs(S.tabButtons) do
        local active = (tb.tabId == S.activeTab)
        pcall(function()
            tb.entry.widget:SetBackgroundColor(active and COLORS.tabActive or COLORS.tabInactive)
        end)
    end
    local curBucket = S.pageButtons[S.activeTab] or {}
    for _, entry in ipairs(curBucket) do
        if entry.refresh then pcall(entry.refresh, entry) end
    end
    for _, entry in ipairs(S.modalButtons) do
        if entry.refresh then pcall(entry.refresh, entry) end
    end

    setText(S.statusLbl, Cheats.GetStatusSummary())
    setText(S.footerLbl, "回执: " .. tostring(Cheats.State.lastMsg))
    if S.activeTab == "ground" and Util.IsValid(S.intelLbl) then
        local g = Cheats.GetGateIntel()
        S.gatePaxKey = g.paxKey
        setText(S.intelLbl, g.text)
    end
end

function M.SwitchTab(tabId)
    if not PAGE_BUILDERS[tabId] then
        tabId = "common"
    end
    -- 保存旧页滚动偏移
    if Util.IsValid(S.scroll) then
        pcall(function()
            Prefs.Data.scrollOffsets[S.activeTab] = S.scroll:GetScrollOffset()
        end)
    end

    S.activeTab = tabId
    Prefs.Data.lastTab = tabId
    Prefs.Save()

    local page = S.tabPages[tabId]
    if Util.IsValid(page) and not S.builtPages[tabId] then
        S.pageButtons[tabId] = {}
        PAGE_BUILDERS[tabId](page)
        S.builtPages[tabId] = true
    elseif tabId == "common" and S.builtPages.common then
        rebuildCommonDynamic()
    end

    for id, p in pairs(S.tabPages) do
        pcall(function()
            p:SetVisibility(id == tabId and 0 or 1)
        end)
    end

    if Util.IsValid(S.scroll) then
        local savedOff = Prefs.Data.scrollOffsets[tabId] or 0.0
        pcall(function() S.scroll:SetScrollOffset(savedOff) end)
    end
    refreshVisibleButtons()
end

-- ============================================================================
-- 壳构造与生命周期（本局复用，关面板只折叠，切图销毁重建）
-- ============================================================================

local function destroyShell()
    closeModal()
    if Util.IsValid(S.root) then
        pcall(function() S.root:RemoveFromParent() end)
        pcall(function() S.root:RemoveFromViewport() end)
    end
    S.root = nil
    S.panelSlot = nil
    S.scroll = nil
    S.pagesRoot = nil
    S.statusLbl = nil
    S.footerLbl = nil
    S.intelLbl = nil
    S.searchEdit = nil
    S.itemGridBox = nil
    S.commonDynBox = nil
    S.modalOverlay = nil
    S.modalBox = nil
    S.commonButtons = {}
    S.tabButtons = {}
    S.tabPages = {}
    S.builtPages = {}
    S.pageButtons = {}
    S.modalButtons = {}
end

local function createShell()
    S.gen = S.gen + 1
    local outer = Util.GetGameInstance() or Util.GetLocalPC()
    if not Util.IsValid(outer) then
        error("找不到 GameInstance 或 PlayerController")
    end

    local root = construct("/Script/UMG.UserWidget", outer, "TJCM_Root_" .. S.gen)
    local tree = construct("/Script/UMG.WidgetTree", root, "TJCM_Tree_" .. S.gen)
    root.WidgetTree = tree

    local canvas = construct("/Script/UMG.CanvasPanel", tree, "TJCM_Canvas_" .. S.gen)
    tree.RootWidget = canvas

    local overlayHost = construct("/Script/UMG.Overlay", canvas, "TJCM_Host_" .. S.gen)
    local slot = canvas:AddChildToCanvas(overlayHost)
    S.panelSlot = slot
    applyPanelLayout()

    local outline = construct("/Script/UMG.Border", overlayHost, "TJCM_Outline_" .. S.gen)
    pcall(function()
        outline:SetBrushColor(COLORS.outline)
        outline:SetPadding({ Left = 1.5, Top = 1.5, Right = 1.5, Bottom = 1.5 })
    end)
    local os = overlayHost:AddChildToOverlay(outline)
    pcall(function()
        os:SetHorizontalAlignment(0)
        os:SetVerticalAlignment(0)
    end)

    local innerBg = construct("/Script/UMG.Border", outline, "TJCM_Bg_" .. S.gen)
    pcall(function()
        innerBg:SetBrushColor(COLORS.panelBg)
        innerBg:SetPadding({ Left = 10, Top = 8, Right = 10, Bottom = 8 })
    end)
    local blurOk, blur = pcall(function()
        return construct("/Script/UMG.BackgroundBlur", outline, "TJCM_Blur_" .. S.gen)
    end)
    if blurOk and Util.IsValid(blur) then
        pcall(function()
            blur:SetBlurStrength(8.0)
            blur:SetContent(innerBg)
            outline:SetContent(blur)
        end)
    else
        pcall(function() outline:SetContent(innerBg) end)
    end

    local mainVBox = construct("/Script/UMG.VerticalBox", innerBg, "TJCM_MainVBox_" .. S.gen)
    pcall(function() innerBg:SetContent(mainVBox) end)

    -- 标题栏 + 位置/尺寸切换 + 关闭按钮
    local headerBorder = construct("/Script/UMG.Border", mainVBox, "TJCM_Hdr_" .. S.gen)
    pcall(function()
        headerBorder:SetBrushColor(COLORS.headerBg)
        headerBorder:SetPadding({ Left = 8, Top = 5, Right = 8, Bottom = 5 })
    end)
    local hs = mainVBox:AddChildToVerticalBox(headerBorder)
    pcall(function() hs:SetHorizontalAlignment(0) end)

    local titleRow = construct("/Script/UMG.HorizontalBox", headerBorder, "TJCM_TitleRow_" .. S.gen)
    pcall(function() headerBorder:SetContent(titleRow) end)

    local titleLbl = construct("/Script/UMG.TextBlock", titleRow, "TJCM_Title_" .. S.gen)
    styleText(titleLbl, 14, COLORS.textPrimary, true)
    setText(titleLbl, "胡闹航班修改器 [F8]")
    local ts = titleRow:AddChildToHorizontalBox(titleLbl)
    pcall(function()
        ts:SetSize({ SizeRule = 1, Value = 1.0 })
        ts:SetVerticalAlignment(2)
    end)

    addButtonToBucket(S.commonButtons, titleRow, true, "pos", "靠右", COLORS.tabInactive, function(e)
        local cur = Prefs.Data.panelPos
        local idx = 1
        for i, v in ipairs(POS_ORDER) do if v == cur then idx = i break end end
        Prefs.Data.panelPos = POS_ORDER[(idx % #POS_ORDER) + 1]
        Prefs.Save()
        applyPanelLayout()
        if e.refresh then e.refresh(e) end
    end, function(e)
        setText(e.label, POS_LABELS[Prefs.Data.panelPos] or "靠右")
    end, { sizeRule = 0, fontSize = 11 })

    addButtonToBucket(S.commonButtons, titleRow, true, "size", "中窗", COLORS.tabInactive, function(e)
        local cur = Prefs.Data.panelSize
        local idx = 1
        for i, v in ipairs(SIZE_ORDER) do if v == cur then idx = i break end end
        Prefs.Data.panelSize = SIZE_ORDER[(idx % #SIZE_ORDER) + 1]
        Prefs.Save()
        applyPanelLayout()
        if e.refresh then e.refresh(e) end
    end, function(e)
        setText(e.label, SIZE_LABELS[Prefs.Data.panelSize] or "中窗")
    end, { sizeRule = 0, fontSize = 11 })

    addButtonToBucket(S.commonButtons, titleRow, true, "close", "×", COLORS.btnDanger, function()
        M.Close()
    end, nil, { sizeRule = 0, fontSize = 13 })

    -- 状态条
    local statusLbl = construct("/Script/UMG.TextBlock", mainVBox, "TJCM_Status_" .. S.gen)
    styleText(statusLbl, 11, COLORS.textAccent, false)
    local ss = mainVBox:AddChildToVerticalBox(statusLbl)
    pcall(function() ss:SetPadding({ Left = 4, Top = 4, Right = 4, Bottom = 4 }) end)
    S.statusLbl = statusLbl

    -- 7 个标签按钮横排
    local tabRow = construct("/Script/UMG.HorizontalBox", mainVBox, "TJCM_TabRow_" .. S.gen)
    local trs = mainVBox:AddChildToVerticalBox(tabRow)
    pcall(function()
        trs:SetHorizontalAlignment(0)
        trs:SetPadding({ Left = 0, Top = 0, Right = 0, Bottom = 4 })
    end)

    for _, t in ipairs(TABS) do
        local tid = t.id
        local entry = addButtonToBucket(S.commonButtons, tabRow, true, "tab_" .. tid, t.title, COLORS.tabInactive, function()
            M.SwitchTab(tid)
        end, nil, { fontSize = 11, padLeft = 1, padRight = 1 })
        table.insert(S.tabButtons, { tabId = tid, entry = entry })
    end

    -- 中部滚动区与 7 个空占位页面容器（延迟构造）
    local scroll = construct("/Script/UMG.ScrollBox", mainVBox, "TJCM_Scroll_" .. S.gen)
    S.scroll = scroll
    pcall(function()
        scroll:SetAnimateWheelScrolling(true)
        scroll:SetConsumeMouseWheel(1)
    end)
    local scs = mainVBox:AddChildToVerticalBox(scroll)
    pcall(function()
        scs:SetHorizontalAlignment(0)
        scs:SetSize({ SizeRule = 1, Value = 1.0 })
    end)

    local pagesRoot = construct("/Script/UMG.VerticalBox", scroll, "TJCM_PagesRoot_" .. S.gen)
    pcall(function() scroll:AddChild(pagesRoot) end)
    S.pagesRoot = pagesRoot

    for _, t in ipairs(TABS) do
        local page = construct("/Script/UMG.VerticalBox", pagesRoot, "TJCM_Page_" .. t.id .. "_" .. S.gen)
        local ps = pagesRoot:AddChildToVerticalBox(page)
        pcall(function() ps:SetHorizontalAlignment(0) end)
        pcall(function() page:SetVisibility(1) end)
        S.tabPages[t.id] = page
        S.pageButtons[t.id] = {}
        S.builtPages[t.id] = false
    end

    -- 底部回执栏
    local footBorder = construct("/Script/UMG.Border", mainVBox, "TJCM_Foot_" .. S.gen)
    pcall(function()
        footBorder:SetBrushColor(COLORS.cardBg)
        footBorder:SetPadding({ Left = 8, Top = 4, Right = 8, Bottom = 4 })
    end)
    local fs = mainVBox:AddChildToVerticalBox(footBorder)
    pcall(function()
        fs:SetHorizontalAlignment(0)
        fs:SetPadding({ Left = 0, Top = 4, Right = 0, Bottom = 0 })
    end)

    local footerLbl = construct("/Script/UMG.TextBlock", footBorder, "TJCM_Footer_" .. S.gen)
    styleText(footerLbl, 11, COLORS.textOk, false)
    pcall(function() footBorder:SetContent(footerLbl) end)
    S.footerLbl = footerLbl

    -- 模态弹层覆盖在最上层
    local modalDim = construct("/Script/UMG.Border", overlayHost, "TJCM_ModalDim_" .. S.gen)
    pcall(function()
        modalDim:SetBrushColor(COLORS.modalDim)
        modalDim:SetPadding({ Left = 24, Top = 60, Right = 24, Bottom = 60 })
        modalDim:SetVisibility(1)
    end)
    local mds = overlayHost:AddChildToOverlay(modalDim)
    pcall(function()
        mds:SetHorizontalAlignment(0)
        mds:SetVerticalAlignment(0)
    end)
    local modalCard = construct("/Script/UMG.Border", modalDim, "TJCM_ModalCard_" .. S.gen)
    pcall(function()
        modalCard:SetBrushColor(COLORS.modalBg)
        modalCard:SetPadding({ Left = 14, Top = 12, Right = 14, Bottom = 12 })
        modalDim:SetContent(modalCard)
    end)
    local modalBox = construct("/Script/UMG.VerticalBox", modalCard, "TJCM_ModalBox_" .. S.gen)
    pcall(function() modalCard:SetContent(modalBox) end)
    S.modalOverlay = modalDim
    S.modalBox = modalBox

    root:AddToViewport(9999)
    S.root = root
end

function M.IsOpen()
    return S.isOpen and Util.IsValid(S.root)
end

function M.HasActiveModal()
    return S.activeModal ~= nil
end

function M.Open()
    if S.isOpen and Util.IsValid(S.root) then
        return true
    end
    Flight.HoldInPlace()
    if not Util.IsValid(S.root) then
        local ok, err = pcall(createShell)
        if not ok then
            Util.Log("创建 UMG 面板失败: " .. tostring(err))
            destroyShell()
            S.isOpen = false
            Flight.OnMenuClosed()
            return false
        end
    else
        applyPanelLayout()
    end

    S.isOpen = true
    pcall(function() S.root:SetVisibility(0) end)
    InputMode.EnterUI(S.root)
    local targetTab = Prefs.Data.lastTab or "common"
    M.SwitchTab(targetTab)
    return true
end

function M.Close()
    if not S.isOpen then
        return false
    end
    closeModal()
    if Util.IsValid(S.scroll) then
        pcall(function()
            Prefs.Data.scrollOffsets[S.activeTab] = S.scroll:GetScrollOffset()
            Prefs.Save()
        end)
    end
    S.isOpen = false
    if Util.IsValid(S.root) then
        pcall(function() S.root:SetVisibility(1) end) -- 仅折叠复用，不销毁控件
    end
    InputMode.ExitUI()
    Flight.OnMenuClosed()
    return true
end

function M.Toggle()
    if M.IsOpen() then
        M.Close()
    else
        M.Open()
    end
end

--- Esc 优先关闭弹层，再关闭主面板
function M.HandleEscape()
    if not M.IsOpen() then
        return false
    end
    if M.HasActiveModal() then
        closeModal()
        return true
    end
    M.Close()
    return true
end

function M.OnLevelChanged()
    local wasOpen = S.isOpen
    S.isOpen = false
    destroyShell()
    if wasOpen then
        InputMode.ExitUI()
        Flight.OnMenuClosed()
    else
        InputMode.ResetCache()
    end
end

--- 计算当前轮询按钮集合（关闭=0；有弹层=仅弹层；打开=仅公共+当前页）
function M.GetActivePollBuckets()
    if not M.IsOpen() then
        return {}
    end
    if M.HasActiveModal() then
        return { S.modalButtons }
    end
    return { S.commonButtons, S.pageButtons[S.activeTab] or {} }
end

function M.GetActivePollListCount()
    local total = 0
    for _, b in ipairs(M.GetActivePollBuckets()) do
        total = total + #b
    end
    return total
end

--- 25ms 轮询：仅在面板打开时轮询可见区域按钮，普通按钮按边沿无 180ms 连点锁
function M.Poll()
    if not M.IsOpen() then
        return
    end
    local now = Util.Now()
    local clicked = false

    -- 道具目录搜索框实时读取（仅在导演页打开且无弹层时）
    if S.activeTab == "director" and not M.HasActiveModal() and Util.IsValid(S.searchEdit) then
        local txt = nil
        pcall(function()
            local ft = S.searchEdit:GetText()
            if ft then txt = tostring(ft:ToString()) end
        end)
        if type(txt) == "string" and txt ~= S.lastSearchText then
            S.lastSearchText = txt
            S.itemQuery = txt
            rebuildItemGrid()
        end
    end

    local buckets = M.GetActivePollBuckets()
    for _, bucket in ipairs(buckets) do
        for _, entry in ipairs(bucket) do
            local isDown = false
            pcall(function()
                if entry.widget then
                    isDown = entry.widget:IsPressed() == true
                end
            end)
            if isDown and not entry.wasDown then
                local canFire = true
                if entry.debounce and (now - entry.lastFireAt) < 0.25 then
                    canFire = false
                end
                if canFire then
                    entry.lastFireAt = now
                    clicked = true
                    local ok, err = pcall(entry.onClick, entry)
                    if not ok then
                        Util.Log("按钮执行异常: " .. tostring(err))
                    end
                end
            end
            entry.wasDown = isDown
        end
    end

    if clicked or (now - S.lastStatusAt) >= 0.6 then
        S.lastStatusAt = now
        if M.IsOpen() then
            refreshVisibleButtons()
        end
    end
end

return M
