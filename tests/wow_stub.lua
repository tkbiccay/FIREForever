-- FIREForever test stub: a minimal stand-in for the WoW client.
-- Copyright (C) 2026 tkbiccay. GPL-3.0-or-later, see LICENSE.
--
-- Only what Core.lua touches. Values here are placeholders, not client facts.

STUB = { printed = {}, frames = {}, errorhandler = nil, iface = 16000 }

function print(...)
    local parts = {}
    for i = 1, select("#", ...) do
        parts[#parts + 1] = tostring((select(i, ...)))
    end
    STUB.printed[#STUB.printed + 1] = table.concat(parts, " ")
end

function date(fmt) return "12:00:00" end

function GetBuildInfo()
    return "0.0.0", "00000", "Jan 1 2026", STUB.iface
end

C_AddOns = {
    GetAddOnMetadata = function(name, field)
        if field == "Version" then return "0.0.1-test" end
        return nil
    end,
}

function geterrorhandler() return STUB.errorhandler end
function seterrorhandler(fn) STUB.errorhandler = fn end

SlashCmdList = {}

function CreateFrame(kind)
    local f = { events = {}, scripts = {} }
    function f:RegisterEvent(e) self.events[e] = true end
    function f:UnregisterEvent(e) self.events[e] = nil end
    function f:SetScript(name, fn) self.scripts[name] = fn end
    STUB.frames[#STUB.frames + 1] = f
    return f
end

function STUB.FireEvent(event, ...)
    for _, f in ipairs(STUB.frames) do
        if f.events[event] and f.scripts.OnEvent then
            f.scripts.OnEvent(f, event, ...)
        end
    end
end

-- Run a slash command the way the client would.
function STUB.Slash(cmd, rest)
    for key, fn in pairs(SlashCmdList) do
        local i = 1
        while _G["SLASH_" .. key .. i] do
            if _G["SLASH_" .. key .. i] == cmd then
                fn(rest or "")
                return true
            end
            i = i + 1
        end
    end
    return false
end
