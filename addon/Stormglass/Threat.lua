-- Stormglass: threat, for the meter's threat bar and Threat view and the
-- optional threat window.
--
-- The number is the scaled percentage: 100% when you hold aggro, and how
-- close you are to pulling it otherwise (100% = you pull). (Blizzard's
-- target frame shows the lead over second place while tanking, which is 0
-- solo and jumps to hundreds when someone else joins: not useful here.)
-- Colours are the game's own, GetThreatStatusColor(status): grey below the
-- warning threshold (90%), yellow from there, orange about to take or losing aggro, red holding
-- it.
--
-- UnitDetailedThreatSituation works per (unit, mob) pair; there is no full
-- threat list. Against some enemies (bosses especially) the values are
-- secret in combat: bars still fill (StatusBar takes secrets) but we can't
-- sort, colour by status or warn, so the group keeps a fixed order.
-- In instances unit names, roles and UnitIsUnit may be secret too, so
-- none of those are compared directly.

local _, SG = ...
local S = SG.Secret
local K = SG.Skin
local T = {}
SG:RegisterModule("Threat", T)

T.warned = false

local function cfg() return SG.db.threat end

local function isPlayerTank()
    local r = UnitGroupRolesAssigned("player")
    return not S.IsSecret(r) and r == "TANK"
end

-- Aggro on a meter bar ------------------------------------------------------

-- The unit for a meter row: by its GUID (hidden in combat, but the game
-- still turns it into a unit token), else a group member by name. In
-- restricted content both can be hidden: then nil, and no glow rather than
-- a wrong one.
local function groupUnits()
    local units = { "player" }
    if IsInRaid() then
        for i = 1, GetNumGroupMembers() do units[#units + 1] = "raid" .. i end
    elseif IsInGroup() then
        for i = 1, GetNumSubgroupMembers() do units[#units + 1] = "party" .. i end
    end
    return units
end

function T.UnitForRow(row, units)
    if row.isPlayer then return "player" end
    -- The game turns even a hidden GUID into a unit token, readable unless
    -- unit identities are restricted.
    local guid = row.source and row.source.guid
    if guid then
        local u = UnitTokenFromGUID(guid)
        if u and not S.IsSecret(u) then return u end
    end
    local name = row.name
    if not name or S.IsSecret(name) then return nil end
    for _, u in ipairs(units or groupUnits()) do
        local n, realm = UnitName(u)
        if n and not S.IsSecret(n) and not S.IsSecret(realm)
            and (n == name or (realm and realm ~= "" and n .. "-" .. realm == name)) then
            return u
        end
    end
    return nil
end

-- The glow colour for a unit with aggro on anything (like the raid frames'
-- aggro highlight), or nil: no aggro, a tank doing its job, or hidden.
function T.AggroColor(unit)
    if not unit then return nil end
    local status = UnitThreatSituation(unit)
    if S.IsSecret(status) or not status or status < 1 then return nil end
    local role = UnitGroupRolesAssigned(unit)
    if not S.IsSecret(role) and role == "TANK" then return nil end
    local r, g, b = GetThreatStatusColor(status)
    return { r, g, b }
end

function T.GroupUnits() return groupUnits() end

-- The game's threat colour for a status (0-3); neutral when hidden.
function T.Color(status, isTanking, scaled)
    if S.IsSecret(status) or status == nil then return K.DEFAULT_COLOR end
    -- Like Blizzard: a tank who lost the mob shows orange.
    if isTanking == false and status < 2 and isPlayerTank() then status = 2 end
    -- The game only goes yellow above the tank's threat, a moment before
    -- the pull at 110%/130%; show it from the warning threshold instead.
    if status == 0 and not isTanking and S.AllPlain(scaled) and type(scaled) == "number"
        and scaled >= (SG.db.threat.warnAt or 90) then status = 1 end
    local r, g, b = GetThreatStatusColor(status)
    return { r, g, b }
end

-- The number shown: the scaled percentage (may be secret).
function T.Display(scaled)
    return scaled
end

-- Plain role, or nil when unknown or secret.
local function role(unit)
    local r = UnitGroupRolesAssigned(unit)
    if S.IsSecret(r) then return nil end
    return r
end

-- Group units to ask about. In a raid the raid tokens already include you.
function T:Units()
    local units = {}
    if IsInRaid() then
        for i = 1, GetNumGroupMembers() do units[#units + 1] = "raid" .. i end
    else
        units[1] = "player"
        if IsInGroup() then
            for i = 1, GetNumSubgroupMembers() do units[#units + 1] = "party" .. i end
        end
    end
    if UnitExists("pet") then units[#units + 1] = "pet" end
    -- Fixed order for when values are secret: tanks first, then you.
    local function weight(u)
        if role(u) == "TANK" then return 0 end
        if u == "player" then return 1 end
        return 2
    end
    local order, w = {}, {}
    for i, u in ipairs(units) do order[u], w[u] = i, weight(u) end
    table.sort(units, function(a, b)
        if w[a] ~= w[b] then return w[a] < w[b] end
        return order[a] < order[b]
    end)
    return units
end

-- One row per unit on the mob's threat table.
function T:Rows(mob)
    mob = mob or "target"
    local rows, plain = {}, true
    for _, unit in ipairs(self:Units()) do
        local isTanking, status, scaled, raw = UnitDetailedThreatSituation(unit, mob)
        if S.Present(status) then
            local row = { unit = unit, name = UnitName(unit), isTanking = isTanking, status = status,
                          scaled = scaled, raw = raw, amount = scaled, max = 100 }
            row.plain = S.AllPlain(isTanking, status, scaled)
            plain = plain and row.plain
            local _, class = UnitClass(unit)
            if not S.IsSecret(class) then row.class = class end
            rows[#rows + 1] = row
        end
    end
    if plain then
        table.sort(rows, function(a, b)
            if a.isTanking ~= b.isTanking then return a.isTanking end
            return (a.scaled or 0) > (b.scaled or 0)
        end)
    end
    for _, r in ipairs(rows) do
        r.pct = T.Display(r.scaled)
        r.color = T.Color(r.status, r.isTanking, r.scaled)
    end
    return rows, plain
end

-- Rows for the meter's Threat mode: same data, class-coloured bars.
function T:MeterRows()
    if not self:IsActive() then return {} end
    local rows = self:Rows("target")
    for i, r in ipairs(rows) do
        if r.plain then r.rank = i end
    end
    return rows
end

-- Enemies in combat that add-ons can ask about: target, focus and every
-- enemy nameplate. (There is no "all mobs I'm on" list; mobs without a
-- nameplate can't be read, so enemy nameplates should be on.)
function T:Mobs()
    local mobs = {}
    local function same(a, b)
        local s = UnitIsUnit(a, b)
        return not S.IsSecret(s) and s == true
    end
    local function add(u)
        if not (UnitExists(u) and UnitCanAttack("player", u) and UnitAffectingCombat(u)) then return end
        if u ~= "target" and same(u, "target") then return end
        if u ~= "target" and u ~= "focus" and same(u, "focus") then return end
        mobs[#mobs + 1] = u
    end
    add("target")
    add("focus")
    for i = 1, 40 do add("nameplate" .. i) end
    return mobs
end

-- Your threat for the meter's threat bar: the mob where it is highest
-- (your target on a tie or when values are hidden), and how many other
-- mobs you're on.
function T:Summary()
    local best, count = nil, 0
    for _, u in ipairs(self:Mobs()) do
        local isTanking, status, scaled, raw = UnitDetailedThreatSituation("player", u)
        if S.Present(status) then
            count = count + 1
            local e = { unit = u, isTanking = isTanking, status = status, scaled = scaled, raw = raw,
                        plain = S.AllPlain(isTanking, status, scaled) }
            if not best then
                best = e
            elseif e.plain and best.plain and (e.scaled or 0) > (best.scaled or 0) then
                best = e
            end
        end
    end
    if best then
        best.active = true
        best.target = UnitName(best.unit)
        best.others = count - 1
        best.pct = T.Display(best.scaled)
        best.color = T.Color(best.status, best.isTanking, best.scaled)
        return best
    end
    if not UnitExists("target") or not UnitCanAttack("player", "target") then
        return { reason = "No enemy targeted" }
    end
    local target = UnitName("target")
    if not UnitAffectingCombat("target") then return { reason = "Not in combat", target = target } end
    return { reason = "Not on its threat list", target = target }
end

-- What the game says right now, for /storm threat.
function T:Explain()
    local lines = {}
    local function add(fmt, ...) lines[#lines + 1] = string.format(fmt, ...) end
    add("threat window: %s", cfg().enabled and "on" or "off (Options > AddOns > Stormglass)")
    if not UnitExists("target") then
        add("no target: the window shows while you target an enemy in combat")
        return lines
    end
    add("target: hostile=%s, in combat=%s", tostring(UnitCanAttack("player", "target")),
        tostring(UnitAffectingCombat("target")))
    local isTanking, status, scaled = UnitDetailedThreatSituation("player", "target")
    if not S.Present(status) then
        add("you are not on the target's threat list")
    elseif not S.AllPlain(isTanking, status, scaled) then
        add("your threat on this target is hidden by the game (shown as bars only)")
    else
        add("your threat: %s%%, tanking=%s", tostring(scaled), tostring(isTanking))
    end
    add("rows: %d", #self:Rows("target"))
    return lines
end

function T:Create()
    if self.frame then return end
    local f = K.Window("StormglassThreat", cfg(), { minHeight = K.HEADER_HEIGHT + K.BAR_HEIGHT + 8 })
    self.frame = f
    f.Title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalMed1")
    f.Title:SetJustifyH("LEFT")
    f.Title:SetWordWrap(false)
    f.Title:SetPoint("LEFT", f.Timer, "RIGHT", 0, 0)
    f.Title:SetPoint("RIGHT", f.Settings, "LEFT", -4, 0)
    K.Menu(f.Settings, function(_, root)
        root:CreateButton(SG.Source.String("SETTINGS", "Settings"), function() SG.Options:Open() end)
        root:CreateCheckbox("Warning sound", function() return cfg().sound end,
            function() cfg().sound = not cfg().sound SG.Options.Refresh() end)
        root:CreateButton("Hide threat", function()
            cfg().enabled = false
            T:Refresh()
            SG.Options.Refresh()
        end)
    end)
    -- Bars recolour by threat status rather than class.
    function f.OnBarCreated(_, b) b.threat = true end
    f:SetScript("OnUpdate", function()
        if T.dirty then T.dirty = false T:Refresh() end
    end)
    f:Hide()
end

function T:ApplySettings()
    if not self.frame then return end
    K.ApplyPosition(self.frame, cfg())
    self.frame.Body.Background:SetAlpha(SG.db.window.backgroundAlpha)
    self:Refresh()
end

-- Warn once each time you climb past the threshold on any mob you can
-- see (target, focus, nameplates) without tanking it. Asks about "player"
-- directly, so it works in a raid too.
function T:CheckWarning(s)
    local c = cfg()
    s = s or self:Summary()
    local isTanking, scaled = s.isTanking, s.scaled
    if not s.active or not s.plain or scaled == nil or isTanking or role("player") == "TANK" then
        self.warned = false
        return false
    end
    local high = scaled >= c.warnAt
    if high and not self.warned then
        self.warned = true
        if c.sound and SOUNDKIT then PlaySound(SOUNDKIT.RAID_WARNING) end
        return true
    elseif not high then
        self.warned = false
    end
    return high
end

-- Fighting an enemy you have targeted. (Whether the separate window is
-- turned on is checked by the window itself: the meter's Threat view and
-- threat bar work either way.)
function T:IsActive()
    return UnitExists("target") and UnitCanAttack("player", "target") and UnitAffectingCombat("target")
end

-- Any enemy you're fighting, for the pull warning.
function T:AnyActive()
    return #self:Mobs() > 0
end

local SAMPLE = {
    { "Tank", "WARRIOR", 3, 100 }, { "You", "MAGE", 2, 92 }, { "Rogue", "ROGUE", 1, 74 },
    { "Hunter", "HUNTER", 0, 51 }, { "Priest", "PRIEST", 0, 20 },
}
function T.SampleRows()
    local rows = {}
    for i, s in ipairs(SAMPLE) do
        rows[i] = { name = s[1], class = s[2], status = s[3], scaled = s[4], amount = s[4], max = 100,
                    plain = true, pct = s[4], color = T.Color(s[3]) }
    end
    return rows
end

-- Edit Mode: show the window with sample bars while threat is turned on.
function T:SetPreview(on)
    self.preview = on
    self:Refresh()
end

function T:Refresh()
    local f = self.frame
    if not f then return end
    if self.preview then
        if not cfg().enabled then f:Hide() return end
        f:Show()
        f.Timer:SetText("")
        f.Title:SetText(SG.Source.String("TARGET", "Target"))
        self:Draw(self.SampleRows())
        return
    end
    -- The pull warning works whether or not the window is shown.
    local active = self:IsActive()
    local s = self.summary or self:Summary()
    local high = false
    if s.active then high = self:CheckWarning(s) else self.warned = false end
    if not cfg().enabled or not active then
        f:Hide()
        return
    end
    local rows = self:Rows("target")
    if #rows == 0 then f:Hide() return end
    f:Show()
    f.Timer:SetText(high and "|cffff4040!|r " or "")
    f.Title:SetText(S.Or(UnitName("target"), ""))
    self:Draw(rows)
end

function T:Draw(rows)
    local f = self.frame
    K.Fill(f, rows)
    for _, b in ipairs(f.bars) do
        local r = b.row
        if r then
            -- Ranks only mean something when sorted.
            b.Name:SetText(S.Or(r.name, r.unit))
        end
    end
end

-- Everything threat shows, updated together: the pull warning, the
-- meter's threat bar and Threat view, and the threat window. Threat
-- events come in bursts (per unit, per mob; hundreds a second in a raid),
-- so they only set a flag, and one small always-shown frame does the work
-- at most ten times a second, reading the mobs once per update.
T.INTERVAL = 0.1

function T:Update()
    self.pending = false
    self.summary = self:Summary()
    self:Refresh()
    local summary = self.summary
    SG.ForEachWindow(function(w)
        w:UpdateThreatBar(summary)
        w:UpdateAggro()
        if w.Cfg().mode == "Threat" then w.dirty = true end
    end)
    self.summary = nil
end

function T:OnLogin()
    self:Create()
    local driver = CreateFrame("Frame")
    local since = 0
    driver:SetScript("OnUpdate", function(_, elapsed)
        since = since + elapsed
        if T.pending and since >= T.INTERVAL then
            since = 0
            T:Update()
        end
    end)
    self.driver = driver
    local function mark() T.pending = true end
    SG:On("UNIT_THREAT_LIST_UPDATE", mark)
    SG:On("UNIT_THREAT_SITUATION_UPDATE", mark)
    SG:On("GROUP_ROSTER_UPDATE", mark)
    SG:On("PLAYER_TARGET_CHANGED", mark)
    SG:On("PLAYER_FOCUS_CHANGED", mark)
    SG:On("NAME_PLATE_UNIT_ADDED", mark)
    SG:On("NAME_PLATE_UNIT_REMOVED", mark)
    SG:On("UNIT_FLAGS", function(_, unit) if unit == "target" then mark() end end)
    SG:On("PLAYER_REGEN_DISABLED", mark)
    SG:On("PLAYER_REGEN_ENABLED", mark)
end
