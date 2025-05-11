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
	print(get_tree().root.get_children())
	for child in get_tree().root.get_children():
		print(child.name)
		print(child.get_children())
	
	SaveLoadManager.save_game()

func _on_load_game_pressed() -> void:
	SaveLoadManager.load_game()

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
