-- FIREForever - Mail: record AH purchases and sales from auction house invoice mail.
-- Copyright (C) 2026 tkbiccay
-- This program is free software: you can redistribute it and/or modify it under the
-- terms of the GNU General Public License v3 or later. See LICENSE for details.
--
-- Adapter. Reads invoices the client already has (GetInboxInvoiceInfo) when the mailbox updates.
-- It never opens, reads, takes or deletes mail; mail the client has not loaded yet is counted and
-- picked up on a later update. Items are keyed by name: sale invoices only carry the name.
-- The first invoices each session are logged raw (verify check 11). Lua 5.1, plain ASCII.

local _, ns = ...
ns = ns or {}

local Mail = {}
ns.Mail = Mail

Mail.AH_MAIL_DAYS = 30 -- auction mail lifetime, to turn daysLeft into an arrival time
Mail.SALE_DELAY = 3600 -- a sale's invoice arrives about an hour after the sale (unverified, check 11)
Mail.MAX_QTY = 1000    -- larger quantities are treated as a misread field, not recorded
Mail.RAW_LOGS = 3
local rawLogged = 0

local function fn(name) return type(rawget(_G, name)) == "function" end

-- Arrival hour of mail i, stable across reads (daysLeft counts down from AH_MAIL_DAYS).
local function arrivalHour(daysLeft, now)
    return math.floor((now - (Mail.AH_MAIL_DAYS - daysLeft) * 86400) / 3600 + 0.5)
end

-- Build a ledger event from one invoice. Returns event, or nil and a reason.
-- inv: { type, item, player, bid, buyout, deposit, consignment, count }; hour: arrival hour.
-- attach: { itemID, count } of the mail's first attachment (buyer mails), or nil.
-- The id is "<base>|<hour>#<k>": k numbers identical trades (same base, same hour +-1) in one inbox,
-- so five identical sales in an hour stay five entries.
function Mail.EventFrom(inv, hour, attach)
    if inv.type ~= "buyer" and inv.type ~= "seller" then return nil, "not a settled invoice" end
    if type(inv.item) ~= "string" or inv.item == "" then return nil, "no item name" end
    local qty = tonumber(inv.count)
    local aCount = attach and tonumber(attach.count)
    if qty and aCount and qty ~= aCount then return nil, "quantity mismatch" end
    qty = qty or aCount
    if not qty or qty < 1 or qty ~= math.floor(qty) or qty > Mail.MAX_QTY then return nil, "quantity unknown" end
    -- The amount paid or received is `bid` (the mail frame shows it for both); buyout only if bid is 0.
    local gross = (tonumber(inv.bid) or 0) > 0 and inv.bid or inv.buyout
    gross = tonumber(gross)
    if not gross or gross <= 0 or gross ~= math.floor(gross) then return nil, "amount unknown" end
    local kind = inv.type == "buyer" and "buy" or "sell"
    local fee = kind == "sell" and (tonumber(inv.consignment) or 0) or nil
    if fee and (fee < 0 or fee > gross or fee ~= math.floor(fee)) then return nil, "AH cut unknown" end
    return {
        base = table.concat({ kind, inv.item, tostring(inv.player), gross, qty }, "|"),
        t = hour * 3600 - (kind == "sell" and Mail.SALE_DELAY or 0), kind = kind, item = inv.item,
        itemID = attach and attach.itemID, qty = qty, gross = gross, fee = fee,
    }
end

function Mail.Scan()
    if not (fn("GetInboxNumItems") and fn("GetInboxInvoiceInfo") and fn("GetInboxHeaderInfo")) then
        ns.Log("mail: inbox API missing, no ledger capture")
        return
    end
    if not (ns.db and ns.db.ledger) then return end
    local now = time()
    local okN, n = pcall(GetInboxNumItems)
    local added, known, skipped, why, seen = 0, 0, 0, {}, {}
    for i = 1, (okN and tonumber(n) or 0) do
        local okH, _, _, _, _, _, _, daysLeft = pcall(GetInboxHeaderInfo, i)
        local ok, iType, item, player, bid, buyout, deposit, consignment, _, _, count = pcall(GetInboxInvoiceInfo, i)
        if ok and iType then
            if rawLogged < Mail.RAW_LOGS then
                rawLogged = rawLogged + 1
                ns.Log("mail raw invoice: %s | %s | %s | bid=%s buyout=%s deposit=%s cut=%s count=%s daysLeft=%s",
                    tostring(iType), tostring(item), tostring(player), tostring(bid), tostring(buyout),
                    tostring(deposit), tostring(consignment), tostring(count), tostring(daysLeft))
            end
            local attach
            if iType == "buyer" and fn("GetInboxItem") then
                local okA, _, aID, _, aCount = pcall(GetInboxItem, i, 1)
                if okA then attach = { itemID = tonumber(aID), count = tonumber(aCount) } end
            end
            local ev, reason
            if okH and type(daysLeft) == "number" and daysLeft ~= math.floor(daysLeft) then
                local hour = arrivalHour(daysLeft, now)
                ev, reason = Mail.EventFrom({ type = iType, item = item, player = player, bid = bid,
                    buyout = buyout, deposit = deposit, consignment = consignment, count = count }, hour, attach)
                if ev then
                    -- k-th identical trade within +-1 hour in this inbox.
                    local hours = seen[ev.base] or {}
                    seen[ev.base] = hours
                    local k = 1
                    for _, h in ipairs(hours) do
                        if math.abs(h - hour) <= 1 then k = k + 1 end
                    end
                    hours[#hours + 1] = hour
                    ev.id = ev.base .. "|" .. hour .. "#" .. k
                    ev.base = nil
                    -- The same mail read near an hour boundary may round to the next hour: same mail.
                    local stem = ev.id:gsub("|%-?%d+#%d+$", "")
                    local ids = ns.db.ledger.ids
                    if ids[stem .. "|" .. (hour - 1) .. "#" .. k] or ids[stem .. "|" .. (hour + 1) .. "#" .. k] then
                        ev, reason = nil, "already recorded"
                    end
                end
            elseif okH and type(daysLeft) == "number" then
                reason = "mail age not precise"
            else
                reason = "no mail age"
            end
            if ev then
                local res = ns.Ledger.Add(ns.db, ev)
                if res then added = added + 1 elseif res == false then known = known + 1 else skipped = skipped + 1 end
                if res and (ns.Ledger.lastDropped or 0) > 0 then
                    ns.Log("ledger: full, dropped %d oldest entries (their cost basis is now unknown)",
                        ns.Ledger.lastDropped)
                end
            elseif reason == "already recorded" then
                known = known + 1
            else
                skipped = skipped + 1
                why[reason] = (why[reason] or 0) + 1
            end
        end
    end
    local parts = {}
    for k, v in pairs(why) do parts[#parts + 1] = k .. "=" .. v end
    table.sort(parts)
    ns.Log("mail: %d new ledger entries, %d already known, %d skipped %s", added, known, skipped,
        #parts > 0 and ("(" .. table.concat(parts, " ") .. ")") or "")
    if added > 0 then ns.Changed("ledger") end
end

ns.RegisterEvent("MAIL_INBOX_UPDATE", Mail.Scan)
