-- FIREForever - Ledger: purchases and sales, FIFO cost basis, realised P&L.
-- Copyright (C) 2026 tkbiccay
-- This program is free software: you can redistribute it and/or modify it under the
-- terms of the GNU General Public License v3 or later. See LICENSE for details.
--
-- Engine code: pure, no WoW API calls. All money is integer copper.
-- Event: { id, t, kind = "buy"|"sell", item, itemID?, qty, gross, fee? }
--   buy:  gross = total paid for qty.
--   sell: gross = total sale price for qty, fee = AH cut taken from it. Proceeds = gross - fee.
-- A sale only counts toward profit for the units matched to earlier purchases (FIFO). Units sold
-- with no recorded purchase have unknown basis: their proceeds are reported separately, never as
-- profit. Lua 5.1, plain ASCII.

local _, ns = ...
ns = ns or {}

local Ledger = {}
ns.Ledger = Ledger

Ledger.MAX_EVENTS = 5000   -- oldest dropped beyond this (their basis is then unknown)
Ledger.DROP_BATCH = 500

local function int(n) return type(n) == "number" and n == math.floor(n) end

-- Append an event once. Returns true if added, false if already known, nil + reason if invalid.
function Ledger.Add(db, ev)
    local L = db.ledger
    if type(ev) ~= "table" or type(ev.id) ~= "string" then return nil, "no id" end
    if L.ids[ev.id] then return false end
    if ev.kind ~= "buy" and ev.kind ~= "sell" and ev.kind ~= "deposit" then return nil, "bad kind" end
    if type(ev.item) ~= "string" or not int(ev.t) then return nil, "no item or time" end
    if not int(ev.qty) or ev.qty < 1 or not int(ev.gross) or ev.gross < 0 then return nil, "bad qty or amount" end
    if ev.fee ~= nil and (not int(ev.fee) or ev.fee < 0 or ev.fee > ev.gross) then return nil, "bad fee" end
    L.events[#L.events + 1] = { id = ev.id, t = ev.t, kind = ev.kind, item = ev.item, itemID = ev.itemID,
        qty = ev.qty, gross = ev.gross, fee = ev.fee or 0, qtyFrom = ev.qtyFrom,
        deposit = int(ev.deposit) and ev.deposit > 0 and ev.deposit or nil }
    L.ids[ev.id] = true
    local dropped = 0
    if #L.events > Ledger.MAX_EVENTS + Ledger.DROP_BATCH then
        table.sort(L.events, function(a, b)
            if a.t ~= b.t then return a.t < b.t end
            return a.id < b.id
        end)
        local keep = {}
        for i = #L.events - Ledger.MAX_EVENTS + 1, #L.events do keep[#keep + 1] = L.events[i] end
        dropped = #L.events - #keep
        L.events = keep
        -- Ids of events older than the oldest kept one by more than a mail lifetime cannot come back
        -- from the mailbox, so they are pruned; newer ids stay, so a dropped event is never re-imported.
        local limit = keep[1].t - 31 * 86400
        for id in pairs(L.ids) do
            local hour = tonumber(id:match("|(%-?%d+)#%d+$") or id:match("|(%-?%d+)$"))
            if hour and hour * 3600 < limit then L.ids[id] = nil end
        end
    end
    Ledger.lastDropped = dropped -- the adapter logs it
    return true
end

local function ordered(events)
    local list = {}
    for i, e in ipairs(events) do list[i] = e end
    table.sort(list, function(a, b)
        if a.t ~= b.t then return a.t < b.t end
        if a.kind ~= b.kind then return a.kind == "buy" end -- same second: buy before sell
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

-- Pair each sale's refunded deposit with the deposit it repays: same amount, paid before the sale and
-- within REFUND_WINDOW, oldest unpaired first. Only events up to toT are used.
-- Returns refunded[depositId] = true and refundOf[saleId] = depositId.
Ledger.REFUND_WINDOW = 72 * 3600
function Ledger.MatchRefunds(db, toT)
    local open, refunded, refundOf = {}, {}, {}
    for _, e in ipairs(ordered(db.ledger.events)) do
        if toT and e.t > toT then break end
        if e.kind == "deposit" then
            open[#open + 1] = e
        elseif e.kind == "sell" and e.deposit then
            for i, d in ipairs(open) do
                if d.gross == e.deposit and e.t - d.t <= Ledger.REFUND_WINDOW then
                    refunded[d.id], refundOf[e.id] = true, d.id
                    table.remove(open, i)
                    break
                end
            end
        end
    end
    return refunded, refundOf
end

-- Realised results for sales with fromT <= t <= toT (nil = unbounded), using all earlier purchases.
-- Returns { profit, proceeds, cogs, fees, roi, sales, units, unknownUnits, unknownProceeds,
--           buys, spent, items = { [item] = { profit, units, itemID } } }
-- roi is percent of matched cost, nil when no matched cost.
function Ledger.Report(db, fromT, toT)
    local r = { profit = 0, proceeds = 0, cogs = 0, fees = 0, sales = 0, units = 0, unknownUnits = 0,
        unknownProceeds = 0, buys = 0, spent = 0, items = {}, depositsPaid = 0, depositsRefunded = 0,
        netDeposits = 0, unmatchedRefunds = 0 }
    local lots = {}
    local refunded, refundOf = Ledger.MatchRefunds(db, toT)
    for _, e in ipairs(ordered(db.ledger.events)) do
        local inside = (not fromT or e.t >= fromT) and (not toT or e.t <= toT)
        if not toT or e.t <= toT then
            lots[e.item] = lots[e.item] or {}
            if e.kind == "buy" then
                local l = lots[e.item]
                l[#l + 1] = { qty = e.qty, cost = e.gross }
                if inside then r.buys, r.spent = r.buys + 1, r.spent + e.gross end
            elseif e.kind == "deposit" then
                if inside then
                    r.depositsPaid = r.depositsPaid + e.gross
                    if not refunded[e.id] then r.netDeposits = r.netDeposits + e.gross end
                end
            else
                local proceeds = e.gross - e.fee
                local matched, cost = consume(lots[e.item], e.qty)
                if inside and e.deposit then
                    if refundOf[e.id] then
                        r.depositsRefunded = r.depositsRefunded + e.deposit
                    else
                        r.unmatchedRefunds = r.unmatchedRefunds + e.deposit
                    end
                end
                if inside then
                    local known = (matched == e.qty) and proceeds or math.floor(proceeds * matched / e.qty)
                    r.sales, r.fees = r.sales + 1, r.fees + e.fee
                    r.units, r.unknownUnits = r.units + matched, r.unknownUnits + (e.qty - matched)
                    r.unknownProceeds = r.unknownProceeds + (proceeds - known)
                    if matched > 0 then
                        r.proceeds, r.cogs, r.profit = r.proceeds + known, r.cogs + cost, r.profit + known - cost
                        local it = r.items[e.item] or { profit = 0, units = 0, itemID = e.itemID }
                        it.profit, it.units = it.profit + known - cost, it.units + matched
                        r.items[e.item] = it
                    end
                end
            end
        end
    end
    -- Deposits paid in the period and not refunded by toT (lost on expiry or cancel, or still on an open
    -- auction) are a cost. A refund only cancels the one deposit it matches; unmatched refunds (deposits
    -- paid before tracking) are reported, never counted as a gain.
    r.profit = r.profit - r.netDeposits
    r.roi = r.cogs > 0 and math.floor(r.profit * 100 / r.cogs + 0.5) or nil
    return r
end

-- Remove one event by id (a vendor sale bought back). Returns true if it was there. Its id stays known.
function Ledger.Remove(db, id)
    local ev = db.ledger.events
    for i = #ev, 1, -1 do
        if ev[i].id == id then
            table.remove(ev, i)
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

-- Unsold purchase lots per item name, oldest first, after FIFO sales; and the itemID seen per name.
local function openByName(db)
    local lots, ids = {}, {}
    for _, e in ipairs(ordered(db.ledger.events)) do
        lots[e.item] = lots[e.item] or {}
        if e.itemID then ids[e.item] = e.itemID end
        if e.kind == "buy" then
            local l = lots[e.item]
            l[#l + 1] = { qty = e.qty, cost = e.gross }
        elseif e.kind == "sell" then
            consume(lots[e.item], e.qty)
        end
    end
    return lots, ids
end

-- Unsold lots keyed by itemID: { [itemID] = { { qty, cost }, ... } }, oldest first. false when the
-- identity is ambiguous: the itemID was recorded under two names, or under a name also recorded with
-- another itemID (every itemID of such a name is ambiguous). Cost is then withheld. Names never
-- recorded with an itemID are left out.
function Ledger.LotsByID(db)
    local lots = openByName(db)
    local idsOf, namesOf = {}, {}
    for _, e in ipairs(db.ledger.events) do
        if e.itemID then
            idsOf[e.item] = idsOf[e.item] or {}
            idsOf[e.item][e.itemID] = true
            namesOf[e.itemID] = namesOf[e.itemID] or {}
            namesOf[e.itemID][e.item] = true
        end
    end
    local ambiguous = {}
    for _, set in pairs(idsOf) do
        local n = 0
        for _ in pairs(set) do n = n + 1 end
        if n > 1 then
            for id in pairs(set) do ambiguous[id] = true end
        end
    end
    local out = {}
    for id, names in pairs(namesOf) do
        local n, only = 0, nil
        for name in pairs(names) do n, only = n + 1, name end
        if n > 1 or ambiguous[id] then
            out[id] = false
        elseif lots[only] and lots[only][1] then
            out[id] = lots[only]
        end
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

-- What you still hold from recorded purchases: { item, itemID, qty, cost } per item, biggest cost first.
function Ledger.OpenLots(db)
    local lots, ids = openByName(db)
    local out = {}
    for item, l in pairs(lots) do
        local qty, cost = 0, 0
        for _, lot in ipairs(l) do qty, cost = qty + lot.qty, cost + lot.cost end
        if qty > 0 then out[#out + 1] = { item = item, itemID = ids[item], qty = qty, cost = cost } end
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
