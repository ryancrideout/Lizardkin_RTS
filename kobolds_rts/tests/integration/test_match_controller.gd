extends "res://tests/helpers/TestGame.gd"

# MatchController._winning_team(): the default "last team with living, owned units" rule.

func _controller():
	return _game.get_node("MatchController")

func test_two_teams_alive_keeps_playing():
	_game = await _start_test_game_with_players({1: _lobby_entry(1, 0, 0), 2: _lobby_entry(2, 1, 1)})
	assert_eq(_controller()._winning_team(), -1)

func test_last_team_standing_wins():
	_game = await _start_test_game_with_players({1: _lobby_entry(1, 0, 0), 2: _lobby_entry(2, 1, 1)})
	for unit in get_tree().get_nodes_in_group("Unit"):
		if unit.player_id == 1:
			unit.queue_free()
	await wait_process_frames(2)
	assert_eq(_controller()._winning_team(), _player_node(1).team)

func test_ownerless_units_are_not_a_team():
	_game = await _start_test_game()   # player 1's units have no owner
	assert_eq(_controller()._winning_team(), 0)
