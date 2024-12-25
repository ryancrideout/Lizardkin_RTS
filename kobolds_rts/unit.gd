extends CharacterBody2D

@export var speed = 100
var avoid_weight = 0.1
var target = null
var target_radius = 5

func _input(event):
	if event.is_action_pressed("set_target"):
		target = get_global_mouse_position()

func _physics_process(delta: float) -> void:
	velocity = Vector2.ZERO
	if target != null:
		velocity = position.direction_to(target)
		if position.distance_to((target)) < target_radius:
			target = null
	velocity = (velocity + velocity * avoid_weight).normalized() * speed
	move_and_collide(velocity * delta)
	if velocity != Vector2.ZERO:
		$AnimationPlayer.play("Walking")
	else:
		$AnimationPlayer.play("Idle")
