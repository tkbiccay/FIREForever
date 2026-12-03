-- FIREForever - Scan: one click runs the full AH browse the deal finder reads.
-- Copyright (C) 2026 tkbiccay
-- This program is free software: you can redistribute it and/or modify it under the
-- terms of the GNU General Public License v3 or later. See LICENSE for details.
--
-- Adapter. Started only by a player click (Overview NEXT STEP card or /fireforever scan). A small state
-- machine around the existing browse parser (Flips):
--   idle -> awaiting (one request out) -> page read -> throttled (wait for the AH) -> awaiting -> ...
-- Before EVERY request: AH open, Browse tab, not in combat, AH ready (CLAUDE.md, AH rules). A page is
-- accepted only while a request is out, only if Flips read it in this scan, and only if it made progress.
-- Any other search replacing ours, a failed read, a wrong tab, combat, AH close or 60 s without a page
-- stops the scan and says it is incomplete. Read-only. Lua 5.1, plain ASCII.

local _, ns = ...
ns = ns or {}

local Scan = { state = "idle", pages = 0, gen = 0 }
ns.Scan = Scan

Scan.MAX_PAGES = 200   -- stop after this many pages, whatever the client says
Scan.STUCK = 60        -- seconds without a page (or a ready AH) before the scan stops
Scan.last = nil        -- the latest finished scan: { at, why, complete, pages, items, deals, pending }
Scan.completeAt = nil  -- when the latest complete scan finished: the cycle's "scanned" evidence

local function now() return time and time() or 0 end

local function api()
    local a = C_AuctionHouse
    if type(a) ~= "table" then return nil end
    for _, f in ipairs({ "SendBrowseQuery", "RequestMoreBrowseResults", "HasFullBrowseResults",
        "IsThrottledMessageSystemReady", "GetBrowseResults" }) do
        if type(a[f]) ~= "function" then return nil end
    end
    return a
end

-- false when this client cannot be scanned with one click (no API, or the Browse tab or query could not
-- be confirmed): manual searches then count as the scan.
function Scan.Available() return api() ~= nil and not Scan.manualOnly end
function Scan.Active() return Scan.state ~= "idle" end

-- true on the Browse (buy) tab, false on another tab, nil when it cannot be told.
local function onBrowseTab()
    local f, modes = rawget(_G, "AuctionHouseFrame"), rawget(_G, "AuctionHouseFrameDisplayMode")
    if type(f) ~= "table" or type(modes) ~= "table" or f.displayMode == nil or modes.Buy == nil then return nil end
    return f.displayMode == modes.Buy
end

-- Why a request may not go out now (nil: it may), checked before every request.
local function blocked(a)
    if not a then return "no browse API" end
    if not ns.Handoff.ahOpen then return "AH closed" end
    if type(rawget(_G, "InCombatLockdown")) == "function" and InCombatLockdown() then return "combat" end
    local tab = onBrowseTab()
    if tab == nil then return "Browse tab unknown" end
    if not tab then return "left the Browse tab" end
    return nil
end

local function ready(a)
    local ok, r = pcall(a.IsThrottledMessageSystemReady)
    return ok and r == true
end

-- Watchdog: an active-only frame, independent of the window, stops a silent scan.
local dog
local function watch(on)
    if not dog and type(rawget(_G, "CreateFrame")) == "function" then
        dog = CreateFrame("Frame")
        dog:Hide()
        dog:SetScript("OnUpdate", function()
            if Scan.state ~= "idle" and now() - (Scan.at or 0) > Scan.STUCK then Scan.Stop("no reply") end
        end)
    end
    if dog then if on then dog:Show() else dog:Hide() end end
end

-- End the scan (any state). complete only on a full, cleanly read result list.
function Scan.Stop(why)
    if Scan.state == "idle" then return end
    local complete = why == "complete"
    Scan.state = "idle"
    watch(false)
    local s = ns.Flips.scan
    Scan.last = { at = now(), why = why, complete = complete, pages = Scan.pages, items = s.items, deals = s.deals,
        evaluated = s.evaluated, pending = math.max(0, s.pending - s.recovered - s.unresolved) }
    if complete then Scan.completeAt = Scan.last.at end
    ns.Log("scan: stopped (%s) after %d pages, %d items, %d deals, %d awaiting item data", why, Scan.pages,
        s.items, s.deals, Scan.last.pending)
    ns.Print(complete and string.format("Scan done: %d of %d items checked, %d deals%s. See Buy.", s.evaluated,
            s.items, s.deals, Scan.last.pending > 0 and string.format(", %d still loading item data",
            Scan.last.pending) or "")
        or string.format("Scan stopped (%s) after %d items, so some deals may be missing. Click Scan to try again.",
            why, s.items))
    ns.Changed("buy")
end

local function late() return now() - (Scan.at or 0) > Scan.STUCK end

-- Send the next request if everything still allows it, else wait for the AH or stop.
local function request()
    local first = not Scan.queried
    local a = api()
    local why = blocked(a)
    if why then return Scan.Stop(why) end
    if not ready(a) then
        Scan.state = "throttled"
        return
    end
    local ok, err
    if first then
        ok, err = pcall(a.SendBrowseQuery, { searchString = "", sorts = {}, filters = {}, itemClassFilters = {} })
    else
        ok, err = pcall(a.RequestMoreBrowseResults)
    end
    if not ok then
        ns.Log("scan: request error: %s", tostring(err))
        return Scan.Stop("request failed")
    end
    Scan.queried, Scan.state, Scan.at = true, "awaiting", now()
end

-- Player clicked Scan. Returns the message shown.
function Scan.Start()
    local msg
    if Scan.state ~= "idle" then
        msg = "A scan is already running (/fireforever scan stop)."
    else
        local a = api()
        local why = blocked(a)
        if why == "no browse API" then
            msg = "This client has no browse API: search the AH with an empty search box instead."
        elseif why == "AH closed" then
            msg = "Open the auction house first, then click Scan."
        elseif why == "combat" then
            msg = "Not in combat."
        elseif why == "Browse tab unknown" then
            Scan.manualOnly = true -- this client cannot be scanned safely: manual searches count instead
            msg = "Cannot confirm the AH Browse tab is open: search with an empty search box instead."
        elseif why then
            msg = "Switch the AH to its Browse tab (not Sell or Auctions), then click Scan."
        elseif not ready(a) then
            msg = "The AH is busy. Click Scan again in a moment."
        else
            Scan.gen, Scan.pages, Scan.at, Scan.queried, Scan.seen = Scan.gen + 1, 0, now(), false, {}
            ns.Handoff.posting = nil -- the scan replaces the sell item's listings
            ns.Flips.handoffUntil = nil -- our first page must restart the coverage counters
            Scan.state = "starting"
            watch(true)
            request()
            if Scan.state == "idle" then
                msg = "The scan could not start (" .. ((Scan.last and Scan.last.why) or "?") .. ")."
                if Scan.last and Scan.last.why == "request failed" then Scan.manualOnly = true end
            else
                ns.Log("scan: started")
                msg = "Scanning the auction house..."
                ns.Changed("buy")
            end
        end
    end
    ns.Print(msg)
    return msg
end

-- Asked by Flips before it reads a browse event: should this page be processed? A new search (UPDATED)
-- always is; an added page only while our request is out, after page 1, and not seen before in this scan.
function Scan.Expect(event, id)
    if Scan.state == "idle" or event ~= "AUCTION_HOUSE_BROWSE_RESULTS_ADDED" then return true end
    return Scan.state == "awaiting" and Scan.pages > 0 and not late() and not Scan.seen[id]
end

-- A browse event arrived (Flips has already read it, or skipped it). Accept it only as the page we
-- asked for, read cleanly in this scan, with new rows.
function Scan.OnResults(event)
    if Scan.state == "idle" then return end
    if late() then return Scan.Stop("no reply") end
    local first = Scan.pages == 0
    if event == "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" and not first then
        return Scan.Stop("another search replaced the scan")
    end
    local r = ns.Flips.lastRead
    if r and r.ignored and r.event == event then
        ns.Log("scan: %s ignored (repeat, or no request out for it)", tostring(event))
        return
    end
    if Scan.state ~= "awaiting" or (event == "AUCTION_HOUSE_BROWSE_RESULTS_ADDED" and first) then
        ns.Log("scan: %s ignored (no request out for it)", tostring(event))
        return
    end
    if not r or r.event ~= event or not r.ok or (r.bad or 0) > 0
        or (first and r.gen ~= ns.Flips.gen) or (not first and r.gen ~= Scan.flipsGen) then
        return Scan.Stop("results not readable")
    end
    if r.count == 0 and not first then return Scan.Stop("no progress") end
    if first then Scan.flipsGen = r.gen end
    Scan.seen[r.id], Scan.pages, Scan.at = true, Scan.pages + 1, now()
    local a = api()
    local why = blocked(a)
    if why then return Scan.Stop(why) end
    local okF, full = pcall(a.HasFullBrowseResults)
    if okF and full == true then return Scan.Stop("complete") end
    if Scan.pages >= Scan.MAX_PAGES then return Scan.Stop("page limit") end
    request()
end

-- The AH can take requests again: resume only if we were waiting for exactly that.
function Scan.OnReady()
    if Scan.state ~= "throttled" then return end
    if late() then return Scan.Stop("no reply") end
    request()
end

-- Another search (a Buy click asking Auctionator) would replace ours: stop first.
function Scan.Superseded(by)
    if Scan.state ~= "idle" then Scan.Stop(by) end
end

ns.RegisterEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", Scan.OnResults)
ns.RegisterEvent("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", Scan.OnResults)
ns.RegisterEvent("AUCTION_HOUSE_THROTTLED_SYSTEM_READY", Scan.OnReady)
ns.RegisterEvent("AUCTION_HOUSE_CLOSED", function() Scan.Stop("AH closed") end)
ns.AddCommand("scan", "- scan the whole AH (AH open on its Browse tab); scan stop ends it", function(args)
    if args[1] == "stop" then
        if Scan.state == "idle" then return ns.Print("No scan running.") end
        return Scan.Stop("stopped by you")
    end
    Scan.Start()
end)
