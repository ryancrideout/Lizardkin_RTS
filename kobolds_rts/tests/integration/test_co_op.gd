extends "res://tests/helpers/TestGame.gd"

# Allied = same team, even when a different Player owns the unit.

func _two_players(team_of_second: int) -> Dictionary:
	return {1: _lobby_entry(1, 0, 0), 2: _lobby_entry(2, 1, team_of_second)}

# Puts one unit of each player side by side, then waits for both to scan (every 0.2 s).
func _stand_together() -> Array:
	var mine = _game.get_node("lizardkin")
	var theirs = _game.get_node("Lizardkin")
	theirs.position = mine.position + Vector2(30, 0)
	await wait_physics_frames(15)
	return [mine, theirs]

func test_co_op_allies_are_not_targets():
	_game = await _start_test_game_with_players(_two_players(0))
	var units = await _stand_together()
	assert_true(units[0].vision.units_in_vision_range.has(units[1]), "precondition: in sight")
	assert_false(units[0].vision.possible_targets.has(units[1]))
	assert_false(units[1].vision.possible_targets.has(units[0]))

func test_head_to_head_opponents_are_targets():
	_game = await _start_test_game_with_players(_two_players(1))
	var units = await _stand_together()
	assert_true(units[0].vision.possible_targets.has(units[1]))
	assert_true(units[1].vision.possible_targets.has(units[0]))

func test_ownerless_units_are_enemies_of_players_but_not_each_other():
	_game = await _start_test_game_with_players(_two_players(0))
	var mine = _game.get_node("lizardkin")
	var neutral = _game.get_node("Lizardkin")
	neutral.unit_owner = null
	assert_true(mine.is_enemy_of(neutral))
	assert_true(neutral.is_enemy_of(mine))
	mine.unit_owner = null
	assert_false(mine.is_enemy_of(neutral))
