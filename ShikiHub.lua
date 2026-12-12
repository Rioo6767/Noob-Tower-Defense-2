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
        Match    = nil,  -- remote Again/replay
        Vote     = nil,  -- remote vote difficulty
        Summon   = nil,  -- remote summon
    },

    -- "stable": nomor tower tetap (tower ke-2 selalu 2, walau tower 1 dijual)
    -- "shift" : nomor bergeser (jual tower 1 -> tower 2 jadi 1)
    -- Tes: place 3 tower, jual yang pertama, lalu jual yang ketiga.
    -- Kalau lognya "Sell, 3" = stable; kalau "Sell, 2" = shift.
    IdMode = "stable",

    TreatNilAsSuccess = false, -- true jika server tidak mengembalikan apa-apa saat sukses
    MaxTries     = 80,         -- batas percobaan upgrade/sell (place tanpa batas, menunggu cash)
    DebugResults = 6,          -- tampilkan hasil mentah N panggilan pertama per jenis

    SummonAmount = 10,
    SummonDelay  = 1.5,
    SkipInterval = 3,
    MatchArg     = "Again",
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
local runToken = 0
local steps = {}
local owned, placedCount = {}, 0   -- id logis tower yang sedang ada, dan jumlah place sejak awal match
local activeName, selectedName = nil, nil
local settings = {
    selected = nil, autoPlay = false, autoReplay = false, autoStart = false,
    autoSpeed = 0, autoVote = false, difficulty = "Medium",
    antiAfk = false, autoSummon = false,
    autoSkip = false, sellAll = false, sellWave = 101,
    deleted = {},
}
local DIFFS = {"Easy", "Medium", "Hard", "Insane", "Nightmare"}

----------------------------------------------------------------
-- UI
----------------------------------------------------------------
local C = {
    red   = Color3.fromRGB(200, 55, 55),
    green = Color3.fromRGB(45, 160, 90),
    gray  = Color3.fromRGB(70, 75, 92),
    blue  = Color3.fromRGB(55, 105, 200),
    dark  = Color3.fromRGB(24, 26, 33),
}
local COL = {
    ok   = Color3.fromRGB(110, 230, 150),
    bad  = Color3.fromRGB(255, 120, 120),
    warn = Color3.fromRGB(255, 205, 100),
}

local function mk(class, props, parent)
    local o = Instance.new(class)
    for k, v in pairs(props) do o[k] = v end
    if parent then o.Parent = parent end
    return o
end
local function corner(o, r)
    mk("UICorner", { CornerRadius = UDim.new(0, r or 6) }, o)
end
local function btn(parent, text, x, y, w, h, color, size)
    local b = mk("TextButton", {
        Position = UDim2.new(0, x, 0, y), Size = UDim2.new(0, w, 0, h),
        BackgroundColor3 = color, Text = text, TextColor3 = Color3.new(1, 1, 1),
        Font = Enum.Font.GothamBold, TextSize = size or 13, BorderSizePixel = 0,
    }, parent)
    corner(b, 6)
    return b
end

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

local FULL_H = 404
local main = mk("Frame", {
    Name = "Main", Size = UDim2.new(0, 300, 0, FULL_H), Position = UDim2.new(0, 10, 0.12, 0),
    BackgroundColor3 = C.dark, BorderSizePixel = 0,
}, gui)
corner(main, 8)

local title = mk("Frame", {
    Size = UDim2.new(1, 0, 0, 28), BackgroundColor3 = Color3.fromRGB(38, 42, 54), BorderSizePixel = 0,
}, main)
corner(title, 8)
mk("TextLabel", {
    Size = UDim2.new(1, -40, 1, 0), Position = UDim2.new(0, 10, 0, 0), BackgroundTransparency = 1,
    Text = "ShikiHub v1.0 | NBTD 2", TextXAlignment = Enum.TextXAlignment.Left,
    TextColor3 = Color3.fromRGB(235, 235, 245), Font = Enum.Font.GothamBold, TextSize = 14,
}, title)
local minBtn = btn(title, "–", 268, 3, 28, 22, C.gray, 16)

local body = mk("Frame", {
    Position = UDim2.new(0, 0, 0, 28), Size = UDim2.new(1, 0, 1, -28), BackgroundTransparency = 1,
}, main)

local tabMacro = btn(body, "Macro", 8, 2, 140, 22, C.blue, 12)
local tabAuto  = btn(body, "Auto", 152, 2, 140, 22, C.gray, 12)

local info = mk("TextLabel", {
    Position = UDim2.new(0, 8, 0, 26), Size = UDim2.new(0, 222, 0, 18), BackgroundTransparency = 1,
    TextXAlignment = Enum.TextXAlignment.Left, TextColor3 = Color3.fromRGB(190, 200, 225),
    Font = Enum.Font.Code, TextSize = 11, Text = "Wave - | Cash - | x1",
}, body)
local copyBtn = btn(body, "Copy Log", 234, 26, 58, 18, C.gray, 10)

local pageMacro = mk("Frame", {
    Position = UDim2.new(0, 0, 0, 46), Size = UDim2.new(1, 0, 0, 326), BackgroundTransparency = 1,
}, body)
local pageAuto = mk("Frame", {
    Position = UDim2.new(0, 0, 0, 46), Size = UDim2.new(1, 0, 0, 326), BackgroundTransparency = 1,
    Visible = false,
}, body)

tabMacro.MouseButton1Click:Connect(function()
    pageMacro.Visible, pageAuto.Visible = true, false
    tabMacro.BackgroundColor3, tabAuto.BackgroundColor3 = C.blue, C.gray
end)
tabAuto.MouseButton1Click:Connect(function()
    pageMacro.Visible, pageAuto.Visible = false, true
    tabMacro.BackgroundColor3, tabAuto.BackgroundColor3 = C.gray, C.blue
end)

-- Halaman Macro
local recBtn  = btn(pageMacro, "● Record", 8, 0, 138, 32, C.red, 14)
local playBtn = btn(pageMacro, "▶ Play", 154, 0, 138, 32, C.green, 14)
local nameBox = mk("TextBox", {
    Position = UDim2.new(0, 8, 0, 38), Size = UDim2.new(0, 112, 0, 24),
    BackgroundColor3 = Color3.fromRGB(14, 15, 20), TextColor3 = Color3.new(1, 1, 1),
    PlaceholderText = "nama makro", PlaceholderColor3 = Color3.fromRGB(120, 125, 140),
    Text = "", Font = Enum.Font.Code, TextSize = 12, ClearTextOnFocus = false, BorderSizePixel = 0,
}, pageMacro)
corner(nameBox, 6)
local saveBtn = btn(pageMacro, "Save", 124, 38, 52, 24, C.blue, 12)
local loadBtn = btn(pageMacro, "Load", 180, 38, 52, 24, C.green, 12)
local delBtn  = btn(pageMacro, "Del", 236, 38, 56, 24, C.red, 12)

local listFrame = mk("ScrollingFrame", {
    Position = UDim2.new(0, 8, 0, 66), Size = UDim2.new(0, 284, 0, 60),
    BackgroundColor3 = Color3.fromRGB(14, 15, 20), BorderSizePixel = 0, ScrollBarThickness = 3,
    CanvasSize = UDim2.new(0, 0, 0, 0), AutomaticCanvasSize = Enum.AutomaticSize.Y,
}, pageMacro)
corner(listFrame, 6)
mk("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 2) }, listFrame)

local console = mk("ScrollingFrame", {
    Position = UDim2.new(0, 8, 0, 130), Size = UDim2.new(0, 284, 0, 160),
    BackgroundColor3 = Color3.fromRGB(14, 15, 20), BorderSizePixel = 0, ScrollBarThickness = 4,
    CanvasSize = UDim2.new(0, 0, 0, 0), AutomaticCanvasSize = Enum.AutomaticSize.Y,
}, pageMacro)
corner(console, 6)
mk("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 1) }, console)

local lineOrder = 0
local function renderLine(text, color)
    lineOrder = lineOrder + 1
    mk("TextLabel", {
        LayoutOrder = lineOrder, Size = UDim2.new(1, -6, 0, 0), AutomaticSize = Enum.AutomaticSize.Y,
        BackgroundTransparency = 1, TextWrapped = true, TextXAlignment = Enum.TextXAlignment.Left,
        TextYAlignment = Enum.TextYAlignment.Top, Font = Enum.Font.Code, TextSize = 11,
        TextColor3 = color or Color3.fromRGB(210, 215, 230), Text = text,
    }, console)
    local labels = {}
    for _, k in ipairs(console:GetChildren()) do
        if k:IsA("TextLabel") then table.insert(labels, k) end
    end
    if #labels > 100 then labels[1]:Destroy() end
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

-- Log juga disimpan ke file (untuk diagnosis setelah teleport)
local logBuf, logDirty = {}, false
local function flushLog()
    if writefile then
        pcall(function() writefile(CONFIG.LogFile, table.concat(logBuf, "\n")) end)
    end
    logDirty = false
end
local function log(msg, color)
    local line = string.format("[W%s %.1fs $%s] %s",
        tostring(state.wave), state.waveTime, fmtCash(state.cash), tostring(msg))
    print("[ShikiHub] " .. line)
    addLine(line, color)
    table.insert(logBuf, os.date("%H:%M:%S") .. " " .. line)
    if #logBuf > 120 then table.remove(logBuf, 1) end
    logDirty = true
end

-- Baca log sesi sebelumnya SEKARANG (sebelum tertimpa)
local prevLog
if isfile and readfile then
    pcall(function()
        if isfile(CONFIG.LogFile) then prevLog = readfile(CONFIG.LogFile) end
    end)
end

copyBtn.MouseButton1Click:Connect(function()
    local txt = ""
    if prevLog and #prevLog > 0 then
        txt = "== SESI SEBELUMNYA ==\n" .. prevLog .. "\n"
    end
    txt = txt .. "== SESI INI ==\n" .. table.concat(logBuf, "\n")
    local ok = false
    if setclipboard then ok = pcall(setclipboard, txt)
    elseif toclipboard then ok = pcall(toclipboard, txt) end
    log(ok and "Log disalin ke clipboard." or "Executor tidak support clipboard.", ok and COL.ok or COL.bad)
end)

local minimized = false
minBtn.MouseButton1Click:Connect(function()
    minimized = not minimized
    body.Visible = not minimized
    main.Size = minimized and UDim2.new(0, 170, 0, 28) or UDim2.new(0, 300, 0, FULL_H)
    minBtn.Text = minimized and "+" or "–"
end)

-- Drag hanya dari title bar
do
    local dragging, dragStart, startPos
    track(title.InputBegan:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1
        or input.UserInputType == Enum.UserInputType.Touch then
            dragging, dragStart, startPos = true, input.Position, main.Position
            input.Changed:Connect(function()
                if input.UserInputState == Enum.UserInputState.End then dragging = false end
            end)
        end
    end))
    track(UserInputService.InputChanged:Connect(function(input)
        if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement
        or input.UserInputType == Enum.UserInputType.Touch) then
            local d = input.Position - dragStart
            main.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + d.X,
                                      startPos.Y.Scale, startPos.Y.Offset + d.Y)
        end
    end))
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

local function saveSettings()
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

local nameBoxRef = nameBox
local function refreshList()
    for _, c in ipairs(listFrame:GetChildren()) do
        if c:IsA("TextButton") then c:Destroy() end
    end
    for i, n in ipairs(listMacros()) do
        local b = mk("TextButton", {
            LayoutOrder = i, Size = UDim2.new(1, -6, 0, 20),
            BackgroundColor3 = (n == selectedName) and C.blue or C.gray,
            Text = ((n == activeName) and "✔ " or "") .. n,
            TextColor3 = Color3.new(1, 1, 1), Font = Enum.Font.Code, TextSize = 12,
            TextXAlignment = Enum.TextXAlignment.Left, BorderSizePixel = 0,
        }, listFrame)
        corner(b, 4)
        b.MouseButton1Click:Connect(function()
            selectedName = n
            nameBoxRef.Text = n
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
            id, tostring(slot), pos.X, pos.Y, pos.Z, tostring(wave), t), COL.ok)
    end
end

-- TowerAction:InvokeServer("Upgrade"|"Sell"|"Target", nomorTower)
local function onAction(args, res, wave, t, mine)
    if mine and (playing or sellRunning) then return end
    local act, n = args[1], args[2]
    if type(act) ~= "string" then return end
    act = string.lower(act)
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
        log(string.format("RECORD %s #%d | wave %s t=%.1fs", act, id, tostring(wave), t), COL.ok)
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
    log("RECORD dimulai (place/upgrade/sell/target). Mulai dari match baru supaya nomor tower cocok.", COL.ok)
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
        log("RECORD selesai. " .. #steps .. " step disimpan sebagai '" .. name .. "'.", COL.ok)
    else
        log("RECORD selesai. " .. #steps .. " step (belum tersimpan, tekan Save).", COL.warn)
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

local function stopPlay(silent)
    local was = playing
    playing = false
    runToken = runToken + 1
    refreshButtons()
    if was and not silent then log("PLAY dihentikan.", COL.warn) end
end

local function startPlay()
    if #steps == 0 then log("Belum ada makro (Record atau Load dulu).", COL.bad) return end
    if not R.Place then
        log("Bukan di dalam match (remote PlaceTower tidak ada), makro tidak dijalankan.", COL.warn)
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
    log("PLAY mulai, " .. #steps .. " step.", COL.ok)

    task.spawn(function()
        for i, s in ipairs(steps) do
            if not active(tok) then break end
            local reached = waitFor(tok, function()
                return state.wave > s.wave or (state.wave == s.wave and state.waveTime >= s.t)
            end)
            if not reached then break end

            humanGap()
            if not active(tok) then break end

            log(string.format("Step %d/%d: %s (rekaman wave %s t=%.1fs)",
                i, #steps, describe(s), tostring(s.wave), s.t))

            if s.type == "place" then
                local pos = Vector3.new(s.x, s.y, s.z)
                local tries = 0
                local ok = retryInvoke(tok, "Place #" .. s.id, function()
                    local rem = R.Place
                    if not rem then return false end
                    tries = tries + 1
                    local p = pos
                    if CONFIG.PosJitter > 0 and tries <= 2 then
                        local j = CONFIG.PosJitter
                        p = Vector3.new(pos.X + (math.random() * 2 - 1) * j, pos.Y,
                                        pos.Z + (math.random() * 2 - 1) * j)
                    end
                    return rem:InvokeServer(s.slot, p)
                end)
                if ok then
                    table.insert(owned, s.id)
                    placedCount = math.max(placedCount, s.id)
                    log("OK " .. describe(s), COL.ok)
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
                        log("OK " .. describe(s), COL.ok)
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
                    log("OK " .. describe(s), COL.ok)
                end
            end
        end

        if tok == runToken and playing then
            playing = false
            refreshButtons()
            log("PLAY selesai.", COL.ok)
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
        if alive and settings.autoVote and not matchOver then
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
    state.remoteSpeed = nil
    if settings.autoSpeed > 0 then task.delay(2, applySpeed) end
    scheduleVote()
    if settings.autoPlay and #steps > 0 and not recording then
        stopPlay(true)
        task.delay(0.5, function() if alive and not recording then startPlay() end end)
    end
end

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
            log("Wave berganti -> " .. tostring(w))
            if w < oldW and w <= 1 then task.spawn(onNewMatch) end
        end

        info.Text = string.format("W%s | $%s | x%s%s | %s%s",
            tostring(state.wave), fmtCash(state.cash), tostring(state.speed),
            type(speedMode) == "number" and "(m)" or "", activeName or "-",
            matchOver and " | END" or "")
        task.wait(0.1)
    end
end)

----------------------------------------------------------------
-- TOMBOL MACRO
----------------------------------------------------------------
recBtn.MouseButton1Click:Connect(function()
    if playing then log("Stop Play dulu.", COL.warn) return end
    if recording then stopRecord() else startRecord() end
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
        task.delay(3, function() delBtn.Text = "Del" end)
        return
    end
    delArm = 0
    delBtn.Text = "Del"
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
-- HALAMAN AUTO (toggle)
----------------------------------------------------------------
local function makeToggle(label, x, y, w, onChange)
    local b = btn(pageAuto, label, x, y, w, 28, C.gray, 12)
    local on = false
    local function set(v, silent)
        on = v and true or false
        b.Text = label .. ": " .. (on and "ON" or "OFF")
        b.BackgroundColor3 = on and C.green or C.gray
        if not silent and onChange then onChange(on) end
    end
    b.MouseButton1Click:Connect(function() set(not on) end)
    set(false, true)
    return set
end

local setSpeed2, setSpeed3

local setAutoPlay = makeToggle("Auto Play Makro", 8, 0, 284, function(v)
    settings.autoPlay = v saveSettings()
    log("Auto Play makro: " .. (v and "ON" or "OFF"), COL.warn)
end)
local setAutoReplay = makeToggle("Auto Replay", 8, 32, 284, function(v)
    settings.autoReplay = v saveSettings()
    log("Auto Replay: " .. (v and "ON" or "OFF"), COL.warn)
end)
local setAutoStart = makeToggle("Auto Start", 8, 64, 170, function(v)
    settings.autoStart = v saveSettings()
    log("Auto Start (Play dari lobby): " .. (v and "ON" or "OFF"), COL.warn)
end)
local playNowBtn = btn(pageAuto, "Play Now", 182, 64, 110, 28, C.blue, 12)
playNowBtn.MouseButton1Click:Connect(function() sendStart(true) end)

setSpeed2 = makeToggle("Auto Speed x2", 8, 96, 284, function(v)
    if v then
        settings.autoSpeed = 2
        setSpeed3(false, true)
        applySpeed()
    elseif settings.autoSpeed == 2 then
        settings.autoSpeed = 0
    end
    saveSettings()
end)
setSpeed3 = makeToggle("Auto Speed x3", 8, 128, 284, function(v)
    if v then
        settings.autoSpeed = 3
        setSpeed2(false, true)
        applySpeed()
    elseif settings.autoSpeed == 3 then
        settings.autoSpeed = 0
    end
    saveSettings()
end)
local setAutoVote = makeToggle("Auto Vote", 8, 160, 170, function(v)
    settings.autoVote = v saveSettings()
    if v then scheduleVote() end
end)
local diffBtn = btn(pageAuto, "Diff: Medium", 182, 160, 110, 28, C.blue, 12)
diffBtn.MouseButton1Click:Connect(function()
    local idx = 1
    for i, d in ipairs(DIFFS) do if d == settings.difficulty then idx = i end end
    settings.difficulty = DIFFS[(idx % #DIFFS) + 1]
    diffBtn.Text = "Diff: " .. settings.difficulty
    saveSettings()
end)
local setAntiAfkToggle = makeToggle("Anti AFK", 8, 192, 138, function(v)
    settings.antiAfk = v
    setAntiAfk(v)
    saveSettings()
    log("Anti AFK: " .. (v and "ON" or "OFF"), COL.warn)
end)
local setAutoSummon = makeToggle("Summon x" .. CONFIG.SummonAmount, 154, 192, 138, function(v)
    settings.autoSummon = v
    saveSettings()
    log("Auto Summon x" .. CONFIG.SummonAmount .. ": " .. (v and "ON" or "OFF"), COL.warn)
end)
local sellBox
local setSellAll = makeToggle("Sell All @Wave", 8, 224, 170, function(v)
    settings.sellAll = v
    saveSettings()
    log("Sell All @Wave " .. tostring(settings.sellWave) .. ": " .. (v and "ON" or "OFF"), COL.warn)
end)
sellBox = mk("TextBox", {
    Position = UDim2.new(0, 182, 0, 224), Size = UDim2.new(0, 110, 0, 28),
    BackgroundColor3 = Color3.fromRGB(14, 15, 20), TextColor3 = Color3.new(1, 1, 1),
    PlaceholderText = "wave", PlaceholderColor3 = Color3.fromRGB(120, 125, 140),
    Text = tostring(settings.sellWave), Font = Enum.Font.Code, TextSize = 13,
    ClearTextOnFocus = false, BorderSizePixel = 0,
}, pageAuto)
corner(sellBox, 6)
sellBox.FocusLost:Connect(function()
    local n = math.floor(tonumber(sellBox.Text) or 0)
    if n >= 2 then
        settings.sellWave = n
        saveSettings()
        log("Target wave sell all: " .. n, COL.ok)
    else
        log("Wave tidak valid (minimal 2).", COL.bad)
    end
    sellBox.Text = tostring(settings.sellWave)
end)
local speedModeBtn = btn(pageAuto, "Hitung speed: Auto", 8, 256, 284, 28, C.gray, 12)
local setAutoSkip = makeToggle("Auto Vote Skip", 8, 288, 284, function(v)
    settings.autoSkip = v
    saveSettings()
    log("Auto Vote Skip: " .. (v and "ON" or "OFF"), COL.warn)
end)
speedModeBtn.MouseButton1Click:Connect(function()
    if speedMode == "auto" then speedMode = 1
    elseif speedMode == 1 then speedMode = 2
    elseif speedMode == 2 then speedMode = 3
    else speedMode = "auto" end
    speedModeBtn.Text = "Hitung speed: " .. (speedMode == "auto" and "Auto" or ("x" .. speedMode))
    log("Mode hitung speed: " .. tostring(speedMode))
end)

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
        and (state.wave or 0) < 1 then
            local r = scanEndUI()
            if not r.ended then sendStart(false) end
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
    log("Sell all: " .. total .. " tower dijual...", COL.warn)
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
    log(string.format("Sell all selesai: %d/%d terjual, sisa %d.", sold, total, #owned),
        #owned == 0 and COL.ok or COL.warn)
end

local sellArmed = true
task.spawn(function()
    while alive do
        task.wait(1)
        local target = tonumber(settings.sellWave) or 101
        local w = state.wave
        if w < target then
            sellArmed = true
        elseif settings.sellAll and sellArmed and not matchOver and not recording then
            sellArmed = false
            log("Wave " .. tostring(w) .. " tercapai (target " .. target .. "), sell all tower.", COL.warn)
            if playing then stopPlay(true) end
            sellRunning = true
            pcall(sellAllTowers)
            sellRunning = false
        end
    end
end)

----------------------------------------------------------------
-- AUTO VOTE SKIP: SkipVote:InvokeServer("Vote", true)
----------------------------------------------------------------
task.spawn(function()
    local lastWave, warned = nil, false
    while alive do
        if settings.autoSkip and not matchOver and not recording then
            local rem = R.Skip
            if rem then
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
    if prevLog and #prevLog > 0 then
        local lines = {}
        for l in prevLog:gmatch("[^\n]+") do table.insert(lines, l) end
        addLine("== Log sesi sebelumnya (" .. math.min(25, #lines) .. " baris terakhir) ==", COL.warn)
        for i = math.max(1, #lines - 24), #lines do
            addLine(lines[i], Color3.fromRGB(150, 155, 170))
        end
        addLine("== Akhir log sesi sebelumnya (tekan Copy Log untuk menyalin semua) ==", COL.warn)
    end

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

    setAutoPlay(settings.autoPlay, true)
    setAutoReplay(settings.autoReplay, true)
    setAutoStart(settings.autoStart, true)
    setSpeed2(settings.autoSpeed == 2, true)
    setSpeed3(settings.autoSpeed == 3, true)
    setAutoVote(settings.autoVote, true)
    setAntiAfkToggle(settings.antiAfk, true)
    setAntiAfk(settings.antiAfk)
    setAutoSummon(settings.autoSummon, true)
    setAutoSkip(settings.autoSkip, true)
    setSellAll(settings.sellAll, true)
    sellBox.Text = tostring(settings.sellWave)
    diffBtn.Text = "Diff: " .. tostring(settings.difficulty)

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
    pcall(monitorAfkRemotes)
    pcall(watchServerEvents)
    pcall(findAfkParts)
    pcall(watchPlayerAfk)
    pcall(watchExtra)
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
