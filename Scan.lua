-- FIREForever - Scan: one click runs the full AH browse the deal finder reads.
-- Copyright (C) 2026 tkbiccay
-- This program is free software: you can redistribute it and/or modify it under the
-- terms of the GNU General Public License v3 or later. See LICENSE for details.
--
-- Adapter. Started only by a player click (Overview NEXT STEP card or /fireforever scan) with the AH open
-- on its Browse tab. One request at a time, only when the client says the AH is ready (CLAUDE.md, AH
-- rules). Results go through the existing browse handler (Flips). Read-only. Lua 5.1, plain ASCII.

local _, ns = ...
ns = ns or {}

local Scan = { active = false, pages = 0, waiting = false }
ns.Scan = Scan

Scan.MAX_PAGES = 200   -- stop after this many pages, whatever the client says
Scan.STUCK = 60        -- seconds without a page before a running scan counts as dead

local function now() return time and time() or 0 end

local function ah()
    local a = C_AuctionHouse
    if type(a) ~= "table" then return nil end
    for _, f in ipairs({ "SendBrowseQuery", "RequestMoreBrowseResults", "HasFullBrowseResults",
        "IsThrottledMessageSystemReady" }) do
        if type(a[f]) ~= "function" then return nil end
    end
    return a
end

local function ready(a)
    local ok, r = pcall(a.IsThrottledMessageSystemReady)
    return ok and r == true
end

-- true on the Browse (buy) tab, false on another tab, nil when it cannot be told.
local function onBrowseTab()
    local f, modes = rawget(_G, "AuctionHouseFrame"), rawget(_G, "AuctionHouseFrameDisplayMode")
    if type(f) ~= "table" or type(modes) ~= "table" or f.displayMode == nil or modes.Buy == nil then return nil end
    return f.displayMode == modes.Buy
end

local function finish(why)
    if not Scan.active then return end
    Scan.active, Scan.waiting = false, false
    local s = ns.Flips.scan
    Scan.last = { at = now(), why = why, pages = Scan.pages, results = s.results, deals = s.deals }
    ns.Log("scan: stopped (%s) after %d pages, %d results, %d deals", why, Scan.pages, s.results, s.deals)
    ns.Print(string.format("Scan %s: %d items checked, %d deals. See Buy.",
        why == "complete" and "done" or ("stopped (" .. why .. ")"), s.items, s.deals))
    ns.Changed("buy")
end

local function more(a)
    if not ready(a) then
        Scan.waiting = true
        return
    end
    Scan.waiting = false
    local ok, err = pcall(a.RequestMoreBrowseResults)
    if not ok then
        ns.Log("scan: RequestMoreBrowseResults error: %s", tostring(err))
        return finish("request failed")
    end
    Scan.pages, Scan.at = Scan.pages + 1, now()
end

-- Player clicked Scan. Returns the message shown.
function Scan.Start()
    local msg
    local a = ah()
    if Scan.active and now() - (Scan.at or 0) > Scan.STUCK then finish("no reply") end
    if not ns.Handoff.ahOpen then
        msg = "Open the auction house first, then click Scan."
    elseif type(rawget(_G, "InCombatLockdown")) == "function" and InCombatLockdown() then
        msg = "Not in combat."
    elseif Scan.active then
        msg = "A scan is already running."
    elseif not a then
        msg = "This client has no browse API: search the AH with an empty search box instead."
    else
        local tab = onBrowseTab()
        if tab == nil then
            msg = "Cannot confirm the AH Browse tab is open: search with an empty search box instead."
        elseif not tab then
            msg = "Switch the AH to its Browse tab (not Sell or Auctions), then click Scan."
        elseif not ready(a) then
            msg = "The AH is busy. Click Scan again in a moment."
        else
            local ok, err = pcall(a.SendBrowseQuery, { searchString = "", sorts = {}, filters = {},
                itemClassFilters = {} })
            if not ok then
                ns.Log("scan: SendBrowseQuery error: %s", tostring(err))
                msg = "The AH refused the scan: search with an empty search box instead."
            else
                Scan.active, Scan.pages, Scan.at, Scan.waiting = true, 1, now(), false
                ns.Log("scan: started")
                msg = "Scanning the auction house..."
            end
        end
    end
    ns.Print(msg)
    return msg
end

-- A page arrived (after Flips has read it): ask for the next until the client has them all.
function Scan.OnResults()
    if not Scan.active then return end
    local a = ah()
    if not a then return finish("API gone") end
    Scan.at = now()
    local ok, full = pcall(a.HasFullBrowseResults)
    if ok and full then return finish("complete") end
    if Scan.pages >= Scan.MAX_PAGES then return finish("page limit") end
    more(a)
end

function Scan.OnReady()
    if Scan.active and Scan.waiting then
        local a = ah()
        if a then more(a) else finish("API gone") end
    end
end

ns.RegisterEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", Scan.OnResults)
ns.RegisterEvent("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", Scan.OnResults)
ns.RegisterEvent("AUCTION_HOUSE_THROTTLED_SYSTEM_READY", Scan.OnReady)
ns.RegisterEvent("AUCTION_HOUSE_CLOSED", function() finish("AH closed") end)
ns.AddCommand("scan", "- scan the whole AH (AH open on its Browse tab)", function() Scan.Start() end)
