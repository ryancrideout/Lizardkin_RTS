extends Control

@onready var restart_button = $MarginContainer/VBoxContainer/Restart
@onready var save_game_button = $MarginContainer/VBoxContainer/SaveGame
@onready var load_game_button = $MarginContainer/VBoxContainer/LoadGame

func _ready():
	# Hide buttons that shouldn't be in the pause menu for Multiplayer.
	if GameManager.get_game_type() == GameManager.MULTI_PLAYER:
		# TODO: Move the y position of the box so it looks less weird.
		restart_button.visible = false
		save_game_button.visible = false
		load_game_button.visible = false

func _on_resume_pressed() -> void:
	_resume()
	_hide_menu()

func _on_options_pressed() -> void:
	pass # Replace with function body.

func _on_restart_pressed() -> void:
	if GameManager.get_game_type() == GameManager.SINGLE_PLAYER:
		_resume()
		_hide_menu()
		get_tree().reload_current_scene()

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
	
	# Get rid of the previous scene.
	present_scene.queue_free()

func _on_save_game_pressed() -> void:
	#print(get_tree().root.get_children())
	#for child in get_tree().root.get_children():
		#print(child.name)
	"""
	[GameManager:<Node#30232544600>, SaveLoadManager:<Node#30836524390>, 
	TitleScreen:<Control#31708939625>, ScoreManager:<Control#35181823370>, 
	Game:<Node2D#43402659213>]
	"""
	# Saved game
	"""
	[GameManager:<Node#30232544600>, SaveLoadManager:<Node#37530633574>, 
	TitleScreen:<Control#37580965225>, @Node2D@2:<Node2D#59726890819>, 
	@Control@3:<Control#60733523746>]
	"""
	"""
	GameManager
	SaveLoadManager
	TitleScreen
	@Node2D@2
	@Control@3

	"""
	# add_to_group("Game")
	for root_scene in get_tree().root.get_children():
		# I think we have to figure this out before players.
		if root_scene.name == "GameManager":
			SaveLoadManager.save_game_manager_data()
		
		if root_scene.is_in_group("Game"):
			# Iterate over the game scenes
			for child in root_scene.get_children():
				if child.is_in_group("TileMap"):
					SaveLoadManager.save_tilemap_location(child.scene_file_path)

				if child.is_in_group("Player"):
					SaveLoadManager.save_player_data(child)
					
				if child.is_in_group("Unit"):
					SaveLoadManager.save_unit_data(child)
	
	SaveLoadManager.save_game()

func _on_load_game_pressed() -> void:
	SaveLoadManager.load_game()
	_resume()

func _on_exit_game_pressed() -> void:
	get_tree().quit()

func _resume():
	get_tree().paused = false
	
func _pause():
	get_tree().paused = true
	
func _reveal_menu():
	visible = true
	
func _hide_menu():
	visible = false

func handle_pause_call():
	if get_tree().paused == false:
		_reveal_menu()
		# Only pause if we're playing Single Player
		if GameManager.get_game_type() == GameManager.SINGLE_PLAYER:
			_pause()
		
	elif get_tree().paused == true:
		_hide_menu()
		_resume()
