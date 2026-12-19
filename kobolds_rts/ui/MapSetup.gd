extends Control

var category: MapInfo.Category
var current_maps: Array[MapInfo] = []
var selected_map: MapInfo = null

@onready var menu_title = $MenuTitle
@onready var map_item_list = $MapItemList
@onready var map_preview = $MapPreviewTextureRect
@onready var start_button = $StartMarginContainer/StartVBoxContainer/Start_Button
@onready var team_option_button = $PlayerPanelContainer/HeaderVBoxContainer/PlayerVBoxContainer/PlayerGridContainer/TeamOptionButton
@onready var color_dropdown = $PlayerPanelContainer/HeaderVBoxContainer/PlayerVBoxContainer/PlayerGridContainer/ColorPickerDropdown

func _ready() -> void:
	menu_title.text = "Skirmish" if category == MapInfo.Category.SKIRMISH else "Custom Scenario"
	_populate_map_list()

func set_category(new_category: MapInfo.Category) -> void:
	category = new_category

func _populate_map_list() -> void:
	# Any map one player can play, including ones that are also multiplayer (Bounty).
	current_maps = MapRegistry.get_maps(category).filter(func(map): return map.min_players <= 1)
	map_item_list.clear()
	selected_map = null
	map_preview.texture = null
	start_button.disabled = true
	if current_maps.is_empty():
		map_item_list.add_item("No maps yet")
		map_item_list.set_item_disabled(0, true)
		return
	for map in current_maps:
		map_item_list.add_item(map.display_name)
	map_item_list.select(0)
	_on_map_item_list_item_selected(0)
	
func _on_map_item_list_item_selected(index: int) -> void:
	selected_map = current_maps[index]
	map_preview.texture = selected_map.thumbnail
	start_button.disabled = false

func _on_back_button_pressed() -> void:
	get_tree().change_scene_to_file("res://ui/SinglePlayerMenu.tscn")

func _on_start_button_pressed() -> void:
	# Set the game type
	GameManager.set_game_type(GameManager.SINGLE_PLAYER)
	GameManager.is_loaded_game = false
	GameManager.current_map_scene_path = selected_map.scene_path
	
	# Add the player to Game Manger
	GameManager.Players[0] = {
		"name": "Default Player",
		"id": 1,
		"player_id": 0,
		"color": color_dropdown.get_selected_color_id(),
		"team": team_option_button.selected
	}
	
	var scene = load(selected_map.scene_path).instantiate()
	get_tree().root.add_child(scene)
	get_tree().set_current_scene(scene)
	queue_free()
