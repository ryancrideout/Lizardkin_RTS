extends GutTest

const MAP_PATH := "res://maps/SingleplayerTestMap/SingleplayerTestMap.tscn"
const EXPECTED_UNIT_COUNT := 12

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


# ---------------------------------------------------------------------------
# Scenarios
# ---------------------------------------------------------------------------

func test_round_trip_idle_units():
	_game = await _start_test_game()

	var before := SaveLoadManager.build_save_data(_game)

	# Sanity checks on snapshot A. Without these, a bug that saves NOTHING would pass,
	# because an empty save equals an empty save.
	assert_eq(before.Units.size(), EXPECTED_UNIT_COUNT, "unit count in snapshot A")
	assert_eq(before.Players.size(), 1, "player count in snapshot A")
	# This test is about idle units. If units start fighting on their own before the
	# snapshot, the setup is wrong (not save/load), so say so clearly.
	for unit in before.Units:
		assert_eq(unit.state, UnitStateMachine.State.IDLE, "every unit should be idle in snapshot A")
	assert_gt(before.GameManager.Teams[0].explored_cells.size(), 0, "starting vision explored some cells")
	var after := await _save_load_save(before)

	SaveCompare.assert_same(self, before, after)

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

func test_round_trip_patrol_return_leg():
	_game = await _start_test_game()
	var patroller = _game.get_node("lizardkin2")
	var start: Vector2 = patroller.position
	var far_end := Vector2(150, start.y)
	_select([patroller])
	_order(Command.Type.PATROL, far_end)

	# Wait for the turnaround: the patrol swaps movement_target and previous_movement_target.
	var turned
	turned = await wait_until(func(): return patroller.movement_target.distance_to(start) < 1.0, 5.0)
	assert_true(turned, "precondition: patrol turned around")
	await wait_physics_frames(3)   # a few steps into the return leg

	var before := SaveLoadManager.build_save_data(_game)
	var index := _unit_index(_game, patroller)
	assert_eq(before.Units[index].active_command_type, UnitStateMachine.Commands.PATROL, "precondition: patrolling")
	assert_almost_eq(before.Units[index].previous_movement_target, far_end, Vector2(1, 1),
		"precondition: previous_movement_target is the far end")

	var after := await _save_load_save(before)

	SaveCompare.assert_same(self, before, after)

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
	var got_hit
	got_hit = await wait_until(func(): return target.health_component.value < max_health, 3.0)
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
	var reloaded_victim = _unit_at(_game, victim_index)
	var freed
	freed = await wait_until(func(): return not is_instance_valid(reloaded_victim), 2.0)
	assert_true(freed, "reloaded dying unit plays its death animation and is freed")

func test_round_trip_explored_cells():
	_game = await _start_test_game()
	var scout = _game.get_node("LizardkinScout")
	var explored_at_start: int = _player().fog_of_war.explored_cells.size()
	_select([scout])
	_order(Command.Type.MOVE, Vector2(300, 250))
	var explored_more
	explored_more = await wait_until(
		func(): return _player().fog_of_war.explored_cells.size() > explored_at_start, 3.0)
	assert_true(explored_more, "precondition: scout explored new cells")

	var before := SaveLoadManager.build_save_data(_game)
	assert_gt(before.GameManager.Teams[0].explored_cells.size(), explored_at_start,
		"precondition: snapshot A has the newly explored cells")

	var after := await _save_load_save(before)

	SaveCompare.assert_same(self, before, after)

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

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
	get_tree().root.add_child(game)       # BaseMap._ready() runs here: players, teams, owners
	get_tree().set_current_scene(game)
	# The state machine sets its starting state with call_deferred(), and vision/fog
	# set up over the first frames. Let that settle before anyone snapshots.
	await wait_physics_frames(2)
	return game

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

# The unit's index in the save's Units list (build_save_data() walks the game's children in order).
func _unit_index(game: Node, unit: Node) -> int:
	return game.get_children().filter(func(c): return c.is_in_group("Unit")).find(unit)

# The unit at a save index (the inverse of _unit_index()). Loaded games add units in save
# order, so the same index finds "the same" unit before and after a load.
func _unit_at(game: Node, index: int) -> Node:
	return game.get_children().filter(func(c): return c.is_in_group("Unit"))[index]
