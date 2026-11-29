extends Control

const MAX_GAME_NAME_LENGTH := 24

var _maps: Array[MapInfo] = []
var _selected_map: MapInfo = null

@onready var map_list: ItemList = %MapList
@onready var map_preview: TextureRect = %MapPreview
@onready var players_label: Label = %PlayersLabel
@onready var mode_dropdown: OptionButton = %ModeDropdown
@onready var game_name_edit: LineEdit = %GameNameEdit
@onready var create_button: Button = %CreateButton
@onready var message_label: Label = %MessageLabel

func _ready() -> void:
	game_name_edit.max_length = MAX_GAME_NAME_LENGTH
	game_name_edit.placeholder_text = _default_game_name()
	message_label.text = ""
	_populate_map_list()

func _default_game_name() -> String:
	return "%s's game" % OptionsManager.player_name

func _populate_map_list() -> void:
	_maps = MapRegistry.get_multiplayer_maps()
	map_list.clear()
	_selected_map = null
	if _maps.is_empty():
		map_list.add_item("No multiplayer maps yet")
		map_list.set_item_disabled(0, true)
		create_button.disabled = true
		return
	for map in _maps:
		map_list.add_item(map.display_name)
	map_list.select(0)
	_on_map_list_item_selected(0)

# Only the modes this map supports. The item id is the MapInfo.Mode value, so
# get_selected_id() hands back the mode directly.
func _populate_modes(map: MapInfo) -> void:
	mode_dropdown.clear()
	for mode in map.supported_modes:
		mode_dropdown.add_item(MapInfo.MODE_NAMES[mode], mode)
	if mode_dropdown.item_count > 0:
		mode_dropdown.select(0)

func _players_text(map: MapInfo) -> String:
	if map.min_players == map.max_players:
		return "%d players" % map.max_players
	return "%d-%d players" % [map.min_players, map.max_players]

func _on_map_list_item_selected(index: int) -> void:
	_selected_map = _maps[index]
	map_preview.texture = _selected_map.thumbnail
	players_label.text = _players_text(_selected_map)
	_populate_modes(_selected_map)
	create_button.disabled = mode_dropdown.item_count == 0

func _on_create_button_pressed() -> void:
	var game_name := game_name_edit.text.strip_edges()
	if game_name.is_empty():
		game_name = _default_game_name()
	var settings := {
		"game_name": game_name,
		"map_path": _selected_map.scene_path,
		"mode": mode_dropdown.get_selected_id(),
	}
	var error := NetworkManager.host(OptionsManager.player_name, OptionsManager.player_color, settings)
	if error != OK:
		message_label.text = "Couldn't create the game (%s). Is another copy of the game already hosting?" \
				% error_string(error)
		return
	# The scene change happens at the end of the frame. Stop a second click from hosting twice.
	create_button.disabled = true
	get_tree().change_scene_to_file(Screens.LOBBY)

func _on_back_button_pressed() -> void:
	get_tree().change_scene_to_file(Screens.MULTIPLAYER_MENU)
