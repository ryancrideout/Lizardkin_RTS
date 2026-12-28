# Step 4: Move spawning and rescues off `BaseMap` (2026-12-19)

**Branch:** `expedition_bridge_bounty` @ `f46bca5`. Line references are from that commit.
**Why:** `BaseMap` sets up the map. Building spawned units, giving neutrals orders and handing rescued units over are a separate job. Today the deciding already lives in `BountyDirector` (host only). This moves the *doing* half (the RPCs that run on every peer) into a new node, `MapSpawner`.
**Do this before:** placing spawn locations and adding `BountyDirector` to the Bounty scene (`step4_spawn_locations_guide.md`). Nothing uses this code in a real map yet, so this is the cheapest time.
**Related:** `step4_dry_run_review.md` (timer fix, weighted orders, grades). The weighted-orders change touches `BountyDirector._pick_order()`. It doesn't conflict with anything here, so do the two in either order.

---

## Part 0: The shape after the change

| Node | Runs on | Job |
|---|---|---|
| `BaseMap` | every peer | Sets up the map: players, start locations, unit registration, ownership (`set_unit_owner`), cameras. Makes `MapSpawner` and `MatchController`. |
| `MapSpawner` (new) | every peer | Builds spawned units, gives neutrals orders, hands rescued units over. Holds the RPCs. **Decides nothing.** |
| `BountyDirector` | host only (does nothing on clients) | Decides everything: which wave, which location, which order, who rescued whom. Owns the spawn-location lookup. Calls `MapSpawner`. |
| `MatchController` | every peer | Unchanged, except it listens to `MapSpawner.units_spawned` instead of `BaseMap.units_spawned`. |

**Why two nodes and not the RPCs on `BountyDirector`:** you'd have one 300-line file with some functions that run on the host only and some that run on every peer. "Does this run on clients?" would then need answering function by function. With two nodes the answer is the node: director = host, spawner = everyone.

**Why `BaseMap` makes it in code instead of putting it in a scene:** none of the maps inherit `maps/templates/BaseMap.tscn`. They only use `BaseMap.gd` (`ExpeditionBridge.tscn` has its own root, and `ExpeditionBridgeBounty.tscn` inherits that). So a node added to `BaseMap.tscn` wouldn't reach any map. `MatchController` and `DesyncMonitor` are already made in `_ready()` for the same reason, and that gives every map, on every peer, a node at the same path (`Game/MapSpawner`). RPCs need that.

**Why spawned units still go under the map, not under the spawner:** y-sort, `get_node("Spawn_12")` lookups, `MatchController`'s group scans and `BountyDirector._living_units()` all expect units to be direct children of the map. The spawner calls `_map.add_child(unit)`.

**Name:** `UnitSpawner` is taken (`tools/UnitSpawner.gd`, the stress-test map's editor tool), so this one is `MapSpawner`.

---

## Part 1: New file `src/globals/MapSpawner.gd`

It sits next to `MatchController.gd`, the other per-match node that `BaseMap` makes. Everything below the header is moved from `BaseMap.gd` (lines 260-349). The changes from the `BaseMap` version are marked `# changed`.

```gdscript
extends Node

class_name MapSpawner

# Every peer. Builds, orders and hands over units that weren't in the map scene.
# BaseMap makes this in _ready(), so every map has one at the same path on every peer
# (the RPCs need that). It decides nothing: the host's BountyDirector decides, and these
# RPCs carry that out everywhere. Spawned units are added to the map, not to this node:
# y-sort, finding units by name and MatchController all look at the map's children.

# Every peer, after a spawned group is in the tree. MatchController listens to count kills.
signal units_spawned(units: Array)

var _map: BaseMap
var _next_spawn_id := 0   # host only; names are decided there

func _ready() -> void:
	_map = get_parent()

# Host only. Decides the names, then every peer builds the same units (spawn_units).
# units: { PackedScene: count }, walked in insertion order, which is the same everywhere.
# positions: one per unit, in that same order.
# order: a Command dictionary every unit starts with, or {} to stand still.
# Returns the new units' names, so the caller can give them orders later.
func spawn_group(units: Dictionary, positions: Array[Vector2], player_id: int, order: Dictionary = {}, rescuable := false) -> Array[String]:
	var scene_paths: Array[String] = []
	for scene in units:
		for n in units[scene]:
			scene_paths.append(scene.resource_path)
	if scene_paths.size() != positions.size():
		push_error("spawn_group: %d units but %d positions" % [scene_paths.size(), positions.size()])
		return []
	var names: Array[String] = []
	for i in scene_paths.size():
		_next_spawn_id += 1
		names.append("Spawn_%d" % _next_spawn_id)
	spawn_units.rpc(scene_paths, names, positions, player_id, order, rescuable)
	return names

@rpc("authority", "call_local", "reliable")
func spawn_units(scene_paths: Array, names: Array, positions: Array, player_id: int, order: Dictionary, rescuable: bool) -> void:
	var units: Array = []
	for i in scene_paths.size():
		# The wave resources hold these scenes, so load() is a cache hit on every peer.
		var unit: Unit = load(scene_paths[i]).instantiate()
		unit.name = names[i]
		unit.player_id = player_id
		unit.rescuable = rescuable
		# Before add_child: Unit._ready() copies position into movement_target.
		unit.position = positions[i]
		_map.add_child(unit)          # changed: the map, not this node
		_map.register_unit(unit)      # changed: was _register_unit, now public
		# Fog shows it on its next update if this peer's team can see it. Until then,
		# hide anything that isn't ours, so it can't flash up inside the fog.
		if unit.unit_owner == null or unit.unit_owner.team != _local_team():
			unit.visible = false
		units.append(unit)
	if not order.is_empty():
		# The state machine sets IDLE with call_deferred() in its _ready(). Deferred calls
		# run in the order they were queued, so the order goes in after that, not under it.
		_give_order(units, order, true)
	units_spawned.emit(units)

# Host -> every peer. Orders for units no Player commands (neutrals). CommandIssuer can't
# do this: it needs a Player, and apply_command() checks valid_commanders.
@rpc("authority", "call_local", "reliable")
func order_units(unit_names: Array, command: Dictionary) -> void:
	var units: Array = []
	for unit_name in unit_names:
		var unit = _map.get_node_or_null(NodePath(unit_name))   # changed: _map.
		if is_instance_valid(unit) and not unit.is_dying():
			units.append(unit)
	if not units.is_empty():
		_give_order(units, command, false)

# Host -> every peer. BountyDirector decides who got there first.
@rpc("authority", "call_local", "reliable")
func rescue_unit(unit_name: String, new_player_id: int) -> void:
	var unit = _map.get_node_or_null(NodePath(unit_name))       # changed: _map.
	# Already rescued (two players in the same tick) or killed on the way: nothing to do.
	if not is_instance_valid(unit) or not unit.rescuable or unit.is_dying():
		return
	unit.rescuable = false
	unit.player_id = new_player_id
	_map.set_unit_owner(unit)     # changed: _map. Owner, player color, health bar border, command rights
	unit.visible = true           # fog only toggles other teams' units
	unit.flash_command_target(Unit.FOLLOW_FLASH_COLOR)

# Same spreading as a player's order: one movement group, and an offset per unit from
# Utility.flock_movement(). It only depends on the unit list, so every peer gets the same.
func _give_order(units: Array, command: Dictionary, deferred: bool) -> void:
	var movement_group := {}
	for unit in units:
		movement_group[unit.get_instance_id()] = true
	var offsets = Utility.flock_movement(units, [])
	for i in units.size():
		var unit = units[i]
		unit.movement_group = movement_group
		var command_copy: Dictionary = command.duplicate()
		if command_copy.position != Vector2.ZERO:
			command_copy.position += offsets[i]
		if deferred:
			unit.state_machine.process_command.call_deferred(command_copy, false)
		else:
			unit.state_machine.process_command(command_copy, false)

func _local_team() -> int:
	for player in _map.players:   # changed: _map.players
		if player.is_local():
			return player.team
	return -1
```

---

## Part 2: `maps/templates/BaseMap.gd`

### 2a. Top of the file: remove three lines

Delete these (lines 9, 10, 12-13):

```gdscript
var _spawn_locations: Dictionary = {}   # id -> SpawnLocation
var _next_spawn_id := 0                 # host only; names are decided there

# Every peer, after a spawned group is in the tree. MatchController listens to count kills.
signal units_spawned(units: Array)
```

The top should now be:

```gdscript
extends Node

class_name BaseMap

@export var PlayerScene : PackedScene

var player_map = {}      # player_id -> the Player node that owns that slot's units
var players: Array = []  # every Player node, one per peer (Archon partners share a player_id)
```

### 2b. `_ready()`: rename one call, drop one call, make the spawner

The full `_ready()` after the change. Three edits compared with now:

1. `_register_unit(child)` becomes `register_unit(child)`.
2. `_collect_spawn_locations()` is gone (it moves to `BountyDirector`, Part 3).
3. The spawner is made right before the `MatchController`, with the timer-fix loop from `step4_dry_run_review.md` Part 1 already in.

```gdscript
func _ready():
	# Pause the game while we load everything.
	get_tree().paused = true
	_enable_y_sort()
	if GameManager.is_loaded_game:
		_instantiate_data_from_load()
	else:
		_instantiate_players()
		_spawn_start_locations()

	# Start going though all of the child nodes that exist on the map.
	for child in get_children():
		if is_instance_of(child, Unit):
			register_unit(child)
			
		if child.is_in_group("TileMap"):
			_set_map_dimensions(child)
	
	_set_movement_groups()

	# After we've looked at all of the children nodes, we can initalize the player cameras.
	_initialize_player_cameras()
	# After everything else has been loaded, resume all timers.
	if GameManager.is_loaded_game:
		GameManager.resume_all_combo_timers()
		
	if NetworkManager.is_online():
		# Stay paused until every peer has the map loaded.
		NetworkManager.report_map_loaded()
	else:
		get_tree().paused = false
	
	NetworkManager.peer_left.connect(_on_peer_left)
	# Tooling for monitoring desyncs.
	if NetworkManager.is_online() and OS.is_debug_build():
		var monitor = preload("res://src/globals/DesyncMonitor.gd").new()
		monitor.name = "DesyncMonitor"
		add_child(monitor)

	# Before the MatchController: its _ready() connects to units_spawned.
	var spawner := MapSpawner.new()
	spawner.name = "MapSpawner"     # the RPCs need the same path on every peer
	add_child(spawner)

	var map_info := _map_info()
	var match_controller = preload("res://src/globals/MatchController.gd").new()
	match_controller.name = "MatchController"
	match_controller.setup(map_info.time_limit_sec if map_info != null else 0)
	if map_info != null:
		match_controller.set_rules(map_info.neutral_kill_target, _win_condition(), map_info.score_attack)
	add_child(match_controller)
	for player in players:
		player.connect_match_controller(match_controller)
	GameManager.pvp_enabled = _pvp_enabled()
```

**Timing check:** clients make their spawner in `_ready()`, before `report_map_loaded()` has been answered. The host's director can't fire a wave until `begin_match` unpauses the tree. So every client has `Game/MapSpawner` before the first `spawn_units` RPC can arrive.

### 2c. `instantiate_units()`: rename the call

```gdscript
# This should only be called when we load a game.
func instantiate_units():
	for child in get_children():
		if is_instance_of(child, Unit):
			register_unit(child)
	# _ready() already called this, but on a load the units didn't exist yet.
	_set_movement_groups()
```

### 2d. `_register_unit()` becomes public

`MapSpawner` calls it now, so it loses the underscore:

```gdscript
# Everything a unit needs from the map once it's in the tree. MapSpawner calls this too.
func register_unit(unit: Unit) -> void:
	set_unit_owner(unit)
	_set_unit_selection(unit)
	if unit.rescuable:
		unit.make_rescuable_look()
```

### 2e. Delete everything that moved

Delete these functions from `BaseMap.gd` completely:

- `_collect_spawn_locations()` (lines 249-254), moves to `BountyDirector`
- `get_spawn_location()` (lines 256-257), moves to `BountyDirector`
- `spawn_group()` (lines 259-279)
- `spawn_units()` (lines 281-301)
- `order_units()` (lines 303-313)
- `_give_order()` (lines 315-331)
- `_local_team()` (lines 333-337)
- `rescue_unit()` (lines 339-350)

`_pvp_enabled()` at the bottom stays.

**Check when you're done:** search `BaseMap.gd` for `spawn`. The only hits should be `_spawn_start_locations` (the function and its call) and the `MapSpawner` lines in `_ready()`.

---

## Part 3: `src/bounty/BountyDirector.gd`

### 3a. Header comment

Change the last line of the header from "through BaseMap's RPCs." to:

```gdscript
# Host only. Runs the SpawnWave list: spawns neutrals and reinforcements, gives neutrals
# their orders, re-aims the seekers, and frees rescuable units. Clients have this node too
# (it's in the scene), but it does nothing there: everything it decides reaches them
# through MapSpawner's RPCs.
```

### 3b. Two new variables

Add these under `var _map: BaseMap`:

```gdscript
var _map: BaseMap
var _spawner: MapSpawner
var _spawn_locations: Dictionary = {}   # id -> SpawnLocation. Host only.
var _match: MatchController
```

### 3c. `_ready()`: get the spawner, collect the locations

```gdscript
func _ready() -> void:
	set_physics_process(false)
	_map = get_parent()
	# BaseMap makes the MapSpawner and the MatchController at the end of its own _ready(),
	# which runs after ours.
	await _map.ready
	if not multiplayer.is_server():
		return
	_spawner = _map.get_node("MapSpawner")
	_match = _map.get_node("MatchController")
	_collect_spawn_locations()
	_match.neutral_kills_changed.connect(_on_neutral_kills_changed)
	_match.match_ended.connect(_on_match_ended)
	if fixed_seed != 0:
		_rng.seed = fixed_seed
	else:
		_rng.randomize()
	print("BountyDirector seed: %d" % _rng.seed)
	for wave in waves:
		_next_due.append(wave.first)
		_bags.append([])
	_active = true
	# The tree stays paused until every peer has loaded, so this starts counting at
	# begin_match, the same moment as the match timer.
	set_physics_process(true)
```

Only the host collects locations. Clients never need them, because the host sends positions in the spawn RPC.

### 3d. The two moved location functions

Put them at the top of the `# --- Spawning ---` section. `get_spawn_location` becomes private, since only the director uses it now:

```gdscript
# Every SpawnLocation on the map is in the group by now (we waited for the map's ready).
func _collect_spawn_locations() -> void:
	for location in get_tree().get_nodes_in_group("SpawnLocation"):
		if _spawn_locations.has(location.id):
			push_warning("Two spawn locations use id %d: %s" % [location.id, location.name])
		_spawn_locations[location.id] = location

func _get_spawn_location(id: int) -> SpawnLocation:
	return _spawn_locations.get(id)
```

### 3e. Every call that changes

Seven lines. Each one is shown in full, before and after.

**`_fire_neutral()`, the spawn call (line 112):**

```gdscript
	var names := _map.spawn_group(wave.units, _positions(wave, location),
		GameManager.NEUTRAL_PLAYER_ID, order.command, wave.rescuable)
```
becomes
```gdscript
	var names := _spawner.spawn_group(wave.units, _positions(wave, location),
		GameManager.NEUTRAL_PLAYER_ID, order.command, wave.rescuable)
```

**`_fire_each_player()`, the location lookup (line 125):**

```gdscript
		var location := _map.get_spawn_location(wave.slot_locations[slot])
```
becomes
```gdscript
		var location := _get_spawn_location(wave.slot_locations[slot])
```

**`_fire_each_player()`, the spawn call (line 132):**

```gdscript
		var names := _map.spawn_group(wave.units, _positions(wave, location), owner_id, {}, wave.rescuable)
```
becomes
```gdscript
		var names := _spawner.spawn_group(wave.units, _positions(wave, location), owner_id, {}, wave.rescuable)
```

**`_pick_location()`, the location lookup (line 155):**

```gdscript
		var location := _map.get_spawn_location(_bags[i].pop_back())
```
becomes
```gdscript
		var location := _get_spawn_location(_bags[i].pop_back())
```

**`_pick_target()`, the return (line 200):**

```gdscript
	return _map.get_spawn_location(choices[_rng.randi_range(0, choices.size() - 1)])
```
becomes
```gdscript
	return _get_spawn_location(choices[_rng.randi_range(0, choices.size() - 1)])
```

**`_aim_seekers()`, the order RPC (lines 221-222):**

```gdscript
		_map.order_units.rpc(not_fighting.map(func(u): return String(u.name)),
			_command(Command.Type.ATTACK_MOVE, victim.position))
```
becomes
```gdscript
		_spawner.order_units.rpc(not_fighting.map(func(u): return String(u.name)),
			_command(Command.Type.ATTACK_MOVE, victim.position))
```

**`_check_rescues()`, the rescue RPC (line 242):**

```gdscript
			_map.rescue_unit.rpc(unit_name, rescuer.player_id)
```
becomes
```gdscript
			_spawner.rescue_unit.rpc(unit_name, rescuer.player_id)
```

**These stay as they are:** `_map.get_node_or_null(NodePath(unit_name))` in `_check_rescues()` and `_living_units()`, and `_map.player_map` in `_fire_each_player()`. Units are still the map's children, and the player map is still the map's.

**Check when you're done:** search `BountyDirector.gd` for `_map.`. You should see only `_map = get_parent()`, `await _map.ready`, the two `_map.get_node(...)` lines in `_ready()`, the two `_map.get_node_or_null` lines and `_map.player_map`.

---

## Part 4: `src/globals/MatchController.gd`

In `_ready()`, the last two lines:

```gdscript
	# Units spawned later (step4_code_spawning.md Part 2) arrive through this.
	get_parent().units_spawned.connect(_on_units_spawned)
```
become
```gdscript
	# Units spawned later arrive through this. BaseMap adds the MapSpawner first.
	get_parent().get_node("MapSpawner").units_spawned.connect(_on_units_spawned)
```

---

## Part 5: `src/units/Unit.gd`: two comments

Line 82-83:

```gdscript
# Nobody's enemy until a player unit walks up to it; then BountyDirector hands it over
# (MapSpawner.rescue_unit). Set before add_child.
var rescuable := false
```

Line 387:

```gdscript
# BaseMap.register_unit() calls this after add_child (the health bar's _ready() sets the
# grey border first). set_unit_owner() replaces both when the unit is rescued.
```

---

## Part 6: Tests

### `tests/integration/test_spawning.gd`: the whole file

The existing tests call the spawner instead of the map. There are two new tests: every map has a spawner, and spawned units end up as the map's children while the signal comes from the spawner.

```gdscript
extends "res://tests/helpers/TestGame.gd"

const LIZARDKIN := preload("res://src/units/lizardkin/Lizardkin.tscn")

func _spawner() -> MapSpawner:
	return _game.get_node("MapSpawner")

func _spawn(count: int, player_id: int, order := {}, rescuable := false) -> Array[String]:
	var positions: Array[Vector2] = []
	for i in count:
		positions.append(Vector2(200 + i * 24, 200))
	return _spawner().spawn_group({LIZARDKIN: count}, positions, player_id, order, rescuable)

func test_every_map_has_a_spawner():
	_game = await _start_test_game()
	assert_not_null(_game.get_node_or_null("MapSpawner"))

func test_spawned_units_are_children_of_the_map():
	_game = await _start_test_game()
	watch_signals(_spawner())
	var names := _spawn(2, GameManager.NEUTRAL_PLAYER_ID)
	assert_eq(_game.get_node(names[0]).get_parent(), _game)
	assert_null(_spawner().get_node_or_null(names[0]))
	assert_signal_emitted(_spawner(), "units_spawned")

func test_names_are_unique_and_in_order():
	_game = await _start_test_game()
	var first := _spawn(2, GameManager.NEUTRAL_PLAYER_ID)
	var second := _spawn(1, GameManager.NEUTRAL_PLAYER_ID)
	assert_eq(first, ["Spawn_1", "Spawn_2"] as Array[String])
	assert_eq(second, ["Spawn_3"] as Array[String])
	assert_not_null(_game.get_node_or_null("Spawn_3"))

func test_neutral_spawn_has_no_owner():
	_game = await _start_test_game()
	var names := _spawn(1, GameManager.NEUTRAL_PLAYER_ID)
	var unit: Unit = _game.get_node(names[0])
	assert_null(unit.unit_owner)
	assert_true(unit.valid_commanders.is_empty())
	assert_true(unit.is_in_group("Unit"))

func test_player_spawn_belongs_to_the_slot():
	_game = await _start_test_game()
	var names := _spawn(1, 0)
	var unit: Unit = _game.get_node(names[0])
	assert_not_null(unit.unit_owner)
	assert_eq(unit.unit_owner.player_id, 0)
	assert_has(unit.valid_commanders, 0)

func test_spawn_order_survives_the_state_machine_startup():
	_game = await _start_test_game()
	var order := Command.new(Command.Type.MOVE, Vector2(600, 200), 0).to_dict()
	var names := _spawn(1, GameManager.NEUTRAL_PLAYER_ID, order)
	await wait_physics_frames(2)
	var unit: Unit = _game.get_node(names[0])
	assert_eq(unit.state_machine.state, UnitStateMachine.State.MOVING)

func test_rescue_hands_the_unit_over():
	_game = await _start_test_game()
	var names := _spawn(1, GameManager.NEUTRAL_PLAYER_ID, {}, true)
	var unit: Unit = _game.get_node(names[0])
	assert_true(unit.rescuable)
	_spawner().rescue_unit(names[0], 0)
	assert_false(unit.rescuable)
	assert_not_null(unit.unit_owner)
	assert_has(unit.valid_commanders, 0)

func test_second_rescue_is_ignored():
	_game = await _start_test_game()
	var names := _spawn(1, GameManager.NEUTRAL_PLAYER_ID, {}, true)
	_spawner().rescue_unit(names[0], 0)
	_spawner().rescue_unit(names[0], 1)
	assert_eq(_game.get_node(names[0]).player_id, 0)
```

### `test_match_controller.gd`

Search it for `units_spawned` or `spawn_group`. At `f46bca5` it uses neither, so it should need no change. If a later test emits `_game.units_spawned`, change it to `_game.get_node("MapSpawner").units_spawned`.

### By hand, after the tests pass

1. Single player on Expedition Bridge Bounty. Once `BountyDirector` and a few waves are in (`step4_spawn_locations_guide.md`), check that waves spawn, kills count toward the end, and a rescued unit turns your color.
2. Two instances, Co-Op. Check that the client sees the same spawns as the host, and watch the desync monitor through the first few waves.
3. Single player on the old test maps (Singleplayer, Multiplayer, Stress). Nothing should change. They get a `MapSpawner` that never does anything.
