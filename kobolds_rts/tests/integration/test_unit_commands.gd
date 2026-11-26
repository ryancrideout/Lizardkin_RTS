extends "res://tests/helpers/TestGame.gd"

# How UnitStateMachine handles orders: the shift-queue, Stop, death, patrol and follow.
# Every order goes through Player (_select/_order), the same way a click does.

const ARRIVE := 10.0   # px. Units stop within target_max (6 px) of a point; allow some slack.
const WAYPOINTS := [Vector2(150, 201), Vector2(200, 160), Vector2(250, 201)]


# ---------------------------------------------------------------------------
# Shift-queue
# ---------------------------------------------------------------------------

func test_shift_queue_runs_in_order():
	_game = await _start_test_game()
	var unit = _game.get_node("lizardkin5")
	var sm = unit.state_machine
	_select([unit])
	for point in WAYPOINTS:
		_order(Command.Type.MOVE, point, null, true)
	assert_eq(sm.command_queue.size(), 2, "first waypoint runs now, the other two wait")

	for i in WAYPOINTS.size():
		var point: Vector2 = WAYPOINTS[i]
		var reached: bool = await wait_until(func(): return unit.position.distance_to(point) < ARRIVE, 5.0)
		assert_true(reached, "reached waypoint %d" % i)
	assert_true(await _wait_idle(unit), "idle after the last waypoint")
	_assert_no_command(unit)

func test_shift_order_on_idle_unit_runs_immediately():
	_game = await _start_test_game()
	var unit = _game.get_node("lizardkin5")
	_select([unit])
	_order(Command.Type.MOVE, WAYPOINTS[0], null, true)
	assert_eq(unit.state_machine.state, UnitStateMachine.State.MOVING, "moving straight away")
	assert_true(unit.state_machine.command_queue.is_empty(), "nothing left waiting")

func test_normal_order_replaces_the_queue():
	_game = await _start_test_game()
	var unit = _game.get_node("lizardkin5")
	var sm = unit.state_machine
	_select([unit])
	for point in WAYPOINTS:
		_order(Command.Type.MOVE, point, null, true)
	await wait_physics_frames(5)

	var new_point := Vector2(100, 150)
	_order(Command.Type.MOVE, new_point)
	assert_true(sm.command_queue.is_empty(), "a normal order clears the queue")
	assert_almost_eq(unit.movement_target, new_point, Vector2(0.1, 0.1), "and runs right away")

	var reached: bool = await wait_until(func(): return unit.position.distance_to(new_point) < ARRIVE, 5.0)
	assert_true(reached, "reached the new point")
	assert_true(await _wait_idle(unit), "then idles")
	_assert_no_command(unit)

# BUG (Part 2): fails until Stop clears active_command.
func test_shift_order_after_stop_runs():
	_game = await _start_test_game()
	var unit = _game.get_node("lizardkin5")
	var sm = unit.state_machine
	_select([unit])
	_order(Command.Type.MOVE, WAYPOINTS[0])
	await wait_physics_frames(5)
	_order(Command.Type.STOP, Vector2.ZERO)
	await wait_physics_frames(2)
	assert_eq(sm.state, UnitStateMachine.State.IDLE, "precondition: stopped")

	_order(Command.Type.MOVE, Vector2(100, 150), null, true)
	assert_eq(sm.state, UnitStateMachine.State.MOVING, "a shift-order after Stop runs right away, like on any idle unit")

# BUG (Part 2): fails until StopTimer completes the command.
func test_shift_order_after_stop_timer_runs():
	_game = await _start_test_game()
	var unit = _game.get_node("lizardkin5")
	var sm = unit.state_machine
	_select([unit])
	_order(Command.Type.MOVE, WAYPOINTS[0])
	await wait_physics_frames(5)
	# Simulate the group-arrival stop. In a real game, _check_for_colliders_reaching_target()
	# starts StopTimer when the unit bumps a squadmate that already arrived. Calling the
	# timeout handler directly makes that deterministic.
	sm._on_StopTimer_timeout()
	assert_eq(sm.state, UnitStateMachine.State.IDLE, "precondition: stopped by StopTimer")

	_order(Command.Type.MOVE, Vector2(100, 150), null, true)
	assert_eq(sm.state, UnitStateMachine.State.MOVING, "a shift-order after a StopTimer stop runs right away")

# BUG (Part 2): fails until StopTimer completes the command.
func test_queue_continues_after_stop_timer_at_a_waypoint():
	_game = await _start_test_game()
	var unit = _game.get_node("lizardkin5")
	var sm = unit.state_machine
	_select([unit])
	_order(Command.Type.MOVE, WAYPOINTS[0], null, true)
	_order(Command.Type.MOVE, WAYPOINTS[1], null, true)
	await wait_physics_frames(5)
	sm._on_StopTimer_timeout()   # "close enough" to waypoint 0, as in a group move

	var moved_on: bool = await wait_until(
		func(): return unit.movement_target.distance_to(WAYPOINTS[1]) < 0.1, 1.0)
	assert_true(moved_on, "stopping short of a waypoint still moves on to the next one")

func test_queued_attack_on_dead_target_does_not_stall_queue():
	_game = await _start_test_game()
	var unit = _game.get_node("lizardkin")
	var enemy = _game.get_node("Lizardkin")
	var final_point := Vector2(100, 80)
	_select([unit])
	_order(Command.Type.MOVE, Vector2(100, 29), null, true)
	_order(Command.Type.ATTACK, enemy.position, enemy, true)
	_order(Command.Type.MOVE, final_point, null, true)
	# The target dies before the unit gets to the ATTACK. Depending on timing it's either
	# dying or already freed when the ATTACK runs. Both must complete and move on.
	enemy.health_component.value = 0

	var reached: bool = await wait_until(func(): return unit.position.distance_to(final_point) < ARRIVE, 8.0)
	assert_true(reached, "skipped the dead target and reached the last waypoint")
	assert_true(await _wait_idle(unit), "then idles")
	_assert_no_command(unit)


# ---------------------------------------------------------------------------
# Death
# ---------------------------------------------------------------------------

func test_dying_unit_ignores_commands():
	_game = await _start_test_game()
	var unit = _game.get_node("lizardkin")
	var sm = unit.state_machine
	_select([unit])
	unit.health_component.value = 0
	assert_true(await wait_until(func(): return sm.state == UnitStateMachine.State.DYING, 1.0),
		"precondition: dying")
	assert_false(_player().player_selection.has(unit), "deselected when it started dying")

	# A dying unit is out of the selection, so the only orders that can still reach it
	# are ones already in flight (e.g. an RPC that arrives a frame late). Those go straight
	# to the state machine.
	var target_before: Vector2 = unit.movement_target
	var command := Command.new(Command.Type.MOVE, Vector2(150, 29), 0).to_dict()
	sm.process_command(command, false)
	sm.process_command(command, true)
	assert_eq(sm.state, UnitStateMachine.State.DYING, "still dying")
	assert_true(sm.command_queue.is_empty(), "nothing queued")
	assert_eq(unit.movement_target, target_before, "movement target unchanged")
	# (Death_Normal is 0.6 s, so the unit is freed shortly after this. Nothing below
	# touches it.)


# ---------------------------------------------------------------------------
# Patrol
# ---------------------------------------------------------------------------

func test_patrol_turns_around_at_both_ends_and_never_completes():
	_game = await _start_test_game()
	var unit = _game.get_node("lizardkin2")
	var sm = unit.state_machine
	var start: Vector2 = unit.position
	var far_end := Vector2(150, start.y)
	var completions := [0]   # an Array, so the lambda below can change it
	sm.command_completed.connect(func(): completions[0] += 1)
	_select([unit])
	_order(Command.Type.PATROL, far_end)

	assert_true(await wait_until(func(): return unit.movement_target.distance_to(start) < 1.0, 5.0),
		"turned around at the far end")
	assert_true(await wait_until(func(): return unit.movement_target.distance_to(far_end) < 1.0, 5.0),
		"turned around at the start")
	assert_eq(sm.active_command_type, UnitStateMachine.Commands.PATROL, "still patrolling")
	assert_eq(completions[0], 0, "a patrol never completes")

# Pins current behaviour: a patrol never ends, so anything queued after it waits forever
# (same as SC2). If you ever decide otherwise, change this test on purpose.
func test_patrol_keeps_queued_commands_waiting():
	_game = await _start_test_game()
	var unit = _game.get_node("lizardkin2")
	var sm = unit.state_machine
	var start: Vector2 = unit.position
	var far_end := Vector2(150, start.y)
	_select([unit])
	_order(Command.Type.PATROL, far_end, null, true)
	_order(Command.Type.MOVE, Vector2(100, 150), null, true)

	assert_true(await wait_until(func(): return unit.movement_target.distance_to(start) < 1.0, 5.0),
		"precondition: patrol turned around")
	assert_eq(sm.active_command_type, UnitStateMachine.Commands.PATROL, "still patrolling")
	assert_eq(sm.command_queue.size(), 1, "the queued MOVE is still waiting")

func test_patrol_resumes_after_a_fight():
	_game = await _start_test_game()
	var unit = _game.get_node("lizardkin2")
	var sm = unit.state_machine
	var far_end := Vector2(250, unit.position.y)
	var enemy = _game.get_node("Lizardkin")
	enemy.position = Vector2(150, unit.position.y + 40)   # next to the patrol route
	_select([unit])
	_order(Command.Type.PATROL, far_end)

	var engaged: bool = await wait_until(func():
		return sm.state == UnitStateMachine.State.ENGAGING or sm.state == UnitStateMachine.State.ATTACKING, 5.0)
	assert_true(engaged, "precondition: patrol picked a fight")
	assert_almost_eq(unit.movement_target, far_end, Vector2(0.1, 0.1),
		"fighting doesn't overwrite the patrol's destination")

	enemy.health_component.value = 0
	var resumed: bool = await wait_until(func(): return sm.state == UnitStateMachine.State.MOVING, 3.0)
	assert_true(resumed, "back to moving after the enemy died")
	assert_eq(sm.active_command_type, UnitStateMachine.Commands.PATROL, "still patrolling")
	assert_almost_eq(unit.movement_target, far_end, Vector2(0.1, 0.1), "toward the same end")


# ---------------------------------------------------------------------------
# Follow
# ---------------------------------------------------------------------------

func test_follow_stops_near_leader_and_resumes_when_it_moves():
	_game = await _start_test_game()
	var follower = _game.get_node("lizardkin")
	var leader = _game.get_node("Deathknight")
	var sm = follower.state_machine
	_select([follower])
	_order(Command.Type.FOLLOW, leader.position, leader)

	var caught_up: bool = await wait_until(func():
		return sm.state == UnitStateMachine.State.IDLE \
			and follower.position.distance_to(leader.position) < UnitStateMachine.FOLLOW_RESUME_DISTANCE, 5.0)
	assert_true(caught_up, "walked up to the leader and stopped")

	_select([leader])   # deselects the follower
	_order(Command.Type.MOVE, Vector2(107, 250))
	var resumed: bool = await wait_until(func(): return sm.state == UnitStateMachine.State.MOVING, 3.0)
	assert_true(resumed, "starts following again once the leader moves off")

	var both_stopped: bool = await wait_until(func():
		return leader.state_machine.state == UnitStateMachine.State.IDLE \
			and sm.state == UnitStateMachine.State.IDLE, 8.0)
	assert_true(both_stopped, "both come to rest")
	assert_lt(follower.position.distance_to(leader.position), UnitStateMachine.FOLLOW_RESUME_DISTANCE,
		"follower ends up next to the leader")
	assert_eq(sm.active_command_type, UnitStateMachine.Commands.FOLLOW,
		"still following: a follow only ends when the leader is gone")

func test_follow_completes_when_leader_dies_and_queue_continues():
	_game = await _start_test_game()
	var follower = _game.get_node("lizardkin")
	var leader = _game.get_node("lizardkin2")
	var sm = follower.state_machine
	var next_point := Vector2(150, 29)
	_select([follower])
	_order(Command.Type.FOLLOW, leader.position, leader, true)
	_order(Command.Type.MOVE, next_point, null, true)
	await wait_physics_frames(5)

	leader.health_component.value = 0
	var moved_on: bool = await wait_until(func(): return sm.active_command_type == UnitStateMachine.Commands.MOVE, 3.0)
	assert_true(moved_on, "follow ended when the leader died, queued MOVE started")
	assert_almost_eq(follower.movement_target, next_point, Vector2(0.1, 0.1), "heading to the queued point")

func test_follow_self_completes_harmlessly():
	_game = await _start_test_game()
	var unit = _game.get_node("lizardkin")
	_select([unit])
	_order(Command.Type.FOLLOW, unit.position, unit)   # right-click on itself

	var done: bool = await wait_until(func(): return unit.state_machine.active_command == null, 1.0)
	assert_true(done, "following yourself completes straight away")
	_assert_no_command(unit)

# Pins a design decision: Hold is a standing order and never completes, so
# shift-orders after it wait forever (treated as user error). A normal order
# replaces it.
func test_hold_keeps_queued_commands_waiting():
	_game = await _start_test_game()
	var unit = _game.get_node("lizardkin5")
	var sm = unit.state_machine
	_select([unit])
	_order(Command.Type.HOLD, Vector2.ZERO)
	_order(Command.Type.MOVE, WAYPOINTS[0], null, true)
	await wait_physics_frames(30)   # 1 s: plenty of time to have started moving if it were going to

	assert_eq(sm.active_command_type, UnitStateMachine.Commands.HOLD, "still holding")
	assert_eq(sm.state, UnitStateMachine.State.IDLE, "hasn't moved")
	assert_eq(sm.command_queue.size(), 1, "the shift-order is still waiting")

	_order(Command.Type.MOVE, WAYPOINTS[0])
	assert_true(sm.command_queue.is_empty(), "a normal order clears the queue")
	assert_eq(sm.state, UnitStateMachine.State.MOVING, "and releases the hold")

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

func _wait_idle(unit: Node, timeout := 3.0) -> bool:
	var sm = unit.state_machine
	return await wait_until(func():
		return sm.state == UnitStateMachine.State.IDLE and sm.command_queue.is_empty(), timeout)

# Fully finished: no active command, nothing queued.
func _assert_no_command(unit: Node) -> void:
	var sm = unit.state_machine
	assert_eq(sm.active_command_type, UnitStateMachine.Commands.NONE, "active_command_type is NONE")
	assert_null(sm.active_command, "active_command cleared")
	assert_true(sm.command_queue.is_empty(), "queue empty")
