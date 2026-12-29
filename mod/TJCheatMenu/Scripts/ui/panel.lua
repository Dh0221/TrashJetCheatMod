-- ui/panel.lua: 原生 UE5.8 UMG 中文悬浮面板 (6 大分类标签 + 边沿轮询防崩按钮)
local Util = require("core.util")
local Items = require("core.items")
local Cheats = require("core.cheats")
local InputMode = require("ui.inputmode")

local M = {}

local COLORS = {
    outline      = { R = 0.18, G = 0.50, B = 0.85, A = 0.88 },
    panelBg      = { R = 0.06, G = 0.08, B = 0.12, A = 0.92 },
    headerBg     = { R = 0.10, G = 0.14, B = 0.21, A = 0.96 },
    cardBg       = { R = 0.10, G = 0.13, B = 0.19, A = 0.85 },
    btnOff       = { R = 0.14, G = 0.18, B = 0.26, A = 1.0 },
    btnOn        = { R = 0.09, G = 0.58, B = 0.40, A = 1.0 },
    btnAction    = { R = 0.14, G = 0.32, B = 0.58, A = 1.0 },
    btnDanger    = { R = 0.58, G = 0.18, B = 0.20, A = 1.0 },
    tabActive    = { R = 0.12, G = 0.48, B = 0.82, A = 1.0 },
    tabInactive  = { R = 0.13, G = 0.16, B = 0.23, A = 1.0 },
    textPrimary  = { R = 0.95, G = 0.97, B = 1.00, A = 1.0 },
    textAccent   = { R = 0.42, G = 0.82, B = 1.00, A = 1.0 },
    textWarn     = { R = 1.00, G = 0.78, B = 0.32, A = 1.0 },
    textOk       = { R = 0.45, G = 0.96, B = 0.65, A = 1.0 },
}

local TABS = {
    { id = "economy",  title = "经济" },
    { id = "plane",    title = "飞机" },
    { id = "cabin",    title = "客舱" },
    { id = "ground",   title = "地勤" },
    { id = "player",   title = "角色" },
    { id = "director", title = "导演" },
}

local S = {
    gen        = 0,
    isOpen     = false,
    activeTab  = "economy",
    root       = nil,
    scroll     = nil,
    statusLbl  = nil,
    footerLbl  = nil,
    intelLbl   = nil,
    spawnLbl   = nil,
    tabPages   = {},
    tabButtons = {},
    buttons    = {},
    lastStatusAt = 0,
}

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
    if tb == nil then
        return
    end
    pcall(function()
        tb:SetText(FText(tostring(str)))
    end)
end

local function styleText(tb, size, color, bold)
    if tb == nil then
        return
    end
    color = color or COLORS.textPrimary
    pcall(function()
        if tb.Font then
            tb.Font.Size = size or 13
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

local function addSpacer(vbox, tag, h)
    local sp = construct("/Script/UMG.Spacer", vbox, "TJCM_Sp_" .. tag .. "_" .. S.gen)
    pcall(function()
        sp:SetSize({ X = 1, Y = h or 6 })
    end)
    vbox:AddChildToVerticalBox(sp)
    return sp
end

local function addSectionTitle(vbox, tag, text)
    addSpacer(vbox, tag .. "_top", 4)
    local lbl = construct("/Script/UMG.TextBlock", vbox, "TJCM_Sec_" .. tag .. "_" .. S.gen)
    styleText(lbl, 13, COLORS.textAccent, true)
    setText(lbl, "■ " .. text)
    local slot = vbox:AddChildToVerticalBox(lbl)
    pcall(function()
        slot:SetPadding({ Left = 2, Top = 2, Right = 2, Bottom = 4 })
    end)
    return lbl
end

local function makeRow(vbox, tag)
    local row = construct("/Script/UMG.HorizontalBox", vbox, "TJCM_Row_" .. tag .. "_" .. S.gen)
    local slot = vbox:AddChildToVerticalBox(row)
    pcall(function()
        slot:SetHorizontalAlignment(0) -- HAlign_Fill
        slot:SetPadding({ Left = 0, Top = 2, Right = 0, Bottom = 2 })
    end)
    return row
end

local function addButton(parent, isHBox, tag, initialText, bgColor, onClick, refreshFn, opts)
    opts = opts or {}
    local btn = construct("/Script/UMG.Button", parent, "TJCM_Btn_" .. tag .. "_" .. S.gen)
    local lbl = construct("/Script/UMG.TextBlock", btn, "TJCM_Lbl_" .. tag .. "_" .. S.gen)

    pcall(function()
        btn:SetBackgroundColor(bgColor or COLORS.btnAction)
    end)
    styleText(lbl, opts.fontSize or 12, opts.textColor or COLORS.textPrimary, opts.bold ~= false)
    setText(lbl, initialText)
    pcall(function()
        lbl:SetJustification(1) -- Center
    end)
    pcall(function()
        btn:AddChild(lbl)
    end)

    local slot = nil
    if isHBox then
        slot = parent:AddChildToHorizontalBox(btn)
        pcall(function()
            slot:SetSize({ SizeRule = opts.sizeRule or 1, Value = opts.fillWeight or 1.0 })
            slot:SetPadding({
                Left = opts.padLeft or 2,
                Top = opts.padTop or 1,
                Right = opts.padRight or 2,
                Bottom = opts.padBottom or 1,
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
        onClick    = onClick,
        refresh    = refreshFn,
    }
    table.insert(S.buttons, entry)
    if refreshFn then
        refreshFn(entry)
    end
    return entry
end

local function addToggleButton(row, tag, title, toggleKey)
    return addButton(row, true, tag, title, COLORS.btnOff, function(entry)
        Cheats.Toggle(toggleKey, title)
        if entry.refresh then
            entry.refresh(entry)
        end
    end, function(entry)
        local on = Cheats.State.toggles[toggleKey] == true
        pcall(function()
            entry.widget:SetBackgroundColor(on and COLORS.btnOn or COLORS.btnOff)
        end)
        setText(entry.label, string.format("[%s] %s", on and "开" or "关", title))
    end)
end

local function addActionButton(row, tag, title, fn, color)
    return addButton(row, true, tag, title, color or COLORS.btnAction, function()
        fn()
    end, nil)
end

local function refreshAllButtons()
    for _, entry in ipairs(S.buttons) do
        if entry.refresh then
            pcall(entry.refresh, entry)
        end
    end
    for _, tb in ipairs(S.tabButtons) do
        local active = (tb.tabId == S.activeTab)
        pcall(function()
            tb.entry.widget:SetBackgroundColor(active and COLORS.tabActive or COLORS.tabInactive)
        end)
    end
    setText(S.statusLbl, Cheats.GetStatusSummary())
    setText(S.footerLbl, "回执: " .. tostring(Cheats.State.lastMsg))
    if S.activeTab == "ground" and S.intelLbl then
        setText(S.intelLbl, Cheats.GetGateIntel())
    end
    if S.spawnLbl then
        local id = Cheats.State.spawnItemId
        setText(S.spawnLbl, string.format("当前选中: [%d] %s", id, Items.GetItemName(id)))
    end
end

function M.SwitchTab(tabId)
    S.activeTab = tabId
    for id, page in pairs(S.tabPages) do
        pcall(function()
            page:SetVisibility(id == tabId and 0 or 1) -- 0=Visible, 1=Collapsed(不占布局高度)
        end)
    end
    pcall(function()
        if S.scroll then
            S.scroll:ScrollToStart()
        end
    end)
    refreshAllButtons()
end

-- ============================================================================
-- 构建 6 个分类页面
-- ============================================================================

local function buildEconomyPage(page)
    addSectionTitle(page, "eco_cash", "公司资金与配额")
    local r1 = makeRow(page, "eco_r1")
    addActionButton(r1, "add1k", "+$1,000", function() Cheats.AddMoney(1000) end)
    addActionButton(r1, "add10k", "+$10,000", function() Cheats.AddMoney(10000) end)
    addActionButton(r1, "sub500", "-$500", function() Cheats.AddMoney(-500) end, COLORS.btnOff)

    local r2 = makeRow(page, "eco_r2")
    addToggleButton(r2, "infMoney", "锁无限资金", "infMoney")
    addActionButton(r2, "doneQuota", "一键完成配额", function() Cheats.CompleteQuota() end, COLORS.btnOn)

    local r3 = makeRow(page, "eco_r3")
    addToggleButton(r3, "noQuota", "配额自动达标", "noQuotaStress")
    addToggleButton(r3, "freeShop", "商店零元购", "freeShop")

    addSectionTitle(page, "eco_prog", "进度、升级与救援线")
    local r4 = makeRow(page, "eco_r4")
    addActionButton(r4, "addFlight1", "剩余航班 +1", function() Cheats.AddFlights(1) end)
    addActionButton(r4, "addFlight5", "剩余航班 +5", function() Cheats.AddFlights(5) end)
    addActionButton(r4, "unlockUpg", "解锁设备升级", function() Cheats.UnlockAllUpgrades() end, COLORS.btnOn)

    local rRescue = makeRow(page, "eco_rescue")
    addActionButton(rRescue, "rescue3", "救援线设为 3", function() Cheats.SetRescueLines(3) end)
    addActionButton(rRescue, "rescue0", "清空救援线(防传回)", function() Cheats.SetRescueLines(0) end, COLORS.btnOff)

    local r5 = makeRow(page, "eco_r5")
    addToggleButton(r5, "lockStars", "锁五星防辞退", "lockFiveStars")
    addToggleButton(r5, "freezeTime", "冻结倒计时", "freezeTimers")

    local r6 = makeRow(page, "eco_r6")
    addActionButton(r6, "goResults", "立即进入结算", function() Cheats.GoResults() end)
    addActionButton(r6, "nextDay", "跳至下一天", function() Cheats.NextDay() end, COLORS.btnDanger)
end

local function buildPlanePage(page)
    addSectionTitle(page, "pln_safe", "飞机防护与自动维修")
    local r1 = makeRow(page, "pln_r1")
    addActionButton(r1, "fixAll", "一键全修 & 灭火 [F6]", function() Cheats.FixAllNow() end, COLORS.btnOn)

    local r2 = makeRow(page, "pln_r2")
    addToggleButton(r2, "godPlane", "飞机无敌", "godPlane")
    addToggleButton(r2, "infFuel", "无限燃油", "infFuel")

    local r3 = makeRow(page, "pln_r3")
    addToggleButton(r3, "autoDeice", "自动除冰", "autoDeice")
    addToggleButton(r3, "calmWeather", "晴空无颠簸", "calmWeather")

    local r4 = makeRow(page, "pln_r4")
    addToggleButton(r4, "autoClearHaz", "秒清全部灾害", "autoClearHazards")

    addSectionTitle(page, "pln_nav", "航程推进与阶段控制")
    local r5 = makeRow(page, "pln_r5")
    addToggleButton(r5, "fastFlight", "巡航加速", "fastFlight")
    addActionButton(r5, "skipAppr", "跳至降落进近", function() Cheats.SkipToApproach() end)

    local r6 = makeRow(page, "pln_r6")
    addActionButton(r6, "forceBoard", "开始登机", function() Cheats.ForceBoard() end)
    addActionButton(r6, "forceFly", "强制起飞", function() Cheats.ForceFly() end)
end

local function buildCabinPage(page)
    addSectionTitle(page, "cab_pax", "乘客情绪与需求托管")
    local r1 = makeRow(page, "cab_r1")
    addActionButton(r1, "satAll", "一键满满意清垃圾 [F7]", function() Cheats.SatisfyAllAndClean() end, COLORS.btnOn)

    local r2 = makeRow(page, "cab_r2")
    addToggleButton(r2, "maxSat", "锁满满意度", "maxSatisfaction")
    addToggleButton(r2, "infPat", "需求无限耐心", "infPatience")

    local r3 = makeRow(page, "cab_r3")
    addToggleButton(r3, "noVomit", "禁呕吐闹事", "noVomitOrChaos")
    addToggleButton(r3, "keepSeat", "飞行中安坐", "keepSeated")

    addSectionTitle(page, "cab_galley", "备餐效率与保洁道具")
    local r4 = makeRow(page, "cab_r4")
    addToggleButton(r4, "instGalley", "备餐零冷却", "instantGalley")
    addToggleButton(r4, "infCharge", "道具无限充能", "infToolCharge")

    local r5 = makeRow(page, "cab_r5")
    addActionButton(r5, "cleanTrash", "清理全舱垃圾", function() Cheats.CleanAllTrash() end)
end

local function buildGroundPage(page)
    addSectionTitle(page, "grd_intel", "安检与登机口透视")
    local intel = construct("/Script/UMG.TextBlock", page, "TJCM_GateIntel_" .. S.gen)
    styleText(intel, 12, COLORS.textWarn, false)
    setText(intel, Cheats.GetGateIntel())
    local islot = page:AddChildToVerticalBox(intel)
    pcall(function()
        islot:SetPadding({ Left = 4, Top = 2, Right = 4, Bottom = 6 })
    end)
    S.intelLbl = intel

    local r1 = makeRow(page, "grd_r1")
    addActionButton(r1, "refIntel", "刷新透视", function() setText(S.intelLbl, Cheats.GetGateIntel()) end)
    addActionButton(r1, "gateReject", "拒绝当前乘客", function() Cheats.GateReject() end, COLORS.btnDanger)
    addActionButton(r1, "gateFreight", "转为货舱托运", function() Cheats.GateToFreight() end)

    addSectionTitle(page, "grd_cargo", "货舱行李一键处理")
    local r2 = makeRow(page, "grd_r2")
    addActionButton(r2, "secCargo", "一键固定所有行李/货箱", function() Cheats.SecureAllCargo() end, COLORS.btnOn)
    addActionButton(r2, "repCrates", "修复全部破损易碎箱", function() Cheats.RepairAllCrates() end)

    addSectionTitle(page, "grd_tp", "机场与飞机快捷传送")
    for idx = 1, #Items.TELEPORT_POINTS, 3 do
        local row = makeRow(page, "grd_tp_" .. idx)
        for j = idx, math.min(idx + 2, #Items.TELEPORT_POINTS) do
            local pt = Items.TELEPORT_POINTS[j]
            addActionButton(row, "tp_" .. pt.id, pt.label, function()
                Cheats.TeleportTo(pt.id, pt.label)
            end)
        end
    end
end

local function buildPlayerPage(page)
    addSectionTitle(page, "ply_move", "移动速度与跳跃强化")
    local r1 = makeRow(page, "ply_r1")
    addButton(r1, true, "spdMult", "移速倍率", COLORS.btnAction, function(entry)
        Cheats.CycleSpeedMult()
        if entry.refresh then entry.refresh(entry) end
    end, function(entry)
        local m = Cheats.GetSpeedMult()
        pcall(function() entry.widget:SetBackgroundColor(m > 1.0 and COLORS.btnOn or COLORS.btnOff) end)
        setText(entry.label, string.format("移动速度: %.1fx", m))
    end)

    addButton(r1, true, "jmpMult", "跳跃倍率", COLORS.btnAction, function(entry)
        Cheats.CycleJumpMult()
        if entry.refresh then entry.refresh(entry) end
    end, function(entry)
        local m = Cheats.GetJumpMult()
        pcall(function() entry.widget:SetBackgroundColor(m > 1.0 and COLORS.btnOn or COLORS.btnOff) end)
        setText(entry.label, string.format("跳跃高度: %.1fx", m))
    end)

    addSectionTitle(page, "ply_phys", "创造模式飞行与物理免疫")
    local rFly = makeRow(page, "ply_rfly")
    addToggleButton(rFly, "cFly", "创造飞行 [F9/双空格]", "creativeFly")
    addToggleButton(rFly, "dblFly", "双击空格切飞行", "doubleTapFly")

    local r2 = makeRow(page, "ply_r2")
    addToggleButton(r2, "noclip", "穿墙无碰撞(Noclip)", "noclip")
    addToggleButton(r2, "noRag", "免疫摔倒/眩晕", "noRagdoll")

    local r3 = makeRow(page, "ply_r3")
    addToggleButton(r3, "farGrab", "超远抓取交互", "farGrab")
    addActionButton(r3, "brkFree", "解除摔倒/束缚", function() Cheats.BreakFree() end)
end

local function buildDirectorPage(page)
    addSectionTitle(page, "dir_spawn", "道具生成器 (1-53 号全道具)")
    local spLbl = construct("/Script/UMG.TextBlock", page, "TJCM_SpawnCur_" .. S.gen)
    styleText(spLbl, 12, COLORS.textOk, true)
    setText(spLbl, string.format("当前选中: [%d] %s", Cheats.State.spawnItemId, Items.GetItemName(Cheats.State.spawnItemId)))
    local sslot = page:AddChildToVerticalBox(spLbl)
    pcall(function()
        sslot:SetPadding({ Left = 4, Top = 2, Right = 4, Bottom = 4 })
    end)
    S.spawnLbl = spLbl

    local rSel = makeRow(page, "dir_rsel")
    addActionButton(rSel, "prevIt", "◀ 上一个", function() Cheats.StepSpawnItem(-1) end, COLORS.btnOff)
    addActionButton(rSel, "spawnCur", "生成当前道具", function() Cheats.SpawnItem() end, COLORS.btnOn)
    addActionButton(rSel, "nextIt", "下一个 ▶", function() Cheats.StepSpawnItem(1) end, COLORS.btnOff)

    addSectionTitle(page, "dir_qspawn", "常用与整活道具快捷生成")
    for idx = 1, #Items.QUICK_SPAWN_IDS, 3 do
        local row = makeRow(page, "dir_qs_" .. idx)
        for j = idx, math.min(idx + 2, #Items.QUICK_SPAWN_IDS) do
            local itemId = Items.QUICK_SPAWN_IDS[j]
            local itemName = Items.GetItemName(itemId)
            addActionButton(row, "qs_" .. itemId, itemName, function()
                Cheats.State.spawnItemId = itemId
                Cheats.SpawnItem(itemId)
            end)
        end
    end

    addSectionTitle(page, "dir_events", "房主整活 / 导演灾难触发器")
    for idx = 1, #Items.DIRECTOR_EVENTS, 3 do
        local row = makeRow(page, "dir_ev_" .. idx)
        for j = idx, math.min(idx + 2, #Items.DIRECTOR_EVENTS) do
            local ev = Items.DIRECTOR_EVENTS[j]
            local col = (ev.cmd == "calm") and COLORS.btnOn or COLORS.btnDanger
            addActionButton(row, "ev_" .. ev.cmd, ev.label, function()
                Cheats.TriggerDirector(ev.cmd, ev.label)
            end, col)
        end
    end
end

-- ============================================================================
-- 面板构建与销毁生命周期
-- ============================================================================

local function destroyInternal()
    if Util.IsValid(S.root) then
        pcall(function() S.root:RemoveFromParent() end)
        pcall(function() S.root:RemoveFromViewport() end)
    end
    S.root = nil
    S.scroll = nil
    S.statusLbl = nil
    S.footerLbl = nil
    S.intelLbl = nil
    S.spawnLbl = nil
    S.tabPages = {}
    S.tabButtons = {}
    S.buttons = {}
end

local function createWidgetTree()
    S.gen = S.gen + 1
    local outer = Util.GetGameInstance() or Util.GetLocalPC()
    if not Util.IsValid(outer) then
        error("找不到 GameInstance 或 PlayerController，无法挂载 UMG")
    end

    local root = construct("/Script/UMG.UserWidget", outer, "TJCM_Root_" .. S.gen)
    local tree = construct("/Script/UMG.WidgetTree", root, "TJCM_Tree_" .. S.gen)
    root.WidgetTree = tree

    local canvas = construct("/Script/UMG.CanvasPanel", tree, "TJCM_Canvas_" .. S.gen)
    tree.RootWidget = canvas

    -- 外框高亮描边
    local outline = construct("/Script/UMG.Border", canvas, "TJCM_Outline_" .. S.gen)
    pcall(function()
        outline:SetBrushColor(COLORS.outline)
        outline:SetPadding({ Left = 1.5, Top = 1.5, Right = 1.5, Bottom = 1.5 })
    end)

    -- 主底板 (尝试包裹 BackgroundBlur，不支持则直接挂载)
    local innerBg = construct("/Script/UMG.Border", outline, "TJCM_PanelBg_" .. S.gen)
    pcall(function()
        innerBg:SetBrushColor(COLORS.panelBg)
        innerBg:SetPadding({ Left = 12, Top = 10, Right = 12, Bottom = 10 })
    end)

    local blurOk, blur = pcall(function()
        return construct("/Script/UMG.BackgroundBlur", outline, "TJCM_Blur_" .. S.gen)
    end)
    if blurOk and Util.IsValid(blur) then
        pcall(function()
            blur:SetBlurStrength(8.0)
            blur:SetPadding({ Left = 0, Top = 0, Right = 0, Bottom = 0 })
            blur:SetContent(innerBg)
            outline:SetContent(blur)
        end)
    else
        pcall(function()
            outline:SetContent(innerBg)
        end)
    end

    local mainVBox = construct("/Script/UMG.VerticalBox", innerBg, "TJCM_MainVBox_" .. S.gen)
    pcall(function()
        innerBg:SetContent(mainVBox)
    end)

    -- 1. 顶部标题栏
    local headerBorder = construct("/Script/UMG.Border", mainVBox, "TJCM_HdrBg_" .. S.gen)
    pcall(function()
        headerBorder:SetBrushColor(COLORS.headerBg)
        headerBorder:SetPadding({ Left = 8, Top = 6, Right = 8, Bottom = 6 })
    end)
    local hdrSlot = mainVBox:AddChildToVerticalBox(headerBorder)
    pcall(function()
        hdrSlot:SetHorizontalAlignment(0)
    end)

    local titleRow = construct("/Script/UMG.HorizontalBox", headerBorder, "TJCM_TitleRow_" .. S.gen)
    pcall(function()
        headerBorder:SetContent(titleRow)
    end)

    local titleLbl = construct("/Script/UMG.TextBlock", titleRow, "TJCM_Title_" .. S.gen)
    styleText(titleLbl, 15, COLORS.textPrimary, true)
    setText(titleLbl, "胡闹航班 全功能修改器  [F8]")
    local tSlot = titleRow:AddChildToHorizontalBox(titleLbl)
    pcall(function()
        tSlot:SetSize({ SizeRule = 1, Value = 1.0 })
        tSlot:SetVerticalAlignment(2)
    end)

    addButton(titleRow, true, "close", "× 关闭", COLORS.btnDanger, function()
        M.Close()
    end, nil, { sizeRule = 0, fillWeight = 0.0, fontSize = 12 })

    -- 2. 状态实时条
    local statusLbl = construct("/Script/UMG.TextBlock", mainVBox, "TJCM_Status_" .. S.gen)
    styleText(statusLbl, 11, COLORS.textAccent, false)
    setText(statusLbl, Cheats.GetStatusSummary())
    local stSlot = mainVBox:AddChildToVerticalBox(statusLbl)
    pcall(function()
        stSlot:SetPadding({ Left = 4, Top = 6, Right = 4, Bottom = 6 })
    end)
    S.statusLbl = statusLbl

    -- 3. 6 个分区标签横排
    local tabRow = construct("/Script/UMG.HorizontalBox", mainVBox, "TJCM_TabRow_" .. S.gen)
    local trSlot = mainVBox:AddChildToVerticalBox(tabRow)
    pcall(function()
        trSlot:SetHorizontalAlignment(0)
        trSlot:SetPadding({ Left = 0, Top = 0, Right = 0, Bottom = 6 })
    end)

    for _, t in ipairs(TABS) do
        local tabId = t.id
        local entry = addButton(tabRow, true, "tab_" .. tabId, t.title, COLORS.tabInactive, function()
            M.SwitchTab(tabId)
        end, nil, { fontSize = 12 })
        table.insert(S.tabButtons, { tabId = tabId, entry = entry })
    end

    -- 4. 中部滚动区 + 6 个页面容器
    local scroll = construct("/Script/UMG.ScrollBox", mainVBox, "TJCM_Scroll_" .. S.gen)
    S.scroll = scroll
    pcall(function()
        scroll:SetAnimateWheelScrolling(true)
        scroll:SetConsumeMouseWheel(1)
    end)
    local scSlot = mainVBox:AddChildToVerticalBox(scroll)
    pcall(function()
        scSlot:SetHorizontalAlignment(0)
        scSlot:SetSize({ SizeRule = 1, Value = 1.0 })
    end)

    local scrollContainer = construct("/Script/UMG.VerticalBox", scroll, "TJCM_PagesRoot_" .. S.gen)
    pcall(function()
        scroll:AddChild(scrollContainer)
    end)

    local pageBuilders = {
        economy  = buildEconomyPage,
        plane    = buildPlanePage,
        cabin    = buildCabinPage,
        ground   = buildGroundPage,
        player   = buildPlayerPage,
        director = buildDirectorPage,
    }
    for _, t in ipairs(TABS) do
        local page = construct("/Script/UMG.VerticalBox", scrollContainer, "TJCM_Page_" .. t.id .. "_" .. S.gen)
        local pSlot = scrollContainer:AddChildToVerticalBox(page)
        pcall(function()
            pSlot:SetHorizontalAlignment(0)
        end)
        pageBuilders[t.id](page)
        S.tabPages[t.id] = page
    end

    -- 5. 底部回执栏
    local footBorder = construct("/Script/UMG.Border", mainVBox, "TJCM_FootBg_" .. S.gen)
    pcall(function()
        footBorder:SetBrushColor(COLORS.cardBg)
        footBorder:SetPadding({ Left = 8, Top = 5, Right = 8, Bottom = 5 })
    end)
    local fbSlot = mainVBox:AddChildToVerticalBox(footBorder)
    pcall(function()
        fbSlot:SetHorizontalAlignment(0)
        fbSlot:SetPadding({ Left = 0, Top = 6, Right = 0, Bottom = 0 })
    end)

    local footerLbl = construct("/Script/UMG.TextBlock", footBorder, "TJCM_Footer_" .. S.gen)
    styleText(footerLbl, 11, COLORS.textOk, false)
    setText(footerLbl, "回执: " .. tostring(Cheats.State.lastMsg))
    pcall(function()
        footBorder:SetContent(footerLbl)
    end)
    S.footerLbl = footerLbl

    -- 停靠屏幕右侧 (540x700)
    local slot = canvas:AddChildToCanvas(outline)
    pcall(function()
        slot:SetAnchors({ Minimum = { X = 1.0, Y = 0.0 }, Maximum = { X = 1.0, Y = 0.0 } })
        slot:SetAlignment({ X = 0.0, Y = 0.0 })
        slot:SetOffsets({ Left = -564.0, Top = 28.0, Right = 540.0, Bottom = 700.0 })
        slot:SetAutoSize(false)
    end)

    root:AddToViewport(9999)
    S.root = root
    M.SwitchTab(S.activeTab)
end

function M.IsOpen()
    return S.isOpen and Util.IsValid(S.root)
end

function M.Open()
    if S.isOpen and Util.IsValid(S.root) then
        return true
    end
    destroyInternal()
    local ok, err = pcall(createWidgetTree)
    if not ok then
        Util.Log("创建 UMG 面板失败: " .. tostring(err))
        destroyInternal()
        S.isOpen = false
        return false
    end
    S.isOpen = true
    pcall(function()
        S.root:SetVisibility(0)
    end)
    InputMode.EnterUI(S.root)
    refreshAllButtons()
    return true
end

function M.Close()
    local wasOpen = S.isOpen
    S.isOpen = false
    destroyInternal()
    if wasOpen then
        InputMode.ExitUI()
    end
end

function M.Toggle()
    if M.IsOpen() then
        M.Close()
    else
        M.Open()
    end
end

function M.OnLevelChanged()
    local wasOpen = S.isOpen
    S.isOpen = false
    destroyInternal()
    InputMode.ResetCache()
    if wasOpen then
        M.Open()
    end
end

--- 35ms 轮询按钮按压边沿与周期状态刷新
function M.Poll()
    if not M.IsOpen() then
        return
    end
    local now = Util.Now()
    local clicked = false
    for _, entry in ipairs(S.buttons) do
        local isDown = false
        pcall(function()
            if entry.widget then
                isDown = entry.widget:IsPressed() == true
            end
        end)
        if isDown and not entry.wasDown and (now - entry.lastFireAt) > 0.18 then
            entry.lastFireAt = now
            clicked = true
            local ok, err = pcall(entry.onClick, entry)
            if not ok then
                Util.Log("按钮执行异常: " .. tostring(err))
            end
        end
        entry.wasDown = isDown
    end

    if clicked or (now - S.lastStatusAt) >= 0.4 then
        S.lastStatusAt = now
        if M.IsOpen() then
            refreshAllButtons()
        end
    end
end

return M
