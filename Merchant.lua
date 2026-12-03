-- FIREForever - Merchant: items a merchant sells for less than they fetch on the AH.
-- Copyright (C) 2026 tkbiccay
-- This program is free software: you can redistribute it and/or modify it under the
-- terms of the GNU General Public License v3 or later. See LICENSE for details.
--
-- Adapter. Reads the open merchant's list (gold prices only) when the player opens it, values
-- each item from History (30-day median, if enough days) or Auctionator, and adds deals to
-- Flips as kind "merchant". Never buys. Idea credited to KorwinEconomy (MIT); no code copied.
-- Lua 5.1, plain ASCII.

local _, ns = ...
ns = ns or {}

local Merchant = {}
ns.Merchant = Merchant

local function fn(name) return type(rawget(_G, name)) == "function" end

-- AH value per item: Auctionator's per-item price, only if seen within the stale setting.
-- (Browse history is not used here until its unit is confirmed per item, verify check 10.)
function Merchant.AHValue(itemID)
    local ah = ns.Prices.Auction(itemID)
    local age = ah and ns.Prices.AuctionAge(itemID)
    if ah and age and age <= (ns.Setting and ns.Setting("staleDays") or 2) then
        return ah, string.format("Auctionator, %d day(s) old", age)
    end
    return nil
end

-- One merchant slot as price, quantity, available, purchasable, extended (C_MerchantFrame first).
local function slotInfo(i)
    local cm = rawget(_G, "C_MerchantFrame")
    if type(cm) == "table" and type(cm.GetItemInfo) == "function" then
        local ok, info = pcall(cm.GetItemInfo, i)
        if ok and type(info) == "table" then
            return info.price, info.stackCount, info.numAvailable, info.isPurchasable, info.hasExtendedCost
        end
    end
    if fn("GetMerchantItemInfo") then
        local ok, _, _, price, quantity, available, purchasable, _, extended = pcall(GetMerchantItemInfo, i)
        if ok then return price, quantity, available, purchasable, extended end
    end
    return nil
end

-- Merchant quotes seen on the player's own visits: ns.db.merchantQuotes[itemID] = { price, pack, units, at, where }.
-- price buys one pack of `pack` items, for gold only; units = the limited stock seen (nil: unlimited). Only
-- explicit, valid values make a quote (unknown pack, stock, purchasability or extended cost: none). A quote is a
-- lead, never funded: stock changes and packs are bought whole, so the player confirms at the merchant.
-- Refreshed on every merchant update while the window is open.
Merchant.QUOTE_DAYS = 14
local function wholeN(n) return type(n) == "number" and n == math.floor(n) and n > -2 ^ 31 and n < 2 ^ 31 end
function Merchant.NoteQuote(itemID, price, quantity, available, purchasable, extended, where)
    if not ns.db then return end
    ns.db.merchantQuotes = type(ns.db.merchantQuotes) == "table" and ns.db.merchantQuotes or {}
    local valid = wholeN(price) and price > 0 and wholeN(quantity) and quantity >= 1 and wholeN(available)
        and (available == -1 or available > 0) and purchasable == true and extended == false
    if not valid then
        ns.db.merchantQuotes[itemID] = nil
        return
    end
    ns.db.merchantQuotes[itemID] = { price = price, pack = quantity, units = available > 0 and available * quantity
        or nil, at = time and time() or 0, where = type(where) == "string" and where or nil }
end

-- A merchant lead: pack price, pack size, units seen (nil: unlimited), seconds since seen, merchant; nil when
-- not seen within QUOTE_DAYS, from the future, or malformed.
function Merchant.Quote(itemID)
    local q = ns.db and type(ns.db.merchantQuotes) == "table" and ns.db.merchantQuotes[itemID]
    if type(q) ~= "table" or not wholeN(q.price) or q.price <= 0 or not wholeN(q.pack) or q.pack < 1 then return nil end
    if q.units ~= nil and not (wholeN(q.units) and q.units > 0) then return nil end
    local age = (time and time() or 0) - (tonumber(q.at) or -1)
    if not wholeN(q.at) or age < 0 or age > Merchant.QUOTE_DAYS * 86400 then return nil end
    return q.price, q.pack, q.units, age, q.where
end

function Merchant.Scan()
    local cm = rawget(_G, "C_MerchantFrame")
    local hasInfo = fn("GetMerchantItemInfo") or (type(cm) == "table" and type(cm.GetItemInfo) == "function")
    if not (fn("GetMerchantNumItems") and hasInfo and fn("GetMerchantItemID")) then
        ns.Log("merchant: merchant API missing, no merchant deals")
        return
    end
    local okName, who = pcall(UnitName, "npc")
    who = okName and who or "merchant"
    local removed = 0
    for _, key in ipairs({ unpack(ns.Flips.order) }) do
        local d = ns.Flips.found[key]
        if d and d.kind == "merchant" and d.where == who then
            ns.Flips.Remove(key)
            removed = removed + 1
        end
    end
    local minProfit = ns.Flips.MinProfit()
    local okN, n = pcall(GetMerchantNumItems)
    local found, skipped = {}, 0
    for i = 1, (okN and tonumber(n) or 0) do
        local price, quantity, available, purchasable, extended = slotInfo(i)
        local okID, itemID = pcall(GetMerchantItemID, i)
        if okID and type(itemID) == "number" then
            Merchant.NoteQuote(itemID, price, quantity, available, purchasable, extended, who)
        end
        if okID and type(itemID) == "number" and type(price) == "number" and price > 0
            and not extended and purchasable ~= false and available ~= 0 then
            local unit = math.ceil(price / math.max(tonumber(quantity) or 1, 1))
            local value, source = Merchant.AHValue(itemID)
            local liquid = value and ns.Deals.Liquid(ns.AtrDB.Liquidity(itemID, ns.Flips.Today() - 1))
            local profit = value and liquid and ns.Deals.Relist(unit, value, minProfit)
            if profit then
                local deal = { kind = "merchant", itemID = itemID, buy = unit, sellAt = value, profit = profit,
                    where = who, source = source, listed = (available or -1) >= 0 and available or nil }
                ns.Flips.Add(deal)
                found[#found + 1] = deal
            end
        else
            skipped = skipped + 1
        end
    end
    ns.Log("merchant: %s, %d items, %d deals, %d skipped (no gold price or unavailable)", tostring(who),
        okN and tonumber(n) or 0, #found, skipped)
    for _, d in ipairs(found) do ns.Flips.Alert(d) end
    if #found > 0 or removed > 0 then ns.Changed("buy") end
end

ns.RegisterEvent("MERCHANT_SHOW", Merchant.Scan)
-- Stock and prices change while the window is open (purchases, restocks): the quotes follow, deals are left alone.
function Merchant.RefreshQuotes()
    if not (fn("GetMerchantNumItems") and fn("GetMerchantItemID")) then return end
    local okName, who = pcall(UnitName, "npc")
    local okN, n = pcall(GetMerchantNumItems)
    for i = 1, (okN and tonumber(n) or 0) do
        local okID, itemID = pcall(GetMerchantItemID, i)
        if okID and type(itemID) == "number" then
            local price, quantity, available, purchasable, extended = slotInfo(i)
            Merchant.NoteQuote(itemID, price, quantity, available, purchasable, extended, okName and who or nil)
        end
    end
    if ns.Crafts then ns.Crafts.dirty = true end
end
ns.RegisterEvent("MERCHANT_UPDATE", Merchant.RefreshQuotes)

-- Vendor sales of stock you bought on the AH (vendor flips) go into the ledger, so realised profit and
-- held stock stay right. While a merchant is open, each bag, money or buyback-list change is compared with
-- the last settled state, and failing that with the previous observation (so a repair just before a sale, or
-- money arriving before the bags, still pairs): one item gone and money up by exactly its vendor value = a
-- sale (Ledger.MatchVendorSale). Such a sale is inferred, not confirmed by the client, and is recorded as
-- inferred. Bags and money are read strictly (anything unreadable: no evidence). Half a change, in either
-- direction, waits at most PAIR_SECONDS for the other half, then is forgotten and counted. Only items with an
-- unsold recorded purchase are recorded. A buyback needs the buyback list to lose an entry with the same item,
-- quantity and price (GetBuybackItemInfo/Link); it then voids (never deletes) the one sale this visit it
-- matches; if matching sales include unrecorded ones, which was bought back is unknown, so nothing changes and
-- it is counted as unresolved. Unverified on Forever: check 24.
Merchant.PAIR_SECONDS = 2
local visit -- { counts, money, blist, sales = { { itemID, qty, gross, id } }, pendingAt, pendingWhat, seen }

local function whole(n) return type(n) == "number" and n >= 0 and n == math.floor(n) and n < 2 ^ 53 end

local function money()
    local f = rawget(_G, "GetMoney")
    local ok, m = false, nil
    if type(f) == "function" then ok, m = pcall(f) end
    return ok and whole(m) and m or nil
end

-- The buyback list as "itemID:qty:price" entries, or nil when it cannot be read exactly.
local function buybackList()
    local num, info, link = rawget(_G, "GetNumBuybackItems"), rawget(_G, "GetBuybackItemInfo"),
        rawget(_G, "GetBuybackItemLink")
    if type(num) ~= "function" or type(info) ~= "function" or type(link) ~= "function" then return nil end
    local okN, n = pcall(num)
    if not okN or not whole(n) then return nil end
    local list = {}
    for i = 1, n do
        local ok, _, _, price, qty = pcall(info, i)
        local okL, l = pcall(link, i)
        local id = okL and type(l) == "string" and tonumber(l:match("item:(%d+)"))
        if not (ok and id and id >= 1 and id == math.floor(id) and whole(price) and whole(qty) and qty >= 1) then
            return nil
        end
        list[#list + 1] = id .. ":" .. qty .. ":" .. price
    end
    return list
end

-- Whether `entry` occurs fewer times in `after` than in `before`.
local function lost(before, after, entry)
    if not before or not after then return false end
    local n = 0
    for _, e in ipairs(before) do if e == entry then n = n + 1 end end
    for _, e in ipairs(after) do if e == entry then n = n - 1 end end
    return n > 0
end

local function nowT() return type(rawget(_G, "GetTime")) == "function" and GetTime() or time() end

local function count(field, fmt, ...)
    local L = ns.db.ledger
    L[field] = (tonumber(L[field]) or 0) + 1
    ns.Log("vendor: " .. fmt, ...)
end

local function settle(state)
    visit.counts, visit.money, visit.blist = state.counts, state.money, state.blist
    visit.pendingAt, visit.pendingWhat = nil, nil
end

local function wait(t, what)
    visit.pendingAt = visit.pendingAt or t
    visit.pendingWhat = visit.pendingWhat or what
end

local function buyback(sale, name)
    local matches, recorded = {}, 0
    for i = #visit.sales, 1, -1 do
        local s = visit.sales[i]
        if s.itemID == sale.itemID and s.qty == sale.qty and s.gross == sale.gross then
            matches[#matches + 1] = i
            if s.id then recorded = recorded + 1 end
        end
    end
    if #matches == 0 then
        return count("unresolvedVendor", "buyback of %d x %s matches no sale this visit: ledger unchanged",
            sale.qty, tostring(name or sale.itemID))
    end
    if recorded > 0 and recorded < #matches then
        return count("unresolvedVendor", "buyback of %d x %s: recorded and unrecorded sales match, which one "
            .. "is unknown: ledger unchanged", sale.qty, tostring(name or sale.itemID))
    end
    local s = table.remove(visit.sales, matches[1])
    if not s.id then return end
    if ns.Ledger.Void(ns.db, s.id, "bought back") then
        ns.Log("vendor: buyback of %d x %s: its sale voided", sale.qty, tostring(name))
        ns.Changed("ledger")
    else
        count("unresolvedVendor", "buyback of %d x %s: its sale could not be voided (already summarised?)",
            sale.qty, tostring(name))
    end
end

local function changes(from, to)
    local changed = {}
    for k, n in pairs(to.counts) do if (from.counts[k] or 0) ~= n then changed[#changed + 1] = k end end
    for k, n in pairs(from.counts) do if to.counts[k] == nil and n ~= 0 then changed[#changed + 1] = k end end
    return changed, to.money - from.money
end

local function match(from, to)
    local changed, delta = changes(from, to)
    if #changed == 0 or delta == 0 then return nil, "incomplete" end
    return ns.Ledger.MatchVendorSale(from.counts, to.counts, delta, function(id) return ns.Prices.Vendor(id) end)
end

local function record(sale)
    local name = ns.Prices.Item(sale.itemID)
    local entry = { itemID = sale.itemID, qty = sale.qty, gross = sale.gross }
    visit.sales[#visit.sales + 1] = entry
    local lots = ns.Ledger.LotsByID(ns.db)[sale.itemID]
    if not name or not lots then
        return ns.Log("vendor: sold %d x %s, no recorded purchase: not in the ledger", sale.qty,
            tostring(name or sale.itemID))
    end
    local L = ns.db.ledger
    local seq = tonumber(L.vendorSeq)
    L.vendorSeq = (seq and whole(seq) and seq or 0) + 1
    local ts = time()
    -- "vendor2|": a distinct prefix, so these ids can never collide with ids from older versions.
    local id = string.format("vendor2|%s|%d|%d.%d|%d", name, sale.qty, ts, L.vendorSeq, math.floor(ts / 3600))
    local ok = ns.Ledger.Add(ns.db, { id = id, t = ts, kind = "sell", item = name, itemID = sale.itemID,
        qty = sale.qty, gross = sale.gross, fee = 0, inferred = true })
    if ok then
        entry.id = id
        ns.Log("vendor: sold %d x %s for %s: recorded (inferred)", sale.qty, name, ns.Money.Format(sale.gross))
        ns.Changed("ledger")
    end
end

function Merchant.OnVisitChange()
    if not visit or not (ns.db and ns.db.ledger) then return end
    local now = { counts = ns.Bags.Counts(), money = money(), blist = buybackList() }
    if not now.counts or not now.money then
        visit.stale = true
        return count("vendorUnattributed", "bags or money unreadable: changes not attributed")
    end
    if visit.stale then -- after an unreadable moment the last settled state is no evidence
        visit.stale = nil
        visit.seen = now
        return settle(now)
    end
    local t = nowT()
    if visit.pendingAt and t - visit.pendingAt > Merchant.PAIR_SECONDS then
        local what = visit.pendingWhat
        settle(visit.seen)
        if what ~= "money down" and what ~= "list" then -- a repair, a purchase or a list refresh is ordinary
            count("vendorUnattributed", "%s got no other half in %ds: forgotten", tostring(what),
                Merchant.PAIR_SECONDS)
        end
    end
    local prev = visit.seen
    visit.seen = now
    local base = { counts = visit.counts, money = visit.money, blist = visit.blist }
    local changed, delta = changes(base, now)
    if #changed == 0 then
        -- Only the buyback list moved (it may come before the bags and money of a buyback): keep the old list as
        -- evidence for PAIR_SECONDS, then it becomes the baseline.
        if delta == 0 then return wait(t, "list") end
        return wait(t, delta < 0 and "money down" or "money up")
    end
    if delta == 0 then
        -- Bags first: wait for the money, unless nothing that changed has a vendor price (no sale coming).
        for _, k in ipairs(changed) do
            if ns.Prices.Vendor(k) then return wait(t, "bags") end
        end
        return settle(now)
    end
    local from, sale, why = base, match(base, now)
    if not sale and prev then -- the earlier half change may stand alone (a repair, unrelated gold)
        local s2 = match(prev, now)
        if s2 then from, sale = prev, s2 end
    end
    if sale and sale.back then
        local entry = sale.itemID .. ":" .. sale.qty .. ":" .. sale.gross
        if not lost(from.blist, now.blist, entry) then return wait(t, "buyback without list evidence") end
    end
    settle(now)
    if not sale then
        if delta > 0 then return count("vendorUnattributed", "change not recorded (%s)", tostring(why)) end
        return ns.Log("vendor: change not recorded (%s)", tostring(why)) -- a purchase: never a sale
    end
    if sale.back then return buyback(sale, ns.Prices.Item(sale.itemID)) end
    record(sale)
end

ns.RegisterEvent("MERCHANT_SHOW", function()
    local m, c = money(), ns.Bags.Counts()
    visit = m and c and { counts = c, money = m, blist = buybackList(), sales = {} } or nil
    if visit then visit.seen = { counts = c, money = m, blist = visit.blist } end
end)
ns.RegisterEvent("MERCHANT_CLOSED", function()
    if visit and visit.pendingAt and visit.pendingWhat ~= "money down" and visit.pendingWhat ~= "list" then
        count("vendorUnattributed", "merchant closed with %s still waiting for its other half",
            tostring(visit.pendingWhat))
    end
    visit = nil
end)
ns.RegisterEvent("BAG_UPDATE_DELAYED", Merchant.OnVisitChange)
ns.RegisterEvent("PLAYER_MONEY", Merchant.OnVisitChange)
ns.RegisterEvent("MERCHANT_UPDATE", Merchant.OnVisitChange)
