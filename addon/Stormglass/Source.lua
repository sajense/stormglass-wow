-- Stormglass: reads Blizzard's server-side meter (C_DamageMeter).
--
-- The combat log is closed to add-ons, so this is the only source of meter
-- numbers. In combat the amounts are secret: Live() returns them untouched
-- for the window to draw. Out of combat they are plain, and Snapshot()
-- copies a finished fight into ordinary tables for history and insights.

local _, SG = ...
local S = SG.Secret
local M = {}
SG:RegisterModule("Source", M)

-- Modes shown in the window, grouped like Blizzard's meter menu. Labels
-- use the game's own (localized) strings when present.
M.categories = {
    { label = "DAMAGE_METER_CATEGORY_DAMAGE", fallback = "Damage",
      modes = { "DamageDone", "Dps", "DamageTaken", "AvoidableDamageTaken", "EnemyDamageTaken" } },
    { label = "DAMAGE_METER_CATEGORY_HEALING", fallback = "Healing", modes = { "HealingDone", "Hps", "Absorbs" } },
    { label = "DAMAGE_METER_CATEGORY_ACTIONS", fallback = "Actions", modes = { "Interrupts", "Dispels", "Deaths" } },
    { label = "STORMGLASS_CATEGORY_THREAT", fallback = "Threat", modes = { "Threat" } },
}
local FALLBACK = {
    DamageDone = "Damage Done", Dps = "DPS", HealingDone = "Healing Done", Hps = "HPS", Absorbs = "Absorbs",
    Interrupts = "Interrupts", Dispels = "Dispels", DamageTaken = "Damage Taken",
    AvoidableDamageTaken = "Avoidable Damage Taken", Deaths = "Deaths", EnemyDamageTaken = "Enemy Damage Taken",
    Threat = "Threat",
}
local GLOBAL = {
    DamageDone = "DAMAGE_DONE", Dps = "DPS", HealingDone = "HEALING_DONE", Hps = "HPS", Absorbs = "ABSORBS",
    Interrupts = "INTERRUPTS", Dispels = "DISPELS", DamageTaken = "DAMAGE_TAKEN",
    AvoidableDamageTaken = "AVOIDABLE_DAMAGE_TAKEN", Deaths = "DEATHS", EnemyDamageTaken = "ENEMY_DAMAGE_TAKEN",
}
M.modes = {}
for _, cat in ipairs(M.categories) do
    for _, key in ipairs(cat.modes) do M.modes[#M.modes + 1] = key end
end

function M.ModeLabel(key)
    return _G["DAMAGE_METER_TYPE_" .. (GLOBAL[key] or "")] or FALLBACK[key] or key
end
function M.CategoryLabel(cat)
    return _G[cat.label] or cat.fallback
end
function M.String(name, fallback)
    return _G[name] or fallback
end

-- Per-second is the main number for these; never shown for counts.
M.perSecondFirst = { Dps = true, Hps = true }
M.noPerSecond = { Interrupts = true, Dispels = true, Deaths = true }
-- The per-second modes read the same saved data as their totals.
M.baseMode = { Dps = "DamageDone", Hps = "HealingDone" }

-- Modes saved with each fight (per-second modes are derived from duration).
M.snapshotModes = {
    "DamageDone", "HealingDone", "Absorbs", "DamageTaken",
    "AvoidableDamageTaken", "Interrupts", "Dispels", "Deaths", "EnemyDamageTaken",
}
-- Modes whose per-spell breakdown is saved too. Kept small: 30 saved
-- 40-player raid fights would otherwise make the saved data file huge.
M.spellModes = { DamageDone = true, HealingDone = true, AvoidableDamageTaken = true }
M.maxSpells = 10

local function meterType(key)
    return Enum.DamageMeterType and Enum.DamageMeterType[key]
end

local function sessionType(key)
    return Enum.DamageMeterSessionType and Enum.DamageMeterSessionType[key]
end

function M:IsAvailable()
    if not C_DamageMeter then return false, "no C_DamageMeter" end
    local ok, reason = S.Try(C_DamageMeter.IsDamageMeterAvailable)
    return ok == true, reason
end

-- The live session for the window: "Current" or "Overall". Values may be
-- secret; draw them, don't compare them.
function M:Live(modeKey, which)
    if not C_DamageMeter then return nil end
    local t, st = meterType(modeKey), sessionType(which or "Current")
    if not t or not st then return nil end
    return S.Try(C_DamageMeter.GetCombatSessionFromType, st, t)
end

function M:ResetSessions()
    if C_DamageMeter and C_DamageMeter.ResetAllCombatSessions then C_DamageMeter.ResetAllCombatSessions() end
end

-- IDs of the sessions the game still holds, oldest first.
function M:SessionIDs()
    local list = C_DamageMeter and S.Try(C_DamageMeter.GetAvailableCombatSessions)
    local ids = {}
    for _, s in ipairs(list or {}) do
        local id = S.Number(s.sessionID)
        if id then ids[#ids + 1] = id end
    end
    table.sort(ids)
    return ids
end

-- Newest session ID, or nil.
function M:LatestSessionID()
    local ids = self:SessionIDs()
    return ids[#ids]
end

local function copySpells(sessionID, t, guid, creatureID)
    local src = S.Try(C_DamageMeter.GetCombatSessionSourceFromID, sessionID, t, guid, creatureID)
    if not src or not src.combatSpells then return nil end
    local out = {}
    for _, sp in ipairs(src.combatSpells) do
        local amount = S.Number(sp.totalAmount)
        if amount then
            out[#out + 1] = {
                spellID = S.Number(sp.spellID),
                amount = amount,
                perSecond = S.Number(sp.amountPerSecond),
                overkill = S.Number(sp.overkillAmount),
                avoidable = S.Bool(sp.isAvoidable),
                deadly = S.Bool(sp.isDeadly),
                creature = not S.IsSecret(sp.creatureName) and sp.creatureName or nil,
            }
        end
    end
    table.sort(out, function(a, b) return a.amount > b.amount end)
    for i = #out, M.maxSpells + 1, -1 do out[i] = nil end
    return out
end

-- Copy one mode of a finished session into plain tables.
local function copyMode(sessionID, key)
    local t = meterType(key)
    if not t then return nil end
    local session = S.Try(C_DamageMeter.GetCombatSessionFromID, sessionID, t)
    if not session or not session.combatSources then return nil end
    local mode = {
        total = S.Number(session.totalAmount) or 0,
        duration = S.Number(session.durationSeconds),
        sources = {},
    }
    for _, src in ipairs(session.combatSources) do
        local amount = S.Number(src.totalAmount)
        local name = src.name
        if amount and not S.IsSecret(name) then
            local guid = not S.IsSecret(src.sourceGUID) and src.sourceGUID or nil
            local creatureID = S.Number(src.sourceCreatureID)
            local row = {
                name = name,
                guid = guid,
                class = src.classFilename,
                amount = amount,
                perSecond = S.Number(src.amountPerSecond),
                isPlayer = src.isLocalPlayer == true,
                deathRecapID = S.Number(src.deathRecapID),
                specIconID = S.Number(src.specIconID),
                deathTime = S.Number(src.deathTimeSeconds),
            }
            if M.spellModes[key] and (guid or creatureID) then
                row.spells = copySpells(sessionID, t, guid, creatureID)
            end
            mode.sources[#mode.sources + 1] = row
        end
    end
    table.sort(mode.sources, function(a, b) return a.amount > b.amount end)
    return mode
end

-- A finished fight as plain data, or nil. Only call out of combat.
function M:Snapshot(sessionID)
    if not C_DamageMeter or InCombatLockdown() then return nil end
    sessionID = sessionID or self:LatestSessionID()
    if not sessionID then return nil end
    local fight = { sessionID = sessionID, modes = {} }
    local any = false
    for _, key in ipairs(M.snapshotModes) do
        local mode = copyMode(sessionID, key)
        if mode then
            fight.modes[key] = mode
            fight.duration = fight.duration or mode.duration
            any = any or #mode.sources > 0
        end
    end
    return any and fight or nil
end
