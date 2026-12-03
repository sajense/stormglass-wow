-- Stormglass: core setup, saved settings and the event hub.

local ADDON_NAME, SG = ...
_G.Stormglass = SG

SG.version = (C_AddOns and C_AddOns.GetAddOnMetadata(ADDON_NAME, "Version")) or "dev"

local DEFAULTS = {
    window = {
        shown = true,
        locked = false,
        mode = "DamageDone",   -- a key of Enum.DamageMeterType
        bars = 8,
        width = 240,
        barHeight = 18,
        scale = 1,
        autoHide = false,      -- hide out of combat when not in a group
        point = { "RIGHT", "UIParent", "RIGHT", -40, -120 },
    },
    threat = {
        enabled = true,
        warnAt = 90,           -- percent of the tank's threat
        sound = true,
        point = { "RIGHT", "UIParent", "RIGHT", -40, 60 },
    },
    history = {
        keep = 30,             -- fights kept across relogs
        fights = {},           -- newest last, see History.lua
    },
    insights = {
        showAfterBoss = true,  -- pop the scorecard after a boss or a key ends
    },
}

local function copyDefaults(src, dst)
    for k, v in pairs(src) do
        if type(v) == "table" then
            if type(dst[k]) ~= "table" then dst[k] = {} end
            copyDefaults(v, dst[k])
        elseif dst[k] == nil then
            dst[k] = v
        end
    end
end
SG.copyDefaults = copyDefaults

function SG:Print(msg, ...)
    print("|cff7fb2e5Stormglass|r: " .. string.format(msg, ...))
end

-- Simple module registry: each module may define OnLoad / OnLogin.
SG.modules = {}
SG.moduleOrder = {}
function SG:RegisterModule(name, module)
    self.modules[name] = module
    self.moduleOrder[#self.moduleOrder + 1] = name
    self[name] = module
    return module
end

local frame = CreateFrame("Frame")
SG.eventFrame = frame
SG.handlers = {}

function SG:On(event, fn)
    if not self.handlers[event] then
        self.handlers[event] = {}
        frame:RegisterEvent(event)
    end
    table.insert(self.handlers[event], fn)
end

frame:SetScript("OnEvent", function(_, event, ...)
    local list = SG.handlers[event]
    if list then
        for i = 1, #list do list[i](event, ...) end
    end
end)

local function eachModule(hook)
    for _, name in ipairs(SG.moduleOrder) do
        local m = SG.modules[name]
        if m[hook] then m[hook](m) end
    end
end

SG:On("ADDON_LOADED", function(_, name)
    if name ~= ADDON_NAME then return end
    StormglassDB = StormglassDB or {}
    copyDefaults(DEFAULTS, StormglassDB)
    SG.db = StormglassDB
    eachModule("OnLoad")
end)

SG:On("PLAYER_LOGIN", function()
    eachModule("OnLogin")
end)
