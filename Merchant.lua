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

-- Limited merchant stock seen at the last visit, in units: ns.db.merchantStock[itemID] = { units, at, packs }.
-- An unlimited slot (available -1) clears it. Read by the craft plan so it never counts on more units than a
-- merchant had (stock refills over time; the last count seen is the conservative figure).
function Merchant.NoteStock(itemID, quantity, available, extended)
    if not ns.db or extended then return end
    ns.db.merchantStock = type(ns.db.merchantStock) == "table" and ns.db.merchantStock or {}
    if type(available) == "number" and available >= 0 then
        local pack = math.max(tonumber(quantity) or 1, 1)
        ns.db.merchantStock[itemID] = { units = available * pack, packs = available, at = time and time() or 0 }
    else
        ns.db.merchantStock[itemID] = nil
    end
end

-- Units a merchant can sell of an item: the limited stock last seen, or nil when unlimited or unknown.
function Merchant.Stock(itemID)
    local s = ns.db and type(ns.db.merchantStock) == "table" and ns.db.merchantStock[itemID]
    return type(s) == "table" and tonumber(s.units) or nil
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
        if okID and type(itemID) == "number" then Merchant.NoteStock(itemID, quantity, available, extended) end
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

-- Vendor sales of stock you bought on the AH (vendor flips) go into the ledger, so realised profit and
-- held stock stay right. While a merchant is open, each bag, money or buyback-list change is compared with
-- the last settled state: one item gone and money up by exactly its vendor value = a sale
-- (Ledger.MatchVendorSale). Bags are read strictly (any unreadable slot: no evidence). Half a change (money or
-- bags alone) waits at most PAIR_SECONDS for the other half, then is forgotten. Only items with an unsold
-- recorded purchase are recorded. A buyback needs the client's buyback list to shrink, and voids (never
-- deletes) the one sale this visit it matches; if matching sales include unrecorded ones, which was bought
-- back is unknown, so nothing changes and it is counted as unresolved. Unverified on Forever: check 24.
Merchant.PAIR_SECONDS = 2
local visit -- { counts, money, buyback, sales = { { itemID, qty, gross, id } }, pendingAt, seen } while open

local function money()
    local f = rawget(_G, "GetMoney")
    local ok, m = false, nil
    if type(f) == "function" then ok, m = pcall(f) end
    return ok and type(m) == "number" and m or nil
end

local function buybacks()
    local f = rawget(_G, "GetNumBuybackItems")
    local ok, n = false, nil
    if type(f) == "function" then ok, n = pcall(f) end
    return ok and tonumber(n) or nil
end

local function nowT() return type(rawget(_G, "GetTime")) == "function" and GetTime() or time() end

local function unresolved(fmt, ...)
    local L = ns.db.ledger
    L.unresolvedVendor = (tonumber(L.unresolvedVendor) or 0) + 1
    ns.Log("vendor: " .. fmt, ...)
end

local function settle(state)
    visit.counts, visit.money, visit.buyback, visit.pendingAt = state.counts, state.money, state.buyback, nil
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
        return unresolved("buyback of %d x %s matches no sale this visit: ledger unchanged", sale.qty,
            tostring(name or sale.itemID))
    end
    if recorded > 0 and recorded < #matches then
        return unresolved("buyback of %d x %s: recorded and unrecorded sales match, which one is unknown: "
            .. "ledger unchanged", sale.qty, tostring(name or sale.itemID))
    end
    local s = table.remove(visit.sales, matches[1])
    if s.id and ns.Ledger.Void(ns.db, s.id, "bought back") then
        ns.Log("vendor: buyback of %d x %s: its sale voided", sale.qty, tostring(name))
        ns.Changed("ledger")
    end
end

function Merchant.OnVisitChange()
    if not visit or not (ns.db and ns.db.ledger) then return end
    local now = { counts = ns.Bags.Counts(), money = money(), buyback = buybacks() }
    if not now.counts or not now.money then
        visit.stale = true
        return ns.Log("vendor: bags or money unreadable: changes not attributed")
    end
    if visit.stale then -- after an unreadable moment the last settled state is no evidence
        visit.stale = nil
        visit.seen = now
        return settle(now)
    end
    local t = nowT()
    if visit.pendingAt and t - visit.pendingAt > Merchant.PAIR_SECONDS then
        ns.Log("vendor: half a change got no other half in %ds: forgotten", Merchant.PAIR_SECONDS)
        settle(visit.seen)
    end
    visit.seen = now
    local c, delta, changed = now.counts, now.money - visit.money, {}
    for k, n in pairs(c) do if (visit.counts[k] or 0) ~= n then changed[#changed + 1] = k end end
    for k, n in pairs(visit.counts) do if c[k] == nil and n ~= 0 then changed[#changed + 1] = k end end
    if #changed == 0 then
        if delta < 0 then return settle(now) end -- a repair or purchase: sales never lower money
        if delta > 0 then visit.pendingAt = visit.pendingAt or t end -- money first: wait for the bags
        return
    end
    if delta == 0 then
        -- Bags first: wait for the money, unless nothing that changed has a vendor price (no sale coming).
        for _, k in ipairs(changed) do
            if ns.Prices.Vendor(k) then
                visit.pendingAt = visit.pendingAt or t
                return
            end
        end
        return settle(now)
    end
    local sale, why = ns.Ledger.MatchVendorSale(visit.counts, c, delta, function(id) return ns.Prices.Vendor(id) end)
    if sale and sale.back and not (now.buyback and visit.buyback and now.buyback < visit.buyback) then
        visit.pendingAt = visit.pendingAt or t -- a buyback needs the buyback list to shrink: wait for it
        return
    end
    settle(now)
    if not sale then return ns.Log("vendor: change not recorded (%s)", why) end
    local name = ns.Prices.Item(sale.itemID)
    if sale.back then return buyback(sale, name) end
    local entry = { itemID = sale.itemID, qty = sale.qty, gross = sale.gross }
    visit.sales[#visit.sales + 1] = entry
    local lots = ns.Ledger.LotsByID(ns.db)[sale.itemID]
    if not name or not lots then
        return ns.Log("vendor: sold %d x %s, no recorded purchase: not in the ledger", sale.qty,
            tostring(name or sale.itemID))
    end
    local L = ns.db.ledger
    local seq = tonumber(L.vendorSeq)
    L.vendorSeq = (seq and seq >= 0 and seq == math.floor(seq) and seq < 2 ^ 53 and seq or 0) + 1
    local ts = time()
    -- "vendor2|": a distinct prefix, so these ids can never collide with ids from older versions.
    local id = string.format("vendor2|%s|%d|%d.%d|%d", name, sale.qty, ts, L.vendorSeq, math.floor(ts / 3600))
    local ok = ns.Ledger.Add(ns.db, { id = id, t = ts, kind = "sell", item = name, itemID = sale.itemID,
        qty = sale.qty, gross = sale.gross, fee = 0 })
    if ok then
        entry.id = id
        ns.Log("vendor: sold %d x %s for %s: recorded", sale.qty, name, ns.Money.Format(sale.gross))
        ns.Changed("ledger")
    end
end

ns.RegisterEvent("MERCHANT_SHOW", function()
    local m, c = money(), ns.Bags.Counts()
    visit = m and c and { counts = c, money = m, buyback = buybacks(), sales = {} } or nil
    if visit then visit.seen = { counts = c, money = m, buyback = visit.buyback } end
end)
ns.RegisterEvent("MERCHANT_CLOSED", function() visit = nil end)
ns.RegisterEvent("BAG_UPDATE_DELAYED", Merchant.OnVisitChange)
ns.RegisterEvent("PLAYER_MONEY", Merchant.OnVisitChange)
ns.RegisterEvent("MERCHANT_UPDATE", Merchant.OnVisitChange)
