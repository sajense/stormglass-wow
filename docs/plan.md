# Stormglass plan

Research done December 2026 against WoW Forever 1.60.1 (71139).

## The constraint: what add-ons can read

- The combat log is closed to add-ons. The only meter data is Blizzard's
  server-side meter, `C_DamageMeter` (sessions, per-source totals,
  per-spell totals with `isAvoidable` / `isDeadly` / `overkillAmount`, and
  per-target spell details).
- Session data is `SecretWhenInCombat`. Threat from
  `UnitDetailedThreatSituation` is secret when
  `C_Secrets.ShouldUnitThreatValuesBeSecret(unit, mob)` says so (bosses,
  mostly). There is no full threat list: one (unit, mob) pair at a time.
- Secrets can be passed to the game to draw (`StatusBar:SetValue`,
  `FontString:SetText`, `AbbreviateNumbers`) but comparing, doing
  arithmetic, or truth-testing one (including `v == nil`, `v or x`) is a Lua
  error. `GetThreatStatusColor` does *not* accept secrets from add-on code.

Design that follows: draw live numbers untouched in combat; do all analysis
after combat when values are plain.

## Common bugs in the built-in meter (fix in Stormglass)

| Bug | Stormglass |
|---|---|
| Segments lost on relog (incl. death recaps, interrupt/dispel details) | Save each fight to SavedVariables when combat ends ✅ |
| M+ end segment merges into Overall with auto-reset off | Own fight list, overall stays separate ✅ |
| Spec change + new combat overwrites old segments | Own fight list ✅ |
| Boss intermissions split into new segments | Group by `ENCOUNTER_START`/`END` (todo: merge splits) |
| Showing/hiding needs the options menu | `/storm`, keybind and minimap button (keybind/minimap todo) |
| Can't anchor a second window to the first | Docking (todo) |
| DPS shows 0/1 on the first tick; session calls can throw when tainted | All calls through `pcall`; per-second derived from duration when missing ✅ |

## Wishlist (from forums and reviews)

- Ability breakdown per player ✅ (top spells in tooltip); hits/crits/misses
  are not in the API.
- Per-target split of a spell (`combatSpellDetails`) – todo.
- Death recap that includes healing and mitigation (`C_DeathRecap`) – todo.
- Scorecard after a fight: avoidable damage, interrupts, dispels, deaths ✅
  (chat now, window todo).
- Compare to previous pull ✅ (DPS change vs last pull on the same boss).
- Threat meter ✅ (Blizzard has none for Forever).
- Buff/debuff uptime, resources, friendly fire – not available to add-ons.

## Look

Stormglass copies the art and layout of Blizzard_DamageMeter (Forever
ships it): header `ui-damagemeters-header-bar`, bar fill
`UI-HUD-CoolDownManager-Bar` tinted by class, `ui-damagemeters-bar-shadowbg`
and `-shadowedge` behind each bar, `NumberFontNormal` for names and values,
`GameFontNormalMed1` in the header, 25px bars 4px apart, the quest tracker
collapse button, the shadowless settings cog, `WowStyle1ArrowDropdownTemplate`
for the mode and `WowStyle2DropdownTemplate` for the session, and the
`damagemeters-scalehandle` resize corner. Mode names come from the game's
own `DAMAGE_METER_TYPE_*` strings, so they are localized.

Blizzard's mixins are not reused: they do arithmetic on values that are
secret to add-on code.

## Bug review (December 2026)

Checked against the 1.60.1 API docs and Blizzard's meter source:

- `UnitIsUnit`, `UnitName`, `UnitGroupRolesAssigned`, `UnitClass` can be
  secret in instances; none are compared directly any more (raid threat
  used `UnitIsUnit` in a truth test).
- Truth tests and `== nil` on secrets are errors too; `Secret.lua` has
  `Or` / `Present` for those, used everywhere a value may be secret.
- Dying mid-boss ended "combat" and saved half a fight, then refused the
  real one as a duplicate. Boss fights now save on `ENCOUNTER_END`, and a
  later copy of the same session replaces the earlier one.
- Viewing a saved fight by index showed the wrong fight once history
  trimmed; views now hold the fight itself.
- Deaths mode has one row per death; the scorecard counted amounts.
- Threat in a raid capped at the first five raid units when unsorted; now
  tanks first, then you.
- Threat events were dropped while the threat window was hidden.
- Session IDs restart after a meter reset; the duplicate check now clears.
- DPS/HPS showed total and per-second the wrong way round.
- Blizzard's meter also keeps the server's order (its rank is the list
  position), confirming the in-combat ordering approach.

Second pass (before the first release):

- The session button's own text (the template shows the selected item)
  overlapped our label; it now uses the template's `OverrideText`, and
  shows a saved fight as `#n` since the button is small.
- Picking a saved fight was undone by the next pull; only a fight held
  after an automatic reset now gives way to the live view.
- A collapsed window kept its full height and blocked clicks underneath;
  it now shrinks to the header.
- Resizing could re-anchor the window without saving the anchor, so it
  jumped after a reload; the anchor is saved after resizing.
- Auto-hide could hide the meter while Edit Mode was open.
- A boss fight left without `ENCOUNTER_END` (hearth, disconnect) stopped
  all later fights from saving until the next boss; cleared on loading
  screens.
- Saved data: per-spell detail now for damage, healing and avoidable
  damage only, top 10 spells, to keep the saved file small in raids.

## First in-game test (December 2026)

- "Stormglass has been blocked from an action only available to the
  Blizzard UI" after opening the session dropdown on a Steam Deck. Blizzard's
  menu system, opened from add-on code in Forever's gamepad mode, sets up
  gamepad bindings that run tainted and get Blizzard's crossbar blocked
  (DeckHand hit the same thing). All header menus now use `Choice.lua`,
  ported from DeckHand: lookalike lists opened through
  `GamepadMode.FrameControlsManager:HandlePopupShown`. `Blocked.lua`
  prints what was blocked, if anything still is.
- Live timer showed `[7480:12]`: out of combat the server's session spans
  the login. Like Blizzard's meter, live views only show a timer in combat.
- Numbers like `4.43013…`: now `AbbreviateLargeNumbers` (C, accepts
  secrets), the same formatter as Blizzard's meter: `33,625 (40.3)`.
- Blank session button: the template's own text was used; now a plain
  button with the same art and our own label.

## Full review (December 2026, before 0.1.7)

Bugs and performance:

- Chained pulls lost fights: the save ran 1s after combat and took only
  the newest session. Now every session newer than the last saved one is
  saved (oldest first); sessions that existed before login/reload are
  skipped. Auto reset waits for the whole save (`History:OnSaved`).
- Threat events (per unit, per mob; hundreds a second in raids) each
  scanned up to 42 units twice. Now they set a flag and one driver frame
  updates warning, threat bar, Threat view and window together, at most
  10 times a second, reading the mobs once.
- Saving a fight redrew the live view (re-reading the game's numbers
  after combat); now only when a saved fight is on screen.
- The live timer kept its last value after combat; cleared on leaving
  combat (without re-reading bars).
- The breakdown listened to every mouse click in the game even when
  closed; now only while open.
- Fights were account-wide, so alts' fights mixed and "vs last pull"
  could compare different characters. Now per character
  (`StormglassCharDB`); the old shared list moves to the first character
  that logs in.
- `C_CVar.SetCVar` refuses secure settings (`RequiresNonSecureCVar`);
  the instance-reset checkbox now checks the result and says where to
  change it if refused.

Checked against the 1.60.1 docs: arguments, returns and secret rules of
every call (C_DamageMeter, threat, unit, spell, CVar, AddOns, Settings,
Edit Mode callbacks, gamepad popup entry points). All 536 uses exist.

Conventions added: `## Category: Combat` (Forever's AddOns list groups by
it) and the minimap add-on compartment (`## AddonCompartmentFunc`,
Forever loads its own version): click toggles the meter, right-click
opens settings.

Common meter add-on problems from other Forever meters, and how Stormglass
avoids them: doing arithmetic on secret meter values (Recount, early
Epic Damage Meter) - never done; bars not resizing in combat (Skada) -
secret max values are passed to `SetMinMaxValues`; per-second nil, 0 or
secret on Overall and expired sessions - shown only when present, saved
fights use total / duration; session calls throwing when tainted -
wrapped in `pcall`.

## Resetting and Edit Mode (December 2026)

- The game's only automatic reset is the CVar `damageMeterResetOnNewInstance`
  ("Auto Reset Damage Meter", Advanced Options): new instance only. Stormglass
  shows that same setting and adds "reset after each fight" (never / open
  world / everywhere), done with `C_DamageMeter.ResetAllCombatSessions()`
  after the fight is saved. This resets Blizzard's meter too: same data.
- Edit Mode: `EventRegistry` `EditMode.Enter` / `EditMode.Exit` callbacks;
  sample bars plus `EditModeSystemSelectionTemplate` with its click/drag
  scripts replaced so the Edit Mode manager is never called. Positions are
  not part of Edit Mode layouts (that would need registering as a system,
  which taints Edit Mode).

## Modules

| File | Job |
|---|---|
| `Core.lua` | Namespace, saved settings, event hub, module registry |
| `Secret.lua` | The only place that inspects possibly-secret values |
| `Skin.lua` | Blizzard-meter look: window, header buttons, bars |
| `Source.lua` | `C_DamageMeter` wrapper: live sessions, finished-fight snapshots |
| `History.lua` | Saves fights after combat with boss context, previous-pull lookup |
| `Window.lua` | Meter window: live and saved views, modes, spell tooltip |
| `Threat.lua` | Group threat on target, warning |
| `Insights.lua` | Scorecard (pure `Build` + text `Lines`) |
| `Reset.lua` | Instance reset (game setting) and reset after each fight |
| `EditMode.lua` | Sample bars and selection frames while Edit Mode is open |
| `Options.lua` | Settings page |
| `Commands.lua` | `/storm` |

## Risks / open questions

- Which bosses make threat secret, and whether `UnitName` on party members
  turns secret in instances (handled, but affects labels).
- Whether `GetCombatSessionFromID` keeps a session long enough after combat
  for the 1-second save delay in every case.
