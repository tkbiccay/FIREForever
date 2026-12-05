-- FIREForever - personal auction-house addon for World of Warcraft: Forever.
-- Copyright (C) 2026 tkbiccay
-- This program is free software: you can redistribute it and/or modify it under the
-- terms of the GNU General Public License v3 or later. See LICENSE for details.
--
-- Core: namespace, SavedVariables, event dispatch, debug log, slash command.
-- No features yet. Lua 5.1, plain ASCII.

local addonName, ns = ...
ns = ns or {}
_G.FIREForever = ns -- exposed so in-game /dump checks can reach it

ns.name = addonName or "FIREForever"
ns.DB_VERSION = 4
ns.LOG_MAX = 500
ns.DEFAULTS = {
    minFlipProfit = 5000, -- copper per item for relist/merchant deals and chat alerts (replay: 50s floor = 2.4x
                          -- the profit per purchase of a 1s floor for about the same total)
    minVendorProfit = 1, -- copper per item for vendor flips (guaranteed exit: snipe anything under vendor price)
    staleDays = 2,       -- Auctionator prices older than this are marked stale
    openWithAH = true,   -- open the FIREForever window beside the auction house
    reserveGold = 0,     -- gold the buy plan never spends
    goalGold = 0,        -- recorded account gold target; 0 disables
    relistCapPct = 25,   -- most of the spendable gold one relist item may take
}

-- Valid range of each numeric setting (finite, in its own units): anything else is damaged.
ns.SETTING_RANGE = { minFlipProfit = { 1, 1e9 }, minVendorProfit = { 1, 1e9 }, staleDays = { 0, 365 },
    reserveGold = { 0, 1e7 }, goalGold = { 0, 1e7 }, relistCapPct = { 1, 100 } }
-- A stored or entered setting value is usable: the default's type, and for numbers finite and in range.
function ns.SettingValid(key, v)
    local d = ns.DEFAULTS[key]
    if type(v) ~= type(d) then return false end
    if type(v) ~= "number" then return true end
    local r = ns.SETTING_RANGE[key]
    return v == v and (not r or (v >= r[1] and v <= r[2]))
end

-- Keep list: [itemID] = true, never offered for sale. Fails closed:
-- - a valid itemID with any stored value is protected (unclear values too, until /fireforever unkeep);
-- - entries with an unreadable ID are set aside in keepRejected and reported;
-- - a list that is not a table sets keepUnreadable: every sellable item is Review until the player runs
--   /fireforever keep reset. The flag is saved, so a reload does not quietly lift it.
-- A missing list (first load, upgrade) is simply empty.
function ns.LoadKeep(db)
    local raw = db.keep
    db.keep = {}
    if raw == nil then
        if db.keepUnreadable then ns.Print("Keep list unreadable: sell advice paused. /fireforever keep reset") end
        return
    end
    if type(raw) ~= "table" then
        db.keepRejected = db.keepRejected or {}
        db.keepRejected.damaged = raw
        db.keepUnreadable = true
        ns.Print("Keep list was damaged and could not be read. Sell advice is paused (every item is Review) "
            .. "until you check your items and run /fireforever keep reset.")
        return
    end
    local rejected, unclear = 0, 0
    for k, v in pairs(raw) do
        local id = tonumber(k)
        if id and id > 0 and id == math.floor(id) and id < 2147483648 then
            db.keep[id] = true
            if v ~= true then unclear = unclear + 1 end
        else
            db.keepRejected = db.keepRejected or {}
            db.keepRejected[k] = v
            rejected = rejected + 1
        end
    end
    if unclear > 0 then
        ns.Print(string.format("%d keep-list entries had unclear values and stay protected; /fireforever unkeep "
            .. "any you want to sell.", unclear))
    end
    if rejected > 0 then
        ns.Print(string.format("%d keep-list entries could not be read and are not protected; they are kept "
            .. "in saved data (keepRejected). Re-add those items with /fireforever keep.", rejected))
    end
    if db.keepUnreadable then ns.Print("Keep list unreadable: sell advice paused. /fireforever keep reset") end
end

-- A value the client may hide in combat: true when it is secret, or when the check itself fails (unknown is
-- never treated as safe). false only when the check ran and said no, or the client has no such check.
function ns.Hidden(v)
    local secret = rawget(_G, "issecretvalue")
    if type(secret) ~= "function" then return false end
    local ok, r = pcall(secret, v)
    return not ok or r == true
end

function ns.Setting(key)
    local s = ns.db and ns.db.settings
    if s and s[key] ~= nil then return s[key] end
    return ns.DEFAULTS[key]
end

-- Data changed: let the window redraw if it is open. Cheap when it is closed.
function ns.Changed(what)
    if ns.UI and ns.UI.MarkDirty then ns.UI.MarkDirty(what) end
    -- gold, bags or the keep list changed: a printed shopping list is rechecked (reprinted only if it changed)
    if (what == "gold" or what == "sell") and ns.Crafts and ns.Crafts.shopping and not ns.inShopping then
        ns.inShopping = true
        pcall(ns.Crafts.Shopping)
        ns.inShopping = false
    end
end

local function getMetadata(field)
    if C_AddOns and C_AddOns.GetAddOnMetadata then
        return C_AddOns.GetAddOnMetadata(ns.name, field)
    end
    return nil
end

---------------------------------------------------------------------------
-- Debug log: in-memory ring buffer, not saved (entries may hold names/prices).
---------------------------------------------------------------------------
ns.log = {}

local function timestamp()
    if date then return date("%H:%M:%S") end
    return "--:--:--"
end

function ns.Log(fmt, ...)
    local ok, msg = pcall(string.format, tostring(fmt), ...)
    if not ok then msg = tostring(fmt) end
    local log = ns.log
    log[#log + 1] = timestamp() .. " " .. msg
    while #log > ns.LOG_MAX do
        table.remove(log, 1)
    end
end

function ns.Print(msg)
    print("|cffff7f00FIREForever|r: " .. tostring(msg))
end

-- Record every Lua error, then hand it on to whatever handler was there
-- (Blizzard's, BugGrabber, ...) so normal error display is unchanged.
-- BugGrabber may block seterrorhandler; then use its BugGrabber_BugGrabbed callback.
local function hookBugGrabber()
    local bg = BugGrabber
    if type(bg) ~= "table" then
        return false
    end
    -- Current BugGrabber: EventRegistry "BugGrabber.BugGrabbed" passes a table ID.
    if type(EventRegistry) == "table" and type(EventRegistry.RegisterCallback) == "function"
        and type(bg.GetErrorByID) == "function" then
        local ok, err = pcall(EventRegistry.RegisterCallback, EventRegistry, "BugGrabber.BugGrabbed",
            function(_, tableID)
                local okGet, bug = pcall(bg.GetErrorByID, bg, tableID)
                local msg = okGet and type(bug) == "table" and bug.message or tableID
                ns.Log("LUA ERROR: %s", tostring(msg))
            end, ns)
        if ok then
            return true
        end
        ns.Log("error hook: EventRegistry callback failed: %s", tostring(err))
    end
    -- Older BugGrabber: CallbackHandler "BugGrabber_BugGrabbed".
    if type(bg.RegisterCallback) ~= "function" then
        return false
    end
    local ok, err = pcall(bg.RegisterCallback, ns, "BugGrabber_BugGrabbed", function(_, bug)
        local msg = type(bug) == "table" and bug.message or bug
        ns.Log("LUA ERROR: %s", tostring(msg))
    end)
    if not ok then
        ns.Log("error hook: BugGrabber.RegisterCallback failed: %s", tostring(err))
    end
    return ok
end

local function installErrorHook()
    if geterrorhandler and seterrorhandler then
        local previous = geterrorhandler()
        ns.errorHandler = function(err, ...)
            ns.Log("LUA ERROR: %s", tostring(err))
            if previous then
                return previous(err, ...)
            end
        end
        seterrorhandler(ns.errorHandler)
        if geterrorhandler() == ns.errorHandler then
            ns.errorHookMode = "seterrorhandler"
            ns.Log("error hook installed (seterrorhandler)")
            return
        end
        ns.Log("error hook: seterrorhandler did not take (another addon owns it)")
    end
    if hookBugGrabber() then
        ns.errorHookMode = "buggrabber"
        ns.Log("error hook installed (BugGrabber callback)")
    else
        ns.Log("error hook: none available, Lua errors not captured")
    end
end

---------------------------------------------------------------------------
-- SavedVariables. Account-wide; anything per character must be keyed by
-- ruleset/account scope, never Name-Realm (Forever has surnames, not realms).
---------------------------------------------------------------------------
-- Schema migrations, oldest first. Each is additive so older addon versions still load the file.
-- v2 (0.2.0): history = { items = { [itemID] = series }, count }, gold = { [charKey] = series }.
-- v3 (0.3.0): ledger = { events = { ... }, ids = { [id] = true } } (Ledger.lua).
-- v4 (0.5.0): prices = { items = { [itemID] = { last, p } }, count } (compact, History.lua); the old
--     history rings are converted and history is left empty for rollback.
function ns.Migrate(db)
    local from = db.dbVersion
    if from < 4 then
        ns.Log("SavedVariables: migrating dbVersion %d -> 4", from)
        db.dbVersion = 4
    end
    -- Repair shapes every load: a damaged table must not break the addon.
    if type(db.history) ~= "table" or type(db.history.items) ~= "table" then
        db.history = { items = {}, count = 0 }
    end
    if type(db.prices) ~= "table" or type(db.prices.items) ~= "table" then
        db.prices = { items = {}, count = 0 }
    end
    -- Each price series { last = day, p = string }: a damaged one is set aside, never indexed; the count is
    -- recounted every load (it caps growth, so it must match the map).
    local count, bad = 0, 0
    for id, ser in pairs(db.prices.items) do
        if ns.History.Whole(id) and id > 0 and type(ser) == "table" and ns.History.Whole(ser.last)
            and type(ser.p) == "string" and ser.p:match("^[%d:,%-]*$") then
            count = count + 1
        else
            db.prices.items[id] = nil
            bad = bad + 1
        end
    end
    db.prices.count = count
    if bad > 0 then ns.Log("SavedVariables: %d damaged price series dropped", bad) end
    -- v4: ring series in db.history (0.2.0-0.4.0, or written by one after a rollback) are merged into the
    -- compact db.prices on every load, then db.history is emptied, so an older version still loads.
    if ns.History and next(db.history.items) then
        local items, n = 0, 0
        for id, s in pairs(db.history.items) do
            local ok, days = pcall(ns.History.MergeRing, db, id, s)
            if ok and days > 0 then items, n = items + 1, n + days end
        end
        ns.Log("SavedVariables: converted %d price series (%d days) to the compact format", items, n)
        db.history = { items = {}, count = 0 }
    end
    if type(db.gold) ~= "table" then db.gold = {} end
    for k, ser in pairs(db.gold) do
        if ns.History and not ns.History.GoldSeriesOK(ser) then
            db.gold[k] = nil
            ns.Log("SavedVariables: damaged gold series %s dropped", tostring(k))
        end
    end
    ns.LoadKeep(db)
    -- The ledger root must be a table; its parts are checked one by one (Ledger.Sanitize), so a damaged part
    -- never costs the rest of the history.
    if db.ledger ~= nil and type(db.ledger) ~= "table" then
        db.ledgerDamaged = db.ledger
        ns.Log("SavedVariables: ledger damaged, kept as ledgerDamaged and started a new one")
        db.ledger = { events = {}, ids = {}, damaged = { { from = "ledger", key = "root", event = db.ledgerDamaged } } }
    elseif db.ledger == nil then
        db.ledger = { events = {}, ids = {} }
    end
    if ns.Ledger then
        local moved = ns.Ledger.Sanitize(db.ledger)
        if moved > 0 then
            ns.Log("SavedVariables: %d damaged ledger entries set aside (ledger.damaged)", moved)
            ns.Print(string.format("%d damaged ledger entries were set aside; profit reports are marked incomplete.",
                moved))
        end
    end
    if type(db.ui) ~= "table" or type(db.ui.w) ~= "number" or type(db.ui.h) ~= "number" then db.ui = nil end
end

function ns.InitDB()
    if type(FIREForeverDB) ~= "table" then
        FIREForeverDB = {}
        ns.Log("SavedVariables: none found, created FIREForeverDB")
    end
    local db = FIREForeverDB
    if type(db.dbVersion) ~= "number" then db.dbVersion = ns.DB_VERSION end
    if type(db.loadCount) ~= "number" then db.loadCount = 0 end
    -- Settings: additive fields with defaults, so older saved data loads unchanged.
    if db.settings ~= nil and type(db.settings) ~= "table" then
        -- Damaged container: kept aside; the reserve inside it is unknown, so buy plans pause until it is set.
        db.settingsRejected = type(db.settingsRejected) == "table" and db.settingsRejected or {}
        db.settingsRejected.container = db.settings
        db.reserveUnreadable = true
        ns.Print("Your settings were damaged and reset. Buy plans are paused until you set the gold reserve again "
            .. "(FIREForever window, Settings).")
        db.settings = {}
    elseif db.settings == nil then
        db.settings = {} -- first load
    end
    -- 0.19.0 raised the relist minimum from 1s to 50s (replay: far more gold per purchase). A value still at the
    -- old default was never chosen by the player, so it moves with the default once; a chosen value stays.
    -- A damaged revision (not a number) is treated as current: no default is moved on a guess.
    local rev = db.settingsRev
    if rev == nil then rev = 0 end -- never set: an old save
    if type(rev) ~= "number" or rev ~= rev then
        ns.Log("SavedVariables: settingsRev unreadable (%s), treated as 1", tostring(rev))
        db.settingsRev = 1
    elseif rev < 1 then
        if db.settings.minFlipProfit == 100 then db.settings.minFlipProfit = nil end
        db.settingsRev = 1
    end
    for k, v in pairs(ns.DEFAULTS) do
        local cur = db.settings[k]
        local bad = cur ~= nil and not ns.SettingValid(k, cur) or cur == nil
        if bad and cur ~= nil and k == "reserveGold" then
            -- Never lower a reserve on a guess: no plan spends anything until the player sets it again.
            db.reserveUnreadable = true
            db.settingsRejected = type(db.settingsRejected) == "table" and db.settingsRejected or {}
            db.settingsRejected.reserveGold = cur
            ns.Print("The gold reserve setting was damaged. Buy plans are paused until you set the reserve again "
                .. "(FIREForever window, Settings).")
            db.settings[k] = v
        elseif bad then
            if cur ~= nil then ns.Log("SavedVariables: setting %s unreadable (%s), default used", k, tostring(cur)) end
            db.settings[k] = v
        end
    end
    ns.Migrate(db)
    db.loadCount = db.loadCount + 1
    ns.db = db
    ns.Log("SavedVariables: dbVersion=%d loadCount=%d", db.dbVersion, db.loadCount)
    return db
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
local frame = CreateFrame("Frame")
ns.frame = frame
ns.handlers = {}

-- Several files may listen to one event. A failing handler reports its error and the
-- others still run.
function ns.RegisterEvent(event, handler)
    local list = ns.handlers[event]
    if not list then
        -- An event this client does not know must not stop the file from loading.
        local ok, err = pcall(frame.RegisterEvent, frame, event)
        if not ok then
            ns.Log("event %s not available: %s", event, tostring(err))
            return false
        end
        list = {}
        ns.handlers[event] = list
    end
    list[#list + 1] = handler
    return true
end

frame:SetScript("OnEvent", function(_, event, ...)
    local list = ns.handlers[event]
    if not list then return end
    local n, args = select("#", ...), { ... }
    local onError = geterrorhandler and geterrorhandler() or print
    for i = 1, #list do
        local h = list[i]
        xpcall(function() h(event, unpack(args, 1, n)) end, onError)
    end
end)

ns.RegisterEvent("ADDON_LOADED", function(_, loadedName)
    if loadedName ~= ns.name then return end
    ns.InitDB()
    ns.version = getMetadata("Version") or "?"
    local iface = GetBuildInfo and select(4, GetBuildInfo())
    ns.Log("loaded v%s, interface %s", tostring(ns.version), tostring(iface))
end)

-- Gold per character per day, for measurable performance. Keyed by the character GUID.
function ns.RecordGold()
    if not (ns.db and ns.History and GetMoney) then return end
    local okKey, key = pcall(UnitGUID, "player")
    local okName, name = pcall(UnitName, "player")
    if not okKey or type(key) ~= "string" then
        ns.Log("gold: no character id, not recorded")
        return
    end
    ns.History.RecordGold(ns.db, key, okName and name or "?", math.floor(time() / 86400), GetMoney())
    ns.Changed("gold")
end

ns.RegisterEvent("PLAYER_LOGIN", function()
    ns.Log("PLAYER_LOGIN")
    ns.RecordGold()
end)
ns.RegisterEvent("PLAYER_MONEY", function() ns.RecordGold() end)

---------------------------------------------------------------------------
-- Slash command
---------------------------------------------------------------------------
-- Other files add subcommands with ns.AddCommand(name, help, fn); fn gets the remaining words.
ns.commands = {}
ns.commandOrder = {}

function ns.AddCommand(name, help, fn)
    if not ns.commands[name] then
        ns.commandOrder[#ns.commandOrder + 1] = name
    end
    ns.commands[name] = { help = help, fn = fn }
end

local function printHelp()
    ns.Print("commands:")
    for _, name in ipairs(ns.commandOrder) do
        ns.Print(string.format("  /fireforever %s %s", name, ns.commands[name].help))
    end
end

function ns.HandleSlash(input)
    local args = {}
    for word in string.gmatch(string.lower(input or ""), "%S+") do
        args[#args + 1] = word
    end
    if not args[1] and ns.UI and ns.UI.Toggle then
        ns.UI.Toggle()
        return
    end
    local cmd = args[1] and ns.commands[args[1]]
    if cmd then
        table.remove(args, 1)
        cmd.fn(args)
        return
    end
    printHelp()
end

ns.AddCommand("debug", "log  - show recent actions and Lua errors", function(args)
    if args[1] ~= "log" then
        printHelp()
        return
    end
    local log = ns.log
    ns.Print(string.format("debug log (%d entries):", #log))
    for i = 1, #log do
        print("  " .. log[i])
    end
end)

SLASH_FIREFOREVER1 = "/fireforever"
SlashCmdList["FIREFOREVER"] = ns.HandleSlash

installErrorHook()
ns.Log("Core.lua executed")

-- The debug log of the last session is kept in saved data at logout (db.lastLog), so a test session can be read
-- from the SavedVariables file afterwards without copying anything from chat. Never sent anywhere.
ns.RegisterEvent("PLAYER_LOGOUT", function()
    if type(ns.db) ~= "table" then return end
    local copy = {}
    for i, line in ipairs(ns.log) do copy[i] = line end
    ns.db.lastLog = { at = time and time() or 0, lines = copy }
end)
