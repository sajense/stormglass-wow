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
local function boot(savedDB)
    wow.reset()
    wow.install(_G)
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
local function shownBars(bars)
    local out = {}
    for _, b in ipairs(bars) do if b.shown then out[#out + 1] = b end end
    return out
end

local function sampleFight(id)
    wow.addSession(id, 100, {
        DamageDone = {
            { name = "Me", guid = "P-1", amount = 30000, isPlayer = true,
              spells = { { spellID = 1, amount = 20000 }, { spellID = 2, amount = 10000 } } },
            { name = "Bob", guid = "P-2", amount = 50000, class = "MAGE" },
        },
        AvoidableDamageTaken = {
            { name = "Bob", guid = "P-2", amount = 9000, spells = { { spellID = 77, amount = 9000, avoidable = true } } },
            { name = "Me", guid = "P-1", amount = 1000 },
        },
        Interrupts = { { name = "Me", guid = "P-1", amount = 3 } },
        Deaths = { { name = "Bob", guid = "P-2", amount = 1 } },
    })
end

local tests = {}

tests["loads with defaults and registers slash commands"] = function()
    local SG = boot()
    assert(_G.Stormglass == SG)
    assert(_G.StormglassDB.window.mode == "DamageDone")
    assert(_G.StormglassDB.history.keep == 30)
    assert(_G.SLASH_STORMGLASS2 == "/storm")
    assert(window() and window().shown)
end

tests["live meter in combat draws secret values in server order"] = function()
    local SG = boot()
    wow.combat = true
    wow.setLive("Current", "DamageDone", {
        { name = "Low", amount = 10 }, { name = "High", amount = 99 },
    }, true)
    SG.Window:Refresh()
    local bars = shownBars(SG.Window.bars)
    assert(#bars == 2, "expected 2 bars, got " .. #bars)
    assert(wow.reveal(bars[1].label.text) == "Low", "server order must be kept with secrets")
    assert(wow.isSecret(bars[1].value), "bar value passed through as secret")
    assert(wow.isSecret(bars[1].max), "max passed through as secret")
end

tests["live meter out of combat is sorted"] = function()
    local SG = boot()
    wow.setLive("Current", "DamageDone", {
        { name = "Low", amount = 10 }, { name = "High", amount = 99 },
    }, false)
    SG.Window:Refresh()
    assert(SG.Window.bars[1].label.text == "High")
    assert(SG.Window.bars[1].value == 99 and SG.Window.bars[1].max == 99)
end

tests["fight is saved when combat ends, with boss context"] = function()
    local SG = boot()
    wow.fire("ENCOUNTER_START", 601, "Big Boss", 1)
    sampleFight(5)
    wow.fire("ENCOUNTER_END", 601, "Big Boss", 1, 5, 1)
    wow.fire("PLAYER_REGEN_ENABLED")
    local f = SG.History:Latest()
    assert(f, "fight saved")
    assert(f.encounterName == "Big Boss" and f.success == true and f.isBoss)
    assert(f.modes.DamageDone.sources[1].name == "Bob", "sources sorted by amount")
    local me = f.modes.DamageDone.sources[2]
    assert(me.spells and #me.spells == 2 and me.spells[1].amount == 20000)
    -- the same session isn't saved twice
    wow.fire("PLAYER_REGEN_ENABLED")
    assert(#SG.History:Fights() == 1)
end

tests["saved fights survive a relog"] = function()
    local SG = boot()
    sampleFight(1)
    wow.fire("PLAYER_REGEN_ENABLED")
    local db = _G.StormglassDB
    SG = boot(db)
    assert(#SG.History:Fights() == 1)
    slash("fight 1")
    assert(SG.Window.view == 1)
    assert(SG.Window.bars[1].label.text == "Bob")
end

tests["history keeps only the newest fights"] = function()
    local SG = boot()
    SG.db.history.keep = 5
    for i = 1, 8 do SG.History:Add({ label = "F" .. i, modes = {} }) end
    assert(#SG.History:Fights() == 5)
    assert(SG.History:Get(1).label == "F4")
end

tests["history view derives DPS from duration"] = function()
    local SG = boot()
    SG.History:Add({ label = "X", duration = 10, modes = { DamageDone = { total = 100, sources = {
        { name = "A", amount = 100 }, { name = "B", amount = 50 } } } } })
    SG.db.window.mode = "Dps"
    SG.Window.view = 1
    SG.Window:Refresh()
    assert(SG.Window.bars[1].value == 10, "100 damage over 10s is 10 DPS")
end

tests["clicking the title steps through views"] = function()
    local SG = boot()
    SG.History:Add({ label = "Old", modes = {} })
    SG.History:Add({ label = "New", modes = {} })
    local seen = {}
    for _ = 1, 4 do SG.Window:StepView() seen[#seen + 1] = tostring(SG.Window.view) end
    assert(table.concat(seen, ",") == "Overall,2,1,Current", table.concat(seen, ","))
end

local function threatSetup(secret)
    wow.units.target = { exists = true, hostile = true, combat = true }
    wow.group.members = { { unit = "party1" } }
    wow.units.party1 = { exists = true, name = "Tank", role = "TANK" }
    local w = secret and wow.secret or function(v) return v end
    wow.threat.party1 = { w(true), w(3), w(100), w(100), w(5000) }
    wow.threat.player = { w(false), w(1), w(95), w(95), w(4750) }
end

tests["threat sorts tank first and warns once past the threshold"] = function()
    local SG = boot()
    threatSetup(false)
    SG.Threat:Refresh()
    assert(threatFrame().shown)
    assert(SG.Threat.bars[1].label.text == "Tank")
    assert(SG.Threat.bars[2].value == 95)
    assert(#wow.sounds == 1, "warned")
    SG.Threat:Refresh()
    assert(#wow.sounds == 1, "warned only once")
    wow.threat.player[3] = 40
    SG.Threat:Refresh()
    wow.threat.player[3] = 92
    SG.Threat:Refresh()
    assert(#wow.sounds == 2, "warns again after dropping back")
end

tests["secret threat keeps fixed order and does not warn"] = function()
    local SG = boot()
    threatSetup(true)
    SG.Threat:Refresh()
    assert(threatFrame().shown)
    assert(SG.Threat.bars[1].label.text == "Me", "fixed order: player first")
    assert(wow.isSecret(SG.Threat.bars[1].value))
    assert(#wow.sounds == 0)
end

tests["threat hides without a hostile target"] = function()
    local SG = boot()
    threatSetup(false)
    wow.units.target.hostile = false
    SG.Threat:Refresh()
    assert(not threatFrame().shown)
end

tests["scorecard ranks avoidable damage and compares pulls"] = function()
    local SG = boot()
    local function fight(dps)
        return { label = "Boss", duration = 100, encounterID = 1, modes = {
            DamageDone = { sources = { { name = "Me", amount = dps * 100, perSecond = dps, isPlayer = true } } },
            AvoidableDamageTaken = { sources = {
                { name = "Me", amount = 10 },
                { name = "Bob", amount = 900, spells = { { spellID = 77, amount = 900 } } } } },
            Deaths = { sources = { { name = "Bob", amount = 1 } } },
        } }
    end
    local card = SG.Insights.Build(fight(110), fight(100))
    assert(card.players[1].name == "Bob" and card.players[1].avoidableTop == "Spell 77")
    assert(math.abs(card.compare.change - 10) < 0.01)
    local text = table.concat(SG.Insights.Lines(card), "\n")
    assert(text:find("Bob: 1 death, 900 avoidable %(Spell 77%)"), text)
    assert(text:find("%+10%%"), text)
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
    assert(wow.output[#wow.output - 6]:find("commands"))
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
