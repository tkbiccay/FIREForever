-- FIREForever - Bags: what you are holding, for sell advice.
-- Copyright (C) 2026 tkbiccay
-- This program is free software: you can redistribute it and/or modify it under the
-- terms of the GNU General Public License v3 or later. See LICENSE for details.
--
-- Adapter. Reads C_Container only, never moves items. Scans only when the window needs it
-- and the bags changed since the last scan. Lua 5.1, plain ASCII.

local _, ns = ...
ns = ns or {}

local Bags = {}
ns.Bags = Bags

Bags.BAGS = 4       -- backpack (0) plus bags 1-4
Bags.dirty = true
Bags.items = {}     -- array of { itemID, count, bound }, one per distinct item
Bags.scannedAt = nil

local function fn(t, name)
    return type(t) == "table" and type(t[name]) == "function"
end

-- Returns the item list, rescanning only if the bags changed. Never errors.
function Bags.Get()
    if not Bags.dirty then
        return Bags.items
    end
    if not (fn(C_Container, "GetContainerNumSlots") and fn(C_Container, "GetContainerItemID")) then
        ns.Log("bags: C_Container missing, no sell list")
        Bags.dirty = false
        return Bags.items
    end
    local byID, list = {}, {}
    local hasInfo = fn(C_Container, "GetContainerItemInfo")
    for bag = 0, Bags.BAGS do
        local okSlots, slots = pcall(C_Container.GetContainerNumSlots, bag)
        for slot = 1, (okSlots and tonumber(slots) or 0) do
            local okID, id = pcall(C_Container.GetContainerItemID, bag, slot)
            if okID and type(id) == "number" then
                local count, bound = 1, false
                if hasInfo then
                    local okInfo, info = pcall(C_Container.GetContainerItemInfo, bag, slot)
                    if okInfo and type(info) == "table" then
                        count = tonumber(info.stackCount) or 1
                        bound = info.isBound == true
                    end
                end
                local key = id .. (bound and ":b" or "")
                local e = byID[key]
                if not e then
                    e = { itemID = id, count = 0, bound = bound, slots = {} }
                    byID[key] = e
                    list[#list + 1] = e
                end
                e.count = e.count + count
                e.slots[#e.slots + 1] = { bag, slot, count }
            end
        end
    end
    Bags.items = list
    Bags.dirty = false
    Bags.scannedAt = time and time() or nil
    ns.Log("bags: scanned, %d distinct items", #list)
    return list
end

-- Rows for the Sell view: where to sell each item and for how much, biggest total first.
-- Also returns { count, reasons = { why = n } } for items left out because they have no price.
-- Cached until the bags, settings or item info change, or for at most a minute (prices move).
Bags.SELL_CACHE_SECONDS = 60

function Bags.SellRows()
    local now = time and time() or 0
    local c = Bags.sellCache
    if c and not Bags.dirty and not Bags.sellDirty and now - c.at < Bags.SELL_CACHE_SECONDS then
        return c.rows, c.unpriced
    end
    local rows, unpriced = {}, { count = 0, reasons = {} }
    local staleDays = ns.Setting and ns.Setting("staleDays") or 2
    local today = ns.Flips.Today()
    for _, e in ipairs(Bags.Get()) do
        local ah = not e.bound and ns.Prices.Auction(e.itemID) or nil
        local age = ah and ns.Prices.AuctionAge(e.itemID) or nil
        local vendor = ns.Prices.Vendor(e.itemID)
        -- Hold advice compares AH search observations with each other only (History); Auctionator
        -- prices are not mixed into that series (their unit may differ, see verify check 10).
        local median, recentLow
        local stats = ns.db and ns.db.prices and ns.History.Stats(ns.db, e.itemID, today, ns.AtrDB.Points(e.itemID))
        if stats and stats.days >= ns.Flips.MIN_DAYS then
            median = stats.median
            if today - stats.lastDay <= staleDays then recentLow = stats.last end
        end
        local advice, why = ns.Deals.SellAdvice(e.count, ah, age, vendor, e.bound, staleDays, median, recentLow)
        if advice then
            advice.itemID, advice.count, advice.slots = e.itemID, e.count, e.slots
            rows[#rows + 1] = advice
        else
            unpriced.count = unpriced.count + 1
            unpriced.reasons[why] = (unpriced.reasons[why] or 0) + 1
        end
    end
    table.sort(rows, function(a, b)
        if a.total ~= b.total then return a.total > b.total end
        return a.itemID < b.itemID
    end)
    Bags.sellCache, Bags.sellDirty = { rows = rows, unpriced = unpriced, at = now }, false
    return rows, unpriced
end

ns.RegisterEvent("BAG_UPDATE_DELAYED", function()
    Bags.dirty = true
    if ns.Changed then ns.Changed("sell") end
end)
