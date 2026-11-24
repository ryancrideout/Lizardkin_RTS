extends "res://tests/helpers/TestGame.gd"

# Level 3: play a scenario to its end in the original world, then again in a world loaded
# from a snapshot taken partway through, and compare OUTCOMES (who's alive, what they're
# doing, score). Scenarios are deliberately lopsided: an even fight tests timing luck,
# not save/load. See notes/2026-11-23_more-save-load-tests Part 5.

# A clear spot away from both armies (vision range is 100). Move it if the tilemap ever
# puts an obstacle here.
const ARENA := Vector2(250, 120)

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
