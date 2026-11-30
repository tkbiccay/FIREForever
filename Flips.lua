-- FIREForever - Flips: vendor-flip alerts from the AH results you are already browsing.
-- Copyright (C) 2026 tkbiccay
-- This program is free software: you can redistribute it and/or modify it under the
-- terms of the GNU General Public License v3 or later. See LICENSE for details.
--
-- Adapter. Never sends an AH query: it only reads C_AuctionHouse.GetBrowseResults() after
-- the player's own search. Alert-only; the player checks the listing and buys by hand.
-- Lua 5.1, plain ASCII.

local _, ns = ...
ns = ns or {}

local Flips = {}
ns.Flips = Flips

Flips.MIN_PROFIT = 100 -- copper per item (1s) unless the minFlipProfit setting says otherwise

function Flips.MinProfit()
    local v = ns.Setting and ns.Setting("minFlipProfit")
    return type(v) == "number" and v >= 1 and v or Flips.MIN_PROFIT
end
Flips.found = {}       -- itemID -> { itemID, buy, vendor, profit, name } this session
Flips.order = {}       -- itemIDs in the order found

local function money(c)
    return ns.Money and ns.Money.Format(c) or tostring(c)
end

-- Check one batch of browse results. Returns the list of new deals and a skip tally.
-- Pure apart from Prices.Vendor (client item info), so it is testable with a stub.
function Flips.Check(results)
    local deals, skipped = {}, {}
    if type(results) ~= "table" then
        return deals, skipped
    end
    for _, r in ipairs(results) do
        local itemID = type(r) == "table" and type(r.itemKey) == "table" and r.itemKey.itemID
        local why
        if type(itemID) ~= "number" then
            why = "no item id"
        else
            local vendor, vendorWhy = ns.Prices.Vendor(itemID)
            local profit, flipWhy = ns.Deals.VendorFlip(r.minPrice, vendor, Flips.MinProfit())
            why = (not vendor and vendorWhy) or (not profit and flipWhy)
            if not profit and Flips.found[itemID] then
                Flips.Remove(itemID) -- price moved or listing gone: no longer a flip
            end
            if profit then
                local known = Flips.found[itemID]
                if not known or known.buy ~= r.minPrice then
                    local deal = { itemID = itemID, buy = r.minPrice, vendor = vendor, profit = profit,
                        quantity = r.totalQuantity, seenAt = time and time() or nil }
                    if not known then Flips.order[#Flips.order + 1] = itemID end
                    Flips.found[itemID] = deal
                    deals[#deals + 1] = deal
                end
            end
        end
        if why then
            skipped[why] = (skipped[why] or 0) + 1
        end
    end
    return deals, skipped
end

local function itemText(itemID)
    local getInfo = C_Item and C_Item.GetItemInfo
    local ok, name, link = false, nil, nil
    if type(getInfo) == "function" then
        ok, name, link = pcall(getInfo, itemID)
    end
    return (ok and (link or name)) or ("item " .. itemID)
end

local function alert(deal)
    ns.Print(string.format("FLIP %s: AH %s, vendor pays %s, +%s each%s. Check the listing before buying.",
        itemText(deal.itemID), money(deal.buy), money(deal.vendor), money(deal.profit),
        deal.quantity and (" (" .. deal.quantity .. " listed)") or ""))
end

function Flips.OnBrowseResults()
    local get = C_AuctionHouse and C_AuctionHouse.GetBrowseResults
    if type(get) ~= "function" then
        ns.Log("flips: C_AuctionHouse.GetBrowseResults missing, no alerts")
        return
    end
    local ok, results = pcall(get)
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
    for _, deal in ipairs(deals) do
        alert(deal)
    end
    if ns.Changed then ns.Changed("buy") end
end

function Flips.Remove(itemID)
    Flips.found[itemID] = nil
    for i, id in ipairs(Flips.order) do
        if id == itemID then
            table.remove(Flips.order, i)
            break
        end
    end
end

-- Rows for the Buy view, best profit per item first. Per item only: the browse result's
-- totalQuantity counts listings at every price, so "N at the lowest price" is not known.
-- money: your gold, to flag flips you cannot afford one of. Re-applies the current minimum.
function Flips.BuyRows(money)
    local rows, minProfit = {}, Flips.MinProfit()
    for _, id in ipairs(Flips.order) do
        local d = Flips.found[id]
        if d.profit >= minProfit then
            rows[#rows + 1] = { itemID = id, buy = d.buy, vendor = d.vendor, profit = d.profit,
                listed = d.quantity, affordable = type(money) == "number" and money >= d.buy,
                seenAt = d.seenAt }
        end
    end
    table.sort(rows, function(a, b)
        if a.profit ~= b.profit then return a.profit > b.profit end
        return a.itemID < b.itemID
    end)
    return rows
end

ns.RegisterEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", Flips.OnBrowseResults)
ns.RegisterEvent("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", Flips.OnBrowseResults)

ns.AddCommand("flips", "- list vendor flips found this session", function()
    if #Flips.order == 0 then
        ns.Print("no vendor flips found yet this session. Search the AH, then try again.")
        return
    end
    ns.Print(string.format("%d vendor flips this session:", #Flips.order))
    for _, id in ipairs(Flips.order) do
        local d = Flips.found[id]
        print(string.format("  %s: AH %s, vendor %s, +%s each", itemText(id), money(d.buy),
            money(d.vendor), money(d.profit)))
    end
end)
