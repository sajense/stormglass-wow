-- Stormglass: fight history that survives relogs.
--
-- Blizzard's meter loses its segments on relog. When a fight ends we copy
-- it (now that its numbers are no longer secret) into StormglassDB, with
-- what we know about where and what it was, and keep the newest few.

local _, SG = ...
local M = {}
SG:RegisterModule("History", M)

M.listeners = {}
local encounter      -- the boss fight in progress, if any
local lastSessionID  -- avoid saving the same session twice this login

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
    list[#list + 1] = fight
    while #list > math.max(1, self.db.keep) do table.remove(list, 1) end
    notify(fight)
end

function M:Clear()
    wipe(self.db.fights)
    notify(nil)
end

local function context(fight)
    fight.time = GetServerTime()
    local name, instanceType, difficultyID = GetInstanceInfo()
    fight.zone = name
    fight.instanceType = instanceType
    if encounter then
        fight.encounterID = encounter.id
        fight.encounterName = encounter.name
        fight.difficulty = encounter.difficulty or difficultyID
        fight.success = encounter.success
        fight.isBoss = true
    end
    fight.label = fight.encounterName or name or "Fight"
end

function M:SaveLatest()
    local id = SG.Source:LatestSessionID()
    if not id or id == lastSessionID then return end
    local fight = SG.Source:Snapshot(id)
    if not fight then return end
    lastSessionID = id
    context(fight)
    encounter = nil
    self:Add(fight)
end

function M:OnLogin()
    SG:On("ENCOUNTER_START", function(_, id, name, difficulty)
        encounter = { id = id, name = name, difficulty = difficulty }
    end)
    SG:On("ENCOUNTER_END", function(_, id, _, _, _, success)
        if encounter and encounter.id == id then encounter.success = success == 1 end
    end)
    -- The server finishes the session shortly after combat drops.
    SG:On("PLAYER_REGEN_ENABLED", function()
        C_Timer.After(1, function() M:SaveLatest() end)
    end)
end
