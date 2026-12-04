-- FIREForever - SelfTest: run the in-game checks in one command.
-- Copyright (C) 2026 tkbiccay
-- This program is free software: you can redistribute it and/or modify it under the
-- terms of the GNU General Public License v3 or later. See LICENSE for details.
--
-- /fireforever selftest probes the client and saves a plain-text report in FIREForeverDB.
-- After /reload, tools/report.ps1 copies it to the clipboard. Read-only: it never calls
-- the auction house and never changes another addon. Lua 5.1, plain ASCII.

local _, ns = ...
ns = ns or {}

local SelfTest = {}
ns.SelfTest = SelfTest

SelfTest.MAX_ITEMS = 5

local function fn(t, name)
    return type(t) == "table" and type(t[name]) == "function"
end

local function money(c)
    return ns.Money and ns.Money.Format(c) or tostring(c)
end

-- Each check returns status ("PASS", "FAIL", "INFO") and a detail string.
local checks = {}

checks[#checks + 1] = { "build", function()
    if type(GetBuildInfo) ~= "function" then return "FAIL", "GetBuildInfo missing" end
    local version, build, date, iface = GetBuildInfo()
    local detail = string.format("version=%s build=%s date=%s interface=%s",
        tostring(version), tostring(build), tostring(date), tostring(iface))
    if type(iface) == "number" and iface >= 16000 and iface < 17000 then
        return "PASS", detail
    end
    return "FAIL", detail .. " (expected 16000-16999)"
end }

checks[#checks + 1] = { "addon", function()
    local loaded = fn(C_AddOns, "IsAddOnLoaded") and C_AddOns.IsAddOnLoaded(ns.name)
    return loaded and "PASS" or "FAIL", string.format("loaded=%s version=%s",
        tostring(loaded), tostring(ns.version))
end }

checks[#checks + 1] = { "savedvariables", function()
    local db = ns.db
    if type(db) ~= "table" then return "FAIL", "FIREForeverDB not initialised" end
    local last = type(db.selftest) == "table" and db.selftest.loadCount
    if type(last) ~= "number" then
        return "INFO", string.format("loadCount=%d; /reload and run selftest again to confirm saving",
            db.loadCount)
    end
    if db.loadCount > last then
        return "PASS", string.format("loadCount=%d, was %d at last selftest", db.loadCount, last)
    end
    return "FAIL", string.format("loadCount=%d did not grow since last selftest (%d)", db.loadCount, last)
end }

checks[#checks + 1] = { "errorhook", function()
    if type(geterrorhandler) ~= "function" then return "FAIL", "geterrorhandler missing" end
    if ns.errorHookMode == "seterrorhandler" and geterrorhandler() == ns.errorHandler then
        return "PASS", "our error handler is active"
    end
    if ns.errorHookMode == "buggrabber" then
        return "PASS", "errors captured via BugGrabber callback"
    end
    if ns.errorHookMode == "seterrorhandler" then
        return "FAIL", "another addon replaced the error handler after us"
    end
    return "FAIL", "no error hook installed"
end }

checks[#checks + 1] = { "auctionator", function()
    local a = rawget(_G, "Auctionator")
    local api = type(a) == "table" and type(a.API) == "table" and a.API.v1
    if type(api) ~= "table" then return "FAIL", "Auctionator not loaded" end
    local hasPrice = fn(api, "GetAuctionPriceByItemID")
    local hasAge = fn(api, "GetAuctionAgeByItemID")
    local badThrows = "n/a"
    if hasPrice then
        badThrows = tostring(not pcall(api.GetAuctionPriceByItemID, ns.Prices.CALLER_ID, "notanitem"))
    end
    return hasPrice and "PASS" or "FAIL", string.format("priceAPI=%s ageAPI=%s badIdThrows=%s",
        tostring(hasPrice), tostring(hasAge), badThrows)
end }

checks[#checks + 1] = { "api", function()
    local parts = {}
    local function probe(label, t, name)
        parts[#parts + 1] = label .. "=" .. tostring(fn(t, name))
    end
    probe("C_Item.GetItemInfo", C_Item, "GetItemInfo")
    probe("C_Container.GetContainerItemID", C_Container, "GetContainerItemID")
    probe("C_AuctionHouse.SendBrowseQuery", C_AuctionHouse, "SendBrowseQuery")
    parts[#parts + 1] = "HasNewMail=" .. tostring(type(rawget(_G, "HasNewMail")) == "function")
    probe("C_AuctionHouse.GetOwnedAuctions", C_AuctionHouse, "GetOwnedAuctions")
    probe("C_AuctionHouse.IsThrottledMessageSystemReady", C_AuctionHouse, "IsThrottledMessageSystemReady")
    parts[#parts + 1] = "C_Secrets=" .. tostring(type(rawget(_G, "C_Secrets")) == "table")
    probe("C_MerchantFrame.GetItemInfo", rawget(_G, "C_MerchantFrame"), "GetItemInfo")
    probe("C_Container.PickupContainerItem", C_Container, "PickupContainerItem")
    local atr = rawget(_G, "Auctionator")
    local atrAPI = type(atr) == "table" and type(atr.API) == "table" and atr.API.v1 or nil
    probe("Auctionator.API.v1.MultiSearchExact", atrAPI, "MultiSearchExact")
    for _, g in ipairs({ "GetCursorInfo", "InCombatLockdown" }) do
        parts[#parts + 1] = g .. "=" .. tostring(type(rawget(_G, g)) == "function")
    end
    for _, g in ipairs({ "GetMerchantNumItems", "GetMerchantItemInfo", "GetMerchantItemID", "UnitGUID",
        "GetInboxNumItems", "GetInboxHeaderInfo", "GetInboxInvoiceInfo", "GetInboxText" }) do
        parts[#parts + 1] = g .. "=" .. tostring(type(rawget(_G, g)) == "function")
    end
    -- Which events this client knows (registering an unknown one errors). Needed for the ledger.
    local f = CreateFrame("Frame")
    local known = {}
    for _, e in ipairs({ "PLAYER_MONEY", "MERCHANT_SHOW", "MAIL_INBOX_UPDATE", "AUCTION_HOUSE_PURCHASE_COMPLETED",
        "AUCTION_HOUSE_AUCTION_CREATED", "AUCTION_CANCELED", "AUCTION_HOUSE_SHOW_FORMATTED_NOTIFICATION",
        "AUCTION_HOUSE_SHOW_NOTIFICATION", "OWNED_AUCTIONS_UPDATED", "COMMODITY_PURCHASE_SUCCEEDED",
        "GET_ITEM_INFO_RECEIVED", "BAG_UPDATE_DELAYED" }) do
        known[#known + 1] = e .. "=" .. tostring(pcall(f.RegisterEvent, f, e))
    end
    f:UnregisterAllEvents()
    parts[#parts + 1] = "events: " .. table.concat(known, " ")
    return "INFO", table.concat(parts, " ")
end }

-- Facts behind the pending in-game checks (22-35), gathered without any click, so one selftest answers most of
-- what docs/verify.md asks. Read-only.
checks[#checks + 1] = { "pending", function()
    local parts = {}
    local function g(name) return type(rawget(_G, name)) == "function" end
    local ts = rawget(_G, "C_TradeSkillUI")
    for _, n in ipairs({ "GetRecipeSchematic", "GetAllRecipeIDs", "GetRecipeInfo", "GetBaseProfessionInfo" }) do
        parts[#parts + 1] = "C_TradeSkillUI." .. n .. "=" .. tostring(fn(ts, n))
    end
    local ah = rawget(_G, "C_AuctionHouse")
    for _, n in ipairs({ "CalculateCommodityDeposit", "CalculateItemDeposit" }) do
        parts[#parts + 1] = "C_AuctionHouse." .. n .. "=" .. tostring(fn(ah, n))
    end
    for _, n in ipairs({ "GetProfessions", "GetProfessionInfo", "issecretvalue", "UnitFactionGroup",
        "UnitCastingInfo" }) do
        parts[#parts + 1] = n .. "=" .. tostring(g(n))
    end
    if g("UnitFactionGroup") then
        local ok, f = pcall(UnitFactionGroup, "player")
        parts[#parts + 1] = "faction=" .. tostring(ok and f)
    end
    local enum = rawget(_G, "Enum")
    local bi = type(enum) == "table" and type(enum.BagIndex) == "table" and enum.BagIndex or nil
    parts[#parts + 1] = string.format("BagIndex.Bank=%s NUM_BANKBAGSLOTS=%s", tostring(bi and bi.Bank),
        tostring(rawget(_G, "NUM_BANKBAGSLOTS")))
    local f = CreateFrame("Frame")
    local known = {}
    for _, e in ipairs({ "UNIT_SPELLCAST_SUCCEEDED", "TRADE_SKILL_SHOW", "TRADE_SKILL_LIST_UPDATE",
        "BANKFRAME_OPENED", "UPDATE_PENDING_MAIL", "QUEST_COMPLETE", "COMMODITY_SEARCH_RESULTS_UPDATED" }) do
        known[#known + 1] = e .. "=" .. tostring(pcall(f.RegisterEvent, f, e))
    end
    f:UnregisterAllEvents()
    parts[#parts + 1] = "events: " .. table.concat(known, " ")
    local function count(t)
        local n = 0
        for _ in pairs(type(t) == "table" and t or {}) do n = n + 1 end
        return n
    end
    parts[#parts + 1] = string.format("recipes: catalog lines=%d names=%d all=%s", count(ns.recipeCatalog),
        count(ns.recipeNames), tostring(ns.Crafts and ns.Crafts.AllRecipes and #ns.Crafts.AllRecipes()))
    local sd = type(ns.salesData) == "table" and ns.salesData or {}
    parts[#parts + 1] = string.format("sales: region=%s ruleset=%s at=%s source=%s", tostring(sd.region),
        tostring(sd.ruleset), tostring(sd.at), tostring(sd.source))
    local db = type(ns.db) == "table" and ns.db or {}
    local led = type(db.ledger) == "table" and db.ledger or {}
    parts[#parts + 1] = string.format("saved: stock chars=%d crafters=%d recipe chars=%d keep=%d ledger events=%d "
        .. "crafts skipped=%s", count(db.stock), count(db.craftersV2), count(db.recipes), count(db.keep),
        count(led.events), tostring(led.craftsSkipped))
    return "INFO", table.concat(parts, " ")
end }

-- Raw fields of the first owned auction (needs the AH Auctions tab opened once this session).
checks[#checks + 1] = { "owned", function()
    local O = ns.Owned
    if not O or not O.readAt then return "INFO", "not read yet: open the AH Auctions tab, then run selftest" end
    local a = O.first
    if type(a) ~= "table" then return "INFO", string.format("%d active auctions, none to show", #O.list) end
    local k = type(a.itemKey) == "table" and a.itemKey or {}
    return "INFO", string.format("%d active; first: auctionID=%s itemID=%s itemLevel=%s quantity=%s "
        .. "buyoutAmount=%s bidAmount=%s timeLeftSeconds=%s timeLeft=%s status=%s", #O.list, tostring(a.auctionID),
        tostring(k.itemID),
        tostring(k.itemLevel), tostring(a.quantity), tostring(a.buyoutAmount), tostring(a.bidAmount),
        tostring(a.timeLeftSeconds), tostring(a.timeLeft), tostring(a.status))
end }

-- Up to MAX_ITEMS distinct items from the backpack and bags, priced every way we can.
local function bagItems()
    local ids, seen = {}, {}
    if not (fn(C_Container, "GetContainerNumSlots") and fn(C_Container, "GetContainerItemID")) then
        return ids
    end
    for bag = 0, 4 do
        local slots = C_Container.GetContainerNumSlots(bag) or 0
        for slot = 1, slots do
            local id = C_Container.GetContainerItemID(bag, slot)
            if id and not seen[id] then
                seen[id] = true
                ids[#ids + 1] = id
                if #ids >= SelfTest.MAX_ITEMS then return ids end
            end
        end
    end
    return ids
end

local function priceLines(lines)
    local ids = bagItems()
    if #ids == 0 then
        lines[#lines + 1] = "INFO prices: no bag items found (or C_Container missing)"
        return
    end
    for _, id in ipairs(ids) do
        local ah, ahWhy = ns.Prices.Auction(id)
        local age, ageWhy = ns.Prices.AuctionAge(id)
        local vendor, vendorWhy = ns.Prices.Vendor(id)
        local c = ns.Prices.Class(id)
        local groups, known = {}, true
        for _, e in ipairs(ns.Bags and ns.Bags.Get() or {}) do
            if e.itemID == id then
                groups[#groups + 1] = e.boundKnown and tostring(e.bound) or "unknown"
                known = known and e.boundKnown
            end
        end
        local bound = #groups == 0 and "unknown" or table.concat(groups, "+")
        local guard, why = ns.Bags.GuardFor(id, #groups > 0 and known)
        lines[#lines + 1] = string.format("INFO price %d: auction=%s age=%s vendor=%s quality=%s equip=%s "
            .. "class=%s bind=%s bound=%s guard=%s", id, ah and money(ah) or ahWhy, age and (age .. "d") or ageWhy,
            vendor and money(vendor) or vendorWhy, tostring(c.quality), tostring(c.equipLoc), tostring(c.classID),
            tostring(c.bindType), bound,
            guard and (guard .. " (" .. why .. ")") or "sell")
    end
end

function SelfTest.Run()
    local lines = { string.format("FIREForever selftest v%s", tostring(ns.version)) }
    local failed = 0
    for _, c in ipairs(checks) do
        local ok, status, detail = pcall(c[2])
        if not ok then
            status, detail = "FAIL", "check errored: " .. tostring(status)
        end
        if status == "FAIL" then failed = failed + 1 end
        lines[#lines + 1] = string.format("%s %s: %s", status, c[1], tostring(detail))
    end
    local ok, err = pcall(priceLines, lines)
    if not ok then
        failed = failed + 1
        lines[#lines + 1] = "FAIL prices: " .. tostring(err)
    end
    lines[#lines + 1] = string.format("%d failed", failed)

    local report = table.concat(lines, "\n")
    if type(ns.db) == "table" then
        ns.db.selftest = {
            at = type(time) == "function" and time() or nil,
            loadCount = ns.db.loadCount,
            report = report,
        }
    end
    ns.Log("selftest: %d failed", failed)
    return report, failed
end

ns.AddCommand("selftest", "- run the in-game checks and save a report", function()
    local report, failed = SelfTest.Run()
    for line in string.gmatch(report, "[^\n]+") do
        print("  " .. line)
    end
    ns.Print(string.format("selftest done, %d failed. /reload, then run tools\\report.ps1", failed))
end)

-- Check 10, automated: is a browse result's minPrice per item or per stack? Run after searching the
-- AH and clicking one stackable result. Compares that browse row with the AH's own listing details.
function SelfTest.UnitCheck()
    local ah = C_AuctionHouse
    if not fn(ah, "GetBrowseResults") then return { "unitcheck: C_AuctionHouse.GetBrowseResults missing" } end
    local ok, results = pcall(ah.GetBrowseResults)
    if not ok or type(results) ~= "table" or #results == 0 then
        return { "unitcheck: no AH search results. Open the AH, search a stackable trade good, click it." }
    end
    for _, r in ipairs(results) do
        local key, id = r.itemKey, r.itemKey and r.itemKey.itemID
        local kind, info
        if id and fn(ah, "GetNumCommoditySearchResults") then
            local okN, n = pcall(ah.GetNumCommoditySearchResults, id)
            if okN and (n or 0) > 0 then
                local okI, i = pcall(ah.GetCommoditySearchResultInfo, id, 1)
                kind, info = "commodity", okI and i
            end
        end
        if not kind and key and fn(ah, "GetNumItemSearchResults") then
            local okN, n = pcall(ah.GetNumItemSearchResults, key)
            if okN and (n or 0) > 0 then
                local okI, i = pcall(ah.GetItemSearchResultInfo, key, 1)
                kind, info = "item", okI and i
            end
        end
        if kind then
            info = type(info) == "table" and info or {}
            return { string.format("unitcheck: item %d browse minPrice=%s totalQuantity=%s", id,
                tostring(r.minPrice), tostring(r.totalQuantity)),
                string.format("unitcheck: %s listing 1: unitPrice=%s buyoutAmount=%s quantity=%s", kind,
                    tostring(info.unitPrice), tostring(info.buyoutAmount), tostring(info.quantity)) }
        end
    end
    return { "unitcheck: no clicked item found. Click one result in the AH list, then run it again." }
end

ns.AddCommand("unitcheck", "- after clicking an AH result: per-item or per-stack price check", function()
    for _, line in ipairs(SelfTest.UnitCheck()) do
        ns.Print(line)
        ns.Log("%s", line)
    end
end)
