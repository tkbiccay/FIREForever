-- FIREForever - Depth: live quantities for a deal when its AH listings are shown.
-- Copyright (C) 2026 tkbiccay
-- This program is free software: you can redistribute it and/or modify it under the
-- terms of the GNU General Public License v3 or later. See LICENSE for details.
--
-- Adapter. When the client loads an item's commodity listings (after a Buy click searches it, or
-- the player clicks it in the AH), read them: how many units sit at or under the most worth paying,
-- the exact cost and profit. Never sends a query itself. Commodities only for now (check 10 covers
-- commodity unit prices; gear listings are not verified). Lua 5.1, plain ASCII.

local _, ns = ...
ns = ns or {}

local Depth = {}
ns.Depth = Depth

Depth.MAX_LISTINGS = 200 -- read at most this many listings per item
Depth.FRESH_SECONDS = 300 -- depth older than this is shown as stale and left out of the plan

-- Net resale per unit for a deal: vendor price, or relist median after the cut.
function Depth.NetSell(d)
    if d.kind == "vendor" then return d.sellAt end
    if d.kind == "relist" then return math.floor(d.sellAt * (1 - ns.Deals.AH_CUT)) end
    return nil
end

function Depth.OnCommodityResults(_, itemID)
    local ah = C_AuctionHouse
    if type(itemID) ~= "number" or type(ah) ~= "table" or type(ah.GetNumCommoditySearchResults) ~= "function" then
        return
    end
    if not (ns.Flips.found["vendor:" .. itemID] or ns.Flips.found["relist:" .. itemID]) then
        ns.Log("depth: item %d listings loaded, no deal for it: ignored", itemID)
        return
    end
    local okN, n = pcall(ah.GetNumCommoditySearchResults, itemID)
    if not okN or (n or 0) == 0 then return end
    local listings, own, ownUnknown = {}, 0, false
    for i = 1, math.min(n, Depth.MAX_LISTINGS) do
        local ok, info = pcall(ah.GetCommoditySearchResultInfo, itemID, i)
        if ok and type(info) == "table" then
            local q = tonumber(info.quantity) or 0
            local mine = tonumber(info.numOwnerItems) -- your own units are not for sale to you
            if mine then own = own + mine else ownUnknown = true end
            listings[#listings + 1] = { unitPrice = info.unitPrice, quantity = q - (mine or 0) }
        end
    end
    local full = n <= Depth.MAX_LISTINGS
    if full and type(ah.HasFullCommoditySearchResults) == "function" then
        local okF, f = pcall(ah.HasFullCommoditySearchResults, itemID)
        full = okF and f and true or false
    end
    local minProfit, changed = ns.Flips.MinProfit(), false
    for _, kind in ipairs({ "vendor", "relist" }) do
        local d = ns.Flips.found[kind .. ":" .. itemID]
        if d then
            local net = Depth.NetSell(d)
            local depth = ns.Deals.Depth(listings, net, minProfit)
            depth.listings, depth.partial, depth.at = listings, not full, time and time() or 0
            depth.own, depth.ownUnknown, depth.net = own, ownUnknown, net
            d.depth, changed = depth, true
            ns.Log("depth: %s %d: %d units at or under %s, cost %s, profit %s%s%s", kind, itemID, depth.qty,
                ns.Money.Format(ns.Deals.MaxBuy(net, minProfit) or 0), ns.Money.Format(depth.cost),
                ns.Money.Format(depth.profit), depth.partial and " (partial list)" or "",
                ownUnknown and " (own auctions unknown)" or "")
        end
    end
    if changed then ns.Changed("buy") end
end

-- After any purchase the listings changed: drop all depth until they are read again.
function Depth.OnPurchase()
    local n = 0
    for _, d in pairs(ns.Flips.found) do
        if d.depth then
            d.depth = nil
            n = n + 1
        end
    end
    if n > 0 then
        ns.Log("depth: purchase made, cleared live depth on %d deals", n)
        ns.Changed("buy")
    end
end

function Depth.Fresh(d)
    return d.depth and time and (time() - d.depth.at) <= Depth.FRESH_SECONDS
end

-- Allocation for the Buy view: only deals with fresh depth take part.
function Depth.Plan(rows, gold)
    local plans = {}
    for _, r in ipairs(rows) do
        local d = ns.Flips.found[r.key]
        if d and Depth.Fresh(d) then
            -- Recompute from the raw listings with the current minimum profit.
            local depth = ns.Deals.Depth(d.depth.listings, d.depth.net, ns.Flips.MinProfit())
            if depth.qty > 0 then
                plans[#plans + 1] = { key = r.key, kind = r.kind, lots = depth.lots, netSell = d.depth.net }
            end
        end
    end
    local reserve = (ns.Setting("reserveGold") or 0) * 10000
    return ns.Deals.Allocate(plans, gold or 0, reserve, ns.Setting("relistCapPct"))
end

ns.RegisterEvent("COMMODITY_SEARCH_RESULTS_UPDATED", Depth.OnCommodityResults)
ns.RegisterEvent("COMMODITY_PURCHASE_SUCCEEDED", Depth.OnPurchase)
ns.RegisterEvent("AUCTION_HOUSE_PURCHASE_COMPLETED", Depth.OnPurchase)
