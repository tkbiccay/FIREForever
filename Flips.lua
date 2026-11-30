-- FIREForever - Flips: buy opportunities found in what the player is already looking at.
-- Copyright (C) 2026 tkbiccay
-- This program is free software: you can redistribute it and/or modify it under the
-- terms of the GNU General Public License v3 or later. See LICENSE for details.
--
-- Adapter. Never sends an AH query: it reads C_AuctionHouse.GetBrowseResults() after the
-- player's own search, records each result's lowest ask in History, and keeps a list of:
--   vendor   - AH listing below what a vendor pays
--   relist   - AH listing well below its own 30-day median (needs history)
--   merchant - merchant item below its AH value (added by Merchant.lua)
-- Alert-only; the player checks the listing and buys by hand. Lua 5.1, plain ASCII.

local _, ns = ...
ns = ns or {}

local Flips = {}
ns.Flips = Flips

Flips.MIN_PROFIT = 100 -- copper per item (1s) unless the minFlipProfit setting says otherwise
Flips.MIN_DAYS = 5     -- days of price history before an AH relist is trusted
Flips.found = {}       -- key ("kind:itemID") -> deal, this session
Flips.order = {}       -- keys in the order found

function Flips.MinProfit()
    local v = ns.Setting and ns.Setting("minFlipProfit")
    return type(v) == "number" and v >= 1 and v or Flips.MIN_PROFIT
end

function Flips.Today()
    return math.floor((time and time() or 0) / 86400)
end

local function money(c)
    return ns.Money and ns.Money.Format(c) or tostring(c)
end

local function itemText(itemID)
    local name, link = ns.Prices.Item(itemID)
    return link or name or ("item " .. itemID)
end

-- deal: { kind, itemID, buy, sellAt, profit, listed?, days?, where? }. Returns true if new or changed.
function Flips.Add(deal)
    local key = deal.kind .. ":" .. deal.itemID
    deal.key, deal.seenAt = key, time and time() or nil
    local known = Flips.found[key]
    if not known then Flips.order[#Flips.order + 1] = key end
    Flips.found[key] = deal
    return not known or known.buy ~= deal.buy or known.sellAt ~= deal.sellAt
end

function Flips.Remove(key)
    if not Flips.found[key] then return end
    Flips.found[key] = nil
    for i, k in ipairs(Flips.order) do
        if k == key then
            table.remove(Flips.order, i)
            break
        end
    end
end

-- History.Stats per item, reused while the day and the day's low are unchanged (browse events
-- repeat the same rows many times).
local statsCache = {}
function Flips.StatsFor(db, itemID, today, low)
    if not (db and db.history) then return nil end
    local c = statsCache[itemID]
    if c and c.day == today and c.low == low then return c.stats end
    local stats = ns.History.Stats(db, itemID, today)
    statsCache[itemID] = { day = today, low = low, stats = stats }
    return stats
end

-- Check one batch of browse results. Returns new/changed deals and a skip tally.
function Flips.Check(results, today)
    local deals, skipped = {}, {}
    if type(results) ~= "table" then return deals, skipped end
    today = today or Flips.Today()
    local db, minProfit = ns.db, Flips.MinProfit()
    for _, r in ipairs(results) do
        local itemID = type(r) == "table" and type(r.itemKey) == "table" and r.itemKey.itemID
        local why
        if type(itemID) ~= "number" or type(r.minPrice) ~= "number" then
            why = "no item id or price"
        else
            if db and db.history then ns.History.RecordPrice(db, itemID, today, r.minPrice) end
            local vendor, venWhy = ns.Prices.Vendor(itemID)
            local profit, vWhy = ns.Deals.VendorFlip(r.minPrice, vendor, minProfit)
            vWhy = (not vendor and venWhy) or vWhy
            if profit then
                if Flips.Add({ kind = "vendor", itemID = itemID, buy = r.minPrice, sellAt = vendor,
                    profit = profit, listed = r.totalQuantity }) then
                    deals[#deals + 1] = Flips.found["vendor:" .. itemID]
                end
            else
                Flips.Remove("vendor:" .. itemID)
            end
            local stats = Flips.StatsFor(db, itemID, today, r.minPrice)
            local rProfit, rInfo = ns.Deals.AHFlip(r.minPrice, stats, minProfit, Flips.MIN_DAYS)
            if rProfit and not profit then
                if Flips.Add({ kind = "relist", itemID = itemID, buy = r.minPrice, sellAt = rInfo,
                    profit = rProfit, listed = r.totalQuantity, days = stats.days }) then
                    deals[#deals + 1] = Flips.found["relist:" .. itemID]
                end
            else
                Flips.Remove("relist:" .. itemID)
            end
            if not profit and not rProfit then why = (rInfo == "not enough history") and vWhy or rInfo end
        end
        if why then skipped[why] = (skipped[why] or 0) + 1 end
    end
    return deals, skipped
end

local LABEL = { vendor = "sell to vendor", relist = "relist on AH", merchant = "buy from merchant, list on AH" }

function Flips.Alert(deal)
    local extra = deal.kind == "relist" and string.format(" (median of %d days)", deal.days or 0)
        or deal.where and (" at " .. deal.where) or ""
    local tag = deal.kind == "merchant" and "MERCHANT" or "FLIP"
    ns.Print(string.format("%s %s: buy %s, %s %s%s, +%s each.", tag, itemText(deal.itemID),
        money(deal.buy), LABEL[deal.kind], money(deal.sellAt), extra, money(deal.profit)))
end

function Flips.OnBrowseResults(event, added)
    local ok, results
    if event == "AUCTION_HOUSE_BROWSE_RESULTS_ADDED" and type(added) == "table" then
        ok, results = true, added -- only the new page, not the whole list again
    else
        local get = C_AuctionHouse and C_AuctionHouse.GetBrowseResults
        if type(get) ~= "function" then
            ns.Log("flips: C_AuctionHouse.GetBrowseResults missing, no alerts")
            return
        end
        ok, results = pcall(get)
    end
    if not ok then
        ns.Log("flips: GetBrowseResults error: %s", tostring(results))
        return
    end
    local deals, skipped = Flips.Check(results)
    Flips.lastResultsAt = time and time() or nil
    local parts = {}
    for why, n in pairs(skipped) do parts[#parts + 1] = why .. "=" .. n end
    table.sort(parts)
    ns.Log("flips: %d results, %d new deals; skipped %s", type(results) == "table" and #results or 0,
        #deals, #parts > 0 and table.concat(parts, " ") or "none")
    for _, deal in ipairs(deals) do Flips.Alert(deal) end
    if ns.Changed then
        ns.Changed("buy")
        ns.Changed("market")
    end
end

-- Rows for the Buy view, best profit per item first. Per item only: browse totalQuantity counts
-- listings at every price, so "N at the lowest price" is not known.
-- gold: your copper, to flag deals you cannot afford one of. Re-applies the current minimum.
function Flips.BuyRows(gold)
    local rows, minProfit = {}, Flips.MinProfit()
    for _, key in ipairs(Flips.order) do
        local d = Flips.found[key]
        if d.profit >= minProfit then
            rows[#rows + 1] = { key = key, kind = d.kind, itemID = d.itemID, buy = d.buy, sellAt = d.sellAt,
                profit = d.profit, listed = d.listed, days = d.days, where = d.where, seenAt = d.seenAt,
                affordable = type(gold) == "number" and gold >= d.buy }
        end
    end
    table.sort(rows, function(a, b)
        if a.profit ~= b.profit then return a.profit > b.profit end
        return a.key < b.key
    end)
    return rows
end

ns.RegisterEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", Flips.OnBrowseResults)
ns.RegisterEvent("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", Flips.OnBrowseResults)

ns.AddCommand("flips", "- list buy opportunities found this session", function()
    local rows = Flips.BuyRows(GetMoney and GetMoney())
    if #rows == 0 then
        ns.Print("no buy opportunities yet this session. Search the AH or open a merchant.")
        return
    end
    ns.Print(string.format("%d buy opportunities this session:", #rows))
    for _, d in ipairs(rows) do
        print(string.format("  %s: %s, buy %s, sell %s, +%s each", itemText(d.itemID), d.kind,
            money(d.buy), money(d.sellAt), money(d.profit)))
    end
end)
