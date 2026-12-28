# Release: Hide the test maps from players (2026-12-25)

**Branch:** `expedition_bridge_bounty` @ `ce07d7a`.
**From:** `cleanup_and_extras.md`, "Before release".
**Goal:** release builds don't show Single Player Test Map, Stress Test Map or Multiplayer Test Map. The editor and debug builds still do, so you can keep testing on them.

Yes, it's basically a flag. One field on `MapInfo`, a filter in `MapRegistry`, and a tick on three `.tres` files. Part 4 also hides the single player **Skirmish** button while there are no Skirmish maps (dev decision, 2026-12-25).

---

## Part 1: `resources/MapInfo.gd`

Add at the end of the exports:

```gdscript
## Test and debug maps. Shown in the editor and in debug exports, hidden in release exports.
@export var dev_only: bool = false
```

## Part 2: `src/globals/MapRegistry.gd`: the whole file

```gdscript
extends Node

@export var maps: Array[MapInfo] = []

# Maps players can see in this build. A release export hides dev_only maps; the editor
# and debug exports show everything.
func visible_maps() -> Array[MapInfo]:
	if OS.is_debug_build():
		return maps
	return maps.filter(func(map): return not map.dev_only)

func get_maps(category: MapInfo.Category) -> Array[MapInfo]:
	return visible_maps().filter(func(map): return map.category == category)

# Every map flagged for_multiplayer, whatever its category.
func get_multiplayer_maps() -> Array[MapInfo]:
	return visible_maps().filter(func(map): return map.for_multiplayer)

# The lobby only syncs the scene path (it's what load_match needs), so screens look the
# rest up here. Null means this build doesn't have that map. Searches every map, hidden
# or not: this is a lookup, not a menu.
func get_map_by_scene_path(scene_path: String) -> MapInfo:
	for map in maps:
		if map.scene_path == scene_path:
			return map
	return null
```

Notes:

- **The two menu functions go through `visible_maps()`.** Those are the single player map list (`MapSetup`) and the Create Game list (`CreateGame`).
- **`get_map_by_scene_path` deliberately doesn't filter.** It's used once a map is already chosen: by `BaseMap`, `MatchController` rules, `EndScreen`, `PauseMenu` and the lobby. If a debug build hosts a test map and a release build joins, the joiner still finds the map's rules. Players can't choose a hidden map, but nothing breaks if one turns up.
- **`LeaderboardScreen._all_boards()` loops over `MapRegistry.maps` directly. Leave it.** It only lists maps with `score_attack` on, and none of the test maps have it.
- **`tools/MapThumbnailGenerator.gd` loops over all maps too. Leave it.** It's an editor tool, so it should see everything.
- Returning `filter()`'s result from a function typed `-> Array[MapInfo]` is what the old `get_maps` already did, so the return types work the same as before.

## Part 3: Tick the box on the three test maps

In the FileSystem dock, open each of these and turn on **Dev Only** in the inspector:

- `resources/map_info/SingleplayerTestMap.tres`
- `resources/map_info/StressTestMap.tres`
- `resources/map_info/MultiplayerTestMap.tres`

Leave `ExpeditionBridge.tres` and `ExpeditionBridgeBounty.tres` alone.

---

## Part 4: Hide the Skirmish button while it has no maps

**Your call (2026-12-25): option 1.** Skirmish maps only come once there's base building and a simple AI, which is a long way off. Until then the button stays hidden. It comes back by itself once a Skirmish map one player can start exists, so nothing needs undoing later.

**This isn't only a release problem.** None of the test maps are Skirmish: `SingleplayerTestMap` and `StressTestMap` leave `category` at the default, Custom Scenario. The only Skirmish map is Expedition Bridge, and it needs 2 players. So Skirmish is already empty in **every** build today, the editor included. With this change the button disappears everywhere.

What players see after Parts 1-4:

| Menu | Editor / debug export | Release export |
|---|---|---|
| Single player → Skirmish | hidden | hidden |
| Single player → Custom Scenario | Bounty, SP Test Map, Stress Test Map | Bounty |
| Multiplayer → Create Game | Expedition Bridge, Bounty, MP Test Map | Expedition Bridge, Bounty |

### 4a. `src/globals/MapRegistry.gd`: one more function

Add it under `get_maps()`:

```gdscript
# Maps one player can start from the single player menu, in a category. Includes maps that
# are also multiplayer (Bounty). MapSetup lists these; SinglePlayerMenu hides a category's
# button when there are none.
func get_single_player_maps(category: MapInfo.Category) -> Array[MapInfo]:
	return get_maps(category).filter(func(map): return map.min_players <= 1)
```

It goes through `get_maps()`, so `dev_only` maps are already filtered out in release.

### 4b. `ui/MapSetup.gd`: use it

In `_populate_map_list()`, the first two lines:

```gdscript
func _populate_map_list() -> void:
	# Any map one player can play, including ones that are also multiplayer (Bounty).
	current_maps = MapRegistry.get_single_player_maps(category)
```

Now the menu button and the list it opens use one rule, so they can't disagree. Before, the `min_players <= 1` filter lived only in `MapSetup`.

### 4c. `ui/SinglePlayerMenu.gd`: the top of the file and `_ready()`

```gdscript
extends Control

@onready var load_saved_game_button = $MainMarginContainer/MainVBoxContainer/Load_Saved_Game_Button
@onready var skirmish_button = $MainMarginContainer/MainVBoxContainer/Skirmish_Button
@onready var custom_scenario_button = $MainMarginContainer/MainVBoxContainer/Custom_Scenario_Button

func _ready():
	if not SaveLoadManager.has_save():
		load_saved_game_button.disabled = true
	# No button for a category one player can't start anything in. Skirmish stays hidden
	# until there are Skirmish maps (base building and an AI); it comes back by itself.
	skirmish_button.visible = not MapRegistry.get_single_player_maps(MapInfo.Category.SKIRMISH).is_empty()
	custom_scenario_button.visible = not MapRegistry.get_single_player_maps(MapInfo.Category.CUSTOM_SCENARIO).is_empty()
```

- Custom Scenario gets the same rule, so a future build without Bounty doesn't show an empty Custom Scenario either. Today it always has Bounty, so it stays visible.
- The buttons sit in a `VBoxContainer`, which closes the gap when one is hidden. No layout changes needed.
- The two `_on_..._button_pressed` handlers stay. A hidden button just never fires.

### 4d. Test: `tests/unit/test_map_registry.gd` (new file)

This builds its own registry, so it doesn't depend on which maps the real autoload holds.

```gdscript
extends GutTest

const Registry := preload("res://src/globals/MapRegistry.gd")

func _map(name: String, category: MapInfo.Category, min_players: int, dev_only := false) -> MapInfo:
	var map := MapInfo.new()
	map.display_name = name
	map.scene_path = "res://%s.tscn" % name
	map.category = category
	map.min_players = min_players
	map.dev_only = dev_only
	return map

# Untyped on purpose: typed as Node, calls to the registry's own functions don't compile.
func _registry(maps: Array[MapInfo]):
	var registry = autofree(Registry.new())
	registry.maps = maps
	return registry

func test_single_player_maps_skip_two_player_maps():
	var registry = _registry([
		_map("Duel", MapInfo.Category.SKIRMISH, 2),
		_map("Bounty", MapInfo.Category.CUSTOM_SCENARIO, 1),
	] as Array[MapInfo])
	assert_true(registry.get_single_player_maps(MapInfo.Category.SKIRMISH).is_empty())
	assert_eq(registry.get_single_player_maps(MapInfo.Category.CUSTOM_SCENARIO).size(), 1)

func test_single_player_maps_stay_in_their_category():
	var registry = _registry([
		_map("Solo Skirmish", MapInfo.Category.SKIRMISH, 1),
		_map("Bounty", MapInfo.Category.CUSTOM_SCENARIO, 1),
	] as Array[MapInfo])
	var skirmish: Array = registry.get_single_player_maps(MapInfo.Category.SKIRMISH)
	assert_eq(skirmish.size(), 1)
	assert_eq(skirmish[0].display_name, "Solo Skirmish")

func test_debug_build_shows_dev_only_maps():
	# Tests run in the editor, which is a debug build. Release filtering is a by-hand check (Part 6).
	var registry = _registry([_map("Test", MapInfo.Category.CUSTOM_SCENARIO, 1, true)] as Array[MapInfo])
	assert_eq(registry.visible_maps().size(), 1)

func test_lookup_finds_dev_only_maps():
	var registry = _registry([_map("Test", MapInfo.Category.CUSTOM_SCENARIO, 1, true)] as Array[MapInfo])
	assert_not_null(registry.get_map_by_scene_path("res://Test.tscn"))
```

GUT can't check the release-only filter, because tests always run in a debug build. That one is in the by-hand checks below.

### 4e. Optional, same screen: the other buttons a player can't use

**Dev decision (2026-12-25): skip for now.** Greyed-out buttons are fine for an obvious early alpha. Kept here in case that changes.

You didn't ask about these, but they're on the same screen and someone clicking around will hit them in release:

- **Campaign** and **View Replay** are placeholders (`disabled = true` in the `.tscn`).
- **Load Saved Game** can never be enabled in release: Bounty can't be saved, and the test maps (the only ones you can save on) are hidden.

So in a release build, three of the five buttons are greyed out. A greyed-out button can read as "coming soon", which is fine, or as unfinished. If you'd rather hide them in release and keep them visible while developing, add these two lines with the other `@onready`s:

```gdscript
@onready var campaign_button = $MainMarginContainer/MainVBoxContainer/Campaign_Button
@onready var replay_button = $MainMarginContainer/MainVBoxContainer/Replay_Button
```

and this at the end of `_ready()`:

```gdscript
	# Release builds show only what a player can use. Debug builds keep the placeholders,
	# and Load (test maps can still be saved there).
	if not OS.is_debug_build():
		campaign_button.visible = false
		replay_button.visible = false
		load_saved_game_button.visible = false
```

With all of this in, the release single player menu is just **Custom Scenario** and **Back**. Since it's one button, you could also skip this screen and have the title screen's Single Player go straight to the map list. That's more than this change needs, so I've left it out unless you want it.

---

## Part 5: The export setting this depends on

`OS.is_debug_build()` is **true** in the editor and in exports with **Export With Debug** checked, and **false** in release exports.

- In the Export dialog, Godot asks with a checkbox every time you export. **Uncheck "Export With Debug"** for the builds you upload (web and desktop).
- Keep a debug export around for yourself if you like. The test maps show up in it, and that's on purpose: it's handy for netcode checks on a second machine.
- `DesyncMonitor` already uses the same switch (`OS.is_debug_build()` in `BaseMap`), so a release build also drops the desync tooling. That's correct for players.

## Part 6: Checks

- [ ] GUT green. Tests run in the editor (debug), so nothing filters there. `test_lobby.gd`'s lookup of the MultiplayerTestMap `MapInfo` goes through `get_map_by_scene_path`, which never filters.
- [ ] Editor run: the single player menu has no Skirmish button, and Custom Scenario lists Bounty and the two test maps.
- [ ] **Release export** (debug unchecked): no Skirmish button, Custom Scenario lists only Bounty, and Create Game lists only the two Expedition Bridge maps. If you did 4e: no Campaign, View Replay or Load Saved Game.
- [ ] Release export: a full solo Bounty run still ends, grades and saves to the leaderboard (`get_map_by_scene_path` still finds it).
