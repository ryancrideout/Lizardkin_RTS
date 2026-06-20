extends Node

class_name AnimationController

var previous_state = null
@onready var animation_handler = $AnimationHandler
@onready var parent = get_parent()

func _on_state_changed(new_state, states) -> void:
	# This function updates the animation on state changed.
	"""
	I should make a cardinality/direction calculator, where it takes a starting direction and a 
	target direction. And then based on that, calculate the angle?
	"""
	match new_state:
		states.idle:
			parent.animation_player.play("Idle")
			# animation_player.play("Idle")
			
		states.moving:
			var direction_degree = animation_handler.determine_direction(parent.position, parent.movement_target)
			if abs(direction_degree) > 90:
				parent.sprite.flip_h = true
			elif abs(direction_degree) <= 90:
				parent.sprite.flip_h = false
			animation_handler.play_directional_animation(direction_degree, parent.animation_player, "Walking")
			
		states.engaging:
			var direction_degree = animation_handler.determine_direction(parent.position, parent.attack_target.get_ref().position)
			if abs(direction_degree) > 90:
				parent.sprite.flip_h = true
			elif abs(direction_degree) <= 90:
				parent.sprite.flip_h = false
			animation_handler.play_directional_animation(direction_degree, parent.animation_player, "Walking")
				
		states.attacking:
			var direction_degree = animation_handler.determine_direction(parent.position, parent.attack_target.get_ref().position)
			if abs(direction_degree) > 90:
				parent.sprite.flip_h = true
			elif abs(direction_degree) <= 90:
				parent.sprite.flip_h = false
			animation_handler.play_directional_animation(direction_degree, parent.animation_player, "Attacking")
			
		states.dying:
			parent.animation_player.play("Death_Normal")
