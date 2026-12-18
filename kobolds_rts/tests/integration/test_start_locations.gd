extends "res://tests/helpers/TestGame.gd"

# BaseMap._spawn_start_locations(): filled slots get their starting force and camera,
# empty slots get nothing.

const EXPEDITION_BRIDGE := "res://maps/ExpeditionBridge/ExpeditionBridge.tscn"

func _units_for(player_id: int) -> Array:
	return get_tree().get_nodes_in_group("Unit").filter(
		func(u): return is_instance_valid(u) and u.player_id == player_id)

func _start_location(slot: int) -> Node2D:
	return _game.get_node("StartLocation%d" % slot)

func test_both_slots_filled_spawn_both_armies():
	_game = await _start_test_game_with_players(
		{1: _lobby_entry(1, 0, 0), 2: _lobby_entry(2, 1, 1)}, EXPEDITION_BRIDGE)
	assert_eq(_units_for(0).size(), 8)
	assert_eq(_units_for(1).size(), 8)

func test_empty_slot_spawns_nothing():
	_game = await _start_test_game_with_players({1: _lobby_entry(1, 0, 0)}, EXPEDITION_BRIDGE)
	assert_eq(_units_for(0).size(), 8)
	assert_eq(_units_for(1).size(), 0)

func test_spawned_units_have_owners():
	_game = await _start_test_game_with_players(
		{1: _lobby_entry(1, 0, 0), 2: _lobby_entry(2, 1, 1)}, EXPEDITION_BRIDGE)
	for unit in _units_for(0):
		assert_eq(unit.unit_owner, _game.player_map[0])
	for unit in _units_for(1):
		assert_eq(unit.unit_owner, _game.player_map[1])

func test_archon_partners_share_slot_zero():
	# Both peers on slot 0, same team: one army, slot 1 empty.
	_game = await _start_test_game_with_players(
		{1: _lobby_entry(1, 0, 0), 2: _lobby_entry(2, 0, 0)}, EXPEDITION_BRIDGE)
	assert_eq(_units_for(0).size(), 8)
	assert_eq(_units_for(1).size(), 0)

func test_camera_starts_on_own_location():
	_game = await _start_test_game_with_players(
		{1: _lobby_entry(1, 0, 0), 2: _lobby_entry(2, 1, 1)}, EXPEDITION_BRIDGE)
	assert_eq(_player_node(1).starting_camera_position, _start_location(0).position)
	assert_eq(_player_node(2).starting_camera_position, _start_location(1).position)

func test_archon_partners_both_get_the_camera_start():
	_game = await _start_test_game_with_players(
		{1: _lobby_entry(1, 0, 0), 2: _lobby_entry(2, 0, 0)}, EXPEDITION_BRIDGE)
	assert_eq(_player_node(1).starting_camera_position, _start_location(0).position)
	assert_eq(_player_node(2).starting_camera_position, _start_location(0).position)
