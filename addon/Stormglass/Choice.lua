-- Stormglass: dropdown lists that are safe in Forever's gamepad mode.
--
-- Ported from DeckHand's Choice.lua. Blizzard's menu system can't be opened
-- from add-on code in Forever's gamepad mode: the menu sets up gamepad
-- bindings, which then run tainted and get Blizzard's own crossbar blocked
-- (SetPreferredGamepadInteractTarget), showing "Stormglass has been blocked
-- from an action only available to the Blizzard UI". These lists look like
-- Blizzard's (same list background, radio and arrow art) but are Stormglass's
-- own frames, opened as gamepad popups through the taint-safe
-- FrameControlsManager entry point, so the D-pad goes straight into them
-- and B closes them.
--
-- Menus are described with the same calls as Blizzard's (root:CreateRadio /
-- CreateButton / CreateCheckbox / CreateTitle / CreateDivider).

local _, SG = ...
local C = {}
SG.Choice = C

local ROWS = 14
local ROW_H = 20
local REFRESH = 2   -- MenuResponse.Refresh: keep the list open

-- --------------------------------------------------------------------------
-- Recording a menu description
-- --------------------------------------------------------------------------

local Desc = {}
Desc.__index = Desc

local function newDesc() return setmetatable({ items = {} }, Desc) end

function Desc:CreateRadio(text, isSelected, setSelected, data)
    local item = { kind = "radio", text = text, isSelected = isSelected, setSelected = setSelected, data = data }
    self.items[#self.items + 1] = item
    return item
end

function Desc:CreateButton(text, onClick)
    local item = newDesc()
    item.kind, item.text, item.onClick = "button", text, onClick
    self.items[#self.items + 1] = item
    return item
end

-- A tick box that keeps the list open (any number can be ticked).
function Desc:CreateCheckbox(text, isSelected, setSelected, data)
    local item = { kind = "check", text = text, isSelected = isSelected, setSelected = setSelected, data = data }
    self.items[#self.items + 1] = item
    return item
end

function Desc:CreateTitle(text)
    self.items[#self.items + 1] = { kind = "title", text = text }
end

-- Blizzard's menus draw a line; a short list reads fine without one.
function Desc:CreateDivider() end

local function selectedText(desc)
    for _, item in ipairs(desc.items) do
        if item.kind == "radio" and item.isSelected(item.data) then return item.text end
        if item.kind == "button" then
            local t = selectedText(item)
            if t then return t end
        end
    end
end

-- --------------------------------------------------------------------------
-- The list popup (one, shared)
-- --------------------------------------------------------------------------

-- The list is a popup to gamepad navigation, like Blizzard's menus: the
-- D-pad stays inside it while it's open. Blizzard wraps these calls in a
-- taint barrier for callers like this.
local function popupFocus(frame, shown)
    local manager = GamepadMode and GamepadMode.FrameControlsManager -- sg:forever-only
    if not manager then return end
    if shown then
        manager:HandlePopupShown(frame) -- sg:forever-only
    else
        manager:HandlePopupHide(frame) -- sg:forever-only
    end
end

local function buildList()
    local p = CreateFrame("Frame", "StormglassChoiceList", UIParent)
    p:SetFrameStrata("FULLSCREEN_DIALOG")
    p:SetClampedToScreen(true)
    p:EnableMouse(true)
    p:Hide()
    p.bg = p:CreateTexture(nil, "BACKGROUND")
    p.bg:SetAtlas("common-dropdown-bg")
    p.bg:SetPoint("TOPLEFT", -10, 3)
    p.bg:SetPoint("BOTTOMRIGHT", 10, -3)
    p.bg:SetAlpha(0.925)
    -- B closes the list: gamepad navigation asks the focused frame's
    -- SmartNavigationCloseHandler first. (A visible close button would be
    -- where the D-pad starts.)
    p.SmartNavigationCloseHandler = function()
        C:Close()
        return true
    end
    p.rows = {}
    for i = 1, ROWS do
        local r = CreateFrame("Button", "StormglassChoiceRow" .. i, p)
        r:SetHeight(ROW_H)
        r:SetPoint("TOPLEFT", 4, -6 - (i - 1) * ROW_H)
        r:SetPoint("TOPRIGHT", -4, -6 - (i - 1) * ROW_H)
        -- Blizzard's menu row highlight: an additive glow behind the text,
        -- shown while the row is hovered or selected with the D-pad.
        r.hl = r:CreateTexture(nil, "BACKGROUND")
        r.hl:SetAllPoints()
        r.hl:SetTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight")
        r.hl:SetBlendMode("ADD")
        r.hl:Hide()
        r:SetScript("OnEnter", function(row) row.hl:SetShown(row:IsEnabled()) end)
        r:SetScript("OnLeave", function(row) row.hl:Hide() end)
        r.radio = r:CreateTexture(nil, "ARTWORK")
        r.radio:SetAtlas("common-dropdown-tickradial", true)
        r.radio:SetPoint("LEFT", 0, 0)
        r.check = r:CreateTexture(nil, "OVERLAY")
        r.check:SetAtlas("common-dropdown-icon-radialtick-yellow", true)
        r.check:SetPoint("CENTER", r.radio, "CENTER")
        r.square = r:CreateTexture(nil, "ARTWORK")
        r.square:SetAtlas("common-dropdown-ticksquare", true)
        r.square:SetPoint("LEFT", 0, 0)
        r.tick = r:CreateTexture(nil, "OVERLAY")
        r.tick:SetAtlas("common-dropdown-icon-checkmark-yellow", true)
        r.tick:SetPoint("CENTER", r.square, "CENTER", 2, 1)
        r.arrow = r:CreateTexture(nil, "ARTWORK")
        r.arrow:SetAtlas("common-dropdown-icon-next", true)
        r.arrow:SetPoint("RIGHT", -2, 0)
        r.text = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        r.text:SetPoint("LEFT", 20, 0)
        r.text:SetPoint("RIGHT", -16, 0)
        r.text:SetJustifyH("LEFT")
        r.text:SetWordWrap(false)
        r:SetScript("OnClick", function(row) C:Activate(row.item) end)
        p.rows[i] = r
    end
    p:HookScript("OnHide", function(frame)
        popupFocus(frame, false)
        if not C.reopening then C.owner, C.stack = nil, nil end
    end)
    C.list = p
    return p
end

-- Rows for the current level: "Back" in submenus, then items, paged.
local function rowsFor(desc, page, nested)
    local items = {}
    if nested then items[1] = { kind = "back", text = "Back" } end
    for _, item in ipairs(desc.items) do items[#items + 1] = item end
    local per = ROWS
    if #items > ROWS then per = ROWS - 2 end
    local pages = math.max(1, math.ceil(#items / per))
    page = math.max(1, math.min(pages, page))
    local out = {}
    if pages > 1 and page > 1 then out[#out + 1] = { kind = "page", text = "Previous", delta = -1 } end
    for i = (page - 1) * per + 1, math.min(#items, page * per) do out[#out + 1] = items[i] end
    if pages > 1 and page < pages then out[#out + 1] = { kind = "page", text = "More", delta = 1 } end
    return out, page
end

function C:Draw()
    local p, level = self.list, self.stack[#self.stack]
    local rows
    rows, level.page = rowsFor(level.desc, level.page or 1, #self.stack > 1)
    for i, r in ipairs(p.rows) do
        local item = rows[i]
        r.item = item
        r.hl:Hide()
        r:SetShown(item ~= nil)
        if item then
            local isRadio = item.kind == "radio"
            r.radio:SetShown(isRadio)
            r.check:SetShown(isRadio and item.isSelected(item.data) and true or false)
            local isCheck = item.kind == "check"
            r.square:SetShown(isCheck)
            r.tick:SetShown(isCheck and item.isSelected(item.data) and true or false)
            r.arrow:SetShown(item.kind == "button" and #item.items > 0)
            r.text:SetFontObject(item.kind == "title" and "GameFontNormalSmall" or "GameFontHighlightSmall")
            local text = item.text
            if item.kind == "back" or (item.kind == "page" and item.delta < 0) then text = "< " .. text end
            if item.kind == "page" and item.delta > 0 then text = text .. " >" end
            r.text:SetText(text)
            r:SetEnabled(item.kind ~= "title")
        end
    end
    p:SetSize(math.max(self.owner:GetWidth(), 180), 12 + #rows * ROW_H)
end

-- Show (or re-show) the list so gamepad focus lands on its first row.
function C:Present()
    local p = self.list
    if p:IsShown() then
        self.reopening = true
        p:Hide()
        self.reopening = nil
    end
    self:Draw()
    p:ClearAllPoints()
    p:SetPoint("TOPLEFT", self.owner.menuAnchor or self.owner, "BOTTOMLEFT", 0, -2)
    p:Show()
    popupFocus(p, true)
end

function C:Open(owner)
    if not self.list then buildList() end
    if self.owner == owner and self.list:IsShown() then
        self:Close()
        return
    end
    local root = newDesc()
    if owner.menuGen then owner.menuGen(owner, root) end
    self.owner = owner
    self.stack = { { desc = root, page = 1 } }
    self:Present()
end

function C:Close()
    if self.list and self.list:IsShown() then self.list:Hide() end
    self.owner, self.stack = nil, nil
end

function C:IsOpen()
    return self.list ~= nil and self.list:IsShown()
end

function C:Activate(item)
    if not item or not self.stack then return end
    local owner = self.owner
    if item.kind == "back" then
        table.remove(self.stack)
        self:Present()
    elseif item.kind == "page" then
        local level = self.stack[#self.stack]
        level.page = level.page + item.delta
        self:Present()
    elseif item.kind == "button" and #item.items > 0 then
        self.stack[#self.stack + 1] = { desc = item, page = 1 }
        self:Present()
    elseif item.kind == "button" then
        self:Close()
        if item.onClick then item.onClick() end
        owner:GenerateMenu()
    elseif item.kind == "check" then
        item.setSelected(item.data)
        owner:GenerateMenu()
        self:Draw()
    elseif item.kind == "radio" then
        local response = item.setSelected(item.data)
        if response == REFRESH then
            owner:GenerateMenu()
            self:Draw()
        else
            self:Close()
            owner:GenerateMenu()
        end
    end
end

-- --------------------------------------------------------------------------
-- Turning any button into a menu button
-- --------------------------------------------------------------------------

-- generator(owner, root) builds the menu each time it opens. anchor is the
-- frame the list hangs under (defaults to the button).
function C.Attach(button, generator, anchor)
    button.menuGen = generator
    button.menuAnchor = anchor
    function button.GenerateMenu() end
    function button.IsMenuOpen() return C.owner == button and C:IsOpen() end
    button:SetScript("OnClick", function(b) C:Open(b) end)
end
