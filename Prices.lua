-- FIREForever - Prices: read-only price sources.
-- Copyright (C) 2026 tkbiccay
-- This program is free software: you can redistribute it and/or modify it under the
-- terms of the GNU General Public License v3 or later. See LICENSE for details.
--
-- Adapter code: reads Auctionator's public API and client item info. Never writes to
-- either. Every lookup returns a value, or nil plus a reason. Lua 5.1, plain ASCII.

local _, ns = ...
ns = ns or {}

local Prices = {}
ns.Prices = Prices

Prices.CALLER_ID = "FIREForever"

local function log(fmt, ...)
    if ns.Log then ns.Log(fmt, ...) end
end

local function validItemID(itemID)
    return type(itemID) == "number" and itemID > 0 and itemID == math.floor(itemID)
end

local function auctionatorAPI()
    local a = rawget(_G, "Auctionator")
    local api = type(a) == "table" and type(a.API) == "table" and a.API.v1
    if type(api) ~= "table" then
        return nil, "Auctionator not loaded"
    end
    if type(api.GetAuctionPriceByItemID) ~= "function" then
        return nil, "Auctionator price API missing"
    end
    return api
end

-- Lowest auction price Auctionator last saw, in copper.
-- Returns copper, or nil and a reason.
function Prices.Auction(itemID)
    if not validItemID(itemID) then
        return nil, "bad item id"
    end
    local api, why = auctionatorAPI()
    if not api then
        return nil, why
    end
    local ok, price = pcall(api.GetAuctionPriceByItemID, Prices.CALLER_ID, itemID)
    if not ok then
        log("auction %d: Auctionator error: %s", itemID, tostring(price))
        return nil, "Auctionator error"
    end
    if type(price) ~= "number" or price <= 0 then
        return nil, "no auction price"
    end
    return price
end

-- Whole days since Auctionator saw that price. Newer Auctionator only, so probed.
-- Returns days, or nil and a reason.
function Prices.AuctionAge(itemID)
    if not validItemID(itemID) then
        return nil, "bad item id"
    end
    local api, why = auctionatorAPI()
    if not api then
        return nil, why
    end
    if type(api.GetAuctionAgeByItemID) ~= "function" then
        return nil, "age API missing"
    end
    local ok, days = pcall(api.GetAuctionAgeByItemID, Prices.CALLER_ID, itemID)
    if not ok or type(days) ~= "number" or days < 0 then
        return nil, "no age"
    end
    return days
end

-- What a vendor pays for one, in copper (C_Item.GetItemInfo, 11th value).
-- Returns copper, or nil and a reason. Item info may not be cached yet on first ask.
function Prices.Vendor(itemID)
    if not validItemID(itemID) then
        return nil, "bad item id"
    end
    local getInfo = C_Item and C_Item.GetItemInfo
    if type(getInfo) ~= "function" then
        return nil, "item info API missing"
    end
    local ok, name, _, _, _, _, _, _, _, _, _, sellPrice = pcall(getInfo, itemID)
    if not ok then
        log("vendor %d: GetItemInfo error: %s", itemID, tostring(name))
        return nil, "item info error"
    end
    if name == nil then
        return nil, "item not cached"
    end
    if type(sellPrice) ~= "number" or sellPrice <= 0 then
        return nil, "no vendor price"
    end
    return sellPrice
end

-- itemID for an item name, if the client has that item cached. Returns nil otherwise.
function Prices.IDFromName(name)
    local getInfo = C_Item and C_Item.GetItemInfo
    if type(name) ~= "string" or type(getInfo) ~= "function" then return nil end
    local ok, _, link = pcall(getInfo, name)
    local id = ok and type(link) == "string" and link:match("item:(%d+)")
    return id and tonumber(id) or nil
end

-- Item facts the sell guard needs: { cached, quality, equipLoc, classID, bindType, stack } (GetItemInfo returns
-- 3, 9, 12, 14, 8). cached false until the client has the item. Never errors.
function Prices.Class(itemID)
    local getInfo = C_Item and C_Item.GetItemInfo
    if not validItemID(itemID) or type(getInfo) ~= "function" then return { cached = false } end
    local ok, name, _, quality, level, _, _, _, stack, equipLoc, _, _, classID, _, bindType = pcall(getInfo, itemID)
    if not ok or name == nil then return { cached = false } end
    return { cached = true, quality = tonumber(quality), level = tonumber(level), equipLoc = equipLoc,
        classID = tonumber(classID), bindType = tonumber(bindType), stack = tonumber(stack) }
end

-- Whether one itemID covers several priced variants: equippable gear (suffix "of the Bear", item level) is
-- priced per variant; recipes, bags, pets and trade goods have one price. nil until the item is cached.
function Prices.HasVariants(itemID)
    local c = Prices.Class(itemID)
    if not c.cached then return nil end
    local loc = c.equipLoc
    return type(loc) == "string" and loc ~= "" and loc ~= "INVTYPE_NON_EQUIP_IGNORE" and loc ~= "INVTYPE_BAG"
end

-- Sales estimates belong to a particular region, ruleset and house. Neutral fees are unverified.
-- Until automatic AH-type detection is verified, require explicit faction-AH confirmation per session.
Prices.SALES_MAX_AGE_DAYS = 3
local sold, soldKey, confirmed = nil, nil, nil
local function marketScope()
    local data = ns.salesData
    if type(data) ~= "table" then return nil, "no sales data" end
    local day = time and math.floor(time() / 86400)
    if type(data.day) ~= "number" or data.day ~= math.floor(data.day) or not day
        or day < data.day or day - data.day > Prices.SALES_MAX_AGE_DAYS then return nil, "sales data stale" end
    local faction = type(UnitFactionGroup) == "function" and UnitFactionGroup("player")
    local side = faction == "Alliance" and "A" or faction == "Horde" and "H" or nil
    if not side then return nil, "faction unknown" end
    local atr = rawget(_G, "Auctionator")
    local state = type(atr) == "table" and atr.State
    local realm = type(state) == "table" and state.CurrentRealm
    if data.ruleset ~= "normal" or realm ~= "PvE " .. faction then return nil, "ruleset or market unknown" end
    if type(data.region) ~= "string" or data.region == "" then return nil, "region unknown" end
    local regionFn = rawget(_G, "GetCurrentRegion")
    if type(regionFn) == "function" then
        local ok, n = pcall(regionFn)
        local region = ok and ({ [1] = "us", [2] = "kr", [3] = "eu", [4] = "tw", [5] = "cn" })[n]
        if region ~= data.region then return nil, "region mismatch" end
    end
    return table.concat({data.region, data.ruleset, realm, side, data.day, tostring(data.at)}, ":"), side
end

local function clearMarket()
    confirmed = nil
    if ns.AtrDB then ns.AtrDB.ClearCaches() end
    if ns.Crafts then ns.Crafts.dirty = true end
    ns.Changed("learn")
end

function Prices.ConfirmMarket(region, ruleset, house)
    clearMarket()
    local key, why = marketScope()
    local data = ns.salesData
    if house ~= "faction" or not ns.Handoff or not ns.Handoff.ahOpen then return false, "faction AH not confirmed" end
    if not key then return false, why end
    if region ~= data.region or ruleset ~= data.ruleset then return false, "sales data scope mismatch" end
    confirmed = key
    ns.Changed("buy")
    ns.Changed("learn")
    return true
end
ns.RegisterEvent("AUCTION_HOUSE_SHOW", clearMarket)
ns.RegisterEvent("AUCTION_HOUSE_CLOSED", clearMarket)
ns.AddCommand("market", "<region> <ruleset> faction - confirm this faction AH session", function(args)
    local ok, why = Prices.ConfirmMarket(args[1], args[2], args[3])
    ns.Print(ok and "Faction market confirmed; scan to refresh deals."
        or ("Market estimates paused: " .. tostring(why)))
end)

function Prices.SoldPerDay(itemID)
    if not validItemID(itemID) then return nil, "bad item id" end
    local key, side = marketScope()
    if not key then return nil, side end
    if key ~= confirmed or not ns.Handoff or not ns.Handoff.ahOpen then
        return nil, "faction AH not confirmed"
    end
    local data = ns.salesData
    if soldKey ~= key then
        sold, soldKey = {}, key
        local count = 0
        for id, n in string.gmatch(type(data[side]) == "string" and data[side] or "", ";(%d+),([%d%.]+)") do
            local num = tonumber(n)
            if num and num >= 0 and num < math.huge then
                sold[tonumber(id)] = num
                count = count + 1
            end
        end
        log("sales data: %s %s %s, %d items, as of %s", data.region, data.ruleset, side, count, tostring(data.at))
    end
    local n = sold[itemID]
    if n == nil then return nil, "not in sales data" end
    return n
end

-- Display info for an item: name, link, icon texture. Any may be nil until cached.
function Prices.Item(itemID)
    local getInfo = C_Item and C_Item.GetItemInfo
    if not validItemID(itemID) or type(getInfo) ~= "function" then
        return nil
    end
    local ok, name, link, _, _, _, _, _, _, _, texture = pcall(getInfo, itemID)
    if not ok then
        return nil
    end
    return name, link, texture
end
