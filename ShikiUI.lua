--[[
    ShikiUI v1.0 - library UI minimalis untuk Roblox (Delta/Mobile)
    Gaya   : charcoal gelap, aksen putih/abu, sudut sedikit membulat, animasi halus, tanpa ornamen.
    Font   : Gotham (bawaan Roblox). Tidak memakai emoji; ikon bisa ditambahkan lewat teks sendiri.

    Contoh:
        local Lib = loadstring(readfile("ShikiUI.lua"))()
        local Win = Lib.new({
            Gui = screenGui, Title = "ShikiHub", Subtitle = "Noob Tower Defense 2",
            Logo = assetId (opsional), OnClose = function() end,
        })
        local Tab = Win:AddTab("Macro", 1)
        Tab:AddSection("Rekaman")
        local tg = Tab:AddToggle({ Name = "Auto Play", Description = "opsional", Default = false,
                                   Callback = function(v) end })          -- tg.Set(v, silent), tg.Get()
        Tab:AddInput({ Name = "Jarak", Numeric = true, Min = 3, Max = 100, Integer = true, Default = 12,
                       Callback = function(v) end })                      -- input.Set(v, silent), input.Box
        Tab:AddDropdown({ Name = "Speed", Options = { 0, 2, 3 }, Default = 0,
                          Format = function(v) return v == 0 and "Off" or "x" .. v end, Callback = function(v) end })
        Tab:AddButtons({ { Text = "Record", Style = "danger" }, { Text = "Play", Style = "primary" } })
        Tab:AddParagraph({ Title = "Catatan", Content = "teks panjang..." })
        Tab:AddInfo({ Name = "Wave", Value = function() return 5 end })    -- nilai diperbarui otomatis
        local log = Tab:AddLog({ Height = 140 }); log.Add("teks", Color3.new(1, 1, 1))
        Win:Select("Macro"); Win:Notify({ Title = "Halo", Content = "UI siap" }); Win:Destroy()
]]
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local Lib = {}
Lib.__index = Lib
local Tab = {}
Tab.__index = Tab

Lib.Theme = {
    Window    = Color3.fromRGB(23, 23, 25),
    Panel     = Color3.fromRGB(31, 31, 34),
    Card      = Color3.fromRGB(42, 42, 46),
    CardHover = Color3.fromRGB(50, 50, 55),
    Field     = Color3.fromRGB(26, 26, 29),
    Stroke    = Color3.fromRGB(68, 68, 75),
    Text      = Color3.fromRGB(240, 240, 243),
    Sub       = Color3.fromRGB(148, 148, 157),
    Accent    = Color3.fromRGB(236, 236, 240),
    AccentText = Color3.fromRGB(22, 22, 24),
    Off       = Color3.fromRGB(76, 76, 83),
    Danger    = Color3.fromRGB(222, 98, 98),
}
Lib.Font = {}
pcall(function()
    Lib.Font.R = Font.fromEnum(Enum.Font.Gotham)
    Lib.Font.M = Font.fromEnum(Enum.Font.GothamMedium)
    Lib.Font.B = Font.fromEnum(Enum.Font.GothamBold)
end)
Lib.Fast = TweenInfo.new(0.16, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)
Lib.Slow = TweenInfo.new(0.3, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)

-- ---------- util ----------
local function tw(o, props, info)
    pcall(function() TweenService:Create(o, info or Lib.Fast, props):Play() end)
end

local function new(class, props, parent)
    props = props or {}
    local o = Instance.new(class)
    for k, v in pairs(props) do o[k] = v end
    if o:IsA("GuiObject") then o.BorderSizePixel = 0 end
    if o:IsA("GuiButton") then o.AutoButtonColor = false end
    if props.FontFace == nil and Lib.Font.M
    and (o:IsA("TextLabel") or o:IsA("TextButton") or o:IsA("TextBox")) then
        pcall(function() o.FontFace = Lib.Font.M end)
    end
    if parent then o.Parent = parent end
    return o
end

local function corner(o, r) return new("UICorner", { CornerRadius = UDim.new(0, r or 8) }, o) end
local function stroke(o, color, tr)
    return new("UIStroke", {
        ApplyStrokeMode = Enum.ApplyStrokeMode.Border, Color = color or Lib.Theme.Stroke,
        Transparency = tr or 0.5, Thickness = 1,
    }, o)
end
local function text(parent, props)
    props.BackgroundTransparency = 1
    props.TextColor3 = props.TextColor3 or Lib.Theme.Text
    props.TextSize = props.TextSize or 13
    props.TextXAlignment = props.TextXAlignment or Enum.TextXAlignment.Left
    return new("TextLabel", props, parent)
end

Lib.Create, Lib.Round, Lib.Outline, Lib.Tween = new, corner, stroke, tw

function Lib:_drag(handle, target, onTap)
    local dragging, startIn, startPos, moved = false, nil, nil, false
    handle.InputBegan:Connect(function(i)
        if i.UserInputType == Enum.UserInputType.Touch or i.UserInputType == Enum.UserInputType.MouseButton1 then
            dragging, moved, startIn, startPos = true, false, i.Position, target.Position
            i.Changed:Connect(function()
                if i.UserInputState == Enum.UserInputState.End then
                    dragging = false
                    if not moved and onTap then onTap() end
                end
            end)
        end
    end)
    self.conns[#self.conns + 1] = UserInputService.InputChanged:Connect(function(i)
        if dragging and (i.UserInputType == Enum.UserInputType.Touch or i.UserInputType == Enum.UserInputType.MouseMovement) then
            local d = i.Position - startIn
            if d.Magnitude > 6 then moved = true end
            if moved then
                target.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + d.X,
                                            startPos.Y.Scale, startPos.Y.Offset + d.Y)
            end
        end
    end)
end

-- ---------- window ----------
function Lib.new(opts)
    opts = opts or {}
    local T = Lib.Theme
    local self = setmetatable({ tabs = {}, conns = {}, binds = {}, Options = opts, Alive = true }, Lib)
    local W, H = opts.Width or 560, opts.Height or 340
    local gui = opts.Gui

    local root = new("Frame", {
        Name = "ShikiUI", AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5),
        Size = UDim2.fromOffset(W, H), BackgroundColor3 = T.Window, Active = true,
    }, gui)
    corner(root, 10)
    stroke(root, T.Stroke, 0.55)
    local cam = workspace.CurrentCamera
    local vp = cam and cam.ViewportSize or Vector2.new(800, 400)
    local fit = math.max(0.5, math.min(1, (vp.X - 16) / W, (vp.Y - 16) / H))
    local scale = new("UIScale", { Scale = fit * 0.94 }, root)
    tw(scale, { Scale = fit }, Lib.Slow)
    self.Root, self.Scale, self.Fit = root, scale, fit

    -- header
    local header = new("Frame", { Size = UDim2.new(1, 0, 0, 48), BackgroundTransparency = 1, Active = true }, root)
    local x = 14
    if opts.Logo then
        new("ImageLabel", {
            Position = UDim2.fromOffset(10, 4), Size = UDim2.fromOffset(51, 40), BackgroundTransparency = 1,
            Image = opts.Logo, ScaleType = Enum.ScaleType.Fit,
        }, header)
        x = 68
    end
    self.TitleLabel = text(header, {
        Position = UDim2.fromOffset(x, 7), Size = UDim2.new(1, -(x + 100), 0, 18), Text = opts.Title or "Window",
        TextSize = 15, FontFace = Lib.Font.B,
    })
    self.SubLabel = text(header, {
        Position = UDim2.fromOffset(x, 26), Size = UDim2.new(1, -(x + 100), 0, 14), Text = opts.Subtitle or "",
        TextSize = 10, TextColor3 = T.Sub, FontFace = Lib.Font.R,
    })
    local function hbtn(txt, xoff)
        local b = new("TextButton", {
            AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, xoff, 0.5, 0), Size = UDim2.fromOffset(30, 30),
            BackgroundTransparency = 1, Text = txt, TextColor3 = T.Sub, TextSize = 14,
        }, header)
        b.MouseEnter:Connect(function() tw(b, { TextColor3 = T.Text }) end)
        b.MouseLeave:Connect(function() tw(b, { TextColor3 = T.Sub }) end)
        return b
    end
    local minB, closeB = hbtn("—", -46), hbtn("✕", -12)
    new("Frame", { Position = UDim2.fromOffset(0, 48), Size = UDim2.new(1, 0, 0, 1), BackgroundColor3 = T.Stroke, BackgroundTransparency = 0.6 }, root)
    self:_drag(header, root)

    -- tombol mini (saat window disembunyikan)
    local mini = new("TextButton", {
        Position = UDim2.fromOffset(12, 70), Size = UDim2.fromOffset(52, 52), BackgroundColor3 = T.Window,
        Text = opts.Logo and "" or string.sub(opts.Title or "S", 1, 1), TextColor3 = T.Text, TextSize = 18,
        FontFace = Lib.Font.B, Visible = false,
    }, gui)
    corner(mini, 12)
    stroke(mini, T.Stroke, 0.35)
    if opts.Logo then
        new("ImageLabel", {
            AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.fromOffset(44, 44),
            BackgroundTransparency = 1, Image = opts.Logo, ScaleType = Enum.ScaleType.Fit,
        }, mini)
    end
    self.Mini = mini
    function self:Show()
        root.Visible, mini.Visible = true, false
        scale.Scale = fit * 0.94
        tw(scale, { Scale = fit }, Lib.Slow)
    end
    function self:Hide() root.Visible, mini.Visible = false, true end
    self:_drag(mini, mini, function() self:Show() end)
    minB.MouseButton1Click:Connect(function() self:Hide() end)

    local armed = 0
    closeB.MouseButton1Click:Connect(function()
        if tick() - armed > 3 then
            armed = tick()
            closeB.Text = "?"
            tw(closeB, { TextColor3 = T.Danger })
            task.delay(3, function()
                if closeB.Parent then closeB.Text = "✕" tw(closeB, { TextColor3 = T.Sub }) end
            end)
            return
        end
        if opts.OnClose then opts.OnClose() else self:Destroy() end
    end)

    -- sidebar
    local side = new("Frame", { Position = UDim2.fromOffset(10, 56), Size = UDim2.fromOffset(142, H - 66), BackgroundTransparency = 1 }, root)
    local sbox = new("TextBox", {
        Size = UDim2.new(1, 0, 0, 32), BackgroundColor3 = T.Window, Text = "", PlaceholderText = "Search",
        PlaceholderColor3 = T.Sub, TextColor3 = T.Text, TextSize = 12, ClearTextOnFocus = false,
        TextXAlignment = Enum.TextXAlignment.Left,
    }, side)
    corner(sbox, 8)
    local sst = stroke(sbox, T.Stroke, 0.5)
    new("UIPadding", { PaddingLeft = UDim.new(0, 12) }, sbox)
    sbox.Focused:Connect(function() tw(sst, { Color = T.Text, Transparency = 0.2 }) end)
    sbox.FocusLost:Connect(function() tw(sst, { Color = T.Stroke, Transparency = 0.5 }) end)
    sbox:GetPropertyChangedSignal("Text"):Connect(function() self:_search() end)
    self.SearchBox = sbox
    self.TabList = new("ScrollingFrame", {
        Position = UDim2.fromOffset(0, 40), Size = UDim2.new(1, 0, 1, -40), BackgroundTransparency = 1,
        ScrollBarThickness = 0, CanvasSize = UDim2.new(), AutomaticCanvasSize = Enum.AutomaticSize.Y,
    }, side)
    new("UIListLayout", { Padding = UDim.new(0, 4), SortOrder = Enum.SortOrder.LayoutOrder }, self.TabList)

    -- panel konten
    self.PanelFrame = new("Frame", {
        Position = UDim2.fromOffset(162, 56), Size = UDim2.new(1, -172, 1, -66), BackgroundColor3 = T.Panel,
        ClipsDescendants = true,
    }, root)
    corner(self.PanelFrame, 10)

    -- pembaruan nilai berkala (AddInfo / Bind)
    task.spawn(function()
        while self.Alive do
            for _, f in ipairs(self.binds) do pcall(f) end
            task.wait(0.5)
        end
    end)
    return self
end

function Lib:Bind(fn) self.binds[#self.binds + 1] = fn end
function Lib:SetTitle(t) self.TitleLabel.Text = t end
function Lib:SetSubtitle(t) if self.SubLabel.Text ~= t then self.SubLabel.Text = t end end

function Lib:_search()
    local q = string.lower(self.SearchBox.Text or "")
    local tab = self.tabs[self.Current]
    if not tab then return end
    for _, r in ipairs(tab.rows) do
        r.frame.Visible = (q == "" or string.find(r.key, q, 1, true) ~= nil)
    end
end

function Lib:Select(name)
    local T = Lib.Theme
    self.Current = name
    for n, t in pairs(self.tabs) do
        local on = (n == name)
        t.Page.Visible = on
        tw(t.Btn, { BackgroundTransparency = on and 0 or 1 })
        tw(t.BtnStroke, { Transparency = on and 0.35 or 1 })
        tw(t.Label, { TextColor3 = on and T.Text or T.Sub })
        if on then
            t.Page.Position = UDim2.fromOffset(10, 20)
            tw(t.Page, { Position = UDim2.fromOffset(10, 10) }, Lib.Slow)
        end
    end
    self:_search()
end

function Lib:AddTab(name, order)
    local T = Lib.Theme
    local tab = setmetatable({ Window = self, Name = name, rows = {}, n = 0 }, Tab)
    tab.Page = new("ScrollingFrame", {
        Position = UDim2.fromOffset(10, 10), Size = UDim2.new(1, -20, 1, -20), BackgroundTransparency = 1,
        ScrollBarThickness = 2, ScrollBarImageColor3 = T.Stroke, CanvasSize = UDim2.new(),
        AutomaticCanvasSize = Enum.AutomaticSize.Y, Visible = false,
    }, self.PanelFrame)
    new("UIListLayout", { Padding = UDim.new(0, 8), SortOrder = Enum.SortOrder.LayoutOrder }, tab.Page)
    new("UIPadding", { PaddingRight = UDim.new(0, 6), PaddingBottom = UDim.new(0, 4) }, tab.Page)
    tab.Btn = new("TextButton", {
        LayoutOrder = order or 99, Size = UDim2.new(1, 0, 0, 34), BackgroundColor3 = T.Window,
        BackgroundTransparency = 1, Text = "",
    }, self.TabList)
    corner(tab.Btn, 8)
    tab.BtnStroke = stroke(tab.Btn, T.Stroke, 1)
    tab.Label = text(tab.Btn, { Position = UDim2.fromOffset(12, 0), Size = UDim2.new(1, -16, 1, 0), Text = name, TextColor3 = T.Sub, TextSize = 13 })
    tab.Btn.MouseEnter:Connect(function()
        if self.Current ~= name then tw(tab.Label, { TextColor3 = T.Text }) end
    end)
    tab.Btn.MouseLeave:Connect(function()
        if self.Current ~= name then tw(tab.Label, { TextColor3 = T.Sub }) end
    end)
    tab.Btn.MouseButton1Click:Connect(function() self:Select(name) end)
    self.tabs[name] = tab
    return tab
end

-- notifikasi kecil di kanan bawah
function Lib:Notify(o)
    local T = Lib.Theme
    o = o or {}
    if not self.NotifyHolder then
        self.NotifyHolder = new("Frame", {
            AnchorPoint = Vector2.new(1, 1), Position = UDim2.new(1, -14, 1, -14), Size = UDim2.fromOffset(240, 0),
            AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1,
        }, self.Options.Gui)
        new("UIListLayout", {
            Padding = UDim.new(0, 6), VerticalAlignment = Enum.VerticalAlignment.Bottom,
            SortOrder = Enum.SortOrder.LayoutOrder,
        }, self.NotifyHolder)
    end
    local card = new("Frame", {
        Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundColor3 = T.Card,
        BackgroundTransparency = 1,
    }, self.NotifyHolder)
    corner(card, 8)
    local st = stroke(card, T.Stroke, 1)
    new("UIPadding", { PaddingLeft = UDim.new(0, 12), PaddingRight = UDim.new(0, 12), PaddingTop = UDim.new(0, 8), PaddingBottom = UDim.new(0, 8) }, card)
    new("UIListLayout", { Padding = UDim.new(0, 2) }, card)
    local t1 = text(card, { Size = UDim2.new(1, 0, 0, 16), Text = o.Title or "", TextSize = 13, FontFace = Lib.Font.B, TextTransparency = 1 })
    local t2 = text(card, {
        Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, Text = o.Content or "", TextSize = 11,
        TextColor3 = T.Sub, TextWrapped = true, FontFace = Lib.Font.R, TextTransparency = 1,
    })
    tw(card, { BackgroundTransparency = 0 })
    tw(st, { Transparency = 0.5 })
    tw(t1, { TextTransparency = 0 })
    tw(t2, { TextTransparency = 0 })
    task.delay(o.Duration or 3, function()
        tw(card, { BackgroundTransparency = 1 })
        tw(st, { Transparency = 1 })
        tw(t1, { TextTransparency = 1 })
        tw(t2, { TextTransparency = 1 })
        task.wait(0.25)
        pcall(function() card:Destroy() end)
    end)
end

function Lib:Destroy()
    self.Alive = false
    for _, c in ipairs(self.conns) do pcall(function() c:Disconnect() end) end
    pcall(function() self.Root:Destroy() end)
    pcall(function() self.Mini:Destroy() end)
    pcall(function() if self.NotifyHolder then self.NotifyHolder:Destroy() end end)
end

-- ---------- elemen ----------
function Tab:_card(height, key)
    local T = Lib.Theme
    self.n = self.n + 1
    local card = new("Frame", { LayoutOrder = self.n, Size = UDim2.new(1, 0, 0, height), BackgroundColor3 = T.Card }, self.Page)
    corner(card, 8)
    self.rows[#self.rows + 1] = { frame = card, key = string.lower(key or "") }
    return card
end

local function hoverable(card)
    local T = Lib.Theme
    card.MouseEnter:Connect(function() tw(card, { BackgroundColor3 = T.CardHover }) end)
    card.MouseLeave:Connect(function() tw(card, { BackgroundColor3 = T.Card }) end)
end

local function rowText(card, name, desc, rightW, height)
    local T = Lib.Theme
    local pad = (rightW or 50) + 22
    text(card, {
        Position = UDim2.fromOffset(12, desc and 6 or 0), Size = UDim2.new(1, -pad, 0, desc and 18 or height),
        Text = name or "", TextSize = 13, TextTruncate = Enum.TextTruncate.AtEnd,
    })
    if desc then
        text(card, {
            Position = UDim2.fromOffset(12, 25), Size = UDim2.new(1, -pad, 0, 16), Text = desc, TextSize = 10,
            TextColor3 = T.Sub, FontFace = Lib.Font.R, TextTruncate = Enum.TextTruncate.AtEnd,
        })
    end
end

function Tab:AddSection(title)
    local T = Lib.Theme
    self.n = self.n + 1
    local l = text(self.Page, {
        LayoutOrder = self.n, Size = UDim2.new(1, 0, 0, 20), Text = string.upper(title or ""), TextSize = 10,
        TextColor3 = T.Sub, FontFace = Lib.Font.B,
    })
    self.rows[#self.rows + 1] = { frame = l, key = string.lower(title or "") }
    return l
end

function Tab:AddToggle(o)
    local T = Lib.Theme
    local h = o.Description and 48 or 38
    local card = self:_card(h, (o.Name or "") .. " " .. (o.Description or ""))
    hoverable(card)
    rowText(card, o.Name, o.Description, 44, h)
    local track = new("Frame", {
        AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -12, 0.5, 0), Size = UDim2.fromOffset(40, 22),
        BackgroundColor3 = T.Off,
    }, card)
    corner(track, 11)
    local knob = new("Frame", { Position = UDim2.fromOffset(3, 3), Size = UDim2.fromOffset(16, 16), BackgroundColor3 = T.Text }, track)
    corner(knob, 8)
    local state = false
    local obj = {}
    local function paint(v, instant)
        local g1 = { BackgroundColor3 = v and T.Accent or T.Off }
        local g2 = { Position = v and UDim2.fromOffset(21, 3) or UDim2.fromOffset(3, 3), BackgroundColor3 = v and T.AccentText or T.Text }
        if instant then
            for k, val in pairs(g1) do track[k] = val end
            for k, val in pairs(g2) do knob[k] = val end
        else
            tw(track, g1)
            tw(knob, g2)
        end
    end
    function obj.Set(v, silent)
        state = v and true or false
        paint(state, silent)
        if not silent and o.Callback then pcall(o.Callback, state) end
    end
    function obj.Get() return state end
    local click = new("TextButton", { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Text = "" }, card)
    click.MouseButton1Click:Connect(function() obj.Set(not state) end)
    if o.Default then obj.Set(true, true) end
    return obj
end

function Tab:AddInput(o)
    local T = Lib.Theme
    local w = o.Width or (o.Numeric and 64 or 124)
    local h = o.Description and 48 or 38
    local card = self:_card(h, (o.Name or "") .. " " .. (o.Description or ""))
    rowText(card, o.Name, o.Description, w, h)
    local box = new("TextBox", {
        AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -12, 0.5, 0), Size = UDim2.fromOffset(w, 26),
        BackgroundColor3 = T.Field, Text = tostring(o.Default == nil and "" or o.Default),
        PlaceholderText = o.Placeholder or "", PlaceholderColor3 = T.Sub, TextColor3 = T.Text, TextSize = 12,
        ClearTextOnFocus = false,
    }, card)
    corner(box, 6)
    local st = stroke(box, T.Stroke, 0.5)
    box.Focused:Connect(function() tw(st, { Color = T.Text, Transparency = 0.2 }) end)
    local obj = { Box = box, Value = o.Default }
    box.FocusLost:Connect(function()
        tw(st, { Color = T.Stroke, Transparency = 0.5 })
        local v = box.Text
        if o.Numeric then
            local n = tonumber((v:gsub(",", ".")))
            if n == nil then box.Text = tostring(obj.Value == nil and "" or obj.Value) return end
            if o.Min then n = math.max(o.Min, n) end
            if o.Max then n = math.min(o.Max, n) end
            if o.Integer then n = math.floor(n) end
            v = n
        end
        obj.Value = v
        box.Text = tostring(v)
        if o.Callback then pcall(o.Callback, v) end
    end)
    function obj.Set(v, silent)
        obj.Value = v
        box.Text = tostring(v == nil and "" or v)
        if not silent and o.Callback then pcall(o.Callback, v) end
    end
    function obj.Get() return obj.Value end
    return obj
end

-- kotak teks selebar kartu (mis. nama file)
function Tab:AddTextBox(o)
    local T = Lib.Theme
    o = o or {}
    local card = self:_card(40, o.Placeholder or "textbox")
    local box = new("TextBox", {
        Position = UDim2.fromOffset(8, 7), Size = UDim2.new(1, -16, 0, 26), BackgroundColor3 = T.Field,
        Text = o.Default or "", PlaceholderText = o.Placeholder or "", PlaceholderColor3 = T.Sub, TextColor3 = T.Text,
        TextSize = 12, ClearTextOnFocus = false, TextXAlignment = Enum.TextXAlignment.Left,
    }, card)
    corner(box, 6)
    local st = stroke(box, T.Stroke, 0.5)
    new("UIPadding", { PaddingLeft = UDim.new(0, 10) }, box)
    box.Focused:Connect(function() tw(st, { Color = T.Text, Transparency = 0.2 }) end)
    box.FocusLost:Connect(function() tw(st, { Color = T.Stroke, Transparency = 0.5 }) end)
    return box
end

function Tab:AddDropdown(o)
    local T = Lib.Theme
    local opts = o.Options or {}
    local base = o.Description and 48 or 38
    local card = self:_card(base, (o.Name or "") .. " " .. (o.Description or ""))
    card.ClipsDescendants = true
    rowText(card, o.Name, o.Description, 120, base)
    local function fmt(v) return o.Format and o.Format(v) or tostring(v) end
    local valueLbl = text(card, {
        AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -32, 0, 0), Size = UDim2.fromOffset(96, base),
        Text = "", TextXAlignment = Enum.TextXAlignment.Right, TextColor3 = T.Sub, TextSize = 12,
    })
    local arrow = text(card, {
        AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -12, 0, 0), Size = UDim2.fromOffset(16, base),
        Text = "▾", TextXAlignment = Enum.TextXAlignment.Center, TextColor3 = T.Sub, TextSize = 12,
    })
    local list = new("Frame", { Position = UDim2.fromOffset(8, base), Size = UDim2.new(1, -16, 0, #opts * 28), BackgroundTransparency = 1 }, card)
    new("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder }, list)
    local obj, current, open = {}, o.Default, false
    local buttons = {}
    local function mark()
        valueLbl.Text = fmt(current)
        for i, b in ipairs(buttons) do
            b.TextColor3 = (opts[i] == current) and T.Text or T.Sub
        end
    end
    local function toggleOpen(v)
        open = v
        tw(card, { Size = UDim2.new(1, 0, 0, base + (v and (#opts * 28 + 8) or 0)) })
        tw(arrow, { Rotation = v and 180 or 0 })
    end
    for i, v in ipairs(opts) do
        local b = new("TextButton", {
            LayoutOrder = i, Size = UDim2.new(1, 0, 0, 28), BackgroundTransparency = 1, Text = fmt(v),
            TextColor3 = T.Sub, TextSize = 12, TextXAlignment = Enum.TextXAlignment.Left,
        }, list)
        new("UIPadding", { PaddingLeft = UDim.new(0, 6) }, b)
        b.MouseEnter:Connect(function() if opts[i] ~= current then tw(b, { TextColor3 = T.Text }) end end)
        b.MouseLeave:Connect(function() if opts[i] ~= current then tw(b, { TextColor3 = T.Sub }) end end)
        b.MouseButton1Click:Connect(function()
            current = v
            mark()
            toggleOpen(false)
            if o.Callback then pcall(o.Callback, v) end
        end)
        buttons[i] = b
    end
    local head = new("TextButton", { Size = UDim2.new(1, 0, 0, base), BackgroundTransparency = 1, Text = "" }, card)
    head.MouseButton1Click:Connect(function() toggleOpen(not open) end)
    head.MouseEnter:Connect(function() tw(card, { BackgroundColor3 = T.CardHover }) end)
    head.MouseLeave:Connect(function() tw(card, { BackgroundColor3 = T.Card }) end)
    function obj.Set(v, silent)
        current = v
        mark()
        if not silent and o.Callback then pcall(o.Callback, v) end
    end
    function obj.Get() return current end
    mark()
    return obj
end

-- baris tombol sejajar. Style: nil | "primary" (putih) | "danger" (teks merah)
function Tab:AddButtons(defs)
    local T = Lib.Theme
    self.n = self.n + 1
    local holder = new("Frame", { LayoutOrder = self.n, Size = UDim2.new(1, 0, 0, 36), BackgroundTransparency = 1 }, self.Page)
    new("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 8) }, holder)
    local n, out, key = #defs, {}, ""
    for i, d in ipairs(defs) do
        local primary = d.Style == "primary"
        local base = primary and T.Accent or T.Card
        local b = new("TextButton", {
            Size = UDim2.new(1 / n, -math.floor(8 * (n - 1) / n), 1, 0), BackgroundColor3 = base, Text = d.Text,
            TextColor3 = primary and T.AccentText or (d.Style == "danger" and T.Danger or T.Text), TextSize = 13,
        }, holder)
        corner(b, 8)
        b.MouseEnter:Connect(function() tw(b, { BackgroundColor3 = primary and Color3.fromRGB(255, 255, 255) or T.CardHover }) end)
        b.MouseLeave:Connect(function() tw(b, { BackgroundColor3 = base }) end)
        b.MouseButton1Down:Connect(function() tw(b, { BackgroundColor3 = primary and T.Sub or T.Off }) end)
        b.MouseButton1Up:Connect(function() tw(b, { BackgroundColor3 = base }) end)
        if d.Callback then b.MouseButton1Click:Connect(d.Callback) end
        out[i] = b
        key = key .. " " .. string.lower(d.Text)
    end
    self.rows[#self.rows + 1] = { frame = holder, key = key }
    return out
end

function Tab:AddButton(d) return self:AddButtons({ d })[1] end

function Tab:AddParagraph(o)
    local T = Lib.Theme
    self.n = self.n + 1
    local card = new("Frame", {
        LayoutOrder = self.n, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundColor3 = T.Card,
    }, self.Page)
    corner(card, 8)
    new("UIPadding", { PaddingLeft = UDim.new(0, 12), PaddingRight = UDim.new(0, 12), PaddingTop = UDim.new(0, 10), PaddingBottom = UDim.new(0, 10) }, card)
    new("UIListLayout", { Padding = UDim.new(0, 4), SortOrder = Enum.SortOrder.LayoutOrder }, card)
    text(card, { LayoutOrder = 1, Size = UDim2.new(1, 0, 0, 16), Text = o.Title or "", TextSize = 13, FontFace = Lib.Font.B })
    text(card, {
        LayoutOrder = 2, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, Text = o.Content or "",
        TextSize = 11, TextColor3 = T.Sub, TextWrapped = true, FontFace = Lib.Font.R,
    })
    self.rows[#self.rows + 1] = { frame = card, key = string.lower((o.Title or "") .. " " .. (o.Content or "")) }
end

-- baris informasi: nama di kiri, nilai (fungsi) di kanan, diperbarui otomatis
function Tab:AddInfo(o)
    local T = Lib.Theme
    local card = self:_card(34, o.Name or "")
    text(card, { Position = UDim2.fromOffset(12, 0), Size = UDim2.new(0.5, -12, 1, 0), Text = o.Name or "", TextSize = 12, TextColor3 = T.Sub })
    local v = text(card, {
        AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -12, 0, 0), Size = UDim2.new(0.5, -12, 1, 0), Text = "-",
        TextXAlignment = Enum.TextXAlignment.Right, TextSize = 13, FontFace = Lib.Font.B, TextTruncate = Enum.TextTruncate.AtEnd,
    })
    self.Window:Bind(function() v.Text = tostring(o.Value()) end)
end

function Tab:AddImage(o)
    local T = Lib.Theme
    local h = o.Height or 150
    local card = self:_card(h, "")
    local ih = h - (o.Caption and 30 or 16)
    new("ImageLabel", {
        AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0, 8), Size = UDim2.fromOffset(ih * (o.Aspect or 1.28), ih),
        BackgroundTransparency = 1, Image = o.Image or "", ScaleType = Enum.ScaleType.Fit,
    }, card)
    if o.Caption then
        text(card, {
            AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, 0, 1, -6), Size = UDim2.new(1, -16, 0, 14),
            Text = o.Caption, TextSize = 10, TextColor3 = T.Sub, FontFace = Lib.Font.R, TextXAlignment = Enum.TextXAlignment.Center,
        })
    end
end

-- wadah bergulir kosong (mis. daftar file); mengembalikan ScrollingFrame
function Tab:AddFrame(height)
    local T = Lib.Theme
    local card = self:_card(height or 80, "")
    local sf = new("ScrollingFrame", {
        Position = UDim2.fromOffset(6, 6), Size = UDim2.new(1, -12, 1, -12), BackgroundTransparency = 1,
        ScrollBarThickness = 2, ScrollBarImageColor3 = T.Stroke, CanvasSize = UDim2.new(),
        AutomaticCanvasSize = Enum.AutomaticSize.Y,
    }, card)
    new("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 3) }, sf)
    return sf
end

function Tab:AddLog(o)
    local T = Lib.Theme
    o = o or {}
    local card = self:_card(o.Height or 140, "log")
    local sf = new("ScrollingFrame", {
        Position = UDim2.fromOffset(8, 6), Size = UDim2.new(1, -16, 1, -12), BackgroundTransparency = 1,
        ScrollBarThickness = 2, ScrollBarImageColor3 = T.Stroke, CanvasSize = UDim2.new(),
        AutomaticCanvasSize = Enum.AutomaticSize.Y,
    }, card)
    new("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 1) }, sf)
    local obj, lines, order = {}, {}, 0
    function obj.Add(t, color)
        order = order + 1
        local l = text(sf, {
            LayoutOrder = order, Size = UDim2.new(1, -8, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, Text = tostring(t),
            TextSize = 11, TextColor3 = color or T.Text, TextWrapped = true, TextYAlignment = Enum.TextYAlignment.Top,
            FontFace = Lib.Font.R,
        })
        lines[#lines + 1] = l
        if #lines > (o.Max or 60) then
            local old = table.remove(lines, 1)
            pcall(function() old:Destroy() end)
        end
        task.defer(function() pcall(function() sf.CanvasPosition = Vector2.new(0, 1e6) end) end)
    end
    function obj.Clear()
        for _, l in ipairs(lines) do pcall(function() l:Destroy() end) end
        lines = {}
    end
    return obj
end

return Lib
