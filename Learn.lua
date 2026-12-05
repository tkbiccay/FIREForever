-- FIREForever - Learn: which profession is worth levelling, ranked by how fast it pays back.
-- Copyright (C) 2026 tkbiccay
-- This program is free software: you can redistribute it and/or modify it under the
-- terms of the GNU General Public License v3 or later. See LICENSE for details.
--
-- Pure engine (no WoW API): the adapter in Crafts.lua feeds it the game's recipe list and priced analyses.
-- For each profession it finds the crafts that make money at today's prices and asks what it costs to get
-- there. Only what the data supports is counted:
--   * sure: a vendor pays more than the reagents cost (fixed price). Daily profit assumes VENDOR_CRAFTS_PER_DAY.
--   * est:  AH resale at the relist target; daily units are capped at SHARE of the units sold per day.
--   * Levelling cost is a LOWER BOUND: one skill point per craft at the cheapest priced craft (the client data
--     says which skill a recipe needs, not how fast it levels). The true cost is higher.
--   * Recipes of unknown source, unknown skill or without prices are left out and counted, never guessed.
-- Lua 5.1, plain ASCII.

local _, ns = ...
ns = ns or {}

local Learn = {}
ns.Learn = Learn

Learn.VENDOR_CRAFTS_PER_DAY = 20 -- assumption, shown to the player: crafts of a sure recipe made per day
Learn.SHARE = 0.1                -- assumption: the share of a day's AH sales one seller can expect to take
Learn.TOP = 3                    -- recipes counted toward a profession's daily profit

local function whole(n) return type(n) == "number" and n >= 0 and n == math.floor(n) and n < 2 ^ 31 end

-- Cost guard against a cheap outlier: an AH-priced reagent whose current lowest sits below its own usual price
-- (median of at least the history gate) is costed at the usual price, so one bargain listing never makes a craft
-- look profitable. medianOf(itemID) -> usual price or nil. Returns a new analysis (the input is not changed).
function Learn.Conservative(a, medianOf)
    local cost, changed = 0, false
    for _, r in ipairs(a.reagents or {}) do
        local price = r.price
        if r.source == "AH" then
            local usual = medianOf(r.itemID)
            if usual and usual > price then price, changed = usual, true end
        end
        cost = cost + price * r.qty
    end
    if not changed then return a end
    local out = {}
    for k, v in pairs(a) do out[k] = v end
    out.cost = cost
    if a.vendor then out.vendor = { profit = a.vendor.revenue - cost, revenue = a.vendor.revenue } end
    if a.ah then
        out.ah = { unit = a.ah.unit, target = a.ah.target, net = a.ah.net, profit = a.ah.net - cost }
    end
    return out
end

-- env: { recipes = list of { recipeID, line, profession, name, outputID, qty, skill, learnRaw, slots },
--        analyze = function(recipe) -> analysis or nil (Crafts.Analyze result),
--        sold = function(itemID) -> units per day or nil,
--        skill = function(line) -> best rank on the account (0 if none),
--        learnCost = function(learnRaw) -> copper to learn the recipe, 0 (trainer, automatic) or nil (unknown),
--        minSure, minEst = minimum profit per craft, yield = optional function called per recipe }
-- Returns a list, best first: { line, name, have, need, daily, sure, levelling, payback, top = { recipe... },
-- left = { unknown = n, unpriced = n } }.
function Learn.Evaluate(env)
    local by = {}
    for _, r in ipairs(env.recipes) do
        local p = by[r.line]
        if not p then
            p = { line = r.line, name = r.profession or tostring(r.line), have = env.skill(r.line) or 0,
                cands = {}, cheapest = nil, left = { unknown = 0, unpriced = 0 } }
            by[r.line] = p
        end
        local skill = tonumber(r.skill)
        if r.slots and whole(skill) and skill > 0 then
            local a = env.analyze(r)
            if not a then
                p.left.unpriced = p.left.unpriced + 1
            else
                if not p.cheapest or (a.cost or math.huge) < p.cheapest.cost then
                    if a.cost and a.cost > 0 then p.cheapest = { cost = a.cost, skill = skill } end
                end
                local learnCost = env.learnCost(r.learnRaw)
                local sure = a.vendor and a.vendor.profit >= env.minSure and a.vendor.profit or nil
                local est = a.ah and a.ah.profit >= env.minEst and a.ah.profit or nil
                if (sure or est) and not learnCost then
                    p.left.unknown = p.left.unknown + 1
                elseif sure or est then
                    local day, kind, profit
                    if sure then
                        day, kind, profit = sure * Learn.VENDOR_CRAFTS_PER_DAY, "sure", sure
                    else
                        local sold = env.sold(r.outputID)
                        local units = sold and math.floor(sold * Learn.SHARE / math.max(r.qty or 1, 1)) or 0
                        day, kind, profit = est * units, "est", est
                    end
                    if day > 0 then
                        p.cands[#p.cands + 1] = { recipeID = r.recipeID, name = r.name or a.name,
                            outputID = r.outputID, skill = skill, kind = kind, profit = profit, daily = day,
                            learnCost = learnCost, cost = a.cost }
                    end
                end
            end
        else
            p.left.unknown = p.left.unknown + 1
        end
        if env.yield then env.yield() end
    end
    local out = {}
    for _, p in pairs(by) do
        table.sort(p.cands, function(a, b)
            if a.daily ~= b.daily then return a.daily > b.daily end
            return a.recipeID < b.recipeID
        end)
        local best = p.cands[1]
        if best then
            local top, seen, daily, sureAll, learn = {}, {}, 0, true, 0
            for _, c in ipairs(p.cands) do
                if c.skill <= best.skill and not seen[c.outputID] and #top < Learn.TOP then
                    seen[c.outputID] = true
                    top[#top + 1] = c
                    daily = daily + c.daily
                    learn = learn + c.learnCost
                    if c.kind ~= "sure" then sureAll = false end
                end
            end
            local climb = math.max(0, best.skill - p.have)
            local levelling = p.cheapest and (climb * p.cheapest.cost + learn) or nil
            out[#out + 1] = { line = p.line, name = p.name, have = p.have, need = best.skill, daily = daily,
                sure = sureAll, levelling = levelling, payback = levelling and daily > 0 and levelling / daily
                or nil, top = top, left = p.left, learn = learn }
        end
    end
    table.sort(out, function(a, b)
        if a.sure ~= b.sure then return a.sure end
        if (a.payback ~= nil) ~= (b.payback ~= nil) then return a.payback ~= nil end
        if a.payback and a.payback ~= b.payback then return a.payback < b.payback end
        if a.daily ~= b.daily then return a.daily > b.daily end
        return a.line < b.line
    end)
    return out
end
