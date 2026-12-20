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
