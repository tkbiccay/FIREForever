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

-- Item facts the sell guard needs: { cached, quality, level, equipLoc, classID, bindType } (GetItemInfo returns
-- 3, 4, 9, 12, 14). cached false until the client has the item. Never errors.
function Prices.Class(itemID)
    local getInfo = C_Item and C_Item.GetItemInfo
    if not validItemID(itemID) or type(getInfo) ~= "function" then return { cached = false } end
    local ok, name, _, quality, level, _, _, _, _, equipLoc, _, _, classID, _, bindType = pcall(getInfo, itemID)
    if not ok or name == nil then return { cached = false } end
    return { cached = true, quality = tonumber(quality), level = tonumber(level), equipLoc = equipLoc,
        classID = tonumber(classID), bindType = tonumber(bindType) }
end

-- Whether one itemID covers several priced variants: equippable gear (suffix "of the Bear", item level) is
-- priced per variant; recipes, bags, pets and trade goods have one price. nil until the item is cached.
function Prices.HasVariants(itemID)
    local c = Prices.Class(itemID)
    if not c.cached then return nil end
    local loc = c.equipLoc
    return type(loc) == "string" and loc ~= "" and loc ~= "INVTYPE_NON_EQUIP_IGNORE" and loc ~= "INVTYPE_BAG"
end

-- Units of an item sold per day on this character's faction auction house (SalesData.lua, ForeverDB.net's
-- Blizzard AH data for one region and ruleset). Returns the number, or nil and a reason: an item missing from the
-- house's list (about 2,500 items each) is unknown, not zero. Parsed once per side.
local sold, soldSide = nil, nil
function Prices.SoldPerDay(itemID)
    local data = ns.salesData
    if type(data) ~= "table" then return nil, "no sales data" end
    if not validItemID(itemID) then return nil, "bad item id" end
    local faction = type(UnitFactionGroup) == "function" and UnitFactionGroup("player")
    local side = faction == "Alliance" and "A" or faction == "Horde" and "H" or nil
    if not side then return nil, "faction unknown" end
    if soldSide ~= side then
        sold, soldSide = {}, side
        for id, n in string.gmatch(type(data[side]) == "string" and data[side] or "", ";(%d+),([%d%.]+)") do
            sold[tonumber(id)] = tonumber(n)
        end
        ns.Log("sales data: %s %s %s, %d items, as of %s", tostring(data.region), tostring(data.ruleset), side,
            (function() local c = 0 for _ in pairs(sold) do c = c + 1 end return c end)(), tostring(data.at))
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
