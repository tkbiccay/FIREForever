-- FIREForever - History: daily price lows per item and daily gold per character.
-- Copyright (C) 2026 tkbiccay
-- This program is free software: you can redistribute it and/or modify it under the
-- terms of the GNU General Public License v3 or later. See LICENSE for details.
--
-- Engine code: pure, no WoW API calls. Callers pass the day number (days since epoch).
-- Gold series: two fixed-size rings, d[slot] = day and v[slot] = value, slot = day % size + 1.
-- Price series: a compact string per item (see decode/encode).
-- Lua 5.1, plain ASCII.

local _, ns = ...
ns = ns or {}

local History = {}
ns.History = History

History.PRICE_DAYS = 30
History.GOLD_DAYS = 90
History.MAX_ITEMS = 2000   -- worst case (30 days each, plus one batch) about 0.9 MB saved.
                           -- A full AH browse on 1.60.1 was 962 distinct items (verify.md, check 12).
History.EVICT_BATCH = 200  -- evict in batches so a big browse is not O(n) per new item

-- Put a value for a day into a series. mode "min" keeps the day's lowest, "last" the latest.
function History.Put(series, size, day, value, mode)
    local slot = day % size + 1
    local have = series.d[slot]
    if have and have > day then
        return false -- an older observation must not overwrite a newer one in the same slot
    end
    if have ~= day then
        series.d[slot], series.v[slot] = day, value
    elseif mode == "min" then
        if value < series.v[slot] then series.v[slot] = value end
    else
        series.v[slot] = value
    end
    if not series.last or day > series.last then series.last = day end
    return true
end

-- Values within the last `size` days up to `today`, oldest first, as { day, value } pairs.
function History.Points(series, size, today)
    local pts = {}
    if type(series) ~= "table" then return pts end
    for slot = 1, size do
        local day = series.d[slot]
        if day and day <= today and day > today - size then
            pts[#pts + 1] = { day, series.v[slot] }
        end
    end
    table.sort(pts, function(a, b) return a[1] < b[1] end)
    return pts
end

local function median(sorted)
    local n = #sorted
    if n % 2 == 1 then return sorted[(n + 1) / 2] end
    return math.floor((sorted[n / 2] + sorted[n / 2 + 1]) / 2)
end

-- Price series, compact: { last = day, p = "0:120,1:118,4:130" } where each pair is
-- (days before `last`):(lowest ask that day). Only observed days are stored, so an item seen on one
-- day costs a few dozen bytes instead of two 30-slot tables. Kept to the last PRICE_DAYS days.
local function decode(s)
    local map = {}
    if type(s) ~= "table" or type(s.p) ~= "string" or type(s.last) ~= "number" then return map end
    for o, v in s.p:gmatch("(%d+):(%d+)") do map[s.last - tonumber(o)] = tonumber(v) end
    return map
end

-- A saved price series decodes exactly: { last = whole day, p = "" or "o:v,o:v" } with distinct offsets below
-- PRICE_DAYS and whole positive prices. Anything else is damaged.
function History.PriceSeriesOK(s)
    local whole = History.Whole -- finite, whole, within +-2^53 (defined below; used at call time)
    if type(s) ~= "table" or not whole(s.last) or type(s.p) ~= "string" then return false end
    if s.p == "" then return true end
    if not s.p:match("^%d+:%d+$") and not s.p:match("^%d+:%d+[%d:,]*%d$") then return false end
    local seen, n = {}, 0
    for item in (s.p .. ","):gmatch("([^,]*),") do
        local o, v = item:match("^(%d+):(%d+)$")
        o, v = tonumber(o), tonumber(v)
        if not o or not v or o >= History.PRICE_DAYS or seen[o] or not whole(v) or v <= 0 then return false end
        seen[o], n = true, n + 1
    end
    return n > 0
end

local function encode(s, map)
    local days = {}
    for day in pairs(map) do
        if day > s.last - History.PRICE_DAYS then days[#days + 1] = day end
    end
    table.sort(days, function(a, b) return a > b end)
    local parts = {}
    for i, day in ipairs(days) do parts[i] = string.format("%d:%.0f", s.last - day, map[day]) end
    s.p = table.concat(parts, ",")
end

-- Merge an older ring series (0.2.0 - 0.4.0, or written by one after a rollback) into db.prices,
-- keeping the lowest price per day. Returns the number of days merged; a damaged series merges 0.
function History.MergeRing(db, itemID, old)
    if type(old) ~= "table" or type(old.d) ~= "table" or type(old.v) ~= "table" then return 0 end
    local n = 0
    for slot, day in pairs(old.d) do
        local v = old.v[slot]
        if type(day) == "number" and type(v) == "number" and History.RecordPrice(db, itemID, day, v) then
            n = n + 1
        end
    end
    return n
end

-- Lowest ask seen per item per day, from AH search results.
-- protected: optional set { [itemID] = true } of items never evicted (held, current deals).
-- Largest price recorded or evaluated: the client's 32-bit integer limit. A listing above it is a placeholder (the
-- AH shows 99999999999 for a price nobody means), and formatting it overflows inside the client.
History.MAX_PRICE = 2147483647

function History.RecordPrice(db, itemID, day, copper, protected)
    if type(copper) ~= "number" or copper <= 0 or copper ~= copper or type(day) ~= "number"
        or copper > History.MAX_PRICE then
        return false
    end
    copper = math.floor(copper)
    local h = db.prices
    local s = h.items[itemID]
    if not s then
        if h.count >= History.MAX_ITEMS + History.EVICT_BATCH then
            History.Evict(db, protected, day)
            if h.count >= History.MAX_ITEMS + History.EVICT_BATCH then
                return false -- everything left is protected
            end
        end
        s = { last = day, p = "" }
        h.items[itemID] = s
        h.count = h.count + 1
    end
    if day <= s.last - History.PRICE_DAYS then return true end -- too old to keep
    local map = decode(s)
    if map[day] and map[day] <= copper then return true end
    map[day] = copper
    if day > s.last then s.last = day end
    encode(s, map)
    History.version = (History.version or 0) + 1
    return true
end

-- An item's observations within the last PRICE_DAYS days up to today, oldest first: { day, price }.
function History.PricePoints(s, today)
    local pts = {}
    for day, v in pairs(decode(s)) do
        if day <= today and day > today - History.PRICE_DAYS then pts[#pts + 1] = { day, v } end
    end
    table.sort(pts, function(a, b) return a[1] < b[1] end)
    return pts
end

-- Drop items until back at MAX_ITEMS, never a protected one. Order: items not seen for PRICE_DAYS
-- first (their history is unusable), then fewest days observed (a month of data on a commodity is worth
-- more than one sighting of an expensive item), then cheapest latest price, then oldest.
local function latest(s)
    return tonumber(type(s.p) == "string" and s.p:match("^0:(%d+)")) or 0
end

local function daysObserved(s)
    if type(s.p) ~= "string" or s.p == "" then return 0 end
    local _, commas = s.p:gsub(",", ",")
    return commas + 1
end

function History.Evict(db, protected, today)
    local h, cand, n = db.prices, {}, 0
    today = today or 0
    for id, s in pairs(h.items) do
        n = n + 1
        if not (protected and protected[id]) then
            local dead = (s.last or 0) <= today - History.PRICE_DAYS
            cand[#cand + 1] = { id, dead and 0 or 1, dead and 0 or daysObserved(s), latest(s), s.last or 0 }
        end
    end
    table.sort(cand, function(a, b)
        for k = 2, 5 do
            if a[k] ~= b[k] then return a[k] < b[k] end
        end
        return a[1] < b[1]
    end)
    local drop = math.max(0, math.min(#cand, n - History.MAX_ITEMS))
    for i = 1, drop do
        h.items[cand[i][1]] = nil
    end
    h.count = n - drop
    History.version = (History.version or 0) + 1
end

-- Summary of an item's last PRICE_DAYS days, or nil if never seen.
-- { median, min, max, days, last, lastDay, change } ; change = last vs median, in percent.
-- extra (optional): more { day, copper } observations (Auctionator's daily lows), merged per day
-- with our own at the lower price.
function History.Stats(db, itemID, today, extra)
    local s = db.prices and db.prices.items[itemID]
    local pts = s and History.PricePoints(s, today) or {}
    if extra and #extra > 0 then
        local byDay = {}
        for _, p in ipairs(pts) do byDay[p[1]] = p[2] end
        for _, p in ipairs(extra) do
            local d, v = p[1], p[2]
            if d <= today and d > today - History.PRICE_DAYS and (not byDay[d] or v < byDay[d]) then byDay[d] = v end
        end
        pts = {}
        for d, v in pairs(byDay) do pts[#pts + 1] = { d, v } end
        table.sort(pts, function(a, b) return a[1] < b[1] end)
    end
    if #pts == 0 then return nil end
    local vals = {}
    for i, p in ipairs(pts) do vals[i] = p[2] end
    local last, lastDay = pts[#pts][2], pts[#pts][1]
    local tail = {}
    for i = math.max(1, #pts - 2), #pts do tail[#tail + 1] = pts[i][2] end
    table.sort(tail)
    local recent = median(tail)
    local function q(f) return vals[math.max(1, math.min(#vals, math.floor(f * (#vals - 1) + 1.5)))] end
    table.sort(vals)
    local med = median(vals)
    return { median = med, min = vals[1], max = vals[#vals], days = #vals, last = last, lastDay = lastDay,
        recent = recent, p25 = q(0.25), p75 = q(0.75),
        change = med > 0 and math.floor((last - med) * 100 / med + 0.5) or 0 }
end

-- A saved gold series is usable: { d = { [slot] = day }, v = { [slot] = copper } } with numbers in matching slots.
local function whole(n) return type(n) == "number" and n == n and n == math.floor(n) and n > -2 ^ 53 and n < 2 ^ 53 end
History.Whole = whole

-- Each day sits in its own ring slot (day % GOLD_DAYS + 1) with a whole, non-negative copper balance.
function History.GoldSeriesOK(g)
    if type(g) ~= "table" or type(g.d) ~= "table" or type(g.v) ~= "table" then return false end
    for slot, day in pairs(g.d) do
        local v = g.v[slot]
        if not whole(slot) or not whole(day) or day % History.GOLD_DAYS + 1 ~= slot or not whole(v) or v < 0 then
            return false
        end
    end
    for slot in pairs(g.v) do if g.d[slot] == nil then return false end end
    return g.last == nil or whole(g.last)
end

-- Gold: closing balance per character per day. key is a stable character id, never Name-Realm.
function History.RecordGold(db, key, name, day, copper)
    if type(copper) ~= "number" or copper < 0 or type(key) ~= "string" then return false end
    local g = db.gold[key]
    if not g then
        g = { d = {}, v = {} }
        db.gold[key] = g
    end
    g.name = name
    History.Put(g, History.GOLD_DAYS, day, copper, "last")
    return true
end

-- Account gold today (latest balance of every character) and its change over `span` days.
-- The change uses each character's balance from today - span (up to SPAN_SLACK days earlier);
-- characters with no balance in that window are left out of the change and counted in `partial`.
History.SPAN_SLACK = 3
function History.GoldSummary(db, today, span)
    local total, comparable, past, partial, chars = 0, 0, 0, 0, 0
    for _, g in pairs(db.gold) do
        local pts = History.Points(g, History.GOLD_DAYS, today)
        if #pts > 0 then
            chars = chars + 1
            local now = pts[#pts][2]
            total = total + now
            local before
            for _, p in ipairs(pts) do
                if p[1] <= today - span and p[1] >= today - span - History.SPAN_SLACK then before = p[2] end
            end
            if before then
                past, comparable = past + before, comparable + now
            else
                partial = partial + 1
            end
        end
    end
    return { total = total, chars = chars, change = (chars > partial) and (comparable - past) or nil,
        partial = partial }
end

-- Market view rows: stats for every tracked item, most recently seen first. Cached until a price
-- changes or the day rolls over (decoding thousands of series on every redraw would hitch).
local marketCache
function History.MarketRows(db, today)
    local rows = {}
    if not (db and db.prices) then return rows end
    if marketCache and marketCache.db == db and marketCache.version == (History.version or 0)
        and marketCache.today == today then
        return marketCache.rows
    end
    for itemID in pairs(db.prices.items) do
        local s = History.Stats(db, itemID, today)
        if s then
            s.itemID = itemID
            rows[#rows + 1] = s
        end
    end
    table.sort(rows, function(a, b)
        if a.lastDay ~= b.lastDay then return a.lastDay > b.lastDay end
        if a.days ~= b.days then return a.days > b.days end
        return a.itemID < b.itemID
    end)
    marketCache = { db = db, version = History.version or 0, today = today, rows = rows }
    return rows
end

-- Recorded account gold goal; historical pace is a scenario, not a forecast.
function History.Goal(total, goal, change, days)
    local function finite(n) return type(n) == "number" and n == n and math.abs(n) < math.huge end
    if not finite(total) or total < 0 or not finite(goal) or goal <= 0 then return nil end
    local left = math.max(0, goal - total)
    local pct = math.floor(math.min(1, total / goal) * 100)
    if left == 0 then return pct, 0, 0 end
    local perDay = finite(change) and finite(days) and days > 0 and change / days or 0
    local eta = perDay > 0 and math.ceil(left / perDay) or nil
    return pct, left, finite(eta) and eta or nil
end
