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
    local who = type(UnitName) == "function" and UnitName("player") or nil
    ns.db.recipes[key][skill] = { name = name, ids = ids, at = time and time() or 0, who = who }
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
local priceMemo -- itemID -> { price, source, quote } during one Rows() pass (recipes share reagents)
function Crafts.ReagentPrice(itemID)
    local m = priceMemo and priceMemo[itemID]
    if m then return m[1], m[2], m[3] end
    local p, src, q = Crafts.ReagentPriceUncached(itemID)
    if priceMemo then priceMemo[itemID] = { p, src, q } end
    return p, src, q
end

function Crafts.ReagentPriceUncached(itemID)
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

local schematics = {}
function Crafts.Forget() -- recipes or skills changed: read schematics again
    schematics, Crafts.dirty = {}, true
end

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

-- A table 1..n with no holes (a hole would make ipairs skip a mandatory slot silently).
local function dense(t)
    if type(t) ~= "table" then return false end
    local n = 0
    for _ in pairs(t) do n = n + 1 end
    return n == #t
end

-- Every recipe of the game (RecipeData.lua, ForeverDB.net data): recipeID -> { line, outputID, qty, skill, learn,
-- slots }, parsed once. Used for recipes no character has opened yet; a read schematic always wins.
Crafts.LINES = { [171] = "Alchemy", [164] = "Blacksmithing", [333] = "Enchanting", [202] = "Engineering",
    [165] = "Leatherworking", [197] = "Tailoring", [182] = "Herbalism", [186] = "Mining", [393] = "Skinning",
    [185] = "Cooking", [356] = "Fishing" }
function Crafts.Catalog()
    if Crafts.catalog then return Crafts.catalog end
    local catalog = {}
    Crafts.catalog = catalog
    for line, text in pairs(type(ns.recipeCatalog) == "table" and ns.recipeCatalog or {}) do
        for rid, out, qty, skill, learn, regs in string.gmatch(type(text) == "string" and text or "",
            ";(%d+),(%d+),(%d+),(%d+),([%w]+),([%d:|]+)") do
            local slots = {}
            for item, n in string.gmatch(regs, "(%d+):(%d+)") do
                slots[#slots + 1] = { ids = { tonumber(item) }, qty = tonumber(n) }
            end
            catalog[tonumber(rid)] = { line = line, outputID = tonumber(out), qty = tonumber(qty),
                skill = tonumber(skill), learn = learn, slots = slots }
        end
    end
    return catalog
end

-- Each character's professions, saved at login and when skills change: db.chars[GUID] = { who, profs =
-- { [skill line] = rank } }. Lets any character see who has the profession a recipe needs.
function Crafts.ReadCharacter()
    local key = charKey()
    local list, info = rawget(_G, "GetProfessions"), rawget(_G, "GetProfessionInfo")
    if not (key and ns.db and type(list) == "function" and type(info) == "function") then return end
    local ok, a, b, c, d, e, f = pcall(list)
    if not ok then return end
    local profs = {}
    for _, idx in pairs({ a, b, c, d, e, f }) do
        local okI, _, _, rank, _, _, _, line = pcall(info, idx)
        if not okI or type(line) ~= "number" or type(rank) ~= "number" then return end -- partial: keep the old
        profs[line] = rank
    end
    ns.db.chars = type(ns.db.chars) == "table" and ns.db.chars or {}
    ns.db.chars[key] = { who = type(UnitName) == "function" and UnitName("player") or nil, profs = profs }
    Crafts.dirty = true
end

-- Who can make recipe id, for the Who column: "knows" (names that have it), "learn" (names with the profession
-- and enough skill; it is learned from rec.learn), "skill" (has the profession, skill too low) or nil (nobody
-- on the account has the profession). Returns status, names (comma list), detail.
function Crafts.Who(id, known)
    if known and #known > 0 then return "knows", table.concat(known, ", ") end
    local cat = Crafts.Catalog()[id]
    if not cat then return nil end
    local can, low = {}, {}
    for _, ch in pairs(ns.db and type(ns.db.chars) == "table" and ns.db.chars or {}) do
        local rank = type(ch) == "table" and type(ch.profs) == "table" and tonumber(ch.profs[cat.line])
        local who = type(ch) == "table" and type(ch.who) == "string" and ch.who or "?"
        if rank and rank >= (cat.skill or 0) then can[#can + 1] = who
        elseif rank then low[#low + 1] = string.format("%s %d/%d", who, rank, cat.skill or 0) end
    end
    table.sort(can)
    table.sort(low)
    local how = cat.learn == "t" and "from a trainer" or cat.learn == "a" and "automatically"
        or cat.learn:match("^i%d+$") and ("from " .. (ns.Prices.Item(tonumber(cat.learn:sub(2))) or "a recipe"))
        or "(source unknown)"
    if #can > 0 then return "learn", table.concat(can, ", "), how end
    if #low > 0 then return "skill", table.concat(low, ", "), how end
    return nil
end

-- A recipe read on any character is kept (db.recipeData), so every character of the account (an AH or bank alt
-- too) can price and plan it without the profession. Stored as read; validated again when used.
local function stored(id)
    local d = ns.db and type(ns.db.recipeData) == "table" and ns.db.recipeData[id]
    if type(d) ~= "table" or type(d.slots) ~= "table" or not dense(d.slots) or #d.slots == 0 then return nil end
    if not whole(d.outputID) or not whole(d.qty) then return nil end
    for _, slot in ipairs(d.slots) do
        if type(slot) ~= "table" or not whole(slot.qty) or not dense(slot.ids) or not slot.ids[1] then return nil end
        for _, rid in ipairs(slot.ids) do if not whole(rid) then return nil end end
    end
    return { name = type(d.name) == "string" and d.name or nil, outputID = d.outputID, qty = d.qty, slots = d.slots }
end

local function keep(id, rec)
    if not ns.db then return end
    ns.db.recipeData = type(ns.db.recipeData) == "table" and ns.db.recipeData or {}
    ns.db.recipeData[id] = rec
end

-- What one craft needs and makes: { name, outputID, qty, reagents = { { itemID, qty } } } (repeated reagents
-- summed), or nil and a reason. Fails closed on anything unknown.
function Crafts.Recipe(id)
    local s = schematic(id)
    if not s then
        local d = stored(id)
        if d then return d end
        local c = Crafts.Catalog()[id]
        if c and #c.slots > 0 then return { outputID = c.outputID, qty = c.qty, slots = c.slots, catalog = true } end
        return nil, "no schematic"
    end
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
    local rec = { name = s.name, outputID = out, qty = qty, slots = order }
    keep(id, rec)
    return rec
end

-- One recipe priced: { recipeID, name, outputID, qty, reagents = { { itemID, qty, price, source, merchant } },
-- cost, vendor = Deals.Craft result or nil, vendorWhy, ah = { unit, profit, liquid } or nil, ahWhy } or nil and
-- a reason. today: for the AH target.
function Crafts.Analyze(id, today)
    local rec, why = Crafts.Recipe(id)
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
    local out = { recipeID = id, name = rec.name or ns.Prices.Item(rec.outputID), outputID = rec.outputID,
        qty = rec.qty, reagents = reagents,
        candidates = candidates }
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
    -- Disenchant outcome (an enchanter on the account): craft, disenchant, sell the materials. Blues give one shard
    -- each, so the yield is near certain and the market is the shard's: likely, never sure.
    local skill = ns.Disenchant and ns.Disenchant.skill
    if skill then
        local de, dwhy = ns.Disenchant.For(rec.outputID, skill)
        if de then
            local res = ns.Disenchant.Results(rec.outputID, ns.Prices.Class(rec.outputID))
            out.de = { unit = de, total = de * rec.qty, profit = de * rec.qty - cost, material = res[1].itemID }
        else
            out.deWhy = dwhy
        end
    end
    return out
end

-- Every character's remembered recipes: recipeID -> { profession, at, who, mine } (the most recent read wins;
-- `mine` when this character knows it). An AH or bank alt sees what its crafters can make.
local function accountRecipes()
    local key, out = charKey(), {}
    for k, profs in pairs(ns.db and type(ns.db.recipes) == "table" and ns.db.recipes or {}) do
        for _, prof in pairs(type(profs) == "table" and profs or {}) do
            local at = type(prof) == "table" and tonumber(prof.at) or nil
            for _, id in ipairs(type(prof) == "table" and type(prof.ids) == "table" and prof.ids or {}) do
                local o, mine = out[id], k == key
                local better = not o or (mine and not o.mine) or (not o.mine and not mine and (at or 0) > (o.at or 0))
                if better then
                    local names = o and o.names or {}
                    out[id] = { profession = prof.name, at = at, who = prof.who, mine = mine, names = names }
                end
                local names = out[id].names
                local w = type(prof.who) == "string" and prof.who or "?"
                local seen = false
                for _, n in ipairs(names) do if n == w then seen = true end end
                if not seen then names[#names + 1] = w end
            end
        end
    end
    return out
end

-- Remembered recipes of this character with a profitable outcome: vendor-backed first (P0), then AH-only (P1),
-- each by profit per craft. Also { [reason] = n } for recipes left out. Cached for a minute or
-- until recipes or reagent listings change.
local cache, skippedCache, cacheAt = nil, nil, -1
Crafts.YIELD_EVERY = 40 -- recipes between pauses when rebuilt in the background

-- Builds the rows; inside a coroutine it pauses every YIELD_EVERY recipes (Crafts.Rows runs it over frames).
local function build()
    local now = time and time() or 0
    local rows, skipped, today = {}, {}, ns.Flips.Today()
    local background = coroutine.running() ~= nil
    local done = 0
    priceMemo = {}
    -- Known recipes plus every catalog recipe of a profession someone on the account has.
    local all, profs = accountRecipes(), {}
    for _, ch in pairs(ns.db and type(ns.db.chars) == "table" and ns.db.chars or {}) do
        for line in pairs(type(ch) == "table" and type(ch.profs) == "table" and ch.profs or {}) do
            profs[line] = true
        end
    end
    for id, c in pairs(Crafts.Catalog()) do
        if not all[id] and profs[c.line] then all[id] = { profession = Crafts.LINES[c.line], catalogOnly = true } end
    end
    for id, src in pairs(all) do
        done = done + 1
        if background and done % Crafts.YIELD_EVERY == 0 then coroutine.yield() end
        do
            local r, why = Crafts.Analyze(id, today)
            local sure = r and r.vendor and r.vendor.profit >= ns.Flips.MinFor("vendor")
            local market = r and (r.ah and r.ah.profit >= ns.Flips.MinFor("relist")
                or r.de and r.de.profit >= ns.Flips.MinFor("relist"))
            if r and not sure and not market then
                why = (r.vendor or r.ah or r.de) and "not profitable" or r.vendorWhy
            end
            if sure or market then
                r.profession, r.rememberedAt = src.profession, src.at
                r.crafter = not src.mine and not src.catalogOnly and (src.who or "another character") or nil
                r.who, r.whoNames, r.whoHow = Crafts.Who(id, src.names)
                r.known = not src.catalogOnly
                rows[#rows + 1] = r
            else
                skipped[why or "?"] = (skipped[why or "?"] or 0) + 1
            end
        end
    end
    -- Craftable now first (someone knows it), then sure before market, then profit per craft.
    local function best(r)
        local k = r.known and 2 or 0
        if r.vendor and r.vendor.profit >= ns.Flips.MinFor("vendor") then return k + 1, r.vendor.profit end
        return k, math.max(r.ah and r.ah.profit or 0, r.de and r.de.profit or 0)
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
    priceMemo = nil
    return rows, skipped, now
end

-- Rows are rebuilt at once when something changed (Crafts.dirty: recipes, listings, skills); when only old
-- (prices move), the old rows are served while a rebuild runs in the background at BUDGET_MS per frame, so the
-- window never hitches on the full recipe list.
Crafts.BUDGET_MS = 4
local job, jobFrame
local function finish(rows, skipped, at)
    cache, skippedCache, cacheAt, Crafts.dirty = rows, skipped, at, false
end
local function step()
    local clock = rawget(_G, "debugprofilestop")
    local start = clock and clock()
    repeat
        if Crafts.dirty or not job then job = nil break end -- a change: the next Rows() rebuilds at once
        local ok, rows, skipped, at = coroutine.resume(job)
        if not ok then
            ns.Log("crafts: background rebuild failed: %s", tostring(rows))
            job = nil
        elseif coroutine.status(job) == "dead" then
            job = nil
            finish(rows, skipped, at)
            ns.Changed("buy")
        end
    until not job or not start or clock() - start > Crafts.BUDGET_MS
    if not job and jobFrame then jobFrame:SetScript("OnUpdate", nil) end
end

function Crafts.Rows()
    local now = time and time() or 0
    if cache and not Crafts.dirty and now - cacheAt < 60 then return cache, skippedCache end
    if cache and not Crafts.dirty and type(CreateFrame) == "function" then
        if not job then
            job = coroutine.create(build)
            jobFrame = jobFrame or CreateFrame("Frame")
            jobFrame:SetScript("OnUpdate", step)
        end
        return cache, skippedCache
    end
    job = nil
    local rows, skipped, at = build()
    finish(rows, skipped, at)
    return rows, skipped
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

-- Shopping list: the craft last clicked in Crafting. Once its reagents' listings are read, the plan's purchases
-- print in chat (item, how many, the most to pay per unit) and, when this Auctionator has the API, fill its
-- shopping list "FIREForever" with the exact names and quantities. Printed again only when the plan changes.
Crafts.shopping = nil -- { recipeID, name, crafter, sig }

-- Chat lines for a craft plan a = { qty, cost, profit, buys = { [itemID] = { units, cost, top } } }.
function Crafts.ShoppingLines(name, crafter, a)
    local M = ns.Money.Format
    local lines = { string.format("Shopping list for %d x %s (%s%s%s%s):", a.qty, tostring(name),
        a.likely and "likely +" or "+", M(a.profit), a.likely and ", then disenchant" or " sure",
        crafter and (", crafted by " .. crafter) or "") }
    local ids = {}
    for id in pairs(a.buys or {}) do ids[#ids + 1] = id end
    table.sort(ids)
    for _, id in ipairs(ids) do
        local b = a.buys[id]
        lines[#lines + 1] = string.format("  %d x %s, pay at most %s each (%s)", b.units,
            ns.Prices.Item(id) or ("item " .. id), M(b.top or 0), M(b.cost))
    end
    lines[#lines + 1] = string.format("  Total %s. Buy cheapest first%s.", M(a.cost),
        crafter and (", then mail them to " .. crafter) or "")
    return lines
end

local function auctionatorList(a)
    local atr = rawget(_G, "Auctionator")
    local v1 = type(atr) == "table" and type(atr.API) == "table" and atr.API.v1
    if type(v1) ~= "table" or type(v1.CreateShoppingList) ~= "function"
        or type(v1.ConvertToSearchString) ~= "function" then
        return false
    end
    local terms = {}
    for id, b in pairs(a.buys or {}) do
        local name = ns.Prices.Item(id)
        if not name then return false end
        local ok, term = pcall(v1.ConvertToSearchString, ns.Prices.CALLER_ID,
            { searchString = name, isExact = true, quantity = b.units })
        if not ok or type(term) ~= "string" then return false end
        terms[#terms + 1] = term
    end
    table.sort(terms)
    local ok, err = pcall(v1.CreateShoppingList, ns.Prices.CALLER_ID, "FIREForever", terms)
    if not ok then ns.Log("crafts: Auctionator shopping list failed: %s", tostring(err)) end
    return ok
end

function Crafts.Shopping()
    local s = Crafts.shopping
    if not s then return end
    local gold = GetMoney and GetMoney()
    local alloc = ns.Depth.Plan(ns.Flips.BuyRows(gold), gold)
    local a = alloc["craft:" .. s.recipeID]
    if not a then return end -- not planned (yet): listings still loading, unprofitable now, or no gold
    local sig = a.qty .. ":" .. a.cost
    if sig == s.sig then return end
    s.sig = sig
    for _, line in ipairs(Crafts.ShoppingLines(s.name, s.crafter, a)) do ns.Print(line) end
    if auctionatorList(a) then ns.Print("  Also in Auctionator's shopping lists as \"FIREForever\".") end
    ns.Log("crafts: shopping list for recipe %d: %d crafts, %d copper", s.recipeID, a.qty, a.cost)
end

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
        local current = r.rememberedAt and now - r.rememberedAt <= Crafts.RECIPE_DAYS * 86400
        local sure = r.vendor and r.vendor.profit >= minProfit
        local de = not sure and r.de and r.de.profit >= ns.Flips.MinFor("relist")
        if (sure or de) and current then
            local ok, need = true, {}
            for _, g in ipairs(r.reagents) do
                if not ns.Depth.Book(g.itemID) then ok = false end
                need[#need + 1] = { itemID = g.itemID, qty = g.qty }
            end
            if ok then
                if sure then
                    plans[#plans + 1] = { key = "craft:" .. r.recipeID, kind = "craft", sure = true, reagents = need,
                        revenue = r.vendor.revenue, minProfit = minProfit, maxCrafts = Crafts.MAX_CRAFTS }
                else
                    -- Disenchant crafts: market risk. Revenue keeps the deal margin (DISCOUNT) as a buffer, and the
                    -- number of crafts is what the material's market absorbs in a couple of days (Deals.RelistCap).
                    local liq = ns.AtrDB.Liquidity(r.de.material, ns.Flips.Today() - 1)
                    local cap = ns.Deals.RelistCap(liq and liq.sold, liq and liq.low)
                    local crafts = cap and math.max(1, math.floor(cap / r.qty)) or 0
                    if crafts > 0 then
                        plans[#plans + 1] = { key = "craft:" .. r.recipeID, kind = "craft", sure = false,
                            likely = true, reagents = need, minProfit = ns.Flips.MinFor("relist"),
                            revenue = math.floor(r.de.total * (100 - ns.Deals.DISCOUNT) / 100),
                            maxCrafts = math.min(Crafts.MAX_CRAFTS, crafts) }
                    end
                end
            end
        end
    end
    return plans
end

-- Search every reagent candidate of a craft (merchant ones too: the AH may be cheaper or have stock) through
-- the same guarded search as a Buy click (AH open, not in combat, scan superseded). You buy and craft.
function Crafts.Search(r)
    if not r.known then
        return ns.Print(string.format("%s: nobody on your account knows this recipe yet. %s", tostring(r.name),
            r.who == "learn" and string.format("%s can learn it %s.", r.whoNames, r.whoHow or "")
            or r.who == "skill" and string.format("Skill too low: %s.", r.whoNames)
            or "No character has the profession."))
    end
    Crafts.shopping = { recipeID = r.recipeID, name = r.name, crafter = r.crafter }
    local names = {}
    for _, id in ipairs(r.candidates or {}) do
        local name = ns.Prices.Item(id)
        if not name then return ns.Print("Item data still loading: try again in a moment.") end
        names[#names + 1] = name
    end
    local status = ns.Handoff.SearchNames(names)
    if status == "ok" then
        ns.Print(string.format("Searching the reagents for %s: your shopping list follows when the listings "
            .. "load. You buy and craft.", tostring(r.name)))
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

ns.RegisterEvent("TRADE_SKILL_SHOW", function() Crafts.Remember() end)
ns.RegisterEvent("TRADE_SKILL_LIST_UPDATE", function()
    Crafts.Forget()
    Crafts.Remember()
end)
ns.RegisterEvent("NEW_RECIPE_LEARNED", function()
    Crafts.Forget()
    Crafts.Remember()
end)
ns.RegisterEvent("PLAYER_LOGIN", function()
    Crafts.Prune()
    Crafts.ReadCharacter()
end)
ns.RegisterEvent("SKILL_LINES_CHANGED", function()
    Crafts.Forget()
    Crafts.Prune()
    Crafts.ReadCharacter()
end)

ns.AddCommand("list", "- print the shopping list of the craft you last clicked in Crafting again", function()
    if not Crafts.shopping then return ns.Print("Click a craft in Crafting first (AH open).") end
    Crafts.shopping.sig = nil
    Crafts.Shopping()
    if not Crafts.shopping.sig then
        ns.Print("No plan yet: the reagent listings are not read, or it is not profitable now.")
    end
end)
