extends Node2D

class_name Player

# Player ID should be a value that gets updated on initialization.
# Should also think about exporting the value.
var player_id = 0
var player_color = "orange"
var network_id = 1
var team = 0
var starting_camera_position = null

# Multiplayer variables
@onready var select_draw = $SelectDraw
@onready var camera = $Camera2D
@onready var fog_of_war = $FogOfWar
@onready var player_selection = $PlayerSelection
@onready var command_issuer = $CommandIssuer
@onready var player_input = $PlayerInput
@onready var pause_menu = $CanvasLayer/PauseMenu
@onready var score_hud = $CanvasLayer/ScoreHUD
@onready var command_card_ui = $CanvasLayer/CommandCardUI
@onready var match_timer_label = $CanvasLayer/MatchTimerLabel
@onready var end_screen = $CanvasLayer/EndScreen
@onready var team_scores = $CanvasLayer/TeamScores

func _ready():
	set_multiplayer_authority(network_id)
	var local := is_local()
	$CanvasLayer.visible = local
	score_hud.set_should_be_visible(local)
	command_card_ui.set_should_be_visible(local)
	fog_of_war.set_should_be_visible(local)
	if local:
		player_selection.changed.connect(command_card_ui.selection_panel.update_from_selection)
		command_card_ui.command_card.command_pressed.connect(player_input.on_command_card_pressed)
		command_card_ui.minimap_left_clicked.connect(player_input.on_minimap_left_clicked)
		command_card_ui.minimap_right_clicked.connect(player_input.on_minimap_right_clicked)
		camera.make_current()
	else:
		# Only the local player drives a cursor.
		player_input.set_process(false)
		player_input.set_process_unhandled_input(false)

# True on the peer that controls this Player.
func is_local() -> bool:
	return is_multiplayer_authority()

func load_data(save_data: Dictionary):
	player_id = save_data.player_id
	player_color = save_data.player_color
	network_id = save_data.network_id
	team = save_data.team
	starting_camera_position = save_data.camera_position

func _exit_tree() -> void:
	# Leaving a match (exit to menu, restart, load) mid-hover would otherwise
	# carry a red Hover or Target cursor onto the menu screen.
	Cursor.show_menu()

# BaseMap calls this for every Player. Only the local one shows a timer and an end screen.
# Remote Players have their own CanvasLayer on this peer too, hidden the same way as
# their score HUD.
func connect_match_controller(match_controller: MatchController) -> void:
	if not is_local():
		return
	match_timer_label.set_match_controller(match_controller)
	team_scores.set_match_controller(match_controller)
	end_screen.set_match_controller(match_controller)
	match_controller.match_ended.connect(_on_match_ended)

func _on_match_ended(reason: int, winning_team: int, final_scores: Dictionary) -> void:
	# Freeze the match: units, timers and the camera stop. The end screen keeps running
	# (process mode Always). In multiplayer each peer pauses its own tree; the match is
	# over, so nothing needs syncing, and NetworkManager (Always) still handles leaving.
	get_tree().paused = true
	player_input.set_process(false)
	player_input.set_process_unhandled_input(false)
	pause_menu.visible = false
	pause_menu.disabled = true
	var my_kills: int = GameManager.Teams[team].score_manager.kills
	end_screen.show_result(reason, winning_team, team,
		GameManager.Teams.size() >= 2, final_scores.get(team, 0), my_kills)
