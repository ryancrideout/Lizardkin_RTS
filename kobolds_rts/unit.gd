extends CharacterBody2D

@export var speed = 100
var avoidance_vector = Vector2.ZERO
var avoid_weight = 0.1
var target_radius = 5
var selected = false:
	set = set_selected
var target = null:
	set = set_target

#func _input(event):
	#if event.is_action_pressed("set_target"):
		#target = get_global_mouse_position()

func _physics_process(delta: float) -> void:
	velocity = Vector2.ZERO
	if target != null:
		velocity = position.direction_to(target)
		if position.distance_to((target)) < target_radius:
			target = null
	avoidance_vector = avoid()
	velocity = (velocity + avoidance_vector * avoid_weight).normalized() * speed
	move_and_collide(velocity * delta)
	if velocity != Vector2.ZERO:
		$AnimationPlayer.play("Walking")
	else:
		$AnimationPlayer.play("Idle")

func set_selected(value):
	selected = value
	if selected:
		# Add circle highlight
		$Sprite2D.self_modulate = Color.AQUA
	else:
		# Make sure highlight is removed.
		$Sprite2D.self_modulate = Color.WHITE

func set_target(value):
	target = value

func avoid():
	var result = Vector2.ZERO
	var neighbors = $MouseDetection.get_overlapping_bodies()
	if neighbors:
		for n in neighbors:
			result += n.position.direction_to(position)
		result /= neighbors.size()
	return result.normalized()
