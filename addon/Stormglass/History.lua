-- Stormglass: fight history that survives relogs.
--
-- Blizzard's meter loses its segments on relog. When a fight ends we copy
-- it (now that its numbers are no longer secret) into StormglassDB, with
-- what we know about where and what it was, and keep the newest few.
--
-- When a fight ends:
--   * boss fights: on ENCOUNTER_END. Dying mid-boss drops you out of
--     combat while the boss fight goes on, so PLAYER_REGEN_ENABLED is
--     ignored while an encounter is running.
--   * everything else: shortly after PLAYER_REGEN_ENABLED.
-- If the same server session is seen again (e.g. you died, then the boss
-- died), the newer copy replaces the older one.

local _, SG = ...
local M = {}
SG:RegisterModule("History", M)

M.SAVE_DELAY = 1     -- seconds; the server finishes the session after combat drops
M.listeners = {}
local encounter      -- the boss fight in progress, if any
local savedThisLogin = {}  -- sessionID -> fight table, so re-saves replace

function M:OnLoad()
    self.db = SG.db.history
end

function M:OnChange(fn)
    self.listeners[#self.listeners + 1] = fn
end

local function notify(fight)
    for _, fn in ipairs(M.listeners) do fn(fight) end
end

function M:Fights()
    return self.db.fights
end

function M:Latest()
    local f = self.db.fights
    return f[#f]
end

function M:Get(index)
    return self.db.fights[index]
end

function M:Contains(fight)
    for _, f in ipairs(self.db.fights) do if f == fight then return true end end
    return false
end

-- The previous fight against the same boss (for pull-to-pull comparison).
function M:Previous(fight)
    if not fight or not fight.encounterID then return nil end
    local list = self.db.fights
    local seen = false
    for i = #list, 1, -1 do
        local f = list[i]
        if seen and f.encounterID == fight.encounterID and f.difficulty == fight.difficulty then
            return f
        end
        if f == fight then seen = true end
    end
    return nil
end

function M:Add(fight)
    local list = self.db.fights
    local old = fight.sessionID and savedThisLogin[fight.sessionID]
    local replaced = false
    if old then
        for i, f in ipairs(list) do
            if f == old then list[i] = fight replaced = true break end
        end
    end
    if not replaced then list[#list + 1] = fight end
    if fight.sessionID then savedThisLogin[fight.sessionID] = fight end
    while #list > math.max(1, self.db.keep) do table.remove(list, 1) end
    notify(fight)
end

function M:Clear()
    wipe(self.db.fights)
    wipe(savedThisLogin)
    notify(nil)
end

local function addContext(fight, enc)
    fight.time = GetServerTime()
    local name, instanceType, difficultyID = GetInstanceInfo()
    fight.zone = name
    fight.instanceType = instanceType
    if enc then
        fight.encounterID = enc.id
        fight.encounterName = enc.name
        fight.difficulty = enc.difficulty or difficultyID
        fight.success = enc.success
        fight.isBoss = true
    end
    fight.label = fight.encounterName or name or "Fight"
end

function M:SaveLatest(enc)
    local fight = SG.Source:Snapshot()
    if not fight then return end
    local old = savedThisLogin[fight.sessionID]
    -- Only a boss ending may overwrite a session already saved.
    if old and not enc then return end
    addContext(fight, enc)
    self:Add(fight)
end

function M:OnLogin()
    SG:On("ENCOUNTER_START", function(_, id, name, difficulty)
        encounter = { id = id, name = name, difficulty = difficulty }
    end)
    SG:On("ENCOUNTER_END", function(_, id, name, difficulty, _, success)
        local enc = encounter
        if not enc or enc.id ~= id then enc = { id = id, name = name, difficulty = difficulty } end
        enc.success = success == 1
        encounter = nil
        C_Timer.After(M.SAVE_DELAY, function()
            if InCombatLockdown() then
                -- Still fighting adds: save when combat ends instead.
                M.pendingEncounter = enc
            else
                M:SaveLatest(enc)
            end
        end)
    end)
    SG:On("PLAYER_REGEN_ENABLED", function()
        if encounter then return end
        C_Timer.After(M.SAVE_DELAY, function()
            if InCombatLockdown() then return end
            local enc = M.pendingEncounter
            M.pendingEncounter = nil
            M:SaveLatest(enc)
        end)
    end)
    -- A boss fight left without ENCOUNTER_END (hearth, disconnect, zone
    -- change) must not block saving forever.
    SG:On("PLAYER_ENTERING_WORLD", function() encounter = nil end)
    -- Session IDs start over after a reset.
    SG:On("DAMAGE_METER_RESET", function() wipe(savedThisLogin) end)
end
