extends Control

func _ready() -> void:
	OptionsManager.load_options()
	if OS.has_feature("web"):
		# quit() can't close a browser tab.
		$MarginContainer/VBoxContainer/Exit.disabled = true
		$MarginContainer/VBoxContainer/MultiPlayer.disabled = true

func _on_single_player_pressed() -> void:
	get_tree().change_scene_to_file("res://ui/SinglePlayerMenu.tscn")

func _on_multi_player_pressed() -> void:
	get_tree().change_scene_to_file(Screens.MULTIPLAYER_MENU)

func _on_options_pressed() -> void:
	var present_scene = get_tree().current_scene
	var OptionsScreenScene = preload("res://ui/OptionsScreen.tscn")
	var options_screen = OptionsScreenScene.instantiate()
	options_screen.set_previous_scene(present_scene)
	get_tree().root.add_child(options_screen)
	get_tree().set_current_scene(options_screen)
	visible = false
	
func _on_exit_pressed() -> void:
	OptionsManager.save_options()
	get_tree().quit()

func _on_leaderboard_pressed() -> void:
	get_tree().change_scene_to_file(Screens.LEADERBOARD)
