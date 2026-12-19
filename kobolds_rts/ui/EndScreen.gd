extends Control

const REASON_TEXT := {
	MatchController.EndReason.LAST_TEAM_STANDING: "Last team standing",
	MatchController.EndReason.NEUTRALS_CLEARED: "All neutrals defeated",
	MatchController.EndReason.PLAYERS_ELIMINATED: "All units lost",
	MatchController.EndReason.TIME_UP: "Time's up",
	MatchController.EndReason.KILL_TARGET_REACHED: "Bounty complete",
	MatchController.EndReason.TEAM_WIPED_OUT: "A team lost every unit. Highest score wins",
}

@onready var headline_label: Label = $CenterContainer/VBoxContainer/HeadlineLabel
@onready var reason_label: Label = $CenterContainer/VBoxContainer/ReasonLabel
@onready var score_label: Label = $CenterContainer/VBoxContainer/ScoreLabel

func _ready() -> void:
	visible = false

func show_result(reason: int, winning_team: int, my_team: int, is_pvp: bool, my_score: int) -> void:
	headline_label.text = headline(reason, winning_team, my_team, is_pvp)
	reason_label.text = REASON_TEXT.get(reason, "")
	score_label.text = "Score %08d" % my_score   # 8 digits, like the score HUD
	visible = true

# Pure, so the GUT test can check every row of the 3.6 table.
static func headline(reason: int, winning_team: int, my_team: int, is_pvp: bool) -> String:
	if winning_team == my_team:
		return "Victory"
	if winning_team != MatchController.NO_WINNER:
		return "Defeat"
	if is_pvp:
		return "Draw"   # time up on equal scores, or everyone died at once
	if reason == MatchController.EndReason.TIME_UP:
		return "Time's up"
	return "Defeat"     # PvE, all units lost

func _on_back_button_pressed() -> void:
	var was_multiplayer := GameManager.get_game_type() == GameManager.MULTI_PLAYER
	GameManager.is_loaded_game = false
	# Free the ScoreManagers (and their combo timers) with the old game.
	GameManager.reset_teams()
	if was_multiplayer:
		NetworkManager.leave()
		get_tree().change_scene_to_file(Screens.MULTIPLAYER_MENU)
	else:
		get_tree().change_scene_to_file(Screens.TITLE)
