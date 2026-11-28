extends Control

@export var ip_address = "127.0.0.1"

const TEST_MAP_INFO: MapInfo = preload("res://resources/map_info/MultiplayerTestMap.tres")

@onready var host_button = $MainMarginContainer/MainVBoxContainer/Host_Game
@onready var join_button = $MainMarginContainer/MainVBoxContainer/Join_Game
@onready var start_button = $MainMarginContainer/MainVBoxContainer/Start_Game
@onready var color_dropdown = $MainMarginContainer/MainVBoxContainer/ColorPickerDropdown

func _ready() -> void:
	# Method connections (not lambdas), so Godot drops them when this screen is freed
	# by NetworkManager.load_match()'s change_scene_to_file().
	NetworkManager.lobby_changed.connect(_on_lobby_changed)
	NetworkManager.join_failed.connect(_on_join_failed)
	# Only the host sees Start, and only once they're hosting.
	start_button.visible = false

func _on_host_game_pressed() -> void:
	var error := NetworkManager.host("Host", color_dropdown.get_selected_color_id())
	if error != OK:
		print("Cannot host: %s" % error_string(error))
		return
	_lock_setup_controls()
	start_button.visible = true
	_on_lobby_changed()
	print("Hosting on port %d. Waiting for players..." % NetworkManager.DEFAULT_PORT)

func _on_join_game_pressed() -> void:
	var error := NetworkManager.join(ip_address, "Client", color_dropdown.get_selected_color_id())
	if error != OK:
		print("Cannot join: %s" % error_string(error))
		return
	_lock_setup_controls()
	print("Joining %s..." % ip_address)

func _on_start_game_pressed() -> void:
	NetworkManager.start_match(TEST_MAP_INFO.scene_path)

func _on_back_pressed() -> void:
	# Without this, the ENet peer stays open and the next "Host" fails (port in use).
	NetworkManager.leave()
	get_tree().change_scene_to_file("res://ui/TitleScreen.tscn")

func _on_lobby_changed() -> void:
	var count := GameManager.Players.size()
	print("Lobby (%d players): %s" % [count, GameManager.Players])
	start_button.text = "Start Game (%d/%d)" % [count, TEST_MAP_INFO.max_players]
	# MultiplayerTestMap only has units for player_id 0 and 1.
	start_button.disabled = count < TEST_MAP_INFO.min_players or count > TEST_MAP_INFO.max_players

func _on_join_failed() -> void:
	print("FAILED to connect to %s" % ip_address)
	NetworkManager.leave()
	_unlock_setup_controls()

func _lock_setup_controls() -> void:
	host_button.disabled = true
	join_button.disabled = true
	color_dropdown.disabled = true

func _unlock_setup_controls() -> void:
	host_button.disabled = false
	join_button.disabled = false
	color_dropdown.disabled = false
