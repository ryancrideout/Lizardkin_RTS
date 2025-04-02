extends CharacterBody2D

class_name Unit

# The problem with how this is implemented is that ALL units have the 
# same unit owner. Could maybe have a function "set_unit_owner".
# @onready var unit_owner = $Player
var unit_owner
@export var unit_owner_id := 0
@export var unit_color := ""
@export var valid_commanders := []

var selected = false
var movement_target = Vector2.ZERO
var previous_movement_target = Vector2.ZERO
var movement_speed = 100
var target_max = 6.0 # How far away we stop from the target
var previous_distance_to_target
const movement_threshold = 0.5 # How much movement we need to do to determine if we're making progress.
var movement_group = []

# Combat Parameters
var attack_target = null
var attack_range = 20
var damage = 12
var possible_targets = []

@onready var stop_timer = $StopTimer
@onready var movement_command_timer = $MovementCommandTimer
@onready var sprite = $Sprite2D
@onready var animation_player = $AnimationPlayer
@onready var state_machine = $UnitStateMachine
@onready var health_component = $HealthComponent
@onready var collision_shape = $CollisionShape2D
@onready var navigation_agent = $NavigationAgent2D
@onready var rays = $Rays
@onready var ray_front = $Rays/RayFront
var active_commander

func _ready() -> void:
	# This will need to be changed to handle Multiplayer.
	#var player_location = "/root/Game/Player_%s" % unit_owner_id
	#unit_owner = get_node(player_location)
	
	# Okay so the problem is that we load up the scene first,
	# So then all of the units are "ready" but THEN
	# We instantiate the players. Bah humbug?
	#for child in get_parent().get_children():
		## This proves my point.
		##if !is_instance_of(child, Unit):
			##print(child)
		#if is_instance_of(child, Player):
			#if child.player_id == unit_owner_id:
				#unit_owner = get_parent().get_children()
	
	if unit_owner:
		var material_location = "res://materials/%s_material.tres" % unit_owner.player_color
		material = load(material_location)
	# Will have to remove this in the future.
	else:
		if unit_color == "light_blue":
			material = load("res://materials/light_blue_material.tres")
		if unit_color == "orange":
			material = load("res://materials/orange_material.tres")
		
	# Failsafe to ensure that unit doesn't automatically go to [0, 0]
	movement_target = position
	previous_movement_target = position

func set_unit_owner(player_node):
	unit_owner = player_node

func select():
	selected = true
	$Selected.visible = true
	# I am unsure if I'll commit to this.
	$Sprite2D.z_index = 9
	
func deselect():
	selected = false
	# We could issue a patrol command and then left click, I don't know if we want to set this
	# to null.
	# active_commander = null
	$Selected.visible = false
	# I am unsure if I'll commit to this.
	$Sprite2D.z_index = 9

# Note - this is NOT deprecated.
func move_to_target(_delta: float, target_position: Vector2):
	velocity = Vector2.ZERO
	# Calculate the velocity to target, if applicible.
	velocity = position.direction_to(target_position) * movement_speed
	move_with_avoidance()

func move_along_path(delta):
	if !navigation_agent.is_navigation_finished():
		var next_path_position = navigation_agent.get_next_path_position()
		velocity = position.direction_to(next_path_position) * movement_speed
		# Needs to be looked at, but I think the idea is here.
		#if get_slide_collision_count() and stop_timer.is_stopped():
			#stop_timer.start()
		move_with_avoidance()
		check_for_colliders_reaching_target()
		check_for_movement_progress(delta)

func check_for_movement_progress(_delta: float):
	if (state_machine.state == state_machine.states.moving or 
		state_machine.state == state_machine.states.engaging):
		if movement_command_timer.is_stopped(): # Hmm... this happens every tick. That's bad.
			previous_distance_to_target = position.distance_to(movement_target)
			# Does this go on continually?
			movement_command_timer.start()
			#print(velocity) # Fudge I need to get the distance.
			#if (abs(velocity.x) + abs(velocity.y)) < movement_threshold:
				## if velocity == Vector2.ZERO:
				## This could work for now.
				## Could do abs(vector.x) + abs(vector.y) < movement_threshold?
				#command_timer.start()

# This could possibly go inside the State Machine?
func check_for_colliders_reaching_target():
	# TODO: Change this to be compatible with shift commands.
	if stop_timer.is_stopped():
		# Might be better to do a check to see what the final position is, and if far enough away, 
		# Try to get closer.
		for i in get_slide_collision_count():
			var collider = get_slide_collision(i).get_collider()
			for unit in movement_group:
				if unit.get_ref():
					if unit.get_ref() == collider:
						if collider.reached_target():
							stop_timer.start()

func reached_target() -> bool:
	return movement_target == position

func set_movement_target(target):
	# Don't want units 'giving up' while they're still moving to their target.
	stop_timer.stop()
	# This might need to be changed so that we look at the "movement queue" instead, and 
	# when a unit in that group reaches the destination, then we're good. 
	# NOTE: This might need to be changed, I don't know how well this will play with the 
	#		Patrol command
	# NOTE: We'll probably add flocking behaviour here?
	movement_group = active_commander.get_movement_group()
	navigation_agent.target_position = target
	movement_target = target
	
# Does this need "target" to be passed in?
func move_with_avoidance():
	rays.rotation = velocity.angle()
	if _obstacle_ahead():
		var viable_ray = _get_viable_ray()
		if viable_ray:
			velocity = Vector2.RIGHT.rotated(rays.rotation + viable_ray.rotation) * movement_speed
	move_and_slide()
	
func set_previous_movement_target(target):
	previous_movement_target = target
	
func recalculate_path():
	navigation_agent.target_position = movement_target

func _on_VisionRange_body_entered(body: Node2D) -> void:
	if body.is_in_group("Unit"):
		if body.unit_owner != unit_owner:
			possible_targets.append(body)

func _on_VisionRange_body_exited(body: Node2D) -> void:
	if possible_targets.has(body):
		possible_targets.erase(body)

func _compare_distance(target_a, target_b):
	if position.distance_to(target_a.position) < position.distance_to(target_b.position):
		return true
	else:
		return false

func closest_enemy():
	if possible_targets.size() > 0:
		possible_targets.sort_custom(_compare_distance)
		return possible_targets[0]
	else:
		return null

func closest_enemy_within_range():
	if closest_enemy():
		if closest_enemy().position.distance_to(position) < attack_range:
			return closest_enemy()
		else:
			return null
	else:
		return null

func attack_target_within_range() -> bool:
	if attack_target.get_ref().position.distance_to(position) < attack_range:
		return true
	else:
		return false

# Checks if the unit is alive, and if not, kills them.
func is_alive() -> bool:
	if health_component.current_health <= 0:
		state_machine.died()
		collision_shape.disabled = true
		return false
	else:
		return true

func _obstacle_ahead() -> bool:
	return ray_front.is_colliding()
	
func _get_viable_ray() -> RayCast2D:
	for ray in rays.get_children():
		if !ray.is_colliding():
			return ray
	return null

func is_dying() -> bool:
	return state_machine.state == state_machine.states.dying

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
