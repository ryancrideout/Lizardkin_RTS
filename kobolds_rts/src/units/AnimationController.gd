extends Node

class_name AnimationController

var previous_state = null
var direction_degree = Vector2.ZERO
@onready var animation_handler = $AnimationHandler
@onready var parent = get_parent()


func _physics_process(_delta: float) -> void:
	match parent.state_machine.state:
		parent.state_machine.State.MOVING:
			_update_directional_facing(parent.navigation_agent.get_next_path_position(), "Walking")
		parent.state_machine.State.ENGAGING:
			var target = parent.targeting.get_target()
			if target != null:
				_update_directional_facing(target.position, "Walking")

func _update_directional_facing(target: Vector2, verb: String) -> void:
	direction_degree = animation_handler.determine_direction(parent.position, target)
	parent.sprite.flip_h = abs(direction_degree) > 90
	var animation_name = animation_handler.get_animation_name(direction_degree, verb)
	if animation_name != parent.animation_player.current_animation:
		parent.animation_player.play(animation_name)

func _on_state_changed(new_state) -> void:
	# This function updates the animation on state changed.
	"""
	I should make a cardinality/direction calculator, where it takes a starting direction and a 
	target direction. And then based on that, calculate the angle?
	"""
	match new_state:
		parent.state_machine.State.IDLE:
			parent.animation_player.play("Idle")
			
		parent.state_machine.State.MOVING:
			direction_degree = animation_handler.determine_direction(parent.position, parent.movement_target)
			if abs(direction_degree) > 90:
				parent.sprite.flip_h = true
			elif abs(direction_degree) <= 90:
				parent.sprite.flip_h = false
			animation_handler.play_directional_animation(direction_degree, parent.animation_player, "Walking")
			
		parent.state_machine.State.ENGAGING:
			var target = parent.targeting.get_target()
			if target != null:
				direction_degree = animation_handler.determine_direction(parent.position, target.position)
			else:
				# We SHOULDN'T hit the case of not having a valid attack target, but just in case.
				direction_degree = animation_handler.determine_direction(parent.position, parent.movement_target)
			if abs(direction_degree) > 90:
				parent.sprite.flip_h = true
			elif abs(direction_degree) <= 90:
				parent.sprite.flip_h = false
			animation_handler.play_directional_animation(direction_degree, parent.animation_player, "Walking")
				
		parent.state_machine.State.ATTACKING:
			var target = parent.targeting.get_target()
			if target != null:
				direction_degree = animation_handler.determine_direction(parent.position, target.position)
			else:
				# We SHOULDN'T hit the case of not having a valid attack target, but just in case.
				direction_degree = animation_handler.determine_direction(parent.position, parent.movement_target)
			if abs(direction_degree) > 90:
				parent.sprite.flip_h = true
			elif abs(direction_degree) <= 90:
				parent.sprite.flip_h = false
			animation_handler.play_directional_animation(direction_degree, parent.animation_player, "Attacking")
			
		parent.state_machine.State.DYING:
			parent.animation_player.play("Death_Normal")
