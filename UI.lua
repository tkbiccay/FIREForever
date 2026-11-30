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

---------------------------------------------------------------------------
-- Views
---------------------------------------------------------------------------
local views, order = {}, { "Overview", "Buy", "Sell", "Market", "Portfolio", "Reports", "Settings" }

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
    local cards, keys, ch = {}, { "gold", "buy", "sell", "data" }, 92
    for _, key in ipairs(keys) do
        local c = CreateFrame("Button", nil, v)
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
        c.sub:SetPoint("RIGHT", c, "RIGHT", -12, 0)
        cards[key] = c
    end
    -- Two cards per row, sized from the current width.
    local function layout()
        local w = v:GetWidth()
        local cw = math.floor((((type(w) == "number" and w > 0) and w or (W - SIDEBAR - 32)) - 12) / 2)
        for i, key in ipairs(keys) do
            local c = cards[key]
            c:SetSize(cw, ch)
            c:ClearAllPoints()
            c:SetPoint("TOPLEFT", ((i - 1) % 2) * (cw + 12), -math.floor((i - 1) / 2) * (ch + 12))
        end
    end
    layout()
    v:SetScript("OnSizeChanged", layout)
    cards.buy:SetScript("OnClick", function() UI.Select("Buy") end)
    cards.sell:SetScript("OnClick", function() UI.Select("Sell") end)
    cards.data:SetScript("OnClick", function() UI.Select("Market") end)
    local foot = UI.Text(v, "GameFontDisableSmall", C.dim)
    foot:SetPoint("TOPLEFT", 0, -2 * (ch + 12) - 4)
    foot:SetPoint("RIGHT", v, "RIGHT")


    function v.Refresh()
        local gold = GetMoney and GetMoney()
        local today = ns.Flips.Today()
        local g = ns.History.GoldSummary(ns.db, today, 7)
        cards.gold.title:SetText(g.chars > 1 and string.format("ACCOUNT GOLD (%d characters)", g.chars)
            or "GOLD")
        cards.gold.value:SetText(money(g.chars > 0 and g.total or gold or 0))
        local change = g.change and string.format("7 days: %s%s%s.", g.change >= 0 and "+" or "",
            money(g.change), g.partial > 0 and string.format(" (%d new characters left out)", g.partial) or "")
            or "7-day change shows after a week of data."
        cards.gold.sub:SetText(string.format("This character %s.  %s", gold and money(gold) or "?", change))
        color(cards.gold.sub, not g.change and C.dim or g.change >= 0 and C.good or C.bad)

        local buy = ns.Flips.BuyRows(gold)
        cards.buy.title:SetText("BUY NOW  >")
        cards.buy.value:SetText(#buy == 0 and "Nothing yet" or (#buy .. " opportunities"))
        local _, plan = ns.Depth.Plan(buy, gold)
        cards.buy.sub:SetText(#buy == 0 and "Search the AH or open a merchant: deals appear here."
            or plan.qty > 0 and string.format("Plan: %d units for %s, +%s est. (live listings).", plan.qty,
                money(plan.cost), money(plan.profit))
            or string.format("Best +%s per item: %s. Click it in Buy for live depth.", money(buy[1].profit),
                ns.Prices.Item(buy[1].itemID) or ("item " .. buy[1].itemID)))

        local sell, unpriced = ns.Bags.SellRows()
        local ah, vendor, hold = 0, 0, 0
        for _, r in ipairs(sell) do
            if r.where == "ah" then ah = ah + r.total
            elseif r.where == "hold" then hold = hold + 1
            else vendor = vendor + r.total end
        end
        cards.sell.title:SetText("SELL FROM BAGS  >")
        cards.sell.value:SetText(money(ah + vendor) .. " est.")
        cards.sell.sub:SetText(string.format("AH %s, vendor %s.  %d to hold, %d without a price.",
            money(ah), money(vendor), hold, unpriced.count))

        local rep = ns.Ledger.Report(ns.db, time() - 7 * 86400, nil)
        if rep.sales > 0 or rep.buys > 0 then
            foot:SetText(string.format("Realised profit, 7 days: %s%s from %d sales (ROI %s). est. = estimate "
                .. "from current prices, not a result.", rep.profit >= 0 and "+" or "", money(rep.profit), rep.sales,
                rep.roi and (rep.roi .. "%") or "n/a"))
            color(foot, rep.profit >= 0 and C.good or C.bad)
        else
            foot:SetText("No AH sales recorded yet: open your mailbox after AH activity and Reports fills in. "
                .. "est. = estimate from current prices, not a result.")
            color(foot, C.dim)
        end

        local tracked = ns.db and ns.db.prices and ns.db.prices.count or 0
        cards.data.title:SetText("MARKET DATA  >")
        cards.data.value:SetText(tracked .. " items tracked")
        cards.data.sub:SetText(string.format("Auctionator %s.  AH results %s.  Bags %s.",
            rawget(_G, "Auctionator") and "on" or "off", ago(ns.Flips.lastResultsAt), ago(ns.Bags.scannedAt)))
    end
    return v
end

local KIND = { vendor = "Vendor", relist = "Relist", merchant = "Merchant" }

views.Buy = function(content)
    local v = CreateFrame("Frame", nil, content)
    v:SetAllPoints(content)
    note(v, "Best profit per item first. Click a row (AH open): Auctionator searches it, FIREForever reads the "
        .. "live listings and plans how many to buy with your gold. You buy.")
    local plan = UI.Text(v, "GameFontHighlightSmall", C.text)
    plan:SetPoint("TOPLEFT", 0, -26)
    plan:SetPoint("RIGHT", v, "RIGHT")
    local tbl = UI.Table(v, { { "Item", 130 }, { "Type", 56 }, { "Buy", 62, "RIGHT" },
        { "Sell at", 62, "RIGHT" }, { "Each", 58, "RIGHT" }, { "Plan", 96, "RIGHT" }, { "Info", 56, "RIGHT" } })
    tbl:SetPoint("TOPLEFT", 0, -46)
    tbl:SetPoint("BOTTOMRIGHT", 0, 18)
    tbl.onClick = function(d) ns.Handoff.Buy(d) end
    local cover = UI.Text(v, "GameFontDisableSmall", C.dim)
    cover:SetPoint("BOTTOMLEFT")
    cover:SetPoint("RIGHT", v, "RIGHT")
    function v.Refresh()
        ns.Flips.SweepPending()
        local s = ns.Flips.scan
        cover:SetText(s.results == 0 and "No AH search this session yet." or string.format(
            "Last search: %d rows, %d items, %d evaluated, %d waiting for item data, %d unresolved%s.",
            s.results, s.items, s.evaluated, ns.Flips.pendingCount, s.unresolved,
            s.historyFull > 0 and string.format(", %d not added to full history", s.historyFull) or ""))
        local gold = GetMoney and GetMoney()
        local rows = ns.Flips.BuyRows(gold)
        local alloc, tot = ns.Depth.Plan(rows, gold)
        local planned = 0
        for _, a in pairs(alloc) do if a.qty > 0 then planned = planned + 1 end end
        plan:SetText(planned == 0 and "Plan: no live depth yet. Click a Vendor or Relist row with the AH open."
            or string.format("Plan: spend %s for +%s est. on %d items (listings from the last %d min; relist "
                .. "if all resell at the median). %s left%s.", money(tot.cost), money(tot.profit), planned,
                math.floor(ns.Depth.FRESH_SECONDS / 60), money(tot.left),
                ns.Setting("reserveGold") > 0 and string.format(", %dg kept in reserve", ns.Setting("reserveGold"))
                    or ""))
        color(plan, planned > 0 and C.good or C.dim)
        tbl:SetData(rows, function(r, d)
            itemCell(r, d.itemID)
            local deal = ns.Flips.found[d.key]
            local a = alloc[d.key]
            if a then
                r.cells[6]:SetText(string.format("%d = +%s", a.qty, ns.Money.Short(a.profit)))
                color(r.cells[6], C.good)
            elseif deal and deal.depth and ns.Depth.Fresh(deal) and deal.depth.qty > 0 then
                r.cells[6]:SetText("no gold")
                color(r.cells[6], C.bad)
            elseif deal and deal.depth and ns.Depth.Fresh(deal) then
                r.cells[6]:SetText("none at price")
                color(r.cells[6], C.dim)
            elseif d.kind ~= "merchant" then
                r.cells[6]:SetText(deal and deal.depth and "stale: click" or "click")
                color(r.cells[6], C.dim)
            end
            r.cells[2]:SetText(KIND[d.kind] or d.kind)
            color(r.cells[2], d.kind == "relist" and C.warn or C.dim)
            r.cells[3]:SetText(money(d.buy))
            if not d.affordable then color(r.cells[3], C.bad) end
            r.cells[4]:SetText(money(d.sellAt))
            r.cells[5]:SetText("+" .. money(d.profit))
            color(r.cells[5], C.good)
            local dp = deal and deal.depth
            local depthTip = dp and string.format(" Live: %d units at or under %s cost %s (+%s)%s%s, read %s.",
                dp.qty, money(ns.Deals.MaxBuy(dp.net, ns.Flips.MinProfit()) or 0), money(dp.cost), money(dp.profit),
                dp.partial and ", list incomplete" or "", dp.ownUnknown and ", your own auctions may be included"
                or "", ago(dp.at)) or ""
            if d.kind == "relist" then
                r.cells[7]:SetText(d.days .. "d data")
                r.tip = string.format("Median lowest ask over %d days: %s. Asks are not sales: it may take "
                    .. "time to sell at that price.", d.days, money(d.sellAt)) .. depthTip
            elseif d.kind == "merchant" then
                r.cells[7]:SetText(d.where or "")
                r.tip = string.format("Sold by %s for %s each. AH value from %s.", d.where or "?",
                    money(d.buy), d.source or "?")
            else
                r.cells[7]:SetText(d.listed and (d.listed .. " listed") or ago(d.seenAt))
                r.tip = "Seen " .. ago(d.seenAt) .. ". Listing count covers all prices, not only the cheapest."
                    .. depthTip
            end
        end, "Nothing yet. Search the AH (any search) or open a merchant: deals land here.")
    end
    return v
end

views.Sell = function(content)
    local v = CreateFrame("Frame", nil, content)
    v:SetAllPoints(content)
    note(v, "Best place to sell, after the 5% cut, before deposit. Click an AH row (AH open) to put it on your "
        .. "cursor for the sell slot. Hold: price far under its median. Amber: price age unknown or stale.")
    local tbl = UI.Table(v, { { "Item", 170 }, { "Have", 44, "RIGHT" }, { "Sell at", 60, "CENTER" },
        { "Price each", 80, "RIGHT" }, { "Total est.", 90, "RIGHT" } })
    tbl:SetPoint("TOPLEFT", 0, -32)
    tbl:SetPoint("BOTTOMRIGHT", 0, 18)
    tbl.onClick = function(d) ns.Handoff.Sell(d) end
    local foot = UI.Text(v, "GameFontDisableSmall", C.dim)
    foot:SetPoint("BOTTOMLEFT")
    foot:SetPoint("RIGHT", v, "RIGHT")
    local WHERE = { ah = "AH", vendor = "Vendor", hold = "Hold" }
    function v.Refresh()
        local rows, unpriced = ns.Bags.SellRows()
        tbl:SetData(rows, function(r, d)
            itemCell(r, d.itemID)
            r.cells[2]:SetText(d.count)
            r.cells[3]:SetText(WHERE[d.where])
            color(r.cells[3], d.where == "ah" and C.accent or d.where == "hold" and C.warn or C.dim)
            r.cells[4]:SetText(money(d.unit))
            if d.stale then color(r.cells[4], C.warn) end
            r.cells[5]:SetText(money(d.total))
            if d.where == "hold" then
                color(r.cells[5], C.dim)
                r.tip = string.format("Latest lowest ask %s, 30-day median %s. Listing now gives away %d%%; "
                    .. "list near the median or wait. Total is at the median: not counted in estimates.",
                    money(d.now), money(d.unit), math.floor((d.unit - d.now) * 100 / d.unit))
            end
        end, "Nothing in your bags has a price yet.")
        local parts = {}
        for why, n in pairs(unpriced.reasons) do parts[#parts + 1] = n .. " " .. why end
        table.sort(parts)
        foot:SetText(unpriced.count == 0 and "Every item has a price."
            or ("Not shown: " .. table.concat(parts, ", ") .. "."))
    end
    return v
end

views.Market = function(content)
    local v = CreateFrame("Frame", nil, content)
    v:SetAllPoints(content)
    note(v, "Lowest ask per day, recorded from your AH searches and Auctionator. Change = latest vs 30-day "
        .. "median. Most recently seen first.")
    local filter = CreateFrame("EditBox", nil, v, "InputBoxTemplate")
    filter:SetSize(160, 18)
    filter:SetPoint("TOPRIGHT", 0, -12)
    filter:SetAutoFocus(false)
    filter:SetScript("OnTextChanged", function() ns.Changed("market") end)
    filter:SetScript("OnEscapePressed", function() filter:SetText("") filter:ClearFocus() end)
    filter:SetScript("OnEnterPressed", function() filter:ClearFocus() end)
    local hint = UI.Text(v, "GameFontDisableSmall", C.dim, "RIGHT")
    hint:SetPoint("RIGHT", filter, "LEFT", -10, 0)
    hint:SetText("Filter by name")
    local tbl = UI.Table(v, { { "Item", 150 }, { "Latest", 66, "RIGHT" }, { "Median", 66, "RIGHT" },
        { "Low", 60, "RIGHT" }, { "High", 60, "RIGHT" }, { "Days", 36, "RIGHT" }, { "Change", 50, "RIGHT" } })
    tbl:SetPoint("TOPLEFT", 0, -50)
    tbl:SetPoint("BOTTOMRIGHT")
    function v.Refresh()
        local rows = ns.History.MarketRows(ns.db, ns.Flips.Today())
        local text = string.lower(filter:GetText() or "")
        if text ~= "" then
            local keep = {}
            for _, s in ipairs(rows) do
                local name = ns.Prices.Item(s.itemID)
                if name and string.find(string.lower(name), text, 1, true) then keep[#keep + 1] = s end
            end
            rows = keep
        end
        tbl:SetData(rows, function(r, s)
            itemCell(r, s.itemID)
            r.cells[2]:SetText(money(s.last))
            r.cells[3]:SetText(money(s.median))
            r.cells[4]:SetText(money(s.min))
            r.cells[5]:SetText(money(s.max))
            r.cells[6]:SetText(s.days)
            r.cells[7]:SetText((s.change > 0 and "+" or "") .. s.change .. "%")
            color(r.cells[7], s.change <= -20 and C.good or s.change >= 20 and C.bad or C.dim)
            r.tip = string.format("Last seen %d day(s) ago. %d days of data in the last 30.",
                ns.Flips.Today() - s.lastDay, s.days)
        end, text ~= "" and "No tracked item matches." or
            "No price history yet. Every AH search records the lowest ask of each item it shows.")
    end
    return v
end

-- Per-item value for open stock: fresh Auctionator, else 30-day median of AH-search lows.
local function unitValue(itemID, today)
    if not itemID then return nil end
    local ah = ns.Prices.Auction(itemID)
    local age = ah and ns.Prices.AuctionAge(itemID)
    if ah and age and age <= ns.Setting("staleDays") then return ah, "Auctionator" end
    local s = ns.db.prices and ns.History.Stats(ns.db, itemID, today)
    if s and s.days >= ns.Flips.MIN_DAYS then return s.median, s.days .. "d median" end
    return nil
end

local function ledgerItemCell(r, e)
    local id = e.itemID or ns.Prices.IDFromName(e.item)
    if id then
        itemCell(r, id)
    else
        r.cells[1]:SetText(e.item)
    end
end

views.Portfolio = function(content)
    local v = CreateFrame("Frame", nil, content)
    v:SetAllPoints(content)
    local head = note(v, "")
    local tbl = UI.Table(v, { { "Item", 170 }, { "Qty", 44, "RIGHT" }, { "Cost", 80, "RIGHT" },
        { "Value est.", 80, "RIGHT" }, { "If sold est.", 90, "RIGHT" } })
    tbl:SetPoint("TOPLEFT", 0, -32)
    tbl:SetPoint("BOTTOMRIGHT")
    function v.Refresh()
        local today = ns.Flips.Today()
        local rows, cost, value, unvalued = ns.Ledger.OpenLots(ns.db), 0, 0, 0
        for _, l in ipairs(rows) do
            local id = l.itemID or ns.Prices.IDFromName(l.item)
            local unit, source = unitValue(id, today)
            l.value = unit and unit * l.qty or nil
            l.net = unit and (math.floor(unit * (1 - ns.Deals.AH_CUT)) * l.qty - l.cost) or nil
            l.source = source
            cost = cost + l.cost
            if l.value then value = value + l.value else unvalued = unvalued + 1 end
        end
        head:SetText(string.format("Stock bought on the AH and not yet sold: cost %s, value est. %s%s. "
            .. "If sold = value after the 5%% cut minus cost.", money(cost), money(value),
            unvalued > 0 and string.format(" (%d items without a price)", unvalued) or ""))
        tbl:SetData(rows, function(r, l)
            ledgerItemCell(r, l)
            r.cells[2]:SetText(l.qty)
            r.cells[3]:SetText(money(l.cost))
            r.cells[4]:SetText(l.value and money(l.value) or "no price")
            if not l.value then color(r.cells[4], C.dim) end
            if l.net then
                r.cells[5]:SetText((l.net >= 0 and "+" or "") .. money(l.net))
                color(r.cells[5], l.net >= 0 and C.good or C.bad)
            end
            r.tip = l.source and ("Value from " .. l.source .. ".") or "No fresh price for this item."
        end, "Nothing held from recorded purchases. Purchases are recorded from AH invoice mail.")
    end
    return v
end

views.Reports = function(content)
    local v = CreateFrame("Frame", nil, content)
    v:SetAllPoints(content)
    local period = 7
    local buttons = {}
    for i, p in ipairs({ { 7, "7 days" }, { 30, "30 days" }, { 0, "All" } }) do
        local b = UI.Button(v, p[2], 64, 18, function()
            period = p[1]
            ns.Changed("ledger")
        end)
        b:SetPoint("TOPLEFT", (i - 1) * 70, 0)
        buttons[p[1]] = b
    end
    local lines = {}
    for i = 1, 3 do
        lines[i] = UI.Text(v, i == 1 and "GameFontNormal" or "GameFontHighlightSmall", i == 1 and C.text or C.dim)
        lines[i]:SetPoint("TOPLEFT", 0, -24 - (i - 1) * 18)
        lines[i]:SetPoint("RIGHT", v, "RIGHT")
    end
    local tbl = UI.Table(v, { { "Item", 170 }, { "Type", 44 }, { "Qty", 40, "RIGHT" },
        { "Amount", 80, "RIGHT" }, { "When (est.)", 90, "RIGHT" } })
    lines[3]:SetWordWrap(true)
    tbl:SetPoint("TOPLEFT", 0, -96)
    tbl:SetPoint("BOTTOMRIGHT")
    function v.Refresh()
        for p, b in pairs(buttons) do color(b.label, p == period and C.accent or C.text) end
        local fromT = period > 0 and (time() - period * 86400) or nil
        local r = ns.Ledger.Report(ns.db, fromT, nil)
        lines[1]:SetText(string.format("Realised profit %s%s   |   ROI %s   |   %d sales",
            r.profit >= 0 and "+" or "", money(r.profit), r.roi and (r.roi .. "%") or "n/a", r.sales))
        color(lines[1], r.profit > 0 and C.good or r.profit < 0 and C.bad or C.text)
        lines[2]:SetText(string.format("Proceeds %s minus cost %s.  AH cut paid %s.  Bought %d times for %s.",
            money(r.proceeds), money(r.cogs), money(r.fees), r.buys, money(r.spent)))
        lines[3]:SetText((r.unknownUnits > 0 and string.format("Sales with no recorded purchase: %d units, %s "
            .. "proceeds (not profit). ", r.unknownUnits, money(r.unknownProceeds)) or "")
            .. "Sales are matched to your AH purchases first in, first out, so farmed or crafted stock of "
            .. "the same item counts against them. Lost deposits are not included yet.")
        tbl:SetData(ns.Ledger.Recent(ns.db, 200), function(row, e)
            ledgerItemCell(row, e)
            row.cells[2]:SetText(e.kind == "buy" and "Buy" or "Sale")
            color(row.cells[2], e.kind == "buy" and C.dim or C.accent)
            row.cells[3]:SetText(e.qty)
            row.cells[4]:SetText(money(e.kind == "buy" and e.gross or (e.gross - e.fee)))
            row.cells[5]:SetText(date and date("%d %b %H:00", e.t) or tostring(e.t))
            row.tip = e.kind == "sell" and string.format("Sold for %s, AH cut %s.", money(e.gross), money(e.fee))
                or nil
        end, "No AH purchases or sales recorded yet. Open your mailbox after AH activity: "
            .. "FIREForever reads the invoices.")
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
            local min = (key == "staleDays" or key == "reserveGold") and 0 or 1
            if key == "relistCapPct" and n then n = math.min(n, 100) end
            if n and n >= min then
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
    local reserve = numberBox(label("Gold reserve (gold)",
        "The buy plan never spends this much of your gold."), "reserveGold", 1)
    local cap = numberBox(label("Relist cap (% of spendable gold)",
        "Most one relist item may take; vendor flips are not capped."), "relistCapPct", 1)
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
        reserve.Load()
        cap.Load()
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
    Overview = { buy = true, sell = true, settings = true, item = true, gold = true, market = true, ledger = true },
    Buy = { buy = true, settings = true, item = true, scan = true },
    Sell = { sell = true, settings = true, item = true, market = true },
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
        if (current == "Buy" or current == "Overview") and wait >= 30 then pending.buy = true end -- ages out depth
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
