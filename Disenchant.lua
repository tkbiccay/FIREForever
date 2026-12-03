-- FIREForever - Disenchant: what disenchanting an item is likely worth, for enchanters.
-- Copyright (C) 2026 tkbiccay
-- This program is free software: you can redistribute it and/or modify it under the
-- terms of the GNU General Public License v3 or later. See LICENSE for details.
--
-- The uncommon (green) disenchant table and wand exclusions below are adapted from Disenchantry, used under
-- its MIT License:
--
--   MIT License
--
--   Copyright (c) 2026 x_Raven_x
--   Copyright (c) 2026 Rakuga
--
--   Permission is hereby granted, free of charge, to any person obtaining a copy
--   of this software and associated documentation files (the "Software"), to deal
--   in the Software without restriction, including without limitation the rights
--   to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
--   copies of the Software, and to permit persons to whom the Software is
--   furnished to do so, subject to the following conditions:
--
--   The above copyright notice and this permission notice shall be included in all
--   copies or substantial portions of the Software.
--
--   THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
--   IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
--   FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
--   AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
--   LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
--   OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
--   SOFTWARE.
--
-- Its source: https://warcraft.wiki.gg/wiki/Disenchanting_tables (original-era item levels; Forever keeps them).
-- Engine (Results, Value, Required) is pure; Skill reads the client. Lua 5.1, plain ASCII.
local _, ns = ...
ns = ns or {}
local Disenchant = {}
ns.Disenchant = Disenchant

-- Uncommon: min, max item level, dust, essence, shard IDs, armor dust %, armor essence %, weapon dust %,
-- weapon essence %, dust min, max, essence min, max quantity. A shard (the rest of 100%) always yields one.
local UNCOMMON = {
    { 5, 15, 10940, 10938, nil, 80, 20, 20, 80, 1, 2, 1, 2 },
    { 16, 20, 10940, 10939, 10978, 75, 20, 20, 75, 2, 3, 1, 2 },
    { 21, 25, 10940, 10998, 10978, 75, 15, 15, 75, 4, 6, 1, 2 },
    { 26, 30, 11083, 11082, 11084, 75, 20, 20, 75, 1, 2, 1, 2 },
    { 31, 35, 11083, 11134, 11138, 75, 20, 20, 75, 2, 5, 1, 2 },
    { 36, 40, 11137, 11135, 11139, 75, 20, 20, 75, 1, 2, 1, 2 },
    { 41, 45, 11137, 11174, 11177, 75, 20, 20, 75, 2, 5, 1, 2 },
    { 46, 50, 11176, 11175, 11178, 75, 20, 20, 75, 1, 2, 1, 2 },
    { 51, 55, 11176, 16202, 14343, 75, 20, 22, 75, 2, 5, 1, 2 },
    { 56, 60, 16204, 16203, 14344, 75, 20, 22, 75, 1, 2, 1, 2 },
    { 61, 65, 16204, 16203, 14344, 75, 20, 22, 75, 2, 5, 2, 3 },
}
-- Enchanter-made wands cannot be disenchanted (Disenchantry's exclusion list, classic and Forever).
-- Rare seed results from Disenchantry (MIT); verify on Forever before any funded use.
local RARE = { { 5, 25, 10978 }, { 26, 30, 11084 }, { 31, 35, 11138 }, { 36, 40, 11139 },
    { 41, 45, 11177 }, { 46, 50, 11178 }, { 51, 55, 14343 }, { 56, 65, 14344, 20725 } }
local EXCLUDED = { [11287] = true, [11288] = true, [11289] = true, [11290] = true, [247789] = true,
    [249144] = true, [249234] = true, [249232] = true, [249237] = true, [249385] = true }
-- Enchanting skill needed for an uncommon item, by its item level ([web] warcraft.wiki.gg Disenchanting, a seed:
-- check 32 confirms it in game).
local SKILL = { { 20, 1 }, { 25, 25 }, { 30, 50 }, { 35, 75 }, { 40, 100 }, { 45, 125 }, { 50, 150 },
    { 55, 175 }, { 60, 200 }, { 65, 225 } }
Disenchant.ENCHANTING = 333 -- skill line

local function whole(n)
    return type(n) == "number" and n > 0 and n < math.huge and n == math.floor(n)
end
local function positive(n)
    return type(n) == "number" and n > 0 and n < math.huge
end

-- Possible results of disenchanting one item: { { itemID, chance %, min, max }, ... }, or nil and a reason.
-- info: Prices.Class result (quality, classID, level). Uncommon weapons and armor only, for now.
function Disenchant.Results(itemID, info)
    if type(info) ~= "table" or not info.cached then return nil, "item not cached" end
    if EXCLUDED[itemID] then return nil, "cannot be disenchanted" end
    if info.classID ~= 2 and info.classID ~= 4 then return nil, "not gear" end
    local level = info.level
    if not whole(level) then return nil, "item level unknown" end
    if info.quality == 3 then
        for _, row in ipairs(RARE) do
            if level >= row[1] and level <= row[2] then
                if row[4] then
                    return { { itemID = row[3], chance = 99.5, min = 1, max = 1 },
                        { itemID = row[4], chance = 0.5, min = 1, max = 1 } }
                end
                return { { itemID = row[3], chance = 100, min = 1, max = 1 } }
            end
        end
        return nil, "item level not in the table"
    end
    if info.quality ~= 2 then return nil, "not uncommon or rare" end
    for _, row in ipairs(UNCOMMON) do
        if type(level) == "number" and level >= row[1] and level <= row[2] then
            local weapon = info.classID == 2
            local dust, essence, essenceID = row[weapon and 8 or 6], row[weapon and 9 or 7], row[4]
            -- Forever: uncommon weapons of item level 21-30 give Greater Magic Essence (Disenchantry, from
            -- Wowhead's Forever data); armor keeps the classic essences.
            if weapon and level >= 21 and level <= 30 then essenceID = 10939 end
            local out = { { itemID = row[3], chance = dust, min = row[10], max = row[11] },
                { itemID = essenceID, chance = essence, min = row[12], max = row[13] } }
            if row[5] then out[3] = { itemID = row[5], chance = 100 - dust - essence, min = 1, max = 1 } end
            return out
        end
    end
    return nil, "item level not in the table"
end

-- Enchanting skill an uncommon item needs, or nil.
function Disenchant.Required(level)
    if not whole(level) then return nil end
    for _, s in ipairs(SKILL) do
        if level <= s[1] then return level >= 5 and s[2] or nil end
    end
    return nil
end

-- Expected copper from one disenchant: sum of chance x average quantity x value(material), rounded down.
-- value(itemID) -> copper per unit, or nil (then the whole value is unknown: no half-priced estimate).
function Disenchant.Value(results, value)
    if type(results) ~= "table" or #results == 0 then return nil, "no results" end
    local total, probability, count = 0, 0, 0
    for k in pairs(results) do
        if not whole(k) or k > #results then return nil, "invalid yield table" end
        count = count + 1
    end
    if count ~= #results then return nil, "invalid yield table" end
    for _, r in ipairs(results) do
        if type(r) ~= "table" or not whole(r.itemID) or not whole(r.min) or not whole(r.max)
            or r.min > r.max or not positive(r.chance) or r.chance > 100 then return nil, "invalid yield table" end
        local v = value(r.itemID)
        if not positive(v) then return nil, "a material has no price" end
        probability = probability + r.chance
        total = total + r.chance * (r.min + r.max) * v / 200
    end
    if math.abs(probability - 100) > 0.000001 or not positive(total) then return nil, "invalid yield table" end
    return math.floor(total)
end

-- This character's Enchanting skill, or nil when not an enchanter (or unreadable).
function Disenchant.Skill()
    local list, info = rawget(_G, "GetProfessions"), rawget(_G, "GetProfessionInfo")
    if type(list) ~= "function" or type(info) ~= "function" then return nil end
    local ok, a, b = pcall(list)
    if not ok then return nil end
    for _, idx in pairs({ a, b }) do
        local okI, _, _, rank, _, _, _, line = pcall(info, idx)
        if okI and line == Disenchant.ENCHANTING and whole(rank) then return rank end
    end
    return nil
end

-- What a material sells for on the AH after the cut, only if it sells (the relist liquidity gate), else nil.
function Disenchant.MaterialValue(itemID)
    local ah = ns.Prices.Auction(itemID)
    local age = ns.Prices.AuctionAge(itemID)
    if not positive(ah) or type(age) ~= "number" or age ~= age or age < 0
        or age > math.min(2, ns.Setting("staleDays") or 2) then return nil end
    local liquid = ns.Deals.Liquid(ns.AtrDB.Liquidity(itemID, ns.Flips.Today() - 1))
    return liquid and ns.Deals.Net(ah) or nil
end

-- Likely value of disenchanting one itemID for this character, or nil and a reason.
function Disenchant.For(itemID, skill)
    if not whole(skill) then return nil, "not an enchanter" end
    local info = ns.Prices.Class(itemID)
    local results, why = Disenchant.Results(itemID, info)
    if not results then return nil, why end
    local need = Disenchant.Required(info.level)
    if not need or skill < need then return nil, "needs Enchanting " .. tostring(need) end
    return Disenchant.Value(results, Disenchant.MaterialValue)
end

-- Only a live observed, exact-level, tradeable gear offer can become an advisory row.
-- Never a funded purchase or a destructive action; the yield/skill model is an unverified seed.
function Disenchant.Offer(itemID, key, buy, skill, source)
    if source or type(key) ~= "table" or key.itemID ~= itemID or not whole(key.itemLevel)
        or not positive(buy) then return nil end
    local info = ns.Prices.Class(itemID)
    if info.level ~= key.itemLevel or (info.bindType ~= 0 and info.bindType ~= 2 and info.bindType ~= 3) then
        return nil
    end
    local value = Disenchant.For(itemID, skill)
    if value and buy * 100 <= value * (100 - ns.Deals.DISCOUNT)
        and value - buy >= ns.Flips.MinFor("disenchant") then return value end
end

-- The skill, read at login and when skills change (not per item).
Disenchant.skill = nil
local function readSkill() Disenchant.skill = Disenchant.Skill() end
ns.RegisterEvent("PLAYER_LOGIN", readSkill)
ns.RegisterEvent("SKILL_LINES_CHANGED", readSkill)
