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

-- Generic widget: records text, shown state and scripts; any other method is a no-op.
-- Enough to run UI code offline and catch Lua errors, not to check layout.
local noop = function() end
local W = {}
function W:SetText(t) self._text = t end
function W:GetText() return self._text end
function W:Show() self._shown = true end
function W:Hide() self._shown = false end
function W:IsShown() return self._shown ~= false end
function W:SetScript(name, fn) self.scripts[name] = fn end
function W:GetScript(name) return self.scripts[name] end
function W:RegisterEvent(e) self.events[e] = true end
function W:UnregisterEvent(e) self.events[e] = nil end
function W:CreateFontString() return STUB.Widget() end
function W:CreateTexture() return STUB.Widget() end
-- Unknown methods (Capitalised, as in the WoW API) are no-ops; unknown data fields stay nil.
local WMeta = { __index = function(_, k)
    if W[k] then return W[k] end
    if type(k) == "string" and k:match("^%u") then return noop end
    return nil
end }

function STUB.Widget()
    local w = setmetatable({ events = {}, scripts = {} }, WMeta)
    STUB.frames[#STUB.frames + 1] = w
    return w
end

function CreateFrame(kind, name, parent, template)
    local f = STUB.Widget()
    f.kind, f.template = kind, template
    if name then _G[name] = f end
    return f
end

UIParent = STUB.Widget()
GameTooltip = STUB.Widget()
UISpecialFrames = {}
STUB.money = 123456
function GetMoney() return STUB.money end
function time() return 1000000 end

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
