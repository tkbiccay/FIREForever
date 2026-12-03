-- FIREForever - Effort: measured trading-window time, NOT active play time.
-- Copyright (C) 2026 tkbiccay
-- GNU General Public License v3 or later. See LICENSE.
local _, ns = ...
local Effort = {}
ns.Effort = Effort
Effort.MAX_SPAN, Effort.KEEP_DAYS, Effort.MIN_SECONDS = 1800, 90, 600
Effort.STEPS = { "ah", "mail", "vendor", "craft" }

local function finite(n)
    return type(n) == "number" and n == n and math.abs(n) < math.huge
end

local function stepOK(step)
    for _, k in ipairs(Effort.STEPS) do if k == step then return true end end
    return false
end

-- New schema: legacy overlapping counters are retained but never used to calculate a rate.
function Effort.Add(db, day, step, seconds)
    if type(db) ~= "table" or not finite(day) or day ~= math.floor(day) or day < 0
        or not stepOK(step) or not finite(seconds) or seconds <= 0 then return end
    if type(db.effortV2) ~= "table" then db.effortV2 = {} end
    local d = db.effortV2[day]
    if d == nil then
        d = {}
        db.effortV2[day] = d
        for k in pairs(db.effortV2) do
            if finite(k) and k <= day - Effort.KEEP_DAYS then db.effortV2[k] = nil end
        end
    end
    if type(d) ~= "table" then return end
    local total = 0
    for _, k in ipairs(Effort.STEPS) do
        local n = d[k] or 0
        if not finite(n) or n < 0 then return end
        total = total + n
    end
    if total > 86400 then return end
    d[step] = (d[step] or 0) + math.min(86400 - total, math.floor(math.min(seconds, Effort.MAX_SPAN) + 0.5))
end

-- Split a measured, exclusive interval at midnight UTC. Adapter caps each actual window span before adding.
function Effort.AddSpan(db, first, last, step)
    if not finite(first) or not finite(last) or first < 0 or last <= first
        or last - first > Effort.MAX_SPAN then return end
    first, last = math.floor(first), math.floor(last)
    while first < last do
        local day = math.floor(first / 86400)
        local cut = math.min(last, (day + 1) * 86400)
        Effort.Add(db, day, step, cut - first)
        first = cut
    end
end

function Effort.Total(db, fromDay, toDay)
    local by, total, valid = {}, 0, true
    local data = type(db) == "table" and db.effortV2
    if data ~= nil and type(data) ~= "table" then return 0, by, false end
    for day, d in pairs(data or {}) do
        if not finite(day) or day ~= math.floor(day) or day < 0 then
            valid = false
        elseif (not fromDay or day >= fromDay) and (not toDay or day <= toDay) then
            local sum = 0
            if type(d) ~= "table" then
                valid = false
            else
                for _, step in ipairs(Effort.STEPS) do
                    local n = d[step] or 0
                    if not finite(n) or n < 0 or n ~= math.floor(n) then valid = false; n = 0 end
                    by[step], sum = (by[step] or 0) + n, sum + n
                end
                if sum > 86400 then valid = false end
                total = total + sum
            end
        end
    end
    return total, by, valid
end

function Effort.PerHour(profit, seconds)
    if not finite(profit) or not finite(seconds) or seconds < Effort.MIN_SECONDS then return nil end
    return math.floor(profit * 3600 / seconds)
end

-- Only compare the same fully tracked completed UTC days. No all-time rate from a 90-day denominator.
function Effort.Rate(db, days, today)
    if not finite(days) or days < 1 or days ~= math.floor(days) or days >= Effort.KEEP_DAYS then return nil end
    local first, last = today - days, today - 1
    if not finite(db.effortSince) or db.effortSince > first then return nil end
    local seconds, _, valid = Effort.Total(db, first, last)
    if not valid or seconds < Effort.MIN_SECONDS then return nil end
    local r = ns.Ledger.Report(db, first * 86400, (last + 1) * 86400 - 1)
    if r.incomplete or (r.unknownUnits or 0) > 0 then return nil end
    return Effort.PerHour(r.profit, seconds), seconds
end

-- Each open window expires after MAX_SPAN. Overlapping windows count once, assigned to the first active
-- step in STEPS. Duplicate SHOW events never extend the cap. Time is monotonic, mapped to epoch seconds.
local open, last, anchor = {}, nil, nil
local function initialize()
    local wall = time and time()
    if not ns.db or not finite(wall) then return end
    local day = math.floor(wall / 86400)
    if not finite(ns.db.effortSince) then ns.db.effortSince = day + 1 end
end

local function transition(step, opening)
    local mono = type(GetTime) == "function" and GetTime()
    local wall = time and time()
    if not ns.db or not finite(mono) or not finite(wall) then return end
    initialize()
    if not last then last, anchor = mono, wall - mono end
    -- Clock discontinuity: drop the uncertain span and restart coverage conservatively.
    if mono < last or math.abs(wall - (anchor + mono)) > 5 then
        open, last, anchor = {}, mono, wall - mono
        ns.db.effortSince = math.floor(wall / 86400) + 1
    end
    local cursor = last
    while cursor < mono do
        local chosen, cut = nil, mono
        for _, k in ipairs(Effort.STEPS) do
            local stop = open[k]
            if stop and stop > cursor then
                chosen = chosen or k
                cut = math.min(cut, stop)
            end
        end
        if not chosen then break end
        Effort.AddSpan(ns.db, anchor + cursor, anchor + cut, chosen)
        cursor = cut
    end
    last = mono
    if step then
        if opening then open[step] = open[step] or (mono + Effort.MAX_SPAN) else open[step] = nil end
    else
        open, last, anchor = {}, nil, nil
    end
end

local EVENTS = {
    AUCTION_HOUSE_SHOW = { "ah", true }, AUCTION_HOUSE_CLOSED = { "ah", false },
    MAIL_SHOW = { "mail", true }, MAIL_CLOSED = { "mail", false },
    MERCHANT_SHOW = { "vendor", true }, MERCHANT_CLOSED = { "vendor", false },
    TRADE_SKILL_SHOW = { "craft", true }, TRADE_SKILL_CLOSE = { "craft", false },
}
for event, how in pairs(EVENTS) do
    ns.RegisterEvent(event, function() transition(how[1], how[2]) end)
end
ns.RegisterEvent("PLAYER_LOGIN", initialize)
ns.RegisterEvent("PLAYER_LOGOUT", function() transition() end)
