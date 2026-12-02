-- FIREForever - Crafts: crafts whose output a vendor buys for more than the reagents cost.
-- Copyright (C) 2026 tkbiccay
-- This program is free software: you can redistribute it and/or modify it under the
-- terms of the GNU General Public License v3 or later. See LICENSE for details.
--
-- Recipe reading and reagent pricing follow KorwinEconomy's Recipe.lua (MIT License,
-- Copyright (c) 2026 handmade0octopus, https://github.com/handmade0octopus/KorwinEconomy): this client
-- lists the recipes of the open profession only (C_TradeSkillUI.GetAllRecipeIDs), so each profession is
-- remembered per character when its window opens; GetRecipeSchematic(recipeID, false) gives reagents and
-- output. A reagent costs the cheaper of Auctionator's fresh AH price and the merchant price Auctionator
-- recorded. Vendor-backed: the output's vendor price is fixed; only reagent prices can move. Lua 5.1, ASCII.

local _, ns = ...
ns = ns or {}

local Crafts = {}
ns.Crafts = Crafts

local function api() return rawget(_G, "C_TradeSkillUI") end

local function charKey()
    local ok, key = pcall(UnitGUID, "player")
    return ok and type(key) == "string" and key or nil
end

-- The open profession's learned recipe IDs, or nil when none of this character's is open.
function Crafts.ReadOpenProfession()
    local t = api()
    if type(t) ~= "table" or type(t.GetAllRecipeIDs) ~= "function" or type(t.GetBaseProfessionInfo) ~= "function" then
        return nil
    end
    local okB, base = pcall(t.GetBaseProfessionInfo)
    if not okB or type(base) ~= "table" or not base.professionID or base.professionID == 0 then return nil end
    if type(t.IsTradeSkillLinked) == "function" and t.IsTradeSkillLinked() then return nil end -- someone else's
    if type(t.IsTradeSkillGuild) == "function" and t.IsTradeSkillGuild() then return nil end
    local ok, ids = pcall(t.GetAllRecipeIDs)
    if not ok or type(ids) ~= "table" then return nil end
    local learned = {}
    for _, id in ipairs(ids) do
        local okI, info = pcall(t.GetRecipeInfo, id)
        if okI and type(info) == "table" and info.learned and not info.isDummyRecipe and not info.isGatheringRecipe then
            learned[#learned + 1] = id
        end
    end
    return base.professionID, base.professionName or tostring(base.professionID), learned
end

function Crafts.Remember()
    local key = charKey()
    local skill, name, ids = Crafts.ReadOpenProfession()
    if not (key and skill and ids and #ids > 0 and ns.db) then return end
    ns.db.recipes = type(ns.db.recipes) == "table" and ns.db.recipes or {}
    ns.db.recipes[key] = type(ns.db.recipes[key]) == "table" and ns.db.recipes[key] or {}
    ns.db.recipes[key][skill] = { name = name, ids = ids }
    Crafts.dirty = true
    ns.Log("crafts: remembered %d recipes of %s", #ids, tostring(name))
    ns.Changed("buy")
end

-- Cheapest way to get one unit of a reagent: fresh AH price or the merchant price Auctionator recorded.
-- Returns price, source ("AH" / "merchant") or nil.
function Crafts.ReagentPrice(itemID)
    local ah = ns.Prices.Auction(itemID)
    local age = ah and ns.Prices.AuctionAge(itemID)
    if ah and not (age and age <= ns.Setting("staleDays")) then ah = nil end
    local merchant
    local a = rawget(_G, "Auctionator")
    local v1 = type(a) == "table" and type(a.API) == "table" and a.API.v1
    if type(v1) == "table" and type(v1.GetVendorPriceByItemID) == "function" then
        local ok, p = pcall(v1.GetVendorPriceByItemID, ns.Prices.CALLER_ID, itemID)
        merchant = ok and type(p) == "number" and p > 0 and p or nil
    end
    if ah and (not merchant or ah < merchant) then return ah, "AH" end
    if merchant then return merchant, "merchant" end
    return nil
end

local schematics = {}
local function schematic(id)
    if schematics[id] ~= nil then return schematics[id] or nil end
    local t = api()
    local ok, s = false, nil
    if type(t) == "table" and type(t.GetRecipeSchematic) == "function" then
        ok, s = pcall(t.GetRecipeSchematic, id, false)
    end
    schematics[id] = ok and type(s) == "table" and s or false
    return schematics[id] or nil
end

-- One craft sold to a vendor: { recipeID, name, outputID, qty, revenue, cost, profit, reagents = { {itemID, qty,
-- price, source} } } or nil and a reason. Pure apart from the price lookups above.
function Crafts.Analyze(id)
    local s = schematic(id)
    if not s then return nil, "no schematic" end
    local out = s.outputItemID
    if not out then return nil, "no item output" end
    local qty = tonumber(s.quantityMin) or 1
    local sell = ns.Prices.Vendor(out)
    if not sell then return nil, "output has no vendor price" end
    local cost, reagents = 0, {}
    local E = rawget(_G, "Enum")
    local basic = type(E) == "table" and E.CraftingReagentType and E.CraftingReagentType.Basic or 0
    for _, slot in ipairs(type(s.reagentSlotSchematics) == "table" and s.reagentSlotSchematics or {}) do
        local need = tonumber(slot.quantityRequired) or 0
        if need > 0 and type(slot.reagents) == "table" and (slot.reagentType == nil or slot.reagentType == basic) then
            local best, bestSrc, bestID
            for _, r in ipairs(slot.reagents) do
                local rid = r.itemID or (type(r.reagent) == "table" and r.reagent.itemID)
                local p, src
                if rid then p, src = Crafts.ReagentPrice(rid) end
                if p and (not best or p < best) then best, bestSrc, bestID = p, src, rid end
            end
            if not best then return nil, "a reagent has no price" end
            cost = cost + best * need
            reagents[#reagents + 1] = { itemID = bestID, qty = need, price = best, source = bestSrc }
        end
    end
    if #reagents == 0 then return nil, "no reagents" end
    local revenue = sell * qty
    return { recipeID = id, name = s.name, outputID = out, qty = qty, revenue = revenue, cost = cost,
        profit = revenue - cost, reagents = reagents }
end

-- Profitable crafts for this character, best profit first; cached until recipes or prices change.
local cache, cacheAt = nil, -1
function Crafts.Rows()
    local now = time and time() or 0
    if cache and not Crafts.dirty and now - cacheAt < 60 then return cache end
    local rows = {}
    local key = charKey()
    local mine = key and ns.db and type(ns.db.recipes) == "table" and ns.db.recipes[key]
    local minProfit = ns.Flips.MinFor("vendor")
    for _, prof in pairs(type(mine) == "table" and mine or {}) do
        for _, id in ipairs(prof.ids or {}) do
            local r = Crafts.Analyze(id)
            if r and r.profit >= minProfit then
                r.profession = prof.name
                rows[#rows + 1] = r
            end
        end
    end
    table.sort(rows, function(a, b)
        if a.profit ~= b.profit then return a.profit > b.profit end
        return a.recipeID < b.recipeID
    end)
    cache, cacheAt, Crafts.dirty = rows, now, false
    return rows
end

-- Search every reagent of a craft in Auctionator (the AH must be open); you buy and craft.
function Crafts.Search(r)
    local a = rawget(_G, "Auctionator")
    local v1 = type(a) == "table" and type(a.API) == "table" and a.API.v1
    local names = {}
    for _, g in ipairs(r.reagents) do
        if g.source == "AH" then names[#names + 1] = ns.Prices.Item(g.itemID) end
    end
    if #names == 0 then
        return ns.Print(string.format("%s: all reagents come from a merchant. Buy them there, craft, sell to a vendor.",
            tostring(r.name)))
    end
    if not (ns.Handoff and ns.Handoff.ahOpen) then return ns.Print("Open the auction house first.") end
    if type(v1) == "table" and type(v1.MultiSearchExact) == "function" then
        pcall(v1.MultiSearchExact, ns.Prices.CALLER_ID, names)
        ns.Print(string.format("Searching the reagents for %s. Craft and sell to a vendor: +%s per craft.",
            tostring(r.name), ns.Money.Format(r.profit)))
    end
end

ns.RegisterEvent("TRADE_SKILL_SHOW", function() Crafts.Remember() end)
ns.RegisterEvent("TRADE_SKILL_LIST_UPDATE", function() Crafts.Remember() end)
ns.RegisterEvent("NEW_RECIPE_LEARNED", function() Crafts.Remember() end)
