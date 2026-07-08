# Feature: Main Menu Restructure + Single Player Menu

**Status:** Not started — design/implementation guide. Revised 2026-07-08 after developer clarification on Skirmish vs. Custom Scenario and the Single Player submenu contents.
**Phase:** Phase 5, per the 2026-07-08 roadmap update ("Change the main menu UI and then actually start building out a Single Player Menu that reflects everything I want").
**Relates to:** `player_color_system.md` (planned, not yet written), `multiplayer_lobby.md` (planned, not yet written), `notes/notes_multiplayer.md`, `notes/completed/2026-05-08/refactor_unit_identity.md`

---

## The Core Design Decisions, Up Front

1. **Color was out of scope for this doc, and is now implemented separately.** The map-setup player-settings panel was originally built with a color *control* as an honest, disabled stub. `player_color_system.md` (written after this doc) replaces that stub with a real, functional `ColorPickerDropdown` and wires it all the way through to the rendered unit — read that doc for the actual color picker/shader work; this doc's "Color" bullet below is superseded by it.
2. **Race is a UI placeholder only.** There is no multi-faction system in this codebase today — one playable faction exists. The Race control is a disabled dropdown with a single entry, matching how the roadmap itself already marks Handicap as "(not implemented)."
3. **Team gets the same "build the control, stub the effect" treatment as Color**, for a different reason: it turns out Team is *already* broken today for the same root cause as Color. See "A second regression: Team assignment" below. Real per-player team assignment is flagged as a fast-follow, not built here.
4. **Skirmish and Custom Scenario are separate categories of the same underlying map-setup flow, not one folded into the other.** Per developer clarification: a **Skirmish** map is "just the map" — spawn points and terrain only, the way Lost Temple (StarCraft) or Arabia (Age of Empires) work, meant to be replayed generically. A **Custom Scenario** map has specific scripted content/triggers (the Banana Blitz concept, or WC3's Defense of the Ancients as the canonical example). Both existing test maps (`SingleplayerTestMap`, `MultiplayerTestMap`) are Custom Scenario content, not Skirmish content — there is no proper Skirmish map yet, and that's fine; the Skirmish list is expected to start empty. Both categories share one setup screen (map list + player settings + start/cancel), parameterized by category, rather than duplicating the scene.
5. **Maps are driven by a small hand-maintained registry**, not a directory scan, tagged with a category (Skirmish / Custom Scenario) so display names, thumbnails, and player-count metadata can be attached deliberately rather than inferred from filenames.
6. **"Load Game" gets two entry points**: a top-level shortcut on the main `TitleScreen` (new), and an entry inside the Single Player submenu (per the roadmap text). Both call the exact same `SaveLoadManager.load_game()` — confirmed self-contained (see "Save/Load" below) — so this is a UI/wiring decision, not two separate features. No multi-slot support is being added; this is explicitly a "make what exists reachable from the menu," not an expansion of Save/Load itself.
7. **Campaign and View Replay are disabled placeholders**, both present as buttons in the Single Player submenu (per the roadmap text listing them there) but doing nothing yet — no campaign content/save structure exists, and View Replay depends on a command-recording system that doesn't exist and the developer has flagged as likely deferred a long time.
8. **No AI opponent exists in this codebase.** Confirmed by search — there is no bot/computer-player logic anywhere. Skirmish/Custom Scenario, as scoped here, mean "configure a map and play," not "play against a computer." See "Map setup player slots and the AI gap" below for how the panel is still built to not paint you into a corner later.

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

This is the existing pattern for "a setup screen that isn't the main menu but isn't gameplay either." It's currently placeholder-grade itself (hardcoded host name at `MultiplayerSetup.gd:79`, hardcoded map load in `start_game()` at line 55, no player-settings UI at all), but its *shape* — a `Control` scene with `_on_start_game_pressed()` / `_on_back_pressed()` handlers — is the right shape to reuse for `MapSetup.tscn` below. `multiplayer_lobby.md` will bring this screen itself up to the same standard as what's designed here.

Also worth reusing: `TitleScreen._on_options_pressed()` already demonstrates the "instantiate manually, call a setter, then add to tree" pattern instead of `change_scene_to_file()`, specifically so a parameter can be handed to the new scene before it enters the tree:

```gdscript
func _on_options_pressed() -> void:
	var present_scene = get_tree().current_scene
	var OptionsScreenScene = preload("res://ui/OptionsScreen.tscn")
	var options_screen = OptionsScreenScene.instantiate()
	options_screen.set_previous_scene(present_scene)
	get_tree().root.add_child(options_screen)
	get_tree().set_current_scene(options_screen)
	visible = false
```
(`TitleScreen.gd:32-39`)

This is exactly the mechanism `MapSetup.tscn` needs to know whether it was opened for Skirmish or Custom Scenario — see "What to Build" below.

### Save/Load is more complete than it looks, and is confirmed self-contained

`SaveLoadManager.gd` already implements a real single-slot save/load. Confirmed by reading `load_game()` in full (`SaveLoadManager.gd:65-139`): it doesn't depend on a game already being in progress at all. It `preload`s `BaseMap.tscn` fresh, instantiates it, rebuilds the tilemap/players/units from the saved data, adds the new `base_map` to `get_tree().root`, makes it the current scene, and only then frees whatever `get_tree().current_scene` happened to be *before* the call (`present_scene.queue_free()` at line 139) — which works identically whether that previous scene was a paused in-progress game (the only way it's invoked today, via `PauseMenu.gd`) or a menu screen. It also unpauses itself correctly regardless of caller: `BaseMap._ready()` sets `get_tree().paused = true` at the very top and `get_tree().paused = false` at the very bottom (`BaseMap.gd:11,35`), which runs synchronously as part of `load_game()` adding `base_map` to the tree — so there's no dependency on `PauseMenu._resume()` (`PauseMenu.gd:90-91`), which just happens to do the same `paused = false` redundantly for its own purposes (closing the pause overlay).

Net effect: **calling `SaveLoadManager.load_game()` directly from a menu-level button works exactly the same as it does from the Pause Menu today.** No caveats, no new plumbing needed in `SaveLoadManager` itself. The only real gap is that nothing outside `PauseMenu.gd` calls it — this doc adds the menu-level call sites.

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

### Map setup player slots and the AI gap

Because there's no AI/computer-player concept anywhere in the codebase, map setup here can't yet mean "1 human vs. N computer opponents" the way it does in most RTS games. Don't build a full StarCraft/AoE-style slot list (Human / Computer / Closed / Open per row) — that's speculative scope for a system that doesn't exist. Instead, build the player-settings panel as a single row representing the local human player, but back it with a small `slot_type` field (e.g. an enum/string, `"human"` for now) on whatever data structure holds a slot's settings, rather than assuming exactly one player always. That's the one piece of future-proofing worth doing now; a real slot list UI is not.

---

## Proposed Screen Flow

```
TitleScreen
 ├─ Continue                      (new — hidden/disabled if no save exists)
 │    -> SaveLoadManager.load_game()
 ├─ Single Player                 -> SinglePlayerMenu.tscn
 │    ├─ Campaign                 (disabled placeholder, "Coming soon")
 │    ├─ Load Saved Game          -> SaveLoadManager.load_game()  (same call as Continue)
 │    ├─ View Replay              (disabled placeholder, "Coming soon" — no command-recording system yet)
 │    ├─ Skirmish                 -> MapSetup.tscn, category = SKIRMISH
 │    │    ├─ Map list            (MapRegistry.get_maps(Category.SKIRMISH) — empty today, see below)
 │    │    ├─ Player settings     (Team [stub], Color [stub], Race [stub], Handicap [stub])
 │    │    ├─ Map preview         (deferred — see "Deferred" below)
 │    │    └─ Start Game / Cancel
 │    ├─ Custom Scenario          -> MapSetup.tscn, category = CUSTOM_SCENARIO
 │    │    └─ (identical layout to Skirmish above, map list shows SingleplayerTestMap)
 │    └─ Back
 ├─ Multiplayer                   -> MultiplayerSetup.tscn (unchanged by this doc)
 ├─ Options                       -> OptionsScreen.tscn (unchanged)
 └─ Exit
```

---

## What to Build

### 1. A `MapInfo` resource + registry, with a category

Create `kobolds_rts/src/globals/MapInfo.gd`:

```gdscript
extends Resource
class_name MapInfo

enum Category { SKIRMISH, CUSTOM_SCENARIO }

@export var display_name: String
@export var scene_path: String
@export var category: Category = Category.CUSTOM_SCENARIO
@export var min_players: int = 1
@export var max_players: int = 1
@export var thumbnail: Texture2D  # optional; leave null for now, wire up when art exists
```

Create one `.tres` resource per existing map under a new `kobolds_rts/maps/map_info/` folder:

- `SingleplayerTestMap.tres` — `category = CUSTOM_SCENARIO` (it has specific test content, not generic spawn-points-only terrain).
- `MultiplayerTestMap.tres` — `category = CUSTOM_SCENARIO`, kept for `multiplayer_lobby.md` to reuse; not shown in the Single Player menu at all since it's a multiplayer map.

No `.tres` exists yet with `category = SKIRMISH` — that's expected. When a real Skirmish-style map (spawn points + terrain only, no scripted content) gets built later, this is where it gets registered; the roadmap's "Add another Single Player Test Map" bullet is really "add another Custom Scenario," per this doc's category split.

Expose the list via a small autoload, `MapRegistry.gd`:

```gdscript
extends Node

@export var maps: Array[MapInfo] = []

func get_maps(category: MapInfo.Category) -> Array[MapInfo]:
	return maps.filter(func(m): return m.category == category)
```

`multiplayer_lobby.md` will reuse this same registry and resource format for `MultiplayerSetup.tscn`'s map selection instead of its current hardcoded path — it may end up wanting its own Skirmish/Custom Scenario split too, but that's that doc's call to make, not this one's.

### 2. `TitleScreen.gd` changes

- Add a `Continue` button above/alongside `Single Player`. On `_ready()`, check `SaveLoadManager.has_save()` (new helper, see below) and hide or disable the button if no save exists — never let it be clickable when there's nothing to load.
- Change `_on_single_player_pressed()` to stop doing the inline `GameManager.Players[0]` setup + direct scene load, and instead push `SinglePlayerMenu.tscn`:
  ```gdscript
  func _on_single_player_pressed() -> void:
  	get_tree().change_scene_to_file("res://ui/SinglePlayerMenu.tscn")
  ```
  The `GameManager.Players[0]` setup and `instantiate_teams()` call move to `MapSetup.gd`'s "Start Game" handler (see below), since that's the point where team/color/race actually get decided now — they don't belong in `TitleScreen` anymore.

### 3. `SinglePlayerMenu.tscn` / `.gd` (new)

A `Control` scene, structurally identical to `MultiplayerSetup.tscn`'s pattern, five buttons in this order (matching the roadmap's own listed order):

- `Campaign` — `disabled = true`, tooltip "Coming soon."
- `Load Saved Game` — calls the same load path as `Continue` (`SaveLoadManager.load_game()`, gated on `has_save()` the same way).
- `View Replay` — `disabled = true`, tooltip "Coming soon."
- `Skirmish` — instantiates `MapSetup.tscn`, calls `map_setup.set_category(MapInfo.Category.SKIRMISH)`, adds to tree, sets as current scene (mirroring `_on_options_pressed()`'s pattern above — needed because `change_scene_to_file()` can't pass a parameter).
- `Custom Scenario` — same as Skirmish, with `MapInfo.Category.CUSTOM_SCENARIO`.
- `Back` — returns to `TitleScreen.tscn`.

### 4. `MapSetup.tscn` / `.gd` (new — replaces the earlier "SkirmishSetup" name from this doc's first draft)

Takes a `category: MapInfo.Category` via a setter called right after instantiation (same pattern as `OptionsScreen.set_previous_scene()`):

```gdscript
var category: MapInfo.Category

func set_category(new_category: MapInfo.Category) -> void:
	category = new_category

func _ready() -> void:
	title_label.text = "Skirmish" if category == MapInfo.Category.SKIRMISH else "Custom Scenario"
	_populate_map_list()
```

- **Screen title** reflects which category it's showing (see `_ready()` above) so it doesn't read as a generic/unfinished screen.
- **Map list**: an `ItemList` (or similar) populated from `MapRegistry.get_maps(category)`. Selecting an entry stores the chosen `MapInfo` in a local `selected_map` variable and enables the `Start Game` button (which starts disabled until a map is picked). **If the list is empty** (expected for Skirmish today), show an explicit label like "No Skirmish maps yet" instead of a blank panel — an empty list with no explanation reads as broken.
- **Player settings panel**, one row for the local human player, identical regardless of category:
  - `Team` — `OptionButton`, options `"Team 1"`/`"Team 2"`. Wired to a local variable, **not yet connected to any real effect** per "A second regression" above. Add a code comment noting it's inert pending the `_instantiate_players()` fast-follow.
  - `Color` — originally specced here as a disabled stub; **superseded by `player_color_system.md`**, which replaces it with a real, enabled `ColorPickerDropdown`.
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
- **A real Skirmish map** (spawn points + terrain only, no scripted content) — content work, not menu work; the Skirmish list is expected to be empty until one exists.

---

## Common Mistakes to Avoid

**Registering the existing test maps as Skirmish maps.** They're Custom Scenario content per the developer's own definition (specific test content, not generic replayable terrain) — tag them `CUSTOM_SCENARIO`, not `SKIRMISH`.

**Leaving an empty Skirmish map list looking like a bug.** Show an explicit "No Skirmish maps yet" message rather than a blank list — it's genuinely empty by design right now, not broken.

**Enabling Race, Handicap, or a "working" Team without real behavior behind them.** Every one of these must render visibly disabled/greyed with an honest tooltip. A clickable-but-inert control reads as a bug; a disabled one reads as "not built yet," which is the truth right now. (Color is the exception — see `player_color_system.md`, which makes it real.)

**Letting `Continue` or `Load Saved Game` be clickable with no save file present.** `load_game()` will fail against a missing file — gate both entry points on `SaveLoadManager.has_save()`.

**Assuming the Team dropdown does anything today.** It won't, until `_instantiate_players()` in `BaseMap.gd` stops overwriting `team` with spawn index and `instantiate_teams()` is called with the real team count. Don't spend time trying to make the dropdown "work" as part of this doc — that's the fast-follow.

**Building a full multi-slot lobby (Human/Computer/Closed rows).** There's no AI to put in a Computer slot. Keep the single-human-row panel described above; just don't hardcode away the ability to add a `slot_type` field later.

**Duplicating the setup screen for Skirmish and Custom Scenario.** They're the same layout with a different map list and a different title — one `MapSetup.tscn` parameterized by category, not two near-identical scenes.

**Forgetting `PauseMenu.gd`'s existing Save/Load entry points still need to work unchanged.** This doc only adds new call sites to `SaveLoadManager`; it doesn't touch `PauseMenu.gd` or `SaveLoadManager`'s internals.

---

## Implementation Steps

1. Create `MapInfo.gd` resource script (with the `Category` enum) and a `.tres` entry each for `SingleplayerTestMap` and `MultiplayerTestMap`, both tagged `CUSTOM_SCENARIO`.
2. Create the `MapRegistry` autoload, register it in `project.godot`, populate `maps` with the two `.tres` entries above.
3. Add `SaveLoadManager.has_save()`.
4. Add the `Continue` button to `TitleScreen.tscn`/`.gd`, gated on `has_save()`.
5. Change `TitleScreen._on_single_player_pressed()` to push `SinglePlayerMenu.tscn` instead of doing inline setup + scene load.
6. Build `SinglePlayerMenu.tscn`/`.gd`: Campaign (disabled), Load Saved Game, View Replay (disabled), Skirmish, Custom Scenario, Back.
7. Build `MapSetup.tscn`/`.gd`: `set_category()` setter, title reflects category, map list bound to `MapRegistry.get_maps(category)` with an empty-state message, player-settings panel (Team functional-looking-but-inert, Color/Race/Handicap disabled stubs), Start Game (moves the `GameManager.Players[0]` setup here), Cancel.
8. Manually test: fresh install (no save) — confirm `Continue` and `Load Saved Game` are both hidden/disabled; save a game, confirm both become available and both load correctly.
9. Manually test: Single Player -> Skirmish -> confirm the empty-state message appears (no maps registered yet). Single Player -> Custom Scenario -> pick `SingleplayerTestMap` -> Start Game -> confirm it loads and plays exactly as it did via the old direct `Single Player` button.
10. Confirm `PauseMenu.gd`'s Save/Load still works unchanged after this refactor (it shouldn't be touched, but verify nothing in `GameManager` state shape changed underneath it).

---

## Definition of Done

- [ ] `MapInfo.gd` (with `Category` enum) + `MapRegistry` autoload exist, with `.tres` entries for both current maps tagged `CUSTOM_SCENARIO`
- [ ] `SaveLoadManager.has_save()` exists and is used by both new Load entry points
- [ ] `TitleScreen.tscn` has a working `Continue` button, correctly hidden/disabled with no save present
- [ ] `TitleScreen._on_single_player_pressed()` pushes `SinglePlayerMenu.tscn` instead of loading a map directly
- [ ] `SinglePlayerMenu.tscn`/`.gd` built: Campaign (disabled), Load Saved Game (functional), View Replay (disabled), Skirmish, Custom Scenario, Back
- [ ] `MapSetup.tscn`/`.gd` built and shared between both categories: category-aware title and map list (with empty-state handling), player-settings panel with honest disabled states on Color/Race/Handicap, Team present but documented as inert, Start Game, Cancel
- [ ] Manually verified: no-save state hides/disables both Load entry points; saving then reloading works from both
- [ ] Manually verified: Skirmish shows the empty-state message; Custom Scenario -> `SingleplayerTestMap` -> Start Game reproduces the old direct-launch behavior
- [ ] `PauseMenu.gd`'s existing Save/Load flow manually re-verified unchanged
- [ ] `player_color_system.md`, the `_instantiate_players()` team fast-follow, and eventually a real Skirmish map are tracked as explicit next steps, not silently forgotten
