-- FIREForever - Depth: live quantities for a deal when its AH listings are shown.
-- Copyright (C) 2026 tkbiccay
-- This program is free software: you can redistribute it and/or modify it under the
-- terms of the GNU General Public License v3 or later. See LICENSE for details.
--
-- Adapter. When the client loads an item's commodity listings (after a Buy click searches it, or
-- the player clicks it in the AH), read them: how many units sit at or under the most worth paying,
-- the exact cost and profit. Never sends a query itself. Commodities (check 10) and single-item gear
-- listings. Lua 5.1, plain ASCII.

local _, ns = ...
ns = ns or {}

local Depth = {}
ns.Depth = Depth

Depth.MAX_LISTINGS = 200 -- read at most this many listings per item
Depth.FRESH_SECONDS = 300 -- depth older than this is shown as stale and left out of the plan

-- Net resale per unit for a deal: vendor price, or relist median after the cut.
function Depth.NetSell(d)
    if d.kind == "vendor" then return d.sellAt end
    if d.kind == "relist" then return ns.Deals.Net(d.sellAt) end
    return nil
end

-- Most worth paying per unit: net resale minus minimum profit; a relist also keeps its discount rule.
function Depth.MaxCap(d)
    if d.kind == "relist" then return math.floor(d.sellAt * (100 - ns.Deals.DISCOUNT) / 100) end
    return nil
end

-- Store depth for both deal kinds of an item from listings read just now. Empty listings (none left,
-- or an error) still replace older depth, so a quote that vanished cannot stay in the plan.
-- The same listings often arrive twice in a row (Auctionator and the client each trigger a read): an identical
-- read of an item within REPEAT_SECONDS is not processed again.
Depth.REPEAT_SECONDS = 2
local lastApply = {}

-- After a Buy click the player waits for a verdict: BUY (how many, the price limit, cost, profit) or SKIP, said
-- once when the complete listings for that deal load (found in game 2026-12-05: single units bought for 1c-7c
-- because the click message read as advice to buy). Depth.awaiting[itemID] = { key, at }.
Depth.awaiting = {}
Depth.AWAIT_SECONDS = 120
function Depth.Await(key, itemID)
    Depth.awaiting[itemID] = { key = key, at = time and time() or 0 }
end

-- Pure text of the verdict for a complete check. d: the deal; depth: Deals.Depth result; maxUnit: price limit.
function Depth.Verdict(name, depth, maxUnit, fundable, need)
    local M = ns.Money.Format
    if depth.qty == 0 then
        return ("SKIP %s: nothing is listed at or under %s any more."):format(name, M(maxUnit))
    end
    if fundable then
        return ("BUY %s: %d at or under %s each. Costs %s, sure profit +%s when sold to a vendor."):format(name,
            depth.qty, M(maxUnit), M(depth.cost), M(depth.profit))
    end
    return ("SKIP %s: the %d listed under the vendor price make only +%s together (a deal needs +%s). Not worth "
        .. "the clicks."):format(name, depth.qty, M(depth.profit), M(need))
end
local function apply(itemID, listings, full, own, ownUnknown, source, unreadable)
    local parts = { source, tostring(full), tostring(ownUnknown), own, unreadable or 0 }
    for _, l in ipairs(listings) do
        parts[#parts + 1] = l.unitPrice .. ":" .. l.quantity
    end
    local sig = table.concat(parts, "|")
    local now = type(rawget(_G, "GetTime")) == "function" and GetTime() or (time and time() or 0)
    local prev = lastApply[itemID]
    if prev and prev.sig == sig and now - prev.at < Depth.REPEAT_SECONDS then return end
    lastApply[itemID] = { sig = sig, at = now }
    local changed = false
    for _, kind in ipairs({ "vendor", "relist" }) do
        local d = ns.Flips.found[kind .. ":" .. itemID]
        if d then
            local net = Depth.NetSell(d)
            local minProfit = ns.Flips.MinFor(kind, itemID)
            local depth = ns.Deals.Depth(listings, net, minProfit, Depth.MaxCap(d))
            depth.listings, depth.partial, depth.at = listings, not full, time and time() or 0
            depth.own, depth.ownUnknown, depth.net, depth.source = own, ownUnknown, net, source
            depth.unreadable = unreadable or 0
            if depth.unreadable > 0 then depth.partial = true end
            d.depth, changed = depth, true
            -- What this check found, kept apart from depth (which any new search clears) for the next step:
            -- valid while the deal's price and target are unchanged and for CHECK_SECONDS.
            -- fundable: passes the same gates the plan uses (complete, readable, own auctions known, whole-deal
            -- minimum profit at the setting in force).
            Depth.checked[d.key] = { buy = d.buy, sellAt = d.sellAt, at = depth.at, qty = depth.qty,
                minUnit = depth.lots and depth.lots[1] and depth.lots[1].unit or nil, minProfit = ns.Flips.MinProfit(),
                minKind = ns.Flips.MinFor(d.kind, d.itemID),
                fundable = depth.qty > 0 and not depth.partial and not depth.ownUnknown
                    and depth.profit >= ns.Flips.MinProfit() }
            local maxUnit = math.min(ns.Deals.MaxBuy(net, minProfit) or 0, Depth.MaxCap(d) or math.huge)
            ns.Log("depth: %s %d (%s): %d units at or under %s, cost %s, profit %s%s%s", kind, itemID, source,
                depth.qty, ns.Money.Format(maxUnit),
                ns.Money.Format(depth.cost), ns.Money.Format(depth.profit), depth.partial and " (partial list)" or "",
                ownUnknown and " (own auctions unknown: not planned)" or "")
            if depth.unreadable > 0 then
                ns.Log("depth: %d %s listing rows unreadable (missing price or quantity)", depth.unreadable, source)
            end
            local w = Depth.awaiting[itemID]
            if w and w.key == d.key and kind == "vendor" then
                if depth.at - w.at < 0 or depth.at - w.at > Depth.AWAIT_SECONDS then
                    Depth.awaiting[itemID] = nil
                elseif not depth.partial and not ownUnknown then -- incomplete: wait for the full list
                    Depth.awaiting[itemID] = nil
                    local msg = Depth.Verdict(ns.Prices.Item(itemID) or ("item " .. itemID), depth, maxUnit,
                        Depth.checked[d.key].fundable, ns.Flips.MinProfit())
                    ns.Print(msg)
                    ns.Log("depth: verdict %s", msg)
                end
            end
        end
    end
    if changed then ns.Changed("buy") end
end

local function hasDeal(itemID)
    if ns.Flips.found["vendor:" .. itemID] or ns.Flips.found["relist:" .. itemID] then return true end
    ns.Log("depth: item %d listings loaded, no deal for it: ignored", itemID)
    return false
end

local function count(n) -- a whole number >= 0, else nil
    n = tonumber(n)
    return n and n >= 0 and n < math.huge and n == math.floor(n) and n or nil
end

-- Read an item's loaded commodity listings, other sellers only.
-- Returns listings { { unitPrice, quantity } }, own units, ownUnknown, full, unreadable rows; nil if no API.
-- A failed count read or any row with a missing or invalid price, quantity or own count is unreadable,
-- and full is then false: callers must not treat what was read as complete.
function Depth.ReadCommodity(itemID)
    local ah = C_AuctionHouse
    if type(itemID) ~= "number" or type(ah) ~= "table" or type(ah.GetNumCommoditySearchResults) ~= "function" then
        return nil
    end
    local okN, n = pcall(ah.GetNumCommoditySearchResults, itemID)
    n = okN and count(n)
    local listings, own, ownUnknown, bad = {}, 0, false, n and 0 or 1
    for i = 1, math.min(n or 0, Depth.MAX_LISTINGS) do
        local ok, info = pcall(ah.GetCommoditySearchResultInfo, itemID, i)
        local q = ok and type(info) == "table" and count(info.quantity)
        local price = ok and type(info) == "table" and count(info.unitPrice)
        local mine = ok and type(info) == "table" and info.numOwnerItems -- your units are not for sale to you
        local mineOK = mine == nil or (count(mine) and q and count(mine) <= q)
        if q and q > 0 and price and price > 0 and mineOK then
            mine = mine and count(mine)
            if mine then own = own + mine else ownUnknown = true end
            if q - (mine or 0) > 0 then -- a row of only your own units is not supply
                listings[#listings + 1] = { unitPrice = price, quantity = q - (mine or 0) }
            end
        else
            bad = bad + 1
        end
    end
    local full = n and bad == 0 and n <= Depth.MAX_LISTINGS and type(ah.HasFullCommoditySearchResults) == "function"
    if full then
        local okF, f = pcall(ah.HasFullCommoditySearchResults, itemID)
        full = okF and f and true or false
    end
    return listings, own, ownUnknown, full, bad
end

-- The latest commodity listings read per item, whatever the reason for the read: one canonical snapshot that
-- every strategy (direct deals, crafts) uses. complete = the whole list, every row readable, own auctions known.
Depth.snap = {}
local function remember(itemID, listings, full, own, ownUnknown, bad, source, key)
    local list = {}
    for _, l in ipairs(listings) do list[#list + 1] = { unitPrice = l.unitPrice, quantity = l.quantity } end
    table.sort(list, function(x, y) return x.unitPrice < y.unitPrice end)
    Depth.snap[itemID] = { listings = list, at = time and time() or 0, source = source,
        own = own, ownUnknown = ownUnknown, bad = bad or 0,
        itemLevel = key and (key.itemLevel or 0), itemSuffix = key and (key.itemSuffix or 0),
        pet = key and (key.battlePetSpeciesID or 0),
        complete = full and (bad or 0) == 0 and not ownUnknown and true or false }
end

-- An item's fresh, complete listings (cheapest first), or nil: the only supply plans may share.
local function freshSnapshot(itemID)
    local s = Depth.snap[itemID]
    local age = s and (time and time() or 0) - s.at
    if age and age >= 0 and age <= Depth.FRESH_SECONDS then return s end
end

function Depth.Book(itemID)
    local s = freshSnapshot(itemID)
    if s and s.source == "commodity" and s.complete then return s.listings end
end

-- Direct deals share the same observed supply. Partial commodities are advice only; single
-- non-commodity listings can be used when readable, even when stacks elsewhere were skipped.
local function directSnapshot(d)
    local s = freshSnapshot(d.itemID)
    if not s or s.ownUnknown or s.bad ~= 0 then return nil end
    if s.source == "commodity" then return s.complete and s or nil end
    local k = d.itemKey
    if s.source == "item" and type(k) == "table" and k.itemID == d.itemID
        and (k.itemLevel or 0) == s.itemLevel and (k.itemSuffix or 0) == s.itemSuffix
        and (k.battlePetSpeciesID or 0) == s.pet then return s end
end

-- Listings loaded for a commodity: feed the deal's depth and, if you have it listed, repost advice.
function Depth.OnCommodityResults(_, itemID)
    if type(itemID) ~= "number" then return end
    local owned = ns.Owned and ns.Owned.Has(itemID)
    local posting = ns.Handoff.Posting(itemID)
    local reagent = ns.Crafts and ns.Crafts.IsReagent(itemID)
    if not owned and not posting and not reagent and not hasDeal(itemID) then return end
    local listings, own, ownUnknown, full, bad = Depth.ReadCommodity(itemID)
    if not listings then return end
    remember(itemID, listings, full, own, ownUnknown, bad, "commodity")
    if ns.Flips.found["vendor:" .. itemID] or ns.Flips.found["relist:" .. itemID] then
        apply(itemID, listings, full, own, ownUnknown, "commodity", bad)
    end
    if owned then ns.Owned.OnListings(itemID, listings, ownUnknown, full, bad) end
    if posting then ns.Handoff.OnPostListings(itemID, listings, ownUnknown, full, bad) end
    if reagent then ns.Crafts.OnListings(itemID, listings, full, ownUnknown, bad) end
end

-- Gear and other non-commodity items: only single-item listings are used (price per item is then the
-- buyout, no stack question); multi-item listings mark the depth partial. Bid-only listings are skipped.
function Depth.OnItemResults(_, itemKey)
    local ah = C_AuctionHouse
    local itemID = type(itemKey) == "table" and itemKey.itemID
    if type(itemID) ~= "number" or type(ah) ~= "table" or type(ah.GetNumItemSearchResults) ~= "function" then
        return
    end
    if ns.Owned and ns.Owned.Has(itemID) then ns.Owned.OnNotCommodity(itemID) end
    if not hasDeal(itemID) then return end
    -- Gear variants (item level, suffix) are different items: only the deal's own variant counts.
    for _, kind in ipairs({ "vendor", "relist" }) do
        local d = ns.Flips.found[kind .. ":" .. itemID]
        local k = d and d.itemKey
        if type(k) == "table" and ((k.itemLevel or 0) ~= (itemKey.itemLevel or 0)
            or (k.itemSuffix or 0) ~= (itemKey.itemSuffix or 0)) then
            ns.Log("depth: item %d listings are for another variant than the deal: ignored", itemID)
            return
        end
    end
    local okN, n = pcall(ah.GetNumItemSearchResults, itemKey)
    n = okN and tonumber(n) or 0
    local listings, own, ownUnknown, multi, bad = {}, 0, false, 0, 0
    for i = 1, math.min(n, Depth.MAX_LISTINGS) do
        local ok, info = pcall(ah.GetItemSearchResultInfo, itemKey, i)
        local q = ok and type(info) == "table" and tonumber(info.quantity)
        if not q then
            bad = bad + 1
        else
            local mine = info.containsOwnerItem
            if mine == nil then ownUnknown = true end
            if mine == true then
                own = own + q
            elseif q == 1 and (tonumber(info.buyoutAmount) or 0) > 0 then
                listings[#listings + 1] = { unitPrice = info.buyoutAmount, quantity = 1 }
            elseif q > 1 then
                multi = multi + 1
            end -- q == 1 without a buyout: bid-only, not buyable now
        end
    end
    local full = okN and n <= Depth.MAX_LISTINGS and multi == 0 and type(ah.HasFullItemSearchResults) == "function"
    if full then
        local okF, f = pcall(ah.HasFullItemSearchResults, itemKey)
        full = okF and f and true or false
    end
    remember(itemID, listings, full, own, ownUnknown, bad, "item", itemKey)
    apply(itemID, listings, full, own, ownUnknown, multi > 0 and (multi .. " stacked listings skipped") or "item", bad)
end

-- After any purchase the listings changed: drop all depth until they are read again.
function Depth.Invalidate(reason)
    if ns.Crafts and ns.Crafts.ClearShopping then ns.Crafts.ClearShopping(reason) end
    lastApply = {} -- the listings changed: the next read is processed even if it looks the same
    Depth.snap = {}
    local n = 0
    for _, d in pairs(ns.Flips.found) do
        if d.depth then
            d.depth = nil
            n = n + 1
        end
    end
    ns.Log("depth: %s, cleared live listings (%d deals)", reason, n)
    ns.Changed("buy") -- craft plans depend on the listings too, even with no deal depth
end

function Depth.OnPurchase()
    if ns.Owned then ns.Owned.ClearMarket("purchase made") end
    Depth.Invalidate("purchase made")
end

Depth.checked = {}
Depth.CHECK_SECONDS = 1800
-- Whether a vendor lead is still worth a click for the next step (not for funding: plans use fresh depth only).
-- Not when a check of this same deal (same price, target and minimum-profit setting) found nothing the plan could
-- fund (nothing profitable, below the whole-deal minimum, incomplete, unreadable or own auctions unknown), or what
-- it found costs more per unit than the gold you can spend; nor when even its asking price is more than that.
function Depth.Actionable(d, spendable)
    if not d or d.kind ~= "vendor" then return false end
    if type(spendable) == "number" and type(d.buy) == "number" and d.buy > spendable then return false end
    local c = Depth.checked[d.key]
    local now = time and time() or 0
    if c and c.buy == d.buy and c.sellAt == d.sellAt and c.minProfit == ns.Flips.MinProfit()
        and c.minKind == ns.Flips.MinFor(d.kind, d.itemID)
        and now - c.at >= 0 and now - c.at <= Depth.CHECK_SECONDS then
        if not c.fundable then return false end
        if type(spendable) == "number" and c.minUnit and c.minUnit > spendable then return false end
        return not Depth.Fresh(d) -- a profitable check whose listings were cleared: worth checking again
    end
    return not (d.depth and Depth.Fresh(d))
end

function Depth.Fresh(d)
    local age = d.depth and time and time() - d.depth.at
    return age and age >= 0 and age <= Depth.FRESH_SECONDS
end

-- One allocation for Buy, Vendor and Professions. Every direct deal uses the latest shared snapshot;
-- incomplete commodity reads are advice only. Crafts require complete commodity books. Never create private
-- competing copies of one item's supply. Merchant quotes remain leads, never funded.
-- Until actual deposits and sale economics are verified (checks 22/26), market trades are advice only.
-- This developer gate is not a user setting. Do not enable without a verified cost and reserve model.
Depth.RELIST_FUNDING = false

function Depth.Plan(rows, gold)
    local plans, books = {}, {}
    for _, r in ipairs(rows) do
        local d = ns.Flips.found[r.key]
        local s = d and directSnapshot(d)
        local sold = d and d.kind == "relist" and ns.Prices.SoldPerDay(d.itemID)
        if d and s and (d.kind == "vendor"
            or (d.kind == "relist" and Depth.RELIST_FUNDING and sold and sold >= ns.Deals.MIN_SOLD)) then
            -- Recompute from the raw listings with the current minimum profit and resale basis.
            local net = Depth.NetSell(d)
            local minProfit = ns.Flips.MinFor(d.kind, d.itemID)
            local depth = ns.Deals.Depth(s.listings, net, minProfit, Depth.MaxCap(d))
            -- Worth a click: tiny margins (1c vendor flips) enter the plan only if the whole deal reaches the
            -- silver minimum, so the plan never fills with thousands of units for a few silver.
            if depth.qty > 0 and depth.profit >= ns.Flips.MinProfit() then
                -- Exposure already taken: tradeable copies in bags plus your own auctions, at resale value.
                local held, units = 0, 0
                if r.kind == "relist" then
                    units = s.own or 0
                    for _, e in ipairs(ns.Bags and ns.Bags.Get() or {}) do
                        if e.itemID == d.itemID and not e.bound then units = units + e.count end
                    end
                    held = units * math.max(d.buy, net)
                end
                local maxUnit = ns.Deals.MaxBuy(net, minProfit)
                if Depth.MaxCap(d) then maxUnit = math.min(maxUnit, Depth.MaxCap(d)) end
                local maxQty = r.kind == "relist" and (ns.Deals.RelistCap(sold, d.perDayLow) or 0) or nil
                books[d.itemID] = s.listings
                plans[#plans + 1] = { key = r.key, kind = r.kind, netSell = net, held = held, maxQty = maxQty,
                    heldUnits = units, itemID = d.itemID, maxUnit = maxUnit }
            end
        end
    end
    if ns.Crafts then
        for _, p in ipairs(ns.Crafts.Plans()) do
            local complete = true
            for _, g in ipairs(p.reagents) do
                local book = Depth.Book(g.itemID)
                if not book then complete = false else books[g.itemID] = book end
            end
            if complete then plans[#plans + 1] = p end
        end
    end
    -- Reagents already in this character's bags (crafts are planned for this character only), minus the keep list.
    local held = {}
    local counts = ns.Bags and ns.Bags.Counts and ns.Bags.Counts()
    if ns.db and ns.db.keepUnreadable then -- a damaged keep list protects everything until it is reset
        counts = nil
        ns.Log("plan: keep list unreadable, bag reagents not used until /fireforever keep reset")
    end
    for id, n in pairs(type(counts) == "table" and counts or {}) do
        if books[id] and not (ns.db and type(ns.db.keep) == "table" and ns.db.keep[id]) then
            held[id] = n
            ns.Log("plan: %d of item %d in bags count before buying (valued at replacement cost: the next "
                .. "listings after every planned unit, then set aside)", n, id)
        end
    end
    if ns.db and ns.db.reserveUnreadable then -- damaged reserve: spend nothing until the player sets it
        ns.Log("plan: gold reserve setting damaged, nothing funded until it is set again")
        gold = 0
    end
    local reserve = (ns.Setting("reserveGold") or 0) * 10000
    return ns.Deals.Allocate(plans, gold or 0, reserve, ns.Setting("relistCapPct"), books, held)
end

ns.RegisterEvent("COMMODITY_SEARCH_RESULTS_UPDATED", Depth.OnCommodityResults)
ns.RegisterEvent("ITEM_SEARCH_RESULTS_UPDATED", Depth.OnItemResults)
ns.RegisterEvent("AUCTION_HOUSE_CLOSED", function() Depth.Invalidate("auction house closed") end)
ns.RegisterEvent("COMMODITY_PURCHASE_SUCCEEDED", Depth.OnPurchase)
ns.RegisterEvent("AUCTION_HOUSE_PURCHASE_COMPLETED", Depth.OnPurchase)
