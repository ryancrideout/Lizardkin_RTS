extends GutTest

# Pins the current table. If you change the curve on purpose, update these numbers in the same commit.
func test_combo_bonus_table():
	assert_eq(ScoreManager.calculate_combo_bonus(0), 0)
	assert_eq(ScoreManager.calculate_combo_bonus(1), 0)
	assert_eq(ScoreManager.calculate_combo_bonus(2), 20)
	assert_eq(ScoreManager.calculate_combo_bonus(5), 370)
	assert_eq(ScoreManager.calculate_combo_bonus(10), 2170)
	assert_eq(ScoreManager.calculate_combo_bonus(50), 29170)
	assert_eq(ScoreManager.calculate_combo_bonus(200), 244170)

# The section 2 bug: the payout must land in ScoreManager.score, which is what gets saved.
func test_combo_payout_is_added_to_saved_score():
	var score_manager = add_child_autofree(load("res://src/score_manager/ScoreManager.tscn").instantiate())
	score_manager.set_team(0)
	# _on_ComboTimer_timeout() looks up the team's players in GameManager.
	GameManager.Teams = {0: {"players": [], "score_manager": score_manager}}

	for i in 5:
		score_manager.add_bounty(200)
	score_manager._on_ComboTimer_timeout()

	assert_eq(score_manager.score, 5 * 200 + 370)
	assert_eq(score_manager.combo, 0)

func after_each():
	GameManager.Teams = {}
