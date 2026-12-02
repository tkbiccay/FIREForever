-- FIREForever - Ledger: purchases and sales, FIFO cost basis, realised P&L.
-- Copyright (C) 2026 tkbiccay
-- This program is free software: you can redistribute it and/or modify it under the
-- terms of the GNU General Public License v3 or later. See LICENSE for details.
--
-- Engine code: pure, no WoW API calls. All money is integer copper.
-- Event: { id, t, n, kind = "buy"|"sell"|"deposit", item, itemID?, qty, gross, fee?, deposit?, arrived?, void? }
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
-- deposits paid within REFUND_WINDOW before it (no identity is claimed); any excess (a post from before
-- tracking) is reported as unmatched, never a gain. Lua 5.1, plain ASCII.

local _, ns = ...
ns = ns or {}

local Ledger = {}
ns.Ledger = Ledger

Ledger.MAX_EVENTS = 5000   -- beyond this the oldest are folded into a checkpoint (open lots, deposits kept)
Ledger.DROP_BATCH = 500
Ledger.REFUND_WINDOW = 28 * 3600 -- longest auction (24 h) + mail delay + slack

local function int(n) return type(n) == "number" and n == math.floor(n) and n > -2 ^ 53 and n < 2 ^ 53 end

local function ordered(events)
    local list = {}
    for _, e in ipairs(events) do list[#list + 1] = e end
    table.sort(list, function(a, b)
        if a.t ~= b.t then return a.t < b.t end
        -- same second: buys first; other kinds by insertion order (a consistent order for table.sort)
        if (a.kind == "buy") ~= (b.kind == "buy") then return a.kind == "buy" end
        if a.n and b.n and a.n ~= b.n then return a.n < b.n end
        return a.id < b.id
    end)
    return list
end

-- Take up to qty units from an item's FIFO lots. Returns matched units and their exact cost.
local function consume(lots, qty)
    local matched, cost = 0, 0
    while qty > 0 and lots[1] do
        local lot = lots[1]
        local take = math.min(qty, lot.qty)
        local part = (take == lot.qty) and lot.cost or math.floor(lot.cost * take / lot.qty)
        matched, cost, qty = matched + take, cost + part, qty - take
        lot.qty, lot.cost = lot.qty - take, lot.cost - part
        if lot.qty == 0 then table.remove(lots, 1) end
    end
    return matched, cost
end

local function copyLots(l)
    local c = {}
    for i, lot in ipairs(l) do c[i] = { qty = lot.qty, cost = lot.cost } end
    return c
end

-- The key function over all events and the checkpoint; also idsOf[name] = { [itemID] = true }.
local function identity(L)
    local idsOf = {}
    local function note(name, id)
        idsOf[name] = idsOf[name] or {}
        idsOf[name][id] = true
    end
    if type(L.base) == "table" and type(L.base.names) == "table" then
        for name, set in pairs(L.base.names) do for id in pairs(set) do note(name, id) end end
    end
    for _, e in ipairs(L.events) do if e.itemID then note(e.item, e.itemID) end end
    return function(e)
        if e.itemID then return e.itemID end
        local n, only = 0, nil
        for id in pairs(idsOf[e.item] or {}) do n, only = n + 1, id end
        if n == 0 then return "name:" .. e.item end
        if n == 1 then return only end
        return nil
    end, idsOf
end

-- Replay events (up to toT) on the checkpoint state, keyed by key (default: identity(L)).
-- each(e, x) sees every counted event in time order; for a
-- sale x = { matched, cost, keyless } and for a refund (kind "refund", t = arrival + 1 h) x = { counted }.
-- Returns state { lots = { [key] = lots }, labels = { [key] = name }, deposits = { { t, left } } }.
local function fold(L, toT, each, key)
    key = key or identity(L)
    local s = { lots = {}, labels = {}, deposits = {} }
    local base = type(L.base) == "table" and L.base or {}
    for k, l in pairs(base.lots or {}) do s.lots[k] = copyLots(l) end
    for k, name in pairs(base.labels or {}) do s.labels[k] = name end
    for i, d in ipairs(base.deposits or {}) do s.deposits[i] = { t = d.t, left = d.left } end
    local list = {}
    for _, e in ipairs(L.events) do
        if not e.void then
            list[#list + 1] = e
            if e.kind == "sell" and e.deposit then
                list[#list + 1] = { kind = "refund", t = (e.arrived or e.t + 3600) + 3600, id = e.id .. "~",
                    n = e.n, gross = e.deposit, sale = e }
            end
        end
    end
    for _, e in ipairs(ordered(list)) do
        if toT and e.t > toT then break end
        local x = {}
        if e.kind == "buy" then
            local k = key(e)
            if k ~= nil then
                s.lots[k] = s.lots[k] or {}
                s.lots[k][#s.lots[k] + 1] = { qty = e.qty, cost = e.gross }
                s.labels[k] = e.item
            end
            x.keyless = k == nil
        elseif e.kind == "sell" then
            local k = key(e)
            x.matched, x.cost = 0, 0
            if k ~= nil and s.lots[k] then x.matched, x.cost = consume(s.lots[k], e.qty) end
            x.keyless = k == nil
        elseif e.kind == "deposit" then
            s.deposits[#s.deposits + 1] = { t = e.t, left = e.gross }
        else -- refund: oldest outstanding deposits paid within the window first
            local want, i = e.gross, 1
            while want > 0 and s.deposits[i] do
                local d = s.deposits[i]
                if e.t - d.t <= Ledger.REFUND_WINDOW then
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

-- Append an event once. Returns true if added, false if already known, nil + reason if invalid.
function Ledger.Add(db, ev)
    local L = db.ledger
    if type(ev) ~= "table" or type(ev.id) ~= "string" then return nil, "no id" end
    if L.ids[ev.id] then return false end
    if ev.kind ~= "buy" and ev.kind ~= "sell" and ev.kind ~= "deposit" then return nil, "bad kind" end
    if type(ev.item) ~= "string" or not int(ev.t) then return nil, "no item or time" end
    if not int(ev.qty) or ev.qty < 1 or not int(ev.gross) or ev.gross < 0 then return nil, "bad qty or amount" end
    if ev.fee ~= nil and (not int(ev.fee) or ev.fee < 0 or ev.fee > ev.gross) then return nil, "bad fee" end
    if ev.deposit ~= nil and (not int(ev.deposit) or ev.deposit < 0) then return nil, "bad deposit" end
    if ev.itemID ~= nil and (not int(ev.itemID) or ev.itemID < 1) then return nil, "bad item id" end
    if ev.arrived ~= nil and not int(ev.arrived) then return nil, "bad arrival" end
    L.n = (int(L.n) and L.n or #L.events) + 1
    local fee = ev.fee -- nil on a sale: AH cut unknown
    if ev.kind ~= "sell" then fee = 0 end
    L.events[#L.events + 1] = { id = ev.id, t = ev.t, n = L.n, kind = ev.kind, item = ev.item, itemID = ev.itemID,
        qty = ev.qty, gross = ev.gross, fee = fee, qtyFrom = ev.qtyFrom,
        deposit = ev.deposit and ev.deposit > 0 and ev.deposit or nil, arrived = ev.arrived }
    L.ids[ev.id] = true
    local dropped = 0
    if #L.events > Ledger.MAX_EVENTS + Ledger.DROP_BATCH then
        -- Fold the oldest into the checkpoint: open lots and outstanding deposits carry on, so later results
        -- keep their cost basis; reports for periods before the checkpoint say they are incomplete.
        local list = ordered(L.events)
        local cut = #list - Ledger.MAX_EVENTS
        local old, keep = {}, {}
        for i, e in ipairs(list) do
            if i <= cut then old[#old + 1] = e else keep[#keep + 1] = e end
        end
        local key, idsOf = identity(L)
        local s = fold({ base = L.base, events = old }, nil, nil, key)
        L.base = { t = old[#old].t, lots = s.lots, labels = s.labels, deposits = s.deposits, names = idsOf }
        dropped, L.events = #old, keep
        -- Ids of events older than the oldest kept one by more than a mail lifetime cannot come back
        -- from the mailbox, so they are pruned; newer ids stay, so a folded event is never re-imported.
        local limit = keep[1].t - 31 * 86400
        for id in pairs(L.ids) do
            local hour = tonumber(id:match("|(%-?%d+)#%d+$") or id:match("|(%-?%d+)$"))
            if hour and hour * 3600 < limit then L.ids[id] = nil end
        end
    end
    Ledger.lastDropped = dropped -- the adapter logs it
    return true
end

-- Results for events with fromT <= t <= toT (nil = unbounded), using all earlier purchases for cost basis.
-- now (default toT or the newest event) splits outstanding deposits into held (may still be listed) and lost.
-- Returns { profit, proceeds, cogs, fees, roi, sales, units, unknownUnits, unknownProceeds, unresolvedSales,
--   buys, spent, depositsPaid, depositsRefunded, netDeposits, unmatchedRefunds, depositsHeld, depositsLost,
--   incomplete, items = { [item] = { profit, units, itemID } } }
-- profit = matched proceeds - matched cost - (deposits paid - refunded in the period, cash basis).
-- roi is percent of matched cost, nil when no matched cost.
function Ledger.Report(db, fromT, toT, now)
    local r = { profit = 0, proceeds = 0, cogs = 0, fees = 0, sales = 0, units = 0, unknownUnits = 0,
        unknownProceeds = 0, unresolvedSales = 0, buys = 0, spent = 0, items = {}, depositsPaid = 0,
        depositsRefunded = 0, unmatchedRefunds = 0 }
    local last = 0
    local s = fold(db.ledger, toT, function(e, x)
        last = math.max(last, e.t)
        if fromT and e.t < fromT then return end
        if e.kind == "buy" then
            r.buys, r.spent = r.buys + 1, r.spent + e.gross
        elseif e.kind == "deposit" then
            r.depositsPaid = r.depositsPaid + e.gross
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
                local it = r.items[e.item] or { profit = 0, units = 0, itemID = e.itemID }
                it.profit, it.units = it.profit + known - x.cost, it.units + m
                r.items[e.item] = it
            end
        end
    end)
    now = now or toT or last
    r.depositsHeld, r.depositsLost = 0, 0
    for _, d in ipairs(s.deposits) do
        if now - d.t > Ledger.REFUND_WINDOW then
            r.depositsLost = r.depositsLost + d.left
        else
            r.depositsHeld = r.depositsHeld + d.left
        end
    end
    r.netDeposits = r.depositsPaid - r.depositsRefunded
    r.profit = r.profit - r.netDeposits
    local base = db.ledger.base
    r.incomplete = type(base) == "table" and type(base.t) == "number" and (not fromT or fromT <= base.t) or nil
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
    for i, l in ipairs(lots) do copy[i] = { qty = l.qty, cost = l.cost } end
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
        local qty, cost = 0, 0
        for _, lot in ipairs(l) do qty, cost = qty + lot.qty, cost + lot.cost end
        if qty > 0 then
            out[#out + 1] = { item = s.labels[k] or tostring(k), itemID = type(k) == "number" and k or nil,
                qty = qty, cost = cost }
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
