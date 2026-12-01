-- FIREForever - Owned: your active auctions and whether to repost them.
-- Copyright (C) 2026 tkbiccay
-- This program is free software: you can redistribute it and/or modify it under the
-- terms of the GNU General Public License v3 or later. See LICENSE for details.
--
-- Adapter. Reads your auctions when the client sends them (OWNED_AUCTIONS_UPDATED, after you open the
-- AH Auctions tab) and compares each with other sellers' live listings once they load (click a row:
-- Auctionator searches it). Never queries the AH, cancels or posts: you do. Commodities only for now;
-- gear rows show without advice. Lua 5.1, plain ASCII.

local _, ns = ...
ns = ns or {}

local Owned = {}
ns.Owned = Owned

Owned.list = {}       -- { { itemID, qty, unit, timeLeft (seconds or nil), band } }, active auctions only
Owned.market = {}     -- [itemID] = { cheapest (nil: nobody else), at, partial }
Owned.readAt = nil    -- when the list was last read
Owned.SOON = 2 * 3600 -- under this many seconds left counts as expiring soon
-- Time-left band when no seconds are given (retail Enum.AuctionHouseTimeLeftBand; unverified on
-- Forever, check 15): 0 under 30 min, 1 under 2 h, 2 under 12 h, 3 more.
Owned.BAND = { [0] = "<30m", [1] = "<2h", [2] = "<12h", [3] = ">12h" }

local function fn(t, name)
    return type(t) == "table" and type(t[name]) == "function"
end

function Owned.Has(itemID)
    for _, a in ipairs(Owned.list) do
        if a.itemID == itemID then return true end
    end
    return false
end

-- One auction record from the client, or nil and a reason. Sold auctions (status 1) are left out.
local function parse(info)
    if type(info) ~= "table" then return nil, "not a table" end
    if info.status == 1 then return nil, "sold" end
    local key = info.itemKey
    local itemID = type(key) == "table" and tonumber(key.itemID)
    local qty, unit = tonumber(info.quantity), tonumber(info.buyoutAmount)
    if not itemID or not qty or qty < 1 then return nil, "no item or quantity" end
    if not unit or unit <= 0 then return nil, "no buyout" end
    return { itemID = itemID, qty = qty, unit = unit, timeLeft = tonumber(info.timeLeftSeconds),
        band = tonumber(info.timeLeft),
        commodity = type(key) == "table" and (key.itemLevel or 0) == 0 and (key.itemSuffix or 0) == 0 }
end

-- Read every owned auction the client holds. Tries GetOwnedAuctions(), then the indexed API.
function Owned.Read()
    local ah = C_AuctionHouse
    local raw = {}
    if fn(ah, "GetOwnedAuctions") then
        local ok, t = pcall(ah.GetOwnedAuctions)
        if ok and type(t) == "table" then raw = t end
    elseif fn(ah, "GetNumOwnedAuctions") and fn(ah, "GetOwnedAuctionInfo") then
        local okN, n = pcall(ah.GetNumOwnedAuctions)
        for i = 1, (okN and tonumber(n) or 0) do
            local ok, info = pcall(ah.GetOwnedAuctionInfo, i)
            if ok then raw[#raw + 1] = info end
        end
    else
        ns.Log("owned: no owned-auction API")
        return
    end
    local list, skipped = {}, {}
    for _, info in ipairs(raw) do
        local a, why = parse(info)
        if a then list[#list + 1] = a else skipped[why] = (skipped[why] or 0) + 1 end
    end
    Owned.list, Owned.readAt = list, time and time() or 0
    Owned.first = raw[1] -- kept for the selftest probe
    local parts = {}
    for why, n in pairs(skipped) do parts[#parts + 1] = n .. " " .. why end
    table.sort(parts)
    ns.Log("owned: %d active auctions read%s", #list, #parts > 0 and (", skipped " .. table.concat(parts, ", ")) or "")
    ns.Changed("owned")
end

-- Live listings for an item you have listed (from Depth): remember the cheapest other seller.
function Owned.OnListings(itemID, listings, ownUnknown, full)
    if ownUnknown then
        -- Your own units might be among the cheapest: comparing would be wrong.
        Owned.market[itemID] = { unknown = true, at = time and time() or 0 }
        ns.Log("owned: item %d listings do not say which units are yours: no repost advice", itemID)
    else
        local cheapest
        for _, l in ipairs(listings) do
            if l.quantity >= 1 and (not cheapest or l.unitPrice < cheapest) then cheapest = l.unitPrice end
        end
        Owned.market[itemID] = { cheapest = cheapest, at = time and time() or 0, partial = not full }
        ns.Log("owned: item %d cheapest other seller %s", itemID,
            cheapest and ns.Money.Format(cheapest) or "none")
    end
    ns.Changed("owned")
end

-- Rows for the Auctions view, advice first (undercut, loss, floor, then the rest), each with
-- { itemID, qty, unit, timeLeft, band, soon, cost, advice = Deals.Repost result or nil, why }.
local RANK = { undercut = 1, loss = 2, floor = 3, lowest = 5 }
function Owned.Rows()
    local now, fresh = time and time() or 0, ns.Depth.FRESH_SECONDS
    local lots = (ns.db and ns.db.ledger) and ns.Ledger.LotsByID(ns.db) or {}
    -- Cost per unit over all your listed units of an item, so two auctions of it share one FIFO rate.
    local listed, cost = {}, {}
    for _, a in ipairs(Owned.list) do listed[a.itemID] = (listed[a.itemID] or 0) + a.qty end
    for id, qty in pairs(listed) do cost[id] = ns.Ledger.UnitCost(lots[id], qty) end
    local rows = {}
    for _, a in ipairs(Owned.list) do
        local r = { itemID = a.itemID, qty = a.qty, unit = a.unit, timeLeft = a.timeLeft, band = a.band,
            cost = cost[a.itemID] }
        if a.timeLeft then r.soon = a.timeLeft < Owned.SOON else r.soon = a.band ~= nil and a.band <= 1 end
        local m = Owned.market[a.itemID]
        if not a.commodity then
            r.why = "gear: not compared yet"
        elseif not m or now - m.at > fresh then
            r.why = "click to check other sellers"
        elseif m.unknown then
            r.why = "cannot tell your units apart"
        else
            r.advice, r.why = ns.Deals.Repost(a.unit, m.cheapest, (ns.Prices.Vendor(a.itemID)), r.cost)
            if r.advice and m.partial then r.partial = true end
        end
        r.rank = r.advice and RANK[r.advice.action] or 4
        rows[#rows + 1] = r
    end
    table.sort(rows, function(x, y)
        if x.rank ~= y.rank then return x.rank < y.rank end
        if (x.timeLeft or math.huge) ~= (y.timeLeft or math.huge) then
            return (x.timeLeft or math.huge) < (y.timeLeft or math.huge)
        end
        return x.itemID < y.itemID
    end)
    return rows
end

-- Row clicked: have Auctionator search it so its listings load. Returns the message shown.
function Owned.Check(row)
    local name = ns.Prices.Item(row.itemID) or ("item " .. row.itemID)
    local res = ns.Handoff.Search(row.itemID, name)
    local msg
    if res == "ok" then
        msg = string.format("Checking other sellers of %s...", name)
    elseif res == "closed" then
        msg = string.format("Open the auction house first, then click %s again.", name)
    elseif res == "combat" then
        msg = "Not in combat."
    else
        msg = string.format("Search \"%s\" in the AH to compare your price with other sellers.", name)
    end
    ns.Print(msg)
    return msg
end

ns.RegisterEvent("OWNED_AUCTIONS_UPDATED", Owned.Read)
