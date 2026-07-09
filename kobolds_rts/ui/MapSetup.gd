extends Control

var category: MapInfo.Category

@onready var menu_title = $MenuTitle

func _ready() -> void:
	menu_title.text = "Skirmish" if category == MapInfo.Category.SKIRMISH else "Custom Scenario"
	_populate_map_list()

func set_category(new_category: MapInfo.Category) -> void:
	category = new_category

func _populate_map_list() -> void:
	pass

func _on_back_button_pressed() -> void:
	get_tree().change_scene_to_file("res://ui/SinglePlayerMenu.tscn")


func _on_start_button_pressed() -> void:
	# Set the game type
	GameManager.set_game_type(GameManager.SINGLE_PLAYER)
	GameManager.is_loaded_game = false
	
	# Add the player to Game Manger
	if !GameManager.Players.has(0):
	# This needs to be changed, but this has HUGE potential.
		GameManager.Players[0] = {
			"name": "Default Player",
			"id": 1,
			"player_id": 0,
			"color": null,
			"team": 0,
		}
	
	GameManager.instantiate_teams(1)
	
	var scene = load("res://maps/SingleplayerTestMap/SingleplayerTestMap.tscn").instantiate()
	get_tree().root.add_child(scene)
	get_tree().set_current_scene(scene)
	self.hide()
