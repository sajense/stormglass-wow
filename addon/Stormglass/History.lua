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
--
-- Chained pulls: if the next fight starts before the save runs, the fight
-- before it is still in the game's session list. Each save takes every
-- session newer than the last one saved (oldest first), not only the
-- newest, so no fight is skipped.

local _, SG = ...
local M = {}
SG:RegisterModule("History", M)

M.SAVE_DELAY = 1     -- seconds; the server finishes the session after combat drops
M.listeners = {}
M.batchListeners = {}
local baseline = 0   -- sessions up to this ID existed before login: not ours to save
local encounter      -- the boss fight in progress, if any
local savedThisLogin = {}  -- sessionID -> fight table, so re-saves replace

function M:OnLoad()
    self.db = SG.db.history        -- settings (keep)
    self.store = SG.charDB         -- this character's fights
end

function M:OnChange(fn)
    self.listeners[#self.listeners + 1] = fn
end

-- Called once after a save, with the newest fight saved, so actions that
-- clear the game's data (auto reset) run after every fight is copied.
function M:OnSaved(fn)
    self.batchListeners[#self.batchListeners + 1] = fn
end

local function notify(fight)
    for _, fn in ipairs(M.listeners) do fn(fight) end
end

function M:Fights()
    return self.store.fights
end

function M:Latest()
    local f = self.store.fights
    return f[#f]
end

function M:Get(index)
    return self.store.fights[index]
end

function M:Contains(fight)
    for _, f in ipairs(self.store.fights) do if f == fight then return true end end
    return false
end

-- The previous fight against the same boss (for pull-to-pull comparison).
function M:Previous(fight)
    if not fight or not fight.encounterID then return nil end
    local list = self.store.fights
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
    local list = self.store.fights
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
    wipe(self.store.fights)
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

-- Save every finished session not saved yet. The boss (if any) belongs
-- to the newest one.
function M:SaveLatest(enc)
    local ids = SG.Source:SessionIDs()
    local newest = ids[#ids]
    local last
    for _, id in ipairs(ids) do
        local isNewest = id == newest
        local old = savedThisLogin[id]
        -- Only a boss ending may overwrite a session already saved.
        if id > baseline and (not old or (isNewest and enc)) then
            local fight = SG.Source:Snapshot(id)
            if fight then
                addContext(fight, isNewest and enc or nil)
                self:Add(fight)
                last = fight
            end
        end
    end
    if last then
        for _, fn in ipairs(self.batchListeners) do fn(last) end
    end
end

function M:OnLogin()
    -- Sessions from before this login (or /reload) are not saved again.
    local ids = SG.Source:SessionIDs()
    baseline = ids[#ids] or 0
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
    SG:On("DAMAGE_METER_RESET", function()
        wipe(savedThisLogin)
        baseline = 0
    end)
end
