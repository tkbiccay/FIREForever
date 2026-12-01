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
    if realm ~= nil then
        if type(db[realm]) == "table" then return db[realm] end
        return nil, "no Auctionator prices for this realm yet (scan in Auctionator)"
    end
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
    -- day0 is local midnight; local noon of that day falls in the same UTC day in every timezone.
    return math.floor((n * 86400 + day0 + 43200) / 86400)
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

-- Days Auctionator scanned at all (any entry has an h/l price that day), cached per read: a day with no
-- scan says nothing about an item, so liquidity is measured against scanned days only.
local scanDays, scanGen
local function scanned()
    if scanDays and scanGen == (ns.Flips and ns.Flips.statsGen) then return scanDays end
    scanDays, scanGen = {}, ns.Flips and ns.Flips.statsGen
    local t = AtrDB.Table()
    if not t then return scanDays end
    for _, e in pairs(t) do
        if type(e) == "table" and type(e.h) == "table" then
            for day in pairs(e.h) do
                local d = ourDay(day)
                if d then scanDays[d] = true end
            end
        end
    end
    return scanDays
end

-- Liquidity over the LIQ_WINDOW days up to `today`, from Auctionator's daily availability (a = the most units
-- seen listed that day; listings, not sales): { scans = days Auctionator scanned, days = days listed,
-- median, low = median and lower quartile of units listed on those days }, or nil when unknown.
AtrDB.LIQ_WINDOW = 14
function AtrDB.Liquidity(itemID, today)
    local t = AtrDB.Table()
    local e = t and (t[tostring(itemID)] or t[itemID])
    if type(e) ~= "table" or type(e.a) ~= "table" then return nil end
    local vals, scans = {}, 0
    for d in pairs(scanned()) do
        if d <= today and d > today - AtrDB.LIQ_WINDOW then scans = scans + 1 end
    end
    for day, n in pairs(e.a) do
        local d = ourDay(day)
        if d and d <= today and d > today - AtrDB.LIQ_WINDOW and type(n) == "number" and n > 0 then
            vals[#vals + 1] = n
        end
    end
    table.sort(vals)
    local function at(f) return #vals == 0 and 0 or vals[math.max(1, math.floor(f * (#vals - 1) + 1.5))] end
    return { scans = math.max(scans, #vals), days = #vals, median = at(0.5), low = at(0.25) }
end

-- Read every plain-item entry in chunks and evaluate it as a deal: Auctionator's current lowest
-- price is the buy price, tagged with its age. These are leads from Auctionator's last scan; live
-- depth (a click) confirms them before anything enters the buy plan. A deal found live (by an AH
-- search in the last 15 minutes) is left alone: cached data never overrides it.
AtrDB.LIVE_SECONDS = 900
local frame, ids, pos, token, reads = nil, nil, 0, 0, 0
local seenKeys, prevKeys, uncached = {}, {}, 0

local function liveDeal(id, now)
    for _, kind in ipairs({ "vendor", "relist" }) do
        local d = ns.Flips.found[kind .. ":" .. id]
        if d and not d.source and d.seenAt and now - d.seenAt <= AtrDB.LIVE_SECONDS then return true end
    end
    return false
end

local function finish()
    frame:SetScript("OnUpdate", nil)
    -- Leads from the previous read that did not come back are gone (sold, stale or no longer a deal),
    -- unless they have been confirmed with live depth since.
    local dropped = 0
    for key in pairs(prevKeys) do
        local d = ns.Flips.found[key]
        if d and d.source and not seenKeys[key] and not (ns.Depth and ns.Depth.Fresh(d)) then
            ns.Flips.Remove(key)
            dropped = dropped + 1
        end
    end
    prevKeys = seenKeys
    AtrDB.status, AtrDB.readAt = "read", time and time() or 0
    ns.Log("atrdb: read %d items, %d deals from Auctionator's last scan, %d old leads dropped, %d not cached "
        .. "(vendor check skipped)", #ids, AtrDB.found, dropped, uncached)
    if reads == 1 and AtrDB.found > 0 then -- only after the login read; later reads just log
        ns.Print(string.format("%d deals from Auctionator's last scan. Open Buy to see them.", AtrDB.found))
    end
    ns.Changed("buy")
end

local function cached(id)
    local f = C_Item and C_Item.IsItemDataCachedByID
    if type(f) ~= "function" then return true end
    local ok, yes = pcall(f, id)
    return ok and yes and true or false
end

local function chunk()
    local today, now = ns.Flips.Today(), time and time() or 0
    for i = pos + 1, math.min(#ids, pos + AtrDB.CHUNK) do
        local id = ids[i]
        local price = ns.Prices.Auction(id)
        local age = price and ns.Prices.AuctionAge(id)
        if price and age and age <= ns.Setting("staleDays") and not liveDeal(id, now) then
            local isCached = cached(id)
            if not isCached then uncached = uncached + 1 end
            local deals = {}
            ns.Flips.Evaluate(id, price, nil, today, deals, now - age * 86400, nil,
                string.format("Auctionator, %d day(s) old", age), not isCached)
            for _, kind in ipairs({ "vendor", "relist" }) do
                if ns.Flips.found[kind .. ":" .. id] then seenKeys[kind .. ":" .. id] = true end
            end
            AtrDB.found = AtrDB.found + #deals
        end
    end
end

local function step(my)
    if my ~= token then return end
    local from = pos
    pos = pos + AtrDB.CHUNK -- advance first: an error cannot repeat on the same items every frame
    local save = pos
    pos = from
    local ok, err = pcall(chunk)
    pos = save
    if not ok then
        frame:SetScript("OnUpdate", nil)
        AtrDB.status = "stopped: " .. tostring(err)
        ns.Log("atrdb: read stopped by an error: %s", tostring(err))
        return
    end
    if pos >= #ids then finish() end
end

function AtrDB.Read()
    local t, why = AtrDB.Table()
    if not t then
        AtrDB.status = why
        ns.Log("atrdb: %s", why)
        return
    end
    ids, pos, AtrDB.found, uncached, seenKeys = {}, 0, 0, 0, {}
    for k in pairs(t) do
        local id = type(k) == "string" and k:match("^%d+$") and tonumber(k) or (type(k) == "number" and k)
        if id then ids[#ids + 1] = id end
    end
    table.sort(ids)
    token, reads = token + 1, reads + 1
    ns.Flips.statsGen = (ns.Flips.statsGen or 0) + 1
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
