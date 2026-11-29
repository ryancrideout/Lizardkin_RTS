extends "res://tests/helpers/TestGame.gd"

# Unit._physics_process(): the host publishes net_position; a client eases toward it,
# or snaps if it's more than NET_SNAP_DISTANCE away. Giving a unit authority 2 makes this
# (offline, id 1) peer act as a client for that unit.

func test_host_publishes_its_position():
	_game = await _start_test_game()
	var unit = _game.get_node("lizardkin")
	await wait_physics_frames(1)
	assert_eq(unit.net_position, unit.position)

func test_client_snaps_when_far_off():
	_game = await _start_test_game()
	var unit = _game.get_node("lizardkin")
	unit.set_multiplayer_authority(2)
	var host_position: Vector2 = unit.position + Vector2(Unit.NET_SNAP_DISTANCE + 36.0, 0)
	unit.net_position = host_position
	await wait_physics_frames(1)
	assert_almost_eq(unit.position, host_position, Vector2(1, 1))

func test_client_eases_when_close():
	_game = await _start_test_game()
	var unit = _game.get_node("lizardkin")
	unit.set_multiplayer_authority(2)
	var host_position: Vector2 = unit.position + Vector2(20, 0)
	unit.net_position = host_position
	await wait_physics_frames(1)
	var gap: float = unit.position.distance_to(host_position)
	assert_lt(gap, 20.0, "moved toward the host position")
	assert_gt(gap, 1.0, "didn't snap")

func test_client_ignores_net_position_until_the_host_sends_one():
	_game = await _start_test_game()
	var unit = _game.get_node("lizardkin")
	unit.set_multiplayer_authority(2)
	var start: Vector2 = unit.position
	await wait_physics_frames(2)
	assert_almost_eq(unit.position, start, Vector2(0.5, 0.5), "net_position defaults to (0,0); must not pull toward it")
