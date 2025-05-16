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
	# Restart should only do something if it's a Single Player game. 
	# If we have a Multiplayer game, we shouldn't have it do anything.
	# TODO: Hide this button in multiplayer settings.
	if GameManager.get_game_type() == GameManager.SINGLE_PLAYER:
		_resume()
		_hide_menu()
		get_tree().reload_current_scene()

func _on_exit_to_main_menu_pressed() -> void:
	_resume()
	_hide_menu()
	# TODO: Set it up to disconnect from Multiplayer, if needed?
	get_tree().change_scene_to_file("res://ui/TitleScreen.tscn")

func _on_save_game_pressed() -> void:
	# [GameManager:<Node#30232544600>, TitleScreen:<Control#31356618087>, ScoreManager:<Control#34863056272>, Game:<Node2D#42815456652>]
	# ScoreManager comes from GameManager adding it to the root, that's okay.
	# Game makes sense.
	# print(get_tree().root.get_children())
	"""
	[GameManager:<Node#30232544600>, SaveLoadManager:<Node#30836524390>, 
	TitleScreen:<Control#31708939625>, ScoreManager:<Control#35181823370>, 
	Game:<Node2D#43402659213>]
	"""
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
					
				#print(child.name)
				#print(child.get_children())
	
	"""
	Game 
	[SingleplayerTestMapTileMap:<Node2D#43419436427>, 
	lizardkin:<CharacterBody2D#43469768076>, 
	lizardkin2:<CharacterBody2D#43889198568>, 
	lizardkin3:<CharacterBody2D#44308628992>, 
	lizardkin4:<CharacterBody2D#44728059416>, 
	lizardkin5:<CharacterBody2D#45147489840>, 
	Lizardkin:<CharacterBody2D#45566920264>, 
	Lizardkin2:<CharacterBody2D#45986350688>, 
	Lizardkin3:<CharacterBody2D#46405781112>, 
	Lizardkin4:<CharacterBody2D#46825211536>, 
	Lizardkin5:<CharacterBody2D#47244641960>, 
	Player:<Node2D#48234497453>]

	"""
	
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
