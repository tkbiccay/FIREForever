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

Owned.list = {}       -- { { itemID, qty, unit, timeLeft (seconds at readAt, or nil), band } }, active only
Owned.market = {}     -- [itemID] = { at, cheapest, complete, unknown, gear } from the latest listings read
Owned.readAt = nil    -- when the list was last read successfully
Owned.failed = nil    -- true when the last read failed: the list is not shown as current
Owned.SOON = 2 * 3600 -- under this many seconds left counts as expiring soon
-- Time-left band when no seconds are given (retail Enum.AuctionHouseTimeLeftBand; unverified on
-- Forever, check 15): 0 under 30 min, 1 under 2 h, 2 under 12 h, 3 more.
Owned.BAND = { [0] = "<30m", [1] = "<2h", [2] = "<12h", [3] = ">12h" }

local function fn(t, name)
    return type(t) == "table" and type(t[name]) == "function"
end

local function now() return time and time() or 0 end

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
    if not itemID or not qty or qty < 1 or qty ~= math.floor(qty) then return nil, "no item or quantity" end
    if not unit or unit <= 0 or unit ~= math.floor(unit) then return nil, "no buyout" end
    return { itemID = itemID, qty = qty, unit = unit, timeLeft = tonumber(info.timeLeftSeconds),
        band = tonumber(info.timeLeft), id = info.auctionID }
end

-- Read every owned auction the client holds. Tries GetOwnedAuctions(), then the indexed API. A failed
-- read keeps nothing: the view says so instead of showing an empty or old list as current.
function Owned.Read()
    local ah = C_AuctionHouse
    local raw, ok = {}, true
    if fn(ah, "GetOwnedAuctions") then
        local okT, t = pcall(ah.GetOwnedAuctions)
        if okT and type(t) == "table" then raw = t else ok = false end
    elseif fn(ah, "GetNumOwnedAuctions") and fn(ah, "GetOwnedAuctionInfo") then
        local okN, n = pcall(ah.GetNumOwnedAuctions)
        ok = okN and type(tonumber(n)) == "number"
        for i = 1, (ok and tonumber(n) or 0) do
            local okI, info = pcall(ah.GetOwnedAuctionInfo, i)
            if okI then raw[#raw + 1] = info else ok = false end
        end
    else
        ns.Log("owned: no owned-auction API")
        return
    end
    if not ok then
        Owned.list, Owned.readAt, Owned.failed, Owned.market = {}, nil, true, {}
        ns.Log("owned: reading your auctions failed: list cleared")
        ns.Changed("owned")
        return
    end
    local list, skipped = {}, {}
    for _, info in ipairs(raw) do
        local a, why = parse(info)
        if a then list[#list + 1] = a else skipped[why] = (skipped[why] or 0) + 1 end
    end
    -- Other sellers' prices were read against your old auctions: drop them for any item whose auctions
    -- changed (added, removed, reposted), so a stale own-units snapshot is never reused.
    local function sig(l)
        local out = {}
        for _, a in ipairs(l) do
            local k = string.format("%s:%d:%d", tostring(a.id), a.qty, a.unit)
            out[a.itemID] = out[a.itemID] and (out[a.itemID] .. "," .. k) or k
        end
        for id, v in pairs(out) do
            local parts = {}
            for p in string.gmatch(v, "[^,]+") do parts[#parts + 1] = p end
            table.sort(parts)
            out[id] = table.concat(parts, ",")
        end
        return out
    end
    local before, after = sig(Owned.list), sig(list)
    for id in pairs(Owned.market) do
        if before[id] ~= after[id] then Owned.market[id] = nil end
    end
    Owned.list, Owned.readAt, Owned.failed = list, now(), nil
    Owned.first = raw[1] -- kept for the selftest probe
    local parts = {}
    for why, n in pairs(skipped) do parts[#parts + 1] = n .. " " .. why end
    table.sort(parts)
    ns.Log("owned: %d active auctions read%s", #list, #parts > 0 and (", skipped " .. table.concat(parts, ", ")) or "")
    ns.Changed("owned")
end

-- Commodity listings for an item you have listed (from Depth). complete: every row read, the client says
-- the list is full, and every row says how many units are yours. Only then is "nobody cheaper" a fact.
function Owned.OnListings(itemID, listings, ownUnknown, full, bad)
    local cheapest
    if not ownUnknown then
        for _, l in ipairs(listings) do
            if l.quantity >= 1 and (not cheapest or l.unitPrice < cheapest) then cheapest = l.unitPrice end
        end
    end
    local complete = full and (bad or 0) == 0 and not ownUnknown
    Owned.market[itemID] = { at = now(), cheapest = cheapest, complete = complete, unknown = ownUnknown }
    ns.Log("owned: item %d listings %s, cheapest other seller %s", itemID,
        ownUnknown and "do not mark your units" or complete and "complete" or "incomplete",
        cheapest and ns.Money.Format(cheapest) or "none seen")
    ns.Changed("owned")
end

-- Non-commodity listings loaded for an item you have listed: no advice (per-auction pricing not yet done).
function Owned.OnNotCommodity(itemID)
    Owned.market[itemID] = { at = now(), gear = true }
    ns.Changed("owned")
end

function Owned.ClearMarket(why)
    if next(Owned.market) then
        Owned.market = {}
        ns.Log("owned: %s: other sellers' prices cleared", why)
        ns.Changed("owned")
    end
end

-- Seconds left now, from the seconds the client gave at readAt.
function Owned.Left(a)
    if not a.timeLeft then return nil end
    return math.max(0, a.timeLeft - (now() - (Owned.readAt or now())))
end

-- Your estimated cost for each item's listed units: FIFO over the units of that item you have listed in
-- total, shared pro rata (rounded up) across its auctions. Only when every listed unit is covered by a
-- recorded purchase and the item's identity is unambiguous; otherwise the reason it is unknown.
local function costs()
    local lots = (ns.db and ns.db.ledger) and ns.Ledger.LotsByID(ns.db) or {}
    local listed, out = {}, {}
    for _, a in ipairs(Owned.list) do listed[a.itemID] = (listed[a.itemID] or 0) + a.qty end
    for id, qty in pairs(listed) do
        if lots[id] == false then
            out[id] = { why = "item name is ambiguous in the ledger" }
        else
            local total, matched = ns.Ledger.Basis(lots[id], qty)
            if not total then
                out[id] = { why = "no recorded purchase" }
            elseif matched < qty then
                out[id] = { why = string.format("purchases recorded for %d of %d listed", matched, qty) }
            else
                out[id] = { total = total, listed = qty }
            end
        end
    end
    return out
end

-- Rows for the Auctions view, advice first (undercut, loss, floor, then the rest), each with
-- { itemID, qty, unit, left, band, soon, cost (total or nil), costWhy, advice, provisional, why }.
local RANK = { undercut = 1, loss = 2, floor = 3, lowest = 5 }
function Owned.Rows()
    local t, fresh, c = now(), ns.Depth.FRESH_SECONDS, costs()
    local rows = {}
    for _, a in ipairs(Owned.list) do
        local k = c[a.itemID]
        local r = { itemID = a.itemID, qty = a.qty, unit = a.unit, left = Owned.Left(a), band = a.band,
            cost = k.total and math.ceil(k.total * a.qty / k.listed) or nil, costWhy = k.why }
        if r.left then r.soon = r.left < Owned.SOON else r.soon = a.band ~= nil and a.band <= 1 end
        local m = Owned.market[a.itemID]
        if r.left == 0 then
            r.why, r.soon = "expired? reopen the Auctions tab", true
        elseif not m or t - m.at > fresh then
            r.why = "click to check other sellers"
        elseif m.gear then
            r.why = "not a commodity: not compared yet"
        elseif m.unknown then
            r.why = "cannot tell your units apart"
        elseif m.complete or (m.cheapest and m.cheapest <= a.unit) then
            -- Incomplete listings still prove a cheaper seller exists; the price is then provisional
            -- (an unread row may be cheaper still), and "nobody cheaper" is never concluded from them.
            r.advice, r.why = ns.Deals.Repost(a.unit, m.cheapest, a.qty, (ns.Prices.Vendor(a.itemID)), r.cost)
            r.provisional = r.advice and not m.complete or nil
        else
            r.why = "listings incomplete: click again"
        end
        r.rank = r.advice and RANK[r.advice.action] or 4
        rows[#rows + 1] = r
    end
    table.sort(rows, function(x, y)
        if x.rank ~= y.rank then return x.rank < y.rank end
        if (x.left or math.huge) ~= (y.left or math.huge) then return (x.left or math.huge) < (y.left or math.huge) end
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
ns.RegisterEvent("AUCTION_HOUSE_CLOSED", function() Owned.ClearMarket("AH closed") end)
