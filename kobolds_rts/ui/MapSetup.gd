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
