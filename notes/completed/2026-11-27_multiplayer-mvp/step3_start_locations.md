# Step 3: Start Locations (2026-12-09)

**Branch:** `expedition_bridge_changes`
**Goal:** a node you drop on a map, like StarCraft's Start Location. When a match starts, every start location whose slot has a player spawns that player's starting units around itself and puts that player's camera on it. Start locations with no player spawn nothing.
**Replaces in `step3_expedition_bridge_modes.md`:**
- the hand-placed corner armies (3.1). The starting force is now **6 Lizardkin + 2 Lizardkin Scouts** (dev, 2026-12-09), not 4 + 4.
- the `StartSlot0` / `StartSlot1` camera markers (3.1)
- `remove_units_for_empty_slots` and the `free()` work (3.3). An empty slot's units are never created, so there's nothing to remove.

Neutrals are not start locations. Bounty's 2 center Lizardkin stay hand-placed with `NEUTRAL_PLAYER_ID` (see "Neutrals" below).

---

## The idea in one picture

```
Expedition Bridge (base scene)
├─ ExpeditionBridgeTileMap
├─ StartLocation0    slot = 0, starting_force = Standard.tres    (top-left)
└─ StartLocation1    slot = 1, starting_force = Standard.tres    (bottom-right)

resources/starting_forces/Standard.tres     { Lizardkin: 6, LizardkinScout: 2 }
```

Like StarCraft's melee rules, there are two parts:

| StarCraft | Here | Where it lives |
|---|---|---|
| The start location circle on the map | `StartLocation` node | Placed per map, in the map scene |
| "Melee gives you a Town Hall + 4 workers" | `StartingForce` resource | One `.tres` shared by every map that wants it |

Want a different starting force later? Make another `.tres` and point a start location at it. Want the same force on a new map? Drop in `StartLocation.tscn` and set its slot. Nothing in `BaseMap` changes.

---

## Why not copy `UnitSpawner` as-is

`UnitSpawner` (the stress test node) spawns itself in its own `_ready()` and adds the units with `call_deferred`. That works for the stress test but is wrong here for three reasons:

1. **It runs before `BaseMap` knows who's playing.** Godot runs children's `_ready()` before the parent's. So when a spawner's `_ready()` runs, `BaseMap._instantiate_players()` hasn't run yet, and the spawner can't tell if its slot is filled. That's also why `UnitSpawner` has to `call_deferred` the `add_child`: it's adding to a parent that is still setting up its children.
2. **Deferred units miss the rest of `BaseMap._ready()`.** They show up after the owner/selection loop, `_set_movement_groups()`, and the desync monitor's setup. `UnitSpawner` papers over owners by also deferring `set_unit_owner`, but every new step in `_ready()` would need the same trick.
3. **No names.** `UnitSpawner` never names its units, so Godot picks names. Multiplayer finds units by path (`CommandIssuer` sends `get_path()`, the `MultiplayerSynchronizer` on each unit, `DesyncMonitor` keys by `unit.name`), so names have to be the same on every peer. Don't count on Godot's auto-names for that.

**So: the start location is passive. `BaseMap` asks it for units at the right moment.** The start location knows *what* and *where*. `BaseMap` knows *who's playing* and *when*.

Adding children to `self` inside `BaseMap._ready()` is fine and doesn't need `call_deferred`. The "parent is busy setting up children" error only happens when a *child* adds to its parent during setup.

---

## Part 1: `StartingForce` resource

**File:** `resources/StartingForce.gd`, `class_name StartingForce`, `extends Resource`.

One export:

| Export | Type | Meaning |
|---|---|---|
| `units` | `Dictionary[PackedScene, int]` | Which unit scene, and how many |

- Typed dictionary exports work in Godot 4.4+, and the project is on 4.6. In the inspector you get a key/value list: drag `Lizardkin.tscn` into a key, type `6`.
- **Order matters for names and positions.** A dictionary keeps insertion order, and every peer loads the same `.tres`, so the order is the same everywhere. Don't sort it by anything that can differ between machines.
- If the dictionary inspector is annoying to use, the fallback is a tiny `UnitGroup` resource (`scene: PackedScene`, `count: int`) and `@export var groups: Array[UnitGroup]`. Same behavior, more files. Start with the dictionary.

**First file:** `resources/starting_forces/Standard.tres` = `{ Lizardkin.tscn: 6, LizardkinScout.tscn: 2 }`. This is the "melee default". Both Expedition Bridge start locations point at it, and Step 4's 4-player layout can reuse it.

No formation data here. How tightly to pack the units depends on the map (cliffs, the bridge), so that lives on the start location.

---

## Part 2: `StartLocation` node

**Files:** `tools/StartLocation.gd` + `tools/StartLocation.tscn` (a `Node2D`, next to `UnitSpawner`). `class_name StartLocation`.

### Exports

| Export | Type | Default | Meaning |
|---|---|---|---|
| `slot` | `int` | `0` | The `player_id` this location belongs to. Same number the lobby hands out. |
| `starting_force` | `StartingForce` | `null` | What to spawn. `null` = nothing (camera start only). |
| `columns` | `int` | `4` | Grid width. 8 units at 4 columns = 2 rows. |
| `spacing` | `Vector2` | `(24, 24)` | Distance between grid cells. Same default as `UnitSpawner`. |

### `build_units() -> Array`

Returns the units **not yet added to the tree**. `BaseMap` adds them. Keeping "make the units" apart from "put them in the game" means the start location can be tested without a running map (Part 5).

Pseudocode:

```
if starting_force == null: return []
total = sum of every count in starting_force.units
if total == 0: return []

cols   = min(columns, total)
rows   = ceil(total / cols)
# Center the grid on the start location, so the circle you see in the editor
# is the middle of the army, and the camera (which centers on its position) frames it.
origin = position - Vector2(cols - 1, rows - 1) * spacing / 2

result = []
i = 0
for scene in starting_force.units (in order):
    for n in 1..count:
        unit = scene.instantiate()
        unit.name      = "Slot%d_%s_%d" % [slot, unit.name, n]   # unit.name is the scene root's name, e.g. "Lizardkin"
        unit.player_id = slot
        unit.position  = origin + Vector2(i % cols, i / cols) * spacing   # integer division, as in UnitSpawner
        result.append(unit)
        i += 1
return result
```

Notes on it:

- **Set `position` before the unit enters the tree.** `Unit._ready()` copies `position` into `movement_target`, so a unit added at (0,0) and moved after would walk back to (0,0).
- **Set `name` before `add_child`.** Names come out as `Slot0_Lizardkin_1` ... `Slot0_Lizardkin_6`, `Slot0_LizardkinScout_1`, `Slot0_LizardkinScout_2`. The `Slot<n>_` prefix means they never clash with hand-placed units (`Lizardkin`, `Lizardkin2`) or with another slot's.
- `position` here is in the map's space. That only holds if the start location is a **direct child of the map root** (`Game`). Keep it that way. `BaseMap` only looks at its direct children for units and start locations anyway.

### Seeing it in the editor (`@tool`)

Make the script `@tool` and draw in `_draw()`, **only when `Engine.is_editor_hint()`**:

- A circle at the origin (radius ~24, the slot's color or just white), and the slot number as text. That's your StarCraft circle.
- A small dot at every grid position `build_units()` would use, so you can see if the army lands in water or on a cliff. Compute the positions with the same math, but don't instantiate units. Instantiating in the editor is what makes `UnitSpawner`'s preview fragile, and preview children can end up saved into the scene.
- Call `queue_redraw()` from each export's setter so the dots move as you change `columns` / `spacing` / `starting_force`.

At runtime it draws nothing and just sits in the tree as an empty `Node2D`. That's fine.

---

## Part 3: Changes to `BaseMap`

### 3a. A new step in `_ready()`, new games only

The order matters. Today `_ready()` is: `_instantiate_players()` → loop over children (owner + selection) → `_set_movement_groups()` → cameras → ...

New:

```
if GameManager.is_loaded_game:
    _instantiate_data_from_load()
else:
    _instantiate_players()
    _spawn_start_locations()      # NEW: after players exist, before the owner loop
# existing loop over get_children(): set_unit_owner, _set_unit_selection, tilemap
...
```

Because the spawned units are real children by the time the existing loop runs, they get owners and selection setup the same way hand-placed units do. Nothing in the loop changes.

### 3b. `_spawn_start_locations()`

```
for child in get_children():           # scene order: same on every peer
    if child is not StartLocation: continue
    if not player_map.has(child.slot): continue     # empty slot: spawn nothing (StarCraft melee behavior)
    for unit in child.build_units():
        add_child(unit)
    for player in players:
        if player.player_id == child.slot:
            player.starting_camera_position = child.position   # Archon: both partners get it
```

- **Take a copy of `get_children()` before the loop** (or collect the start locations first). You're adding children to the same node you're walking.
- **Empty slots** are just `player_map` not having the slot. Archon (both players on slot 0) never spawns slot 1. That's all of 3.3 in one line.
- **Camera:** `Camera.set_camera_parameters()` already uses `starting_camera_position` when it's set, and `_initialize_player_cameras()` runs after this. Camera2D centers on its position, and the grid is centered on the start location, so the camera frames the army.
- **Warn on duplicates:** if two start locations have the same `slot`, `push_warning` once. Easy mistake when copy-pasting a node.
- Units added here are placed where `y_sort_enabled` on the map root handles them, same as hand-placed units.

### 3c. Save/load and restart need nothing

- **Load** builds the game from `maps/templates/BaseMap.tscn`, not the map scene (`SaveLoadManager.load_from_data()`), so there are no start locations in a loaded game and nothing spawns twice. The spawned units are saved like any other unit, **including their `name`** (`SaveLoadManager` already restores it). The `_spawn_start_locations()` call is also in the new-game branch only.
- **Restart** (`PauseMenu`) reloads the map's `scene_path`, which is a new game, so the start locations spawn fresh.
- The saved `camera_position` overrides `starting_camera_position` on load, as today.

### 3d. Multiplayer needs nothing extra

Every peer loads the same scene and the same lobby, so every peer:
- walks the start locations in the same order,
- skips the same empty slots,
- builds the same units with the same names and positions.

Same reasoning as 3.3 had for removing units, just without the removing. Everything happens before `NetworkManager.report_map_loaded()`, so the host's first `begin_match` sees the same units on every peer, and the desync monitor's first snapshot matches.

---

## Part 4: The Expedition Bridge scenes

**`ExpeditionBridge.tscn` (base):**
1. Delete the hand-placed `Lizardkin` and `LizardkinScout` (both `player_id` 0).
2. Instance `tools/StartLocation.tscn` twice as direct children of `Game`. Name them `StartLocation0` and `StartLocation1`.
3. Top-left: `slot = 0`. Bottom-right: `slot = 1`. Both `starting_force = Standard.tres`.
4. Check the dots in the editor: none in water, none on a cliff edge.

**`ExpeditionBridgeBounty.tscn` (inherits the base):** gets both start locations for free. Add only the neutrals.

**`MapInfo`:** `max_players = 2` on both, as in 3.2. The number of start locations and `max_players` should match. Nothing checks this yet. If you want a guard, a `push_warning` in `_spawn_start_locations()` when a player's `player_id` has no start location is enough (they'd get no units and a midpoint camera, which is easy to miss in a test).

**The test maps** (`SingleplayerTestMap`, `MultiplayerTestMap`, `StressTestMap`) don't change. They have no start locations, so the new function does nothing there. The stress test keeps `UnitSpawner`.

---

## Neutrals

Bounty's 2 center Lizardkin stay **hand-placed** in `ExpeditionBridgeBounty.tscn` with `player_id = NEUTRAL_PLAYER_ID` (3.1). They aren't anyone's start, and they always exist, so a start location is the wrong tool. Step 4's spawn director makes the rest of the neutrals.

If you later want "a group of neutrals in a formation" placed as one node, that's a different node from a start location (no slot check, no camera). Don't add an `always_spawn` flag to `StartLocation` for it. Wait until Step 4 shows whether it's needed.

---

## Part 5: Tests

Written out here for you to review and type in, per the usual arrangement.

### Unit test: `tests/unit/test_start_location.gd`

Checks `build_units()` on its own: no map, no players.

```gdscript
extends GutTest

const LIZARDKIN := preload("res://src/units/lizardkin/Lizardkin.tscn")
const SCOUT := preload("res://src/units/lizardkin_scout/LizardkinScout.tscn")

var _built: Array = []

func after_each():
	# build_units() returns nodes that were never added to the tree. Free them so GUT
	# doesn't report orphans.
	for unit in _built:
		if is_instance_valid(unit):
			unit.free()
	_built = []

func _start_location(slot: int, force: Dictionary, columns := 4) -> StartLocation:
	var location: StartLocation = autofree(StartLocation.new())
	location.slot = slot
	location.columns = columns
	location.spacing = Vector2(24, 24)
	var starting_force := StartingForce.new()
	starting_force.units = force
	location.starting_force = starting_force
	return location

func _build(location: StartLocation) -> Array:
	_built = location.build_units()
	return _built

func test_builds_the_right_count():
	var units := _build(_start_location(0, {LIZARDKIN: 6, SCOUT: 2}))
	assert_eq(units.size(), 8)

func test_no_force_builds_nothing():
	var location: StartLocation = autofree(StartLocation.new())
	location.starting_force = null
	assert_eq(_build(location).size(), 0)

func test_units_get_the_slot_as_player_id():
	var units := _build(_start_location(1, {LIZARDKIN: 2}))
	for unit in units:
		assert_eq(unit.player_id, 1)

func test_names_are_predictable_and_ordered():
	var units := _build(_start_location(0, {LIZARDKIN: 2, SCOUT: 1}))
	var names := units.map(func(u): return String(u.name))
	assert_eq(names, ["Slot0_Lizardkin_1", "Slot0_Lizardkin_2", "Slot0_LizardkinScout_1"])

func test_two_builds_are_identical():
	# Stand-in for "every peer builds the same thing".
	var location := _start_location(0, {LIZARDKIN: 6, SCOUT: 2})
	var first: Array = location.build_units()
	var second: Array = location.build_units()
	for i in first.size():
		assert_eq(first[i].name, second[i].name)
		assert_eq(first[i].position, second[i].position)
	_built = first + second

func test_grid_is_centered_on_the_location():
	var location := _start_location(0, {LIZARDKIN: 8}, 4)
	location.position = Vector2(500, 300)
	var units := _build(location)
	var sum := Vector2.ZERO
	for unit in units:
		sum += unit.position
	assert_almost_eq(sum / units.size(), location.position, Vector2(0.01, 0.01))

func test_no_two_units_share_a_spot():
	var units := _build(_start_location(0, {LIZARDKIN: 6, SCOUT: 2}))
	var spots := {}
	for unit in units:
		spots[unit.position] = true
	assert_eq(spots.size(), units.size())
```

`test_grid_is_centered_on_the_location` uses 8 units at 4 columns, a full grid. A partial last row (e.g. 6 at 4 columns) isn't centered by the pseudocode in Part 2, and that's fine: the *grid's* box is centered, not the average of the units.

### Integration test: `tests/integration/test_start_locations.gd`

Uses the real `ExpeditionBridge.tscn`. `TestGame._start_test_game_with_players()` always loads `SingleplayerTestMap`, so give it an optional map path first:

- Change its signature to `_start_test_game_with_players(players: Dictionary, map_path := MAP_PATH)` and use `map_path` in its two places that use `MAP_PATH` (`current_map_scene_path` and the `load()`). Existing tests don't change.

```gdscript
extends "res://tests/helpers/TestGame.gd"

# BaseMap._spawn_start_locations(): filled slots get their starting force and camera,
# empty slots get nothing.

const EXPEDITION_BRIDGE := "res://maps/ExpeditionBridge/ExpeditionBridge.tscn"

func _units_for(player_id: int) -> Array:
	return get_tree().get_nodes_in_group("Unit").filter(
		func(u): return is_instance_valid(u) and u.player_id == player_id)

func _start_location(slot: int) -> Node2D:
	return _game.get_node("StartLocation%d" % slot)

func test_both_slots_filled_spawn_both_armies():
	_game = await _start_test_game_with_players(
		{1: _lobby_entry(1, 0, 0), 2: _lobby_entry(2, 1, 1)}, EXPEDITION_BRIDGE)
	assert_eq(_units_for(0).size(), 8)
	assert_eq(_units_for(1).size(), 8)

func test_empty_slot_spawns_nothing():
	_game = await _start_test_game_with_players({1: _lobby_entry(1, 0, 0)}, EXPEDITION_BRIDGE)
	assert_eq(_units_for(0).size(), 8)
	assert_eq(_units_for(1).size(), 0)

func test_spawned_units_have_owners():
	_game = await _start_test_game_with_players(
		{1: _lobby_entry(1, 0, 0), 2: _lobby_entry(2, 1, 1)}, EXPEDITION_BRIDGE)
	for unit in _units_for(0):
		assert_eq(unit.unit_owner, _game.player_map[0])
	for unit in _units_for(1):
		assert_eq(unit.unit_owner, _game.player_map[1])

func test_archon_partners_share_slot_zero():
	# Both peers on slot 0, same team: one army, slot 1 empty.
	_game = await _start_test_game_with_players(
		{1: _lobby_entry(1, 0, 0), 2: _lobby_entry(2, 0, 0)}, EXPEDITION_BRIDGE)
	assert_eq(_units_for(0).size(), 8)
	assert_eq(_units_for(1).size(), 0)

func test_camera_starts_on_own_location():
	_game = await _start_test_game_with_players(
		{1: _lobby_entry(1, 0, 0), 2: _lobby_entry(2, 1, 1)}, EXPEDITION_BRIDGE)
	assert_eq(_player_node(1).starting_camera_position, _start_location(0).position)
	assert_eq(_player_node(2).starting_camera_position, _start_location(1).position)

func test_archon_partners_both_get_the_camera_start():
	_game = await _start_test_game_with_players(
		{1: _lobby_entry(1, 0, 0), 2: _lobby_entry(2, 0, 0)}, EXPEDITION_BRIDGE)
	assert_eq(_player_node(1).starting_camera_position, _start_location(0).position)
	assert_eq(_player_node(2).starting_camera_position, _start_location(0).position)
```

These check `starting_camera_position`, not the camera's final `position`. The camera may clamp to the map limits in a corner, which isn't what's being tested.

If the 8 counts break when `Standard.tres` changes, that's intended: the test is pinned to the shipped starting force. If that gets annoying, read the expected count from `Standard.tres` instead.

**Also add one save/load check** to `test_save_load_round_trip.gd` if it's easy with its helpers: start Expedition Bridge, save, load, and assert the unit count is still 8 per slot (nothing spawned twice) and the names still start with `Slot0_` / `Slot1_`.

---

## Part 6: Manual checks (add to 3.7)

- [ ] In the editor, both start locations show a circle, the slot number and 8 dots, and the dots move when you change `columns` / `spacing`.
- [ ] 2-player H2H on Expedition Bridge: each player has 6 Lizardkin + 2 Scouts in their own corner, in their color, and their camera starts there.
- [ ] Archon on Bounty: only the top-left army exists, on both peers. Both partners' cameras start top-left.
- [ ] Desync monitor quiet at start (names and positions match on both peers).
- [ ] Order a spawned unit around on the client: it moves on the host too (path-based commands find it).
- [ ] Save mid-match in single player (once SP is back in Step 4) and load: same units, no extra army.
- [ ] Restart from the pause menu: a fresh army, not two.
- [ ] Stress test map still spawns its 200 + 200.

---

## Open questions

| Question | Recommendation |
|---|---|
| Should each start location show the slot's player color in the editor? | No. Colors are picked in the lobby, so the editor can't know them. A neutral circle and the slot number are enough. |
| Should `StartingForce` be picked per mode or in the lobby (e.g. "Standard" vs "Rush")? | Not now. One force per start location. If Step 4 wants it, `MapInfo` or the lobby can override `starting_force` before `_spawn_start_locations()` runs. |
| Should `UnitSpawner` move to the same "BaseMap asks" pattern? | No. It's a stress-test tool and works. Leave it. |
| Grid vs. a circle around the start location? | Grid. Simple, predictable, and easy to check against cliffs with the editor dots. Revisit if it looks bad on the real layout in Step 4. |
