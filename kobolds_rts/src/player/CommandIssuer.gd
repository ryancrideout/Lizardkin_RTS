extends Node

class_name CommandIssuer

@onready var player: Player = get_parent()

# Orders waiting to go out on the next physics tick: { "command": ..., "is_shift": bool }.
# Local to the owning peer. Never replicated.
var _outgoing: Array = []

func send(command_payload, is_shift: bool) -> void:
	_outgoing.append({"command": command_payload, "is_shift": is_shift})

func _physics_process(_delta: float) -> void:
	if _outgoing.is_empty():
		return
	var order = _outgoing.pop_front()
	var units: Array = player.player_selection.units.filter(func(u): return is_instance_valid(u))
	if units.is_empty():
		return
	var unit_paths: Array[NodePath] = []
	unit_paths.assign(units.map(func(u): return u.get_path()))
	var offsets = Utility.flock_movement(units, [])
	apply_command.rpc(unit_paths, order.command, offsets, order.is_shift)

# Builds the command for a click. Like StarCraft, a click that lands on a unit's
# hitbox can target that unit:
# - Attack-move: ATTACK any unit, including your own.
# - Default right-click (nothing armed): ATTACK an enemy, FOLLOW an own/allied
#   unit, otherwise it's a plain move.
# Move/Patrol ignore hitboxes. Minimap clicks pass target_unit = null, since
# a minimap pixel covers too much ground to mean "that unit".
func build_click_command(command_type: Command.Type, world_position: Vector2, target_unit: Unit) -> Command:
	var timestamp := Time.get_ticks_msec()
	match click_target_type(command_type, target_unit, player.team):
		Command.Type.ATTACK:
			target_unit.flash_command_target(Unit.ATTACK_FLASH_COLOR)
			return Command.new(Command.Type.ATTACK, world_position, timestamp, target_unit.get_path())
		Command.Type.FOLLOW:
			target_unit.flash_command_target(Unit.FOLLOW_FLASH_COLOR)
			return Command.new(Command.Type.FOLLOW, world_position, timestamp, target_unit.get_path())
	if command_type == Command.Type.NONE:
		command_type = Command.Type.MOVE
	return Command.new(command_type, world_position, timestamp)

# Which command a click with `command_type` armed would issue against `target_unit`:
# ATTACK, FOLLOW, or NONE if the click ignores the unit and acts on the ground.
# Shared by build_click_command() and the mouse cursor, so the cursor never
# promises something the click won't do.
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

@rpc("authority", "call_local", "reliable")
func apply_command(unit_paths: Array, issued_command, offsets: Array, is_shift_command: bool = false) -> void:
	"""
	Issues commands to the unit (via Unit State Machine), but adjusts the positions of the commands
	if applicable. 
	"""
	var units: Array = []
	for path in unit_paths:
		# Keep nulls so indexes still line up with offsets.
		units.append(get_node_or_null(path))

	# One movement group per order, built on each peer from that order's units
	# (instance ids are local, so each peer builds its own).
	var movement_group := {}
	for unit in units:
		if is_instance_valid(unit):
			movement_group[unit.get_instance_id()] = true

	var command_list: Array = issued_command if is_shift_command else [issued_command]
	for i in units.size():
		var unit = units[i]
		if not is_instance_valid(unit) or unit.is_dying():
			continue
		# A peer can only order units its player may command.
		if not unit.valid_commanders.has(player.player_id):
			continue
		unit.movement_group = movement_group
		for command in command_list:
			var command_copy = command.duplicate()
			if command_copy.position != Vector2.ZERO:
				command_copy.position += offsets[i]
			unit.state_machine.process_command(command_copy, is_shift_command)
