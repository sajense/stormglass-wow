-- Stormglass: the scorecard after a fight.
--
-- Built from a saved fight (plain numbers), so it can say *why*, not just
-- who: deaths, avoidable damage and what caused it, interrupts and
-- dispels, and how this pull compares with the last one on the same boss.

local _, SG = ...
local S = SG.Secret
local I = {}
SG:RegisterModule("Insights", I)

local function byName(mode)
    local t = {}
    for _, src in ipairs(mode and mode.sources or {}) do t[src.name] = src end
    return t
end

-- Deaths: one row per death, so count rows rather than read amounts.
local function deathCounts(mode)
    local t = {}
    for _, src in ipairs(mode and mode.sources or {}) do t[src.name] = (t[src.name] or 0) + 1 end
    return t
end

local function topSpell(src)
    local sp = src and src.spells and src.spells[1]
    if not sp then return nil end
    local info = sp.spellID and C_Spell and C_Spell.GetSpellInfo(sp.spellID)
    return (info and info.name) or sp.creature
end

-- Pure: fight (and optional previous fight) -> scorecard table.
function I.Build(fight, previous)
    if not fight then return nil end
    local m = fight.modes
    local card = { label = fight.label, duration = fight.duration, success = fight.success, players = {} }

    local damage, avoid = byName(m.DamageDone), byName(m.AvoidableDamageTaken)
    local interrupts, dispels, deaths = byName(m.Interrupts), byName(m.Dispels), deathCounts(m.Deaths)
    local names = {}
    for _, t in ipairs({ damage, byName(m.HealingDone), avoid, interrupts, dispels, deaths }) do
        for name in pairs(t) do names[name] = true end
    end
    for name in pairs(names) do
        local a = avoid[name]
        card.players[#card.players + 1] = {
            name = name,
            class = (damage[name] or a or {}).class,
            damage = damage[name] and damage[name].amount or 0,
            avoidable = a and a.amount or 0,
            avoidableTop = topSpell(a),
            interrupts = interrupts[name] and interrupts[name].amount or 0,
            dispels = dispels[name] and dispels[name].amount or 0,
            deaths = deaths[name] or 0,
        }
    end
    -- Most avoidable damage first: that's what the group should look at.
    table.sort(card.players, function(a, b)
        if a.avoidable ~= b.avoidable then return a.avoidable > b.avoidable end
        return a.name < b.name
    end)

    if previous then
        local me
        for _, src in ipairs(m.DamageDone and m.DamageDone.sources or {}) do
            if src.isPlayer then me = src end
        end
        local before
        for _, src in ipairs(previous.modes.DamageDone and previous.modes.DamageDone.sources or {}) do
            if src.isPlayer then before = src end
        end
        local function dps(src, f)
            if not src then return nil end
            local d = f.duration
            return src.perSecond or (d and d > 0 and src.amount / d) or nil
        end
        local now, was = dps(me, fight), dps(before, previous)
        if now and was and was > 0 then
            card.compare = { dps = now, previousDps = was, change = (now - was) / was * 100 }
        end
    end
    return card
end

-- Short text version (chat / tests).
function I.Lines(card)
    if not card then return { "No fight recorded yet." } end
    local lines = {}
    lines[1] = string.format("%s%s - %ds", card.label or "Fight",
        card.success == true and " (kill)" or card.success == false and " (wipe)" or "",
        math.floor((card.duration or 0) + 0.5))
    if card.compare then
        lines[#lines + 1] = string.format("Your DPS %s vs last pull: %+.0f%%",
            S.Abbrev(card.compare.dps), card.compare.change)
    end
    for _, p in ipairs(card.players) do
        local bits = {}
        if p.deaths > 0 then bits[#bits + 1] = p.deaths .. " death" .. (p.deaths > 1 and "s" or "") end
        if p.avoidable > 0 then
            bits[#bits + 1] = S.Abbrev(p.avoidable) .. " avoidable"
                .. (p.avoidableTop and (" (" .. p.avoidableTop .. ")") or "")
        end
        if p.interrupts > 0 then bits[#bits + 1] = p.interrupts .. " kicks" end
        if p.dispels > 0 then bits[#bits + 1] = p.dispels .. " dispels" end
        if #bits > 0 then lines[#lines + 1] = p.name .. ": " .. table.concat(bits, ", ") end
    end
    return lines
end

function I:Report(fight)
    fight = fight or SG.History:Latest()
    local card = I.Build(fight, SG.History:Previous(fight))
    for _, line in ipairs(I.Lines(card)) do SG:Print("%s", line) end
end

function I:OnLogin()
    SG.History:OnChange(function(fight)
        if fight and fight.isBoss and SG.db.insights.showAfterBoss then
            I:Report(fight)
        end
    end)
end
