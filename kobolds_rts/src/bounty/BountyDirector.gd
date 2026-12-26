extends Node

class_name BountyDirector

# Host only. Runs the SpawnWave list: spawns neutrals and reinforcements, gives neutrals
# their orders, re-aims the seekers, and frees rescuable units. Clients have this node too
# (it's in the scene), but it does nothing there: everything it decides reaches them
# through MapSpawner's RPCs.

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
var _spawner: MapSpawner
var _spawn_locations: Dictionary = {}   # id -> SpawnLocation. Host only.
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

# Every SpawnLocation on the map is in the group by now (we waited for the map's ready).
func _collect_spawn_locations() -> void:
	for location in get_tree().get_nodes_in_group("SpawnLocation"):
		if _spawn_locations.has(location.id):
			push_warning("Two spawn locations use id %d: %s" % [location.id, location.name])
		_spawn_locations[location.id] = location

func _get_spawn_location(id: int) -> SpawnLocation:
	return _spawn_locations.get(id)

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
	var names
	names = _spawner.spawn_group(wave.units, _positions(wave, location), GameManager.NEUTRAL_PLAYER_ID, order.command, wave.rescuable)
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
		var location := _get_spawn_location(wave.slot_locations[slot])
		if location == null:
			push_warning("Wave '%s': no SpawnLocation %d" % [wave.label, wave.slot_locations[slot]])
			continue
		_last_location = location
		# A rescuable wave stays neutral until someone frees it (the starter Lizardkin).
		var owner_id: int = GameManager.NEUTRAL_PLAYER_ID if wave.rescuable else slot
		var names := _spawner.spawn_group(wave.units, _positions(wave, location), owner_id, {}, wave.rescuable)
		if wave.rescuable:
			_rescuables.append_array(names)

# Where each unit of the group stands: the location's grid (or ring), then moved off any
# unit already there and onto walkable ground (SpawnPlacement). Decided here on the host;
# MapSpawner sends the final positions to every peer, so clients never redo this.
func _positions(wave: SpawnWave, location: SpawnLocation) -> Array[Vector2]:
	var count := 0
	for scene in wave.units:
		count += wave.units[scene]
	var ideal: Array[Vector2]
	if wave.ring_radius > 0.0:
		ideal = location.ring_positions(count, wave.ring_radius)
	else:
		ideal = location.grid_positions(count)
	var center := location.global_position
	var nearby := _unit_positions_near(center, SpawnPlacement.reach(ideal, center))
	return SpawnPlacement.resolve(ideal, nearby, _is_walkable)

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
		var location := _get_spawn_location(_bags[i].pop_back())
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
	var order := SpawnWave.pick_order(wave.order_weights, _rng)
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
	return _get_spawn_location(choices[_rng.randi_range(0, choices.size() - 1)])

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
		_spawner.order_units.rpc(not_fighting.map(func(u): return String(u.name)), _command(Command.Type.ATTACK_MOVE, victim.position))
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
			_spawner.rescue_unit.rpc(unit_name, rescuer.player_id)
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

# Every living unit within `reach`: players', neutrals and rescuables alike. Anything
# standing there blocks a spawn spot, whoever owns it.
func _unit_positions_near(center: Vector2, reach: float) -> Array[Vector2]:
	var result: Array[Vector2] = []
	var reach_squared := reach * reach
	for unit in get_tree().get_nodes_in_group("Unit"):
		if not is_instance_valid(unit) or unit.is_dying():
			continue
		if center.distance_squared_to(unit.position) <= reach_squared:
			result.append(unit.position)
	return result

# On the navmesh (the one TileMapLayer bakes at load), so a spawned unit can walk away.
func _is_walkable(at: Vector2) -> bool:
	var nav_map := get_viewport().find_world_2d().navigation_map
	# Before the navigation server's first sync the map is empty and every point would
	# fail. A wave at time 0 can fire that early. Trust the location then.
	if NavigationServer2D.map_get_iteration_id(nav_map) == 0:
		return true
	return NavigationServer2D.map_get_closest_point(nav_map, at).distance_to(at) < 1.0
