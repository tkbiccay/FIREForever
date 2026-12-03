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
-- recorded; once its live AH listings are read (a Professions click) they size the plan.
-- Two outcomes per recipe, kept apart: sell to a vendor (P0, the price is fixed) and sell on the AH (P1, market
-- risk: the relist target after the cut, deposit not included, behind the liquidity gate; shown, never funded).
-- Unknown output quantity, reagent quantity, required special slots or prices: no profit is shown, with the
-- reason. Crafting is not in the ledger yet (reagents stay as open lots). Lua 5.1, plain ASCII.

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
    if not (key and skill and ids and ns.db) then return end -- an empty list is valid: nothing learned (any more)
    ns.db.recipes = type(ns.db.recipes) == "table" and ns.db.recipes or {}
    ns.db.recipes[key] = type(ns.db.recipes[key]) == "table" and ns.db.recipes[key] or {}
    ns.db.recipes[key][skill] = { name = name, ids = ids, at = time and time() or 0 }
    Crafts.dirty = true
    ns.Log("crafts: remembered %d recipes of %s", #ids, tostring(name))
    ns.Changed("buy")
end

-- Prices for one unit of a reagent: fresh Auctionator AH price and the merchant price Auctionator recorded.
local function merchantPrice(itemID)
    local a = rawget(_G, "Auctionator")
    local v1 = type(a) == "table" and type(a.API) == "table" and a.API.v1
    if type(v1) == "table" and type(v1.GetVendorPriceByItemID) == "function" then
        local ok, p = pcall(v1.GetVendorPriceByItemID, ns.Prices.CALLER_ID, itemID)
        return ok and type(p) == "number" and p > 0 and p == math.floor(p) and p or nil
    end
end

-- Cheapest price for one unit and where: "AH" (fresh Auctionator), "merchant" (a quote from your own visit,
-- verified) or "merchant?" (Auctionator's cached merchant price: an estimate, never funded).
-- Returns price, source, merchant unit price, verified quote { units, pack } or nil.
function Crafts.ReagentPrice(itemID)
    local ah = ns.Prices.Auction(itemID)
    local age = ah and ns.Prices.AuctionAge(itemID)
    if ah and not (age and age <= ns.Setting("staleDays")) then ah = nil end
    local unit, units, pack
    if ns.Merchant then unit, units, pack = ns.Merchant.Quote(itemID) end
    local quote = unit and { units = units, pack = pack } or nil
    local merchant = unit or merchantPrice(itemID)
    local src = unit and "merchant" or "merchant?"
    if ah and (not merchant or ah < merchant) then return ah, "AH", merchant, quote end
    if merchant then return merchant, src, merchant, quote end
    return nil
end

local schematics = {}
local function schematic(id)
    if schematics[id] then return schematics[id] end
    local t = api()
    local ok, s = false, nil
    if type(t) == "table" and type(t.GetRecipeSchematic) == "function" then
        ok, s = pcall(t.GetRecipeSchematic, id, false)
    end
    if ok and type(s) == "table" then schematics[id] = s end -- failures are retried next time
    return schematics[id]
end

local function whole(n) n = tonumber(n) return n and n >= 1 and n == math.floor(n) and n < 2 ^ 31 and n or nil end

-- What one craft needs and makes: { name, outputID, qty, reagents = { { itemID, qty } } } (repeated reagents
-- summed), or nil and a reason. Fails closed on anything unknown.
function Crafts.Recipe(id)
    local s = schematic(id)
    if not s then return nil, "no schematic" end
    local out = whole(s.outputItemID)
    if not out then return nil, "no item output" end
    local qty = whole(s.quantityMin)
    if not qty then return nil, "output quantity unknown" end
    local E = rawget(_G, "Enum")
    local basic = type(E) == "table" and E.CraftingReagentType and E.CraftingReagentType.Basic or 0
    local order = {}
    for _, slot in ipairs(type(s.reagentSlotSchematics) == "table" and s.reagentSlotSchematics or {}) do
        local isBasic = slot.reagentType == nil or slot.reagentType == basic
        if isBasic then
            local n = whole(slot.quantityRequired)
            if not n or type(slot.reagents) ~= "table" or not slot.reagents[1] then
                return nil, "reagent quantity unknown"
            end
            -- A slot with several accepted items: the cheapest is chosen when priced (Analyze).
            local ids = {}
            for _, r in ipairs(slot.reagents) do
                local rid = whole(r.itemID or (type(r.reagent) == "table" and r.reagent.itemID))
                if not rid then return nil, "reagent unknown" end
                ids[#ids + 1] = rid
            end
            order[#order + 1] = { ids = ids, qty = n }
        elseif slot.required ~= false then -- optional slots (required = false) are left empty
            return nil, slot.required and "needs a special reagent" or "unknown reagent slot" -- fail closed
        end
    end
    if #order == 0 then return nil, "no reagents" end
    return { name = s.name, outputID = out, qty = qty, slots = order }
end

-- One recipe priced: { recipeID, name, outputID, qty, reagents = { { itemID, qty, price, source, merchant } },
-- cost, vendor = Deals.Craft result or nil, vendorWhy, ah = { unit, profit, liquid } or nil, ahWhy } or nil and
-- a reason. today: for the AH target.
function Crafts.Analyze(id, today)
    local rec, why = Crafts.Recipe(id)
    if not rec then return nil, why end
    local byID, reagents = {}, {}
    for _, slot in ipairs(rec.slots) do
        local best, bestSrc, bestID, bestM, bestQ
        for _, rid in ipairs(slot.ids) do
            local p, src, m, q = Crafts.ReagentPrice(rid)
            if p and (not best or p < best) then best, bestSrc, bestID, bestM, bestQ = p, src, rid, m, q end
        end
        if not best then return nil, "a reagent has no price" end
        local r = byID[bestID]
        if r then
            r.qty = r.qty + slot.qty
        else
            r = { itemID = bestID, qty = slot.qty, price = best, source = bestSrc, merchant = bestM, quote = bestQ }
            byID[bestID] = r
            reagents[#reagents + 1] = r
        end
    end
    local out = { recipeID = id, name = rec.name, outputID = rec.outputID, qty = rec.qty, reagents = reagents }
    local sell = ns.Prices.Vendor(rec.outputID)
    if sell then
        out.vendor, out.vendorWhy = ns.Deals.Craft(reagents, sell * rec.qty, ns.Flips.MinFor("vendor"))
    else
        out.vendorWhy = "output has no vendor price"
    end
    local cost = 0
    for _, r in ipairs(reagents) do cost = cost + r.price * r.qty end
    out.cost = cost
    -- AH outcome: the relist engine's target (25th percentile of daily lows), after the cut, liquid markets only.
    local stats = ns.Flips.StatsFor(ns.db, rec.outputID, today, nil)
    local liquid, lwhy = ns.Deals.Liquid(ns.AtrDB.Liquidity(rec.outputID, today - 1))
    local class = ns.Prices.Class(rec.outputID)
    local variants = ns.Prices.HasVariants(rec.outputID)
    if not class.cached or variants == nil then
        out.ahWhy = "output not cached"
    elseif variants then
        out.ahWhy = "priced per variant (gear)"
    elseif class.bindType == 1 then
        out.ahWhy = "binds on pickup"
    elseif not stats or (stats.days or 0) < ns.Flips.MIN_DAYS then
        out.ahWhy = "not enough AH history"
    elseif not liquid then
        out.ahWhy = lwhy
    else
        -- The cut is taken on the whole sale of the craft's output (Deals.Net on the total, as on the invoices).
        local target = stats.p25 or stats.median
        local net = ns.Deals.Net(target * rec.qty)
        out.ah = { unit = math.floor(net / rec.qty), target = target, net = net, profit = net - cost }
    end
    return out
end

local function charRecipes()
    local key = charKey()
    local mine = key and ns.db and type(ns.db.recipes) == "table" and ns.db.recipes[key]
    return type(mine) == "table" and mine or {}
end

-- Remembered recipes of this character with a profitable outcome: vendor-backed first (P0), then AH-only (P1),
-- each by profit per craft. Also { [reason] = n } for recipes left out. Cached for a minute or
-- until recipes or reagent listings change.
local cache, skippedCache, cacheAt = nil, nil, -1
function Crafts.Rows()
    local now = time and time() or 0
    if cache and not Crafts.dirty and now - cacheAt < 60 then return cache, skippedCache end
    local rows, skipped, today = {}, {}, ns.Flips.Today()
    for _, prof in pairs(charRecipes()) do
        for _, id in ipairs(prof.ids or {}) do
            local r, why = Crafts.Analyze(id, today)
            local sure = r and r.vendor and r.vendor.profit >= ns.Flips.MinFor("vendor")
            local market = r and r.ah and r.ah.profit >= ns.Flips.MinFor("relist")
            if r and not sure and not market then
                why = (r.vendor or r.ah) and "not profitable" or r.vendorWhy
            end
            if sure or market then
                r.profession = prof.name
                rows[#rows + 1] = r
            else
                skipped[why or "?"] = (skipped[why or "?"] or 0) + 1
            end
        end
    end
    local function best(r)
        if r.vendor and r.vendor.profit >= ns.Flips.MinFor("vendor") then return 1, r.vendor.profit end
        return 0, r.ah.profit
    end
    table.sort(rows, function(a, b)
        local ka, pa = best(a)
        local kb, pb = best(b)
        if ka ~= kb then return ka > kb end
        if pa ~= pb then return pa > pb end
        return a.recipeID < b.recipeID
    end)
    cache, skippedCache, cacheAt, Crafts.dirty = rows, skipped, now, false
    return rows, skipped
end

-- Live AH listings of reagents, read when the client loads them (a Professions click searches them).
Crafts.books = {}
function Crafts.IsReagent(itemID)
    for _, r in ipairs(cache or {}) do
        for _, g in ipairs(r.reagents) do if g.itemID == itemID then return true end end
    end
    return false
end

function Crafts.OnListings(itemID, listings, full, ownUnknown, bad)
    Crafts.books[itemID] = { listings = listings, full = full and (bad or 0) == 0 and not ownUnknown,
        at = time and time() or 0 }
    local n = 0
    for _, l in ipairs(listings) do n = n + l.quantity end
    ns.Log("crafts: reagent %d listings read: %d units%s", itemID, n,
        Crafts.books[itemID].full and "" or " (incomplete or own auctions unknown: not planned)")
    ns.Changed("buy")
end

-- Plans for the shared allocation (Deals.Allocate) and the supply they draw on. A vendor-backed craft is planned
-- only when every reagent has executable supply: fresh, complete AH listings, a verified merchant quote from your
-- own visit (its unit price rounded up per pack, limited to the stock seen), or both. Auctionator's cached
-- merchant price alone is an estimate: such recipes are shown, never funded. Crafts per recipe are capped at
-- MAX_CRAFTS (bag space and crafting time).
-- Returns plans { { key, kind = "craft", sure, reagents, revenue, minProfit, maxCrafts } }, books { [itemID] =
-- listings } (AH and merchant supply, cheapest first) and books' AH freshness { [itemID] = at }.
Crafts.MAX_CRAFTS = 200
function Crafts.Plans()
    local plans, books, seen = {}, {}, {}
    local minProfit = ns.Flips.MinFor("vendor")
    local now = time and time() or 0
    for _, r in ipairs((Crafts.Rows())) do
        if r.vendor and r.vendor.profit >= minProfit then
            local ok = true
            for _, g in ipairs(r.reagents) do
                if seen[g.itemID] == nil then
                    local b, list = Crafts.books[g.itemID], {}
                    local fresh = b and b.full and now - b.at <= ns.Depth.FRESH_SECONDS
                    for _, l in ipairs(fresh and b.listings or {}) do
                        list[#list + 1] = { unitPrice = l.unitPrice, quantity = l.quantity }
                    end
                    local unit, units = ns.Merchant.Quote(g.itemID)
                    if unit and units ~= 0 then
                        list[#list + 1] = { unitPrice = unit, quantity = units or math.huge }
                    end
                    table.sort(list, function(x, y) return x.unitPrice < y.unitPrice end)
                    seen[g.itemID] = (fresh or unit) and true or false
                    if seen[g.itemID] then books[g.itemID] = list end
                end
                if not seen[g.itemID] then ok = false end
            end
            if ok then
                local need = {}
                for _, g in ipairs(r.reagents) do need[#need + 1] = { itemID = g.itemID, qty = g.qty } end
                plans[#plans + 1] = { key = "craft:" .. r.recipeID, kind = "craft", sure = true, reagents = need,
                    revenue = r.vendor.revenue, minProfit = minProfit, maxCrafts = Crafts.MAX_CRAFTS }
            end
        end
    end
    return plans, books
end

-- Search the reagents of a craft that may come from the AH (all but those with a verified merchant quote) through
-- the same guarded search as a Buy click (AH open, not in combat, scan superseded). You buy and craft.
function Crafts.Search(r)
    local names = {}
    for _, g in ipairs(r.reagents) do
        if not g.quote or g.source == "AH" then
            local name = ns.Prices.Item(g.itemID)
            if not name then return ns.Print("Item data still loading: try again in a moment.") end
            names[#names + 1] = name
        end
    end
    if #names == 0 then
        return ns.Print(string.format("%s: every reagent comes from a merchant you visited. Buy there, craft, "
            .. "then sell.", tostring(r.name)))
    end
    local status = ns.Handoff.SearchNames(names)
    if status == "ok" then
        ns.Print(string.format("Searching the reagents for %s: FIREForever reads the listings and plans how many "
            .. "to craft. You buy and craft.", tostring(r.name)))
    elseif status == "closed" then
        ns.Print("Open the auction house first.")
    elseif status == "combat" then
        ns.Print("Not in combat.")
    else
        ns.Print("Search the reagents in the AH yourself: Auctionator's search is not available.")
    end
end

-- Professions no longer known (unlearned) are forgotten, when the client lists the character's professions.
function Crafts.Prune()
    local key = charKey()
    local mine = key and ns.db and type(ns.db.recipes) == "table" and ns.db.recipes[key]
    local list, info = rawget(_G, "GetProfessions"), rawget(_G, "GetProfessionInfo")
    if type(mine) ~= "table" or type(list) ~= "function" or type(info) ~= "function" then return end
    local ok, a, b, c, d, e = pcall(list)
    if not ok then return end
    local known = {}
    for _, idx in pairs({ a, b, c, d, e }) do
        local okI, _, _, _, _, _, _, line = pcall(info, idx)
        if okI and type(line) == "number" then known[line] = true end
    end
    if not next(known) then return end -- nothing readable: keep what is remembered
    for skill, prof in pairs(mine) do
        if not known[skill] then
            mine[skill] = nil
            Crafts.dirty = true
            ns.Log("crafts: %s no longer known: its recipes are forgotten", tostring(prof.name))
        end
    end
end

ns.RegisterEvent("TRADE_SKILL_SHOW", function() Crafts.Remember() end)
ns.RegisterEvent("TRADE_SKILL_LIST_UPDATE", function() Crafts.Remember() end)
ns.RegisterEvent("NEW_RECIPE_LEARNED", function() Crafts.Remember() end)
ns.RegisterEvent("PLAYER_LOGIN", function() Crafts.Prune() end)
ns.RegisterEvent("SKILL_LINES_CHANGED", function() Crafts.Prune() end)
