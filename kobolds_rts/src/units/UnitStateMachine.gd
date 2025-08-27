extends Node

class_name UnitStateMachine

var state = null
var previous_state = null
var states = {}

@onready var parent = get_parent()

@export var current_command = []
var command_name_list = []
var command_position_list = []
signal command_completed

enum Commands {
	NONE,
	MOVE,
	ATTACK_MOVE,
	HOLD,
	PATROL
}
var command = Commands.NONE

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

func _physics_process(_delta: float) -> void:
	if state != null:
		_state_logic()
		_get_transition()

# I think we have a "process_command" function here that looks very similar
# To the input command. 
func process_command(command_name, command_position, is_shift_command):
	# If NOT a shift command, clear the shift queue - 
	if !is_shift_command:
		command_name_list.clear()
		command_position_list.clear()
	# NOTE: command_position can be null
	# Do we need to be selected to do commands?
	# if parent.selected and state != states.dying:
	if state != states.dying:
		current_command = [command_name, command_position]
		# Essentially, if we're working with a shift command, perform the commands one by one.
		if type_string(typeof(command_name)) == "Array":
			command_name_list = command_name
			command_position_list = command_position
			# Handle our shift commands, keep going until they're completed.
			while command_name_list.size() != 0:
				var command_name_element = command_name_list.pop_front()
				var command_position_element = command_position_list.pop_front()
				process_command(command_name_element, command_position_element, true)
				await Signal(self, "command_completed")
		
		# If we're not working with a shift command, proceed as normal.
		else:
			match command_name:
				"attack_move":
					command_modifier = CommandModifiers.ATTACK_MOVE
				"patrol":
					command_modifier = CommandModifiers.PATROL
				"hold":
					command = Commands.HOLD
					_set_state(states.idle)
				"stop":
					command = Commands.NONE
					_set_state(states.idle)
				"right_click":
					parent.set_movement_target(command_position)
					_set_state(states.moving)
					match command_modifier:
						CommandModifiers.NONE:
							command = Commands.MOVE
						CommandModifiers.ATTACK_MOVE:
							command = Commands.ATTACK_MOVE
						CommandModifiers.PATROL:
							command = Commands.PATROL
							parent.set_previous_movement_target(parent.position)
					# Command has been issued, reset the command modifier
					command_modifier = CommandModifiers.NONE
				"left_click":
					# This command should only fire off if they're in "attack move" state.
					match command_modifier:
						CommandModifiers.ATTACK_MOVE:
							parent.set_movement_target(command_position)
							_set_state(states.moving)
							command = Commands.ATTACK_MOVE
							# Command has been issued, reset the command modifier
							command_modifier = CommandModifiers.AWAITING_COMMAND
						CommandModifiers.PATROL:
							parent.set_movement_target(command_position)
							parent.set_previous_movement_target(parent.position)
							_set_state(states.moving)
							command = Commands.PATROL
							# There could be an arugment to make this "AWAITING COMMAND"
							command_modifier = CommandModifiers.NONE
						_: # The "Default" case
							command_modifier = CommandModifiers.NONE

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
			match command:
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
			if (command == Commands.ATTACK_MOVE) or (command == Commands.PATROL):
				if parent.closest_enemy() != null:
					parent.attack_target = weakref(parent.closest_enemy())
					_set_state(states.engaging)
			if parent.position.distance_to(parent.movement_target) < parent.target_max:
				if command == Commands.PATROL:
					var temp_movement_target = parent.movement_target
					parent.set_movement_target(parent.previous_movement_target)
					parent.set_previous_movement_target(temp_movement_target)
					# Technically we're issuing a new movement command,
					# So set the state to be moving so the sprite updates.
					_set_state(states.moving)
				else:
					parent.movement_target = parent.position
					_set_state(states.idle)
					command = Commands.NONE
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

func determine_direction(origin: Vector2, target: Vector2):
	"""
	This absolutely needs to live in a component, or a helper script (maybe it's a global?) so it
	can be accessed by other methods. I think having this as a compenent would be helpful, because
	then I think it's easier to partition the logic.
	
	I think we return degrees, because then based on the degree range then we can decide to flip the
	sprite.
	"""
	"""
	Degree Legend
			-90
		-135	-45
	-180			0
	180				0
		135		45
			90
	"""
	
	# In theory, we could remove some of these calculations if we wanted to optimize them.
	# For now though, I'm sticking with degrees as they're the easiest to work with.
	var direction_vector = origin.direction_to(target)
	var angle_in_radians = direction_vector.angle()
	var angle_in_degrees = rad_to_deg(angle_in_radians)
	
	return angle_in_degrees

func _update_sprite():
	"""
	I should make a cardinality/direction calculator, where it takes a starting direction and a 
	target direction. And then based on that, calculate the angle?
	"""
	match state:
		states.idle:
			parent.animation_player.play("Idle")
		states.moving:
			var direction_degree = determine_direction(parent.position, parent.movement_target)
			#if parent.position.x <= parent.movement_target.x:
				#parent.sprite.flip_h = false
			#elif parent.position.x > parent.movement_target.x:
				#parent.sprite.flip_h = true
			# Put this in a function
			if abs(direction_degree) > 90:
				parent.sprite.flip_h = true
			elif abs(direction_degree) <= 90:
				parent.sprite.flip_h = false
			
			# Remember, the horizonal flipping of the sprite gets handled for us.
			if direction_degree <= 22.5 and direction_degree >= -22.5:
				parent.animation_player.play("Walking_E")
			elif direction_degree <= 67.5 and direction_degree >= 22.5:
				parent.animation_player.play("Walking_SE")
			elif direction_degree <= 112.5 and direction_degree >= 67.5:
				parent.animation_player.play("Walking_S")
			elif direction_degree <= 157.5 and direction_degree >= 112.5:
				parent.animation_player.play("Walking_SE")
			elif direction_degree <= 180.0 and direction_degree >= 157.5:
				parent.animation_player.play("Walking_E")
			elif direction_degree >= -67.5 and direction_degree <= -22.5:
				parent.animation_player.play("Walking_NE")
			elif direction_degree >= -112.5 and direction_degree <= -67.5:
				parent.animation_player.play("Walking_N")
			elif direction_degree >= -157.5 and direction_degree <= -112.5:
				parent.animation_player.play("Walking_NE")
			elif direction_degree >= -180.0 and direction_degree <= -157.5:
				parent.animation_player.play("Walking_E")
		states.engaging:
			var direction_degree = determine_direction(parent.position, parent.attack_target.get_ref().position)
			if abs(direction_degree) > 90:
				parent.sprite.flip_h = true
			elif abs(direction_degree) <= 90:
				parent.sprite.flip_h = false
				
			# Remember, the horizonal flipping of the sprite gets handled for us.
			if direction_degree <= 22.5 and direction_degree >= -22.5:
				parent.animation_player.play("Walking_E")
			elif direction_degree <= 67.5 and direction_degree >= 22.5:
				parent.animation_player.play("Walking_SE")
			elif direction_degree <= 112.5 and direction_degree >= 67.5:
				parent.animation_player.play("Walking_S")
			elif direction_degree <= 157.5 and direction_degree >= 112.5:
				parent.animation_player.play("Walking_SE")
			elif direction_degree <= 180.0 and direction_degree >= 157.5:
				parent.animation_player.play("Walking_E")
			elif direction_degree >= -67.5 and direction_degree <= -22.5:
				parent.animation_player.play("Walking_NE")
			elif direction_degree >= -112.5 and direction_degree <= -67.5:
				parent.animation_player.play("Walking_N")
			elif direction_degree >= -157.5 and direction_degree <= -112.5:
				parent.animation_player.play("Walking_NE")
			elif direction_degree >= -180.0 and direction_degree <= -157.5:
				parent.animation_player.play("Walking_E")
		states.attacking:
			var direction_degree = determine_direction(parent.position, parent.attack_target.get_ref().position)
			if abs(direction_degree) > 90:
				parent.sprite.flip_h = true
			elif abs(direction_degree) <= 90:
				parent.sprite.flip_h = false
				
			# Remember, the horizonal flipping of the sprite gets handled for us.
			if direction_degree <= 22.5 and direction_degree >= -22.5:
				parent.animation_player.play("Attacking_E")
			elif direction_degree <= 67.5 and direction_degree >= 22.5:
				parent.animation_player.play("Attacking_SE")
			elif direction_degree <= 112.5 and direction_degree >= 67.5:
				parent.animation_player.play("Attacking_S")
			elif direction_degree <= 157.5 and direction_degree >= 112.5:
				parent.animation_player.play("Attacking_SE")
			elif direction_degree <= 180.0 and direction_degree >= 157.5:
				parent.animation_player.play("Attacking_E")
			elif direction_degree >= -67.5 and direction_degree <= -22.5:
				parent.animation_player.play("Attacking_NE")
			elif direction_degree >= -112.5 and direction_degree <= -67.5:
				parent.animation_player.play("Attacking_N")
			elif direction_degree >= -157.5 and direction_degree <= -112.5:
				parent.animation_player.play("Attacking_NE")
			elif direction_degree >= -180.0 and direction_degree <= -157.5:
				parent.animation_player.play("Attacking_E")
		states.dying:
			parent.animation_player.play("Death_Normal")

func _set_state(new_state):
	previous_state = state
	state = new_state
	
	if new_state != null:
		_enter_state(new_state)

func _enter_state(new_state):
	_update_sprite()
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
		command = Commands.NONE

# Timer signal that runs when it has been determined that a command should clock out.
func _on_MovementCommandTimer_timeout() -> void:
	if state != states.dying:
		if parent.previous_distance_to_target != null:
			var current_distance_to_target = parent.position.distance_to(parent.movement_target)
			if abs(current_distance_to_target - parent.previous_distance_to_target) < parent.movement_threshold:
				# If the array isn't empty, we're working with a shift command and want to move 
				# onto the next command.
				if command_name_list.size() != 0:
					command_completed.emit()
				# In this case, array is empty so we DON'T have a shift command, it's regular.
				else:
					_set_state(states.idle)
					parent.movement_target = parent.position
					command = Commands.NONE
			else:
				# Reset the previous position.
				parent.previous_distance_to_target = parent.position.distance_to(parent.movement_target)

func _on_AnimationPlayer_animation_finished(_anim_name: StringName) -> void:
	match state:
		states.attacking:
			if parent.attack_target.get_ref():
				parent.attack_target.get_ref().health_component.receive_damage.rpc(parent.damage)
				# Set the last attacker's team, if relevant.
				if parent.unit_owner != null:
					parent.attack_target.get_ref().set_last_attacker_team(parent.unit_owner.team)
				else:
					parent.attack_target.get_ref().set_last_attacker_team(null)
				if parent.attack_target.get_ref().is_alive():
					if parent.attack_target_within_range():
						# This really needs to be a function.
						var direction_degree = determine_direction(parent.position, parent.attack_target.get_ref().position)
						if abs(direction_degree) > 90:
							parent.sprite.flip_h = true
						elif abs(direction_degree) <= 90:
							parent.sprite.flip_h = false
							
						# Remember, the horizonal flipping of the sprite gets handled for us.
						if direction_degree <= 22.5 and direction_degree >= -22.5:
							parent.animation_player.play("Attacking_E")
						elif direction_degree <= 67.5 and direction_degree >= 22.5:
							parent.animation_player.play("Attacking_SE")
						elif direction_degree <= 112.5 and direction_degree >= 67.5:
							parent.animation_player.play("Attacking_S")
						elif direction_degree <= 157.5 and direction_degree >= 112.5:
							parent.animation_player.play("Attacking_SE")
						elif direction_degree <= 180.0 and direction_degree >= 157.5:
							parent.animation_player.play("Attacking_E")
						elif direction_degree >= -67.5 and direction_degree <= -22.5:
							parent.animation_player.play("Attacking_NE")
						elif direction_degree >= -112.5 and direction_degree <= -67.5:
							parent.animation_player.play("Attacking_N")
						elif direction_degree >= -157.5 and direction_degree <= -112.5:
							parent.animation_player.play("Attacking_NE")
						elif direction_degree >= -180.0 and direction_degree <= -157.5:
							parent.animation_player.play("Attacking_E")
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
