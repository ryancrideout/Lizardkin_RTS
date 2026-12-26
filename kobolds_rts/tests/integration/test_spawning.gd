extends "res://tests/helpers/TestGame.gd"

const LIZARDKIN := preload("res://src/units/lizardkin/Lizardkin.tscn")

func _spawner() -> MapSpawner:
	return _game.get_node("MapSpawner")

func _spawn(count: int, player_id: int, order := {}, rescuable := false) -> Array[String]:
	var positions: Array[Vector2] = []
	for i in count:
		positions.append(Vector2(200 + i * 24, 200))
	return _spawner().spawn_group({LIZARDKIN: count}, positions, player_id, order, rescuable)

func test_every_map_has_a_spawner():
	_game = await _start_test_game()
	assert_not_null(_game.get_node_or_null("MapSpawner"))

func test_spawned_units_are_children_of_the_map():
	_game = await _start_test_game()
	watch_signals(_spawner())
	var names := _spawn(2, GameManager.NEUTRAL_PLAYER_ID)
	assert_eq(_game.get_node(names[0]).get_parent(), _game)
	assert_null(_spawner().get_node_or_null(names[0]))
	assert_signal_emitted(_spawner(), "units_spawned")

func test_names_are_unique_and_in_order():
	_game = await _start_test_game()
	var first := _spawn(2, GameManager.NEUTRAL_PLAYER_ID)
	var second := _spawn(1, GameManager.NEUTRAL_PLAYER_ID)
	assert_eq(first, ["Spawn_1", "Spawn_2"] as Array[String])
	assert_eq(second, ["Spawn_3"] as Array[String])
	assert_not_null(_game.get_node_or_null("Spawn_3"))

func test_neutral_spawn_has_no_owner():
	_game = await _start_test_game()
	var names := _spawn(1, GameManager.NEUTRAL_PLAYER_ID)
	var unit: Unit = _game.get_node(names[0])
	assert_null(unit.unit_owner)
	assert_true(unit.valid_commanders.is_empty())
	assert_true(unit.is_in_group("Unit"))

func test_player_spawn_belongs_to_the_slot():
	_game = await _start_test_game()
	var names := _spawn(1, 0)
	var unit: Unit = _game.get_node(names[0])
	assert_not_null(unit.unit_owner)
	assert_eq(unit.unit_owner.player_id, 0)
	assert_has(unit.valid_commanders, 0)

func test_spawn_order_survives_the_state_machine_startup():
	_game = await _start_test_game()
	var order := Command.new(Command.Type.MOVE, Vector2(600, 200), 0).to_dict()
	var names := _spawn(1, GameManager.NEUTRAL_PLAYER_ID, order)
	await wait_physics_frames(2)
	var unit: Unit = _game.get_node(names[0])
	assert_eq(unit.state_machine.state, UnitStateMachine.State.MOVING)

func test_rescue_hands_the_unit_over():
	_game = await _start_test_game()
	var names := _spawn(1, GameManager.NEUTRAL_PLAYER_ID, {}, true)
	var unit: Unit = _game.get_node(names[0])
	assert_true(unit.rescuable)
	_spawner().rescue_unit(names[0], 0)
	assert_false(unit.rescuable)
	assert_not_null(unit.unit_owner)
	assert_has(unit.valid_commanders, 0)

func test_second_rescue_is_ignored():
	_game = await _start_test_game()
	var names := _spawn(1, GameManager.NEUTRAL_PLAYER_ID, {}, true)
	_spawner().rescue_unit(names[0], 0)
	_spawner().rescue_unit(names[0], 1)
	assert_eq(_game.get_node(names[0]).player_id, 0)
