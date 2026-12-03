-- Stormglass: taking part in Edit Mode.
--
-- While Edit Mode is open, both windows show sample bars (like Blizzard's
-- meter does) and get Blizzard's own blue selection frame, so they can be
-- found and dragged even when locked or out of combat. Clicking one turns
-- it yellow like a selected Blizzard frame; the corner handle still
-- resizes. Positions are Stormglass's own, not part of Edit Mode layouts.
--
-- Blizzard's selection mixin calls into EditModeManagerFrame when clicked
-- or dragged; those scripts are replaced so Stormglass never touches the
-- Edit Mode manager.

local _, SG = ...
local E = {}
SG:RegisterModule("EditMode", E)

E.targets = {}

local function makeSelection(f, label)
    local ok, s = pcall(CreateFrame, "Frame", nil, f, "EditModeSystemSelectionTemplate")
    if not ok or not s then
        s = CreateFrame("Frame", nil, f)
        s.tint = s:CreateTexture(nil, "OVERLAY")
        s.tint:SetAllPoints()
        s.tint:SetColorTexture(0.25, 0.55, 1, 0.25)
        function s.ShowHighlighted() s.tint:SetColorTexture(0.25, 0.55, 1, 0.25) s:Show() end
        function s.ShowSelected() s.tint:SetColorTexture(1, 0.8, 0.2, 0.25) s:Show() end
    end
    s:SetAllPoints()
    s.system = { GetSystemName = function() return label end }
    s:EnableMouse(true)
    s:RegisterForDrag("LeftButton")
    s:SetScript("OnMouseDown", function() E:Select(s) end)
    s:SetScript("OnDragStart", function() f:StartMoving() end)
    s:SetScript("OnDragStop", function()
        local stop = f:GetScript("OnDragStop")
        if stop then stop(f) else f:StopMovingOrSizing() end
    end)
    s:Hide()
    return s
end

function E:Add(module, label)
    local f = module.frame
    if not f then return end
    self.targets[#self.targets + 1] = { module = module, frame = f, selection = makeSelection(f, label) }
end

function E:Select(selection)
    for _, t in ipairs(self.targets) do
        if t.selection == selection then t.selection:ShowSelected() else t.selection:ShowHighlighted() end
    end
end

function E:Enter()
    SG.editMode = true
    for _, t in ipairs(self.targets) do
        t.module:SetPreview(true)
        if t.frame:IsShown() then
            t.selection:ShowHighlighted()
            -- Keep the resize corner above the selection frame.
            if t.frame.Resize then
                t.frame.Resize:SetFrameStrata("HIGH")
                t.frame.Resize:SetAlpha(1)
            end
        end
    end
end

function E:Exit()
    SG.editMode = false
    for _, t in ipairs(self.targets) do
        t.selection:Hide()
        if t.frame.Resize then
            t.frame.Resize:SetFrameStrata(t.frame:GetFrameStrata())
            t.frame.Resize:SetAlpha(0)
        end
        t.module:SetPreview(false)
    end
end

function E:OnLogin()
    self:Add(SG.Window, "Stormglass Meter")
    self:Add(SG.Threat, "Stormglass Threat")
    if EventRegistry then
        EventRegistry:RegisterCallback("EditMode.Enter", self.Enter, self)
        EventRegistry:RegisterCallback("EditMode.Exit", self.Exit, self)
    end
end
