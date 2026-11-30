-- FIREForever - Handoff: one click from a Buy or Sell row to the place where you act.
-- Copyright (C) 2026 tkbiccay
-- This program is free software: you can redistribute it and/or modify it under the
-- terms of the GNU General Public License v3 or later. See LICENSE for details.
--
-- Adapter. Never buys, posts or cancels. Buy rows: search the exact item in Auctionator's
-- shopping tab (public API MultiSearchExact) with the AH already open. Sell rows recommended for
-- the AH: put that item from your bags on the cursor so you drop it on the AH sell slot and post
-- it yourself. Nothing happens in combat or with the AH closed. Lua 5.1, plain ASCII.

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

-- Buy row clicked. Returns the message shown (for tests).
function Handoff.Buy(row)
    local name = ns.Prices.Item(row.itemID) or ("item " .. row.itemID)
    if row.kind == "merchant" then
        return say("%s: buy it from %s for %s each, then list it on the AH.", name, row.where or "the merchant",
            money(row.buy))
    end
    if not Handoff.ahOpen then
        return say("Open the auction house first, then click %s again.", name)
    end
    if inCombat() then return say("Not in combat.") end
    local a = rawget(_G, "Auctionator")
    local api = type(a) == "table" and type(a.API) == "table" and a.API.v1
    if type(api) ~= "table" or type(api.MultiSearchExact) ~= "function" or not ns.Prices.Item(row.itemID) then
        return say("Search \"%s\" in the AH. Buy only listings at or under %s each.", name, money(row.buy))
    end
    ns.Flips.handoffUntil = (time and time() or 0) + 10 -- its results must not reset scan coverage
    local ok, err = pcall(api.MultiSearchExact, ns.Prices.CALLER_ID, { name })
    if not ok then
        ns.Log("handoff: MultiSearchExact error: %s", tostring(err))
        return say("Auctionator search failed; search \"%s\" in the AH by hand.", name)
    end
    return say("Searching %s in Auctionator. Buy only listings at or under %s each (worth %s to %s).", name,
        money(row.buy), money(row.sellAt), row.kind == "vendor" and "a vendor" or "relist")
end

-- Sell row clicked. Returns the message shown (for tests).
function Handoff.Sell(row)
    local name = ns.Prices.Item(row.itemID) or ("item " .. row.itemID)
    if row.where == "vendor" then return say("%s: sell it to any vendor (%s each).", name, money(row.unit)) end
    if row.where == "hold" then
        return say("%s: hold. Recent low %s is far under its median %s.", name, money(row.now), money(row.unit))
    end
    if not Handoff.ahOpen then return say("Open the auction house first, then click %s again.", name) end
    if inCombat() then return say("Not in combat.") end
    local c = C_Container
    if type(c) ~= "table" or type(c.PickupContainerItem) ~= "function" then
        return say("Drag %s from your bags to the AH sell slot. Suggested %s each.", name, money(row.unit))
    end
    local cursor = rawget(_G, "GetCursorInfo")
    if type(cursor) == "function" and cursor() then return say("Your cursor is holding something; clear it first.") end
    -- Revalidate: the slot must still hold this item, tradeable and not locked (sell slot, mail, trade).
    for _, s in ipairs(row.slots or {}) do
        local ok, id = pcall(c.GetContainerItemID, s[1], s[2])
        local info
        if ok and id == row.itemID and type(c.GetContainerItemInfo) == "function" then
            local okI, i = pcall(c.GetContainerItemInfo, s[1], s[2])
            info = okI and type(i) == "table" and i or nil
        end
        if ok and id == row.itemID and not (info and (info.isBound or info.isLocked)) then
            pcall(c.PickupContainerItem, s[1], s[2])
            if type(cursor) ~= "function" or cursor() == "item" then
                return say("%s on your cursor: drop it on the AH sell slot. Suggested %s each (%s after the cut)%s.",
                    name, money(row.unit), money(math.floor(row.unit * (1 - ns.Deals.AH_CUT))),
                    row.stale and ", price may be stale" or "")
            end
            return say("Could not pick up %s; drag it from your bags.", name)
        end
    end
    ns.Bags.dirty = true
    ns.Changed("sell")
    return say("%s is no longer where it was in your bags (or is locked); the list will refresh.", name)
end

ns.RegisterEvent("AUCTION_HOUSE_SHOW", function() Handoff.ahOpen = true end)
ns.RegisterEvent("PLAYER_LOGIN", function() -- after a /reload with the AH open
    local ah = rawget(_G, "AuctionHouseFrame")
    if type(ah) == "table" and type(ah.IsShown) == "function" then Handoff.ahOpen = ah:IsShown() and true or false end
end)
ns.RegisterEvent("AUCTION_HOUSE_CLOSED", function() Handoff.ahOpen = false end)
