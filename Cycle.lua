-- FIREForever - Cycle: the one next thing the player should do.
-- Copyright (C) 2026 tkbiccay
-- This program is free software: you can redistribute it and/or modify it under the
-- terms of the GNU General Public License v3 or later. See LICENSE for details.
--
-- Engine code: pure, no WoW API calls. The caller gathers the state. Lua 5.1, plain ASCII.
-- The cycle (CLAUDE.md, Mission): collect -> scan -> buy -> post -> log out -> repeat.

local _, ns = ...
ns = ns or {}

local Cycle = {}
ns.Cycle = Cycle

Cycle.SCAN_STALE = 30 * 60 -- a scan older than this is redone before buying
Cycle.ALT_MIN = 10000      -- another character's vendor value worth a log-in (1 gold)

-- s: { now, lastScan, scanning, scanPages, stopped, ahOpen, newMail, reposts, deals,
--      plan = { qty, crafts, cost, profit, craftCost, craftProfit }, post = { n, total }, vendor = { n, total },
--      listed, alt = { who, vendor } (the other character holding the most junk vendor value, if any),
--      favor = { units, gold, favor, name, vendor } (the best sure Merchant's Favor offer you can afford) }
-- (missing numbers count as 0). lastScan: when the last COMPLETE scan finished. stopped: why the latest
-- scan stopped early, if it is newer than the last complete one.
-- deals: vendor leads not yet checked (or whose check aged out); checked-but-unprofitable or unfundable ones are
-- not counted by the caller.
-- Returns { step, view, title, detail } where step is one of "scanning", "repost", "collect", "scan",
-- "buy", "craft", "depth", "post", "vendor", "favor", "alt",
-- "done", and view the tab that does it (nil: nothing to open).
function Cycle.Next(s)
    s = s or {}
    local plan, post, vendor = s.plan or {}, s.post or {}, s.vendor or {}
    if s.scanning then
        return { step = "scanning", title = string.format("Scanning... page %d", s.scanPages or 0),
            detail = "Keep the AH open on its Browse tab until it finishes." }
    end
    if (s.reposts or 0) > 0 and s.ahOpen then
        return { step = "repost", view = "Auctions", title = string.format("Repost %d auctions", s.reposts),
            detail = "Someone is cheaper. Cancel and post again at the price in My auctions." }
    end
    if s.newMail then
        return { step = "collect", view = "Reports", title = "Collect your mail",
            detail = "Gold, purchases or returned items are waiting at a mailbox." }
    end
    if s.stopped then
        return { step = "scan", view = "Buy", title = "Scan incomplete: " .. s.stopped,
            detail = "Only some deals were found. " .. (s.ahOpen and "Click here to scan again."
                or "Open the AH, then click here to scan again.") }
    end
    if not s.lastScan or (s.now or 0) - s.lastScan > Cycle.SCAN_STALE then
        return { step = "scan", view = "Buy", title = "Scan the auction house",
            detail = s.ahOpen and "Click here to scan (keep the AH's Browse tab open). Deals appear in Buy."
                or "Open the AH, then click here to scan. Deals appear in Buy." }
    end
    if (plan.qty or 0) > 0 then
        return { step = "buy", view = "Buy", title = string.format("Buy %d items", plan.qty),
            detail = string.format("Spend %s for about +%s profit. Follow the plan in Buy.%s",
                ns.Money.Format(plan.cost - (plan.craftCost or 0)),
                ns.Money.Format(plan.profit - (plan.craftProfit or 0)),
                (plan.crafts or 0) > 0 and string.format(" Then make %d crafts (Crafting).", plan.crafts) or "") }
    end
    if (plan.crafts or 0) > 0 then
        local cost, profit = plan.craftCost or plan.cost, plan.craftProfit or plan.profit
        if (cost or 0) == 0 then -- every reagent is already in your bags
            return { step = "craft", view = "Professions", title = string.format("Make %d crafts", plan.crafts),
                detail = string.format("The reagents are in your bags. Craft, then sell to a vendor: +%s.",
                    ns.Money.Format(profit or 0)) }
        end
        return { step = "craft", view = "Professions", title = string.format("Buy reagents for %d crafts", plan.crafts),
            detail = string.format("Spend %s for +%s. Follow the plan in Crafting, craft, then sell to a vendor.",
                ns.Money.Format(cost), ns.Money.Format(profit)) }
    end
    local function depth()
        return { step = "depth", view = "Buy", title = string.format("Check %d deals", s.deals),
            detail = s.ahOpen and "Click each in Buy: FIREForever checks how many to buy."
                or "Open the AH, then click each in Buy: FIREForever checks how many to buy." }
    end
    -- Unchecked leads come before selling only at the AH; elsewhere they never block selling what you hold.
    if (s.deals or 0) > 0 and s.ahOpen then return depth() end
    if (post.n or 0) > 0 then
        return { step = "post", view = "Sell", title = string.format("Post %d items", post.n),
            detail = string.format("About %s after the AH cut. Click each in Sell, then press Post.",
                ns.Money.Format(post.total)) }
    end
    if (vendor.n or 0) > 0 then
        return { step = "vendor", view = "Sell", title = string.format("Vendor %d items", vendor.n),
            detail = string.format("Worth %s at any vendor.", ns.Money.Format(vendor.total)) }
    end
    local fav = s.favor
    if type(fav) == "table" and (fav.units or 0) * (fav.gold or 0) >= Cycle.ALT_MIN then
        return { step = "favor", title = "Spend your Merchant's Favor",
            detail = string.format("Buy %d x %s from %s (%d Favor each); a vendor pays %s each: +%s. The offer "
                .. "is a recorded one: check it at the vendor. /fireforever favor for more.", fav.units,
                tostring(fav.name), tostring(fav.vendor), fav.favor,
                ns.Money.Format(fav.gold), ns.Money.Format(fav.units * fav.gold)) }
    end
    local alt = s.alt
    if type(alt) == "table" and (alt.vendor or 0) >= Cycle.ALT_MIN then
        return { step = "alt", view = "Portfolio", title = "Vendor " .. tostring(alt.who) .. "'s junk",
            detail = string.format("%s holds about %s of junk (grey items, last seen in bags and bank). Log in there "
                .. "and sell it to a vendor.", tostring(alt.who), ns.Money.Format(alt.vendor)) }
    end
    if (s.deals or 0) > 0 then return depth() end
    return { step = "done", title = "All done: log out",
        detail = (s.listed or 0) > 0 and string.format("%d auctions are up. Come back later to collect the gold.",
            s.listed) or "Nothing profitable right now. Scan again later." }
end
