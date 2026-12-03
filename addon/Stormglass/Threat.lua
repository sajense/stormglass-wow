-- Stormglass: threat on your target, for you and your group.
--
-- UnitDetailedThreatSituation works per (unit, mob) pair; there is no full
-- threat list. Against some enemies (bosses especially) the values are
-- secret in combat: bars still fill (StatusBar takes secrets) but we can't
-- sort, colour by status or warn, so the group keeps a fixed order.

local _, SG = ...
local S = SG.Secret
local T = {}
SG:RegisterModule("Threat", T)

local TEXTURE = "Interface\\TargetingFrame\\UI-StatusBar"
local MAX_BARS = 5
local NEUTRAL = { 0.45, 0.5, 0.6 }
-- status 0-3: none, yellow (higher than tank), orange (about to pull), red (tanking)
local STATUS_COLORS = { [0] = { 0.4, 0.7, 0.4 }, { 1, 1, 0.3 }, { 1, 0.6, 0.1 }, { 1, 0.2, 0.2 } }

T.warned = false

function T:Units()
    local units = { "player" }
    if IsInRaid() then
        for i = 1, GetNumGroupMembers() do
            local u = "raid" .. i
            if not UnitIsUnit(u, "player") then units[#units + 1] = u end
        end
    elseif IsInGroup() then
        for i = 1, GetNumSubgroupMembers() do units[#units + 1] = "party" .. i end
    end
    if UnitExists("pet") then units[#units + 1] = "pet" end
    return units
end

-- One row per unit on the target's threat table.
function T:Rows(mob)
    mob = mob or "target"
    local rows, plain = {}, true
    for _, unit in ipairs(self:Units()) do
        local isTanking, status, scaled, raw = UnitDetailedThreatSituation(unit, mob)
        if S.Present(status) then
            local row = { unit = unit, name = UnitName(unit), isTanking = isTanking,
                          status = status, scaled = scaled, raw = raw }
            row.plain = S.AllPlain(isTanking, status, scaled)
            plain = plain and row.plain
            rows[#rows + 1] = row
        end
    end
    if plain then
        table.sort(rows, function(a, b)
            if a.isTanking ~= b.isTanking then return a.isTanking end
            return (a.scaled or 0) > (b.scaled or 0)
        end)
    end
    return rows, plain
end

function T:Create()
    if self.frame then return end
    local cfg = SG.db.threat
    local f = CreateFrame("Frame", "StormglassThreat", UIParent)
    self.frame = f
    f:SetSize(200, 16 + MAX_BARS * 15)
    f:SetMovable(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", function() if not SG.db.window.locked then f:StartMoving() end end)
    f:SetScript("OnDragStop", function()
        f:StopMovingOrSizing()
        local p, _, rp, x, y = f:GetPoint(1)
        cfg.point = { p, "UIParent", rp, x, y }
    end)
    f.bg = f:CreateTexture(nil, "BACKGROUND")
    f.bg:SetAllPoints()
    f.bg:SetColorTexture(0.05, 0.07, 0.1, 0.6)
    f.title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    f.title:SetPoint("TOPLEFT", 4, -2)
    f.title:SetText("Threat")
    self.bars = {}
    for i = 1, MAX_BARS do
        local bar = CreateFrame("StatusBar", nil, f)
        bar:SetStatusBarTexture(TEXTURE)
        bar:SetMinMaxValues(0, 100)
        bar:SetHeight(14)
        bar:SetPoint("TOPLEFT", f, "TOPLEFT", 0, -(16 + (i - 1) * 15))
        bar:SetPoint("RIGHT", f, "RIGHT")
        bar.label = bar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        bar.label:SetPoint("LEFT", 4, 0)
        bar.amountText = bar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        bar.amountText:SetPoint("RIGHT", -4, 0)
        bar:Hide()
        self.bars[i] = bar
    end
    local p = cfg.point
    f:SetPoint(p[1], UIParent, p[3], p[4], p[5])
    f:Hide()
end

local function color(row)
    if row.plain then return unpack(STATUS_COLORS[row.status] or NEUTRAL) end
    return unpack(NEUTRAL)
end

-- Warn once each time you climb past the threshold without tanking.
function T:CheckWarning(rows)
    local cfg = SG.db.threat
    local me
    for _, r in ipairs(rows) do if r.unit == "player" then me = r end end
    if not me or not me.plain or me.isTanking or UnitGroupRolesAssigned("player") == "TANK" then
        self.warned = false
        return
    end
    local high = (me.scaled or 0) >= cfg.warnAt
    if high and not self.warned then
        self.warned = true
        if cfg.sound and SOUNDKIT then PlaySound(SOUNDKIT.RAID_WARNING) end
        if self.frame then self.frame.title:SetText(string.format("Threat - %.0f%%!", me.scaled)) end
    elseif not high then
        self.warned = false
    end
end

function T:Refresh()
    local f = self.frame
    if not f then return end
    local active = SG.db.threat.enabled and UnitExists("target") and UnitCanAttack("player", "target")
        and UnitAffectingCombat("target")
    if not active then
        f:Hide()
        self.warned = false
        return
    end
    local rows = self:Rows("target")
    if #rows == 0 then f:Hide() return end
    f.title:SetText("Threat")
    for i, bar in ipairs(self.bars) do
        local r = rows[i]
        if r then
            bar:SetValue(S.Or(r.scaled, 0))
            bar:SetStatusBarColor(color(r))
            bar.label:SetText(S.Or(r.name, r.unit))
            bar.amountText:SetText(S.Abbrev(r.scaled))
            bar:Show()
        else
            bar:Hide()
        end
    end
    self:CheckWarning(rows)
    f:Show()
end

function T:OnLogin()
    self:Create()
    local function refresh() T:Refresh() end
    SG:On("UNIT_THREAT_LIST_UPDATE", refresh)
    SG:On("UNIT_THREAT_SITUATION_UPDATE", refresh)
    SG:On("PLAYER_TARGET_CHANGED", refresh)
    SG:On("GROUP_ROSTER_UPDATE", refresh)
    SG:On("PLAYER_REGEN_ENABLED", refresh)
end
