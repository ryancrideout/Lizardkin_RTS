extends Node

class_name UnitStateMachine

enum State { IDLE, MOVING, ENGAGING, ATTACKING, DYING }
var state: State = State.IDLE
var previous_state: State

@onready var parent = get_parent()

var command_queue: Array = []
signal command_completed
signal unit_died(unit_instance)
signal state_changed(new_state) 
enum Commands {
	NONE,
	MOVE,
	ATTACK_MOVE,
	HOLD,
	PATROL
}
var active_command_type: Commands = Commands.NONE
var active_command = null

func _ready():
	if get_parent().load_state != null:
		call_deferred("_set_state", get_parent().load_state)
	else:
		call_deferred("_set_state", State.IDLE)
	command_completed.connect(_on_command_completed)

func _physics_process(_delta: float) -> void:
	if state != null:
		_state_logic()
		_get_transition()

func process_command(issued_command, is_shift_command: bool):
	if state == State.DYING:
		return
	if not is_shift_command:
		command_queue.clear()
		_execute_command(issued_command)
	else:
		command_queue.append(issued_command)
		if active_command == null:
			_execute_command(command_queue.pop_front())

func _execute_command(issued_command: Dictionary):
	parent.attack_target = null
	active_command = issued_command
	match issued_command.type:
		Command.Type.MOVE:
			active_command_type = Commands.MOVE
			parent.set_movement_target(issued_command.position)
			_set_state(State.MOVING)
		Command.Type.ATTACK_MOVE:
			active_command_type = Commands.ATTACK_MOVE
			parent.set_movement_target(issued_command.position)
			_set_state(State.MOVING)
		Command.Type.PATROL:
			active_command_type = Commands.PATROL
			parent.set_movement_target(issued_command.position)
			parent.set_previous_movement_target(parent.position)
			_set_state(State.MOVING)
		Command.Type.HOLD:
			active_command_type = Commands.HOLD
			_set_state(State.IDLE)
		Command.Type.STOP:
			active_command_type = Commands.NONE
			_set_state(State.IDLE)

func _on_command_completed():
	if state == State.DYING:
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
		State.IDLE:
			pass
		State.MOVING:
			parent.move_along_path()
		State.ENGAGING:
			if parent.has_valid_attack_target():
				if parent.attack_target.get_ref():
					parent.move_to_target(parent.attack_target.get_ref().position)
				else:
					_set_state(State.IDLE)
			else:
				_set_state(State.IDLE)
		State.ATTACKING:
			pass
		State.DYING:
			pass

#func _get_transition():
	#match state:
		#State.IDLE:
			#match active_command_type:
				#Commands.HOLD:
					##if parent.closest_enemy_within_range() != null and parent.stats.can_attack:
						##parent.attack_target = weakref(parent.closest_enemy_within_range())
						##_set_state(State.ATTACKING)
					#var enemy_in_range = parent.closest_enemy_within_range()
					#if enemy_in_range != null and parent.stats.can_attack:
						#parent.attack_target = weakref(enemy_in_range)
						#_set_state(State.ATTACKING)
				##Commands.ATTACK_MOVE:
					##parent.recalculate_path()
					##_set_state(State.MOVING)
				##Commands.PATROL:
					##parent.recalculate_path()
					##_set_state(State.MOVING)
				#Commands.ATTACK_MOVE, Commands.PATROL:
					#var enemy = parent.closest_enemy()
					#if enemy != null and parent.stats.can_attack:
						#parent.attack_target = weakref(enemy)
						#_set_state(State.ENGAGING)
					#else:
						#parent.recalculate_path()
						#_set_state(State.MOVING)
				#Commands.NONE:
					##if parent.closest_enemy() != null and parent.stats.can_attack:
						##parent.attack_target = weakref(parent.closest_enemy())
						##_set_state(State.ENGAGING)
					#var enemy = parent.closest_enemy()
					#if enemy != null and parent.stats.can_attack:
						#parent.attack_target = weakref(enemy)
						#_set_state(State.ENGAGING)
#
		#State.MOVING:
			##if (active_command_type == Commands.ATTACK_MOVE or active_command_type == Commands.PATROL) and parent.closest_enemy() != null and parent.stats.can_attack:
				##parent.attack_target = weakref(parent.closest_enemy())
				##_set_state(State.ENGAGING)
			#var enemy = parent.closest_enemy() if (active_command_type == Commands.ATTACK_MOVE or active_command_type == Commands.PATROL) else null
			#if enemy != null and parent.stats.can_attack:
				#parent.attack_target = weakref(enemy)
				#_set_state(State.ENGAGING)
			#elif parent.position.distance_to(parent.movement_target) < parent.target_max:
				#if active_command_type == Commands.PATROL:
					#var temp_movement_target = parent.movement_target
					#parent.set_movement_target(parent.previous_movement_target)
					#parent.set_previous_movement_target(temp_movement_target)
					## Technically we're issuing a new movement command,
					## So set the state to be moving so the sprite updates.
					#_set_state(State.MOVING)
				#else:
					#parent.movement_target = parent.position
					#_set_state(State.IDLE)
					#active_command_type = Commands.NONE
					## Send a signal that the command has completed.
					#command_completed.emit()
#
		#State.ENGAGING:
			#if not parent.has_valid_attack_target():
				#_set_state(State.IDLE)
			#elif parent.attack_target.get_ref().is_dying():
				#_set_state(State.IDLE)
				#parent.attack_target = null
			##elif parent.closest_enemy_within_range() != null:
				##parent.attack_target = weakref(parent.closest_enemy_within_range())
				##_set_state(State.ATTACKING)
			#else:
				#var enemy_in_range = parent.closest_enemy_within_range()
				#if enemy_in_range != null:
					#parent.attack_target = weakref(enemy_in_range)
					#_set_state(State.ATTACKING)
#
		#State.ATTACKING:
			#if parent.has_valid_attack_target():
				#if parent.attack_target.get_ref().is_dying():
					#_set_state(State.IDLE)
					#parent.attack_target = null
#
		#State.DYING:
			#pass

func _get_transition():
	match state:
		State.IDLE:
			match active_command_type:
				Commands.HOLD:
					var enemy_in_range = parent.closest_enemy_within_range()
					if enemy_in_range != null and parent.stats.can_attack:
						parent.attack_target = weakref(enemy_in_range)
						_set_state(State.ATTACKING)
				Commands.ATTACK_MOVE, Commands.PATROL:
					var enemy = parent.best_enemy_target()
					if enemy != null and parent.stats.can_attack:
						parent.attack_target = weakref(enemy)
						_set_state(State.ENGAGING)
					else:
						parent.recalculate_path()
						_set_state(State.MOVING)
				Commands.NONE:
					var enemy = parent.best_enemy_target()
					if enemy != null and parent.stats.can_attack:
						parent.attack_target = weakref(enemy)
						_set_state(State.ENGAGING)

		State.MOVING:
			var enemy = parent.best_enemy_target() if (active_command_type == Commands.ATTACK_MOVE or active_command_type == Commands.PATROL) else null
			if enemy != null and parent.stats.can_attack:
				parent.attack_target = weakref(enemy)
				_set_state(State.ENGAGING)
			elif parent.position.distance_to(parent.movement_target) < parent.target_max:
				if active_command_type == Commands.PATROL:
					var temp_movement_target = parent.movement_target
					parent.set_movement_target(parent.previous_movement_target)
					parent.set_previous_movement_target(temp_movement_target)
					# Technically we're issuing a new movement command,
					# So set the state to be moving so the sprite updates.
					_set_state(State.MOVING)
				else:
					parent.movement_target = parent.position
					_set_state(State.IDLE)
					active_command_type = Commands.NONE
					# Send a signal that the command has completed.
					command_completed.emit()

		State.ENGAGING:
			if not parent.has_valid_attack_target():
				_set_state(State.IDLE)
			elif parent.attack_target.get_ref().is_dying():
				_set_state(State.IDLE)
				parent.attack_target = null
			else:
				var enemy_in_range = parent.closest_enemy_within_range()
				if enemy_in_range != null:
					parent.attack_target = weakref(enemy_in_range)
					_set_state(State.ATTACKING)
				else:
					# NOTE: Once explicit right-click attack orders exist, skip this
					# for them so a player-chosen target sticks.
					parent.reconsider_attack_target()

		State.ATTACKING:
			if parent.has_valid_attack_target():
				if parent.attack_target.get_ref().is_dying():
					_set_state(State.IDLE)
					parent.attack_target = null

		State.DYING:
			pass

func _set_state(new_state):
	previous_state = state
	state = new_state
	if new_state != null:
		_enter_state(new_state)

func _enter_state(new_state):
	# Emit the state changed so that the animation handler can pick it up.
	state_changed.emit(new_state)
	# This current implementation causes moving units to circle around idle ones.
	# Note: Collision Layer 2 is for the rays.
	match new_state:
		State.IDLE, State.ATTACKING:
			parent.set_collision_layer_value(2, true)
		State.MOVING, State.ENGAGING:
			parent.set_collision_layer_value(2, false)
			
	match new_state:
		State.IDLE, State.ATTACKING, State.DYING:
			# Stop movement command timer as we're no longer in a movement command.
			parent.movement_command_timer.stop()

@rpc("authority", "call_local", "reliable")
func set_dying_state():
	_set_state(State.DYING)
	parent.attack_target = null
	# Deselect the unit once it is dying.
	parent.deselect()
	# Emit signal upon death so unit can be deselected.
	unit_died.emit(parent)
	parent.collision_shape.disabled = true
	parent.multiplayer_synchronizer.public_visibility = false

func _on_StopTimer_timeout():
	# We're going to need more logic to handle shift commands.
	if state != State.DYING:
		_set_state(State.IDLE)
		parent.movement_target = parent.position
		active_command_type = Commands.NONE

# Timer signal that runs when it has been determined that a command should clock out.
func _on_MovementCommandTimer_timeout() -> void:
	if state != State.DYING:
		if parent.previous_distance_to_target != null:
			var current_distance_to_target = parent.position.distance_to(parent.movement_target)
			if abs(current_distance_to_target - parent.previous_distance_to_target) < parent.movement_threshold:
				# If the array isn't empty, we're working with a shift command and want to move 
				# onto the next command.
				if command_queue.size() != 0:
					command_completed.emit()
				# In this case, array is empty so we DON'T have a shift command, it's regular.
				else:
					_set_state(State.IDLE)
					parent.movement_target = parent.position
					active_command_type = Commands.NONE
			else:
				# Reset the previous position.
				parent.previous_distance_to_target = parent.position.distance_to(parent.movement_target)

func _on_AnimationPlayer_animation_finished(_anim_name: StringName) -> void:
	match state:
		State.ATTACKING:
			if parent.has_valid_attack_target():
				if parent.attack_target.get_ref().is_alive():
					if parent.attack_target_within_range():
						_set_state(State.ATTACKING)
					else:
						_set_state(State.ENGAGING)
				else:
					_set_state(State.IDLE)
			else:
				_set_state(State.IDLE)
		State.DYING:
			parent.queue_free()
			# Set the parent object to be null as it can still techncially exist after a 
			# queue_free call.
			parent = null
