-- Stormglass: report blocked actions.
--
-- When WoW blocks an add-on, the popup doesn't say what was blocked. The
-- ADDON_ACTION_BLOCKED / ADDON_ACTION_FORBIDDEN events do: print it in chat
-- and keep the last few in the saved data, so problems can be pinned down.

local _, SG = ...

local function onBlocked(event, addon, func)
    if addon ~= "Stormglass" then return end
    local list = SG.db and SG.db.blocked
    if list then
        table.insert(list, 1, {
            event = event,
            func = tostring(func),
            combat = InCombatLockdown() and true or false,
            editMode = SG.editMode and true or false,
            version = SG.version,
        })
        while #list > 5 do table.remove(list) end
    end
    SG:Print("|cffff6060was blocked calling %s%s.|r Please report this.", tostring(func),
        InCombatLockdown() and " (in combat)" or "")
end

SG:On("ADDON_ACTION_BLOCKED", onBlocked)
SG:On("ADDON_ACTION_FORBIDDEN", onBlocked)
