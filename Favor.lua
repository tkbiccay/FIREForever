-- FIREForever - Favor: turn Merchant's Favor into the most gold.
-- Copyright (C) 2026 tkbiccay
-- This program is free software: you can redistribute it and/or modify it under the
-- terms of the GNU General Public License v3 or later. See LICENSE for details.
--
-- Ranks what your faction's Merchant's Favor vendors sell (FavorData.lua, ForeverDB.net) by gold per Favor:
-- sure = the item's vendor price, estimate = its AH price after the cut when tradable and liquid. Advice only:
-- never buys. Offers and Favor costs are players' recordings, not the client: say so. Lua 5.1, plain ASCII.
local _, ns = ...
local Favor = {}
ns.Favor = Favor


-- Parsed offers: { { npc, side, itemID, favor } }.
local parsed
function Favor.Offers()
    if parsed then return parsed end
    parsed = {}
    local d = ns.favorData
    if type(d) ~= "table" or type(d.offers) ~= "string" then return parsed end
    for npc, side, item, cost in d.offers:gmatch("(%d+),([AH]),(%d+),(%d+);") do
        parsed[#parsed + 1] = { npc = tonumber(npc), side = side, itemID = tonumber(item), favor = tonumber(cost) }
    end
    return parsed
end

-- Pure. offers as Favor.Offers(); value(itemID) -> { sure = copper or nil, est = copper or nil } or nil (unknown);
-- balance: Favor you hold (nil: unknown, every offer counts). Returns { sure = best offers by vendor gold per Favor,
-- est = best by AH estimate per Favor (only where it beats the item's sure value) }, each sorted best first, with
-- rows { npc, itemID, favor, gold, perFavor, units (how many the balance buys, nil if unknown), total (units x
-- gold) }. With a known balance, rows rank by the total gold the balance buys of that one offer (6 Favor for
-- 12g beats 5 Favor for 9g per Favor, but with 10 Favor the 5-Favor offer yields 18g); otherwise by gold per
-- Favor. opts.sureOnly skips the AH estimates (the next step needs only vendor values).
function Favor.Rank(offers, side, balance, value, opts)
    local sure, est = {}, {}
    local sureOnly = opts and opts.sureOnly
    for _, o in ipairs(offers or {}) do
        if o.side == side and o.favor > 0 and (balance == nil or balance >= o.favor) then
            local v = value(o.itemID, sureOnly)
            local units = balance and math.floor(balance / o.favor) or nil
            if v and (v.sure or 0) > 0 then
                sure[#sure + 1] = { npc = o.npc, itemID = o.itemID, favor = o.favor, gold = v.sure,
                    perFavor = v.sure / o.favor, units = units, total = units and units * v.sure }
            end
            if not sureOnly and v and (v.est or 0) > (v.sure or 0) then
                est[#est + 1] = { npc = o.npc, itemID = o.itemID, favor = o.favor, gold = v.est,
                    perFavor = v.est / o.favor, units = units, total = units and units * v.est }
            end
        end
    end
    local by = function(a, b)
        if a.total and b.total and a.total ~= b.total then return a.total > b.total end
        if a.perFavor ~= b.perFavor then return a.perFavor > b.perFavor end
        return a.itemID < b.itemID
    end
    table.sort(sure, by)
    table.sort(est, by)
    return { sure = sure, est = est }
end

-- Parsed crates: { [crate itemID] = { level, fill = { { itemID, count } } } }.
local crateList
function Favor.Crates()
    if crateList then return crateList end
    crateList = {}
    local d = ns.favorData
    if type(d) ~= "table" or type(d.crates) ~= "string" then return crateList end
    for crate, level, fill in d.crates:gmatch("(%d+),(%d+),([%d:|]+);") do
        local c = { level = tonumber(level), fill = {} }
        for item, n in fill:gmatch("(%d+):(%d+)") do c.fill[#c.fill + 1] = { tonumber(item), tonumber(n) } end
        crateList[tonumber(crate)] = c
    end
    return crateList
end

-- Pure. What filling a crate costs at price(itemID) (copper per unit or nil), less what you hold
-- (have[itemID] units, optional). Returns cost, or nil and the first item with no price.
function Favor.FillCost(crate, price, have)
    local cost = 0
    for _, f in ipairs(crate.fill) do
        local need = math.max(0, f[2] - (have and have[f[1]] or 0))
        if need > 0 then
            local p = price(f[1])
            if not p then return nil, f[1] end
            cost = cost + need * p
        end
    end
    return cost
end

-- Favor you hold, from the client (currency id in FavorData.lua), or nil.
function Favor.Balance()
    local ci, d = rawget(_G, "C_CurrencyInfo"), ns.favorData
    if type(ci) ~= "table" or type(ci.GetCurrencyInfo) ~= "function" or type(d) ~= "table" then return nil end
    local ok, info = pcall(ci.GetCurrencyInfo, d.currency)
    local q = ok and type(info) == "table" and info.quantity or nil
    if ns.Hidden(q) then return nil end
    return type(q) == "number" and q >= 0 and q == math.floor(q) and q or nil
end

local function side()
    local f = type(UnitFactionGroup) == "function" and select(2, pcall(UnitFactionGroup, "player")) or nil
    return f == "Horde" and "H" or f == "Alliance" and "A" or nil
end

-- What one offer's item is worth, from the client and Auctionator; nil while the item is not cached. Item data
-- is asked for at most LOAD_PER_CALL uncached items per ranking (the rest load on later calls).
Favor.LOAD_PER_CALL = 20
local loads = 0
local function value(itemID, sureOnly)
    local info = ns.Prices.Class(itemID)
    if not info.cached then
        local load = C_Item and C_Item.RequestLoadItemDataByID
        if load and loads < Favor.LOAD_PER_CALL then
            loads = loads + 1
            pcall(load, itemID)
        end
        return nil
    end
    local v = { sure = ns.Prices.Vendor(itemID) }
    if sureOnly then return v end
    -- AH only for items known never to bind or to bind on equip, with one price (not gear variants).
    local tradable = (info.bindType == 0 or info.bindType == 2) and ns.Prices.HasVariants(itemID) == false
    local ah = tradable and ns.Prices.Auction(itemID) or nil
    local age = ah and ns.Prices.AuctionAge(itemID)
    if ah and age and age <= (ns.Setting("staleDays") or 2)
        and ns.Deals.Liquid(ns.AtrDB.Liquidity(itemID, ns.Flips.Today() - 1)) then
        v.est = ns.Deals.Net(ah)
    end
    return v
end

local function vendorName(npc)
    local v = ns.favorData and ns.favorData.vendors
    return v and v[npc] or ("vendor " .. tostring(npc))
end

-- The best offer a vendor pays for, by total gold your balance buys, for the next step:
-- { units, gold, favor, name, vendor } or nil. Recomputed at most every BEST_SECONDS for the same balance and
-- side (the Overview redraws often; prices barely move).
Favor.BEST_SECONDS = 60
local bestCache
function Favor.Best()
    local s, balance = side(), Favor.Balance()
    if not s or not balance or balance <= 0 then return nil end
    local now = time and time() or 0
    if bestCache and bestCache.side == s and bestCache.balance == balance and now - bestCache.at < Favor.BEST_SECONDS
    then
        return bestCache.best
    end
    loads = 0
    local o = Favor.Rank(Favor.Offers(), s, balance, value, { sureOnly = true }).sure[1]
    bestCache = { side = s, balance = balance, at = now, best = nil }
    if not o then return nil end
    bestCache.best = { units = o.units, gold = o.gold, favor = o.favor, vendor = vendorName(o.npc),
        name = ns.Prices.Item(o.itemID) or ("item " .. o.itemID) }
    return bestCache.best
end

ns.AddCommand("favor", "- what to buy with Merchant's Favor for the most gold", function()
    local s, balance = side(), Favor.Balance()
    if not s then return ns.Print("Favor: your faction is not known yet.") end
    loads = 0
    local r = Favor.Rank(Favor.Offers(), s, balance, value)
    local M = ns.Money.Format
    ns.Print(("Merchant's Favor: you hold %s. Offers are players' recordings (ForeverDB.net)."):format(
        balance and tostring(balance) or "an unknown amount"))
    if balance == 0 then
        return ns.Print("No Favor to spend yet: you earn it from Merchant's Favor sources. Nothing to buy.")
    end
    if #r.sure == 0 and #r.est == 0 then
        return ns.Print("No priced offer yet (items load as you ask; try again in a moment).")
    end
    for i = 1, math.min(3, #r.sure) do
        local o = r.sure[i]
        ns.Print(("  %s at %s: %d Favor, a vendor pays %s (%s per 10 Favor)%s"):format(
            ns.Prices.Item(o.itemID) or ("item " .. o.itemID), vendorName(o.npc), o.favor, M(o.gold),
            M(math.floor(o.perFavor * 10)), o.units and (", you can buy " .. o.units) or ""))
    end
    local e = r.est[1]
    -- The AH alternative is named only if it beats the best vendor offer by the same measure the list uses: the
    -- total gold the balance buys when the balance is known, gold per Favor otherwise.
    local s1 = r.sure[1]
    local better = e and (not s1 or (e.total and s1.total and e.total > s1.total)
        or (not (e.total and s1.total) and e.perFavor > s1.perFavor))
    if better then
        ns.Print(("  Or %s at %s: %d Favor, may fetch %s on the AH after the cut (est.)"):format(
            ns.Prices.Item(e.itemID) or ("item " .. e.itemID), vendorName(e.npc), e.favor, M(e.gold)))
    end
    -- A Waylaid Crate in your bags: what filling it costs at the AH now (Favor per crate is not in the data).
    local bags = ns.Bags.Counts() or {}
    local price = function(id)
        local p, age = ns.Prices.Auction(id), ns.Prices.AuctionAge(id)
        return p and age and age <= (ns.Setting("staleDays") or 2) and p or nil
    end
    for crate, c in pairs(Favor.Crates()) do
        if (bags[crate] or 0) > 0 then
            local cost, missing = Favor.FillCost(c, price, bags)
            local name = ns.Prices.Item(crate) or ("crate " .. crate)
            if cost then
                ns.Print(("  %s in your bags: filling it costs about %s at the AH (after what you hold). How much "
                    .. "Favor it gives is not known."):format(name, M(cost)))
            else
                ns.Print(("  %s in your bags: no recent AH price for %s, so no fill cost."):format(name,
                    ns.Prices.Item(missing) or ("item " .. missing)))
            end
        end
    end
    ns.Log("favor: balance=%s side=%s sure=%d est=%d best=%s", tostring(balance), s, #r.sure, #r.est,
        tostring(r.sure[1] and r.sure[1].itemID))
end)
