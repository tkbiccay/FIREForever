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
Bags.items = {}     -- array of { itemID, count, bound, boundKnown, slots }, one per distinct item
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
                local count, bound, known = 1, false, false
                if hasInfo then
                    local okInfo, info = pcall(C_Container.GetContainerItemInfo, bag, slot)
                    if okInfo and type(info) == "table" then
                        count = tonumber(info.stackCount) or 1
                        bound, known = info.isBound == true, type(info.isBound) == "boolean"
                    end
                end
                local key = id .. (bound and ":b" or known and "" or ":?")
                local e = byID[key]
                if not e then
                    e = { itemID = id, count = 0, bound = bound, boundKnown = known, slots = {} }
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

-- Item counts across the bags for money matching: { [itemID] = count }, or nil if any slot could not be read
-- exactly (financial evidence is all or nothing; Get's display defaults are not used here).
-- bags: optional list of bag IDs (default 0..BAGS).
function Bags.Counts(bags)
    if not (fn(C_Container, "GetContainerNumSlots") and fn(C_Container, "GetContainerItemID")
        and fn(C_Container, "GetContainerItemInfo")) then return nil end
    local c = {}
    local list = bags
    if not list then
        list = {}
        for b = 0, Bags.BAGS do list[#list + 1] = b end
    end
    for _, bag in ipairs(list) do
        local ok, slots = pcall(C_Container.GetContainerNumSlots, bag)
        if not ok or type(slots) ~= "number" or slots < 0 or slots > 200 or slots ~= math.floor(slots) then
            return nil
        end
        for slot = 1, slots do
            local okID, id = pcall(C_Container.GetContainerItemID, bag, slot)
            if not okID or (id ~= nil and (type(id) ~= "number" or id < 1 or id ~= math.floor(id)
                or id >= 2 ^ 31)) then return nil end
            if id then
                local okI, info = pcall(C_Container.GetContainerItemInfo, bag, slot)
                local n = okI and type(info) == "table" and tonumber(info.stackCount)
                if not n or n < 1 or n ~= math.floor(n) or n >= 2 ^ 31 then return nil end
                c[id] = (c[id] or 0) + n
            end
        end
    end
    return c
end

-- Rows for the Sell view: where to sell each item and for how much, biggest total first.
-- Also returns { count, reasons = { why = n } } for items left out because they have no price, and the
-- same for items never offered (Deals.Guard "keep"). Guarded "review" items stay in the rows with
-- where = "review" and the reason: shown, never counted in estimates or handed off.
-- Cached until the bags, settings or item info change, or for at most a minute (prices move).
Bags.SELL_CACHE_SECONDS = 60

-- Protection for an item right now: current keep list and item data (Deals.Guard).
function Bags.GuardFor(itemID, boundKnown, keep)
    keep = keep or (ns.db and ns.db.keep) or {}
    local info = ns.Prices.Class(itemID)
    info.kept, info.boundKnown = keep[itemID] == true, boundKnown
    info.keepUnreadable = ns.db and ns.db.keepUnreadable or nil
    return ns.Deals.Guard(info)
end

-- One bag entry's Sell row (guard "review" or nil), or an unpriced tally. Kept items never get here.
function Bags.AddSellRow(rows, unpriced, e, guard, guardWhy, staleDays, today)
    local ah = not e.bound and ns.Prices.Auction(e.itemID) or nil
    local age = ah and ns.Prices.AuctionAge(e.itemID) or nil
    local vendor = ns.Prices.Vendor(e.itemID)
    -- Hold advice uses our AH-search lows merged with Auctionator's daily lows (both per item: check 10).
    -- The lower price per day is kept, which makes Hold advice conservative.
    local median, recentLow
    local stats = ns.db and ns.db.prices and ns.History.Stats(ns.db, e.itemID, today, ns.AtrDB.Points(e.itemID))
    -- Hold only for stackable goods (gear variants share an itemID but not a price).
    if stats and stats.days >= ns.Flips.MIN_DAYS and ns.Prices.HasVariants(e.itemID) == false then
        median = stats.median
        if today - stats.lastDay <= staleDays then recentLow = stats.last end
    end
    local advice, why = ns.Deals.SellAdvice(e.count, ah, age, vendor, e.bound, staleDays, median, recentLow)
    if guard == "review" then
        advice = { where = "review", why = guardWhy, unit = advice and advice.unit, total = 0, stale = false }
        -- Gear remains Check, never a destructive recommendation. Optional model value is information only.
        if guardWhy == "equipment: check it is not an upgrade" and e.boundKnown == true and ns.Disenchant then
            advice.deEstimate = ns.Disenchant.For(e.itemID, ns.Disenchant.skill)
        end
    end
    if advice then
        advice.itemID, advice.count, advice.slots = e.itemID, e.count, e.slots
        rows[#rows + 1] = advice
    else
        unpriced.count = unpriced.count + 1
        unpriced.reasons[why] = (unpriced.reasons[why] or 0) + 1
    end
end

function Bags.SellRows()
    local now = time and time() or 0
    local c = Bags.sellCache
    if c and not Bags.dirty and not Bags.sellDirty and now - c.at < Bags.SELL_CACHE_SECONDS then
        return c.rows, c.unpriced, c.kept
    end
    local rows, unpriced, kept = {}, { count = 0, reasons = {} }, { count = 0, reasons = {} }
    local keep = ns.db and ns.db.keep or {}
    local staleDays = ns.Setting and ns.Setting("staleDays") or 2
    local today = ns.Flips.Today()
    for _, e in ipairs(Bags.Get()) do
        local guard, guardWhy = Bags.GuardFor(e.itemID, e.boundKnown, keep)
        if guard == "keep" then
            kept.count = kept.count + 1
            kept.reasons[guardWhy] = (kept.reasons[guardWhy] or 0) + 1
        else
            Bags.AddSellRow(rows, unpriced, e, guard, guardWhy, staleDays, today)
        end
    end
    -- Sellable rows (AH, vendor) first, then Wait, then Check; biggest total first within each group.
    local RANK = { ah = 1, vendor = 1, hold = 2, review = 3 }
    table.sort(rows, function(a, b)
        local ra, rb = RANK[a.where] or 3, RANK[b.where] or 3
        if ra ~= rb then return ra < rb end
        if a.total ~= b.total then return a.total > b.total end
        return a.itemID < b.itemID
    end)
    Bags.sellCache, Bags.sellDirty = { rows = rows, unpriced = unpriced, kept = kept, at = now }, false
    return rows, unpriced, kept
end

-- Keep list: items you never want offered for sale (reserved reagents and the like), by itemID.
-- /fireforever keep <item link or ID>, /fireforever unkeep <...>, /fireforever keep (lists them).
local function itemArg(args)
    local text = table.concat(args, " ")
    local id = tonumber(text:match("item:(%d+)") or text:match("^%s*(%d+)%s*$"))
    return id and id > 0 and id < 2147483648 and id or nil
end

local function setKeep(id, on)
    ns.db.keep[id] = on or nil
    Bags.sellDirty = true
    ns.Changed("sell")
    local name = ns.Prices.Item(id) or ("item " .. id)
    ns.Print(string.format(on and "%s is on your keep list: never offered for sale." or
        "%s removed from your keep list.", name))
end

ns.AddCommand("keep", "<item> - never offer this item for sale (no item: list them)", function(args)
    if not ns.db then return ns.Print("Not loaded yet.") end
    if args[1] == "reset" and #args == 1 then
        if not ns.db.keepUnreadable then return ns.Print("Keep list is readable; nothing to reset.") end
        ns.db.keepUnreadable = nil
        Bags.sellDirty = true
        ns.Changed("sell")
        return ns.Print("Keep list reset: sell advice resumed. Re-add items with /fireforever keep.")
    end
    local id = itemArg(args)
    if id then return setKeep(id, true) end
    if #args > 0 then return ns.Print("Not an item: shift-click it or give its item ID.") end
    local names = {}
    for kid in pairs(ns.db.keep) do names[#names + 1] = ns.Prices.Item(kid) or ("item " .. kid) end
    table.sort(names)
    ns.Print(#names == 0 and "Keep list is empty. /fireforever keep <shift-click an item>" or
        ("Keep list: " .. table.concat(names, ", ")))
end)

ns.AddCommand("unkeep", "<item> - take an item off the keep list", function(args)
    if not ns.db then return ns.Print("Not loaded yet.") end
    local id = itemArg(args)
    if not id then return ns.Print("Not an item. Usage: /fireforever unkeep <shift-click an item>") end
    setKeep(id, false)
end)

-- Account stock: every character's bags (and bank, when it was last open), saved so any character sees what the
-- account holds: db.stock[GUID] = { who, at, bags = { [itemID] = n }, bank = { [itemID] = n }, bankAt }.
-- A read that fails anywhere keeps the previous snapshot (all or nothing). Bank: the bank slots (-1) and bank
-- bags (BAGS + 1 .. BAGS + 7), classic layout (check 34).
Bags.BANK_BAGS = { -1 }
for b = Bags.BAGS + 1, Bags.BAGS + 7 do Bags.BANK_BAGS[#Bags.BANK_BAGS + 1] = b end
local bankOpen = false
function Bags.Snapshot()
    local okG, key = pcall(rawget(_G, "UnitGUID") or error, "player")
    if not (ns.db and okG and type(key) == "string") then return end
    ns.db.stock = type(ns.db.stock) == "table" and ns.db.stock or {}
    local s = type(ns.db.stock[key]) == "table" and ns.db.stock[key] or {}
    local bags = Bags.Counts()
    if bags then s.bags, s.at = bags, time and time() or 0 end
    if bankOpen then
        local bank = Bags.Counts(Bags.BANK_BAGS)
        if bank then s.bank, s.bankAt = bank, time and time() or 0 end
    end
    s.who = type(UnitName) == "function" and UnitName("player") or s.who
    ns.db.stock[key] = s
end

-- What the account's other characters hold, valued: { { who, at, bankAt, units, vendor, ah } } (ah = what the
-- items with a fresh AH price would fetch after the cut: an estimate), most valuable first. This character's own
-- bags are in Sell.
function Bags.Account()
    local okG, me = pcall(rawget(_G, "UnitGUID") or error, "player")
    local out = {}
    for key, s in pairs(ns.db and type(ns.db.stock) == "table" and ns.db.stock or {}) do
        if not (okG and key == me) and type(s) == "table" then
            local r = { who = s.who or "?", at = s.at, bankAt = s.bankAt, units = 0, vendor = 0, ah = 0 }
            for _, part in ipairs({ s.bags or {}, s.bank or {} }) do
                for id, n in pairs(type(part) == "table" and part or {}) do
                    if type(id) == "number" and type(n) == "number" and n > 0 then
                        r.units = r.units + n
                        r.vendor = r.vendor + (ns.Prices.Vendor(id) or 0) * n
                        -- AH value only for items that never bind and have one price (snapshots hold counts,
                        -- not binding): anything else counts at the vendor only. The cut is taken on the whole
                        -- sale: conservative.
                        local c = ns.Prices.Class(id)
                        local ah, age = ns.Prices.Auction(id), ns.Prices.AuctionAge(id)
                        if ah and age and age <= (ns.Setting("staleDays") or 2) and c.cached and c.bindType == 0
                            and ns.Prices.HasVariants(id) == false then
                            r.ah = r.ah + ns.Deals.Net(ah * n)
                        end
                    end
                end
            end
            out[#out + 1] = r
        end
    end
    table.sort(out, function(a, b) return math.max(a.vendor, a.ah) > math.max(b.vendor, b.ah) end)
    return out
end

-- The other character holding the most junk (grey, quality 0: vendor-only, never kept) by vendor value, from the
-- saved snapshots: { who, vendor } or nil. Items on the keep list and uncached items are left out.
function Bags.AltJunk()
    if ns.db and ns.db.keepUnreadable then return nil end -- the keep list must be reset first
    local okG, me = pcall(rawget(_G, "UnitGUID") or error, "player")
    local keep = ns.db and type(ns.db.keep) == "table" and ns.db.keep or {}
    local best
    for key, s in pairs(ns.db and type(ns.db.stock) == "table" and ns.db.stock or {}) do
        if not (okG and key == me) and type(s) == "table" then
            local v = 0
            for _, part in ipairs({ s.bags or {}, s.bank or {} }) do
                for id, n in pairs(type(part) == "table" and part or {}) do
                    if type(id) == "number" and type(n) == "number" and n > 0 and not keep[id]
                        and ns.Prices.Class(id).quality == 0 then
                        v = v + (ns.Prices.Vendor(id) or 0) * n
                    end
                end
            end
            if v > 0 and (not best or v > best.vendor) then best = { who = tostring(s.who or "?"), vendor = v } end
        end
    end
    return best
end

-- Units of one item held across the account, from the saved snapshots: { mine = this character's bags and bank,
-- others = { { who, n } } (most first) }. Snapshots can be old (bank is saved only when opened): advice, not stock.
function Bags.Held(itemID)
    local okG, me = pcall(rawget(_G, "UnitGUID") or error, "player")
    local out = { mine = 0, others = {} }
    for key, s in pairs(ns.db and type(ns.db.stock) == "table" and ns.db.stock or {}) do
        if type(s) == "table" then
            local n = 0
            for _, part in ipairs({ s.bags or {}, s.bank or {} }) do
                local c = type(part) == "table" and part[itemID]
                if type(c) == "number" and c > 0 and c == math.floor(c) then n = n + c end
            end
            if n > 0 and okG and key == me then out.mine = n
            elseif n > 0 then out.others[#out.others + 1] = { who = tostring(s.who or "?"), n = n } end
        end
    end
    table.sort(out.others, function(a, b) if a.n ~= b.n then return a.n > b.n end return a.who < b.who end)
    return out
end

ns.RegisterEvent("BAG_UPDATE_DELAYED", function()
    Bags.dirty = true
    Bags.Snapshot()
    if ns.Changed then ns.Changed("sell") end
end)
ns.RegisterEvent("BANKFRAME_OPENED", function()
    bankOpen = true
    Bags.Snapshot()
end)
ns.RegisterEvent("PLAYERBANKSLOTS_CHANGED", function() Bags.Snapshot() end)
ns.RegisterEvent("BANKFRAME_CLOSED", function() bankOpen = false end)
ns.RegisterEvent("PLAYER_LOGIN", function() Bags.Snapshot() end)
