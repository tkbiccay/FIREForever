-- FIREForever - Handoff: one click from a Buy or Sell row to the place where you act.
-- Copyright (C) 2026 tkbiccay
-- This program is free software: you can redistribute it and/or modify it under the
-- terms of the GNU General Public License v3 or later. See LICENSE for details.
--
-- Adapter. Never buys, posts or cancels. Buy rows: search the exact item in Auctionator's
-- shopping tab (public API MultiSearchExact) with the AH already open. Sell rows recommended for
-- the AH: put that item into the AH's own sell slot (SetPostItem) or, failing that, on the cursor;
-- you check the price and press Post. Nothing happens in combat or with the AH closed.
-- Lua 5.1, plain ASCII.

local _, ns = ...
ns = ns or {}

local Handoff = {}
ns.Handoff = Handoff

Handoff.ahOpen = false

local function money(c) return ns.Money.Format(c) end

-- Sell and post advice shows in the window's status line (not in chat); kind picks the colour: "info",
-- "post" (post it: green) or "skip" (do not post, or check first: amber). The text is also returned and logged.
local function tellKind(kind, fmt, ...)
    local msg = string.format(fmt, ...)
    ns.Log("handoff: %s", msg)
    if ns.Depth then ns.Depth.SetStatus(msg, kind) end
    return msg
end

local function say(fmt, ...) return tellKind("info", fmt, ...) end

local function inCombat()
    local f = rawget(_G, "InCombatLockdown")
    return type(f) == "function" and f()
end

-- Ask Auctionator to search one item exactly, so the client loads its listings. Never queries the AH
-- itself. Returns "ok", or why not: "closed" (AH not open), "combat", "manual" (no Auctionator search
-- or item name not cached), "failed".
function Handoff.Search(itemID, name, arm)
    if not ns.Prices.Item(itemID) then return Handoff.ahOpen and not inCombat() and "manual" or
        (not Handoff.ahOpen and "closed" or "combat") end
    return Handoff.SearchNames({ name }, arm)
end

-- Whether an item may sit in the AH Sell slot, apart from the price advice (which ends when its listings are
-- read). Needs positive evidence of a safe state: an item FIREForever placed counts until its bag slot is read as
-- unlocked or empty (a failed or unclear read keeps it), and with the AH open the frame must show a known
-- non-Sell tab (a hand-placed item cannot be seen; a missing frame, mode or constant counts as busy).
Handoff.held = nil -- { itemID, slot } placed by a Sell click; cleared on a confirmed release or AH close
Handoff.SAFE_TABS = { "Buy", "ItemBuy", "CommoditiesBuy", "Auctions" } -- Blizzard display modes with no Sell slot
-- A value the client hides in combat, or whose check fails, is never compared.
local function isHidden(v)
    local secret = rawget(_G, "issecretvalue")
    if type(secret) ~= "function" then return false end
    local ok, r = pcall(secret, v)
    return not ok or r == true
end
function Handoff.SellSlotBusy()
    local h = Handoff.held
    if h then
        local cc = rawget(_G, "C_Container")
        local get = type(cc) == "table" and cc.GetContainerItemInfo
        local okI, info = false, nil
        if type(get) == "function" then okI, info = pcall(get, h.slot[1], h.slot[2]) end
        if okI and info == nil then
            Handoff.held = nil -- the slot is empty: the item was posted or moved
        elseif okI and type(info) == "table" and not isHidden(info.isLocked) and info.isLocked == false then
            Handoff.held = nil -- back in the bag, unlocked
        else
            return true
        end
    end
    if not Handoff.ahOpen then return false end
    local f, modes = rawget(_G, "AuctionHouseFrame"), rawget(_G, "AuctionHouseFrameDisplayMode")
    if type(f) ~= "table" or type(modes) ~= "table" then return true end
    local mode = f.displayMode
    if isHidden(mode) then return true end
    if mode == nil then return not Handoff.AuctionatorShopping(f) end
    for _, name in ipairs(Handoff.SAFE_TABS) do -- only tabs known to hold no Sell slot are safe
        if modes[name] ~= nil and mode == modes[name] then return false end
    end
    return true
end

-- Auctionator's Shopping tab (verified in game, check 38: the AH display mode is nil there and
-- AuctionatorShoppingFrame is shown) has no Sell slot. Safe only when that is positively seen and neither
-- Auctionator's Selling tab nor a Blizzard sell frame is shown.
-- shown(frame): "absent" (no frame at all), true, false, or "unknown" (no IsShown method, an error, a hidden
-- value or anything but a boolean). Only "absent" and false count as not shown.
local function shown(frame)
    if frame == nil then return "absent" end
    if isHidden(frame) or type(frame) ~= "table" then return "unknown" end
    local isShown = frame.IsShown
    if type(isShown) ~= "function" then return "unknown" end
    local ok, v = pcall(isShown, frame)
    if not ok or isHidden(v) or type(v) ~= "boolean" then return "unknown" end
    return v
end
function Handoff.AuctionatorShopping(f)
    if shown(rawget(_G, "AuctionatorShoppingFrame")) ~= true then return false end
    -- Any of these may be nil, so not ipairs (it stops at the first nil).
    local others = { rawget(_G, "AuctionatorSellingFrame"), f.CommoditiesSellFrame, f.ItemSellFrame }
    for i = 1, 3 do
        local v = shown(others[i])
        if v ~= "absent" and v ~= false then return false end -- shown, or cannot tell
    end
    return true
end

-- Why no AH query may be started now (nil: it may). Fails closed: one-click scan running (its request may still
-- be out), an item possibly in the Sell slot (its listing query shares the throttle), or the AH not provably ready.
function Handoff.Busy()
    if ns.Scan and ns.Scan.Active() then return "a scan is running" end
    if Handoff.SellSlotBusy() then return "an item may be in the Sell slot: use the Buy tab" end
    local cah = rawget(_G, "C_AuctionHouse")
    local ready = type(cah) == "table" and cah.IsThrottledMessageSystemReady
    if type(ready) ~= "function" then return "AH readiness unknown" end
    local ok, r = pcall(ready)
    if not (ok and r == true) then return "the AH is busy" end
    return nil
end

-- The same for several items at once (a craft's reagents). Same answers as Search, plus "busy" (and why).
-- arm (optional): called after the old listings are dropped and just before the search is sent (a Buy click's
-- verdict context: results can arrive at once).
function Handoff.SearchNames(names, arm)
    if not Handoff.ahOpen then return "closed" end
    if inCombat() then return "combat" end
    local busy = Handoff.Busy()
    if busy then return "busy", busy end
    local a = rawget(_G, "Auctionator")
    local api = type(a) == "table" and type(a.API) == "table" and a.API.v1
    if type(api) ~= "table" or type(api.MultiSearchExact) ~= "function" or #names == 0 then return "manual" end
    for _, n in ipairs(names) do if type(n) ~= "string" or n == "" then return "manual" end end
    Handoff.posting = nil -- a new search replaces the sell item's listings
    if ns.Depth then ns.Depth.Invalidate("new search") end
    ns.Flips.handoffUntil = (time and time() or 0) + 10 -- its results must not reset scan coverage
    if arm then arm() end
    local ok, err = pcall(api.MultiSearchExact, ns.Prices.CALLER_ID, names)
    if not ok then
        ns.Log("handoff: MultiSearchExact error: %s", tostring(err))
        return "failed"
    end
    return "ok"
end

-- The item last placed in the sell slot, if within POST_SECONDS: its listings give the price to post.
Handoff.POST_SECONDS = 120
function Handoff.Posting(itemID)
    local p = Handoff.posting
    return p and p.itemID == itemID and (time and time() or 0) - p.at <= Handoff.POST_SECONDS or false
end

-- Listings for the item in the sell slot loaded (Blizzard searches it when it is placed): say the price per
-- unit to post at. Never sets the price or posts. Re-checks the item, its slot and its protection first.
-- A complete read ends the context; an incomplete one gives a provisional line once and keeps waiting.
-- Still selected for posting: the item sits locked (the sell frame holds it), unbound, in the slot placed,
-- and the AH is on a sell tab where that can be told. Anything else: no advice.
local function stillSelected(p, itemID)
    local c = C_Container
    if type(c) ~= "table" or type(c.GetContainerItemID) ~= "function" or type(c.GetContainerItemInfo) ~= "function" then
        return false
    end
    local okID, id = pcall(c.GetContainerItemID, p.slot[1], p.slot[2])
    local okI, info = pcall(c.GetContainerItemInfo, p.slot[1], p.slot[2])
    if not (okID and id == itemID and okI and type(info) == "table" and info.isBound == false
        and info.isLocked == true) then
        return false
    end
    local f, modes = rawget(_G, "AuctionHouseFrame"), rawget(_G, "AuctionHouseFrameDisplayMode")
    if type(f) == "table" and type(modes) == "table" and f.displayMode ~= nil
        and (modes.CommoditiesSell ~= nil or modes.ItemSell ~= nil) then
        return f.displayMode == modes.CommoditiesSell or f.displayMode == modes.ItemSell
    end
    return true
end

-- What the client says the deposit would be for the item in the sell slot, per duration index 1..3 (which index
-- is 2, 8 or 24 hours on Forever is unverified: check 36). Logged only, never used in a price yet.
-- Returns { [index] = copper } (entries missing when the client gives no number) or nil without the API.
function Handoff.DepositQuotes(itemID, slot, qty)
    local ah = rawget(_G, "C_AuctionHouse")
    if type(ah) ~= "table" then return nil end
    local commodity, item = ah.CalculateCommodityDeposit, ah.CalculateItemDeposit
    local loc = rawget(_G, "ItemLocation")
    local where
    if type(item) == "function" and type(slot) == "table" and type(loc) == "table"
        and type(loc.CreateFromBagAndSlot) == "function" then
        local ok, l = pcall(loc.CreateFromBagAndSlot, loc, slot[1], slot[2])
        if ok then where = l end
    end
    if type(commodity) ~= "function" and not where then return nil end
    local out = {}
    for d = 1, 3 do
        local ok, v = false, nil
        if type(commodity) == "function" then ok, v = pcall(commodity, itemID, d, qty) end
        if not (ok and type(v) == "number") and where then ok, v = pcall(item, where, d, qty) end
        local hidden = ns.Hidden(v)
        if ok and not hidden and type(v) == "number" and v >= 0 and v == math.floor(v) then out[d] = v end
    end
    return out
end

function Handoff.OnPostListings(itemID, listings, ownUnknown, full, bad)
    local p = Handoff.posting
    local name = ns.Prices.Item(itemID) or ("item " .. itemID)
    if not stillSelected(p, itemID) or ns.Bags.GuardFor(itemID, true) then
        Handoff.posting = nil
        return ns.Log("post: item %d no longer selected for posting, or now protected: no advice", itemID)
    end
    if ownUnknown then
        Handoff.posting = nil
        return tellKind("skip", "%s: the listings do not show which are yours, so no price is given. "
            .. "Check the list yourself.",
            name)
    end
    local complete = full and (bad or 0) == 0
    if not complete and p.provisional then return end -- already said; wait for a complete read
    if not p.quoted then
        p.quoted = true
        local okI, info = pcall(C_Container.GetContainerItemInfo, p.slot[1], p.slot[2])
        local n = okI and type(info) == "table" and type(info.stackCount) == "number" and info.stackCount or 1
        local q = Handoff.DepositQuotes(itemID, p.slot, n)
        ns.Log("post: client deposit quotes for %d x item %d: 1=%s 2=%s 3=%s (duration order unverified)",
            n, itemID, tostring(q and q[1]), tostring(q and q[2]), tostring(q and q[3]))
    end
    local cheapest
    for _, l in ipairs(listings) do
        if l.quantity >= 1 and (not cheapest or l.unitPrice < cheapest) then cheapest = l.unitPrice end
    end
    local cost, total, matched
    if ns.db and ns.db.ledger then
        local lots = ns.Ledger.LotsByID(ns.db)[itemID]
        if lots then total, matched = ns.Ledger.Basis(lots, 1) end
        if total and matched == 1 then cost = total end
    end
    local deal = ns.Flips.found["relist:" .. itemID]
    -- A stale price is never the final price to post at (only a PROVISIONAL one while listings still load): with
    -- no other seller it is only mentioned, not advised.
    local r, why = ns.Deals.PostPrice(cheapest, complete, (not p.stale or not complete) and p.unit or nil,
        (ns.Prices.Vendor(itemID)), cost, deal and deal.sellAt or nil)
    ns.Log("post: item %d, cheapest other %s, complete %s: %s %s", itemID, cheapest and money(cheapest) or "none",
        tostring(complete), r and r.action or "no advice", r and money(r.unit) or tostring(why))
    if complete then Handoff.posting = nil else p.provisional = true end
    if not r and p.stale and not cheapest then
        return tellKind("skip",
            "%s: nobody else lists it and the last price seen (%s) is stale: no price advised. Set it "
            .. "yourself.", name, money(p.unit or 0))
    end
    if not r then return say("%s: no price to post at (%s).", name, why) end
    local paid = cost and "" or " What you paid is unknown."
    if r.action == "vendor" then
        return tellKind("skip",
            "%s: do not post. A vendor pays at least as much as posting at %s would; sell it to a vendor.", name,
            money(r.unit))
    end
    if r.action == "estimate" then
        return tellKind("skip",
            "%s: PROVISIONAL %s each (%s). Not all listings have loaded: check the list before posting.", name,
            money(r.unit), r.basis == "undercut" and "1c under the cheapest seller seen so far"
                or "no other seller seen yet")
    end
    local where = r.basis == "undercut" and " (1c under the cheapest other seller)" or " (nobody else lists it)"
    if r.action == "review" then
        return tellKind("skip", "%s: YOUR CALL. %s each%s gets you at least %s each after the AH cut, minus the "
            .. "deposit.%s%s "
            .. "Post, wait or sell to a vendor.", name, money(r.unit), where, money(r.net),
            r.loss and string.format(" That is up to %s each below what you paid.", money(r.loss)) or "",
            r.belowTarget and string.format(" Below the price you bought it to sell at (%s).",
                money(r.belowTarget)) or "")
    end
    return tellKind("post",
        "%s: POST at %s each%s, for %dh (check the list first). You get at least %s each after the AH "
        .. "cut, minus the deposit.%s", name, money(r.unit), where, ns.Deals.POST_HOURS, money(r.net), paid)
end

-- Buy-click feedback goes to the Buy window's status line, not chat. Returns the message (for tests).
local function tell(kind, fmt, ...)
    local msg = string.format(fmt, ...)
    ns.Log("handoff: %s", msg)
    if ns.Depth then ns.Depth.SetStatus(msg, kind) end
    return msg
end

-- Buy row clicked: the search starts, and BUY or SKIP follows in the window when the listings load.
function Handoff.Buy(row)
    local name = ns.Prices.Item(row.itemID) or ("item " .. row.itemID)
    if row.kind ~= "vendor" then
        return tell("info", "%s: market estimate only. Deposits and resale outcomes are unverified; no purchase "
            .. "advised.", name)
    end
    -- One verdict context: armed just before the search is sent (its results can arrive at once), or for a search
    -- by hand; any earlier context is dropped when no search goes out.
    local key = row.key or ("vendor:" .. row.itemID)
    local res, busy = Handoff.Search(row.itemID, name, function() ns.Depth.Await(key, row.itemID) end)
    if res == "manual" then
        ns.Depth.Await(key, row.itemID)
    elseif res ~= "ok" then
        ns.Depth.Cancel("search not sent: " .. tostring(res))
    end
    if res == "busy" then return tell("info", "Not now (%s): click %s again in a moment.", busy, name) end
    if res == "closed" then return tell("info", "Open the auction house first, then click %s again.", name) end
    if res == "combat" then return tell("info", "Not in combat.") end
    if res == "manual" then
        return tell("info", "Search \"%s\" in the AH by hand. Buy nothing until FIREForever says BUY or SKIP.", name)
    end
    if res == "failed" then return tell("info", "Auctionator search failed: click %s again in a moment.", name) end
    -- Results that arrived during the search already gave the verdict (or stopped the check): keep that text.
    if not ns.Depth.pending and ns.Depth.status then return ns.Depth.status.text end
    return tell("info", "Searching %s in Auctionator. Buy nothing until FIREForever says BUY or SKIP.", name)
end

-- One bag slot that still holds this item, tradeable and not locked. Fails closed: if binding or
-- lock state cannot be read, the slot is not used.
local function sellableSlot(row)
    local c = C_Container
    if type(c) ~= "table" or type(c.GetContainerItemInfo) ~= "function" then return nil, "unknown" end
    for _, s in ipairs(row.slots or {}) do
        local ok, id = pcall(c.GetContainerItemID, s[1], s[2])
        local okI, info = pcall(c.GetContainerItemInfo, s[1], s[2])
        if ok and id == row.itemID and okI and type(info) == "table" and info.isBound == false
            and info.isLocked == false then
            return s
        end
    end
    return nil, "gone"
end

-- Put the item into the AH's own sell slot (Blizzard AuctionHouseFrame:SetPostItem). Returns true
-- if the call exists and succeeded. You still set the price and press Post.
local function toSellSlot(s)
    local ah, IL = rawget(_G, "AuctionHouseFrame"), rawget(_G, "ItemLocation")
    if type(ah) ~= "table" or type(ah.SetPostItem) ~= "function" or type(IL) ~= "table"
        or type(IL.CreateFromBagAndSlot) ~= "function" then
        return false
    end
    local okL, loc = pcall(IL.CreateFromBagAndSlot, IL, s[1], s[2])
    if not okL or not loc then return false end
    local cah = C_AuctionHouse
    if type(cah) == "table" and type(cah.IsSellItemValid) == "function" then
        local okV, valid = pcall(cah.IsSellItemValid, loc, false)
        if okV and valid == false then return false, "not sellable" end
    end
    local ok, err = pcall(ah.SetPostItem, ah, loc)
    if not ok then
        ns.Log("handoff: SetPostItem error: %s", tostring(err))
        return false
    end
    -- Confirm: an item taken into the sell slot is locked in the bag. Unconfirmed = not placed.
    local okI, info = pcall(C_Container.GetContainerItemInfo, s[1], s[2])
    if okI and type(info) == "table" and info.isLocked then return true end
    ns.Log("handoff: SetPostItem returned but the item is not locked: not confirmed in the sell slot")
    return false
end

local lastClick = { id = nil, at = 0 }

-- Sell row clicked. Returns the message shown (for tests).
-- A slot of the row that still holds the item and reports its binding (bound or not), or nil.
local function liveSlot(row)
    local c = C_Container
    if type(c) ~= "table" or type(c.GetContainerItemInfo) ~= "function" then return nil end
    for _, s in ipairs(row.slots or {}) do
        local ok, id = pcall(c.GetContainerItemID, s[1], s[2])
        local okI, info = pcall(c.GetContainerItemInfo, s[1], s[2])
        if ok and id == row.itemID and okI and type(info) == "table" and type(info.isBound) == "boolean" then
            return s
        end
    end
    return nil
end

function Handoff.Sell(row)
    local name = ns.Prices.Item(row.itemID) or ("item " .. row.itemID)
    -- Re-check now: the row may predate a keep change, new item data or a bag change. Any advice needs
    -- the item still in a listed slot with readable binding; the AH path then needs it unbound and unlocked.
    if not liveSlot(row) then
        ns.Bags.dirty = true
        ns.Changed("sell")
        return say("Cannot confirm %s is still in your bags with known binding; the list will refresh.", name)
    end
    local guard, guardWhy = ns.Bags.GuardFor(row.itemID, true)
    if row.where == "review" or guard then
        ns.Bags.sellDirty = true
        ns.Changed("sell")
        return say("%s: not offered for sale (%s).", name, guard and guardWhy or row.why or "?")
    end
    if row.where == "vendor" then return say("%s: sell it to any vendor (%s each).", name, money(row.unit)) end
    if row.where == "hold" then
        return say("%s: wait. It is %s on the AH now, usually %s.", name, money(row.now), money(row.unit))
    end
    if row.where ~= "ah" then return say("%s: no AH advice for it.", name) end
    if not Handoff.ahOpen then return say("Open the auction house first, then click %s again.", name) end
    if inCombat() then return say("Not in combat.") end
    if type(rawget(_G, "GetTime")) == "function" then
        local now = GetTime()
        if lastClick.id == row.itemID and now - lastClick.at < 0.5 then return nil end -- double click
        lastClick.id, lastClick.at = row.itemID, now
    end
    local price = string.format("Suggested %s each (%s after the cut)%s", money(row.unit),
        money(ns.Deals.Net(row.unit)), row.stale and ", price may be stale" or "")
    local s, why = sellableSlot(row)
    if not s then
        Handoff.posting = nil -- this click replaces any earlier post advice
        ns.Bags.dirty = true
        ns.Changed("sell")
        if why == "unknown" then
            return say("Cannot confirm %s is tradeable; drag it to the AH sell slot yourself. %s.", name, price)
        end
        return say("%s is no longer in your bags, or is bound or locked; the list will refresh.", name)
    end
    local busy = ns.Scan and ns.Scan.Active() and "a scan is running"
    if not busy then
        local cah = rawget(_G, "C_AuctionHouse")
        local ready = type(cah) == "table" and cah.IsThrottledMessageSystemReady
        local ok, r = false, nil
        if type(ready) == "function" then ok, r = pcall(ready) end
        if not (ok and r == true) then busy = "the AH is busy" end
    end
    if busy then -- placing the item makes the client query its listings: never while another query may be out
        return say("Not now (%s): click %s again in a moment. %s.", busy, name, price) -- earlier advice kept
    end
    Handoff.posting = nil -- a new Sell click (not a double click) replaces any earlier post advice
    local placed, reason = toSellSlot(s)
    if placed then
        Handoff.held = { itemID = row.itemID, slot = s }
        Handoff.posting = { itemID = row.itemID, slot = s, unit = row.unit, stale = row.stale and true or nil,
            at = time and time() or 0 }
        return say("%s is in the AH sell slot. %s. The price to post follows when its listings load.", name,
            price)
    end
    if reason == "not sellable" then return say("The AH says %s cannot be sold there.", name) end
    -- Fallback: the cursor, only if it is known to be empty and the pickup is confirmed.
    local c, cursor = C_Container, rawget(_G, "GetCursorInfo")
    if type(c.PickupContainerItem) ~= "function" or type(cursor) ~= "function" then
        return say("Drag %s from your bags to the AH sell slot. %s.", name, price)
    end
    if cursor() then return say("Your cursor is holding something; clear it first.") end
    pcall(c.PickupContainerItem, s[1], s[2])
    if cursor() == "item" then
        return say("%s on your cursor: drop it on the AH sell slot. %s.", name, price)
    end
    return say("Could not pick up %s; drag it from your bags.", name)
end

ns.RegisterEvent("AUCTION_HOUSE_SHOW", function() Handoff.ahOpen = true; ns.Changed("learn") end)
ns.RegisterEvent("PLAYER_LOGIN", function() -- after a /reload with the AH open
    local ah = rawget(_G, "AuctionHouseFrame")
    if type(ah) == "table" and type(ah.IsShown) == "function" then Handoff.ahOpen = ah:IsShown() and true or false end
end)
ns.RegisterEvent("AUCTION_HOUSE_CLOSED", function()
    Handoff.ahOpen, Handoff.posting, Handoff.held = false, nil, nil
    ns.Changed("learn")
end)
-- A posted auction ends the advice for it (event name unverified on Forever: harmless if absent).
ns.RegisterEvent("AUCTION_HOUSE_AUCTION_CREATED", function() Handoff.posting = nil end)
