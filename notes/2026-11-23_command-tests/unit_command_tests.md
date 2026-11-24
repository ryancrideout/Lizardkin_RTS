# Unit Command Tests: Queue, Stop, Death, Patrol, Follow (2026-11-23)

Follow-up to `notes/2026-11-23_more-save-load-tests/more_save_load_tests.md`. These tests drive
real units through `Player`, the same way a click does, and check what `UnitStateMachine`
does with the orders.

1. Shared test helpers (`tests/helpers/TestGame.gd`). The save/load notes' Part 5.4 suggested
   this; here it is written out.
2. A likely bug found while writing these: the shift-queue stalls after Stop, or after a move
   that "gives up". Three of the tests below are expected to **fail** until it's fixed.
3. The tests.

Suggested order: Part 1, then run the existing suite (still green). Then Part 3 (expect exactly
the three tests marked **BUG** to fail), then Part 2's fix, then everything green.

---

## Part 1: `tests/helpers/TestGame.gd`

Three test files now need the same setup and helpers. Make them a base class:

```gdscript
extends GutTest

# Base class for tests that need a running game on SingleplayerTestMap.
# Test files use it with:  extends "res://tests/helpers/TestGame.gd"
# GUT only runs files that start with "test_", so this file is never run on its own.

const MAP_PATH := "res://maps/SingleplayerTestMap/SingleplayerTestMap.tscn"

var _game: Node = null

func before_each():
	GameManager.clear_data()
	GameManager.is_loaded_game = false
	SaveLoadManager._clear_contents_to_save()

func after_each():
	if is_instance_valid(_game):
		_game.queue_free()
	_game = null
	GameManager.clear_data()       # frees the score managers, which live under root, not the map
	get_tree().paused = false      # BaseMap._ready() pauses; make sure no test leaves it paused
	await get_tree().process_frame # let queue_free() actually happen before the next test

# Starts a new single-player game the same way MapSetup._on_start_button_pressed() does.
func _start_test_game() -> Node:
	GameManager.set_game_type(GameManager.SINGLE_PLAYER)
	GameManager.is_loaded_game = false
	GameManager.current_map_scene_path = MAP_PATH
	GameManager.Players[0] = {
		"name": "Test Player",
		"id": 1,
		"player_id": 0,
		"color": PlayerColorRegistry.options[0].id,
		"team": 0,
	}
	var game = load(MAP_PATH).instantiate()
	get_tree().root.add_child(game)
	get_tree().set_current_scene(game)
	# The state machine sets its starting state with call_deferred(), and vision/fog
	# set up over the first frames. Let that settle.
	await wait_physics_frames(2)
	return game

# Player 0's Player node. Works for a fresh game and a loaded one.
func _player() -> Node:
	return _game.player_map[0]

# Selects exactly these units, the way a plain box-drag does: clear the old selection
# first. The real game always selects before it commands, and set_movement_target()
# depends on that (it asks active_commander for a movement group).
func _select(units: Array) -> void:
	_player()._deselect_all()
	var paths: Array[NodePath] = []
	for unit in units:
		paths.append(unit.get_path())
	_player()._execute_box_selection(paths)

# Orders the current selection the same way Player does after a click. Every selected
# unit gets the same point (no formation offsets).
func _order(type: Command.Type, position: Vector2, target: Node = null, shift := false) -> void:
	var player = _player()
	var target_path := target.get_path() if target != null else NodePath()
	var command := Command.new(type, position, Time.get_ticks_msec(), target_path).to_dict()
	var offsets := []
	offsets.resize(player.selected.size())
	offsets.fill(Vector2.ZERO)
	if shift:
		player.issue_units_command([command], offsets, true)
	else:
		player.issue_units_command(command, offsets, false)

# The unit's index in the save's Units list (build_save_data() walks children in order).
func _unit_index(game: Node, unit: Node) -> int:
	return game.get_children().filter(func(c): return c.is_in_group("Unit")).find(unit)

# The unit at a save index (the inverse of _unit_index()).
func _unit_at(game: Node, index: int) -> Node:
	return game.get_children().filter(func(c): return c.is_in_group("Unit"))[index]
```

Then, in `test_save_load_round_trip.gd` (and the Level 3 file if you've made it):

- Change the first line to `extends "res://tests/helpers/TestGame.gd"`.
- Delete the copies of `MAP_PATH`, `_game`, `before_each`, `after_each`, `_start_test_game`,
  `_player`, `_select`, `_order`, `_unit_index`, `_unit_at`.
- Keep `EXPECTED_UNIT_COUNT` and `_save_load_save()`. Those are specific to that file.

One behaviour change: `_select()` now clears the old selection first. The existing tests each
select once in a fresh game, so they aren't affected. The follow test below needs it, because
it switches from the follower to the leader.

---

## Part 2: Likely bug: the shift-queue stalls after Stop or a stalled move

**What I think happens.** A shift-order only runs right away if the unit has no active command:

```gdscript
# process_command(), shift branch
command_queue.append(issued_command)
if active_command == null:
	_execute_command(command_queue.pop_front())
```

`active_command` only goes back to `null` in `_on_command_completed()`, and only when the queue
is empty. Three ways of ending a command never emit `command_completed`:

| How the command ends | Where | What's left behind |
|---|---|---|
| **Stop** | `_execute_command()`, `STOP` branch | `active_command` = the STOP dict, forever |
| **StopTimer** fires: the "close enough" stop when a unit bumps a squadmate that already arrived | `_on_StopTimer_timeout()` | `active_command` = the old MOVE dict. Any shift-queued waypoints after it never run. |
| **MovementCommandTimer** fires with an empty queue: the "stuck, no progress" give-up | `_on_MovementCommandTimer_timeout()`, last `else` | `active_command` = the old MOVE dict |

In all three cases the unit sits idle with a stale `active_command`. Every later shift-click
on it gets appended to the queue and never runs, until you give it a normal (non-shift) order.

**What you'd see in-game:**
- Select a group and move it. Some units stop by bumping arrived squadmates (StopTimer).
  Shift-click a waypoint: those units don't move, the rest do.
- Press Stop, then shift-click: the unit doesn't move.
- Shift-queue waypoints for a group: some units can stall at a middle waypoint and never
  continue.

That's the code's behaviour as I read it. I haven't seen it in-game. Have you ever noticed
units ignoring a shift-click? Either way, the BUG tests below will settle it. If they pass
before the fix, I've misread something.

**Fix, `src/units/UnitStateMachine.gd`.** Give "arrived" one shared code path, and make every
way of ending a command go through `command_completed`.

1. Pull the arrival logic out of the `MOVING` branch of `_get_transition()` into its own
   function:

```gdscript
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
```

and in `_get_transition()`'s `State.MOVING` branch, replace the arrival block with a call to
it:

```gdscript
			if enemy != null and parent.stats.can_attack:
				parent.targeting.set_target(enemy)
				_set_state(State.ENGAGING)
			elif parent.position.distance_to(parent.movement_target) < parent.target_max:
				_arrive()
```

2. `_on_StopTimer_timeout()`: "close enough" now counts as arriving:

```gdscript
func _on_StopTimer_timeout():
	if state == State.DYING:
		return
	if active_command_type == Commands.FOLLOW:
		# A follow never ends just because we stopped moving - IDLE restarts it.
		_set_state(State.IDLE)
		parent.movement_target = parent.position
		return
	_arrive()
```

This also fixes a quieter case: a patrolling unit stopped by a squadmate used to **end its
patrol** (the old code set `active_command_type = NONE`). Now it turns around, as if it had
reached the end.

3. `_on_MovementCommandTimer_timeout()`: when stuck, give up on this command and move on,
   whether or not something is queued. Replace the two non-follow branches with one:

```gdscript
			if abs(current_distance_to_target - parent.previous_distance_to_target) < parent.movement_threshold:
				if active_command_type == Commands.FOLLOW:
					# Stuck while following: pause, but keep following.
					_set_state(State.IDLE)
					parent.movement_target = parent.position
				else:
					# Stuck: give up on this command. command_completed starts the next
					# queued one, or clears active_command if there isn't one.
					_set_state(State.IDLE)
					parent.movement_target = parent.position
					active_command_type = Commands.NONE
					command_completed.emit()
```

(A stuck patrol still ends here, same as before. Stuck means it can't get there, so turning
around forever against a wall isn't better.)

4. `_execute_command()`, `STOP` branch: Stop means "no order at all", so nothing is active:

```gdscript
		Command.Type.STOP:
			active_command_type = Commands.NONE
			_set_state(State.IDLE)
			# Stop isn't an order that's "running", so don't leave it as the active
			# command, or a later shift-order would queue behind it forever.
			active_command = null
```

**Hold is your call.** `HOLD` also never completes, so shift-orders after Hold Position wait
forever. That might be what you want: Hold is a standing order, and in SC2, Hold plus shift-queue
behaves the same way as far as I remember. Check that before relying on it. No test pins Hold
either way. Add one once you decide.

After the fix, re-run the save/load tests too. `_arrive()` is used by every move, so they're a
good extra check.

---

## Part 3: `tests/integration/test_unit_commands.gd`

The positions used are open ground on SingleplayerTestMap that earlier tests already walk
through. The player's units are at x ≈ 30 to 110 and the enemies at x ≈ 443, and vision is
100 px, so nothing fights unless a test makes it. Physics is 30 ticks/s and units move at
100 px/s, which is about 3.3 px per tick.

```gdscript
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
	assert_false(_player().selected.has(unit), "deselected when it started dying")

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
```

### Notes on the tests

- **Why call `_on_StopTimer_timeout()` directly?** Getting StopTimer to fire naturally means
  arranging a squadmate to arrive first and get bumped. That's possible but timing-dependent.
  Calling the handler tests exactly the thing in question, "what happens when StopTimer
  fires", and makes it deterministic. The cost is that the test knows a private function name.
  That's fine for a test whose whole job is checking that handler.
- **The dying test calls `process_command()` directly** for the same reason: a dying unit is
  already out of `Player.selected`, so `_order()` can't reach it. Late RPCs are the real way an
  order reaches a dying unit.
- **Lambdas capture nodes here, and that's fine.** It's only a problem (the 3.6 failure) when a
  lambda runs after its node is freed. These lambdas only run during their own `wait_until`,
  while the unit is alive. The dying test finishes well within the 0.6 s death animation.
- **If a position-based test fails because a point is inside an obstacle,** move the point.
  The ones used here are in the open strip between the two armies that the earlier tests
  already walk through.

---

## Checklist

- [ ] Part 1: `tests/helpers/TestGame.gd`; switch `test_save_load_round_trip.gd` to extend it
- [ ] Run the suite: still green
- [ ] Part 3: add `test_unit_commands.gd`; run it. Expect **exactly** the three BUG tests to fail. If others fail, look at those first. If the BUG tests pass, tell me, because I've misread the code.
- [ ] Part 2: the four `UnitStateMachine.gd` changes; everything green, save/load tests included
- [x] Decide on Hold + shift-queue: **decided 2026-11-23. Hold holds forever, and later shift-orders wait (user error). A normal order replaces it.** Test: `test_hold_keeps_queued_commands_waiting`, written in Part 4.

---

## Part 4: Hold + shift-queue (decided 2026-11-23)

Decision: Hold is a standing order that never completes. Shift-orders issued after it wait forever, which is acceptable as user error. A normal order replaces it. No game code changes are needed, since this is what the code already does. Note that a Hold can't currently land in the middle of a shift-queue, because `_issue_hold_command()` always sends it as a normal (non-shift) order.

```gdscript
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
```
