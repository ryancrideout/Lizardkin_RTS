extends StateMachine

func _ready():
	add_state("idle")
	add_state("moving")
	add_state("engaging")
	add_state("attacking")
	add_state("dying")
	call_deferred("set_state", states.idle)

func _input(event):
	if parent.selected and state != states.dying:
		if Input.is_action_just_pressed("right_click"):
			parent.movement_target = event.position
			set_state(states.moving)

func _state_logic(delta: float):
	match state:
		states.idle:
			pass
		states.moving:
			parent.move_to_target(delta, parent.movement_target)
		states.engaging:
			parent.move_to_target(delta, parent.attack_target.get_ref().position)
		states.attacking:
			pass
		states.dying:
			pass

func _enter_state(_new_state, _previous_state):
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

func _get_transition(_delta):
	match state:
		states.idle:
			if parent.closest_enemy() != null:
				parent.attack_target = weakref(parent.closest_enemy())
				set_state(states.engaging)
		states.moving:
			if parent.position.distance_to(parent.movement_target) < parent.target_max:
				parent.movement_target = parent.position
				set_state(states.idle)
		states.engaging:
			if parent.closest_enemy_within_range() != null:
				parent.attack_target = weakref(parent.closest_enemy())
				# if parent.attack_target.get_ref():
				# 	parent.attack_target.get_ref().take_damage()
				set_state(states.attacking)
		states.attacking:
			pass
		states.dying:
			pass

func _on_StopTimer_timeout():
	parent.last_position = parent.position
	if parent.get_slide_collision_count():
		# If there are things in the way, and not enough progress has been made, just stop.
		if parent.last_position.distance_to(parent.movement_target) < (parent.position.distance_to(parent.movement_target) + parent.movement_threshold):
			parent.movement_target = parent.position
			set_state(states.idle)
