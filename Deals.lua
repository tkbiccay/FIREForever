-- FIREForever - Deals: decide whether a price is worth acting on.
-- Copyright (C) 2026 tkbiccay
-- This program is free software: you can redistribute it and/or modify it under the
-- terms of the GNU General Public License v3 or later. See LICENSE for details.
--
-- Engine code: pure, no WoW API calls. All money in copper. Lua 5.1, plain ASCII.

local _, ns = ...
ns = ns or {}

local Deals = {}
ns.Deals = Deals

Deals.AH_CUT = 0.05 -- auction house cut on a sale

-- What a sale at `price` pays after the cut. The client rounds the cut down (in-game, check 11:
-- 187 -> 9, 750 -> 37, 2260 -> 113), so net = price - floor(price * 5 / 100). Integer maths.
function Deals.Net(price)
    return price - math.floor(price * 5 / 100)
end

local function positive(n)
    return type(n) == "number" and n == n and n > 0 and n < math.huge
end

-- Buy on the auction house, sell to a vendor.
-- Returns profit per item in copper, or nil and a reason.
function Deals.VendorFlip(buyPrice, vendorPrice, minProfit)
    if not positive(buyPrice) then return nil, "no auction price" end
    if not positive(vendorPrice) then return nil, "no vendor price" end
    local profit = vendorPrice - buyPrice
    if profit < (minProfit or 1) then return nil, "below minimum profit" end
    return profit
end

-- Buy on the auction house, relist higher.
-- Returns profit per item after the cut, or nil and a reason.
function Deals.Relist(buyPrice, sellPrice, minProfit)
    if not positive(buyPrice) then return nil, "no buy price" end
    if not positive(sellPrice) then return nil, "no sell price" end
    local profit = Deals.Net(sellPrice) - buyPrice
    if profit < (minProfit or 1) then return nil, "below minimum profit" end
    return profit
end

-- Where to sell `count` of an item you hold, from the prices we have.
-- ah: lowest auction price per item (or nil); ageDays: how old that price is (or nil);
-- vendor: what a vendor pays per item (or nil); bound: true if it cannot go on the AH.
-- Returns { where = "ah"|"vendor"|"hold", unit, total, stale, now? } or nil and a reason.
-- AH totals are after the 5% cut but before the deposit (deposit is not known yet).
-- median, recentLow: from History (AH search observations): the 30-day median low ask and the
-- latest low ask if seen within staleDays. If recentLow is more than HOLD_BELOW % under the median,
-- advise "hold" at the median instead of dumping into a depressed market, unless a vendor pays
-- more than the median would.
Deals.HOLD_BELOW = 30
function Deals.SellAdvice(count, ah, ageDays, vendor, bound, staleDays, median, recentLow)
    if type(count) ~= "number" or count < 1 then return nil, "nothing to sell" end
    local hasVendor = positive(vendor)
    local hasAH = positive(ah) and not bound
    if not hasAH and not hasVendor then
        return nil, bound and "bound, no vendor price" or "no price"
    end
    if not bound and positive(median) and positive(recentLow)
        and recentLow * 100 < median * (100 - Deals.HOLD_BELOW) then
        -- Totals take the cut on the whole sale (each part's cut rounds down, so selling in parts can only pay
        -- more): conservative, as on one invoice.
        local heldTotal = Deals.Net(median * count)
        if not hasVendor or heldTotal > vendor * count then
            return { where = "hold", unit = median, total = heldTotal, stale = false, now = recentLow }
        end
    end
    if hasAH then
        local total = Deals.Net(ah * count)
        if not hasVendor or total > vendor * count then
            local stale = type(ageDays) ~= "number" or ageDays > (staleDays or 2)
            return { where = "ah", unit = ah, total = total, stale = stale }
        end
    end
    return { where = "vendor", unit = vendor, total = vendor * count, stale = false }
end

-- Quest reward choice. choices: dense array of { count, vendor, ah, ageDays, bindType, liquid }.
-- The pick is the most vendor gold (sure). An AH value counts only for a tradable reward (bindType 0, 2, 3;
-- unknown counts as bound) with a fresh price (<= QUEST_STALE days) in a liquid market, after the cut and
-- before the deposit, and is shown as an estimate only when it beats the sure pick.
-- Returns { pick, sure, best, est } (pick or best may be nil), or nil and a reason.
Deals.QUEST_STALE = 2
local TRADABLE = { [0] = true, [2] = true, [3] = true }
function Deals.QuestPick(choices)
    local pick, sure, best, est = nil, 0, nil, 0
    for i = 1, #choices do
        local c = choices[i]
        local n = positive(c.count) and c.count or 1
        if positive(c.vendor) and c.vendor * n > sure then pick, sure = i, c.vendor * n end
        if TRADABLE[c.bindType] and c.liquid == true and positive(c.ah) and type(c.ageDays) == "number"
            and c.ageDays >= 0 and c.ageDays <= Deals.QUEST_STALE and Deals.Net(c.ah * n) > est then
            best, est = i, Deals.Net(c.ah * n)
        end
    end
    if best and est <= sure then best, est = nil, 0 end
    if not pick and not best then return nil, "no price" end
    return { pick = pick, sure = sure, best = best, est = best and est or nil }
end

-- Illustrative historical asking-price scenario, not a fitted probability or realised sale.
-- Excludes unverified deposits; never use this haircut as a funding decision.
Deals.RELIST_SCENARIO_PCT = 34
function Deals.ScenarioProfit(targetProfit)
    if not positive(targetProfit) then return nil end
    return math.floor(targetProfit * Deals.RELIST_SCENARIO_PCT / 100)
end

-- Estimated position limit, not a measured fill rate: two days at 25% market share.
Deals.SELL_DAYS, Deals.SHARE = 2, 25
function Deals.RelistCap(sold, listedLow)
    if not positive(sold) or sold < Deals.MIN_SOLD then return nil end
    local cap = math.max(1, math.floor(sold * Deals.SELL_DAYS * Deals.SHARE / 100))
    if positive(listedLow) then cap = math.min(cap, math.max(1, math.floor(listedLow))) end
    return cap
end

-- Buy on the AH below its recent market and relist near the median.
-- stats: History.Stats result. Needs minDays of history and a buy at least DISCOUNT % under
-- the median, so one cheap day or a thin history does not look like a deal.
-- Returns profit per item after the cut (relisting at the median) and the median, or nil and a reason.
Deals.DISCOUNT = 20
Deals.VOLATILE = 3
Deals.SPREAD = 50     -- % of the median the middle half of daily lows may span
Deals.LIQ_SCANS = 5   -- Auctionator must have scanned at least this many of the last 14 days
Deals.LIQ_SHARE = 50  -- and the item been listed on at least this % of those scans
Deals.MIN_SOLD = 1    -- units sold per day on this house (ForeverDB.net's Blizzard AH data)
Deals.LIQ_UNITS = 3   -- with at least this many units listed on a typical day (listings, not sales)
-- Is the market deep and steady enough to resell into? liq: AtrDB.Liquidity (nil = unknown).
function Deals.Liquid(liq)
    if type(liq) ~= "table" then return false, "liquidity unknown" end
    if (liq.scans or 0) < Deals.LIQ_SCANS then return false, "not enough scans" end
    if liq.days * 100 < liq.scans * Deals.LIQ_SHARE or liq.median < Deals.LIQ_UNITS then return false, "thin market" end
    -- Selling, not just listed: liq.sold = units sold per day on this house (Prices.SoldPerDay). Replayed on
    -- Auctionator's real history (tools/replay.py, 2026-12-03): relist signals for items missing from the house's
    -- sales list were 54% of signals but earned 8s each, 7% of the profit; with sales >= 1 a day: +135s each.
    if not positive(liq.sold) or liq.sold < Deals.MIN_SOLD then return false, "not selling" end
    return true
end

function Deals.AHFlip(buyPrice, stats, minProfit, minDays, liq)
    if not positive(buyPrice) then return nil, "no buy price" end
    if type(stats) ~= "table" or (stats.days or 0) < (minDays or 5) then
        return nil, "not enough history"
    end
    local liquid, lwhy = Deals.Liquid(liq)
    if not liquid then return nil, lwhy end
    -- Target the 25th percentile of the daily lows: a price the market reaches often, so a listing there sells.
    -- Replayed on Auctionator's real history (tools/replay.py, 7,568 items, 2026-12-01): target p25 + buy at or
    -- under 80% of it + liquidity gave 1,228 signals, 57% reaching the target within 3 scans, +68s each; the old
    -- min(median, recent) target with volatility/spread gates gave fewer signals and lost money in the replay.
    -- The volatility (3x) and spread gates cost 64% of the profit for 2 points of hit rate: removed (p25 is
    -- already robust to spikes).
    local target = stats.p25 or math.min(stats.median, stats.recent or stats.median)
    if buyPrice * 100 > target * (100 - Deals.DISCOUNT) then
        return nil, "not below market"
    end
    local profit, why = Deals.Relist(buyPrice, target, minProfit)
    if not profit then return nil, why end
    return profit, target
end

-- Advice for one of your auctions of qty units. mine: your price per unit; cheapest: lowest price per
-- unit from other sellers, your units excluded (nil only when complete listings show nobody else);
-- vendor: what a vendor pays per unit; cost: what these qty units cost you in total (nil: unknown).
-- The cut is taken on the whole sale (check 11: 17 x 11c = 187c, cut 9c), which is also the lowest
-- net if it sells in parts (each part's cut rounds down). Deposit is not included.
-- Returns { action, price, net, netEach, loss } (net and loss are totals) or nil and a reason. action:
--   "lowest"   nobody else lists at or under your price: keep it
--   "undercut" someone lists at or under you: repost at price (1c under them)
--   "loss"     as undercut, but net is below cost: loss = copper lost in total. You decide.
--   "floor"    undercutting would net no more than a vendor pays: let it expire, then vendor it
function Deals.Repost(mine, cheapest, qty, vendor, cost)
    if not positive(mine) then return nil, "no price" end
    if type(qty) ~= "number" or qty < 1 or qty ~= math.floor(qty) or qty == math.huge then
        return nil, "bad quantity"
    end
    if cheapest == nil or (positive(cheapest) and cheapest > mine) then return { action = "lowest" } end
    if not positive(cheapest) then return nil, "bad listing price" end
    local price = math.floor(cheapest) - 1
    local net = price > 0 and Deals.Net(price * qty) or 0
    local r = { price = price > 0 and price or nil, net = net, netEach = math.floor(net / qty) }
    if price < 1 or (positive(vendor) and net <= vendor * qty) then
        r.action = "floor"
    elseif positive(cost) and net < cost then
        r.action, r.loss = "loss", cost - net
    else
        r.action = "undercut"
    end
    return r
end

-- Whether a bag item may be offered for sale. Fails closed: anything not known to be safe is "review".
-- info: { kept, keepUnreadable, cached, classID, bindType, equipLoc, quality, boundKnown }.
-- classID, bindType and quality
-- must be whole numbers, equipLoc a string ("" for none) and boundKnown true (bag binding read).
-- Returns nil (fine to sell), or "keep" (never offered) / "review" (shown, not counted, not handed off)
-- and the reason. Equipment of quality 1 (white) or better is review-only; grey gear may be sold.
Deals.QUEST_CLASS, Deals.QUEST_BIND = 12, 4
local function whole(n) return type(n) == "number" and n >= 0 and n == math.floor(n) and n < math.huge end
function Deals.Guard(info)
    if type(info) ~= "table" then return "review", "item info not loaded" end
    if info.kept then return "keep", "on your keep list" end
    -- Known quest evidence wins even when other fields are missing.
    if info.classID == Deals.QUEST_CLASS or info.bindType == Deals.QUEST_BIND then return "keep", "quest item" end
    if info.keepUnreadable then return "review", "keep list unreadable: /fireforever keep reset" end
    if not info.cached then return "review", "item info not loaded" end
    if not (whole(info.classID) and whole(info.bindType) and whole(info.quality) and type(info.equipLoc) == "string")
    then
        return "review", "item info incomplete"
    end
    if info.boundKnown ~= true then return "review", "binding unknown" end
    -- Not equipment: "" on older clients, INVTYPE_NON_EQUIP_IGNORE on modern ones (in game 2026-12-01: Linen
    -- Cloth, Light Leather and Tough Jerky were flagged as equipment before this).
    local equippable = info.equipLoc ~= "" and info.equipLoc ~= "INVTYPE_NON_EQUIP_IGNORE"
    if equippable and info.quality >= 1 then return "review", "equipment: check it is not an upgrade" end
    return nil
end

-- Listing price per unit for an item you are about to post. All amounts per unit, before the deposit. net is
-- a conservative floor: floor(95% of unit). The cut is rounded on the whole sale, so any quantity nets at
-- least this per unit. cheapest: lowest other seller per unit (nil: none seen; anything else non-positive
-- is invalid); complete: listings fully read with your units marked; fallback: the Sell estimate (used
-- only when no other seller is seen); vendor: per unit; cost: estimated FIFO cost per unit (nil: unknown);
-- target: the current relist deal's expected sale price (nil: none).
-- Returns { action, unit, net, basis, loss, belowTarget } or nil and a reason. action:
--   "post"     complete listings: list at unit (basis "undercut": 1c under the cheapest other seller;
--              "no competition": nobody else lists it, at the estimate)
--   "estimate" listings incomplete: unit is provisional (basis says from what); no vendor/loss verdict
--   "vendor"   complete listings and a vendor pays at least the net
--   "review"   complete listings, but the net is below your estimated cost or unit below the target
Deals.POST_HOURS = 8 -- owner decision 2026-12-05: always post for 8 hours (deposit per duration unverified)
function Deals.PostPrice(cheapest, complete, fallback, vendor, cost, target)
    if cheapest ~= nil and not positive(cheapest) then return nil, "bad listing price" end
    local unit, basis
    if cheapest then
        unit, basis = math.floor(cheapest) - 1, "undercut"
        if unit < 1 then
            if complete and positive(vendor) then return { action = "vendor", unit = 0, net = 0, basis = basis } end
            return nil, "cannot undercut a 1c listing"
        end
    elseif positive(fallback) then
        unit, basis = math.floor(fallback), "no competition"
    else
        return nil, "no price"
    end
    local r = { unit = unit, net = math.floor(unit * 95 / 100), basis = basis }
    if not complete then
        r.action = "estimate"
    elseif positive(vendor) and r.net <= vendor then
        r.action = "vendor"
    else
        if positive(cost) and r.net < cost then r.loss = cost - r.net end
        if positive(target) and unit < target then r.belowTarget = target end
        r.action = (r.loss or r.belowTarget) and "review" or "post"
    end
    return r
end

-- Highest unit price still worth paying: net resale per unit minus the minimum profit.
function Deals.MaxBuy(netSell, minProfit)
    if not positive(netSell) then return nil end
    return netSell - (minProfit or 1)
end

-- Live depth: which listings are worth buying. listings: { { unitPrice, quantity }, ... } in any order;
-- netSell: what one unit brings after costs (vendor price, or relist median after the cut).
-- Returns { qty, cost, profit, worst, lots = { { unit, qty }, ... } } (cheapest first), qty 0 if none.
-- maxCap (optional): a further ceiling, e.g. the relist discount rule (20% under the median).
function Deals.Depth(listings, netSell, minProfit, maxCap)
    local maxUnit = Deals.MaxBuy(netSell, minProfit)
    if maxUnit and maxCap then maxUnit = math.min(maxUnit, maxCap) end
    local r = { qty = 0, cost = 0, profit = 0, lots = {} }
    if not maxUnit or type(listings) ~= "table" then return r end
    local sorted = {}
    for _, l in ipairs(listings) do
        if positive(l.unitPrice) and type(l.quantity) == "number" and l.quantity >= 1 then
            sorted[#sorted + 1] = l
        end
    end
    table.sort(sorted, function(a, b) return a.unitPrice < b.unitPrice end)
    for _, l in ipairs(sorted) do
        if l.unitPrice > maxUnit then break end
        local q = math.floor(l.quantity)
        r.qty, r.cost = r.qty + q, r.cost + q * l.unitPrice
        r.profit = r.profit + q * (netSell - l.unitPrice)
        r.worst = l.unitPrice
        r.lots[#r.lots + 1] = { unit = l.unitPrice, qty = q }
    end
    return r
end

-- Cost of n units from a book of listings, cheapest first ({ { unitPrice, quantity } } sorted, a merchant entry
-- has quantity math.huge). take = true removes them. Returns cost, or nil when the book runs out.
local function fromBook(book, n, take)
    local cost, i = 0, 1
    while n > 0 do
        local l = book[i]
        if not l then return nil end
        local q = math.min(n, l.quantity)
        cost, n = cost + q * l.unitPrice, n - q
        if take then
            l.quantity = l.quantity - q
            if l.quantity == 0 then table.remove(book, i) else i = i + 1 end
        else
            i = i + 1
        end
    end
    return cost
end

-- Spend gold once across competing deals and crafts, drawing on one shared supply of listings.
-- plans: direct { key, kind, netSell, lots | itemID + maxUnit, held?, maxQty?, heldUnits? }: buy units, resell
--          at netSell each. With itemID, units come from books[itemID] up to maxUnit; otherwise from its own lots.
--        craft { key, kind = "craft", sure = true, reagents = { { itemID, qty } }, revenue, minProfit, maxCrafts }:
--          one craft takes qty units of every reagent from books, cheapest first; all of them or nothing.
-- books: { [itemID] = { { unitPrice, quantity }, ... } } cheapest first (copied, never changed).
-- Deterministic greedy: each step takes the best next action (one listing of a direct plan, or one craft), at
-- its current marginal cost: vendor-backed (kind "vendor" or sure) before market risk, then return per copper.
-- A step is taken only if gold and supply cover all of it; supply and gold drop only when it is taken.
-- reserve: copper kept back; relistCapPct: most of the spendable gold one relist item may take, counting stock
-- already held (plan.held, copper); maxQty: at most that many units (about one day of supply), minus heldUnits.
-- held: { [itemID] = units } reagents already in the crafter's bags. Crafts use them before buying: they cost
-- no gold but are valued at replacement cost, the next listings in books after every unit already taken (bought
-- or used); those listings are then set aside, so no later purchase reuses that depth and profit is never
-- overstated. Units beyond the listings are never used. Only crafts use them.
-- Returns { [key] = { qty, cost, profit, buys = { [itemID] = { units, cost } }, used = { [itemID] = units } } }
-- (only plans that got any; cost is gold spent), totals { qty, cost, profit, left }. qty counts units for direct
-- plans and crafts for craft plans.
function Deals.Allocate(plans, gold, reserve, relistCapPct, books, held)
    -- A reserve that is not a finite, non-negative number funds nothing (never a bigger budget).
    local okR = type(reserve) == "number" and reserve == reserve and reserve >= 0 and reserve < math.huge
    local spendable = okR and math.max(0, (gold or 0) - reserve) or 0
    local left, out, tot = spendable, {}, { qty = 0, cost = 0, profit = 0 }
    local cap = math.floor(spendable * (relistCapPct or 25) / 100)
    local supply, have, taken = {}, {}, {}
    for id, n in pairs(type(held) == "table" and held or {}) do
        if type(n) == "number" and n >= 1 and type(books) == "table" and type(books[id]) == "table" then
            have[id] = math.floor(n)
        end
    end
    -- Replacement cost of n bag units of id: the next n units of the original listings after every unit already
    -- taken (bought by any plan, or used from bags), so a shallow cheap listing is never reused as the mark.
    -- nil when the listings run out: such units cannot be valued and are not used.
    local function replace(id, after, n)
        local skip, cost = after, 0
        for _, l in ipairs(books[id]) do
            local q = l.quantity
            if skip >= q then
                skip = skip - q
            else
                local k = math.min(q - skip, n)
                cost, n, skip = cost + k * l.unitPrice, n - k, 0
                if n == 0 then return cost end
            end
        end
        return n == 0 and cost or nil
    end
    local function book(id)
        if supply[id] == nil then
            local list = {}
            for _, l in ipairs((books or {})[id] or {}) do
                list[#list + 1] = { unitPrice = l.unitPrice, quantity = l.quantity }
            end
            supply[id] = list
        end
        return supply[id]
    end
    for i, p in ipairs(plans) do
        if p.kind ~= "craft" and not p.itemID then -- own lots: a private book
            local own = {}
            for _, l in ipairs(p.lots or {}) do own[#own + 1] = { unitPrice = l.unit, quantity = l.qty } end
            table.sort(own, function(x, y) return x.unitPrice < y.unitPrice end)
            supply["plan" .. i] = own
            p.bookKey = "plan" .. i
        end
    end
    local function sure(p) return p.sure or p.kind == "vendor" end
    -- A plan's next step at current supply, before gold: { units, unit (cost each), gain each, limit } or false.
    -- Crafts come in batches of equal marginal cost (crafts that fit in every reagent's cheapest listing).
    local users = {} -- itemID or book key -> plans drawing on it
    local function use(id, p)
        users[id] = users[id] or {}
        users[id][#users[id] + 1] = p
    end
    for _, p in ipairs(plans) do
        if p.kind == "craft" then
            for _, r in ipairs(p.reagents) do use(r.itemID, p) end
        else
            use(p.bookKey or p.itemID, p)
        end
    end
    local function compute(p)
        local a = out[p.key] or { qty = 0, cost = 0 }
        if p.kind == "craft" then
            local room = (p.maxCrafts or math.huge) - a.qty
            if room <= 0 then return false end
            local cost, spend, batch = 0, 0, room
            for _, r in ipairs(p.reagents) do
                local own = math.min(have[r.itemID] or 0, r.qty)
                local c, v = 0, 0
                if own < r.qty then
                    local list = book(r.itemID)
                    c = fromBook(list, r.qty - own, false)
                    if not c then return false end
                    local q = list[1].quantity
                    batch = math.min(batch, q >= r.qty and math.floor(q / r.qty) or 1)
                end
                if own > 0 then -- valued after this craft's own purchases; deeper each craft: one at a time
                    v = replace(r.itemID, (taken[r.itemID] or 0) + r.qty - own, own)
                    if not v then return false end
                    batch = 1
                end
                cost, spend = cost + c + v, spend + c
            end
            if p.revenue - cost < (p.minProfit or 1) then return false end
            return { units = math.max(batch, 1), unit = cost, gold = spend, gain = p.revenue - cost }
        end
        local l = book(p.bookKey or p.itemID)[1]
        if not l or l.unitPrice >= p.netSell or (p.maxUnit and l.unitPrice > p.maxUnit) then return false end
        local q = l.quantity
        if p.maxQty then q = math.min(q, p.maxQty - (p.heldUnits or 0) - a.qty) end
        if p.kind == "relist" then q = math.min(q, math.floor((cap - a.cost - (p.held or 0)) / l.unitPrice)) end
        if q <= 0 then return false end
        return { units = q, unit = l.unitPrice, gain = p.netSell - l.unitPrice }
    end
    local steps = {}
    local function better(p, x, q, y)
        if sure(p) ~= sure(q) then return sure(p) end
        local m, n = x.gain * y.unit, y.gain * x.unit -- x.gain/x.unit vs y.gain/y.unit, exact
        if m ~= n then return m > n end
        return p.key < q.key
    end
    for _ = 1, 100000 do
        local bestP, bestS, bestN
        for _, p in ipairs(plans) do
            if steps[p] == nil then steps[p] = compute(p) end
            local st = steps[p]
            local price = st and (st.gold or st.unit) -- gold per step (crafts from bags cost none)
            local n = st and (price > 0 and math.min(st.units, math.floor(left / price)) or st.units) or 0
            if n > 0 and (not bestP or better(p, st, bestP, bestS)) then bestP, bestS, bestN = p, st, n end
        end
        if not bestP then break end
        local a = out[bestP.key] or { qty = 0, cost = 0, profit = 0, buys = {}, used = {} }
        out[bestP.key] = a
        local function took(id, units, cost)
            local b = a.buys[id] or { units = 0, cost = 0 }
            b.units, b.cost = b.units + units, b.cost + cost
            a.buys[id] = b
        end
        local touched = {}
        if bestP.kind == "craft" then
            for _, r in ipairs(bestP.reagents) do
                local need = r.qty * bestN
                local own = math.min(have[r.itemID] or 0, need)
                if own > 0 then
                    have[r.itemID] = have[r.itemID] - own
                    a.used[r.itemID] = (a.used[r.itemID] or 0) + own
                end
                taken[r.itemID] = (taken[r.itemID] or 0) + need
                if need > own then took(r.itemID, need - own, fromBook(book(r.itemID), need - own, true)) end
                -- The listings that value the bag units are set aside (no gold, not a purchase), so no later plan
                -- can buy that depth again and leave the bag units marked below what replacing them costs.
                if own > 0 then fromBook(book(r.itemID), own, true) end
                touched[#touched + 1] = r.itemID
            end
        else
            local id = bestP.bookKey or bestP.itemID
            fromBook(book(id), bestN, true)
            if bestP.itemID then taken[id] = (taken[id] or 0) + bestN end
            took(bestP.itemID or bestP.key, bestN, bestN * bestS.unit)
            touched[1] = id
        end
        local cost, gain = bestN * (bestS.gold or bestS.unit), bestN * bestS.gain
        a.qty, a.cost, a.profit = a.qty + bestN, a.cost + cost, a.profit + gain
        left = left - cost
        tot.qty, tot.cost, tot.profit = tot.qty + bestN, tot.cost + cost, tot.profit + gain
        steps[bestP] = nil
        for _, id in ipairs(touched) do
            for _, p in ipairs(users[id] or {}) do steps[p] = nil end
        end
    end
    tot.left = left
    return out, tot
end

-- One craft. reagents: { { itemID, qty, price } } per craft (price per unit); revenue: net copper per craft.
-- Returns { cost, revenue, profit, ceilings = { [itemID] = { breakEven, buyBelow } } } or nil and a reason.
-- breakEven: most per unit with the craft still at zero profit, the other reagents at their price;
-- buyBelow: the same less minProfit. Each ceiling assumes the others at their price (they do not add up).
function Deals.Craft(reagents, revenue, minProfit)
    if not positive(revenue) then return nil, "output value unknown" end
    local cost = 0
    for _, r in ipairs(reagents) do
        if not positive(r.price) or not whole(r.qty) or r.qty < 1 then return nil, "a reagent has no price" end
        cost = cost + r.price * r.qty
    end
    local out = { cost = cost, revenue = revenue, profit = revenue - cost, ceilings = {} }
    for _, r in ipairs(reagents) do
        local room = revenue - (cost - r.price * r.qty)
        out.ceilings[r.itemID] = { breakEven = math.floor(room / r.qty),
            buyBelow = math.floor((room - (minProfit or 1)) / r.qty) }
    end
    return out
end
