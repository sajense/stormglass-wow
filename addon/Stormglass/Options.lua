-- Stormglass: settings page (Options -> AddOns -> Stormglass).
-- Uses Blizzard's own settings controls, so it also works with gamepad
-- navigation.

local _, SG = ...
local O = {}
SG:RegisterModule("Options", O)

local VAR_PREFIX = "STORMGLASS_"
local function var(name) return VAR_PREFIX .. name end
local KEYS = {}

function O.Refresh()
    if not Settings or not Settings.NotifyUpdate then return end
    for _, k in ipairs(KEYS) do Settings.NotifyUpdate(var(k)) end
end

function O:Build()
    if self.category or not Settings or not Settings.RegisterVerticalLayoutCategory then return end
    local category = Settings.RegisterVerticalLayoutCategory("Stormglass")
    self.category = category

    local function checkbox(key, label, default, get, set, tooltip)
        KEYS[#KEYS + 1] = key
        local setting = Settings.RegisterProxySetting(category, var(key),
            Settings.VarType.Boolean, label, default, get, set)
        Settings.CreateCheckbox(category, setting, tooltip)
    end

    local function slider(key, label, default, min, max, step, get, set, fmt, tooltip)
        KEYS[#KEYS + 1] = key
        local setting = Settings.RegisterProxySetting(category, var(key),
            Settings.VarType.Number, label, default, get, set)
        local options = Settings.CreateSliderOptions(min, max, step)
        options:SetLabelFormatter(MinimalSliderWithSteppersMixin.Label.Right, fmt)
        Settings.CreateSlider(category, setting, options, tooltip)
    end

    local w, t = SG.db.window, SG.db.threat

    -- Meter
    checkbox("WINDOW_SHOWN", "Show meter", true,
        function() return w.shown end,
        function(v) SG.Window:SetShown(v) end,
        "The damage, healing and more window. Pick what it shows from the arrow "
        .. "by its title, and the fight from the button next to the cog. The "
        .. "mouse wheel over the window also changes what it shows.")
    checkbox("WINDOW_LOCKED", "Lock windows", false,
        function() return w.locked end,
        function(v) SG:SetLocked(v) end,
        "Stops the meter and threat windows from being moved or resized.")
    checkbox("WINDOW_AUTOHIDE", "Auto-hide when solo", false,
        function() return w.autoHide end,
        function(v) w.autoHide = v; SG.ForEachWindow(function(win) win:UpdateShown() end) end,
        "Hide the meter out of combat when you're not in a group.")
    slider("WINDOW_SCALE", "Window size", 100, 60, 160, 10,
        function() return math.floor(w.scale * 100 + 0.5) end,
        function(v)
            w.scale, t.scale = v / 100, v / 100
            SG.ForEachWindow(function(win) win:ApplySettings() end)
            SG.Threat:ApplySettings()
        end,
        function(v) return string.format("%d%%", v) end,
        "Scales the meter and threat windows. Drag a window's bottom-right corner to change its shape.")
    slider("WINDOW_ALPHA", "Background opacity", 60, 0, 100, 10,
        function() return math.floor(w.backgroundAlpha * 100 + 0.5) end,
        function(v)
            w.backgroundAlpha = v / 100
            SG.ForEachWindow(function(win) win:ApplySettings() end)
            SG.Threat:ApplySettings()
        end,
        function(v) return string.format("%d%%", v) end)

    checkbox("WINDOW_THREATBAR", "Threat bar in meter", true,
        function() return w.threatBar end,
        function(v) w.threatBar = v; SG.ForEachWindow(function(win) win:Refresh() end) end,
        "Your threat on your target along the bottom of the meter, coloured by "
        .. "danger. Click it for the whole group's threat.")
    checkbox("WINDOW_AGGRO", "Aggro glow on player bars", false,
        function() return w.aggroGlow end,
        function(v) w.aggroGlow = v; SG.ForEachWindow(function(win) win:Refresh() end) end,
        "Players who have an enemy's attention glow yellow, orange or red, like on "
        .. "raid frames, so a healer sees who's being hit. Tanks don't glow. In "
        .. "content where the game hides player names in combat, bars don't glow.")

    -- Resetting
    checkbox("RESET_INSTANCE", "Reset on new instance", false,
        function() return SG.Reset:InstanceReset() end,
        function(v) SG.Reset:SetInstanceReset(v) end,
        "The game's own Auto Reset Damage Meter setting (also under Options > "
        .. "Advanced Options), here so both reset settings sit together.")
    KEYS[#KEYS + 1] = "RESET_AFTER_FIGHT"
    local afterFight = Settings.RegisterProxySetting(category, var("RESET_AFTER_FIGHT"),
        Settings.VarType.String, "Reset after each fight", "never",
        function() return SG.Reset:AfterFight() end,
        function(v) SG.Reset:SetAfterFight(v) end)
    Settings.CreateDropdown(category, afterFight, function()
        local container = Settings.CreateControlTextContainer()
        for _, c in ipairs(SG.Reset.afterFightChoices) do container:Add(c.key, c.label) end
        return container:GetData()
    end, "Start every fight from zero. Each fight is still saved in Stormglass's "
        .. "fight list, and the window keeps showing it until the next one starts. "
        .. "This also resets the game's own meter, which shows the same data.")

    -- Threat
    checkbox("THREAT_ENABLED", "Show threat window", true,
        function() return t.enabled end,
        function(v) t.enabled = v; SG.Threat:Refresh() end,
        "A separate window with your and your group's threat on your target. It "
        .. "appears while you target an enemy you're fighting. Threat is also a "
        .. "mode in the meter (arrow by its title > Threat). Against some bosses the "
        .. "game hides exact numbers in combat; the bars still fill.")
    slider("THREAT_WARN", "Warn at threat", 90, 50, 100, 5,
        function() return t.warnAt end,
        function(v) t.warnAt = v end,
        function(v) return string.format("%d%%", v) end,
        "Flash and play a sound when you pass this share of the tank's threat. "
        .. "Off while you are tanking.")
    checkbox("THREAT_SOUND", "Threat warning sound", true,
        function() return t.sound end,
        function(v) t.sound = v end)

    -- Insights and history
    checkbox("INSIGHTS_BOSS", "Scorecard after boss fights", true,
        function() return SG.db.insights.showAfterBoss end,
        function(v) SG.db.insights.showAfterBoss = v end,
        "Deaths, avoidable damage, interrupts and dispels, and your DPS versus the last pull.")
    slider("HISTORY_KEEP", "Fights to keep", 30, 5, 100, 5,
        function() return SG.db.history.keep end,
        function(v) SG.db.history.keep = v end,
        nil, "Saved fights survive relogging. Older ones are dropped first.")

    Settings.RegisterAddOnCategory(category)
end

function O:Open()
    -- Opening the settings panel from add-on code is restricted in combat.
    if not self.category or InCombatLockdown() then return false end
    Settings.OpenToCategory(self.category:GetID())
    return true
end

function O:OnLogin()
    self:Build()
end
