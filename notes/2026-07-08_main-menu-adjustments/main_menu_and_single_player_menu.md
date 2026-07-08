# Feature: Main Menu Restructure + Single Player Menu

**Status:** Not started — design/implementation guide.
**Phase:** Phase 5, per the 2026-07-08 roadmap update ("Change the main menu UI and then actually start building out a Single Player Menu that reflects everything I want").
**Relates to:** `player_color_system.md` (planned, not yet written), `multiplayer_lobby.md` (planned, not yet written), `notes/notes_multiplayer.md`, `notes/completed/2026-05-08/refactor_unit_identity.md`

---

## The Core Design Decisions, Up Front

1. **Color is out of scope for this doc.** The Skirmish player-settings panel gets a color *control*, but it's built as an honest, disabled stub until `player_color_system.md` exists. Reasons this is its own doc: the actual fix requires reworking the player-color shader from "one full `.gdshader`/`.tres` pair per color" (only `orange` and `light_blue` exist today) into a parameterized shader before 6 more colors can be added without 6 more shader files — that's a rendering change, not a menu change.
2. **Race is a UI placeholder only.** There is no multi-faction system in this codebase today — one playable faction exists. The Race control is a disabled dropdown with a single entry, matching how the roadmap itself already marks Handicap as "(not implemented)."
3. **Team gets the same "build the control, stub the effect" treatment as Color**, for a different reason: it turns out Team is *already* broken today for the same root cause as Color. See "A second regression: Team assignment" below. Real per-player team assignment is flagged as a fast-follow, not built here.
4. **Skirmish maps are driven by a small hand-maintained registry**, not a directory scan, so display names, thumbnails, and player-count metadata can be attached deliberately rather than inferred from filenames.
5. **"Load Game" gets two entry points**: a top-level shortcut on the main `TitleScreen` (new), and an entry inside the Single Player submenu (per the roadmap text). Both call the same underlying load, so this is a UI/wiring decision, not two separate features.
6. **Custom Scenario is folded into Skirmish**, per the roadmap's own parenthetical ("Could be folded into Skirmish") — no separate menu entry.
7. **Campaign is a disabled placeholder.** No campaign content or campaign-specific save structure exists yet (the long-term campaign focus is real, per the roadmap, but not this batch). The button exists and does nothing yet, honestly labeled.
8. **No AI opponent exists in this codebase.** Confirmed by search — there is no bot/computer-player logic anywhere. Skirmish, as scoped here, is "configure a map and play," not "play against a computer." See "Skirmish player slots and the AI gap" below for how the panel is still built to not paint you into a corner later.

---

## Background: Current State

### `TitleScreen.gd` today

Four buttons, one of which does real work inline instead of delegating to a submenu:

```gdscript
func _on_single_player_pressed() -> void:
	GameManager.set_game_type(GameManager.SINGLE_PLAYER)
	GameManager.is_loaded_game = false
	if !GameManager.Players.has(0):
	# This needs to be changed, but this has HUGE potential.
		GameManager.Players[0] = {
			"name": "Default Player",
			"id": 1,
			"player_id": 0,
			"color": null,
			"team": 0,
		}
	GameManager.instantiate_teams(1)
	var scene = load("res://maps/SingleplayerTestMap/SingleplayerTestMap.tscn").instantiate()
	get_tree().root.add_child(scene)
	get_tree().set_current_scene(scene)
	self.hide()
```
(`kobolds_rts/ui/TitleScreen.gd:6-27`)

The developer's own comment on line 13 ("This needs to be changed, but this has HUGE potential") is already flagging exactly the spot this doc replaces. Note the dead `"color": null` field — nothing ever reads or sets it today; it's a placeholder from before the unit identity refactor removed the old color path. Leave it `null` for now; `player_color_system.md` will define what actually goes in this dict.

`Multiplayer`, `Options`, and `Exit` are unaffected by this doc.

### The precedent to follow: `MultiplayerSetup.tscn`/`.gd`

This is the existing pattern for "a setup screen that isn't the main menu but isn't gameplay either." It's currently placeholder-grade itself (hardcoded host name at `MultiplayerSetup.gd:79`, hardcoded map load in `start_game()` at line 55, no player-settings UI at all), but its *shape* — a `Control` scene reached via `get_tree().change_scene_to_file()`, with `_on_start_game_pressed()` / `_on_back_pressed()` handlers — is the right shape to reuse for `SkirmishSetup.tscn` below. `multiplayer_lobby.md` will bring this screen itself up to the same standard as what's designed here.

### Save/Load is more complete than it looks, but has exactly one entry point

`SaveLoadManager.gd` (`kobolds_rts/src/globals/SaveLoadManager.gd`) already implements a real single-slot save/load: `save_game()` and `load_game()` serialize/restore the tilemap, units, players, teams, and `GameManager` state to a fixed path:

```gdscript
const save_location = "user://SaveFile.json"
```
(`SaveLoadManager.gd:3`)

The only place that calls it today is `PauseMenu.gd`, meaning you can't load a save without first starting a new game and pausing. This doc adds `TitleScreen`/menu-level entry points that call the *same* `load_game()` — it does not change `SaveLoadManager`'s internals, and it does not add multi-slot support. Multi-slot / campaign-aware saves are explicitly out of scope (see `general_feedback.md`).

### A second regression: Team assignment

`BaseMap._instantiate_players()` spawns one `Player` per entry in `GameManager.Players` and forces team to equal spawn order, ignoring whatever team value was actually set on the player record:

```gdscript
func _instantiate_players():
	var index = 0
	...
	for player_id in GameManager.Players:
		var current_player = PlayerScene.instantiate()
		current_player.player_id = index
		current_player.team = index
		# TODO: Setup proper team management.
		GameManager.Players[player_id].team = index
		GameManager.Players[player_id].player_id = index
		GameManager.Teams[index].players.append(current_player)
		...
```
(`kobolds_rts/maps/templates/BaseMap.gd:37-51`)

That `# TODO: Setup proper team management.` comment is already there, pre-dating this doc. It also means `GameManager.instantiate_teams(number_of_teams)` needs to be called with the actual number of *distinct teams* players will end up on, not just a fixed `1` — with today's code, two players always land on two different teams (index 0 and 1) regardless of what a Team dropdown says, because both the `Player.team` field and `GameManager.Players[id].team` get overwritten right after being set. A working Team control needs `_instantiate_players()` changed to respect the stored value instead of overwriting it, plus `instantiate_teams()` called with the right count — real cross-cutting map-spawn logic, not menu code. Build the Team dropdown now (the roadmap lists it alongside Color/Race/Handicap), but treat it as non-functional until that fast-follow lands, exactly like Color and Race.

### Skirmish player slots and the AI gap

Because there's no AI/computer-player concept anywhere in the codebase, "Skirmish" here can't yet mean "1 human vs. N computer opponents" the way it does in most RTS games. Don't build a full StarCraft/AoE-style slot list (Human / Computer / Closed / Open per row) — that's speculative scope for a system that doesn't exist. Instead, build the player-settings panel as a single row representing the local human player, but back it with a small `slot_type` field (e.g. an enum/string, `"human"` for now) on whatever data structure holds a slot's settings, rather than assuming exactly one player always. That's the one piece of future-proofing worth doing now; a real slot list UI is not.

---

## Proposed Screen Flow

```
TitleScreen
 ├─ Continue                      (new — hidden/disabled if no save exists)
 │    -> SaveLoadManager.load_game()
 ├─ Single Player                 -> SinglePlayerMenu.tscn
 │    ├─ Campaign                 (disabled placeholder, "Coming soon")
 │    ├─ Load Saved Game          -> SaveLoadManager.load_game()  (same call as Continue)
 │    ├─ Skirmish                 -> SkirmishSetup.tscn
 │    │    ├─ Map list            (populated from MapRegistry)
 │    │    ├─ Player settings     (Team [stub], Color [stub], Race [stub], Handicap [stub])
 │    │    ├─ Map preview         (deferred — see "Deferred" below)
 │    │    └─ Start Game / Cancel
 │    └─ Back
 ├─ Multiplayer                   -> MultiplayerSetup.tscn (unchanged by this doc)
 ├─ Options                       -> OptionsScreen.tscn (unchanged)
 └─ Exit
```

---

## What to Build

### 1. A `MapInfo` resource + registry

Create `kobolds_rts/src/globals/MapInfo.gd`:

```gdscript
extends Resource
class_name MapInfo

@export var display_name: String
@export var scene_path: String
@export var min_players: int = 1
@export var max_players: int = 1
@export var thumbnail: Texture2D  # optional; leave null for now, wire up when art exists
```

Create one `.tres` resource per existing map (`SingleplayerTestMap.tres`, `MultiplayerTestMap.tres`) under a new `kobolds_rts/maps/map_info/` folder, populated with the obvious values for the two maps that already exist. This also gives you a concrete place to drop the roadmap's "Add another Single Player Test Map" bullet later — just add a third `.tres`.

Expose the list via a small autoload, `MapRegistry.gd`:

```gdscript
extends Node

@export var maps: Array[MapInfo] = []

func get_single_player_maps() -> Array[MapInfo]:
	return maps.filter(func(m): return m.max_players == 1)

func get_skirmish_maps() -> Array[MapInfo]:
	return maps  # revisit filtering once multiplayer_lobby.md needs its own subset
```

`multiplayer_lobby.md` will reuse this same registry for `MultiplayerSetup.tscn`'s map selection instead of its current hardcoded path.

### 2. `TitleScreen.gd` changes

- Add a `Continue` button above/alongside `Single Player`. On `_ready()`, check `FileAccess.file_exists("user://SaveFile.json")` (or add a small `SaveLoadManager.has_save() -> bool` wrapper around that check, which both `Continue` and the Single Player menu's `Load Saved Game` can call) and hide or disable the button if no save exists — never let it be clickable when there's nothing to load.
- Change `_on_single_player_pressed()` to stop doing the inline `GameManager.Players[0]` setup + direct scene load, and instead push `SinglePlayerMenu.tscn`:
  ```gdscript
  func _on_single_player_pressed() -> void:
  	get_tree().change_scene_to_file("res://ui/SinglePlayerMenu.tscn")
  ```
  The `GameManager.Players[0]` setup and `instantiate_teams()` call move to `SkirmishSetup.gd`'s "Start Game" handler (see below), since that's the point where team/color/race actually get decided now — they don't belong in `TitleScreen` anymore.

### 3. `SinglePlayerMenu.tscn` / `.gd` (new)

A `Control` scene, structurally identical to `MultiplayerSetup.tscn`'s pattern:

- `Campaign` button — `disabled = true`, with a tooltip like "Coming soon."
- `Load Saved Game` button — calls the same load path as `Continue`.
- `Skirmish` button — `get_tree().change_scene_to_file("res://ui/SkirmishSetup.tscn")`.
- `Back` button — returns to `TitleScreen.tscn`.

### 4. `SkirmishSetup.tscn` / `.gd` (new)

- **Map list**: an `ItemList` (or similar) populated from `MapRegistry.get_skirmish_maps()`. Selecting an entry stores the chosen `MapInfo` in a local `selected_map` variable and enables the `Start Game` button (which starts disabled until a map is picked).
- **Player settings panel**, one row for the local human player:
  - `Team` — `OptionButton`, options `"Team 1"`/`"Team 2"`. Wired to a local variable, **not yet connected to any real effect** per the "A second regression" section above. Add a code comment noting it's inert pending the `_instantiate_players()` fast-follow.
  - `Color` — a button/swatch, `disabled = true`, tooltip "Coming in a future update." This is the exact control `player_color_system.md` will make functional.
  - `Race` — `OptionButton` with one disabled entry (whatever the current faction is called, or "Default"). `disabled = true`.
  - `Handicap` — `OptionButton`, `disabled = true`, matching the roadmap's own "(not implemented)" note.
- **Map preview** — deferred; see below. Leave a placeholder `TextureRect` in the scene so the layout doesn't need to be redone later, but don't wire it to anything yet.
- **Start Game** button: builds the `GameManager.Players[0]` dict (moved here from `TitleScreen.gd`) using the selected team, calls `GameManager.instantiate_teams(1)` (still `1` until the team fast-follow — see note above), then loads `selected_map.scene_path`:
  ```gdscript
  func _on_start_game_pressed() -> void:
  	GameManager.set_game_type(GameManager.SINGLE_PLAYER)
  	GameManager.is_loaded_game = false
  	GameManager.Players[0] = {
  		"name": "Default Player",
  		"id": 1,
  		"player_id": 0,
  		"color": null,
  		"team": 0,
  	}
  	GameManager.instantiate_teams(1)
  	var scene = load(selected_map.scene_path).instantiate()
  	get_tree().root.add_child(scene)
  	get_tree().set_current_scene(scene)
  	queue_free()
  ```
- **Cancel** button: returns to `SinglePlayerMenu.tscn`.

### 5. `SaveLoadManager.gd` addition

Add a small helper so `TitleScreen` and `SinglePlayerMenu` don't each duplicate the file-existence check:

```gdscript
func has_save() -> bool:
	return FileAccess.file_exists(save_location)
```

---

## Deferred (mentioned in the roadmap, not built in this doc)

- **Map preview / minimap** — the roadmap itself flags this as "could maybe be deferred? Could be polish." Layout reserves space for it; no implementation here.
- **Hotkeys for menu buttons** — the roadmap explicitly says "do this much later." Not addressed.
- **Handicap** — not implemented anywhere in the codebase; control exists and is disabled.

---

## Common Mistakes to Avoid

**Enabling Color, Race, Handicap, or a "working" Team without real behavior behind them.** Every one of these must render visibly disabled/greyed with an honest tooltip. A clickable-but-inert control reads as a bug; a disabled one reads as "not built yet," which is the truth right now.

**Letting `Continue` or `Load Saved Game` be clickable with no save file present.** `load_game()` will fail against a missing file — gate both entry points on `SaveLoadManager.has_save()`.

**Assuming the Team dropdown does anything today.** It won't, until `_instantiate_players()` in `BaseMap.gd` stops overwriting `team` with spawn index and `instantiate_teams()` is called with the real team count. Don't spend time trying to make the dropdown "work" as part of this doc — that's the fast-follow.

**Building a full multi-slot skirmish lobby (Human/Computer/Closed rows).** There's no AI to put in a Computer slot. Keep the single-human-row panel described above; just don't hardcode away the ability to add a `slot_type` field later.

**Forgetting `PauseMenu.gd`'s existing Save/Load entry points still need to work unchanged.** This doc only adds new call sites to `SaveLoadManager`; it doesn't touch `PauseMenu.gd` or `SaveLoadManager`'s internals.

---

## Implementation Steps

1. Create `MapInfo.gd` resource script and a `.tres` entry each for `SingleplayerTestMap` and `MultiplayerTestMap`.
2. Create the `MapRegistry` autoload, register it in `project.godot`, populate `maps` with the two `.tres` entries above.
3. Add `SaveLoadManager.has_save()`.
4. Add the `Continue` button to `TitleScreen.tscn`/`.gd`, gated on `has_save()`.
5. Change `TitleScreen._on_single_player_pressed()` to push `SinglePlayerMenu.tscn` instead of doing inline setup + scene load.
6. Build `SinglePlayerMenu.tscn`/`.gd`: Campaign (disabled), Load Saved Game, Skirmish, Back.
7. Build `SkirmishSetup.tscn`/`.gd`: map list bound to `MapRegistry.get_skirmish_maps()`, player-settings panel (Team functional-looking-but-inert, Color/Race/Handicap disabled stubs), Start Game (moves the `GameManager.Players[0]` setup here), Cancel.
8. Manually test: fresh install (no save) — confirm `Continue` and `Load Saved Game` are both hidden/disabled; save a game, confirm both become available and both load correctly.
9. Manually test: Single Player -> Skirmish -> pick each existing map -> Start Game -> confirm the correct map loads and play works exactly as it did via the old direct `Single Player` button.
10. Confirm `PauseMenu.gd`'s Save/Load still works unchanged after this refactor (it shouldn't be touched, but verify nothing in `GameManager` state shape changed underneath it).

---

## Definition of Done

- [ ] `MapInfo.gd` + `MapRegistry` autoload exist, with `.tres` entries for both current maps
- [ ] `SaveLoadManager.has_save()` exists and is used by both new Load entry points
- [ ] `TitleScreen.tscn` has a working `Continue` button, correctly hidden/disabled with no save present
- [ ] `TitleScreen._on_single_player_pressed()` pushes `SinglePlayerMenu.tscn` instead of loading a map directly
- [ ] `SinglePlayerMenu.tscn`/`.gd` built: Campaign (disabled), Load Saved Game (functional), Skirmish, Back
- [ ] `SkirmishSetup.tscn`/`.gd` built: map list from the registry, player-settings panel with honest disabled states on Color/Race/Handicap, Team present but documented as inert, Start Game, Cancel
- [ ] Manually verified: no-save state hides/disables both Load entry points; saving then reloading works from both
- [ ] Manually verified: Skirmish -> each map -> Start Game reproduces the old direct-launch behavior
- [ ] `PauseMenu.gd`'s existing Save/Load flow manually re-verified unchanged
- [ ] `player_color_system.md` and the `_instantiate_players()` team fast-follow are tracked as explicit next steps, not silently forgotten
