-- Stormglass: when to reset the meter.
--
-- Two settings, side by side like the game's own:
--   * "Reset when entering a new instance" is the game's setting
--     (CVar damageMeterResetOnNewInstance), shown here too so both live in
--     one place. The server decides what a new instance is.
--   * "Reset after each fight": never, in the open world only, or
--     everywhere. The game has no such option.
--
-- A reset clears the game's meter data (Blizzard's meter shows the same
-- data, so it resets too). Stormglass saves each fight first, so nothing
-- is lost from Stormglass's fight list, and the window keeps showing the
-- fight that just ended until the next one starts.

local _, SG = ...
local R = {}
SG:RegisterModule("Reset", R)

R.CVAR = "damageMeterResetOnNewInstance"
R.afterFightChoices = {
    { key = "never", label = "Never" },
    { key = "world", label = "In the open world" },
    { key = "always", label = "Everywhere" },
}

function R:InstanceReset()
    if not C_CVar then return false end
    return C_CVar.GetCVarBool(self.CVAR) == true
end

-- The game refuses SetCVar on settings it keeps secure; then say where
-- to change it instead of silently doing nothing.
function R:SetInstanceReset(on)
    local ok = C_CVar and C_CVar.SetCVar(self.CVAR, on and "1" or "0")
    if not ok or self:InstanceReset() ~= (on and true or false) then
        SG:Print("couldn't change this setting; use Options > Advanced Options > Auto Reset Damage Meter")
        return false
    end
    return true
end

function R:AfterFight()
    return SG.db.reset.afterFight
end

function R:SetAfterFight(key)
    SG.db.reset.afterFight = key
end

-- Should this saved fight trigger a reset?
function R:Wants(fight)
    local mode = self:AfterFight()
    if mode == "always" then return true end
    if mode == "world" then return fight.instanceType == "none" or fight.instanceType == nil end
    return false
end

function R:OnLogin()
    -- After the whole save: a reset clears the game's data, so it must
    -- wait until every finished fight has been copied.
    SG.History:OnSaved(function(fight)
        if not fight or InCombatLockdown() or not R:Wants(fight) then return end
        SG.Source:ResetSessions()
        SG.ForEachWindow(function(w) w:HoldFight(fight) end)
    end)
end
