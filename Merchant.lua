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
            local liquid = value and ns.Deals.Liquid(ns.AtrDB.Liquidity(itemID, ns.Flips.Today() - 1))
            local profit = value and liquid and ns.Deals.Relist(unit, value, minProfit)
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

-- Vendor sales of stock you bought on the AH (vendor flips) go into the ledger, so realised profit and
-- held stock stay right. While a merchant is open, each bag or money change is compared with the last
-- snapshot: one item gone and money up by exactly its vendor value = a sale (Ledger.MatchVendorSale).
-- Only items with an unsold recorded purchase are recorded; a buyback this visit undoes only a sale with the
-- same item, quantity and amount (never another one). Anything that
-- does not match exactly is logged and not recorded.
local visit -- { counts, money, sales = { { itemID, qty, gross, id } } } while a merchant is open

local function counts()
    ns.Bags.dirty = true
    local c = {}
    for _, e in ipairs(ns.Bags.Get()) do c[e.itemID] = (c[e.itemID] or 0) + e.count end
    return c
end

local function money()
    local f = rawget(_G, "GetMoney")
    local ok, m = false, nil
    if type(f) == "function" then ok, m = pcall(f) end
    return ok and type(m) == "number" and m or nil
end

function Merchant.OnVisitChange()
    if not visit or not (ns.db and ns.db.ledger) then return end
    local c, m = counts(), money()
    if not m then return end
    local delta, changed = m - visit.money, false
    for k, n in pairs(c) do if (visit.counts[k] or 0) ~= n then changed = true end end
    for k, n in pairs(visit.counts) do if (c[k] or 0) ~= n then changed = true end end
    if not changed then
        if delta < 0 then visit.money = m end -- a repair or purchase: sales never lower money
        return
    end
    if delta == 0 then
        -- Bags moved first: wait for the money, unless nothing that left has a vendor price (no sale coming).
        for k, n in pairs(visit.counts) do
            local v = (c[k] or 0) < n and ns.Prices.Vendor(k)
            if v then return end
        end
        visit.counts = c
        return
    end
    local sale, why = ns.Ledger.MatchVendorSale(visit.counts, c, delta, function(id) return ns.Prices.Vendor(id) end)
    visit.counts, visit.money = c, m
    if not sale then return ns.Log("vendor: change not recorded (%s)", why) end
    local name = ns.Prices.Item(sale.itemID)
    if sale.back then
        -- Undo only a sale from this visit with the same item, quantity and amount (the newest such one;
        -- identical sales are interchangeable). A sale that was never recorded is just forgotten.
        for i = #visit.sales, 1, -1 do
            local s = visit.sales[i]
            if s.itemID == sale.itemID and s.qty == sale.qty and s.gross == sale.gross then
                table.remove(visit.sales, i)
                if s.id and ns.Ledger.Remove(ns.db, s.id) then
                    ns.Log("vendor: buyback of %d x %s: its sale removed", sale.qty, tostring(name))
                    ns.Changed("ledger")
                end
                return
            end
        end
        return ns.Log("vendor: buyback of %d x %s matches no sale this visit: ledger unchanged", sale.qty,
            tostring(name or sale.itemID))
    end
    local entry = { itemID = sale.itemID, qty = sale.qty, gross = sale.gross }
    visit.sales[#visit.sales + 1] = entry
    local lots = ns.Ledger.LotsByID(ns.db)[sale.itemID]
    if not name or not lots then
        return ns.Log("vendor: sold %d x %s, no recorded purchase: not in the ledger", sale.qty,
            tostring(name or sale.itemID))
    end
    local t = time()
    local L = ns.db.ledger
    L.vendorSeq = (tonumber(L.vendorSeq) or 0) + 1 -- saved, so ids never repeat across visits
    local id = string.format("vendor|%s|%d|%d.%d|%d", name, sale.qty, t, L.vendorSeq, math.floor(t / 3600))
    local ok = ns.Ledger.Add(ns.db, { id = id, t = t, kind = "sell", item = name, itemID = sale.itemID, qty = sale.qty,
        gross = sale.gross, fee = 0 })
    if ok then
        entry.id = id
        ns.Log("vendor: sold %d x %s for %s: recorded", sale.qty, name, ns.Money.Format(sale.gross))
        ns.Changed("ledger")
    end
end

ns.RegisterEvent("MERCHANT_SHOW", function()
    local m = money()
    visit = m and { counts = counts(), money = m, sales = {} } or nil
end)
ns.RegisterEvent("MERCHANT_CLOSED", function() visit = nil end)
ns.RegisterEvent("BAG_UPDATE_DELAYED", Merchant.OnVisitChange)
ns.RegisterEvent("PLAYER_MONEY", Merchant.OnVisitChange)
