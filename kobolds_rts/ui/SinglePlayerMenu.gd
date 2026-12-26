extends Control

@onready var load_saved_game_button = $MainMarginContainer/MainVBoxContainer/Load_Saved_Game_Button
@onready var skirmish_button = $MainMarginContainer/MainVBoxContainer/Skirmish_Button
@onready var custom_scenario_button = $MainMarginContainer/MainVBoxContainer/Custom_Scenario_Button

func _ready():
	if not SaveLoadManager.has_save():
		load_saved_game_button.disabled = true
	# No button for a category one player can't start anything in. Skirmish stays hidden
	# until there are Skirmish maps (base building and an AI); it comes back by itself.
	skirmish_button.visible = not MapRegistry.get_single_player_maps(MapInfo.Category.SKIRMISH).is_empty()
	custom_scenario_button.visible = not MapRegistry.get_single_player_maps(MapInfo.Category.CUSTOM_SCENARIO).is_empty()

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
