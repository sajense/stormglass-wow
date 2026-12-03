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

-- Modes shown in the window, in menu order. Keys are Enum.DamageMeterType.
M.modes = {
    { key = "DamageDone",           label = "Damage" },
    { key = "Dps",                  label = "DPS" },
    { key = "HealingDone",          label = "Healing" },
    { key = "Hps",                  label = "HPS" },
    { key = "Absorbs",              label = "Absorbs" },
    { key = "DamageTaken",          label = "Damage taken" },
    { key = "AvoidableDamageTaken", label = "Avoidable damage" },
    { key = "Interrupts",           label = "Interrupts" },
    { key = "Dispels",              label = "Dispels" },
    { key = "Deaths",               label = "Deaths" },
    { key = "EnemyDamageTaken",     label = "Enemy damage taken" },
}
M.modeLabel = {}
for _, m in ipairs(M.modes) do M.modeLabel[m.key] = m.label end

-- Modes saved with each fight (per-second modes are derived from duration).
M.snapshotModes = {
    "DamageDone", "HealingDone", "Absorbs", "DamageTaken",
    "AvoidableDamageTaken", "Interrupts", "Dispels", "Deaths",
}
-- Modes whose per-spell breakdown is saved too.
M.spellModes = { DamageDone = true, HealingDone = true, AvoidableDamageTaken = true, DamageTaken = true }
M.maxSpells = 15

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

-- Newest finished session ID, or nil.
function M:LatestSessionID()
    local list = C_DamageMeter and S.Try(C_DamageMeter.GetAvailableCombatSessions)
    local best
    for _, s in ipairs(list or {}) do
        local id = S.Number(s.sessionID)
        if id and (not best or id > best) then best = id end
    end
    return best
end

local function copySpells(sessionID, t, guid)
    local src = S.Try(C_DamageMeter.GetCombatSessionSourceFromID, sessionID, t, guid)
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
            local row = {
                name = name,
                guid = guid,
                class = src.classFilename,
                amount = amount,
                perSecond = S.Number(src.amountPerSecond),
                isPlayer = src.isLocalPlayer == true,
                deathRecapID = src.deathRecapID,
                deathTime = S.Number(src.deathTimeSeconds),
            }
            if M.spellModes[key] and guid then
                row.spells = copySpells(sessionID, t, guid)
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
