# Feature: Main Menu Restructure + Single Player Menu

**Status:** In progress — foundation built (scenes, `MapInfo`/`MapRegistry`, `SinglePlayerMenu`), `MapSetup` wiring designed below, not yet implemented. Revised 2026-07-08 after developer clarification on Skirmish vs. Custom Scenario and the Single Player submenu contents; revised again 2026-07-08 after reviewing the developer's actual in-progress implementation.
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

**Built** — actual location is `kobolds_rts/resources/MapInfo.gd` (not `src/globals/`, as this doc originally guessed):

```gdscript
extends Resource
class_name MapInfo

enum Category { SKIRMISH, CUSTOM_SCENARIO }

@export var display_name: String
@export var scene_path: String
@export var category: Category = Category.CUSTOM_SCENARIO
@export var min_players: int = 1
@export var max_players: int = 1
@export var thumbnail: Texture2D = null
```

Two `.tres` resources exist under `kobolds_rts/resources/map_info/`, both with `thumbnail` populated (dummy placeholder art for now, which is exactly the right thing to test the layout with before real art exists):

- `SingleplayerTestMap.tres` — `category = CUSTOM_SCENARIO`, `thumbnail = assets/dummy.png`.
- `MultiplayerTestMap.tres` — `category = CUSTOM_SCENARIO`, `min_players/max_players = 2`, `thumbnail = assets/grass.png`.

**One real bug to fix here, found while reviewing the current implementation:** both `.tres` files are tagged `CUSTOM_SCENARIO` (correct, per this doc's original guidance), but that means a plain `MapRegistry.get_maps(Category.CUSTOM_SCENARIO)` call — which is what the Single Player menu's Custom Scenario screen uses — **would return `MultiplayerTestMap.tres` too**, leaking a multiplayer-only map into the single-player map list. `category` alone isn't enough to distinguish "single-player Custom Scenario" from "multiplayer map that happens to also be Custom Scenario content." Add one more field to `MapInfo.gd`:

```gdscript
@export var for_multiplayer: bool = false
```

Set `for_multiplayer = true` on `MultiplayerTestMap.tres` only, and filter it out wherever the Single Player menu queries the registry (see section 4 below). This keeps `category` and "which mode this map is for" as two independent axes, which is exactly what `multiplayer_lobby.md` will want too — a multiplayer map could someday be tagged either `SKIRMISH` or `CUSTOM_SCENARIO` in its own right, orthogonally to `for_multiplayer`.

No `.tres` exists yet with `category = SKIRMISH` — that's expected. When a real Skirmish-style map (spawn points + terrain only, no scripted content) gets built later, this is where it gets registered; the roadmap's "Add another Single Player Test Map" bullet is really "add another Custom Scenario," per this doc's category split.

**Built** — `kobolds_rts/src/globals/MapRegistry.gd`:

```gdscript
extends Node

@export var maps: Array[MapInfo] = []

func get_maps(category: MapInfo.Category) -> Array[MapInfo]:
	return maps.filter(func(map): return map.category == category)
```

**Blocking gap, found while reviewing the current implementation: `MapRegistry` is not registered as an autoload yet.** `project.godot`'s `[autoload]` section currently only lists `GameManager`, `SaveLoadManager`, `OptionsManager`, and `Utility` — `MapRegistry` is missing, so any code calling `MapRegistry.get_maps(...)` today would fail to resolve. Since `maps` is an `@export`ed array meant to be populated by dragging `.tres` files in via the Inspector (not hardcoded paths in the script — that's the whole point of a "hand-maintained registry" per decision 5), a bare `.gd`-only autoload won't work well here (there's no scene instance to drag resources into). Create a small `MapRegistry.tscn` — a plain `Node` with `MapRegistry.gd` attached — populate its `maps` array in the Inspector with both `.tres` files, and register **that scene** (not the bare script) as the `MapRegistry` autoload in Project Settings → Autoload. This is the one setup step that has to happen before any of section 4's wiring can be tested at all.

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

### 4. `MapSetup.tscn` / `.gd` (foundation built, wiring designed here)

The scene and script both exist with the right shape (`category`/`set_category()`, a `MenuTitle` label already reading `category` in `_ready()`, a `MapItemList` `ItemList`, a `PlayerPanelContainer` with a 4-column `HeaderGridContainer` (Player / Race / Color / Team) and an empty `PlayerVBoxContainer/PlayerGridContainer` meant to hold the actual per-player row, and Start/Back buttons) — but `_populate_map_list()` is currently a `pass` stub, there's no map-selection handling, no preview `TextureRect` yet, and `_on_start_button_pressed()` still has the old hardcoded `TitleScreen` logic (fixed map path, `"team": 0`, no read of anything the player actually picked). Here's how each piece wires up:

**Populating and selecting from the map list.** Query the registry in `_populate_map_list()`, filtering out multiplayer-only maps (per section 1's `for_multiplayer` fix), and handle the empty-list case explicitly:

```gdscript
var current_maps: Array[MapInfo] = []
var selected_map: MapInfo = null

@onready var map_item_list = $MapItemList
@onready var map_preview = $MapPreviewTextureRect  # new node, see below
@onready var start_button = $StartMarginContainer/StartVBoxContainer/Start_Button

func _ready() -> void:
	menu_title.text = "Skirmish" if category == MapInfo.Category.SKIRMISH else "Custom Scenario"
	_populate_map_list()

func _populate_map_list() -> void:
	current_maps = MapRegistry.get_maps(category).filter(func(map): return !map.for_multiplayer)
	map_item_list.clear()
	selected_map = null
	map_preview.texture = null
	start_button.disabled = true
	if current_maps.is_empty():
		map_item_list.add_item("No maps yet")
		map_item_list.set_item_disabled(0, true)
		return
	for map in current_maps:
		map_item_list.add_item(map.display_name)
	map_item_list.select(0)
	_on_map_item_list_item_selected(0)

func _on_map_item_list_item_selected(index: int) -> void:
	selected_map = current_maps[index]
	map_preview.texture = selected_map.thumbnail
	start_button.disabled = false
```

Connect `MapItemList`'s `item_selected` signal to `_on_map_item_list_item_selected` the same way the existing buttons' `pressed` signals are already connected (Node dock → Signals → double-click `item_selected` → connect to this script) — matches the naming convention already used for `_on_start_button_pressed`/`_on_back_button_pressed`.

**Displaying the preview image.** Add a `TextureRect` node to `MapSetup.tscn` (a natural spot is next to `MapItemList`, since they're both about "which map is this"). The dummy `thumbnail` images already on both `MapInfo` resources are exactly what this reads — no need for real art before wiring this up, that's the point of testing with placeholders first. `map_preview.texture = selected_map.thumbnail` above is the entire wiring; the `TextureRect`'s `expand_mode`/`stretch_mode` are a layout detail to eyeball in the editor once real content is showing.

**The player settings row.** Add one static row of controls directly into `PlayerPanelContainer/HeaderVBoxContainer/PlayerVBoxContainer/PlayerGridContainer` (a `GridContainer`, so add children in the same left-to-right order as the header: Player / Race / Color / Team) — a static row, not dynamically generated, since decision 8 above already scoped this to exactly one human player row, not a slot list:
- A `Label` (e.g. "You" or "Player 1") under the "Player" column.
- A disabled `OptionButton` with one item ("Default") under "Race".
- A disabled placeholder control under "Color" — superseded by `player_color_system.md`, not yet built (confirmed: no `ColorPickerDropdown`/`PlayerColorRegistry` exist in the codebase yet), so leave this as a `Button`/`Label` reading something like "Coming soon" for now.
- A `Team` `OptionButton` with two items, `"Team 1"`, `"Team 2"` (indices 0/1 map directly onto the int `team` field) — enabled, but per "A second regression" above, has no effect on actual gameplay yet.

```gdscript
@onready var team_option_button = $PlayerPanelContainer/HeaderVBoxContainer/PlayerVBoxContainer/PlayerGridContainer/TeamOptionButton
```

**Start Game — now reads the real selections instead of hardcoding them:**
```gdscript
func _on_start_button_pressed() -> void:
	GameManager.set_game_type(GameManager.SINGLE_PLAYER)
	GameManager.is_loaded_game = false
	GameManager.Players[0] = {
		"name": "Default Player",
		"id": 1,
		"player_id": 0,
		"color": null,
		"team": team_option_button.selected,
	}
	GameManager.instantiate_teams(1)
	var scene = load(selected_map.scene_path).instantiate()
	get_tree().root.add_child(scene)
	get_tree().set_current_scene(scene)
	queue_free()
```
The two changes from what's there today: `load(selected_map.scene_path)` instead of the hardcoded `SingleplayerTestMap` path, and `"team": team_option_button.selected` instead of a hardcoded `0`. Both values come from state this doc's wiring above already populates (`selected_map` via the map list, `team_option_button` via the player row) — no new state needed. `"color"` stays `null` until `player_color_system.md` lands, and remember the `team` value won't actually change gameplay until the `_instantiate_players()` fast-follow (still unresolved as of this revision — confirmed by re-reading `BaseMap.gd`, the `# TODO: Setup proper team management.` line is still there).

**Cancel/Back** (`_on_back_button_pressed`) already correctly returns to `SinglePlayerMenu.tscn` — no changes needed there.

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

**Forgetting to register `MapRegistry` as an autoload, or registering the bare `.gd` instead of a `.tscn` wrapping it.** Found while reviewing the in-progress implementation — `project.godot` doesn't list `MapRegistry` yet. Since `maps` is meant to be populated by dragging `.tres` files into the Inspector, it needs a scene (`MapRegistry.tscn`) to hold that Inspector state, not just the script.

**Letting a `for_multiplayer` (or equivalent) map leak into the Single Player menu's Custom Scenario list.** Both current test maps are tagged `CUSTOM_SCENARIO` by category — without an orthogonal "is this a multiplayer map" filter, `MultiplayerTestMap` will show up as a playable Custom Scenario option in single player, which it isn't.

**Forgetting `PauseMenu.gd`'s existing Save/Load entry points still need to work unchanged.** This doc only adds new call sites to `SaveLoadManager`; it doesn't touch `PauseMenu.gd` or `SaveLoadManager`'s internals.

---

## Implementation Steps

1. ~~Create `MapInfo.gd` resource script (with the `Category` enum) and a `.tres` entry each for `SingleplayerTestMap` and `MultiplayerTestMap`, both tagged `CUSTOM_SCENARIO`.~~ **Done** — add the `for_multiplayer` field (section 1) and set it `true` on `MultiplayerTestMap.tres`.
2. Create `MapRegistry.tscn` (script already written), populate `maps` in the Inspector, register it as the `MapRegistry` autoload in `project.godot` — **not yet done, currently blocking**.
3. ~~Add `SaveLoadManager.has_save()`.~~
4. ~~Add the `Continue` button to `TitleScreen.tscn`/`.gd`, gated on `has_save()`.~~
5. ~~Change `TitleScreen._on_single_player_pressed()` to push `SinglePlayerMenu.tscn` instead of doing inline setup + scene load.~~
6. ~~Build `SinglePlayerMenu.tscn`/`.gd`: Campaign (disabled), Load Saved Game, View Replay (disabled), Skirmish, Custom Scenario, Back.~~ **Done** (Custom Scenario wired; confirm a `Skirmish` button handler exists too, mirroring `_on_custom_scenario_button_pressed()` with `MapInfo.Category.SKIRMISH`).
7. **In progress** — `MapSetup.tscn`/`.gd`: base scene built (title, map list, player panel headers, Start/Back). Remaining: implement `_populate_map_list()` and the `item_selected` handler, add the preview `TextureRect`, add the player-settings row into `PlayerGridContainer`, update `_on_start_button_pressed()` to use `selected_map.scene_path` and `team_option_button.selected` — all per section 4 above.
8. Manually test: fresh install (no save) — confirm `Continue` and `Load Saved Game` are both hidden/disabled; save a game, confirm both become available and both load correctly.
9. Manually test: Single Player -> Skirmish -> confirm the empty-state message appears (no maps registered yet). Single Player -> Custom Scenario -> confirm only `SingleplayerTestMap` appears (not `MultiplayerTestMap`) -> select it, confirm the preview image updates -> Start Game -> confirm it loads and plays exactly as it did via the old direct `Single Player` button.
10. Confirm `PauseMenu.gd`'s Save/Load still works unchanged after this refactor (it shouldn't be touched, but verify nothing in `GameManager` state shape changed underneath it).

---

## Definition of Done

- [x] `MapInfo.gd` (with `Category` enum) + `.tres` entries for both current maps tagged `CUSTOM_SCENARIO`, with dummy thumbnails
- [ ] `MapInfo.gd` has a `for_multiplayer` field; `MultiplayerTestMap.tres` has it set `true`
- [ ] `MapRegistry.tscn` exists with `maps` populated in the Inspector, and is registered as the `MapRegistry` autoload
- [x] `SaveLoadManager.has_save()` exists and is used by both new Load entry points
- [x] `TitleScreen.tscn` has a working `Continue` button, correctly hidden/disabled with no save present
- [x] `TitleScreen._on_single_player_pressed()` pushes `SinglePlayerMenu.tscn` instead of loading a map directly
- [x] `SinglePlayerMenu.tscn`/`.gd` built: Campaign (disabled), Load Saved Game (functional), View Replay (disabled), Skirmish, Custom Scenario, Back
- [ ] `MapSetup.tscn`/`.gd` fully wired: map list populated and selectable (filtered to exclude `for_multiplayer` maps), preview image updates on selection, player-settings row present with honest disabled states on Race/Color/Handicap, Team present but documented as inert, Start Game reads real selections, Cancel
- [ ] Manually verified: no-save state hides/disables both Load entry points; saving then reloading works from both
- [ ] Manually verified: Skirmish shows the empty-state message; Custom Scenario lists only `SingleplayerTestMap`, preview image updates on selection, Start Game reproduces the old direct-launch behavior
- [ ] `PauseMenu.gd`'s existing Save/Load flow manually re-verified unchanged
- [ ] `player_color_system.md`, the `_instantiate_players()` team fast-follow, and eventually a real Skirmish map are tracked as explicit next steps, not silently forgotten
