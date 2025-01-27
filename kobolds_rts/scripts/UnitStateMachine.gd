extends StateMachine

@onready var camera = get_node("/root/Game").find_child("Camera2D")

var camera_adjustment = Vector2(240.0, 135.0)

enum Commands {
	NONE,
	MOVE,
	ATTACK_MOVE,
	HOLD
}
var command = Commands.NONE

enum CommandModifiers {
	NONE,
	ATTACK_MOVE,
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

func _input(event):
	if parent.selected and state != states.dying:
		if Input.is_action_just_pressed("attack_move"):
			command_modifier = CommandModifiers.ATTACK_MOVE
		if Input.is_action_just_pressed("hold"):
			command = Commands.HOLD
			set_state(states.idle)
		if Input.is_action_just_pressed("stop"):
			command = Commands.NONE
			set_state(states.idle)
		if Input.is_action_just_pressed("right_click"):
			var event_position = (event.position + camera.position - camera_adjustment)
			parent.set_movement_target(event_position)
			set_state(states.moving)
			match command_modifier:
				CommandModifiers.NONE:
					command = Commands.MOVE
				CommandModifiers.ATTACK_MOVE:
					command = Commands.ATTACK_MOVE
			# Command has been issued, reset the command modifier
			command_modifier = CommandModifiers.NONE
		if Input.is_action_just_pressed("left_click"):
			# This command should only fire off if they're in "attack move" state.
			if command_modifier == CommandModifiers.ATTACK_MOVE:
				var event_position = (event.position + camera.position - camera_adjustment)
				parent.set_movement_target(event_position)
				set_state(states.moving)
				command = Commands.ATTACK_MOVE
				# Command has been issued, reset the command modifier
				command_modifier = CommandModifiers.AWAITING_COMMAND
			else:
				command_modifier = CommandModifiers.NONE

func _state_logic(delta: float):
	match state:
		states.idle:
			pass
		states.moving:
			# parent.move_to_target(delta, parent.movement_target)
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
			if command == Commands.ATTACK_MOVE:
				if parent.closest_enemy() != null:
					parent.attack_target = weakref(parent.closest_enemy())
					set_state(states.engaging)
			if parent.position.distance_to(parent.movement_target) < parent.target_max:
				parent.movement_target = parent.position
				set_state(states.idle)
				command = Commands.NONE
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
				# if !parent.attack_target.get_ref():
				set_state(states.idle)
				parent.attack_target = null
		states.dying:
			pass

func died():
	set_state(states.dying)

func _on_StopTimer_timeout():
	if state != states.dying:
		set_state(states.idle)
		parent.movement_target = parent.position
		command = Commands.NONE
		
	#if state != states.dying:
		#parent.last_position = parent.position
		#if parent.get_slide_collision_count():
			## If there are things in the way, and not enough progress has been made, just stop.
			#if parent.last_position.distance_to(parent.movement_target) < (parent.position.distance_to(parent.movement_target) + parent.movement_threshold):
				#parent.movement_target = parent.position
				#set_state(states.idle)
				#command = Commands.NONE

func _on_AnimationPlayer_animation_finished(_anim_name: StringName) -> void:
	match state:
		states.attacking:
			if parent.attack_target.get_ref():
				if parent.attack_target.get_ref().take_damage(parent.damage):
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
