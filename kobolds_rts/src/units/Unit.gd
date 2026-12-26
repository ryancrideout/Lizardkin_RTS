extends CharacterBody2D

class_name Unit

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
var movement_group = {}

# Combat Parameters
var attack_range
var damage
var movement_speed: float
var score_bounty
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
@onready var multiplayer_synchronizer = $MultiplayerSynchronizer
@onready var vision = $VisionComponent
@onready var targeting = $TargetingComponent
var active_commander

# --- Melee sidestepping ---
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

# --- Direct-attack chase ---
# Beyond attack_range + this, chase along the navmesh instead of steering straight.
const CHASE_DIRECT_DISTANCE := 96.0
# Re-path at most this often...
const CHASE_REPATH_INTERVAL := 0.25
# ...and only if the target has moved at least this far since the last path.
const CHASE_REPATH_DISTANCE := 16.0

var _chase_repath_cooldown := 0.0
var _chase_repath_phase := 0.0
var _chase_path_target := Vector2.INF

var _blocked_time := 0.0
var _sidestep_time_left := 0.0
var _sidestep_side := 1.0

const ATTACK_FLASH_COLOR := Color(1, 0, 0, 1)
const FOLLOW_FLASH_COLOR := Color(0, 1, 0, 1)
const TARGET_FLASH_DURATION := 1.0

var _target_flash_tween: Tween = null

# Nobody's enemy until a player unit walks up to it; then BountyDirector hands it over
# (MapSpawner.rescue_unit). Set before add_child.
var rescuable := false

const RESCUABLE_COLOR := Color(1.0, 0.0, 1.0)
const RESCUABLE_MATERIAL := preload("res://materials/rescuable.tres")

# Host copies position here every tick; the MultiplayerSynchronizer sends it to clients.
# Clients keep simulating locally (so movement stays responsive) and ease toward it.
var net_position := Vector2.ZERO:
	set(value):
		net_position = value
		_has_net_position = true
var _has_net_position := false

# Further than this from the host's position, snap instead of easing (spawn, teleport, big hiccup).
const NET_SNAP_DISTANCE := 64.0
# Fraction of the gap closed per physics tick.
const NET_CORRECTION := 0.2

func _ready() -> void:
	$MultiplayerSynchronizer.set_multiplayer_authority(1)
	# Failsafe to ensure that unit doesn't automatically go to [0, 0]
	movement_target = position
	previous_movement_target = position
	
	_initialize_stats()
	
	# Connect the Animation Controller to the State Machine.
	state_machine.state_changed.connect(animation_controller._on_state_changed)

func _physics_process(_delta: float) -> void:
	if is_multiplayer_authority():
		net_position = position
	elif _has_net_position and not is_dying():
		var gap := position.distance_to(net_position)
		if gap > NET_SNAP_DISTANCE:
			position = net_position
		elif gap > 0.5:
			position = position.lerp(net_position, NET_CORRECTION)

func _initialize_stats():
	movement_speed = stats.movement_speed
	attack_range = stats.attack_range
	damage = stats.damage
	score_bounty = stats.score_bounty
	health_component.initialize_healthbar(stats.max_health)
	# _initialize_vision_query()
	vision.initialize(stats.vision_range)

func set_load_state(unit_state):
	load_state = unit_state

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
		health_component.set_border_color(color_option.material.get_shader_parameter("base_color"))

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
	
func deselect():
	selected = false
	# We could issue a patrol command and then left click, I don't know if we want to set this
	# to null.
	# active_commander = null
	$Selected.visible = false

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
	for unit in vision.units_in_vision_range:
		if not is_instance_valid(unit) or is_enemy_of(unit):
			continue
		var offset: Vector2 = unit.position - position
		if offset.length_squared() > radius_squared:
			continue
		balance += 1 if sideways.dot(offset) > 0.0 else -1
	if balance == 0:
		# Deterministic tie-break: about half the
		# units go each way, decided by name, the same on every peer.
		return 1.0 if hash(String(name)) % 2 == 0 else -1.00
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

func is_alive() -> bool:
	# Checks if the unit is alive, and if not, kills them.
	if health_component.value <= 0:
		if not is_dying() and is_multiplayer_authority():
			# Bounty before the death: the death can end the match (the kill target), and
			# the end screen's score and kill count must already include this kill.
			# Reliable RPCs arrive in the order they're sent, so clients get the same order.
			if last_attacker_team != null and bounty_claimed != true:
				GameManager.sync_score_bounty.rpc(last_attacker_team, score_bounty)
				bounty_claimed = true
			state_machine.set_dying_state.rpc()
		return false
	else:
		return true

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
	var target = targeting.get_target()
	if target != null:
		if not GameManager.pvp_enabled and target.unit_owner != null and unit_owner != null and target.unit_owner.team != unit_owner.team:
			return
		var attacker_team = unit_owner.team if unit_owner else null
		# Attack-move can target your own units. Don't let killing one pay out
		# its score bounty to your own team.
		if target.unit_owner == null or attacker_team != target.unit_owner.team:
			target.set_last_attacker_team(attacker_team)
		target.health_component.receive_damage.rpc(damage)

func flash_command_target(color: Color) -> void:
	if _target_flash_tween and _target_flash_tween.is_valid():
		_target_flash_tween.kill()
	$Selected.modulate = color
	$Selected.visible = true
	_target_flash_tween = create_tween()
	_target_flash_tween.tween_interval(TARGET_FLASH_DURATION)
	_target_flash_tween.tween_callback(func():
		$Selected.modulate = Color.WHITE
		$Selected.visible = selected
	)
	
# Called when a direct attack starts, so the first tick paths immediately
# instead of following whatever the last move command left in the agent.
func reset_chase() -> void:
	_chase_path_target = Vector2.INF
	# Deterministic stagger (NOT randf(), see notes_multiplayer.md Issue 3): spreads
	# a big group's re-path queries over ticks, identically on every peer.
	_chase_repath_cooldown = 0.0
	_chase_repath_phase = float(hash(String(name)) % 1000) / 1000.0 * CHASE_REPATH_INTERVAL

func chase_target(target_position: Vector2) -> void:
	if position.distance_to(target_position) <= attack_range + CHASE_DIRECT_DISTANCE:
		move_to_target(target_position)
		return
	_chase_repath_cooldown -= get_physics_process_delta_time()
	if _chase_path_target == Vector2.INF or (_chase_repath_cooldown <= 0.0
			and _chase_path_target.distance_to(target_position) > CHASE_REPATH_DISTANCE):
		_chase_repath_cooldown = CHASE_REPATH_INTERVAL + _chase_repath_phase
		_chase_repath_phase = 0.0
		_chase_path_target = target_position
		navigation_agent.target_position = target_position
	if navigation_agent.is_navigation_finished():
		move_to_target(target_position)
		return
	velocity = position.direction_to(navigation_agent.get_next_path_position()) * movement_speed
	_move_with_avoidance()

# Different team = enemy, with three exceptions:
# - a rescuable unit is nobody's enemy, and nobody is its enemy;
# - ownerless units are enemies of every player, but not of each other;
# - with PvP off (Bounty Head-to-Head lobby option), players aren't enemies of each other.
func is_enemy_of(other: Unit) -> bool:
	if rescuable or other.rescuable:
		return false
	if unit_owner == null or other.unit_owner == null:
		return unit_owner != other.unit_owner
	if unit_owner.team == other.unit_owner.team:
		return false
	return GameManager.pvp_enabled

# BaseMap.register_unit() calls this after add_child (the health bar's _ready() sets the
# grey border first). set_unit_owner() replaces both when the unit is rescued.
func make_rescuable_look() -> void:
	material = RESCUABLE_MATERIAL
	health_component.set_border_color(RESCUABLE_COLOR)
