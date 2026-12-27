extends Control

@onready var options_button = $MarginContainer/VBoxContainer/Options
@onready var restart_button = $MarginContainer/VBoxContainer/Restart
@onready var save_game_button = $MarginContainer/VBoxContainer/SaveGame
@onready var load_game_button = $MarginContainer/VBoxContainer/LoadGame
@onready var exit_game_button = $MarginContainer/VBoxContainer/ExitGame
var camera_position
var zoom_level
# True once the match has ended (Player._on_match_ended). The end screen owns the screen
# then, and toggling pause would unpause the game behind it.
var disabled := false

func _ready():
	# Hide buttons that shouldn't be in the pause menu for Multiplayer.
	if GameManager.get_game_type() == GameManager.MULTI_PLAYER:
		# TODO: Move the y position of the box so it looks less weird.
		options_button.visible = false
		restart_button.visible = false
		save_game_button.visible = false
		load_game_button.visible = false
	# Score attack: a save would let you retry a run from the middle, and a load
	# rebuilds the map without Bounty's director
	var map_info = MapRegistry.get_map_by_scene_path(GameManager.current_map_scene_path)
	if map_info != null and map_info.score_attack:
		save_game_button.visible = false
	if not SaveLoadManager.has_save():
		load_game_button.disabled = true
	if OS.has_feature("web"):
		exit_game_button.disabled = true

func _on_resume_pressed() -> void:
	_resume()
	_hide_menu()
	get_parent().get_parent().camera.position_smoothing_enabled = true
	get_parent().get_parent().camera.is_paused = false

func _on_options_pressed() -> void:
	# TODO: Set it up to disconnect from Multiplayer, if needed?
	var present_scene = get_tree().current_scene
	var OptionsScreenScene = preload("res://ui/OptionsScreen.tscn")
	var options_screen = OptionsScreenScene.instantiate()
	options_screen.set_previous_scene(present_scene)
	options_screen.set_pause_menu(self)
	# This is an ugly way of doing things and I don't love it, but I think it's the 
	# simplest solution. Remember, it's Canvas Layer and then the Player.
	get_parent().get_parent().camera.zoom = Vector2(1.0, 1.0)
	get_parent().get_parent().camera.position = get_parent().get_parent().camera.midpoint
	get_tree().root.add_child(options_screen)
	get_tree().set_current_scene(options_screen)
	_hide_menu()
	GameManager.hide_player_score_huds()
	GameManager.hide_player_command_card_uis()

func _on_restart_pressed() -> void:
	if GameManager.get_game_type() == GameManager.SINGLE_PLAYER:
		_resume()
		_hide_menu()
		GameManager.is_loaded_game = false
		# change_scene_to_file frees the old map before the new one enters the tree, so
		# the two never exist at the same time. 
		get_tree().change_scene_to_file(GameManager.current_map_scene_path)

func _on_exit_to_main_menu_pressed() -> void:
	_resume()
	_hide_menu()
	var was_multiplayer = GameManager.get_game_type() == GameManager.MULTI_PLAYER
	var present_scene = get_tree().current_scene
	var TitleScreenScene = preload("res://ui/TitleScreen.tscn")
	var title_screen = TitleScreenScene.instantiate()
	get_tree().root.add_child(title_screen)
	get_tree().set_current_scene(title_screen)
	
	# Probably redundant, but I have this as a failsafe in case it's needed.
	GameManager.is_loaded_game = false
	# Free the ScoreManagers (and their combo timers) along with the old game.
	GameManager.reset_teams()
	# Close the ENet peer so the next Host/Join starts clean. Clients see
	# peer_left; if we're the host, they get server_disconnected and go to the title screen.
	if was_multiplayer:
		NetworkManager.leave()
	
	# Get rid of the previous scene.
	present_scene.queue_free()

func _on_save_game_pressed() -> void:
	SaveLoadManager.save_current_game(get_tree().get_first_node_in_group("Game"))

func _on_load_game_pressed() -> void:
	SaveLoadManager.load_game()
	_resume()

func _on_exit_game_pressed() -> void:
	OptionsManager.save_options()
	if GameManager.get_game_type() == GameManager.MULTI_PLAYER:
		NetworkManager.leave()
	get_tree().quit()

func _resume():
	get_tree().paused = false
	
func _pause():
	get_tree().paused = true
	
func reveal_menu():
	visible = true
	
func _hide_menu():
	visible = false

func handle_pause_call():
	if disabled:
		return
	# Halt camera movement regardless if we're in single player or multiplayer.
	get_parent().get_parent().camera.is_paused = true
	get_parent().get_parent().camera.position_smoothing_enabled = false
	if get_tree().paused == false:
		reveal_menu()
		# Only pause if we're playing Single Player
		if GameManager.get_game_type() == GameManager.SINGLE_PLAYER:
			_pause()
		
	elif get_tree().paused == true:
		_hide_menu()
		_resume()
		
func set_camera_position(player_camera_position):
	camera_position = player_camera_position
	
func set_zoom_level(camera_zoom):
	zoom_level = camera_zoom
