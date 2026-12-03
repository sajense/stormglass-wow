-- Stormglass: the meter window, laid out like Blizzard's own meter.
--
-- Header: fight timer, mode dropdown (arrow + name), session dropdown,
-- settings cog, collapse button. Body: bars, resize handle in the corner.
--
-- Views:
--   * "Current" / "Overall": read live from C_DamageMeter. In combat the
--     amounts are secret, so bars keep the server's order (Blizzard's meter
--     does the same: its rank is just the list position) and values go to
--     the game untouched.
--   * a saved fight (a table from History): plain numbers, with a spell
--     breakdown tooltip on each bar.
--
-- Like Blizzard's meter there can be up to three windows, each with its own
-- mode, view, size and place. Window 1 (SG.Window) is the main one: Edit
-- Mode, /storm and the threat bar. The others share its look settings.

local _, SG = ...
local S = SG.Secret
local K = SG.Skin
local Windows = {}   -- every window created; [1] is the main one
SG.Windows = Windows
SG.MAX_WINDOWS = 3

-- Call fn(window) for every meter window.
function SG.ForEachWindow(fn)
    for i = 1, SG.MAX_WINDOWS do
        if Windows[i] then fn(Windows[i]) end
    end
end

local function NewWindow(index, cfgFn)
local W = { index = index }

W.view = "Current"   -- "Current", "Overall", or a fight table from History

local function cfg() return cfgFn() end
W.Cfg = cfg

-- Rows -----------------------------------------------------------------------

local function deathText(seconds)
    seconds = S.Number(seconds)
    if not seconds or seconds < 0 then return "" end
    seconds = math.floor(seconds + 0.5)
    return string.format("%dm %ds", math.floor(seconds / 60), seconds % 60)
end

-- Live rows straight from the session. Nothing here compares or adds a
-- value that may be secret.
function W:LiveRows(modeKey, which)
    local session = SG.Source:Live(modeKey, which)
    local sources = session and session.combatSources
    if not sources then return {}, nil end
    local Src = SG.Source
    local rows, mine = {}, nil
    for i, src in ipairs(sources) do
        local row = { rank = i, name = src.name, class = src.classFilename, max = session.maxAmount,
                      icon = src.specIconID, amount = src.totalAmount, isPlayer = src.isLocalPlayer == true }
        row.source = { guid = src.sourceGUID, creatureID = src.sourceCreatureID, isPlayer = row.isPlayer,
                       index = i, name = src.name }
        if modeKey == "Deaths" then
            row.amount, row.max, row.rank = 1, 1, nil
            row.text = which == "Overall" and "" or deathText(src.deathTimeSeconds)
        else
            -- The game's own per-second, like Blizzard's meter. Bars only
            -- redraw on meter events, so it holds between hits as there.
            local perSecond = src.amountPerSecond
            if Src.perSecondFirst[modeKey] then
                row.amount, row.perSecond = perSecond, src.totalAmount
            elseif not Src.noPerSecond[modeKey] then
                row.perSecond = perSecond
            end
        end
        rows[#rows + 1] = row
        if row.isPlayer then mine = i end
    end
    -- Per-second modes: the bar length follows the per-second number, and
    -- maxAmount is the total's max, so scale to the top row instead. The
    -- top row is first in the server's order.
    if Src.perSecondFirst[modeKey] and rows[1] then
        for _, r in ipairs(rows) do r.max = rows[1].amount end
    end
    return rows, mine
end

function W:FightRows(fight, modeKey)
    local Src = SG.Source
    local mode = fight and fight.modes[Src.baseMode[modeKey] or modeKey]
    if not mode then return {}, nil end
    local dur = fight.duration or mode.duration
    local rows = {}
    for _, src in ipairs(mode.sources) do
        -- total / fight length, like live views out of combat
        local perSecond = (dur and dur > 0 and src.amount / dur) or src.perSecond
        local row = { name = src.name, class = src.class, icon = src.specIconID, amount = src.amount,
                      spells = src.spells, isPlayer = src.isPlayer, guid = src.guid }
        if modeKey == "Deaths" then
            row.amount, row.text = 1, deathText(src.deathTime)
        elseif Src.perSecondFirst[modeKey] then
            row.amount, row.perSecond = perSecond or 0, src.amount
        elseif not Src.noPerSecond[modeKey] then
            row.perSecond = perSecond
        end
        rows[#rows + 1] = row
    end
    if modeKey ~= "Deaths" then
        table.sort(rows, function(a, b) return a.amount > b.amount end)
    end
    local mine
    for i, r in ipairs(rows) do
        r.rank = modeKey ~= "Deaths" and i or nil
        r.max = rows[1].amount
        if r.isPlayer then mine = i end
    end
    return rows, mine
end

-- Sample bars for Edit Mode, like Blizzard's meter shows.
local SAMPLE = {
    { "Deathknight", "DEATHKNIGHT", 100 }, { "Mage", "MAGE", 88 }, { "Rogue", "ROGUE", 79 },
    { "Hunter", "HUNTER", 71 }, { "Warlock", "WARLOCK", 64 }, { "Priest", "PRIEST", 52 },
    { "Warrior", "WARRIOR", 47 }, { "Druid", "DRUID", 40 }, { "Paladin", "PALADIN", 33 },
    { "Shaman", "SHAMAN", 25 }, { "Monk", "MONK", 18 }, { "Demonhunter", "DEMONHUNTER", 10 },
}
function W.SampleRows()
    local rows = {}
    for i, s in ipairs(SAMPLE) do
        rows[i] = { rank = i, name = s[1], class = s[2], amount = s[3] * 1000, perSecond = s[3] * 10, max = 100000 }
    end
    return rows
end

function W:Rows()
    if self.preview then return W.SampleRows() end
    local modeKey = cfg().mode
    local rows, mine
    if modeKey == "Threat" then
        if type(self.view) == "table" then return {} end
        rows = SG.Threat:MeterRows()
    elseif type(self.view) == "table" then
        rows, mine = self:FightRows(self.view, modeKey)
    else
        rows, mine = self:LiveRows(modeKey, self.view)
    end
    -- Like Blizzard's meter: if you're further down than the window shows,
    -- your bar takes the last slot (with your real rank).
    local n = self.frame and K.BarCapacity(self.frame) or #rows
    if mine and mine > n and n > 0 then
        local shown = {}
        for i = 1, n - 1 do shown[i] = rows[i] end
        shown[n] = rows[mine]
        rows = shown
    end
    return rows
end

-- Header ---------------------------------------------------------------------

local function viewName(view)
    if type(view) == "table" then
        -- The button is small: show the fight's number; the menu has names.
        for i, f in ipairs(SG.History:Fights()) do if f == view then return "#" .. i end end
        return "#"
    end
    if view == "Overall" then return SG.Source.String("DAMAGE_METER_OVERALL_SESSION_SHORT", "O") end
    return SG.Source.String("DAMAGE_METER_CURRENT_SESSION_SHORT", "C")
end

local function fightMenuName(f)
    local result = ""
    if f.success == true then result = " |cff40ff40" .. "kill" .. "|r"
    elseif f.success == false then result = " |cffff5050" .. "wipe" .. "|r" end
    return string.format("%s %s%s", f.label or "?", K.Timer(f.duration), result)
end

function W:BuildHeader()
    local f = self.frame
    local Src = SG.Source

    -- Session: the small "C"/"O" button, drawn like WowStyle2DropdownTemplate.
    local session = CreateFrame("Button", nil, f)
    session:SetSize(32, 18)
    session:SetPoint("RIGHT", f.Settings, "LEFT", -2, 3)
    session.Background = session:CreateTexture(nil, "BACKGROUND")
    session.Background:SetAtlas("common-dropdown-c-button", true)
    session.Background:SetPoint("TOPLEFT", -7, 7)
    session.Background:SetPoint("BOTTOMRIGHT", 7, -7)
    session.SessionName = session:CreateFontString(nil, "OVERLAY", "GameFontNormalMed1")
    session.SessionName:SetAllPoints()
    session:SetScript("OnEnter", function() session.Background:SetAtlas("common-dropdown-c-button-hover-1", true) end)
    session:SetScript("OnLeave", function() session.Background:SetAtlas("common-dropdown-c-button", true) end)
    K.Menu(session, function(_, root)
        local function isSel(v) return W.view == v end
        local function set(v) W:SetView(v) end
        local fights = SG.History:Fights()
        for i = #fights, 1, -1 do
            root:CreateRadio(fightMenuName(fights[i]), isSel, set, fights[i])
        end
        if #fights > 0 then root:CreateDivider() end
        root:CreateRadio(Src.String("DAMAGE_METER_CURRENT_SESSION", "Current Fight"), isSel, set, "Current")
        root:CreateRadio(Src.String("DAMAGE_METER_OVERALL_SESSION", "Overall"), isSel, set, "Overall")
    end)
    f.Session = session

    -- Mode: arrow + name, drawn like WowStyle1ArrowDropdownTemplate
    -- (shadowless). The whole arrow-and-name strip opens the menu.
    local mode = K.StateButton(f, 25, 25, {
        normal = "common-dropdown-a-button-shadowless", hover = "common-dropdown-a-button-hover-shadowless",
        pressed = "common-dropdown-a-button-pressed-shadowless", open = "common-dropdown-a-button-open-shadowless" })
    mode:SetPoint("TOPLEFT", f.Timer, "TOPRIGHT", 0, 6)
    mode:SetPoint("RIGHT", session, "LEFT", -5, 0)
    mode.Icon:ClearAllPoints()
    mode.Icon:SetPoint("LEFT", 0, -2)
    mode.Arrow = mode.Icon
    mode.TypeName = mode:CreateFontString(nil, "OVERLAY", "GameFontNormalMed1")
    mode.TypeName:SetJustifyH("LEFT")
    mode.TypeName:SetWordWrap(false)
    mode.TypeName:SetPoint("LEFT", mode.Arrow, "RIGHT", 0, 3)
    mode.TypeName:SetPoint("RIGHT", mode, "RIGHT", 0, 3)
    K.Menu(mode, function(_, root)
        local function isSel(key) return cfg().mode == key end
        local function set(key) W:SetMode(key) end
        for _, cat in ipairs(Src.categories) do
            local sub = root:CreateButton(Src.CategoryLabel(cat))
            for _, key in ipairs(cat.modes) do sub:CreateRadio(Src.ModeLabel(key), isSel, set, key) end
        end
    end)
    f.Mode = mode

    K.Menu(f.Settings, function(_, root)
        root:CreateButton(SG.Source.String("SETTINGS", "Settings"), function() SG.Options:Open() end)
        if cfg().locked then
            root:CreateButton(SG.Source.String("DAMAGE_METER_UNLOCK_WINDOW", "Unlock Window"),
                function() SG:SetLocked(false) end)
        else
            root:CreateButton(SG.Source.String("DAMAGE_METER_LOCK_WINDOW", "Lock Window"),
                function() SG:SetLocked(true) end)
        end
        root:CreateButton("Last fight scorecard", function() SG.Insights:Report() end)
        root:CreateDivider()
        root:CreateButton(SG.Source.String("DAMAGE_METER_RESET_ALL_SESSIONS", "Reset All Sessions"),
            function() SG.Source:ResetSessions() end)
        root:CreateButton("Forget saved fights", function() SG.History:Clear() end)
        if index == 1 then
            root:CreateButton("Hide meter (/storm to show)",
                function() W:SetShown(false) SG.Options.Refresh() end)
        else
            root:CreateButton(SG.Source.String("DAMAGE_METER_HIDE_WINDOW", "Hide Window"),
                function() W:SetShown(false) end)
        end
        if SG.CanShowNewWindow() then
            root:CreateDivider()
            root:CreateButton(SG.Source.String("DAMAGE_METER_SHOW_NEW_WINDOW", "Show New Window"),
                function() SG.ShowNewWindow() end)
        end
    end)
end

-- Window ---------------------------------------------------------------------

function W:Create()
    if self.frame then return end
    local f = K.Window(index == 1 and "StormglassWindow" or ("StormglassWindow" .. index), cfg())
    self.frame = f
    self:BuildHeader()
    function f.OnResized() W:Refresh() end
    -- Click a bar for its spell breakdown, like Blizzard's meter.
    function f.OnBarCreated(_, b)
        b:SetScript("OnClick", function(bar)
            if bar.row and not W.preview then SG.Breakdown:Toggle(bar.row, cfg().mode, W.view, W) end
        end)
    end
    f:SetScript("OnSizeChanged", function() W.dirty = true end)
    self:BuildThreatBar()
    -- Bars redraw when the meter data changes (throttled), like Blizzard's
    -- meter: re-reading on a timer showed per-second falling while you
    -- stand around after a kill. Only the fight timer ticks on its own.
    f:SetScript("OnUpdate", function(_, elapsed)
        W.elapsed = (W.elapsed or 0) + elapsed
        W.tick = (W.tick or 0) + elapsed
        if W.dirty and W.elapsed > 0.1 then
            W.elapsed, W.dirty = 0, false
            W:Refresh()
        elseif W.tick > 0.5 and type(W.view) == "string" and InCombatLockdown() then
            W.tick = 0
            f.Timer:SetText(K.Timer(W.TimerSeconds(W.view)))
        end
    end)
    self:UpdateShown()
end

function W:ApplySettings()
    if not self.frame then return end
    K.ApplyPosition(self.frame, cfg())
    self.frame.Body.Background:SetAlpha(cfg().backgroundAlpha)
    self:UpdateShown()
end

function W:UpdateShown()
    local c = cfg()
    local show = c.shown
    if show and c.autoHide and not self.preview and not InCombatLockdown() and not IsInGroup() then
        show = false
    end
    local was = self.frame and self.frame:IsShown()
    if self.frame then self.frame:SetShown(show) end
    if not show and SG.Breakdown and SG.Breakdown.owner == self then SG.Breakdown:Close() end
    -- Only redraw when the window appears: entering or leaving combat
    -- must not re-read the live numbers (see the meter event filter).
    if show and not was then self:Refresh() end
end

function W:SetShown(v)
    cfg().shown = v and true or false
    self:UpdateShown()
end

function W:Toggle() self:SetShown(not cfg().shown) end

function W:SetMode(key)
    cfg().mode = key
    self:Refresh()
end

function W:SetView(view)
    self.view = view
    self.held = false
    self:Refresh()
end

-- Mouse-wheel / keybind friendly stepping through modes.
function W:StepMode(dir)
    local modes = SG.Source.modes
    local cur = 1
    for i, key in ipairs(modes) do if key == cfg().mode then cur = i end end
    self:SetMode(modes[(cur - 1 + dir) % #modes + 1])
end

-- Edit Mode: show sample bars (and the window, if it's turned on).
function W:SetPreview(on)
    self.preview = on
    if self.frame then
        if on and cfg().shown then self.frame:Show() end
        if not on then self:UpdateShown() end
        self:Refresh()
    end
end

-- After an automatic reset the live data is gone; keep showing the fight
-- that just ended until the next one starts.
function W:HoldFight(fight)
    if self.view == "Current" then
        self.view = fight
        self.held = true
    end
    self:Refresh()
end

-- Threat bar --------------------------------------------------------------

-- Your threat on your target, always along the bottom of the meter. Click
-- it to switch the meter to the full group Threat view (and back).
function W:BuildThreatBar()
    local f = self.frame
    local b = K.Bar(f, 0)
    f.bars[0] = nil
    b:ClearAllPoints()
    b:SetPoint("BOTTOMLEFT", f.Body, "BOTTOMLEFT", 2, 4)
    b:SetPoint("RIGHT", f.Body, "RIGHT", 0, 0)
    b:SetScript("OnClick", function()
        if cfg().mode == "Threat" then
            W:SetMode(W.modeBeforeThreat or "DamageDone")
        else
            W.modeBeforeThreat = cfg().mode
            W:SetMode("Threat")
        end
    end)
    f.ThreatBar = b
    self:UpdateThreatBar()
end

function W:UpdateThreatBar(summary)
    local f = self.frame
    local b = f and f.ThreatBar
    if not b then return end
    local on = cfg().threatBar
    f.footerHeight = on and (K.BAR_HEIGHT + K.BAR_SPACING + 4) or 0
    if not on then b:Hide() return end
    local s = self.preview and { active = true, target = "Target", plain = true, status = 1, scaled = 72,
        pct = 79, others = 0, color = SG.Threat.Color(1) } or summary or SG.Threat:Summary()
    local held = false
    if s.active then
        self.lastThreat = s
    elseif self.lastThreat then
        -- No live reading (target died or lost, fight over): keep the last
        -- one, dimmed, until the next. Not only after combat: showing the
        -- empty bar in between would wipe the portrait for good.
        s, held = self.lastThreat, true
    end
    if not s.active then
        K.SetBar(b, { name = s.target or "Threat", amount = 0, max = 1, text = s.reason })
        b:SetAlpha(0.7)
    else
        -- The enemy's portrait; a held reading keeps the last one (the mob
        -- is gone).
        K.SetBar(b, { name = s.target, amount = s.scaled, max = 100, pct = s.pct, color = s.color,
                      keepIcon = held })
        if not held then
            if self.preview or not s.unit then
                b.Icon:SetTexture(nil)
            else
                SetPortraitTexture(b.Icon, s.unit)
            end
            b.Icon:SetTexCoord(0.1, 0.9, 0.1, 0.9)
        end
        if s.others and s.others > 0 then
            b.Name:SetFormattedText("%s  +%d", S.Or(s.target, "?"), s.others)
        end
        b:SetAlpha(held and 0.6 or 1)
    end
    b:Show()
end

function W:ShowFight(n)
    local fight = SG.History:Get(n)
    if fight then self.view, self.held = fight, false end
    self:SetShown(true)
    self:Refresh()
end

-- Like Blizzard's meter: saved fights always show their length; live
-- views only show a running timer in combat (out of combat the server's
-- session can span the whole time since login).
local function timerSeconds(view)
    return W.TimerSeconds(view)
end

function W.TimerSeconds(view)
    if type(view) == "table" then return view.duration end
    if not C_DamageMeter or not InCombatLockdown() then return nil end
    local st = Enum.DamageMeterSessionType and Enum.DamageMeterSessionType[view]
    return st and S.Try(C_DamageMeter.GetSessionDurationSeconds, st)
end

-- Aggro glow on player bars (option), live views only: Threat mode has its
-- own colours and a saved fight is history.
function W:UpdateAggro()
    local f = self.frame
    if not f or not f.bars then return end
    local on = cfg().aggroGlow and not self.preview and cfg().mode ~= "Threat" and type(self.view) ~= "table"
    local units = on and SG.Threat.GroupUnits()
    for _, b in ipairs(f.bars) do
        local color = on and b:IsShown() and b.row and SG.Threat.AggroColor(SG.Threat.UnitForRow(b.row, units))
        if color then
            b.Aggro:SetVertexColor(color[1], color[2], color[3])
            b.Aggro:Show()
        else
            b.Aggro:Hide()
        end
    end
end

function W:Refresh()
    local f = self.frame
    if not f or not f:IsShown() then return end
    -- A saved fight that was dropped from history: back to live.
    if type(self.view) == "table" and not SG.History:Contains(self.view) then self.view = "Current" end
    local modeKey = cfg().mode
    f.Timer:SetText(K.Timer(timerSeconds(self.view)))
    f.Mode.TypeName:SetText(SG.Source.ModeLabel(modeKey))
    f.Session.SessionName:SetText(viewName(self.view))
    local empty
    if modeKey == "AvoidableDamageTaken" then
        empty = SG.Source.String("DAMAGE_METER_AVOIDABLE_DAMAGE_NOT_ACTIVE", "No avoidable damage taken.")
    elseif modeKey == "Threat" then
        empty = type(self.view) == "table" and "Threat is shown live only" or "Target an enemy you're fighting"
    end
    self:UpdateThreatBar()
    K.Fill(f, self:Rows(), empty)
    self:UpdateAggro()
    -- The small session button: narrow for one letter, like Blizzard's.
    local label = f.Session.SessionName:GetText() or ""
    f.Session:SetWidth(#label > 1 and 32 or 18)
    if SG.Breakdown then SG.Breakdown:Follow(modeKey, self.view, self) end
end

function W:OnLogin()
    self:Create()
    local f = self.frame
    f:EnableMouseWheel(true)
    f:SetScript("OnMouseWheel", function(_, delta) W:StepMode(delta < 0 and 1 or -1) end)

    local function mark() W.dirty = true end
    -- Like Blizzard's meter, only redraw for updates to the type being
    -- shown. The game sends one for every type (damage taken, healing, ...);
    -- redrawing damage on a damage-taken update re-read your per-second
    -- between your own hits, after it had already dropped.
    SG:On("DAMAGE_METER_COMBAT_SESSION_UPDATED", function(_, meterType)
        local shown = Enum.DamageMeterType and Enum.DamageMeterType[cfg().mode]
        if type(W.view) == "string" and shown ~= nil and meterType == shown then W.dirty = true end
    end)
    SG:On("DAMAGE_METER_CURRENT_SESSION_UPDATED", function()
        if W.view == "Current" then W.dirty = true end
    end)
    SG:On("DAMAGE_METER_RESET", mark)
    SG:On("PLAYER_REGEN_DISABLED", function()
        -- A new fight: a fight held after an auto reset gives way to the
        -- live view. A fight you picked yourself stays.
        if W.held then W.view, W.held = "Current", false end
        W:UpdateShown()
    end)
    SG:On("PLAYER_REGEN_ENABLED", function()
        W:UpdateShown()
        -- Live views have no timer out of combat (without re-reading bars).
        if W.frame and type(W.view) == "string" then W.frame.Timer:SetText("") end
    end)
    SG:On("GROUP_ROSTER_UPDATE", function() W:UpdateShown() end)
    -- A saved fight changed: redraw only when one is on screen. (Redrawing
    -- the live view here would re-read the game's numbers after combat.)
    SG.History:OnChange(function()
        if type(W.view) == "table" then W.dirty = true end
    end)
end

return W
end

-- Windows ----------------------------------------------------------------------

local Main = NewWindow(1, function() return SG.db.window end)
Windows[1] = Main
SG:RegisterModule("Window", Main)

-- Extra windows keep their own mode, view, size, place and shown state;
-- everything else (scale, background, auto-hide, lock, aggro glow) reads
-- through to the main window's settings. They have no threat bar.
local OWN = { shown = true, mode = true, width = true, height = true, point = true, collapsed = true,
              threatBar = true }

-- Where a new window goes: left of the main window, top-aligned (window 3
-- further left); to its right when there's no room. Clamping keeps it on
-- screen either way.
local function besideMain(i, width)
    local f = Main.frame
    local left, top, right = f and f:GetLeft(), f and f:GetTop(), f and f:GetRight()
    if not left or not top or not right then
        return { "CENTER", "UIParent", "CENTER", (i - 2) * 40, (i - 2) * -40 }
    end
    local gap, step = 10, width + 10
    local x = left - step * (i - 1)
    if x < 0 then x = right + gap + step * (i - 2) end
    return { "TOPLEFT", "UIParent", "BOTTOMLEFT", math.floor(x + 0.5), math.floor(top + 0.5) }
end

local function extraCfg(i)
    local list = SG.db.extraWindows
    local c = list[i - 1]
    if not c then
        local main = SG.db.window
        c = { shown = true, mode = i == 2 and "HealingDone" or "DamageTaken", width = main.width,
              height = main.height, collapsed = false, threatBar = false, point = besideMain(i, main.width) }
        list[i - 1] = c
    end
    for k in pairs(c) do if not OWN[k] then c[k] = nil end end
    return setmetatable(c, { __index = function(_, k) return SG.db.window[k] end })
end

-- A window shown while Edit Mode is open joins in (sample bars, selection).
local function joinEditMode()
    if SG.editMode and SG.EditMode and SG.EditMode.Enter then SG.EditMode:Enter() end
end

local function spawn(i)
    if Windows[i] then return Windows[i] end
    local c = extraCfg(i)
    local w = NewWindow(i, function() return c end)
    Windows[i] = w
    w:OnLogin()
    w:Refresh()   -- a new frame is already shown, so UpdateShown didn't draw it
    if SG.EditMode and SG.EditMode.Add then SG.EditMode:Add(w, "Stormglass Meter " .. i) end
    return w
end

function SG.CanShowNewWindow()
    for i = 2, SG.MAX_WINDOWS do
        if not Windows[i] or not Windows[i].Cfg().shown then return true end
    end
    return false
end

-- Like Blizzard's "Show New Window": brings back a hidden one, else makes
-- a new one.
function SG.ShowNewWindow()
    for i = 2, SG.MAX_WINDOWS do
        local w = Windows[i]
        if w and not w.Cfg().shown then w:SetShown(true) joinEditMode() return w end
    end
    for i = 2, SG.MAX_WINDOWS do
        if not Windows[i] then
            local w = spawn(i)
            joinEditMode()
            return w
        end
    end
    return nil
end

local mainLogin = Main.OnLogin
function Main:OnLogin()
    mainLogin(self)
    for i = 2, SG.MAX_WINDOWS do
        if SG.db.extraWindows[i - 1] then spawn(i) end
    end
end
