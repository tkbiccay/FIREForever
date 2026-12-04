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

local BOP = 1 -- bindType: binds when picked up (cannot be sold on the AH)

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
-- rows { npc, itemID, favor, gold, perFavor, units (how many the balance buys, nil if unknown) }.
function Favor.Rank(offers, side, balance, value)
    local sure, est = {}, {}
    for _, o in ipairs(offers or {}) do
        if o.side == side and o.favor > 0 and (balance == nil or balance >= o.favor) then
            local v = value(o.itemID)
            local units = balance and math.floor(balance / o.favor) or nil
            if v and (v.sure or 0) > 0 then
                sure[#sure + 1] = { npc = o.npc, itemID = o.itemID, favor = o.favor, gold = v.sure,
                    perFavor = v.sure / o.favor, units = units }
            end
            if v and (v.est or 0) > (v.sure or 0) then
                est[#est + 1] = { npc = o.npc, itemID = o.itemID, favor = o.favor, gold = v.est,
                    perFavor = v.est / o.favor, units = units }
            end
        end
    end
    local by = function(a, b)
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
    local secret = rawget(_G, "issecretvalue")
    if type(secret) == "function" and select(2, pcall(secret, q)) == true then return nil end
    return type(q) == "number" and q >= 0 and q or nil
end

local function side()
    local f = type(UnitFactionGroup) == "function" and select(2, pcall(UnitFactionGroup, "player")) or nil
    return f == "Horde" and "H" or f == "Alliance" and "A" or nil
end

-- What one offer's item is worth, from the client and Auctionator; nil while the item is not cached.
local function value(itemID)
    local info = ns.Prices.Class(itemID)
    if not info.cached then
        local load = C_Item and C_Item.RequestLoadItemDataByID
        if load then pcall(load, itemID) end
        return nil
    end
    local v = { sure = ns.Prices.Vendor(itemID) }
    local ah = info.bindType ~= BOP and ns.Prices.Auction(itemID) or nil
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

-- The best sure offer you can afford now, for the next step: { units, gold, favor, name, vendor } or nil.
function Favor.Best()
    local s, balance = side(), Favor.Balance()
    if not s or not balance or balance <= 0 then return nil end
    local o = Favor.Rank(Favor.Offers(), s, balance, value).sure[1]
    if not o then return nil end
    return { units = o.units, gold = o.gold, favor = o.favor, vendor = vendorName(o.npc),
        name = ns.Prices.Item(o.itemID) or ("item " .. o.itemID) }
end

ns.AddCommand("favor", "- what to buy with Merchant's Favor for the most gold", function()
    local s, balance = side(), Favor.Balance()
    if not s then return ns.Print("Favor: your faction is not known yet.") end
    local r = Favor.Rank(Favor.Offers(), s, balance, value)
    local M = ns.Money.Format
    ns.Print(("Merchant's Favor: you hold %s. Offers are players' recordings (ForeverDB.net)."):format(
        balance and tostring(balance) or "an unknown amount"))
    if #r.sure == 0 and #r.est == 0 then
        return ns.Print("No priced offer yet (items load as you ask; try again in a moment).")
    end
    for i = 1, math.min(3, #r.sure) do
        local o = r.sure[i]
        ns.Print(("  %s at %s: %d Favor, a vendor pays %s (sure, %s per 10 Favor)%s"):format(
            ns.Prices.Item(o.itemID) or ("item " .. o.itemID), vendorName(o.npc), o.favor, M(o.gold),
            M(math.floor(o.perFavor * 10)), o.units and (", you can buy " .. o.units) or ""))
    end
    local e = r.est[1]
    if e and (not r.sure[1] or e.perFavor > r.sure[1].perFavor) then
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
