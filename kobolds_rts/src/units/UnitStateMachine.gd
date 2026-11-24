extends Node

class_name UnitStateMachine

enum State { IDLE, MOVING, ENGAGING, ATTACKING, DYING }
var state: State = State.IDLE
var previous_state: State

@onready var parent = get_parent()

var command_queue: Array = []
signal command_completed
signal unit_died(unit_instance)
signal state_changed(new_state) 
enum Commands {
	NONE,
	MOVE,
	ATTACK_MOVE,
	HOLD,
	PATROL,
	ATTACK,
	FOLLOW
}
var active_command_type: Commands = Commands.NONE
var active_command = null

# Follow: stop once this close to the target, start again once it gets farther
# than RESUME (the gap stops twitching), and re-path once the target has moved
# REPATH away from where our current path leads. Unit radii are ~8 px.
const FOLLOW_STOP_DISTANCE := 24.0
const FOLLOW_RESUME_DISTANCE := 40.0
const FOLLOW_REPATH_DISTANCE := 16.0

# How long a direct-attack target can be out of team vision before the order
# drops. Covers vision scans/fog updates landing on different ticks at the edge
# of vision, so units don't drop and re-acquire as a target skims the fog line.
const LOST_TARGET_GRACE := 0.5
# true: walk to where the target was last seen, then stop (SC2-like).
# false: stop where we are.
const LOST_TARGET_MOVE_TO_LAST_SEEN := true

var _target_unseen_time := 0.0
var _target_last_seen_position := Vector2.ZERO

func _ready():
	if get_parent().load_state != null:
		call_deferred("_set_state", get_parent().load_state)
	else:
		call_deferred("_set_state", State.IDLE)
	command_completed.connect(_on_command_completed)

func _physics_process(_delta: float) -> void:
	if state != null:
		_state_logic()
		_get_transition()

func process_command(issued_command, is_shift_command: bool):
	if state == State.DYING:
		return
	if not is_shift_command:
		command_queue.clear()
		_execute_command(issued_command)
	else:
		command_queue.append(issued_command)
		if active_command == null:
			_execute_command(command_queue.pop_front())

func _execute_command(issued_command: Dictionary):
	parent.targeting.clear_target()
	active_command = issued_command
	match issued_command.type:
		Command.Type.MOVE:
			active_command_type = Commands.MOVE
			parent.set_movement_target(issued_command.position)
			_set_state(State.MOVING)
		Command.Type.ATTACK_MOVE:
			active_command_type = Commands.ATTACK_MOVE
			parent.set_movement_target(issued_command.position)
			_set_state(State.MOVING)
		Command.Type.PATROL:
			active_command_type = Commands.PATROL
			parent.set_movement_target(issued_command.position)
			parent.set_previous_movement_target(parent.position)
			_set_state(State.MOVING)
		Command.Type.HOLD:
			active_command_type = Commands.HOLD
			_set_state(State.IDLE)
		Command.Type.STOP:
			active_command_type = Commands.NONE
			_set_state(State.IDLE)
			# Stop isn't an order that's "running", so don't leave it as the active
			# command, or a later shift-order would queue behind it forever.
			active_command = null
		Command.Type.ATTACK:
			var target = parent.get_node_or_null(issued_command.target_path)
			if not parent.stats.can_attack:
				# Unarmed units just walk to where the target was clicked.
				active_command_type = Commands.MOVE
				parent.set_movement_target(issued_command.position)
				_set_state(State.MOVING)
			elif target != null and target != parent:
				active_command_type = Commands.ATTACK
				parent.targeting.set_target(target)
				parent.reset_chase()
				_set_state(State.ENGAGING)
			else:
				# Target already gone by the time this executed (died between click and
				# RPC arrival, or - see the save/load note below - a stale path from a
				# reloaded, previously-queued command). Just idle out instead of erroring.
				active_command_type = Commands.ATTACK
				_set_state(State.IDLE)
		Command.Type.FOLLOW:
			active_command_type = Commands.FOLLOW
			var follow_target = _get_follow_target()
			if follow_target != null:
				parent.set_movement_target(follow_target.position)
				_set_state(State.MOVING)
			else:
				# Target gone, or ourselves. IDLE completes it next tick.
				_set_state(State.IDLE)

func _on_command_completed():
	if state == State.DYING:
		command_queue.clear()
		active_command = null
		return
	if command_queue.size() > 0:
		_execute_command(command_queue.pop_front())
	else:
		active_command = null
		active_command_type = Commands.NONE

func _state_logic():
	match state:
		State.IDLE:
			pass
		State.MOVING:
			parent.move_along_path()
		State.ENGAGING:
			var target = parent.targeting.get_target()
			if target != null:
				parent.chase_target(target.position)
			else:
				_set_state(State.IDLE)
		State.ATTACKING:
			pass
		State.DYING:
			pass

func _get_transition():
	match state:
		State.IDLE:
			match active_command_type:
				Commands.HOLD:
					var enemy_in_range = parent.targeting.closest_enemy_within_range()
					if enemy_in_range != null and parent.stats.can_attack:
						parent.targeting.set_target(enemy_in_range)
						_set_state(State.ATTACKING)
				Commands.ATTACK_MOVE, Commands.PATROL:
					var enemy = parent.targeting.best_enemy_target()
					if enemy != null and parent.stats.can_attack:
						parent.targeting.set_target(enemy)
						_set_state(State.ENGAGING)
					else:
						parent.recalculate_path()
						_set_state(State.MOVING)
				Commands.NONE:
					var enemy = parent.targeting.best_enemy_target()
					if enemy != null and parent.stats.can_attack:
						parent.targeting.set_target(enemy)
						_set_state(State.ENGAGING)
				Commands.ATTACK:
					# Every way a direct attack ends (target died, was freed, or never
					# existed) lands here, so this is the one place it completes.
					active_command_type = Commands.NONE
					command_completed.emit()
				Commands.FOLLOW:
					var follow_target = _get_follow_target()
					if follow_target == null:
						# Target died or was freed. Like ATTACK, this is the one place
						# a follow completes.
						active_command_type = Commands.NONE
						command_completed.emit()
					elif parent.position.distance_to(follow_target.position) > FOLLOW_RESUME_DISTANCE:
						parent.set_movement_target(follow_target.position)
						_set_state(State.MOVING)

		State.MOVING:
			if active_command_type == Commands.FOLLOW:
				var follow_target = _get_follow_target()
				if follow_target == null:
					_set_state(State.IDLE)
				elif parent.position.distance_to(follow_target.position) < FOLLOW_STOP_DISTANCE:
					parent.movement_target = parent.position
					_set_state(State.IDLE)
				elif follow_target.position.distance_to(parent.movement_target) > FOLLOW_REPATH_DISTANCE:
					parent.set_movement_target(follow_target.position)
				return
			var enemy = parent.targeting.best_enemy_target() if (active_command_type == Commands.ATTACK_MOVE or active_command_type == Commands.PATROL) else null
			if enemy != null and parent.stats.can_attack:
				parent.targeting.set_target(enemy)
				_set_state(State.ENGAGING)
			elif parent.position.distance_to(parent.movement_target) < parent.target_max:
				_arrive()

		State.ENGAGING:
			var target = parent.targeting.get_target()
			if target == null:
				_set_state(State.IDLE)
			elif target.is_dying():
				_set_state(State.IDLE)
				parent.targeting.clear_target()
			elif active_command_type == Commands.ATTACK:
				_check_attack_target_visibility(target, get_physics_process_delta_time())
				if parent.targeting.target_within_range():
					_set_state(State.ATTACKING)
			elif not parent.vision.possible_targets.has(target):
				# Auto-acquired target left our own sight. IDLE re-acquires (NONE)
				# or resumes the path (ATTACK_MOVE / PATROL).
				parent.targeting.clear_target()
				_set_state(State.IDLE)
			else:
				var enemy_in_range = parent.targeting.closest_enemy_within_range()
				if enemy_in_range != null:
					parent.targeting.set_target(enemy_in_range)
					_set_state(State.ATTACKING)
				else:
					parent.targeting.reconsider_target()

		State.ATTACKING:
			var target = parent.targeting.get_target()
			if target != null and target.is_dying():
				_set_state(State.IDLE)
				parent.targeting.clear_target()
			elif target != null and active_command_type == Commands.ATTACK:
				_check_attack_target_visibility(target, get_physics_process_delta_time())

		State.DYING:
			pass

func _set_state(new_state):
	previous_state = state
	state = new_state
	if new_state != null:
		_enter_state(new_state)

func _enter_state(new_state):
	# Emit the state changed so that the animation handler can pick it up.
	state_changed.emit(new_state)
	# This current implementation causes moving units to circle around idle ones.
	# Note: Collision Layer 2 is for the rays.
	match new_state:
		State.IDLE, State.ATTACKING:
			parent.set_collision_layer_value(2, true)
		State.MOVING, State.ENGAGING:
			parent.set_collision_layer_value(2, false)
			
	match new_state:
		State.IDLE, State.ENGAGING, State.ATTACKING, State.DYING:
			# Both timers only track progress along a move path. Stop them as soon as
			# we're doing anything else, so a leftover timeout from an earlier move
			# can't cancel the command that replaced it.
			parent.movement_command_timer.stop()
			parent.stop_timer.stop()
			
	match new_state:
		State.ENGAGING:
			# Every way into ENGAGING (direct attack, auto-acquire, ATTACKING ->
			# ENGAGING when the target steps away) starts with a fresh chase path.
			parent.reset_chase()

@rpc("authority", "call_local", "reliable")
func set_dying_state():
	_set_state(State.DYING)
	parent.targeting.clear_target()
	# Deselect the unit once it is dying.
	parent.deselect()
	# Emit signal upon death so unit can be deselected.
	unit_died.emit(parent)
	parent.collision_shape.disabled = true
	parent.multiplayer_synchronizer.public_visibility = false

func _on_StopTimer_timeout():
	if state == State.DYING:
		return
	if active_command_type == Commands.FOLLOW:
		# A follow never ends just because we stopped moving - IDLE restarts it.
		_set_state(State.IDLE)
		parent.movement_target = parent.position
		return
	_arrive()

# Timer signal that runs when it has been determined that a command should clock out.
func _on_MovementCommandTimer_timeout() -> void:
	if state != State.DYING:
		if parent.previous_distance_to_target != null:
			var current_distance_to_target = parent.position.distance_to(parent.movement_target)
			if abs(current_distance_to_target - parent.previous_distance_to_target) < parent.movement_threshold:
				if active_command_type == Commands.FOLLOW:
					# Stuck while following: pause, but keep following.
					_set_state(State.IDLE)
					parent.movement_target = parent.position
				# If the array isn't empty, we're working with a shift command and want to move 
				# onto the next command.
				else:
					# Stuck: give up on this command. command_completed starts the next
					# queued one, or clears active_command if there isn't one.
					_set_state(State.IDLE)
					parent.movement_target = parent.position
					active_command_type = Commands.NONE
					command_completed.emit()
			else:
				# Reset the previous position.
				parent.previous_distance_to_target = parent.position.distance_to(parent.movement_target)

func _on_AnimationPlayer_animation_finished(_anim_name: StringName) -> void:
	match state:
		State.ATTACKING:
			var target = parent.targeting.get_target()
			if target != null and target.is_alive():
				if parent.targeting.target_within_range():
					_set_state(State.ATTACKING)
				else:
					_set_state(State.ENGAGING)
			else:
				_set_state(State.IDLE)
		State.DYING:
			parent.queue_free()
			# Set the parent object to be null as it can still techncially exist after a 
			# queue_free call.
			parent = null

# The unit an active FOLLOW is following, or null once it's gone, dying, or us.
func _get_follow_target():
	if active_command == null:
		return null
	var target = parent.get_node_or_null(active_command.get("target_path", NodePath()))
	if target == null or target == parent or target.is_dying():
		return null
	return target

func _check_attack_target_visibility(target, delta: float) -> void:
	# Host decides, then tells every peer. Same pattern as set_dying_state().
	if not is_multiplayer_authority() or parent.unit_owner == null:
		return
	if GameManager.is_visible_to_team(target, parent.unit_owner.team):
		_target_unseen_time = 0.0
		_target_last_seen_position = target.position
		return
	_target_unseen_time += delta
	if _target_unseen_time >= LOST_TARGET_GRACE:
		_target_unseen_time = 0.0
		lose_attack_target.rpc(_target_last_seen_position)

@rpc("authority", "call_local", "reliable")
func lose_attack_target(last_seen_position: Vector2) -> void:
	# The order may already have ended on this peer (target died, new command).
	if active_command_type != Commands.ATTACK or state == State.DYING:
		return
	parent.targeting.clear_target()
	if LOST_TARGET_MOVE_TO_LAST_SEEN:
		# Becomes a plain move; MOVING's arrival check emits command_completed,
		# so shift-queued commands continue from there.
		active_command_type = Commands.MOVE
		parent.set_movement_target(last_seen_position)
		_set_state(State.MOVING)
	else:
		# IDLE completes the ATTACK.
		_set_state(State.IDLE)

# A move reached its point, or got close enough that StopTimer called it (bumped a
# squadmate that already arrived). Patrol turns around; anything else completes, and
# command_completed starts the next queued command (or clears active_command).
func _arrive() -> void:
	if active_command_type == Commands.PATROL:
		var temp_movement_target = parent.movement_target
		parent.set_movement_target(parent.previous_movement_target)
		parent.set_previous_movement_target(temp_movement_target)
		# Technically we're issuing a new movement command,
		# So set the state to be moving so the sprite updates.
		_set_state(State.MOVING)
	else:
		parent.movement_target = parent.position
		_set_state(State.IDLE)
		active_command_type = Commands.NONE
		command_completed.emit()
