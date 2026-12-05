-- FIREForever - Quests: which quest reward is worth the most gold.
-- Copyright (C) 2026 tkbiccay
-- This program is free software: you can redistribute it and/or modify it under the
-- terms of the GNU General Public License v3 or later. See LICENSE for details.
--
-- Adapter. On the quest reward panel (QUEST_COMPLETE) reads the reward choices and prints one line: the choice
-- that sells to a vendor for most (sure) and, only if better, a tradable one worth more on the AH (estimate).
-- Never selects a reward. Waits for item data when a choice is not cached yet. Lua 5.1, plain ASCII.
local _, ns = ...
local Quests = {}
ns.Quests = Quests

local pending = false -- the panel is open and a choice still lacks item data

local function choiceID(i)
    local okL, link = false, nil
    if type(GetQuestItemLink) == "function" then okL, link = pcall(GetQuestItemLink, "choice", i) end
    local id = okL and not ns.Hidden(link) and type(link) == "string" and link:match("item:(%d+)")
    if id then return tonumber(id), link end
    local ok, _, _, _, _, _, itemID = pcall(GetQuestItemInfo, "choice", i)
    if not ok or ns.Hidden(itemID) then return nil, nil end
    return tonumber(itemID), nil
end

-- Reads the choices and prints the advice. Returns "ok", "none" (fewer than two choices), "wait" (item data
-- not cached yet, retried on GET_ITEM_INFO_RECEIVED) or "unpriced".
function Quests.Advise()
    if type(GetNumQuestChoices) ~= "function" or type(GetQuestItemInfo) ~= "function" then
        ns.Log("quest: reward API missing")
        return "none"
    end
    local okN, nChoices = pcall(GetNumQuestChoices)
    local n = okN and not ns.Hidden(nChoices) and tonumber(nChoices) or 0
    if n < 2 then return "none" end
    local today = ns.Flips.Today()
    local choices, links = {}, {}
    for i = 1, n do
        local itemID, link = choiceID(i)
        local okC, _, _, count = pcall(GetQuestItemInfo, "choice", i)
        count = okC and not ns.Hidden(count) and tonumber(count) or nil
        if not count or count < 1 or count ~= math.floor(count) then -- never invent a quantity
            if not pending then ns.Log("quest: choice %d quantity unreadable (%s)", i, tostring(count)) end
            pending = true
            return "wait"
        end
        local info = itemID and ns.Prices.Class(itemID) or { cached = false }
        if not info.cached then
            local load = itemID and C_Item and C_Item.RequestLoadItemDataByID
            if load then pcall(load, itemID) end
            if not pending then ns.Log("quest: choice %d (%s) not cached yet", i, tostring(itemID)) end
            pending = true
            return "wait"
        end
        local ah = ns.Prices.Auction(itemID)
        choices[i] = { count = count, vendor = ns.Prices.Vendor(itemID), ah = ah,
            ageDays = ah and ns.Prices.AuctionAge(itemID) or nil, bindType = info.bindType,
            liquid = ah ~= nil and ns.Deals.Liquid(ns.AtrDB.Liquidity(itemID, today - 1)) or false }
        links[i] = link or select(2, ns.Prices.Item(itemID)) or ("item " .. itemID)
        local c = choices[i]
        ns.Log("quest: choice %d %s x%d vendor=%s ah=%s age=%s bind=%s liquid=%s", i, links[i], c.count,
            tostring(c.vendor), tostring(c.ah), tostring(c.ageDays), tostring(c.bindType), tostring(c.liquid))
    end
    pending = false
    local r, why = ns.Deals.QuestPick(choices)
    if not r then
        ns.Log("quest: no choice priced (%s)", why)
        ns.Print("Quest reward: no choice has a price.")
        return "unpriced"
    end
    local M = ns.Money.Format
    local msg
    if r.pick then
        msg = ("Quest reward: take #%d %s, vendor %s (sure)."):format(r.pick, links[r.pick], M(r.sure))
    else
        msg = "Quest reward: no choice sells to a vendor."
    end
    if r.best then
        msg = msg .. (" #%d %s may fetch %s on the AH after the cut (est.)."):format(r.best, links[r.best], M(r.est))
    end
    ns.Log("quest: pick=%s sure=%d best=%s est=%s", tostring(r.pick), r.sure, tostring(r.best), tostring(r.est))
    ns.Print(msg)
    return "ok"
end

ns.RegisterEvent("QUEST_COMPLETE", function() Quests.Advise() end)
ns.RegisterEvent("QUEST_FINISHED", function() pending = false end)
ns.RegisterEvent("GET_ITEM_INFO_RECEIVED", function()
    if pending then Quests.Advise() end
end)
