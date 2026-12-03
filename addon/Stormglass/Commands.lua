-- Stormglass: slash commands (/stormglass or /storm). Everything here is
-- also on the settings page or the window itself.

local _, SG = ...

local function showHelp()
    SG:Print("commands:")
    print("  /storm - show or hide the meter")
    print("  /storm options - open settings (also under Options > AddOns)")
    print("  /storm report - scorecard for the last fight")
    print("  /storm threat - what the game reports about threat right now")
    print("  /storm fights - list saved fights; /storm fight <n> shows one")
    print("  /storm lock | unlock - lock or move the windows")
    print("  /storm clear - forget saved fights")
end

local commands = {}
commands.help = showHelp

commands.toggle = function()
    SG.Window:Toggle()
    SG.Options.Refresh()
end
commands.show = function() SG.Window:SetShown(true) SG.Options.Refresh() end
commands.hide = function() SG.Window:SetShown(false) SG.Options.Refresh() end

commands.options = function()
    if not SG.Options:Open() then
        SG:Print("open Options > AddOns > Stormglass (not available in combat)")
    end
end
commands.config = commands.options

commands.report = function() SG.Insights:Report() end

commands.threat = function()
    for _, line in ipairs(SG.Threat:Explain()) do SG:Print("%s", line) end
end

commands.fights = function()
    local list = SG.History:Fights()
    if #list == 0 then SG:Print("no saved fights yet") return end
    for i, f in ipairs(list) do
        print(string.format("  %d. %s (%ds)%s", i, f.label or "Fight", math.floor((f.duration or 0) + 0.5),
            f.success == true and " kill" or f.success == false and " wipe" or ""))
    end
end

commands.fight = function(arg)
    local n = tonumber(arg)
    if not n or not SG.History:Get(n) then SG:Print("no fight %s, see /storm fights", arg or "") return end
    SG.Window:ShowFight(n)
end

commands.lock = function() SG:SetLocked(true) SG:Print("windows locked") end
commands.unlock = function()
    SG:SetLocked(false)
    SG:Print("windows unlocked: drag a window to move it, its bottom-right corner to resize")
end

commands.clear = function()
    SG.History:Clear()
    SG:Print("saved fights cleared")
end

-- The minimap add-on compartment (## AddonCompartmentFunc in the TOC):
-- click shows or hides the meter, right-click opens settings.
function Stormglass_OnCompartmentClick(_, button)
    if button == "RightButton" then commands.options() else commands.toggle() end
end

function Stormglass_OnCompartmentEnter(_, frame)
    GameTooltip:SetOwner(frame, "ANCHOR_LEFT")
    GameTooltip:SetText("Stormglass")
    GameTooltip:AddLine("Click: show or hide the meter", 1, 1, 1)
    GameTooltip:AddLine("Right-click: settings", 1, 1, 1)
    GameTooltip:Show()
end

function Stormglass_OnCompartmentLeave()
    GameTooltip:Hide()
end

SLASH_STORMGLASS1 = "/stormglass"
SLASH_STORMGLASS2 = "/storm"
SlashCmdList.STORMGLASS = function(msg)
    local cmd, arg = (msg or ""):match("^%s*(%S*)%s*(.-)%s*$")
    cmd = (cmd or ""):lower()
    if cmd == "" then cmd = "toggle" end
    local fn = commands[cmd]
    if fn then fn(arg) else showHelp() end
end
