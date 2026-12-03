-- Stormglass: the meter window.
--
-- Two kinds of view:
--   * live ("Current" or "Overall"): read straight from C_DamageMeter. In
--     combat the amounts are secret, so bars are drawn in the order the
--     server gives and values go to the game untouched.
--   * a saved fight from History: plain numbers, sorted, with a per-spell
--     tooltip on each bar.
-- Title bar: mouse wheel changes mode, left click changes view, drag moves.

local _, SG = ...
local S = SG.Secret
local W = {}
SG:RegisterModule("Window", W)

local TEXTURE = "Interface\\TargetingFrame\\UI-StatusBar"
local PER_SECOND = { Dps = "DamageDone", Hps = "HealingDone" }

-- view: "Current", "Overall", or a history index (number)
W.view = "Current"

local function classColor(class)
    local c = class and RAID_CLASS_COLORS and RAID_CLASS_COLORS[class]
    if c then return c.r, c.g, c.b end
    return 0.5, 0.5, 0.55
end

local function newBar(parent, i)
    local cfg = SG.db.window
    local bar = CreateFrame("StatusBar", nil, parent)
    bar:SetStatusBarTexture(TEXTURE)
    bar:SetHeight(cfg.barHeight)
    bar:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, -(20 + (i - 1) * (cfg.barHeight + 1)))
    bar:SetPoint("RIGHT", parent, "RIGHT", 0, 0)
    bar.bg = bar:CreateTexture(nil, "BACKGROUND")
    bar.bg:SetAllPoints()
    bar.bg:SetColorTexture(0, 0, 0, 0.35)
    bar.label = bar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    bar.label:SetPoint("LEFT", bar, "LEFT", 4, 0)
    bar.amountText = bar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    bar.amountText:SetPoint("RIGHT", bar, "RIGHT", -4, 0)
    bar:EnableMouse(true)
    bar:SetScript("OnEnter", function(self) W:ShowTooltip(self) end)
    bar:SetScript("OnLeave", function() GameTooltip:Hide() end)
    bar:Hide()
    return bar
end

function W:Create()
    if self.frame then return end
    local cfg = SG.db.window
    local f = CreateFrame("Frame", "StormglassWindow", UIParent)
    self.frame = f
    f:SetSize(cfg.width, 20 + cfg.bars * (cfg.barHeight + 1))
    f:SetScale(cfg.scale)
    f:SetClampedToScreen(true)
    f:SetMovable(true)
    f.bg = f:CreateTexture(nil, "BACKGROUND")
    f.bg:SetAllPoints()
    f.bg:SetColorTexture(0.05, 0.07, 0.1, 0.6)

    local title = CreateFrame("Button", nil, f)
    title:SetPoint("TOPLEFT")
    title:SetPoint("TOPRIGHT")
    title:SetHeight(18)
    title:RegisterForDrag("LeftButton")
    title:SetScript("OnDragStart", function() if not cfg.locked then f:StartMoving() end end)
    title:SetScript("OnDragStop", function()
        f:StopMovingOrSizing()
        local p, _, rp, x, y = f:GetPoint(1)
        cfg.point = { p, "UIParent", rp, x, y }
    end)
    title:EnableMouseWheel(true)
    title:SetScript("OnMouseWheel", function(_, delta) W:StepMode(delta < 0 and 1 or -1) end)
    title:SetScript("OnClick", function() W:StepView() end)
    title.text = title:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    title.text:SetPoint("LEFT", 4, 0)
    f.title = title

    self.bars = {}
    for i = 1, cfg.bars do self.bars[i] = newBar(f, i) end

    -- Live views refresh on meter events, throttled, plus a slow ticker in
    -- combat for the per-second modes.
    f:SetScript("OnUpdate", function(_, elapsed)
        W.elapsed = (W.elapsed or 0) + elapsed
        if W.dirty or (W.elapsed > 0.5 and type(W.view) == "string" and InCombatLockdown()) then
            W.elapsed, W.dirty = 0, false
            W:Refresh()
        end
    end)
    self:ApplySettings()
end

function W:ApplySettings()
    local cfg = SG.db.window
    local f = self.frame
    if not f then return end
    f:ClearAllPoints()
    local p = cfg.point
    f:SetPoint(p[1], UIParent, p[3], p[4], p[5])
    f:SetScale(cfg.scale)
    self:UpdateShown()
end

function W:UpdateShown()
    local cfg = SG.db.window
    local show = cfg.shown
    if show and cfg.autoHide and not InCombatLockdown() and not IsInGroup() then show = false end
    if self.frame then self.frame:SetShown(show) end
    if show then self:Refresh() end
end

function W:SetShown(v)
    SG.db.window.shown = v and true or false
    self:UpdateShown()
end

function W:Toggle() self:SetShown(not SG.db.window.shown) end

function W:StepMode(dir)
    local modes = SG.Source.modes
    local cur = 1
    for i, m in ipairs(modes) do if m.key == SG.db.window.mode then cur = i end end
    cur = (cur - 1 + dir) % #modes + 1
    SG.db.window.mode = modes[cur].key
    self:Refresh()
end

-- Current -> Overall -> newest saved fight -> older ... -> Current
function W:StepView()
    local n = #SG.History:Fights()
    if self.view == "Current" then
        self.view = "Overall"
    elseif self.view == "Overall" then
        self.view = n > 0 and n or "Current"
    elseif type(self.view) == "number" and self.view > 1 then
        self.view = self.view - 1
    else
        self.view = "Current"
    end
    self:Refresh()
end

function W:ShowFight(index)
    self.view = index
    self:SetShown(true)
end

local function viewLabel(view)
    if type(view) == "number" then
        local fight = SG.History:Get(view)
        return fight and fight.label or "?"
    end
    return view == "Overall" and "Overall" or "Current"
end

-- Rows to draw: { name, class, amount, max, perSecond, spells }. Amounts
-- may be secret for live views in combat.
function W:Rows()
    local modeKey = SG.db.window.mode
    if type(self.view) == "number" then
        local fight = SG.History:Get(self.view)
        local base = PER_SECOND[modeKey] or modeKey
        local mode = fight and fight.modes[base]
        if not mode then return {} end
        local rows, dur = {}, fight.duration or mode.duration
        for _, src in ipairs(mode.sources) do
            local amount = src.amount
            if PER_SECOND[modeKey] then
                amount = src.perSecond or (dur and dur > 0 and src.amount / dur) or 0
            end
            rows[#rows + 1] = { name = src.name, class = src.class, amount = amount, spells = src.spells }
        end
        table.sort(rows, function(a, b) return a.amount > b.amount end)
        local max = rows[1] and rows[1].amount or 0
        for _, r in ipairs(rows) do r.max = max end
        return rows
    end

    local session = SG.Source:Live(modeKey, self.view)
    if not session or not session.combatSources then return {} end
    local rows = {}
    for _, src in ipairs(session.combatSources) do
        local amount = src.totalAmount
        if PER_SECOND[modeKey] then amount = src.amountPerSecond end
        rows[#rows + 1] = { name = src.name, class = src.classFilename, amount = amount, max = session.maxAmount }
    end
    -- Sort only when every amount is readable (out of combat).
    local plain = true
    for _, r in ipairs(rows) do if S.IsSecret(r.amount) then plain = false break end end
    if plain then
        table.sort(rows, function(a, b) return (a.amount or 0) > (b.amount or 0) end)
        local top = rows[1] and rows[1].amount
        for _, r in ipairs(rows) do r.max = top end
    end
    return rows
end

function W:Refresh()
    if not self.frame or not self.frame:IsShown() then return end
    local modeKey = SG.db.window.mode
    self.frame.title.text:SetText(string.format("%s - %s",
        SG.Source.modeLabel[modeKey] or modeKey, viewLabel(self.view)))
    local rows = self:Rows()
    for i, bar in ipairs(self.bars) do
        local r = rows[i]
        if r then
            bar.row = r
            bar:SetMinMaxValues(0, S.Or(r.max, 1))
            bar:SetValue(S.Or(r.amount, 0))
            bar:SetStatusBarColor(classColor(r.class))
            bar.label:SetText(S.Or(r.name, ""))
            bar.amountText:SetText(S.Abbrev(r.amount))
            bar:Show()
        else
            bar.row = nil
            bar:Hide()
        end
    end
end

function W:ShowTooltip(bar)
    local r = bar.row
    if not r or not r.spells or InCombatLockdown() then return end
    GameTooltip:SetOwner(bar, "ANCHOR_LEFT")
    GameTooltip:AddLine(r.name)
    local total = 0
    for _, sp in ipairs(r.spells) do total = total + sp.amount end
    for _, sp in ipairs(r.spells) do
        local info = sp.spellID and C_Spell.GetSpellInfo(sp.spellID)
        local pct = total > 0 and sp.amount / total * 100 or 0
        GameTooltip:AddDoubleLine((info and info.name) or sp.creature or "?",
            string.format("%s (%.0f%%)", S.Abbrev(sp.amount), pct), 1, 1, 1, 1, 1, 1)
    end
    GameTooltip:Show()
end

function W:OnLogin()
    self:Create()
    local function mark() W.dirty = true end
    SG:On("DAMAGE_METER_CURRENT_SESSION_UPDATED", mark)
    SG:On("DAMAGE_METER_COMBAT_SESSION_UPDATED", mark)
    SG:On("DAMAGE_METER_RESET", mark)
    SG:On("PLAYER_REGEN_DISABLED", function()
        -- A new fight: jump back to the live view.
        if type(W.view) == "number" then W.view = "Current" end
        W:UpdateShown()
    end)
    SG:On("PLAYER_REGEN_ENABLED", function() W:UpdateShown() end)
    SG:On("GROUP_ROSTER_UPDATE", function() W:UpdateShown() end)
    SG.History:OnChange(mark)
end
