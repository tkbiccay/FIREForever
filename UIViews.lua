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

local function duration(sec)
    local m = math.floor((sec or 0) / 60 + 0.5)
    return m >= 60 and string.format("%dh %02dm", math.floor(m / 60), m % 60) or (m .. "m")
end

local function perHourText(days)
    local rate = ns.Effort.Rate(ns.db, days, ns.Flips.Today())
    return rate and string.format("about %s%s per window-hour (%d complete days)",
        rate >= 0 and "+" or "", money(rate), days) or ""
end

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
    local track = UI.Fill(cards.gold, C.side, "ARTWORK")
    track:ClearAllPoints()
    track:SetPoint("BOTTOMLEFT", 12, 8)
    track:SetPoint("BOTTOMRIGHT", -12, 8)
    track:SetHeight(4)
    local fill = cards.gold:CreateTexture(nil, "OVERLAY")
    fill:SetColorTexture(C.good[1], C.good[2], C.good[3], 1)
    fill:SetPoint("LEFT", track, "LEFT")
    fill:SetHeight(4)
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
        local total = g.chars > 0 and g.total or gold or 0
        local goal = (ns.Setting("goalGold") or 0) * 10000
        local pct, left, eta = ns.History.Goal(total, goal, g.partial == 0 and g.change or nil, 7)
        cards.gold.title:SetText(pct and "FIRE GOAL (RECORDED GOLD)"
            or g.chars > 1 and string.format("ACCOUNT GOLD (%d characters)", g.chars) or "GOLD")
        cards.gold.value:SetText(pct and string.format("%s (%d%% of %s)", money(total), pct, money(goal))
            or money(total))
        track:SetShown(pct ~= nil)
        fill:SetShown(pct ~= nil and pct > 0)
        if pct and pct > 0 then
            local w = track:GetWidth()
            fill:SetWidth(math.max(1, ((type(w) == "number" and w > 0) and w or 200) * pct / 100))
        end
        local change = g.change and string.format("7 days: %s%s%s.", g.change >= 0 and "+" or "",
            money(g.change), g.partial > 0 and string.format(" (%d new characters left out)", g.partial) or "")
            or "7-day change shows after a week of data."
        cards.gold.sub:SetText(pct and (left == 0 and "Recorded gold target reached."
            or eta and string.format("%s to go; ~%d days at recorded 7-day pace.", money(left), eta)
            or string.format("%s to go. %s", money(left), change))
            or string.format("This character %s.  %s", gold and money(gold) or "?", change))
        color(cards.gold.sub, not g.change and C.dim or g.change >= 0 and C.good or C.bad)

        local buy = ns.Flips.BuyRows(gold)
        -- Leads still worth a click: vendor deals not yet checked, or whose check has aged out. A fresh check
        -- that found nothing profitable, or what gold cannot fund, is not a step to repeat.
        local spendable = math.max(0, (gold or 0) - (ns.Setting("reserveGold") or 0) * 10000)
        if ns.db and ns.db.reserveUnreadable then spendable = 0 end
        local actionable = 0
        for _, row in ipairs(buy) do
            if ns.Depth.Actionable(ns.Flips.found[row.key], spendable) then actionable = actionable + 1 end
        end
        cards.buy.title:SetText("OPPORTUNITIES  >")
        cards.buy.value:SetText(#buy == 0 and "None yet" or (#buy == 1 and "1 deal" or (#buy .. " deals")))
        local alloc, plan = ns.Depth.Plan(buy, gold)
        -- Units of direct deals and crafts are counted apart: crafts are bought from Professions.
        plan.crafts, plan.craftCost, plan.craftProfit = 0, 0, 0
        for key, a in pairs(alloc) do
            if key:match("^craft:") then
                plan.crafts, plan.qty = plan.crafts + a.qty, plan.qty - a.qty
                plan.craftCost, plan.craftProfit = plan.craftCost + a.cost, plan.craftProfit + a.profit
            end
        end
        cards.buy.sub:SetText(#buy == 0 and "Scan the AH or open a merchant: deals appear here."
            or (plan.qty > 0 or plan.crafts > 0) and string.format("Plan: buy %d items for %s, +%s.  Craft %d for "
                .. "%s, +%s.",
                plan.qty, money(plan.cost - plan.craftCost), money(plan.profit - plan.craftProfit), plan.crafts,
                money(plan.craftCost), money(plan.craftProfit))
            or (actionable > 0 and "Check vendor deals with the AH open." or "Market estimates only; no funded plan."))

        local sell, unpriced = ns.Bags.SellRows()
        local ah, vendor, hold = 0, 0, 0
        for _, r in ipairs(sell) do
            if r.where == "ah" then ah = ah + r.total
            elseif r.where == "hold" then hold = hold + 1
            elseif r.where == "vendor" then vendor = vendor + r.total end
        end
        cards.sell.title:SetText("SELL FROM BAGS  >")
        cards.sell.value:SetText("about " .. money(ah + vendor))
        cards.sell.sub:SetText(string.format("On the AH %s, to a vendor %s.  Wait on %d, no price for %d.",
            money(ah), money(vendor), hold, unpriced.count))

        local rep = ns.Ledger.Report(ns.db, time() - 7 * 86400, nil, time()) -- deposits age by the clock
        if rep.sales > 0 or rep.buys > 0 or rep.depositsPaid > 0 then
            local rate = perHourText(7)
            foot:SetText(string.format("Last 7 days: profit about %s%s from %d sales "
                .. "(%s%s from AH invoices, estimated basis)%s%s.",
                rep.profit >= 0 and "+" or "", money(rep.profit), rep.sales, rep.confirmedProfit >= 0 and "+" or "",
                money(rep.confirmedProfit), rep.incomplete and "; some data missing, see Profit" or "",
                rate ~= "" and ("; " .. rate) or ""))
            color(foot, rep.profit >= 0 and C.good or C.bad)
        else
            foot:SetText("No sales recorded yet. After buying or selling on the AH, open your mailbox: the Profit "
                .. "tab fills in.")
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
            post = { n = postN, total = ah }, vendor = { n = vendorN, total = vendor }, listed = listed,
            alt = ns.Bags.AltJunk(), favor = ns.Favor.Best() })
        if not nextStep or nextStep.step ~= step.step then ns.Log("cycle: next step %s", step.step) end
        nextStep = step
        cards.next.title:SetText(step.view and "NEXT STEP  >" or "NEXT STEP")
        cards.next.value:SetText(step.title)
        cards.next.sub:SetText(step.detail)
        color(cards.next.value, step.step == "done" and C.good or C.accent)

        local tracked = ns.db and ns.db.prices and ns.db.prices.count or 0
        cards.data.title:SetText("PRICES  >")
        cards.data.value:SetText(tracked .. " items tracked")
        cards.data.sub:SetText(string.format("Auctionator %s.  Last AH search %s.  Bags read %s.",
            rawget(_G, "Auctionator") and "on" or "OFF (install it)", ago(ns.Flips.lastResultsAt),
            ago(ns.Bags.scannedAt)))
    end
    return v
end

local KIND = { vendor = "To vendor", relist = "Resell", merchant = "Merchant", disenchant = "Disenchant" }

-- Plan summary shared by Buy, Vendor and Professions (one allocation, so gold is never counted twice).
local function planText(alloc, tot)
    local planned, sure, spec = 0, 0, 0
    for key, a in pairs(alloc) do
        if a.qty > 0 then planned = planned + 1 end
        if key:match("^vendor:") or key:match("^craft:") then sure = sure + a.profit else spec = spec + a.profit end
    end
    if planned == 0 then return nil end
    return string.format("Plan: spend %s on %d %s.  Sure profit +%s%s.  %s left%s.", money(tot.cost), planned,
        planned == 1 and "deal" or "deals", money(sure),
        spec > 0 and string.format(", estimated +%s from market trades", money(spec)) or "", money(tot.left),
        ns.Setting("reserveGold") > 0 and string.format(" (%dg kept back)", ns.Setting("reserveGold")) or "")
end

-- The one Buy list. Vendor deals (AH items cheaper than a vendor pays: sure profit) come first; resale and
-- merchant rows are estimates only. The plan is allocated across every deal, so gold is never counted twice.
local STATUS_COLOR = { buy = "good", post = "good", skip = "warn", info = "accent" }
local function buyView(content)
    local v = CreateFrame("Frame", nil, content)
    v:SetAllPoints(content)
    note(v, "Click a vendor deal with the AH open. The search starts and the answer shows below: BUY (how many, "
        .. "price limits, profit) or SKIP. Buy only after BUY. Resale and merchant rows are estimates only.")
    local plan = UI.Text(v, "GameFontHighlightSmall", C.text)
    plan:SetPoint("TOPLEFT", 0, -26)
    plan:SetPoint("RIGHT", v, "RIGHT")
    local status = UI.Text(v, "GameFontHighlightSmall", C.accent)
    status:SetPoint("TOPLEFT", 0, -44)
    status:SetPoint("RIGHT", v, "RIGHT")
    local tbl = UI.Table(v, { { "Item", 130 }, { "Then", 56 }, { "Price", 62, "RIGHT" },
        { "Sell for", 62, "RIGHT" }, { "Profit", 58, "RIGHT" }, { "Plan", 96, "RIGHT" }, { "Sells", 56, "RIGHT" } })
    tbl:SetPoint("TOPLEFT", 0, -78)
    tbl:SetPoint("BOTTOMRIGHT", 0, 18)
    tbl.onClick = function(d) ns.Handoff.Buy(d) end
    local cover = UI.Text(v, "GameFontDisableSmall", C.dim)
    cover:SetPoint("BOTTOMLEFT")
    cover:SetPoint("RIGHT", v, "RIGHT")
    function v.Refresh()
        ns.Flips.SweepPending()
        local s = ns.Flips.scan
        local coverText = s.results == 0 and "No AH search yet this session." or string.format(
            "Last search: %d items checked%s. Only profitable deals are listed.", s.evaluated,
            ns.Flips.pendingCount > 0 and string.format(", %d still loading", ns.Flips.pendingCount) or "")
        local gold = GetMoney and GetMoney()
        local rows = ns.Flips.BuyRows(gold)
        local alloc, tot = ns.Depth.Plan(rows, gold)
        -- Worth a click only: a deal whose fresh live check found it not worth buying is dropped (it returns
        -- when the listings change); so are leads that could never reach the minimum (counted in the footer).
        local live, checked = {}, 0
        for _, r in ipairs(rows) do
            if ns.Depth.NotWorth(ns.Flips.found[r.key]) then checked = checked + 1 else live[#live + 1] = r end
        end
        rows = live
        local cs = ns.Depth.CurrentStatus()
        status:SetText(cs and cs.text or "")
        color(status, C[STATUS_COLOR[cs and cs.kind or "info"]] or C.accent)
        local small = ns.Flips.tooSmall or 0
        if small + checked > 0 then
            coverText = coverText .. string.format(" Left out: %d too small to be worth a click, %d checked "
                .. "and not worth buying.", small, checked)
        end
        cover:SetText(coverText)
        local text = planText(alloc, tot)
        plan:SetText(text or "No funded plan. Check vendor deals with the AH open.")
        color(plan, text and C.good or C.dim)
        tbl:SetData(rows, function(r, d)
            itemCell(r, d.itemID)
            local deal = ns.Flips.found[d.key]
            local a = alloc[d.key]
            if a then
                local approx = a.target and "~" or ""
                r.cells[6]:SetText(string.format("%d for %s+%s", a.qty, approx, ns.Money.Short(a.profit)))
                color(r.cells[6], C.good)
            elseif d.kind ~= "vendor" then
                r.cells[6]:SetText("Estimate only")
                color(r.cells[6], C.warn)
            elseif deal and deal.depth and ns.Depth.Fresh(deal) and deal.depth.qty > 0 then
                r.cells[6]:SetText("not enough gold")
                color(r.cells[6], C.bad)
            elseif d.kind ~= "merchant" then
                r.cells[6]:SetText(deal and deal.depth and "click to recheck" or "click to check")
                color(r.cells[6], C.dim)
            end
            r.cells[2]:SetText(KIND[d.kind] or d.kind)
            color(r.cells[2], d.kind ~= "vendor" and C.warn or C.dim)
            r.cells[3]:SetText(money(d.buy))
            if not d.affordable then color(r.cells[3], C.bad) end
            r.cells[4]:SetText(money(d.sellAt))
            local market = d.kind ~= "vendor"
            local scenario = d.kind == "disenchant" and d.profit or market and ns.Deals.ScenarioProfit(d.profit)
            r.cells[5]:SetText(market and ("~+" .. money(scenario or 0)) or ("+" .. money(d.profit)))
            color(r.cells[5], market and C.warn or C.good)
            local dp = deal and deal.depth
            local from = d.source and (" Found in " .. d.source .. ": click to check the live prices.") or ""
            local depthTip = dp and string.format(" On the AH now: %d units at or under %s, costing %s (+%s)%s%s, "
                .. "checked %s.",
                dp.qty, money(ns.Deals.MaxBuy(dp.net, ns.Flips.MinFor(d.kind, d.itemID)) or 0), money(dp.cost),
                money(dp.profit),
                dp.partial and ", not all listings seen" or "", dp.ownUnknown and ", may include your own auctions"
                or "", ago(dp.at)) or ""
            if d.kind == "relist" then
                r.cells[7]:SetText(d.sold and string.format("~%g/day", d.sold) or "unknown")
                r.tip = string.format("Resale target %s; estimated %s sales/day, as of %s. Cancellations may be "
                    .. "included. Illustrative 34%% target-profit scenario before deposits; not a purchase plan.",
                    money(d.sellAt), tostring(d.sold or "?"),
                    ns.salesData and tostring(ns.salesData.at):sub(1, 10) or "?") .. depthTip
            elseif d.kind == "disenchant" then
                r.cells[7]:SetText("estimate")
                r.tip = "Unverified disenchant yield model, after AH cut before deposits. Random yield; no buy plan."
            elseif d.kind == "merchant" then
                r.cells[7]:SetText(d.where or "")
                r.tip = string.format("A merchant (%s) sells it for %s each. AH price from %s.", d.where or "?",
                    money(d.buy), d.source or "?")
            else
                r.cells[7]:SetText("sure")
                r.tip = "Seen on the AH " .. ago(d.seenAt) .. (d.listed and (", " .. d.listed
                    .. " listed at all prices") or "") .. ". A vendor always buys it, so the profit is sure."
                    .. depthTip
            end
            if d.kind ~= "merchant" then r.tip = r.tip .. from end
        end, "No deals yet. Scan the AH (Overview) or open a merchant: deals appear here.")
    end
    return v
end

views.Buy = function(content) return buyView(content) end

-- Professions: remembered recipes, priced at the cheaper of AH and merchant (merchant prices are leads). Vendor
-- column: the vendor exit (P0) at those prices, an estimate until planned. AH column: market risk (P1), shown,
-- never funded. Plan: crafts funded by the shared allocation from live AH listings (click with the AH open).
local SOURCE = { AH = "AH", ["merchant?"] = "merchant, price not confirmed: visit to check" }

local function reagentSource(g)
    local q = g.quote
    if g.source == "merchant" and q then
        return string.format("merchant%s: %s for a pack of %d%s, seen %d days ago; visit to check",
            q.where and (" " .. q.where) or "", money(q.price), q.pack, q.units and (", " .. q.units .. " in stock")
            or "", math.floor(q.age / 86400))
    end
    return SOURCE[g.source] or g.source
end

views.Professions = function(content)
    local v = CreateFrame("Frame", nil, content)
    v:SetAllPoints(content)
    note(v, "Profitable crafts from your recipes. Vendor = sure profit (sell the craft to a vendor). AH = likely "
        .. "profit (post it). Click a craft with the AH open: FIREForever checks reagent prices and how many to make.")
    local plan = UI.Text(v, "GameFontHighlightSmall", C.text)
    plan:SetPoint("TOPLEFT", 0, -26)
    plan:SetPoint("RIGHT", v, "RIGHT")
    local tbl = UI.Table(v, { { "Craft", 150 }, { "Reagents", 62, "RIGHT" }, { "Vendor", 66, "RIGHT" },
        { "AH", 66, "RIGHT" }, { "Plan", 96, "RIGHT" }, { "Profession", 76, "RIGHT" } })
    tbl:SetPoint("TOPLEFT", 0, -46)
    tbl:SetPoint("BOTTOMRIGHT", 0, 18)
    tbl.onClick = function(r) ns.Crafts.Search(r) end
    -- "All recipes": every recipe of the game with its status (profit, not profitable, no price, unavailable)
    -- and who knows it or could learn it. Rows are priced only when shown (the table draws visible rows only).
    local all = UI.Table(v, { { "Recipe", 160 }, { "Profession", 82 }, { "Skill", 36, "RIGHT" }, { "Who", 92 },
        { "Status", 186 } })
    all:SetPoint("TOPLEFT", 0, -46)
    all:SetPoint("BOTTOMRIGHT", 0, 18)
    all:Hide()
    local showAll = false
    local toggle = UI.Button(v, "All recipes", 96, 18, function(b)
        showAll = not showAll
        b.label:SetText(showAll and "Profitable" or "All recipes")
        v.Refresh()
    end)
    toggle:SetPoint("TOPRIGHT", 0, -24)
    plan:ClearAllPoints() -- the plan line ends where the toggle starts
    plan:SetPoint("TOPLEFT", 0, -26)
    plan:SetPoint("RIGHT", toggle, "LEFT", -8, 0)
    local statusMemo, memoAt = {}, nil
    all.onClick = function(e)
        local status, _, who = ns.Crafts.RecipeStatus(e)
        ns.Print(string.format("%s (%s %s): %s. Who: %s.", e.name or ("recipe " .. e.recipeID),
            tostring(e.profession), (e.skill or 0) > 0 and tostring(e.skill) or "skill ?", status, who))
    end
    local foot = UI.Text(v, "GameFontDisableSmall", C.dim)
    foot:SetPoint("BOTTOMLEFT")
    foot:SetPoint("RIGHT", v, "RIGHT")
    local function signed(n) return (n >= 0 and "+" or "-") .. money(math.abs(n)) end
    local KIND_COLOR = { sure = C.good, profit = C.warn, learn = C.warn }
    local function refreshAll()
        if memoAt ~= ns.changes then statusMemo, memoAt = {}, ns.changes end
        local list = ns.Crafts.AllRecipes()
        foot:SetText(string.format("%d recipes. Status uses cached prices (an estimate); profit needs a known "
            .. "recipe. Click a row for details in chat.", #list))
        all:SetData(list, function(r, e)
            local m = statusMemo[e.recipeID]
            if not m then
                local status, kind, who = ns.Crafts.RecipeStatus(e)
                m = { status, kind, who }
                statusMemo[e.recipeID] = m
            end
            if e.outputID and ns.Prices.Item(e.outputID) then
                itemCell(r, e.outputID)
            else -- no item (an enchantment) or not cached yet: the recipe's name
                r.icon:SetTexture(nil)
                r.link = nil
                r.cells[1]:SetText(e.name or ("recipe " .. e.recipeID))
            end
            r.cells[2]:SetText(e.profession or "")
            r.cells[3]:SetText((e.skill or 0) > 0 and e.skill or "?") -- 0: not known
            r.cells[4]:SetText(m[3])
            color(r.cells[4], m[3] == "nobody" and C.dim or m[3]:match("^learn") and C.warn or C.text)
            r.cells[5]:SetText(m[1])
            color(r.cells[5], KIND_COLOR[m[2]] or C.dim)
            r.tip = string.format("%s. Learn: %s. Who: %s.", m[1], e.learn or "?", m[3])
        end, "No recipe data.")
    end
    function v.Refresh()
        tbl:SetShown(not showAll)
        all:SetShown(showAll)
        if showAll then
            plan:SetText("Every recipe in the game. Profitable ones you can make are on the Profitable list.")
            color(plan, C.dim)
            return refreshAll()
        end
        local gold = GetMoney and GetMoney()
        local alloc, tot = ns.Depth.Plan(ns.Flips.BuyRows(gold), gold)
        local text = planText(alloc, tot)
        plan:SetText(text or "Plan: click a craft with the AH open to check its reagent prices.")
        color(plan, text and C.good or C.dim)
        local rows = ns.Crafts.DisplayRows()
        foot:SetText("Open each profession window once so its recipes are remembered. Crafting profit is not in the "
            .. "Profit tab yet.")
        tbl:SetData(rows, function(r, c)
            itemCell(r, c.outputID)
            r.cells[2]:SetText(money(c.cost))
            local a = not c.catalogOnly and alloc["craft:" .. c.recipeID]
            -- Only an outcome that clears the minimum is shown: no losses, no reasons, no dashes.
            local sure = c.vendor and c.vendor.profit >= ns.Flips.MinFor("vendor")
            local est = c.ah and c.ah.profit >= ns.Flips.MinFor("relist")
            if a then -- executable: the plan's own margin per craft at live listings
                r.cells[3]:SetText(signed(math.floor(a.profit / a.qty)))
                color(r.cells[3], C.good)
            elseif sure then -- indicative: at cached prices, until the reagents' listings are read
                r.cells[3]:SetText("~" .. signed(c.vendor.profit))
                color(r.cells[3], C.warn)
            else
                r.cells[3]:SetText("")
            end
            local deOK = c.de and c.de.profit >= ns.Flips.MinFor("relist")
            local useDE = deOK and (not est or c.de.profit > c.ah.profit)
            r.cells[4]:SetText(useDE and ("~" .. signed(c.de.profit) .. " DE")
                or est and ("~" .. signed(c.ah.profit)) or "")
            color(r.cells[4], C.warn)
            r.cells[5]:SetText(a and string.format("%d for +%s", a.qty, ns.Money.Short(a.profit))
                or (c.crafter or not c.live or not sure) and "Estimate only" or "click to check")
            color(r.cells[5], a and C.good or C.dim)
            r.cells[6]:SetText(c.catalogOnly and (tostring(c.crafter) .. " " .. c.rank .. "/" .. c.skill)
                or ((c.profession or "") .. (c.crafter and " (" .. c.crafter .. ")" or "")))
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
            r.tip = string.format("%sOne craft makes %d.%s%s Reagents: %s. (Each \"buy below\" price assumes the "
                .. "other reagents cost what is shown.)%s", a and string.format("Plan: make %d, spend %s for +%s. Buy "
                .. "on the AH, cheapest first: %s. ", a.qty, money(a.cost), money(a.profit), table.concat(buys, ", "))
                or "", c.qty, sure and (" A vendor pays " .. money(c.vendor.revenue) .. " for it: sure.") or "",
                est and string.format(" On the AH: about %s each after the 5%% cut, before the deposit (likely, not "
                    .. "sure).", money(c.ah.unit)) or "", table.concat(lines, "; ")
                    .. (deOK and (" DE model: " .. money(c.de.unit) .. " each; unverified, before deposits.") or ""),
                (recent and "" or " Recipes not read this week: open the profession window to plan it.")
                .. (c.catalogOnly and (" Catalogue only; source: " .. c.learn .. "; verify before buying.")
                    or c.crafter and " Alt recipe: verify on its crafter; no purchase or transfer advised." or ""))
        end, "No profitable crafts yet. Open each profession window once so FIREForever learns your recipes.")
    end
    return v
end

views.Sell = function(content)
    local v = CreateFrame("Frame", nil, content)
    v:SetAllPoints(content)
    note(v, "Where to sell what is in your bags, after the AH's 5% cut. Click an AH row with the AH open to pick it "
        .. "up for posting. Wait = the AH price is unusually low today. Amber price = old data.")
    local status = UI.Text(v, "GameFontHighlightSmall", C.accent)
    status:SetPoint("TOPLEFT", 0, -30)
    status:SetPoint("RIGHT", v, "RIGHT")
    local tbl = UI.Table(v, { { "Item", 170 }, { "Have", 44, "RIGHT" }, { "Sell to", 60, "CENTER" },
        { "Price each", 80, "RIGHT" }, { "Total", 90, "RIGHT" } })
    tbl:SetPoint("TOPLEFT", 0, -62)
    tbl:SetPoint("BOTTOMRIGHT", 0, 18)
    tbl.onClick = function(d) ns.Handoff.Sell(d) end
    local foot = UI.Text(v, "GameFontDisableSmall", C.dim)
    foot:SetPoint("BOTTOMLEFT")
    foot:SetPoint("RIGHT", v, "RIGHT")
    local WHERE = { ah = "AH", vendor = "Vendor", hold = "Wait", review = "Check" }
    function v.Refresh()
        local cs = ns.Depth.CurrentStatus()
        status:SetText(cs and cs.text or "Click an AH row to pick it up for posting; the price to post shows here.")
        color(status, C[STATUS_COLOR[cs and cs.kind or "info"]] or C.accent)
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
                r.tip = "Not suggested for sale: " .. d.why .. ". Sell it yourself if you are sure, or type "
                    .. "/fireforever keep to hide it."
                if d.deEstimate then
                    r.tip = r.tip .. " Unverified material-value model: about " .. money(d.deEstimate)
                        .. " each; not a recommendation to disenchant."
                end
            end
            if d.where == "hold" then
                color(r.cells[5], C.dim)
                r.tip = string.format("Cheapest on the AH now %s, usually %s. Selling now loses %d%%: wait, or post "
                    .. "near the usual price. Not counted in the totals.",
                    money(d.now), money(d.unit), math.floor((d.unit - d.now) * 100 / d.unit))
            end
        end, "Nothing in your bags has a price yet.")
        local parts = {}
        for why, n in pairs(unpriced.reasons) do parts[#parts + 1] = n .. " " .. why end
        table.sort(parts)
        local keptParts = {}
        for why, n in pairs(kept and kept.reasons or {}) do keptParts[#keptParts + 1] = n .. " " .. why end
        table.sort(keptParts)
        foot:SetText((unpriced.count == 0 and "Every item has a price." or ("No price: " .. table.concat(parts, ", ")
            .. ".")) .. (#keptParts > 0 and ("  Kept, never sold: " .. table.concat(keptParts, ", ") .. ".") or ""))
    end
    return v
end

-- What to learn: professions ranked by how fast their money-making crafts pay back the cost of levelling.
views.Learn = function(content)
    local function signed(n) return (n >= 0 and "+" or "-") .. money(math.abs(n)) end
    local v = CreateFrame("Frame", nil, content)
    v:SetAllPoints(content)
    note(v, "Which profession might be worth levelling, from today's prices. Vendor = a vendor pays more than the "
        .. "reagents cost (the exit is sure; supply is not checked). AH = resale estimate, before deposits, from "
        .. "past prices. Levelling and Pays back are optimistic: a minimum, not a quote.")
    local tbl = UI.Table(v, { { "Profession", 96 }, { "Skill", 70, "RIGHT" }, { "Per day", 76, "RIGHT" },
        { "Levelling, at least", 100, "RIGHT" }, { "Pays back", 70, "RIGHT" }, { "Exit", 48, "RIGHT" } })
    tbl:SetPoint("TOPLEFT", 0, -32)
    tbl:SetPoint("BOTTOMRIGHT", 0, 18)
    local foot = UI.Text(v, "GameFontDisableSmall", C.dim)
    foot:SetPoint("BOTTOMLEFT")
    foot:SetPoint("RIGHT", v, "RIGHT")
    function v.Refresh()
        local rows, _, sales = ns.Crafts.LearnRows()
        tbl:SetData(rows or {}, function(r, d)
            r.cells[1]:SetText(d.name)
            r.cells[2]:SetText(d.have .. " > " .. d.need)
            r.cells[3]:SetText(signed(math.floor(d.daily)))
            color(r.cells[3], d.sure and C.good or C.warn)
            r.cells[4]:SetText(d.levelling and money(d.levelling) or "not priced")
            r.cells[5]:SetText(d.payback and (d.payback < 1 and "< 1 day" or (math.ceil(d.payback) .. " days"))
                or "?")
            r.cells[6]:SetText(d.sure and "Vendor" or "AH")
            color(r.cells[6], d.sure and C.good or C.warn)
            local lines = {}
            for _, c in ipairs(d.top) do
                lines[#lines + 1] = string.format("%d x %s (skill %d): %s each%s", c.crafts,
                    c.name or ("item " .. c.outputID), c.skill, signed(c.profit),
                    c.learnCost > 0 and (", recipe costs " .. money(c.learnCost)) or "")
            end
            r.tip = string.format("%s. %s Left out: %d with no source or skill on record, %d without a full price.",
                table.concat(lines, "; "), d.sure and "A vendor buys the output at a fixed price; profit assumes the "
                .. "reagents at their lowest listed price, so a bigger batch may cost more."
                or "AH estimate before deposits, priced at the lower of the usual and the current price: a "
                .. "sale is not guaranteed.", d.left.unknown, d.left.unpriced)
        end, rows and "No profession has a craft that makes money at today's prices." or "Working it out...")
        foot:SetText(string.format("Scenario, not a forecast: at most %d crafts a day in all, AH crafts take %d%% of "
            .. "the day's sales.%s", ns.Learn.CRAFTS_PER_DAY, math.floor(ns.Learn.SHARE * 100),
            sales == false and ("  AH rows need sales figures: they load only while this faction's AH is open "
                .. "and confirmed (/fireforever market).") or ""))
    end
    return v
end

-- Auctions: your active auctions, undercut ones first, with the price to repost at.
local ACTION = { undercut = "Repost at %s", loss = "Repost at %s (at a loss)", floor = "Let it expire, then vendor",
    lowest = "Cheapest: keep" }
local function left(sec, band)
    if not sec then return band and ns.Owned.BAND[band] or "?" end
    if sec <= 0 then return "exp." end
    if sec >= 3600 then return math.floor(sec / 3600) .. "h" end
    return math.max(1, math.floor(sec / 60)) .. "m"
end
views.Auctions = function(content)
    local v = CreateFrame("Frame", nil, content)
    v:SetAllPoints(content)
    note(v, "Your auctions (open the AH's Auctions tab to update them). Click one with the AH open to compare with "
        .. "other sellers. To repost: cancel it (the deposit is lost) and post it again.")
    local tbl = UI.Table(v, { { "Item", 150 }, { "Qty", 36, "RIGHT" }, { "Your price", 66, "RIGHT" },
        { "Time left", 52, "RIGHT" }, { "What to do", 140 } })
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
            local paid = d.cost and string.format(" You paid about %s for these (your earliest recorded purchases).",
                money(d.cost))
                or (" What you paid is unknown (" .. (d.costWhy or "?") .. ").")
            if a and a.price then
                r.tip = string.format("Cancel (the deposit is lost) and post all %d at %s each: you get %s "
                    .. "after the AH cut (%s each), minus the new deposit.%s%s%s", d.qty, money(a.price), money(a.net),
                    money(a.netEach), paid,
                    a.loss and string.format(" That is %s less than you paid.", money(a.loss)) or "",
                    d.provisional and " Not all listings were seen: someone may be cheaper; click again." or "")
            end
        end, "No auctions yet. Open the AH and its Auctions tab.")
        local at = ns.Owned.readAt
        foot:SetText(ns.Owned.failed and "Could not read your auctions: reopen the AH's Auctions tab."
            or at and string.format("%d auctions, updated %s. Reopen the AH's Auctions tab to update. Advice is "
                .. "good for 5 minutes after a check.", #rows, ago(at))
            or "Your auctions appear after you open the AH Auctions tab.")
    end
    return v
end

views.Market = function(content)
    local v = CreateFrame("Frame", nil, content)
    v:SetAllPoints(content)
    note(v, "Cheapest AH price per day, from your AH searches and Auctionator. Usual = the middle price over 30 "
        .. "days. Change = latest vs usual. Most recent first.")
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
    local tbl = UI.Table(v, { { "Item", 150 }, { "Latest", 66, "RIGHT" }, { "Usual", 66, "RIGHT" },
        { "Lowest", 60, "RIGHT" }, { "Highest", 60, "RIGHT" }, { "Days", 36, "RIGHT" }, { "Change", 50, "RIGHT" } })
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
            r.tip = string.format("Last seen %d day(s) ago. Prices from %d of the last 30 days.",
                ns.Flips.Today() - s.lastDay, s.days)
        end, text ~= "" and "No tracked item matches." or
            "No prices yet. Every AH search records the cheapest price of each item it shows.")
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
    local tbl = UI.Table(v, { { "Item", 170 }, { "Qty", 44, "RIGHT" }, { "You paid", 80, "RIGHT" },
        { "Worth now", 80, "RIGHT" }, { "Profit if sold", 90, "RIGHT" } })
    tbl:SetPoint("TOPLEFT", 0, -32)
    tbl:SetPoint("BOTTOMRIGHT")
    function v.Refresh()
        local today = ns.Flips.Today()
        local rows, cost, value, unvalued = ns.Ledger.OpenLots(ns.db), 0, 0, 0
        for _, l in ipairs(rows) do
            local id = l.itemID or ns.Prices.IDFromName(l.item)
            local unit, source = unitValue(id, today)
            l.value = unit and unit * l.qty or nil
            l.net = unit and not l.partial and (ns.Deals.Net(unit * l.qty) - l.cost) or nil
            l.source = source
            cost = cost + l.cost
            if l.value then value = value + l.value else unvalued = unvalued + 1 end
        end
        local others = {}
        for _, a in ipairs(ns.Bags.Account()) do
            if a.units > 0 and #others < 3 then
                others[#others + 1] = string.format("%s %s (vendor %s%s)", a.who, money(math.max(a.vendor, a.ah)),
                    money(a.vendor), a.bankAt and "" or ", bank not seen")
            end
        end
        head:SetText(string.format("Items you bought on the AH and still hold: you paid %s, worth about %s%s. "
            .. "Profit if sold = worth after the 5%% AH cut, minus what you paid.", money(cost), money(value),
            unvalued > 0 and string.format(" (%d without a price)", unvalued) or "")
            .. (#others > 0 and ("  Other characters hold about: " .. table.concat(others, "; ") .. ".") or ""))
        tbl:SetData(rows, function(r, l)
            ledgerItemCell(r, l)
            r.cells[2]:SetText(l.qty)
            r.cells[3]:SetText(l.partial and "unknown" or money(l.cost))
            if l.partial then color(r.cells[3], C.dim) end
            r.cells[4]:SetText(l.value and money(l.value) or "no price")
            if not l.value then color(r.cells[4], C.dim) end
            if l.net then
                r.cells[5]:SetText((l.net >= 0 and "+" or "") .. money(l.net))
                color(r.cells[5], l.net >= 0 and C.good or C.bad)
            end
            r.tip = l.source and ("Price from " .. l.source .. ".") or "No recent price for this item."
        end, "Nothing held. AH purchases are recorded when you open the mail they come with.")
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
    for i = 1, 4 do
        lines[i] = UI.Text(v, i == 1 and "GameFontNormal" or "GameFontHighlightSmall", i == 1 and C.text or C.dim)
        lines[i]:SetPoint("TOPLEFT", 0, -24 - (i - 1) * 18)
        lines[i]:SetPoint("RIGHT", v, "RIGHT")
    end
    local tbl = UI.Table(v, { { "Item", 170 }, { "Type", 52 }, { "Qty", 40, "RIGHT" },
        { "Amount", 80, "RIGHT" }, { "When", 90, "RIGHT" } })
    lines[4]:SetWordWrap(true)
    tbl:SetPoint("TOPLEFT", 0, -114)
    tbl:SetPoint("BOTTOMRIGHT")
    function v.Refresh()
        for p, b in pairs(buttons) do color(b.label, p == period and C.accent or C.text) end
        local fromT = period > 0 and (time() - period * 86400) or nil
        local r = ns.Ledger.Report(ns.db, fromT, nil, time()) -- deposits age by the clock, not the last event
        lines[1]:SetText(string.format("Profit about %s%s  |  from AH invoices, estimated basis %s%s"
            .. "  |  return %s  |  %d sales",
            r.profit >= 0 and "+" or "", money(r.profit), r.confirmedProfit >= 0 and "+" or "",
            money(r.confirmedProfit), r.roi and (r.roi .. "%") or "n/a", r.sales))
        color(lines[1], r.profit > 0 and C.good or r.profit < 0 and C.bad or C.text)
        local today = ns.Flips.Today()
        local sec, by, valid = ns.Effort.Total(ns.db, period > 0 and (today - period + 1) or nil, today)
        local rate = perHourText(period)
        lines[3]:SetText(valid and string.format("Window time (not active play): %s (AH %s, mail %s, vendor %s, "
            .. "craft %s)%s", duration(sec), duration(by.ah), duration(by.mail), duration(by.vendor),
            duration(by.craft), rate ~= "" and ("; " .. rate) or "; rate pending full-day coverage")
            or "Window time unavailable: saved data incomplete.")
        lines[2]:SetText(string.format("Sales %s minus what the items cost %s.  AH cut %s.  Deposits paid %s, "
            .. "refunded %s.  %d purchases for %s.", money(r.proceeds), money(r.cogs), money(r.fees),
            money(r.depositsPaid), money(r.depositsRefunded), r.buys, money(r.spent)))
        local notes = {}
        if r.incomplete then
            notes[#notes + 1] = "Some data is missing for this period (older version or summarised history"
                .. (r.late > 0 and string.format("; %d late mails left out", r.late) or "")
                .. ((r.unrecorded or 0) > 0 and string.format("; %d AH mails could not be read", r.unrecorded) or "")
                .. ((r.damaged or 0) > 0 and string.format("; %d damaged entries set aside", r.damaged) or "") .. ")."
        end
        if r.unknownUnits > 0 then
            notes[#notes + 1] = string.format("%d units sold with no recorded purchase: %s of sales not counted as "
                .. "profit.", r.unknownUnits, money(r.unknownProceeds))
        end
        if r.unresolvedSales > 0 then
            notes[#notes + 1] = string.format("%d sales with an unknown AH cut, not counted as profit.",
                r.unresolvedSales)
        end
        if r.depositsHeld + r.depositsLost + r.unmatchedRefunds > 0 then
            notes[#notes + 1] = string.format("Deposits: about %s on recent posts, %s probably lost; %s refunded for "
                .. "posts made before tracking (not a gain).", money(r.depositsHeld), money(r.depositsLost),
                money(r.unmatchedRefunds))
        end
        local L = ns.db.ledger
        local open = (tonumber(L.unresolvedDeposits) or 0) + (tonumber(L.unresolvedVendor) or 0)
        if open > 0 then
            notes[#notes + 1] = string.format("%d posts or vendor buybacks could not be matched, so they are left "
                .. "out rather than guessed.", open)
        end
        local provisional, mixed = r.provisionalProfit or 0, r.mixedProfit or 0
        local vendorSales = r.inferredSales - (r.mixedSales or 0)
        if vendorSales > 0 or r.inferredDeposits > 0 then
            notes[#notes + 1] = string.format("Worked out from bag and gold changes, not confirmed by the game: %d "
                .. "vendor sales (%s profit) and %s deposits.", vendorSales,
                money(r.inferredProfit - provisional - mixed), money(r.inferredDeposits))
        end
        if (r.mixedSales or 0) > 0 then
            notes[#notes + 1] = string.format("%d older estimated sales (%s profit): vendor sales from bag changes or "
                .. "sales near a craft; the older summary does not say which.", r.mixedSales, money(mixed))
        end
        if (r.provisionalSales or 0) > 0 then
            notes[#notes + 1] = string.format("%d sales of crafted items, or of reagents near a craft, are estimated "
                .. "(%s profit): what they cost is not certain.", r.provisionalSales, money(provisional))
        end
        local copies = tonumber(L.legacyAmbiguous) or 0
        if copies > 0 then
            notes[#notes + 1] = string.format("%d mails may have been counted twice (recorded by a version before "
                .. "0.23).", copies)
        end
        local skippedVendor = tonumber(L.vendorUnattributed) or 0
        if skippedVendor > 0 then
            notes[#notes + 1] = string.format("%d vendor sales could not be read and were left out.", skippedVendor)
        end
        if (r.craftsUnmatched or 0) > 0 then
            notes[#notes + 1] = string.format("%d crafts used reagents with no recorded purchase, or bought around "
                .. "the same hour: what they made has an unknown cost, so its sales are not counted as profit.",
                r.craftsUnmatched)
        end
        local skippedCrafts = tonumber(L.craftsSkipped) or 0
        if skippedCrafts > 0 then
            notes[#notes + 1] = string.format("%d crafts were not recorded (output varies, or a reagent slot takes "
                .. "several or optional items): their reagents may still show in Stock.", skippedCrafts)
        end
        if (r.crafts or 0) > 0 then
            notes[#notes + 1] = "Profit from selling crafted items is an estimate until crafting records are checked "
                .. "in game (check 33)."
        end
        notes[#notes + 1] = "Each sale is matched to your earliest AH purchase of the same item, on any character; "
            .. "farmed copies count against those purchases too. A craft carries its reagents' cost to what it makes."
        lines[4]:SetText(table.concat(notes, " "))
        tbl:SetData(ns.Ledger.Recent(ns.db, 200), function(row, e)
            ledgerItemCell(row, e)
            row.cells[2]:SetText(e.void and "Cancelled" or e.kind == "buy" and "Bought" or e.kind == "deposit"
                and "Deposit" or e.kind == "craft" and "Crafted" or "Sold")
            color(row.cells[2], e.void and C.dim or e.kind == "sell" and C.accent or e.kind == "deposit" and C.bad
                or C.dim)
            row.cells[3]:SetText(e.qty)
            local amount = e.kind == "sell" and e.fee and (e.gross - e.fee) or e.gross
            row.cells[4]:SetText(e.kind == "craft" and "" or ((e.kind == "deposit" and "-" or "") .. money(amount)))
            local when = e.kind == "craft" and e.at or e.t
            row.cells[5]:SetText(date and date(e.kind == "craft" and "%d %b %H:%M" or "%d %b %H:00", when)
                or tostring(when))
            local used = {}
            for _, g in ipairs(e.kind == "craft" and e.reagents or {}) do used[#used + 1] = g.qty .. " x " .. g.item end
            row.tip = e.kind == "craft" and ("Made from " .. table.concat(used, ", ") .. ". Their purchase cost "
                .. "becomes this item's cost, counted when it sells.")
                or e.void and ("Not counted: " .. tostring(e.void) .. ".") or e.kind == "sell" and string.format(
                "Sold for %s, AH cut %s. Times are approximate (from the mail).", money(e.gross),
                e.fee and money(e.fee) or "unknown") or nil
        end, "No AH purchases or sales yet. After buying or selling on the AH, open your mailbox: FIREForever "
            .. "reads the mail.")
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
            if key == "relistCapPct" and n then n = math.min(n, 100) end
            if n and ns.SettingValid(key, n * scale) then -- the same rule saved values must meet
                ns.db.settings[key] = n * scale
                if key == "reserveGold" then ns.db.reserveUnreadable = nil end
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
    local minProfit = numberBox(label("Minimum AH resale profit per item (silver)",
        "Resale and merchant deals below this are hidden; chat alerts use it too."), "minFlipProfit", 100)
    local minVendor = numberBox(label("Minimum vendor deal profit per item (copper)",
        "Vendor deals are sure profit, so even 1 copper is worth it."), "minVendorProfit", 1)
    local stale = numberBox(label("Prices are old after (days)",
        "Older Auctionator prices show amber in Sell."), "staleDays", 1)
    local reserve = numberBox(label("Gold to keep (gold)",
        "Plans never spend this gold."), "reserveGold", 1)
    local goalBox = numberBox(label("FIRE goal (gold)",
        "Recorded account gold target; 0 turns it off."), "goalGold", 1)
    local cap = numberBox(label("Most gold on one resale item (%)",
        "Share of your spendable gold one AH resale item may use. Vendor deals have no limit."), "relistCapPct", 1)
    local openLabel = label("Open with the auction house", "Shows this window next to the AH.")
    local toggle = UI.Button(v, "", 60, 20, function()
        ns.db.settings.openWithAH = not ns.Setting("openWithAH")
        ns.Changed("settings")
    end)
    toggle:SetPoint("LEFT", openLabel, "LEFT", 300, 0)
    local diag = label("Troubleshooting", "Results print in chat.")
    local st = UI.Button(v, "Self-test", 100, 20, function() ns.HandleSlash("selftest") end)
    st:SetPoint("LEFT", diag, "LEFT", 300, 0)
    local dl = UI.Button(v, "Debug log", 90, 20, function() ns.HandleSlash("debug log") end)
    dl:SetPoint("LEFT", st, "RIGHT", 8, 0)
    function v.Refresh()
        minProfit.Load()
        minVendor.Load()
        stale.Load()
        reserve.Load()
        cap.Load()
        goalBox.Load()
        toggle.label:SetText(ns.Setting("openWithAH") and "On" or "Off")
        color(toggle.label, ns.Setting("openWithAH") and C.good or C.dim)
    end
    return v
end
