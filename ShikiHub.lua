--[[
    ShikiHub v1.0 (Delta Mobile) - Noob Tower Defense 2 (NBTD 2)
    Basis: TD Macro v2.6
    Record/Play: Place, Upgrade, Sell, Target
    Fitur: Save/Load/Delete makro, Auto Start (Play dari lobby), Auto Play (rejoin),
           Auto Replay, Auto Speed x2/x3, Auto Vote Difficulty, Anti AFK (ringan),
           Auto Summon, Auto Vote Skip, Sell All @Wave, Match-End Guard,
           Diagnosis teleport/AFK + Copy Log

    Remote NBTD 2 (dari Cobalt):
      Teleport:FireServer("Play")
      PlaceTower:InvokeServer(slot, Vector3)
      TowerAction:InvokeServer("Upgrade"|"Sell"|"Target", nomorTower)
      SkipVote:InvokeServer("Vote", true)
      SpeedVote:InvokeServer("Propose", speed)

    Yang belum dikonfirmasi (Match/Vote/Summon): dicari otomatis berdasarkan nama
    remote. Kalau salah/tidak ketemu, isi nama remote di CONFIG.Remotes.
]]

----------------------------------------------------------------
-- CONFIG
----------------------------------------------------------------
local CONFIG = {
    RemoteFolder = "Remotes",
    Remotes = {
        Teleport = "Teleport",
        Place    = "PlaceTower",
        Action   = "TowerAction",
        Skip     = "SkipVote",
        Speed    = "SpeedVote",
        -- Isi kalau auto-detect gagal (nama remote di folder Remotes):
        Match    = "DefeatAction",  -- Play Again: DefeatAction:InvokeServer("PlayAgain")
        Vote     = nil,  -- remote vote difficulty
        Summon   = nil,  -- remote summon
        Crate    = "Crate",  -- Crate:InvokeServer("Open", namaCrate, jumlah)
    },

    -- "stable": nomor tower tetap (tower ke-2 selalu 2, walau tower 1 dijual)
    -- "shift" : nomor bergeser (jual tower 1 -> tower 2 jadi 1)
    -- Tes: place 3 tower, jual yang pertama, lalu jual yang ketiga.
    -- Kalau lognya "Sell, 3" = stable; kalau "Sell, 2" = shift.
    IdMode = "stable",

    TreatNilAsSuccess = false, -- true jika server tidak mengembalikan apa-apa saat sukses
    MaxTries     = 80,         -- batas percobaan upgrade/sell (place tanpa batas, menunggu cash)
    DebugResults = 6,          -- tampilkan hasil mentah N panggilan pertama per jenis
    Diagnosis    = false,      -- true = pantau remote/event/AFK (berat, bikin lag di lobby)
    LobbyDelay   = 45,         -- detik: layar akhir match tetap dipantau setelah remote PlaceTower hilang

    SummonAmount = 10,
    SummonDelay  = 1.5,
    SkipInterval = 3,
    MatchArg     = "PlayAgain",
    AbilityInterval  = 0.3,  -- seberapa sering Auto Ability memeriksa tower (detik)
    AbilityNoneRetry = 10,   -- tower yang tidak pernah berhasil (tanpa ability) dicoba lagi tiap N detik
    RetryDelay   = 0.4,
    VoteDelay    = 7,
    ActivityInterval = 25,
    GapMin       = 0.5,
    GapMax       = 1.1,
    PosJitter    = 0,          -- 0 = mati (posisi NBTD 2 kemungkinan grid, jangan digeser)
    StartRetry   = 45,         -- jeda kirim Play ulang (detik)
    StartMax     = 3,          -- maks percobaan Auto Start per sesi

    MacroDir     = "ShikiHubMacros",
    SettingsFile = "ShikiHub_Settings.json",
    LogFile      = "ShikiHub_LastLog.txt",

    CashNames  = {"cash", "money", "coins", "gold"},
    SpeedNames = {"gamespeed", "speed"},

    -- Override manual (opsional):
    -- GetCash  = function() return game.Players.LocalPlayer.leaderstats.Cash.Value end,
    -- GetWave  = function() return 1 end,
    -- IsSuccess = function(result) return result == true end,
    -- IsMatchEnded = function() return false end,
}

----------------------------------------------------------------
-- SERVICES
----------------------------------------------------------------
local Players           = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService        = game:GetService("RunService")
local UserInputService  = game:GetService("UserInputService")
local HttpService       = game:GetService("HttpService")
local CoreGui           = game:GetService("CoreGui")
local VirtualUser       = game:GetService("VirtualUser")
local LocalPlayer       = Players.LocalPlayer

local env = (getgenv and getgenv()) or _G
if env.__ShikiHubCleanup then pcall(env.__ShikiHubCleanup) end

local alive = true
local connections = {}
local function track(c) table.insert(connections, c) return c end
local startedAt = tick()

----------------------------------------------------------------
-- STATE
----------------------------------------------------------------
local state = { wave = 0, waveTime = 0, cash = nil, speed = 1, remoteSpeed = nil }
local speedMode = "auto"
local recording, playing = false, false
local matchOver, lastEnd = false, 0
local sellRunning = false
local knownIds, abilityState = {}, {}   -- id tower dari aksi pemain (untuk Auto Ability)
local inMatch, lastPresent = false, 0   -- false = lobby (pemindaian berat dijeda)
local runToken = 0
local steps = {}
local owned, placedCount = {}, 0   -- id logis tower yang sedang ada, dan jumlah place sejak awal match
local activeName, selectedName = nil, nil
local settings = {
    selected = nil, autoPlay = false, autoReplay = false, autoStart = false,
    autoSpeed = 0, autoVote = false, difficulty = "Medium",
    antiAfk = false, autoSummon = false,
    autoSkip = false, sellAll = false, sellWave = 101,
    autoAbility = false, followTime = true, skipStop = "",
    randomize = false, posJitter = 1, noSwap = "farm,market", walkToTower = false, walkNear = 12,
    autoCrate = false, crateName = "WoodenCrate", crateAmount = 3, crateDelay = 1.5,
    deleted = {},
}
local DIFFS = {"Easy", "Medium", "Hard", "Insane", "Nightmare"}

----------------------------------------------------------------
-- UI
----------------------------------------------------------------
local TweenService = game:GetService("TweenService")

local Theme = {
    Accent  = Color3.fromRGB(209, 37, 109),
    Bg      = Color3.fromRGB(11, 11, 13),
    Card    = Color3.fromRGB(19, 19, 22),
    Tile    = Color3.fromRGB(28, 28, 32),
    Input   = Color3.fromRGB(23, 23, 27),
    Sel     = Color3.fromRGB(31, 31, 36),
    Outline = Color3.fromRGB(40, 40, 47),
    Line    = Color3.fromRGB(30, 30, 35),
    Off     = Color3.fromRGB(58, 58, 68),
    Text    = Color3.fromRGB(236, 236, 241),
    Muted   = Color3.fromRGB(138, 138, 150),
    Btn     = Color3.fromRGB(36, 36, 42),
    Red     = Color3.fromRGB(176, 42, 62),
}
local COL = {
    ok   = Color3.fromRGB(120, 230, 160),
    bad  = Color3.fromRGB(255, 100, 110),
    warn = Color3.fromRGB(255, 196, 64),
    rec  = Color3.fromRGB(255, 140, 190),
    play = Color3.fromRGB(235, 235, 240),
    wave = Color3.fromRGB(165, 164, 165),
}

-- Font: Gotham (bawaan Roblox, ringan). R = regular, M = medium, B = bold
local F = {}
pcall(function()
    F.R = Font.fromEnum(Enum.Font.Gotham)
    F.M = Font.fromEnum(Enum.Font.GothamMedium)
    F.B = Font.fromEnum(Enum.Font.GothamBold)
end)

local function mk(class, props, parent)
    local o = Instance.new(class)
    for k, v in pairs(props) do o[k] = v end
    if o:IsA("GuiObject") then o.BorderSizePixel = 0 end
    if o:IsA("GuiButton") then o.AutoButtonColor = false end
    if props.FontFace == nil and F.M and (o:IsA("TextLabel") or o:IsA("TextButton") or o:IsA("TextBox")) then
        pcall(function() o.FontFace = F.M end)
    end
    if parent then o.Parent = parent end
    return o
end
local function corner(o, r) mk("UICorner", { CornerRadius = UDim.new(0, r or 6) }, o) end
local function stroke(o, color, tr)
    return mk("UIStroke", {
        ApplyStrokeMode = Enum.ApplyStrokeMode.Border, Color = color or Theme.Outline,
        Transparency = tr or 0.35, Thickness = 1,
    }, o)
end

local info, console, recBtn, playBtn, nameBox, saveBtn, loadBtn, delBtn, listFrame
local say, saveSettings   -- dideklarasikan lebih dulu, diisi di bawah
local STAT = { place = 0, upgrade = 0, sell = 0, ability = 0, crate = 0 }   -- statistik sesi (tab Info)
info = mk("TextLabel", {})   -- label cadangan (tidak ditampilkan); status ada di tab Info

local gui = mk("ScreenGui", { Name = "ShikiHubUI", ResetOnSpawn = false, DisplayOrder = 999 })
pcall(function() gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling end)
do
    local done = false
    if gethui then
        local ok, h = pcall(gethui)
        if ok and h then gui.Parent = h done = true end
    end
    if not done then
        pcall(function() gui.Parent = CoreGui end)
        if not gui.Parent then gui.Parent = LocalPlayer:WaitForChild("PlayerGui") end
    end
end

local UI = { pages = {}, setters = {}, refresh = {}, live = {}, W = 520, H = 352 }

function UI.drag(handle, target, onTap)
    local dragging, startIn, startPos, moved = false, nil, nil, false
    track(handle.InputBegan:Connect(function(i)
        if i.UserInputType == Enum.UserInputType.Touch or i.UserInputType == Enum.UserInputType.MouseButton1 then
            dragging, moved, startIn, startPos = true, false, i.Position, target.Position
            i.Changed:Connect(function()
                if i.UserInputState == Enum.UserInputState.End then
                    dragging = false
                    if not moved and onTap then onTap() end
                end
            end)
        end
    end))
    track(UserInputService.InputChanged:Connect(function(i)
        if dragging and (i.UserInputType == Enum.UserInputType.Touch or i.UserInputType == Enum.UserInputType.MouseMovement) then
            local d = i.Position - startIn
            if d.Magnitude > 6 then moved = true end
            if moved then
                target.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + d.X,
                                            startPos.Y.Scale, startPos.Y.Offset + d.Y)
            end
        end
    end))
end

-- ---------- aset logo (PNG di-embed sebagai base64, ditulis ke file lalu dimuat lewat getcustomasset) ----------
UI.LOCKUP = [==[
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
]==]

function UI.b64(data)
    local alpha = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
    local map = {}
    for i = 1, 64 do map[string.byte(alpha, i)] = i - 1 end
    local out, bits, count = {}, 0, 0
    for i = 1, #data do
        local v = map[string.byte(data, i)]
        if v then
            bits = bits * 64 + v
            count = count + 6
            if count >= 8 then
                count = count - 8
                out[#out + 1] = string.char(math.floor(bits / 2 ^ count) % 256)
                bits = bits % 2 ^ count
            end
        end
    end
    return table.concat(out)
end

-- mengembalikan asset id (rbxasset://...) atau nil jika executor tidak mendukung
function UI.loadAsset(name, b64)
    local gca = getcustomasset or getsynasset
    if not (writefile and gca) then return nil end
    local ok, res = pcall(function()
        local path = "ShikiHub_" .. name .. "_v2.png"
        if not (isfile and isfile(path)) then writefile(path, UI.b64(b64)) end
        return gca(path)
    end)
    if ok and type(res) == "string" and res ~= "" then return res end
    return nil
end

-- ---------- kerangka window ----------
do
    local W, H = UI.W, UI.H
    local main = mk("Frame", {
        Name = "Main", AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5),
        Size = UDim2.fromOffset(W, H), BackgroundColor3 = Theme.Bg, BackgroundTransparency = 0.02,
    }, gui)
    corner(main, 10)
    stroke(main, Theme.Outline, 0.1)
    local cam = workspace.CurrentCamera
    local vp = cam and cam.ViewportSize or Vector2.new(800, 400)
    mk("UIScale", { Scale = math.max(0.5, math.min(1, (vp.X - 16) / W, (vp.Y - 16) / H)) }, main)
    UI.main = main

    -- header: logo | nama | game | versi ......... status  -  x
    local header = mk("Frame", { Size = UDim2.new(1, 0, 0, 48), BackgroundTransparency = 1, Active = true }, main)
    UI.lockup = UI.loadAsset("lockup", UI.LOCKUP)
    if UI.lockup then
        mk("ImageLabel", {
            Position = UDim2.fromOffset(10, 4), Size = UDim2.fromOffset(51, 40), BackgroundTransparency = 1,
            Image = UI.lockup, ScaleType = Enum.ScaleType.Fit,
        }, header)
    else
        local logo = mk("TextLabel", {
            Position = UDim2.fromOffset(12, 12), Size = UDim2.fromOffset(24, 24), BackgroundColor3 = Theme.Accent,
            Text = "S", TextColor3 = Color3.new(1, 1, 1), TextSize = 14, FontFace = F.B,
        }, header)
        corner(logo, 7)
    end
    mk("TextLabel", {
        Position = UDim2.fromOffset(66, 0), Size = UDim2.fromOffset(70, 48), BackgroundTransparency = 1,
        Text = "ShikiHub", TextColor3 = Theme.Text, TextSize = 14, FontFace = F.B,
        TextXAlignment = Enum.TextXAlignment.Left,
    }, header)
    mk("Frame", { Position = UDim2.fromOffset(140, 16), Size = UDim2.fromOffset(1, 16), BackgroundColor3 = Theme.Outline }, header)
    mk("TextLabel", {
        Position = UDim2.fromOffset(150, 0), Size = UDim2.fromOffset(130, 48), BackgroundTransparency = 1,
        Text = "Noob Tower Defense 2", TextColor3 = Theme.Muted, TextSize = 11,
        TextXAlignment = Enum.TextXAlignment.Left, TextTruncate = Enum.TextTruncate.AtEnd,
    }, header)
    local ver = mk("TextLabel", {
        Position = UDim2.fromOffset(284, 15), Size = UDim2.fromOffset(38, 18), BackgroundTransparency = 1,
        Text = "v1.0", TextColor3 = Theme.Muted, TextSize = 10,
    }, header)
    corner(ver, 6)
    stroke(ver, Theme.Outline, 0.2)
    UI.pill = mk("TextLabel", {
        AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -74, 0.5, 0), Size = UDim2.fromOffset(92, 24),
        BackgroundColor3 = Theme.Tile, Text = "🟡  Lobby", TextColor3 = Theme.Text, TextSize = 11,
    }, header)
    corner(UI.pill, 8)
    local minB = mk("TextButton", {
        AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -38, 0.5, 0), Size = UDim2.fromOffset(26, 26),
        BackgroundTransparency = 1, Text = "—", TextColor3 = Theme.Muted, TextSize = 13,
    }, header)
    local closeB = mk("TextButton", {
        AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -10, 0.5, 0), Size = UDim2.fromOffset(26, 26),
        BackgroundTransparency = 1, Text = "✕", TextColor3 = Theme.Muted, TextSize = 13,
    }, header)
    mk("Frame", { Position = UDim2.fromOffset(0, 48), Size = UDim2.new(1, 0, 0, 1), BackgroundColor3 = Theme.Line }, main)
    UI.drag(header, main)

    local mini = mk("TextButton", {
        Position = UDim2.fromOffset(12, 70), Size = UDim2.fromOffset(52, 52), BackgroundColor3 = Theme.Bg,
        Text = UI.lockup and "" or "S", TextColor3 = Color3.new(1, 1, 1), TextSize = 18, FontFace = F.B, Visible = false,
    }, gui)
    corner(mini, 12)
    stroke(mini, Theme.Accent, 0.3)
    if UI.lockup then
        mk("ImageLabel", {
            AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.fromOffset(44, 44),
            BackgroundTransparency = 1, Image = UI.lockup, ScaleType = Enum.ScaleType.Fit,
        }, mini)
    end
    local function showWin() main.Visible, mini.Visible = true, false end
    UI.drag(mini, mini, showWin)
    minB.MouseButton1Click:Connect(function() main.Visible, mini.Visible = false, true end)
    local armed = 0
    closeB.MouseButton1Click:Connect(function()
        if tick() - armed > 3 then
            armed = tick()
            closeB.Text = "?"
            closeB.TextColor3 = COL.bad
            task.delay(3, function() closeB.Text = "✕" closeB.TextColor3 = Theme.Muted end)
            return
        end
        if env.__ShikiHubCleanup then env.__ShikiHubCleanup() end
    end)

    -- sidebar: cari, menu, kartu pengguna
    local side = mk("Frame", { Position = UDim2.fromOffset(8, 56), Size = UDim2.fromOffset(124, 288), BackgroundTransparency = 1 }, main)
    UI.search = mk("TextBox", {
        Size = UDim2.new(1, 0, 0, 28), BackgroundColor3 = Theme.Input, Text = "", PlaceholderText = "🔍  Cari",
        PlaceholderColor3 = Theme.Muted, TextColor3 = Theme.Text, TextSize = 12, ClearTextOnFocus = false,
        TextXAlignment = Enum.TextXAlignment.Left,
    }, side)
    corner(UI.search, 8)
    stroke(UI.search)
    mk("UIPadding", { PaddingLeft = UDim.new(0, 10) }, UI.search)
    UI.menu = mk("Frame", { Position = UDim2.fromOffset(0, 34), Size = UDim2.new(1, 0, 0, 206), BackgroundTransparency = 1 }, side)
    mk("UIListLayout", { Padding = UDim.new(0, 3), SortOrder = Enum.SortOrder.LayoutOrder }, UI.menu)

    local card = mk("Frame", {
        Position = UDim2.new(0, 0, 1, -46), Size = UDim2.new(1, 0, 0, 46), BackgroundColor3 = Theme.Input,
    }, side)
    corner(card, 10)
    stroke(card)
    local av = mk("ImageLabel", {
        Position = UDim2.fromOffset(8, 8), Size = UDim2.fromOffset(30, 30), BackgroundColor3 = Theme.Tile,
        Image = "rbxthumb://type=AvatarHeadShot&id=" .. tostring(LocalPlayer.UserId) .. "&w=60&h=60",
    }, card)
    corner(av, 15)
    local dot = mk("Frame", {
        Position = UDim2.fromOffset(29, 29), Size = UDim2.fromOffset(10, 10), BackgroundColor3 = COL.ok,
    }, card)
    corner(dot, 5)
    stroke(dot, Theme.Input, 0)
    local nm = LocalPlayer.Name
    local masked = (#nm > 3) and (nm:sub(1, 3) .. string.rep("·", math.min(6, #nm - 3))) or nm
    mk("TextLabel", {
        Position = UDim2.fromOffset(46, 7), Size = UDim2.new(1, -50, 0, 16), BackgroundTransparency = 1,
        Text = masked, TextColor3 = Theme.Text, TextSize = 11, FontFace = F.B,
        TextXAlignment = Enum.TextXAlignment.Left, TextTruncate = Enum.TextTruncate.AtEnd,
    }, card)
    mk("TextLabel", {
        Position = UDim2.fromOffset(46, 23), Size = UDim2.new(1, -50, 0, 14), BackgroundTransparency = 1,
        Text = "ShikiHub · Delta", TextColor3 = Theme.Muted, TextSize = 9,
        TextXAlignment = Enum.TextXAlignment.Left,
    }, card)

    UI.content = mk("Frame", {
        Position = UDim2.fromOffset(140, 56), Size = UDim2.fromOffset(W - 148, 288),
        BackgroundTransparency = 1, ClipsDescendants = true,
    }, main)

    UI.live[#UI.live + 1] = function()
        UI.pill.Text = inMatch and "🟢  Match" or "🟡  Lobby"
        dot.BackgroundColor3 = inMatch and COL.ok or COL.warn
    end
end

-- ---------- pencarian & navigasi ----------
function UI.applySearch()
    local q = string.lower(UI.search.Text or "")
    local P = UI.pages[UI.current]
    if not P then return end
    for _, r in ipairs(P.rows) do
        r.frame.Visible = (q == "" or string.find(r.key, q, 1, true) ~= nil)
    end
end

function UI.select(name)
    UI.current = name
    for n, P in pairs(UI.pages) do
        local on = (n == name)
        P.frame.Visible = on
        P.bar.Visible = on
        P.item.BackgroundTransparency = on and 0 or 1
        P.label.TextColor3 = on and Theme.Text or Theme.Muted
    end
    UI.applySearch()
end
UI.search:GetPropertyChangedSignal("Text"):Connect(UI.applySearch)

function UI.page(name, icon, label, order)
    local P = { rows = {}, n = 0 }
    P.frame = mk("ScrollingFrame", {
        Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, ScrollBarThickness = 2,
        ScrollBarImageColor3 = Theme.Accent, CanvasSize = UDim2.new(),
        AutomaticCanvasSize = Enum.AutomaticSize.Y, Visible = false,
    }, UI.content)
    mk("UIListLayout", { Padding = UDim.new(0, 8), SortOrder = Enum.SortOrder.LayoutOrder }, P.frame)
    mk("UIPadding", { PaddingRight = UDim.new(0, 6), PaddingBottom = UDim.new(0, 8) }, P.frame)
    P.item = mk("TextButton", {
        LayoutOrder = order or 99, Size = UDim2.new(1, 0, 0, 31), BackgroundColor3 = Theme.Sel,
        BackgroundTransparency = 1, Text = "",
    }, UI.menu)
    corner(P.item, 8)
    mk("TextLabel", {
        Position = UDim2.fromOffset(10, 0), Size = UDim2.fromOffset(22, 31), BackgroundTransparency = 1,
        Text = icon, TextSize = 15,
    }, P.item)
    P.label = mk("TextLabel", {
        Position = UDim2.fromOffset(36, 0), Size = UDim2.new(1, -40, 1, 0), BackgroundTransparency = 1,
        Text = label, TextColor3 = Theme.Muted, TextSize = 12, TextXAlignment = Enum.TextXAlignment.Left,
    }, P.item)
    P.bar = mk("Frame", {
        Size = UDim2.fromOffset(3, 16), Position = UDim2.new(0, -7, 0.5, -8),
        BackgroundColor3 = Theme.Accent, Visible = false,
    }, P.item)
    corner(P.bar, 2)
    P.item.MouseButton1Click:Connect(function() UI.select(name) end)
    UI.pages[name] = P
    return P
end

-- ---------- komponen ----------
function UI.title(P, text)
    P.n = P.n + 1
    mk("TextLabel", {
        LayoutOrder = P.n, Size = UDim2.new(1, 0, 0, 22), BackgroundTransparency = 1, Text = text,
        TextColor3 = Theme.Text, TextSize = 16, FontFace = F.R, TextXAlignment = Enum.TextXAlignment.Left,
    }, P.frame)
end

-- section yang bisa dilipat (ikon, judul, garis) berisi kartu gelap
function UI.section(P, icon, title, open)
    P.n = P.n + 1
    local wrap = mk("Frame", {
        LayoutOrder = P.n, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y,
        BackgroundTransparency = 1,
    }, P.frame)
    mk("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }, wrap)
    local head = mk("TextButton", { LayoutOrder = 1, Size = UDim2.new(1, 0, 0, 22), BackgroundTransparency = 1, Text = "" }, wrap)
    mk("UIListLayout", {
        FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 6),
        VerticalAlignment = Enum.VerticalAlignment.Center, SortOrder = Enum.SortOrder.LayoutOrder,
    }, head)
    local chev = mk("TextLabel", {
        LayoutOrder = 1, Size = UDim2.fromOffset(12, 22), BackgroundTransparency = 1,
        Text = open and "▾" or "▸", TextColor3 = Theme.Muted, TextSize = 11,
    }, head)
    mk("TextLabel", { LayoutOrder = 2, Size = UDim2.fromOffset(18, 22), BackgroundTransparency = 1, Text = icon, TextSize = 14 }, head)
    mk("TextLabel", {
        LayoutOrder = 3, Size = UDim2.new(0, 0, 0, 22), AutomaticSize = Enum.AutomaticSize.X, BackgroundTransparency = 1,
        Text = title, TextColor3 = Theme.Text, TextSize = 12, FontFace = F.B,
    }, head)
    local line = mk("Frame", { LayoutOrder = 4, Size = UDim2.new(0, 40, 0, 1), BackgroundColor3 = Theme.Line }, head)
    pcall(function() mk("UIFlexItem", { FlexMode = Enum.UIFlexMode.Fill }, line) end)
    local card = mk("Frame", {
        LayoutOrder = 2, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y,
        BackgroundColor3 = Theme.Card, Visible = open and true or false,
    }, wrap)
    corner(card, 10)
    mk("UIPadding", {
        PaddingLeft = UDim.new(0, 8), PaddingRight = UDim.new(0, 8),
        PaddingTop = UDim.new(0, 8), PaddingBottom = UDim.new(0, 8),
    }, card)
    mk("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }, card)
    head.MouseButton1Click:Connect(function()
        card.Visible = not card.Visible
        chev.Text = card.Visible and "▾" or "▸"
    end)
    return { frame = card, rows = P.rows, n = 0 }
end

function UI.sub(S, text)
    S.n = S.n + 1
    mk("TextLabel", {
        LayoutOrder = S.n, Size = UDim2.new(1, 0, 0, 18), BackgroundTransparency = 1, Text = text,
        TextColor3 = Theme.Text, TextSize = 12, FontFace = F.B, TextXAlignment = Enum.TextXAlignment.Left,
    }, S.frame)
end

function UI.row(S, title, desc, rightW)
    S.n = S.n + 1
    local row = mk("Frame", {
        LayoutOrder = S.n, Size = UDim2.new(1, 0, 0, desc and 44 or 34), BackgroundColor3 = Theme.Tile,
    }, S.frame)
    corner(row, 8)
    local tw = -(rightW or 56) - 18
    mk("TextLabel", {
        Position = UDim2.fromOffset(10, desc and 5 or 0), Size = UDim2.new(1, tw, 0, desc and 18 or 34),
        BackgroundTransparency = 1, Text = title, TextColor3 = Theme.Text, TextSize = 12,
        TextXAlignment = Enum.TextXAlignment.Left, TextTruncate = Enum.TextTruncate.AtEnd,
    }, row)
    if desc then
        mk("TextLabel", {
            Position = UDim2.fromOffset(10, 23), Size = UDim2.new(1, tw, 0, 15), BackgroundTransparency = 1,
            Text = desc, TextColor3 = Theme.Muted, TextSize = 10, FontFace = F.R,
            TextXAlignment = Enum.TextXAlignment.Left, TextTruncate = Enum.TextTruncate.AtEnd,
        }, row)
    end
    S.rows[#S.rows + 1] = { frame = row, key = string.lower(title .. " " .. (desc or "")) }
    return row
end

function UI.buttons(S, defs)
    S.n = S.n + 1
    local holder = mk("Frame", { LayoutOrder = S.n, Size = UDim2.new(1, 0, 0, 32), BackgroundTransparency = 1 }, S.frame)
    mk("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 6) }, holder)
    local n, out, key = #defs, {}, ""
    for i, d in ipairs(defs) do
        local b = mk("TextButton", {
            Size = UDim2.new(1 / n, -math.floor(6 * (n - 1) / n), 1, 0), BackgroundColor3 = d.color or Theme.Btn,
            Text = d.text, TextColor3 = Theme.Text, TextSize = 12,
        }, holder)
        corner(b, 8)
        if d.cb then b.MouseButton1Click:Connect(d.cb) end
        out[i] = b
        key = key .. " " .. string.lower(d.text)
    end
    S.rows[#S.rows + 1] = { frame = holder, key = key }
    return out
end

function UI.toggle(S, title, desc, key, cb)
    local row = UI.row(S, title, desc, 44)
    local pill = mk("Frame", {
        AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -10, 0.5, 0),
        Size = UDim2.fromOffset(38, 20), BackgroundColor3 = Theme.Off,
    }, row)
    corner(pill, 10)
    local knob = mk("Frame", { Position = UDim2.fromOffset(3, 3), Size = UDim2.fromOffset(14, 14), BackgroundColor3 = Color3.new(1, 1, 1) }, pill)
    corner(knob, 7)
    local function set(v, silent)
        local goal = v and UDim2.fromOffset(21, 3) or UDim2.fromOffset(3, 3)
        pill.BackgroundColor3 = v and Theme.Accent or Theme.Off
        if silent then
            knob.Position = goal
        else
            pcall(function() TweenService:Create(knob, TweenInfo.new(0.12), { Position = goal }):Play() end)
            settings[key] = v
            saveSettings()
            say(title .. ": " .. (v and "ON" or "OFF"), COL.warn)
            if cb then cb(v) end
        end
    end
    local click = mk("TextButton", { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Text = "" }, row)
    click.MouseButton1Click:Connect(function()
        local cur = settings[key]
        if key == "followTime" then cur = cur ~= false else cur = cur == true end
        set(not cur)
    end)
    UI.setters[key] = set
    UI.refresh[#UI.refresh + 1] = function()
        local v = settings[key]
        if key == "followTime" then v = v ~= false else v = v == true end
        set(v, true)
    end
    return set
end

function UI.input(S, title, desc, key, kind, lo, hi, ph)
    local w = (kind == "text") and 112 or 64
    local row = UI.row(S, title, desc, w)
    local box = mk("TextBox", {
        AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -10, 0.5, 0), Size = UDim2.fromOffset(w, 24),
        BackgroundColor3 = Theme.Input, Text = tostring(settings[key] or ""), PlaceholderText = ph or "",
        PlaceholderColor3 = Theme.Muted, TextColor3 = Theme.Text, TextSize = 11, ClearTextOnFocus = false,
    }, row)
    corner(box, 7)
    stroke(box, Theme.Accent, 0.55)
    box.FocusLost:Connect(function()
        local v
        if kind == "text" then
            v = box.Text
        else
            v = tonumber((box.Text:gsub(",", ".")))
            if v == nil then box.Text = tostring(settings[key] or "") return end
            v = math.clamp(v, lo, hi)
            if kind == "int" then v = math.floor(v) end
        end
        settings[key] = v
        saveSettings()
        box.Text = tostring(v)
        say(title .. ": " .. tostring(v), COL.wave)
    end)
    UI.refresh[#UI.refresh + 1] = function() box.Text = tostring(settings[key] or "") end
    return box
end

function UI.cycle(S, title, desc, opts, get, set, fmt)
    local row = UI.row(S, title, desc, 70)
    local val = mk("TextLabel", {
        AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -10, 0.5, 0), Size = UDim2.fromOffset(64, 22),
        BackgroundColor3 = Theme.Input, TextColor3 = Theme.Accent, TextSize = 11, Text = "",
    }, row)
    corner(val, 7)
    stroke(val, Theme.Accent, 0.6)
    local function show()
        local v = get()
        val.Text = fmt and fmt(v) or tostring(v)
    end
    local click = mk("TextButton", { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Text = "" }, row)
    click.MouseButton1Click:Connect(function()
        local idx = 1
        for i, o in ipairs(opts) do if o == get() then idx = i end end
        set(opts[(idx % #opts) + 1])
        show()
    end)
    UI.refresh[#UI.refresh + 1] = show
    show()
end

-- kotak statistik 2 kolom: ikon emoji + label kecil + nilai tebal (nilai diperbarui otomatis)
function UI.stats(S, defs)
    S.n = S.n + 1
    local grid = mk("Frame", {
        LayoutOrder = S.n, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1,
    }, S.frame)
    mk("UIGridLayout", {
        CellSize = UDim2.new(0.5, -4, 0, 42), CellPadding = UDim2.fromOffset(8, 6), SortOrder = Enum.SortOrder.LayoutOrder,
    }, grid)
    for i, d in ipairs(defs) do
        local t = mk("Frame", { LayoutOrder = i, BackgroundColor3 = Theme.Tile }, grid)
        corner(t, 8)
        mk("TextLabel", { Position = UDim2.fromOffset(8, 0), Size = UDim2.fromOffset(26, 42), BackgroundTransparency = 1, Text = d.icon, TextSize = 18 }, t)
        mk("TextLabel", {
            Position = UDim2.fromOffset(38, 6), Size = UDim2.new(1, -44, 0, 12), BackgroundTransparency = 1,
            Text = d.label, TextColor3 = Theme.Muted, TextSize = 9, FontFace = F.R, TextXAlignment = Enum.TextXAlignment.Left,
        }, t)
        local v = mk("TextLabel", {
            Position = UDim2.fromOffset(38, 19), Size = UDim2.new(1, -44, 0, 18), BackgroundTransparency = 1,
            Text = "-", TextColor3 = Theme.Text, TextSize = 13, FontFace = F.B, TextXAlignment = Enum.TextXAlignment.Left,
            TextTruncate = Enum.TextTruncate.AtEnd,
        }, t)
        UI.live[#UI.live + 1] = function() v.Text = tostring(d.get()) end
    end
end

function UI.about(S)
    S.n = S.n + 1
    local box = mk("Frame", { LayoutOrder = S.n, Size = UDim2.new(1, 0, 0, 160), BackgroundColor3 = Theme.Card }, S.frame)
    corner(box, 10)
    stroke(box, Theme.Outline, 0.5)
    if UI.lockup then
        mk("ImageLabel", {
            AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0, 8), Size = UDim2.fromOffset(160, 125),
            BackgroundTransparency = 1, Image = UI.lockup, ScaleType = Enum.ScaleType.Fit,
        }, box)
    else
        mk("TextLabel", {
            Position = UDim2.fromOffset(0, 30), Size = UDim2.new(1, 0, 0, 60), BackgroundTransparency = 1,
            Text = "SHIKI TEAM\nRoad To Famous", TextColor3 = Theme.Text, TextSize = 16, FontFace = F.B,
        }, box)
    end
    mk("TextLabel", {
        AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, 0, 1, -6), Size = UDim2.new(1, -16, 0, 14),
        BackgroundTransparency = 1, Text = "ShikiHub v1.0 · Noob Tower Defense 2", TextColor3 = Theme.Muted,
        TextSize = 10, FontFace = F.R,
    }, box)
end

function UI.recent(S, count)
    S.n = S.n + 1
    local box = mk("Frame", { LayoutOrder = S.n, Size = UDim2.new(1, 0, 0, count * 16 + 10), BackgroundColor3 = Theme.Tile }, S.frame)
    corner(box, 8)
    UI.recentLabels = {}
    for i = 1, count do
        UI.recentLabels[i] = mk("TextLabel", {
            Position = UDim2.fromOffset(10, 5 + (i - 1) * 16), Size = UDim2.new(1, -20, 0, 16), BackgroundTransparency = 1,
            Text = "", TextColor3 = Theme.Muted, TextSize = 10, FontFace = F.R,
            TextXAlignment = Enum.TextXAlignment.Left, TextTruncate = Enum.TextTruncate.AtEnd,
        }, box)
    end
end

function UI.pushRecent(text, color)
    local L = UI.recentLabels
    if not L then return end
    for i = 1, #L - 1 do
        L[i].Text = L[i + 1].Text
        L[i].TextColor3 = L[i + 1].TextColor3
    end
    L[#L].Text = text
    L[#L].TextColor3 = color or Theme.Text
end

function UI.refreshAll()
    for _, f in ipairs(UI.refresh) do pcall(f) end
end

-- ---------- log ----------
local lineOrder = 0
local function renderLine(text, color)
    UI.pushRecent(text, color)
    if not console then return end
    lineOrder = lineOrder + 1
    mk("TextLabel", {
        LayoutOrder = lineOrder, Size = UDim2.new(1, -10, 0, 0), AutomaticSize = Enum.AutomaticSize.Y,
        BackgroundTransparency = 1, TextWrapped = true, TextXAlignment = Enum.TextXAlignment.Left,
        TextYAlignment = Enum.TextYAlignment.Top, TextSize = 11, FontFace = F.R,
        TextColor3 = color or Theme.Text, Text = text,
    }, console)
    local labels = {}
    for _, k in ipairs(console:GetChildren()) do
        if k:IsA("TextLabel") then table.insert(labels, k) end
    end
    if #labels > 60 then labels[1]:Destroy() end
    task.defer(function() pcall(function() console.CanvasPosition = Vector2.new(0, 1e6) end) end)
end

-- Callback hook berjalan di thread game yang tidak boleh membuat Instance (UI).
-- Jadi log hanya masuk antrean; label UI dibuat oleh thread skrip sendiri.
local lineQueue = {}
local function addLine(text, color)
    lineQueue[#lineQueue + 1] = { text, color }
end
task.spawn(function()
    while alive do
        local n = 0
        while #lineQueue > 0 and n < 20 do
            local item = table.remove(lineQueue, 1)
            pcall(renderLine, item[1], item[2])
            n = n + 1
        end
        task.wait(0.1)
    end
end)

local function fmtCash(c) return c and tostring(math.floor(c)) or "?" end

local logBuf, logDirty = {}, false
local function flushLog()
    if writefile then
        pcall(function() writefile(CONFIG.LogFile, table.concat(logBuf, "\n")) end)
    end
    logDirty = false
end
local function log(msg, color, ui)
    local line = string.format("[W%s %.1fs $%s] %s",
        tostring(state.wave), state.waveTime, fmtCash(state.cash), tostring(msg))
    print("[ShikiHub] " .. line)
    if ui then addLine(tostring(msg), color) end
    table.insert(logBuf, os.date("%H:%M:%S") .. " " .. line)
    if #logBuf > 120 then table.remove(logBuf, 1) end
    logDirty = true
end
-- Baris simpel di layar + hitung statistik sesi
function say(text, color)
    log(text, color, true)
    local t = tostring(text)
    if string.find(t, "^Place ") then STAT.place = STAT.place + 1
    elseif string.find(t, "^Upgrade #") then STAT.upgrade = STAT.upgrade + 1
    elseif string.find(t, "^Sell #") then STAT.sell = STAT.sell + 1
    elseif string.find(t, "^Ability #") then STAT.ability = STAT.ability + 1 end
end

local prevLog
if isfile and readfile then
    pcall(function()
        if isfile(CONFIG.LogFile) then prevLog = readfile(CONFIG.LogFile) end
    end)
end

-- ---------- halaman Macro ----------
do
    local P = UI.page("macro", "🎮", "Macro", 2)
    UI.title(P, "Macro")
    local S = UI.section(P, "🎬", "Rekaman", true)
    local b = UI.buttons(S, {
        { text = "● Record", color = Theme.Red },
        { text = "▶ Play", color = Theme.Accent },
    })
    recBtn, playBtn = b[1], b[2]
    S.n = S.n + 1
    nameBox = mk("TextBox", {
        LayoutOrder = S.n, Size = UDim2.new(1, 0, 0, 30), BackgroundColor3 = Theme.Input, Text = "",
        PlaceholderText = "nama makro", PlaceholderColor3 = Theme.Muted, TextColor3 = Theme.Text,
        TextSize = 12, ClearTextOnFocus = false,
    }, S.frame)
    corner(nameBox, 8)
    stroke(nameBox)
    local b2 = UI.buttons(S, {
        { text = "💾 Save" }, { text = "📂 Load" }, { text = "🗑 Hapus", color = Theme.Red },
    })
    saveBtn, loadBtn, delBtn = b2[1], b2[2], b2[3]
    S.n = S.n + 1
    listFrame = mk("ScrollingFrame", {
        LayoutOrder = S.n, Size = UDim2.new(1, 0, 0, 64), BackgroundColor3 = Theme.Input,
        ScrollBarThickness = 2, ScrollBarImageColor3 = Theme.Accent, CanvasSize = UDim2.new(),
        AutomaticCanvasSize = Enum.AutomaticSize.Y,
    }, S.frame)
    corner(listFrame, 8)
    stroke(listFrame)
    mk("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 2) }, listFrame)
    mk("UIPadding", { PaddingLeft = UDim.new(0, 4), PaddingRight = UDim.new(0, 4), PaddingTop = UDim.new(0, 3) }, listFrame)

    local S2 = UI.section(P, "⚙️", "Pengaturan", true)
    UI.toggle(S2, "Auto Play makro", "Mulai otomatis saat match dimulai", "autoPlay")
    UI.toggle(S2, "Ikuti waktu record", "OFF = hanya menunggu wave dan cash", "followTime")
    UI.toggle(S2, "Jalan ke tower", "Mendekati tower sebelum place/upgrade/sell", "walkToTower")
    UI.input(S2, "Jarak berhenti", "stud dari tower (3 - 100)", "walkNear", "num", 3, 100, "12")
end

local function refreshButtons()
    recBtn.Text  = recording and "■ Stop Rec" or "● Record"
    playBtn.Text = playing and "■ Stop" or "▶ Play"
end

----------------------------------------------------------------
-- FILE: SETTINGS & MAKRO
----------------------------------------------------------------
if not (writefile and readfile and isfile and makefolder and isfolder and listfiles and delfile) then
    task.defer(function() log("Executor kurang support file (save/load mungkin gagal).", COL.bad) end)
end

local function sanitize(n)
    n = tostring(n or ""):gsub("[^%w_%-]", "_")
    return n:sub(1, 24)
end
local function ensureDir()
    if isfolder and makefolder and not isfolder(CONFIG.MacroDir) then pcall(makefolder, CONFIG.MacroDir) end
end
local function macroPath(n) return CONFIG.MacroDir .. "/" .. n .. ".json" end

function saveSettings()
    if writefile then
        pcall(function() writefile(CONFIG.SettingsFile, HttpService:JSONEncode(settings)) end)
    end
end
local function loadSettings()
    if isfile and readfile and isfile(CONFIG.SettingsFile) then
        local ok, d = pcall(function() return HttpService:JSONDecode(readfile(CONFIG.SettingsFile)) end)
        if ok and type(d) == "table" then
            for k, v in pairs(d) do settings[k] = v end
        end
    end
    if type(settings.deleted) ~= "table" then settings.deleted = {} end
end

local function writeMacro(name)
    if not (writefile and makefolder) then return false end
    ensureDir()
    local ok = pcall(function()
        writefile(macroPath(name), HttpService:JSONEncode({ version = 3, game = "NBTD2", steps = steps }))
    end)
    if ok and settings.deleted[name] then
        settings.deleted[name] = nil
        saveSettings()
    end
    return ok
end
local function readMacro(name)
    if settings.deleted[name] then return nil end
    if not (readfile and isfile) then return nil end
    local p = macroPath(name)
    if not isfile(p) then return nil end
    local ok, d = pcall(function() return HttpService:JSONDecode(readfile(p)) end)
    if not ok or type(d) ~= "table" then return nil end
    return d.steps or d
end
local function listMacros()
    local out = {}
    if listfiles and isfolder and isfolder(CONFIG.MacroDir) then
        local ok, files = pcall(listfiles, CONFIG.MacroDir)
        if ok and type(files) == "table" then
            for _, f in ipairs(files) do
                local n = tostring(f):match("([^/\\]+)%.json$")
                if n and not settings.deleted[n] then table.insert(out, n) end
            end
        end
    end
    table.sort(out)
    return out
end

local function refreshList()
    for _, c in ipairs(listFrame:GetChildren()) do
        if c:IsA("TextButton") then c:Destroy() end
    end
    for i, n in ipairs(listMacros()) do
        local b = mk("TextButton", {
            LayoutOrder = i, Size = UDim2.new(1, 0, 0, 22),
            BackgroundColor3 = (n == selectedName) and Theme.Accent or Theme.Row,
            Text = ((n == activeName) and "✔ " or "") .. n, TextColor3 = Theme.Text, TextSize = 12,
            TextXAlignment = Enum.TextXAlignment.Left,
        }, listFrame)
        corner(b, 4)
        mk("UIPadding", { PaddingLeft = UDim.new(0, 8) }, b)
        b.MouseButton1Click:Connect(function()
            selectedName = n
            nameBox.Text = n
            refreshList()
        end)
    end
end

----------------------------------------------------------------
-- HELPER GUI / TEKS
----------------------------------------------------------------
local function parseNum(s)
    if type(s) == "number" then return s end
    s = tostring(s):gsub(",", "")
    local n = s:match("%-?%d+%.?%d*")
    return n and tonumber(n) or nil
end
local function hasName(name, pats, exact)
    local n = string.lower(name)
    for _, p in ipairs(pats) do
        if exact then
            if n == p then return true end
        elseif string.find(n, p, 1, true) then
            return true
        end
    end
    return false
end
local function readAny(v)
    if typeof(v) == "Instance" then
        local ok, val = pcall(function() return v.Value end)
        if not ok then return nil end
        v = val
    end
    if type(v) == "number" then return v end
    if type(v) == "string" then return parseNum(v) end
    return nil
end

local function isVisible(d)
    local cur = d
    while cur and cur ~= game do
        if cur:IsA("GuiObject") and not cur.Visible then return false end
        if cur:IsA("ScreenGui") and not cur.Enabled then return false end
        cur = cur.Parent
    end
    return true
end

local function stripTags(s) return (tostring(s):gsub("<[^>]+>", "")) end

local function inBlockedUI(d)
    local cur = d
    while cur and cur ~= game do
        local n = string.lower(cur.Name)
        if string.find(n, "difficulty", 1, true) or string.find(n, "vote", 1, true) then
            return true
        end
        cur = cur.Parent
    end
    return false
end

local function waveFromText(text, strict)
    local s = string.lower(stripTags(text))
    local n = s:match("wave%s*(%d+)%s*/%s*%d+")
    if n then return tonumber(n) end
    if not strict then
        n = s:match("^%s*wave%s*:?%s*(%d+)%s*$")
        if n then return tonumber(n) end
    end
    return nil
end

-- Counter wave di HUD: teks "5/15" dengan konteks "wave" (nama induk atau label saudara)
local function waveCounterNum(d)
    local txt = string.lower(stripTags(d.Text))
    local n = txt:match("^%s*(%d+)%s*/%s*%d+%s*$")
    if not n then return nil end
    local cur = d
    for _ = 1, 3 do
        if not cur or cur == game then break end
        if string.find(string.lower(cur.Name), "wave", 1, true) then return tonumber(n) end
        local par = cur.Parent
        if par then
            for _, sib in ipairs(par:GetChildren()) do
                if sib ~= cur and sib:IsA("TextLabel")
                and string.find(string.lower(stripTags(sib.Text)), "wave", 1, true) then
                    return tonumber(n)
                end
            end
        end
        cur = cur.Parent
    end
    return nil
end

local function argsToStr(t)
    local parts = {}
    local n = t.n or #t
    for i = 1, n do parts[#parts + 1] = tostring(t[i]) end
    return table.concat(parts, ", ")
end

local function clickButton(b)
    local ok = false
    if firesignal then
        for _, sig in ipairs({"MouseButton1Click", "Activated"}) do
            if pcall(function() firesignal(b[sig]) end) then ok = true end
        end
    end
    if not ok and getconnections then
        for _, sig in ipairs({"MouseButton1Click", "Activated"}) do
            pcall(function()
                for _, c in ipairs(getconnections(b[sig])) do
                    pcall(function() c:Fire() end)
                    ok = true
                end
            end)
        end
    end
    return ok
end

----------------------------------------------------------------
-- DETEKSI CASH / WAVE / SPEED
----------------------------------------------------------------
local function makeFinder(label, pats, exactOnly)
    local fn, lastSearch = nil, 0
    local function search()
        for pass = 1, (exactOnly and 1 or 2) do
            local exact = (pass == 1)
            for _, root in ipairs({LocalPlayer, ReplicatedStorage}) do
                for _, d in ipairs(root:GetDescendants()) do
                    if d:IsA("ValueBase") and hasName(d.Name, pats, exact) and readAny(d) ~= nil then
                        log(label .. " terdeteksi: " .. d:GetFullName(), COL.warn)
                        return function() return readAny(d) end
                    end
                end
            end
            for _, root in ipairs({LocalPlayer, ReplicatedStorage, workspace}) do
                for k, v in pairs(root:GetAttributes()) do
                    if hasName(k, pats, exact) and readAny(v) ~= nil then
                        log(label .. " terdeteksi: attribute " .. k .. " di " .. root.Name, COL.warn)
                        return function() return readAny(root:GetAttribute(k)) end
                    end
                end
            end
            local pg = LocalPlayer:FindFirstChild("PlayerGui")
            if pg then
                for _, d in ipairs(pg:GetDescendants()) do
                    if (d:IsA("TextLabel") or d:IsA("TextButton"))
                    and hasName(d.Name, pats, exact)
                    and not d:IsDescendantOf(gui)
                    and not inBlockedUI(d)
                    and parseNum(d.Text) ~= nil then
                        log(label .. " terdeteksi: UI " .. d:GetFullName(), COL.warn)
                        return function() return parseNum(d.Text) end
                    end
                end
            end
        end
        return nil
    end
    return function()
        if fn then
            local ok, v = pcall(fn)
            if ok and v ~= nil then return v end
            fn = nil
        end
        if tick() - lastSearch > 3 then
            lastSearch = tick()
            local ok, f = pcall(search)
            if ok and f then
                fn = f
                local ok2, v = pcall(fn)
                if ok2 then return v end
            end
        end
        return nil
    end
end

local function makeWaveFinder()
    local fn, lastSearch = nil, 0
    local WN = {"wave", "currentwave"}
    local function search()
        local pgHud = LocalPlayer:FindFirstChild("PlayerGui")
        if pgHud then
            for _, d in ipairs(pgHud:GetDescendants()) do
                if d:IsA("TextLabel")
                and not d:IsDescendantOf(gui)
                and not inBlockedUI(d)
                and isVisible(d)
                and waveCounterNum(d) ~= nil then
                    log("Wave terdeteksi: counter HUD " .. d:GetFullName(), COL.warn)
                    return function()
                        if not d.Parent or not isVisible(d) then return nil end
                        local n = string.lower(stripTags(d.Text)):match("^%s*(%d+)%s*/%s*%d+%s*$")
                        return n and tonumber(n) or nil
                    end
                end
            end
        end
        for _, root in ipairs({LocalPlayer, ReplicatedStorage}) do
            for _, d in ipairs(root:GetDescendants()) do
                if d:IsA("ValueBase") and hasName(d.Name, WN, true) and readAny(d) ~= nil then
                    log("Wave terdeteksi: " .. d:GetFullName(), COL.warn)
                    return function() return readAny(d) end
                end
            end
        end
        for _, root in ipairs({LocalPlayer, ReplicatedStorage, workspace}) do
            for k, v in pairs(root:GetAttributes()) do
                if hasName(k, WN, true) and type(v) == "number" then
                    log("Wave terdeteksi: attribute " .. k .. " di " .. root.Name, COL.warn)
                    return function() return readAny(root:GetAttribute(k)) end
                end
            end
        end
        local pg = LocalPlayer:FindFirstChild("PlayerGui")
        if pg then
            for pass = 1, 2 do
                for _, d in ipairs(pg:GetDescendants()) do
                    if (d:IsA("TextLabel") or d:IsA("TextButton"))
                    and not d:IsDescendantOf(gui)
                    and not inBlockedUI(d)
                    and isVisible(d)
                    and waveFromText(d.Text, pass == 1) ~= nil then
                        log("Wave terdeteksi: UI " .. d:GetFullName(), COL.warn)
                        return function()
                            if not d.Parent or not isVisible(d) then return nil end
                            return waveFromText(d.Text, false)
                        end
                    end
                end
            end
        end
        return nil
    end
    return function()
        if fn then
            local ok, v = pcall(fn)
            if ok and v ~= nil then return v end
            fn = nil
        end
        if tick() - lastSearch > 3 then
            lastSearch = tick()
            local ok, f = pcall(search)
            if ok and f then
                fn = f
                local ok2, v = pcall(fn)
                if ok2 then return v end
            end
        end
        return nil
    end
end

local findCash  = makeFinder("Cash",  CONFIG.CashNames)
local findWave  = makeWaveFinder()
local findSpeed = makeFinder("Speed", CONFIG.SpeedNames, true)

local function safeCall(f, fallback)
    local ok, v = pcall(f)
    if ok and v ~= nil then return readAny(v) or v end
    return fallback
end

----------------------------------------------------------------
-- REMOTES
----------------------------------------------------------------
local remotesFolder
local function getFolder()
    if remotesFolder and remotesFolder.Parent then return remotesFolder end
    remotesFolder = ReplicatedStorage:FindFirstChild(CONFIG.RemoteFolder)
    return remotesFolder
end

-- R.Place, R.Action, dst: dicari tiap diakses (aman di lobby maupun di match)
local R = setmetatable({}, { __index = function(_, k)
    local n = CONFIG.Remotes[k]
    if not n then return nil end
    local f = getFolder()
    return f and f:FindFirstChild(n)
end })

do
    local f = getFolder() or ReplicatedStorage:WaitForChild(CONFIG.RemoteFolder, 10)
    remotesFolder = f
    if not f then
        log("Folder " .. CONFIG.RemoteFolder .. " tidak ketemu di ReplicatedStorage!", COL.bad)
    else
        for _, key in ipairs({"Teleport", "Place", "Action", "Skip", "Speed"}) do
            if not R[key] then
                log("Remote " .. tostring(CONFIG.Remotes[key]) .. " tidak ada (normal jika di lobby).", COL.warn)
            end
        end
    end
end

-- Di dalam match = remote PlaceTower ada (di lobby tidak ada)
local function matchPresent()
    local f = getFolder()
    return (f and f:FindFirstChild(CONFIG.Remotes.Place)) and true or false
end
inMatch = matchPresent()
if inMatch then lastPresent = tick() end

-- Remote yang belum dikonfirmasi: cari otomatis berdasarkan nama
local detected, lastDetect = {}, {}
local function detectRemote(key, pats)
    if CONFIG.Remotes[key] then return R[key] end
    local d = detected[key]
    if d and d.Parent then return d end
    if tick() - (lastDetect[key] or 0) < 5 then return nil end
    lastDetect[key] = tick()
    for _, x in ipairs(ReplicatedStorage:GetDescendants()) do
        if (x:IsA("RemoteEvent") or x:IsA("RemoteFunction")) and hasName(x.Name, pats, false) then
            detected[key] = x
            log("Remote " .. key .. " terdeteksi otomatis: " .. x:GetFullName() .. " (" .. x.ClassName .. ")", COL.warn)
            return x
        end
    end
    return nil
end

local function callRemote(rem, ...)
    if rem:IsA("RemoteFunction") then
        return rem:InvokeServer(...)
    end
    rem:FireServer(...)
    return true
end

local FAIL_WORDS = {"not enough", "insufficient", "fail", "cannot", "can't", "invalid", "error", "limit", "max", "too "}
local function isSuccess(res)
    if CONFIG.IsSuccess then
        local ok, v = pcall(CONFIG.IsSuccess, res)
        return ok and v and true or false
    end
    if res == nil then return CONFIG.TreatNilAsSuccess and true or false end
    if res == false then return false end
    if type(res) == "string" then
        local l = string.lower(res)
        for _, w in ipairs(FAIL_WORDS) do
            if string.find(l, w, 1, true) then return false end
        end
    end
    return true
end

-- Tampilkan hasil mentah beberapa panggilan pertama (untuk cek format balasan server)
local dbgCount = {}
local function dbg(kind, res)
    dbgCount[kind] = (dbgCount[kind] or 0) + 1
    if dbgCount[kind] <= CONFIG.DebugResults then
        log("[debug] " .. kind .. " result: " .. tostring(res) .. " (" .. typeof(res) .. ")", COL.warn)
    end
end

----------------------------------------------------------------
-- PELACAKAN TOWER (nomor urut, bukan Instance)
----------------------------------------------------------------
local function removeOwned(logical)
    for i, v in ipairs(owned) do
        if v == logical then table.remove(owned, i) return end
    end
end
-- nomor logis (urutan place) -> nomor yang dikirim ke server
local function serverIndex(logical)
    if CONFIG.IdMode == "shift" then
        for i, v in ipairs(owned) do if v == logical then return i end end
        return nil
    end
    return logical
end
-- nomor dari server -> nomor logis
local function logicalFromServer(n)
    if type(n) ~= "number" then return nil end
    if CONFIG.IdMode == "shift" then return owned[n] end
    return n
end
local function resetTowers()
    owned, placedCount = {}, 0
end

----------------------------------------------------------------
-- HOOK + RECORD
----------------------------------------------------------------
local Shared = env.__ShikiHubShared3
if not Shared then
    Shared = { recording = false, handlers = {}, lastNC = nil }
    env.__ShikiHubShared3 = Shared

    -- Hook 1: __namecall (remote:InvokeServer(...) / remote:FireServer(...))
    local okNC = false
    if hookmetamethod and getnamecallmethod and newcclosure and checkcaller then
        okNC = pcall(function()
            local old
            old = hookmetamethod(game, "__namecall", newcclosure(function(self, ...)
                local method = getnamecallmethod()
                if method == "InvokeServer" or method == "FireServer" then
                    local h = Shared.handlers and Shared.handlers[self]
                    if h and h.method == method and (Shared.recording or h.all) then
                        local mine = checkcaller()
                        if h.all or not mine then
                            local args = { ... }
                            local st = Shared.state
                            local wave, t = st.wave, st.waveTime
                            Shared.lastNC = { self, os.clock() }
                            if method == "InvokeServer" then
                                local res = table.pack(old(self, ...))
                                task.spawn(h.cb, args, res, wave, t, mine)
                                return table.unpack(res, 1, res.n)
                            else
                                old(self, ...)
                                task.spawn(h.cb, args, nil, wave, t, mine)
                                return
                            end
                        end
                    end
                end
                return old(self, ...)
            end))
        end)
    end

    -- Hook 2: panggilan langsung (remote.InvokeServer(remote, ...)), seperti yang
    -- ditangkap Cobalt. Panggilan yang sudah ditangkap hook 1 dilewati supaya tidak ganda.
    local okFn = false
    if hookfunction and newcclosure and checkcaller then
        local function hookDirect(fn, method)
            local old
            old = hookfunction(fn, newcclosure(function(self, ...)
                local h = Shared.handlers and Shared.handlers[self]
                if h and h.method == method and (Shared.recording or h.all) then
                    local nc = Shared.lastNC
                    if nc and nc[1] == self and os.clock() - nc[2] < 0.05 then
                        Shared.lastNC = nil
                        return old(self, ...)
                    end
                    local mine = checkcaller()
                    if h.all or not mine then
                        local args = { ... }
                        local st = Shared.state
                        local wave, t = st.wave, st.waveTime
                        if method == "InvokeServer" then
                            local res = table.pack(old(self, ...))
                            task.spawn(h.cb, args, res, wave, t, mine)
                            return table.unpack(res, 1, res.n)
                        else
                            old(self, ...)
                            task.spawn(h.cb, args, nil, wave, t, mine)
                            return
                        end
                    end
                end
                return old(self, ...)
            end))
        end
        okFn = pcall(function()
            hookDirect(Instance.new("RemoteFunction").InvokeServer, "InvokeServer")
            hookDirect(Instance.new("RemoteEvent").FireServer, "FireServer")
        end)
    end

    task.defer(function()
        log("Hook namecall: " .. (okNC and "aktif" or "GAGAL")
            .. " | Hook langsung: " .. (okFn and "aktif" or "GAGAL"), (okNC or okFn) and COL.ok or COL.bad)
        if not (okNC or okFn) then
            log("Executor tidak support hook remote, Record tidak bisa.", COL.bad)
        end
    end)
end

----------------------------------------------------------------
-- NAMA UNIT + LOG MAKRO SIMPEL
----------------------------------------------------------------
local unitNames = {}   -- id logis -> nama unit
local nameQueue = {}

local function unitLabel(id, slot)
    return unitNames[id] or (slot and ("Slot " .. tostring(slot)) or "?")
end

-- Place -> "Place Noob #1" | lainnya -> "Sell #1 Noob", "Upgrade #1 Noob", "Target #1 Noob"
local KIND = { place = "Place", upgrade = "Upgrade", sell = "Sell", target = "Target" }
local function simpleLine(kind, id, slot)
    local k = KIND[kind] or kind
    local nm = unitLabel(id, slot)
    if k == "Place" then return string.format("Place %s #%d", nm, id) end
    return string.format("%s #%d %s", k, id, nm)
end

local function cleanUnitName(n)
    local pre = string.lower(LocalPlayer.Name) .. "_"
    if string.lower(n):sub(1, #pre) == pre then n = n:sub(#pre + 1) end
    return n
end

-- Cari nama unit dari model tower yang baru muncul di dekat posisi place
local function findUnitNear(pos)
    local best, bestD
    local function consider(inst)
        if inst:IsA("Model") then
            local ok, cf = pcall(function() return inst:GetPivot() end)
            if ok then
                local p = cf.Position
                local d = Vector2.new(p.X - pos.X, p.Z - pos.Z).Magnitude
                if d < 5 and (not bestD or d < bestD) then best, bestD = inst, d end
            end
        end
    end
    for _, top in ipairs(workspace:GetChildren()) do
        local ln = string.lower(top.Name)
        if string.find(ln, "tower", 1, true) or string.find(ln, "unit", 1, true) then
            consider(top)
            for _, c in ipairs(top:GetChildren()) do
                consider(c)
                if not c:IsA("Model") then
                    for _, c2 in ipairs(c:GetChildren()) do consider(c2) end
                end
            end
        end
    end
    return best and cleanUnitName(best.Name) or nil
end

-- Diproses di thread skrip sendiri (callback hook tidak boleh menyentuh Instance)
task.spawn(function()
    while alive do
        task.wait(0.25)
        local now = tick()
        for i = #nameQueue, 1, -1 do
            local q = nameQueue[i]
            if now >= q.due then
                q.tries = q.tries + 1
                local nm = findUnitNear(q.pos)
                if nm or q.tries >= 6 then
                    table.remove(nameQueue, i)
                    if nm then
                        unitNames[q.id] = nm
                        if q.step then q.step.name = nm end
                    end
                    say(simpleLine("place", q.id, q.slot), q.color)
                else
                    q.due = now + 0.4
                end
            end
        end
    end
end)

-- PlaceTower:InvokeServer(slot, Vector3). Panggilan dari skrip sendiri diabaikan
-- (Play yang mengurus pelacakannya); panggilan pemain dilacak dan direkam.
local function onPlace(args, res, wave, t, mine)
    -- checkcaller() di sebagian executor salah mengira panggilan game sebagai panggilan skrip,
    -- jadi "mine" hanya dipercaya saat skrip sendiri sedang Play / Sell All.
    local slot, pos = args[1], args[2]
    if not playing then
        log("Terlihat place: slot " .. tostring(slot) .. ", pos " .. typeof(pos)
            .. " | hasil: " .. tostring(res and res[1]) .. " | mine=" .. tostring(mine), COL.warn)
    end
    if mine and (playing or sellRunning) then return end
    if typeof(pos) ~= "Vector3" then return end
    dbg("place(pemain)", res and res[1])
    if not isSuccess(res and res[1]) then
        if recording then
            log(string.format("GAGAL place slot %s (tidak direkam) | result: %s", tostring(slot), tostring(res and res[1])), COL.bad)
        end
        return
    end
    placedCount = placedCount + 1
    local id = placedCount
    table.insert(owned, id)
    if recording then
        table.insert(steps, {
            type = "place", id = id, slot = slot,
            x = pos.X, y = pos.Y, z = pos.Z, wave = wave, t = t,
        })
        log(string.format("RECORD place #%d slot %s @ (%.1f, %.1f, %.1f) | wave %s t=%.1fs",
            id, tostring(slot), pos.X, pos.Y, pos.Z, tostring(wave), t))
        table.insert(nameQueue, {
            id = id, slot = slot, pos = pos, step = steps[#steps],
            due = tick() + 0.5, tries = 0, color = COL.rec,
        })
    end
end

-- TowerAction:InvokeServer("Upgrade"|"Sell"|"Target", nomorTower)
local function onAction(args, res, wave, t, mine)
    if mine and (playing or sellRunning) then return end
    local act, n = args[1], args[2]
    if type(act) ~= "string" then return end
    act = string.lower(act)
    local nn = tonumber(n)
    if nn and (act == "ability" or act == "upgrade" or act == "target") then knownIds[nn] = true
    elseif nn and act == "sell" then knownIds[nn] = nil end
    if act ~= "upgrade" and act ~= "sell" and act ~= "target" then return end
    log("Terlihat " .. act .. " #" .. tostring(n) .. " | hasil: " .. tostring(res and res[1])
        .. " | mine=" .. tostring(mine), COL.warn)
    dbg(act .. "(pemain)", res and res[1])
    -- Target biasanya tidak mengembalikan status; anggap berhasil kecuali false eksplisit
    local okRes
    if act == "target" then okRes = not (res and res[1] == false)
    else okRes = isSuccess(res and res[1]) end
    if not okRes then
        if recording then
            log(string.format("GAGAL %s #%s (tidak direkam) | result: %s", act, tostring(n), tostring(res and res[1])), COL.bad)
        end
        return
    end
    local id = logicalFromServer(tonumber(n))
    if not id then
        if recording then log(string.format("%s #%s berhasil tapi nomor tidak dikenali (tidak direkam).", act, tostring(n)), COL.bad) end
        return
    end
    if act == "sell" then removeOwned(id) end
    if recording then
        table.insert(steps, { type = act, id = id, wave = wave, t = t })
        log(string.format("RECORD %s #%d | wave %s t=%.1fs", act, id, tostring(wave), t))
        say(simpleLine(act, id), COL.rec)
    end
end

-- SpeedVote:InvokeServer("Propose", speed)
local function onSpeedSeen(args, res, _, _, mine)
    if args[1] ~= "Propose" then return end
    local v = tonumber(args[2])
    if v then
        state.remoteSpeed = v
        if not mine then log("Speed game -> x" .. tostring(v)) end
    end
end

Shared.state = state
Shared.recording = false
Shared.handlers = {}
local function addHandler(remote, method, cb, all)
    if remote then Shared.handlers[remote] = { method = method, cb = cb, all = all } end
end
local function registerHandlers()
    local function reg(key, cb)
        local rem = R[key]
        if rem and not (Shared.handlers[rem] and Shared.handlers[rem].cb == cb) then
            addHandler(rem, "InvokeServer", cb, true)
            log("Hook terpasang: " .. rem.Name, COL.ok)
        end
    end
    reg("Place", onPlace)
    reg("Action", onAction)
    reg("Speed", onSpeedSeen)
end
registerHandlers()
-- remote bisa muncul belakangan / dibuat ulang tiap match: cek terus
task.spawn(function()
    while alive do
        task.wait(2)
        registerHandlers()
    end
end)

local function startRecord()
    steps = {}
    resetTowers()
    state.waveTime = 0
    recording = true
    Shared.recording = true
    refreshButtons()
    unitNames = {}
    nameQueue = {}
    log("RECORD dimulai (place/upgrade/sell/target). Mulai dari match baru supaya nomor tower cocok.")
    say("Record mulai", COL.rec)
end

local function stopRecord()
    recording = false
    Shared.recording = false
    refreshButtons()
    local name = sanitize(nameBox.Text)
    if name == "" then name = "Macro_" .. os.date("%H%M%S") end
    if #steps > 0 and writeMacro(name) then
        activeName, selectedName = name, name
        settings.selected = name
        saveSettings()
        nameBox.Text = name
        log("RECORD selesai. " .. #steps .. " step disimpan sebagai '" .. name .. "'.")
        say("Record selesai (" .. #steps .. " step)", COL.rec)
    else
        log("RECORD selesai. " .. #steps .. " step (belum tersimpan, tekan Save).", COL.warn)
        say("Record selesai (" .. #steps .. " step, belum tersimpan)", COL.warn)
    end
    refreshList()
end

----------------------------------------------------------------
-- PLAY
----------------------------------------------------------------
local function active(tok) return playing and tok == runToken and not matchOver end

local function waitFor(tok, cond)
    while active(tok) and not cond() do task.wait(0.05) end
    return active(tok)
end

local lastInvoke = 0
local function humanGap()
    local gap = CONFIG.GapMin + math.random() * (CONFIG.GapMax - CONFIG.GapMin)
    local w = lastInvoke + gap - tick()
    if w > 0 then task.wait(w) end
    lastInvoke = tick()
end

local function describe(s)
    if s.type == "place" then return string.format("place #%d slot %s", s.id, tostring(s.slot)) end
    return string.format("%s #%d", s.type, s.id)
end

local function retryInvoke(tok, label, fn, maxTries)
    local tries = 0
    while active(tok) do
        local ok, res = pcall(fn)
        if tries == 0 then dbg(label, ok and res or "error") end
        if ok and isSuccess(res) then return true, res end
        tries = tries + 1
        if tries == 1 or tries % 10 == 0 then
            log(string.format("%s gagal (percobaan %d), mencoba lagi... result: %s",
                label, tries, ok and tostring(res) or "error"), COL.warn)
        end
        if maxTries and tries >= maxTries then
            log(label .. ": batas percobaan tercapai, step dilewati.", COL.bad)
            return false
        end
        local delay = CONFIG.RetryDelay + math.random(20, 60) / 100
        if tries > 5 then delay = math.min(1.2, delay + (tries - 5) * 0.1) end
        task.wait(delay)
    end
    return false
end

----------------------------------------------------------------
-- ACAK POSISI + JALAN KE TOWER (dari TD Macro)
-- Dibungkus tabel X agar tidak menambah variabel local.
----------------------------------------------------------------
local X = { towerPos = {} }

function X.norm(v) return (tostring(v or ""):lower():gsub("[%s%p_]+", "")) end

-- unit farm = tidak ditukar dengan turret: cocok nama, #nomor step, atau slotN
function X.isFarm(st)
    local nm = X.norm(st.name)
    for raw in tostring(settings.noSwap or ""):gmatch("[^,]+") do
        local tok = raw:gsub("^%s+", ""):gsub("%s+$", "")
        local num = tok:match("^#(%d+)$")
        local slot = tok:lower():match("^slot(%d+)$")
        if num then
            if st.id == tonumber(num) then return true end
        elseif slot then
            if tostring(st.slot) == slot then return true end
        else
            local k = X.norm(tok)
            if k ~= "" and nm ~= "" and string.find(nm, k, 1, true) then return true end
        end
    end
    return false
end

-- Turret saling tukar posisi (urutan step tetap). Unit farm hanya bertukar dengan farm lain
-- dan digeser sedikit (posJitter) saat place.
function X.plan(list)
    if not settings.randomize then return nil end
    local plan = { pos = {}, jit = {} }
    local tIds, tPos, fIds, fPos = {}, {}, {}, {}
    for _, st in ipairs(list) do
        if st.type == "place" then
            local p = Vector3.new(st.x, st.y, st.z)
            if X.isFarm(st) then
                fIds[#fIds + 1], fPos[#fPos + 1] = st.id, p
            else
                tIds[#tIds + 1], tPos[#tPos + 1] = st.id, p
            end
        end
    end
    local function shuffle(t)
        for i = #t, 2, -1 do
            local j = math.random(1, i)
            t[i], t[j] = t[j], t[i]
        end
    end
    shuffle(tPos)
    shuffle(fPos)
    for k, id in ipairs(tIds) do plan.pos[id] = tPos[k] end
    for k, id in ipairs(fIds) do plan.pos[id] = fPos[k] plan.jit[id] = true end
    say(string.format("Acak: %d turret ditukar, %d farm digeser", #tIds, #fIds), COL.wave)
    log("[ACAK] turret=" .. #tIds .. " farm=" .. #fIds)
    return plan
end

function X.placePos(plan, st)
    local p = Vector3.new(st.x, st.y, st.z)
    if not plan then return p end
    p = plan.pos[st.id] or p
    if plan.jit[st.id] then
        local j = math.max(0, tonumber(settings.posJitter) or 1)
        local ang, r = math.random() * math.pi * 2, j * math.sqrt(math.random())
        p = Vector3.new(p.X + math.cos(ang) * r, p.Y, p.Z + math.sin(ang) * r)
    end
    return p
end

function X.walkTo(pos, tok)
    local near = math.clamp(tonumber(settings.walkNear) or 12, 3, 100)
    local function parts()
        local ch = LocalPlayer.Character
        local hum = ch and ch:FindFirstChildOfClass("Humanoid")
        local hrp = ch and ch:FindFirstChild("HumanoidRootPart")
        if hum and hrp and hum.Health > 0 then return hum, hrp end
        return nil
    end
    local function dist(a, b) return Vector2.new(a.X - b.X, a.Z - b.Z).Magnitude end
    local hum, hrp = parts()
    if not hum or dist(hrp.Position, pos) <= near then return end
    local wps
    pcall(function()
        local path = game:GetService("PathfindingService"):CreatePath({ AgentRadius = 2, AgentHeight = 5, AgentCanJump = true })
        path:ComputeAsync(hrp.Position, pos)
        if path.Status == Enum.PathStatus.Success then wps = path:GetWaypoints() end
    end)
    if not wps or #wps == 0 then wps = { { Position = pos, Action = Enum.PathWaypointAction.Walk } } end
    local t0 = os.clock()
    for i, wp in ipairs(wps) do
        if not (i == 1 and #wps > 1) then
            if wp.Action == Enum.PathWaypointAction.Jump then hum.Jump = true end
            hum:MoveTo(wp.Position)
            local wt = os.clock()
            while active(tok) and settings.walkToTower do
                local h2, r2 = parts()
                if not h2 then return end
                if dist(r2.Position, pos) <= near then return end
                if dist(r2.Position, wp.Position) < 3.5 then break end
                local el = os.clock() - wt
                if el > 2.5 then h2:MoveTo(wp.Position) h2.Jump = true end
                if el > 4 or os.clock() - t0 > 20 then break end
                task.wait(0.1)
            end
            if not (active(tok) and settings.walkToTower) or os.clock() - t0 > 20 then return end
        end
    end
end

local function stopPlay(silent)
    local was = playing
    playing = false
    runToken = runToken + 1
    refreshButtons()
    if was and not silent then say("Play berhenti", COL.warn) end
end

local function startPlay()
    if #steps == 0 then log("Belum ada makro (Record atau Load dulu).", COL.bad) return end
    if not (R.Place and inMatch) then
        say("Lobby: makro tidak dijalankan", COL.warn)
        return
    end
    if matchOver then
        log("Match sedang berakhir, makro tidak dijalankan.", COL.warn)
        return
    end
    runToken = runToken + 1
    local tok = runToken
    playing = true
    resetTowers()
    state.waveTime = 0
    lastInvoke = 0
    refreshButtons()
    log("PLAY mulai, " .. #steps .. " step.")
    unitNames, nameQueue = {}, {}
    for _, st in ipairs(steps) do
        if st.type == "place" and st.name then unitNames[st.id] = st.name end
    end
    say("Play mulai (" .. #steps .. " step)", COL.play)
    X.towerPos = {}
    local plan = X.plan(steps)

    task.spawn(function()
        for i, s in ipairs(steps) do
            if not active(tok) then break end
            local reached = waitFor(tok, function()
                return state.wave > s.wave or (state.wave == s.wave and (settings.followTime == false or state.waveTime >= s.t))
            end)
            if not reached then break end

            humanGap()
            if not active(tok) then break end

            log(string.format("Step %d/%d: %s (rekaman wave %s t=%.1fs)",
                i, #steps, describe(s), tostring(s.wave), s.t))

            -- posisi target step ini (place: posisi hasil acak; lainnya: posisi tower yang sudah ditaruh)
            local curPos = (s.type == "place") and X.placePos(plan, s) or X.towerPos[s.id]
            if settings.walkToTower and curPos then
                pcall(X.walkTo, curPos, tok)
                if not active(tok) then break end
            end

            if s.type == "place" then
                local pos = curPos
                local ok = retryInvoke(tok, "Place #" .. s.id, function()
                    local rem = R.Place
                    if not rem then return false end
                    return rem:InvokeServer(s.slot, pos)
                end)
                if ok then
                    X.towerPos[s.id] = pos
                    table.insert(owned, s.id)
                    placedCount = math.max(placedCount, s.id)
                    log("OK " .. describe(s))
                    if s.name then
                        unitNames[s.id] = s.name
                        say(simpleLine("place", s.id, s.slot), COL.play)
                    else
                        table.insert(nameQueue, {
                            id = s.id, slot = s.slot, pos = pos, step = s,
                            due = tick() + 0.5, tries = 0, color = COL.play,
                        })
                    end
                end
            elseif s.type == "upgrade" or s.type == "sell" then
                local n = serverIndex(s.id)
                if not n then
                    log("Tower #" .. s.id .. " tidak terlacak, step dilewati.", COL.bad)
                else
                    local act = (s.type == "upgrade") and "Upgrade" or "Sell"
                    local ok = retryInvoke(tok, describe(s), function()
                        local rem = R.Action
                        if not rem then return false end
                        return rem:InvokeServer(act, n)
                    end, CONFIG.MaxTries)
                    if ok then
                        if s.type == "sell" then removeOwned(s.id) end
                        log("OK " .. describe(s))
                        say(simpleLine(s.type, s.id), COL.play)
                    end
                end
            elseif s.type == "target" then
                local n = serverIndex(s.id)
                local rem = R.Action
                if not (n and rem) then
                    log("Tower #" .. s.id .. " tidak terlacak / remote hilang, target dilewati.", COL.bad)
                else
                    -- hanya 1x (target kemungkinan berputar otomatis, jangan di-retry)
                    local ok, res = pcall(function() return rem:InvokeServer("Target", n) end)
                    dbg("target", ok and res or "error")
                    log("OK " .. describe(s))
                    say(simpleLine("target", s.id), COL.play)
                end
            end
        end

        if tok == runToken and playing then
            playing = false
            refreshButtons()
            say("Play selesai", COL.play)
        end
    end)
end

----------------------------------------------------------------
-- AUTO FEATURES
----------------------------------------------------------------
local function proposeSpeed(v)
    local rem = R.Speed
    if not rem then return false end
    local ok, res = pcall(function() return rem:InvokeServer("Propose", v) end)
    dbg("speed", ok and res or "error")
    return ok
end

local function applySpeed()
    local v = settings.autoSpeed
    if v and v > 0 and not matchOver then
        task.spawn(function()
            if proposeSpeed(v) then
                state.remoteSpeed = v
                log("Auto speed -> x" .. tostring(v), COL.ok)
            end
        end)
    end
end

local function scheduleVote()
    if not settings.autoVote then return end
    log("Auto vote " .. settings.difficulty .. " dalam " .. CONFIG.VoteDelay .. " detik...", COL.warn)
    task.delay(CONFIG.VoteDelay, function()
        if alive and settings.autoVote and not matchOver and inMatch then
            local rem = detectRemote("Vote", {"difficulty"})
            if rem then
                local ok, res = pcall(callRemote, rem, settings.difficulty)
                dbg("vote", ok and res or "error")
                log("Auto vote difficulty: " .. settings.difficulty, COL.ok)
            else
                log("Remote vote difficulty tidak ketemu (isi CONFIG.Remotes.Vote).", COL.bad)
            end
        end
    end)
end

-- Auto Start: kirim Teleport("Play") dari lobby
local lastStart, startCount = 0, 0
local function sendStart(manual)
    local rem = R.Teleport
    if not rem then
        log("Remote Teleport tidak ketemu.", COL.bad)
        return
    end
    pcall(function() rem:FireServer("Play") end)
    lastStart = tick()
    startCount = startCount + 1
    log("Kirim Play (mulai game)" .. (manual and " [manual]" or "") .. ".", COL.ok)
end

----------------------------------------------------------------
-- ANTI AFK (ringan: hanya VirtualUser, tanpa gerak/lompat/tombol)
----------------------------------------------------------------
local afkConn
local function setAntiAfk(on)
    if afkConn then
        pcall(function() afkConn:Disconnect() end)
        afkConn = nil
    end
    if on then
        afkConn = LocalPlayer.Idled:Connect(function()
            pcall(function()
                VirtualUser:CaptureController()
                VirtualUser:ClickButton2(Vector2.new())
            end)
            log("Anti AFK: aktivitas dikirim (cegah kick idle).", COL.ok)
        end)
    end
end

task.spawn(function()
    task.wait(10)
    while alive do
        if settings.antiAfk and not recording and not matchOver then
            pcall(function()
                VirtualUser:CaptureController()
                VirtualUser:ClickButton2(Vector2.new())
            end)
        end
        task.wait(CONFIG.ActivityInterval)
    end
end)

----------------------------------------------------------------
-- MATCH-END GUARD + AUTO REPLAY
----------------------------------------------------------------
local endedUntil = 0

local function markMatchOver(why)
    if matchOver then return end
    matchOver = true
    lastEnd = tick()
    if playing then
        stopPlay(true)
        log("Match selesai (" .. tostring(why) .. "), makro dihentikan.", COL.warn)
    else
        log("Fase akhir match (" .. tostring(why) .. ").", COL.warn)
    end
end

local END_PATS = {"matchend", "gameend", "endgame", "gameover", "matchresult", "matchover", "matchfinish", "victory", "defeat", "result"}
do
    local roots = { ReplicatedStorage }
    local rf = getFolder()
    if rf then table.insert(roots, rf) end
    for _, root in ipairs(roots) do
        for _, r in ipairs(root:GetChildren()) do
            if r:IsA("RemoteEvent") and hasName(r.Name, END_PATS, false) then
                track(r.OnClientEvent:Connect(function()
                    endedUntil = tick() + 20
                    log("Event match selesai dari remote: " .. r.Name, COL.warn)
                    markMatchOver("remote " .. r.Name)
                end))
                log("Memantau remote match-end: " .. r.Name)
            end
        end
    end
end

local FRAME_PATS = {"victory", "defeat", "gameover", "matchresult", "endscreen", "matchend", "gameend", "resultsscreen"}
local BTN_NAMES  = { again = true, playagain = true, replay = true }

local function ancestorHas(d, pats)
    local cur = d.Parent
    for _ = 1, 4 do
        if not cur or cur == game then return false end
        if hasName(cur.Name, pats, false) then return true end
        cur = cur.Parent
    end
    return false
end

local function scanEndUI()
    local r = { ended = false }
    if not inMatch then return r end
    if CONFIG.IsMatchEnded then
        local ok, v = pcall(CONFIG.IsMatchEnded)
        if ok and v then r.ended, r.why = true, "config" end
    end
    if tick() < endedUntil then r.ended, r.why = true, r.why or "remote event" end

    local pg = LocalPlayer:FindFirstChild("PlayerGui")
    if not pg then return r end
    local ownInPg = gui:IsDescendantOf(pg)

    for _, d in ipairs(pg:GetDescendants()) do
        if not (ownInPg and d:IsDescendantOf(gui)) then
            if d:IsA("GuiButton") then
                local txt = d:IsA("TextButton") and string.lower(stripTags(d.Text)) or ""
                local n = string.lower(d.Name)
                if (BTN_NAMES[n] or txt == "again" or txt == "replay"
                    or string.find(txt, "play again", 1, true)) and isVisible(d) then
                    r.ended, r.button = true, d
                    r.why = r.why or ("tombol " .. d.Name)
                end
            elseif d:IsA("TextLabel") then
                local txt = string.lower(stripTags(d.Text))
                if string.find(txt, "again", 1, true) and isVisible(d) then
                    r.ended = true
                    r.why = r.why or ("teks " .. d.Name)
                    local v, t = txt:match("(%d+)%s*/%s*(%d+)")
                    if v then r.voted, r.total = tonumber(v), tonumber(t) end
                elseif not r.voted then
                    local v, t = txt:match("^%s*(%d+)%s*/%s*(%d+)%s*$")
                    if v and ancestorHas(d, {"again", "replay"}) and isVisible(d) then
                        r.voted, r.total = tonumber(v), tonumber(t)
                    end
                end
            elseif (d:IsA("GuiObject") or d:IsA("ScreenGui"))
                and hasName(d.Name, FRAME_PATS, false) and isVisible(d) then
                r.ended = true
                r.why = r.why or ("UI " .. d.Name)
            end
        end
    end
    return r
end

local replaying = false
local lastReplay = 0

-- Kirim Again: lewat remote kalau ketemu, kalau tidak klik tombol Again di layar
local function sendAgain(r)
    local rem = detectRemote("Match", {"matchaction", "playagain", "again", "replay", "retry"})
    if rem then
        local ok, res = pcall(callRemote, rem, CONFIG.MatchArg)
        dbg("again", ok and res or "error")
        return true
    end
    if r and r.button then return clickButton(r.button) end
    return false
end

-- Kirim "Again" SEKALI (vote bisa toggle). Ulang (maks 1x) hanya jika counter
-- vote terbaca dan masih 0 setelah 6 detik.
local function doReplay(why)
    replaying = true
    log("Match selesai (" .. tostring(why) .. "), mengirim Again (1x)...", COL.warn)

    local sent, sentAt, missing, t0 = 0, 0, 0, tick()
    while alive and settings.autoReplay do
        local r = scanEndUI()
        if not r.ended then
            missing = missing + 1
            if missing >= 2 then
                log("Layar akhir hilang, replay dianggap berhasil.", COL.ok)
                break
            end
        else
            missing = 0
            if r.voted and r.total and r.total > 0 and r.voted >= r.total then
                log(string.format("Vote Again tercatat (%d/%d).", r.voted, r.total), COL.ok)
                break
            end
            if sent == 0 then
                if sendAgain(r) then
                    sent, sentAt = 1, tick()
                    log("Auto replay: Again", COL.ok)
                else
                    log("Gagal kirim Again (remote/tombol tidak ketemu). Isi CONFIG.Remotes.Match.", COL.bad)
                    break
                end
            elseif sent == 1 and r.total and r.voted == 0 and tick() - sentAt >= 6 then
                sendAgain(r)
                sent, sentAt = 2, tick()
                log(string.format("Vote masih %d/%d setelah 6 detik, kirim Again sekali lagi.",
                    r.voted, r.total), COL.warn)
            end
            if tick() - t0 > 40 then break end
        end
        task.wait(1)
    end

    lastReplay = tick()
    endedUntil = 0
    replaying = false
end

local endStreak = 0
task.spawn(function()
    while alive do
        task.wait(1)
        local r = scanEndUI()
        if r.ended then
            endStreak = endStreak + 1
            if endStreak >= 2 or r.why == "remote event" then
                markMatchOver(r.why)
            end
            if settings.autoReplay and not replaying and tick() - lastReplay > 20 then
                task.spawn(doReplay, r.why)
            end
        else
            endStreak = 0
            if matchOver and tick() - lastEnd > 3 then
                matchOver = false
            end
        end
    end
end)

-- Pastikan speed tetap sesuai pilihan (hanya kirim ulang kalau beda)
task.spawn(function()
    while alive do
        task.wait(20)
        if settings.autoSpeed > 0 and not matchOver and state.remoteSpeed ~= settings.autoSpeed then
            applySpeed()
        end
    end
end)

local function onNewMatch()
    task.wait(3)
    if not alive then return end
    if matchOver or (tick() - lastEnd) < 5 or state.wave > 1 or scanEndUI().ended then
        log("Wave kembali ke awal saat fase akhir match, diabaikan (bukan match baru).", COL.warn)
        return
    end
    log("Match baru terdeteksi.", COL.warn)
    endedUntil = 0
    if not recording then resetTowers() end
    knownIds, abilityState = {}, {}
    state.remoteSpeed = nil
    if settings.autoSpeed > 0 then task.delay(2, applySpeed) end
    scheduleVote()
    if settings.autoPlay and #steps > 0 and not recording then
        stopPlay(true)
        task.delay(0.5, function() if alive and not recording then startPlay() end end)
    end
end

----------------------------------------------------------------
-- LOBBY GUARD: di lobby (tanpa remote PlaceTower) pemindaian berat dijeda
----------------------------------------------------------------
task.spawn(function()
    while alive do
        task.wait(1.5)
        local present = matchPresent()
        if present then lastPresent = tick() end
        local now = present or (tick() - lastPresent < CONFIG.LobbyDelay)
        if now ~= inMatch then
            inMatch = now
            if now then
                say("Masuk match", COL.wave)
                task.spawn(onNewMatch)
            else
                if playing then stopPlay(true) end
                matchOver = false
                say("Lobby, makro dijeda", COL.wave)
            end
        end
    end
end)

----------------------------------------------------------------
-- DIAGNOSIS: remote AFK, event server, Idled, teleport, perpindahan karakter
----------------------------------------------------------------
local function onAfkRemote(args, _, _, _, mine)
    log("REMOTE AFK dipanggil (" .. (mine and "oleh skrip" or "oleh game") .. "): "
        .. argsToStr(args), COL.warn)
end

local function monitorAfkRemotes()
    local n = 0
    for _, d in ipairs(ReplicatedStorage:GetDescendants()) do
        if n >= 6 then break end
        local isEvent, isFunc = d:IsA("RemoteEvent"), d:IsA("RemoteFunction")
        if (isEvent or isFunc) and string.find(string.lower(d.Name), "afk", 1, true) then
            n = n + 1
            log("Remote AFK ditemukan: " .. d:GetFullName(), COL.warn)
            if isEvent then
                addHandler(d, "FireServer", onAfkRemote, true)
            else
                addHandler(d, "InvokeServer", onAfkRemote, true)
            end
        end
    end
    if n == 0 then log("Tidak ada remote bernama 'afk' di ReplicatedStorage.") end
end

local lastEvLog = {}
local function evSummary(...)
    local t = table.pack(...)
    local out = {}
    for i = 1, math.min(t.n, 3) do
        local s = tostring(t[i])
        if #s > 30 then s = s:sub(1, 30) .. ".." end
        out[#out + 1] = s
    end
    return table.concat(out, ", ")
end

local function watchServerEvents()
    local n = 0
    for _, d in ipairs(ReplicatedStorage:GetDescendants()) do
        if d:IsA("RemoteEvent") and n < 150 then
            n = n + 1
            local name = d.Name
            local lname = string.lower(name)
            local key = string.find(lname, "afk", 1, true) or string.find(lname, "tele", 1, true)
                or string.find(lname, "lobby", 1, true) or string.find(lname, "kick", 1, true)
                or string.find(lname, "zone", 1, true)
            track(d.OnClientEvent:Connect(function(...)
                if not (matchOver or key) then return end
                local now = tick()
                if lastEvLog[name] and now - lastEvLog[name] < 3 then return end
                lastEvLog[name] = now
                log("Server event: " .. name .. " (" .. evSummary(...) .. ")", key and COL.bad or COL.warn)
            end))
        end
    end
    log("Memantau " .. n .. " RemoteEvent dari server (diagnosis).")
end

track(LocalPlayer.OnTeleport:Connect(function(st, placeId)
    log("Roblox OnTeleport: " .. tostring(st) .. " place=" .. tostring(placeId), COL.bad)
    flushLog()
end))

track(LocalPlayer.Idled:Connect(function(t)
    log("Roblox Idled event: idle " .. tostring(t) .. "s", COL.bad)
end))

local function pivotPos(inst)
    local ok, cf = pcall(function() return inst:GetPivot() end)
    return ok and cf.Position or nil
end

local afkParts = {}
local function findAfkParts()
    local n = 0
    for _, d in ipairs(workspace:GetDescendants()) do
        if n >= 4 then break end
        if (d:IsA("BasePart") or d:IsA("Model"))
        and string.find(string.lower(d.Name), "afk", 1, true) then
            local p = pivotPos(d)
            if p then
                n = n + 1
                afkParts[#afkParts + 1] = { name = d:GetFullName(), pos = p }
                log(string.format("Objek AFK: %s @ (%.0f, %.0f, %.0f)", d:GetFullName(), p.X, p.Y, p.Z))
            end
        end
    end
    if n == 0 then log("Tidak ada objek bernama 'AFK' di workspace.") end
end

local function watchPlayerAfk()
    for _, d in ipairs(LocalPlayer:GetDescendants()) do
        if d:IsA("ValueBase") and string.find(string.lower(d.Name), "afk", 1, true) then
            log("Value AFK ditemukan: " .. d:GetFullName() .. " = " .. tostring(d.Value), COL.warn)
            track(d.Changed:Connect(function(v)
                log("Value " .. d.Name .. " -> " .. tostring(v), COL.bad)
            end))
        end
    end
    track(LocalPlayer.AttributeChanged:Connect(function(name)
        local l = string.lower(name)
        if string.find(l, "afk", 1, true) or string.find(l, "zone", 1, true) then
            log("Attribute pemain: " .. name .. " = " .. tostring(LocalPlayer:GetAttribute(name)), COL.bad)
        end
    end))
end

local function watchExtra()
    local n = 0
    for _, d in ipairs(game:GetDescendants()) do
        if n >= 100 then break end
        if d:IsA("RemoteEvent") and not d:IsDescendantOf(ReplicatedStorage) then
            n = n + 1
            track(d.OnClientEvent:Connect(function(...)
                if matchOver then
                    log("Event non-RS: " .. d:GetFullName() .. " (" .. evSummary(...) .. ")", COL.bad)
                end
            end))
        end
    end
    track(LocalPlayer.AttributeChanged:Connect(function(a)
        if matchOver then
            log("Attr pemain: " .. a .. " = " .. tostring(LocalPlayer:GetAttribute(a)), COL.bad)
        end
    end))
    track(workspace.AttributeChanged:Connect(function(a)
        if matchOver then
            log("Attr workspace: " .. a .. " = " .. tostring(workspace:GetAttribute(a)), COL.warn)
        end
    end))
    local pg = LocalPlayer:FindFirstChild("PlayerGui")
    if pg then
        track(pg.ChildAdded:Connect(function(c)
            if matchOver then log("GUI baru: " .. c.Name, COL.warn) end
        end))
    end
    log("Diagnosis tambahan aktif (" .. n .. " event non-RS).")
end

task.spawn(function()
    local last
    while alive do
        task.wait(0.5)
        local char = LocalPlayer.Character
        local hrp = char and char:FindFirstChild("HumanoidRootPart")
        if hrp then
            local p = hrp.Position
            if last and (p - last).Magnitude > 80 then
                local near = ""
                for _, a in ipairs(afkParts) do
                    if (p - a.pos).Magnitude < 60 then near = " (dekat " .. a.name .. ")" end
                end
                log(string.format("Karakter pindah %.0f studs -> (%.0f, %.0f, %.0f)%s",
                    (p - last).Magnitude, p.X, p.Y, p.Z, near), COL.bad)
                flushLog()
            end
            last = p
        else
            last = nil
        end
    end
end)

----------------------------------------------------------------
-- POLLING + WAKTU (tidak terpengaruh speed)
----------------------------------------------------------------
track(RunService.Heartbeat:Connect(function(dt)
    state.waveTime = state.waveTime + dt * state.speed
end))

task.spawn(function()
    while alive do
      if not inMatch then
        -- Lobby: tidak memindai cash/wave/speed (berat), cukup tunggu
        if state.wave ~= 0 then state.wave = 0 end
        state.waveTime = 0
        info.Text = "Lobby | makro dijeda"
        task.wait(1)
      else
        local c = CONFIG.GetCash and safeCall(CONFIG.GetCash) or findCash()
        if type(c) == "number" then state.cash = c end

        local sp
        if type(speedMode) == "number" then
            sp = speedMode
        elseif state.remoteSpeed then
            sp = state.remoteSpeed
        else
            sp = CONFIG.GetSpeed and safeCall(CONFIG.GetSpeed) or findSpeed()
        end
        if type(sp) ~= "number" or sp < 0.25 or sp > 10 then sp = 1 end
        state.speed = sp

        local w = CONFIG.GetWave and safeCall(CONFIG.GetWave) or findWave()
        if type(w) == "number" and w ~= state.wave then
            local oldW = state.wave
            state.wave = w
            state.waveTime = 0
            say("Wave " .. tostring(w), COL.wave)
            if w < oldW and w <= 1 then task.spawn(onNewMatch) end
        end

        info.Text = string.format("W%s | $%s | x%s%s | %s%s",
            tostring(state.wave), fmtCash(state.cash), tostring(state.speed),
            type(speedMode) == "number" and "(m)" or "", activeName or "-",
            matchOver and " | END" or "")
        task.wait(0.1)
      end
    end
end)

----------------------------------------------------------------
-- TOMBOL MACRO
----------------------------------------------------------------
recBtn.MouseButton1Click:Connect(function()
    if playing then log("Stop Play dulu.", COL.warn) return end
    if recording then
        stopRecord()
    else
        if not inMatch then say("Lobby: Record tidak bisa", COL.warn) return end
        startRecord()
    end
end)

playBtn.MouseButton1Click:Connect(function()
    if recording then log("Stop Record dulu.", COL.warn) return end
    if playing then stopPlay() else startPlay() end
end)

saveBtn.MouseButton1Click:Connect(function()
    if recording then log("Stop Record dulu.", COL.warn) return end
    if #steps == 0 then log("Tidak ada makro untuk disimpan.", COL.bad) return end
    local name = sanitize(nameBox.Text)
    if name == "" then name = selectedName or ("Macro_" .. os.date("%H%M%S")) end
    if writeMacro(name) then
        activeName, selectedName = name, name
        settings.selected = name
        saveSettings()
        nameBox.Text = name
        log("Makro disimpan: " .. name .. " (" .. #steps .. " step)", COL.ok)
        refreshList()
    else
        log("Gagal menyimpan makro.", COL.bad)
    end
end)

loadBtn.MouseButton1Click:Connect(function()
    if recording or playing then log("Stop Record/Play dulu.", COL.warn) return end
    if not selectedName then log("Pilih makro dari daftar dulu.", COL.bad) return end
    local d = readMacro(selectedName)
    if not d then log("Gagal memuat makro: " .. selectedName, COL.bad) return end
    steps = d
    activeName = selectedName
    settings.selected = selectedName
    saveSettings()
    log("Makro dimuat: " .. selectedName .. " (" .. #steps .. " step)", COL.ok)
    refreshList()
end)

local delArm = 0
delBtn.MouseButton1Click:Connect(function()
    if recording or playing then log("Stop Record/Play dulu.", COL.warn) return end
    if not selectedName then log("Pilih makro dari daftar dulu.", COL.bad) return end
    if tick() - delArm > 3 then
        delArm = tick()
        delBtn.Text = "Yakin?"
        log("Tekan Del sekali lagi untuk menghapus '" .. selectedName .. "'.", COL.warn)
        task.delay(3, function() delBtn.Text = "🗑 Hapus" end)
        return
    end
    delArm = 0
    delBtn.Text = "🗑 Hapus"
    local n = selectedName
    local p = macroPath(n)

    settings.deleted[n] = true
    if settings.selected == n then settings.selected = nil end
    saveSettings()

    if delfile then pcall(function() delfile(p) end) end
    if isfile and isfile(p) and delfile then pcall(function() delfile(p) end) end

    if activeName == n then activeName = nil steps = {} end
    selectedName = nil
    nameBox.Text = ""
    log("Makro dihapus permanen: " .. n, COL.warn)
    refreshList()
end)

----------------------------------------------------------------
-- HALAMAN: INFO, ACAK, AUTO, CONFIG, LOG
----------------------------------------------------------------
do
    local P = UI.page("info", "ℹ️", "Info", 1)
    UI.title(P, "Info")
    UI.about(P)
    local S = UI.section(P, "📊", "Status", true)
    UI.sub(S, "Match")
    UI.stats(S, {
        { icon = "🌊", label = "Wave", get = function() return inMatch and tostring(state.wave) or "-" end },
        { icon = "💰", label = "Cash", get = function() return inMatch and ("$" .. fmtCash(state.cash)) or "-" end },
        { icon = "⏩", label = "Speed", get = function() return "x" .. tostring(state.speed) end },
        { icon = "📍", label = "Lokasi", get = function() return inMatch and "Match" or "Lobby" end },
    })
    UI.sub(S, "Makro")
    UI.stats(S, {
        { icon = "🎬", label = "Makro aktif", get = function() return activeName or "-" end },
        { icon = "🚦", label = "Status", get = function() return recording and "Record" or (playing and "Play" or "Idle") end },
    })
    local S2 = UI.section(P, "📈", "Sesi ini", true)
    UI.stats(S2, {
        { icon = "🏗️", label = "Place", get = function() return STAT.place end },
        { icon = "⬆️", label = "Upgrade", get = function() return STAT.upgrade end },
        { icon = "💸", label = "Sell", get = function() return STAT.sell end },
        { icon = "✨", label = "Ability", get = function() return STAT.ability end },
        { icon = "🎁", label = "Crate dibuka", get = function() return STAT.crate end },
    })
    local S3 = UI.section(P, "🕘", "Aktivitas terakhir", true)
    UI.recent(S3, 3)
end

do
    local P = UI.page("acak", "🎲", "Acak", 3)
    UI.title(P, "Acak")
    local S = UI.section(P, "🔀", "Posisi tower", true)
    UI.toggle(S, "Acak posisi tower", "Turret saling tukar posisi, urutan step tetap", "randomize")
    UI.input(S, "Geser unit farm", "stud maks (0 - 5)", "posJitter", "num", 0, 5, "1")
    UI.input(S, "Unit farm", "tanpa tukar: nama, #step, slotN", "noSwap", "text", nil, nil, "farm,market")
end

do
    local P = UI.page("auto", "⚡", "Auto", 4)
    UI.title(P, "Auto")
    local S = UI.section(P, "🚀", "Mulai & ulang", true)
    UI.toggle(S, "Auto Start", "Kirim Play dari lobby", "autoStart")
    UI.buttons(S, { { text = "▶  Play Now (lobby)", cb = function() sendStart(true) end } })
    UI.toggle(S, "Auto Replay", "Play Again saat match selesai", "autoReplay")

    local S2 = UI.section(P, "⏩", "Speed & vote", true)
    UI.cycle(S2, "Speed otomatis", "vote speed saat match", { 0, 2, 3 },
        function() return settings.autoSpeed or 0 end,
        function(v)
            settings.autoSpeed = v
            saveSettings()
            say("Speed otomatis: " .. (v == 0 and "Off" or ("x" .. v)), COL.warn)
            if v > 0 then applySpeed() end
        end,
        function(v) return v == 0 and "Off" or ("x" .. tostring(v)) end)
    UI.toggle(S2, "Auto Vote Difficulty", nil, "autoVote", function(v) if v then scheduleVote() end end)
    UI.cycle(S2, "Difficulty", nil, DIFFS,
        function() return settings.difficulty end,
        function(v) settings.difficulty = v saveSettings() end)
    UI.toggle(S2, "Auto Skip Wave", "Vote skip tiap wave", "autoSkip")
    UI.input(S2, "Stop skip di wave", "contoh: 3,5,7", "skipStop", "text", nil, nil, "3,5,7")

    local S3 = UI.section(P, "🛡️", "Tower", true)
    UI.toggle(S3, "Auto Ability", "Nyalakan ability setelah cooldown", "autoAbility")
    UI.toggle(S3, "Sell All @Wave", "Jual semua tower saat wave tercapai", "sellAll")
    UI.input(S3, "Wave sell all", "minimal 2", "sellWave", "int", 2, 999, "101")

    local S4 = UI.section(P, "🎁", "Gacha & summon", true)
    UI.toggle(S4, "Auto Gacha Crate", "Buka crate terus-menerus", "autoCrate")
    UI.input(S4, "Nama crate", "contoh: WoodenCrate", "crateName", "text", nil, nil, "WoodenCrate")
    UI.input(S4, "Jumlah per buka", "1 - 100", "crateAmount", "int", 1, 100, "3")
    UI.input(S4, "Jeda buka", "detik (0.3 - 60)", "crateDelay", "num", 0.3, 60, "1.5")
    UI.toggle(S4, "Auto Summon x" .. CONFIG.SummonAmount, "Berjalan di lobby", "autoSummon")
end

do
    local P = UI.page("config", "⚙️", "Config", 5)
    UI.title(P, "Config")
    local S = UI.section(P, "🧰", "Umum", true)
    UI.toggle(S, "Anti AFK", "Cegah kick karena idle", "antiAfk", function(v) setAntiAfk(v) end)
    UI.cycle(S, "Hitung speed", "sumber kecepatan timer makro", { "auto", 1, 2, 3 },
        function() return speedMode end,
        function(v) speedMode = v end,
        function(v) return v == "auto" and "Auto" or ("x" .. tostring(v)) end)
end

do
    local P = UI.page("log", "📜", "Log", 6)
    UI.title(P, "Log")
    local S = UI.section(P, "📝", "Aktivitas", true)
    S.n = S.n + 1
    console = mk("ScrollingFrame", {
        LayoutOrder = S.n, Size = UDim2.new(1, 0, 0, 150), BackgroundColor3 = Theme.Input,
        ScrollBarThickness = 2, ScrollBarImageColor3 = Theme.Accent,
        CanvasSize = UDim2.new(), AutomaticCanvasSize = Enum.AutomaticSize.Y,
    }, S.frame)
    corner(console, 8)
    stroke(console)
    mk("UIPadding", { PaddingLeft = UDim.new(0, 8), PaddingTop = UDim.new(0, 4) }, console)
    mk("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 1) }, console)
    UI.buttons(S, {
        { text = "📋 Copy Log", cb = function()
            local txt = ""
            if prevLog and #prevLog > 0 then txt = "== SESI SEBELUMNYA ==\n" .. prevLog .. "\n" end
            txt = txt .. "== SESI INI ==\n" .. table.concat(logBuf, "\n")
            local ok = false
            if setclipboard then ok = pcall(setclipboard, txt)
            elseif toclipboard then ok = pcall(toclipboard, txt) end
            say(ok and "Log disalin" or "Clipboard tidak support", ok and COL.ok or COL.bad)
        end },
        { text = "🧹 Bersihkan", cb = function()
            for _, c in ipairs(console:GetChildren()) do
                if c:IsA("TextLabel") then c:Destroy() end
            end
        end },
    })
end

-- perbarui kotak statistik / status tiap 0,5 detik
task.spawn(function()
    while alive do
        for _, f in ipairs(UI.live) do pcall(f) end
        task.wait(0.5)
    end
end)

UI.select("info")

----------------------------------------------------------------
-- AUTO START LOOP (Teleport:FireServer("Play") dari lobby)
----------------------------------------------------------------
task.spawn(function()
    while alive do
        task.wait(2)
        if settings.autoStart
        and tick() - startedAt > 6
        and tick() - lastStart > CONFIG.StartRetry
        and startCount < CONFIG.StartMax
        and not recording and not matchOver
        and not inMatch then
            sendStart(false)
        end
    end
end)

----------------------------------------------------------------
-- AUTO SUMMON
----------------------------------------------------------------
task.spawn(function()
    local lastRes, fails, warned = nil, 0, false
    while alive do
        if settings.autoSummon then
            local rem = detectRemote("Summon", {"rollunit", "summon", "gacha"})
            if rem then
                warned = false
                local ok, res = pcall(callRemote, rem, CONFIG.SummonAmount)
                local s = ok and tostring(res) or ("error: " .. tostring(res))
                if s ~= lastRes then
                    lastRes = s
                    log("Summon x" .. CONFIG.SummonAmount .. " -> " .. s,
                        (ok and isSuccess(res)) and COL.ok or COL.warn)
                end
                if ok and isSuccess(res) then
                    fails = 0
                    task.wait(CONFIG.SummonDelay)
                else
                    fails = fails + 1
                    task.wait(math.min(10, CONFIG.SummonDelay + fails))
                end
            else
                if not warned then
                    warned = true
                    log("Remote summon tidak ketemu (isi CONFIG.Remotes.Summon, atau bukan di lobby).", COL.bad)
                end
                task.wait(3)
            end
        else
            lastRes, fails = nil, 0
            task.wait(0.5)
        end
    end
end)

----------------------------------------------------------------
-- SELL ALL @WAVE: jual semua tower yang terlacak saat wave >= target
----------------------------------------------------------------
do -- (dibungkus agar variabel local-nya tidak menumpuk)
local function sellAllTowers()
    local rem = R.Action
    if not rem then
        log("Remote TowerAction tidak ada, sell all gagal.", COL.bad)
        return
    end
    local total = #owned
    if total == 0 then
        log("Sell all: tidak ada tower terlacak (hanya tower yang ditaruh sejak skrip aktif).", COL.bad)
        return
    end
    say("Sell All (" .. total .. " tower)", COL.warn)
    local sold, guard = 0, 0
    while alive and #owned > 0 and guard < total * 3 do
        guard = guard + 1
        local logical = owned[1]
        local n = (CONFIG.IdMode == "shift") and 1 or logical
        local ok, res = pcall(function() return rem:InvokeServer("Sell", n) end)
        dbg("sellall", ok and res or "error")
        if ok and isSuccess(res) then
            sold = sold + 1
            removeOwned(logical)
        else
            if CONFIG.IdMode == "shift" then break end
            table.remove(owned, 1)
            table.insert(owned, logical)
        end
        task.wait(0.15 + math.random() * 0.2)
    end
    say(string.format("Sell All selesai %d/%d", sold, total), #owned == 0 and COL.ok or COL.warn)
end

local sellArmed = true
task.spawn(function()
    while alive do
        task.wait(1)
        local target = tonumber(settings.sellWave) or 101
        local w = state.wave
        if w < target then
            sellArmed = true
        elseif settings.sellAll and sellArmed and not matchOver and not recording and inMatch then
            sellArmed = false
            log("Wave " .. tostring(w) .. " tercapai (target " .. target .. "), sell all tower.", COL.warn)
            if playing then stopPlay(true) end
            sellRunning = true
            pcall(sellAllTowers)
            sellRunning = false
        end
    end
end)

end

----------------------------------------------------------------
-- AUTO VOTE SKIP: SkipVote:InvokeServer("Vote", true)
----------------------------------------------------------------
local AB = {}   -- Auto Ability + stop-skip (satu tabel agar hemat variabel local)

function AB.skipStopSet()
    local set = {}
    for n in tostring(settings.skipStop or ""):gmatch("%d+") do set[tonumber(n)] = true end
    return set
end

task.spawn(function()
    local lastWave, warned = nil, false
    while alive do
        if settings.autoSkip and not matchOver and not recording then
            local rem = R.Skip
            if rem and AB.skipStopSet()[state.wave] then
                warned = false -- wave ini ada di daftar stop: tidak vote skip
            elseif rem then
                warned = false
                task.spawn(function()
                    local ok, res = pcall(function() return rem:InvokeServer("Vote", true) end)
                    dbg("skip", ok and res or "error")
                end)
                if state.wave ~= lastWave then
                    lastWave = state.wave
                    log("Auto vote skip dikirim (wave " .. tostring(state.wave) .. ").", COL.ok)
                end
            elseif not warned then
                warned = true
                log("Remote SkipVote tidak ketemu (mungkin bukan di dalam match).", COL.bad)
            end
            task.wait(CONFIG.SkipInterval + math.random() * 0.5)
        else
            task.wait(0.5)
        end
    end
end)

----------------------------------------------------------------
-- AUTO ABILITY: TowerAction:InvokeServer("Ability", id)
-- (id dari tower yang kamu place, aksi manual, dan folder tower di workspace)
-- Dibungkus satu tabel (AB) supaya tidak menambah banyak variabel local (batas 200).
----------------------------------------------------------------
function AB.ready(inst)
    local r = inst:GetAttribute("AbilityReady")
    if r ~= nil then return r == true end
    for _, k in ipairs({"AbilityCooldown", "AbilityCD", "AbilityTimer"}) do
        local v = inst:GetAttribute(k)
        if type(v) == "number" and v > 0 then return false end
    end
    return true
end

function AB.idOf(i)
    for _, k in ipairs({"ID", "Id", "TowerId", "TowerID", "UID", "UniqueId"}) do
        local a = i:GetAttribute(k)
        if a ~= nil then return tonumber(a) end
        local v = i:FindFirstChild(k)
        if v and v:IsA("ValueBase") then return tonumber(v.Value) end
    end
    local suffix = i.Name:match("%.(%d+)$")   -- contoh nama: "Brutal.3"
    if suffix then return tonumber(suffix) end
    return tonumber(i.Name)
end

-- true = milik kita, false = milik pemain lain, nil = tidak ada info pemilik
function AB.ownerIsMe(i)
    for _, k in ipairs({"Owner", "OwnerId", "OwnerUserId", "UserId", "Player", "PlayerName", "OwnerName", "Placer"}) do
        local a = i:GetAttribute(k)
        if a == nil then
            local v = i:FindFirstChild(k)
            if v and v:IsA("ValueBase") then a = v.Value end
        end
        if a ~= nil then
            return a == LocalPlayer or tostring(a) == tostring(LocalPlayer.UserId) or tostring(a) == LocalPlayer.Name
        end
    end
    return nil
end

function AB.folder()
    if AB.cached and AB.cached.Parent then return AB.cached end
    if tick() - (AB.folderAt or -10) < 3 then return nil end
    AB.folderAt = tick()
    for _, nm in ipairs({"Towers", "ActiveTowers", "Tower"}) do
        local f = workspace:FindFirstChild(nm, true)
        if f and (f:IsA("Folder") or f:IsA("Model")) then AB.cached = f return f end
    end
    return nil
end

function AB.collect()
    local ids, skip = {}, {}
    for _, logical in ipairs(owned) do
        local n = serverIndex(logical)
        if n then ids[n] = true end
    end
    for id in pairs(knownIds) do ids[id] = true end
    local f = AB.folder()
    if f then
        local function consider(c)
            if AB.ownerIsMe(c) == false then return end
            local id = AB.idOf(c)
            if type(id) == "number" then
                if AB.ready(c) then ids[id] = true else skip[id] = true end
            end
        end
        for _, c in ipairs(f:GetChildren()) do
            consider(c)
            if c:IsA("Model") then
                for _, d in ipairs(c:GetChildren()) do
                    if d:IsA("Model") then consider(d) end
                end
            end
        end
    end
    return ids, skip
end

function AB.judge(ok, res)
    if not ok then return "fail" end
    if res == nil then return "unknown" end
    if res == false then return "fail" end
    if type(res) == "string" then
        local l = string.lower(res)
        for _, w in ipairs(FAIL_WORDS) do
            if string.find(l, w, 1, true) then return "fail" end
        end
    end
    if type(res) == "table" and (res.Success == false or res.success == false or res.Error or res.error) then
        return "fail"
    end
    return "ok"
end

-- Ability dinyalakan begitu cooldown habis: setelah berhasil, skrip mempelajari lama cooldown
-- tiap tower, lalu mencoba lagi sedikit sebelum cooldown selesai (tiap 0.5 detik sampai berhasil).
task.spawn(function()
    while alive do
        task.wait(math.clamp(tonumber(CONFIG.AbilityInterval) or 0.3, 0.2, 30))
        if settings.autoAbility and inMatch and not matchOver and not recording then
            local rem = R.Action
            if rem then
                local ids, skip = AB.collect()
                for id in pairs(ids) do
                    if not (alive and settings.autoAbility) then break end
                    local now = tick()
                    local st = abilityState[id]
                    if not st then st = { next = 0, fails = 0, succ = 0 } abilityState[id] = st end
                    if not skip[id] and now >= st.next then
                        local ok, res = pcall(function() return rem:InvokeServer("Ability", id) end)
                        dbg("ability", ok and res or "error")
                        local j = AB.judge(ok, res)
                        now = tick()
                        if j == "ok" then
                            if st.last then
                                local gap = now - st.last
                                if gap >= 2 then st.cd = st.cd and math.min(st.cd, gap) or gap end
                            end
                            st.last, st.fails, st.succ = now, 0, st.succ + 1
                            st.next = now + (st.cd and math.max(st.cd - 0.5, 1) or 2)
                            if now - (st.said or 0) > 10 then
                                st.said = now
                                say("Ability #" .. tostring(id), COL.play)
                            end
                        elseif j == "unknown" then
                            st.next = now + (st.cd or 4)
                        else
                            st.fails = st.fails + 1
                            if st.succ > 0 then
                                st.next = now + 0.5                 -- masih cooldown: coba lagi sebentar lagi
                            elseif st.fails >= 8 then
                                st.next = now + CONFIG.AbilityNoneRetry   -- kemungkinan tower tanpa ability
                            else
                                st.next = now + 1
                            end
                        end
                        task.wait(0.05)
                    end
                end
            end
        end
    end
end)

----------------------------------------------------------------
-- AUTO GACHA CRATE: Crate:InvokeServer("Open", namaCrate, jumlah)
----------------------------------------------------------------
task.spawn(function()
    local lastRes, fails, warned = nil, 0, false
    while alive do
        if settings.autoCrate then
            local rem = R.Crate
            if rem then
                warned = false
                local name = tostring(settings.crateName or "WoodenCrate")
                local amount = math.max(1, math.floor(tonumber(settings.crateAmount) or 1))
                local ok, res = pcall(function() return rem:InvokeServer("Open", name, amount) end)
                dbg("crate", ok and res or "error")
                local j = AB.judge(ok, res)
                local shown = ok and (type(res) == "table" and "tabel" or tostring(res)) or "error"
                if shown ~= lastRes then
                    lastRes = shown
                    say(string.format("Crate %s x%d: %s", name, amount, j == "fail" and shown or "OK"),
                        j == "fail" and COL.warn or COL.ok)
                end
                local delay = math.clamp(tonumber(settings.crateDelay) or 1.5, 0.3, 60)
                if j == "fail" then
                    fails = fails + 1
                    task.wait(math.min(20, delay + fails * 2))   -- kemungkinan currency habis: jangan spam
                else
                    fails = 0
                    STAT.crate = STAT.crate + amount
                    task.wait(delay)
                end
            else
                if not warned then
                    warned = true
                    say("Remote Crate tidak ketemu", COL.bad)
                end
                task.wait(3)
            end
        else
            lastRes, fails = nil, 0
            task.wait(0.5)
        end
    end
end)

----------------------------------------------------------------
-- CLEANUP
----------------------------------------------------------------
env.__ShikiHubCleanup = function()
    alive = false
    recording, playing = false, false
    if Shared then Shared.recording = false Shared.handlers = {} end
    if afkConn then pcall(function() afkConn:Disconnect() end) afkConn = nil end
    for _, c in ipairs(connections) do pcall(function() c:Disconnect() end) end
    pcall(function() gui:Destroy() end)
end

----------------------------------------------------------------
-- STARTUP
----------------------------------------------------------------
task.spawn(function()
    say("ShikiHub siap", COL.wave)

    task.spawn(function()
        while alive do
            task.wait(0.5)
            if logDirty then flushLog() end
        end
    end)

    loadSettings()

    for name in pairs(settings.deleted) do
        local p = macroPath(name)
        if isfile and isfile(p) and delfile then pcall(delfile, p) end
        if not (isfile and isfile(p)) then settings.deleted[name] = nil end
    end
    if settings.selected and settings.deleted[settings.selected] then
        settings.selected = nil
    end
    saveSettings()

    UI.refreshAll()
    setAntiAfk(settings.antiAfk)

    if settings.selected then
        local d = readMacro(settings.selected)
        if d then
            steps = d
            activeName, selectedName = settings.selected, settings.selected
            nameBox.Text = settings.selected
            log("Makro aktif: " .. settings.selected .. " (" .. #steps .. " step)", COL.ok)
        else
            log("Makro '" .. tostring(settings.selected) .. "' tidak ditemukan.", COL.bad)
            settings.selected = nil
            saveSettings()
        end
    end
    refreshList()
    refreshButtons()
    if CONFIG.Diagnosis then
        pcall(monitorAfkRemotes)
        pcall(watchServerEvents)
        pcall(findAfkParts)
        pcall(watchPlayerAfk)
        pcall(watchExtra)
    end
    log("ShikiHub v1.0 (NBTD 2) siap. IdMode=" .. CONFIG.IdMode
        .. (settings.antiAfk and " | Anti AFK ON." or ""), COL.ok)

    task.wait(3)
    if not alive then return end
    if settings.autoSpeed > 0 then applySpeed() end
    scheduleVote()
    if settings.autoPlay and #steps > 0 and not recording then
        for _ = 1, 10 do
            if not scanEndUI().ended then break end
            task.wait(1)
        end
        if alive and not matchOver and R.Place then
            log("Auto Play makro: " .. tostring(activeName), COL.ok)
            startPlay()
        end
    end
end)
