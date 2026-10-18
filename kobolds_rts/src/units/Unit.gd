extends CharacterBody2D

class_name Unit

# DEBUG (profiling 2026-10-03): count path recomputations across all units.
static var debug_path_changes := 0

# We may need to add a multiplayer syncrhonizer to unit, and add a bunch of variables.
var unit_owner
# TODO: Replace 'player_id', 'unit_color' and 'valid_commanders' with the 
#       appropriate unit_owner values. 'valid_commanders' could be replaced with 'team'.
@export var player_id := 0
@export var valid_commanders := []
@export var stats: UnitData

var selected = false
var movement_target = Vector2.ZERO
var previous_movement_target = Vector2.ZERO
var target_max = 6.0 # How far away we stop from the target
var previous_distance_to_target
const movement_threshold = 0.5 # How much movement we need to do to determine if we're making progress.
# var movement_group = []
var movement_group = {}

# Combat Parameters
# Every assignment goes through this setter so the target's attackers_count
# stays correct, no matter which code path sets or clears it.
var attack_target = null:
	set(value):
		if attack_target != null:
			var old_target = attack_target.get_ref()
			if old_target != null:
				old_target.attackers_count -= 1
		attack_target = value
		if attack_target != null:
			var new_target = attack_target.get_ref()
			if new_target != null:
				new_target.attackers_count += 1
var attack_range
var damage
var movement_speed: float
var score_bounty
var possible_targets: Array = []
var units_in_vision_range: Array = []
var last_attacker_team
var bounty_claimed := false

# Helper variable that helps with load games.
var load_state

@onready var stop_timer = $StopTimer
@onready var movement_command_timer = $MovementCommandTimer
@onready var sprite = $Sprite2D
@onready var animation_player = $AnimationPlayer
@onready var state_machine = $UnitStateMachine
@onready var animation_controller = $AnimationController
@onready var health_component = $HealthComponent
@onready var collision_shape = $CollisionShape2D
@onready var navigation_agent = $NavigationAgent2D
@onready var rays = $Rays
@onready var ray_front = $Rays/RayFront
# @onready var vision_range_collision = $VisionRange/VisionCollision
@onready var multiplayer_synchronizer = $MultiplayerSynchronizer
var active_commander

# Vision is polled on a timer rather than monitored by an Area2D: in dense
# armies, always-on vision areas created tens of thousands of physics pairs.
const VISION_SCAN_INTERVAL := 0.2
# Large enough for a Scout (425 vision) looking into a 400-unit blob.
const VISION_MAX_RESULTS := 256
var _vision_query: PhysicsShapeQueryParameters2D
var _vision_scan_cooldown := 0.0

# --- Melee crowd behaviour ---
# How many melee attackers fit around one target before it counts as "full".
# NOTE: Ranged units (future) should probably skip the slot penalty.
const MELEE_SLOTS := 4
# A full target scores this many pixels "farther away" per extra attacker, so
# back ranks pick open enemies along the line and on the flanks instead.
const FULL_TARGET_PENALTY := 48.0
# Only switch targets when the new one scores at least this much better.
const RETARGET_MARGIN := 16.0
# Moving less than this fraction of the intended step...
const BLOCKED_PROGRESS_RATIO := 0.25
# ...for this many seconds counts as blocked.
const BLOCKED_TIME_LIMIT := 0.2
# How long a blocked unit sidesteps before heading straight for its target again.
const SIDESTEP_TIME := 0.5
# How far to look for allies when picking which way to sidestep.
const SIDESTEP_SCAN_RADIUS := 96.0
# How much of a sidestep still presses toward the target (0 = purely sideways).
const SIDESTEP_FORWARD_BIAS := 0.25

# How many units currently have this unit as their attack_target.
var attackers_count := 0
var _blocked_time := 0.0
var _sidestep_time_left := 0.0
var _sidestep_side := 1.0

func _ready() -> void:
	$MultiplayerSynchronizer.set_multiplayer_authority(1)
	# Failsafe to ensure that unit doesn't automatically go to [0, 0]
	movement_target = position
	previous_movement_target = position
	
	_initialize_stats()
	
	# Connect the Animation Controller to the State Machine.
	state_machine.state_changed.connect(animation_controller._on_state_changed)
	# DEBUG (profiling 2026-10-03)
	navigation_agent.path_changed.connect(_debug_on_path_changed)

func _physics_process(delta: float) -> void:
	_vision_scan_cooldown -= delta
	if _vision_scan_cooldown <= 0.0:
		_vision_scan_cooldown += VISION_SCAN_INTERVAL
		_scan_vision()

# DEBUG (profiling 2026-10-03)
func _debug_on_path_changed() -> void:
	debug_path_changes += 1

func _initialize_stats():
	movement_speed = stats.movement_speed
	attack_range = stats.attack_range
	damage = stats.damage
	score_bounty = stats.score_bounty
	health_component.initialize_healthbar(stats.max_health)
	_initialize_vision_query()
	#vision_range_collision.shape = vision_range_collision.shape.duplicate()
	#vision_range_collision.shape.radius = stats.vision_range

func _initialize_vision_query() -> void:
	var vision_shape := CircleShape2D.new()
	vision_shape.radius = stats.vision_range
	_vision_query = PhysicsShapeQueryParameters2D.new()
	_vision_query.shape = vision_shape
	_vision_query.collide_with_bodies = true
	_vision_query.collide_with_areas = false
	# Unit bodies live on layer 1.
	_vision_query.collision_mask = 1
	_vision_query.exclude = [get_rid()]
	# Stagger units so they don't all scan on the same physics tick.
	_vision_scan_cooldown = randf() * VISION_SCAN_INTERVAL

func set_load_state(unit_state):
	load_state = unit_state
	
func set_attack_target(unit):
	attack_target = weakref(unit)

func load_movement_target(loaded_movement_target):
	movement_target = loaded_movement_target
	if movement_target != null:
		recalculate_path()

func load_data(unit_data):
	# NOTE: Does not set the position.
	player_id = unit_data.player_id
	valid_commanders = unit_data.valid_commanders
	selected = unit_data.selected

	previous_movement_target = unit_data.previous_movement_target
	last_attacker_team = unit_data.last_attacker_team
	bounty_claimed = unit_data.bounty_claimed
	active_commander = unit_data.active_commander
	
	health_component.value = unit_data.current_health
	
	state_machine.active_command_type = unit_data.active_command_type
	state_machine.active_command = unit_data.active_command
	for command_dict in unit_data.command_queue:
		state_machine.command_queue.append(command_dict)

func _apply_color_from_owner():
	var color_option = PlayerColorRegistry.get_option(unit_owner.player_color)
	if color_option != null:
		material = color_option.material

func _process(_delta: float) -> void:
	is_alive()

func set_unit_owner(player_node):
	unit_owner = player_node
	_apply_color_from_owner()

func add_valid_commander(player_id_int: int) -> void:
	if player_id_int not in valid_commanders:
		valid_commanders.append(player_id_int)

func select():
	selected = true
	$Selected.visible = true
	# I am unsure if I'll commit to this.
	$Sprite2D.z_index = 2
	
func deselect():
	selected = false
	# We could issue a patrol command and then left click, I don't know if we want to set this
	# to null.
	# active_commander = null
	$Selected.visible = false
	# I am unsure if I'll commit to this.
	$Sprite2D.z_index = 0

# Not to be confused with "move_along_path", "move_to_target" is for moving
# toward targets to attack.
#func move_to_target(target_position: Vector2):
	#velocity = Vector2.ZERO
	## Calculate the velocity to target, if applicible.
	#velocity = position.direction_to(target_position) * movement_speed
	#_move_with_avoidance()
# Not to be confused with "move_along_path", "move_to_target" is for moving
# toward targets to attack.
func move_to_target(target_position: Vector2):
	var delta := get_physics_process_delta_time()
	var to_target := position.direction_to(target_position)
	if _sidestep_time_left > 0.0:
		_sidestep_time_left -= delta
		var sideways := to_target.orthogonal() * _sidestep_side
		velocity = (sideways + to_target * SIDESTEP_FORWARD_BIAS).normalized() * movement_speed
	else:
		velocity = to_target * movement_speed
	var start_position := position
	_move_with_avoidance()
	_update_blocked(start_position, delta, to_target)

func _update_blocked(start_position: Vector2, delta: float, to_target: Vector2) -> void:
	var intended_step := movement_speed * delta
	if position.distance_to(start_position) >= intended_step * BLOCKED_PROGRESS_RATIO:
		_blocked_time = 0.0
		return
	_blocked_time += delta
	if _blocked_time < BLOCKED_TIME_LIMIT:
		return
	_blocked_time = 0.0
	if _sidestep_time_left > 0.0:
		# Blocked while already sidestepping: that way is closed too, try the other.
		_sidestep_side = -_sidestep_side
	else:
		_sidestep_side = _less_crowded_side(to_target)
	_sidestep_time_left = SIDESTEP_TIME

# Returns the sidestep direction (+1 or -1 along to_target.orthogonal())
# with fewer nearby allies, i.e. the way around the end of our own line.
func _less_crowded_side(to_target: Vector2) -> float:
	var sideways := to_target.orthogonal()
	var radius_squared := SIDESTEP_SCAN_RADIUS * SIDESTEP_SCAN_RADIUS
	var balance := 0
	for unit in units_in_vision_range:
		if not is_instance_valid(unit) or unit.unit_owner != unit_owner:
			continue
		var offset: Vector2 = unit.position - position
		if offset.length_squared() > radius_squared:
			continue
		balance += 1 if sideways.dot(offset) > 0.0 else -1
	if balance == 0:
		return 1.0 if randf() < 0.5 else -1.0
	return -1.0 if balance > 0 else 1.0


func move_along_path():
	if !navigation_agent.is_navigation_finished():
		var next_path_position = navigation_agent.get_next_path_position()
		velocity = position.direction_to(next_path_position) * movement_speed
		_move_with_avoidance()
		_check_for_colliders_reaching_target()
		_check_for_movement_progress()

func _check_for_movement_progress():
	if (state_machine.state == state_machine.State.MOVING or 
		state_machine.state == state_machine.State.ENGAGING):
		if movement_command_timer.is_stopped(): 
			previous_distance_to_target = position.distance_to(movement_target)
			movement_command_timer.start()

#func _check_for_colliders_reaching_target():
	## TODO: Change this to be compatible with shift commands.
	#if stop_timer.is_stopped():
		## Might be better to do a check to see what the final position is, and if far enough away, 
		## Try to get closer.
		#for i in get_slide_collision_count():
			#var collider = get_slide_collision(i).get_collider()
			#for unit in movement_group:
				#if unit.get_ref():
					#if unit.get_ref() == collider:
						#if collider._has_reached_target():
							#if position.distance_to(movement_target) < target_max * 4.0:
								#stop_timer.start()

func _check_for_colliders_reaching_target():
	# TODO: Change this to be compatible with shift commands.
	if not stop_timer.is_stopped():
		return
	# Only units already near the destination can give up on contact, so units
	# still marching skip the collision scan entirely.
	if position.distance_to(movement_target) >= target_max * 4.0:
		return
	for i in get_slide_collision_count():
		var collider = get_slide_collision(i).get_collider()
		if collider != null and movement_group.has(collider.get_instance_id()):
			if collider._has_reached_target():
				stop_timer.start()
				return

func _has_reached_target() -> bool:
	return (position.distance_to(movement_target) < target_max)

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

func set_previous_movement_target(target):
	previous_movement_target = target

func _move_with_avoidance():
	rays.rotation = velocity.angle()
	if _obstacle_ahead():
		var viable_ray = _get_viable_ray()
		if viable_ray:
			velocity = Vector2.RIGHT.rotated(rays.rotation + viable_ray.rotation) * movement_speed
	move_and_slide()

func recalculate_path():
	navigation_agent.target_position = movement_target

func _scan_vision() -> void:
	_vision_query.transform = Transform2D(0.0, global_position)
	var results := get_world_2d().direct_space_state.intersect_shape(_vision_query, VISION_MAX_RESULTS)
	possible_targets.clear()
	units_in_vision_range.clear()
	for result in results:
		var body = result.collider
		if body == null or not body.is_in_group("Unit"):
			continue
		# NOTE: This is checking for the Player node's identity, not
		# team identity. This will have to change for Co-Op mode.
		if body.unit_owner != unit_owner:
			possible_targets.append(body)
		units_in_vision_range.append(body)

#func _on_VisionRange_body_entered(body: Node2D) -> void:
	#if body.is_in_group("Unit"):
		## NOTE: This is checking for the Player node's identity, not
		## team identity. This will have to change for Co-Op mode.
		#if body.unit_owner != unit_owner:
			#possible_targets.append(body)
			## possible_targets.sort_custom(_is_a_closer_than_b)
		#units_in_vision_range.append(body)
#
#func _on_VisionRange_body_exited(body: Node2D) -> void:
	#if possible_targets.has(body):
		#possible_targets.erase(body)
		## possible_targets.sort_custom(_is_a_closer_than_b)
	#if units_in_vision_range.has(body):
		#units_in_vision_range.erase(body)

func _is_a_closer_than_b(target_a, target_b):
	# Target a is dead, so target b is "closer".
	if not is_instance_valid(target_a):
		return false
	# Target b is dead, so target a is "closer".
	if not is_instance_valid(target_b):
		return true
	# Actual comparison happens here.
	if position.distance_to(target_a.position) < position.distance_to(target_b.position):
		return true
	else:
		return false

func closest_enemy():
	#if possible_targets.size() > 0:
		## possible_targets.sort_custom(_is_a_closer_than_b)
		#return possible_targets[0]
	#else:
		#return null
	var closest = null
	var closest_distance := INF
	for target in possible_targets:
		if not is_instance_valid(target) or target.is_dying():
			continue
		var distance := position.distance_squared_to(target.position)
		if distance < closest_distance:
			closest_distance = distance
			closest = target
	return closest

func closest_enemy_within_range():
	#if closest_enemy():
		#if closest_enemy().position.distance_to(position) < attack_range:
			#return closest_enemy()
		#else:
			#return null
	#else:
		#return null
	var enemy = closest_enemy()
	if enemy != null and enemy.position.distance_to(position) < attack_range:
		return enemy
	return null

# Like closest_enemy(), but avoids enemies that already have a full ring of
# melee attackers, so units spread along the front instead of queueing.
func best_enemy_target():
	var best = null
	var best_score := INF
	for target in possible_targets:
		if not is_instance_valid(target) or target.is_dying():
			continue
		var score := _target_score(target)
		if score < best_score:
			best_score = score
			best = target
	return best

func _target_score(target) -> float:
	var score := position.distance_to(target.position)
	var attackers: int = target.attackers_count
	# Don't count ourselves as crowding our own target.
	if attack_target != null and attack_target.get_ref() == target:
		attackers -= 1
	if attackers >= MELEE_SLOTS:
		score += FULL_TARGET_PENALTY * (attackers - MELEE_SLOTS + 1)
	return score

# Called every tick while ENGAGING: switch to a better (less crowded / closer)
# enemy if there is one, with a margin so units don't flip-flop.
func reconsider_attack_target() -> void:
	var current = attack_target.get_ref() if attack_target != null else null
	var best = best_enemy_target()
	if best == null or best == current:
		return
	if current == null or _target_score(best) < _target_score(current) - RETARGET_MARGIN:
		attack_target = weakref(best)

func attack_target_within_range() -> bool:
	if has_valid_attack_target():
		if attack_target.get_ref().position.distance_to(position) < attack_range:
			return true
		else:
			return false
	else:
		return false

func is_alive() -> bool:
	# Checks if the unit is alive, and if not, kills them.
	if health_component.value <= 0:
		if not is_dying() and is_multiplayer_authority():
			state_machine.set_dying_state.rpc()
			# Give the Game Manager the score bounty so that it can pass it off.
			if last_attacker_team != null and bounty_claimed != true:
				GameManager.sync_score_bounty.rpc(last_attacker_team, score_bounty)
				bounty_claimed = true
		return false
	else:
		return true

func has_valid_attack_target() -> bool:
	if attack_target != null:
		if is_instance_valid(attack_target.get_ref()):
			return true
		else:
			return false
	else:
		return false

func _obstacle_ahead() -> bool:
	ray_front.force_raycast_update()
	return ray_front.is_colliding()
	
func _get_viable_ray() -> RayCast2D:
	for ray in rays.get_children():
		ray.force_raycast_update()
		if !ray.is_colliding():
			return ray
	return null

func is_dying() -> bool:
	return state_machine.state == state_machine.State.DYING

func set_last_attacker_team(enemy_player_team):
	last_attacker_team = enemy_player_team

func deal_damage() -> void:
	# NOTE: Damage is dealt via Method Track in the AnimationPlayer.
	# Every peer plays the attack animation, but only the host applies damage,
	# the same way only the host declares deaths.
	if not is_multiplayer_authority():
		return
	if attack_target:
		if attack_target.get_ref():
			attack_target.get_ref().set_last_attacker_team(unit_owner.team if unit_owner else null)
			attack_target.get_ref().health_component.receive_damage.rpc(damage)

func _exit_tree() -> void:
	attack_target = null
