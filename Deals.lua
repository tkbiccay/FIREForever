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
