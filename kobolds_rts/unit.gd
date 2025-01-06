extends CharacterBody2D

class_name Unit

@export var unit_owner := 0
@export var unit_color := ""

var selected = false
var movement_target = Vector2.ZERO
var movement_speed = 100
# How far away we stop from the target
var target_max = 1.0
# var slide_count = 0
# How much movement we need to do to determine if we're making progress.
const movement_threshold = 0.1
var last_position = Vector2.ZERO
var last_distance_to_target = Vector2.ZERO
var current_distance_to_target = Vector2.ZERO

@onready var stop_timer = $StopTimer
@onready var sprite = $Sprite2D
@onready var animation_player = $AnimationPlayer

func _ready() -> void:
	# Failsafe to ensure that unit doesn't automatically go to [0, 0]
	movement_target = position

#func _physics_process(_delta: float) -> void:
	#velocity = Vector2.ZERO
	## Calculate the velocity to target, if applicible.
	#if position.distance_to(movement_target) > target_max:
		#velocity = position.direction_to(movement_target) * movement_speed
		## Check to see if there are obstacles in the way of the destination, 
		## If there are and we can't get to the destination after enough elapsed time,
		## give up.
		#if get_slide_collision_count() and stop_timer.is_stopped():
			#stop_timer.start()
		#
	## TODO: Movement is wonky, fix that later.
	## I think the problem is once a unit gets to it's destination, it still
	## has it's original target and will try to get back to it.
	#move_and_slide()
	#_update_sprite()

func move_to_target(delta: float, target_position: Vector2):
	# movement_target = target_position
	velocity = Vector2.ZERO
	# Calculate the velocity to target, if applicible.
	# if position.distance_to(movement_target) > target_max:
	velocity = position.direction_to(target_position) * movement_speed
	# Check to see if there are obstacles in the way of the destination, 
	# If there are and we can't get to the destination after enough elapsed time,
	# give up.
	if get_slide_collision_count() and stop_timer.is_stopped():
		stop_timer.start()
		
	# TODO: Movement is wonky, fix that later.
	# I think the problem is once a unit gets to it's destination, it still
	# has it's original target and will try to get back to it.
	move_and_slide()
	# _update_sprite()

#func move_to(target_position: Vector2):
	#movement_target = target_position

func select():
	selected = true
	$Selected.visible = true
	# I am unsure if I'll commit to this.
	$Sprite2D.z_index = 2
	
func deselect():
	selected = false
	$Selected.visible = false
	# I am unsure if I'll commit to this.
	$Sprite2D.z_index = 1
	
#func _on_StopTimer_timeout():
	#last_position = position
	#if get_slide_collision_count():
		## If there are things in the way, and not enough progress has been made, just stop.
		#if last_position.distance_to(movement_target) < (position.distance_to(movement_target) + movement_threshold):
			#movement_target = position

#func _update_sprite():
	#if velocity.x >= 0:
		#$Sprite2D.flip_h = false
	#elif velocity.x < 0:
		#$Sprite2D.flip_h = true
		#
	#if velocity != Vector2.ZERO:
		#$AnimationPlayer.play("Walking")
	#else:
		#$AnimationPlayer.play("Idle")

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
