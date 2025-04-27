extends Control

@onready var restart_button = $MarginContainer/VBoxContainer/Restart

func _ready():
	# Hide buttons that shouldn't be in the pause menu for Multiplayer.
	if GameManager.get_game_type() == GameManager.MULTI_PLAYER:
		restart_button.visible = false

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

#func _unhandled_input(_event: InputEvent) -> void:
	#if Input.is_action_just_pressed("escape"):
		#if get_tree().paused == false:
			#_reveal_menu()
			## Only pause if we're playing Single Player
			#if GameManager.get_game_type() == GameManager.SINGLE_PLAYER:
				#_pause()
			#
		#elif get_tree().paused == true:
			#_hide_menu()
			#_resume()
