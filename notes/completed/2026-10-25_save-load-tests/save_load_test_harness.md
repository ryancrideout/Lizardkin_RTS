# Automated Save/Load Tests + CI (2026-10-25)

**Status:** Plan, not started. No code written.
**Scope:** save/load only. Other systems can join the same harness later, but they're explicitly out of scope here.
**Relates to:** `src/globals/SaveLoadManager.gd`, `ui/PauseMenu.gd:76-91` (where a save is assembled today), `ui/SinglePlayerMenu.gd:21`, `notes/notes_multiplayer.md` Issue 3 (`randf()` determinism), `notes/2026-09-20_right-click-attack-target/right_click_attack_target.md` (the save/load section for `ATTACK` commands), `notes/2026-09-20_right-click-attack-target/right_click_review_2_and_follow.md` (`FOLLOW` commands, which are remapped the same way via `Command.targets_unit()`).

**Why:** save/load is where bugs keep slipping through. Every new field on `Unit` (or a component) has to be added to `unit_data`, `save_units()`, `load_data()`, and sometimes the cross-reference loop in `load_game()`. Forgetting one fails silently, and you only find out by playing, saving, reloading, and noticing something is off. A test that saves, reloads, and compares catches all of that automatically.

---

## Tool: GUT

**Use GUT (Godot Unit Test) 9.6.1 with Godot 4.6.** A friend's project runs this exact pair, so it's a known-good starting point. Still confirm it on https://gut.readthedocs.io/en/v9.6.1/Install.html. **Pin the version and write it down here.** Upgrade GUT on purpose, in its own PR, never as a side effect of something else.
- Install through the AssetLib, or copy into `kobolds_rts/addons/gut/`, then enable it under Project Settings → Plugins.
- **Commit `addons/gut/`**, because CI needs it in the repo.
- Tests go in `kobolds_rts/test/` as scripts that `extend GutTest`, with functions named `test_*`.
- Runs headless from the command line, with a non-zero exit code on failure, which is what CI needs.

**Use a `.gutconfig.json`** beside `project.godot` (`kobolds_rts/.gutconfig.json`). GUT reads it by default, so the local command, the CI step, and the pre-push hook all stay short and identical:

```json
{
  "dirs": ["res://test"],
  "include_subdirs": true,
  "should_exit": true
}
```

```sh
# from kobolds_rts/. On macOS "godot" isn't on PATH by default. Either alias it, or use
# /Applications/Godot.app/Contents/MacOS/Godot
godot --headless -s addons/gut/gut_cmdln.gd

# One file only (the empty -gdir= clears the config's dirs):
godot --headless -s addons/gut/gut_cmdln.gd -gdir= -gtest=res://test/unit/test_save_logic.gd

# Optional, for CI: machine-readable results
godot --headless -s addons/gut/gut_cmdln.gd -gjunit_xml_file=results.xml
```

**Reading results (from the friend's experience):**
- **Check the test count, not only pass/fail.** A run that finds zero tests (wrong path, a typo in `dirs`, a script missing `extends GutTest`) shows no failures, and that proves nothing. When CI goes green for the first time, look at the count once.
- **Tests with no assertions get reported as "risky"/pending, not passed.** Don't count them as coverage.
- **Errors during a test.** Recent GUT versions can fail a test on an unexpected `push_error()` or engine error. If a test deliberately triggers an error (for example, loading a corrupt or outdated save fixture), assert it with GUT's error assertions (see the docs for your version). Don't silence error logging to get a green run.

**Keep tests out of the shipped game.** There's no `export_presets.cfg` yet. When you create one, add `test/*, addons/gut/*, .gutconfig.json` to each preset's exclude filter (Export → Resources → "Filters to exclude files/folders"). `test/` is already its own folder, separate from gameplay code, so one filter covers it.

**Never touch real user data.** Under the test runner, `user://` is the same folder the game uses. `SaveFile.json` is covered by Step 0 #4 below. `OptionsManager` also writes `user://Options.json`. Don't let any test call its save path, or your real settings will get overwritten.

**Scope reminder:** headless GUT proves logic, scene wiring, and data survive. It doesn't prove visuals, feel, or real mouse input, so keep playtesting.

The alternative, gdUnit4, is better at simulating mouse and keyboard input. Save/load tests don't need input, so GUT's simpler setup wins here.

**Not relevant to us:** Godot's own "unit testing" doc (`docs.godotengine.org/.../engine_details/architecture/unit_testing.html`) covers the **C++ engine's** internal tests, for people contributing to Godot itself. Its "export templates can't be tested" caveat doesn't apply to GUT or to game code. The friend's Python `dev.py` / game-kit launcher (an isolated copy of the project, an `errors.json` contract) is their repo's own addition. It's not needed here. Revisit only if tests start colliding with editor state or user data.

---

## Step 0: prep refactors (make save/load testable)

Today, saving and loading are tied to the UI and the disk. Each change below is small and doesn't change gameplay behaviour (except #5, which fixes a real bug). Do them in order; each one builds on the previous.

**Where things end up:**

| Function (all in `SaveLoadManager.gd`) | Who calls it | Touches disk? |
|---|---|---|
| `build_save_data(game_root) -> Dictionary` | `save_current_game()`, tests | no |
| `write_save_file(data)` | `save_current_game()` | yes |
| `save_current_game(game_root)` | `PauseMenu` | yes |
| `read_save_file() -> Variant` | `load_game()` | yes |
| `load_from_data(data) -> Node` | `load_game()`, tests | no |
| `load_game()` | `PauseMenu`, `SinglePlayerMenu` | yes |

Tests only ever call the two "no disk" functions in the middle of the save and load paths.

### 1. Move the save sequence out of the pause menu

Right now `PauseMenu._on_save_game_pressed()` does the whole save itself: it walks the scene tree, finds the `GameManager` autoload, the tilemap, the players, and the units, and calls five `SaveLoadManager` functions in order. A test would have to copy that loop, and the copy would drift from the real one.

**Before** (`ui/PauseMenu.gd`, `_on_save_game_pressed`):

```gdscript
func _on_save_game_pressed() -> void:
	var units_to_save: Array = []
	for root_scene in get_tree().root.get_children():
		if root_scene.name == "GameManager":
			SaveLoadManager.save_game_manager_data()
		
		if root_scene.is_in_group("Game"):
			# Iterate over the game scenes
			for child in root_scene.get_children():
				if child.is_in_group("TileMap"):
					SaveLoadManager.save_tilemap_location(child.scene_file_path)

				if child.is_in_group("Player"):
					SaveLoadManager.save_player_data(child)
					
				if child.is_in_group("Unit"):
					units_to_save.append(child)
					
	SaveLoadManager.save_units(units_to_save)
	SaveLoadManager.save_game()
```

**After** (`ui/PauseMenu.gd`):

```gdscript
func _on_save_game_pressed() -> void:
	SaveLoadManager.save_current_game(get_tree().get_first_node_in_group("Game"))
```

**New** (`src/globals/SaveLoadManager.gd`):

```gdscript
func save_current_game(game_root: Node) -> void:
	# GameManager is an autoload, so it's always there. No need to search the tree for it.
	save_game_manager_data()

	var units_to_save: Array = []
	for child in game_root.get_children():
		if child.is_in_group("TileMap"):
			save_tilemap_location(child.scene_file_path)
		if child.is_in_group("Player"):
			save_player_data(child)
		if child.is_in_group("Unit"):
			units_to_save.append(child)

	save_units(units_to_save)
	save_game()
```

Why `get_first_node_in_group("Game")` and not `get_tree().current_scene`: the old loop found the game by group, so this keeps exactly that behaviour. (The Options screen temporarily becomes the current scene, so `current_scene` isn't always the game.)

**Check:** save in-game, load it, and confirm it behaves exactly as before.

### 2. Split "build the save data" from "write it to disk"

`save_current_game()` still builds and writes in one go. Tests want the dictionary without the file.

**Replace `save_current_game()` and `save_game()` with these three** (`SaveLoadManager.gd`):

```gdscript
func save_current_game(game_root: Node) -> void:
	write_save_file(build_save_data(game_root))

# Builds the save dictionary from the live game. Doesn't touch the disk. This is the
# snapshot the tests compare.
func build_save_data(game_root: Node) -> Dictionary:
	# Start clean, in case a previous build was interrupted halfway.
	_clear_contents_to_save()

	save_game_manager_data()
	var units_to_save: Array = []
	for child in game_root.get_children():
		if child.is_in_group("TileMap"):
			save_tilemap_location(child.scene_file_path)
		if child.is_in_group("Player"):
			save_player_data(child)
		if child.is_in_group("Unit"):
			units_to_save.append(child)
	save_units(units_to_save)

	# Deep copy, so clearing below (or a later save) can't change what we hand back.
	var snapshot: Dictionary = contents_to_save.duplicate(true)
	_clear_contents_to_save()
	return snapshot

func write_save_file(data: Dictionary) -> void:
	var file = FileAccess.open(save_location, FileAccess.WRITE)
	file.store_var(data)
	file.close()
```

The old `save_game()` is now gone. Its only caller was the pause menu, which goes through `save_current_game()` after step 1. Its `_clear_contents_to_save()` call moved into `build_save_data()`.

### 3. Split "read the file" from "load the data", and let the caller free the old scene

Two problems with `load_game()` today:

- It reads the file and builds the game in one function, so a test can't load from an in-memory dictionary.
- It frees whatever the current scene is (`present_scene.queue_free()` at the bottom). Under GUT the current scene is GUT's own runner, or nothing at all (GUT's command-line runner `addons/gut/gut_cmdln.gd` is a `SceneTree` script). So a test that calls the loader either frees its own test framework or crashes on `null.queue_free()`.

The fix: `load_from_data()` builds the new game and **returns** it, and freeing the old scene becomes the caller's job.

**Replace `load_game()` with these three** (`SaveLoadManager.gd`):

```gdscript
# What the menus call. Same behaviour as before: read the file, build the game, free the old scene.
func load_game() -> void:
	var data = read_save_file()
	if data == null:
		return
	# Grab this BEFORE load_from_data(), which makes the new game the current scene.
	var present_scene = get_tree().current_scene
	load_from_data(data)
	present_scene.queue_free()

# Returns the saved Dictionary, or null if there's no save file.
func read_save_file():
	if not FileAccess.file_exists(save_location):
		return null
	var file = FileAccess.open(save_location, FileAccess.READ)
	var data = file.get_var()
	file.close()
	return data

# Builds a whole game from a save dictionary and makes it the current scene. Doesn't touch
# the disk and doesn't free anything, so the caller decides what happens to the old scene.
func load_from_data(data: Dictionary) -> Node:
	# Deep copy: loading mutates command dicts in place (see _resolve_command_target()),
	# and that must never leak back into the caller's dictionary. In a test, the caller's
	# dictionary is snapshot A.
	var save_data: Dictionary = data.duplicate(true)

	var BaseMapScene = preload("res://maps/templates/BaseMap.tscn")
	var base_map = BaseMapScene.instantiate()
	base_map.name = "Game"
	base_map.add_to_group("Game")
	GameManager.is_loaded_game = true
	
	# Add the tile map to the base map.
	var TileMapScene = load(save_data.TileMapLocation)
	var tile_map = TileMapScene.instantiate()
	tile_map.add_to_group("TileMap")
	base_map.add_child(tile_map)

	# Set Game Manager Information - first we clear it.
	GameManager.clear_data()
	GameManager.load_data(save_data.GameManager)
	
	var PlayerScene = preload("res://src/player/Player.tscn")
	for player in save_data.Players:
		var player_object = PlayerScene.instantiate()
		player_object.add_to_group("Player")
		player_object.load_data(player)
		base_map.add_child(player_object)
		
	# Add the base_map to the root and make it the current scene.
	get_tree().root.add_child(base_map)
	get_tree().set_current_scene(base_map)
	
	# Instantiate the units
	var unit_parameters = {}
	for i in save_data.Units.size():
		var unit = save_data.Units[i]
		var UnitScene = load(unit.unit_file_location)
		var unit_object = UnitScene.instantiate()
		unit_object.add_to_group("Unit")
		unit_object.set_position(unit.position)
		unit_object.set_load_state(unit.state)
		base_map.add_child(unit_object)
		unit_object.load_movement_target(unit.movement_target)
		unit_object.load_data(unit)
		# Prep variables to set unit attackers. Keyed by save-time index
		unit_parameters[i] = {
			"attackers" = [],
			"unit_object" = unit_object,
			"possible_target_indices" = unit.possible_target_indices,
		}
	
	# Set the attackers for the units
	for i in save_data.Units.size():
		var unit = save_data.Units[i]
		if unit.attack_target_index != null:
			var attacking_unit = unit_parameters[i].unit_object
			unit_parameters[unit.attack_target_index].attackers.append(attacking_unit)
	
	# Set the attack_target parameter and possible_targets for units
	for key in unit_parameters.keys():
		var parameters = unit_parameters[key]
		var unit_instance = parameters.unit_object
		for attacker in parameters.attackers:
			attacker.targeting.set_target(unit_instance)
		# Add the units in the possible targets
		for target_index in parameters.possible_target_indices:
			unit_instance.vision.possible_targets.append(unit_parameters[target_index].unit_object)
		# Resolve any queued/active ATTACK command's target back into a real NodePath -
		# can't do this during the instantiation pass above, since a queued command may
		# reference a unit with a higher save-index that doesn't exist yet at that point.
		_resolve_command_target(unit_instance.state_machine.active_command, unit_parameters)
		for command_dict in unit_instance.state_machine.command_queue:
			_resolve_command_target(command_dict, unit_parameters)
	
	base_map.instantiate_units()
	return base_map
```

What changed in the body compared with the old `load_game()`, so you can diff it by eye:
- The `if FileAccess.file_exists(...)` wrapper and file reading are gone (they live in `read_save_file()` now), so everything is one indent level shallower.
- `var save_data = data.duplicate()` became `data.duplicate(true)` (deep).
- `var present_scene = get_tree().current_scene` and `present_scene.queue_free()` are gone (they live in `load_game()` now).
- `return base_map` at the end.

The menus (`PauseMenu._on_load_game_pressed()`, `SinglePlayerMenu._on_load_saved_game_button_pressed()`) don't change. They still call `load_game()`.

### 4. Make the save path overridable

Under the test runner, `user://` is the same folder the game uses, so any test that writes a file would overwrite your real save.

**Before:**

```gdscript
const save_location = "user://SaveFile.json"
```

**After:**

```gdscript
const DEFAULT_SAVE_LOCATION = "user://SaveFile.json"
var save_location: String = DEFAULT_SAVE_LOCATION
```

`has_save()`, `read_save_file()`, and `write_save_file()` already read `save_location`, so nothing else changes. A file-level test then looks like:

```gdscript
func before_each():
	SaveLoadManager.save_location = "user://test_save.dat"

func after_each():
	DirAccess.remove_absolute(SaveLoadManager.save_location)
	SaveLoadManager.save_location = SaveLoadManager.DEFAULT_SAVE_LOCATION
```

(Side note: the file says `.json`, but `store_var()` writes Godot's binary format. Harmless, just misleading. Renaming it would orphan existing saves, so leave it unless you decide old saves don't matter.)

### 5. Fix shared arrays in the save templates (real bug), and reset state between tests

**The bug.** `save_units()` builds each unit's entry with `unit_data.duplicate()`. That's a **shallow** copy, so the `command_queue: []` array inside it is the *same array* for every unit, and also the same array as the template's. Then:

```gdscript
for command_dict in unit.state_machine.command_queue:
	unit_data_copy.command_queue.append(...)   # appends to the ONE shared array
```

Result: every unit in the save gets **every** unit's shift-queued commands, and since the template `unit_data` is never reset, the list also keeps growing with each save in the same session. On load, `Unit.load_data()` appends all of them to each unit's queue. This only shows up when someone has shift-queued commands at save time, which is why playtesting hasn't caught it. It's exactly the kind of bug Level 2 is for. (`valid_commanders` and `possible_target_indices` are safe only because they get reassigned, not appended to.)

`save_game_manager_data()` has the same pattern with `game_manager_data.duplicate()`: its `Players`/`Teams` arrays are the template's own arrays. It only works today because `_clear_contents_to_save()` replaces the template after each save.

**Fix 1**, in `save_units()`:

```gdscript
		var unit_data_copy = unit_data.duplicate(true)   # was: unit_data.duplicate()
```

**Fix 2**, in `save_game_manager_data()`:

```gdscript
	var game_manager_data_copy = game_manager_data.duplicate(true)   # was: game_manager_data.duplicate()
```

**Fix 3**, `_clear_contents_to_save()`: put back the missing `current_map_scene_path` key, so the reset template matches the original one:

```gdscript
func _clear_contents_to_save():
	# Empty out "contents_to_save" as well as other relevant data needed for saving.
	contents_to_save = {
		"TileMapLocation": "",
		"Units": [],
		"Players": [],
		"ScoreManagers": [],
		"GameManager": {},
	}
	
	game_manager_data = {
		"game_type": "",
		"current_map_scene_path": "",
		"Players": [],
		"Teams": [],
	}
```

(With Fix 2 in place, `game_manager_data` is never mutated anymore, so resetting it is just belt and braces.)

**Reset between tests.** `GameManager` and `SaveLoadManager` are autoloads, so state leaks from one test into the next. Every test file that touches save/load starts with:

```gdscript
func before_each():
	GameManager.clear_data()            # Players, Teams (frees score managers), game_type
	GameManager.is_loaded_game = false  # clear_data() doesn't reset this one
	SaveLoadManager._clear_contents_to_save()
```

**Check after step 5:** in-game, shift-queue a few moves on one unit, leave another unit idle, save, load. Before the fix, the idle unit wanders off on the first unit's route. After the fix, it stays put.

---

## Level 1: pure logic tests (an evening)

These need no scenes or maps. File: `test/unit/test_save_logic.gd`.

```gdscript
extends GutTest

# Saves store these enums as raw ints. Inserting a value (instead of appending)
# silently corrupts every older save, so pin the current values.
func test_enums_are_append_only():
	assert_eq(Command.Type.ATTACK, 6)
	assert_eq(Command.Type.FOLLOW, 7)
	assert_eq(UnitStateMachine.Commands.ATTACK, 5)
	assert_eq(UnitStateMachine.Commands.FOLLOW, 6)
	assert_eq(UnitStateMachine.State.DYING, 4)

# Only unit-targeting commands get their target_path remapped on save/load.
func test_targets_unit():
	assert_true(Command.targets_unit(Command.Type.ATTACK))
	assert_true(Command.targets_unit(Command.Type.FOLLOW))
	assert_false(Command.targets_unit(Command.Type.MOVE))
	assert_false(Command.targets_unit(Command.Type.ATTACK_MOVE))
	assert_false(Command.targets_unit(Command.Type.PATROL))

func test_command_dict_round_trip():
	var original := Command.new(Command.Type.ATTACK, Vector2(10, 20), 1234, NodePath("/root/Game/Kobold"))
	var copy := Command.from_dict(original.to_dict())
	assert_eq(copy.type, original.type)
	assert_eq(copy.position, original.position)
	assert_eq(copy.timestamp, original.timestamp)
	assert_eq(copy.target_path, original.target_path)

func test_old_command_dict_without_target_path_still_loads():
	var copy := Command.from_dict({"type": Command.Type.MOVE, "position": Vector2.ZERO, "timestamp": 0})
	assert_eq(copy.target_path, NodePath())

func test_attack_target_survives_index_round_trip():
	# Plain nodes are enough: these helpers only use get_node_or_null()/get_path().
	var attacker = add_child_autofree(Node2D.new())
	var target = add_child_autofree(Node2D.new())
	var index_by_instance_id := {attacker.get_instance_id(): 0, target.get_instance_id(): 1}
	var command := Command.new(Command.Type.ATTACK, Vector2.ZERO, 0, target.get_path()).to_dict()

	var saved := SaveLoadManager._prepare_command_dict_for_save(command, attacker, index_by_instance_id)
	assert_false(saved.has("target_path"))
	assert_eq(saved.target_index, 1)

	var unit_parameters := {0: {"unit_object": attacker}, 1: {"unit_object": target}}
	SaveLoadManager._resolve_command_target(saved, unit_parameters)
	assert_eq(saved.target_path, target.get_path())

func test_follow_target_survives_index_round_trip():
	var follower = add_child_autofree(Node2D.new())
	var leader = add_child_autofree(Node2D.new())
	var index_by_instance_id := {follower.get_instance_id(): 0, leader.get_instance_id(): 1}
	var command := Command.new(Command.Type.FOLLOW, Vector2.ZERO, 0, leader.get_path()).to_dict()

	var saved := SaveLoadManager._prepare_command_dict_for_save(command, follower, index_by_instance_id)
	assert_false(saved.has("target_path"))
	assert_eq(saved.target_index, 1)

	var unit_parameters := {0: {"unit_object": follower}, 1: {"unit_object": leader}}
	SaveLoadManager._resolve_command_target(saved, unit_parameters)
	assert_eq(saved.target_path, leader.get_path())

func test_dead_attack_target_saves_as_minus_one():
	var attacker = add_child_autofree(Node2D.new())
	var command := Command.new(Command.Type.ATTACK, Vector2.ZERO, 0, NodePath("/root/Gone")).to_dict()
	var saved := SaveLoadManager._prepare_command_dict_for_save(command, attacker, {})
	assert_eq(saved.target_index, -1)
```

These run with no prep refactors at all, so they're the quickest way to get the CI pipeline green.

---

## Level 2: save → load → save, compare (a weekend)

This is the main event. It needs all of Step 0 done first.

### The idea in plain terms

A save file is a big Dictionary that describes the game. If save/load is correct, then "save the game, load that save, save again" should give you **the same Dictionary twice**. Any key that comes out different is a value that didn't survive the trip.

```
 start a real game on a map
          │
          ▼
 snapshot A = build_save_data(game)        ← "save"  (in memory, no file)
          │
 free the original game
          │
          ▼
 loaded = load_from_data(snapshot A)       ← "load"  (in memory, no file)
          │
 wait 2 physics frames                     (deferred setup runs, e.g. load_state)
          │
          ▼
 snapshot B = build_save_data(loaded)      ← "save again"
          │
          ▼
 assert A == B, key by key
```

A few details worth knowing:

- **No file is involved.** Step 0 split the disk part out, so the test uses `build_save_data()` and `load_from_data()` directly. Faster, and it can't touch your real save. (The disk part is three lines of `FileAccess` and doesn't need a round-trip test.)
- **Why compare save-to-save instead of checking live units?** Because the save Dictionary already *is* the list of everything that's supposed to survive. When you add a key to `unit_data`, every Level 2 test starts checking it automatically, with no test changes.
- **Why free the original before loading?** The real `load_game()` keeps both games alive for one frame. In a test, two copies of every unit in the `"Unit"` group (vision, targeting, `GameManager` lookups) could interfere with each other for the 2 frames we wait, so free it first.
- **What it can't catch:** a field that was **never added to `unit_data`** at all. It's missing from A *and* B, so they still match. The "Closing the gap" test further down covers that case.

### Do I need a test map?

**Not to start.** `maps/SingleplayerTestMap/SingleplayerTestMap.tscn` already works as one: 2 teams (player 0 on the left, player 1 on the right), 12 units, and three unit types (Lizardkin, LizardkinScout, Deathknight). That's enough to get the idle and mid-move tests going.

Make a dedicated `test/fixtures/SaveLoadTestMap.tscn` later, if either of these starts to bite:
- You edit SingleplayerTestMap for manual playtesting (move units, add some), and tests break or start meaning something different. A map that only tests use never changes by accident.
- A scenario needs a specific setup, like two enemy units already in vision range of each other at frame 0.

Whichever map you use, don't hard-code the unit count in many places. Use one constant like `EXPECTED_UNIT_COUNT` so a map edit is a one-line test fix.

### How a new (not loaded) game starts today

`ui/MapSetup.gd`, `_on_start_button_pressed()`, does this:

1. `GameManager.set_game_type(SINGLE_PLAYER)`, `is_loaded_game = false`, `current_map_scene_path = <map>`.
2. Adds one entry to `GameManager.Players[0]` (name, network id, player_id, color id, team).
3. Instantiates the map scene, adds it to the root, and makes it the current scene.
4. The map's root node is a `BaseMap`, so its `_ready()` creates the `Player` nodes, teams and score managers, and assigns units to owners.

The test helper below does exactly those steps, so the test starts a game the same way the menu does.

### File layout

```
kobolds_rts/test/
  helpers/
    SaveCompare.gd                      # compares two save dicts, reports paths of differences
  integration/
    test_save_load_round_trip.gd        # the scenarios
  unit/
    test_save_logic.gd                  # Level 1
    test_unit_fields_are_saved.gd       # "Closing the gap", below
```

### The test file, with the idle test written out in full

`test/integration/test_save_load_round_trip.gd`:

```gdscript
extends GutTest

const MAP_PATH := "res://maps/SingleplayerTestMap/SingleplayerTestMap.tscn"
const EXPECTED_UNIT_COUNT := 12

var _game: Node = null

func before_each():
	GameManager.clear_data()
	GameManager.is_loaded_game = false
	SaveLoadManager._clear_contents_to_save()

func after_each():
	if is_instance_valid(_game):
		_game.queue_free()
	_game = null
	GameManager.clear_data()       # frees the score managers, which live under root, not the map
	get_tree().paused = false      # BaseMap._ready() pauses; make sure no test leaves it paused
	await get_tree().process_frame # let queue_free() actually happen before the next test


# ---------------------------------------------------------------------------
# Scenarios
# ---------------------------------------------------------------------------

func test_round_trip_idle_units():
	_game = await _start_test_game()

	var before := SaveLoadManager.build_save_data(_game)

	# Sanity checks on snapshot A. Without these, a bug that saves NOTHING would pass,
	# because an empty save equals an empty save.
	assert_eq(before.Units.size(), EXPECTED_UNIT_COUNT, "unit count in snapshot A")
	assert_eq(before.Players.size(), 1, "player count in snapshot A")
	# This test is about idle units. If units start fighting on their own before the
	# snapshot, the setup is wrong (not save/load), so say so clearly.
	for unit in before.Units:
		assert_eq(unit.state, UnitStateMachine.State.IDLE, "every unit should be idle in snapshot A")

	var after := await _save_load_save(before)

	SaveCompare.assert_same(self, before, after)


# Example of a second scenario, to show the pattern: do something, let it run, round-trip.
func test_round_trip_mid_move():
	_game = await _start_test_game()
	var mover = _game.get_node("lizardkin")
	_issue(mover, Command.Type.MOVE, Vector2(200, 100))
	await wait_physics_frames(20)   # long enough to be moving, short enough not to arrive

	var before := SaveLoadManager.build_save_data(_game)
	var mover_index := _unit_index(_game, mover)
	assert_eq(before.Units[mover_index].state, UnitStateMachine.State.MOVING, "precondition: still moving")

	var after := await _save_load_save(before)

	SaveCompare.assert_same(self, before, after)


# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

# Starts a new single-player game the same way MapSetup._on_start_button_pressed() does.
func _start_test_game() -> Node:
	GameManager.set_game_type(GameManager.SINGLE_PLAYER)
	GameManager.is_loaded_game = false
	GameManager.current_map_scene_path = MAP_PATH
	GameManager.Players[0] = {
		"name": "Test Player",
		"id": 1,
		"player_id": 0,
		"color": PlayerColorRegistry.options[0].id,
		"team": 0,
	}

	var game = load(MAP_PATH).instantiate()
	get_tree().root.add_child(game)       # BaseMap._ready() runs here: players, teams, owners
	get_tree().set_current_scene(game)
	# The state machine sets its starting state with call_deferred(), and vision/fog
	# set up over the first frames. Let that settle before anyone snapshots.
	await wait_physics_frames(2)
	return game

# Frees the current game, loads snapshot A into a fresh game, waits for deferred setup,
# and returns snapshot B. Also points _game at the new game so after_each() frees it.
func _save_load_save(snapshot_a: Dictionary) -> Dictionary:
	_game.queue_free()
	await get_tree().process_frame
	_game = SaveLoadManager.load_from_data(snapshot_a)   # deep-copies internally (Step 0 #3)
	await wait_physics_frames(2)                          # load_state is applied via call_deferred
	return SaveLoadManager.build_save_data(_game)

# Issues a command the same way Player does: a Command turned into a Dictionary,
# handed to the unit's state machine.
func _issue(unit: Node, type: Command.Type, position: Vector2, target: Node = null, shift := false) -> void:
	var target_path := target.get_path() if target != null else NodePath()
	var command := Command.new(type, position, Time.get_ticks_msec(), target_path)
	unit.state_machine.process_command(command.to_dict(), shift)

# The unit's index in the save's Units list (build_save_data() walks the game's children in order).
func _unit_index(game: Node, unit: Node) -> int:
	return game.get_children().filter(func(c): return c.is_in_group("Unit")).find(unit)
```

Notes on that file:
- `wait_physics_frames()` is the GUT 9.x name. If it doesn't exist in 9.6.1, check the docs for the current name (older versions used `wait_frames()`).
- `_issue()` sends commands straight to the state machine and skips `Player`'s mouse handling. That's deliberate: Level 2 tests save/load, not input.
- Node names like `"lizardkin"` come from `SingleplayerTestMap.tscn`. Player 0's units are lowercase `lizardkin`…`lizardkin5`, `Deathknight`, `LizardkinScout`. Player 1's are `Lizardkin`…`Lizardkin5`.
- `Command.Type` and `UnitStateMachine.State` are used as types here. If GDScript complains about using a nested enum as a parameter type, change the parameter to `int`.

### `test/helpers/SaveCompare.gd`

Plain `assert_eq_deep(before, after)` only says "not equal", which is useless on a dictionary with thousands of keys. This helper walks both dictionaries and reports the path of each difference, for example `save.Units[3].command_queue[1].target_index: 2 != -1`.

```gdscript
class_name SaveCompare
extends RefCounted

# Loading re-adds nodes and we wait a couple of physics frames, so positions can move a hair.
const POSITION_TOLERANCE := 0.01
const FLOAT_TOLERANCE := 0.05     # e.g. combo_time_left counts down during those frames
# Keys that are expected to differ after a load.
const IGNORED_KEYS := ["timestamp"]   # command input time, meaningless after a load
# explored_cells alone can produce hundreds of lines. Show enough to diagnose, not a wall.
const MAX_REPORTED := 25

static func assert_same(test: GutTest, before: Dictionary, after: Dictionary) -> void:
	var differences: Array[String] = []
	_compare(before, after, "save", differences)
	if differences.is_empty():
		test.pass_test("save data survived the round trip")
	else:
		var shown := differences.slice(0, MAX_REPORTED)
		var more := differences.size() - shown.size()
		var message := "%d difference(s) after save → load → save:\n  %s" % [differences.size(), "\n  ".join(shown)]
		if more > 0:
			message += "\n  ... and %d more" % more
		test.fail_test(message)

static func _compare(a, b, path: String, out: Array[String]) -> void:
	if a == b:
		return

	# Numbers: compare by value, so 0 and 0.0 aren't reported as different.
	if _is_number(a) and _is_number(b):
		if absf(a - b) > FLOAT_TOLERANCE:
			out.append("%s: %s != %s" % [path, a, b])
		return

	if typeof(a) != typeof(b):
		out.append("%s: %s (%s) != %s (%s)" % [path, a, type_string(typeof(a)), b, type_string(typeof(b))])
		return

	match typeof(a):
		TYPE_DICTIONARY:
			for key in a.keys():
				if key in IGNORED_KEYS:
					continue
				if not b.has(key):
					out.append("%s.%s: missing after load" % [path, key])
				else:
					_compare(a[key], b[key], "%s.%s" % [path, key], out)
			for key in b.keys():
				if not a.has(key) and not key in IGNORED_KEYS:
					out.append("%s.%s: only exists after load" % [path, key])
		TYPE_ARRAY:
			if a.size() != b.size():
				out.append("%s: size %d != %d" % [path, a.size(), b.size()])
				return
			for i in a.size():
				_compare(a[i], b[i], "%s[%d]" % [path, i], out)
		TYPE_VECTOR2:
			if a.distance_to(b) > POSITION_TOLERANCE:
				out.append("%s: %s != %s" % [path, a, b])
		_:
			out.append("%s: %s != %s" % [path, a, b])

static func _is_number(value) -> bool:
	return typeof(value) == TYPE_INT or typeof(value) == TYPE_FLOAT
```

Rules it encodes, and why:
- **`Units` are compared in order**, because cross-references (`attack_target_index`, `possible_target_indices`, `target_index`) are save-order indices. Loading creates units in save order, and `build_save_data()` walks the game's children in order, so the order should match. If it ever doesn't, that's either a real bug or a reason to match units by a stable key instead. Look into it the first time it fails.
- **Tolerances are deliberately loose-ish.** If a tolerance hides a real bug, tighten it. If a value legitimately drifts (a unit mid-move moves during the 2 waited frames), loosen it for that key, or wait 0 frames where possible. Decide case by case, and write down why in a comment.

### What a failure looks like, and what to do with it

Illustrative output (made-up values):

```
[Failed]: 3 difference(s) after save → load → save:
  save.Units[5].command_queue: size 0 != 4
  save.Players[0].camera_position: (480, 270) != (512, 300)
  save.GameManager.Teams[1].explored_cells: size 210 != 198
```

For each line, ask: **is this value supposed to survive a load?**
- **Yes** → a real save/load bug. Fix the game, not the test. (The first line above is what the shared `command_queue` bug from Step 0 #5 would look like if it weren't fixed.)
- **No, it's legitimately recomputed** (some timer, a cache) → add it to `IGNORED_KEYS` with a comment saying why. Don't do this to make a test green when you're not sure. That's how a test stops protecting you.

Expect the first run of the idle test to show a few differences. That's the test working.

### More scenarios (each one a test, same shape as the two above)

- Idle units only (the baseline, written above).
- Units mid-move, with `movement_target`/`previous_movement_target` set (sketched above).
- A patrol (`previous_movement_target` matters here).
- Units mid-fight: `attack_target_index`, damaged health, `last_attacker_team`. `TargetingComponent.attackers_count` isn't saved (it's rebuilt by `targeting.set_target()` during load), so a save-dict comparison can't see it. Check it with a separate assertion on the live nodes after loading.
- A shift-queued `ATTACK` on a unit with a **higher save index** than the attacker (the case `_resolve_command_target()` exists for). On SingleplayerTestMap, player 0's `lizardkin` (index 0) attacking player 1's `Lizardkin5` (index 9) is exactly that.
- An active or shift-queued `FOLLOW` on a unit with a higher save index (same remapping path as `ATTACK`).
- **Shift-queued moves on one unit while another unit is idle** (the Step 0 #5 bug). Assert the idle unit's `command_queue` is empty in snapshot B, in addition to the full comparison.
- A unit mid-death-animation (`state = DYING`).
- Fog: `explored_cells` survive.
- Score/combo values survive.

For fight scenarios: player 0's and player 1's units start about 400 px apart. Either issue an `ATTACK` and wait long enough to close the distance (watch for a slow test), or teleport units next to each other in the test (`unit.position = ...`) before issuing the command. Teleporting is fine here: the test is about what happens *after* the fight state exists.

### Closing the gap: fields that were never saved

The round trip can't see a `Unit` variable that was never put into `unit_data`, because it's missing from both snapshots. A small Level-1-style test can: list every variable declared in `Unit.gd` and require each one to be either saved or explicitly marked "not saved, on purpose". When you add a new `var` to `Unit`, this test fails until you make that decision.

`test/unit/test_unit_fields_are_saved.gd`:

```gdscript
extends GutTest

# Unit.gd vars that ARE saved, under the same name, as keys in SaveLoadManager.unit_data.
# (unit_data also has keys like current_health and state that live on components,
# not on Unit itself. Those aren't listed here.)

# Unit.gd vars that are deliberately NOT saved, with the reason. Adding a new var to
# Unit.gd makes this test fail until it's either saved or added here.
const NOT_SAVED := {
	"unit_owner": "rebuilt from player_id by BaseMap.set_unit_owner()",
	"stats": "comes from the unit's scene",
	"target_max": "constant-like tuning value",
	"previous_distance_to_target": "transient steering state",
	"movement_group": "rebuilt for selected units by BaseMap._set_movement_groups()",
	"attack_range": "derived from stats",
	"damage": "derived from stats",
	"movement_speed": "derived from stats",
	"score_bounty": "derived from stats",
	"load_state": "only used during a load",
	"_chase_repath_cooldown": "transient steering state",
	"_chase_repath_phase": "transient steering state",
	"_chase_path_target": "transient steering state",
	"_blocked_time": "transient steering state",
	"_sidestep_time_left": "transient steering state",
	"_sidestep_side": "transient steering state",
	"_target_flash_tween": "visual only",
	# @onready node references: part of the unit's scene, never saved.
	"stop_timer": "node ref", "movement_command_timer": "node ref", "sprite": "node ref",
	"animation_player": "node ref", "state_machine": "node ref", "animation_controller": "node ref",
	"health_component": "node ref", "collision_shape": "node ref", "navigation_agent": "node ref",
	"rays": "node ref", "ray_front": "node ref", "multiplayer_synchronizer": "node ref",
	"vision": "node ref", "targeting": "node ref",
}

func test_every_unit_var_is_saved_or_explicitly_skipped():
	var script: Script = load("res://src/units/Unit.gd")
	var unaccounted: Array[String] = []
	for property in script.get_script_property_list():
		if not (property.usage & PROPERTY_USAGE_SCRIPT_VARIABLE):
			continue
		var name: String = property.name
		if SaveLoadManager.unit_data.has(name) or NOT_SAVED.has(name):
			continue
		unaccounted.append(name)
	assert_true(unaccounted.is_empty(),
		"Unit vars that are neither in SaveLoadManager.unit_data nor in NOT_SAVED: %s" % [unaccounted])
```

The `NOT_SAVED` list above was written from the vars in `Unit.gd` today. If the first run lists a name, it's one I missed: decide which bucket it belongs in. A couple of entries are judgement calls worth a second look while you're there, notably `movement_group` (rebuilt only for *selected* units on load). It only covers `Unit.gd` itself, not vars added in subclass scripts like the Deathknight's; extend it if those ever hold state worth saving. The same trick works for `UnitStateMachine.gd` and the components if you want it there too.

---

## Level 3 (later): play forward after loading, compare outcomes

Run the original world N more frames, and run the loaded world N frames from the same point. Compare **outcomes**, not exact positions: who died, which commands completed, who's targeting whom, and score.

**Blocked on determinism:** `VisionComponent.initialize()` re-rolls `_scan_cooldown = randf() * SCAN_INTERVAL` when a unit is created, so a loaded world scans on different ticks than the original and drifts. Fixing `notes_multiplayer.md` Issue 3 (deterministic stagger) helps multiplayer **and** makes this test possible, so do that first. Until then, Level 3 would be a flaky test, and a flaky test is worse than none because you learn to ignore it.

**Superseded 2026-11-23:** see `notes/2026-11-23_more-save-load-tests/more_save_load_tests.md` Part 5. The full list of determinism blockers is longer: vision `randf()`, sidestep `randf()`, AnimationPlayer and unit Timers running on render frames, and unit names not restored on load. It has fixes and the Level 3 test code.

---

## Bonus: old save files as fixtures

Whenever save data changes shape (a new field, a new enum value), copy a save from before the change into `test/fixtures/saves/<date>_<what changed>.dat`. One test loads each fixture and asserts it doesn't crash and has the expected unit count. This directly protects against the "inserted an enum value and broke old saves" class of bug. Decide up front whether old saves are supported at all. If not, skip this.

---

## CI: run on every pull request

Yes, this works with GitHub Actions. Godot runs headless on GitHub's Linux machines, with no GPU or display needed. Physics and navigation work headless, and rendering uses a dummy driver.

**How it actually works (nothing gets installed "into GitHub"):** every run, GitHub starts a fresh, throwaway Ubuntu virtual machine, checks out the repo, runs the steps below, and then deletes the machine. Godot for Linux is a single executable file in a zip, with no installer, so "installing" it is just: download the zip from Godot's official releases, unzip, run the file. The `actions/cache` step saves that downloaded file between runs, so after the first run it's restored from cache in a few seconds instead of re-downloaded. Nothing persists on GitHub's side except that cache and the run logs. It's the same thing you'd do on a fresh Linux box by hand.

**File:** `.github/workflows/tests.yml` at the **repo root** (not inside `kobolds_rts/`):

```yaml
name: Tests

on:
  pull_request:
  push:
    branches: [main]

jobs:
  test:
    runs-on: ubuntu-latest
    env:
      # Must match your editor exactly (Help → About). e.g. 4.6.1-stable
      GODOT_VERSION: 4.6-stable
    steps:
      - uses: actions/checkout@v4

      - name: Cache Godot
        id: cache-godot
        uses: actions/cache@v4
        with:
          path: ~/godot
          key: godot-${{ env.GODOT_VERSION }}

      - name: Download Godot
        if: steps.cache-godot.outputs.cache-hit != 'true'
        run: |
          mkdir -p ~/godot
          wget -q https://github.com/godotengine/godot-builds/releases/download/${GODOT_VERSION}/Godot_v${GODOT_VERSION}_linux.x86_64.zip
          unzip -q Godot_v${GODOT_VERSION}_linux.x86_64.zip -d ~/godot
          mv ~/godot/Godot_v${GODOT_VERSION}_linux.x86_64 ~/godot/godot

      # .godot/ is gitignored, so a fresh checkout has no imported assets and
      # no class_name cache. Import first or every class_name lookup fails.
      - name: Import project
        working-directory: kobolds_rts
        run: ~/godot/godot --headless --import

      - name: Run tests
        working-directory: kobolds_rts
        run: ~/godot/godot --headless -s addons/gut/gut_cmdln.gd   # reads .gutconfig.json
```

Notes:
- Downloading Godot directly from the official builds repo avoids depending on a third-party Docker image, and the cache means it only downloads once per version.
- **Keep `GODOT_VERSION` in sync with your editor.** When you upgrade Godot locally, bump it in the same PR.
- **Cost:** private repos on GitHub Free get 2,000 Actions minutes/month. A run like this should take 1-3 minutes, so that's hundreds of PRs per month.
- **First-run gotcha:** if the import step prints errors about missing assets or scripts, run the same two commands locally in a fresh clone to reproduce. Remember that `.godot/` won't exist there either.

---

## Enforcing it (the part that matters)

Running tests on a PR only **shows** a ✅/❌ next to it. Blocking the merge button on ❌ takes a **branch protection rule** (or "ruleset") on `main` that requires the `test` check to pass.

**Caveat: this repo is private.** On a personal account with **GitHub Free**, branch protection and rulesets are not enforced on private repos. You can configure them, but GitHub won't block anything. (Double-check this in repo Settings → Branches; GitHub shows a banner when a rule won't be enforced.) Options:

1. **GitHub Pro (about $4/month):** enables enforced branch protection on private repos. Then: Settings → Branches (or Rules → Rulesets) → target `main` → "Require status checks to pass" → add `test`. Optionally also "Require a pull request before merging", so nothing (including you) pushes straight to `main`.
2. **Make the repo public:** enforcement is free. It's also relevant to the resume question, but it's a bigger decision (code and art become visible), so it's yours to make.
3. **Soft enforcement (free, works today):** the ❌ still appears on the PR, and GitHub can email you when a check fails. You *could* merge anyway, but it's in your face. Add a habit rule to the notes workflow: "PRs merge green."
4. **Local backstop (free):** a git `pre-push` hook that runs the GUT command and refuses to push if it fails. It needs Godot on your PATH and only protects your machine, but it catches failures before CI does.

Recommended: start with 3 + 4 now, then switch to 1 or 2 when you want it to be strict.

---

## Order of work

1. Install GUT, write the Level 1 tests, and run them locally.
2. Add the CI workflow and get it green on a PR (prove the pipeline works on the easy tests).
3. Turn on whichever enforcement option you pick.
4. Do the Step 0 prep refactors, one PR each, with Level 1 staying green throughout.
5. Write `SaveCompare` and the idle test on SingleplayerTestMap, then the other Level 2 scenarios one at a time, plus the `NOT_SAVED` field test. Make a dedicated fixture map only if SingleplayerTestMap gets in the way. Expect the first runs to find real bugs. That's the point.
6. Later: fix the `randf()` determinism, then Level 3.

## Done when

- `godot --headless -s addons/gut/gut_cmdln.gd` runs all save/load tests locally in under ~30 s.
- Every PR to `main` runs them automatically, and a failing test is visible on the PR (and blocks the merge, if enforcement is on).
- Changing what survives a load (saved but not loaded, or overwritten during load) makes a Level 2 test fail with the path of the value.
- Adding a `var` to `Unit` without either saving it or marking it `NOT_SAVED` makes `test_unit_fields_are_saved.gd` fail with that var's name.
