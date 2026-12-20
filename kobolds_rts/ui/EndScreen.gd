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
@onready var grade_label: Label = $CenterContainer/VBoxContainer/GradeLabel
@onready var new_high_score_label: Label = $CenterContainer/VBoxContainer/NewHighScoreLabel
@onready var initials_box: HBoxContainer = $CenterContainer/VBoxContainer/InitialsBox
@onready var initials_edit: LineEdit = $CenterContainer/VBoxContainer/InitialsBox/InitialsEdit
@onready var back_button: Button = $CenterContainer/VBoxContainer/BackButton

var _match_controller: MatchController = null
var _high_scores: HighScores = null
var _board_key := ""
var _pending_entry := {}
var _saved_rank := -1

func _ready() -> void:
	visible = false
	grade_label.visible = false
	new_high_score_label.visible = false
	initials_box.visible = false

# Player.connect_match_controller() calls this (step4_code_rules.md Part 5c).
func set_match_controller(match_controller: MatchController) -> void:
	_match_controller = match_controller

func show_result(reason: int, winning_team: int, my_team: int, is_pvp: bool, my_score: int) -> void:
	headline_label.text = headline(reason, winning_team, my_team, is_pvp)
	reason_label.text = REASON_TEXT.get(reason, "")
	score_label.text = "Score %08d" % my_score   # 8 digits, like the score HUD
	var map_info := _map_info()
	var grade := ""
	if map_info != null and map_info.score_attack:
		var kill_target_reached := reason == MatchController.EndReason.KILL_TARGET_REACHED and not is_pvp
		grade = Grades.grade_for(my_score, map_info.grade_thresholds, kill_target_reached)
	grade_label.text = "Rank %s" % grade
	grade_label.visible = grade != ""
	visible = true
	if grade != "" and not is_pvp:
		_offer_high_score(map_info, my_score, grade)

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

# --- Leaderboard ---------------------------------------------------------------

func _offer_high_score(map_info: MapInfo, score: int, grade: String) -> void:
	var kind := HighScores.match_kind()
	if kind == "":
		return
	# Lobby size at the start, so a partner who dropped out doesn't move the score to the solo board.
	var player_count: int = _match_controller.players_at_start if _match_controller != null \
		else GameManager.Players.size()
	_board_key = HighScores.board_key(map_info, kind, player_count)
	_high_scores = HighScores.new()
	var rank := _high_scores.qualifies(_board_key, score)
	if rank == -1:
		return
	_pending_entry = {
		"score": score,
		"grade": grade,
		"date": Time.get_date_string_from_system(),
		"players": _player_names(),
	}
	new_high_score_label.text = "NEW HIGH SCORE!  %s" % HighScores.ordinal(rank + 1)
	new_high_score_label.visible = true
	initials_edit.text = HighScores.default_initials(OptionsManager.player_name)
	initials_box.visible = true
	# Initials first, like an arcade cabinet. Back comes back once they're saved.
	back_button.disabled = true
	initials_edit.grab_focus()
	initials_edit.select_all()

func _on_back_button_pressed() -> void:
	var was_multiplayer := GameManager.get_game_type() == GameManager.MULTI_PLAYER
	GameManager.is_loaded_game = false
	# Free the ScoreManagers (and their combo timers) with the old game.
	GameManager.reset_teams()
	if was_multiplayer:
		NetworkManager.leave()
	if _saved_rank != -1:
		# The arcade moment: the table, with the new row blinking.
		LeaderboardScreen.highlight(_board_key, _saved_rank)
		get_tree().change_scene_to_file(Screens.LEADERBOARD)
	elif was_multiplayer:
		get_tree().change_scene_to_file(Screens.MULTIPLAYER_MENU)
	else:
		get_tree().change_scene_to_file(Screens.TITLE)

func _on_initials_edit_text_changed(new_text: String) -> void:
	var upper := new_text.to_upper()
	if upper != new_text:
		var caret := initials_edit.caret_column
		initials_edit.text = upper
		initials_edit.caret_column = caret

func _on_initials_submitted(_text := "") -> void:
	if _pending_entry.is_empty():
		return
	var initials := initials_edit.text.strip_edges().to_upper()
	_pending_entry.initials = initials if not initials.is_empty() else "???"
	_saved_rank = _high_scores.submit(_board_key, _pending_entry)
	_pending_entry = {}
	initials_box.visible = false
	back_button.disabled = false
	back_button.text = "Leaderboard"
	back_button.grab_focus()

func _player_names() -> Array:
	var names := []
	for info in GameManager.Players.values():
		names.append(info.name)
	return names

func _map_info() -> MapInfo:
	return MapRegistry.get_map_by_scene_path(GameManager.current_map_scene_path)
