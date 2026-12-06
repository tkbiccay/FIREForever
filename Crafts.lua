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
-- recorded (both leads); once its live AH listings are read (a Professions click) they size the plan.
-- Two outcomes per recipe, kept apart: sell to a vendor (P0, the price is fixed) and sell on the AH (P1, market
-- risk: the relist target after the cut, deposit not included, behind the liquidity gate; shown, never funded).
-- Unknown output quantity, reagent quantity, required special slots or prices: no profit is shown, with the
-- reason. Crafting is not in the ledger yet (reagents stay as open lots). Lua 5.1, plain ASCII.

local _, ns = ...
ns = ns or {}

local Crafts = {}
ns.Crafts = Crafts

local function api() return rawget(_G, "C_TradeSkillUI") end

local function scope()
    local a = rawget(_G, "Auctionator")
    local state = type(a) == "table" and a.State
    local realm = type(state) == "table" and state.CurrentRealm
    return type(realm) == "string" and realm ~= "" and realm or nil
end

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
    -- someone else's (linked or guild) window, or a probe that fails: not this character's recipes
    for _, name in ipairs({ "IsTradeSkillLinked", "IsTradeSkillGuild" }) do -- each checked on its own
        local probe = t[name]
        if type(probe) == "function" then
            local okP, other = pcall(probe)
            if not okP or ns.Hidden(other) or (other ~= false and other ~= nil) then return nil end
        end
    end
    local ok, ids = pcall(t.GetAllRecipeIDs)
    if not ok or type(ids) ~= "table" then return nil end
    local learned = {}
    for _, id in ipairs(ids) do
        local okI, info = pcall(t.GetRecipeInfo, id)
        if not okI or type(info) ~= "table" then return nil end -- a partial read is no evidence: keep what we had
        if info.learned and not info.isDummyRecipe and not info.isGatheringRecipe then learned[#learned + 1] = id end
    end
    return base.professionID, base.professionName or tostring(base.professionID), learned
end

function Crafts.Remember()
    local key = charKey()
    local skill, name, ids = Crafts.ReadOpenProfession()
    if not (key and skill and ids and ns.db) then return end -- an empty list is valid: nothing learned (any more)
    ns.db.recipes = type(ns.db.recipes) == "table" and ns.db.recipes or {}
    ns.db.recipes[key] = type(ns.db.recipes[key]) == "table" and ns.db.recipes[key] or {}
    ns.db.recipes[key][skill] = { name = name, ids = ids, at = time and time() or 0,
        who = type(UnitName) == "function" and UnitName("player") or nil, scope = scope() }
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

-- Cheapest price for one unit and where: "AH" (fresh Auctionator), "merchant" (a quote from your own visit:
-- pack price spread over the pack, a lead) or "merchant?" (Auctionator's cached merchant price, a lead). Only AH
-- listings fund crafts (Crafts.Plans); merchant prices show what a visit could save.
-- Returns price, source, quote { price, pack, units, age, where } or nil.
function Crafts.ReagentPrice(itemID)
    local ah = ns.Prices.Auction(itemID)
    local age = ah and ns.Prices.AuctionAge(itemID)
    if ah and not (age and age <= ns.Setting("staleDays")) then ah = nil end
    local quote
    if ns.Merchant then
        local price, pack, units, seen, where = ns.Merchant.Quote(itemID)
        if price then quote = { price = price, pack = pack, units = units, age = seen, where = where } end
    end
    local merchant = quote and math.ceil(quote.price / quote.pack) or merchantPrice(itemID)
    local src = quote and "merchant" or "merchant?"
    if ah and (not merchant or ah < merchant) then return ah, "AH", quote end
    if merchant then return merchant, src, quote end
    return nil
end

local schematics, schematicOwner = {}, nil
function Crafts.Forget() -- recipes or skills changed: read schematics again
    if Crafts.ClearShopping then Crafts.ClearShopping("recipe changed") end
    schematics, Crafts.dirty = {}, true
end

-- live = true: read the client now, never the cache (accounting needs what this craft actually used).
local function schematic(id, live)
    local owner = charKey()
    if schematicOwner ~= owner then schematics, schematicOwner = {}, owner end
    if schematics[id] and not live then return schematics[id] end
    local t = api()
    local ok, s = false, nil
    if type(t) == "table" and type(t.GetRecipeSchematic) == "function" then
        ok, s = pcall(t.GetRecipeSchematic, id, false)
    end
    if ok and type(s) == "table" then schematics[id] = s end -- failures are retried next time
    if live then return ok and type(s) == "table" and s or nil end
    return schematics[id]
end

local function whole(n) n = tonumber(n) return n and n >= 1 and n == math.floor(n) and n < 2 ^ 31 and n or nil end

-- A table 1..n with no holes (a hole would make ipairs skip a mandatory slot silently).
-- Every key a whole number 1..n and every index present (the length operator is not trusted: a holed table
-- with an extra key can match the count).
local function dense(t)
    if type(t) ~= "table" then return false end
    local n = 0
    for k in pairs(t) do
        if type(k) ~= "number" or k < 1 or k ~= math.floor(k) then return false end
        n = n + 1
    end
    for i = 1, n do if t[i] == nil then return false end end
    return true
end
Crafts.Dense = dense

-- What one craft needs and makes: { name, outputID, qty, reagents = { { itemID, qty } } } (repeated reagents
-- summed), or nil and a reason. Fails closed on anything unknown.
local function storedRecipe(owner, id)
    local all = ns.db and ns.db.recipeDataV2
    local by = type(all) == "table" and all[owner]
    local r = type(by) == "table" and by[id]
    if type(r) ~= "table" or not whole(r.outputID) or not whole(r.qty)
        or not dense(r.slots) or #r.slots == 0 then return nil end
    for _, slot in ipairs(r.slots) do
        if type(slot) ~= "table" or not whole(slot.qty) or not dense(slot.ids)
            or #slot.ids == 0 then return nil end
        for _, rid in ipairs(slot.ids) do if not whole(rid) then return nil end end
    end
    return { name = r.name, outputID = r.outputID, qty = r.qty, slots = r.slots }
end

function Crafts.Recipe(id, owner)
    owner = owner or charKey()
    if owner ~= charKey() then return storedRecipe(owner, id) end
    local s = schematic(id)
    if not s then return storedRecipe(owner, id) or nil, "no schematic" end
    local out = whole(s.outputItemID)
    if not out then return nil, "no item output" end
    local qty = whole(s.quantityMin)
    if not qty then return nil, "output quantity unknown" end
    local E = rawget(_G, "Enum")
    local basic = type(E) == "table" and E.CraftingReagentType and E.CraftingReagentType.Basic or 0
    local order = {}
    local slots = s.reagentSlotSchematics
    if not dense(slots) then return nil, "reagent list unreadable" end
    for _, slot in ipairs(slots) do
        if type(slot) ~= "table" then return nil, "reagent list unreadable" end
        -- No reagentType means a basic reagent ([addon] KorwinEconomy reads Forever schematics the same way).
        local isBasic = slot.reagentType == nil or slot.reagentType == basic
        if isBasic then
            local n = whole(slot.quantityRequired)
            if not n then return nil, "reagent quantity unknown" end
            if not dense(slot.reagents) or not slot.reagents[1] then return nil, "reagent list unreadable" end
            -- A slot with several accepted items: the cheapest is chosen when priced (Analyze).
            local ids = {}
            for _, r in ipairs(slot.reagents) do
                local rid = type(r) == "table" and whole(r.itemID or (type(r.reagent) == "table" and r.reagent.itemID))
                if not rid then return nil, "reagent unknown" end
                ids[#ids + 1] = rid
            end
            order[#order + 1] = { ids = ids, qty = n }
        elseif slot.required ~= false then -- optional slots (required = false) are left empty
            return nil, slot.required and "needs a special reagent" or "unknown reagent slot" -- fail closed
        end
    end
    if #order == 0 then return nil, "no reagents" end
    local rec = { name = s.name, outputID = out, qty = qty, slots = order, live = true }
    if ns.db and owner then
        ns.db.recipeDataV2 = type(ns.db.recipeDataV2) == "table" and ns.db.recipeDataV2 or {}
        local by = ns.db.recipeDataV2[owner]
        if type(by) ~= "table" then by = {}; ns.db.recipeDataV2[owner] = by end
        by[id] = { name = s.name, outputID = out, qty = qty, slots = order }
    end
    return rec
end

-- One recipe priced: { recipeID, name, outputID, qty, reagents = { { itemID, qty, price, source, merchant } },
-- cost, vendor = Deals.Craft result or nil, vendorWhy, ah = { unit, profit, liquid } or nil, ahWhy } or nil and
-- a reason. today: for the AH target.
function Crafts.Analyze(id, today, owner, catalogRecipe)
    local rec, why = catalogRecipe
    if not rec then rec, why = Crafts.Recipe(id, owner) end
    if not rec then return nil, why end
    local byID, reagents, candidates = {}, {}, {}
    for _, slot in ipairs(rec.slots) do
        local best, bestSrc, bestID, bestQ
        for _, rid in ipairs(slot.ids) do
            candidates[#candidates + 1] = rid
            local p, src, q = Crafts.ReagentPrice(rid)
            if p and (not best or p < best) then best, bestSrc, bestID, bestQ = p, src, rid, q end
        end
        if not best then return nil, "a reagent has no price" end
        local r = byID[bestID]
        if r then
            r.qty = r.qty + slot.qty
        else
            r = { itemID = bestID, qty = slot.qty, price = best, source = bestSrc, quote = bestQ }
            byID[bestID] = r
            reagents[#reagents + 1] = r
        end
    end
    local out = { recipeID = id, name = rec.name or ns.Prices.Item(rec.outputID),
        outputID = rec.outputID, qty = rec.qty, reagents = reagents,
        candidates = candidates, live = rec.live }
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
    elseif class.bindType == nil then
        out.ahWhy = "binding unknown"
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
    -- Current-character craft-to-disenchant estimates only; no transfer or funded speculation.
    local skill = ns.Disenchant and ns.Disenchant.skill
    if skill and rec.live and (not owner or owner == charKey()) then
        local de = ns.Disenchant.For(rec.outputID, skill)
        if de then
            out.de = { unit = de, total = de * rec.qty, profit = de * rec.qty - cost }
        end
    end
    return out
end

local function accountRecipes(now)
    local key, market, selected = charKey(), scope(), {}
    local all = ns.db and ns.db.recipes
    for owner, profs in pairs(type(all) == "table" and all or {}) do
        if type(owner) == "string" and type(profs) == "table" then
            for _, prof in pairs(profs) do
                local at = type(prof) == "table" and tonumber(prof.at)
                local recent = at and at > 0 and at <= now and now - at <= Crafts.RECIPE_DAYS * 86400
                local mine = owner == key
                if recent and (mine or (market and prof.scope == market)) and dense(prof.ids) then
                    for _, id in ipairs(prof.ids) do
                        local prior = selected[id]
                        if whole(id) and (not prior or (mine and not prior.mine)
                            or (mine == prior.mine and (at > prior.at
                                or (at == prior.at and owner < prior.owner)))) then
                            selected[id] = { owner = owner, mine = mine, at = at, prof = prof }
                        end
                    end
                end
            end
        end
    end
    return selected
end

-- Remembered recipes of this character with a profitable outcome: vendor-backed first (P0), then AH-only (P1),
-- each by profit per craft. Also { [reason] = n } for recipes left out. Cached for a minute or
-- until recipes or reagent listings change.
local cache, skippedCache, cacheAt, cacheOwner, cacheScope = nil, nil, -1, nil, nil
function Crafts.Rows()
    local now = time and time() or 0
    if cache and not Crafts.dirty and cacheOwner == charKey() and cacheScope == scope()
        and now >= cacheAt and now - cacheAt < 60 then return cache, skippedCache end
    local rows, skipped, today = {}, {}, ns.Flips.Today()
    for id, src in pairs(accountRecipes(now)) do
        do
            local r, why = Crafts.Analyze(id, today, src.owner)
            local sure = r and r.vendor and r.vendor.profit >= ns.Flips.MinFor("vendor")
            local market = r and ((r.ah and r.ah.profit >= ns.Flips.MinFor("relist"))
                or (r.de and r.de.profit >= ns.Flips.MinFor("relist")))
            if r and not sure and not market then
                why = (r.vendor or r.ah or r.de) and "not profitable" or r.vendorWhy
            end
            if sure or market then
                r.profession, r.rememberedAt, r.owner = src.prof.name, src.at, src.owner
                r.crafter = not src.mine and (src.prof.who or "another character") or nil
                rows[#rows + 1] = r
            else
                skipped[why or "?"] = (skipped[why or "?"] or 0) + 1
            end
        end
    end
    local function best(r)
        if r.vendor and r.vendor.profit >= ns.Flips.MinFor("vendor") then return 1, r.vendor.profit end
        return 0, math.max(r.ah and r.ah.profit or 0, r.de and r.de.profit or 0)
    end
    table.sort(rows, function(a, b)
        local ka, pa = best(a)
        local kb, pb = best(b)
        if ka ~= kb then return ka > kb end
        if pa ~= pb then return pa > pb end
        return a.recipeID < b.recipeID
    end)
    local parts = {}
    for why, n in pairs(skipped) do parts[#parts + 1] = why .. "=" .. n end
    table.sort(parts)
    ns.Log("crafts: %d profitable; left out %s", #rows, #parts > 0 and table.concat(parts, ", ") or "none")
    cacheOwner, cacheScope = charKey(), scope()
    cache, skippedCache, cacheAt, Crafts.dirty = rows, skipped, now, false
    return rows, skipped
end

-- Catalogue discovery is display-only: never feed catalogue recipes into the funded allocator.
local CATALOG_LINES = { [171] = "Alchemy", [164] = "Blacksmithing", [333] = "Enchanting",
    [202] = "Engineering", [165] = "Leatherworking", [197] = "Tailoring", [182] = "Herbalism",
    [186] = "Mining", [393] = "Skinning", [185] = "Cooking", [356] = "Fishing", [129] = "First Aid" }

function Crafts.ReadCharacter()
    local key, market = charKey(), scope()
    local list, info = rawget(_G, "GetProfessions"), rawget(_G, "GetProfessionInfo")
    if not (key and ns.db and type(list) == "function" and type(info) == "function") then return end
    local ok, a, b, c, d, e, f = pcall(list)
    if not ok then return end
    local profs = {}
    for _, idx in pairs({ a, b, c, d, e, f }) do
        local okI, _, _, rank, _, _, _, line = pcall(info, idx)
        if not okI or not whole(line) or not whole(rank) then return end
        profs[line] = rank
    end
    ns.db.craftersV2 = type(ns.db.craftersV2) == "table" and ns.db.craftersV2 or {}
    ns.db.craftersV2[key] = { who = type(UnitName) == "function" and UnitName("player") or "You",
        profs = profs, scope = market, at = time and time() or 0 }
    Crafts.dirty = true
end

local function catalogSkills(now)
    local key, market, profs = charKey(), scope(), {}
    local all = ns.db and ns.db.craftersV2
    for owner, ch in pairs(type(all) == "table" and all or {}) do
        local at = type(ch) == "table" and tonumber(ch.at)
        if at and at > 0 and at <= now and now - at <= Crafts.RECIPE_DAYS * 86400
            and (owner == key or (market and ch.scope == market)) and type(ch.profs) == "table" then
            for line, rank in pairs(ch.profs) do
                if CATALOG_LINES[line] and whole(rank) then
                    local p = profs[line]
                    if not p or rank > p.rank then
                        profs[line] = { rank = rank, who = owner == key and "You" or ch.who or "Alt" }
                    end
                end
            end
        end
    end
    return profs
end

-- Each frame examines at most a small batch, with a time budget when the client provides a clock.
-- The known-recipe plan remains independent; no aged catalogue snapshot is ever used to fund a purchase.
local catalogRows, catalogKnown, catalogJob, catalogFrame = {}, nil, nil, nil
local function buildCatalog(known, now, profs)
    local rows, seen = {}, {}
    for _, r in ipairs(known) do seen[r.recipeID] = true end
    local today = ns.Flips.Today()
    for line, data in pairs(type(ns.recipeCatalog) == "table" and ns.recipeCatalog or {}) do
        local p = profs[line]
        if p and type(data) == "string" then
            for entry in string.gmatch(data, "[^;]+") do
                local id, out, qty, skill, learn, regs =
                    entry:match("^(%d+),(%d+),(%d+),(%d+),([%w?]+),([%d:|]+)$")
                id, out, qty, skill = whole(id), whole(out), whole(qty), whole(skill)
                if id and out and qty and skill and not seen[id] then
                    local slots, valid = {}, true
                    for pair in regs:gmatch("[^|]+") do
                        local item, n = pair:match("^(%d+):(%d+)$")
                        item, n = whole(item), whole(n)
                        if not item or not n then valid = false; break end
                        slots[#slots + 1] = { ids = { item }, qty = n }
                    end
                    if valid and #slots > 0 then
                        local r = Crafts.Analyze(id, today, nil, { outputID = out, qty = qty, slots = slots })
                        if r and ((r.vendor and r.vendor.profit >= ns.Flips.MinFor("vendor"))
                            or (r.ah and r.ah.profit >= ns.Flips.MinFor("relist"))) then
                            r.catalogOnly, r.profession = true, CATALOG_LINES[line]
                            r.crafter = p.who
                            r.learn = learn == "t" and "trainer" or learn == "a" and "automatic"
                                or learn:match("^i%d+$") and ("recipe item " .. learn:sub(2)) or "unknown source"
                            r.skill, r.rank = skill, p.rank
                            rows[#rows + 1] = r
                            seen[id] = true
                        end
                    end
                end
                coroutine.yield()
            end
        end
    end
    table.sort(rows, function(a, b)
        local ap = a.vendor and a.vendor.profit or a.ah.profit
        local bp = b.vendor and b.vendor.profit or b.ah.profit
        return ap == bp and a.recipeID < b.recipeID or ap > bp
    end)
    return rows, now
end

function Crafts.DisplayRows()
    local known = Crafts.Rows()
    if known ~= catalogKnown then
        catalogRows, catalogKnown, catalogJob = {}, known, nil
        local now, owner, market = time and time() or 0, charKey(), scope()
        local profs = catalogSkills(now)
        if next(profs) and type(CreateFrame) == "function" then
            catalogJob = coroutine.create(function() return buildCatalog(known, now, profs) end)
            catalogFrame = catalogFrame or CreateFrame("Frame")
            catalogFrame:SetScript("OnUpdate", function()
                if not catalogJob or Crafts.dirty or cache ~= known or charKey() ~= owner
                    or scope() ~= market or time() < now or time() - now >= 60 then
                    catalogJob = nil
                else
                    local clock = rawget(_G, "debugprofilestop")
                    local start = type(clock) == "function" and clock()
                    for _ = 1, 20 do
                        local ok, result = coroutine.resume(catalogJob)
                        if not ok then
                            ns.Log("catalogue: %s", tostring(result)); catalogJob = nil; break
                        end
                        if coroutine.status(catalogJob) == "dead" then
                            catalogRows, catalogJob = result, nil
                            ns.Changed("buy")
                            break
                        end
                        if start and clock() - start >= 4 then break end
                    end
                end
                if not catalogJob then catalogFrame:SetScript("OnUpdate", nil) end
            end)
        end
    end
    local rows = {}
    for _, r in ipairs(known) do rows[#rows + 1] = r end
    for _, r in ipairs(catalogRows) do rows[#rows + 1] = r end
    return rows
end

-- Every recipe of the game, for the "All recipes" view: { recipeID, line, profession, name, outputID, qty, skill,
-- learn, slots | why } parsed once from RecipeData.lua (priced list and the rest). why: "no item to sell",
-- "random output", "reagents unreadable": such recipes are listed, never priced.
local allRecipes
local OTHER_WHY = { e = "no item to sell", r = "random output", x = "reagents unreadable" }
function Crafts.AllRecipes()
    allRecipes = allRecipes or Crafts.AllRecipesFrom(ns.recipeCatalog, ns.recipeOther)
    return allRecipes
end

function Crafts.AllRecipesFrom(catalog, otherList)
    local list, names = {}, type(ns.recipeNames) == "table" and ns.recipeNames or {}
    local function learnText(l)
        return l == "t" and "trainer" or l == "a" and "automatic" or (l and l:match("^i%d+$"))
            and ("recipe: " .. (ns.Prices.Item(tonumber(l:sub(2))) or ("item " .. l:sub(2)))) or "unknown source"
    end
    for line, data in pairs(type(catalog) == "table" and catalog or {}) do
        for id, out, qty, skill, learn, regs in string.gmatch(type(data) == "string" and data or "",
            ";?(%d+),(%d+),(%d+),(%d+),([%w?]+),([%d:|]+)") do
            local slots = {}
            for item, n in regs:gmatch("(%d+):(%d+)") do
                slots[#slots + 1] = { ids = { tonumber(item) }, qty = tonumber(n) }
            end
            id = tonumber(id)
            list[#list + 1] = { recipeID = id, line = line, profession = CATALOG_LINES[line], name = names[id],
                outputID = tonumber(out), qty = tonumber(qty), skill = tonumber(skill), learn = learnText(learn),
                learnRaw = learn,
                slots = slots }
        end
    end
    for line, data in pairs(type(otherList) == "table" and otherList or {}) do
        for id, out, why, skill, learn in string.gmatch(type(data) == "string" and data or "",
            ";?(%d+),(%d+),(%a),(%d+),([%w?]+)") do
            id = tonumber(id)
            list[#list + 1] = { recipeID = id, line = line, profession = CATALOG_LINES[line], name = names[id],
                outputID = tonumber(out) ~= 0 and tonumber(out) or nil, skill = tonumber(skill),
                learn = learnText(learn), why = OTHER_WHY[why] or "not priced" }
        end
    end
    table.sort(list, function(a, b)
        if a.line ~= b.line then return (a.profession or "") < (b.profession or "") end
        if a.skill ~= b.skill then return a.skill < b.skill end
        return a.recipeID < b.recipeID
    end)
    return list
end

-- Who on the account knows recipe id, and who has its profession: returns known (names), best { who, rank } of
-- the profession, both from saved data (recipe lists read within RECIPE_DAYS; professions saved at login).
local function whoFor(id, line)
    local names, best, now = {}, nil, time and time() or 0
    for owner, profs in pairs(ns.db and type(ns.db.recipes) == "table" and ns.db.recipes or {}) do
        for _, prof in pairs(type(profs) == "table" and profs or {}) do
            local at = type(prof) == "table" and tonumber(prof.at)
            if at and now - at <= Crafts.RECIPE_DAYS * 86400 and dense(prof.ids) then
                for _, rid in ipairs(prof.ids) do
                    if rid == id then
                        names[#names + 1] = owner == charKey() and "You" or (prof.who or "Alt")
                        break
                    end
                end
            end
        end
    end
    for owner, ch in pairs(ns.db and type(ns.db.craftersV2) == "table" and ns.db.craftersV2 or {}) do
        local rank = type(ch) == "table" and type(ch.profs) == "table" and whole(ch.profs[line])
        if rank and (not best or rank > best.rank) then
            best = { who = owner == charKey() and "You" or (ch.who or "Alt"), rank = rank }
        end
    end
    table.sort(names)
    return names, best
end

-- One recipe's status for the "All recipes" view: text, kind ("profit", "sure", "none", "learn", "skill",
-- "nobody", "unavailable") and who. Priced with cached prices like the profitable list (an estimate).
function Crafts.RecipeStatus(e)
    local names, best = whoFor(e.recipeID, e.line)
    local known = (e.skill or 0) > 0 -- 0: the skill needed is not known (a recipe only Blizzard's data lists)
    local who
    if #names > 0 then who = table.concat(names, ", ")
    elseif best and not known then who = "learn?: " .. best.who
    elseif best and best.rank >= (e.skill or 0) then who = "learn: " .. best.who
    elseif best then who = string.format("%s %d/%d", best.who, best.rank, e.skill or 0)
    else who = "nobody" end
    if e.why then return "unavailable: " .. e.why, "unavailable", who end
    local r, why = Crafts.Analyze(e.recipeID, ns.Flips.Today(), nil, { outputID = e.outputID, qty = e.qty,
        slots = e.slots })
    local status, kind
    if not r then
        status, kind = "no price: " .. tostring(why), "none"
    elseif r.vendorWhy == "output has no vendor price" and not r.ah then -- the output has no value to compare
        status, kind = "no price for what it makes (" .. tostring(r.ahWhy or "no AH price") .. ")", "none"
    elseif r.vendor and r.vendor.profit >= ns.Flips.MinFor("vendor") then
        status, kind = "+" .. ns.Money.Short(r.vendor.profit) .. " sure", "sure"
    elseif r.ah and r.ah.profit >= ns.Flips.MinFor("relist") then
        status, kind = "~+" .. ns.Money.Short(r.ah.profit) .. " AH", "profit"
    else
        status, kind = "not profitable", "none"
    end
    if #names == 0 then
        kind = best and best.rank >= (e.skill or 0) and "learn" or best and "skill" or "nobody"
        status = status .. (kind == "learn" and not known and "; skill needed and source not known"
            or kind == "learn" and ("; learn from " .. e.learn) or kind == "skill"
            and ("; needs " .. tostring(e.profession) .. " " .. e.skill) or "; nobody has " .. tostring(e.profession))
    end
    return status, kind, who
end

-- Every item a remembered recipe could use (all candidates of every slot): their listings are kept when read.
function Crafts.IsReagent(itemID)
    for _, r in ipairs(cache or {}) do
        for _, id in ipairs(r.candidates or {}) do if id == itemID then return true end end
    end
    return false
end

function Crafts.OnListings(itemID, listings, full, ownUnknown, bad)
    local n = 0
    for _, l in ipairs(listings) do n = n + l.quantity end
    ns.Log("crafts: reagent %d listings read: %d units%s", itemID, n, (full and (bad or 0) == 0 and not ownUnknown)
        and "" or " (incomplete or own auctions unknown: not planned)")
    ns.Changed("buy")
    if Crafts.shopping then Crafts.Shopping() end
end

-- A shopping list is a transient allocation snapshot, never a persistent Auctionator buy instruction.
function Crafts.ClearShopping(reason)
    local s = Crafts.shopping
    Crafts.shopping = nil
    if s and s.sig then ns.Print("Shopping list invalidated: " .. reason .. ". Recheck before buying.") end
end

-- " (you have 12; Alt: 40)" from the account snapshots, so nobody buys what a character already holds; "" if none.
function Crafts.HeldNote(itemID)
    local h = ns.Bags and ns.Bags.Held and ns.Bags.Held(itemID)
    if not h then return "" end
    local parts = {}
    if h.mine > 0 then parts[1] = "you have " .. h.mine end
    for i = 1, math.min(#h.others, 2) do parts[#parts + 1] = h.others[i].who .. ": " .. h.others[i].n end
    return #parts > 0 and (" (" .. table.concat(parts, "; ") .. ")") or ""
end

function Crafts.ShoppingLines(name, a)
    local M, ids = ns.Money.Format, {}
    for id in pairs(a.buys or {}) do ids[#ids + 1] = id end
    table.sort(ids)
    local lines = { string.format("Shopping list: %d x %s", a.qty, tostring(name)) }
    local used = {}
    for id, n in pairs(a.used or {}) do
        used[#used + 1] = string.format("%d x %s", n, ns.Prices.Item(id) or ("item " .. id))
    end
    table.sort(used)
    if #used > 0 then lines[#lines + 1] = "  From your bags (do not buy): " .. table.concat(used, ", ") end
    for _, id in ipairs(ids) do
        local b = a.buys[id]
        lines[#lines + 1] = string.format("  %d x %s, total at most %s%s", b.units,
            ns.Prices.Item(id) or ("item " .. id), M(b.cost), Crafts.HeldNote(id))
    end
    lines[#lines + 1] = string.format("Total at most %s; margin %s. Buy cheapest first; recheck after a purchase.",
        M(a.cost), M(a.profit))
    return lines
end

function Crafts.Shopping(force)
    local s, now = Crafts.shopping, time and time() or 0
    if not s then return false end
    if not ns.Handoff.ahOpen or s.owner ~= charKey() or now < s.at
        or now - s.at > ns.Depth.FRESH_SECONDS then
        Crafts.ClearShopping("session expired")
        return false
    end
    local gold = GetMoney and GetMoney()
    local alloc = ns.Depth.Plan(ns.Flips.BuyRows(gold), gold)
    local a = alloc["craft:" .. s.recipeID]
    if not a or a.likely then
        if s.sig then Crafts.ClearShopping("no funded plan") end
        return false
    end
    local lines = Crafts.ShoppingLines(s.name, a)
    local sig = table.concat(lines, "\n")
    if force or sig ~= s.sig then
        s.sig = sig
        for _, line in ipairs(lines) do ns.Print(line) end
    end
    return true
end

ns.AddCommand("list", "- recheck the selected craft's live shopping allocation", function()
    if not Crafts.Shopping(true) then ns.Print("No current shopping plan. Check a craft with the AH open.") end
end)

-- Plans for the shared allocation (Deals.Allocate). A vendor-backed craft is planned only when every reagent has
-- fresh, complete AH listings (Depth.Book) and the recipe was read from the profession window within
-- RECIPE_DAYS. Merchant prices are leads: a merchant reagent without such listings keeps the recipe unplanned
-- (packs are bought whole and stock changes, so the player confirms at the merchant). At most MAX_CRAFTS per
-- recipe (bag space and crafting time).
Crafts.MAX_CRAFTS = 200
Crafts.RECIPE_DAYS = 7
function Crafts.Plans()
    local plans = {}
    local minProfit = ns.Flips.MinFor("vendor")
    local now = time and time() or 0
    for _, r in ipairs((Crafts.Rows())) do
        local current = r.owner == charKey() and r.live and r.rememberedAt and now >= r.rememberedAt
            and now - r.rememberedAt <= Crafts.RECIPE_DAYS * 86400
        if r.vendor and r.vendor.profit >= minProfit and current then
            local ok, need = true, {}
            for _, g in ipairs(r.reagents) do
                if not ns.Depth.Book(g.itemID) then ok = false end
                need[#need + 1] = { itemID = g.itemID, qty = g.qty }
            end
            if ok then
                plans[#plans + 1] = { key = "craft:" .. r.recipeID, kind = "craft", sure = true, reagents = need,
                    revenue = r.vendor.revenue, minProfit = minProfit, maxCrafts = Crafts.MAX_CRAFTS }
            end
        end
    end
    return plans
end

-- Search every reagent candidate of a craft (merchant ones too: the AH may be cheaper or have stock) through
-- the same guarded search as a Buy click (AH open, not in combat, scan superseded). You buy and craft.
function Crafts.Search(r)
    Crafts.ClearShopping("new craft selected")
    if r.de and not (r.vendor and r.vendor.profit >= ns.Flips.MinFor("vendor")) then
        return ns.Print("Disenchant estimate only: no purchase plan until yields and sale costs are verified.")
    end
    if r.catalogOnly then
        return ns.Print("Catalogue estimate: check " .. tostring(r.learn) .. " on the crafter before buying.")
    end
    if r.crafter or r.owner ~= charKey() or not r.live then
        return ns.Print("Recipe estimate only: verify on its crafter before buying reagents.")
    end
    local names = {}
    for _, id in ipairs(r.candidates or {}) do
        local name = ns.Prices.Item(id)
        if not name then return ns.Print("Item data still loading: try again in a moment.") end
        names[#names + 1] = name
    end
    local status, busy = ns.Handoff.SearchNames(names)
    if status == "busy" then
        ns.Print(string.format("Not now (%s): click again in a moment.", tostring(busy)))
    elseif status == "ok" then
        Crafts.shopping = { recipeID = r.recipeID, name = r.name, owner = charKey(), at = time and time() or 0 }
        ns.Print(string.format("Searching the reagents for %s: FIREForever reads the listings and plans how many "
            .. "to craft. You buy and craft.", tostring(r.name)))
    elseif status == "closed" then
        ns.Print("Open the auction house first.")
    elseif status == "combat" then
        ns.Print("Not in combat.")
    else
        ns.Print("Search the reagents in the AH yourself: Auctionator's search failed or is not available.")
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
        if not okI or type(line) ~= "number" then return end -- any unreadable profession: no evidence, keep all
        known[line] = true
    end
    if not next(known) then return end
    for skill, prof in pairs(mine) do
        if not known[skill] then
            mine[skill] = nil
            Crafts.dirty = true
            ns.Log("crafts: %s no longer known: its recipes are forgotten", tostring(prof.name))
        end
    end
end

-- Combat secrets: no argument is compared, coerced or joined before each is checked not to be secret and to be
-- of the expected type (anything else: ignored).
local function safe(...)
    local issecret = rawget(_G, "issecretvalue")
    for i = 1, select("#", ...) do
        local v = select(i, ...)
        if type(issecret) == "function" then
            local ok, secret = pcall(issecret, v)
            if not ok or secret then return false end
        end
    end
    return true
end

-- Crafting in the ledger: a finished craft of a recipe this character knows (UNIT_SPELLCAST_SUCCEEDED, recipe
-- ID = spell ID: check 33) moves its reagents' purchase cost to the output. Only recipes whose reagents are
-- certain are recorded: every slot accepts one item (a slot with alternatives would need the bag change to know
-- which was used: left out and logged). Output quantity is the recipe's minimum.
-- Only a recipe whose consumption and output are certain is recorded: the live schematic (never a saved or
-- catalogue copy), a fixed output quantity (min = max), no optional or special slot (the player may have used
-- it), and every reagent slot accepting exactly one item. Anything else is skipped and counted (L.craftsSkipped):
-- its reagents then stay in Stock at their cost, which Profit says.
function Crafts.CraftEvent(spellID, castGUID, now)
    if not safe(spellID, castGUID, now) then return nil, "protected value" end
    if type(spellID) ~= "number" or not whole(spellID) or type(castGUID) ~= "string" or castGUID == ""
        or type(now) ~= "number" then
        return nil, "no cast"
    end
    local s = schematic(spellID, true)
    if type(s) ~= "table" then return nil, "no live schematic" end
    local out, qmin, qmax = whole(s.outputItemID), whole(s.quantityMin), whole(s.quantityMax)
    if not out then return nil, "no item output" end
    if not qmin or qmin ~= qmax then return nil, "output quantity varies or is unknown" end
    local slots = s.reagentSlotSchematics
    if not dense(slots) or not slots[1] then return nil, "reagent list unreadable" end
    local E = rawget(_G, "Enum")
    local basic = type(E) == "table" and E.CraftingReagentType and E.CraftingReagentType.Basic or 0
    local reagents = {}
    for _, slot in ipairs(slots) do
        if type(slot) ~= "table" or not (slot.reagentType == nil or slot.reagentType == basic) then
            return nil, "an optional or special reagent slot"
        end
        local n = whole(slot.quantityRequired)
        if not n or not dense(slot.reagents) then return nil, "reagent list unreadable" end
        if #slot.reagents ~= 1 then return nil, "a reagent slot accepts several items" end
        local r = slot.reagents[1]
        local id = type(r) == "table" and whole(r.itemID or (type(r.reagent) == "table" and r.reagent.itemID))
        if not id then return nil, "reagent unknown" end
        reagents[#reagents + 1] = { item = ns.Prices.Item(id) or ("item " .. id), itemID = id, qty = n }
    end
    return { id = "craft|" .. castGUID, kind = "craft", t = math.floor(now), item = ns.Prices.Item(out)
        or (type(s.name) == "string" and s.name) or ("item " .. out), itemID = out, qty = qmin, gross = 0,
        reagents = reagents }
end

-- This character's remembered recipe IDs, so other spells (combat, travel) are ignored at once.
local function known(spellID)
    local key = charKey()
    local mine = key and ns.db and type(ns.db.recipes) == "table" and ns.db.recipes[key]
    for _, prof in pairs(type(mine) == "table" and mine or {}) do
        for _, id in ipairs(type(prof) == "table" and type(prof.ids) == "table" and prof.ids or {}) do
            if id == spellID then return true end
        end
    end
    return false
end

local function onCast(_, unit, castGUID, spellID)
    if not safe(unit, castGUID, spellID) then return end
    if type(unit) ~= "string" or type(castGUID) ~= "string" or type(spellID) ~= "number" then return end
    if unit ~= "player" or not ns.db or not ns.Ledger or not known(spellID) then return end
    local ev, why = Crafts.CraftEvent(spellID, castGUID, time and time() or 0)
    if not ev then
        local L = ns.db.ledger
        L.craftsSkipped = (tonumber(L.craftsSkipped) or 0) + 1
        ns.Changed("ledger")
        return ns.Log("ledger: craft %s not recorded: %s", tostring(spellID), tostring(why))
    end
    local ok, err = ns.Ledger.Add(ns.db, ev)
    ns.Log("ledger: craft %s x%d recorded: %s", ev.item, ev.qty, tostring(ok == true and "ok" or err or ok))
    if ok then ns.Changed("ledger") end
end

ns.RegisterEvent("UNIT_SPELLCAST_SUCCEEDED", onCast)
ns.RegisterEvent("TRADE_SKILL_SHOW", function() Crafts.Remember() end)
ns.RegisterEvent("TRADE_SKILL_LIST_UPDATE", function()
    Crafts.Forget()
    Crafts.Remember()
end)
ns.RegisterEvent("NEW_RECIPE_LEARNED", function()
    Crafts.Forget()
    Crafts.Remember()
end)
ns.RegisterEvent("PLAYER_LOGIN", function() Crafts.Prune(); Crafts.ReadCharacter() end)
ns.RegisterEvent("SKILL_LINES_CHANGED", function()
    Crafts.Forget()
    Crafts.Prune()
    Crafts.ReadCharacter()
end)


-- What to learn (Learn.lua): the whole recipe list priced and ranked by profession, computed in small steps
-- (a few ms per frame). Shown only: nothing here funds a purchase. The result is tied to the context it was made
-- in (LearnContext: market confirmation, skills, settings, day); when that changes, the cache is dropped and a
-- running job is thrown away and restarted, and results expire after LEARN_SECONDS (prices move).
-- Returns rows (nil while a run is working), the time they were made, and whether sales figures were available.
Crafts.LEARN_SECONDS = 120
local learnRows, learnAt, learnKey, learnJob, learnJobKey, learnFrame, learnSales

function Crafts.LearnContext(now)
    local profs = catalogSkills(now)
    local lines = {}
    for line, p in pairs(profs) do lines[#lines + 1] = line .. "=" .. p.rank end
    table.sort(lines)
    -- Sales figures available? Any item will do: the reason says whether the faction AH is confirmed and open.
    local n, why = ns.Prices.SoldPerDay(2589)
    local sales = n ~= nil or why == "not in sales data"
    return table.concat({ tostring(sales),
        tostring(ns.Handoff and ns.Handoff.ahOpen or false), table.concat(lines, ","),
        tostring(ns.Setting("staleDays")), tostring(ns.Flips.MinFor("vendor")), tostring(ns.Flips.MinFor("relist")),
        tostring(ns.Flips.Today()), tostring(charKey()) }, "|"), profs
end

local function learnEnv(profs)
    local today = ns.Flips.Today()
    local stale = ns.Setting("staleDays") or 2
    local salesSeen = false
    local env = {
        recipes = Crafts.AllRecipes(),
        analyze = function(r)
            if not r.slots then return nil end
            local a = Crafts.Analyze(r.recipeID, today, nil, { outputID = r.outputID, qty = r.qty, slots = r.slots })
            if not a then return nil end
            for _, g in ipairs(a.reagents) do
                if g.source == "merchant?" then return nil end -- cached merchant price: a lead, not evidence
            end
            return ns.Learn.Conservative(a, function(id)
                local st = ns.Flips.StatsFor(ns.db, id, today, nil)
                return st and (st.days or 0) >= ns.Flips.MIN_DAYS and st.median or nil
            end, function(id)
                local p, age = ns.Prices.Auction(id), ns.Prices.AuctionAge(id)
                return p and age and age <= stale and p or nil
            end)
        end,
        sold = function(id)
            local n = ns.Prices.SoldPerDay(id)
            if n then salesSeen = true end
            return n
        end,
        skill = function(line) return profs[line] and profs[line].rank or 0 end,
        learnCost = function(raw)
            if raw == "t" or raw == "a" then return 0 end
            local id = raw and tonumber(raw:match("^i(%d+)$"))
            if not id then return nil end
            local p, age = ns.Prices.Auction(id), ns.Prices.AuctionAge(id)
            if p and age and age <= stale then return p end
            return nil
        end,
        minSure = ns.Flips.MinFor("vendor"), minEst = ns.Flips.MinFor("relist"),
        yield = coroutine.yield,
    }
    return env, function() return salesSeen end
end

function Crafts.LearnRows(force)
    local now = time and time() or 0
    local key, profs = Crafts.LearnContext(now)
    if learnRows and learnKey ~= key then learnRows, learnAt, learnKey, learnSales = nil, nil, nil, nil end
    if learnRows and not force and now - (learnAt or 0) < Crafts.LEARN_SECONDS then
        return learnRows, learnAt, learnSales
    end
    learnRows, learnAt, learnKey, learnSales = nil, nil, nil, nil -- expired (or forced): never shown while redone
    if learnJob and learnJobKey ~= key then learnJob = nil end -- made for another context: thrown away
    if not learnJob and type(CreateFrame) == "function" then
        local env, sawSales = learnEnv(profs)
        local job = coroutine.create(function() return ns.Learn.Evaluate(env) end)
        learnJob, learnJobKey = job, key
        learnFrame = learnFrame or CreateFrame("Frame")
        learnFrame:SetScript("OnUpdate", function()
            local clock = rawget(_G, "debugprofilestop")
            local start = type(clock) == "function" and clock()
            for _ = 1, 40 do
                if learnJob ~= job then break end -- replaced or thrown away
                if Crafts.LearnContext(time and time() or 0) ~= key then
                    learnJob = nil -- the market context changed mid-run: no mixed ranking
                    ns.Log("learn: context changed during the run, restarting")
                    ns.Changed("learn")
                    break
                end
                local ok, result = coroutine.resume(job)
                if not ok then
                    ns.Log("learn: %s", tostring(result)); learnJob = nil; break
                end
                if coroutine.status(job) == "dead" then
                    learnRows, learnAt, learnKey, learnSales, learnJob = result, now, key, sawSales(), nil
                    ns.Log("learn: ranked %d tracks (sales figures %s)", #result, learnSales and "used" or "missing")
                    ns.Changed("learn")
                    break
                end
                if start and clock() - start >= 4 then break end
            end
            if learnJob ~= job then learnFrame:SetScript("OnUpdate", nil) end
        end)
    end
    return learnRows, learnAt, learnSales
end
