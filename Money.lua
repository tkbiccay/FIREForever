-- FIREForever - Money: copper to text.
-- Copyright (C) 2026 tkbiccay
-- This program is free software: you can redistribute it and/or modify it under the
-- terms of the GNU General Public License v3 or later. See LICENSE for details.
--
-- Engine code: pure, no WoW API calls. Lua 5.1, plain ASCII.

local _, ns = ...
ns = ns or {}

local Money = {}
ns.Money = Money

local floor, abs, huge = math.floor, math.abs, math.huge

-- 12345 -> "1g 23s 45c". Zero parts are left out, 0 -> "0c", negatives get a leading "-".
-- Rounds to the nearest copper. Anything that is not a finite number returns "no price",
-- so a missing price is never shown as a made-up value.
function Money.Format(copper)
    if type(copper) ~= "number" or copper ~= copper or copper == huge or copper == -huge then
        return "no price"
    end
    local n = floor(abs(copper) + 0.5)
    if n == 0 then
        return "0c"
    end
    local gold = floor(n / 10000)
    local silver = floor(n / 100) % 100
    local cop = n % 100
    local parts = {}
    if gold > 0 then parts[#parts + 1] = string.format("%.0fg", gold) end
    if silver > 0 then parts[#parts + 1] = silver .. "s" end
    if cop > 0 then parts[#parts + 1] = cop .. "c" end
    return (copper < 0 and "-" or "") .. table.concat(parts, " ")
end

-- Compact form for narrow columns: whole gold when 1g or more ("12g"), else silver ("34s"), else copper.
-- Rounds down, so it never shows more than the amount. Invalid input: "?".
function Money.Short(copper)
    if type(copper) ~= "number" or copper ~= copper or copper == huge or copper == -huge then return "?" end
    local n, sign = floor(abs(copper)), copper < 0 and "-" or ""
    if n >= 10000 then return sign .. string.format("%.0fg", floor(n / 10000)) end
    if n >= 100 then return sign .. floor(n / 100) .. "s" end
    return sign .. n .. "c"
end

