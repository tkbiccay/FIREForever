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
-- A whole number 1..MAX_QTY, or nil.
local function count(v)
    local n = tonumber(v)
    if n and n >= 1 and n <= Mail.MAX_QTY and n == math.floor(n) then return n end
    return nil
end

-- Quantity of an invoice from every source that has one; they must agree.
--   inv.count   - the invoice's own count (11th return on the retail engine; 0 on Forever so far)
--   inv.subject - the mail subject, "Auction successful: Silverleaf (17)" ends in the count
--   bid / buyout - on Forever commodity invoices bid is the total and buyout the price per item
--                  (check 11: Silverleaf 187 / 11 = 17, cut 9); gear has bid = buyout = one item
--   attach.count - a purchase's attached stack
-- Returns qty and the sources used, or nil and a reason.
function Mail.Quantity(inv, attach)
    local found = {}
    local function add(src, n) if n then found[#found + 1] = { src, n } end end
    add("invoice", count(inv.count))
    add("subject", count(type(inv.subject) == "string" and inv.subject:match("%((%d+)%)%s*$")))
    add("attachment", count(attach and attach.count))
    local bid, buyout = tonumber(inv.bid), tonumber(inv.buyout)
    if bid and buyout and buyout > 0 and bid >= buyout and bid % buyout == 0 then
        add("price", count(bid / buyout))
    end
    if #found == 0 then return nil, "quantity unknown" end
    local names = {}
    for _, f in ipairs(found) do
        if f[2] ~= found[1][2] then return nil, "quantity mismatch" end
        names[#names + 1] = f[1]
    end
    return found[1][2], table.concat(names, "+")
end

function Mail.EventFrom(inv, hour, attach)
    if inv.type ~= "buyer" and inv.type ~= "seller" then return nil, "not a settled invoice" end
    if type(inv.item) ~= "string" or inv.item == "" then return nil, "no item name" end
    local qty, qtyFrom = Mail.Quantity(inv, attach)
    if not qty then return nil, qtyFrom end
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
        itemID = attach and attach.itemID, qty = qty, gross = gross, fee = fee, qtyFrom = qtyFrom,
        deposit = kind == "sell" and math.floor(tonumber(inv.deposit) or 0) or nil, -- refunded with the sale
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
        local okH, _, _, _, subject, _, _, daysLeft = pcall(GetInboxHeaderInfo, i)
        local ok, iType, item, player, bid, buyout, deposit, consignment, _, tenth, eleventh =
            pcall(GetInboxInvoiceInfo, i)
        if ok and iType then
            if rawLogged < Mail.RAW_LOGS then
                rawLogged = rawLogged + 1
                ns.Log("mail raw invoice: %s | %s | %s | bid=%s buyout=%s deposit=%s cut=%s r10=%s r11=%s "
                    .. "daysLeft=%s subject=%s", tostring(iType), tostring(item), tostring(player), tostring(bid),
                    tostring(buyout), tostring(deposit), tostring(consignment), tostring(tenth), tostring(eleventh),
                    tostring(daysLeft), tostring(subject))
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
                    buyout = buyout, deposit = deposit, consignment = consignment, count = eleventh,
                    subject = subject }, hour, attach)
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
    local line = string.format("mail: %d new ledger entries, %d already known, %d skipped %s", added, known, skipped,
        #parts > 0 and ("(" .. table.concat(parts, " ") .. ")") or "")
    if line ~= Mail.lastLine or added > 0 then ns.Log("%s", line) end -- the inbox updates often: no repeats
    Mail.lastLine = line
    if added > 0 then ns.Changed("ledger") end
end

ns.RegisterEvent("MAIL_INBOX_UPDATE", Mail.Scan)
-- New mail arrived (HasNewMail changes): Overview's next step may now be "collect".
ns.RegisterEvent("UPDATE_PENDING_MAIL", function() ns.Changed("ledger") end)

-- Deposits paid when posting. Each AUCTION_HOUSE_AUCTION_CREATED is paired, in order, with the money
-- drop that comes with it (within PAIR_SECONDS, either order). Drops within PAIR_SECONDS of a purchase
-- event are purchases, never deposits. Anything left unpaired is logged as "deposit unknown", not zero.
-- Unverified on Forever: event order and one drop per auction (check 22).
Mail.PAIR_SECONDS = 2
local lastMoney, drops, creates, purchaseAt = nil, {}, {}, -100

local function nowT() return type(rawget(_G, "GetTime")) == "function" and GetTime() or (time and time() or 0) end

local function expire(list, label)
    local t = nowT()
    while list[1] and t - list[1].at > Mail.PAIR_SECONDS do
        local x = table.remove(list, 1)
        local amount = x.amount and (" (" .. ns.Money.Format(x.amount) .. ")") or ""
        ns.Log("deposit unknown: %s with no pair%s", label, amount)
    end
end

local function recordDeposit(amount)
    local L = ns.db.ledger
    L.seq = (L.seq or 0) + 1
    local t = time and time() or 0
    local ok = ns.Ledger.Add(ns.db, { id = string.format("deposit|%d|%d|n%d", t, amount, L.seq), t = t,
        kind = "deposit", item = "auction deposit", qty = 1, gross = amount })
    ns.Log("deposit: %s paid for a new auction%s", ns.Money.Format(amount), ok and "" or " (not recorded)")
    if ok and (ns.Ledger.lastDropped or 0) > 0 then
        ns.Log("ledger: full, dropped %d oldest entries (their cost basis is now unknown)", ns.Ledger.lastDropped)
    end
    if ok then ns.Changed("ledger") end
end

local function pair()
    expire(drops, "money drop")
    expire(creates, "auction created")
    while drops[1] and creates[1] do
        table.remove(creates, 1)
        recordDeposit(table.remove(drops, 1).amount)
    end
end

function Mail.OnMoney()
    local money = GetMoney and GetMoney()
    if type(money) ~= "number" then return end
    if lastMoney and money < lastMoney and nowT() - purchaseAt > Mail.PAIR_SECONDS then
        drops[#drops + 1] = { amount = lastMoney - money, at = nowT() }
        pair()
    end
    lastMoney = money
end

function Mail.OnAuctionCreated()
    creates[#creates + 1] = { at = nowT() }
    pair()
end

function Mail.OnPurchase()
    purchaseAt = nowT()
    drops = {} -- a drop just before a purchase event is the purchase
end

ns.RegisterEvent("PLAYER_LOGIN", function() lastMoney = GetMoney and GetMoney() end)
ns.RegisterEvent("PLAYER_MONEY", Mail.OnMoney)
ns.RegisterEvent("AUCTION_HOUSE_AUCTION_CREATED", Mail.OnAuctionCreated)
ns.RegisterEvent("COMMODITY_PURCHASE_SUCCEEDED", Mail.OnPurchase)
ns.RegisterEvent("AUCTION_HOUSE_PURCHASE_COMPLETED", Mail.OnPurchase)
ns.RegisterEvent("AUCTION_HOUSE_CLOSED", function() drops, creates = {}, {} end)
