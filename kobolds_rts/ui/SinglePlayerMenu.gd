extends Control


func _on_back_button_pressed() -> void:
	get_tree().change_scene_to_file("res://ui/TitleScreen.tscn")

func _on_custom_scenario_button_pressed() -> void:
	var MapSetupScene = preload("res://ui/MapSetup.tscn")
	var map_setup_screen = MapSetupScene.instantiate()
	map_setup_screen.set_category(MapInfo.Category.CUSTOM_SCENARIO)
	get_tree().root.add_child(map_setup_screen)
	get_tree().set_current_scene(map_setup_screen)
	visible = false


func _on_load_saved_game_button_pressed() -> void:
	SaveLoadManager.load_game()
