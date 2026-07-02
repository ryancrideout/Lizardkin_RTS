extends Node

class_name UnitStateMachine

var state = null
var previous_state = null
var states = {}

@onready var parent = get_parent()

@export var current_command = []
var command_type_list = []
var command_position_list = []
var command_queue: Array = []
signal command_completed
signal state_changed(new_state, states) 

enum Commands {
	NONE,
	MOVE,
	ATTACK_MOVE,
	HOLD,
	PATROL
}
var active_command_type: Commands = Commands.NONE
var active_command = null

enum CommandModifiers {
	NONE,
	ATTACK_MOVE,
	PATROL,
	AWAITING_COMMAND
}
var command_modifier = CommandModifiers.NONE

func _ready():
	_add_state("idle")
	_add_state("moving")
	_add_state("engaging")
	_add_state("attacking")
	_add_state("dying")
	if get_parent().load_state != null:
		call_deferred("_set_state", get_parent().load_state)
	else:
		call_deferred("_set_state", states.idle)
	command_completed.connect(_on_command_completed)

func _physics_process(_delta: float) -> void:
	if state != null:
		_state_logic()
		_get_transition()

func process_command(issued_command, is_shift_command: bool):
	if state == states.dying:
		return
	if not is_shift_command:
		command_queue.clear()
		_execute_command(issued_command)
	else:
		command_queue.append(issued_command)
		if active_command == null:
			_execute_command(command_queue.pop_front())

#func process_command(issued_command, is_shift_command: bool, processing_shift_command: bool = false):
	#"""
	#issued_command is either a dictionary or a list of dictionaries.
	#"""
	#if state != states.dying:
		## Essentially, if we're working with a shift command, perform the commands one by one.
		#if is_shift_command:
			#"""
			#Maybe put the issued command into the command_queue.
			#"""
			## Handle our shift commands, keep going until they're completed.
			#if not processing_shift_command:
				## print(issued_command) # This is absolutely stuff.
				#command_queue = issued_command
				## print(command_queue) # This is stuff as well
			#while command_queue.size() != 0:
				#var individual_command = command_queue.pop_front()
				## We're processing the individual commands at once, so the individual commands
				## as a whole aren't shift commands, they just sum up into one.
				## print(individual_command) # This fires off all of the commands at once.
				#process_command(individual_command, true, true)
				#await Signal(self, "command_completed")
			##elif processing_shift_command:
				##process_command(issued_command, true, true)
		#
		## If we're not working with a shift command, proceed as normal.
		#else:
			## Clear the command queue so that NEW commands overwrite processing shift commands.
			## command_queue.clear()
			#_execute_command(issued_command)

func _execute_command(issued_command: Dictionary):
	active_command = issued_command
	match issued_command.type:
		Command.Type.MOVE:
			active_command_type = Commands.MOVE
			parent.set_movement_target(issued_command.position)
			_set_state(states.moving)
		Command.Type.ATTACK_MOVE:
			active_command_type = Commands.ATTACK_MOVE
			parent.set_movement_target(issued_command.position)
			_set_state(states.moving)
		Command.Type.PATROL:
			active_command_type = Commands.PATROL
			parent.set_movement_target(issued_command.position)
			parent.set_previous_movement_target(parent.position)
			_set_state(states.moving)
		Command.Type.HOLD:
			active_command_type = Commands.HOLD
			_set_state(states.idle)
		Command.Type.STOP:
			active_command_type = Commands.NONE
			_set_state(states.idle)

func _on_command_completed():
	if state == states.dying:
		command_queue.clear()
		active_command = null
		return
	if command_queue.size() > 0:
		_execute_command(command_queue.pop_front())
	else:
		active_command = null
		active_command_type = Commands.NONE

func _state_logic():
	match state:
		states.idle:
			pass
		states.moving:
			parent.move_along_path()
		states.engaging:
			if parent.attack_target.get_ref():
				parent.move_to_target(parent.attack_target.get_ref().position)
			else:
				_set_state(states.idle)
		states.attacking:
			pass
		states.dying:
			pass

func _get_transition():
	match state:
		states.idle:
			match active_command_type:
				Commands.HOLD:
					if parent.closest_enemy_within_range() != null:
						parent.attack_target = weakref(parent.closest_enemy_within_range())
						_set_state(states.attacking)
				Commands.ATTACK_MOVE:
					parent.recalculate_path()
					_set_state(states.moving)
				Commands.PATROL:
					parent.recalculate_path()
					_set_state(states.moving)
				Commands.NONE:
					if parent.closest_enemy() != null:
						parent.attack_target = weakref(parent.closest_enemy())
						_set_state(states.engaging)

		states.moving:
			if (active_command_type == Commands.ATTACK_MOVE) or (active_command_type == Commands.PATROL):
				if parent.closest_enemy() != null:
					parent.attack_target = weakref(parent.closest_enemy())
					_set_state(states.engaging)
			if parent.position.distance_to(parent.movement_target) < parent.target_max:
				if active_command_type == Commands.PATROL:
					var temp_movement_target = parent.movement_target
					parent.set_movement_target(parent.previous_movement_target)
					parent.set_previous_movement_target(temp_movement_target)
					# Technically we're issuing a new movement command,
					# So set the state to be moving so the sprite updates.
					_set_state(states.moving)
				else:
					parent.movement_target = parent.position
					_set_state(states.idle)
					active_command_type = Commands.NONE
					# Send a signal that the command has completed.
					command_completed.emit()

		states.engaging:
			if parent.closest_enemy_within_range() != null:
				parent.attack_target = weakref(parent.closest_enemy())
				_set_state(states.attacking)
			if parent.attack_target == null:
				_set_state(states.idle)
			if parent.attack_target.get_ref().is_dying():
				_set_state(states.idle)
				parent.attack_target = null

		states.attacking:
			if parent.attack_target.get_ref().is_dying():
				_set_state(states.idle)
				parent.attack_target = null

		states.dying:
			pass

func _set_state(new_state):
	previous_state = state
	state = new_state
	if new_state != null:
		_enter_state(new_state)

func _enter_state(new_state):
	# Emit the state changed so that the animation handler can pick it up.
	state_changed.emit(new_state, states)
	# This current implementation causes moving units to circle around idle ones.
	# Note: Collision Layer 2 is for the rays.
	if [states.idle, states.attacking].has(new_state):
		parent.set_collision_layer_value(2, true)
	if [states.moving, states.engaging].has(new_state):
		parent.set_collision_layer_value(2, false)
	if [states.idle, states.attacking, states.dying].has(new_state):
		# Stop movement command timer as we're no longer in a movement command.
		parent.movement_command_timer.stop()

func _add_state(state_name):
	states[state_name] = states.size()

@rpc("any_peer", "call_local", "reliable")
func set_dying_state():
	_set_state(states.dying)

func _on_StopTimer_timeout():
	# We're going to need more logic to handle shift commands.
	if state != states.dying:
		_set_state(states.idle)
		parent.movement_target = parent.position
		active_command_type = Commands.NONE

# Timer signal that runs when it has been determined that a command should clock out.
func _on_MovementCommandTimer_timeout() -> void:
	if state != states.dying:
		if parent.previous_distance_to_target != null:
			var current_distance_to_target = parent.position.distance_to(parent.movement_target)
			if abs(current_distance_to_target - parent.previous_distance_to_target) < parent.movement_threshold:
				# If the array isn't empty, we're working with a shift command and want to move 
				# onto the next command.
				if command_type_list.size() != 0:
					command_completed.emit()
				# In this case, array is empty so we DON'T have a shift command, it's regular.
				else:
					_set_state(states.idle)
					parent.movement_target = parent.position
					active_command_type = Commands.NONE
			else:
				# Reset the previous position.
				parent.previous_distance_to_target = parent.position.distance_to(parent.movement_target)

func _on_AnimationPlayer_animation_finished(_anim_name: StringName) -> void:
	match state:
		states.attacking:
			if parent.attack_target.get_ref():
				if parent.attack_target.get_ref().is_alive():
					if parent.attack_target_within_range():
						_set_state(states.attacking)
					else:
						_set_state(states.engaging)
				else:
					_set_state(states.idle)
			else:
				_set_state(states.idle)
		states.dying:
			parent.queue_free()
			# Set the parent object to be null as it can still techncially exist after a 
			# queue_free call.
			parent = null
