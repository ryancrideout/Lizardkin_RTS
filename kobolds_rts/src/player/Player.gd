extends Node2D

class_name Player

# Player ID should be a value that gets updated on initialization.
# Should also think about exporting the value.
var player_id = 0
var player_color = "orange"
var network_id = 1
var team = 0
var starting_camera_position = null

# Helper variables for Player actions
const DOUBLE_TAP_WINDOW_MS := 400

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

func _ready():
	$MultiplayerSynchronizer.set_multiplayer_authority(network_id)
	var local := is_local()
	score_hud.set_should_be_visible(local)
	command_card_ui.set_should_be_visible(local)
	fog_of_war.set_should_be_visible(local)
	if local:
		player_selection.changed.connect(command_card_ui.selection_panel.update_from_selection)
		command_card_ui.command_card.command_pressed.connect(player_input.press_command)
		command_card_ui.minimap_left_clicked.connect(player_input.on_minimap_left_clicked)
		command_card_ui.minimap_right_clicked.connect(player_input.on_minimap_right_clicked)
		camera.make_current()
	else:
		# Only the local player drives a cursor.
		player_input.set_process(false)
		player_input.set_process_unhandled_input(false)

# True on the peer that controls this Player.
func is_local() -> bool:
	return $MultiplayerSynchronizer.get_multiplayer_authority() == multiplayer.get_unique_id()

func load_data(save_data: Dictionary):
	player_id = save_data.player_id
	player_color = save_data.player_color
	network_id = save_data.network_id
	team = save_data.team
	starting_camera_position = save_data.camera_position

#@rpc("any_peer", "call_local", "reliable")
#func _deselect_all():
	#player_selection.clear()
	## Reset pending command type for future commands
	#player_input.set_pending_command_type(Command.Type.NONE)
	#
#@rpc("any_peer", "call_local", "reliable")
#func _execute_box_selection(unit_paths: Array[NodePath]):
	#player_selection.add_many(unit_paths.map(func(p): return get_node_or_null(p)))
#
#@rpc("any_peer", "call_local", "reliable")
#func _toggle_unit_in_selection(unit_path: NodePath) -> void:
	#var unit = get_node_or_null(unit_path)
	#if unit != null:
		#player_selection.toggle(unit)

func _exit_tree() -> void:
	# Leaving a match (exit to menu, restart, load) mid-hover would otherwise
	# carry a red Hover or Target cursor onto the menu screen.
	Cursor.show_menu()
