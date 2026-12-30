-- tests/regression.lua: TJCheatMenu 1.1.0 全量离线模拟回归测试（覆盖 P0 / P1 / P2 验收场景）
-- 说明：本回归套件在模拟 UE4SS/UMG 桩环境中运行，仅用于验证 Lua 业务、状态机、UI 裁剪与防误操作逻辑；
--       无法代替实机对 UE5 物理、真实输入拦截与联机网络的实测验证。

local scriptDir = "mod/TJCheatMenu/Scripts"
package.path = scriptDir .. "/?.lua;" .. scriptDir .. "/?/init.lua;" .. package.path

-- ============================================================================
-- 模拟 UE4SS / UMG 运行时桩
-- ============================================================================

local simClock = 100.0
local origClock = os.clock
os.clock = function() return simClock end

local KeyEnum = {
    F8 = 119, F6 = 117, F7 = 118, F9 = 120,
    ESCAPE = 27, SPACE = 32, INS = 45,
}
_G.Key = KeyEnum

local RegisteredKeyBinds = {}
local LoopCallbacks = {}

_G.RegisterKeyBind = function(code, cb)
    RegisteredKeyBinds[code] = cb
end

_G.LoopAsync = function(ms, cb)
    table.insert(LoopCallbacks, { ms = ms, cb = cb })
end

_G.ExecuteInGameThread = function(fn)
    fn()
end

_G.FName = function(s) return { _fname = tostring(s), ToString = function(self) return self._fname end } end
_G.FText = function(s) return { _ftext = tostring(s), ToString = function(self) return self._ftext end } end

local SimWorld = {
    objectsByClass = {},
    staticClasses  = {},
    keysDown       = {},
    constructed    = {},
    widgetLibCalls = {},
    serverCheats   = {},
}

local function makeValidObj(className, fullName, fields)
    local obj = fields or {}
    obj._valid = true
    obj._class = className
    obj._full  = fullName or (className .. " /Game/Test." .. className .. "_" .. tostring(math.random(1000, 9999)))
    obj.IsValid = function(self) return self._valid == true end
    obj.GetFullName = function(self) return self._full end
    return obj
end

local function makeWidget(classPath, name)
    local w = makeValidObj(classPath, classPath .. ":" .. name, {
        _children = {},
        _vis      = 0,
        _pressed  = false,
        _text     = "",
        _scroll   = 0.0,
        Font      = { Size = 12 },
    })
    w.SetVisibility = function(self, v) self._vis = v end
    w.GetVisibility = function(self) return self._vis end
    w.SetBrushColor = function(self, c) self._brush = c end
    w.SetPadding = function(self, p) self._pad = p end
    w.SetColorAndOpacity = function(self, c) self._col = c end
    w.SetAutoWrapText = function() end
    w.SetJustification = function() end
    w.SetText = function(self, t) self._text = t:ToString() end
    w.GetText = function(self) return FText(self._text) end
    w.SetHintText = function() end
    w.SetBackgroundColor = function(self, c) self._bg = c end
    w.IsPressed = function(self) return self._pressed == true end
    w.AddChild = function(self, c) table.insert(self._children, c); return {} end
    w.AddChildToVerticalBox = function(self, c) table.insert(self._children, c); return { SetPadding = function() end, SetHorizontalAlignment = function() end, SetSize = function() end } end
    w.AddChildToHorizontalBox = function(self, c) table.insert(self._children, c); return { SetPadding = function() end, SetVerticalAlignment = function() end, SetSize = function() end } end
    w.AddChildToCanvas = function(self, c)
        table.insert(self._children, c)
        local slot = makeValidObj("CanvasPanelSlot", "CanvasSlot_" .. tostring(c._name or ""), {
            _anchors = nil,
            _align   = nil,
            _offsets = nil,
        })
        slot.SetAnchors = function(s, a) s._anchors = a end
        slot.SetAlignment = function(s, a) s._align = a end
        slot.SetOffsets = function(s, o) s._offsets = o end
        slot.SetAutoSize = function(s, v) s._auto = v end
        SimWorld.lastCanvasSlot = slot
        return slot
    end
    w.AddChildToOverlay = function(self, c) table.insert(self._children, c); return { SetHorizontalAlignment = function() end, SetVerticalAlignment = function() end } end
    w.SetContent = function(self, c) self._content = c end
    w.ClearChildren = function(self) self._children = {} end
    w.AddToViewport = function(self, z) self._z = z end
    w.RemoveFromParent = function(self) end
    w.RemoveFromViewport = function(self) end
    w.SetAnimateWheelScrolling = function() end
    w.SetConsumeMouseWheel = function() end
    w.GetScrollOffset = function(self) return self._scroll end
    w.SetScrollOffset = function(self, v) self._scroll = v end
    w.SetBlurStrength = function() end
    table.insert(SimWorld.constructed, w)
    return w
end

local WidgetLibCDO = makeValidObj("WidgetBlueprintLibrary", "WidgetBlueprintLibrary", {
    SetInputMode_UIOnlyEx = function(_, pc, w, lock)
        table.insert(SimWorld.widgetLibCalls, "UIOnlyEx")
    end,
    SetInputMode_GameAndUIEx = function(_, pc, w, lock)
        table.insert(SimWorld.widgetLibCalls, "GameAndUIEx")
    end,
    SetInputMode_GameOnly = function(_, pc)
        table.insert(SimWorld.widgetLibCalls, "GameOnly")
    end,
})

local LayoutLibCDO = makeValidObj("WidgetLayoutLibrary", "WidgetLayoutLibrary", {
    GetViewportSize = function() return { X = 1280, Y = 720 } end,
    GetViewportScale = function() return 1.0 end,
})

_G.StaticFindObject = function(path)
    if path == "/Script/UMG.WidgetBlueprintLibrary" then
        return { IsValid = function() return true end, GetClassDefaultObject = function() return WidgetLibCDO end }
    elseif path == "/Script/UMG.WidgetLayoutLibrary" then
        return { IsValid = function() return true end, GetClassDefaultObject = function() return LayoutLibCDO end }
    end
    return { IsValid = function() return true end, _classPath = path }
end

_G.StaticConstructObject = function(cls, outer, fname)
    return makeWidget(cls._classPath or "Widget", fname:ToString())
end

_G.FindAllOf = function(clsName)
    return SimWorld.objectsByClass[clsName] or {}
end

_G.FindFirstOf = function(clsName)
    local list = SimWorld.objectsByClass[clsName]
    return list and list[1] or nil
end

local function resetSimWorld(opts)
    opts = opts or {}
    SimWorld.objectsByClass = {}
    SimWorld.keysDown = {}
    SimWorld.constructed = {}
    SimWorld.widgetLibCalls = {}
    SimWorld.serverCheats = {}

    local gi = makeValidObj("TJGameInstance", "/Engine/Transient:TJGameInstance_1")
    SimWorld.objectsByClass["TJGameInstance"] = { gi }

    local pc = makeValidObj("TJPlayerController", "/Game/Maps/Airport:PC_Local", {
        bShowMouseCursor       = opts.cursorAlreadyOn == true,
        bEnableClickEvents     = opts.cursorAlreadyOn == true,
        bEnableMouseOverEvents = opts.cursorAlreadyOn == true,
        _lookIgnored           = false,
        _moveIgnored           = false,
        PlayerState            = makeValidObj("TJPlayerState", "PS_Local", { bHost = opts.isHost ~= false }),
    })
    pc.IsLocalController = function() return true end
    pc.SetIgnoreLookInput = function(self, v) self._lookIgnored = v end
    pc.IsLookInputIgnored = function(self) return self._lookIgnored end
    pc.SetIgnoreMoveInput = function(self, v) self._moveIgnored = v end
    pc.IsMoveInputIgnored = function(self) return self._moveIgnored end
    pc.GetControlRotation = function() return { Pitch = opts.pitch or -45.0, Yaw = opts.yaw or 0.0, Roll = 0.0 } end
    pc.IsInputKeyDown = function(_, key)
        local kname = (key and key.KeyName and key.KeyName._fname) or (key and key._fname)
        return SimWorld.keysDown[kname] == true
    end
    pc.ServerCheat = function(_, cmd)
        table.insert(SimWorld.serverCheats, cmd)
        if opts.rejectServerCheat then error("blocked") end
        if opts.autoConfirmNextDay and cmd == "nextday" and SimWorld.objectsByClass["TJGameState"] then
            SimWorld.objectsByClass["TJGameState"][1].Day = SimWorld.objectsByClass["TJGameState"][1].Day + 1
        end
    end
    SimWorld.objectsByClass["TJPlayerController"] = { pc }

    if opts.inGame ~= false then
        if opts.isHost ~= false then
            SimWorld.objectsByClass["TJGameMode"] = { makeValidObj("TJGameMode", "/Game/Maps/Airport:GM_1") }
        end

        local plane = nil
        if opts.noPlane ~= true then
            plane = makeValidObj("TJPlane", "/Game/Maps/Airport:TJPlane_1", {
                WindowBroken = opts.windowBroken or 1,
                _loc         = opts.planeLoc or { X = 0, Y = 0, Z = 0 },
                _rot         = opts.planeRot or { Pitch = 0, Yaw = 0, Roll = 0 },
                F = {
                    Hull = opts.hull or 60.0,
                    Fuel = opts.fuel or 0.45,
                    IceL = opts.iceL or 0.8,
                    IceR = opts.iceR or 0.6,
                    Turb = opts.turb or 0.5,
                    Weather = opts.weather or 2,
                    WeatherPower = 0.8,
                    GLoad = 1.4,
                    GFeel = 0.4,
                    bSmooth = false,
                    bEng0 = false,
                    bEng1 = false,
                    bPower = false,
                    bAirborne = opts.airborne == true,
                    X = opts.flightX or 500.0,
                    DestX = opts.destX or 1000.0,
                },
            })
            plane.K2_GetActorLocation = function(self) return self._loc end
            plane.K2_GetActorRotation = function(self) return self._rot end
            plane.OnRep_Windows = function() end
            SimWorld.objectsByClass["TJPlane"] = { plane }
        end

        local gs = makeValidObj("TJGameState", opts.sessionFull or "/Game/Maps/Airport:TJGameState_1", {
            Phase       = opts.phase or 3,
            Day         = opts.day or 1,
            Money       = opts.money or 800,
            Quota       = opts.quota or 1500,
            QuotaEarned = opts.quotaEarned or 300,
            FlightsLeft = 3,
            Upgrades    = 0,
            RescueLines = 0,
            StartAt     = 10.0,
            TurnAt      = 20.0,
            Plane       = plane,
        })
        SimWorld.objectsByClass["TJGameState"] = { gs }
        if opts.rejectMoneyWrite then
            local rawGs = gs
            local proxy = setmetatable({}, {
                __index = rawGs,
                __newindex = function(t, k, v)
                    if k == "Money" then return end -- 模拟客机/服务端拒绝写入 Money
                    rawset(rawGs, k, v)
                end,
            })
            SimWorld.objectsByClass["TJGameState"] = { proxy }
            proxy.IsValid = rawGs.IsValid
            proxy.GetFullName = rawGs.GetFullName
        end

        if opts.noLocalCrew ~= true then
            local mc = makeValidObj("TJMoveComponent", "MC_Local", {
                MaxWalkSpeed              = 500.0,
                MaxAcceleration           = 2048.0,
                JumpZVelocity             = 420.0,
                GravityScale              = 1.0,
                BrakingDecelerationFlying = 0.0,
                MaxFlySpeed               = 600.0,
                Velocity                  = { X = 0.0, Y = 0.0, Z = 0.0 },
                _mode                     = 1,
                _onGround                 = opts.onGround ~= false,
            })
            mc.SetMovementMode = function(self, m) self._mode = m end
            mc.IsMovingOnGround = function(self) return self._onGround == true end

            local crew = makeValidObj("TJCrew", "TJCrew_Local", {
                CharacterMovement = mc,
                Role              = opts.isHost ~= false and 3 or 1,
                HoldDist          = 180.0,
                Held              = nil,
                _collision        = true,
                _loc              = opts.crewLoc or { X = 100.0, Y = 10.0, Z = 50.0 },
                _blocked          = false,
            })
            crew.K2_GetActorLocation = function(self) return self._loc end
            crew.K2_SetActorLocation = function(self, loc) self._loc = { X = loc.X, Y = loc.Y, Z = loc.Z }; return true end
            crew.SetActorEnableCollision = function(self, c) self._collision = c end
            crew.IsOverlappingBlocked = function(self) return self._blocked == true end
            crew.ServerHoldDist = function(self, d) self.HoldDist = d end
            crew.ServerGateNo = function(_, p) table.insert(SimWorld.serverCheats, "GateNo:" .. p:GetFullName()) end
            crew.ServerGateFreight = function(_, p) table.insert(SimWorld.serverCheats, "GateFreight:" .. p:GetFullName()) end
            crew.ServerBreakFree = function() end
            pc.Pawn = crew
            -- 故意把另一个玩家放在 TJCrew 列表第一位，测试不会抓错人
            local otherCrew = makeValidObj("TJCrew", "TJCrew_OtherPlayer", { Role = 1, _loc = { X = 999, Y = 999, Z = 999 } })
            SimWorld.objectsByClass["TJCrew"] = { otherCrew, crew }
        else
            -- 存在其他玩家的 TJCrew，但本地 pc.Pawn 为空
            local otherCrew = makeValidObj("TJCrew", "TJCrew_OtherPlayer", { Role = 1 })
            SimWorld.objectsByClass["TJCrew"] = { otherCrew }
            pc.Pawn = nil
        end
    end
end

-- 使用临时配置文件，避免污染仓库 mod/TJCheatMenu/config.lua
local tmpCfg = os.tmpname()
local Util = require("core.util")
Util.SetBaseDir(scriptDir)
local Prefs = require("core.preferences")
Prefs.SetConfigPath(tmpCfg)
Prefs.ResetDefaults()

local Items = require("core.items")
local Flight = require("core.flight")
local Cheats = require("core.cheats")
local InputMode = require("ui.inputmode")
local Toast = require("ui.toast")
local Panel = require("ui.panel")

-- ============================================================================
-- 断言执行框架
-- ============================================================================
local passed, failed = 0, 0
local failures = {}

local function runTest(name, fn)
    local ok, err = pcall(fn)
    if ok then
        passed = passed + 1
    else
        failed = failed + 1
        table.insert(failures, name .. " -> " .. tostring(err))
    end
end

-- ============================================================================
-- P0 回归测试
-- ============================================================================

runTest("P0-01 写入被拒绝时资金800保留原值且报失败", function()
    resetSimWorld({ money = 800, rejectMoneyWrite = true })
    Cheats.OnSessionChanged("s1")
    local res = Cheats.AddMoney(1000)
    assert(res.ok == false and res.status == "failed")
    assert(string.find(res.message, "800", 1, true), "提示中应包含真实原值800: " .. res.message)
    assert(not string.find(res.message, "1800", 1, true), "禁止提示假成功1800")
    assert(Util.GetGameState().Money == 800)
end)

runTest("P0-02 服务端无回应时进入等待并在超时后提示未确认且不重复发送", function()
    resetSimWorld({ day = 1 })
    Cheats.OnSessionChanged("s2")
    local res = Cheats.NextDay()
    assert(res.ok == true and res.status == "pending")
    local sentBefore = #SimWorld.serverCheats
    for _ = 1, 11 do
        Cheats.Tick()
    end
    assert(#SimWorld.serverCheats == sentBefore, "超时期间不得重复发送指令")
    assert(Cheats.State.lastStatus == "failed")
    assert(string.find(Cheats.State.lastMsg, "超时", 1, true))
end)

runTest("P0-03 不存在飞机时全修不得宣称成功", function()
    resetSimWorld({ noPlane = true })
    Cheats.OnSessionChanged("s3")
    local res = Cheats.RunF6Combo()
    assert(res.ok == false and res.status == "failed")
    assert(string.find(res.message, "不存在有效飞机", 1, true))
end)

runTest("P0-04 客户端(客机)调用需房主功能统一返回denied原因", function()
    resetSimWorld({ isHost = false })
    Cheats.OnSessionChanged("s4")
    local r1 = Cheats.AddMoney(500)
    local r2 = Cheats.RunF6Combo()
    local r3 = Cheats.Toggle("godPlane")
    local r4 = Cheats.SpawnItem(1)
    for _, r in ipairs({ r1, r2, r3, r4 }) do
        assert(r.ok == false and r.status == "denied", "客机应被拒绝: " .. r.message)
    end
    assert(Cheats.IsToggleOn("godPlane") == false)
end)

runTest("P0-05 严禁误抓其他玩家的TJCrew当本地角色", function()
    resetSimWorld({ noLocalCrew = true })
    Cheats.OnSessionChanged("s5")
    assert(Util.GetLocalCrew() == nil, "本地Pawn为空时必须返回nil")
    local res = Cheats.ToggleCreativeFly()
    assert(res.ok == false and Flight.State.creativeFly == false, "无本地角色时飞行开关不得亮起")
end)

runTest("P0-06 商店零元购按对象保存原价并在关闭时恢复", function()
    resetSimWorld({})
    Cheats.OnSessionChanged("s6")
    local st1 = makeValidObj("TJStation", "Station_Shop1", { Kind = 25, Price = 250 })
    SimWorld.objectsByClass["TJStation"] = { st1 }
    assert(Cheats.Toggle("freeShop").ok == true)
    Cheats.Tick()
    assert(st1.Price == 0)
    assert(Cheats.Toggle("freeShop").ok == true)
    assert(st1.Price == 250, "关闭商店零元购应恢复原价250")
end)

runTest("P0-07 无限耐心按需求恢复原截止时间，已变化或失效需求绝不回写", function()
    resetSimWorld({})
    Cheats.OnSessionChanged("s7")
    local p1 = makeValidObj("TJPassenger", "Pax_1", { Need = 1, NeedStart = 10.0, NeedDeadline = 40.0 })
    local p2 = makeValidObj("TJPassenger", "Pax_2", { Need = 2, NeedStart = 12.0, NeedDeadline = 42.0 })
    SimWorld.objectsByClass["TJPassenger"] = { p1, p2 }
    assert(Cheats.Toggle("infPatience").ok == true)
    Cheats.Tick()
    assert(p1.NeedDeadline > 9000 and p2.NeedDeadline > 9000)
    -- 模拟 p2 换了新需求
    p2.Need = 3; p2.NeedStart = 50.0; p2.NeedDeadline = 80.0
    assert(Cheats.Toggle("infPatience").ok == true)
    assert(p1.NeedDeadline == 40.0, "同一需求应恢复原截止时间40.0")
    assert(p2.NeedDeadline == 80.0, "新需求不得被旧截止时间覆盖")
end)

runTest("P0-08 跨局清零一切活跃开关并保留收藏偏好", function()
    resetSimWorld({ sessionFull = "Session_A" })
    Cheats.OnSessionChanged("Session_A")
    Prefs.Data.favorites = { "fix_all", "item:28" }
    Cheats.Toggle("infMoney")
    Cheats.Toggle("godPlane")
    Flight.SetCreativeFly(true)
    assert(Cheats.IsToggleOn("infMoney") and Cheats.IsToggleOn("godPlane") and Cheats.IsToggleOn("creativeFly"))

    resetSimWorld({ sessionFull = "Session_B" })
    Cheats.OnSessionChanged("Session_B")
    assert(#Cheats.GetActiveToggles() == 0, "新对局必须清零上局活跃开关")
    assert(Prefs.IsFavorite("item:28") == true, "用户收藏应保留")
end)

runTest("P0-09 穿墙后按F9关闭飞行必须同步退出穿墙、恢复碰撞、空中切Falling", function()
    resetSimWorld({ airborne = true, onGround = false })
    Cheats.OnSessionChanged("s9")
    assert(Flight.SetNoclip(true).ok == true)
    assert(Flight.State.creativeFly == true and Flight.State.noclip == true)
    local crew = Util.GetLocalCrew()
    local mc = Util.GetMoveComp(crew)
    assert(crew._collision == false)

    local res = Flight.ToggleCreativeFly()
    assert(res.ok == true)
    assert(Flight.State.creativeFly == false and Flight.State.noclip == false)
    assert(crew._collision == true, "关闭飞行必须同步恢复碰撞")
    assert(mc._mode == 3, "在空中关闭飞行必须切MOVE_Falling(3)，而非硬切行走(1)")
end)

runTest("P0-10 穿墙障碍保护：处于被阻挡位置退出穿墙时先退回安全位置再恢复碰撞", function()
    resetSimWorld({ onGround = true, crewLoc = { X = 100, Y = 10, Z = 50 } })
    Cheats.OnSessionChanged("s10")
    Flight.UpdateCabinAnchor()
    Flight.SetNoclip(true)
    local crew = Util.GetLocalCrew()
    crew._loc = { X = 9999, Y = 9999, Z = -500 }
    crew._blocked = true
    local res = Flight.SetCreativeFly(false)
    assert(res.ok == true and crew._collision == true)
    assert(math.abs(crew._loc.X - 100) < 1.0, "应先退回机舱安全坐标再恢复碰撞")
end)

runTest("P0-11 超过92%(如96%)再点跳进近保持96%不变，非飞行阶段拒绝", function()
    resetSimWorld({ phase = 3, airborne = true, flightX = 960.0, destX = 1000.0 })
    Cheats.OnSessionChanged("s11")
    local r1 = Cheats.SkipToApproach()
    assert(r1.ok == true and r1.status == "skipped")
    assert(Util.GetPlane().F.X == 960.0, "已到96%不得倒退回92%")

    resetSimWorld({ phase = 1, airborne = false, flightX = 0.0, destX = 1000.0 })
    Cheats.OnSessionChanged("s11b")
    local r2 = Cheats.SkipToApproach()
    assert(r2.ok == false and r2.status == "failed")
end)

runTest("P0-12 安检绑定目标：换乘客后再操作拒载或托运仅刷新不误杀B", function()
    resetSimWorld({ phase = 1 })
    Cheats.OnSessionChanged("s12")
    local paxA = makeValidObj("TJPassenger", "Pax_A", { DisplayName = "张三" })
    local paxB = makeValidObj("TJPassenger", "Pax_B", { DisplayName = "李四" })
    Util.GetGameState().GatePax = paxA

    local intel = Cheats.GetGateIntel()
    assert(intel.paxKey == "Pax_A")
    -- 换人了
    Util.GetGameState().GatePax = paxB
    local res = Cheats.GateReject(intel.paxKey)
    assert(res.ok == false and res.status == "conflict")
    assert(#SimWorld.serverCheats == 0, "禁止对新乘客B执行旧决定")
end)

runTest("P0-13 固定行李仅限白名单，绝不固定活鸡/餐车/钢琴/足球", function()
    resetSimWorld({ phase = 1 })
    Cheats.OnSessionChanged("s13")
    local bag   = makeValidObj("TJItem", "Item_Bag", { Kind = 20, bSecured = false })
    local crate = makeValidObj("TJItem", "Item_Crate", { Kind = 25, bSecured = false })
    local chick = makeValidObj("TJItem", "Item_Chicken", { Kind = 29, bSecured = false })
    local cart  = makeValidObj("TJItem", "Item_Trolley", { Kind = 35, bSecured = false })
    local piano = makeValidObj("TJItem", "Item_Piano", { Kind = 36, bSecured = false })
    local ball  = makeValidObj("TJItem", "Item_Ball", { Kind = 41, bSecured = false })
    bag.OnRep_Secured = function() end; crate.OnRep_Secured = function() end
    SimWorld.objectsByClass["TJItem"] = { bag, crate, chick, cart, piano, ball }

    local res = Cheats.SecureAllCargo()
    assert(res.ok == true)
    assert(bag.bSecured == true and crate.bSecured == true)
    assert(chick.bSecured == false and cart.bSecured == false and piano.bSecured == false and ball.bSecured == false)
end)

runTest("P0-14 导演事件冲突检查：提供暂停冲突选项且绝不关闭其他保护", function()
    resetSimWorld({ phase = 3 })
    Cheats.OnSessionChanged("s14")
    Cheats.Toggle("calmWeather")
    Cheats.Toggle("infFuel") -- 无关保护

    local r1 = Cheats.TriggerDirector("storm")
    assert(r1.ok == false and r1.status == "conflict")
    assert(#r1.details.conflicts == 1 and r1.details.conflicts[1].key == "calmWeather")

    local r2 = Cheats.TriggerDirector("storm", { pauseConflicts = true })
    assert(r2.ok == true and Cheats.IsToggleOn("calmWeather") == false)
    assert(Cheats.IsToggleOn("infFuel") == true, "暂停冲突项时绝不能关闭玩家其他保护")
end)

-- ============================================================================
-- P1 回归测试
-- ============================================================================

runTest("P1-01 仅注册F8主开关，默认不注册Insert，双击空格默认关闭", function()
    RegisteredKeyBinds = {}
    package.loaded["main"] = nil
    require("main")
    assert(RegisteredKeyBinds[KeyEnum.F8] ~= nil, "必须注册F8")
    assert(RegisteredKeyBinds[KeyEnum.INS] == nil, "默认禁止注册Insert")
    assert(RegisteredKeyBinds[KeyEnum.ESCAPE] ~= nil)
    assert(Prefs.Data.doubleTapFly == false)
end)

runTest("P1-02 Esc优先收起弹层再关面板，且开面板原地悬停、关面板清时间差", function()
    resetSimWorld({ phase = 3, airborne = true, onGround = false })
    Cheats.OnSessionChanged("s_ui1")
    Flight.SetCreativeFly(true)
    local mc = Util.GetMoveComp()
    mc.Velocity = { X = 300, Y = 0, Z = 100 }

    assert(Panel.Open() == true)
    assert(mc.Velocity.X == 0 and mc.Velocity.Z == 0, "开菜单瞬间必须原地悬停")
    assert(Flight.State.menuHolding == true)

    -- 切到经济页点危险动作弹层
    Panel.SwitchTab("economy")
    -- 找「跳至下一天」触发弹层
    for _, b in ipairs(Panel.GetActivePollBuckets()[2]) do
        if b.label._text == "跳至下一天" then b.onClick(b) break end
    end
    assert(Panel.HasActiveModal() == true)
    assert(Panel.HandleEscape() == true)
    assert(Panel.HasActiveModal() == false and Panel.IsOpen() == true, "第一下Esc应只收起弹层")
    assert(Panel.HandleEscape() == true)
    assert(Panel.IsOpen() == false, "第二下Esc应关闭主面板")
    assert(Flight.State.menuHolding == false)
end)

runTest("P1-03 原本处于游戏菜单时关闭我方面板不得强行切回GameOnly", function()
    resetSimWorld({ cursorAlreadyOn = true })
    Cheats.OnSessionChanged("s_ui2")
    Panel.Open()
    Panel.Close()
    assert(InputMode.LastAction == "ExitUI:PreservedExistingMenu", "不得强行破坏已有游戏菜单")
    assert(Util.GetLocalPC().bShowMouseCursor == true)
end)

runTest("P1-04 关闭面板后Toast仍显示并在到期后自动折叠", function()
    resetSimWorld({})
    Cheats.OnSessionChanged("s_toast")
    Panel.Close()
    Cheats.RunF6Combo()
    local txt, _, vis = Toast.GetLast()
    assert(vis == true and string.find(txt, "F6维护", 1, true))
    simClock = simClock + 3.0
    Toast.Tick()
    local _, _, visAfter = Toast.GetLast()
    assert(visAfter == false, "超时后Toast应自动折叠")
end)

runTest("P1-05 延迟构造与轮询裁剪：关面板轮询=0，普通按钮150ms内两次独立点击生效两次", function()
    resetSimWorld({ money = 0 })
    Cheats.OnSessionChanged("s_poll")
    Panel.Close()
    assert(Panel.GetActivePollListCount() == 0, "关面板时轮询数必须为0")

    Panel.Open()
    Panel.SwitchTab("economy")
    local countEco = Panel.GetActivePollListCount()
    assert(countEco > 0 and countEco < 40, "延迟构造后轮询数应仅含公共+当前页: " .. tostring(countEco))

    local addBtn = nil
    for _, b in ipairs(Panel.GetActivePollBuckets()[2]) do
        if b.label._text == "+$1,000" then addBtn = b break end
    end
    assert(addBtn ~= nil)
    -- 模拟 60ms 间隔两次独立按压释放 (150ms 内两次均生效)
    addBtn.widget._pressed = true; Panel.Poll()
    addBtn.widget._pressed = false; Panel.Poll()
    simClock = simClock + 0.06
    addBtn.widget._pressed = true; Panel.Poll()
    addBtn.widget._pressed = false; Panel.Poll()
    assert(Util.GetGameState().Money == 2000, "150ms内两次独立点击应均生效，实际=" .. tostring(Util.GetGameState().Money))
    Panel.Close()
end)

runTest("P1-06 1280x720 / 1920x1080 / 窄屏几何不越界且靠右不遮准星", function()
    for _, vp in ipairs({ { 1280, 720 }, { 1920, 1080 }, { 960, 540 } }) do
        for _, pos in ipairs({ "right", "left", "center" }) do
            for _, sz in ipairs({ "small", "medium", "large" }) do
                local g = Panel.ComputePanelGeometry(vp[1], vp[2], pos, sz)
                assert(g.left >= 16 and g.top >= 16)
                assert(g.left + g.width <= vp[1] - 16)
                assert(g.top + g.height <= vp[2] - 16)
            end
        end
    end
    local g720 = Panel.ComputePanelGeometry(1280, 720, "right", "medium")
    assert(g720.left > 640, "1280x720默认右侧面板不得遮挡中心准星")
end)

runTest("P1-07 步行/飞行分离调速、单一位移路径与滚轮不干扰抓取", function()
    resetSimWorld({ phase = 3, airborne = true })
    Cheats.OnSessionChanged("s_fly")
    Prefs.Data.walkSpeedMult = 1.0
    Prefs.Data.flySpeedMult = 2.0
    Prefs.Data.scrollFlySpeed = true
    Flight.ApplyWalkParams()
    assert(Util.GetMoveComp().MaxWalkSpeed == 500.0, "飞行调速不得改变步行速度")

    Flight.SetCreativeFly(true)
    local crew = Util.GetLocalCrew()
    local mc = Util.GetMoveComp(crew)
    SimWorld.keysDown["W"] = true
    simClock = simClock + 0.05
    Flight.Tick()
    -- 常规飞行只写 Velocity，不直接瞬移坐标
    assert(mc.Velocity.X > 1000.0 and crew._loc.X == 100.0, "常规飞行仅写Velocity（单一位移路径）")

    -- 穿墙飞行时 Velocity 归零，仅改坐标（不叠加双重位移）
    Flight.SetNoclip(true)
    simClock = simClock + 0.05
    Flight.Tick()
    assert(mc.Velocity.X == 0.0 and crew._loc.X > 100.0, "穿墙飞行仅修改坐标且Velocity归零")

    -- 抓着东西时滚轮不能抢占调飞速
    crew.Held = makeValidObj("TJItem", "Held_1")
    local handled = Flight.HandleFlightWheel(1, false)
    assert(handled == false, "抓取物体时滚轮不得修改飞行速度")
    crew.Held = nil
    local handledFree, newFly = Flight.HandleFlightWheel(1, false)
    assert(handledFree == true and newFly == 2.5)
end)

runTest("P1-08 安全回舱使用相对飞机坐标随飞机移动换算，无锚点绝不猜坐标", function()
    resetSimWorld({ phase = 3, onGround = false })
    Cheats.OnSessionChanged("s_cab1")
    local noAnchor = Flight.ReturnToCabin()
    assert(noAnchor.ok == false and string.find(noAnchor.message, "锚点", 1, true))

    -- 在机舱地面记录相对锚点
    local mc = Util.GetMoveComp()
    local crew = Util.GetLocalCrew()
    local plane = Util.GetPlane()
    plane._loc = { X = 1000, Y = 0, Z = 500 }
    crew._loc = { X = 1100, Y = 20, Z = 550 }
    mc._onGround = true
    Flight.UpdateCabinAnchor()

    -- 飞机往前飞并旋转90度，玩家在空中偏离
    Flight.SetNoclip(true)
    plane._loc = { X = 5000, Y = 2000, Z = 800 }
    plane._rot = { Pitch = 0, Yaw = 90, Roll = 0 }
    crew._loc = { X = 0, Y = 0, Z = 0 }

    local ret = Flight.ReturnToCabin()
    assert(ret.ok == true and Flight.State.noclip == false)
    -- 原局部 (100, 20, 50) 旋转 Yaw=90° 后世界偏移约为 (-20, 100, 50)
    assert(math.abs(crew._loc.X - 4980) < 1.0 and math.abs(crew._loc.Y - 2100) < 1.0 and math.abs(crew._loc.Z - 850) < 1.0)
end)

runTest("P1-09 轻量默认F6(不动油/天气/除冰)与轻量默认F7(只清洁)", function()
    resetSimWorld({ phase = 3, windowBroken = 1, hull = 50, fuel = 0.25, iceL = 0.9, turb = 0.8 })
    Cheats.OnSessionChanged("s_f67")
    local fire = makeValidObj("TJHazard", "H_Fire", { Kind = 0 })
    fire.K2_DestroyActor = function(self) self._valid = false end
    SimWorld.objectsByClass["TJHazard"] = { fire }

    local r6 = Cheats.RunF6Combo()
    assert(r6.ok == true)
    local p = Util.GetPlane()
    assert(p.WindowBroken == 0 and p.F.Hull == 100.0 and p.F.bPower == true)
    assert(p.F.Fuel == 0.25, "默认F6不得擅自改油量")
    assert(p.F.IceL == 0.9, "默认F6不得擅自改除冰")
    assert(p.F.Turb == 0.8, "默认F6不得擅自改天气")

    local trash = makeValidObj("TJItem", "It_Trash", { Kind = 13 })
    trash.K2_DestroyActor = function(self) self._valid = false end
    SimWorld.objectsByClass["TJItem"] = { trash }
    local pax = makeValidObj("TJPassenger", "Pax_Need", { Need = 2, Satisfaction = 0.4, Mood = 2 })
    SimWorld.objectsByClass["TJPassenger"] = { pax }

    local r7 = Cheats.RunF7Combo()
    assert(r7.ok == true and trash._valid == false)
    assert(pax.Need == 2 and pax.Satisfaction == 0.4, "默认F7只做清洁，不得改乘客需求与满意度")
end)

-- ============================================================================
-- P2 回归测试
-- ============================================================================

runTest("P2-01 53道具分类全覆盖、搜索精准、小批量节流", function()
    resetSimWorld({})
    Cheats.OnSessionChanged("s_items")
    assert(#Items.CATALOG == 53)
    for _, it in ipairs(Items.CATALOG) do
        assert(it.cat ~= nil and it.name ~= "")
    end
    local searchRes = Items.Search("28")
    assert(#searchRes == 1 and searchRes[1].id == 28)
    local chickenRes = Items.Search("鸡笼")
    assert(#chickenRes >= 1 and chickenRes[1].id == 28)

    local r1 = Cheats.SpawnItem(28, 3)
    assert(r1.ok == true and #SimWorld.serverCheats == 3)
    local rFast = Cheats.SpawnItem(28, 1)
    assert(rFast.ok == false and rFast.status == "skipped", "连续快速连点刷物必须节流")
end)

runTest("P2-02 4套预设不含不可逆动作，差异预览与只改涉及项，损坏配置自动回退", function()
    resetSimWorld({ phase = 3 })
    Cheats.OnSessionChanged("s_pre")
    for _, pid in ipairs(Prefs.GetPresetOrder()) do
        local pr = Prefs.GetPreset(pid)
        assert(pr.toggles.nextday == nil and pr.toggles.money == nil)
    end
    Cheats.Toggle("noRagdoll")
    local pv = Cheats.PreviewPreset("casual")
    assert(#pv.toEnable == 5 and #pv.toDisable == 0)
    Cheats.ApplyPreset("casual")
    assert(Cheats.IsToggleOn("godPlane") == true)
    assert(Cheats.IsToggleOn("noRagdoll") == true, "应用预设不得改变未涉及的开关")

    -- 损坏配置文件自动回退默认值
    local f = io.open(tmpCfg, "w")
    f:write("broken lua {{{{ syntax")
    f:close()
    local okLoad = Prefs.Load()
    assert(okLoad == false and Prefs.Data.version == Prefs.VERSION and Prefs.Data.lastTab == "common")
end)

-- ============================================================================
-- 细粒度补充用例 (26..53)
-- ============================================================================

runTest("P0-15 资金正常加钱读回验证(800->1800)", function()
    resetSimWorld({ money = 800 })
    Cheats.OnSessionChanged("s26")
    local r = Cheats.AddMoney(1000)
    assert(r.ok == true and Util.GetGameState().Money == 1800)
end)

runTest("P0-16 服务端确认跳天成功完成pending队列", function()
    resetSimWorld({ day = 1, autoConfirmNextDay = true })
    Cheats.OnSessionChanged("s27")
    local r = Cheats.NextDay()
    assert(r.status == "pending")
    Cheats.Tick()
    assert(Cheats.State.lastStatus == "ok" and Util.GetGameState().Day == 2)
end)

runTest("P0-17 客机按F6热键与UI按钮同源返回denied", function()
    resetSimWorld({ isHost = false })
    Cheats.OnSessionChanged("s28")
    RegisteredKeyBinds[KeyEnum.F6]()
    assert(Cheats.State.lastStatus == "denied")
end)

runTest("P0-18 超远抓取保存原距离180并在关闭时恢复", function()
    resetSimWorld({})
    Cheats.OnSessionChanged("s29")
    local crew = Util.GetLocalCrew()
    assert(Cheats.Toggle("farGrab").ok == true and crew.HoldDist == 1200.0)
    assert(Cheats.Toggle("farGrab").ok == true and crew.HoldDist == 180.0)
end)

runTest("P0-19 无限耐心对已完成的失效需求(Need=0)绝不回写旧截止时间", function()
    resetSimWorld({})
    Cheats.OnSessionChanged("s30")
    local pax = makeValidObj("TJPassenger", "Pax_Done", { Need = 1, NeedStart = 10.0, NeedDeadline = 40.0 })
    SimWorld.objectsByClass["TJPassenger"] = { pax }
    Cheats.Toggle("infPatience")
    Cheats.Tick()
    pax.Need = 0
    pax.NeedDeadline = 0.0
    Cheats.Toggle("infPatience")
    assert(pax.NeedDeadline == 0.0)
end)

runTest("P0-20 地面上关闭创造飞行切MOVE_Walking(1)", function()
    resetSimWorld({ onGround = true })
    Cheats.OnSessionChanged("s31")
    Flight.SetCreativeFly(true)
    Flight.SetCreativeFly(false)
    assert(Util.GetMoveComp()._mode == 1)
end)

runTest("P0-21 Alt临时穿墙：按住开启，被阻挡时松开自动退回进入前安全点", function()
    resetSimWorld({ onGround = false, crewLoc = { X = 120, Y = 20, Z = 60 } })
    Cheats.OnSessionChanged("s32")
    Prefs.Data.altTempNoclip = true
    Flight.SetCreativeFly(true)
    local crew = Util.GetLocalCrew()

    SimWorld.keysDown["LeftAlt"] = true
    simClock = simClock + 0.05
    Flight.Tick()
    assert(Flight.State.altHoldingNoclip == true and crew._collision == false)

    crew._loc = { X = 999, Y = 999, Z = 999 }
    crew._blocked = true
    SimWorld.keysDown["LeftAlt"] = false
    simClock = simClock + 0.05
    Flight.Tick()
    assert(Flight.State.altHoldingNoclip == false and crew._collision == true)
    assert(math.abs(crew._loc.X - 120) < 1.0)
end)

runTest("P0-22 航程50%时跳进近准确推进至92%", function()
    resetSimWorld({ phase = 3, airborne = true, flightX = 500.0, destX = 1000.0 })
    Cheats.OnSessionChanged("s33")
    local r = Cheats.SkipToApproach()
    assert(r.ok == true and r.status == "ok" and math.abs(Util.GetPlane().F.X - 920.0) < 1.0)
end)

runTest("P0-23 DestX<=0时跳进近拒绝", function()
    resetSimWorld({ phase = 3, airborne = true, flightX = 0.0, destX = 0.0 })
    Cheats.OnSessionChanged("s34")
    local r = Cheats.SkipToApproach()
    assert(r.ok == false and r.status == "failed")
end)

runTest("P0-24 安检转托运在目标换人时同样拒绝误操作", function()
    resetSimWorld({ phase = 1 })
    Cheats.OnSessionChanged("s35")
    local paxA = makeValidObj("TJPassenger", "Pax_GA", { DisplayName = "A" })
    local paxB = makeValidObj("TJPassenger", "Pax_GB", { DisplayName = "B" })
    Util.GetGameState().GatePax = paxA
    local intel = Cheats.GetGateIntel()
    Util.GetGameState().GatePax = paxB
    local r = Cheats.GateToFreight(intel.paxKey)
    assert(r.ok == false and r.status == "conflict" and #SimWorld.serverCheats == 0)
end)

runTest("P0-25 固定行李计数精确统计跳过已固定项且不计失败项", function()
    resetSimWorld({ phase = 1 })
    Cheats.OnSessionChanged("s36")
    local b1 = makeValidObj("TJItem", "B1", { Kind = 20, bSecured = true })
    local b2 = makeValidObj("TJItem", "B2", { Kind = 23, bSecured = false })
    b2.OnRep_Secured = function() end
    SimWorld.objectsByClass["TJItem"] = { b1, b2 }
    local r = Cheats.SecureAllCargo()
    assert(r.ok == true and string.find(r.message, "成功 1, 跳过 1", 1, true))
end)

runTest("P0-26 导演冲突矩阵覆盖着火/结冰/恐慌", function()
    resetSimWorld({ phase = 3 })
    Cheats.OnSessionChanged("s37")
    Cheats.Toggle("autoClearHazards")
    Cheats.Toggle("autoDeice")
    Cheats.Toggle("noVomitOrChaos")
    Cheats.Toggle("maxSatisfaction")
    assert(#Cheats.CheckDirectorConflicts("fire") == 1)
    assert(#Cheats.CheckDirectorConflicts("ice") == 2)
    assert(#Cheats.CheckDirectorConflicts("fear") == 2)
end)

runTest("P0-27 F9热键与UI创造飞行按钮同源生效", function()
    resetSimWorld({ onGround = true })
    Cheats.OnSessionChanged("s38")
    RegisteredKeyBinds[KeyEnum.F9]()
    assert(Flight.State.creativeFly == true)
    RegisteredKeyBinds[KeyEnum.F9]()
    assert(Flight.State.creativeFly == false)
end)

runTest("P1-10 面板记住上次标签与滚动位置，关闭再打开自动恢复", function()
    resetSimWorld({})
    Cheats.OnSessionChanged("s39")
    Panel.Open()
    Panel.SwitchTab("cabin")
    Panel.Close()
    assert(Prefs.Data.lastTab == "cabin")
    Panel.Open()
    assert(Panel.GetActivePollListCount() > 0)
    Panel.Close()
end)

runTest("P1-11 切图OnLevelChanged销毁面板句柄并清理输入状态", function()
    resetSimWorld({})
    Cheats.OnSessionChanged("s40")
    Panel.Open()
    assert(Panel.IsOpen() == true)
    Panel.OnLevelChanged()
    assert(Panel.IsOpen() == false)
    assert(InputMode.LastAction == "ExitUI:GameOnly")
end)

runTest("P1-12 模态弹层打开时仅轮询弹层按钮，阻止背景页点击穿透", function()
    resetSimWorld({ money = 0 })
    Cheats.OnSessionChanged("s41")
    Panel.Open()
    Panel.SwitchTab("economy")
    for _, b in ipairs(Panel.GetActivePollBuckets()[2]) do
        if b.label._text == "跳至下一天" then b.onClick(b) break end
    end
    assert(Panel.HasActiveModal() == true)
    local buckets = Panel.GetActivePollBuckets()
    assert(#buckets == 1 and #buckets[1] == 2, "弹层打开时应仅轮询弹层2个按钮")
    Panel.HandleEscape()
    Panel.Close()
end)

runTest("P1-13 创造飞行视角低头Pitch=-60时WASD仍严格水平移动(Z=0)", function()
    resetSimWorld({ pitch = -60.0, yaw = 0.0 })
    Cheats.OnSessionChanged("s42")
    Prefs.Data.flySpeedMult = 1.0
    Flight.SetCreativeFly(true)
    SimWorld.keysDown["W"] = true
    simClock = simClock + 0.04
    Flight.Tick()
    local v = Util.GetMoveComp().Velocity
    assert(v.X > 600.0 and math.abs(v.Z) < 0.01)
end)

runTest("P1-14 创造飞行空格上升、Ctrl下降、Shift加速、松手悬停", function()
    resetSimWorld({})
    Cheats.OnSessionChanged("s43")
    Prefs.Data.flySpeedMult = 1.0
    Flight.SetCreativeFly(true)
    local mc = Util.GetMoveComp()

    SimWorld.keysDown["SpaceBar"] = true
    simClock = simClock + 0.03; Flight.Tick()
    assert(mc.Velocity.Z > 400.0)

    SimWorld.keysDown["SpaceBar"] = false
    SimWorld.keysDown["LeftControl"] = true
    SimWorld.keysDown["LeftShift"] = true
    simClock = simClock + 0.03; Flight.Tick()
    assert(mc.Velocity.Z < -800.0)

    SimWorld.keysDown["LeftControl"] = false
    SimWorld.keysDown["LeftShift"] = false
    simClock = simClock + 0.03; Flight.Tick()
    assert(mc.Velocity.X == 0 and mc.Velocity.Y == 0 and mc.Velocity.Z == 0)
end)

runTest("P1-15 飞机单项操作互相隔离(仅修窗不动引擎/油量/天气)", function()
    resetSimWorld({ windowBroken = 2, hull = 40, fuel = 0.3, iceL = 0.7, turb = 0.6 })
    Cheats.OnSessionChanged("s44")
    Cheats.RepairWindowsOnly()
    local p = Util.GetPlane()
    assert(p.WindowBroken == 0 and p.F.Hull == 40 and p.F.Fuel == 0.3 and p.F.IceL == 0.7 and p.F.Turb == 0.6)
end)

runTest("P1-16 客舱单项操作互相隔离(仅清污渍不动垃圾/需求/满意度)", function()
    resetSimWorld({})
    Cheats.OnSessionChanged("s45")
    local vomit = makeValidObj("TJHazard", "H_Vom", { Kind = 4 })
    vomit.K2_DestroyActor = function(self) self._valid = false end
    SimWorld.objectsByClass["TJHazard"] = { vomit }
    local trash = makeValidObj("TJItem", "It_Cup", { Kind = 14 })
    trash.K2_DestroyActor = function(self) self._valid = false end
    SimWorld.objectsByClass["TJItem"] = { trash }
    local pax = makeValidObj("TJPassenger", "Pax_1", { Need = 1, Satisfaction = 0.5 })
    SimWorld.objectsByClass["TJPassenger"] = { pax }

    Cheats.CleanSpillsOnly()
    assert(vomit._valid == false and trash._valid == true and pax.Need == 1 and pax.Satisfaction == 0.5)
end)

runTest("P1-17 F6/F7全选与恢复轻量默认正确切换", function()
    Cheats.SetAllF6(true)
    assert(Prefs.Data.f6Options.fuel == true and Prefs.Data.f6Options.weather == true)
    Cheats.ResetF6Default()
    assert(Prefs.Data.f6Options.fuel == false and Prefs.Data.f6Options.windows == true)

    Cheats.SetAllF7(true)
    assert(Prefs.Data.f7Options.needs == true and Prefs.Data.f7Options.satisfaction == true)
    Cheats.ResetF7Default()
    assert(Prefs.Data.f7Options.needs == false and Prefs.Data.f7Options.trash == true)
end)

runTest("P2-03 道具支持英文名与分类名筛选", function()
    local resEn = Items.Search("Magnet")
    assert(#resEn == 1 and resEn[1].id == 47)
    local resCat = Items.GetByCategory("维修")
    assert(#resCat >= 6)
end)

runTest("P2-04 道具SpawnItem确认成功后弹出完成回执", function()
    resetSimWorld({})
    Cheats.OnSessionChanged("s48")
    simClock = simClock + 1.0
    local list = {}
    SimWorld.objectsByClass["TJItem"] = list
    local r = Cheats.SpawnItem(1, 1)
    assert(r.status == "pending")
    table.insert(list, makeValidObj("TJItem", "Spawned_Ext", { Kind = 1 }))
    Cheats.Tick()
    assert(Cheats.State.lastStatus == "ok")
end)

runTest("P2-05 预设可编辑并持久化保存重读", function()
    Cheats.UpdatePresetToggle("explore", "infFuel", true)
    assert(Prefs.Load() == true)
    assert(Prefs.GetPreset("explore").toggles.infFuel == true)
end)

runTest("P2-06 偏好版本不匹配(version=99)自动回退默认值", function()
    local f = io.open(tmpCfg, "w")
    f:write("return { version = 99, lastTab = 'invalid' }")
    f:close()
    local ok = Prefs.Load()
    assert(ok == false and Prefs.Data.version == Prefs.VERSION and Prefs.Data.lastTab == "common")
end)

runTest("P1-18 常用页展示已开启功能并可一键关闭", function()
    resetSimWorld({})
    Cheats.OnSessionChanged("s51")
    Cheats.Toggle("godPlane")
    Panel.Open()
    Panel.SwitchTab("common")
    local offBtn = nil
    for _, b in ipairs(Panel.GetActivePollBuckets()[2]) do
        if string.find(b.label._text, "点此关闭", 1, true) then offBtn = b break end
    end
    assert(offBtn ~= nil)
    offBtn.onClick(offBtn)
    assert(Cheats.IsToggleOn("godPlane") == false)
    Panel.Close()
end)

runTest("P0-28 危险动作弹层点取消不发送指令", function()
    resetSimWorld({})
    Cheats.OnSessionChanged("s52")
    Panel.Open()
    Panel.SwitchTab("economy")
    for _, b in ipairs(Panel.GetActivePollBuckets()[2]) do
        if b.label._text == "跳至下一天" then b.onClick(b) break end
    end
    local cancelBtn = Panel.GetActivePollBuckets()[1][2]
    assert(cancelBtn.label._text == "取消")
    cancelBtn.onClick(cancelBtn)
    assert(#SimWorld.serverCheats == 0 and Panel.HasActiveModal() == false)
    Panel.Close()
end)

runTest("P1-19 开关按钮带明确[开]/[关]文字，默认收藏不含危险动作", function()
    resetSimWorld({})
    Cheats.OnSessionChanged("s53")
    Panel.Open()
    Panel.SwitchTab("plane")
    local hasTextTag = false
    for _, b in ipairs(Panel.GetActivePollBuckets()[2]) do
        local txt = b.label._text or ""
        if string.sub(txt, 1, #"[开]") == "[开]" or string.sub(txt, 1, #"[关]") == "[关]" then
            hasTextTag = true
            break
        end
    end
    assert(hasTextTag == true)
    for _, fav in ipairs(Prefs.CreateDefaults().favorites) do
        assert(fav ~= "next_day" and fav ~= "go_results" and fav ~= "force_fly")
    end
    Panel.Close()
end)

runTest("P1-20 响应式原生锚点：16:10/720p/DPI缩放下靠右永远贴右侧不裁切", function()
    resetSimWorld({})
    Cheats.OnSessionChanged("s54")
    Prefs.Data.panelPos = "right"
    Prefs.Data.panelSize = "medium"

    -- 16:10 屏 (2560x1600 -> 1080基准逻辑宽 1728) 靠右应使用 anchorX=1.0 与负 offsetLeft
    local g1610 = Panel.ComputePanelGeometry(1728, 1080, "right", "medium")
    assert(g1610.anchorX == 1.0 and g1610.offsetLeft == -(g1610.width + 20))
    assert(g1610.left + g1610.width <= 1728 - 16)

    local gLeft = Panel.ComputePanelGeometry(1280, 720, "left", "small")
    assert(gLeft.anchorX == 0.0 and gLeft.offsetLeft == 20)

    local gCenter = Panel.ComputePanelGeometry(1280, 720, "center", "large")
    assert(gCenter.anchorX == 0.5 and gCenter.offsetLeft == -math.floor(gCenter.width / 2))

    Panel.OnLevelChanged()
    Panel.Open()
    local slot = SimWorld.lastCanvasSlot
    assert(slot ~= nil and slot._anchors ~= nil and slot._offsets ~= nil)
    assert(slot._anchors.Minimum.X == 1.0 and slot._anchors.Maximum.X == 1.0, "默认靠右必须使用右侧锚点X=1.0")
    assert(slot._offsets.Left == -(slot._offsets.Right + 20), "靠右偏移Left必须为-(width+20)")
    Panel.Close()
end)

os.clock = origClock
os.remove(tmpCfg)

print(string.format("REGRESSION_SUMMARY: total=%d passed=%d failed=%d", passed + failed, passed, failed))
if failed > 0 then
    for _, msg in ipairs(failures) do
        print("FAIL: " .. msg)
    end
    os.exit(1)
end
