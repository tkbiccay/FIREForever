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

local function say(fmt, ...)
    local msg = string.format(fmt, ...)
    ns.Print(msg)
    ns.Log("handoff: %s", msg)
    return msg
end

local function inCombat()
    local f = rawget(_G, "InCombatLockdown")
    return type(f) == "function" and f()
end

-- Ask Auctionator to search one item exactly, so the client loads its listings. Never queries the AH
-- itself. Returns "ok", or why not: "closed" (AH not open), "combat", "manual" (no Auctionator search
-- or item name not cached), "failed".
function Handoff.Search(itemID, name)
    if not Handoff.ahOpen then return "closed" end
    if inCombat() then return "combat" end
    local a = rawget(_G, "Auctionator")
    local api = type(a) == "table" and type(a.API) == "table" and a.API.v1
    if type(api) ~= "table" or type(api.MultiSearchExact) ~= "function" or not ns.Prices.Item(itemID) then
        return "manual"
    end
    if ns.Scan then ns.Scan.Superseded("a Buy click searched") end
    ns.Flips.handoffUntil = (time and time() or 0) + 10 -- its results must not reset scan coverage
    local ok, err = pcall(api.MultiSearchExact, ns.Prices.CALLER_ID, { name })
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

-- Listings for the item in the sell slot loaded (Blizzard searches it when it is placed): say the price
-- to post at, once. Never sets the price or posts: the player types it and presses Post.
function Handoff.OnPostListings(itemID, listings, ownUnknown, full, bad)
    local p = Handoff.posting
    Handoff.posting = nil
    local cheapest
    if not ownUnknown then
        for _, l in ipairs(listings) do
            if l.quantity >= 1 and (not cheapest or l.unitPrice < cheapest) then cheapest = l.unitPrice end
        end
    end
    local complete = full and (bad or 0) == 0 and not ownUnknown
    local cost
    if ns.db and ns.db.ledger then
        local total, matched = ns.Ledger.Basis(ns.Ledger.LotsByID(ns.db)[itemID] or nil, p.count)
        if total and matched == p.count then cost = total end
    end
    local name = ns.Prices.Item(itemID) or ("item " .. itemID)
    local r, why = ns.Deals.PostPrice(p.count, cheapest, complete, p.unit, (ns.Prices.Vendor(itemID)), cost)
    ns.Log("post: item %d, %d units, cheapest other %s, complete %s: %s %s", itemID, p.count,
        cheapest and money(cheapest) or "none", tostring(complete), r and r.action or "no advice",
        r and money(r.unit) or tostring(why))
    if ownUnknown then
        return say("%s: listings do not mark your own units. Post at the suggested price or check the list.", name)
    end
    if not r then return say("%s: no price to post at (%s).", name, why) end
    if r.action == "vendor" then
        return say("%s: do not post. At %s each it nets %s, no more than a vendor pays: sell it to a vendor.",
            name, money(r.unit), money(r.net))
    end
    return say("%s: POST %d at %s each, %dh. Nets %s after the cut%s.%s%s", name, p.count, money(r.unit),
        ns.Deals.POST_HOURS, money(r.net), r.basis == "undercut" and " (1c under the cheapest other seller)"
            or r.basis == "no competition" and " (nobody else lists it)" or " (estimate: listings incomplete)",
        r.partial and " Listings incomplete: a cheaper seller may exist." or "",
        r.loss and string.format(" Below your cost by %s.", money(r.loss)) or "")
end

-- Buy row clicked. Returns the message shown (for tests).
function Handoff.Buy(row)
    local name = ns.Prices.Item(row.itemID) or ("item " .. row.itemID)
    if row.kind == "merchant" then
        return say("%s: buy it from %s for %s each, then list it on the AH.", name, row.where or "the merchant",
            money(row.buy))
    end
    local res = Handoff.Search(row.itemID, name)
    if res == "closed" then return say("Open the auction house first, then click %s again.", name) end
    if res == "combat" then return say("Not in combat.") end
    if res == "manual" then
        return say("Search \"%s\" in the AH. Buy only listings at or under %s each.", name, money(row.buy))
    end
    if res == "failed" then return say("Auctionator search failed; search \"%s\" in the AH by hand.", name) end
    return say("Searching %s in Auctionator. Buy only listings at or under %s each (worth %s to %s).", name,
        money(row.buy), money(row.sellAt), row.kind == "vendor" and "a vendor" or "relist")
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
        return say("%s: hold. Recent low %s is far under its median %s.", name, money(row.now), money(row.unit))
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
        ns.Bags.dirty = true
        ns.Changed("sell")
        if why == "unknown" then
            return say("Cannot confirm %s is tradeable; drag it to the AH sell slot yourself. %s.", name, price)
        end
        return say("%s is no longer in your bags, or is bound or locked; the list will refresh.", name)
    end
    local placed, reason = toSellSlot(s)
    if placed then
        Handoff.posting = { itemID = row.itemID, count = row.count, unit = row.unit, at = time and time() or 0 }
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

ns.RegisterEvent("AUCTION_HOUSE_SHOW", function() Handoff.ahOpen = true end)
ns.RegisterEvent("PLAYER_LOGIN", function() -- after a /reload with the AH open
    local ah = rawget(_G, "AuctionHouseFrame")
    if type(ah) == "table" and type(ah.IsShown) == "function" then Handoff.ahOpen = ah:IsShown() and true or false end
end)
ns.RegisterEvent("AUCTION_HOUSE_CLOSED", function() Handoff.ahOpen = false end)
