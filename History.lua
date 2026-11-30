-- FIREForever - History: daily price lows per item and daily gold per character.
-- Copyright (C) 2026 tkbiccay
-- This program is free software: you can redistribute it and/or modify it under the
-- terms of the GNU General Public License v3 or later. See LICENSE for details.
--
-- Engine code: pure, no WoW API calls. Callers pass the day number (days since epoch).
-- Storage per series: two fixed-size rings, d[slot] = day and v[slot] = value, slot = day % size + 1.
-- Lua 5.1, plain ASCII.

local _, ns = ...
ns = ns or {}

local History = {}
ns.History = History

History.PRICE_DAYS = 30
History.GOLD_DAYS = 90
History.MAX_ITEMS = 750    -- under 1 MB saved at the cap (measured in tests)
History.EVICT_BATCH = 100  -- evict in batches so a big browse is not O(n) per new item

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

-- Price observations: lowest ask seen per item per day (from AH browse results or Auctionator).
function History.RecordPrice(db, itemID, day, copper)
    if type(copper) ~= "number" or copper <= 0 or copper ~= copper or type(day) ~= "number" then
        return false
    end
    local h = db.history
    local s = h.items[itemID]
    local new = not s
    if new then
        if h.count >= History.MAX_ITEMS + History.EVICT_BATCH then
            History.Evict(db, day)
            if h.count >= History.MAX_ITEMS + History.EVICT_BATCH then
                return false -- full of items seen today: keep the history we have
            end
        end
        s = { d = {}, v = {} }
        h.items[itemID] = s
        h.count = h.count + 1
    end
    History.Put(s, History.PRICE_DAYS, day, copper, "min")
    return true
end

-- Drop the least recently seen items until back at MAX_ITEMS. Items seen on `today` are never
-- dropped, so one big browse cannot wipe itself or churn.
function History.Evict(db, today)
    local h, old, n = db.history, {}, 0
    for id, s in pairs(h.items) do
        n = n + 1
        if (s.last or 0) < today then old[#old + 1] = { id, s.last or 0 } end
    end
    table.sort(old, function(a, b)
        if a[2] ~= b[2] then return a[2] < b[2] end
        return a[1] < b[1]
    end)
    local drop = math.min(#old, n - History.MAX_ITEMS)
    for i = 1, drop do
        h.items[old[i][1]] = nil
    end
    h.count = n - math.max(drop, 0)
end

-- Summary of an item's last PRICE_DAYS days, or nil if never seen.
-- { median, min, max, days, last, lastDay, change } ; change = last vs median, in percent.
function History.Stats(db, itemID, today)
    local s = db.history and db.history.items[itemID]
    local pts = History.Points(s, History.PRICE_DAYS, today)
    if #pts == 0 then return nil end
    local vals = {}
    for i, p in ipairs(pts) do vals[i] = p[2] end
    local last, lastDay = pts[#pts][2], pts[#pts][1]
    table.sort(vals)
    local med = median(vals)
    return { median = med, min = vals[1], max = vals[#vals], days = #vals, last = last, lastDay = lastDay,
        change = med > 0 and math.floor((last - med) * 100 / med + 0.5) or 0 }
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

-- Market view rows: stats for every tracked item, most recently seen first.
function History.MarketRows(db, today)
    local rows = {}
    if not (db and db.history) then return rows end
    for itemID in pairs(db.history.items) do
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
    return rows
end
