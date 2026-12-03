-- Stormglass: window and bar look, borrowed from Blizzard's own damage
-- meter (Blizzard_DamageMeter) so Stormglass sits in the UI as if it
-- shipped with the game: same header bar, bar atlas, shadow backgrounds,
-- fonts, sizes and header buttons.
--
-- Blizzard's mixins are not reused: they do arithmetic on meter values,
-- which is fine in Blizzard's untainted code but an error in ours when the
-- values are secret. Only the art and layout are.

local _, SG = ...
local S = SG.Secret
local K = {}
SG.Skin = K

K.ART = {
    header = "ui-damagemeters-header-bar",
    background = "damagemeters-background",
    bar = "UI-HUD-CoolDownManager-Bar",
    barBackground = "ui-damagemeters-bar-shadowbg",
    barEdge = "ui-damagemeters-bar-shadowedge",
    collapse = "ui-questtrackerbutton-collapse-all",
    collapsePressed = "ui-questtrackerbutton-collapse-all-pressed",
    expand = "ui-questtrackerbutton-expand-all",
    expandPressed = "ui-questtrackerbutton-expand-all-pressed",
    buttonHighlight = "ui-questtrackerbutton-red-highlight",
    settings = "common-dropdown-a-button-settings-shadowless",
    settingsHover = "common-dropdown-a-button-settings-hover-shadowless",
    settingsPressed = "common-dropdown-a-button-settings-pressed-shadowless",
    settingsOpen = "common-dropdown-a-button-settings-open-shadowless",
    resize = "damagemeters-scalehandle",
    resizeHover = "damagemeters-scalehandle-hover",
    resizePressed = "damagemeters-scalehandle-pressed",
}

K.HEADER_HEIGHT = 32
K.BAR_HEIGHT = 25      -- DAMAGE_METER_DEFAULT_BAR_HEIGHT
K.BAR_SPACING = 4      -- DAMAGE_METER_DEFAULT_BAR_SPACING
K.MIN_SIZE = { 200, 120 }
K.MAX_SIZE = { 600, 400 }
K.DEFAULT_COLOR = { 0.55, 0.55, 0.6 }

function K.ClassColor(class)
    local c = class and class ~= "" and RAID_CLASS_COLORS and RAID_CLASS_COLORS[class]
    if c then return c.r, c.g, c.b end
    return K.DEFAULT_COLOR[1], K.DEFAULT_COLOR[2], K.DEFAULT_COLOR[3]
end

-- "[01:23] " like Blizzard's session timer (SecondsToClock); empty for no time.
function K.Timer(seconds)
    seconds = S.Number(seconds)
    if not seconds or seconds <= 0 then return "" end
    seconds = math.floor(seconds + 0.5)
    if seconds >= 3600 then
        return string.format("[%d:%02d:%02d] ", math.floor(seconds / 3600), math.floor(seconds / 60) % 60, seconds % 60)
    end
    return string.format("[%02d:%02d] ", math.floor(seconds / 60), seconds % 60)
end

-- Header button with the quest tracker's collapse / expand art.
local function minimizeButton(f)
    local b = CreateFrame("Button", nil, f)
    b:SetSize(18, 19)
    b:SetPoint("TOPRIGHT", f.Header, "TOPRIGHT", -3, -5)
    b:SetNormalAtlas(K.ART.collapse)
    b:SetPushedAtlas(K.ART.collapsePressed)
    b:SetHighlightAtlas(K.ART.buttonHighlight, "ADD")
    function b.SetCollapsed(_, collapsed)
        b:SetNormalAtlas(collapsed and K.ART.expand or K.ART.collapse)
        b:SetPushedAtlas(collapsed and K.ART.expandPressed or K.ART.collapsePressed)
    end
    return b
end

-- Header buttons are plain Buttons whose menus are SG.Choice lists, not
-- Blizzard DropdownButtons: Blizzard's menus get Stormglass blocked in
-- Forever's gamepad mode (see Choice.lua).

-- An icon button that swaps atlases for normal / hover / pressed / open,
-- like Blizzard's ButtonStateBehavior.
local function stateButton(parent, w, h, art)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(w, h)
    b.Icon = b:CreateTexture(nil, "ARTWORK")
    b.Icon:SetPoint("CENTER")
    local over, down = false, false
    function b.Paint()
        local state = art.normal
        if down then state = art.pressed
        elseif over then state = art.hover
        elseif b.IsMenuOpen and b.IsMenuOpen() then state = art.open or art.normal end
        b.Icon:SetAtlas(state, true)
    end
    b:SetScript("OnEnter", function() over = true b.Paint() end)
    b:SetScript("OnLeave", function() over, down = false, false b.Paint() end)
    b:SetScript("OnMouseDown", function() down = true b.Paint() end)
    b:SetScript("OnMouseUp", function() down = false b.Paint() end)
    b.Paint()
    return b
end
K.StateButton = stateButton

-- The cog that opens a settings menu, drawn like Blizzard's meter cog.
local function settingsButton(f, anchor)
    local b = stateButton(f, 27, 27, { normal = K.ART.settings, hover = K.ART.settingsHover,
        pressed = K.ART.settingsPressed, open = K.ART.settingsOpen })
    b:SetPoint("RIGHT", anchor, "LEFT", -2, -2)
    return b
end

-- Give a header button a menu. generator(owner, root) as for Blizzard's
-- SetupMenu.
function K.Menu(button, generator, anchor)
    SG.Choice.Attach(button, generator, anchor)
end

-- A meter-style window: header bar with timer, title area, cog and
-- minimize button; a body with the meter background; optional resize
-- handle. cfg holds point / width / height / locked / collapsed.
function K.Window(name, cfg, opts)
    opts = opts or {}
    local f = CreateFrame("Frame", name, UIParent)
    f:SetSize(cfg.width, cfg.height)
    f:SetClampedToScreen(true)
    f:SetMovable(true)
    f:SetResizable(true)
    f.minHeight = opts.minHeight or K.MIN_SIZE[2]
    f:SetResizeBounds(K.MIN_SIZE[1], f.minHeight, K.MAX_SIZE[1], K.MAX_SIZE[2])
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", function() if not cfg.locked or SG.editMode then f:StartMoving() end end)
    f:SetScript("OnDragStop", function()
        f:StopMovingOrSizing()
        local p, _, rp, x, y = f:GetPoint(1)
        cfg.point = { p, "UIParent", rp, x, y }
    end)

    f.Header = f:CreateTexture(nil, "BACKGROUND")
    f.Header:SetAtlas(K.ART.header)
    f.Header:SetHeight(K.HEADER_HEIGHT)
    f.Header:SetPoint("TOPLEFT")
    f.Header:SetPoint("TOPRIGHT")

    f.Timer = f:CreateFontString(nil, "OVERLAY", "GameFontNormalMed1")
    f.Timer:SetJustifyH("LEFT")
    f.Timer:SetPoint("TOPLEFT", f.Header, "TOPLEFT", 1, -9)

    f.Minimize = minimizeButton(f)
    f.Minimize:SetScript("OnClick", function()
        cfg.collapsed = not cfg.collapsed
        K.ApplyCollapsed(f, cfg)
    end)
    f.Settings = settingsButton(f, f.Minimize)

    -- Body: everything that hides when the window is collapsed.
    f.Body = CreateFrame("Frame", nil, f)
    f.Body:SetAllPoints()
    f.Body.Background = f.Body:CreateTexture(nil, "BACKGROUND")
    f.Body.Background:SetAtlas(K.ART.background)
    f.Body.Background:SetPoint("TOPLEFT", f.Header, "BOTTOMLEFT")
    f.Body.Background:SetPoint("BOTTOMRIGHT")
    f.Body.Background:SetAlpha(cfg.backgroundAlpha or 0.6)
    f.Body.Empty = f.Body:CreateFontString(nil, "OVERLAY", "GameFontNormalMed1")
    f.Body.Empty:SetPoint("TOPLEFT", f.Header, "BOTTOMLEFT", 20, 0)
    f.Body.Empty:SetPoint("BOTTOMRIGHT", -20, 0)

    if opts.resizable ~= false then
        local r = CreateFrame("Button", nil, f.Body)
        r:SetSize(60, 60)
        r:SetPoint("BOTTOMRIGHT", 9, -8)
        r:SetNormalAtlas(K.ART.resize)
        r:SetHighlightAtlas(K.ART.resizeHover)
        r:SetPushedAtlas(K.ART.resizePressed)
        r:SetAlpha(0)
        r:SetScript("OnEnter", function() r:SetAlpha(1) end)
        r:SetScript("OnLeave", function() if not SG.editMode then r:SetAlpha(0) end end)
        r:SetScript("OnMouseDown", function()
            if not cfg.locked or SG.editMode then f:StartSizing("BOTTOMRIGHT") end
        end)
        r:SetScript("OnMouseUp", function()
            f:StopMovingOrSizing()
            cfg.width, cfg.height = math.floor(f:GetWidth() + 0.5), math.floor(f:GetHeight() + 0.5)
            -- Sizing can re-anchor the frame; save where it ended up.
            local p, _, rp, x, y = f:GetPoint(1)
            cfg.point = { p, "UIParent", rp, x, y }
            if f.OnResized then f.OnResized(f) end
        end)
        f.Resize = r
    end

    f.bars = {}
    K.ApplyPosition(f, cfg)
    K.ApplyCollapsed(f, cfg)
    return f
end

function K.ApplyPosition(f, cfg)
    f:ClearAllPoints()
    local p = cfg.point
    f:SetPoint(p[1], UIParent, p[3], p[4], p[5])
    f:SetSize(cfg.width, cfg.collapsed and K.HEADER_HEIGHT or cfg.height)
    f:SetScale(cfg.scale or 1)
end

-- Collapsed: only the header remains, and only it takes the mouse.
function K.ApplyCollapsed(f, cfg)
    local minH = cfg.collapsed and K.HEADER_HEIGHT or f.minHeight
    f:SetResizeBounds(K.MIN_SIZE[1], minH, K.MAX_SIZE[1], K.MAX_SIZE[2])
    f:SetHeight(cfg.collapsed and K.HEADER_HEIGHT or cfg.height)
    f.Body:SetShown(not cfg.collapsed)
    f.Minimize:SetCollapsed(cfg.collapsed)
end

-- How many bars fit in the body.
function K.BarCapacity(f)
    local h = f:GetHeight() - K.HEADER_HEIGHT - (tonumber(f.footerHeight) or 0)
    return math.max(1, math.floor((h + K.BAR_SPACING) / (K.BAR_HEIGHT + K.BAR_SPACING)))
end

-- One bar, laid out like DamageMeterEntryTemplate's default style.
function K.NewBar(f, i)
    local b = CreateFrame("Button", nil, f.Body)
    b:SetHeight(K.BAR_HEIGHT)
    b:SetPoint("TOPLEFT", f.Header, "BOTTOMLEFT", 2, -((i - 1) * (K.BAR_HEIGHT + K.BAR_SPACING)))
    b:SetPoint("RIGHT", f.Body, "RIGHT", 0, 0)

    -- Class / spec / spell icon on the left, like Blizzard's bars.
    b.Icon = b:CreateTexture(nil, "ARTWORK")
    b.Icon:SetSize(K.BAR_HEIGHT, K.BAR_HEIGHT)
    b.Icon:SetPoint("LEFT")
    b.Icon:SetTexCoord(0.0625, 0.9, 0.0626, 0.9)

    local sb = CreateFrame("StatusBar", nil, b)
    sb:SetPoint("LEFT", b.Icon, "RIGHT", 0, 0)
    sb:SetPoint("TOP", 0, -1)
    sb:SetPoint("BOTTOMRIGHT", -4, 1)
    local fill = sb:CreateTexture(nil, "ARTWORK")
    fill:SetAtlas(K.ART.bar)
    sb:SetStatusBarTexture(fill)
    sb.Fill = fill

    local bg = sb:CreateTexture(nil, "BACKGROUND")
    bg:SetAtlas(K.ART.barBackground)
    bg:SetPoint("TOPLEFT", -2, 2)
    bg:SetPoint("BOTTOMRIGHT", 2, -2)
    local edge = sb:CreateTexture(nil, "OVERLAY")
    edge:SetAtlas(K.ART.barEdge)
    edge:SetPoint("TOPLEFT", -2, 2)
    edge:SetPoint("BOTTOMRIGHT", 2, -2)

    -- Aggro glow, the raid frames' own art; shown by the window when the
    -- player has aggro.
    b.Aggro = sb:CreateTexture(nil, "OVERLAY", nil, 7)
    b.Aggro:SetAtlas("RaidFrame-AgroFrame")
    b.Aggro:SetPoint("TOPLEFT", b.Icon, "TOPLEFT", -2, 2)
    b.Aggro:SetPoint("BOTTOMRIGHT", sb, "BOTTOMRIGHT", 2, -2)
    b.Aggro:SetBlendMode("ADD")
    b.Aggro:Hide()

    b.Value = sb:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
    b.Value:SetJustifyH("RIGHT")
    b.Value:SetPoint("RIGHT", -3, 0)
    b.Name = sb:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
    b.Name:SetJustifyH("LEFT")
    b.Name:SetWordWrap(false)
    b.Name:SetPoint("LEFT", 2, 0)
    b.Name:SetPoint("RIGHT", b.Value, "LEFT", -25, 0)

    b.StatusBar = sb
    b:Hide()
    f.bars[i] = b
    if f.OnBarCreated then f.OnBarCreated(f, b) end
    return b
end

function K.Bar(f, i)
    return f.bars[i] or K.NewBar(f, i)
end

-- The bar's icon: a texture (spec or spell icon, may be secret), else the
-- class icon, else none. Same order as Blizzard's meter.
local function setIcon(b, row)
    if row.keepIcon then return end
    local icon = row.icon
    if S.IsSecret(icon) or (icon and icon ~= 0) then
        b.Icon:SetTexture(icon)
        b.Icon:SetTexCoord(0.0625, 0.9, 0.0626, 0.9)
        b.Icon:Show()
    elseif row.class and row.class ~= "" and GetClassAtlas then
        b.Icon:SetAtlas(GetClassAtlas(row.class))
        b.Icon:SetTexCoord(0, 1, 0, 1)
        b.Icon:Show()
    else
        b.Icon:SetTexture(nil)
        b.Icon:Show()   -- keep the space so bars line up
    end
end

-- Fill a bar. Any of amount / perSecond / max / name / icon may be secret.
-- row: { rank, name, class, icon, amount, max, perSecond, percent, text }.
-- The value reads "amount (perSecond)" and, when known, " percent%";
-- per-second modes put their per-second number in amount and the total in
-- perSecond, like Blizzard's DPS view.
function K.SetBar(b, row)
    setIcon(b, row)
    local sb = b.StatusBar
    sb:SetMinMaxValues(0, S.Or(row.max, 1))
    sb:SetValue(S.Or(row.amount, 0))
    if row.color then
        sb.Fill:SetVertexColor(row.color[1], row.color[2], row.color[3])
    else
        sb.Fill:SetVertexColor(K.ClassColor(row.class))
    end
    if row.rank then
        b.Name:SetFormattedText("%d. %s", row.rank, S.Or(row.name, "?"))
    else
        b.Name:SetText(S.Or(row.name, "?"))
    end
    if row.text then
        b.Value:SetText(row.text)
    elseif S.Present(row.pct) then
        -- a percentage that may be secret
        if S.IsSecret(row.pct) then
            b.Value:SetFormattedText("%s%%", S.Abbrev(row.pct))
        else
            b.Value:SetText(string.format("%.0f%%", row.pct))
        end
    elseif S.Present(row.perSecond) and row.percent then
        b.Value:SetFormattedText("%s (%s) %d%%", S.Abbrev(row.amount), S.Abbrev(row.perSecond), row.percent)
    elseif S.Present(row.perSecond) then
        b.Value:SetFormattedText("%s (%s)", S.Abbrev(row.amount), S.Abbrev(row.perSecond))
    else
        b.Value:SetText(S.Abbrev(row.amount))
    end
    b:Show()
end

-- Draw rows into the window's bars, hiding the rest.
function K.Fill(f, rows, emptyText)
    local n = K.BarCapacity(f)
    for i = 1, math.max(n, #f.bars) do
        local row = i <= n and rows[i]
        if row then
            local b = K.Bar(f, i)
            b.row = row
            K.SetBar(b, row)
        elseif f.bars[i] then
            f.bars[i].row = nil
            f.bars[i]:Hide()
        end
    end
    f.Body.Empty:SetText(#rows == 0 and (emptyText or "") or "")
end
