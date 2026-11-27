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
	var units
	units = player.player_selection.units
	var offsets := []
	if not units.is_empty():
		offsets = Utility.flock_movement(units, offsets)
	apply_command.rpc(order.command, offsets, order.is_shift)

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
# Shared by _build_click_command() and the mouse cursor, so the cursor never
# promises something the click won't do.
static func click_target_type(command_type: Command.Type, target_unit: Unit, my_team: int) -> Command.Type:
	if target_unit == null:
		return Command.Type.NONE
	# Only a default click (nothing armed) or Attack-Move can lock onto a unit;
	# Move and Patrol act on the ground under it.
	if command_type != Command.Type.ATTACK_MOVE and command_type != Command.Type.NONE:
		return Command.Type.NONE
	# "Enemy" is a team question (unit_owner.team), not valid_commanders, which is
	# about command authority. Ownerless units (e.g. a test map's units for a
	# player slot nobody filled) count as enemies, matching VisionComponent.
	var is_enemy: bool = target_unit.unit_owner == null or target_unit.unit_owner.team != my_team
	if command_type == Command.Type.ATTACK_MOVE or is_enemy:
		return Command.Type.ATTACK
	return Command.Type.FOLLOW

@rpc("any_peer", "call_local", "reliable")
func apply_command(issued_command, position_modifier, is_shift_command: bool = false):
	"""
	Issues commands to the unit (via Unit State Machine), but adjusts the positions of the commands
	if applicable. 
	"""
	var unit_index = 0
	for unit in player.player_selection.units:
		if unit_index >= position_modifier.size():
			break
		if is_shift_command:
			for command in issued_command:
				var command_copy = command.duplicate()
				if command_copy.position != Vector2.ZERO:
					command_copy.position += position_modifier[unit_index]
				if is_instance_valid(unit):
					unit.state_machine.process_command(command_copy, is_shift_command)
			
		else:
			var command_copy = issued_command.duplicate()
			if command_copy.position != Vector2.ZERO:
				command_copy.position += position_modifier[unit_index]
			if is_instance_valid(unit):
				unit.state_machine.process_command(command_copy, is_shift_command)
		unit_index += 1
