-- FIREForever - UI: one window, sidebar navigation, shared widgets, four views.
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

local function money(c) return ns.Money.Format(c) end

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

-- Scrolling table with a fixed pool of rows (no frame per data item).
-- columns: { { title, width, justify } ... }; first column shows an icon and the item.
function UI.Table(parent, columns, visibleRows)
    local t = CreateFrame("Frame", nil, parent)
    t.columns, t.offset, t.data, t.rows = columns, 0, {}, {}
    local x = 0
    for _, col in ipairs(columns) do
        local h = UI.Text(t, "GameFontDisableSmall", C.dim, col[3])
        h:SetPoint("TOPLEFT", x + 6, 0)
        h:SetWidth(col[2] - 10)
        h:SetText(col[1])
        x = x + col[2]
    end
    for i = 1, visibleRows do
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
        local cx = 0
        for c, col in ipairs(columns) do
            local fs = UI.Text(r, "GameFontHighlightSmall", C.text, col[3])
            local pad = (c == 1) and ROW + 4 or 6
            fs:SetPoint("LEFT", cx + pad, 0)
            fs:SetWidth(col[2] - pad - 4)
            fs:SetWordWrap(false)
            r.cells[c] = fs
            cx = cx + col[2]
        end
        r:SetScript("OnEnter", function()
            r.wash:Show()
            if r.link and GameTooltip then
                GameTooltip:SetOwner(r, "ANCHOR_RIGHT")
                pcall(GameTooltip.SetHyperlink, GameTooltip, r.link)
                GameTooltip:Show()
            end
        end)
        r:SetScript("OnLeave", function()
            r.wash:Hide()
            if GameTooltip then GameTooltip:Hide() end
        end)
        t.rows[i] = r
    end
    t.empty = UI.Text(t, "GameFontDisableSmall", C.dim, "CENTER")
    t.empty:SetPoint("TOP", 0, -40)
    t.more = UI.Text(t, "GameFontDisableSmall", C.dim, "RIGHT")
    t.more:SetPoint("TOPRIGHT", t, "TOPRIGHT", -4, 0)
    t:EnableMouseWheel(true)
    t:SetScript("OnMouseWheel", function(_, delta)
        local maxOff = math.max(0, #t.data - #t.rows)
        t.offset = math.min(maxOff, math.max(0, t.offset - delta * 3))
        t:Render()
    end)

    -- render(row, item) fills r.cells[...], r.icon, r.link from one data item.
    function t:SetData(data, render, emptyText)
        self.data, self.render = data or {}, render
        self.offset = math.min(self.offset, math.max(0, #self.data - #self.rows))
        self.empty:SetText(emptyText or "")
        self:Render()
    end

    function t:Render()
        local n = #self.data
        shown(self.empty, n == 0)
        self.more:SetText(n > #self.rows and string.format("%d-%d of %d  (scroll)", self.offset + 1,
            math.min(n, self.offset + #self.rows), n) or "")
        for i, r in ipairs(self.rows) do
            local item = self.data[self.offset + i]
            if item then
                r.link = nil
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

---------------------------------------------------------------------------
-- Views
---------------------------------------------------------------------------
local views, order = {}, { "Overview", "Buy", "Sell", "Settings" }

local function note(parent, text)
    local fs = UI.Text(parent, "GameFontDisableSmall", C.dim)
    fs:SetPoint("TOPLEFT", 0, 0)
    fs:SetPoint("RIGHT", parent, "RIGHT")
    fs:SetText(text)
    return fs
end

-- Overview: four cards, actionable numbers first.
views.Overview = function(content)
    local v = CreateFrame("Frame", nil, content)
    v:SetAllPoints(content)
    local cards = {}
    local cw, ch = (W - SIDEBAR - 36) / 2, 92
    for i, key in ipairs({ "gold", "buy", "sell", "data" }) do
        local c = CreateFrame("Button", nil, v)
        c:SetSize(cw, ch)
        c:SetPoint("TOPLEFT", ((i - 1) % 2) * (cw + 12), -math.floor((i - 1) / 2) * (ch + 12))
        UI.Fill(c, C.panel)
        local bar = c:CreateTexture(nil, "ARTWORK")
        bar:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], 0.8)
        bar:SetPoint("TOPLEFT")
        bar:SetPoint("BOTTOMLEFT")
        bar:SetWidth(2)
        c.title = UI.Text(c, "GameFontDisableSmall", C.dim)
        c.title:SetPoint("TOPLEFT", 12, -10)
        c.value = UI.Text(c, "GameFontNormalLarge", C.text)
        c.value:SetPoint("TOPLEFT", 12, -28)
        c.sub = UI.Text(c, "GameFontHighlightSmall", C.dim)
        c.sub:SetPoint("TOPLEFT", 12, -56)
        c.sub:SetWidth(cw - 24)
        cards[key] = c
    end
    cards.buy:SetScript("OnClick", function() UI.Select("Buy") end)
    cards.sell:SetScript("OnClick", function() UI.Select("Sell") end)
    local foot = UI.Text(v, "GameFontDisableSmall", C.dim)
    foot:SetPoint("TOPLEFT", 0, -2 * (ch + 12) - 4)
    foot:SetPoint("RIGHT", v, "RIGHT")
    foot:SetText("Realised P&L and ROI need the transaction ledger, which is not built yet. "
        .. "Figures marked est. are estimates from current prices, not results.")

    function v.Refresh()
        local gold = GetMoney and GetMoney()
        cards.gold.title:SetText("LIQUID GOLD")
        cards.gold.value:SetText(gold and money(gold) or "unknown")
        cards.gold.sub:SetText("Gold on this character.")

        local buy = ns.Flips.BuyRows(gold)
        cards.buy.title:SetText("BUY NOW  >")
        cards.buy.value:SetText(#buy == 0 and "No flips yet" or (#buy .. " vendor flips"))
        cards.buy.sub:SetText(#buy == 0 and "Search the AH; flips below vendor price appear here."
            or string.format("Best +%s per item: %s.", money(buy[1].profit),
                ns.Prices.Item(buy[1].itemID) or ("item " .. buy[1].itemID)))

        local sell, unpriced = ns.Bags.SellRows()
        local ah, vendor = 0, 0
        for _, r in ipairs(sell) do
            if r.where == "ah" then ah = ah + r.total else vendor = vendor + r.total end
        end
        cards.sell.title:SetText("SELL FROM BAGS  >")
        cards.sell.value:SetText(money(ah + vendor) .. " est.")
        cards.sell.sub:SetText(string.format("AH %s, vendor %s.  %d items without a price.",
            money(ah), money(vendor), unpriced.count))

        cards.data.title:SetText("DATA")
        cards.data.value:SetText(rawget(_G, "Auctionator") and "Auctionator on" or "Auctionator off")
        color(cards.data.value, rawget(_G, "Auctionator") and C.good or C.bad)
        cards.data.sub:SetText(string.format("AH results: %s.  Bags: %s.",
            ago(ns.Flips.lastResultsAt), ago(ns.Bags.scannedAt)))
    end
    return v
end

views.Buy = function(content)
    local v = CreateFrame("Frame", nil, content)
    v:SetAllPoints(content)
    note(v, "Vendor flips from your AH searches, best profit per item first. Buy by hand: only the "
        .. "cheapest listings are flips, so check each listing's price and stack size.")
    local tbl = UI.Table(v, { { "Item", 180 }, { "AH each", 72, "RIGHT" }, { "Vendor", 72, "RIGHT" },
        { "Profit each", 80, "RIGHT" }, { "Listed", 50, "RIGHT" }, { "Seen", 56, "RIGHT" } }, 13)
    tbl:SetPoint("TOPLEFT", 0, -24)
    tbl:SetPoint("BOTTOMRIGHT")
    function v.Refresh()
        tbl:SetData(ns.Flips.BuyRows(GetMoney and GetMoney()), function(r, d)
            itemCell(r, d.itemID)
            r.cells[2]:SetText(money(d.buy))
            if not d.affordable then color(r.cells[2], C.bad) end
            r.cells[3]:SetText(money(d.vendor))
            r.cells[4]:SetText("+" .. money(d.profit))
            color(r.cells[4], C.good)
            r.cells[5]:SetText(d.listed and tostring(d.listed) or "?")
            r.cells[6]:SetText(ago(d.seenAt))
        end, "No vendor flips yet. Open the AH and search: results below vendor price land here.")
    end
    return v
end

views.Sell = function(content)
    local v = CreateFrame("Frame", nil, content)
    v:SetAllPoints(content)
    note(v, "Best place to sell what you hold. AH totals are after the 5% cut, before the deposit. "
        .. "Amber = price age unknown or older than your stale setting.")
    local tbl = UI.Table(v, { { "Item", 180 }, { "Have", 44, "RIGHT" }, { "Sell at", 60, "CENTER" },
        { "Price each", 80, "RIGHT" }, { "Total est.", 90, "RIGHT" } }, 12)
    tbl:SetPoint("TOPLEFT", 0, -24)
    tbl:SetPoint("BOTTOMRIGHT", 0, 18)
    local foot = UI.Text(v, "GameFontDisableSmall", C.dim)
    foot:SetPoint("BOTTOMLEFT")
    foot:SetPoint("RIGHT", v, "RIGHT")
    function v.Refresh()
        local rows, unpriced = ns.Bags.SellRows()
        tbl:SetData(rows, function(r, d)
            itemCell(r, d.itemID)
            r.cells[2]:SetText(d.count)
            r.cells[3]:SetText(d.where == "ah" and "AH" or "Vendor")
            color(r.cells[3], d.where == "ah" and C.accent or C.dim)
            r.cells[4]:SetText(money(d.unit))
            if d.stale then color(r.cells[4], C.warn) end
            r.cells[5]:SetText(money(d.total))
        end, "Nothing in your bags has a price yet.")
        local parts = {}
        for why, n in pairs(unpriced.reasons) do parts[#parts + 1] = n .. " " .. why end
        table.sort(parts)
        foot:SetText(unpriced.count == 0 and "Every item has a price."
            or ("Not shown: " .. table.concat(parts, ", ") .. "."))
    end
    return v
end

views.Settings = function(content)
    local v = CreateFrame("Frame", nil, content)
    v:SetAllPoints(content)
    local y = 0
    local function label(text, sub)
        local l = UI.Text(v, "GameFontHighlight", C.text)
        l:SetPoint("TOPLEFT", 0, y)
        l:SetText(text)
        local s = UI.Text(v, "GameFontDisableSmall", C.dim)
        s:SetPoint("TOPLEFT", 0, y - 16)
        s:SetText(sub)
        y = y - 46
        return l
    end
    local function numberBox(anchor, key, scale)
        local e = CreateFrame("EditBox", nil, v, "InputBoxTemplate")
        e:SetSize(60, 20)
        e:SetPoint("LEFT", anchor, "LEFT", 300, 0)
        e:SetAutoFocus(false)
        e:SetNumeric(true)
        local function load() e:SetText(string.format("%g", ns.Setting(key) / scale)) end
        e:SetScript("OnEnterPressed", function()
            local n = tonumber(e:GetText())
            if n and n >= (key == "staleDays" and 0 or 1) then
                ns.db.settings[key] = n * scale
                ns.Log("settings: %s = %d", key, n * scale)
                ns.Changed("settings")
            end
            load()
            e:ClearFocus()
        end)
        e:SetScript("OnEscapePressed", function() load() e:ClearFocus() end)
        e.Load = load
        return e
    end
    local minProfit = numberBox(label("Minimum flip profit (silver)",
        "Vendor flips earning less than this per item are ignored."), "minFlipProfit", 100)
    local stale = numberBox(label("Stale price after (days)",
        "Older Auctionator prices are shown amber in Sell."), "staleDays", 1)
    local openLabel = label("Open with the auction house", "Shows this window beside the AH.")
    local toggle = UI.Button(v, "", 60, 20, function()
        ns.db.settings.openWithAH = not ns.Setting("openWithAH")
        ns.Changed("settings")
    end)
    toggle:SetPoint("LEFT", openLabel, "LEFT", 300, 0)
    local diag = label("Diagnostics", "Results print to chat.")
    local st = UI.Button(v, "Run selftest", 100, 20, function() ns.HandleSlash("selftest") end)
    st:SetPoint("LEFT", diag, "LEFT", 300, 0)
    local dl = UI.Button(v, "Debug log", 90, 20, function() ns.HandleSlash("debug log") end)
    dl:SetPoint("LEFT", st, "RIGHT", 8, 0)
    function v.Refresh()
        minProfit.Load()
        stale.Load()
        toggle.label:SetText(ns.Setting("openWithAH") and "On" or "Off")
        color(toggle.label, ns.Setting("openWithAH") and C.good or C.dim)
    end
    return v
end

---------------------------------------------------------------------------
-- Window
---------------------------------------------------------------------------
local frame, built, current = nil, {}, "Overview"
-- Which data kinds each view shows; a view redraws only when one of them changed.
local NEEDS = {
    Overview = { buy = true, sell = true, settings = true, item = true },
    Buy = { buy = true, settings = true, item = true },
    Sell = { sell = true, settings = true, item = true },
    Settings = { settings = true },
}
local pending = {}

function UI.MarkDirty(what)
    pending[what or "all"] = true
    if what == "settings" or what == "item" then ns.Bags.sellDirty = true end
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
    frame.footer:SetText(string.format("v%s   |   AH results %s   |   bags %s   |   prices: Auctionator",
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
    frame.heading:SetText(name)
    refresh()
end

local function build()
    frame = CreateFrame("Frame", "FIREForeverFrame", UIParent)
    UI.frame = frame
    frame:SetSize(W, H)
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
        b.label:SetText(name)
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

    -- Redraw at most 4 times a second, only while shown and only if something changed.
    local wait = 0
    frame:SetScript("OnUpdate", function(_, elapsed)
        wait = wait + (elapsed or 0)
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
