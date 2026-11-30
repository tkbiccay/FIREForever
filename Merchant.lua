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

-- AH value per item: Auctionator's per-item price, only if seen within the stale setting.
-- (Browse history is not used here until its unit is confirmed per item, verify check 10.)
function Merchant.AHValue(itemID)
    local ah = ns.Prices.Auction(itemID)
    local age = ah and ns.Prices.AuctionAge(itemID)
    if ah and age and age <= (ns.Setting and ns.Setting("staleDays") or 2) then
        return ah, string.format("Auctionator, %d day(s) old", age)
    end
    return nil
end

-- One merchant slot as price, quantity, available, purchasable, extended (C_MerchantFrame first).
local function slotInfo(i)
    local cm = rawget(_G, "C_MerchantFrame")
    if type(cm) == "table" and type(cm.GetItemInfo) == "function" then
        local ok, info = pcall(cm.GetItemInfo, i)
        if ok and type(info) == "table" then
            return info.price, info.stackCount, info.numAvailable, info.isPurchasable, info.hasExtendedCost
        end
    end
    if fn("GetMerchantItemInfo") then
        local ok, _, _, price, quantity, available, purchasable, _, extended = pcall(GetMerchantItemInfo, i)
        if ok then return price, quantity, available, purchasable, extended end
    end
    return nil
end

function Merchant.Scan()
    local cm = rawget(_G, "C_MerchantFrame")
    local hasInfo = fn("GetMerchantItemInfo") or (type(cm) == "table" and type(cm.GetItemInfo) == "function")
    if not (fn("GetMerchantNumItems") and hasInfo and fn("GetMerchantItemID")) then
        ns.Log("merchant: merchant API missing, no merchant deals")
        return
    end
    local okName, who = pcall(UnitName, "npc")
    who = okName and who or "merchant"
    local removed = 0
    for _, key in ipairs({ unpack(ns.Flips.order) }) do
        local d = ns.Flips.found[key]
        if d and d.kind == "merchant" and d.where == who then
            ns.Flips.Remove(key)
            removed = removed + 1
        end
    end
    local minProfit = ns.Flips.MinProfit()
    local okN, n = pcall(GetMerchantNumItems)
    local found, skipped = {}, 0
    for i = 1, (okN and tonumber(n) or 0) do
        local price, quantity, available, purchasable, extended = slotInfo(i)
        local okID, itemID = pcall(GetMerchantItemID, i)
        if okID and type(itemID) == "number" and type(price) == "number" and price > 0
            and not extended and purchasable ~= false and available ~= 0 then
            local unit = math.ceil(price / math.max(tonumber(quantity) or 1, 1))
            local value, source = Merchant.AHValue(itemID)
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
    if #found > 0 or removed > 0 then ns.Changed("buy") end
end

ns.RegisterEvent("MERCHANT_SHOW", Merchant.Scan)
