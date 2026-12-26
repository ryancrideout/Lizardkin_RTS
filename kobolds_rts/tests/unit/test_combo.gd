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

# 1.5: a client whose score drifted snaps to the host's total instead of adding the bonus.
func test_combo_payout_replaces_a_drifted_score():
	var score_manager = add_child_autofree(load("res://src/score_manager/ScoreManager.tscn").instantiate())
	score_manager.set_team(0)
	GameManager.Teams = {0: {"players": [], "score_manager": score_manager}}
	score_manager.score = 1500   # this peer thinks 1500; the host says 1370
	score_manager.combo = 5

	GameManager.sync_combo_payout(0, 370, 1370)

	assert_eq(score_manager.score, 1370)
	assert_eq(score_manager.combo, 0)
	assert_true(score_manager.combo_timer.is_stopped())

func test_hud_display_drops_when_the_host_total_is_lower():
	var hud = add_child_autofree(load("res://ui/ScoreHUD.tscn").instantiate())
	hud.actual_score = 1500
	hud.display_score = 1500
	hud.set_actual_score(1370)
	assert_eq(hud.actual_score, 1370)
	assert_eq(hud.display_score, 1370, "display mustn't stay above the real total")

func test_hud_display_still_counts_up_to_a_higher_total():
	var hud = add_child_autofree(load("res://ui/ScoreHUD.tscn").instantiate())
	hud.display_score = 100
	hud.set_actual_score(500)
	assert_eq(hud.display_score, 100, "counts up in _process(), doesn't jump")

func test_every_bounty_is_a_kill():
	var score_manager = add_child_autofree(load("res://src/score_manager/ScoreManager.tscn").instantiate())
	score_manager.set_team(0)
	GameManager.Teams = {0: {"players": [], "score_manager": score_manager}}

	for i in 3:
		score_manager.add_bounty(100)
	assert_eq(score_manager.kills, 3)

	# A combo payout adds score, not kills.
	score_manager._on_ComboTimer_timeout()
	assert_eq(score_manager.kills, 3)

func after_each():
	GameManager.Teams = {}
