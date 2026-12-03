-- Headless tests for Stormglass. Run from the repo root:
--   lua addon/tests/run.lua
-- Written for Lua 5.1 (what WoW embeds); also runs on 5.3.

package.path = "addon/tests/?.lua;" .. package.path
local wow = require("wow_mock")

local ADDON_DIR = "addon/Stormglass/"

local function tocFiles()
    local files = {}
    for line in io.lines(ADDON_DIR .. "Stormglass.toc") do
        if line:match("%.lua%s*$") and not line:match("^#") then
            files[#files + 1] = line:gsub("%s+$", "")
        end
    end
    return files
end

-- Load the add-on fresh, as a new game session would. savedDB simulates
-- SavedVariables carried over from a previous session.
local function boot(savedDB, beforeLogin, charDB)
    wow.reset()
    wow.install(_G)
    if beforeLogin then beforeLogin() end
    _G.StormglassCharDB = charDB
    _G.StormglassDB = savedDB
    _G.Stormglass = nil
    _G.SLASH_STORMGLASS1, _G.SLASH_STORMGLASS2 = nil, nil
    local ns = {}
    for _, file in ipairs(tocFiles()) do
        local chunk = assert(loadfile(ADDON_DIR .. file))
        chunk("Stormglass", ns)
    end
    wow.fire("ADDON_LOADED", "Stormglass")
    wow.fire("PLAYER_LOGIN")
    return ns
end

local function slash(msg) _G.SlashCmdList.STORMGLASS(msg) end
local function window() return _G.StormglassWindow end
local function threatFrame() return _G.StormglassThreat end

local function sampleFight(id)
    wow.addSession(id, 100, {
        DamageDone = {
            { name = "Me", guid = "P-1", amount = 30000, isPlayer = true,
              spells = { { spellID = 1, amount = 20000 }, { spellID = 2, amount = 10000 } } },
            { name = "Bob", guid = "P-2", amount = 50000, class = "MAGE" },
        },
        AvoidableDamageTaken = {
            { name = "Bob", guid = "P-2", amount = 9000,
              spells = { { spellID = 77, amount = 9000, avoidable = true } } },
            { name = "Me", guid = "P-1", amount = 1000 },
        },
        Interrupts = { { name = "Me", guid = "P-1", amount = 3 } },
        Deaths = { { name = "Bob", guid = "P-2", amount = 1 } },
    })
end

local tests = {}

-- Threat events only set a flag; the update runs on the next tick.
local function fireThreat(event, ...)
    wow.fire(event, ...)
    wow.tick(_G.Stormglass.Threat.driver, 1)
end

local function meter(SG) return SG.Window.frame end
local function bar(SG, i) return meter(SG).bars[i] end
local function text(fs) return wow.reveal(fs.text) end

tests["loads with defaults and registers slash commands"] = function()
    boot()
    assert(_G.StormglassDB.window.mode == "DamageDone")
    assert(_G.StormglassDB.history.keep == 30)
    assert(_G.StormglassCharDB.fights, "fights saved per character")
    assert(_G.SLASH_STORMGLASS2 == "/storm")
    assert(window() and window().shown)
end

tests["old saved settings are migrated"] = function()
    boot({ window = { bars = 8, barHeight = 18, mode = "Dps" } })
    local w = _G.StormglassDB.window
    assert(w.bars == nil and w.barHeight == nil)
    assert(w.mode == "Dps" and w.height == 200)
end

tests["live meter in combat draws secret values in server order"] = function()
    local SG = boot()
    wow.combat = true
    wow.setLive("Current", "DamageDone", {
        { name = "Low", amount = 10 }, { name = "High", amount = 99 },
    }, true)
    SG.Window:Refresh()
    assert(text(bar(SG, 1).Name) == "1. Low", "server order kept: " .. tostring(text(bar(SG, 1).Name)))
    assert(wow.isSecret(bar(SG, 1).Name.text), "secret name stays secret")
    assert(wow.isSecret(bar(SG, 1).StatusBar.value), "bar value passed through as secret")
    assert(wow.isSecret(bar(SG, 1).StatusBar.max), "max passed through as secret")
    assert(wow.isSecret(bar(SG, 1).Value.text), "value text from secret numbers")
    assert(not bar(SG, 3) or not bar(SG, 3).shown)
end

tests["live meter out of combat is sorted, with per-second"] = function()
    local SG = boot()
    wow.setLive("Current", "DamageDone", {
        { name = "Low", amount = 10 }, { name = "High", amount = 990 },
    }, false)
    SG.Window:Refresh()
    assert(text(bar(SG, 1).Name) == "1. Low", "live keeps server order even out of combat")
    assert(text(bar(SG, 1).Value) == "10 (1)", text(bar(SG, 1).Value))
    wow.setLive("Current", "DamageDone", { { name = "Agas", amount = 33625 } }, false)
    SG.Window:Refresh()
    assert(text(bar(SG, 1).Value) == "33,625 (3,363)" or text(bar(SG, 1).Value) == "33,625 (3362.5)",
        "formatted like Blizzard's meter: " .. text(bar(SG, 1).Value))
    SG.db.window.mode = "Dps"
    wow.setLive("Current", "Dps", { { name = "High", amount = 990 }, { name = "Low", amount = 10 } }, false)
    SG.Window:Refresh()
    assert(text(bar(SG, 1).Value) == "99 (990)", "DPS first: " .. text(bar(SG, 1).Value))
    assert(bar(SG, 2).StatusBar.max == 99, "per-second bars scale to the top per-second")
end

tests["counts show no per-second"] = function()
    local SG = boot()
    SG.db.window.mode = "Interrupts"
    wow.setLive("Current", "Interrupts", { { name = "Kicker", amount = 4 } }, false)
    SG.Window:Refresh()
    assert(text(bar(SG, 1).Value) == "4")
end

tests["your bar is pinned when you are below the fold"] = function()
    local SG = boot()
    local rows = {}
    for i = 1, 9 do rows[i] = { name = "P" .. i, amount = 100 - i } end
    rows[9].isPlayer = true
    rows[9].name = "Me"
    wow.setLive("Current", "DamageDone", rows, true)
    wow.combat = true
    SG.Window:Refresh()
    local cap = SG.Skin.BarCapacity(meter(SG))
    assert(cap == 4, "200px window holds 4 bars above the threat bar, got " .. cap)
    assert(text(bar(SG, 4).Name) == "9. Me", text(bar(SG, 4).Name))
end

tests["resizing changes how many bars show"] = function()
    local SG = boot()
    local rows = {}
    for i = 1, 9 do rows[i] = { name = "P" .. i, amount = 100 - i } end
    wow.setLive("Current", "DamageDone", rows, false)
    meter(SG):SetHeight(330)
    SG.Window:Refresh()
    assert(bar(SG, 9).shown, "330px fits 9 bars and the threat bar")
end

tests["header shows mode, view and timer"] = function()
    local SG = boot()
    wow.meter.duration = 7480
    SG.Window:Refresh()
    local f = meter(SG)
    assert(f.Timer.text == "", "no live timer out of combat (the server session spans the login)")
    wow.meter.duration = 83
    wow.combat = true
    SG.Window:Refresh()
    assert(f.Timer.text == "[01:23] ", f.Timer.text)
    wow.combat = false
    assert(f.Mode.TypeName.text == "Damage Done")
    _G.DAMAGE_METER_TYPE_DAMAGE_DONE = "Schaden"
    SG.Window:Refresh()
    assert(f.Mode.TypeName.text == "Schaden", "uses the game's localized label")
    _G.DAMAGE_METER_TYPE_DAMAGE_DONE = nil
end

tests["mode and session menus"] = function()
    local SG = boot()
    local f = meter(SG)
    local root = wow.menu(f.Mode)
    assert(#root.items == 4, "Blizzard's three categories plus Threat")
    local healing = root.items[2]
    assert(healing.text == "Healing" and healing.items[2].text == "HPS")
    healing.items[2].pick()
    assert(SG.db.window.mode == "Hps")

    SG.History:Add({ label = "Boss", duration = 65, success = true, modes = {} })
    local sessions = wow.menu(f.Session)
    assert(sessions.items[1].text:find("Boss %[01:05%]") and sessions.items[1].text:find("kill"))
    sessions.items[1].pick()
    assert(SG.Window.view == SG.History:Latest())
    assert(f.Session.SessionName.text == "#1", "small button shows the fight number")
    sessions = wow.menu(f.Session)
    sessions.items[4].pick()
    assert(SG.Window.view == "Overall")
end

tests["settings cog locks both windows"] = function()
    local SG = boot()
    local root = wow.menu(meter(SG).Settings)
    root.items[2].pick()
    assert(SG.db.window.locked and SG.db.threat.locked)
end

tests["fight is saved when combat ends"] = function()
    local SG = boot()
    sampleFight(5)
    wow.fire("PLAYER_REGEN_ENABLED")
    local f = SG.History:Latest()
    assert(f and f.label == "Testing Grounds" and not f.isBoss)
    assert(f.modes.DamageDone.sources[1].name == "Bob", "sources sorted by amount")
    local me = f.modes.DamageDone.sources[2]
    assert(me.spells and #me.spells == 2 and me.spells[1].amount == 20000)
    wow.fire("PLAYER_REGEN_ENABLED")
    assert(#SG.History:Fights() == 1, "same session not saved twice")
end

tests["dying mid-boss waits for the boss to end"] = function()
    local SG = boot()
    wow.fire("ENCOUNTER_START", 601, "Big Boss", 1)
    sampleFight(5)
    wow.fire("PLAYER_REGEN_ENABLED")   -- you died; the fight goes on
    assert(#SG.History:Fights() == 0, "not saved mid-encounter")
    wow.fire("ENCOUNTER_END", 601, "Big Boss", 1, 5, 1)
    local f = SG.History:Latest()
    assert(f and f.encounterName == "Big Boss" and f.success == true and f.isBoss)
end

tests["a boss end replaces an earlier copy of the same session"] = function()
    local SG = boot()
    sampleFight(7)
    wow.fire("PLAYER_REGEN_ENABLED")
    wow.fire("ENCOUNTER_END", 9, "Late Boss", 1, 5, 0)
    assert(#SG.History:Fights() == 1)
    assert(SG.History:Latest().encounterName == "Late Boss" and SG.History:Latest().success == false)
end

tests["saved fights survive a relog"] = function()
    boot()
    sampleFight(1)
    wow.fire("PLAYER_REGEN_ENABLED")
    local SG = boot(_G.StormglassDB, nil, _G.StormglassCharDB)
    assert(#SG.History:Fights() == 1)
    slash("fight 1")
    assert(SG.Window.view == SG.History:Get(1))
    assert(text(bar(SG, 1).Name) == "1. Bob")
end

tests["viewing a saved fight survives history trimming"] = function()
    local SG = boot()
    SG.db.history.keep = 2
    SG.History:Add({ label = "A", modes = { DamageDone = { sources = { { name = "a", amount = 1 } } } } })
    SG.History:Add({ label = "B", modes = { DamageDone = { sources = { { name = "b", amount = 1 } } } } })
    SG.Window:SetView(SG.History:Get(2))
    SG.History:Add({ label = "C", modes = {} })
    SG.Window:Refresh()
    assert(SG.Window.view.label == "B", "still showing B after A was dropped")
    SG.History:Add({ label = "D", modes = {} })
    SG.Window:Refresh()
    assert(SG.Window.view == "Current", "B dropped: back to live")
end

tests["a fight you picked stays when the next pull starts"] = function()
    local SG = boot()
    SG.History:Add({ label = "Old", modes = {} })
    SG.Window:SetView(SG.History:Latest())
    wow.combat = true
    wow.fire("PLAYER_REGEN_DISABLED")
    assert(SG.Window.view == SG.History:Latest())
end

tests["collapsing shrinks the window to its header"] = function()
    local SG = boot()
    local f = meter(SG)
    f.Minimize.scripts.OnClick(f.Minimize)
    assert(SG.db.window.collapsed and f:GetHeight() == SG.Skin.HEADER_HEIGHT and not f.Body.shown)
    f.Minimize.scripts.OnClick(f.Minimize)
    assert(f:GetHeight() == 200 and f.Body.shown)
    SG.db.window.collapsed = true
    boot(_G.StormglassDB, nil, _G.StormglassCharDB)
    assert(window():GetHeight() == SG.Skin.HEADER_HEIGHT, "stays collapsed after reload")
end

tests["resizing saves the new size and anchor"] = function()
    local SG = boot()
    local f = meter(SG)
    f:SetSize(350, 260)
    f:ClearAllPoints()
    f:SetPoint("TOPLEFT", _G.UIParent, "TOPLEFT", 10, -20)
    f.Resize.scripts.OnMouseUp(f.Resize)
    local c = SG.db.window
    assert(c.width == 350 and c.height == 260 and c.point[1] == "TOPLEFT" and c.point[4] == 10)
end

tests["auto-hide does not hide windows in Edit Mode"] = function()
    local SG = boot()
    SG.db.window.autoHide = true
    SG.Window:UpdateShown()
    assert(not window().shown, "solo, out of combat: hidden")
    wow.callback("EditMode.Enter")
    wow.fire("GROUP_ROSTER_UPDATE")
    assert(window().shown, "Edit Mode keeps it visible")
end

tests["a boss without an end does not block saving"] = function()
    local SG = boot()
    wow.fire("ENCOUNTER_START", 1, "Gone", 1)
    wow.fire("PLAYER_ENTERING_WORLD")
    sampleFight(3)
    wow.fire("PLAYER_REGEN_ENABLED")
    assert(#SG.History:Fights() == 1)
end

tests["header menus are Stormglass lists, not Blizzard menus"] = function()
    local SG = boot()
    local f = meter(SG)
    for _, b in ipairs({ f.Mode, f.Session, f.Settings, SG.Threat.frame.Settings }) do
        assert(b.kind == "Button", "plain button, got " .. tostring(b.kind))
        assert(b.menuGen, "has a Stormglass menu")
    end
    f.Mode.scripts.OnClick(f.Mode)
    assert(_G.StormglassChoiceList and _G.StormglassChoiceList.shown, "list opens")
    assert(SG.Choice.owner == f.Mode)
end

tests["blocked actions are reported"] = function()
    local SG = boot()
    wow.fire("ADDON_ACTION_FORBIDDEN", "Stormglass", "SomeProtectedThing()")
    assert(wow.output[#wow.output]:find("SomeProtectedThing"))
    assert(SG.db.blocked[1].func == "SomeProtectedThing()")
    wow.fire("ADDON_ACTION_BLOCKED", "OtherAddon", "x()")
    assert(#SG.db.blocked == 1, "other add-ons ignored")
end

tests["bars show spec icons, or class icons"] = function()
    local SG = boot()
    wow.setLive("Current", "DamageDone", { { name = "A", amount = 10, spec = 132355 },
        { name = "B", amount = 5, class = "WARRIOR" } }, false)
    SG.Window:Refresh()
    assert(bar(SG, 1).Icon.texture == 132355, "spec icon")
    assert(bar(SG, 2).Icon.atlas == "classicon-warrior", "class icon when no spec")
    wow.combat = true
    wow.setLive("Current", "DamageDone", { { name = "A", amount = 10, spec = 132355 } }, true)
    SG.Window:Refresh()
    assert(wow.isSecret(bar(SG, 1).Icon.texture), "secret spec icon passed to the game")
end

tests["live per-second is the game's own, like Blizzard's meter"] = function()
    local SG = boot()
    wow.setLive("Current", "DamageDone", { { name = "Me", amount = 47, isPlayer = true } }, false, 7)
    SG.Window:Refresh()
    assert(text(bar(SG, 1).Value) == "47 (4.7)", text(bar(SG, 1).Value))
end

tests["clicking a bar opens its breakdown"] = function()
    local SG = boot()
    wow.setLive("Current", "DamageDone", { { name = "Bob", amount = 300, guid = "P-2" } }, false, 10)
    wow.setLiveSpells("Current", "DamageDone", "P-2",
        { { spellID = 6, amount = 100 }, { spellID = 7, amount = 200 } })
    SG.Window:Refresh()
    bar(SG, 1).scripts.OnClick(bar(SG, 1))
    local bd = _G.StormglassBreakdown
    assert(bd.shown, "breakdown open")
    assert(bd.Body.Empty.text == "", "no header: like Blizzard's source window")
    local b1 = SG.Breakdown.frame.bars[1]
    assert(text(b1.Name) == "Spell 7" and b1.Icon.texture == 1007)
    assert(text(b1.Value) == "200 (20) 67%", text(b1.Value))
    bar(SG, 1).scripts.OnClick(bar(SG, 1))
    assert(not bd.shown, "same bar closes it")
end

tests["in combat only your own breakdown opens"] = function()
    local SG = boot()
    wow.combat = true
    wow.setLive("Current", "DamageDone", { { name = "Me", amount = 50, guid = "Player-1", isPlayer = true },
        { name = "Bob", amount = 40, guid = "P-2" } }, true)
    wow.setLiveSpells("Current", "DamageDone", "Player-1", { { spellID = 6, amount = 50 } }, true)
    SG.Window:Refresh()
    bar(SG, 1).scripts.OnClick(bar(SG, 1))
    local b1 = SG.Breakdown.frame.bars[1]
    assert(b1.shown and wow.isSecret(b1.Name.text), "own spells shown, values hidden")
    bar(SG, 2).scripts.OnClick(bar(SG, 2))
    assert(SG.Breakdown.frame.Body.Empty.text == "Available after combat")
end

tests["saved fights open the saved spells"] = function()
    local SG = boot()
    sampleFight(4)
    wow.fire("PLAYER_REGEN_ENABLED")
    SG.Window:SetView(SG.History:Latest())
    bar(SG, 2).scripts.OnClick(bar(SG, 2))   -- Me, with two spells
    local bars = SG.Breakdown.frame.bars
    assert(text(bars[1].Name) == "Spell 1", text(bars[1].Name))
    assert(text(bars[1].Value) == "20,000 (200) 67%", text(bars[1].Value))
end

tests["threat is a meter mode"] = function()
    local SG = boot()
    wow.units.target = { exists = true, hostile = true, combat = true, name = "Ogre" }
    wow.threat.player = { true, 3, 100, 100, 5000 }
    SG.Window:SetMode("Threat")
    assert(text(bar(SG, 1).Name) == "1. Me" and text(bar(SG, 1).Value) == "100%", text(bar(SG, 1).Value))
    wow.units.target = nil
    SG.Window:Refresh()
    assert(meter(SG).Body.Empty.text == "Target an enemy you're fighting")
end

tests["/storm threat explains what the game reports"] = function()
    boot()
    slash("threat")
    assert(wow.output[#wow.output]:find("no target"))
    wow.units.target = { exists = true, hostile = true, combat = true }
    slash("threat")
    assert(wow.output[#wow.output - 1]:find("not on the target's threat list"), wow.output[#wow.output - 1])
end

tests["session button is narrow for one letter"] = function()
    local SG = boot()
    SG.Window:Refresh()
    assert(meter(SG).Session.width == 18)
    SG.History:Add({ label = "X", modes = {} })
    SG.Window:SetView(SG.History:Latest())
    assert(meter(SG).Session.width == 32)
end

tests["threat bar in the meter"] = function()
    local SG = boot()
    local tb = meter(SG).ThreatBar
    assert(tb.shown and text(tb.Value) == "No enemy targeted", text(tb.Value))
    wow.units.target = { exists = true, hostile = true, combat = false, name = "Boar" }
    SG.Window:UpdateThreatBar()
    assert(text(tb.Name) == "Boar" and text(tb.Value) == "Not in combat")
    wow.units.target.combat = true
    wow.threat.player = { false, 1, 72, 79, 100 }
    fireThreat("UNIT_THREAT_LIST_UPDATE", "target")
    assert(text(tb.Value) == "72%", "scaled %: how close to pulling: " .. text(tb.Value))
    assert(tb.StatusBar.value == 72, "bar fills by the scaled value")
    assert(tb.StatusBar.Fill.color[1] == 1 and tb.StatusBar.Fill.color[2] == 1, "yellow: above the tank")
    wow.threat.player = { true, 3, 100, 100, 100 }
    wow.lead.player = 0   -- solo: no second place
    fireThreat("UNIT_THREAT_LIST_UPDATE", "target")
    assert(text(tb.Value) == "100%", "tanking: 100%, not the lead over second place")
    assert(tb.StatusBar.Fill.color[2] == 0, "red: holding aggro")
    tb.scripts.OnClick(tb)
    assert(SG.db.window.mode == "Threat", "click: group threat view")
    tb.scripts.OnClick(tb)
    assert(SG.db.window.mode == "DamageDone", "click again: back")
    SG.db.window.threatBar = false
    SG.Window:Refresh()
    assert(not tb.shown and SG.Skin.BarCapacity(meter(SG)) == 5, "off: room for one more bar")
end

tests["hidden threat values still fill the threat bar"] = function()
    local SG = boot()
    wow.units.target = { exists = true, hostile = true, combat = true, name = "Boss" }
    wow.threat.player = { wow.secret(false), wow.secret(1), wow.secret(80), wow.secret(80), wow.secret(1) }
    wow.secretNames = true
    SG.Window:UpdateThreatBar()
    local tb = meter(SG).ThreatBar
    assert(wow.isSecret(tb.StatusBar.value) and wow.isSecret(tb.Value.text))
end

tests["pull warning works with the threat window off"] = function()
    local SG = boot()
    assert(not SG.db.threat.enabled, "window off by default")
    wow.units.target = { exists = true, hostile = true, combat = true }
    wow.threat.player = { false, 1, 95, 95, 100 }
    fireThreat("UNIT_THREAT_LIST_UPDATE", "target")
    assert(#wow.sounds == 1 and not threatFrame().shown)
end

tests["old saves move threat into the meter once"] = function()
    local SG = boot({ threat = { enabled = true } })
    assert(SG.db.threat.enabled == false and SG.db.threat.inMeter)
    SG.db.threat.enabled = true
    SG = boot(_G.StormglassDB, nil, _G.StormglassCharDB)
    assert(SG.db.threat.enabled == true, "turning it back on sticks")
end

tests["bars redraw on meter events, not on a timer"] = function()
    local SG = boot()
    wow.combat = true
    wow.setLive("Current", "DamageDone", { { name = "Me", amount = 415 } }, false)
    SG.Window:Refresh()
    local before = text(bar(SG, 1).Value)
    -- the server's per-second falls between hits
    wow.setLive("Current", "DamageDone", { { name = "Me", amount = 200 } }, false)
    wow.tick(meter(SG), 0.6)
    assert(text(bar(SG, 1).Value) == before, "no redraw without a meter event")
    wow.fire("DAMAGE_METER_COMBAT_SESSION_UPDATED", wow.TYPES.DamageTaken, 0)
    wow.tick(meter(SG), 0.2)
    assert(text(bar(SG, 1).Value) == before, "a damage-taken update doesn't redraw damage done")
    wow.fire("DAMAGE_METER_COMBAT_SESSION_UPDATED", wow.TYPES.DamageDone, 0)
    wow.tick(meter(SG), 0.2)
    assert(text(bar(SG, 1).Value) ~= before, "redraws on an update for the shown type")
end

tests["timer looks like Blizzard's"] = function()
    assert(_G.Stormglass.Skin.Timer(22) == "[00:22] " and _G.Stormglass.Skin.Timer(3725) == "[1:02:05] ")
end

tests["threat bar follows the mob you're most at risk on"] = function()
    local SG = boot()
    wow.units.target = { exists = true, hostile = true, combat = true, name = "Boar" }
    wow.threat.player = { false, 0, 40, 40, 10 }
    wow.units.nameplate3 = { exists = true, hostile = true, combat = true, name = "Wolf" }
    wow.mobThreat.nameplate3 = { true, 3, 100, 100, 50 }
    SG.Window:UpdateThreatBar()
    local tb = meter(SG).ThreatBar
    assert(text(tb.Name) == "Wolf  +1", "AoE pulled a mob you aren't targeting: " .. text(tb.Name))
    wow.units.nameplate3 = nil
    wow.threat.player = { false, 1, 96, 105, 10 }
    fireThreat("UNIT_THREAT_LIST_UPDATE", "target")
    assert(text(tb.Name) == "Boar" and #wow.sounds == 1, "warned on the target")
end

tests["threat bar keeps the last reading after the fight"] = function()
    local SG = boot()
    wow.units.target = { exists = true, hostile = true, combat = true, name = "Boar" }
    wow.threat.player = { false, 1, 72, 79, 100 }
    SG.Window:UpdateThreatBar()
    wow.units.target = nil
    fireThreat("PLAYER_TARGET_CHANGED")
    local tb = meter(SG).ThreatBar
    assert(text(tb.Name) == "Boar" and text(tb.Value) == "72%" and tb.alpha == 0.6, "held, dimmed")
end

tests["tanks see orange on a mob they lost"] = function()
    local SG = boot()
    wow.playerRole = "TANK"
    local c = SG.Threat.Color(0, false)
    assert(c[1] == 1 and c[2] == 0.6, "orange")
end

tests["leaving combat doesn't re-read live numbers"] = function()
    local SG = boot()
    wow.combat = true
    wow.setLive("Current", "DamageDone", { { name = "Me", amount = 276 } }, false)
    SG.Window:Refresh()
    local before = text(bar(SG, 1).Value)
    wow.setLive("Current", "DamageDone", { { name = "Me", amount = 100 } }, false)
    wow.combat = false
    wow.fire("PLAYER_REGEN_ENABLED")
    assert(text(bar(SG, 1).Value) == before)
end

tests["chained pulls: every finished fight is saved"] = function()
    local SG = boot()
    sampleFight(1)
    sampleFight(2)   -- next pull started before the first save ran
    wow.fire("PLAYER_REGEN_ENABLED")
    local f = SG.History:Fights()
    assert(#f == 2 and f[1].sessionID == 1 and f[2].sessionID == 2, "both saved, oldest first")
end

tests["sessions from before login aren't saved again"] = function()
    local SG = boot()
    sampleFight(1)
    wow.fire("PLAYER_REGEN_ENABLED")
    assert(#SG.History:Fights() == 1)
    -- /reload: the game still holds session 1
    local saved = _G.StormglassDB
    SG = boot(saved, function() sampleFight(1) end, _G.StormglassCharDB)
    sampleFight(2)
    wow.fire("PLAYER_REGEN_ENABLED")
    local f = SG.History:Fights()
    assert(#f == 2 and f[2].sessionID == 2, "only the new session added")
end

tests["auto reset waits until every fight is saved"] = function()
    local SG = boot()
    SG.Reset:SetAfterFight("always")
    sampleFight(1)
    sampleFight(2)
    wow.fire("PLAYER_REGEN_ENABLED")
    assert(#SG.History:Fights() == 2 and wow.meter.resets == 1, "both saved, one reset")
end

tests["threat bursts are handled once per update"] = function()
    local SG = boot()
    local calls = 0
    local summary = SG.Threat.Summary
    SG.Threat.Summary = function(self) calls = calls + 1 return summary(self) end
    for _ = 1, 100 do wow.fire("UNIT_THREAT_LIST_UPDATE", "nameplate1") end
    assert(calls == 0, "events only set a flag")
    wow.tick(SG.Threat.driver, 1)
    assert(calls == 1, "one read for the whole burst, got " .. calls)
    SG.Threat.Summary = summary
end

tests["breakdown only listens for clicks while open"] = function()
    local SG = boot()
    local bd = _G.StormglassBreakdown
    assert(not bd.events.GLOBAL_MOUSE_DOWN)
    wow.setLive("Current", "DamageDone", { { name = "Bob", amount = 3, guid = "P-2" } }, false)
    SG.Window:Refresh()
    bar(SG, 1).scripts.OnClick(bar(SG, 1))
    bd.scripts.OnShow(bd)
    assert(bd.events.GLOBAL_MOUSE_DOWN)
    SG.Breakdown:Close()
    bd.scripts.OnHide(bd)
    assert(not bd.events.GLOBAL_MOUSE_DOWN)
end

tests["live timer clears when combat ends"] = function()
    local SG = boot()
    wow.combat = true
    wow.meter.duration = 22
    SG.Window:Refresh()
    assert(meter(SG).Timer.text == "[00:22] ")
    wow.combat = false
    wow.fire("PLAYER_REGEN_ENABLED")
    assert(meter(SG).Timer.text == "")
end

tests["minimap compartment toggles the meter"] = function()
    local SG = boot()
    _G.Stormglass_OnCompartmentClick("Stormglass", "LeftButton")
    assert(not SG.db.window.shown and not window().shown)
    _G.Stormglass_OnCompartmentClick("Stormglass", "LeftButton")
    assert(SG.db.window.shown and window().shown)
end

tests["instance reset says where to change it if the game refuses"] = function()
    local SG = boot()
    wow.secureCVars = { damageMeterResetOnNewInstance = true }
    assert(SG.Reset:SetInstanceReset(true) == false)
    assert(wow.output[#wow.output]:find("Advanced Options"))
end

tests["old shared fights move to the first character, once"] = function()
    local SG = boot({ history = { keep = 30, fights = { { label = "Old", modes = {} } } } })
    assert(#SG.History:Fights() == 1 and SG.History:Latest().label == "Old")
    assert(_G.StormglassDB.history.fights == nil, "removed from the account")
    -- another character: starts empty
    SG = boot(_G.StormglassDB, nil, nil)
    assert(#SG.History:Fights() == 0)
end

tests["saving a fight doesn't re-read the live view"] = function()
    local SG = boot()
    wow.setLive("Current", "DamageDone", { { name = "Me", amount = 276 } }, false)
    SG.Window:Refresh()
    local before = text(bar(SG, 1).Value)
    wow.setLive("Current", "DamageDone", { { name = "Me", amount = 100 } }, false)
    sampleFight(1)
    wow.fire("PLAYER_REGEN_ENABLED")
    wow.tick(meter(SG), 1)
    assert(text(bar(SG, 1).Value) == before)
end

tests["breakdown grows to show every spell, then scrolls"] = function()
    local SG = boot()
    local spells = {}
    for i = 1, 20 do spells[i] = { spellID = i, amount = 100 - i } end
    wow.setLive("Current", "DamageDone", { { name = "Bob", amount = 999, guid = "P-2" } }, false)
    wow.setLiveSpells("Current", "DamageDone", "P-2", { spells[1], spells[2], spells[3], spells[4],
        spells[5], spells[6], spells[7], spells[8] })
    SG.Window:Refresh()
    bar(SG, 1).scripts.OnClick(bar(SG, 1))
    local bd = SG.Breakdown.frame
    assert(SG.Skin.BarCapacity(bd) >= 8, "8 spells: the panel grows past the meter")
    assert(bd.bars[8].shown and text(bd.bars[8].Name) == "Spell 8", "all eight shown")
    wow.setLiveSpells("Current", "DamageDone", "P-2", spells)
    SG.Breakdown:Refresh()
    assert(SG.Skin.BarCapacity(bd) == SG.Breakdown.MAX_ROWS, "capped")
    bd.scripts.OnMouseWheel(bd, -1)
    assert(text(bd.bars[1].Name) == "Spell 2", "scrolled by one")
    for _ = 1, 30 do bd.scripts.OnMouseWheel(bd, -1) end
    assert(text(bd.bars[SG.Breakdown.MAX_ROWS].Name) == "Spell 20", "stops at the last spell")
end

tests["threat bar shows the enemy's portrait"] = function()
    local SG = boot()
    wow.units.target = { exists = true, hostile = true, combat = true, name = "Boar" }
    wow.threat.player = { true, 3, 100, 100, 1 }
    SG.Window:UpdateThreatBar()
    local tb = meter(SG).ThreatBar
    assert(tb.Icon.portrait == "target", "enemy portrait, not your class icon")
    wow.units.target = nil
    SG.Window:UpdateThreatBar()
    assert(tb.Icon.portrait == "target" and tb.alpha == 0.6, "held reading keeps the last portrait")
end

tests["threat portrait survives losing the target in combat"] = function()
    local SG = boot()
    wow.combat = true
    wow.units.target = { exists = true, hostile = true, combat = true, name = "Boar" }
    wow.threat.player = { true, 3, 100, 100, 1 }
    SG.Window:UpdateThreatBar()
    wow.units.target = nil
    SG.Window:UpdateThreatBar()       -- mob died, still in combat
    wow.combat = false
    SG.Window:UpdateThreatBar()       -- fight over
    local tb = meter(SG).ThreatBar
    assert(tb.Icon.texture == "portrait:target" and tb.alpha == 0.6, "portrait kept through combat end")
end

tests["other players' breakdown works after combat on bars drawn in combat"] = function()
    local SG = boot()
    wow.combat = true
    wow.setLive("Current", "DamageDone", { { name = "Me", amount = 50, guid = "Player-1", isPlayer = true },
        { name = "Harald", amount = 40, guid = "P-2" } }, true)
    wow.setLiveSpells("Current", "DamageDone", "P-2", { { spellID = 6, amount = 40 } })
    SG.Window:Refresh()            -- bars drawn in combat: GUIDs hidden
    wow.combat = false
    wow.setLive("Current", "DamageDone", { { name = "Me", amount = 50, guid = "Player-1", isPlayer = true },
        { name = "Harald", amount = 40, guid = "P-2" } }, false)
    wow.fire("PLAYER_REGEN_ENABLED")  -- no meter redraw
    bar(SG, 2).scripts.OnClick(bar(SG, 2))
    local b1 = SG.Breakdown.frame.bars[1]
    assert(b1 and b1.shown and text(b1.Name) == "Spell 6", "looked up now, not when drawn")
end

tests["an open breakdown fills in when combat ends"] = function()
    local SG = boot()
    wow.combat = true
    wow.setLive("Current", "DamageDone", { { name = "Harald", amount = 40, guid = "P-2" } }, true)
    wow.setLiveSpells("Current", "DamageDone", "P-2", { { spellID = 6, amount = 40 } })
    SG.Window:Refresh()
    bar(SG, 1).scripts.OnClick(bar(SG, 1))
    assert(SG.Breakdown.frame.Body.Empty.text == "Available after combat")
    wow.combat = false
    wow.setLive("Current", "DamageDone", { { name = "Harald", amount = 40, guid = "P-2" } }, false)
    wow.fire("PLAYER_REGEN_ENABLED")
    assert(text(SG.Breakdown.frame.bars[1].Name) == "Spell 6")
end

tests["a hidden GUID is found through the group by name"] = function()
    local SG = boot()
    wow.group.members = { { unit = "party1" } }
    wow.units.party1 = { exists = true, name = "Harald" }
    _G.UnitGUID = function(u) if u == "party1" then return "P-2" end return u == "player" and "Player-1" or nil end
    wow.setLive("Current", "DamageDone", { { name = "Harald", amount = 40, guid = "P-2" } }, false)
    -- the meter hides the GUID even out of combat
    wow.meter.live["Current:0"].combatSources[1].sourceGUID = wow.secret("P-2")
    wow.setLiveSpells("Current", "DamageDone", "P-2", { { spellID = 6, amount = 40 } })
    SG.Window:Refresh()
    bar(SG, 1).scripts.OnClick(bar(SG, 1))
    assert(text(SG.Breakdown.frame.bars[1].Name) == "Spell 6")
end

tests["threat turns yellow from the warning threshold"] = function()
    local SG = boot()
    local c = SG.Threat.Color
    local grey, yellow = { _G.GetThreatStatusColor(0) }, { _G.GetThreatStatusColor(1) }
    assert(c(0, false, 50)[1] == grey[1] and c(0, false, 50)[2] == grey[2])
    assert(c(0, false, 92)[2] == yellow[2] and c(0, false, 92)[1] == yellow[1])
    SG.db.threat.warnAt = 95
    assert(c(0, false, 92)[2] == grey[2])
    assert(c(0, false, wow.secret(99))[2] == grey[2], "secret: game colour")
end

tests["aggro glow on player bars"] = function()
    local SG = boot()
    SG.db.window.aggroGlow = true
    wow.group.members = { { unit = "party1" }, { unit = "party2" } }
    wow.units.party1 = { exists = true, name = "Harald", role = "HEALER" }
    wow.units.party2 = { exists = true, name = "Tanky", role = "TANK" }
    wow.situation = { party1 = 3, party2 = 3, player = 1 }
    wow.guidUnits = { ["P-2"] = "party1", ["P-3"] = "party2" }
    wow.combat = true   -- the meter hides GUIDs and names
    wow.setLive("Current", "HealingDone", { { name = "Me", amount = 50, guid = "Player-1", isPlayer = true },
        { name = "Harald", amount = 40, guid = "P-2" }, { name = "Tanky", amount = 5, guid = "P-3" } }, true)
    SG.Window:SetMode("HealingDone")
    local red, yellow = { _G.GetThreatStatusColor(3) }, { _G.GetThreatStatusColor(1) }
    assert(bar(SG, 1).Aggro.shown and bar(SG, 1).Aggro.color[2] == yellow[2], "you: yellow")
    assert(bar(SG, 2).Aggro.shown and bar(SG, 2).Aggro.color[2] == red[2], "healer with aggro: red")
    assert(not bar(SG, 3).Aggro.shown, "a tank tanking doesn't glow")
    wow.situation.party1 = 0
    SG.Threat:Update()
    assert(not bar(SG, 2).Aggro.shown, "glow follows threat updates")
    wow.situation.party1 = wow.secret(3)
    SG.Threat:Update()
    assert(not bar(SG, 2).Aggro.shown, "hidden status: no glow")
    wow.situation.party1 = 3
    wow.secretIdentity = true
    SG.Threat:Update()
    assert(bar(SG, 1).Aggro.shown and not bar(SG, 2).Aggro.shown, "restricted identities: only your own bar")
    wow.secretIdentity = false
    -- out of combat the name works too
    wow.guidUnits = {}
    wow.combat = false
    wow.setLive("Current", "HealingDone", { { name = "Me", amount = 50, guid = "Player-1", isPlayer = true },
        { name = "Harald", amount = 40, guid = "P-2" } }, false)
    SG.Window:Refresh()
    assert(bar(SG, 2).Aggro.shown, "found by name")
    SG.db.window.aggroGlow = false
    SG.Window:Refresh()
    assert(not bar(SG, 1).Aggro.shown, "option off")
end

local function menuItem(root, label)
    for _, it in ipairs(root.items) do if it.text == label then return it end end
end

tests["more windows, each with its own mode, like Blizzard's"] = function()
    local SG = boot()
    wow.setLive("Current", "DamageDone", { { name = "Me", amount = 50, guid = "Player-1", isPlayer = true } }, false)
    wow.setLive("Current", "HealingDone", { { name = "Harald", amount = 70, guid = "P-2" } }, false)
    SG.Window:Refresh()
    menuItem(wow.menu(meter(SG).Settings), "Show New Window").pick()
    local w2 = SG.Windows[2]
    assert(w2 and _G.StormglassWindow2 and _G.StormglassWindow2.shown, "second window shown")
    assert(w2.Cfg().mode == "HealingDone", "starts on healing")
    assert(text(w2.frame.bars[1].Name) == "1. Harald" and text(bar(SG, 1).Name) == "1. Me")
    assert(not w2.frame.ThreatBar.shown, "threat bar only in the main window")
    w2:SetMode("Dispels")
    assert(SG.db.window.mode == "DamageDone", "own mode")
    -- shared look: the main window's background setting
    SG.db.window.backgroundAlpha = 0.3
    assert(w2.Cfg().backgroundAlpha == 0.3)
    menuItem(wow.menu(w2.frame.Settings), "Show New Window").pick()
    assert(SG.Windows[3], "third")
    assert(not menuItem(wow.menu(meter(SG).Settings), "Show New Window"), "three at most")
    -- hiding one, then "Show New Window" brings it back
    menuItem(wow.menu(w2.frame.Settings), "Hide Window").pick()
    assert(not _G.StormglassWindow2.shown and not w2.Cfg().shown)
    assert(not menuItem(wow.menu(meter(SG).Settings), "Hide Window"), "the main window hides via /storm")
    menuItem(wow.menu(meter(SG).Settings), "Show New Window").pick()
    assert(_G.StormglassWindow2.shown and w2.Cfg().mode == "Dispels", "same window back")
end

tests["extra windows come back after a relog"] = function()
    local SG = boot()
    SG.ShowNewWindow()
    SG.Windows[2]:SetMode("Interrupts")
    SG.Windows[2].Cfg().point = { "CENTER", "UIParent", "CENTER", 10, 20 }
    local saved = _G.StormglassDB
    SG = boot(saved)
    local w2 = SG.Windows[2]
    assert(w2 and w2.Cfg().mode == "Interrupts" and w2.Cfg().point[4] == 10)
    assert(rawget(saved.extraWindows[1], "backgroundAlpha") == nil, "shared settings aren't copied")
end

tests["a breakdown opens beside the window it came from"] = function()
    local SG = boot()
    wow.setLive("Current", "HealingDone", { { name = "Bob", amount = 300, guid = "P-2" } }, false, 10)
    wow.setLiveSpells("Current", "HealingDone", "P-2", { { spellID = 6, amount = 300 } })
    local w2 = SG.ShowNewWindow()
    local b = w2.frame.bars[1]
    b.scripts.OnClick(b)
    assert(SG.Breakdown.frame.shown and SG.Breakdown.owner == w2)
    local pt = SG.Breakdown.frame.points[1]
    assert(pt[2] == w2.frame, "anchored to window 2")
    SG.Window:Refresh()   -- the main window redrawing doesn't close it
    assert(SG.Breakdown.frame.shown)
end

tests["a new window opens beside the main one, not on top of it"] = function()
    local SG = boot()
    meter(SG).rect = { 1500, 600, 1800 }   -- left, top, right
    local w2 = SG.ShowNewWindow()
    local p = w2.Cfg().point
    assert(p[1] == "TOPLEFT" and p[4] == 1500 - 310 and p[5] == 600, "left of the main window")
    meter(SG).rect = { 100, 600, 400 }
    local w3 = SG.ShowNewWindow()
    assert(w3.Cfg().point[4] == 400 + 10 + 310, "no room on the left: to the right")
end

tests["hiding a window closes its breakdown"] = function()
    local SG = boot()
    wow.setLive("Current", "HealingDone", { { name = "Bob", amount = 300, guid = "P-2" } }, false, 10)
    wow.setLiveSpells("Current", "HealingDone", "P-2", { { spellID = 6, amount = 300 } })
    local w2 = SG.ShowNewWindow()
    w2.frame.bars[1].scripts.OnClick(w2.frame.bars[1])
    assert(SG.Breakdown.frame.shown)
    w2:SetShown(false)
    assert(not SG.Breakdown.frame.shown, "not left floating")
end

tests["a window opened in Edit Mode shows sample bars"] = function()
    local SG = boot()
    SG.EditMode:Enter()
    local w2 = SG.ShowNewWindow()
    assert(w2.preview, "sample bars")
    SG.EditMode:Exit()
    assert(not w2.preview)
end

tests["history keeps only the newest fights"] = function()
    local SG = boot()
    SG.db.history.keep = 5
    for i = 1, 8 do SG.History:Add({ label = "F" .. i, modes = {} }) end
    assert(#SG.History:Fights() == 5)
    assert(SG.History:Get(1).label == "F4")
end

tests["saved fight view derives DPS from duration"] = function()
    local SG = boot()
    SG.History:Add({ label = "X", duration = 10, modes = { DamageDone = { total = 150, sources = {
        { name = "B", amount = 50 }, { name = "A", amount = 100 } } } } })
    SG.db.window.mode = "Dps"
    SG.Window:SetView(SG.History:Latest())
    assert(text(bar(SG, 1).Name) == "1. A", "saved fights are sorted")
    assert(bar(SG, 1).StatusBar.value == 10, "100 damage over 10s is 10 DPS")
    assert(text(bar(SG, 1).Value) == "10 (100)")
end

local function threatSetup(secret)
    _G.Stormglass.db.threat.enabled = true
    wow.units.target = { exists = true, hostile = true, combat = true, name = "Ogre" }
    wow.group.members = { { unit = "party1" } }
    wow.units.party1 = { exists = true, name = "Tank", role = "TANK", class = "WARRIOR" }
    local w = secret and wow.secret or function(v) return v end
    wow.threat.party1 = { w(true), w(3), w(100), w(100), w(5000) }
    wow.threat.player = { w(false), w(1), w(95), w(95), w(4750) }
end
local function tbar(SG, i) return SG.Threat.frame.bars[i] end

tests["threat sorts tank first and warns once past the threshold"] = function()
    local SG = boot()
    threatSetup(false)
    SG.Threat:Refresh()
    assert(threatFrame().shown)
    assert(threatFrame().Title.text == "Ogre")
    assert(text(tbar(SG, 1).Name) == "Tank")
    assert(tbar(SG, 2).StatusBar.value == 95 and text(tbar(SG, 2).Value) == "95%")
    assert(#wow.sounds == 1, "warned")
    SG.Threat:Refresh()
    assert(#wow.sounds == 1, "warned only once")
    wow.threat.player[3] = 40
    SG.Threat:Refresh()
    wow.threat.player[3] = 92
    SG.Threat:Refresh()
    assert(#wow.sounds == 2, "warns again after dropping back")
end

tests["threat never warns the tank"] = function()
    local SG = boot()
    threatSetup(false)
    wow.playerRole = "TANK"
    SG.Threat:Refresh()
    assert(#wow.sounds == 0)
end

tests["secret threat keeps fixed order and does not warn"] = function()
    local SG = boot()
    threatSetup(true)
    wow.secretNames, wow.secretRoles = true, true
    SG.Threat:Refresh()
    assert(threatFrame().shown)
    assert(text(tbar(SG, 1).Name) == "Me", "fixed order: player first when roles are secret")
    assert(wow.isSecret(tbar(SG, 1).StatusBar.value))
    assert(wow.isSecret(threatFrame().Title.text), "secret target name passed through")
    assert(#wow.sounds == 0)
end

tests["threat in a raid uses raid units only"] = function()
    local SG = boot()
    threatSetup(false)
    wow.group.raid = true
    wow.group.members = { { unit = "raid1" }, { unit = "raid2" } }
    wow.units.raid1 = { exists = true, name = "Me" }
    wow.units.raid2 = { exists = true, name = "Tank", role = "TANK" }
    wow.threat.raid1 = wow.threat.player
    wow.threat.raid2 = wow.threat.party1
    local units = SG.Threat:Units()
    assert(#units == 3 and units[1] == "raid2", table.concat(units, ","))
    SG.Threat:Refresh()
    assert(#wow.sounds == 1, "warning reads the player directly in a raid")
end

tests["threat hides without a hostile target"] = function()
    local SG = boot()
    threatSetup(false)
    wow.units.target.hostile = false
    SG.Threat:Refresh()
    assert(not threatFrame().shown)
end

tests["threat events reach a hidden window"] = function()
    boot()
    threatSetup(false)
    fireThreat("UNIT_THREAT_LIST_UPDATE", "target")
    assert(threatFrame().shown, "a hidden window gets no OnUpdate, so events refresh directly")
end

tests["scorecard ranks avoidable damage and compares pulls"] = function()
    local SG = boot()
    local function fight(dps)
        return { label = "Boss", duration = 100, encounterID = 1, modes = {
            DamageDone = { sources = { { name = "Me", amount = dps * 100, perSecond = dps, isPlayer = true } } },
            AvoidableDamageTaken = { sources = {
                { name = "Me", amount = 10 },
                { name = "Bob", amount = 900, spells = { { spellID = 77, amount = 900 } } } } },
            Deaths = { sources = { { name = "Bob", amount = 0 }, { name = "Bob", amount = 0 } } },
        } }
    end
    local card = SG.Insights.Build(fight(110), fight(100))
    assert(card.players[1].name == "Bob" and card.players[1].avoidableTop == "Spell 77")
    assert(card.players[1].deaths == 2, "deaths counted per row")
    assert(math.abs(card.compare.change - 10) < 0.01)
    local lines = table.concat(SG.Insights.Lines(card), "\n")
    assert(lines:find("Bob: 2 deaths, 900 avoidable %(Spell 77%)"), lines)
    assert(lines:find("%+10%%"), lines)
end

tests["previous pull matches the same boss"] = function()
    local SG = boot()
    SG.History:Add({ label = "A", encounterID = 1, modes = {} })
    SG.History:Add({ label = "B", encounterID = 2, modes = {} })
    SG.History:Add({ label = "A2", encounterID = 1, modes = {} })
    assert(SG.History:Previous(SG.History:Latest()).label == "A")
end

tests["report and help commands print"] = function()
    boot()
    slash("report")
    assert(wow.output[#wow.output]:find("No fight recorded"))
    slash("nonsense")
    assert(wow.output[#wow.output - 7]:find("commands"))
end

tests["edit mode shows both windows with sample bars"] = function()
    local SG = boot()
    SG.db.threat.enabled = true
    assert(not threatFrame().shown, "no target: threat hidden")
    wow.callback("EditMode.Enter")
    assert(SG.editMode)
    assert(text(bar(SG, 1).Name) == "1. Deathknight", "meter shows sample bars")
    assert(threatFrame().shown, "threat shown for positioning")
    assert(text(tbar(SG, 1).Name) == "Tank")
    wow.callback("EditMode.Exit")
    assert(not SG.editMode)
    assert(not threatFrame().shown, "threat hidden again")
    assert(not bar(SG, 1).shown, "meter back to live data (none)")
end

tests["edit mode respects windows that are turned off"] = function()
    local SG = boot()
    SG.Window:SetShown(false)
    SG.db.threat.enabled = false
    wow.callback("EditMode.Enter")
    assert(not window().shown and not threatFrame().shown)
end

tests["edit mode lets locked windows move"] = function()
    local SG = boot()
    SG:SetLocked(true)
    local moved = false
    window().StartMoving = function() moved = true end
    window().scripts.OnDragStart(window())
    assert(not moved, "locked")
    wow.callback("EditMode.Enter")
    window().scripts.OnDragStart(window())
    assert(moved, "edit mode overrides the lock")
end

local function openWorldFight(id, instanceType)
    wow.instance = { "Elwynn Forest", instanceType or "none", 0 }
    sampleFight(id)
    wow.fire("PLAYER_REGEN_ENABLED")
end

tests["reset after each fight in the open world"] = function()
    local SG = boot()
    SG.Reset:SetAfterFight("world")
    openWorldFight(1)
    assert(wow.meter.resets == 1, "reset after an open-world fight")
    assert(#SG.History:Fights() == 1, "the fight was saved first")
    assert(SG.Window.view == SG.History:Latest(), "window keeps showing the fight that ended")
    assert(text(bar(SG, 1).Name) == "1. Bob")
    wow.combat = true
    wow.fire("PLAYER_REGEN_DISABLED")
    assert(SG.Window.view == "Current", "next fight: back to live")
    wow.combat = false
    openWorldFight(2, "party")
    assert(wow.meter.resets == 1, "no reset in a dungeon")
end

tests["reset after every fight everywhere"] = function()
    local SG = boot()
    SG.Reset:SetAfterFight("always")
    openWorldFight(1, "party")
    assert(wow.meter.resets == 1)
end

tests["no reset by default"] = function()
    boot()
    openWorldFight(1)
    assert(wow.meter.resets == nil)
end

tests["instance reset uses the game's setting"] = function()
    local SG = boot()
    assert(not SG.Reset:InstanceReset())
    SG.Reset:SetInstanceReset(true)
    assert(wow.cvars.damageMeterResetOnNewInstance == "1")
    assert(SG.Reset:InstanceReset())
end

-- runner --------------------------------------------------------------------

local names = {}
for name in pairs(tests) do names[#names + 1] = name end
table.sort(names)
local failed = 0
for _, name in ipairs(names) do
    local ok, err = pcall(tests[name])
    if ok then
        io.write("ok   ", name, "\n")
    else
        failed = failed + 1
        io.write("FAIL ", name, "\n     ", tostring(err), "\n")
    end
end
io.write(string.format("\n%d tests, %d failed\n", #names, failed))
os.exit(failed == 0 and 0 or 1)
