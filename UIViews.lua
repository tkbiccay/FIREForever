-- FIREForever - UIViews: the window's views (Overview, Buy, Sell, Market, Portfolio, Reports,
-- Settings). Each builds its frame once and redraws in v.Refresh().
-- Copyright (C) 2026 tkbiccay
-- This program is free software: you can redistribute it and/or modify it under the
-- terms of the GNU General Public License v3 or later. See LICENSE for details.
--
-- Presentation only; loads after UI.lua. Lua 5.1, plain ASCII.

local _, ns = ...
ns = ns or {}

local UI = ns.UI
local views, C, W, SIDEBAR = UI.views, UI.C, UI.W, UI.SIDEBAR
local ago, itemCell, color = UI.Ago, UI.ItemCell, UI.Color

local function money(c) return ns.Money.Format(c) end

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
    local cards, keys, ch = {}, { "gold", "buy", "sell", "data" }, 80
    for _, key in ipairs({ "next", "gold", "buy", "sell", "data" }) do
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
    -- The next-action card across the top, then two cards per row, sized from the current width.
    local function layout()
        local w = v:GetWidth()
        w = (type(w) == "number" and w > 0) and w or (W - SIDEBAR - 32)
        local cw = math.floor((w - 12) / 2)
        cards.next:SetSize(w, ch)
        cards.next:ClearAllPoints()
        cards.next:SetPoint("TOPLEFT")
        for i, key in ipairs(keys) do
            local c = cards[key]
            c:SetSize(cw, ch)
            c:ClearAllPoints()
            c:SetPoint("TOPLEFT", ((i - 1) % 2) * (cw + 12), -(math.floor((i - 1) / 2) + 1) * (ch + 12))
        end
    end
    layout()
    v:SetScript("OnSizeChanged", layout)
    cards.buy:SetScript("OnClick", function() UI.Select("Buy") end)
    cards.sell:SetScript("OnClick", function() UI.Select("Sell") end)
    cards.data:SetScript("OnClick", function() UI.Select("Market") end)
    local nextStep
    cards.next:SetScript("OnClick", function()
        if not nextStep then return end
        if nextStep.step == "scan" and ns.Handoff.ahOpen then return ns.Scan.Start() end
        if nextStep.view then UI.Select(nextStep.view) end
    end)
    local foot = UI.Text(v, "GameFontDisableSmall", C.dim)
    foot:SetPoint("TOPLEFT", 0, -3 * (ch + 12) - 4)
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
        local actionable = 0
        for _, row in ipairs(buy) do if row.kind == "vendor" then actionable = actionable + 1 end end
        cards.buy.title:SetText("OPPORTUNITIES  >")
        cards.buy.value:SetText(#buy == 0 and "Nothing yet" or (#buy .. " opportunities"))
        local alloc, plan = ns.Depth.Plan(buy, gold)
        -- Units of direct deals and crafts are counted apart: crafts are bought from Professions.
        plan.crafts, plan.craftCost, plan.craftProfit = 0, 0, 0
        for key, a in pairs(alloc) do
            if key:match("^craft:") then
                plan.crafts, plan.qty = plan.crafts + a.qty, plan.qty - a.qty
                plan.craftCost, plan.craftProfit = plan.craftCost + a.cost, plan.craftProfit + a.profit
            end
        end
        cards.buy.sub:SetText(#buy == 0 and "Search the AH or open a merchant: deals appear here."
            or (plan.qty > 0 or plan.crafts > 0) and string.format("Plan: %d units (Buy) for %s, +%s; %d crafts "
                .. "(Professions) for %s, +%s. Live listings.", plan.qty, money(plan.cost - plan.craftCost),
                money(plan.profit - plan.craftProfit), plan.crafts, money(plan.craftCost), money(plan.craftProfit))
            or string.format("Best +%s per item: %s. Click it in Buy for live depth.", money(buy[1].profit),
                ns.Prices.Item(buy[1].itemID) or ("item " .. buy[1].itemID)))

        local sell, unpriced = ns.Bags.SellRows()
        local ah, vendor, hold = 0, 0, 0
        for _, r in ipairs(sell) do
            if r.where == "ah" then ah = ah + r.total
            elseif r.where == "hold" then hold = hold + 1
            elseif r.where == "vendor" then vendor = vendor + r.total end
        end
        cards.sell.title:SetText("SELL FROM BAGS  >")
        cards.sell.value:SetText(money(ah + vendor) .. " est.")
        cards.sell.sub:SetText(string.format("AH %s, vendor %s.  %d to hold, %d without a price.",
            money(ah), money(vendor), hold, unpriced.count))

        local rep = ns.Ledger.Report(ns.db, time() - 7 * 86400, nil)
        if rep.sales > 0 or rep.buys > 0 or rep.depositsPaid > 0 then
            foot:SetText(string.format("Trading result, 7 days (estimate): %s%s from %d sales, %s%s from AH "
                .. "invoices%s. est. = estimate from current prices.", rep.profit >= 0 and "+" or "",
                money(rep.profit), rep.sales, rep.confirmedProfit >= 0 and "+" or "", money(rep.confirmedProfit),
                rep.incomplete and " (incomplete: see Reports)" or ""))
            color(foot, rep.profit >= 0 and C.good or C.bad)
        else
            foot:SetText("No AH sales recorded yet: open your mailbox after AH activity and Reports fills in. "
                .. "est. = estimate from current prices, not a result.")
            color(foot, C.dim)
        end

        -- Next action: the cycle step that pays most right now (Cycle.Next decides).
        local reposts, listed = 0, #ns.Owned.list
        for _, r in ipairs(ns.Owned.Rows()) do
            if r.advice and (r.advice.action == "undercut" or r.advice.action == "loss") then reposts = reposts + 1 end
        end
        local postN, vendorN = 0, 0
        for _, r in ipairs(sell) do
            if r.where == "ah" then postN = postN + 1 elseif r.where == "vendor" then vendorN = vendorN + 1 end
        end
        local hasMail = rawget(_G, "HasNewMail")
        local okMail, mail = false, nil
        if type(hasMail) == "function" then okMail, mail = pcall(hasMail) end
        -- Scanned = a complete one-click scan; a manual search counts only where one-click scan is unavailable.
        local S = ns.Scan
        local lastScan = S.completeAt or (not S.Available() and ns.Flips.lastResultsAt) or nil
        local stopped = S.last and not S.last.complete and S.last.why or nil
        local step = ns.Cycle.Next({ now = time(), lastScan = lastScan, scanning = S.Active(), scanPages = S.pages,
            stopped = stopped, ahOpen = ns.Handoff.ahOpen,
            newMail = okMail and mail and true or false, reposts = reposts, deals = actionable, plan = plan,
            post = { n = postN, total = ah }, vendor = { n = vendorN, total = vendor }, listed = listed })
        if not nextStep or nextStep.step ~= step.step then ns.Log("cycle: next step %s", step.step) end
        nextStep = step
        cards.next.title:SetText(step.view and "NEXT STEP  >" or "NEXT STEP")
        cards.next.value:SetText(step.title)
        cards.next.sub:SetText(step.detail)
        color(cards.next.value, step.step == "done" and C.good or C.accent)

        local tracked = ns.db and ns.db.prices and ns.db.prices.count or 0
        cards.data.title:SetText("MARKET DATA  >")
        cards.data.value:SetText(tracked .. " items tracked")
        cards.data.sub:SetText(string.format("Auctionator %s.  AH results %s.  Bags %s.",
            rawget(_G, "Auctionator") and "on" or "off", ago(ns.Flips.lastResultsAt), ago(ns.Bags.scannedAt)))
    end
    return v
end

local KIND = { vendor = "Vendor", relist = "Relist", merchant = "Merchant" }

-- Plan summary shared by Buy, Vendor and Professions (one allocation, so gold is never counted twice).
local function planText(alloc, tot)
    local planned, sure, spec = 0, 0, 0
    for key, a in pairs(alloc) do
        if a.qty > 0 then planned = planned + 1 end
        if key:match("^vendor:") or key:match("^craft:") then sure = sure + a.profit else spec = spec + a.profit end
    end
    if planned == 0 then return nil end
    return string.format("Plan: spend %s on %d deals: +%s guaranteed (vendor), +%s if relists sell "
        .. "(listings from the last %d min). %s left%s.", money(tot.cost), planned, money(sure), money(spec),
        math.floor(ns.Depth.FRESH_SECONDS / 60), money(tot.left),
        ns.Setting("reserveGold") > 0 and string.format(", %dg kept in reserve", ns.Setting("reserveGold")) or "")
end

-- Buy and Vendor flips share one view; kind filters the rows. The plan is always allocated across every deal,
-- so gold is never counted twice between the two tabs.
local function buyView(content, kind)
    local v = CreateFrame("Frame", nil, content)
    v:SetAllPoints(content)
    note(v, kind == "vendor"
        and ("AH listings under what a vendor pays: buy, then sell to any vendor. Sure exit, any margin. Click a row "
            .. "(AH open) for the live listings and how many to buy; biggest planned total first.")
        or ("Best profit per item first. Click a row (AH open): Auctionator searches it, FIREForever reads the "
            .. "live listings and plans how many to buy with your gold. You buy."))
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
            "Last search: %d items checked%s. Profitable deals only.", s.evaluated,
            ns.Flips.pendingCount > 0 and string.format(", %d still loading", ns.Flips.pendingCount) or ""))
        local gold = GetMoney and GetMoney()
        local rows = ns.Flips.BuyRows(gold)
        local alloc, tot = ns.Depth.Plan(rows, gold)
        -- Profitable now only: a deal whose fresh live listings hold nothing at a profitable price is hidden
        -- (it returns when the listings change).
        local live = {}
        for _, r in ipairs(rows) do
            local deal = ns.Flips.found[r.key]
            local dp = deal and deal.depth
            if not (dp and dp.qty == 0 and ns.Depth.Fresh(deal)) then live[#live + 1] = r end
        end
        rows = live
        if kind then
            local only = {}
            for _, r in ipairs(rows) do if r.kind == kind then only[#only + 1] = r end end
            table.sort(only, function(a, b)
                local pa, pb = alloc[a.key] and alloc[a.key].profit or 0, alloc[b.key] and alloc[b.key].profit or 0
                if pa ~= pb then return pa > pb end
                if a.profit ~= b.profit then return a.profit > b.profit end
                return a.key < b.key
            end)
            rows = only
        end
        local text = planText(alloc, tot)
        plan:SetText(text or "No funded plan. Check vendor deals with the AH open.")
        color(plan, text and C.good or C.dim)
        tbl:SetData(rows, function(r, d)
            itemCell(r, d.itemID)
            local deal = ns.Flips.found[d.key]
            local a = alloc[d.key]
            if a then
                r.cells[6]:SetText(string.format("%d = +%s", a.qty, ns.Money.Short(a.profit)))
                color(r.cells[6], C.good)
            elseif d.kind == "relist" or d.kind == "merchant" then
                r.cells[6]:SetText("Estimate only")
                color(r.cells[6], C.warn)
            elseif deal and deal.depth and ns.Depth.Fresh(deal) and deal.depth.qty > 0 then
                r.cells[6]:SetText("no gold")
                color(r.cells[6], C.bad)
            elseif d.kind ~= "merchant" then
                r.cells[6]:SetText(deal and deal.depth and "stale: click" or "click")
                color(r.cells[6], C.dim)
            end
            r.cells[2]:SetText(KIND[d.kind] or d.kind)
            color(r.cells[2], d.kind == "relist" and C.warn or C.dim)
            r.cells[3]:SetText(money(d.buy))
            if not d.affordable then color(r.cells[3], C.bad) end
            r.cells[4]:SetText(money(d.sellAt))
            local market = d.kind == "relist" or d.kind == "merchant"
            local scenario = market and ns.Deals.ScenarioProfit(d.profit)
            r.cells[5]:SetText(market and ("~+" .. money(scenario or 0)) or ("+" .. money(d.profit)))
            color(r.cells[5], market and C.warn or C.good)
            local dp = deal and deal.depth
            local from = d.source and (" Found in " .. d.source .. ": click to check the live listings.") or ""
            local depthTip = dp and string.format(" Live: %d units at or under %s cost %s (+%s)%s%s, read %s.",
                dp.qty, money(ns.Deals.MaxBuy(dp.net, ns.Flips.MinFor(d.kind)) or 0), money(dp.cost), money(dp.profit),
                dp.partial and ", list incomplete" or "", dp.ownUnknown and ", your own auctions may be included"
                or "", ago(dp.at)) or ""
            if d.kind == "relist" then
                r.cells[7]:SetText(d.sold and string.format("~%g/day", d.sold) or (d.days .. "d data"))
                r.tip = string.format("Relist target %s (%d days of data). Estimated %s sales/day on "
                    .. "your faction's AH (as of %s); cancellations may be included.", money(d.sellAt),
                    d.days, d.sold and string.format("%g", d.sold) or "?",
                    ns.salesData and tostring(ns.salesData.at):sub(1, 10) or "?") .. depthTip
                r.tip = r.tip .. " Illustrative 34% target-profit scenario, before deposits; not a buy plan."
            elseif d.kind == "merchant" then
                r.cells[7]:SetText(d.where or "")
                r.tip = string.format("Sold by %s for %s each. AH value from %s.", d.where or "?",
                    money(d.buy), d.source or "?")
            else
                r.cells[7]:SetText(d.listed and (d.listed .. " listed") or ago(d.seenAt))
                r.tip = "Seen " .. ago(d.seenAt) .. ". Listing count covers all prices, not only the cheapest."
                    .. depthTip
            end
            if d.kind ~= "merchant" then r.tip = r.tip .. from end
        end, "Nothing yet. Search the AH (any search) or open a merchant: deals land here.")
    end
    return v
end

views.Buy = function(content) return buyView(content) end
views.Vendor = function(content) return buyView(content, "vendor") end

-- Professions: remembered recipes, priced at the cheaper of AH and merchant (merchant prices are leads). Vendor
-- column: the vendor exit (P0) at those prices, an estimate until planned. AH column: market risk (P1), shown,
-- never funded. Plan: crafts funded by the shared allocation from live AH listings (click with the AH open).
local SOURCE = { AH = "AH", ["merchant?"] = "merchant price est., visit to confirm" }

local function reagentSource(g)
    local q = g.quote
    if g.source == "merchant" and q then
        return string.format("merchant%s: %s for a pack of %d%s, seen %d days ago; visit to confirm",
            q.where and (" " .. q.where) or "", money(q.price), q.pack, q.units and (", " .. q.units .. " in stock")
            or "", math.floor(q.age / 86400))
    end
    return SOURCE[g.source] or g.source
end

views.Professions = function(content)
    local v = CreateFrame("Frame", nil, content)
    v:SetAllPoints(content)
    note(v, "Recipes you know, reagents at the cheaper of AH and merchant (merchant: a lead). Vendor = sure exit; AH = "
        .. "estimate. Click (AH open): the reagents are searched and the live listings plan how many to craft.")
    local plan = UI.Text(v, "GameFontHighlightSmall", C.text)
    plan:SetPoint("TOPLEFT", 0, -26)
    plan:SetPoint("RIGHT", v, "RIGHT")
    local tbl = UI.Table(v, { { "Craft", 150 }, { "Cost", 62, "RIGHT" }, { "Vendor", 66, "RIGHT" },
        { "AH est.", 66, "RIGHT" }, { "Plan", 96, "RIGHT" }, { "Info", 76, "RIGHT" } })
    tbl:SetPoint("TOPLEFT", 0, -46)
    tbl:SetPoint("BOTTOMRIGHT", 0, 18)
    tbl.onClick = function(r) ns.Crafts.Search(r) end
    local foot = UI.Text(v, "GameFontDisableSmall", C.dim)
    foot:SetPoint("BOTTOMLEFT")
    foot:SetPoint("RIGHT", v, "RIGHT")
    local function signed(n) return (n >= 0 and "+" or "-") .. money(math.abs(n)) end
    function v.Refresh()
        local gold = GetMoney and GetMoney()
        local alloc, tot = ns.Depth.Plan(ns.Flips.BuyRows(gold), gold)
        local text = planText(alloc, tot)
        plan:SetText(text or "Plan: click a craft with the AH open to read its reagent listings.")
        color(plan, text and C.good or C.dim)
        local rows = ns.Crafts.Rows()
        foot:SetText("Profitable crafts only (the rest: /fireforever debug log). Open each profession once so its "
            .. "recipes are remembered. Crafting is not in Reports yet.")
        tbl:SetData(rows, function(r, c)
            itemCell(r, c.outputID)
            r.cells[2]:SetText(money(c.cost))
            local a = alloc["craft:" .. c.recipeID]
            -- Only an outcome that clears the minimum is shown: no losses, no reasons, no dashes.
            local sure = c.vendor and c.vendor.profit >= ns.Flips.MinFor("vendor")
            local est = c.ah and c.ah.profit >= ns.Flips.MinFor("relist")
            if a then -- executable: the plan's own margin per craft at live listings
                r.cells[3]:SetText(signed(math.floor(a.profit / a.qty)))
                color(r.cells[3], C.good)
            elseif sure then -- indicative: at cached prices, until the reagents' listings are read
                r.cells[3]:SetText(signed(c.vendor.profit) .. " est.")
                color(r.cells[3], C.warn)
            else
                r.cells[3]:SetText("")
            end
            r.cells[4]:SetText(est and signed(c.ah.profit) or "")
            color(r.cells[4], C.warn)
            r.cells[5]:SetText(a and string.format("%d = +%s", a.qty, ns.Money.Short(a.profit)) or "click")
            color(r.cells[5], a and C.good or C.dim)
            r.cells[6]:SetText(c.profession or "")
            local lines = {}
            for _, g in ipairs(c.reagents) do
                local ce = c.vendor and c.vendor.ceilings[g.itemID]
                lines[#lines + 1] = string.format("%dx %s at %s (%s)%s", g.qty, ns.Prices.Item(g.itemID) or
                    ("item " .. g.itemID), money(g.price), reagentSource(g), ce and ce.buyBelow > 0
                    and string.format(", buy below %s (break-even %s)", money(ce.buyBelow), money(ce.breakEven))
                    or "")
            end
            local buys = {}
            for id, b in pairs(a and a.buys or {}) do
                buys[#buys + 1] = string.format("%d x %s for %s", b.units, ns.Prices.Item(id) or ("item " .. id),
                    money(b.cost))
            end
            table.sort(buys)
            local recent = c.rememberedAt and (time() - c.rememberedAt) <= ns.Crafts.RECIPE_DAYS * 86400
            r.tip = string.format("%sMakes %d.%s%s Reagents: %s. Buy-below prices assume the other "
                .. "reagents at the price shown.%s", a and string.format("Plan: %d crafts, spend %s for +%s. Buy on "
                .. "the AH, cheapest first: %s. ", a.qty, money(a.cost), money(a.profit), table.concat(buys, ", "))
                or "", c.qty, sure and (" Vendor: " .. money(c.vendor.revenue) .. " for the output, guaranteed.") or "",
                est and string.format(" AH: about %s each after the cut, deposit not included (estimate).",
                    money(c.ah.unit)) or "", table.concat(lines, "; "),
                recent and "" or " Recipe list not read this week: open the profession window to plan it.")
        end, "No profitable crafts known yet. Open each profession window once; recipes are remembered.")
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
    local WHERE = { ah = "AH", vendor = "Vendor", hold = "Hold", review = "Review" }
    function v.Refresh()
        local rows, unpriced, kept = ns.Bags.SellRows()
        tbl:SetData(rows, function(r, d)
            itemCell(r, d.itemID)
            r.cells[2]:SetText(d.count)
            r.cells[3]:SetText(WHERE[d.where])
            color(r.cells[3], d.where == "ah" and C.accent or (d.where == "hold" or d.where == "review") and C.warn
                or C.dim)
            r.cells[4]:SetText(d.unit and money(d.unit) or "")
            if d.stale then color(r.cells[4], C.warn) end
            r.cells[5]:SetText(d.where == "review" and "-" or money(d.total))
            if d.where == "review" then
                color(r.cells[5], C.dim)
                r.tip = "Not offered for sale: " .. d.why .. ". Not counted in estimates. Sell it yourself if you "
                    .. "are sure, or /fireforever keep it to hide it."
            end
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
        local keptParts = {}
        for why, n in pairs(kept and kept.reasons or {}) do keptParts[#keptParts + 1] = n .. " " .. why end
        table.sort(keptParts)
        foot:SetText((unpriced.count == 0 and "Every item has a price." or ("Not shown: " .. table.concat(parts, ", ")
            .. ".")) .. (#keptParts > 0 and ("  Kept: " .. table.concat(keptParts, ", ") .. ".") or ""))
    end
    return v
end

-- Auctions: your active auctions, undercut ones first, with the price to repost at.
local ACTION = { undercut = "Repost at %s", loss = "Repost at %s (loss)", floor = "Let expire, vendor",
    lowest = "Lowest: keep" }
local function left(sec, band)
    if not sec then return band and ns.Owned.BAND[band] or "?" end
    if sec <= 0 then return "exp." end
    if sec >= 3600 then return math.floor(sec / 3600) .. "h" end
    return math.max(1, math.floor(sec / 60)) .. "m"
end
views.Auctions = function(content)
    local v = CreateFrame("Frame", nil, content)
    v:SetAllPoints(content)
    note(v, "Open the AH Auctions tab to read your auctions. Click a row (AH open) to compare with other sellers. "
        .. "Reposting means cancelling (deposit lost) and listing again: you do both.")
    local tbl = UI.Table(v, { { "Item", 150 }, { "Qty", 36, "RIGHT" }, { "Yours", 66, "RIGHT" },
        { "Left", 40, "RIGHT" }, { "Advice", 150 } })
    tbl:SetPoint("TOPLEFT", 0, -32)
    tbl:SetPoint("BOTTOMRIGHT", 0, 18)
    tbl.onClick = function(d) ns.Owned.Check(d) end
    local foot = UI.Text(v, "GameFontDisableSmall", C.dim)
    foot:SetPoint("BOTTOMLEFT")
    foot:SetPoint("RIGHT", v, "RIGHT")
    function v.Refresh()
        local rows = ns.Owned.Rows()
        tbl:SetData(rows, function(r, d)
            itemCell(r, d.itemID)
            r.cells[2]:SetText(d.qty)
            r.cells[3]:SetText(money(d.unit))
            r.cells[4]:SetText(left(d.left, d.band))
            color(r.cells[4], d.soon and C.warn or C.dim)
            local a = d.advice
            r.cells[5]:SetText(a and (string.format(ACTION[a.action], money(a.price)) .. (d.provisional and " ?" or ""))
                or d.why or "")
            color(r.cells[5], not a and C.dim or a.action == "undercut" and C.accent
                or (a.action == "floor" or a.action == "loss") and C.warn or C.good)
            local paid = d.cost and string.format(" Estimated cost: %s (FIFO over recorded purchases, shared "
                .. "across your auctions of this item).", money(d.cost))
                or (" Cost unknown (" .. (d.costWhy or "?") .. "): not evidence of profit.")
            if a and a.price then
                r.tip = string.format("If you cancel (deposit lost) and relist all %d at %s each, you net %s "
                    .. "after the cut (%s each), before the new deposit.%s%s%s", d.qty, money(a.price), money(a.net),
                    money(a.netEach), paid,
                    a.loss and string.format(" That is %s less than you paid.", money(a.loss)) or "",
                    d.provisional and " Listings were incomplete: a cheaper seller may exist; click again." or "")
            end
        end, "No auctions read yet. Open the AH and its Auctions tab.")
        local at = ns.Owned.readAt
        foot:SetText(ns.Owned.failed and "Reading your auctions failed: reopen the AH Auctions tab."
            or at and string.format("%d auctions, read %s. Reopen the Auctions tab to refresh. Advice expires "
                .. "5 min after a check.", #rows, ago(at))
            or "Your auctions appear after you open the AH Auctions tab.")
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
    local s = ns.db.prices and ns.History.Stats(ns.db, itemID, today, ns.AtrDB.Points(itemID))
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
            l.net = unit and (ns.Deals.Net(unit) * l.qty - l.cost) or nil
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
        lines[1]:SetText(string.format("Trading result %s%s (est.)  |  from AH invoices %s%s  |  ROI %s  |  %d sales",
            r.profit >= 0 and "+" or "", money(r.profit), r.confirmedProfit >= 0 and "+" or "",
            money(r.confirmedProfit), r.roi and (r.roi .. "%") or "n/a", r.sales))
        color(lines[1], r.profit > 0 and C.good or r.profit < 0 and C.bad or C.text)
        lines[2]:SetText(string.format("Proceeds %s minus cost %s.  AH cut %s.  Deposits paid %s, refunded %s.  "
            .. "Bought %d times for %s.", money(r.proceeds), money(r.cogs), money(r.fees), money(r.depositsPaid),
            money(r.depositsRefunded), r.buys, money(r.spent)))
        local notes = {}
        if r.incomplete then
            notes[#notes + 1] = "Incomplete: part of this period is summarised, from an older version, or changed "
                .. "since" .. (r.late > 0 and string.format(" (%d late invoices left out)", r.late) or "") .. "."
        end
        if r.unknownUnits > 0 then
            notes[#notes + 1] = string.format("No recorded purchase or identity for %d units sold: %s proceeds "
                .. "(not profit).", r.unknownUnits, money(r.unknownProceeds))
        end
        if r.unresolvedSales > 0 then
            notes[#notes + 1] = string.format("%d sales with an unknown AH cut (not profit).", r.unresolvedSales)
        end
        if r.depositsHeld + r.depositsLost + r.unmatchedRefunds > 0 then
            notes[#notes + 1] = string.format("Deposits est.: %s on recent posts, %s likely lost; %s refunded with "
                .. "no tracked deposit to match (a post before tracking or a missed deposit: not a gain). Refunds are "
                .. "pooled, not matched per auction.", money(r.depositsHeld), money(r.depositsLost),
                money(r.unmatchedRefunds))
        end
        local L = ns.db.ledger
        local open = (tonumber(L.unresolvedDeposits) or 0) + (tonumber(L.unresolvedVendor) or 0)
        if open > 0 then
            notes[#notes + 1] = string.format("%d posts or vendor buybacks could not be attributed (see "
                .. "/fireforever debug log); they are left out, not guessed.", open)
        end
        if r.inferredSales > 0 or r.inferredDeposits > 0 then
            notes[#notes + 1] = string.format("Estimated, not confirmed by the game: %d vendor sales (%s profit) "
                .. "and %s deposits, worked out from bag and money changes.", r.inferredSales,
                money(r.inferredProfit), money(r.inferredDeposits))
        end
        local copies = tonumber(L.legacyAmbiguous) or 0
        if copies > 0 then
            notes[#notes + 1] = string.format("%d invoices may be second copies of mail recorded before 0.23 "
                .. "(counted).", copies)
        end
        local skippedVendor = tonumber(L.vendorUnattributed) or 0
        if skippedVendor > 0 then
            notes[#notes + 1] = string.format("%d merchant changes could not be read or paired and were left out.",
                skippedVendor)
        end
        notes[#notes + 1] = "Sales match your AH purchases of the same item first in, first out, across all your "
            .. "characters; farmed or crafted stock of the same item counts against them."
        lines[3]:SetText(table.concat(notes, " "))
        tbl:SetData(ns.Ledger.Recent(ns.db, 200), function(row, e)
            ledgerItemCell(row, e)
            row.cells[2]:SetText(e.void and "Void" or e.kind == "buy" and "Buy" or e.kind == "deposit" and "Deposit"
                or "Sale")
            color(row.cells[2], e.void and C.dim or e.kind == "sell" and C.accent or e.kind == "deposit" and C.bad
                or C.dim)
            row.cells[3]:SetText(e.qty)
            local amount = e.kind == "sell" and e.fee and (e.gross - e.fee) or e.gross
            row.cells[4]:SetText((e.kind == "deposit" and "-" or "") .. money(amount))
            row.cells[5]:SetText(date and date("%d %b %H:00", e.t) or tostring(e.t))
            row.tip = e.void and ("Not counted: " .. tostring(e.void) .. ".") or e.kind == "sell" and string.format(
                "Sold for %s, AH cut %s.", money(e.gross), e.fee and money(e.fee) or "unknown") or nil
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
    local minProfit = numberBox(label("Minimum relist profit (silver)",
        "Relist and merchant deals under this per item are ignored; chat alerts use it too."), "minFlipProfit", 100)
    local minVendor = numberBox(label("Minimum vendor flip profit (copper)",
        "Buying under what a vendor pays has a sure exit: 1 counts any margin."), "minVendorProfit", 1)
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
        minVendor.Load()
        stale.Load()
        reserve.Load()
        cap.Load()
        toggle.label:SetText(ns.Setting("openWithAH") and "On" or "Off")
        color(toggle.label, ns.Setting("openWithAH") and C.good or C.dim)
    end
    return v
end
