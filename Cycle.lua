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

-- s: { now, lastScan, ahOpen, newMail, reposts, deals, plan = { qty, cost, profit },
--      post = { n, total }, vendor = { n, total }, listed } (missing numbers count as 0).
-- Returns { step, view, title, detail } where step is one of "repost", "collect", "scan", "buy",
-- "depth", "post", "vendor", "done", and view the tab that does it (nil for done).
function Cycle.Next(s)
    s = s or {}
    local plan, post, vendor = s.plan or {}, s.post or {}, s.vendor or {}
    if (s.reposts or 0) > 0 and s.ahOpen then
        return { step = "repost", view = "Auctions", title = string.format("Repost %d auctions", s.reposts),
            detail = "Others undercut you. Cancel and relist at the advised price." }
    end
    if s.newMail then
        return { step = "collect", view = "Reports", title = "Collect your mail",
            detail = "Sales, purchases and returned items are waiting at a mailbox." }
    end
    if not s.lastScan or (s.now or 0) - s.lastScan > Cycle.SCAN_STALE then
        return { step = "scan", view = "Buy", title = "Scan the auction house",
            detail = s.ahOpen and "Click here to scan (AH Browse tab open). Deals appear in Buy."
                or "Open the AH, then click here to scan. Deals appear in Buy." }
    end
    if (plan.qty or 0) > 0 then
        return { step = "buy", view = "Buy", title = string.format("Buy %d items", plan.qty),
            detail = string.format("Spend %s for +%s est. profit. Follow the Buy tab plan.",
                ns.Money.Format(plan.cost), ns.Money.Format(plan.profit)) }
    end
    if (s.deals or 0) > 0 then
        return { step = "depth", view = "Buy", title = string.format("Check %d deals", s.deals),
            detail = "Click each in Buy: live listings set how many to buy." }
    end
    if (post.n or 0) > 0 then
        return { step = "post", view = "Sell", title = string.format("Post %d items", post.n),
            detail = string.format("About %s after the cut. Click each in Sell, then press Post.",
                ns.Money.Format(post.total)) }
    end
    if (vendor.n or 0) > 0 then
        return { step = "vendor", view = "Sell", title = string.format("Vendor %d items", vendor.n),
            detail = string.format("Worth %s at any merchant.", ns.Money.Format(vendor.total)) }
    end
    return { step = "done", title = "All done: log out",
        detail = (s.listed or 0) > 0 and string.format("%d auctions are working. Come back to collect.", s.listed)
            or "Nothing profitable right now. Scan again later." }
end
