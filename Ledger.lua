-- FIREForever - Ledger: purchases and sales, FIFO cost basis, realised P&L.
-- Copyright (C) 2026 tkbiccay
-- This program is free software: you can redistribute it and/or modify it under the
-- terms of the GNU General Public License v3 or later. See LICENSE for details.
--
-- Engine code: pure, no WoW API calls. All money is integer copper.
-- Event: { id, t, n, kind = "buy"|"sell"|"deposit", item, itemID?, qty, gross, fee?, deposit?, arrived?, void?,
--   inferred? }
--   buy:     gross = total paid for qty.
--   sell:    gross = total sale price, fee = AH cut (nil = unknown: the sale is unresolved, never profit),
--            deposit = deposit refunded with it, arrived = when its invoice mail arrived.
--   deposit: gross = deposit paid when posting.
--   n = insertion order (same-second ties); void = why the event no longer counts (kept as history).
-- Identity: one reducer for every report. An event's key is its itemID; a name-only event takes the one
-- itemID recorded for that name, or "name:<item>" if none; a name with several itemIDs has no key (unknown
-- basis, never guessed). Sales match purchases of the same key, first in first out; unmatched units have
-- unknown basis and are reported apart, never as profit.
-- Deposits are cash: paid when posting, refunded when a sale's invoice arrives. A refund counts only against
-- deposits paid within REFUND_WINDOW before it, pooled (no auction identity exists, so none is claimed); any
-- excess (a post from before tracking) is reported as unmatched, never a gain. Events from indirect evidence
-- (inferred = true: vendor sales, deposits) are reported apart from confirmed invoices. Lua 5.1, plain ASCII.

local _, ns = ...
ns = ns or {}

local Ledger = {}
ns.Ledger = Ledger

Ledger.MAX_EVENTS = 5000   -- beyond this the oldest are folded into a checkpoint (Ledger.Compact)
Ledger.DROP_BATCH = 500
Ledger.REFUND_WINDOW = 28 * 3600 -- longest auction (24 h) + mail delay + slack
Ledger.CRAFT_WINDOW = 3600 -- invoice times are hour-rounded (and a sale's assumes a 1-hour mail delay)

local function int(n) return type(n) == "number" and n == math.floor(n) and n > -2 ^ 53 and n < 2 ^ 53 end

-- One total order for events and refunds: time, then kind, then record order (a missing n counts as 0), then
-- id. Every key is total, so the order is the same however the list was built (and after a checkpoint).
-- A craft (1.5) uses what was bought before it at the same second and comes before deposits and sales.
local RANK = { buy = 1, craft = 1.5, deposit = 2, sell = 3, refund = 4 }
local function earlier(a, b)
    if a.t ~= b.t then return a.t < b.t end
    local ra, rb = RANK[a.kind] or 5, RANK[b.kind] or 5
    if ra ~= rb then return ra < rb end
    local na, nb = tonumber(a.n) or 0, tonumber(b.n) or 0
    if na ~= nb then return na < nb end
    return a.id < b.id
end

local function ordered(events)
    local list = {}
    for _, e in ipairs(events) do list[#list + 1] = e end
    table.sort(list, earlier)
    return list
end

-- When a lot certainly existed: its `before` (a purchase read from the mail at a known second, or a craft's
-- output), else its hour-rounded time plus CRAFT_WINDOW.
local function certainBy(lot) return lot.before or (lot.t or 0) + Ledger.CRAFT_WINDOW end

-- Take up to qty units from an item's FIFO lots. Returns matched units (with a known cost) and their exact cost,
-- and p = { taken, craftUnits, craftCost, loose }: taken counts every unit removed, including units of a partial
-- lot (cost not fully known: never counted as known basis, never assumed free); craftUnits/craftCost the known
-- units whose basis is provisional (from a craft, or a lot whose order around a craft is uncertain: ambig);
-- loose = a lot not certainly bought by `upto` (a craft's time) was used.
local function consume(lots, qty, upto)
    local matched, cost = 0, 0
    local p = { taken = 0, craftUnits = 0, craftCost = 0, loose = false }
    while qty > 0 and lots[1] do
        local lot = lots[1]
        local take = math.min(qty, lot.qty)
        local part = (take == lot.qty) and lot.cost or math.floor(lot.cost * take / lot.qty)
        if not lot.partial then
            matched, cost = matched + take, cost + part
            if lot.craft or lot.ambig then p.craftUnits, p.craftCost = p.craftUnits + take, p.craftCost + part end
        end
        if upto and certainBy(lot) > upto then p.loose = true end
        p.taken, qty = p.taken + take, qty - take
        lot.qty, lot.cost = lot.qty - take, lot.cost - part
        if lot.qty == 0 then table.remove(lots, 1) end
    end
    return matched, cost, p
end

-- The key function over all events and the checkpoint; also idsOf[name] = { [itemID] = true }.
local function identity(L)
    local idsOf = {}
    local function note(name, id)
        idsOf[name] = idsOf[name] or {}
        idsOf[name][id] = true
    end
    if type(L.base) == "table" and type(L.base.names) == "table" then
        for name, set in pairs(L.base.names) do
            if type(set) == "table" then for id in pairs(set) do note(name, id) end end
        end
    end
    for _, e in ipairs(L.events) do
        if e.itemID then note(e.item, e.itemID) end
        for _, r in ipairs(e.kind == "craft" and e.reagents or {}) do note(r.item, r.itemID) end
    end
    return function(e)
        if e.itemID then return e.itemID end
        local n, only = 0, nil
        for id in pairs(idsOf[e.item] or {}) do n, only = n + 1, id end
        if n == 0 then return "name:" .. e.item end
        if n == 1 then return only end
        return nil
    end, idsOf
end

-- A refund is cash received when the sale's invoice mail arrived: its arrival hour as observed from the mail's
-- age (rounded to the hour, so approximate); old entries without one: the sale time plus the assumed mail delay.
-- It is an item of its own in the time order.
Ledger.MAIL_DELAY = 3600
local function refundOf(e)
    return { kind = "refund", t = e.arrived or (e.t + Ledger.MAIL_DELAY), id = e.id .. "~", n = e.n,
        gross = e.deposit }
end

-- Inferred: worked out from indirect evidence, not an invoice. Vendor sales and deposits always are, including
-- those saved before the flag existed.
local function inferred(e)
    return e.inferred or e.kind == "deposit" or (type(e.id) == "string" and e.id:match("^vendor") ~= nil)
end
Ledger.IsInferred = inferred

-- The checkpoint as saved, checked field by field (every value replay reads, and that lots, deposits and refunds
-- are on the right side of its time). Returns base, or nil and status: "damaged" (present but unusable: it is
-- kept, never folded over, and results that depend on it are incomplete) or nil (none).
local function pos(n) return int(n) and n > 0 end
-- A list 1..n with no holes, every entry passing ok.
local function array(t, ok)
    if type(t) ~= "table" then return false end
    local n = 0
    for k in pairs(t) do
        if type(k) ~= "number" or k < 1 or k ~= math.floor(k) then return false end
        n = n + 1
    end
    for i = 1, n do if t[i] == nil then return false end end
    for _, v in ipairs(t) do if not ok(v) then return false end end
    return true
end

local function checkpoint(L)
    local b = L.base
    if b == nil then return nil end
    if type(b) ~= "table" or not int(b.t) or type(b.lots) ~= "table" then return nil, "damaged" end
    local function lotOK(lot)
        return type(lot) == "table" and pos(lot.qty) and int(lot.cost) and lot.cost >= 0
            and (lot.t == nil or (int(lot.t) and lot.t <= b.t)) and (lot.n == nil or int(lot.n))
            and (lot.partial == nil or lot.partial == true) and (lot.craft == nil or lot.craft == true)
            and (lot.exact == nil or lot.exact == true) and (lot.ambig == nil or lot.ambig == true)
            and (lot.before == nil or int(lot.before))
    end
    for k, l in pairs(b.lots) do
        if (type(k) ~= "number" and type(k) ~= "string") or not array(l, lotOK) then return nil, "damaged" end
    end
    if not array(b.deposits, function(d)
        return type(d) == "table" and int(d.t) and d.t <= b.t and pos(d.left)
    end) then return nil, "damaged" end
    if b.pending ~= nil and not array(b.pending, function(r)
        return type(r) == "table" and int(r.t) and r.t > b.t and pos(r.gross) and type(r.id) == "string"
            and (r.n == nil or int(r.n))
    end) then return nil, "damaged" end
    for _, f in ipairs({ "labels", "names", "totals", "guessed", "near", "taint" }) do
        if b[f] ~= nil and type(b[f]) ~= "table" then return nil, "damaged" end
    end
    for _, v in pairs(b.totals or {}) do if not int(v) then return nil, "damaged" end end
    if b.mixed ~= nil and (type(b.mixed) ~= "table" or not int(b.mixed.inferredSales or 0)
        or not int(b.mixed.inferredProfit or 0)) then
        return nil, "damaged"
    end
    for _, f in ipairs({ "near", "taint" }) do
        for k, v in pairs(b[f] or {}) do
            if (type(k) ~= "number" and type(k) ~= "string") or not int(v) then return nil, "damaged" end
        end
    end
    for _, v in pairs(b.labels or {}) do if type(v) ~= "string" then return nil, "damaged" end end
    for name, set in pairs(b.names or {}) do
        if type(name) ~= "string" or type(set) ~= "table" then return nil, "damaged" end
        for id in pairs(set) do if not pos(id) then return nil, "damaged" end end
    end
    for _, v in pairs(b.guessed or {}) do
        if v ~= false and not pos(v) and type(v) ~= "string" then return nil, "damaged" end
    end
    if b.lost ~= nil and (not int(b.lost) or b.lost < 0) then return nil, "damaged" end
    return b
end

-- Everything in time order: counted events, their refunds and refunds the checkpoint still owes. Late events
-- (dated at or before the checkpoint) are kept apart in L.late and never replayed.
local function stream(L)
    local list = {}
    for _, e in ipairs(L.events) do
        if not e.void then
            list[#list + 1] = e
            if e.kind == "sell" and e.deposit then list[#list + 1] = refundOf(e) end
        end
    end
    local base = checkpoint(L) or {}
    for _, r in ipairs(base.pending or {}) do
        list[#list + 1] = { kind = "refund", t = r.t, id = r.id, n = r.n, gross = r.gross }
    end
    table.sort(list, earlier)
    return list
end

-- Replay the stream (up to toT) on the checkpoint state. each(e, x) sees every item in time order: for a sale
-- x = { matched, cost, keyless }, for a refund x = { counted }.
-- Returns state { lots = { [key] = { { qty, cost, t, n } } }, labels, deposits = { { t, left } }, unsure }:
-- unsure = the checkpoint's basis no longer fits what is known now (an identity changed since it was made).
-- list: the items to replay (default: the whole stream); crafts are always looked up in the whole stream, so a
-- sale folded into a checkpoint still sees a craft that stays after it.
local function fold(L, toT, each, key, list)
    key = key or identity(L)
    -- near[key]: sales of that item dated up to this time are near a craft that used it (their order is uncertain
    -- at hour precision); taint[key]: purchases up to this time may be what an uncertain craft used (ambig lots).
    local s = { lots = {}, labels = {}, deposits = {}, near = {}, taint = {} }
    local base = checkpoint(L) or {}
    for _, f in ipairs({ "near", "taint" }) do for k, v in pairs(base[f] or {}) do s[f][k] = v end end
    for k, l in pairs(base.lots or {}) do
        local name = type(k) == "string" and k:match("^name:(.*)$")
        local k2 = k
        if name then -- name-only lots: join the itemID now known for the name; withheld if it became ambiguous
            k2 = key({ item = name })
            if k2 == nil then s.unsure = true end
        end
        if k2 ~= nil then
            local dest = s.lots[k2] or {}
            s.lots[k2] = dest
            local merge = #dest > 0
            for _, lot in ipairs(l) do
                dest[#dest + 1] = { qty = lot.qty, cost = lot.cost, t = lot.t or base.t, n = lot.n or 0,
                    partial = lot.partial, craft = lot.craft, ambig = lot.ambig, before = lot.before }
            end
            if merge then
                table.sort(dest, function(x, y)
                    if x.t ~= y.t then return x.t < y.t end
                    return x.n < y.n
                end)
            end
            s.labels[k2] = (base.labels or {})[k] or name
        end
    end
    -- Name-only events folded under a key: if the name is now ambiguous, or was matched to another itemID than it
-- maps to now, the folded basis is unsure (a name first seen without any itemID may later learn one: fine).
    for name, was in pairs(base.guessed or {}) do
        local now = key({ item = name })
        if now == nil or (type(was) == "number" and now ~= was) then s.unsure = true end
    end
    for _, d in ipairs(base.deposits or {}) do s.deposits[#s.deposits + 1] = { t = d.t, left = d.left } end
    local W2 = 2 * Ledger.CRAFT_WINDOW
    local events = list or stream(L)
    local crafts = {} -- reagent key -> craft times, to see sales dated near a craft (before or after it)
    for _, e in ipairs(list and stream(L) or events) do
        if e.kind == "craft" then
            for _, r in ipairs(e.reagents or {}) do
                local rk = key(r)
                if rk ~= nil then crafts[rk] = crafts[rk] or {}; crafts[rk][#crafts[rk] + 1] = e.at or e.t end
            end
        end
    end
    local function nearCraft(k, t)
        if s.near[k] and t <= s.near[k] then return true end
        for _, at in ipairs(crafts[k] or {}) do if t >= at - W2 and t <= at + W2 then return true end end
        return false
    end
    for _, e in ipairs(events) do
        if toT and e.t > toT then break end
        local x = {}
        if e.kind == "buy" then
            local k = key(e)
            if k ~= nil then
                s.lots[k] = s.lots[k] or {}
                s.lots[k][#s.lots[k] + 1] = { qty = e.qty, cost = e.gross, t = e.t, n = e.n or 0,
                    before = math.min(e.seen or e.t + Ledger.CRAFT_WINDOW, e.t + Ledger.CRAFT_WINDOW),
                    ambig = (s.taint[k] and e.t <= s.taint[k]) or nil }
                s.labels[k] = e.item
            end
            x.keyless = k == nil
        elseif e.kind == "sell" then
            local k = key(e)
            x.matched, x.cost, x.craftUnits, x.craftCost = 0, 0, 0, 0
            if k ~= nil and s.lots[k] then
                local p
                x.matched, x.cost, p = consume(s.lots[k], e.qty)
                x.craftUnits, x.craftCost = p.craftUnits, p.craftCost
                if nearCraft(k, e.t) then x.craftUnits, x.craftCost = x.matched, x.cost end -- order uncertain
            end
            x.keyless = k == nil
        elseif e.kind == "craft" then
            -- Reagents leave their lots (FIFO, like a sale); the output becomes a lot costing what the reagents
            -- with a recorded purchase cost. Reagents without one (farmed, older) count at no cost: x.unmatched.
            -- The output's basis is partial (unknown, never a known cost) when any reagent had no known cost or a
            -- purchase it used may have happened after the craft (an hour-rounded invoice without seen-time
            -- evidence dated within CRAFT_WINDOW before it). Every crafted lot is provisional (craft = true).
            local at = e.at or e.t
            x.cost, x.unmatched, x.loose = 0, 0, false
            for _, r in ipairs(e.reagents) do
                local rk = key(r)
                local m, c, p = 0, 0, nil
                if rk ~= nil and s.lots[rk] then m, c, p = consume(s.lots[rk], r.qty, at) end
                x.cost, x.unmatched = x.cost + c, x.unmatched + r.qty - m
                local unsure = p == nil or p.loose or p.taken < r.qty
                x.loose = x.loose or (p ~= nil and p.loose)
                if rk ~= nil then
                    s.near[rk] = math.max(s.near[rk] or at, at + W2)
                    -- Which units this craft used is uncertain (a purchase not certainly before it, or one not yet
                    -- recorded): every lot of that reagent, held now or bought soon, has an uncertain basis.
                    if unsure then
                        s.taint[rk] = math.max(s.taint[rk] or at, at + W2)
                        for _, lot in ipairs(s.lots[rk] or {}) do lot.ambig = true end
                    end
                end
            end
            local k = key(e)
            if k ~= nil then
                s.lots[k] = s.lots[k] or {}
                -- dated when it was made (to the second: exact), so a later craft can tell it was there
                s.lots[k][#s.lots[k] + 1] = { qty = e.qty, cost = x.cost, t = at, n = e.n or 0, craft = true,
                    before = at, partial = (x.unmatched > 0 or x.loose) or nil }
                s.labels[k] = e.item
            end
        elseif e.kind == "deposit" then
            s.deposits[#s.deposits + 1] = { t = e.t, left = e.gross }
        else -- refund: oldest outstanding deposits paid within the window first (pooled cash, no identity)
            local want, i = e.gross, 1
            while want > 0 and s.deposits[i] do
                local d = s.deposits[i]
                if e.t - d.t <= Ledger.REFUND_WINDOW and d.t <= e.t then
                    local take = math.min(want, d.left)
                    d.left, want = d.left - take, want - take
                end
                if d.left == 0 then table.remove(s.deposits, i) else i = i + 1 end
            end
            x.counted = e.gross - want
        end
        if each then each(e, x) end
    end
    return s
end

local TOTALS = { "profit", "proceeds", "cogs", "fees", "sales", "units", "unknownUnits", "unknownProceeds",
    "unresolvedSales", "inferredSales", "inferredProfit", "buys", "spent", "depositsPaid", "depositsRefunded",
    "unmatchedRefunds", "inferredDeposits", "crafts", "craftsUnmatched", "provisionalSales", "provisionalProfit" }

local function newTotals()
    local r = { items = {} }
    for _, k in ipairs(TOTALS) do r[k] = 0 end
    return r
end

-- Add one item of the stream to the totals r (profit here is before deposits).
local function accumulate(r, e, x)
    if e.kind == "craft" then -- not income: the cost moves to the output and counts when it sells
        r.crafts = r.crafts + 1
        if x.unmatched > 0 or x.loose then r.craftsUnmatched = r.craftsUnmatched + 1 end
        return
    end
    if e.kind == "buy" then
        r.buys, r.spent = r.buys + 1, r.spent + e.gross
    elseif e.kind == "deposit" then
        r.depositsPaid = r.depositsPaid + e.gross
        r.inferredDeposits = r.inferredDeposits + e.gross
    elseif e.kind == "refund" then
        r.depositsRefunded = r.depositsRefunded + x.counted
        r.unmatchedRefunds = r.unmatchedRefunds + e.gross - x.counted
    else
        r.sales = r.sales + 1
        if e.fee == nil then -- AH cut unknown: proceeds unknown, the sale is unresolved
            r.unresolvedSales, r.unknownUnits = r.unresolvedSales + 1, r.unknownUnits + e.qty
            return
        end
        local proceeds = e.gross - e.fee
        local m = x.matched
        local known = (m == e.qty) and proceeds or math.floor(proceeds * m / e.qty)
        r.fees = r.fees + e.fee
        r.units, r.unknownUnits = r.units + m, r.unknownUnits + (e.qty - m)
        r.unknownProceeds = r.unknownProceeds + (proceeds - known)
        if m > 0 then
            r.proceeds, r.cogs, r.profit = r.proceeds + known, r.cogs + x.cost, r.profit + known - x.cost
            if inferred(e) then
                r.inferredSales, r.inferredProfit = r.inferredSales + 1, r.inferredProfit + known - x.cost
            elseif (x.craftUnits or 0) > 0 then -- basis from a recorded craft: provisional, not confirmed
                local part = math.floor(proceeds * x.craftUnits / e.qty)
                -- counted apart from vendor sales worked out from bags (inferred), but kept out of confirmed profit
                r.provisionalSales = r.provisionalSales + 1
                r.provisionalProfit = r.provisionalProfit + part - x.craftCost
                r.inferredProfit = r.inferredProfit + part - x.craftCost
            end
            local it = r.items[e.item] or { profit = 0, units = 0, itemID = e.itemID }
            it.profit, it.units = it.profit + known - x.cost, it.units + m
            r.items[e.item] = it
        end
    end
end

-- Append an event once. Returns true if added, false if already known, nil + reason if invalid.
-- inferred = true marks an event worked out from indirect evidence: reported apart.
-- An event dated at or before the checkpoint (a late invoice) cannot be replayed in order: it is kept in
-- L.late, never counted, and reported as such; its id is known, so it is not imported again.
-- A stored event is usable for replay: the same rules Add enforces, on what Add stores (time may be the seen time,
-- craft carries at and its copied reagents, a void reason may be set). Pure.
local KINDS = { buy = true, sell = true, deposit = true, craft = true }
function Ledger.StoredOK(e)
    if type(e) ~= "table" or type(e.id) ~= "string" or not KINDS[e.kind] or type(e.item) ~= "string" then
        return false
    end
    if not int(e.t) or not pos(e.qty) or not int(e.gross) or e.gross < 0 then return false end
    if e.n ~= nil and not int(e.n) then return false end
    if e.itemID ~= nil and not pos(e.itemID) then return false end
    if e.fee ~= nil and (not int(e.fee) or e.fee < 0 or e.fee > e.gross) then return false end
    if e.deposit ~= nil and not pos(e.deposit) then return false end
    if e.seen ~= nil and (not int(e.seen) or e.kind ~= "buy") then return false end
    if e.arrived ~= nil and (not int(e.arrived) or e.arrived < e.t) then return false end
    if e.void ~= nil and type(e.void) ~= "string" then return false end
    if e.inferred ~= nil and e.inferred ~= true then return false end
    if e.kind == "craft" then
        if not pos(e.itemID) or e.gross ~= 0 or (e.at ~= nil and (not int(e.at) or e.at > e.t)) then return false end
        if not array(e.reagents, function(r)
            return type(r) == "table" and type(r.item) == "string" and pos(r.itemID) and pos(r.qty)
        end) or #e.reagents == 0 then return false end
    elseif e.reagents ~= nil or e.at ~= nil then
        return false
    end
    return true
end

-- On load: every saved event list becomes dense and holds only usable events. Damaged entries are moved,
-- untouched, to L.damaged (never replayed, never lost); their ids are released so a clean copy can be
-- recorded again. Reports stay marked incomplete while L.damaged holds anything. Returns how many were moved.
function Ledger.Sanitize(L)
    local moved, released = 0, {}
    local function aside(from, key, e)
        L.damaged = type(L.damaged) == "table" and L.damaged or {}
        L.damaged[#L.damaged + 1] = { from = from, key = tostring(key), event = e }
        moved = moved + 1
    end
    -- ids: a damaged set is kept aside and rebuilt from the events kept below (dedup evidence of folded events is
    -- lost with it: history is marked incomplete by the damaged entry).
    if type(L.ids) ~= "table" then
        if L.ids ~= nil then
            aside("ids", "ids", L.ids)
        elseif L.base ~= nil then -- history was folded: the dedup evidence for it is gone
            aside("ids", "ids", "missing")
        end
        L.ids = {}
    else -- every entry must be a string id set to true; anything else is set aside
        for k, v in pairs(L.ids) do
            if type(k) ~= "string" or v ~= true then
                aside("ids", k, v)
                L.ids[k] = nil
            end
        end
    end
    local seen = {}
    for _, f in ipairs({ "events", "late" }) do
        local list = L[f]
        if list ~= nil then
            local nums, others, clean = {}, {}, {}
            if type(list) == "table" then
                for k in pairs(list) do
                    if type(k) == "number" then nums[#nums + 1] = k else others[#others + 1] = k end
                end
                table.sort(nums)
            else
                aside(f, f, list)
                list = {}
            end
            for _, k in ipairs(nums) do
                local e = list[k]
                if Ledger.StoredOK(e) and not seen[e.id] then
                    if e.kind == "craft" and e.at == nil then e.at = e.t end -- older valid record: same moment
                    seen[e.id] = true
                    clean[#clean + 1] = e
                else -- damaged, or a second copy of an id already kept: never replayed twice
                    aside(f, k, e)
                    if type(e) == "table" and type(e.id) == "string" then released[e.id] = true end
                end
            end
            for _, k in ipairs(others) do
                aside(f, k, list[k])
                if type(list[k]) == "table" and type(list[k].id) == "string" then released[list[k].id] = true end
            end
            L[f] = clean
        else
            L[f] = f == "events" and {} or nil
        end
    end
    -- Every kept event is known; an id set aside is released (a clean copy may be recorded again) only if no kept
    -- event claims it.
    for id in pairs(seen) do L.ids[id] = true end
    for id in pairs(released) do if not seen[id] then L.ids[id] = nil end end
    return moved
end

function Ledger.Add(db, ev)
    local L = db.ledger
    if type(ev) ~= "table" or type(ev.id) ~= "string" then return nil, "no id" end
    if L.ids[ev.id] then return false end
    if ev.kind ~= "buy" and ev.kind ~= "sell" and ev.kind ~= "deposit" and ev.kind ~= "craft" then
        return nil, "bad kind"
    end
    local reagents
    if ev.kind == "craft" then -- output: item, itemID, qty; gross 0; reagents: { { item, itemID, qty } }
        if not int(ev.itemID) or ev.itemID < 1 or ev.gross ~= 0 then return nil, "bad craft" end
        if not array(ev.reagents, function(r)
            return type(r) == "table" and type(r.item) == "string" and pos(r.itemID) and pos(r.qty)
        end) or #ev.reagents == 0 then return nil, "bad reagents" end
        reagents = {}
        for i, r in ipairs(ev.reagents) do reagents[i] = { item = r.item, itemID = r.itemID, qty = r.qty } end
    end
    if ev.seen ~= nil and (not int(ev.seen) or ev.kind ~= "buy") then return nil, "bad seen time" end
    if type(ev.item) ~= "string" or not int(ev.t) then return nil, "no item or time" end
    if not int(ev.qty) or ev.qty < 1 or not int(ev.gross) or ev.gross < 0 then return nil, "bad qty or amount" end
    if ev.fee ~= nil and (not int(ev.fee) or ev.fee < 0 or ev.fee > ev.gross) then return nil, "bad fee" end
    if ev.deposit ~= nil and (not int(ev.deposit) or ev.deposit < 0) then return nil, "bad deposit" end
    if ev.itemID ~= nil and (not int(ev.itemID) or ev.itemID < 1) then return nil, "bad item id" end
    if ev.arrived ~= nil and (not int(ev.arrived) or ev.arrived < ev.t) then return nil, "bad arrival" end
    L.n = (int(L.n) and L.n or #L.events) + 1
    local fee = ev.fee -- nil on a sale: AH cut unknown
    if ev.kind ~= "sell" then fee = 0 end
    -- Chronology across precisions: invoices are dated to the hour, crafts to the second. A purchase seen (read
    -- from the mail) at a known second happened no later than that: its time is the earlier of the two, and only
    -- that is evidence it came before a craft. A craft is replayed when it happened; a purchase it may have used
    -- that is not certainly earlier makes its output's basis partial and the reagent's lots provisional, and any
    -- sale of a reagent dated within two windows of a craft is provisional (its order is uncertain). Fold.
    local t, at = ev.t, nil
    if ev.kind == "buy" and ev.seen and ev.seen < t then t = ev.seen end
    if ev.kind == "craft" then at = ev.t end
    local e = { id = ev.id, t = t, at = at, seen = ev.seen, n = L.n, kind = ev.kind, item = ev.item, itemID = ev.itemID,
        qty = ev.qty, gross = ev.gross, fee = fee, qtyFrom = ev.qtyFrom, inferred = ev.inferred and true or nil,
        deposit = ev.deposit and ev.deposit > 0 and ev.deposit or nil, arrived = ev.arrived, reagents = reagents }
    L.ids[ev.id] = true
    Ledger.lastDropped = 0
    local base = checkpoint(L)
    -- Late: the trade, or the refund it brings, would land at or before the checkpoint.
    if base and (e.t <= base.t or (e.kind == "sell" and e.deposit and refundOf(e).t <= base.t)) then
        L.late = type(L.late) == "table" and L.late or {}
        L.late[#L.late + 1] = e
        return true, "late"
    end
    L.events[#L.events + 1] = e
    -- Compact when over the cap; if a compaction could not move the cut (recent sales are kept unfolded), try
    -- again only after another DROP_BATCH events, not on every new one.
    if #L.events > Ledger.MAX_EVENTS + Ledger.DROP_BATCH
        and #L.events >= (tonumber(L.compactRetryAt) or 0) then
        if Ledger.Compact(db) == 0 then
            L.compactRetryAt = #L.events + Ledger.DROP_BATCH
        else
            L.compactRetryAt = nil
        end
    end
    return true
end

-- Fold the oldest events into the checkpoint. The cut is a time after the current checkpoint: every item of the
-- stream before it (events and refunds alike) is folded, so the replay order is unchanged and results after
-- the cut are the same as before. A folded sale's refund that arrives after the cut stays pending. The
-- checkpoint keeps open lots (with their order), outstanding deposits (too old to be refunded: lost), the
-- name-to-itemID map, the itemID each name-only event was matched under (guessed), and all-time totals; a
-- checkpoint from 0.21/0.22 had no totals, so all-time results stay marked incomplete (historyIncomplete).
-- A damaged checkpoint is never folded over. Returns how many events were folded.
function Ledger.Compact(db, keep)
    local L = db.ledger
    keep = keep or Ledger.MAX_EVENTS
    local base, status = checkpoint(L)
    if status then return 0 end
    base = base or {}
    local events = ordered(L.events)
    if #events <= keep then return 0 end
    local cutT = events[#events - keep + 1].t
    -- Sales in the last two craft windows stay unfolded: a craft recorded later can still make them provisional.
    local horizon = events[#events].t - 2 * Ledger.CRAFT_WINDOW
    for _, e in ipairs(events) do
        if e.kind == "sell" and not e.void and e.t >= horizon and e.t < cutT then cutT = e.t end
    end
    if base.t and cutT - 1 <= base.t then return 0 end -- the checkpoint only moves forward
    local key, idsOf = identity(L)
    local old, folded = {}, {}
    for _, e in ipairs(stream(L)) do
        if e.t < cutT then old[#old + 1] = e end
    end
    local pending, guessed = {}, {}
    for name, was in pairs(base.guessed or {}) do guessed[name] = was end
    for _, e in ipairs(L.events) do
        if e.t < cutT then
            folded[e] = true
            if not e.void and not e.itemID and e.kind ~= "deposit" then guessed[e.item] = key(e) or false end
            if not e.void and e.kind == "sell" and e.deposit then
                local r = refundOf(e)
                if r.t >= cutT then pending[#pending + 1] = { t = r.t, id = r.id, n = r.n, gross = r.gross } end
            end
        end
    end
    for _, r in ipairs(base.pending or {}) do
        if r.t >= cutT then pending[#pending + 1] = r end
    end
    local totals = newTotals()
    for _, k in ipairs(TOTALS) do totals[k] = tonumber((base.totals or {})[k]) or 0 end
    -- carried forward: the part of the totals from before craft sales were counted apart (see Report)
    local mixed = base.mixed or (base.totals and base.totals.provisionalSales == nil and {
        inferredSales = tonumber(base.totals.inferredSales) or 0, inferredProfit = tonumber(base.totals.inferredProfit)
        or 0 }) or nil
    local s = fold(L, nil, function(e, x) accumulate(totals, e, x) end, key, old)
    totals.items = nil
    local lost = tonumber(base.lost) or 0
    local deposits = {}
    for _, d in ipairs(s.deposits) do
        if cutT - d.t > Ledger.REFUND_WINDOW then lost = lost + d.left else deposits[#deposits + 1] = d end
    end
    local kept = {}
    for _, e in ipairs(L.events) do if not folded[e] then kept[#kept + 1] = e end end
    local count = #L.events - #kept
    local near, taint = {}, {}
    for k, v in pairs(s.near) do if v >= cutT then near[k] = v end end
    for k, v in pairs(s.taint) do if v >= cutT then taint[k] = v end end
    L.base = { t = cutT - 1, lots = s.lots, labels = s.labels, deposits = deposits, names = idsOf,
        near = next(near) and near or nil, taint = next(taint) and taint or nil,
        pending = pending, totals = totals, lost = lost, guessed = guessed, mixed = mixed,
        historyIncomplete = (base.t ~= nil and (base.totals == nil or base.historyIncomplete)) or nil }
    L.events = kept
    -- Ids of events older than the cut by more than a mail lifetime cannot come back from the mailbox, so they
    -- are pruned; newer ids stay, so a folded event is never re-imported.
    local limit = cutT - 31 * 86400
    for id in pairs(L.ids) do
        local hour = type(id) == "string" and tonumber(id:match("|(%-?%d+)#%d+$") or id:match("|(%-?%d+)$"))
        if hour and hour * 3600 < limit then L.ids[id] = nil end
    end
    -- Ids from live events (a craft's cast, a deposit seen at posting) are never offered again once the
    -- session that saw them is over: a folded one older than a day is pruned too (mail ids keep the rule above).
    -- A folded live id younger than that waits in L.liveIds (id -> time) and is pruned by a later compaction.
    L.liveIds = type(L.liveIds) == "table" and L.liveIds or {}
    for e in pairs(folded) do
        if type(e.id) == "string" and not e.id:match("|%-?%d+#%d+$") and not e.id:match("|%-?%d+$") then
            L.liveIds[e.id] = e.t
        end
    end
    for id, t in pairs(L.liveIds) do
        if type(t) ~= "number" or t < cutT - 86400 then
            L.ids[id], L.liveIds[id] = nil, nil
        end
    end
    -- Live ids folded before liveIds existed: no event claims them any more and no expiry was kept, so they are
    -- from older history than any live event still held: pruned.
    local claimed = {}
    for _, list in ipairs({ L.events, L.late or {} }) do
        for _, e in ipairs(list) do claimed[e.id] = true end
    end
    for id in pairs(L.ids) do
        if type(id) == "string" and not claimed[id] and L.liveIds[id] == nil and not id:match("|%-?%d+#%d+$")
            and not id:match("|%-?%d+$") then
            L.ids[id] = nil
        end
    end
    -- Late mails older than a mail lifetime are kept as a count (Report.late still includes them), not as records.
    if type(L.late) == "table" then
        local keepLate = {}
        for _, e in ipairs(L.late) do
            if (tonumber(e.t) or 0) < limit then L.lateDropped = (tonumber(L.lateDropped) or 0) + 1
            else keepLate[#keepLate + 1] = e end
        end
        L.late = keepLate
    end
    Ledger.lastDropped = count -- the adapter logs it
    return count
end

-- Results for items with fromT <= t <= toT (nil = unbounded), using all earlier purchases for cost basis.
-- now (default toT or the newest item) splits outstanding deposits into held (may still be listed) and lost.
-- Returns { profit, proceeds, cogs, fees, roi, sales, units, unknownUnits, unknownProceeds, unresolvedSales,
--   inferredSales, inferredProfit, buys, spent, depositsPaid, depositsRefunded, netDeposits, unmatchedRefunds,
--   inferredDeposits, confirmedProfit, depositsHeld, depositsLost, late, incomplete,
--   items = { [item] = { profit, units, itemID } } }
-- profit = estimated trading result: matched proceeds - matched cost - (deposits paid - refunded in the period,
-- cash basis), including inferred vendor sales and deposits. confirmedProfit = the part from AH invoices only
-- (profit - inferred sales' profit + inferred deposits); refunds are pooled cash, not matched per auction.
-- All time (no fromT) includes the checkpoint's totals. incomplete = a period reaching before the checkpoint, a
-- checkpoint without totals (made by 0.21/0.22), a damaged checkpoint, an identity that changed since the
-- checkpoint, or late events left out. roi is percent of matched cost, nil when no matched cost.
function Ledger.Report(db, fromT, toT, now)
    local r = newTotals()
    local L = db.ledger
    local base, status = checkpoint(L)
    local last = 0
    local s = fold(L, toT, function(e, x)
        last = math.max(last, e.t)
        if not fromT or e.t >= fromT then accumulate(r, e, x) end
    end)
    r.mixedSales, r.mixedProfit = 0, 0
    if base and not fromT and not (toT and toT <= base.t) then
        for _, k in ipairs(TOTALS) do r[k] = r[k] + (tonumber((base.totals or {})[k]) or 0) end
        -- Summaries written before craft sales were counted apart hold both kinds in inferredSales: reported as
        -- mixed, never split by a guess.
        local m = base.mixed or (base.totals and base.totals.provisionalSales == nil and base.totals) or nil
        if m then r.mixedSales, r.mixedProfit = tonumber(m.inferredSales) or 0, tonumber(m.inferredProfit) or 0 end
    end
    now = now or toT or last
    r.depositsHeld, r.depositsLost = 0, base and (tonumber(base.lost) or 0) or 0
    for _, d in ipairs(s.deposits) do
        if now - d.t > Ledger.REFUND_WINDOW then
            r.depositsLost = r.depositsLost + d.left
        else
            r.depositsHeld = r.depositsHeld + d.left
        end
    end
    r.netDeposits = r.depositsPaid - r.depositsRefunded
    r.profit = r.profit - r.netDeposits
    r.confirmedProfit = r.profit - r.inferredProfit + r.inferredDeposits
    r.late = (type(L.late) == "table" and #L.late or 0) + (tonumber(L.lateDropped) or 0)
    -- Settled invoices that could not be recorded (Mail.lua): a sale or purchase may be missing in their period.
    r.unrecorded = 0
    -- A missing sale belongs to its own period; a missing purchase also leaves every later period's cost basis
    -- uncertain (FIFO); an unknown date counts everywhere.
    for _, u in pairs(type(L.unresolved) == "table" and L.unresolved or {}) do
        local ut = type(u) == "table" and tonumber(u.t) or nil
        local buy = type(u) == "table" and u.kind == "buyer"
        if not ut or ((buy or not fromT or ut >= fromT) and (not toT or ut <= toT)) then
            r.unrecorded = r.unrecorded + 1
        end
    end
    r.damaged = type(L.damaged) == "table" and #L.damaged or 0
    local beforeBase = base and ((fromT and fromT <= base.t) or (toT and toT <= base.t)
        or (not fromT and (base.totals == nil or base.historyIncomplete)))
    r.incomplete = (status ~= nil or beforeBase or s.unsure or r.late > 0 or r.damaged > 0
        or r.unrecorded > 0) or nil
    r.roi = r.cogs > 0 and math.floor(r.profit * 100 / r.cogs + 0.5) or nil
    return r
end

-- Stop counting one event (a vendor sale bought back): it stays in history with void = why. Returns true if
-- it was there and counted.
function Ledger.Void(db, id, why)
    for _, e in ipairs(db.ledger.events) do
        if e.id == id and not e.void then
            e.void = why or "void"
            return true
        end
    end
    return false
end

-- A vendor sale or buyback from bag counts and money before and after one change (pure).
-- before/after: { [itemID] = count }; delta: money after - before; price(itemID): vendor price per unit.
-- Returns { itemID, qty, gross, back } when exactly one item changed and money moved by exactly its vendor
-- value the other way (back = true: a buyback), or nil and why. Anything else is not attributed.
function Ledger.MatchVendorSale(before, after, delta, price)
    local id, diff
    local function look(k)
        local d = (after[k] or 0) - (before[k] or 0)
        if d ~= 0 then
            if id and id ~= k then return false end
            id, diff = k, d
        end
        return true
    end
    for k in pairs(before) do if not look(k) then return nil, "several items changed" end end
    for k in pairs(after) do if not look(k) then return nil, "several items changed" end end
    if not id then return nil, "no item changed" end
    local unit = price(id)
    if type(unit) ~= "number" or unit <= 0 then return nil, "no vendor price" end
    local qty = math.abs(diff)
    if diff < 0 and delta == unit * qty then return { itemID = id, qty = qty, gross = delta } end
    if diff > 0 and delta == -unit * qty then return { itemID = id, qty = qty, gross = -delta, back = true } end
    return nil, "money does not match"
end

-- Unsold lots keyed by itemID: { [itemID] = { { qty, cost }, ... } }, oldest first, from the same reducer as
-- Report. false when the itemID shares a name with another itemID (name-only sales of that name have unknown
-- identity, so its cost is withheld). Items recorded only by name are left out.
function Ledger.LotsByID(db)
    local s = fold(db.ledger, nil)
    local _, idsOf = identity(db.ledger)
    local out = {}
    for k, l in pairs(s.lots) do
        if type(k) == "number" and l[1] then out[k] = l end
    end
    for _, set in pairs(idsOf) do
        local n = 0
        for _ in pairs(set) do n = n + 1 end
        if n > 1 then for id in pairs(set) do out[id] = false end end
    end
    return out
end

-- Exact cost of the next qty units sold from these lots under FIFO, and how many units that covers
-- (fewer than qty when fewer are recorded). nil if none. Does not change `lots`.
function Ledger.Basis(lots, qty)
    if type(lots) ~= "table" or not lots[1] or type(qty) ~= "number" or qty < 1 then return nil end
    local copy = {}
    for i, l in ipairs(lots) do copy[i] = { qty = l.qty, cost = l.cost, partial = l.partial, craft = l.craft } end
    local matched, cost = consume(copy, qty)
    if matched == 0 then return nil end
    return cost, matched
end

-- Recorded purchases not yet matched to a recorded sale: { item, itemID, qty, cost } per item, biggest cost
-- first. Not proof the stock is in your bags (it may have been used, mailed or sold untracked).
function Ledger.OpenLots(db)
    local s = fold(db.ledger, nil)
    local out = {}
    for k, l in pairs(s.lots) do
        local qty, cost, partial = 0, 0, nil
        for _, lot in ipairs(l) do
            qty, cost = qty + lot.qty, cost + lot.cost
            if lot.partial then partial = true end
        end
        if qty > 0 then -- partial: part of this cost is unknown (a craft whose reagents were not all bought)
            out[#out + 1] = { item = s.labels[k] or tostring(k), itemID = type(k) == "number" and k or nil,
                qty = qty, cost = cost, partial = partial }
        end
    end
    table.sort(out, function(a, b)
        if a.cost ~= b.cost then return a.cost > b.cost end
        return a.item < b.item
    end)
    return out
end

-- Most recent events first, for the transactions list.
function Ledger.Recent(db, limit)
    local list = ordered(db.ledger.events)
    local out = {}
    for i = #list, math.max(1, #list - (limit or 200) + 1), -1 do out[#out + 1] = list[i] end
    return out
end
