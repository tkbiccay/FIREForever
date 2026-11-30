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
    if d.kind == "relist" then return math.floor(d.sellAt * (1 - ns.Deals.AH_CUT)) end
    return nil
end

-- Most worth paying per unit: net resale minus minimum profit; a relist also keeps its discount rule.
function Depth.MaxCap(d)
    if d.kind == "relist" then return math.floor(d.sellAt * (100 - ns.Deals.DISCOUNT) / 100) end
    return nil
end

-- Store depth for both deal kinds of an item from listings read just now. Empty listings (none left,
-- or an error) still replace older depth, so a quote that vanished cannot stay in the plan.
local function apply(itemID, listings, full, own, ownUnknown, source)
    local minProfit, changed = ns.Flips.MinProfit(), false
    for _, kind in ipairs({ "vendor", "relist" }) do
        local d = ns.Flips.found[kind .. ":" .. itemID]
        if d then
            local net = Depth.NetSell(d)
            local depth = ns.Deals.Depth(listings, net, minProfit, Depth.MaxCap(d))
            depth.listings, depth.partial, depth.at = listings, not full, time and time() or 0
            depth.own, depth.ownUnknown, depth.net, depth.source = own, ownUnknown, net, source
            d.depth, changed = depth, true
            local maxUnit = math.min(ns.Deals.MaxBuy(net, minProfit) or 0, Depth.MaxCap(d) or math.huge)
            ns.Log("depth: %s %d (%s): %d units at or under %s, cost %s, profit %s%s%s", kind, itemID, source,
                depth.qty, ns.Money.Format(maxUnit),
                ns.Money.Format(depth.cost), ns.Money.Format(depth.profit), depth.partial and " (partial list)" or "",
                ownUnknown and " (own auctions unknown: not planned)" or "")
        end
    end
    if changed then ns.Changed("buy") end
end

local function hasDeal(itemID)
    if ns.Flips.found["vendor:" .. itemID] or ns.Flips.found["relist:" .. itemID] then return true end
    ns.Log("depth: item %d listings loaded, no deal for it: ignored", itemID)
    return false
end

function Depth.OnCommodityResults(_, itemID)
    local ah = C_AuctionHouse
    if type(itemID) ~= "number" or type(ah) ~= "table" or type(ah.GetNumCommoditySearchResults) ~= "function" then
        return
    end
    if not hasDeal(itemID) then return end
    local okN, n = pcall(ah.GetNumCommoditySearchResults, itemID)
    n = okN and tonumber(n) or 0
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
    local full = okN and n <= Depth.MAX_LISTINGS and type(ah.HasFullCommoditySearchResults) == "function"
    if full then
        local okF, f = pcall(ah.HasFullCommoditySearchResults, itemID)
        full = okF and f and true or false
    end
    apply(itemID, listings, full, own, ownUnknown, "commodity")
end

-- Gear and other non-commodity items: only single-item listings are used (price per item is then the
-- buyout, no stack question); multi-item listings mark the depth partial. Bid-only listings are skipped.
function Depth.OnItemResults(_, itemKey)
    local ah = C_AuctionHouse
    local itemID = type(itemKey) == "table" and itemKey.itemID
    if type(itemID) ~= "number" or type(ah) ~= "table" or type(ah.GetNumItemSearchResults) ~= "function" then
        return
    end
    if not hasDeal(itemID) then return end
    local okN, n = pcall(ah.GetNumItemSearchResults, itemKey)
    n = okN and tonumber(n) or 0
    local listings, own, ownUnknown, multi = {}, 0, false, 0
    for i = 1, math.min(n, Depth.MAX_LISTINGS) do
        local ok, info = pcall(ah.GetItemSearchResultInfo, itemKey, i)
        if ok and type(info) == "table" then
            local mine = info.containsOwnerItem
            if mine == nil then ownUnknown = true end
            if mine == true then
                own = own + (tonumber(info.quantity) or 1)
            elseif tonumber(info.quantity) == 1 and (tonumber(info.buyoutAmount) or 0) > 0 then
                listings[#listings + 1] = { unitPrice = info.buyoutAmount, quantity = 1 }
            elseif tonumber(info.quantity) and info.quantity > 1 then
                multi = multi + 1
            end
        end
    end
    local full = okN and n <= Depth.MAX_LISTINGS and multi == 0 and type(ah.HasFullItemSearchResults) == "function"
    if full then
        local okF, f = pcall(ah.HasFullItemSearchResults, itemKey)
        full = okF and f and true or false
    end
    apply(itemID, listings, full, own, ownUnknown, multi > 0 and (multi .. " stacked listings skipped") or "item")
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
        -- Unknown own auctions: the count may include your own listings, so it is shown, not planned.
        if d and Depth.Fresh(d) and not d.depth.ownUnknown then
            -- Recompute from the raw listings with the current minimum profit and resale basis.
            local net = Depth.NetSell(d)
            local depth = ns.Deals.Depth(d.depth.listings, net, ns.Flips.MinProfit(), Depth.MaxCap(d))
            if depth.qty > 0 then
                local held = 0
                if r.kind == "relist" then
                    for _, e in ipairs(ns.Bags and ns.Bags.items or {}) do
                        if e.itemID == d.itemID then held = held + e.count * d.buy end
                    end
                end
                plans[#plans + 1] = { key = r.key, kind = r.kind, lots = depth.lots, netSell = net, held = held }
            end
        end
    end
    local reserve = (ns.Setting("reserveGold") or 0) * 10000
    return ns.Deals.Allocate(plans, gold or 0, reserve, ns.Setting("relistCapPct"))
end

ns.RegisterEvent("COMMODITY_SEARCH_RESULTS_UPDATED", Depth.OnCommodityResults)
ns.RegisterEvent("ITEM_SEARCH_RESULTS_UPDATED", Depth.OnItemResults)
ns.RegisterEvent("COMMODITY_PURCHASE_SUCCEEDED", Depth.OnPurchase)
ns.RegisterEvent("AUCTION_HOUSE_PURCHASE_COMPLETED", Depth.OnPurchase)
