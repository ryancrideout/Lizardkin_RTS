extends Control

func _ready() -> void:
	OptionsManager.load_options()

func _on_single_player_pressed() -> void:
	get_tree().change_scene_to_file("res://ui/SinglePlayerMenu.tscn")
	## Set the game type
	#GameManager.set_game_type(GameManager.SINGLE_PLAYER)
	#GameManager.is_loaded_game = false
	#
	## Add the player to Game Manger
	#if !GameManager.Players.has(0):
	## This needs to be changed, but this has HUGE potential.
		#GameManager.Players[0] = {
			#"name": "Default Player",
			#"id": 1,
			#"player_id": 0,
			#"color": null,
			#"team": 0,
		#}
	#
	#GameManager.instantiate_teams(1)
	#
	#var scene = load("res://maps/SingleplayerTestMap/SingleplayerTestMap.tscn").instantiate()
	#get_tree().root.add_child(scene)
	#get_tree().set_current_scene(scene)
	#self.hide()

func _on_multi_player_pressed() -> void:
	get_tree().change_scene_to_file("res://ui/MultiplayerSetup.tscn")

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
