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

-- Unresolved settled invoices (pure, after a whole inbox read). markers: { [key] = { ident, hour, expires, kind,
-- item, why, t } }; oks / fails: { ident, hour, expires } of this read (expires: when that mail expires, to the
-- second, or nil when its age is not precise). A marker is cleared only on positive evidence that its own mail
-- was recorded: one clean read of the same identity expiring at the same moment (MATCH_SECONDS), with no other
-- mail of that identity close enough to be confused with it (else it is marked ambiguous and kept). A marker
-- whose mail had no precise age (one per unreadable mail, reused across reads), was ambiguous, or was collected
-- unreadable stays until the player acknowledges it
-- (/fireforever ledger ack). Markers are dated at the trade (arrival, minus the sale delay for sales); unknown
-- arrival: t nil (every period).
Mail.MATCH_SECONDS = 10
local function sameMail(a, b) return a and b and math.abs(a - b) <= Mail.MATCH_SECONDS end
function Mail.Reconcile(markers, oks, fails)
    local claimed, used = {}, {}
    -- Another mail of the same identity this close in expiry cannot be told apart from it: ambiguous.
    local function crowded(ident, exp, self)
        for _, list in ipairs({ oks, fails }) do
            for _, x in ipairs(list) do
                if x ~= self and x.ident == ident and x.expires and math.abs(x.expires - exp) <= 2 * Mail.MATCH_SECONDS
                then
                    return true
                end
            end
        end
        return false
    end
    for _, f in ipairs(fails) do
        local hit
        for key, m in pairs(markers) do
            -- the same mail failing again: same expiry when dated; an undated marker of that identity otherwise
            if not claimed[key] and type(m) == "table" and m.ident == f.ident
                and ((f.expires and sameMail(m.expires, f.expires)) or (not f.expires and not m.expires)) then
                hit = key
                break
            end
        end
        if not hit then
            local k = 1
            repeat
                hit = f.ident .. "|" .. tostring(f.expires or "?") .. "#" .. k
                k = k + 1
            until not markers[hit] and not claimed[hit]
            markers[hit] = { ident = f.ident, hour = f.hour, expires = f.expires, kind = f.kind, item = f.item,
                t = f.hour and (f.hour * 3600 - (f.kind == "seller" and Mail.SALE_DELAY or 0)) or nil }
        end
        local m = markers[hit]
        m.why = f.why
        if m.expires and crowded(f.ident, m.expires, f) then m.ambiguous = true end
        claimed[hit] = true
    end
    -- Saved markers whose expiries overlap cannot be told apart either: all of them become ambiguous.
    for k1, a in pairs(markers) do
        if type(a) == "table" and a.expires then
            for k2, b in pairs(markers) do
                if k1 ~= k2 and type(b) == "table" and b.ident == a.ident and b.expires
                    and math.abs(b.expires - a.expires) <= 2 * Mail.MATCH_SECONDS then
                    a.ambiguous, b.ambiguous = true, true
                end
            end
        end
    end
    for key, m in pairs(markers) do
        if not claimed[key] and type(m) == "table" and m.expires and not m.ambiguous then
            local found
            for i, x in ipairs(oks) do
                if not used[i] and x.ident == m.ident and sameMail(x.expires, m.expires) then
                    if crowded(m.ident, m.expires, x) then -- two candidates: cannot tell which was ours
                        m.ambiguous = true
                        found = nil
                        break
                    end
                    found = found or i
                end
            end
            if found then
                used[found] = true -- one clean read clears one marker
                markers[key] = nil
            end
        end
    end
end

function Mail.EventFrom(inv, hour, attach)
    if inv.type ~= "buyer" and inv.type ~= "seller" then return nil, "not a settled invoice" end
    if type(inv.item) ~= "string" or inv.item == "" then return nil, "no item name" end
    local qty, qtyFrom = Mail.Quantity(inv, attach)
    if not qty then return nil, qtyFrom end
    -- The amount paid or received is `bid` (the mail frame shows it for both). Buyout is the price per item on
    -- commodity invoices, so it stands for the total only when one item changed hands.
    local gross = tonumber(inv.bid)
    if not gross or gross <= 0 then
        if qty ~= 1 then return nil, "total unknown" end
        gross = tonumber(inv.buyout)
    end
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

-- Mail identity. An invoice id is "<character GUID>|<base>|<arrival hour>#<k>", so two characters' identical
-- invoices never collide. ledger.present[GUID] holds the ids last seen in that character's inbox. A mail
-- matching a present id (arrival hour +-1) is that mail; otherwise it takes the lowest unused k. An id leaves
-- `present` only when a complete read in the same mailbox visit no longer shows it after an earlier read did.
-- Complete = shown equals total, every read succeeded, and no auction-house mail lacked its invoice (the AH's
-- sender name is learned from mails that had one). If a mail is taken and an identical one arrives between two
-- reads, they cannot be told apart: it counts once. A known mail that reads as a different valid invoice (another
-- amount or quantity) looks like a new mail: the client gives mail no id, so this cannot be ruled out.
-- Ids from before character scoping ("<base>|<hour>#<k>") are each honoured once, durably (ledger.legacyClaims):
-- a mail that arrived before ledger.scopedSince and matches an unclaimed one is already recorded, by some
-- character (ownership unknown). If matching legacy ids exist but all are claimed, the mail is recorded as new and
-- counted in ledger.legacyAmbiguous: it may be a second copy, or one of them was another character's.
local visitSeen = {} -- ids seen during this mailbox visit

local function guid()
    local ok, g = pcall(UnitGUID, "player")
    return ok and type(g) == "string" and g ~= "" and g or nil
end

local function idHour(id) return tonumber(id:match("|(%-?%d+)#%d+$")) end

-- The id for one invoice and whether it is a mail already recorded. used: ids matched this read.
local function assign(who, base, hour, present, used, legacyBefore)
    local ids = ns.db.ledger.ids
    local scoped = who .. "|" .. base
    for k = 1, 99 do
        local any = false
        for h = hour - 1, hour + 1 do
            local id = scoped .. "|" .. h .. "#" .. k
            if ids[id] then any = true end
            if not used[id] and present[id] then return id, true end
        end
        if not any then break end
    end
    local claims, ambiguous = ns.db.ledger.legacyClaims, false
    if legacyBefore and hour <= legacyBefore then
        for k = 1, 99 do
            local any = false
            for h = hour - 1, hour + 1 do
                local old = base .. "|" .. h .. "#" .. k
                if ids[old] then
                    any = true
                    if not used[old] and not claims[old] then
                        used[old], claims[old] = true, true
                        return nil, true, old
                    end
                    ambiguous = true
                end
            end
            if not any then break end
        end
    end
    for k = 1, 999 do
        local id = scoped .. "|" .. hour .. "#" .. k
        if not ids[id] and not used[id] then return id, false, nil, ambiguous end
    end
    return nil
end

local function whole(n) return type(n) == "number" and n >= 0 and n == math.floor(n) and n < 2 ^ 31 end

function Mail.Scan()
    if not (fn("GetInboxNumItems") and fn("GetInboxInvoiceInfo") and fn("GetInboxHeaderInfo")) then
        ns.Log("mail: inbox API missing, no ledger capture")
        return
    end
    if not (ns.db and ns.db.ledger) then return end
    local who = guid()
    if not who then return ns.Log("mail: no character GUID, invoices not read") end
    local L, now = ns.db.ledger, time()
    if type(L.present) ~= "table" then L.present = {} end
    if type(L.unresolved) ~= "table" then L.unresolved = {} end
    if type(L.ahSenders) ~= "table" then L.ahSenders = {} end
    if type(L.legacyClaims) ~= "table" then L.legacyClaims = {} end
    if not tonumber(L.scopedSince) then L.scopedSince = math.floor(now / 3600) end -- set once, on upgrade
    local present = type(L.present[who]) == "table" and L.present[who] or {}
    local okN, n, total = pcall(GetInboxNumItems)
    local complete = okN and whole(n) and whole(total) and total == n
    n = okN and whole(n) and n or 0
    local added, known, skipped, why, used = 0, 0, 0, {}, {}
    local oks, fails = {}, {} -- settled invoices read (or known) and not readable this read, for the markers
    local unreadable = 0
    for i = 1, n do
        local okH, _, _, sender, subject, _, _, daysLeft = pcall(GetInboxHeaderInfo, i)
        local ok, iType, item, player, bid, buyout, deposit, consignment, _, tenth, eleventh =
            pcall(GetInboxInvoiceInfo, i)
        local ageOK = type(daysLeft) == "number" and daysLeft >= 0 and daysLeft <= Mail.AH_MAIL_DAYS + 1
        if not ok or not okH or not ageOK then complete = false end
        if ok and okH and iType and type(sender) == "string" then L.ahSenders[sender] = true end
        if ok and okH and not iType and (type(sender) ~= "string" or L.ahSenders[sender] or not next(L.ahSenders)) then
            complete, unreadable = false, unreadable + 1 -- an AH mail without its invoice: maybe still loading
        end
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
            local ev, reason, id, same
            -- A settled invoice that cannot be recorded is remembered (durably, once per invoice) until it is,
            -- so reports know a sale or purchase may be missing even after the mail is collected.
            local settled = iType == "buyer" or iType == "seller"
            -- identity of this mail for unresolved-invoice markers: fields that do not change once readable
            local ident = settled and table.concat({ who, tostring(iType), tostring(item), tostring(player) }, "|")
                or nil
            local mhour = okH and ageOK and daysLeft ~= math.floor(daysLeft) and arrivalHour(daysLeft, now) or nil
            -- when this mail expires: the same for one mail across reads, different for another (to the second)
            local mexp = mhour and math.floor(now + daysLeft * 86400 + 0.5) or nil
            if okH and ageOK and daysLeft ~= math.floor(daysLeft) then
                local hour = arrivalHour(daysLeft, now)
                ev, reason = Mail.EventFrom({ type = iType, item = item, player = player, bid = bid,
                    buyout = buyout, deposit = deposit, consignment = consignment, count = eleventh,
                    subject = subject }, hour, attach)
                if ev then
                    local legacy, ambiguous
                    id, same, legacy, ambiguous = assign(who, ev.base, hour, present, used, tonumber(L.scopedSince))
                    if ambiguous then
                        L.legacyAmbiguous = (tonumber(L.legacyAmbiguous) or 0) + 1
                        ns.Log("mail: %s may be a second copy of a mail recorded before 0.23 (recorded)",
                            tostring(item))
                    end
                    if legacy then -- recorded before scoping: keep it known under this character's id too
                        id = select(1, assign(who, ev.base, hour, present, used))
                        if id then L.ids[id] = true end
                    end
                    ev.base = nil
                    if not id and not legacy then
                        ev, reason = nil, "too many identical mails"
                    else
                        ev.id = id
                        if same then ev, reason = nil, "already recorded" end
                    end
                end
            elseif okH and ageOK then
                reason = "mail age not precise"
            else
                reason = "no mail age"
            end
            if not ev and reason ~= "already recorded" and reason ~= "not a settled invoice" then
                complete = false -- a settled invoice that could not be read this time: absence proves nothing
            end
            if ev then
                -- A purchase invoice read now happened no later than now (its hour-rounded date may be later):
                -- evidence the ledger uses to order it before crafts (Ledger.Add).
                if ev.kind == "buy" and type(now) == "number" then ev.seen = math.floor(now) end
                local res, bad = ns.Ledger.Add(ns.db, ev)
                if res == nil then complete = false end
                if ident then
                    local list = res ~= nil and oks or fails
                    list[#list + 1] = { ident = ident, hour = mhour, expires = mexp, kind = iType,
                        item = tostring(item), why = tostring(bad) }
                end
                if res ~= nil then used[id], visitSeen[id] = true, true end -- only accepted or known events
                if res then added = added + 1 elseif res == false then known = known + 1 else
                    skipped = skipped + 1
                    why[bad or "invalid"] = (why[bad or "invalid"] or 0) + 1
                end
                if res and (ns.Ledger.lastDropped or 0) > 0 then
                    ns.Log("ledger: full, folded %d oldest entries into the summary", ns.Ledger.lastDropped)
                end
            elseif reason == "already recorded" then
                known = known + 1
                if id then used[id], visitSeen[id] = true, true end
                if ident then oks[#oks + 1] = { ident = ident, hour = mhour, expires = mexp } end
            else
                skipped = skipped + 1
                why[reason] = (why[reason] or 0) + 1
                if ident and reason ~= "not a settled invoice" then
                    fails[#fails + 1] = { ident = ident, hour = mhour, expires = mexp, kind = iType,
                        item = tostring(item), why = tostring(reason) }
                end
            end
        end
    end
    Mail.Reconcile(L.unresolved, oks, fails)
    -- Update which ids are in the inbox now (see above), dropping any older than a mail lifetime.
    for id in pairs(used) do if id:sub(1, #who + 1) == who .. "|" then present[id] = true end end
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
        complete and "" or string.format(" (inbox not fully read%s)",
            unreadable > 0 and (", " .. unreadable .. " AH mails without invoice") or ""))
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
-- PAIR_SECONDS, even after the AH closes (a late purchase event can still rule it out): as many drops as
-- auctions created, and no purchase event in or next to it, makes every drop a deposit. This is inferred, not
-- proven (other spending at the AH could match), so deposits are marked inferred and dated when first seen.
-- Any other burst with a post in it is unresolved: logged and counted (saved), never booked as a deposit or as
-- zero. Drops with no post are not deposits. Unverified on Forever: event order, one drop per auction (check 22).
Mail.PAIR_SECONDS = 2
local lastMoney, ahOpen, burst, purchaseAt = nil, false, nil, -100

local function nowT() return type(rawget(_G, "GetTime")) == "function" and GetTime() or (time and time() or 0) end

local function recordDeposit(amount, t)
    local L = ns.db.ledger
    L.seq = (L.seq or 0) + 1
    local ok = ns.Ledger.Add(ns.db, { id = string.format("deposit|%d|%d|n%d", t, amount, L.seq), t = t,
        kind = "deposit", item = "auction deposit", qty = 1, gross = amount, inferred = true })
    ns.Log("deposit: %s paid for a new auction%s", ns.Money.Format(amount), ok and "" or " (not recorded)")
    if ok then ns.Changed("ledger") end
end

-- Settle the burst if it is quiet (or force, tests only). Returns nothing.
function Mail.Settle(force)
    local b = burst
    if not b or (not force and nowT() - b.last <= Mail.PAIR_SECONDS) then return end
    burst = nil
    if b.creates == 0 then return end
    local nearBuy = purchaseAt >= b.first - Mail.PAIR_SECONDS and purchaseAt <= b.last + Mail.PAIR_SECONDS
    if #b.drops == b.creates and not nearBuy then
        for _, amount in ipairs(b.drops) do recordDeposit(amount, b.at) end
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
    burst = burst or { first = t, at = time and time() or 0, drops = {}, creates = 0 }
    burst.last = t
    if kind == "drop" then burst.drops[#burst.drops + 1] = amount else burst.creates = burst.creates + 1 end
    local timer = rawget(_G, "C_Timer")
    if type(timer) == "table" and type(timer.After) == "function" then
        pcall(timer.After, Mail.PAIR_SECONDS + 0.1, function() Mail.Settle() end)
    end
end

function Mail.OnMoney()
    local money = GetMoney and GetMoney()
    if type(money) ~= "number" or money ~= math.floor(money) or money < 0 or money >= 2 ^ 53 then return end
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
ns.RegisterEvent("AUCTION_HOUSE_CLOSED", function() ahOpen = false end)
-- Logging out with a burst still waiting: its posts are counted as unresolved, never booked or lost silently.
ns.RegisterEvent("PLAYER_LOGOUT", function()
    if burst and burst.creates > 0 and ns.db and ns.db.ledger then
        local L = ns.db.ledger
        L.unresolvedDeposits = (tonumber(L.unresolvedDeposits) or 0) + burst.creates
    end
    burst = nil
end) -- a pending burst still waits its quiet time

-- Unread AH mails that could not be recorded stay in reports as missing until their own mail is read, or until
-- the player says they are done with them.
ns.AddCommand("ledger", "ack  - stop reporting AH mails that could not be read (they stay missing from totals)",
    function(args)
        local L = ns.db and ns.db.ledger
        local n = 0
        for _ in pairs(L and type(L.unresolved) == "table" and L.unresolved or {}) do n = n + 1 end
        if (type(args) == "table" and args[1] or args) ~= "ack" then
            return ns.Print(("%d AH mails could not be read. /fireforever ledger ack stops reporting them as "
                .. "missing (their sales or purchases stay out of the totals)."):format(n))
        end
        if L then
            L.acknowledged = (tonumber(L.acknowledged) or 0) + n
            L.unresolved = {}
        end
        ns.Log("ledger: %d unresolved AH mails acknowledged", n)
        ns.Print(("%d unread AH mails acknowledged."):format(n))
    end)
