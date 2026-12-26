extends "res://tests/helpers/TestGame.gd"

# MatchController: PvP rules (2+ teams), PvE rules (1 team), the countdown, final scores.

const EndReason = MatchController.EndReason

func _controller() -> MatchController:
	var controller: MatchController = _game.get_node("MatchController")
	controller.set_physics_process(false)   # the tests drive it
	return controller

func _start_pvp() -> void:
	_game = await _start_test_game_with_players({1: _lobby_entry(1, 0, 0), 2: _lobby_entry(2, 1, 1)})

func _start_pve() -> void:
	_game = await _start_test_game_with_players({1: _lobby_entry(1, 0, 0), 2: _lobby_entry(2, 0, 0)})

func _start_free_play() -> void:
	_game = await _start_test_game_with_players({1: _lobby_entry(1, 0, 0)})

func _free_units_of(player_id: int) -> void:
	for unit in get_tree().get_nodes_in_group("Unit"):
		if unit.player_id == player_id:
			unit.queue_free()
	await wait_process_frames(2)

func _set_score(team: int, score: int, combo := 0) -> void:
	GameManager.Teams[team].score_manager.score = score
	GameManager.Teams[team].score_manager.combo = combo

func _end_params(controller) -> Array:
	return get_signal_parameters(controller, "match_ended")

func _any_ownerless_unit() -> Unit:
	for unit in get_tree().get_nodes_in_group("Unit"):
		if unit.unit_owner == null:
			return unit
	return null

# One neutral Lizardkin. PvP tests need this: with two slots filled, every unit on the
# test map has an owner, so _any_ownerless_unit() finds nothing.
func _spawn_neutral() -> Unit:
	var lizardkin := preload("res://src/units/lizardkin/Lizardkin.tscn")
	var names: Array[String] = _game.get_node("MapSpawner").spawn_group({lizardkin: 1}, [Vector2(600, 600)] as Array[Vector2], GameManager.NEUTRAL_PLAYER_ID)
	return _game.get_node(names[0])

# --- PvP ---------------------------------------------------------------------

func test_pvp_two_teams_alive_keeps_playing():
	await _start_pvp()
	var controller := _controller()
	watch_signals(controller)
	controller._check_rules()
	assert_signal_not_emitted(controller, "match_ended")

func test_pvp_last_team_standing_wins():
	await _start_pvp()
	var controller := _controller()
	watch_signals(controller)
	await _free_units_of(1)
	controller._check_rules()
	var params := _end_params(controller)
	assert_eq(params[0], EndReason.LAST_TEAM_STANDING)
	assert_eq(params[1], _player_node(1).team)

# --- PvE (Co-Op, Archon) -----------------------------------------------------

func test_pve_keeps_playing_while_both_sides_are_alive():
	await _start_pve()
	var controller := _controller()
	watch_signals(controller)
	controller._check_rules()
	assert_signal_not_emitted(controller, "match_ended")

func test_pve_neutrals_cleared_wins():
	await _start_pve()
	var controller := _controller()
	watch_signals(controller)
	await _free_units_of(1)    # the ownerless army
	controller._check_rules()
	var params := _end_params(controller)
	assert_eq(params[0], EndReason.NEUTRALS_CLEARED)
	assert_eq(params[1], _player_node(1).team)

func test_pve_players_eliminated_loses():
	await _start_pve()
	var controller := _controller()
	watch_signals(controller)
	await _free_units_of(0)
	controller._check_rules()
	var params := _end_params(controller)
	assert_eq(params[0], EndReason.PLAYERS_ELIMINATED)
	assert_eq(params[1], MatchController.NO_WINNER)

# --- Free play (single player) ----------------------------------------------

func test_free_play_does_not_end_on_its_first_check():
	# The old rule ended every single player match after one second.
	await _start_free_play()
	var controller := _controller()
	watch_signals(controller)
	controller._check_rules()
	assert_signal_not_emitted(controller, "match_ended")

func test_free_play_clearing_the_enemy_does_not_end_it():
	await _start_free_play()
	var controller := _controller()
	watch_signals(controller)
	await _free_units_of(1)
	controller._check_rules()
	assert_signal_not_emitted(controller, "match_ended")

func test_free_play_losing_every_unit_does_not_end_it():
	await _start_free_play()
	var controller := _controller()
	watch_signals(controller)
	await _free_units_of(0)
	controller._check_rules()
	assert_signal_not_emitted(controller, "match_ended")

func test_free_play_ends_at_time_up():
	await _start_free_play()
	var controller := _controller()
	watch_signals(controller)
	controller.setup(5)
	controller._physics_process(5.0)
	var params := _end_params(controller)
	assert_eq(params[0], EndReason.TIME_UP)
	assert_eq(params[1], MatchController.NO_WINNER)

# --- Time up -----------------------------------------------------------------

func test_pvp_time_up_highest_score_wins():
	await _start_pvp()
	var controller := _controller()
	watch_signals(controller)
	_set_score(0, 100)
	_set_score(1, 500)
	controller._end_on_time_up()
	var params := _end_params(controller)
	assert_eq(params[0], EndReason.TIME_UP)
	assert_eq(params[1], _player_node(2).team)

func test_pvp_time_up_equal_scores_is_a_draw():
	await _start_pvp()
	var controller := _controller()
	watch_signals(controller)
	_set_score(0, 300)
	_set_score(1, 300)
	controller._end_on_time_up()
	assert_eq(_end_params(controller)[1], MatchController.NO_WINNER)

func test_pve_time_up_has_no_winner():
	await _start_pve()
	var controller := _controller()
	watch_signals(controller)
	controller._end_on_time_up()
	var params := _end_params(controller)
	assert_eq(params[0], EndReason.TIME_UP)
	assert_eq(params[1], MatchController.NO_WINNER)

func test_final_score_includes_a_running_combo():
	await _start_pve()
	var controller := _controller()
	watch_signals(controller)
	_set_score(0, 100, 3)      # a 3-combo pays 20 + 50
	controller._end_on_time_up()
	assert_eq(_end_params(controller)[2][0], 170)
	assert_eq(GameManager.Teams[0].score_manager.score, 170)   # applied on this peer too

func test_countdown_ends_the_match_at_zero():
	await _start_pvp()
	var controller := _controller()
	watch_signals(controller)
	controller.setup(5)
	controller._physics_process(4.0)
	assert_signal_not_emitted(controller, "match_ended")
	controller._physics_process(1.0)
	assert_eq(_end_params(controller)[0], EndReason.TIME_UP)

func test_no_time_limit_never_times_out():
	await _start_pvp()
	var controller := _controller()
	watch_signals(controller)
	controller.setup(0)
	controller._physics_process(9999.0)
	assert_signal_not_emitted(controller, "match_ended")

func test_match_only_ends_once():
	await _start_pvp()
	var controller := _controller()
	watch_signals(controller)
	controller._end_on_time_up()
	controller._end_on_time_up()
	controller._check_rules()
	assert_signal_emit_count(controller, "match_ended", 1)

func test_score_condition_wiped_out_team_can_still_win():
	await _start_pvp()
	var controller := _controller()
	controller.win_condition = MatchController.WinCondition.SCORE
	watch_signals(controller)
	_set_score(_player_node(1).team, 5000)
	_set_score(_player_node(2).team, 100)
	await _free_units_of(0)    # peer 1's army: wiped out, but ahead on score
	controller._check_rules()
	var params := _end_params(controller)
	assert_eq(params[0], EndReason.TEAM_WIPED_OUT)
	assert_eq(params[1], _player_node(1).team)

func test_annihilation_everyone_dead_highest_score_wins():
	await _start_pvp()
	var controller := _controller()
	watch_signals(controller)
	_set_score(_player_node(2).team, 300)
	await _free_units_of(0)
	await _free_units_of(1)
	controller._check_rules()
	var params := _end_params(controller)
	assert_eq(params[0], EndReason.PLAYERS_ELIMINATED)
	assert_eq(params[1], _player_node(2).team)

func test_kill_target_ends_pve_with_a_win():
	await _start_pve()
	var controller := _controller()
	controller.kill_target = 2
	watch_signals(controller)
	var neutral := _any_ownerless_unit()
	assert_not_null(neutral, "the test map needs an ownerless unit")
	controller._on_unit_died(neutral)
	assert_signal_not_emitted(controller, "match_ended")
	controller._on_unit_died(neutral)
	var params := _end_params(controller)
	assert_eq(params[0], EndReason.KILL_TARGET_REACHED)
	assert_eq(params[1], GameManager.Teams.keys()[0])

func test_kill_target_ends_pvp_on_score():
	await _start_pvp()
	var controller := _controller()
	controller.kill_target = 1
	watch_signals(controller)
	_set_score(_player_node(2).team, 900)
	controller._on_unit_died(_spawn_neutral())
	var params := _end_params(controller)
	assert_eq(params[0], EndReason.KILL_TARGET_REACHED)
	assert_eq(params[1], _player_node(2).team)

func test_kill_target_turns_off_neutrals_cleared():
	await _start_pve()
	var controller := _controller()
	controller.kill_target = 500
	watch_signals(controller)
	await _free_units_of(1)    # the ownerless army
	controller._check_rules()
	assert_signal_not_emitted(controller, "match_ended")

func test_rescuable_death_is_not_a_kill():
	await _start_pve()
	var controller := _controller()
	var neutral := _any_ownerless_unit()
	neutral.rescuable = true
	controller._on_unit_died(neutral)
	assert_eq(controller.neutral_kills, 0)

func test_owned_unit_death_is_not_a_kill():
	await _start_pve()
	var controller := _controller()
	for unit in get_tree().get_nodes_in_group("Unit"):
		if unit.unit_owner != null:
			controller._on_unit_died(unit)
			break
	assert_eq(controller.neutral_kills, 0)

func test_free_play_only_without_score_attack():
	assert_true(MatchController.is_free_play(1, false))
	assert_false(MatchController.is_free_play(1, true))
	assert_false(MatchController.is_free_play(2, false))
