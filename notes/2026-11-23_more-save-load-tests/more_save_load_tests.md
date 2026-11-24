# More Save/Load Round-Trip Tests (2026-11-23)

Follow-up to `notes/2026-10-25_save-load-tests/save_load_test_harness.md`. Covers:

1. Why the two integration tests failed (one real game bug, one test bug).
2. Two small changes to the test helpers that every new scenario depends on.
3. The remaining scenarios, written out in full.
4. Side findings (one more real bug, plus CI notes).
5. Level 3 (play forward after a load) and the determinism fixes it needs.

Suggested order: Part 1, then Part 2, run the suite (both existing tests should pass, apart from
the assertion flagged in Part 4a), then add the Part 3 scenarios one at a time.

---

## Part 1: Why the two tests failed

### 1a. `combo_time_left: 0.0 != 9.717463` is a real bug, not a test bug

Both tests failed on this, so it has nothing to do with units.

`ScoreManager._set_timer_from_load()` (and the copy in `ScoreHUD.gd`) does:

```gdscript
combo_timer.set_paused(true)
combo_timer.start(time_value)
```

In Godot, `Timer.start(time_sec)` only uses `time_sec` **if it's greater than 0**. `start(0)`
means "start with the existing `wait_time`", and `ComboTimer.wait_time` is `10.0` in
`ScoreManager.tscn`. A save made with no combo running stores `combo_time_left = 0.0`, so
loading it **starts a fresh 10-second combo window**. 9.717 is that timer after the first
frames ran.

Gameplay impact today is small. Ten seconds after any load, `_on_ComboTimer_timeout()` fires
with `combo = 0`, adds a bonus of 0, and resets the HUD timer. It's still wrong state, and it
would become visible the moment anything else hooks the timeout. `ScoreHUD.gd:104` has the same
bug with `ComboHUDTimer`, which is also `wait_time = 10.0`.

**Fix, `src/score_manager/ScoreManager.gd`:**

```gdscript
# Load the timer from a save file, but pause it so we have time to load everything else first.
func _set_timer_from_load(time_value):
	# Timer.start(0) doesn't mean "0 seconds left". It means "use wait_time" (10 s).
	# A save with no combo running stores 0, so leave the timer stopped.
	if time_value <= 0.0:
		combo_timer.stop()
		return
	combo_timer.set_paused(true)
	combo_timer.start(time_value)
```

**Fix, `ui/ScoreHUD.gd`:**

```gdscript
# Load the timer from a save file, but pause it so we have time to load everything else first.
func _set_timer_from_load(time_value):
	# Timer.start(0) doesn't mean "0 seconds left". It means "use wait_time" (10 s).
	# A save with no combo running stores 0, so leave the timer stopped.
	if time_value <= 0.0:
		combo_hud_timer.stop()
		return
	combo_hud_timer.set_paused(true)
	combo_hud_timer.start(time_value)
```

`resume_combo_timer()` / `resume_combo_hud_timer()` call `set_paused(false)` on a stopped timer
afterward. That's harmless, and the next `add_bounty()` starts it normally.

This is the save/load test doing its job: it caught a bug nobody had noticed.

### 1b. `get_movement_group` on Nil is a test bug

`Unit.set_movement_target()` calls `active_commander.get_movement_group()`. In the real game a
unit is always selected before it's commanded. Selecting sets `active_commander`
(`Player._execute_box_selection()`, `Player.gd:349`). The test's `_issue()` helper skipped
selection and went straight to `state_machine.process_command()`, so `active_commander` was
null.

The other two failures in that test are knock-on effects. The crash happened inside
`_execute_command()` before `_set_state(State.MOVING)`, so the unit never started moving
("precondition: still moving"). The combo failure is 1a.

The fix is to command units the way the player does: select them, then issue through the
Player. See Part 2.

---

## Part 2: Helper changes (do these before adding scenarios)

All of these are in `tests/integration/test_save_load_round_trip.gd`.

### 2a. Replace `_issue()` with `_select()` + `_order()`

Delete `_issue()` and add these three helpers:

```gdscript
# Player 0's Player node in the current game. Works for a fresh game and a loaded one,
# since both key player_map by player_id.
func _player() -> Node:
	return _game.player_map[0]

# Selects units the way a box-drag does. The real game always selects before it commands,
# and set_movement_target() depends on that (it asks active_commander for a movement group).
func _select(units: Array) -> void:
	var paths: Array[NodePath] = []
	for unit in units:
		paths.append(unit.get_path())
	_player()._execute_box_selection(paths)

# Orders the current selection the same way Player does after a click. Every selected unit
# gets the same point (no formation offsets), which is all these tests need.
func _order(type: Command.Type, position: Vector2, target: Node = null, shift := false) -> void:
	var player = _player()
	var target_path := target.get_path() if target != null else NodePath()
	var command := Command.new(type, position, Time.get_ticks_msec(), target_path).to_dict()
	var offsets := []
	offsets.resize(player.selected.size())
	offsets.fill(Vector2.ZERO)
	if shift:
		# The shift branch of issue_units_command() expects a list of commands.
		player.issue_units_command([command], offsets, true)
	else:
		player.issue_units_command(command, offsets, false)
```

Then add this next to `_unit_index()`:

```gdscript
# The unit at a save index (the inverse of _unit_index()). Loaded games add units in save
# order, so the same index finds "the same" unit before and after a load.
func _unit_at(game: Node, index: int) -> Node:
	return game.get_children().filter(func(c): return c.is_in_group("Unit"))[index]
```

### 2b. Freeze the world between snapshot A and snapshot B

Fixing 1b exposes a second problem. The mover keeps walking during the frames after the load.
`physics_ticks_per_second` is 30 and Lizardkin move at 100 px/s, so 2 physics frames is about
6.7 px. That's far past `POSITION_TOLERANCE = 0.01`. Worse, the load itself takes long enough
that the next frame can run several physics steps at once, so the drift isn't even consistent.
The idle test only passed because nothing was moving.

The fix is to pause the tree right after the load. This works because:

- `load_from_data()` returns after `BaseMap._ready()` has already paused and unpaused, and no
  frame runs between the return and our `paused = true`. Nothing moves.
- `call_deferred()` calls (the `load_state` → `_set_state()` path) still run while the tree is
  paused. Pause stops node processing, not the deferred-call queue.
- GUT's `wait_physics_frames()` listens to `SceneTree.physics_frame`, which still fires while
  paused. That's the `_on_tree_physics_frame` frame in your stack trace.
- Combo timers are nodes, so they freeze too. That gets rid of the timer drift as well.

Replace `_save_load_save()` with:

```gdscript
# Frees the current game, loads snapshot A into a fresh game, and returns snapshot B.
# Also points _game at the new game so after_each() frees it.
#
# The tree stays paused between the load and snapshot B. This test checks that the DATA
# survives, not what units do in the first frames afterward. Moving units would otherwise
# walk a few pixels and fail the position comparison. Deferred calls (load_state) still
# run while paused, so the loaded game is fully set up when we snapshot it.
func _save_load_save(snapshot_a: Dictionary) -> Dictionary:
	_game.queue_free()
	await get_tree().process_frame
	_game = SaveLoadManager.load_from_data(snapshot_a)   # deep-copies internally (Step 0 #3)
	get_tree().paused = true
	await wait_physics_frames(2)
	var snapshot_b := SaveLoadManager.build_save_data(_game)
	get_tree().paused = false
	return snapshot_b
```

After 1a, 2a and 2b, `test_round_trip_idle_units` should pass unchanged. Rewrite
`test_round_trip_mid_move` like this:

```gdscript
func test_round_trip_mid_move():
	_game = await _start_test_game()
	var mover = _game.get_node("lizardkin")
	_select([mover])
	_order(Command.Type.MOVE, Vector2(200, 100))
	await wait_physics_frames(20)   # ~0.67 s at 30 ticks/s: moving, not arrived (~180 px away)

	var before := SaveLoadManager.build_save_data(_game)
	var mover_index := _unit_index(_game, mover)
	assert_eq(before.Units[mover_index].state, UnitStateMachine.State.MOVING, "precondition: still moving")
	assert_true(before.Units[mover_index].selected, "precondition: mover is selected")

	var after := await _save_load_save(before)

	SaveCompare.assert_same(self, before, after)
	# movement_group isn't saved; it's supposed to be rebuilt for selected units on load.
	# See Part 4a. This assertion fails until that's fixed.
	var reloaded_mover = _unit_at(_game, mover_index)
	assert_true(reloaded_mover.movement_group.has(reloaded_mover.get_instance_id()),
		"selected mover's movement_group is rebuilt after load")
```

---

## Part 3: The remaining scenarios

Each one follows the same shape: set the game up, let it run until the interesting state
exists, **assert that it really exists** (the preconditions), round-trip, compare. The
preconditions matter. Without them, a scenario that never reached its interesting state passes
and proves nothing.

Unit layout on `SingleplayerTestMap`, by save index (scene child order):

| Index | Node           | Owner    | Position   |
|-------|----------------|----------|------------|
| 0–4   | `lizardkin`…`lizardkin5` | player 0 | x ≈ 30, y = 29…201 |
| 5–9   | `Lizardkin`…`Lizardkin5` | player 1 (no Player node, so no owner) | x ≈ 443, y = 31…208 |
| 10    | `Deathknight`  | player 0 | (107, 110) |
| 11    | `LizardkinScout` | player 0 | (110, 46) |

Vision range is 100 and the two sides are about 410 px apart, so nothing fights unless a
test makes it.

Tests that look up a unit by save index assert it first (`assert_eq(_unit_index(...), N)`).
If someone reorders the map later, the test then fails with a clear message instead of
quietly testing the wrong thing.

### 3.1 Patrol, on the return leg

`previous_movement_target` only matters once a patrol turns around, so wait for that.

```gdscript
func test_round_trip_patrol_return_leg():
	_game = await _start_test_game()
	var patroller = _game.get_node("lizardkin2")
	var start: Vector2 = patroller.position
	var far_end := Vector2(150, start.y)
	_select([patroller])
	_order(Command.Type.PATROL, far_end)

	# Wait for the turnaround: the patrol swaps movement_target and previous_movement_target.
	var turned := await wait_until(func(): return patroller.movement_target.distance_to(start) < 1.0, 5.0)
	assert_true(turned, "precondition: patrol turned around")
	await wait_physics_frames(3)   # a few steps into the return leg

	var before := SaveLoadManager.build_save_data(_game)
	var index := _unit_index(_game, patroller)
	assert_eq(before.Units[index].active_command_type, UnitStateMachine.Commands.PATROL, "precondition: patrolling")
	assert_almost_eq(before.Units[index].previous_movement_target, far_end, Vector2(1, 1),
		"precondition: previous_movement_target is the far end")

	var after := await _save_load_save(before)

	SaveCompare.assert_same(self, before, after)
```

### 3.2 Mid-fight: health, last attacker, attackers_count

Teleporting the attacker into range skips a 400 px walk and makes the test fast and
deterministic. Snapshot as soon as the first hit lands.

`attackers_count` isn't saved. The load rebuilds it through `targeting.set_target()`, so a
dictionary comparison can't see it. Check it on the live nodes instead, against snapshot B: the
reloaded target's count must equal the number of units in B whose `attack_target_index` points
at it. That catches a count that's too low (an attacker wasn't restored) and one that's too
high (`set_target()` ran twice).

```gdscript
func test_round_trip_mid_fight():
	_game = await _start_test_game()
	var attacker = _game.get_node("lizardkin")
	var target = _game.get_node("Lizardkin")
	var target_index := _unit_index(_game, target)
	assert_eq(target_index, 5, "map layout: Lizardkin is save index 5")

	attacker.position = target.position + Vector2(-18, 0)   # inside attack_range (20)
	_select([attacker])
	_order(Command.Type.ATTACK, target.position, target)

	var max_health: float = target.stats.max_health
	var got_hit := await wait_until(func(): return target.health_component.value < max_health, 3.0)
	assert_true(got_hit, "precondition: target took damage")

	var before := SaveLoadManager.build_save_data(_game)
	var attacker_index := _unit_index(_game, attacker)
	assert_eq(before.Units[attacker_index].attack_target_index, target_index, "precondition: attacker targets Lizardkin")
	assert_eq(before.Units[target_index].last_attacker_team, 0, "precondition: last_attacker_team set")

	var after := await _save_load_save(before)

	SaveCompare.assert_same(self, before, after)

	var reloaded_target = _unit_at(_game, target_index)
	var expected_attackers: int = after.Units.filter(func(u): return u.attack_target_index == target_index).size()
	assert_gt(expected_attackers, 0, "someone is still attacking after load")
	assert_eq(reloaded_target.targeting.attackers_count, expected_attackers,
		"attackers_count matches the units actually targeting it")
```

If this one turns out flaky, the likely cause is player 1's Lizardkin auto-engaging the
attacker and retargeting during the 2 frozen frames. With the freeze from 2b that shouldn't
happen, but that's where I'd look first.

### 3.3 Shift-queued ATTACK on a higher save index

This is the case `_resolve_command_target()` exists for: index 0 queues an attack on index 9.
When the load restores unit 0's queue, unit 9 doesn't exist yet. The active MOVE keeps the
ATTACK in the queue at snapshot time.

```gdscript
func test_round_trip_queued_attack_on_higher_index():
	_game = await _start_test_game()
	var attacker = _game.get_node("lizardkin")
	var target = _game.get_node("Lizardkin5")
	assert_eq(_unit_index(_game, attacker), 0, "map layout: lizardkin is save index 0")
	assert_eq(_unit_index(_game, target), 9, "map layout: Lizardkin5 is save index 9")

	_select([attacker])
	_order(Command.Type.MOVE, Vector2(100, 29), null, true)    # 70 px, ~21 frames
	_order(Command.Type.ATTACK, target.position, target, true)
	await wait_physics_frames(10)

	var before := SaveLoadManager.build_save_data(_game)
	var queue: Array = before.Units[0].command_queue
	assert_eq(queue.size(), 1, "precondition: ATTACK still queued")
	assert_eq(queue[0].type, Command.Type.ATTACK, "precondition: queued command is ATTACK")
	assert_eq(queue[0].target_index, 9, "precondition: saved as index 9")

	var after := await _save_load_save(before)

	SaveCompare.assert_same(self, before, after)
	# Live check: the queued command resolves to the reloaded Lizardkin5, not to nothing.
	var reloaded_attacker = _unit_at(_game, 0)
	var queued: Dictionary = reloaded_attacker.state_machine.command_queue[0]
	assert_eq(reloaded_attacker.get_node_or_null(queued.target_path), _unit_at(_game, 9),
		"queued ATTACK points at the reloaded target")
```

The full comparison would already catch a failed remap: B would save `target_index = -1`. The
live check makes the failure message obvious, and it checks the path the game actually uses.

An *active* ATTACK on a higher index is already covered by 3.2 (index 0 → index 5).

### 3.4 FOLLOW on a higher save index, active and queued

FOLLOW goes through the same remap as ATTACK. Follow your own units (index 10 and 11), since a
right-click on an enemy is an ATTACK.

```gdscript
func test_round_trip_active_follow_on_higher_index():
	_game = await _start_test_game()
	var follower = _game.get_node("lizardkin")
	var leader = _game.get_node("Deathknight")
	assert_eq(_unit_index(_game, leader), 10, "map layout: Deathknight is save index 10")

	_select([follower])
	_order(Command.Type.FOLLOW, leader.position, leader)
	await wait_physics_frames(10)   # leader is ~110 px away, so the follower is walking

	var before := SaveLoadManager.build_save_data(_game)
	assert_eq(before.Units[0].active_command_type, UnitStateMachine.Commands.FOLLOW, "precondition: following")
	assert_eq(before.Units[0].active_command.target_index, 10, "precondition: saved as index 10")

	var after := await _save_load_save(before)

	SaveCompare.assert_same(self, before, after)
	var reloaded_follower = _unit_at(_game, 0)
	assert_eq(reloaded_follower.get_node_or_null(reloaded_follower.state_machine.active_command.target_path),
		_unit_at(_game, 10), "active FOLLOW points at the reloaded Deathknight")

func test_round_trip_queued_follow_on_higher_index():
	_game = await _start_test_game()
	var follower = _game.get_node("lizardkin")
	var leader = _game.get_node("LizardkinScout")
	assert_eq(_unit_index(_game, leader), 11, "map layout: LizardkinScout is save index 11")

	_select([follower])
	_order(Command.Type.MOVE, Vector2(100, 29), null, true)
	_order(Command.Type.FOLLOW, leader.position, leader, true)
	await wait_physics_frames(10)

	var before := SaveLoadManager.build_save_data(_game)
	var queue: Array = before.Units[0].command_queue
	assert_eq(queue.size(), 1, "precondition: FOLLOW still queued")
	assert_eq(queue[0].type, Command.Type.FOLLOW, "precondition: queued command is FOLLOW")
	assert_eq(queue[0].target_index, 11, "precondition: saved as index 11")

	var after := await _save_load_save(before)

	SaveCompare.assert_same(self, before, after)
	var reloaded_follower = _unit_at(_game, 0)
	var queued: Dictionary = reloaded_follower.state_machine.command_queue[0]
	assert_eq(reloaded_follower.get_node_or_null(queued.target_path), _unit_at(_game, 11),
		"queued FOLLOW points at the reloaded scout")
```

### 3.5 Shift-queue stays on its own unit (regression test for Step 0 #5)

The shared-`command_queue` bug is fixed: `save_units()` now uses `duplicate(true)`. This test
keeps it fixed. It covers both halves of the old bug: queues leaking between units, and the
template growing across saves in one session.

```gdscript
func test_round_trip_shift_queue_stays_on_its_unit():
	_game = await _start_test_game()
	var busy = _game.get_node("lizardkin")
	var idle = _game.get_node("lizardkin2")
	_select([busy])
	_order(Command.Type.MOVE, Vector2(100, 29), null, true)
	_order(Command.Type.MOVE, Vector2(100, 100), null, true)
	_order(Command.Type.MOVE, Vector2(30, 100), null, true)
	await wait_physics_frames(5)

	var busy_index := _unit_index(_game, busy)
	var idle_index := _unit_index(_game, idle)
	var before := SaveLoadManager.build_save_data(_game)
	assert_eq(before.Units[busy_index].command_queue.size(), 2, "busy unit has 2 queued moves")
	assert_true(before.Units[idle_index].command_queue.is_empty(), "idle unit's queue is empty in A")

	# Saving again in the same session must not grow anything (the old template-growth bug).
	var before_again := SaveLoadManager.build_save_data(_game)
	assert_eq(before_again.Units[busy_index].command_queue.size(), 2, "second save didn't grow the queue")

	var after := await _save_load_save(before)

	SaveCompare.assert_same(self, before, after)
	assert_true(after.Units[idle_index].command_queue.is_empty(), "idle unit's queue is empty in B")
```

### 3.6 A dying unit, plus score and combo

One kill covers two items from the list: a unit in `DYING`, and score/combo surviving the load.
Credit team 0, then drop health to 0. On the next `_process`, `Unit.is_alive()` takes the real
death path: `set_dying_state` RPC, bounty, combo timer start.

`Death_Normal` is 0.6 s, which is 18 physics frames at 30 ticks/s, so the unit is still dying 3
frames later.

```gdscript
func test_round_trip_dying_unit_and_score():
	_game = await _start_test_game()
	var victim = _game.get_node("Lizardkin")
	var victim_index := _unit_index(_game, victim)
	var bounty: float = victim.stats.score_bounty   # read now; victim is freed later

	victim.set_last_attacker_team(0)
	victim.health_component.value = 0
	await wait_physics_frames(3)

	var before := SaveLoadManager.build_save_data(_game)
	assert_eq(before.Units[victim_index].state, UnitStateMachine.State.DYING, "precondition: victim is dying")
	assert_true(before.Units[victim_index].bounty_claimed, "precondition: bounty claimed")
	var score_before: Dictionary = before.GameManager.Teams[0].score_data
	assert_eq(score_before.score, bounty, "precondition: bounty paid once")
	assert_eq(score_before.combo, 1, "precondition: combo is 1")
	assert_gt(score_before.combo_time_left, 0.0, "precondition: combo timer running")

	var after := await _save_load_save(before)

	SaveCompare.assert_same(self, before, after)

	# The load must not pay the bounty again. If bounty_claimed weren't saved, the reloaded
	# unit (health 0) would run the death path a second time and double the score.
	await wait_physics_frames(5)
	assert_eq(GameManager.Teams[0].score_manager.score, bounty, "bounty not paid twice after load")

	# A unit loaded as DYING must actually finish dying, not stand around at 0 HP.
	# Capture the instance ID, not the node. A lambda that captures a node errors once that
	# node is freed ("Lambda capture at index 0 was freed"), and GUT counts that engine
	# error as a failure. Here, the node getting freed is exactly what we're waiting for.
	var victim_id: int = _unit_at(_game, victim_index).get_instance_id()
	var freed := await wait_until(func(): return not is_instance_id_valid(victim_id), 2.0)
	assert_true(freed, "reloaded dying unit plays its death animation and is freed")
```

Optional: kill a second enemy the same way before the snapshot to get `combo = 2`. That's the
point where the HUD shows the combo bar, which is the state players would actually notice.

### 3.7 Fog: explored cells survive

`explored_cells` is already part of every comparison (it's in `GameManager.Teams[0]`). This test
makes sure there's something interesting in it: cells explored **after** the game started,
not just the starting vision.

```gdscript
func test_round_trip_explored_cells():
	_game = await _start_test_game()
	var scout = _game.get_node("LizardkinScout")
	var explored_at_start: int = _player().fog_of_war.explored_cells.size()
	_select([scout])
	_order(Command.Type.MOVE, Vector2(300, 250))

	var explored_more := await wait_until(
		func(): return _player().fog_of_war.explored_cells.size() > explored_at_start, 3.0)
	assert_true(explored_more, "precondition: scout explored new cells")

	var before := SaveLoadManager.build_save_data(_game)
	assert_gt(before.GameManager.Teams[0].explored_cells.size(), explored_at_start,
		"precondition: snapshot A has the newly explored cells")

	var after := await _save_load_save(before)

	SaveCompare.assert_same(self, before, after)
```

Snapshot B reads the live `fog_of_war.explored_cells` of the reloaded Player, so the comparison
already checks the restored fog. No separate live check is needed.

While you're here, add one line to `test_round_trip_idle_units`'s sanity checks, so an empty
fog save can't pass by accident:

```gdscript
	assert_gt(before.GameManager.Teams[0].explored_cells.size(), 0, "starting vision explored some cells")
```

---

## Part 4: Side findings

### 4a. Real bug: `movement_group` is never rebuilt on load

`test_unit_fields_are_saved.gd` says `movement_group` is "rebuilt for selected units by
BaseMap._set_movement_groups()". On a load that isn't true:

1. `load_from_data()` adds `base_map` to the root (`SaveLoadManager.gd`, the
   `get_tree().root.add_child(base_map)` line). That runs `BaseMap._ready()`, which calls
   `_set_movement_groups()`.
2. The units haven't been added yet; the unit loop comes **after** that line. The player has
   nothing selected, so `_set_movement_groups()` does nothing.
3. At the end, `instantiate_units()` restores selection (`_set_unit_selection()`) but never
   calls `_set_movement_groups()`.

Result: units that were selected and moving together come back with `movement_group = {}`. In
`Unit.gd`'s arrival check, `movement_group.has(collider...)` is then always false. Units in a
group move no longer stop when a groupmate reaches the point. Each one keeps pushing toward
the exact spot until its timers give up, so you'd see more jostling at the destination right
after a load. It doesn't crash, because the default is `{}`, not null.

**Fix, `maps/templates/BaseMap.gd`:**

```gdscript
# This should only be called when we load a game.
func instantiate_units():
	for child in get_children():
		if is_instance_of(child, Unit):
			set_unit_owner(child)
			_set_unit_selection(child)
	# _ready() already called this, but on a load the units didn't exist yet.
	_set_movement_groups()
```

The last assertion in the rewritten `test_round_trip_mid_move` (Part 2b) fails until this lands.
That's on purpose: it's the regression test. One limit: units that were moving but **not**
selected at save time still come back with an empty group, because the group is rebuilt from
selection, not saved. That matches how it worked before the save, since a deselected squad
keeps its old snapshot, so it's not worth chasing now.

### 4b. Combo time drifts slightly on every load (not worth fixing)

`BaseMap._ready()` calls `GameManager.resume_all_combo_timers()` **before** `load_from_data()`
adds the units, for the same reason as 4a. Loading the units makes that frame long, so the
first frame after a load advances the combo timer by the whole load time. That's about 0.3 s in
your run (10 → 9.717). Moving the resume call later wouldn't help, because the next frame's
delta still includes the load time. The test freeze in 2b hides it from the comparison. It's
real but negligible, so I'm only writing it down.

### 4c. CI

- **Only 8 tests ran in the GitHub run.** That run was on commit `ebd13ac`, from before the
  integration tests and `test_unit_fields_are_saved.gd` existed. Your next push runs all of
  them headless on Linux, and it will be red until 1a (and 4a, for the mid-move assertion) are
  fixed. That's the point of having CI.
- **The four `Unrecognized UID` errors in the import step are harmless.** They're the autoloads
  in `project.godot` (MapRegistry, PlayerColorRegistry, Utility, MouseCursor). Godot references
  them by UID before its first file scan has built the UID cache, and a fresh checkout has no
  `.godot/` folder. Godot falls back to the paths. You can ignore them.
- Integration tests are slower than the unit tests (several seconds each, because of the
  `wait_until`s). That's fine for now. If CI time ever matters, put them in their own job.

---

## Part 5: Level 3 (play forward after a load) and determinism

Added 2026-11-23. This replaces the "Level 3" paragraph in `save_load_test_harness.md`.

### 5.0 Two different goals called "determinism"

The old note blamed the vision `randf()` for Level 3 being flaky. That's half right. There are
really two separate goals:

1. **Repeatable:** the same starting state always produces the same result, every run, on
   every machine. Without this, a test is **flaky**: it passes on Tuesday and fails on
   Wednesday with no code change. That's the dangerous kind, because you learn to ignore red.
2. **Identical continuation:** the loaded world plays out exactly like the original would have.
   That needs every bit of transient state saved: animation positions, timer time left, scan
   phases, steering state. If it's missing, the outcome is **consistently different**. The test
   then fails the same way every run, so it's honest, and you write scenarios whose outcomes
   don't depend on sub-second timing.

Goal 1 is cheap and also fixes real multiplayer drift. Goal 2 is expensive and not worth it for
single-player saves. **The plan: get goal 1, design the Level 3 scenarios around not having
goal 2.**

### 5.1 What breaks goal 1 today

| # | Source | Where | Why it's not repeatable |
|---|---|---|---|
| A | Vision scan stagger | `VisionComponent.initialize()`: `_scan_cooldown = randf() * SCAN_INTERVAL` | Each unit notices enemies on a random tick. That changes who auto-acquires whom. |
| B | Sidestep tie-break | `Unit._less_crowded_side()`: `randf() < 0.5` | Melee units blocked in a crowd pick a random side. |
| C | Attack/death timing | `AnimationPlayer` on all 4 unit scenes uses the default **Idle** callback mode | Damage lands from a method track in the attack animation, and that animation advances on **render** frames. Render frame timing varies run to run, and between machines, so a hit can land a physics tick earlier or later. |
| D | Movement timers | `StopTimer`, `MovementCommandTimer` on all 4 unit scenes, default **Idle** process callback | Same as C: "gave up on the move" happens on a render frame, not a physics tick. |

The state machine, vision scans and movement all run in `_physics_process` at a fixed 1/30 s,
so they're repeatable on their own. A to D are what break that.

**C and D also touch multiplayer, but only a little.** Damage is applied only on the host, and every unit's `MultiplayerSynchronizer` replicates position from the host. So peers at different frame rates don't end up with different health or positions. What differs is client-side presentation (when a swing plays) and short-lived client-side state decisions. I added a line to `notes_multiplayer.md` Issue 3. The tests are the real reason to do C and D.

### 5.2 Fixes (cheap; do them in this order)

**A. `src/components/VisionComponent.gd`, in `initialize()`.** Use the same trick
`Unit.reset_chase()` already uses for `_chase_repath_phase`:

```gdscript
	# Stagger units so they don't all scan on the same physics tick. Derived from the
	# unit's name instead of randf(), so every peer, and every run, gets the same phase.
	# See notes_multiplayer.md Issue 3.
	_scan_cooldown = float(hash(String(unit.name)) % 1000) / 1000.0 * SCAN_INTERVAL
```

`initialize()` runs from `Unit._ready()`, so `unit.name` is already final for map units. For
loaded units it depends on fix E.

**B. `src/units/Unit.gd`, in `_less_crowded_side()`.** Replace the `randf()` tie-break:

```gdscript
	if balance == 0:
		# Deterministic tie-break (see notes_multiplayer.md Issue 3): about half the
		# units go each way, decided by name, the same on every peer.
		return 1.0 if hash(String(name)) % 2 == 0 else -1.0
	return -1.0 if balance > 0 else 1.0
```

**C. Animation on physics ticks: editor change, all four unit scenes.** In `Unit.tscn`,
`Lizardkin.tscn`, `LizardkinScout.tscn` and `Deathknight.tscn`, select `AnimationPlayer` →
Inspector → Playback Options → **Callback Mode Process: Physics**. Animations then advance in
fixed 1/30 s steps. With 30 ticks/s the animation updates 30 times a second, which is fine for
pixel-art frame animation. If anything looks choppier, check that first.

**D. Timers on physics ticks: editor change, same four scenes.** Select `StopTimer` and
`MovementCommandTimer` → Inspector → **Process Callback: Physics**.

**E. Restore unit names on load: `src/globals/SaveLoadManager.gd`.** Loaded units currently get
auto-generated names: the unit loop never sets one, so the second "Lizardkin" becomes something
like `@CharacterBody2D@…`. Every name-hash stagger (A, B, and the existing chase phase) is
therefore different in a loaded world than in the original. Saving the name fixes that, and as
a bonus NodePaths are the same before and after a load, which makes debugging easier.

In the `unit_data` template, add:

```gdscript
	"name": "",
```

In `save_units()`, next to the other copies:

```gdscript
		unit_data_copy.name = String(unit.name)
```

In `load_from_data()`'s unit loop, **before** `base_map.add_child(unit_object)`. It has to be
before, because `_ready()` (and so the vision stagger) runs inside `add_child()`:

```gdscript
		var UnitScene = load(unit.unit_file_location)
		var unit_object = UnitScene.instantiate()
		# Restore the name so name-based staggers (vision, chase) match the original.
		# Old saves don't have one, so fall back to Godot's auto-name.
		if unit.get("name", "") != "":
			unit_object.name = unit.name
		unit_object.add_to_group("Unit")
```

Free test coverage: `name` is now in the save dict, so every round-trip test checks it.
`test_unit_fields_are_saved.gd` doesn't need changes, because `name` is a Node property, not a
`Unit.gd` var.

One caveat: units created by `UnitSpawner` get auto-generated `@…@` names, and Godot strips `@`
from names you assign. Spawned units will come back with a sanitized, slightly different name.
That's harmless for single player. For multiplayer, spawned units need explicit identical names
on every peer anyway, since ATTACK/FOLLOW commands send NodePaths. That's a separate item for
the multiplayer work, not for this.

### 5.3 What's left for goal 2, and why it's OK to leave

After A to E, these still differ between "the original kept going" and "the loaded world":

- **Animation position:** a unit mid-swing restarts its attack animation on load, so its next hit lands up to 0.6 s later.
- **Timer time left:** `StopTimer` and `MovementCommandTimer` restart.
- **Phases:** the vision scan phase and chase re-path cooldown start fresh instead of continuing.
- **Steering state:** `_sidestep_*` and `_blocked_time`.

All of these are sub-second timing shifts. They're repeatable (same save, same result, every
time). They only change the outcome when an outcome is decided by a fraction of a second, like
an even fight. Level 3 avoids those on purpose: a close fight tests timing luck, not save/load.

Saving all of these would mean ~10 more fields plus `AnimationPlayer.seek()` on load, for a
single-player feature where nobody would notice. Not worth it. Revisit only if you ever add
replays or lockstep multiplayer, where it matters.

### 5.4 The Level 3 tests

New file: `tests/integration/test_save_load_play_forward.gd`. Each test plays a scenario to its
end **twice, one after the other**: once in the original world, once in a world loaded from a
snapshot taken partway through. Then it compares the summaries.

Why sequential and not side by side: both worlds would share one physics space, so units from
the two worlds would collide and see each other. `GameManager` is global as well.

```gdscript
extends GutTest

# Level 3: play a scenario to its end in the original world, then again in a world loaded
# from a snapshot taken partway through, and compare OUTCOMES (who's alive, what they're
# doing, score). Scenarios are deliberately lopsided: an even fight tests timing luck,
# not save/load. See notes/2026-11-23_more-save-load-tests Part 5.

const MAP_PATH := "res://maps/SingleplayerTestMap/SingleplayerTestMap.tscn"
# A clear spot away from both armies (vision range is 100). Move it if the tilemap ever
# puts an obstacle here.
const ARENA := Vector2(250, 120)

var _game: Node = null

func before_each():
	GameManager.clear_data()
	GameManager.is_loaded_game = false
	SaveLoadManager._clear_contents_to_save()

func after_each():
	if is_instance_valid(_game):
		_game.queue_free()
	_game = null
	GameManager.clear_data()
	get_tree().paused = false
	await get_tree().process_frame


# ---------------------------------------------------------------------------
# Scenarios
# ---------------------------------------------------------------------------

# Three of ours vs one isolated enemy, snapshot after the first hit.
func test_play_forward_lopsided_fight():
	_game = await _start_test_game()
	var victim = _game.get_node("Lizardkin")
	var attackers = [_game.get_node("lizardkin"), _game.get_node("lizardkin2"), _game.get_node("lizardkin3")]
	victim.position = ARENA
	for i in attackers.size():
		attackers[i].position = ARENA + Vector2(-18, (i - 1) * 14)
	var victim_index := _unit_index(_game, victim)

	_select(attackers)
	_order(Command.Type.ATTACK, victim.position, victim)
	var victim_id: int = victim.get_instance_id()
	var max_health: float = victim.stats.max_health
	assert_true(await wait_until(func(): return instance_from_id(victim_id).health_component.value < max_health, 3.0),
		"precondition: first hit landed")

	var snapshot := SaveLoadManager.build_save_data(_game)
	var victim_dead := func(ids: Array) -> bool: return not _is_alive(ids[victim_index])

	var original := await _play_out(victim_dead, 10.0)
	var loaded := await _load_and_play_out(snapshot, victim_dead, 10.0)

	assert_true(original.finished, "original world: victim died")
	assert_true(loaded.finished, "loaded world: victim died")
	assert_eq(loaded.alive, original.alive, "same units alive")
	assert_eq(loaded.states, original.states, "same end states")
	assert_eq(loaded.score, original.score, "same score")

# A shift-queued chain that ends in an attack, snapshot partway through the chain.
func test_play_forward_command_chain_completes():
	_game = await _start_test_game()
	var runner = _game.get_node("lizardkin")
	var victim = _game.get_node("Lizardkin")
	victim.position = ARENA
	var runner_index := _unit_index(_game, runner)
	var victim_index := _unit_index(_game, victim)

	_select([runner])
	_order(Command.Type.MOVE, Vector2(100, 29), null, true)
	_order(Command.Type.MOVE, Vector2(150, 120), null, true)
	_order(Command.Type.ATTACK, victim.position, victim, true)
	await wait_physics_frames(10)   # still on the first MOVE

	var snapshot := SaveLoadManager.build_save_data(_game)
	assert_eq(snapshot.Units[runner_index].command_queue.size(), 2, "precondition: 2 commands still queued")
	var chain_done := func(ids: Array) -> bool: return not _is_alive(ids[victim_index])

	var original := await _play_out(chain_done, 15.0)
	var loaded := await _load_and_play_out(snapshot, chain_done, 15.0)

	assert_true(original.finished, "original world: chain finished")
	assert_true(loaded.finished, "loaded world: chain finished")
	assert_eq(loaded.alive, original.alive, "same units alive")
	assert_eq(loaded.queue_sizes, original.queue_sizes, "same queues (all empty)")
	assert_eq(loaded.score, original.score, "same score")


# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

# Plays the current world until done(ids) is true or timeout, waits for things to settle,
# and summarizes it. ids are instance IDs in save order: IDs, not nodes, because units die
# and get freed mid-scenario (see the lambda note in Part 3.6).
func _play_out(done: Callable, timeout: float) -> Dictionary:
	var ids := _unit_ids()
	var finished: bool = await wait_until(func(): return done.call(ids), timeout)
	await wait_physics_frames(30)   # 1 s: let attack/death animations finish, units go idle
	var alive := ids.map(func(id): return _is_alive(id))
	return {
		"finished": finished,
		"alive": alive,
		"states": ids.map(func(id): return instance_from_id(id).state_machine.state if _is_alive(id) else -1),
		"queue_sizes": ids.map(func(id): return instance_from_id(id).state_machine.command_queue.size() if _is_alive(id) else -1),
		"score": GameManager.Teams[0].score_manager.score,
	}

func _load_and_play_out(snapshot: Dictionary, done: Callable, timeout: float) -> Dictionary:
	_game.queue_free()
	await get_tree().process_frame
	_game = SaveLoadManager.load_from_data(snapshot)
	return await _play_out(done, timeout)

func _unit_ids() -> Array:
	return _game.get_children().filter(func(c): return c.is_in_group("Unit")).map(func(u): return u.get_instance_id())

func _is_alive(id: int) -> bool:
	return is_instance_id_valid(id) and not instance_from_id(id).is_dying()
```

Plus copies of `_start_test_game()`, `_player()`, `_select()`, `_order()` and `_unit_index()`
from `test_save_load_round_trip.gd`. Two files now share five helpers, so move them into
`tests/helpers/TestGame.gd`, the same way `SaveCompare.gd` is shared, rather than
copy-pasting. They use `get_tree()` and `wait_physics_frames()`, so either pass the test in
(`TestGame.start(self)`) or make a base class (`extends GutTest`, and both test files
`extends "res://tests/helpers/TestGame.gd"`). I'd go with the base class: less plumbing, and
GUT supports it.

Why `states` is only compared in the fight test: in the chain test the runner stays in its
last state (IDLE after the kill) in both worlds anyway, so `queue_sizes` and `alive` say what
matters. Add it if you like.

### 5.5 Proving it isn't flaky before it goes in CI

Before trusting a Level 3 test, run it **20 times in a row** locally. On Windows (cmder):

```
for /L %i in (1,1,20) do godot --headless -s addons/gut/gut_cmdln.gd -gdir= -gtest=res://tests/integration/test_save_load_play_forward.gd
```

It should be all pass or all fail, never mixed. A mixed result means something from 5.1 is
still unfixed, or a new source of randomness slipped in. Run it once **before** fixes A to D as
well, to see the flakiness for yourself. That's the before/after for why the fixes matter.

### 5.6 Order of work

1. Get the current suite green (the Part 3.6 lambda fix).
2. Fixes A, B (code) and C, D (editor), then E (save the name). Run the whole suite: the
   round-trip tests should still pass, now including `name`.
3. Move the shared helpers into `tests/helpers/TestGame.gd`.
4. Add `test_save_load_play_forward.gd`, run it 20×, then push.

---

## Checklist

- [ ] 1a: fix `_set_timer_from_load()` in `ScoreManager.gd` and `ScoreHUD.gd`
- [ ] 2a: replace `_issue()` with `_player()` / `_select()` / `_order()`; add `_unit_at()`
- [ ] 2b: freeze the tree in `_save_load_save()`
- [ ] Rewrite `test_round_trip_mid_move`; run the suite (expect only the movement_group assertion to fail)
- [ ] 4a: call `_set_movement_groups()` in `instantiate_units()` (this makes the `NOT_SAVED` comment for `movement_group` true)
- [ ] 3.1–3.7, one at a time, running the suite after each
- [ ] Push and confirm CI runs all of them
- [ ] Part 3.6: capture the instance ID in the `wait_until` lambda
- [ ] Part 5: determinism fixes A–E, shared `TestGame.gd` helpers, Level 3 tests (run 20× before pushing)
