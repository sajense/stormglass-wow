-- Stormglass: core setup, saved settings and the event hub.

local ADDON_NAME, SG = ...
_G.Stormglass = SG

SG.version = (C_AddOns and C_AddOns.GetAddOnMetadata(ADDON_NAME, "Version")) or "dev"

local DEFAULTS = {
    blocked = {},              -- last few blocked actions (see Blocked.lua)
    window = {
        shown = true,
        locked = false,
        collapsed = false,
        mode = "DamageDone",   -- a key of Enum.DamageMeterType
        width = 300,
        height = 200,          -- about six bars, like Blizzard's default
        scale = 1,
        backgroundAlpha = 0.6,
        autoHide = false,      -- hide out of combat when not in a group
        threatBar = true,      -- your threat on your target, along the bottom
        aggroGlow = false,     -- glow on players with aggro, like raid frames
        point = { "RIGHT", "UIParent", "RIGHT", -40, -120 },
    },
    extraWindows = {},     -- windows 2 and 3: { shown, mode, width, height, point, collapsed }
    threat = {
        enabled = false,       -- the separate threat window (the meter has a threat bar)
        locked = false,
        collapsed = false,
        warnAt = 90,           -- percent of the tank's threat
        sound = true,
        width = 260,
        height = 177,          -- header + five bars
        scale = 1,
        point = { "RIGHT", "UIParent", "RIGHT", -40, 120 },
    },
    history = {
        keep = 30,             -- fights kept per character
    },
    reset = {
        afterFight = "never",  -- "never", "world" (open world only) or "always"
    },
    insights = {
        showAfterBoss = true,  -- pop the scorecard after a boss or a key ends
    },
}

-- Saved per character: each character's own fights, so alts don't mix
-- (and "vs last pull" compares you with yourself).
local CHAR_DEFAULTS = {
    fights = {},               -- newest last, see History.lua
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

-- Lock or unlock both windows.
function SG:SetLocked(v)
    self.db.window.locked = v and true or false
    self.db.threat.locked = v and true or false
    if self.Options then self.Options.Refresh() end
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
    -- 0.1.0 sized the meter by bar count; size is now width x height.
    if StormglassDB.window then
        StormglassDB.window.bars, StormglassDB.window.barHeight = nil, nil
    end
    -- 0.1.4: threat moved into the meter; the separate window is optional.
    if StormglassDB.threat and not StormglassDB.threat.inMeter then
        StormglassDB.threat.enabled = false
        StormglassDB.threat.inMeter = true
    end
    copyDefaults(DEFAULTS, StormglassDB)
    SG.db = StormglassDB
    StormglassCharDB = StormglassCharDB or {}
    -- 0.1.7: fights moved from the account to each character; the first
    -- character to log in takes the old shared list.
    local old = StormglassDB.history.fights
    if old then
        if not StormglassCharDB.fights then StormglassCharDB.fights = old end
        StormglassDB.history.fights = nil
    end
    copyDefaults(CHAR_DEFAULTS, StormglassCharDB)
    SG.charDB = StormglassCharDB
    eachModule("OnLoad")
end)

SG:On("PLAYER_LOGIN", function()
    eachModule("OnLogin")
end)
