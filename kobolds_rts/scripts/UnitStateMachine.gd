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
			pass
		states.attacking:
			pass
		states.dying:
			pass

func _enter_state(new_state, previous_state):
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
			pass
		states.attacking:
			pass
		states.dying:
			pass

func _get_transition(delta):
	match state:
		states.idle:
			pass
		states.moving:
			if parent.position.distance_to(parent.movement_target) < parent.target_max:
				parent.movement_target = parent.position
				set_state(states.idle)
		states.engaging:
			pass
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
