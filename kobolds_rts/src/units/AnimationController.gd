extends Node

class_name AnimationController

# var state = null
var previous_state = null
# var states = {}

@onready var animation_handler = $AnimationHandler
# @onready var animation_player = $AnimationPlayer
@onready var parent = get_parent()
# @onready var sprite = $Sprite2D

func _on_state_changed(new_state, states) -> void:
	# This works, don't need to worry about this.
	# print("AnimationController received new state: ", new_state)
	# Was once _update_sprite()
	# func _update_sprite():
	"""
	I should make a cardinality/direction calculator, where it takes a starting direction and a 
	target direction. And then based on that, calculate the angle?
	"""
	# match state:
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

#func _on_AnimationPlayer_animation_finished(_anim_name: StringName) -> void:
	#match state:
		#states.attacking:
			#if parent.attack_target.get_ref():
				#parent.attack_target.get_ref().health_component.receive_damage.rpc(parent.damage)
				## Set the last attacker's team, if relevant.
				#if parent.unit_owner != null:
					#parent.attack_target.get_ref().set_last_attacker_team(parent.unit_owner.team)
				#else:
					#parent.attack_target.get_ref().set_last_attacker_team(null)
				#if parent.attack_target.get_ref().is_alive():
					#if parent.attack_target_within_range():
						#var direction_degree = animation_handler.determine_direction(parent.position, parent.attack_target.get_ref().position)
						#if abs(direction_degree) > 90:
							#parent.sprite.flip_h = true
						#elif abs(direction_degree) <= 90:
							#parent.sprite.flip_h = false
						#animation_handler.play_directional_animation(direction_degree, parent.animation_player, "Attacking")
					#else:
						#_set_state(states.engaging)
				#else:
					#_set_state(states.idle)
			#else:
				#_set_state(states.idle)
		#states.dying:
			#parent.queue_free()
			## Set the parent object to be null as it can still techncially exist after a
			## queue_free call.
			#parent = null


func _on_AnimationPlayer_animation_finished(_anim_name: StringName) -> void:
	# Note - this won't fire on animations that loop forever (E.G., idle and walking animations)
	print("Avatar ready.")
	pass # Replace with function body.
