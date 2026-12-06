-- FIREForever - Learn: which profession is worth levelling, ranked by how fast it pays back.
-- Copyright (C) 2026 tkbiccay
-- This program is free software: you can redistribute it and/or modify it under the
-- terms of the GNU General Public License v3 or later. See LICENSE for details.
--
-- Pure engine (no WoW API): the adapter in Crafts.lua feeds it the game's recipe list and priced analyses.
-- For each profession it finds the crafts that make money at today's prices and asks what it costs to get
-- there. Only what the data supports is counted:
--   * Two tracks per profession, never mixed: "sure" (the exit is a vendor at a fixed price) and "est" (AH resale).
--     Sure is the exit that is guaranteed; the profit still assumes reagents at their lowest listed price, for
--     the first craft: supply is not checked. Est is before deposits and rests on past prices (relist target).
--   * Illustrative scenario, not a forecast: at most CRAFTS_PER_DAY crafts a day in total per profession (best
--     profit first); AH crafts also capped at SHARE of the units sold per day.
--   * Levelling cost is an OPTIMISTIC lower bound: one skill point per craft at the cheapest priced craft of known
--     source that the target allows (the data says which skill a recipe needs, not how fast it levels).
--   * Recipes of unknown source, unknown skill or without prices are left out and counted, never guessed.
-- Lua 5.1, plain ASCII.

local _, ns = ...
ns = ns or {}

local Learn = {}
ns.Learn = Learn

Learn.CRAFTS_PER_DAY = 20        -- assumption, shown to the player: crafts made per day, all recipes together
Learn.SHARE = 0.1                -- assumption: the share of a day's AH sales one seller can expect to take
Learn.TOP = 3                    -- recipes counted toward a track's daily profit

local function whole(n) return type(n) == "number" and n >= 0 and n == math.floor(n) and n < 2 ^ 31 end

-- Cost guard against a cheap outlier: an AH-priced reagent whose current lowest sits below its own usual price
-- (median of at least the history gate) is costed at the usual price, so one bargain listing never makes a craft
-- look profitable. medianOf(itemID) -> usual price or nil. currentOf(itemID) -> fresh current lowest price of the
-- output or nil: the AH outcome is priced at the lower of its history target and the current price, and dropped
-- when there is no fresh current price. Returns a new analysis (the input is not changed).
function Learn.Conservative(a, medianOf, currentOf)
    local cost = 0
    for _, r in ipairs(a.reagents or {}) do
        local price = r.price
        if r.source == "AH" then
            local usual = medianOf(r.itemID)
            if usual and usual > price then price = usual end
        end
        cost = cost + price * r.qty
    end
    local out = {}
    for k, v in pairs(a) do out[k] = v end
    out.cost = cost
    if a.vendor then out.vendor = { profit = a.vendor.revenue - cost, revenue = a.vendor.revenue } end
    out.ah = nil
    if a.ah then
        local now = currentOf and currentOf(a.outputID)
        if now then
            local target = math.min(a.ah.target, now)
            local net = ns.Deals.Net(target * (a.qty or 1))
            out.ah = { unit = math.floor(net / (a.qty or 1)), target = target, net = net, profit = net - cost }
        else
            out.ahWhy = "no current output price"
        end
    end
    return out
end

-- One track's result from its candidates (cands: { recipeID, name, outputID, skill, profit, cap, learnCost }; cap =
-- most crafts a day the market takes, nil = no market limit) and the player's skill.
-- eligible: cheapest known-source craft allowed as the levelling baseline.
local function track(kind, p, cands, eligible)
    table.sort(cands, function(a, b)
        if a.profit ~= b.profit then return a.profit > b.profit end
        return a.recipeID < b.recipeID
    end)
    -- Best recipe: the one that earns most alone under the budget; the set is what it unlocks (skill <= its own).
    local best, bestDay
    for _, c in ipairs(cands) do
        local day = c.profit * math.min(c.cap or Learn.CRAFTS_PER_DAY, Learn.CRAFTS_PER_DAY)
        if not best or day > bestDay then best, bestDay = c, day end
    end
    if not best then return nil end
    local top, seen, left, daily, learn = {}, {}, Learn.CRAFTS_PER_DAY, 0, 0
    for _, c in ipairs(cands) do
        if left > 0 and c.skill <= best.skill and not seen[c.outputID] and #top < Learn.TOP then
            local n = math.min(c.cap or left, left)
            if n > 0 then
                seen[c.outputID] = true
                top[#top + 1] = { recipeID = c.recipeID, name = c.name, outputID = c.outputID, skill = c.skill,
                    profit = c.profit, crafts = n, learnCost = c.learnCost }
                left, daily, learn = left - n, daily + c.profit * n, learn + c.learnCost
            end
        end
    end
    -- Baseline: a priced, known-source craft the player can make NOW: skill <= the skill the player actually has
    -- (an unlearned profession: the verified starting rank, env.startRank, which is not known yet) and <= the
    -- target. The starting skill is never inferred from the catalogue. No accessible priced craft: "not priced".
    local ceiling = p.have > 0 and p.have or p.start
    local base
    for _, e in ipairs(ceiling and eligible or {}) do
        if e.skill <= best.skill and e.skill <= ceiling and (not base or e.cost < base.cost) then base = e end
    end
    -- The baseline recipe's own cost is paid once, unless it is already one of the counted crafts.
    if base then
        local counted = false
        for _, t in ipairs(top) do
            if t.recipeID == base.recipeID then counted = true end
        end
        if not counted then learn = learn + base.learnCost end
    end
    local climb = math.max(0, best.skill - (ceiling or p.have))
    local levelling = base and (climb * base.cost + learn) or nil
    return { line = p.line, name = p.name, kind = kind, sure = kind == "sure", have = p.have, need = best.skill,
        daily = daily, levelling = levelling, payback = levelling and daily > 0 and levelling / daily or nil,
        top = top, left = p.left, learn = learn }
end

-- env: { recipes = list of { recipeID, line, profession, name, outputID, qty, skill, learnRaw, slots },
--        analyze = function(recipe) -> analysis or nil (Crafts.Analyze result, made conservative),
--        sold = function(itemID) -> units per day or nil,
--        skill = function(line) -> best rank on the account (0 if none),
--        startRank = optional function(line) -> verified skill of a newly learned profession (nil: unknown),
--        learnCost = function(learnRaw) -> copper to learn the recipe, 0 (trainer, automatic) or nil (unknown),
--        minSure, minEst = minimum profit per craft, yield = optional function called per recipe }
-- Returns a list of tracks, "sure" ones first then by payback: { line, name, kind = "sure"|"est", have, need,
-- daily, levelling, payback, top = { recipe + crafts }, left = { unknown = n, unpriced = n } }.
function Learn.Evaluate(env)
    local by = {}
    for _, r in ipairs(env.recipes) do
        local p = by[r.line]
        if not p then
            p = { line = r.line, name = r.profession or tostring(r.line), have = env.skill(r.line) or 0,
                start = env.startRank and env.startRank(r.line), sure = {}, est = {}, eligible = {},
                left = { unknown = 0, unpriced = 0 } }
            by[r.line] = p
        end
        local skill = tonumber(r.skill)
        local learnCost = whole(skill) and skill > 0 and env.learnCost(r.learnRaw)
        if not (r.slots and whole(skill) and skill > 0) or not learnCost then
            p.left.unknown = p.left.unknown + 1
        else
            local a = env.analyze(r)
            if not a then
                p.left.unpriced = p.left.unpriced + 1
            else
                if a.cost and a.cost > 0 then
                    p.eligible[#p.eligible + 1] = { recipeID = r.recipeID, skill = skill, cost = a.cost,
                        learnCost = learnCost }
                end
                local sure = a.vendor and a.vendor.profit >= env.minSure and a.vendor.profit or nil
                local est = a.ah and a.ah.profit >= env.minEst and a.ah.profit or nil
                local name = r.name or a.name
                if sure then
                    p.sure[#p.sure + 1] = { recipeID = r.recipeID, name = name, outputID = r.outputID, skill = skill,
                        profit = sure, learnCost = learnCost }
                end
                if est then
                    local sold = env.sold(r.outputID)
                    local units = sold and math.floor(sold * Learn.SHARE / math.max(r.qty or 1, 1)) or 0
                    if units > 0 then
                        p.est[#p.est + 1] = { recipeID = r.recipeID, name = name, outputID = r.outputID,
                            skill = skill, profit = est, cap = units, learnCost = learnCost }
                    end
                end
            end
        end
        if env.yield then env.yield() end
    end
    local out = {}
    for _, p in pairs(by) do
        local s, e = track("sure", p, p.sure, p.eligible), track("est", p, p.est, p.eligible)
        if s then out[#out + 1] = s end
        if e then out[#out + 1] = e end
    end
    table.sort(out, function(a, b)
        if a.sure ~= b.sure then return a.sure end
        if (a.payback ~= nil) ~= (b.payback ~= nil) then return a.payback ~= nil end
        if a.payback and a.payback ~= b.payback then return a.payback < b.payback end
        if a.daily ~= b.daily then return a.daily > b.daily end
        if a.line ~= b.line then return a.line < b.line end
        return a.kind < b.kind
    end)
    return out
end
