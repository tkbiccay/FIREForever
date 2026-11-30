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
ns.DB_VERSION = 1
ns.LOG_MAX = 200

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
local function installErrorHook()
    if not (geterrorhandler and seterrorhandler) then
        ns.Log("error hook: geterrorhandler/seterrorhandler missing, Lua errors not captured")
        return
    end
    local previous = geterrorhandler()
    ns.errorHandler = function(err, ...)
        ns.Log("LUA ERROR: %s", tostring(err))
        if previous then
            return previous(err, ...)
        end
    end
    seterrorhandler(ns.errorHandler)
    ns.Log("error hook installed")
end

---------------------------------------------------------------------------
-- SavedVariables. Account-wide; anything per character must be keyed by
-- ruleset/account scope, never Name-Realm (Forever has surnames, not realms).
---------------------------------------------------------------------------
function ns.InitDB()
    if type(FIREForeverDB) ~= "table" then
        FIREForeverDB = {}
        ns.Log("SavedVariables: none found, created FIREForeverDB")
    end
    local db = FIREForeverDB
    if type(db.dbVersion) ~= "number" then db.dbVersion = ns.DB_VERSION end
    if type(db.loadCount) ~= "number" then db.loadCount = 0 end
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

function ns.RegisterEvent(event, handler)
    ns.handlers[event] = handler
    frame:RegisterEvent(event)
end

frame:SetScript("OnEvent", function(_, event, ...)
    local handler = ns.handlers[event]
    if handler then
        handler(event, ...)
    end
end)

ns.RegisterEvent("ADDON_LOADED", function(_, loadedName)
    if loadedName ~= ns.name then return end
    ns.InitDB()
    ns.version = getMetadata("Version") or "?"
    local iface = GetBuildInfo and select(4, GetBuildInfo())
    ns.Log("loaded v%s, interface %s", tostring(ns.version), tostring(iface))
    frame:UnregisterEvent("ADDON_LOADED")
    ns.handlers.ADDON_LOADED = nil
end)

ns.RegisterEvent("PLAYER_LOGIN", function()
    ns.Log("PLAYER_LOGIN")
end)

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
