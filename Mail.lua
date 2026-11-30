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
function Mail.EventFrom(inv, hour, attach)
    if inv.type ~= "buyer" and inv.type ~= "seller" then return nil, "not a settled invoice" end
    if type(inv.item) ~= "string" or inv.item == "" then return nil, "no item name" end
    local qty = tonumber(inv.count) or (attach and tonumber(attach.count))
    if not qty or qty < 1 then return nil, "quantity unknown" end
    local gross
    if inv.type == "buyer" then
        gross = (tonumber(inv.buyout) or 0) > 0 and inv.buyout or inv.bid
    else
        gross = (tonumber(inv.bid) or 0) > 0 and inv.bid or inv.buyout
    end
    gross = tonumber(gross)
    if not gross or gross <= 0 then return nil, "amount unknown" end
    local kind = inv.type == "buyer" and "buy" or "sell"
    return {
        id = table.concat({ kind, inv.item, tostring(inv.player), gross, qty, hour }, "|"),
        t = hour * 3600, kind = kind, item = inv.item, itemID = attach and attach.itemID,
        qty = math.floor(qty), gross = math.floor(gross),
        fee = kind == "sell" and math.floor(tonumber(inv.consignment) or 0) or nil,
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
    local added, known, skipped, why = 0, 0, 0, {}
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
            if okH and type(daysLeft) == "number" then
                local hour = arrivalHour(daysLeft, now)
                ev, reason = Mail.EventFrom({ type = iType, item = item, player = player, bid = bid,
                    buyout = buyout, deposit = deposit, consignment = consignment, count = count }, hour, attach)
                if ev then
                    -- The same mail read near an hour boundary may round to the next hour: same mail.
                    local near = ev.id:gsub("|%-?%d+$", "|" .. (hour - 1))
                    local near2 = ev.id:gsub("|%-?%d+$", "|" .. (hour + 1))
                    if ns.db.ledger.ids[near] or ns.db.ledger.ids[near2] then
                        ev, reason = nil, "already recorded"
                    end
                end
            else
                reason = "no mail age"
            end
            if ev then
                local res = ns.Ledger.Add(ns.db, ev)
                if res then added = added + 1 elseif res == false then known = known + 1 else skipped = skipped + 1 end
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
