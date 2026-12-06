-- FIREForever - Flips: buy opportunities found in what the player is already looking at.
-- Copyright (C) 2026 tkbiccay
-- This program is free software: you can redistribute it and/or modify it under the
-- terms of the GNU General Public License v3 or later. See LICENSE for details.
--
-- Adapter. Never sends an AH query: it reads C_AuctionHouse.GetBrowseResults() after the
-- player's own search, records each result's lowest ask in History, and keeps a list of:
--   vendor   - AH listing below what a vendor pays
--   relist   - AH listing well below its own 30-day median (needs history)
--   merchant - merchant item below its AH value (added by Merchant.lua)
-- Alert-only; the player checks the listing and buys by hand. Lua 5.1, plain ASCII.

local _, ns = ...
ns = ns or {}

local Flips = {}
ns.Flips = Flips

Flips.MIN_PROFIT = 100 -- copper per item (1s) unless the minFlipProfit setting says otherwise
Flips.MIN_DAYS = 5     -- days of price history before an AH relist is trusted
Flips.found = {}       -- key ("kind:itemID") -> deal, this session
Flips.order = {}       -- keys in the order found

-- Minimum profit per item by kind: a vendor flip has a guaranteed exit, so any margin counts (the plan
-- sizes it by depth); relist and merchant deals carry market risk and keep the minimum setting.
-- Worth a click: an item known not to stack (gear) is bought one per click, so a vendor flip on it needs at least
-- CLICK_MIN per item (seen in game 2026-12-05: 25 gear "deals" at 3c to 16c each). Stackables keep the per-item
-- minimum: one click buys a whole stack, and the plan's 50s gate sizes them.
Flips.CLICK_MIN = 100
function Flips.MinFor(kind, itemID)
    if kind == "vendor" then
        local v = ns.Setting and ns.Setting("minVendorProfit")
        v = type(v) == "number" and v >= 1 and v or 1
        if itemID and ns.Prices.Class(itemID).stack == 1 then v = math.max(v, Flips.CLICK_MIN) end
        return v
    end
    return Flips.MinProfit()
end

function Flips.MinProfit()
    local v = ns.Setting and ns.Setting("minFlipProfit")
    return type(v) == "number" and v >= 1 and v or Flips.MIN_PROFIT
end

function Flips.Today()
    return math.floor((time and time() or 0) / 86400)
end

local function money(c)
    return ns.Money and ns.Money.Format(c) or tostring(c)
end

local function itemText(itemID)
    local name, link = ns.Prices.Item(itemID)
    return link or name or ("item " .. itemID)
end

-- deal: { kind, itemID, buy, sellAt, profit, listed?, days?, where? }. Returns true if new or changed.
function Flips.Add(deal, seenAt)
    local key = deal.kind .. ":" .. deal.itemID
    deal.key, deal.seenAt = key, seenAt or (time and time() or nil)
    local known = Flips.found[key]
    if not known then Flips.order[#Flips.order + 1] = key end
    local same = known and known.buy == deal.buy and known.sellAt == deal.sellAt and known.source == deal.source
    if same then deal.depth = known.depth end -- same price and target: live depth still applies
    Flips.found[key] = deal
    return not same
end

function Flips.Remove(key)
    if not Flips.found[key] then return end
    Flips.found[key] = nil
    for i, k in ipairs(Flips.order) do
        if k == key then
            table.remove(Flips.order, i)
            break
        end
    end
end

-- History.Stats per item, reused while the day and the day's low are unchanged (browse events
-- repeat the same rows many times).
local statsCache = {}
Flips.statsGen = 0 -- bumped when Auctionator's history is re-read
function Flips.StatsFor(db, itemID, today, low)
    if not (db and db.prices) then return nil end
    local c = statsCache[itemID]
    if c and c.day == today and c.low == low and c.gen == Flips.statsGen then return c.stats end
    -- The market reference ends yesterday: today's low is the listing being judged, and counting it would make
    -- a cheap listing look like volatility and pull the target down.
    local stats = ns.History.Stats(db, itemID, today - 1, ns.AtrDB and ns.AtrDB.Points(itemID))
    statsCache[itemID] = { day = today, low = low, stats = stats, gen = Flips.statsGen }
    return stats
end

-- Coverage of the current search (reset by each new search): what was evaluated and what waits
-- for item data. A row "pending" has no vendor price yet because the client had not cached the item.
Flips.PENDING_MAX = 2000
Flips.PENDING_SECONDS = 900 -- a pending row older than this is a stale observation: dropped
Flips.pending, Flips.pendingCount = {}, 0
Flips.scan = { results = 0, items = 0, evaluated = 0, pending = 0, recovered = 0, unresolved = 0, deals = 0,
    historyFull = 0 }
Flips.seenThisSearch = {} -- itemID -> lowest minPrice evaluated in the current search
Flips.evalSeen = {}       -- itemID -> true once counted as evaluated in the current search

-- Counters restart with each new search; pending rows are kept (they expire by age), so a small
-- search, such as the one a Buy click starts, cannot throw away a big search's pending work.
Flips.gen = 0
function Flips.ResetScan()
    Flips.gen = Flips.gen + 1
    Flips.scan = { results = 0, items = 0, evaluated = 0, pending = 0, recovered = 0, unresolved = 0, deals = 0,
        historyFull = 0 }
    Flips.seenThisSearch = {}
    Flips.evalSeen = {}
end

-- Pending rows older than PENDING_SECONDS are stale observations: count them unresolved and drop them.
function Flips.SweepPending()
    local now = time and time() or 0
    for id, p in pairs(Flips.pending) do
        if now - p.at > Flips.PENDING_SECONDS then
            Flips.pending[id] = nil
            Flips.pendingCount = Flips.pendingCount - 1
            if p.gen == Flips.gen then Flips.scan.unresolved = Flips.scan.unresolved + 1 end
        end
    end
end

-- Evaluate one observed listing (itemID at minPrice). Appends new/changed deals to `deals`.
-- Returns the skip reason (nil when a deal was found) and whether the vendor check still waits for
-- item data. seenAt: when the listing was observed (default now).
-- source: where the price came from when not a live AH search ("Auctionator, N day(s) old"), nil when live.
-- noVendor: skip the vendor check (item not cached; asking would send a server request).
-- Per item: a revision bumped by every fresh evaluation, and when the newest observation was made. A deferred
-- relist job runs only if no evaluation came after it; an observation older than the newest is never applied.
-- Live AH results beat cached (Auctionator) prices: a cached observation is refused at or before the newest live
-- one, and for LIVE_WINS seconds after a live one even if newer (live evidence, deal or not, is still current).
Flips.obsRev, Flips.obsAt, Flips.liveAt = {}, {}, {}
Flips.LIVE_WINS = 1800
function Flips.Evaluate(itemID, minPrice, listed, today, deals, seenAt, itemKey, source, noVendor)
    local now = time and time() or 0
    local at = seenAt or now
    if not Flips.replaying then
        if Flips.obsAt[itemID] and at < Flips.obsAt[itemID] then return "older than a newer observation" end
        local live = Flips.liveAt[itemID]
        if source ~= nil and live and (at <= live or now - live <= Flips.LIVE_WINS) then
            return "live listings seen more recently"
        end
        if source == nil then Flips.liveAt[itemID] = at end
        Flips.obsAt[itemID] = at
        Flips.obsRev[itemID] = (Flips.obsRev[itemID] or 0) + 1
    end
    local db, minProfit = ns.db, Flips.MinProfit()
    local vendor, venWhy
    if noVendor then
        venWhy = "item not cached"
    else
        vendor, venWhy = ns.Prices.Vendor(itemID)
    end
    local profit, vWhy = ns.Deals.VendorFlip(minPrice, vendor, Flips.MinFor("vendor", itemID))
    vWhy = (not vendor and venWhy) or vWhy
    if profit then
        if Flips.Add({ kind = "vendor", itemID = itemID, buy = minPrice, sellAt = vendor,
            profit = profit, listed = listed, itemKey = itemKey, source = source }, seenAt) then
            deals[#deals + 1] = Flips.found["vendor:" .. itemID]
        end
    elseif venWhy ~= "item not cached" then
        Flips.Remove("vendor:" .. itemID) -- evaluated and no longer a vendor flip
    end
    local de = not noVendor and ns.Disenchant and ns.Disenchant.Offer(itemID, itemKey, minPrice,
        ns.Disenchant.skill, source)
    if de then
        if Flips.Add({ kind = "disenchant", itemID = itemID, buy = minPrice, sellAt = de, profit = de - minPrice,
            listed = listed, itemKey = itemKey, source = source }, seenAt) then
            deals[#deals + 1] = Flips.found["disenchant:" .. itemID]
        end
        profit = profit or (de - minPrice)
    else
        Flips.Remove("disenchant:" .. itemID)
    end
    -- Relist only for stackable goods: gear variants (suffix, item level) share an itemID but not a price,
    -- so a median over all of them is no resale price for the cheap variant (seen in game, 2026-12-01).
    local variants = ns.Prices.HasVariants(itemID)
    local rProfit, rInfo, stats, liq
    if variants == false and Flips.deferRelist then
        -- Big page: the relist check (history and liquidity) runs in the background under a frame budget.
        Flips.QueueRelist(itemID, minPrice, listed, today, seenAt, itemKey, source)
        local vendorPending = venWhy == "item not cached"
        if profit then return nil, vendorPending end
        return vendorPending and vWhy or "relist check queued", vendorPending
    end
    if variants == nil then
        rInfo = "not enough history" -- unknown until the item is cached; re-checked when it is
    elseif variants then
        rInfo = "gear: price varies by variant"
    else
        stats = Flips.StatsFor(db, itemID, today, minPrice)
        liq = ns.AtrDB and ns.AtrDB.Liquidity(itemID, today - 1)
        rProfit, rInfo = ns.Deals.AHFlip(minPrice, stats, minProfit, Flips.MIN_DAYS, liq)
    end
    if rProfit then
        if Flips.Add({ kind = "relist", itemID = itemID, buy = minPrice, sellAt = rInfo,
            profit = rProfit, listed = listed, days = stats.days, itemKey = itemKey, source = source,
            perDay = liq and liq.median, perDayLow = liq and liq.low, sold = liq and liq.sold }, seenAt) then
            deals[#deals + 1] = Flips.found["relist:" .. itemID]
        end
    else
        Flips.Remove("relist:" .. itemID)
    end
    local vendorPending = venWhy == "item not cached"
    if profit or rProfit then return nil, vendorPending end
    return (vendorPending or rInfo == "not enough history") and vWhy or rInfo, vendorPending
end

-- A pending row is the latest observation of the item (this search's lowest price), never an
-- older cheaper one, and remembers which search (generation) it belongs to.
local function addPending(itemID, price, listed)
    local p = Flips.pending[itemID]
    if not p then
        if Flips.pendingCount >= Flips.PENDING_MAX then return false end
        p = {}
        Flips.pending[itemID] = p
        Flips.pendingCount = Flips.pendingCount + 1
        Flips.scan.pending = Flips.scan.pending + 1
    end
    if p.gen and p.gen ~= Flips.gen then Flips.scan.pending = Flips.scan.pending + 1 end -- now this search's
    p.price, p.listed, p.at, p.gen = price, listed, time and time() or 0, Flips.gen
    return true
end

-- Items whose history must survive eviction: what you hold and current deals. Rebuilt at most once
-- per second (it is asked for every new item during a scan).
local protectedCache, protectedAt = {}, -1
function Flips.Protected()
    local now = time and time() or 0
    if now == protectedAt then return protectedCache end
    local set = {}
    for _, d in pairs(Flips.found) do set[d.itemID] = true end
    for _, e in ipairs(ns.Bags and ns.Bags.items or {}) do set[e.itemID] = true end
    protectedCache, protectedAt = set, now
    return set
end

-- Check one batch of browse results. Returns new/changed deals and a skip tally.
function Flips.Check(results, today)
    local deals, skipped = {}, {}
    if type(results) ~= "table" then return deals, skipped end
    today = today or Flips.Today()
    local db, scan, seen = ns.db, Flips.scan, Flips.seenThisSearch
    Flips.SweepPending()
    for _, r in ipairs(results) do
        local itemID = type(r) == "table" and type(r.itemKey) == "table" and r.itemKey.itemID
        local why
        scan.results = scan.results + 1
        if type(itemID) ~= "number" or type(r.minPrice) ~= "number" then
            why = "no item id or price"
        elseif r.minPrice <= 0 or r.minPrice ~= r.minPrice or r.minPrice > ns.History.MAX_PRICE then
            why = "price out of range" -- a placeholder price (99999999999): not recorded, not evaluated
        elseif seen[itemID] and seen[itemID] <= r.minPrice then
            why = "same item, not cheaper" -- another variant row of an item already evaluated
        else
            if not seen[itemID] then scan.items = scan.items + 1 end
            seen[itemID] = r.minPrice
            if db and db.prices and not ns.History.RecordPrice(db, itemID, today, r.minPrice, Flips.Protected()) then
                scan.historyFull = scan.historyFull + 1
            end
            local vendorPending
            why, vendorPending = Flips.Evaluate(itemID, r.minPrice, r.totalQuantity, today, deals, nil, r.itemKey)
            if vendorPending then
                if not addPending(itemID, r.minPrice, r.totalQuantity) then why = "pending list full" end
            else
                if Flips.pending[itemID] then -- data arrived another way: no longer pending
                    Flips.pending[itemID] = nil
                    Flips.pendingCount = Flips.pendingCount - 1
                end
                if not Flips.evalSeen[itemID] then
                    Flips.evalSeen[itemID] = true
                    scan.evaluated = scan.evaluated + 1
                end
            end
        end
        if why then skipped[why] = (skipped[why] or 0) + 1 end
    end
    scan.deals = scan.deals + #deals
    return deals, skipped
end

-- Item data arrived: evaluate the pending row for it once, if still fresh.
function Flips.OnItemInfo(_, itemID, success)
    local p = itemID and Flips.pending[itemID]
    if not p then return end
    Flips.pending[itemID] = nil
    Flips.pendingCount = Flips.pendingCount - 1
    local scan = Flips.scan
    if success == false or (time and time() or 0) - p.at > Flips.PENDING_SECONDS then
        if p.gen == Flips.gen then scan.unresolved = scan.unresolved + 1 end
    else
        local deals = {}
        Flips.Evaluate(itemID, p.price, p.listed, Flips.Today(), deals, p.at)
        local v, vWhy = ns.Prices.Vendor(itemID)
        if p.gen == Flips.gen then -- counters describe the current search only
            if v or vWhy ~= "item not cached" then
                scan.recovered = scan.recovered + 1
                if not Flips.evalSeen[itemID] then
                    Flips.evalSeen[itemID] = true
                    scan.evaluated = scan.evaluated + 1
                end
            else
                scan.unresolved = scan.unresolved + 1
            end
            scan.deals = scan.deals + #deals
        end
        for _, d in ipairs(deals) do if d.profit >= Flips.MinProfit() then Flips.Alert(d) end end
        if #deals > 0 and ns.Changed then ns.Changed("buy") end
    end
    if Flips.pendingCount == 0 then
        ns.Log("flips: item data done: %d recovered, %d unresolved; %d of %d results evaluated, %d deals",
            scan.recovered, scan.unresolved, scan.evaluated, scan.results, scan.deals)
    end
    if ns.Changed then ns.Changed("scan") end
end

local LABEL = { vendor = "sell to a vendor for", relist = "resell on the AH at", merchant = "post on the AH at" }

-- Chat alerts: at most ALERT_MAX detailed lines per ALERT_WINDOW seconds; the rest are counted and
-- summed up in one line (a full scan finds dozens of deals; Buy lists them all).
Flips.ALERT_MAX, Flips.ALERT_WINDOW = 3, 10
local win = { start = -1000, shown = 0, more = 0, best = nil }

function Flips.FlushAlerts()
    if win.more > 0 then
        ns.Print(string.format("... and %d more deals, best %s +%s each. /fireforever, then Buy, lists them all.",
            win.more, itemText(win.best.itemID), money(win.best.profit)))
    end
    win.shown, win.more, win.best = 0, 0, nil
end

Flips.alerted = {} -- key -> price alerted this session: the same deal is not alerted again
function Flips.Alert(deal)
    if deal.kind ~= "vendor" then
        ns.Log("market lead: %d; not funded (deposit and resale costs unverified)", deal.itemID)
        return
    end
    if deal.key and Flips.alerted[deal.key] == deal.buy then return end
    if deal.key then Flips.alerted[deal.key] = deal.buy end
    local now = time and time() or 0
    if now - win.start > Flips.ALERT_WINDOW then
        Flips.FlushAlerts()
        win.start = now
    end
    if win.shown >= Flips.ALERT_MAX then
        if win.more == 0 then
            local t = rawget(_G, "C_Timer")
            if type(t) == "table" and type(t.After) == "function" then
                pcall(t.After, Flips.ALERT_WINDOW, function() Flips.FlushAlerts() end)
            end
        end
        win.more = win.more + 1
        if not win.best or deal.profit > win.best.profit then win.best = deal end
        return
    end
    win.shown = win.shown + 1
    local extra = deal.kind == "relist" and " (its usual price, likely not sure)"
        or deal.where and (" (merchant: " .. deal.where .. ")") or ""
    local tag = deal.kind == "merchant" and "MERCHANT DEAL" or "DEAL"
    ns.Print(string.format("%s %s: buy %s, %s %s%s, +%s each.", tag, itemText(deal.itemID),
        money(deal.buy), LABEL[deal.kind], money(deal.sellAt), extra, money(deal.profit)))
end

ns.RegisterEvent("AUCTION_HOUSE_CLOSED", function() Flips.FlushAlerts() end)

-- Identity of a page of browse rows: row count and a hash of every row's item key, price and quantity.
function Flips.PageID(results)
    local h, n = 0, 0
    for _, r in ipairs(results) do
        local t = type(r) == "table" and r or {}
        local k = type(t.itemKey) == "table" and t.itemKey or {}
        local s = table.concat({ tostring(k.itemID), tostring(k.itemSuffix), tostring(k.itemLevel),
            tostring(t.minPrice), tostring(t.totalQuantity) }, ":")
        for i = 1, #s do h = (h * 31 + s:byte(i)) % 2147483647 end
        h, n = (h * 31 + 59) % 2147483647, n + 1
    end
    return n .. "#" .. h
end

-- Flips.lastRead: how the latest browse event was read { event, ok, count, bad, gen, id, ignored, at };
-- Scan checks it.
-- Relist checks for big pages, worked off in the background: at most RELIST_BUDGET_MS per frame where the
-- client has a clock (else RELIST_PER_FRAME items). One job per item: a newer sighting replaces an older one.
Flips.SYNC_ROWS = 50
Flips.RELIST_BUDGET_MS = 4
Flips.RELIST_PER_FRAME = 40
-- rq[rqHead..] are pending jobs; rqJob[itemID] is that item's job (replaced in place by a newer sighting).
local rq, rqHead, rqTail, rqJob, rqFrame = {}, 1, 0, {}, nil

local function relistOne(j)
    if Flips.obsRev[j.itemID] ~= j.rev then return 0 end -- a newer observation was evaluated since: obsolete
    local deals = {}
    local saved = Flips.deferRelist
    Flips.deferRelist, Flips.replaying = false, true
    -- vendor check again is cheap and keeps one code path; it sees the same price
    local ok, err = pcall(Flips.Evaluate, j.itemID, j.minPrice, j.listed, j.today, deals, j.seenAt, j.itemKey,
        j.source)
    Flips.deferRelist, Flips.replaying = saved, false
    if not ok then error(err, 0) end
    for _, d in ipairs(deals) do
        if d.kind == "relist" and d.profit >= Flips.MinProfit() then Flips.Alert(d) end
    end
    return #deals
end

local function relistStep()
    local clock = rawget(_G, "debugprofilestop")
    local start = type(clock) == "function" and clock() or nil
    local n, found = 0, 0
    while rq[rqHead] do
        local j = rq[rqHead]
        rq[rqHead], rqHead = nil, rqHead + 1
        if rqJob[j.itemID] == j then rqJob[j.itemID] = nil end
        local ok, got = pcall(relistOne, j)
        if ok then found = found + got else ns.Log("flips: relist check error: %s", tostring(got)) end
        n = n + 1
        if start then
            if clock() - start > Flips.RELIST_BUDGET_MS then break end
        elseif n >= Flips.RELIST_PER_FRAME then
            break
        end
    end
    if found > 0 and ns.Changed then ns.Changed("buy") end
    if not rq[rqHead] then
        rq, rqHead, rqTail = {}, 1, 0
        rqFrame:SetScript("OnUpdate", nil)
    end
end

function Flips.QueueRelist(itemID, minPrice, listed, today, seenAt, itemKey, source)
    local new = { itemID = itemID, minPrice = minPrice, listed = listed, today = today, seenAt = seenAt,
        itemKey = itemKey, source = source, rev = Flips.obsRev[itemID] }
    local j = rqJob[itemID]
    if j then
        for k in pairs(j) do j[k] = nil end
        for k, v in pairs(new) do j[k] = v end -- same place in the queue, newest sighting
    else
        rqTail = rqTail + 1
        rq[rqTail] = new
        rqJob[itemID] = new
    end
    rqFrame = rqFrame or CreateFrame("Frame")
    rqFrame:SetScript("OnUpdate", relistStep)
end

function Flips.RelistQueued() return rqTail - rqHead + 1 end

function Flips.OnBrowseResults(event, added)
    Flips.lastRead = { event = event, ok = false, count = 0, at = time and time() or 0 }
    local ok, results
    if event == "AUCTION_HOUSE_BROWSE_RESULTS_ADDED" and type(added) == "table" then
        ok, results = true, added -- only the new page, not the whole list again
    else
        local get = C_AuctionHouse and C_AuctionHouse.GetBrowseResults
        if type(get) ~= "function" then
            ns.Log("flips: C_AuctionHouse.GetBrowseResults missing, no alerts")
            return
        end
        ok, results = pcall(get)
    end
    if not ok then
        ns.Log("flips: GetBrowseResults error: %s", tostring(results))
        return
    end
    if type(results) ~= "table" then
        ns.Log("flips: browse results not readable (%s)", type(results))
        return
    end
    -- During a one-click scan, a page it did not ask for (a repeat, or one while no request is out) is not
    -- processed at all, so it cannot change the scan's counters.
    local id = Flips.PageID(results)
    Flips.lastRead.id = id
    if ns.Scan and not ns.Scan.Expect(event, id) then
        Flips.lastRead.ignored = true
        ns.Log("flips: %s ignored (not the page the scan asked for)", event)
        return
    end
    -- A new search restarts the counters, except the one a Buy click just asked Auctionator for.
    local handoff = Flips.handoffUntil and (time and time() or 0) <= Flips.handoffUntil
    if event ~= "AUCTION_HOUSE_BROWSE_RESULTS_ADDED" and not handoff then Flips.ResetScan() end
    Flips.deferRelist = #results > Flips.SYNC_ROWS
    local deals, skipped = Flips.Check(results)
    Flips.deferRelist = false
    Flips.lastResultsAt = time and time() or nil
    Flips.lastRead.ok, Flips.lastRead.gen = true, Flips.gen
    Flips.lastRead.count = #results
    Flips.lastRead.bad = skipped["no item id or price"] or 0 -- malformed rows
    local parts = {}
    for why, n in pairs(skipped) do parts[#parts + 1] = why .. "=" .. n end
    table.sort(parts)
    ns.Log("flips: %d results, %d new deals; skipped %s; pending item data %d", type(results) == "table"
        and #results or 0, #deals, #parts > 0 and table.concat(parts, " ") or "none", Flips.pendingCount)
    for _, deal in ipairs(deals) do if deal.profit >= Flips.MinProfit() then Flips.Alert(deal) end end
    if ns.Changed then
        ns.Changed("buy")
        ns.Changed("market")
    end
end

Flips.tooSmall = 0 -- vendor leads the last BuyRows left out (see ReachesMinimum)

-- A vendor lead whose browse quantity (all listings at every price) times its per-unit profit (the best any unit
-- can make: the browse price is the cheapest) is under the whole-deal minimum can never be funded, so it is not
-- worth a click. Unknown quantity or live listings (fresh depth) are left to the check; kind other than vendor too.
function Flips.ReachesMinimum(d)
    if d.kind ~= "vendor" then return true end
    local n = d.listed
    if type(n) ~= "number" or n ~= n or n < 1 then return true end
    if ns.Depth and ns.Depth.Fresh(d) then return true end
    return d.profit * n >= Flips.MinProfit()
end

-- Rows for the Buy view, best profit per item first. Per item only: browse totalQuantity counts
-- listings at every price, so "N at the lowest price" is not known.
-- gold: your copper, to flag deals you cannot afford one of. Re-applies the current minimum.
function Flips.BuyRows(gold)
    local rows, small = {}, 0
    for _, key in ipairs(Flips.order) do
        local d = Flips.found[key]
        local market = d.kind == "relist" or d.kind == "merchant"
        local sold = market and ns.Prices.SoldPerDay(d.itemID)
        local de = d.kind == "disenchant"
        local value = de and ns.Disenchant.Offer(d.itemID, d.itemKey, d.buy, ns.Disenchant.skill, d.source)
        if value then d.sellAt, d.profit = value, value - d.buy end
        local show = d.profit >= Flips.MinFor(d.kind, d.itemID)
            and (not market or (sold and sold >= ns.Deals.MIN_SOLD)) and (not de or value)
        if show and not Flips.ReachesMinimum(d) then
            show = false
            small = small + 1
        end
        if show then
            if d.kind == "relist" then d.sold = sold end
            rows[#rows + 1] = { key = key, kind = d.kind, itemID = d.itemID, buy = d.buy, sellAt = d.sellAt,
                profit = d.profit, listed = d.listed, days = d.days, where = d.where, seenAt = d.seenAt,
                source = d.source, perDay = d.perDay, perDayLow = d.perDayLow, sold = d.sold,
                affordable = type(gold) == "number" and gold >= d.buy }
        end
    end
    table.sort(rows, function(a, b)
        if a.profit ~= b.profit then return a.profit > b.profit end
        return a.key < b.key
    end)
    if small ~= Flips.tooSmall then
        ns.Log("flips: %d vendor leads left out: even buying every listed unit would make less than the minimum %s",
            small, money(Flips.MinProfit()))
    end
    Flips.tooSmall = small
    return rows
end

ns.RegisterEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", Flips.OnBrowseResults)
ns.RegisterEvent("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", Flips.OnBrowseResults)
ns.RegisterEvent("GET_ITEM_INFO_RECEIVED", Flips.OnItemInfo)

ns.AddCommand("flips", "- list buy opportunities found this session", function()
    local rows = Flips.BuyRows(GetMoney and GetMoney())
    if #rows == 0 then
        ns.Print("No deals yet this session. Scan the AH or open a merchant.")
        return
    end
    ns.Print(string.format("%d deals this session:", #rows))
    for _, d in ipairs(rows) do
        local market = d.kind ~= "vendor"
        print(string.format("  %s: %s, price %s, target %s, %s%s each", itemText(d.itemID), d.kind,
            money(d.buy), money(d.sellAt), market and "estimate only ~+" or "+",
            money(market and d.kind ~= "disenchant" and ns.Deals.ScenarioProfit(d.profit) or d.profit)))
    end
end)
