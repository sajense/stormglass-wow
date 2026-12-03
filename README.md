# Stormglass

Damage, healing and threat meter for World of Warcraft: Forever, built to
tell you *why* a fight went the way it did, not just who topped the meter.

Stormglass reads Blizzard's own server-side meter (`C_DamageMeter`) and the
game's threat API. The combat log is closed to add-ons in Forever, so this
is the same data the built-in meter uses; Stormglass adds what the built-in
meter is missing.

## Features

- **Meter window that looks like the game's own.** Same header bar, bars,
  fonts and buttons as Blizzard's damage meter, and its localized mode names.
  Pick the mode from the arrow by the title (or scroll over the window) and
  the fight from the button by the cog: current, overall, or any saved
  fight. Drag the bottom-right corner to resize; the collapse button folds
  it to its header. Your own bar stays visible even when you're further down.
- **Up to three windows,** like the game's meter: cog → *Show New Window*.
  Each keeps its own mode (say damage, healing and interrupts side by side),
  fight and place; *Hide Window* puts one away.
- **Breakdown.** Click a bar for that player's spells, with icons, bars and
  "amount (per second) %", beside the meter like the game's. In combat
  your own bar opens; others open once combat ends (the game hides their
  identity from add-ons until then).
- **Fight history that survives relogs.** Each fight is saved when combat
  ends (chained pulls included), with the boss, difficulty and kill or
  wipe, per character.
- **Threat in the meter.** A bar along the bottom of the meter shows your
  threat on the enemy you're most at risk on: your target, your focus or
  any enemy with a nameplate (so mobs pulled by AoE count; "+2" means two
  more mobs you're on). 100% while you hold aggro; otherwise how close you
  are to pulling it (100% = you pull). Colours are the game's own: grey,
  yellow, orange, red. After the fight the last reading stays, dimmed.
  Click it for the whole group's threat; a separate threat window is
  optional. A pull warning (mark + sound) at a threshold you choose.
- **Edit Mode.** Open Edit Mode and both windows appear with sample bars and
  Blizzard's blue selection frame, so you can place and size them even when
  locked or out of combat.
- **Reset options.** The game's "reset when entering a new instance", plus
  "reset after each fight" in the open world or everywhere. Fights are saved
  in Stormglass first, and the window keeps showing the last one until the
  next starts.
- **Scorecard.** After a boss: deaths, avoidable damage and what caused it,
  interrupts, dispels, and your DPS against your last pull on the same boss.
- **Minimap add-on button** (the add-on compartment): click to show or hide
  the meter, right-click for settings.
- **Settings page** under **Options → AddOns → Stormglass**, navigable with
  a gamepad.

### What the game allows

In combat many numbers are *secret*: add-ons can display them but not
compare or calculate with them. So in combat the meter keeps the server's
order and threat bars against some bosses keep a fixed order, show no
status colour and give no warning. Everything is readable again when combat
ends, which is when history and the scorecard are built.

## Install

- **CurseForge:** search for Stormglass in the CurseForge app (WoW Forever).
- **Steam Deck (Decky Loader):** the Stormglass Decky plugin installs the
  add-on and keeps it updated, like DeckHand's.
  1. Install [Decky Loader](https://decky.xyz) if you haven't.
  2. Quick Access (`...`) → Decky → gear icon → **General → Developer Mode** on.
  3. **Developer** tab → **Install Plugin From URL**:
     `https://github.com/sajense/stormglass-wow/releases/latest/download/stormglass-decky.zip`
  4. Open Stormglass in the Decky menu, check your WoW folder is listed, and
     press **Install**.
- **Manually:** see below.

### Manual install

1. Open the [latest release](https://github.com/sajense/stormglass-wow/releases/latest)
   and download **`Stormglass.zip`** under *Assets* (not "Source code", which
   is the whole project and won't load as an add-on).
2. Close WoW, or be ready to restart it.
3. Unzip it into WoW Forever's own `_forever_\Interface\AddOns` folder
   (not `_retail_` or `_classic_`):
   - **Windows:** `C:\Program Files (x86)\World of Warcraft\_forever_\Interface\AddOns\`
   - **macOS:** `/Applications/World of Warcraft/_forever_/Interface/AddOns/`
   - **Steam Deck (Proton):** inside the Wine prefix of your Battle.net install,
     `.../drive_c/Program Files (x86)/World of Warcraft/_forever_/Interface/AddOns/`

   Not sure where the game is? Battle.net → WoW Forever → gear icon →
   **Show in Explorer** (Finder on Mac). If `Interface` or `AddOns` doesn't
   exist yet, create it.
4. Check the result: the file should be at
   `AddOns/Stormglass/Stormglass.toc`. If you see
   `AddOns/Stormglass/Stormglass/Stormglass.toc` (a folder inside a folder),
   move the inner `Stormglass` folder up one level.
5. Start WoW. At character select, **AddOns** (bottom left) should list
   Stormglass, ticked. In game, type `/storm` to show or hide the meter.

To update, delete the old `Stormglass` folder and repeat. Developers can also
copy `addon/Stormglass` from this repository instead of the zip.

## Commands

| Command | What it does |
|---|---|
| `/storm` | Show or hide the meter |
| `/storm options` | Open the settings page |
| `/storm report` | Scorecard for the last fight |
| `/storm threat` | What the game reports about threat right now |
| `/storm fights` | List saved fights |
| `/storm fight <n>` | Show saved fight *n* in the meter |
| `/storm lock` / `/storm unlock` | Lock or move and resize the windows |
| `/storm clear` | Forget saved fights |

`/stormglass` works too.

## Roadmap

See [docs/plan.md](docs/plan.md) for the research behind this and the full
plan. Next up:

- Scorecard window (today it prints to chat)
- Death recap with healing and mitigation (`C_DeathRecap`)
- Per-target breakdown of a spell where the API gives it
- Nameplate threat borders and a tank view of every mob
- Keybinds and a minimap button
- Gamepad navigation for the windows (the settings page already works)

## Releasing

Create a GitHub release with a tag like `v0.2.0`. The Release workflow:

- stamps that version into the TOC and attaches `Stormglass.zip` and
  `stormglass-decky.zip` (the Decky plugin) to the release
- uploads the add-on to CurseForge for WoW Forever, using the
  [BigWigs packager](https://github.com/BigWigsMods/packager) (`.pkgmeta`)

CurseForge setup, once: in the repo's **Settings → Secrets and variables →
Actions**, add the secret `CF_API_KEY` (a token from
<https://authors.curseforge.com/#/settings/api-tokens>) and the variable
`CF_PROJECT_ID` (the project ID from the CurseForge project page). Without
them the upload is skipped with a warning; the GitHub release still works.

## Development

- `addon/Stormglass/` – the add-on
- `addon/tests/` – headless tests with a mocked WoW API, including secret
  values (`lua addon/tests/run.lua`, Lua 5.1)
- `decky/` – the Decky Loader plugin, based on DeckHand's (Python backend in
  `main.py` and `py_modules/`, React panel in `src/`; tests: `cd decky && pytest`)
- `tools/check_api.py` – checks every WoW function, method and event
  Stormglass uses exists in Blizzard's API docs and UI code for WoW Forever
  (from the [wow-ui-source](https://github.com/Gethe/wow-ui-source) mirror)

CI runs luacheck, the tests and the API check on every push. The **API
watch** workflow runs the API check daily against the newest Forever docs
and opens an issue if a patch breaks something or bumps the interface
number.
