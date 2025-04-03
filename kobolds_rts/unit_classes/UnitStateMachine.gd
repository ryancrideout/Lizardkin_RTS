extends StateMachine

# @onready var camera = get_node("/root/maps/SingleplayerTestMap").find_child("Camera2D")
var camera

var camera_adjustment = Vector2(240.0, 135.0)
var current_command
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
	add_state("idle")
	add_state("moving")
	add_state("engaging")
	add_state("attacking")
	add_state("dying")
	call_deferred("set_state", states.idle)

# I think we have a "process_command" function here that looks very similar
# To the input command. 
func process_command(command_name, command_position, is_shift_command):
	# If NOT a shift command, clear the shift queue - 
	if !is_shift_command:
		command_name_list.clear()
		command_position_list.clear()
	# NOTE: command_position can be null
	if parent.selected and state != states.dying:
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
					set_state(states.idle)
				"stop":
					command = Commands.NONE
					set_state(states.idle)
				"right_click":
					var event_position = (command_position + camera.position - camera_adjustment)
					parent.set_movement_target(event_position)
					set_state(states.moving)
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
							var event_position = (command_position + camera.position - camera_adjustment)
							parent.set_movement_target(event_position)
							set_state(states.moving)
							command = Commands.ATTACK_MOVE
							# Command has been issued, reset the command modifier
							command_modifier = CommandModifiers.AWAITING_COMMAND
						CommandModifiers.PATROL:
							var event_position = (command_position + camera.position - camera_adjustment)
							parent.set_movement_target(event_position)
							parent.set_previous_movement_target(parent.position)
							set_state(states.moving)
							command = Commands.PATROL
							# There could be an arugment to make this "AWAITING COMMAND"
							command_modifier = CommandModifiers.NONE
						_: # The "Default" case
							command_modifier = CommandModifiers.NONE

#func _input(event):
	#if parent.selected and state != states.dying:
		#if Input.is_action_just_pressed("attack_move"):
			#command_modifier = CommandModifiers.ATTACK_MOVE
		#if Input.is_action_just_pressed("patrol"):
			#command_modifier = CommandModifiers.PATROL
		#if Input.is_action_just_pressed("hold"):
			#command = Commands.HOLD
			#set_state(states.idle)
		#if Input.is_action_just_pressed("stop"):
			#command = Commands.NONE
			#set_state(states.idle)
		#if Input.is_action_just_pressed("right_click"):
			#var event_position = (event.position + camera.position - camera_adjustment)
			#parent.set_movement_target(event_position)
			#set_state(states.moving)
			#match command_modifier:
				#CommandModifiers.NONE:
					#command = Commands.MOVE
				#CommandModifiers.ATTACK_MOVE:
					#command = Commands.ATTACK_MOVE
				#CommandModifiers.PATROL:
					#command = Commands.PATROL
					#parent.set_previous_movement_target(parent.position)
			## Command has been issued, reset the command modifier
			#command_modifier = CommandModifiers.NONE
		#if Input.is_action_just_pressed("left_click"):
			## This command should only fire off if they're in "attack move" state.
			#match command_modifier:
				#CommandModifiers.ATTACK_MOVE:
					#var event_position = (event.position + camera.position - camera_adjustment)
					#parent.set_movement_target(event_position)
					#set_state(states.moving)
					#command = Commands.ATTACK_MOVE
					## Command has been issued, reset the command modifier
					#command_modifier = CommandModifiers.AWAITING_COMMAND
				#CommandModifiers.PATROL:
					#var event_position = (event.position + camera.position - camera_adjustment)
					#parent.set_movement_target(event_position)
					#parent.set_previous_movement_target(parent.position)
					#set_state(states.moving)
					#command = Commands.PATROL
					## There could be an arugment to make this "AWAITING COMMAND"
					#command_modifier = CommandModifiers.NONE
				#_: # The "Default" case
					#command_modifier = CommandModifiers.NONE


func _state_logic(delta: float):
	match state:
		states.idle:
			pass
		states.moving:
			parent.move_along_path(delta)
		states.engaging:
			if parent.attack_target.get_ref():
				parent.move_to_target(delta, parent.attack_target.get_ref().position)
			else:
				set_state(states.idle)
		states.attacking:
			pass
		states.dying:
			pass

func update_sprite():
	match state:
		states.idle:
			parent.animation_player.play("Idle")
		states.moving:
			if parent.position.x <= parent.movement_target.x:
				parent.sprite.flip_h = false
			elif parent.position.x > parent.movement_target.x:
				parent.sprite.flip_h = true
			parent.animation_player.play("Walking")
		states.engaging:
			if parent.position.x <= parent.attack_target.get_ref().position.x:
				parent.sprite.flip_h = false
			elif parent.position.x > parent.attack_target.get_ref().position.x:
				parent.sprite.flip_h = true
			parent.animation_player.play("Walking")
		states.attacking:
			parent.animation_player.play("Attacking")
		states.dying:
			parent.animation_player.play("Death")

func _enter_state(new_state, _previous_state):
	update_sprite()
	# This current implementation causes moving units to circle around idle ones.
	# Note: Collision Layer 2 is for the rays.
	if [states.idle, states.attacking].has(new_state):
		parent.set_collision_layer_value(2, true)
	if [states.moving, states.engaging].has(new_state):
		parent.set_collision_layer_value(2, false)
	if [states.idle, states.attacking, states.dying].has(new_state):
		# Stop movement command timer as we're no longer in a movement command.
		parent.movement_command_timer.stop()

func _get_transition(_delta):
	match state:
		states.idle:
			match command:
				Commands.HOLD:
					if parent.closest_enemy_within_range() != null:
						parent.attack_target = weakref(parent.closest_enemy_within_range())
						set_state(states.attacking)
				Commands.ATTACK_MOVE:
					parent.recalculate_path()
					set_state(states.moving)
				Commands.PATROL:
					parent.recalculate_path()
					set_state(states.moving)
				Commands.NONE:
					if parent.closest_enemy() != null:
						parent.attack_target = weakref(parent.closest_enemy())
						set_state(states.engaging)
			
		states.moving:
			#if command == Commands.MOVE:
				#if parent.position.distance_to(parent.movement_target) < parent.target_max:
					#parent.movement_target = parent.position
					#set_state(states.idle)
					#command = Commands.NONE
			if (command == Commands.ATTACK_MOVE) or (command == Commands.PATROL):
				if parent.closest_enemy() != null:
					parent.attack_target = weakref(parent.closest_enemy())
					set_state(states.engaging)
			if parent.position.distance_to(parent.movement_target) < parent.target_max:
				if command == Commands.PATROL:
					var temp_movement_target = parent.movement_target
					parent.set_movement_target(parent.previous_movement_target)
					parent.set_previous_movement_target(temp_movement_target)
					# Technically we're issuing a new movement command,
					# So set the state to be moving so the sprite updates.
					set_state(states.moving)
				else:
					parent.movement_target = parent.position
					set_state(states.idle)
					command = Commands.NONE
					# Send a signal that the command has completed.
					command_completed.emit()
		states.engaging:
			if parent.closest_enemy_within_range() != null:
				parent.attack_target = weakref(parent.closest_enemy())
				set_state(states.attacking)
			if parent.attack_target == null:
				set_state(states.idle)
			if parent.attack_target.get_ref().is_dying():
				set_state(states.idle)
				parent.attack_target = null
		states.attacking:
			if parent.attack_target.get_ref().is_dying():
				set_state(states.idle)
				parent.attack_target = null
		states.dying:
			pass

func died():
	set_state(states.dying)

func _on_StopTimer_timeout():
	# We're going to need more logic to handle shift commands.
	if state != states.dying:
		set_state(states.idle)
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
					set_state(states.idle)
					parent.movement_target = parent.position
					command = Commands.NONE
				# Clear this value in order to sanitize it.
				# parent.previous_distance_to_target = null
			else:
				# Reset the previous position.
				parent.previous_distance_to_target = parent.position.distance_to(parent.movement_target)

func _on_AnimationPlayer_animation_finished(_anim_name: StringName) -> void:
	match state:
		states.attacking:
			if parent.attack_target.get_ref():
				parent.attack_target.get_ref().health_component.receive_damage(parent.damage)
				if parent.attack_target.get_ref().is_alive():
					if parent.attack_target_within_range():
						parent.animation_player.play("Attacking")
					else:
						set_state(states.engaging)
				else:
					set_state(states.idle)
			else:
				set_state(states.idle)
		states.dying:
			parent.queue_free()
			# Set the parent object to be null as it can still techncially exist after a
			# queue_free call.
			parent = null
