-- FIREForever - UI: one window, sidebar navigation and shared widgets (views: UIViews.lua).
-- Copyright (C) 2026 tkbiccay
-- This program is free software: you can redistribute it and/or modify it under the
-- terms of the GNU General Public License v3 or later. See LICENSE for details.
--
-- Presentation only: every number shown comes from Deals/Flips/Bags/Prices. Native frames,
-- no libraries. Redraws only while open and only when data changed. Lua 5.1, plain ASCII.

local _, ns = ...
ns = ns or {}

local UI = {}
ns.UI = UI

local W, H, SIDEBAR, HEADER, FOOTER, ROW = 660, 440, 128, 34, 22, 22

-- Palette: dark slate, one gold accent, semantic status colours.
local C = {
    bg = { 0.07, 0.08, 0.10, 0.96 }, side = { 0.09, 0.10, 0.12, 1 }, panel = { 0.12, 0.13, 0.16, 1 },
    line = { 0.22, 0.24, 0.29, 1 }, text = { 0.93, 0.94, 0.96, 1 }, dim = { 0.62, 0.65, 0.72, 1 },
    accent = { 1, 0.76, 0.29, 1 }, good = { 0.45, 0.85, 0.55, 1 }, warn = { 1, 0.72, 0.30, 1 },
    bad = { 0.95, 0.45, 0.45, 1 }, hover = { 1, 1, 1, 0.05 }, selected = { 1, 0.76, 0.29, 0.12 },
}
UI.C = C

local function shown(f, on)
    if on then f:Show() else f:Hide() end
end

local function ago(t)
    if type(t) ~= "number" or not time then return "never" end
    local s = time() - t
    if s < 60 then return "just now" end
    if s < 3600 then return math.floor(s / 60) .. "m ago" end
    return math.floor(s / 3600) .. "h ago"
end
UI.Ago = ago

---------------------------------------------------------------------------
-- Shared widgets
---------------------------------------------------------------------------
function UI.Fill(frame, color, layer)
    local t = frame:CreateTexture(nil, layer or "BACKGROUND")
    t:SetColorTexture(1, 1, 1, 1)
    t:SetVertexColor(color[1], color[2], color[3], color[4])
    t:SetAllPoints(frame)
    return t
end

function UI.Text(parent, font, color, justify)
    local fs = parent:CreateFontString(nil, "OVERLAY", font or "GameFontHighlightSmall")
    if color then fs:SetTextColor(color[1], color[2], color[3], color[4]) end
    fs:SetJustifyH(justify or "LEFT")
    return fs
end

-- Flat button: label, hover wash, optional selected state.
function UI.Button(parent, label, width, height, onClick)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(width, height)
    b.bg = UI.Fill(b, C.panel)
    b.wash = UI.Fill(b, C.hover, "ARTWORK")
    b.wash:Hide()
    b.label = UI.Text(b, "GameFontHighlightSmall", C.text, "CENTER")
    b.label:SetPoint("CENTER")
    b.label:SetText(label)
    b:SetScript("OnEnter", function() b.wash:Show() end)
    b:SetScript("OnLeave", function() b.wash:Hide() end)
    b:SetScript("OnClick", function() if onClick then onClick(b) end end)
    return b
end

-- Scrolling table with a pool of reusable rows (no frame per data item). Responsive: the first
-- column stretches with the window, the others keep their width on the right; rows are added
-- only when the window grows. columns: { { title, width, justify } ... }; column 1 is the item.
function UI.Table(parent, columns)
    local t = CreateFrame("Frame", nil, parent)
    t.columns, t.offset, t.data, t.rows, t.visible = columns, 0, {}, {}, 0
    local right = {} -- right offset of each column 2..n
    local acc = 0
    for c = #columns, 2, -1 do
        right[c] = acc
        acc = acc + columns[c][2]
    end
    local fixed = acc
    for c, col in ipairs(columns) do
        local h = UI.Text(t, "GameFontDisableSmall", C.dim, col[3])
        if c == 1 then
            h:SetPoint("TOPLEFT", 6, 0)
            h:SetPoint("RIGHT", t, "RIGHT", -fixed - 4, 0)
        else
            h:SetPoint("TOPRIGHT", t, "TOPRIGHT", -right[c] - 4, 0)
            h:SetWidth(col[2] - 8)
        end
        h:SetText(col[1])
    end

    local function newRow(i)
        local r = CreateFrame("Button", nil, t)
        r:SetHeight(ROW)
        r:SetPoint("TOPLEFT", 0, -16 - (i - 1) * ROW)
        r:SetPoint("RIGHT", t, "RIGHT")
        if i % 2 == 0 then UI.Fill(r, { 1, 1, 1, 0.02 }) end
        r.wash = UI.Fill(r, C.hover, "ARTWORK")
        r.wash:Hide()
        r.icon = r:CreateTexture(nil, "OVERLAY")
        r.icon:SetSize(ROW - 4, ROW - 4)
        r.icon:SetPoint("LEFT", 4, 0)
        r.cells = {}
        for c, col in ipairs(columns) do
            local fs = UI.Text(r, "GameFontHighlightSmall", C.text, col[3])
            if c == 1 then
                fs:SetPoint("LEFT", ROW + 4, 0)
                fs:SetPoint("RIGHT", r, "RIGHT", -fixed - 4, 0)
            else
                fs:SetPoint("RIGHT", r, "RIGHT", -right[c] - 4, 0)
                fs:SetWidth(col[2] - 8)
            end
            fs:SetWordWrap(false)
            r.cells[c] = fs
        end
        r:SetScript("OnEnter", function()
            r.wash:Show()
            if (r.link or r.tip) and GameTooltip then
                GameTooltip:SetOwner(r, "ANCHOR_RIGHT")
                if r.link then pcall(GameTooltip.SetHyperlink, GameTooltip, r.link) end
                if r.tip then GameTooltip:AddLine(r.tip, C.accent[1], C.accent[2], C.accent[3], true) end
                GameTooltip:Show()
            end
        end)
        r:SetScript("OnLeave", function()
            r.wash:Hide()
            if GameTooltip then GameTooltip:Hide() end
        end)
        r:SetScript("OnClick", function()
            if t.onClick and r.item then t.onClick(r.item) end
        end)
        return r
    end

    -- Fit the number of rows to the current height (13 when the height is not known yet).
    function t:Layout()
        local h = self:GetHeight()
        local n = (type(h) == "number" and h > 0) and math.max(1, math.floor((h - 16) / ROW)) or 13
        for i = #self.rows + 1, n do self.rows[i] = newRow(i) end
        self.visible = n
    end

    t.empty = UI.Text(t, "GameFontDisableSmall", C.dim, "CENTER")
    t.empty:SetPoint("TOP", 0, -40)
    t.more = UI.Text(t, "GameFontDisableSmall", C.dim, "RIGHT")
    t.more:SetPoint("BOTTOMRIGHT", t, "TOPRIGHT", -4, 2)
    t:EnableMouseWheel(true)
    t:SetScript("OnMouseWheel", function(_, delta)
        local maxOff = math.max(0, #t.data - t.visible)
        t.offset = math.min(maxOff, math.max(0, t.offset - delta * 3))
        t:Render()
    end)
    t:SetScript("OnSizeChanged", function()
        t:Layout()
        if t.render then t:Render() end
    end)

    -- render(row, item) fills r.cells[...], r.icon, r.link, r.tip from one data item.
    function t:SetData(data, render, emptyText)
        if self.visible == 0 then self:Layout() end
        self.data, self.render = data or {}, render
        self.offset = math.min(self.offset, math.max(0, #self.data - self.visible))
        self.empty:SetText(emptyText or "")
        self:Render()
    end

    function t:Render()
        local n = #self.data
        shown(self.empty, n == 0)
        self.more:SetText(n > self.visible and string.format("%d-%d of %d, scroll for more", self.offset + 1,
            math.min(n, self.offset + self.visible), n) or "")
        for i, r in ipairs(self.rows) do
            local item = i <= self.visible and self.data[self.offset + i]
            if item then
                r.link, r.tip, r.item = nil, nil, item
                r.icon:SetTexture(nil)
                for _, fs in ipairs(r.cells) do
                    fs:SetText("")
                    fs:SetTextColor(C.text[1], C.text[2], C.text[3], 1)
                end
                self.render(r, item)
                r:Show()
            else
                r:Hide()
            end
        end
    end
    return t
end

-- Item cell: icon, link (quality colour) or a placeholder name until the client caches it.
local function itemCell(r, itemID)
    local name, link, texture = ns.Prices.Item(itemID)
    r.icon:SetTexture(texture)
    r.link = link
    r.cells[1]:SetText(link or name or ("item " .. itemID))
end

local function color(fs, c) fs:SetTextColor(c[1], c[2], c[3], c[4]) end

-- Shared with UIViews.lua.
UI.W, UI.SIDEBAR, UI.ItemCell, UI.Color = W, SIDEBAR, itemCell, color

---------------------------------------------------------------------------
-- Views live in UIViews.lua and register in UI.views; order is the sidebar order.
---------------------------------------------------------------------------
local views, order = {}, { "Overview", "Buy", "Professions", "Learn", "Sell", "Auctions", "Market", "Portfolio",
    "Reports", "Settings" }
UI.views, UI.order = views, order
-- What the player reads: plain names for the sidebar and heading (view keys stay stable for code and tests).
UI.LABEL = { Professions = "Crafting", Learn = "What to learn", Auctions = "My auctions", Market = "Prices",
    Portfolio = "Stock", Reports = "Profit" }
local function label(name) return UI.LABEL[name] or name end

---------------------------------------------------------------------------
-- Window
---------------------------------------------------------------------------
local frame, built, current = nil, {}, "Overview"
-- Which data kinds each view shows; a view redraws only when one of them changed.
local NEEDS = {
    Overview = { buy = true, sell = true, settings = true, item = true, gold = true, market = true, ledger = true,
        owned = true },
    Buy = { buy = true, settings = true, item = true, scan = true, gold = true, sell = true },
    Professions = { buy = true, settings = true, item = true, scan = true, gold = true, sell = true },
    Learn = { learn = true, settings = true, item = true, market = true },
    Sell = { sell = true, settings = true, item = true, market = true },
    Auctions = { owned = true, item = true, ledger = true },
    Market = { market = true, item = true },
    Portfolio = { ledger = true, item = true, market = true, settings = true },
    Reports = { ledger = true, item = true },
    Settings = { settings = true },
}
local pending = {}

function UI.MarkDirty(what)
    pending[what or "all"] = true
    if what == "settings" or what == "item" or what == "market" then ns.Bags.sellDirty = true end
end

local function needsRedraw()
    if pending.all then return true end
    for kind in pairs(pending) do
        if NEEDS[current][kind] then return true end
    end
    return false
end

local function refresh()
    pending = {}
    local v = built[current]
    if v then v.Refresh() end
    frame.footer:SetText(string.format("v%s   |   last AH search %s   |   bags read %s   |   prices from Auctionator",
        tostring(ns.version), ago(ns.Flips.lastResultsAt), ago(ns.Bags.scannedAt)))
end

function UI.Select(name)
    current = name
    for _, n in ipairs(order) do
        local b = frame.nav[n]
        shown(b.sel, n == name)
        shown(b.bar, n == name)
        color(b.label, n == name and C.accent or C.text)
        if built[n] then shown(built[n], n == name) end
    end
    if not built[name] then
        built[name] = views[name](frame.content)
    end
    built[name]:Show()
    frame.heading:SetText(label(name))
    refresh()
end

local function build()
    frame = CreateFrame("Frame", "FIREForeverFrame", UIParent)
    UI.frame = frame
    local size = ns.db and ns.db.ui
    frame:SetSize(size and size.w or W, size and size.h or H)
    frame:SetPoint("CENTER")
    frame:SetFrameStrata("HIGH")
    frame:SetMovable(true)
    frame:EnableMouse(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", frame.StartMoving)
    frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
    frame:SetClampedToScreen(true)
    UI.Fill(frame, C.bg)
    if type(UISpecialFrames) == "table" then
        table.insert(UISpecialFrames, "FIREForeverFrame") -- Escape closes it
    end

    local side = CreateFrame("Frame", nil, frame)
    side:SetPoint("TOPLEFT")
    side:SetPoint("BOTTOMLEFT")
    side:SetWidth(SIDEBAR)
    UI.Fill(side, C.side)
    local title = UI.Text(side, "GameFontNormalLarge", C.accent)
    title:SetPoint("TOPLEFT", 14, -10)
    title:SetText("FIRE|cffedeff3Forever|r")

    frame.nav = {}
    for i, name in ipairs(order) do
        local b = CreateFrame("Button", nil, side)
        b:SetSize(SIDEBAR, 26)
        b:SetPoint("TOPLEFT", 0, -HEADER - 8 - (i - 1) * 28)
        b.sel = UI.Fill(b, C.selected, "BACKGROUND")
        b.wash = UI.Fill(b, C.hover, "ARTWORK")
        b.wash:Hide()
        b.bar = b:CreateTexture(nil, "OVERLAY")
        b.bar:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], 1)
        b.bar:SetPoint("TOPLEFT")
        b.bar:SetPoint("BOTTOMLEFT")
        b.bar:SetWidth(3)
        b.label = UI.Text(b, "GameFontHighlight", C.text)
        b.label:SetPoint("LEFT", 14, 0)
        b.label:SetText(label(name))
        b:SetScript("OnEnter", function() b.wash:Show() end)
        b:SetScript("OnLeave", function() b.wash:Hide() end)
        b:SetScript("OnClick", function() UI.Select(name) end)
        frame.nav[name] = b
    end

    frame.heading = UI.Text(frame, "GameFontNormal", C.text)
    frame.heading:SetPoint("TOPLEFT", SIDEBAR + 16, -12)
    local close = UI.Button(frame, "x", 22, 22, function() frame:Hide() end)
    close:SetPoint("TOPRIGHT", -6, -6)

    frame.content = CreateFrame("Frame", nil, frame)
    frame.content:SetPoint("TOPLEFT", SIDEBAR + 16, -HEADER - 6)
    frame.content:SetPoint("BOTTOMRIGHT", -16, FOOTER + 6)

    local foot = CreateFrame("Frame", nil, frame)
    foot:SetPoint("BOTTOMLEFT", SIDEBAR, 0)
    foot:SetPoint("BOTTOMRIGHT")
    foot:SetHeight(FOOTER)
    UI.Fill(foot, C.side)
    frame.footer = UI.Text(foot, "GameFontDisableSmall", C.dim)
    frame.footer:SetPoint("LEFT", 12, 0)

    -- Resizable from the bottom-right corner, within sensible bounds; the size is remembered.
    frame:SetResizable(true)
    if frame.SetResizeBounds then
        frame:SetResizeBounds(W, H, W * 2, H * 2)
    elseif frame.SetMinResize then
        frame:SetMinResize(W, H)
        frame:SetMaxResize(W * 2, H * 2)
    end
    local grip = CreateFrame("Button", nil, frame)
    grip:SetSize(14, 14)
    grip:SetPoint("BOTTOMRIGHT", -2, 2)
    local gt = grip:CreateTexture(nil, "OVERLAY")
    gt:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], 0.5)
    gt:SetPoint("BOTTOMRIGHT")
    gt:SetSize(8, 2)
    local gt2 = grip:CreateTexture(nil, "OVERLAY")
    gt2:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], 0.5)
    gt2:SetPoint("BOTTOMRIGHT")
    gt2:SetSize(2, 8)
    grip:SetScript("OnMouseDown", function() frame:StartSizing("BOTTOMRIGHT") end)
    grip:SetScript("OnMouseUp", function()
        frame:StopMovingOrSizing()
        local w, h = frame:GetWidth(), frame:GetHeight()
        if ns.db and type(w) == "number" and type(h) == "number" then
            ns.db.ui = { w = math.floor(w), h = math.floor(h) }
        end
    end)

    -- Redraw at most 4 times a second, only while shown and only if something changed.
    local wait = 0
    frame:SetScript("OnUpdate", function(_, elapsed)
        wait = wait + (elapsed or 0)
        if wait >= 30 then -- ages out depth, other sellers' prices and time left
            -- funded plans age with their depth (and scan progress) in every view that shows them
            if current == "Buy" or current == "Professions" or current == "Overview" then
                pending.buy = true
            end
            if current == "Auctions" then pending.owned = true end
            if current == "Learn" then pending.learn = true end -- expiry and market context are rechecked
        end
        if wait >= 0.25 and next(pending) and needsRedraw() then
            wait = 0
            refresh()
        end
    end)
    frame:Hide()
end

function UI.Show(tab)
    if not frame then build() end
    frame:Show()
    UI.Select(tab or current)
end

function UI.Toggle()
    if frame and frame:IsShown() then
        frame:Hide()
    else
        UI.Show()
    end
end

local openedByAH = false
ns.RegisterEvent("AUCTION_HOUSE_SHOW", function()
    if not ns.Setting("openWithAH") or (frame and frame:IsShown()) then return end
    UI.Show("Buy")
    openedByAH = true
    local ah = rawget(_G, "AuctionHouseFrame")
    if type(ah) == "table" then
        frame:ClearAllPoints()
        frame:SetPoint("TOPLEFT", ah, "TOPRIGHT", 8, 0)
    end
end)

ns.RegisterEvent("AUCTION_HOUSE_CLOSED", function()
    if openedByAH and frame then
        frame:Hide()
        frame:ClearAllPoints()
        frame:SetPoint("CENTER")
    end
    openedByAH = false
end)

-- Item names and icons arrive later than the first ask; redraw when they do (only if open).
ns.RegisterEvent("GET_ITEM_INFO_RECEIVED", function()
    if frame and frame:IsShown() then ns.Changed("item") end
end)

ns.AddCommand("show", "- open the FIREForever window (same as /fireforever)", function() UI.Show() end)
