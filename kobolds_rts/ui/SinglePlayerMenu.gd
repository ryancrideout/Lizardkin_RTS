extends Control

@onready var load_saved_game_button = $MainMarginContainer/MainVBoxContainer/Load_Saved_Game_Button

func _ready():
	if not SaveLoadManager.has_save():
		load_saved_game_button.disabled = true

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

func _on_skirmish_button_pressed() -> void:
	var MapSetupScene = preload("res://ui/MapSetup.tscn")
	var map_setup_screen = MapSetupScene.instantiate()
	map_setup_screen.set_category(MapInfo.Category.SKIRMISH)
	get_tree().root.add_child(map_setup_screen)
	get_tree().set_current_scene(map_setup_screen)
	visible = false
