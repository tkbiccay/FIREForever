-- FIREForever - Merchant: items a merchant sells for less than they fetch on the AH.
-- Copyright (C) 2026 tkbiccay
-- This program is free software: you can redistribute it and/or modify it under the
-- terms of the GNU General Public License v3 or later. See LICENSE for details.
--
-- Adapter. Reads the open merchant's list (gold prices only) when the player opens it, values
-- each item from History (30-day median, if enough days) or Auctionator, and adds deals to
-- Flips as kind "merchant". Never buys. Idea credited to KorwinEconomy (MIT); no code copied.
-- Lua 5.1, plain ASCII.

local _, ns = ...
ns = ns or {}

local Merchant = {}
ns.Merchant = Merchant

local function fn(name) return type(rawget(_G, name)) == "function" end

-- AH value per item: History median when trusted, else Auctionator. Returns copper and source.
function Merchant.AHValue(itemID, today)
    local stats = ns.db and ns.db.history and ns.History.Stats(ns.db, itemID, today)
    if stats and stats.days >= ns.Flips.MIN_DAYS then
        return stats.median, stats.days .. "d median"
    end
    local ah = ns.Prices.Auction(itemID)
    if ah then return ah, "Auctionator" end
    return nil
end

function Merchant.Scan()
    if not (fn("GetMerchantNumItems") and fn("GetMerchantItemInfo") and fn("GetMerchantItemID")) then
        ns.Log("merchant: merchant API missing, no merchant deals")
        return
    end
    local okName, who = pcall(UnitName, "npc")
    who = okName and who or "merchant"
    for _, key in ipairs({ unpack(ns.Flips.order) }) do
        local d = ns.Flips.found[key]
        if d and d.kind == "merchant" and d.where == who then ns.Flips.Remove(key) end
    end
    local today, minProfit = ns.Flips.Today(), ns.Flips.MinProfit()
    local okN, n = pcall(GetMerchantNumItems)
    local found, skipped = {}, 0
    for i = 1, (okN and tonumber(n) or 0) do
        local ok, _, _, price, quantity, available, purchasable, _, extended = pcall(GetMerchantItemInfo, i)
        local okID, itemID = pcall(GetMerchantItemID, i)
        if ok and okID and type(itemID) == "number" and type(price) == "number" and price > 0
            and not extended and purchasable ~= false and available ~= 0 then
            local unit = math.ceil(price / math.max(tonumber(quantity) or 1, 1))
            local value, source = Merchant.AHValue(itemID, today)
            local profit = value and ns.Deals.Relist(unit, value, minProfit)
            if profit then
                local deal = { kind = "merchant", itemID = itemID, buy = unit, sellAt = value, profit = profit,
                    where = who, source = source, listed = (available or -1) >= 0 and available or nil }
                ns.Flips.Add(deal)
                found[#found + 1] = deal
            end
        else
            skipped = skipped + 1
        end
    end
    ns.Log("merchant: %s, %d items, %d deals, %d skipped (no gold price or unavailable)", tostring(who),
        okN and tonumber(n) or 0, #found, skipped)
    for _, d in ipairs(found) do ns.Flips.Alert(d) end
    if #found > 0 then ns.Changed("buy") end
end

ns.RegisterEvent("MERCHANT_SHOW", Merchant.Scan)
