-- Stormglass: per-spell breakdown for one bar, like Blizzard's source
-- window: a plain panel (common-dropdown-bg) as tall as the meter, flush
-- against whichever side has more room, with spell bars in the player's
-- class colour. Click a bar to open it; click the same bar, or anywhere
-- else, to close it.
--
-- Data:
--   * saved fights: the spells saved with the fight (plain numbers)
--   * live views: C_DamageMeter.GetCombatSessionSourceFromType. It takes
--     the source's GUID, which add-ons can't pass while it is secret, so
--     in combat only your own bar opens (your GUID is always readable);
--     other bars open once combat ends.

local _, SG = ...
local S = SG.Secret
local K = SG.Skin
local B = {}
SG:RegisterModule("Breakdown", B)

local NO_BREAKDOWN = { Deaths = true }

-- Insets of the bar area inside the panel, as in Blizzard's source window.
local INSET_LEFT, INSET_TOP, INSET_RIGHT, INSET_BOTTOM = 18, 15, 22, 17
-- The panel grows to show every spell up to this many rows, then scrolls
-- (mouse wheel), like Blizzard's.
B.MAX_ROWS = 14
B.offset = 0

function B:Create()
    if self.frame then return end
    local f = CreateFrame("Frame", "StormglassBreakdown", UIParent)
    self.frame = f
    f:SetFrameStrata("HIGH")
    f:EnableMouse(true)
    f.Background = f:CreateTexture(nil, "BACKGROUND")
    f.Background:SetAtlas("common-dropdown-bg")
    f.Background:SetAllPoints()
    -- Skin's bar helpers lay bars out under f.Header inside f.Body.
    f.Body = CreateFrame("Frame", nil, f)
    f.Body:SetPoint("TOPLEFT", INSET_LEFT, 0)
    f.Body:SetPoint("BOTTOMRIGHT", -INSET_RIGHT, INSET_BOTTOM)
    f.Header = f.Body:CreateTexture(nil, "BACKGROUND")
    f.Header:SetHeight(INSET_TOP)
    f.Header:SetPoint("TOPLEFT")
    f.Header:SetPoint("TOPRIGHT")
    f.Body.Empty = f.Body:CreateFontString(nil, "OVERLAY", "GameFontNormalMed1")
    f.Body.Empty:SetPoint("TOPLEFT", f.Header, "BOTTOMLEFT", 4, -8)
    f.Body.Empty:SetPoint("RIGHT", -4, 0)
    f.bars = {}
    f:EnableMouseWheel(true)
    f:SetScript("OnMouseWheel", function(_, delta) B:Scroll(delta < 0 and 1 or -1) end)
    -- Like Blizzard's: a click anywhere else closes it. Only listened to
    -- while open (the event fires for every click in the game).
    f:SetScript("OnShow", function() f:RegisterEvent("GLOBAL_MOUSE_DOWN") end)
    f:SetScript("OnHide", function() f:UnregisterEvent("GLOBAL_MOUSE_DOWN") end)
    f:SetScript("OnEvent", function()
        local owner = B.owner and B.owner.frame
        if f:IsShown() and not f:IsMouseOver() and not (owner and owner:IsMouseOver()) then
            B:Close()
        end
    end)
    f:Hide()
end

-- Rows for a saved fight's source.
local function savedRows(src, fight, class)
    local rows, total = {}, 0
    for _, sp in ipairs(src.spells or {}) do total = total + sp.amount end
    local dur = fight and fight.duration
    for _, sp in ipairs(src.spells or {}) do
        local name = sp.spellID and C_Spell.GetSpellName(sp.spellID) or sp.creature
        rows[#rows + 1] = {
            name = name or "?", class = class, icon = sp.spellID and C_Spell.GetSpellTexture(sp.spellID),
            amount = sp.amount, max = 0,
            perSecond = (dur and dur > 0 and sp.amount / dur) or sp.perSecond,
            percent = total > 0 and math.floor(sp.amount / total * 100 + 0.5) or nil,
        }
    end
    table.sort(rows, function(a, b) return a.amount > b.amount end)
    for _, r in ipairs(rows) do r.max = rows[1].amount end
    return rows
end

-- Rows from the live meter. Values may be secret: then the server's order
-- is kept and there are no percentages.
-- A group member's GUID by name, when the meter hides it but the group
-- roster doesn't.
local function guidFromGroup(name)
    if not name or S.IsSecret(name) then return nil end
    local units = {}
    if IsInRaid() then
        for i = 1, GetNumGroupMembers() do units[#units + 1] = "raid" .. i end
    elseif IsInGroup() then
        for i = 1, GetNumSubgroupMembers() do units[#units + 1] = "party" .. i end
    end
    for _, u in ipairs(units) do
        local n = UnitName(u)
        if not S.IsSecret(n) and n == name then
            local g = UnitGUID(u)
            if not S.IsSecret(g) then return g end
        end
    end
    return nil
end

-- Who to ask about, looked up now rather than when the bar was drawn: bars
-- only redraw on meter updates, so a bar drawn in combat still holds the
-- hidden GUID after combat.
local function resolve(source, modeKey, which)
    if source.isPlayer then return UnitGUID("player"), nil end
    local guid, creatureID, name = source.guid, source.creatureID, source.name
    if (S.IsSecret(guid) or S.IsSecret(creatureID)) and source.index then
        local session = SG.Source:Live(modeKey, which)
        local src = session and session.combatSources and session.combatSources[source.index]
        if src then guid, creatureID, name = src.sourceGUID, src.sourceCreatureID, src.name end
    end
    if S.IsSecret(guid) then guid = guidFromGroup(name) end
    if S.IsSecret(creatureID) then creatureID = nil end
    if not guid and not creatureID then return nil end
    return guid, creatureID
end

local function liveRows(source, modeKey, which, class)
    local t = Enum.DamageMeterType[SG.Source.baseMode[modeKey] or modeKey]
    local st = Enum.DamageMeterSessionType[which]
    local guid, creatureID = resolve(source, modeKey, which)
    if not guid and not creatureID then return nil end
    local data = S.Try(C_DamageMeter.GetCombatSessionSourceFromType, st, t, guid, creatureID)
    if not data or not data.combatSpells then return {} end
    local rows, plain, total = {}, true, 0
    for _, sp in ipairs(data.combatSpells) do
        local row = {
            name = C_Spell.GetSpellName(sp.spellID), icon = C_Spell.GetSpellTexture(sp.spellID), class = class,
            amount = sp.totalAmount, perSecond = sp.amountPerSecond, max = data.maxAmount,
        }
        -- A secret name is shown as is; a missing one falls back.
        if not S.IsSecret(row.name) and (not row.name or row.name == "") then
            row.name = S.Or(sp.creatureName, "?")
        end
        if S.AllPlain(sp.totalAmount) then total = total + sp.totalAmount else plain = false end
        rows[#rows + 1] = row
    end
    if plain then
        table.sort(rows, function(a, b) return a.amount > b.amount end)
        for _, r in ipairs(rows) do
            r.percent = total > 0 and math.floor(r.amount / total * 100 + 0.5) or nil
            r.max = rows[1].amount
        end
    end
    return rows
end

function B:Rows()
    local o = self.open
    if not o then return {} end
    if o.fight then return savedRows(o.row, o.fight, o.row.class) end
    return liveRows(o.row.source, o.mode, o.view, o.row.class)
end

-- Flush against the meter on the side with more room, top-aligned; at
-- least as tall as the meter, taller when there are more spells.
function B:Place()
    local f, meter = self.frame, (self.owner or SG.Window).frame
    f:ClearAllPoints()
    f:SetScale(meter:GetScale())
    local mx = meter:GetCenter() or 0
    local sx = UIParent:GetCenter() or 0
    if mx < sx then
        f:SetPoint("TOPLEFT", meter, "TOPRIGHT")
    else
        f:SetPoint("TOPRIGHT", meter, "TOPLEFT")
    end
    f:SetWidth(meter:GetWidth())
end

-- Panel height for n rows (the inverse of Skin's BarCapacity).
local function heightFor(n)
    return K.HEADER_HEIGHT - K.BAR_SPACING + n * (K.BAR_HEIGHT + K.BAR_SPACING)
end

function B:Scroll(step)
    local total = self.rowCount or 0
    local shown = math.min(total, self.MAX_ROWS)
    self.offset = math.max(0, math.min(total - shown, self.offset + step))
    self:Refresh()
end

function B:Refresh()
    local f, o = self.frame, self.open
    if not f or not o or not f:IsShown() then return end
    local rows, empty = self:Rows(), nil
    if rows == nil then
        rows, empty = {}, "Available after combat"
    elseif #rows == 0 then
        empty = "No spells"
    end
    -- Grow to fit (between the meter's height and MAX_ROWS rows), then
    -- scroll the rest.
    self.rowCount = #rows
    local meterH = (self.owner or SG.Window).frame:GetHeight()
    local want = math.max(meterH, heightFor(math.min(math.max(#rows, 1), self.MAX_ROWS)))
    f:SetHeight(want)
    local cap = K.BarCapacity(f)
    self.offset = math.max(0, math.min(self.offset, #rows - cap))
    local visible = {}
    for i = 1, cap do visible[i] = rows[self.offset + i] end
    K.Fill(f, visible, empty)
end

-- Which source a row is, without comparing anything that may be secret.
local function keyOf(row)
    if row.isPlayer then return "player" end
    local guid = row.source and row.source.guid or row.guid
    if guid and not S.IsSecret(guid) then return guid end
    if not S.IsSecret(row.name) and row.name then return row.name end
    return "#" .. tostring(row.rank)
end

-- Toggle the breakdown for a meter bar's row.
function B:Toggle(row, modeKey, view, owner)
    owner = owner or SG.Window
    self:Create()
    if not row or NO_BREAKDOWN[modeKey] or modeKey == "Threat" then return end
    local fight = type(view) == "table" and view or nil
    if fight and not row.spells then return end
    local key = keyOf(row)
    local o = self.open
    if o and o.key == key and o.mode == modeKey and o.view == view and self.owner == owner
        and self.frame:IsShown() then
        self:Close()
        return
    end
    self.open = { row = row, key = key, mode = modeKey, view = view, fight = fight }
    self.owner = owner
    self.offset = 0
    self:Place()
    self.frame:Show()
    self:Refresh()
end

function B:Close()
    self.open = nil
    if self.frame then self.frame:Hide() end
end

-- The meter redrew: follow it, or close if its view or mode changed.
function B:Follow(modeKey, view, window)
    local o = self.open
    if not o or (window and window ~= self.owner) then return end
    if o.mode ~= modeKey or o.view ~= view then self:Close() return end
    self:Refresh()
end

function B:OnLogin()
    self:Create()
    -- "Available after combat" fills in by itself once combat ends.
    SG:On("PLAYER_REGEN_ENABLED", function() B:Refresh() end)
end
