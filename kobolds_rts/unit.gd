extends CharacterBody2D

class_name Unit

var selected = false
var target = Vector2.ZERO
# var velocity = Vector2.ZERO
var movement_speed = 100
# How far away we stop from the target
var target_max = 5

func move_to(target_position: Vector2):
	target = target_position

func select():
	selected = true
	$Selected.visible = true
	$Sprite2D.z_index = 2
	
func deselect():
	selected = false
	$Selected.visible = false
	$Sprite2D.z_index = 1

#var speed = 100
#var avoidance_vector = Vector2.ZERO
#var avoid_weight = 0.1
#var target_radius = 5
#var selected = false:
	#set = set_selected
#var target = null:
	#set = set_target
#
#func _physics_process(delta: float) -> void:
	#velocity = Vector2.ZERO
	#if target != null:
		#velocity = position.direction_to(target)
		#if position.distance_to((target)) < target_radius:
			#target = null
	#avoidance_vector = avoid()
	#velocity = (velocity + avoidance_vector * avoid_weight).normalized() * speed
	#move_and_collide(velocity * delta)
	#if velocity != Vector2.ZERO:
		#$AnimationPlayer.play("Walking")
	#else:
		#$AnimationPlayer.play("Idle")
#
## Helper function to help avoid neighbors.
#func avoid():
	#var result = Vector2.ZERO
	## var neighbors = $UnitDetection.get_overlapping_bodies() # This gets Lizardkins
	#var neighbors = $UnitDetection.get_overlapping_areas() # This is nothing
	## print(neighbors) # This DOES detect UnitDetection!
	#if neighbors:
		#for n in neighbors:
			#result += n.position.direction_to(position)
		#result /= neighbors.size()
	#return result.normalized()
#
#func set_selected(value) -> void:
	#selected = value
	#if selected:
		#$Selected.visible = true
		#$Sprite2D.z_index = 2
	#else:
		#$Selected.visible = false
		#$Sprite2D.z_index = 1
#
#func set_target(value):
	#target = value
