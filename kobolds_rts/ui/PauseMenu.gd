extends Control

@onready var restart_button = $MarginContainer/VBoxContainer/Restart
@onready var save_game_button = $MarginContainer/VBoxContainer/SaveGame
@onready var load_game_button = $MarginContainer/VBoxContainer/LoadGame
var camera_position
var zoom_level

func _ready():
	# Hide buttons that shouldn't be in the pause menu for Multiplayer.
	if GameManager.get_game_type() == GameManager.MULTI_PLAYER:
		# TODO: Move the y position of the box so it looks less weird.
		restart_button.visible = false
		save_game_button.visible = false
		load_game_button.visible = false
	if not SaveLoadManager.has_save():
		load_game_button.disabled = true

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
		var present_scene = get_tree().current_scene
		var map_scene = load(GameManager.current_map_scene_path).instantiate()
		get_tree().root.add_child(map_scene)
		get_tree().set_current_scene(map_scene)
		present_scene.queue_free()

func _on_exit_to_main_menu_pressed() -> void:
	_resume()
	_hide_menu()
	# TODO: Set it up to disconnect from Multiplayer, if needed?
	# get_tree().change_scene_to_file("res://ui/TitleScreen.tscn")
	var present_scene = get_tree().current_scene
	var TitleScreenScene = preload("res://ui/TitleScreen.tscn")
	var title_screen = TitleScreenScene.instantiate()
	get_tree().root.add_child(title_screen)
	get_tree().set_current_scene(title_screen)
	
	# Probably redundant, but I have this as a failsafe in case it's needed.
	GameManager.is_loaded_game = false
	# Free the ScoreManagers (and their combo timers) along with the old game.
	GameManager.reset_teams()
	
	# Get rid of the previous scene.
	present_scene.queue_free()

#func _on_save_game_pressed() -> void:
	#var units_to_save: Array = []
	#for root_scene in get_tree().root.get_children():
		#if root_scene.name == "GameManager":
			#SaveLoadManager.save_game_manager_data()
		#
		#if root_scene.is_in_group("Game"):
			## Iterate over the game scenes
			#for child in root_scene.get_children():
				#if child.is_in_group("TileMap"):
					#SaveLoadManager.save_tilemap_location(child.scene_file_path)
#
				#if child.is_in_group("Player"):
					#SaveLoadManager.save_player_data(child)
					#
				#if child.is_in_group("Unit"):
					#units_to_save.append(child)
					#
	#SaveLoadManager.save_units(units_to_save)
	#SaveLoadManager.save_game()

func _on_save_game_pressed() -> void:
	SaveLoadManager.save_current_game(get_tree().get_first_node_in_group("Game"))

func _on_load_game_pressed() -> void:
	SaveLoadManager.load_game()
	_resume()

func _on_exit_game_pressed() -> void:
	OptionsManager.save_options()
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
