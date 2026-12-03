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

## Modules

| File | Job |
|---|---|
| `Core.lua` | Namespace, saved settings, event hub, module registry |
| `Secret.lua` | The only place that inspects possibly-secret values |
| `Source.lua` | `C_DamageMeter` wrapper: live sessions, finished-fight snapshots |
| `History.lua` | Saves fights after combat with boss context, previous-pull lookup |
| `Window.lua` | Meter window: live and saved views, modes, spell tooltip |
| `Threat.lua` | Group threat on target, warning |
| `Insights.lua` | Scorecard (pure `Build` + text `Lines`) |
| `Options.lua` | Settings page |
| `Commands.lua` | `/storm` |

## Risks / open questions

- Order of `combatSources` in combat: assumed to be the server's ranking
  (what the built-in meter shows). Verify in game.
- Which bosses make threat secret, and whether `UnitName` on party members
  turns secret in instances (handled, but affects labels).
- Whether `GetCombatSessionFromID` keeps a session long enough after combat
  for the 1-second save delay in every case.
