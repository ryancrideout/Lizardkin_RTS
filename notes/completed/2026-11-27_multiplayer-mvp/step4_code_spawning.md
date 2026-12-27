# Step 4 Code Notes, Part A: Spawning, Waves, Neutral Orders, Rescues (2026-12-18)

**Branch:** `expedition_bridge_mvp` (suggested), from `main` @ `47765f6`.
**Covers:** `step4_mercenaries_mvp.md` 4.1a (spawning, neutral orders, reinforcements, rescuable units, enemy Deathknights, randomness) and 4.2 items 1-4.
**Other code notes:** `step4_code_rules.md` (match end, lobby options, HUD, solo Bounty), `step4_code_leaderboard.md` (grades, leaderboard).
**Checked against:** `main` @ `47765f6`. Line references are from that commit.

---

## Part 0: What changed since 4.1a (dev, 2026-12-18)

| Topic | 4.1a said | Now |
|---|---|---|
| Spawn locations | Rectangles, with "who it's for" on the location | **A node** (`SpawnLocation`, a numbered point). It only says *where*. |
| What spawns, when | An "alive floor" rule plus a cap | **A list of waves you edit by hand** (`SpawnWave` resources). Each wave: which units, when, which locations it may use, which orders it may get. |
| Lizardkin | Spawned when fewer than N are alive | **Fixed times.** More of them as the end gets closer. |
| Deathknights | Ramp in by time or kills | **After X neutral kills.** |
| Reinforcements | Fixed schedule, with a cap | Fixed schedule at a location near each player's start. **No cap.** Bounty only. |
| Neutral roles | Hunter, Patroller, Raider, Guard | **Idle, Patrol, Attack-Move, Seek** (Seek = the old Hunter). Random pick per group. |
| Patrol points | Separate `Marker2D`s | **The spawn locations themselves.** A wave names which location ids its patrols and attack-moves head for. One kind of node does both jobs. |

Why a node and not a rectangle: StarCraft's editor used rectangles because its triggers needed an *area* ("units in Location 3"). Here nothing asks "is a unit inside this area"; you only need a point to spawn around and a point to walk to. A point plus a grid (the same grid `StartLocation` already uses) covers it, it's one click to place, and it's easy to read in the editor.

**Trigger list, in one sentence:** the director (host only) holds an `Array[SpawnWave]`. When a wave is due, it picks a location from the wave's list, an order from the wave's list, and asks `BaseMap` to spawn the group on every peer.

### Build order

1. Part 1 (`SpawnLocation`) and Part 2 (`BaseMap` spawn function). Test: one hard-coded wave, two instances.
2. Part 3 (neutral unit scenes).
3. Part 4 (`SpawnWave`) and Part 5 (the director): time waves, Idle and Attack-Move first.
4. Kill counting and match end (`step4_code_rules.md` Part 3). Kill-triggered waves need the kill count.
5. Patrol and Seek. Reinforcements (`EACH_PLAYER` waves).
6. Part 6 (rescuable units): starter Lizardkin, then the guarded Deathknight.
7. Part 7's starting wave list, then playtest and tune.

---

## Part 1: `SpawnLocation`

### 1a. Share the grid with `StartLocation`

`StartLocation.grid_offsets()` already does the centered grid. Make the math a static function so `SpawnLocation` can use it too. In `tools/StartLocation.gd`, replace `grid_offsets()` with:

```gdscript
# Offsets for `total` units in a centered grid. Static so SpawnLocation uses the same
# math: units from both always line up the same way.
static func grid(total: int, max_columns: int, grid_spacing: Vector2) -> Array[Vector2]:
	var offsets: Array[Vector2] = []
	if total <= 0:
		return offsets
	var cols: int = mini(max_columns, total)
	var rows: int = ceili(float(total) / cols)
	var origin := -Vector2(cols - 1, rows - 1) * grid_spacing / 2.0
	for i in total:
		@warning_ignore("integer_division")
		offsets.append(origin + Vector2(i % cols, i / cols) * grid_spacing)
	return offsets

# Offsets from this node for `total` units, centered on it. build_units() and _draw() both
# use this, so the editor dots are exactly where the units will spawn.
func grid_offsets(total: int) -> Array[Vector2]:
	return grid(total, columns, spacing)
```

`test_start_location.gd` should still pass unchanged. That's the check that the refactor is safe.

### 1b. `tools/SpawnLocation.gd`

```gdscript
@tool
extends Node2D

class_name SpawnLocation

# A numbered point on the map. It only says *where*. What spawns here, when, and for whom
# is decided by whoever uses it (BountyDirector's waves). Waves also use these as patrol
# and attack-move destinations, so one set of points does both jobs.

## Waves refer to locations by this number. Keep it unique on the map.
@export var id: int = 0:
	set(value):
		id = value
		queue_redraw()

@export var columns: int = 4:
	set(value):
		columns = max(1, value)
		queue_redraw()

@export var spacing: Vector2 = Vector2(24, 24):
	set(value):
		spacing = value
		queue_redraw()

## Editor only: how many dots to preview. It doesn't limit anything in the game.
@export var preview_count: int = 6:
	set(value):
		preview_count = max(0, value)
		queue_redraw()

const EDITOR_COLOR := Color(0.3, 0.9, 1.0)

func _ready() -> void:
	if not Engine.is_editor_hint():
		add_to_group("SpawnLocation")

# World positions for `count` units in this location's grid.
func grid_positions(count: int) -> Array[Vector2]:
	var result: Array[Vector2] = []
	for offset in StartLocation.grid(count, columns, spacing):
		result.append(global_position + offset)
	return result

# World positions for `count` units on a circle around this location (guards around a
# prisoner). The first one is at the right, then clockwise.
func ring_positions(count: int, radius: float) -> Array[Vector2]:
	var result: Array[Vector2] = []
	for i in count:
		result.append(global_position + Vector2.RIGHT.rotated(TAU * i / count) * radius)
	return result

func _draw() -> void:
	if not Engine.is_editor_hint():
		return
	# A square, so it can't be mistaken for a StartLocation's circle.
	draw_rect(Rect2(-12, -12, 24, 24), EDITOR_COLOR, false, 2.0)
	var font := ThemeDB.fallback_font
	var label := "S%d" % id
	var text_size := font.get_string_size(label, HORIZONTAL_ALIGNMENT_CENTER, -1, 16)
	draw_string(font, Vector2(-text_size.x / 2.0, -16.0), label,
		HORIZONTAL_ALIGNMENT_CENTER, -1, 16, EDITOR_COLOR)
	for offset in StartLocation.grid(preview_count, columns, spacing):
		draw_circle(offset, 3.0, EDITOR_COLOR)
```

**Scene:** `tools/SpawnLocation.tscn`, a `Node2D` root with this script, the same as `StartLocation.tscn`.

**Placing them:** in `ExpeditionBridgeBounty.tscn`, add a plain `Node2D` called `SpawnLocations` and put the instances under it, so the map's scene tree stays readable. Name them `SpawnLocation1`, `SpawnLocation2`... to match their `id`. They're found by group, so the parent doesn't matter.

- They go on **Bounty**, not the base map. Only Bounty uses them for now. Move them to the base map if Expedition Bridge ever needs them.
- `grid_positions()` uses `global_position`, and spawned units are children of the map root, so this assumes the map root sits at (0, 0). It does in every map today.
- Water and cliffs: a location's grid is centered on it, so keep each one a grid's width away from water (6 units at 4 columns is about 72 x 24 px). A unit spawned inside a wall gets pushed out or stuck.

---

## Part 2: `BaseMap`: one spawn function for everything

Spawned units are the first units that aren't in the scene file. Every peer has to create the same unit with the **same node name**, because commands, attack targets and the position synchronizer all find units by path. The host decides everything (which scene, where, the names, the owner) and sends one RPC that every peer runs. Same pattern as deaths.

### 2a. Constants and state

In `GameManager.gd`, near the top:

```gdscript
# player_id for units that belong to no slot (Bounty's neutrals). Never a real slot,
# so BaseMap.set_unit_owner() never hands them to a player.
const NEUTRAL_PLAYER_ID := -1
```

In `BaseMap.gd`, under `var players`:

```gdscript
var _spawn_locations: Dictionary = {}   # id -> SpawnLocation
var _next_spawn_id := 0                 # host only; names are decided there

# Every peer, after a spawned group is in the tree. MatchController listens to count kills.
signal units_spawned(units: Array)
```

### 2b. `_register_unit()`: one setup path for every unit

Today `_ready()` and `instantiate_units()` each call `set_unit_owner()` and `_set_unit_selection()` in their own loop. Put that in one function, so scene units, start-location units, loaded units and spawned units can't drift apart:

```gdscript
# Everything a unit needs from the map once it's in the tree.
func _register_unit(unit: Unit) -> void:
	set_unit_owner(unit)
	_set_unit_selection(unit)
	if unit.rescuable:
		unit.make_rescuable_look()   # Part 6
```

In `_ready()`, replace the two calls in the children loop:

```gdscript
	for child in get_children():
		if is_instance_of(child, Unit):
			_register_unit(child)
```

In `instantiate_units()`, the same:

```gdscript
func instantiate_units():
	for child in get_children():
		if is_instance_of(child, Unit):
			_register_unit(child)
	# _ready() already called this, but on a load the units didn't exist yet.
	_set_movement_groups()
```

And at the end of the children loop in `_ready()`, before `_set_movement_groups()`:

```gdscript
	_collect_spawn_locations()
```

```gdscript
func _collect_spawn_locations() -> void:
	# Children are ready before their parent, so every SpawnLocation is in the group by now.
	for location in get_tree().get_nodes_in_group("SpawnLocation"):
		if _spawn_locations.has(location.id):
			push_warning("Two spawn locations use id %d: %s" % [location.id, location.name])
		_spawn_locations[location.id] = location

func get_spawn_location(id: int) -> SpawnLocation:
	return _spawn_locations.get(id)
```

### 2c. The spawn function (host) and the RPC (every peer)

```gdscript
# Host only. Decides the names, then every peer builds the same units (spawn_units).
# units: { PackedScene: count }, walked in insertion order, which is the same everywhere.
# positions: one per unit, in that same order.
# order: a Command dictionary every unit starts with, or {} to stand still.
# Returns the new units' names, so the caller can give them orders later.
func spawn_group(units: Dictionary, positions: Array[Vector2], player_id: int,
		order: Dictionary = {}, rescuable := false) -> Array[String]:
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
func spawn_units(scene_paths: Array, names: Array, positions: Array, player_id: int,
		order: Dictionary, rescuable: bool) -> void:
	var units: Array = []
	for i in scene_paths.size():
		# The wave resources hold these scenes, so load() is a cache hit on every peer.
		var unit: Unit = load(scene_paths[i]).instantiate()
		unit.name = names[i]
		unit.player_id = player_id
		unit.rescuable = rescuable
		# Before add_child: Unit._ready() copies position into movement_target.
		unit.position = positions[i]
		add_child(unit)
		_register_unit(unit)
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
		var unit = get_node_or_null(NodePath(unit_name))
		if is_instance_valid(unit) and not unit.is_dying():
			units.append(unit)
	if not units.is_empty():
		_give_order(units, command, false)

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
	for player in players:
		if player.is_local():
			return player.team
	return -1
```

**Why this works across the network:**

- Reliable RPCs from the host arrive in the order they were sent, on every node. So a `spawn_units` followed by an `order_units` or a `rescue_unit` for the same names always finds the units already there.
- Positions are sent, not worked out on each peer. The host's random picks reach clients as plain numbers.
- Names come from one counter on the host. `Spawn_` can't collide with scene units or `Slot0_Lizardkin_1`.
- `MultiplayerSynchronizer`: each unit's synchronizer gets its authority (1) in `Unit._ready()`. Expect a few "node not found" lines in the first moment after a spawn if the host's position update arrives before the spawn RPC is processed. They should stop right away. If they don't, that's the thing to look at.
- Watch the desync monitor after the first waves (the checks in `step4_mercenaries_mvp.md` 4.1a).

**Single player** goes through the same path. `rpc()` with `call_local` just runs it locally.

---

## Part 3: Neutral units: inherited scenes

Neutrals need weaker stats than the player's Lizardkin (500 kills can't happen at 1-for-1 trades; see "Check these numbers first" in 4.1a). The rescued Deathknight must keep full stats, so the enemy one needs its own data too.

Use **inherited scenes**, not a stats override in code. Then a wave just names the scene, the spawn RPC sends one path, and there's no extra plumbing.

| New file | How | Set |
|---|---|---|
| `resources/unit_data/lizardkin_neutral.tres` | Duplicate `lizardkin.tres` | `max_health = 24`, `damage = 8`, `display_name = "Wild Lizardkin"`. Bounty stays 200 for now. |
| `src/units/lizardkin/NeutralLizardkin.tscn` | Scene > New Inherited Scene from `Lizardkin.tscn` | `stats` = `lizardkin_neutral.tres` |
| `resources/unit_data/deathknight_enemy.tres` | Duplicate `deathknight.tres` | `damage = 60` to start (a full-health Lizardkin survives one hit; see 4.1a "Enemy Deathknights"). Bounty 5,000. |
| `src/units/deathknight/EnemyDeathknight.tscn` | Inherited from `Deathknight.tscn` | `stats` = `deathknight_enemy.tres` |

- 24 health is two hits from a player Lizardkin (12 damage). 8 damage is nine hits on a player Lizardkin (65 health). These are first guesses for the playtest, not tuned numbers.
- The root node keeps the parent scene's name. That doesn't matter: `spawn_units` renames every unit.
- The inherited scenes need no script changes.

---

## Part 4: `SpawnWave`, one line of the trigger list

`resources/SpawnWave.gd`:

```gdscript
extends Resource

class_name SpawnWave

# One line of Bounty's trigger list: what spawns, when, where, and what it does.
# BountyDirector reads an Array of these. Tweak them in the inspector between playtests.

enum Side { NEUTRAL, EACH_PLAYER }
enum Trigger { TIME, KILLS }
enum Order { IDLE, PATROL, ATTACK_MOVE, SEEK }

## Shown in the director's log line when the wave spawns.
@export var label: String = ""
@export var units: Dictionary[PackedScene, int] = {}
## NEUTRAL: one group, at one of `locations`.
## EACH_PLAYER: one group per filled slot, at that slot's entry in `slot_locations`.
@export var side: Side = Side.NEUTRAL
## Nobody's enemy until a player unit walks up to it, then it joins that player.
## Stays neutral until then, even on an EACH_PLAYER wave.
@export var rescuable: bool = false

@export_group("When")
@export var trigger: Trigger = Trigger.TIME
## TIME: seconds into the match. KILLS: neutral kills. When the wave first spawns.
@export var first: float = 20.0
## 0 = once. Otherwise again every this many seconds (or kills).
@export var every: float = 0.0
## 0 = no end. Otherwise no spawns after this many seconds (or kills).
@export var last: float = 0.0

@export_group("Where")
## NEUTRAL: SpawnLocation ids. Each spawn takes the next one from a shuffled list.
@export var locations: Array[int] = []
## EACH_PLAYER: the SpawnLocation id for each slot. Index 0 is slot 1 in the lobby.
@export var slot_locations: Array[int] = []
## On: use the location the wave just above this one used (guards around a prisoner).
@export var same_place_as_previous: bool = false
## 0 = a grid. Otherwise the units stand on a circle this far out.
@export var ring_radius: float = 0.0

@export_group("Orders")
## NEUTRAL only. One is picked at random for the whole group. List one twice to make it
## twice as likely.
@export var orders: Array[Order] = [Order.IDLE]
## Where PATROL and ATTACK_MOVE go: SpawnLocation ids, one picked at random.
@export var order_targets: Array[int] = []

# The next due time (or kill count) after one that just fired. INF = finished.
static func next_due(wave: SpawnWave, fired_at: float) -> float:
	if wave.every <= 0.0:
		return INF
	var next := fired_at + wave.every
	if wave.last > 0.0 and next > wave.last:
		return INF
	return next
```

**Editing waves:** select the director node in `ExpeditionBridgeBounty.tscn`, expand `waves`, and add a `SpawnWave` for each line. They're saved inside the scene, so no extra files. If you'd rather tweak them without opening the map, "Save As" each one to `resources/waves/` and drag it back in; both work.

**The `##` comments** show up as tooltips in the inspector, so the scene explains itself while you tune it.

**Ramping up toward the end** is just more lines: an early wave that stops at 180 s and a bigger, more frequent one from 180 s on. Part 7 has a starting list.

---

## Part 5: `BountyDirector`

`src/bounty/BountyDirector.gd`. Add a `Node` called `BountyDirector` with this script to `ExpeditionBridgeBounty.tscn`, as a direct child of the root.

```gdscript
extends Node

class_name BountyDirector

# Host only. Runs the SpawnWave list: spawns neutrals and reinforcements, gives neutrals
# their orders, re-aims the seekers, and frees rescuable units. Clients have this node too
# (it's in the scene), but it does nothing there: everything it decides reaches them
# through BaseMap's RPCs.

@export var waves: Array[SpawnWave] = []
## 0 = a new random seed every match. Set one to replay a run exactly (single player).
@export var fixed_seed: int = 0
## A NEUTRAL wave skips a location with a player unit this close. 0 = never skip.
@export var keep_clear_radius: float = 200.0
## Seekers re-aim at the nearest player unit this often, in seconds.
@export var seek_interval: float = 5.0
## How close a player unit has to get to free a rescuable unit.
@export var rescue_radius: float = 40.0

const RESCUE_CHECK_INTERVAL := 0.2

var _map: BaseMap
var _match: MatchController
var _rng := RandomNumberGenerator.new()
var _active := false
var _elapsed := 0.0
var _next_due: Array[float] = []    # per wave: the time or kill count it fires next
var _bags: Array = []               # per wave: location ids not used yet this round
var _last_location: SpawnLocation = null
var _seekers: Array = []            # one Array of unit names per SEEK group
var _rescuables: Array[String] = [] # names of units waiting to be freed
var _seek_time := 0.0
var _rescue_time := 0.0

func _ready() -> void:
	set_physics_process(false)
	_map = get_parent()
	# BaseMap makes the MatchController at the end of its own _ready(), which runs after ours.
	await _map.ready
	if not multiplayer.is_server():
		return
	_match = _map.get_node("MatchController")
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

func _physics_process(delta: float) -> void:
	if not _active:
		return
	_elapsed += delta
	for i in waves.size():
		if waves[i].trigger == SpawnWave.Trigger.TIME:
			_fire_if_due(i, _elapsed)
	_seek_time += delta
	if _seek_time >= seek_interval:
		_seek_time = 0.0
		_aim_seekers()
	_rescue_time += delta
	if _rescue_time >= RESCUE_CHECK_INTERVAL:
		_rescue_time = 0.0
		_check_rescues()

func _on_neutral_kills_changed(kills: int) -> void:
	if not _active:
		return
	for i in waves.size():
		if waves[i].trigger == SpawnWave.Trigger.KILLS:
			_fire_if_due(i, kills)

func _on_match_ended(_reason: int, _winning_team: int, _final_scores: Dictionary) -> void:
	_active = false

# `now` is seconds or kills, whichever the wave counts in.
func _fire_if_due(i: int, now: float) -> void:
	if _next_due[i] > now:
		return
	_fire(i)
	_next_due[i] = SpawnWave.next_due(waves[i], _next_due[i])

# --- Spawning ----------------------------------------------------------------

func _fire(i: int) -> void:
	var wave := waves[i]
	if wave.units.is_empty():
		return
	print("[%.0fs] wave '%s'" % [_elapsed, wave.label])
	match wave.side:
		SpawnWave.Side.NEUTRAL:
			_fire_neutral(i)
		SpawnWave.Side.EACH_PLAYER:
			_fire_each_player(wave)

func _fire_neutral(i: int) -> void:
	var wave := waves[i]
	var location := _last_location if wave.same_place_as_previous else _pick_location(i)
	if location == null:
		push_warning("Wave '%s': no spawn location to use" % wave.label)
		return
	_last_location = location
	var order := _pick_order(wave, location)
	var names := _map.spawn_group(wave.units, _positions(wave, location),
		GameManager.NEUTRAL_PLAYER_ID, order.command, wave.rescuable)
	if order.seek:
		_seekers.append(names)
	if wave.rescuable:
		_rescuables.append_array(names)

func _fire_each_player(wave: SpawnWave) -> void:
	# player_map has filled slots only, once per slot (Archon partners share one).
	for slot in _map.player_map:
		if slot >= wave.slot_locations.size():
			push_warning("Wave '%s': no slot_locations entry for slot %d" % [wave.label, slot])
			continue
		var location := _map.get_spawn_location(wave.slot_locations[slot])
		if location == null:
			push_warning("Wave '%s': no SpawnLocation %d" % [wave.label, wave.slot_locations[slot]])
			continue
		_last_location = location
		# A rescuable wave stays neutral until someone frees it (the starter Lizardkin).
		var owner_id: int = GameManager.NEUTRAL_PLAYER_ID if wave.rescuable else slot
		var names := _map.spawn_group(wave.units, _positions(wave, location), owner_id, {}, wave.rescuable)
		if wave.rescuable:
			_rescuables.append_array(names)

func _positions(wave: SpawnWave, location: SpawnLocation) -> Array[Vector2]:
	var count := 0
	for scene in wave.units:
		count += wave.units[scene]
	if wave.ring_radius > 0.0:
		return location.ring_positions(count, wave.ring_radius)
	return location.grid_positions(count)

# The next id from a shuffled list, refilled when it runs out. Pure random can pick the
# same corner four times running, which feels broken. Skips a location with a player
# unit next to it; if every one has, spawns anyway rather than drop the wave.
func _pick_location(i: int) -> SpawnLocation:
	var wave := waves[i]
	if wave.locations.is_empty():
		return null
	var fallback: SpawnLocation = null
	for attempt in wave.locations.size():
		if _bags[i].is_empty():
			_bags[i] = _shuffled(wave.locations)
		var location := _map.get_spawn_location(_bags[i].pop_back())
		if location == null:
			continue
		if fallback == null:
			fallback = location
		if not _player_unit_near(location.global_position):
			return location
	return fallback

func _shuffled(ids: Array[int]) -> Array:
	# Fisher-Yates with our own RNG, so a fixed seed replays the same run.
	var result: Array = ids.duplicate()
	for i in range(result.size() - 1, 0, -1):
		var j := _rng.randi_range(0, i)
		var swap = result[i]
		result[i] = result[j]
		result[j] = swap
	return result

# --- Orders ------------------------------------------------------------------

# { "command": a Command dictionary, or {} to stand still; "seek": true for SEEK groups }
func _pick_order(wave: SpawnWave, from: SpawnLocation) -> Dictionary:
	var idle := {"command": {}, "seek": false}
	if wave.orders.is_empty():
		return idle
	var order: SpawnWave.Order = wave.orders[_rng.randi_range(0, wave.orders.size() - 1)]
	match order:
		SpawnWave.Order.PATROL, SpawnWave.Order.ATTACK_MOVE:
			var target := _pick_target(wave, from)
			if target == null:
				return idle
			var type := Command.Type.PATROL if order == SpawnWave.Order.PATROL else Command.Type.ATTACK_MOVE
			return {"command": _command(type, target.global_position), "seek": false}
		SpawnWave.Order.SEEK:
			var victim = _nearest_player_unit(from.global_position)
			var command: Dictionary = {} if victim == null else _command(Command.Type.ATTACK_MOVE, victim.position)
			return {"command": command, "seek": true}
	return idle

# A random order target that isn't where the group starts.
func _pick_target(wave: SpawnWave, from: SpawnLocation) -> SpawnLocation:
	var choices := wave.order_targets.filter(func(id): return id != from.id)
	if choices.is_empty():
		return null
	return _map.get_spawn_location(choices[_rng.randi_range(0, choices.size() - 1)])

func _command(type: Command.Type, at: Vector2) -> Dictionary:
	return Command.new(type, at, Time.get_ticks_msec()).to_dict()

# Seekers cheat: they always know where the nearest player unit is. Re-aimed every
# seek_interval. Units already fighting are left alone: a new order clears their target
# (_execute_command), so they'd drop the fight.
func _aim_seekers() -> void:
	var still_alive: Array = []
	for names in _seekers:
		var living := _living_units(names)
		if living.is_empty():
			continue
		still_alive.append(living.map(func(u): return String(u.name)))
		var not_fighting := living.filter(func(u): return not _is_fighting(u))
		if not_fighting.is_empty():
			continue
		var victim = _nearest_player_unit(_center(not_fighting))
		if victim == null:
			continue
		_map.order_units.rpc(not_fighting.map(func(u): return String(u.name)),
			_command(Command.Type.ATTACK_MOVE, victim.position))
	_seekers = still_alive

func _is_fighting(unit) -> bool:
	var state = unit.state_machine.state
	return state == UnitStateMachine.State.ENGAGING or state == UnitStateMachine.State.ATTACKING

# --- Rescues -----------------------------------------------------------------

# Uses the rescuable unit's own vision scan (every 0.2 s), so this costs almost nothing.
func _check_rescues() -> void:
	var waiting: Array[String] = []
	for unit_name in _rescuables:
		var unit = _map.get_node_or_null(NodePath(unit_name))
		if not is_instance_valid(unit) or unit.is_dying() or not unit.rescuable:
			continue
		var rescuer = _closest_rescuer(unit)
		if rescuer == null:
			waiting.append(unit_name)
		else:
			_map.rescue_unit.rpc(unit_name, rescuer.player_id)
	_rescuables = waiting

func _closest_rescuer(unit: Unit):
	var best = null
	var best_distance := rescue_radius * rescue_radius
	for other in unit.vision.units_in_vision_range:
		if not _is_living_player_unit(other):
			continue
		var distance := unit.position.distance_squared_to(other.position)
		if distance <= best_distance:
			best_distance = distance
			best = other
	return best

# --- Helpers -----------------------------------------------------------------

func _is_living_player_unit(unit) -> bool:
	return is_instance_valid(unit) and unit.unit_owner != null and not unit.is_dying()

func _nearest_player_unit(from: Vector2):
	var best = null
	var best_distance := INF
	for unit in get_tree().get_nodes_in_group("Unit"):
		if not _is_living_player_unit(unit):
			continue
		var distance := from.distance_squared_to(unit.position)
		if distance < best_distance:
			best_distance = distance
			best = unit
	return best

func _player_unit_near(at: Vector2) -> bool:
	if keep_clear_radius <= 0.0:
		return false
	var nearest = _nearest_player_unit(at)
	return nearest != null and at.distance_to(nearest.position) < keep_clear_radius

func _living_units(names: Array) -> Array:
	var result: Array = []
	for unit_name in names:
		var unit = _map.get_node_or_null(NodePath(unit_name))
		if is_instance_valid(unit) and not unit.is_dying():
			result.append(unit)
	return result

func _center(units: Array) -> Vector2:
	var total := Vector2.ZERO
	for unit in units:
		total += unit.position
	return total / units.size()
```

**What each order does with the code that exists:**

| Order | Command | Behaviour |
|---|---|---|
| IDLE | none | `Commands.NONE`: attacks anything that comes into its 100 px vision, then stays where the fight ended. |
| PATROL | `PATROL` to a target location | Walks between its spawn point and the target forever (`_arrive()` turns it around), fighting what it meets. |
| ATTACK_MOVE | `ATTACK_MOVE` to a target location | Walks there fighting, then idles there. A "raid". |
| SEEK | `ATTACK_MOVE` to the nearest player unit, re-aimed every 5 s | Hunts. A small detachment sent out alone draws the seekers near it, which is the risk/reward you want. |

**Reinforcements** are an `EACH_PLAYER` wave with player units (normal `Lizardkin.tscn`) and no `rescuable`. They arrive idle and belong to the slot. In Co-Op a wiped-out player gets them too, because every filled slot gets a group, which is what 4.1a decided. In Head-to-Head that never matters, because losing every unit ends the match first.

**Single player:** `player_map` has just slot 0, so `EACH_PLAYER` waves spawn once.

**`_seekers` and `_rescuables` are host-only lists** and aren't saved. That's fine: Bounty can't be saved (`step4_code_rules.md` Part 6).

---

## Part 6: Rescuable units

The design is in 4.1a ("Rescuable units"). This is the code. It needs no extra work in `BaseMap` beyond Part 2 and the RPC below.

### 6a. `Unit.gd`

**Do 6d first** (the material file), or the `preload` below stops `Unit.gd` from parsing. And add `GameManager.pvp_enabled` (`step4_code_rules.md` Part 4) before the new `is_enemy_of()`.

Near the other vars:

```gdscript
# Nobody's enemy until a player unit walks up to it; then BountyDirector hands it over
# (BaseMap.rescue_unit). Set before add_child.
var rescuable := false

const RESCUABLE_COLOR := Color(1.0, 0.0, 1.0)
const RESCUABLE_MATERIAL := preload("res://materials/rescuable.tres")
```

Replace `is_enemy_of()` (this also covers the PvP toggle from `step4_code_rules.md` Part 4, so it's the whole function):

```gdscript
# Different team = enemy, with three exceptions:
# - a rescuable unit is nobody's enemy, and nobody is its enemy;
# - ownerless units are enemies of every player, but not of each other;
# - with PvP off (Bounty Head-to-Head lobby option), players aren't enemies of each other.
func is_enemy_of(other: Unit) -> bool:
	if rescuable or other.rescuable:
		return false
	if unit_owner == null or other.unit_owner == null:
		return unit_owner != other.unit_owner
	if unit_owner.team == other.unit_owner.team:
		return false
	return GameManager.pvp_enabled
```

And a function for the look:

```gdscript
# BaseMap._register_unit() calls this after add_child (the health bar's _ready() sets the
# grey border first). set_unit_owner() replaces both when the unit is rescued.
func make_rescuable_look() -> void:
	material = RESCUABLE_MATERIAL
	health_component.set_border_color(RESCUABLE_COLOR)
```

**Save test:** `test_unit_fields_are_saved.gd` goes red as soon as `rescuable` exists. Add it to `NOT_SAVED`:

```gdscript
	"rescuable": "only spawned on score-attack maps, which can't be saved (step4_code_rules.md Part 6)",
```

If Bounty ever gets saving, move it into `SaveLoadManager.unit_data` instead.

### 6b. `BaseMap.rescue_unit()`

```gdscript
# Host -> every peer. BountyDirector decides who got there first.
@rpc("authority", "call_local", "reliable")
func rescue_unit(unit_name: String, new_player_id: int) -> void:
	var unit = get_node_or_null(NodePath(unit_name))
	# Already rescued (two players in the same tick) or killed on the way: nothing to do.
	if not is_instance_valid(unit) or not unit.rescuable or unit.is_dying():
		return
	unit.rescuable = false
	unit.player_id = new_player_id
	set_unit_owner(unit)          # owner, player color, health bar border, command rights
	unit.visible = true           # fog only toggles other teams' units
	unit.flash_command_target(Unit.FOLLOW_FLASH_COLOR)
```

The moment the flag goes off, guards that can see it get it in their next vision scan (`is_enemy_of()` is now true), so the "dive" gamble in 4.1a happens on its own.

### 6c. Clicking on it: `CommandIssuer.click_target_type()`

Replace the function. The PvP-off check is in here too (`step4_code_rules.md` Part 4):

```gdscript
static func click_target_type(command_type: Command.Type, target_unit: Unit, my_team: int) -> Command.Type:
	if target_unit == null:
		return Command.Type.NONE
	# A rescuable unit is nobody's to attack or follow. Any click on it is a plain move
	# (walk over and free it), whatever is armed. The cursor stays green.
	if target_unit.rescuable:
		return Command.Type.NONE
	# Only a default click (nothing armed) or Attack-Move can lock onto a unit;
	# Move and Patrol act on the ground under it.
	if command_type != Command.Type.ATTACK_MOVE and command_type != Command.Type.NONE:
		return Command.Type.NONE
	var is_other_player: bool = target_unit.unit_owner != null and target_unit.unit_owner.team != my_team
	# PvP off: other players' units can't be targeted at all, so the click acts on the ground.
	if is_other_player and not GameManager.pvp_enabled:
		return Command.Type.NONE
	# "Enemy" is a team question (unit_owner.team), not valid_commanders, which is
	# about command authority. Ownerless units count as enemies, matching VisionComponent.
	var is_enemy: bool = target_unit.unit_owner == null or is_other_player
	if command_type == Command.Type.ATTACK_MOVE or is_enemy:
		return Command.Type.ATTACK
	return Command.Type.FOLLOW
```

The cursor (`PlayerInput._update_mouse_cursor()`) already uses this function, so it shows green over a rescuable unit with nothing armed, and plain "Target" (no flash) with Attack-Move armed. No change there.

**Attack-move "rescues" too:** an attack-move to the ground beside a rescuable unit walks there without attacking it (`is_enemy_of()` is false), and the director frees it when a unit gets within 40 px.

### 6d. Material: `materials/rescuable.gdshader` + `materials/rescuable.tres`

The shader is in 4.1a ("Color"). Make `rescuable.tres` a `ShaderMaterial` that uses it. The defaults in the shader are the right values, so the material needs no parameters set.

### 6e. Minimap

In `Minimap._draw()`, the ownerless branch:

```gdscript
		if unit.unit_owner == null:
			blip_color = Unit.RESCUABLE_COLOR if unit.rescuable else Color.DIM_GRAY
			is_own_team = false
```

Fog still hides it until one of your units has seen it, like any neutral.

### 6f. Starter Lizardkin and the prisoner, as waves

Both are just waves (Part 7, rows 1, 7 and 8). Place for them:

- `SpawnLocation` 11 to 14: one per start, 150-200 px from it, on open ground, `columns = 2`, `spacing = (24, 24)`. The starter wave's `slot_locations = [11, 12]` (and 13, 14 later for 4 players).
- `SpawnLocation` 20 to 22: prisoner spots, somewhere worth a detour. Leave 80 px of open ground all round for the guard ring.

---

## Part 7: A starting wave list

First guesses, so there's something to play. The numbers are there to be changed. Location ids are examples: 1-8 for neutral spawns around the map edges and bridges, 9-10 for reinforcements near each start, 11-14 for starter rescues, 20-22 for prisoners.

| # | label | units | side | rescuable | trigger | first | every | last | where | orders |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | Starter rescues | 2 Lizardkin | EACH_PLAYER | on | TIME | 0 | 0 | 0 | slot_locations [11, 12] | — |
| 2 | Early | 4 NeutralLizardkin | NEUTRAL | | TIME | 10 | 20 | 170 | locations 1-8 | PATROL, PATROL, ATTACK_MOVE, IDLE |
| 3 | Middle | 6 NeutralLizardkin | NEUTRAL | | TIME | 180 | 15 | 290 | locations 1-8 | PATROL, ATTACK_MOVE, ATTACK_MOVE, SEEK |
| 4 | Late | 8 NeutralLizardkin | NEUTRAL | | TIME | 300 | 10 | 0 | locations 1-8 | ATTACK_MOVE, SEEK, SEEK |
| 5 | Last minute | 20 NeutralLizardkin | NEUTRAL | | TIME | 360 | 0 | 0 | locations 1-8 | SEEK |
| 6 | Deathknight | 1 EnemyDeathknight | NEUTRAL | | KILLS | 40 | 60 | 0 | locations 1-8 | PATROL, SEEK |
| 7 | Prisoner | 1 Deathknight | NEUTRAL | on | TIME | 0 | 0 | 0 | locations [20, 21, 22] | IDLE |
| 8 | Guards | 6 NeutralLizardkin | NEUTRAL | | TIME | 0 | 0 | 0 | same_place_as_previous, ring_radius 80 | IDLE |
| 9 | Reinforcements | 3 Lizardkin | EACH_PLAYER | | TIME | 60 | 60 | 0 | slot_locations [9, 10] | — |

`order_targets` for rows 2-6: the same ids as `locations` (1-8). The director never sends a group to the spot it started at.

**What that adds up to:** about 36 neutrals by 3:00, 84 by 5:00, roughly 160 by the end plus a Deathknight every 60 kills. That's well short of 500 on purpose: the 500 is the SSS mark, and with "no lulls" the open question is whether there's always something on screen. If there's a quiet patch, shorten that row's `every`. If you're buried, lengthen it.

**Rows 7 and 8 must stay in that order**, and both must be due on the same tick: `same_place_as_previous` reads the location row 7 just used.

---

## Part 8: Tests

Write these as files under `tests/`. They use the SP test map and the existing `TestGame` helper. Spawning without the director: call `BaseMap.spawn_group()` directly, which also runs offline (single player is the host).

### `tests/unit/test_spawn_wave.gd`

```gdscript
extends GutTest

func _wave(first: float, every: float, last: float) -> SpawnWave:
	var wave := SpawnWave.new()
	wave.first = first
	wave.every = every
	wave.last = last
	return wave

func test_once_has_no_next():
	assert_eq(SpawnWave.next_due(_wave(20, 0, 0), 20), INF)

func test_repeats_every():
	assert_eq(SpawnWave.next_due(_wave(20, 15, 0), 20), 35.0)

func test_stops_after_last():
	assert_eq(SpawnWave.next_due(_wave(20, 15, 40), 35), INF)

func test_spawns_exactly_at_last():
	assert_eq(SpawnWave.next_due(_wave(20, 10, 40), 30), 40.0)
```

### `tests/unit/test_spawn_location.gd`

```gdscript
extends GutTest

func _location() -> SpawnLocation:
	var location: SpawnLocation = autofree(SpawnLocation.new())
	location.position = Vector2(300, 200)
	return location

func test_grid_is_centered_on_the_location():
	var location := _location()
	var positions := location.grid_positions(4)
	var center := Vector2.ZERO
	for p in positions:
		center += p
	assert_almost_eq(center / 4.0, location.position, Vector2(0.01, 0.01))

func test_ring_keeps_its_distance():
	var location := _location()
	for p in location.ring_positions(6, 80.0):
		assert_almost_eq(p.distance_to(location.position), 80.0, 0.01)

func test_zero_units_means_no_positions():
	assert_true(_location().grid_positions(0).is_empty())
```

(`global_position` equals `position` here because the node isn't in a tree under anything.)

### `tests/integration/test_spawning.gd`

```gdscript
extends "res://tests/helpers/TestGame.gd"

const LIZARDKIN := preload("res://src/units/lizardkin/Lizardkin.tscn")

func _spawn(count: int, player_id: int, order := {}, rescuable := false) -> Array[String]:
	var positions: Array[Vector2] = []
	for i in count:
		positions.append(Vector2(200 + i * 24, 200))
	return _game.spawn_group({LIZARDKIN: count}, positions, player_id, order, rescuable)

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
	_game.rescue_unit(names[0], 0)
	assert_false(unit.rescuable)
	assert_not_null(unit.unit_owner)
	assert_has(unit.valid_commanders, 0)

func test_second_rescue_is_ignored():
	_game = await _start_test_game()
	var names := _spawn(1, GameManager.NEUTRAL_PLAYER_ID, {}, true)
	_game.rescue_unit(names[0], 0)
	_game.rescue_unit(names[0], 1)
	assert_eq(_game.get_node(names[0]).player_id, 0)
```

`test_spawn_order_survives_the_state_machine_startup` is the one that proves the `call_deferred` ordering in Part 2. Without the deferred call, the unit ends up IDLE with a MOVE it never walks.

### Add to `tests/unit/test_click_target_type.gd`

```gdscript
func test_rescuable_is_never_a_target():
	ownerless_unit.rescuable = true
	assert_eq(CommandIssuer.click_target_type(Command.Type.NONE, ownerless_unit, MY_TEAM), Command.Type.NONE)
	assert_eq(CommandIssuer.click_target_type(Command.Type.ATTACK_MOVE, ownerless_unit, MY_TEAM), Command.Type.NONE)

func test_pvp_off_other_player_is_ground():
	GameManager.pvp_enabled = false
	assert_eq(CommandIssuer.click_target_type(Command.Type.NONE, enemy_unit, MY_TEAM), Command.Type.NONE)
	assert_eq(CommandIssuer.click_target_type(Command.Type.ATTACK_MOVE, enemy_unit, MY_TEAM), Command.Type.NONE)
	GameManager.pvp_enabled = true

func test_pvp_off_neutrals_are_still_enemies():
	GameManager.pvp_enabled = false
	assert_eq(CommandIssuer.click_target_type(Command.Type.NONE, ownerless_unit, MY_TEAM), Command.Type.ATTACK)
	GameManager.pvp_enabled = true
```

Add `after_each()` with `GameManager.pvp_enabled = true` too, so a failed assert can't leave PvP off for the next test file.

### Still manual

The two-instance checks for spawning, orders and rescues are listed in `step4_mercenaries_mvp.md` 4.1a ("Neutral checks"). Run those on two instances; GUT can't see a desync.
