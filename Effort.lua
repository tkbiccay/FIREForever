-- FIREForever - Effort: the player's active time in each cycle step, the denominator of gold per hour.
-- Copyright (C) 2026 tkbiccay
-- This program is free software: you can redistribute it and/or modify it under the
-- terms of the GNU General Public License v3 or later. See LICENSE for details.
--
-- Time with a trading window open counts: auction house, mailbox, merchant, profession window. A span is capped
-- (MAX_SPAN) so a window left open while away does not count as work. Saved per day, kept KEEP_DAYS.
-- Engine (Add, Total) is pure; the event wiring at the bottom is the adapter. Lua 5.1, plain ASCII.
local _, ns = ...
ns = ns or {}
local Effort = {}
ns.Effort = Effort

Effort.MAX_SPAN = 30 * 60
Effort.KEEP_DAYS = 90
Effort.STEPS = { "ah", "mail", "vendor", "craft" }

-- Adds seconds of step on day (whole days since the epoch) to db.effort, capped per span; prunes old days.
function Effort.Add(db, day, step, seconds)
    if type(db) ~= "table" or type(day) ~= "number" or type(seconds) ~= "number" or seconds <= 0 then return end
    if type(db.effort) ~= "table" then db.effort = {} end
    local d = db.effort[day]
    if type(d) ~= "table" then
        d = {}
        db.effort[day] = d
        for k in pairs(db.effort) do
            if type(k) ~= "number" or k <= day - Effort.KEEP_DAYS then db.effort[k] = nil end
        end
    end
    d[step] = (tonumber(d[step]) or 0) + math.floor(math.min(seconds, Effort.MAX_SPAN) + 0.5)
end

-- Seconds per step and in total from fromDay to toDay (inclusive); nil fromDay = everything kept.
function Effort.Total(db, fromDay, toDay)
    local by, total = {}, 0
    for day, d in pairs(type(db) == "table" and type(db.effort) == "table" and db.effort or {}) do
        if type(day) == "number" and type(d) == "table" and (not fromDay or day >= fromDay)
            and (not toDay or day <= toDay) then
            for _, step in ipairs(Effort.STEPS) do
                local s = tonumber(d[step]) or 0
                by[step], total = (by[step] or 0) + s, total + s
            end
        end
    end
    return total, by
end

-- Gold per hour: profit (copper) over active seconds, or nil under MIN_SECONDS (too little time to mean much).
Effort.MIN_SECONDS = 10 * 60
function Effort.PerHour(profit, seconds)
    if type(profit) ~= "number" or type(seconds) ~= "number" or seconds < Effort.MIN_SECONDS then return nil end
    return math.floor(profit * 3600 / seconds)
end

-- Adapter: open spans per step, closed by the matching event or at logout.
local open = {}
local function now() return type(GetTime) == "function" and GetTime() or nil end
local function start(step) open[step] = open[step] or now() end
local function stop(step)
    local t0, t1 = open[step], now()
    open[step] = nil
    if t0 and t1 and ns.db then Effort.Add(ns.db, ns.Flips.Today(), step, t1 - t0) end
end
local EVENTS = {
    AUCTION_HOUSE_SHOW = { "ah", start }, AUCTION_HOUSE_CLOSED = { "ah", stop },
    MAIL_SHOW = { "mail", start }, MAIL_CLOSED = { "mail", stop },
    MERCHANT_SHOW = { "vendor", start }, MERCHANT_CLOSED = { "vendor", stop },
    TRADE_SKILL_SHOW = { "craft", start }, TRADE_SKILL_CLOSE = { "craft", stop },
}
for event, how in pairs(EVENTS) do
    ns.RegisterEvent(event, function() how[2](how[1]) end)
end
ns.RegisterEvent("PLAYER_LOGOUT", function()
    for _, step in ipairs(Effort.STEPS) do stop(step) end
end)
