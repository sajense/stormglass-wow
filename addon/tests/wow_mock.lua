-- Minimal stand-in for the WoW client API, enough to load Stormglass
-- outside the game and drive it with events. Not an emulator: it covers
-- what Stormglass calls, and unknown widget methods are no-ops.
--
-- Secrets: M.secret(v) wraps a value the way the game hides combat data.
-- Comparing or doing arithmetic on one raises an error, like in game.
-- (Plain Lua can't make `secret == nil` or `if secret` fail, so those are
-- checked by code review and the Secret.lua helpers instead.)

local M = {}

local SECRET = {}
local secretMeta = {
    __lt = function() error("attempt to compare a secret value", 2) end,
    __le = function() error("attempt to compare a secret value", 2) end,
    __add = function() error("attempt to perform arithmetic on a secret value", 2) end,
    __sub = function() error("attempt to perform arithmetic on a secret value", 2) end,
    __mul = function() error("attempt to perform arithmetic on a secret value", 2) end,
    __div = function() error("attempt to perform arithmetic on a secret value", 2) end,
    __concat = function() error("attempt to concatenate a secret value", 2) end,
    __tostring = function() return "<secret>" end,
}
function M.secret(v) return setmetatable({ [SECRET] = v }, secretMeta) end
function M.isSecret(v) return type(v) == "table" and rawget(v, SECRET) ~= nil end
function M.reveal(v) if M.isSecret(v) then return rawget(v, SECRET) end return v end

local function noop() end

local function newRegion(kind, name, parent)
    local r = { kind = kind, name = name, parent = parent, scripts = {}, events = {}, shown = true, points = {} }
    local methods = {}
    function methods:SetScript(n, fn) self.scripts[n] = fn end
    function methods:GetScript(n) return self.scripts[n] end
    function methods:RegisterEvent(e) self.events[e] = true end
    function methods:UnregisterEvent(e) self.events[e] = nil end
    function methods:Show() self.shown = true end
    function methods:Hide() self.shown = false end
    function methods:SetShown(v) self.shown = v and true or false end
    function methods:IsShown() return self.shown end
    function methods:GetLeft() local rect = rawget(self, "rect") return rect and rect[1] end
    function methods:GetTop() local rect = rawget(self, "rect") return rect and rect[2] end
    function methods:GetRight() local rect = rawget(self, "rect") return rect and rect[3] end
    function methods:SetPoint(...) self.points[#self.points + 1] = { ... } end
    function methods:ClearAllPoints() self.points = {} end
    function methods:GetPoint(i)
        local p = self.points[i or 1]
        if not p then return nil end
        return p[1], p[2], p[3], p[4], p[5]
    end
    function methods:SetText(t)
        assert(type(t) == "string" or M.isSecret(t), "SetText needs a string, got " .. type(t))
        self.text = t
    end
    function methods:GetText() return self.text end
    function methods:SetFormattedText(fmt, ...)
        local args, secret = { ... }, false
        for i = 1, select("#", ...) do
            if M.isSecret(args[i]) then secret = true args[i] = M.reveal(args[i]) end
        end
        local s = string.format(fmt, unpack(args, 1, select("#", ...)))
        self.text = secret and M.secret(s) or s
    end
    function methods:SetSize(w, h) self.width, self.height = w, h end
    function methods:SetWidth(w) self.width = w end
    function methods:SetHeight(h) self.height = h end
    function methods:GetWidth() return rawget(self, "width") or 0 end
    function methods:GetHeight() return rawget(self, "height") or 0 end
    function methods:SetAlpha(a) self.alpha = a end
    function methods:SetTexture(tex) self.texture, self.atlas = tex, nil end
    function methods:SetAtlas(a) self.atlas, self.texture = a, nil end
    function methods:SetVertexColor(red, green, blue) self.color = { red, green, blue } end
    function methods:SetBlendMode(m) self.blend = m end
    function methods:SetupMenu(gen) self.menu = gen end
    function methods:OverrideText(s) self.text = s end
    function methods:IsMenuOpen() return false end
    function methods:SetValue(v)
        assert(type(v) == "number" or M.isSecret(v), "SetValue needs a number")
        self.value = v
    end
    function methods:SetMinMaxValues(lo, hi) self.min, self.max = lo, hi end
    function methods:SetStatusBarColor(red, green, blue) self.color = { red, green, blue } end
    function methods:CreateFontString() return newRegion("FontString", nil, self) end
    function methods:CreateTexture() return newRegion("Texture", nil, self) end
    function methods:GetID() return self.id end
    return setmetatable(r, { __index = function(_, k) return methods[k] or noop end })
end

function M.reset()
    M.frames, M.output, M.sounds = {}, {}, {}
    M.combat = false
    M.group = { raid = false, members = {} }   -- members: { {unit=, name=} }
    M.units = {}                               -- unit -> { name=, exists=, hostile=, combat=, role= }
    M.threat = {}                              -- [unit] = { isTanking, status, scaled, raw, rawThreat }
    M.instance = { "Testing Grounds", "party", 1 }
    M.meter = { live = {}, sessions = {}, sources = {}, available = {}, liveSpells = {} }
    M.secretNames, M.secretRoles, M.playerRole = false, false, nil
    M.cvars, M.callbacks = {}, {}
    M.lead, M.mobThreat, M.secureCVars = {}, {}, nil
end

-- meter helpers -------------------------------------------------------------

local TYPES = { DamageDone = 0, Dps = 1, HealingDone = 2, Hps = 3, Absorbs = 4, Interrupts = 5, Dispels = 6,
    DamageTaken = 7, AvoidableDamageTaken = 8, Deaths = 9, EnemyDamageTaken = 10 }
M.TYPES = TYPES

-- Add a finished session. modes: { DamageDone = { {name=, guid=, class=, amount=, perSecond=, isPlayer=,
-- spells = { {spellID=, amount=} } } }, ... }
function M.addSession(id, duration, modes)
    M.meter.available[#M.meter.available + 1] = { sessionID = id, name = "Fight " .. id, durationSeconds = duration }
    M.meter.sessions[id] = {}
    M.meter.sources[id] = {}
    for key, rows in pairs(modes) do
        local t = TYPES[key]
        local session = { combatSources = {}, maxAmount = 0, totalAmount = 0, durationSeconds = duration }
        M.meter.sources[id][t] = {}
        for _, row in ipairs(rows) do
            session.combatSources[#session.combatSources + 1] = {
                sourceGUID = row.guid, name = row.name, classFilename = row.class or "WARRIOR",
                totalAmount = row.amount, amountPerSecond = row.perSecond or row.amount / duration,
                isLocalPlayer = row.isPlayer or false, deathRecapID = row.deathRecapID or 0,
                deathTimeSeconds = row.deathTime or 0,
            }
            session.totalAmount = session.totalAmount + row.amount
            if row.amount > session.maxAmount then session.maxAmount = row.amount end
            local spells = {}
            for _, sp in ipairs(row.spells or {}) do
                spells[#spells + 1] = { spellID = sp.spellID, totalAmount = sp.amount, amountPerSecond = 0,
                    creatureName = "", overkillAmount = 0, isAvoidable = sp.avoidable or false,
                    isDeadly = false }
            end
            if row.guid then M.meter.sources[id][t][row.guid] = { combatSpells = spells } end
        end
        M.meter.sessions[id][t] = session
    end
end

-- Live sessions: rows of { name=, class=, amount= } in server order; secret wraps every amount.
function M.setLive(which, key, rows, secret, duration)
    local wrap = secret and M.secret or function(v) return v end
    local session = { combatSources = {}, maxAmount = 0, totalAmount = 0,
                      durationSeconds = duration and wrap(duration) or nil }
    local max = 0
    for _, row in ipairs(rows) do
        session.combatSources[#session.combatSources + 1] = {
            name = secret and M.secret(row.name) or row.name, classFilename = row.class or "MAGE",
            sourceGUID = row.guid and wrap(row.guid), specIconID = wrap(row.spec or 0),
            totalAmount = wrap(row.amount), amountPerSecond = wrap(row.amount / 10),
            isLocalPlayer = row.isPlayer or false,
        }
        if row.amount > max then max = row.amount end
    end
    session.maxAmount = wrap(max)
    M.meter.live[which .. ":" .. TYPES[key]] = session
end

-- Spells for a live source: rows of { spellID=, amount= }.
function M.setLiveSpells(which, key, guid, spells, secret)
    local wrap = secret and M.secret or function(v) return v end
    local s = { combatSpells = {}, maxAmount = 0, totalAmount = 0 }
    for _, sp in ipairs(spells) do
        s.combatSpells[#s.combatSpells + 1] = { spellID = wrap(sp.spellID), totalAmount = wrap(sp.amount),
            amountPerSecond = wrap(sp.amount / 10), creatureName = "" }
        if sp.amount > s.maxAmount then s.maxAmount = sp.amount end
    end
    s.maxAmount = wrap(s.maxAmount)
    M.meter.liveSpells[which .. ":" .. TYPES[key] .. ":" .. guid] = s
end

-- install -------------------------------------------------------------------

function M.install(env)
    env.issecretvalue = M.isSecret
    env.wipe = function(t) for k in pairs(t) do t[k] = nil end return t end
    env.unpack = env.unpack or table.unpack -- luacheck: ignore 143
    env.GetServerTime = os.time
    env.print = function(...)
        local parts = {}
        for i = 1, select("#", ...) do parts[#parts + 1] = tostring((select(i, ...))) end
        M.output[#M.output + 1] = table.concat(parts, " ")
    end
    env.CreateFrame = function(kind, name, parent)
        local f = newRegion(kind, name, parent)
        M.frames[#M.frames + 1] = f
        if name then env[name] = f end
        return f
    end
    env.UIParent = newRegion("Frame", "UIParent")
    env.GameTooltip = newRegion("GameTooltip", "GameTooltip")
    env.SlashCmdList = {}
    env.RAID_CLASS_COLORS = { MAGE = { r = 0.25, g = 0.78, b = 0.92 }, WARRIOR = { r = 0.78, g = 0.61, b = 0.43 } }
    env.SOUNDKIT = { RAID_WARNING = 8959 }
    env.PlaySound = function(id) M.sounds[#M.sounds + 1] = id end
    env.C_Timer = { After = function(_, fn) fn() end }
    env.C_AddOns = { GetAddOnMetadata = function() return "test" end }
    env.C_Spell = {
        GetSpellInfo = function(id) return { name = "Spell " .. tostring(M.reveal(id)) } end,
        GetSpellName = function(id)
            local s = "Spell " .. tostring(M.reveal(id))
            if M.isSecret(id) then return M.secret(s) end
            return s
        end,
        GetSpellTexture = function(id) return M.isSecret(id) and M.secret(1000) or 1000 + id end,
    }
    env.SetPortraitTexture = function(tex, unit) tex.portrait = unit tex.texture = "portrait:" .. unit end
    env.GetClassAtlas = function(class) return "classicon-" .. class:lower() end
    env.UnitGUID = function(u) return u == "player" and "Player-1" or nil end
    env.AbbreviateLargeNumbers = function(v)
        if M.isSecret(v) then return M.secret("abbr") end
        if v >= 1000 then
            local s = tostring(math.floor(v + 0.5)):reverse():gsub("(%d%d%d)", "%1,"):reverse()
            return (s:gsub("^,", ""))
        end
        if v ~= math.floor(v) then return string.format("%.1f", v) end
        return string.format("%d", v)
    end
    env.AbbreviateNumbers = function(v)
        if M.isSecret(v) then return M.secret("abbr") end
        return tostring(math.floor(v + 0.5))
    end
    env.InCombatLockdown = function() return M.combat end
    env.GetInstanceInfo = function() return M.instance[1], M.instance[2], M.instance[3] end
    env.IsInRaid = function() return M.group.raid end
    env.IsInGroup = function() return #M.group.members > 0 end
    env.GetNumGroupMembers = function() return #M.group.members + 1 end
    env.GetNumSubgroupMembers = function() return #M.group.members end
    local function unit(u) return M.units[u] or {} end
    env.UnitExists = function(u) return u == "player" or unit(u).exists == true end
    env.UnitName = function(u)
        if u == "player" then return M.secretNames and M.secret("Me") or "Me" end
        local n = unit(u).name
        if M.secretNames and n then return M.secret(n) end
        return n
    end
    env.UnitIsUnit = function(a, b) return a == b end
    env.UnitCanAttack = function(_, u) return unit(u).hostile == true end
    env.UnitAffectingCombat = function(u) return unit(u).combat == true end
    env.UnitGroupRolesAssigned = function(u)
        local r = (u == "player" and M.playerRole) or unit(u).role or "NONE"
        if M.secretRoles then return M.secret(r) end
        return r
    end
    env.UnitClass = function(u) local c = unit(u).class or "WARRIOR" return c, c end
    -- Blizzard's threat colours (grey, yellow, orange, red)
    local THREAT = { [0] = { 0.69, 0.69, 0.69 }, { 1, 1, 0.47 }, { 1, 0.6, 0 }, { 1, 0, 0 } }
    env.GetThreatStatusColor = function(s)
        assert(not M.isSecret(s), "GetThreatStatusColor doesn't take secrets from add-ons")
        local c = THREAT[s] return c[1], c[2], c[3]
    end
    M.situation = {}   -- unit -> status (UnitThreatSituation)
    env.UnitThreatSituation = function(u)
        assert(not M.isSecret(u), "UnitThreatSituation doesn't take secrets from add-ons")
        return M.situation[u]
    end
    M.guidUnits = {}   -- guid -> unit token
    env.UnitTokenFromGUID = function(g)
        local u = M.guidUnits[M.reveal(g)]
        if u and M.secretIdentity then return M.secret(u) end
        return u
    end
    env.UnitThreatPercentageOfLead = function(u) return M.lead[u] or 120 end
    env.UnitDetailedThreatSituation = function(u, mob)
        if mob and mob ~= "target" then
            local t = M.mobThreat[mob]
            if not t then return end
            return t[1], t[2], t[3], t[4], t[5]
        end
        local t = M.threat[u]
        if not t then return end
        return t[1], t[2], t[3], t[4], t[5]
    end
    env.Enum = {
        DamageMeterType = TYPES,
        DamageMeterSessionType = { Overall = 0, Current = 1, Expired = 2 },
    }
    env.C_DamageMeter = {
        IsDamageMeterAvailable = function() return true, "" end,
        GetAvailableCombatSessions = function() return M.meter.available end,
        GetSessionDurationSeconds = function() return M.meter.duration end,
        ResetAllCombatSessions = function() M.meter.resets = (M.meter.resets or 0) + 1 end,
        GetCombatSessionFromType = function(st, t)
            local which = st == 0 and "Overall" or "Current"
            return M.meter.live[which .. ":" .. t] or { combatSources = {}, maxAmount = 0, totalAmount = 0 }
        end,
        GetCombatSessionFromID = function(id, t)
            local s = M.meter.sessions[id]
            if not s then error("no such session") end
            return s[t] or { combatSources = {}, maxAmount = 0, totalAmount = 0 }
        end,
        GetCombatSessionSourceFromType = function(st, t, guid)
            if M.isSecret(guid) then error("secret argument") end
            local which = st == 0 and "Overall" or "Current"
            local s = M.meter.liveSpells[which .. ":" .. t .. ":" .. tostring(guid)]
            return s or { combatSpells = {}, maxAmount = 0, totalAmount = 0 }
        end,
        GetCombatSessionSourceFromID = function(id, t, guid)
            local s = M.meter.sources[id] and M.meter.sources[id][t] and M.meter.sources[id][t][guid]
            return s or { combatSpells = {}, maxAmount = 0, totalAmount = 0 }
        end,
    }
    env.C_CVar = {
        GetCVarBool = function(name) return M.cvars[name] == "1" end,
        SetCVar = function(name, value)
            if M.secureCVars and M.secureCVars[name] then return false end
            M.cvars[name] = value
            return true
        end,
    }
    env.EventRegistry = {
        RegisterCallback = function(_, event, fn, owner) M.callbacks[event] = function() fn(owner) end end,
    }
    env.Settings = nil   -- options page is skipped headless
end

-- A fake menu description: records what a SetupMenu generator builds.
function M.menu(dropdown)
    local function desc()
        local d = { items = {} }
        function d:CreateRadio(text, isSel, set, data)
            local it = { kind = "radio", text = text, selected = isSel(data), pick = function() set(data) end }
            self.items[#self.items + 1] = it
            return it
        end
        function d:CreateButton(text, fn)
            local it = desc()
            it.kind, it.text, it.pick = "button", text, fn
            self.items[#self.items + 1] = it
            return it
        end
        function d:CreateCheckbox(text, get, set)
            self.items[#self.items + 1] = { kind = "checkbox", text = text, checked = get(), pick = set }
        end
        function d:CreateDivider() self.items[#self.items + 1] = { kind = "divider" } end
        return d
    end
    local root = desc()
    local gen = dropdown.menuGen or dropdown.menu
    gen(dropdown, root)
    return root
end

-- events --------------------------------------------------------------------

function M.fire(event, ...)
    for _, f in ipairs(M.frames) do
        if f.events[event] and f.scripts.OnEvent then f.scripts.OnEvent(f, event, ...) end
    end
end

function M.callback(event) if M.callbacks[event] then M.callbacks[event]() end end

function M.tick(f, elapsed)
    if f.scripts.OnUpdate then f.scripts.OnUpdate(f, elapsed or 1) end
end

return M
