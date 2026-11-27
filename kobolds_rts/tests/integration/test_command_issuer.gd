extends "res://tests/helpers/TestGame.gd"

# CommandIssuer.apply_command(): the RPC every peer runs. Called directly (no .rpc),
# which is what the local peer does through call_local.

const TARGET := Vector2(150, 150)

func _issuer() -> CommandIssuer:
	return _player().command_issuer

func _paths(units: Array) -> Array[NodePath]:
	var paths: Array[NodePath] = []
	paths.assign(units.map(func(u): return u.get_path()))
	return paths

func _move() -> Dictionary:
	return Command.new(Command.Type.MOVE, TARGET, Time.get_ticks_msec()).to_dict()

func test_offsets_follow_their_unit():
	_game = await _start_test_game()
	var units = [_game.get_node("lizardkin"), _game.get_node("lizardkin2"), _game.get_node("lizardkin3")]
	var offsets = [Vector2.ZERO, Vector2(20, 0), Vector2(40, 0)]
	_issuer().apply_command(_paths(units), _move(), offsets, false)
	for i in units.size():
		assert_almost_eq(units[i].movement_target, TARGET + offsets[i], Vector2(0.1, 0.1), "unit %d" % i)

# The Part 2 #6 bug: a unit dies between the click and the RPC landing. The old code looped
# over each peer's own selection, so offsets shifted onto the wrong units.
func test_dead_unit_does_not_shift_offsets():
	_game = await _start_test_game()
	var units = [_game.get_node("lizardkin"), _game.get_node("lizardkin2"), _game.get_node("lizardkin3")]
	var paths := _paths(units)   # built before the death, like a command already in flight
	var offsets = [Vector2.ZERO, Vector2(20, 0), Vector2(40, 0)]

	units[0].health_component.value = 0
	assert_true(await wait_until(func(): return units[0].is_dying(), 1.0), "precondition: dying")

	_issuer().apply_command(paths, _move(), offsets, false)
	assert_almost_eq(units[1].movement_target, TARGET + offsets[1], Vector2(0.1, 0.1), "unit 1 keeps its own offset")
	assert_almost_eq(units[2].movement_target, TARGET + offsets[2], Vector2(0.1, 0.1), "unit 2 keeps its own offset")
	assert_eq(units[0].state_machine.state, UnitStateMachine.State.DYING, "dying unit ignored")

func test_freed_unit_path_is_skipped():
	_game = await _start_test_game()
	var gone = _game.get_node("lizardkin")
	var alive = _game.get_node("lizardkin2")
	var paths := _paths([gone, alive])
	gone.queue_free()
	await wait_process_frames(2)
	_issuer().apply_command(paths, _move(), [Vector2.ZERO, Vector2(20, 0)], false)
	assert_almost_eq(alive.movement_target, TARGET + Vector2(20, 0), Vector2(0.1, 0.1))

func test_cannot_order_units_you_dont_command():
	_game = await _start_test_game()
	var enemy = _game.get_node("Lizardkin")
	var before: Vector2 = enemy.movement_target
	_issuer().apply_command(_paths([enemy]), _move(), [Vector2.ZERO], false)
	assert_eq(enemy.movement_target, before, "player 0 can't move player 1's unit")

func test_works_without_a_selection():
	# Selection is local now. On other peers this Player's selection is empty,
	# so apply_command must rely only on the paths it's given.
	_game = await _start_test_game()
	var unit = _game.get_node("lizardkin")
	_player().player_selection.clear()
	_issuer().apply_command(_paths([unit]), _move(), [Vector2.ZERO], false)
	assert_almost_eq(unit.movement_target, TARGET, Vector2(0.1, 0.1))

func test_one_movement_group_per_order():
	_game = await _start_test_game()
	var a = _game.get_node("lizardkin")
	var b = _game.get_node("lizardkin2")
	var c = _game.get_node("lizardkin3")
	_issuer().apply_command(_paths([a, b]), _move(), [Vector2.ZERO, Vector2(20, 0)], false)
	assert_same(a.movement_group, b.movement_group, "units in one order share a group")
	assert_true(a.movement_group.has(b.get_instance_id()))
	assert_false(a.movement_group.has(c.get_instance_id()))

	var first_group = a.movement_group
	_issuer().apply_command(_paths([b, c]), _move(), [Vector2.ZERO, Vector2(20, 0)], false)
	assert_same(a.movement_group, first_group, "a keeps the squad it was ordered with")
	assert_false(first_group.has(c.get_instance_id()), "the old group isn't mutated")

func test_shift_order_queues_every_waypoint():
	_game = await _start_test_game()
	var unit = _game.get_node("lizardkin")
	var waypoints := [
		Command.new(Command.Type.MOVE, Vector2(150, 201), 0).to_dict(),
		Command.new(Command.Type.MOVE, Vector2(200, 160), 0).to_dict(),
	]
	_issuer().apply_command(_paths([unit]), waypoints, [Vector2.ZERO], true)
	assert_eq(unit.state_machine.command_queue.size(), 1, "first runs now, second waits")

func test_send_flushes_on_physics_tick():
	# The full local path: send() → _physics_process() → apply_command.rpc() (call_local).
	_game = await _start_test_game()
	var units = [_game.get_node("lizardkin"), _game.get_node("lizardkin2")]
	_select(units)
	_issuer().send(_move(), false)
	await wait_physics_frames(2)
	for unit in units:
		assert_eq(unit.state_machine.state, UnitStateMachine.State.MOVING, "%s moving" % unit.name)

func test_send_with_empty_selection_is_dropped():
	_game = await _start_test_game()
	_player().player_selection.clear()
	_issuer().send(_move(), false)
	await wait_physics_frames(2)
	assert_true(_issuer()._outgoing.is_empty(), "order consumed, nothing to apply it to")
