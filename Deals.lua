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
    local profit = math.floor(sellPrice * (1 - Deals.AH_CUT)) - buyPrice
    if profit < (minProfit or 1) then return nil, "below minimum profit" end
    return profit
end

-- Lowest listing price that still clears minProfit after the cut.
-- Returns copper, or nil and a reason.
function Deals.BreakEvenListing(buyPrice, minProfit)
    if not positive(buyPrice) then return nil, "no buy price" end
    local need = buyPrice + (minProfit or 0)
    local price = math.ceil(need / (1 - Deals.AH_CUT))
    while math.floor(price * (1 - Deals.AH_CUT)) < need do
        price = price + 1
    end
    return price
end

-- How many of a vendor flip to buy: all that are listed, capped by the gold you hold.
-- Returns quantity (0 when you cannot afford one), or nil and a reason.
function Deals.BuyQuantity(buyPrice, listed, money)
    if not positive(buyPrice) then return nil, "no buy price" end
    if type(money) ~= "number" or money < 0 then return nil, "gold unknown" end
    local affordable = math.floor(money / buyPrice)
    if type(listed) == "number" and listed >= 1 then
        return math.min(math.floor(listed), affordable)
    end
    return math.min(1, affordable)
end

-- Where to sell `count` of an item you hold, from the prices we have.
-- ah: lowest auction price per item (or nil); ageDays: how old that price is (or nil);
-- vendor: what a vendor pays per item (or nil); bound: true if it cannot go on the AH.
-- Returns { where = "ah"|"vendor", unit, total, stale } or nil and a reason.
-- AH totals are after the 5% cut but before the deposit (deposit is not known yet).
function Deals.SellAdvice(count, ah, ageDays, vendor, bound, staleDays)
    if type(count) ~= "number" or count < 1 then return nil, "nothing to sell" end
    local hasVendor = positive(vendor)
    local hasAH = positive(ah) and not bound
    if not hasAH and not hasVendor then
        return nil, bound and "bound, no vendor price" or "no price"
    end
    if hasAH then
        local net = math.floor(ah * (1 - Deals.AH_CUT))
        if not hasVendor or net > vendor then
            local stale = type(ageDays) ~= "number" or ageDays > (staleDays or 2)
            return { where = "ah", unit = ah, total = net * count, stale = stale }
        end
    end
    return { where = "vendor", unit = vendor, total = vendor * count, stale = false }
end
