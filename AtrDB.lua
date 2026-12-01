-- FIREForever - AtrDB: read Auctionator's price table, read-only.
-- Copyright (C) 2026 tkbiccay
-- This program is free software: you can redistribute it and/or modify it under the
-- terms of the GNU General Public License v3 or later. See LICENSE for details.
--
-- Adapter. Owner decision 2026-12-01: besides Auctionator.API.v1, FIREForever may read (never write)
-- AUCTIONATOR_PRICE_DATABASE[realm]. Each item entry holds m (current lowest), l / h (lowest / highest
-- per day, string day keys counted from Auctionator.Constants.SCAN_DAY_0) and a (available per day).
-- Used for: daily price history merged into History.Stats, and finding deals at login without an AH
-- scan. Approach credited to KorwinEconomy (MIT, handmade0octopus); this code is FIREForever's own.
-- Everything is type-checked; if Auctionator changes its format the feature says so and stays off.
-- Lua 5.1, plain ASCII.

local _, ns = ...
ns = ns or {}

local AtrDB = {}
ns.AtrDB = AtrDB

AtrDB.CHUNK = 400 -- items looked at per frame when reading the whole table
AtrDB.status = "not read"
AtrDB.readAt = nil
AtrDB.found = 0

-- This realm's unpacked price table, or nil and why.
function AtrDB.Table()
    local a = rawget(_G, "Auctionator")
    local db = rawget(_G, "AUCTIONATOR_PRICE_DATABASE")
    if type(a) ~= "table" or type(db) ~= "table" then return nil, "Auctionator not loaded" end
    local state = rawget(a, "State")
    local realm = type(state) == "table" and state.CurrentRealm or nil
    if realm ~= nil and type(db[realm]) == "table" then return db[realm] end
    local found
    for k, v in pairs(db) do
        if k ~= "__dbversion" and type(v) == "table" then
            if found then return nil, "several realms unpacked, cannot tell which is this one" end
            found = v
        end
    end
    if found then return found end
    return nil, "no Auctionator prices for this realm yet (scan in Auctionator)"
end

-- Our day number (days since 1970, as History uses) for an Auctionator day key, or nil.
local function ourDay(atrDay)
    local a = rawget(_G, "Auctionator")
    local c = type(a) == "table" and rawget(a, "Constants")
    local day0 = type(c) == "table" and tonumber(c.SCAN_DAY_0)
    local n = tonumber(atrDay)
    if not (day0 and n) then return nil end
    return math.floor((n * 86400 + day0) / 86400)
end
AtrDB.OurDay = ourDay

-- Daily lows of an item as { day, copper } pairs in our day numbers, or an empty list.
function AtrDB.Points(itemID)
    local t = AtrDB.Table()
    local e = t and (t[tostring(itemID)] or t[itemID])
    local pts = {}
    if type(e) ~= "table" or type(e.h) ~= "table" then return pts end
    for day, high in pairs(e.h) do
        local low = type(e.l) == "table" and e.l[day] or high
        local d = ourDay(day)
        if d and type(low) == "number" and low > 0 then pts[#pts + 1] = { d, math.floor(low) } end
    end
    return pts
end

-- Read every plain-item entry in chunks and evaluate it as a deal: Auctionator's current lowest
-- price is the buy price, tagged with its age. These are leads from Auctionator's last scan; live
-- depth (a click) confirms them before anything enters the buy plan.
local frame, ids, pos, token = nil, nil, 0, 0

local function finish()
    frame:SetScript("OnUpdate", nil)
    AtrDB.status, AtrDB.readAt = "read", time and time() or 0
    ns.Log("atrdb: read %d items, %d deals from Auctionator's last scan", #ids, AtrDB.found)
    if AtrDB.found > 0 then
        ns.Print(string.format("%d deals from Auctionator's last scan. Open Buy to see them.", AtrDB.found))
    end
    ns.Changed("buy")
end

local function step(my)
    if my ~= token then return end
    local today, deals = ns.Flips.Today(), {}
    local now = time and time() or 0
    for i = pos + 1, math.min(#ids, pos + AtrDB.CHUNK) do
        local id = ids[i]
        local price = ns.Prices.Auction(id)
        local age = price and ns.Prices.AuctionAge(id)
        if price and age and age <= ns.Setting("staleDays") then
            local before = #deals
            ns.Flips.Evaluate(id, price, nil, today, deals, now - age * 86400)
            for j = before + 1, #deals do
                deals[j].source = string.format("Auctionator, %d day(s) old", age)
            end
        end
    end
    AtrDB.found = AtrDB.found + #deals
    pos = pos + AtrDB.CHUNK
    if pos >= #ids then finish() end
end

function AtrDB.Read()
    local t, why = AtrDB.Table()
    if not t then
        AtrDB.status = why
        ns.Log("atrdb: %s", why)
        return
    end
    ids, pos, AtrDB.found = {}, 0, 0
    for k in pairs(t) do
        local id = type(k) == "string" and k:match("^%d+$") and tonumber(k) or (type(k) == "number" and k)
        if id then ids[#ids + 1] = id end
    end
    table.sort(ids)
    token = token + 1
    local my = token
    AtrDB.status = "reading"
    frame = frame or CreateFrame("Frame")
    frame:SetScript("OnUpdate", function() step(my) end)
end

local function register()
    local a = rawget(_G, "Auctionator")
    local api = type(a) == "table" and type(a.API) == "table" and a.API.v1
    if type(api) == "table" and type(api.RegisterForDBUpdate) == "function" then
        pcall(api.RegisterForDBUpdate, ns.Prices.CALLER_ID, function() AtrDB.Read() end)
    end
end

ns.RegisterEvent("PLAYER_LOGIN", function()
    register()
    AtrDB.Read()
end)
