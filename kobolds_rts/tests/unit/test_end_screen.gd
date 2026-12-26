extends GutTest

const EndScreen = preload("res://ui/EndScreen.gd")
const R = MatchController.EndReason
const NONE = MatchController.NO_WINNER

func test_my_team_won():
	assert_eq(EndScreen.headline(R.LAST_TEAM_STANDING, 0, 0, true), "Victory")

func test_other_team_won():
	assert_eq(EndScreen.headline(R.LAST_TEAM_STANDING, 1, 0, true), "Defeat")

func test_pvp_time_up_other_team_had_more():
	assert_eq(EndScreen.headline(R.TIME_UP, 1, 0, true), "Defeat")

func test_pvp_time_up_tie_is_a_draw():
	assert_eq(EndScreen.headline(R.TIME_UP, NONE, 0, true), "Draw")

func test_pvp_everyone_died_is_a_draw():
	assert_eq(EndScreen.headline(R.PLAYERS_ELIMINATED, NONE, 0, true), "Draw")

func test_pve_neutrals_cleared():
	assert_eq(EndScreen.headline(R.NEUTRALS_CLEARED, 0, 0, false), "Victory")

func test_pve_eliminated():
	assert_eq(EndScreen.headline(R.PLAYERS_ELIMINATED, NONE, 0, false), "Defeat")

func test_pve_time_up():
	assert_eq(EndScreen.headline(R.TIME_UP, NONE, 0, false), "Time's up")

func test_pve_kill_target_is_a_win():
	assert_eq(EndScreen.headline(R.KILL_TARGET_REACHED, 0, 0, false), "Victory")

func test_pvp_wiped_out_but_ahead_on_score_wins():
	assert_eq(EndScreen.headline(R.TEAM_WIPED_OUT, 0, 0, true), "Victory")

func test_pvp_wiped_out_tie_is_a_draw():
	assert_eq(EndScreen.headline(R.TEAM_WIPED_OUT, NONE, 0, true), "Draw")
