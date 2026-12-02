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
    local fee = kind == "sell" and tonumber(inv.consignment) or nil -- missing: unknown, never assumed zero
    if fee and (fee < 0 or fee > gross or fee ~= math.floor(fee)) then return nil, "AH cut unknown" end
    local dep = kind == "sell" and tonumber(inv.deposit) or nil
    if dep and (dep < 0 or dep ~= math.floor(dep) or dep > gross + 1e12) then dep = nil end
    return {
        base = table.concat({ kind, inv.item, tostring(inv.player), gross, qty }, "|"),
        t = hour * 3600 - (kind == "sell" and Mail.SALE_DELAY or 0), kind = kind, item = inv.item,
        itemID = attach and attach.itemID, qty = qty, gross = gross, fee = fee, qtyFrom = qtyFrom,
        deposit = dep, arrived = kind == "sell" and hour * 3600 or nil, -- the deposit is refunded with the sale
    }
end

-- Mail identity. An invoice id is "<base>|<arrival hour>#<k>". Identical invoices (same base, arrival within
-- an hour) are told apart by which ids are still in this character's inbox: ledger.present[char] holds the
-- ids last seen there. A mail matching a present id is that mail; any other is new and takes the lowest
-- unused k. An id leaves `present` only when a complete inbox read in the same mailbox visit no longer shows
-- it after an earlier read did (so an inbox that is still loading never makes old mail look new).
local visitSeen = {} -- ids seen during this mailbox visit

local function charKey()
    local ok, n = pcall(UnitName, "player")
    return ok and type(n) == "string" and n ~= "" and n or "?"
end

local function idHour(id) return tonumber(id:match("|(%-?%d+)#%d+$")) end

-- The id for one invoice: a present id it matches, or a new one. used: ids matched this read.
local function assign(base, hour, present, migrating, used)
    local ids = ns.db.ledger.ids
    for k = 1, 99 do
        local any = false
        for h = hour - 1, hour + 1 do
            local id = base .. "|" .. h .. "#" .. k
            if ids[id] then any = true end
            if not used[id] and (present[id] or (migrating and ids[id])) then return id, true end
        end
        if not any then break end
    end
    for k = 1, 999 do
        local id = base .. "|" .. hour .. "#" .. k
        if not ids[id] and not used[id] then return id, false end
    end
    return nil
end

function Mail.Scan()
    if not (fn("GetInboxNumItems") and fn("GetInboxInvoiceInfo") and fn("GetInboxHeaderInfo")) then
        ns.Log("mail: inbox API missing, no ledger capture")
        return
    end
    if not (ns.db and ns.db.ledger) then return end
    local L, who, now = ns.db.ledger, charKey(), time()
    if type(L.present) ~= "table" then L.present = {} end
    local migrating = type(L.present[who]) ~= "table" -- first read with identity tracking: known = present
    local present = migrating and {} or L.present[who]
    local okN, n, total = pcall(GetInboxNumItems)
    n = okN and tonumber(n) or 0
    local complete = okN and (tonumber(total) == nil or tonumber(total) == n)
    local added, known, skipped, why, used = 0, 0, 0, {}, {}
    for i = 1, n do
        local okH, _, _, _, subject, _, _, daysLeft = pcall(GetInboxHeaderInfo, i)
        local ok, iType, item, player, bid, buyout, deposit, consignment, _, tenth, eleventh =
            pcall(GetInboxInvoiceInfo, i)
        if not ok or not okH then complete = false end -- a read failed: absence proves nothing this time
        if ok and iType then
            if rawLogged < Mail.RAW_LOGS then
                rawLogged = rawLogged + 1
                ns.Log("mail raw invoice: %s | %s | %s | bid=%s buyout=%s deposit=%s cut=%s r10=%s r11=%s "
                    .. "daysLeft=%s subject=%s", tostring(iType), tostring(item), player and "<player>" or "nil",
                    tostring(bid), tostring(buyout), tostring(deposit), tostring(consignment), tostring(tenth),
                    tostring(eleventh), tostring(daysLeft), tostring(subject))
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
                    local id, same = assign(ev.base, hour, present, migrating, used)
                    ev.base = nil
                    if not id then
                        ev, reason = nil, "too many identical mails"
                    else
                        used[id], visitSeen[id] = true, true
                        ev.id = id
                        if same then ev, reason = nil, "already recorded" end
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
                    ns.Log("ledger: full, folded %d oldest entries into the summary", ns.Ledger.lastDropped)
                end
            elseif reason == "already recorded" then
                known = known + 1
            else
                skipped = skipped + 1
                why[reason] = (why[reason] or 0) + 1
            end
        end
    end
    -- Update which ids are in the inbox now (see above), dropping any older than a mail lifetime.
    for id in pairs(used) do present[id] = true end
    if complete then
        for id in pairs(visitSeen) do
            if not used[id] then present[id], visitSeen[id] = nil, nil end
        end
    end
    local oldest = math.floor(now / 3600) - (Mail.AH_MAIL_DAYS + 1) * 24
    for id in pairs(present) do
        local h = idHour(id)
        if not h or h < oldest then present[id] = nil end
    end
    L.present[who] = present
    local parts = {}
    for k, v in pairs(why) do parts[#parts + 1] = k .. "=" .. v end
    table.sort(parts)
    local line = string.format("mail: %d new ledger entries, %d already known, %d skipped %s%s", added, known,
        skipped, #parts > 0 and ("(" .. table.concat(parts, " ") .. ")") or "",
        complete and "" or " (inbox partly loaded)")
    if line ~= Mail.lastLine or added > 0 then ns.Log("%s", line) end -- the inbox updates often: no repeats
    Mail.lastLine = line
    if added > 0 then ns.Changed("ledger") end
end

ns.RegisterEvent("MAIL_SHOW", function() visitSeen = {} end)
ns.RegisterEvent("MAIL_CLOSED", function() visitSeen = {} end)
ns.RegisterEvent("MAIL_INBOX_UPDATE", Mail.Scan)
-- New mail arrived (HasNewMail changes): Overview's next step may now be "collect".
ns.RegisterEvent("UPDATE_PENDING_MAIL", function() ns.Changed("ledger") end)

-- Deposits paid when posting. While the AH is open, money drops and AUCTION_HOUSE_AUCTION_CREATED events
-- that follow each other within PAIR_SECONDS form one burst. A burst is settled once it has been quiet for
-- PAIR_SECONDS (or the AH closes): as many drops as auctions created, and no purchase event in or next to
-- it, makes every drop a deposit (the total is exact, whichever drop belongs to which post). Any other burst
-- with a post in it is unresolved: logged and counted, never booked as a deposit or as zero. Drops with no
-- post are not deposits. Unverified on Forever: event order and one drop per auction (check 22).
Mail.PAIR_SECONDS = 2
local lastMoney, ahOpen, burst, purchaseAt = nil, false, nil, -100

local function nowT() return type(rawget(_G, "GetTime")) == "function" and GetTime() or (time and time() or 0) end

local function recordDeposit(amount)
    local L = ns.db.ledger
    L.seq = (L.seq or 0) + 1
    local t = time and time() or 0
    local ok = ns.Ledger.Add(ns.db, { id = string.format("deposit|%d|%d|n%d", t, amount, L.seq), t = t,
        kind = "deposit", item = "auction deposit", qty = 1, gross = amount })
    ns.Log("deposit: %s paid for a new auction%s", ns.Money.Format(amount), ok and "" or " (not recorded)")
    if ok then ns.Changed("ledger") end
end

-- Settle the burst if it is quiet (or force). Returns nothing; exposed for tests.
function Mail.Settle(force)
    local b = burst
    if not b or (not force and nowT() - b.last <= Mail.PAIR_SECONDS) then return end
    burst = nil
    if b.creates == 0 then return end
    local nearBuy = purchaseAt >= b.first - Mail.PAIR_SECONDS and purchaseAt <= b.last + Mail.PAIR_SECONDS
    if #b.drops == b.creates and not nearBuy then
        for _, amount in ipairs(b.drops) do recordDeposit(amount) end
        return
    end
    local L = ns.db and ns.db.ledger
    if L then L.unresolvedDeposits = (tonumber(L.unresolvedDeposits) or 0) + b.creates end
    ns.Log("deposit unknown: %d auctions created, %d money drops%s: not recorded", b.creates, #b.drops,
        nearBuy and ", next to a purchase" or "")
    ns.Changed("ledger")
end

local function note(kind, amount)
    Mail.Settle()
    local t = nowT()
    burst = burst or { first = t, drops = {}, creates = 0 }
    burst.last = t
    if kind == "drop" then burst.drops[#burst.drops + 1] = amount else burst.creates = burst.creates + 1 end
    local timer = rawget(_G, "C_Timer")
    if type(timer) == "table" and type(timer.After) == "function" then
        pcall(timer.After, Mail.PAIR_SECONDS + 0.1, function() Mail.Settle() end)
    end
end

function Mail.OnMoney()
    local money = GetMoney and GetMoney()
    if type(money) ~= "number" then return end
    if ahOpen and lastMoney and money < lastMoney then note("drop", lastMoney - money) end
    lastMoney = money
end

function Mail.OnAuctionCreated(_, auctionID)
    ns.Log("deposit: auction created (id %s)", tostring(auctionID)) -- payload for check 22
    if ahOpen then note("create") end
end

function Mail.OnPurchase()
    purchaseAt = nowT()
end

ns.RegisterEvent("PLAYER_LOGIN", function() lastMoney = GetMoney and GetMoney() end)
ns.RegisterEvent("PLAYER_MONEY", Mail.OnMoney)
ns.RegisterEvent("AUCTION_HOUSE_AUCTION_CREATED", Mail.OnAuctionCreated)
ns.RegisterEvent("COMMODITY_PURCHASE_SUCCEEDED", Mail.OnPurchase)
ns.RegisterEvent("AUCTION_HOUSE_PURCHASE_COMPLETED", Mail.OnPurchase)
ns.RegisterEvent("AUCTION_HOUSE_SHOW", function() ahOpen = true end)
ns.RegisterEvent("AUCTION_HOUSE_CLOSED", function()
    Mail.Settle(true)
    ahOpen = false
end)
