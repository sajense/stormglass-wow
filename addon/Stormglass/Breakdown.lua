-- Stormglass: per-spell breakdown for one bar, like Blizzard's source
-- window. Click a bar in the meter to open it beside the meter; click the
-- same bar (or its close button) to close it.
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

B.MAX_ROWS = 10
local NO_BREAKDOWN = { Deaths = true }

local cfg = { width = 300, height = K.HEADER_HEIGHT + 4 * (K.BAR_HEIGHT + K.BAR_SPACING),
              point = { "CENTER", "UIParent", "CENTER", 0, 0 }, locked = true, collapsed = false,
              backgroundAlpha = 0.6 }

function B:Create()
    if self.frame then return end
    local f = K.Window("StormglassBreakdown", cfg, { resizable = false })
    self.frame = f
    f:SetMovable(false)
    f:SetFrameStrata("HIGH")
    f.Settings:Hide()
    -- The collapse button closes the breakdown.
    f.Minimize:SetScript("OnClick", function() B:Close() end)
    f.Title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalMed1")
    f.Title:SetJustifyH("LEFT")
    f.Title:SetWordWrap(false)
    f.Title:SetPoint("LEFT", f.Timer, "RIGHT", 0, 0)
    f.Title:SetPoint("RIGHT", f.Minimize, "LEFT", -4, 0)
    f:Hide()
end

-- Rows for a saved fight's source.
local function savedRows(src, fight)
    local rows, total = {}, 0
    for _, sp in ipairs(src.spells or {}) do total = total + sp.amount end
    local dur = fight and fight.duration
    for _, sp in ipairs(src.spells or {}) do
        local name = sp.spellID and C_Spell.GetSpellName(sp.spellID) or sp.creature
        rows[#rows + 1] = {
            name = name or "?", icon = sp.spellID and C_Spell.GetSpellTexture(sp.spellID),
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
local function liveRows(source, modeKey, which)
    local t = Enum.DamageMeterType[SG.Source.baseMode[modeKey] or modeKey]
    local st = Enum.DamageMeterSessionType[which]
    local guid = source.guid
    if source.isPlayer then guid = UnitGUID("player") end
    if S.IsSecret(guid) or S.IsSecret(source.creatureID) then return nil end
    local data = S.Try(C_DamageMeter.GetCombatSessionSourceFromType, st, t, guid, source.creatureID)
    if not data or not data.combatSpells then return {} end
    local rows, plain, total = {}, true, 0
    for _, sp in ipairs(data.combatSpells) do
        local row = {
            name = C_Spell.GetSpellName(sp.spellID), icon = C_Spell.GetSpellTexture(sp.spellID),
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
    if o.fight then return savedRows(o.row, o.fight) end
    return liveRows(o.row.source, o.mode, o.view)
end

function B:Place()
    local f, meter = self.frame, SG.Window.frame
    f:ClearAllPoints()
    f:SetScale(meter:GetScale())
    -- Open towards the middle of the screen.
    local right = meter:GetRight() or 0
    local screen = UIParent:GetWidth() or 0
    if right > screen / 2 then
        f:SetPoint("TOPRIGHT", meter, "TOPLEFT", -4, 0)
    else
        f:SetPoint("TOPLEFT", meter, "TOPRIGHT", 4, 0)
    end
    f:SetWidth(meter:GetWidth())
end

function B:Refresh()
    local f, o = self.frame, self.open
    if not f or not o or not f:IsShown() then return end
    f.Title:SetText(S.Or(o.row.name, "?"))
    local rows, empty = self:Rows(), nil
    if rows == nil then
        rows, empty = {}, "Available after combat"
    elseif #rows == 0 then
        empty = "No spells"
    end
    local n = math.max(1, math.min(#rows, self.MAX_ROWS))
    f:SetHeight(K.HEADER_HEIGHT + n * (K.BAR_HEIGHT + K.BAR_SPACING))
    K.Fill(f, rows, empty)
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
function B:Toggle(row, modeKey, view)
    self:Create()
    if not row or NO_BREAKDOWN[modeKey] or modeKey == "Threat" then return end
    local fight = type(view) == "table" and view or nil
    if fight and not row.spells then return end
    local key = keyOf(row)
    local o = self.open
    if o and o.key == key and o.mode == modeKey and o.view == view and self.frame:IsShown() then
        self:Close()
        return
    end
    self.open = { row = row, key = key, mode = modeKey, view = view, fight = fight }
    self:Place()
    self.frame:Show()
    self:Refresh()
end

function B:Close()
    self.open = nil
    if self.frame then self.frame:Hide() end
end

-- The meter redrew: follow it, or close if its view or mode changed.
function B:Follow(modeKey, view)
    local o = self.open
    if not o then return end
    if o.mode ~= modeKey or o.view ~= view then self:Close() return end
    self:Refresh()
end

function B:OnLogin()
    self:Create()
end
