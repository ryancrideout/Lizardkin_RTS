extends Control

var _map: MapInfo = null

# A lobby is for playing together. Single player starts from MapSetup instead.
const MIN_ONLINE_PLAYERS := 2
const PVP_TOOLTIP := "Checked: players can attack each other's units, and score points for those kills.\n" \
	+ "Unchecked: you can't target the other player's units. You compete on score only."
const WIN_CONDITIONS := {
	MatchController.WinCondition.ANNIHILATION: {
		"name": "Annihilation",
		"tooltip": "The last team with units left wins. If time runs out, the highest score wins.",
	},
	MatchController.WinCondition.SCORE: {
		"name": "Score",
		"tooltip": "The highest score wins. The match still ends early if a team loses every unit,\nbut that team can still win on score.",
	},
}

@onready var game_name_label: Label = %GameNameLabel
@onready var map_preview: TextureRect = %MapPreview
@onready var map_label: Label = %MapLabel
@onready var mode_label: Label = %ModeLabel
@onready var mode_dropdown: OptionButton = %ModeDropdown
@onready var player_rows: VBoxContainer = %PlayerRows
@onready var start_button: Button = %StartButton
@onready var pvp_header: Label = %PvpHeader
@onready var pvp_check_box: CheckBox = %PvpCheckBox
@onready var win_condition_header: Label = %WinConditionHeader
@onready var win_condition_dropdown: OptionButton = %WinConditionDropdown

func _ready() -> void:
	# Running this scene on its own (F6) has no lobby to show.
	if not NetworkManager.is_online():
		get_tree().change_scene_to_file.call_deferred(Screens.MULTIPLAYER_MENU)
		return
	# Deferred: a row's slot dropdown can cause this signal, and _refresh() frees that
	# row. Waiting until the end of the frame means a node is never freed inside its own signal.
	NetworkManager.lobby_changed.connect(_refresh, CONNECT_DEFERRED)
	var is_host := multiplayer.is_server()
	start_button.visible = is_host
	mode_dropdown.visible = is_host
	mode_label.visible = not is_host
	# Clients see the host's choices but can't change them.
	pvp_check_box.disabled = not is_host
	win_condition_dropdown.disabled = not is_host
	pvp_check_box.tooltip_text = PVP_TOOLTIP
	pvp_header.tooltip_text = PVP_TOOLTIP
	pvp_header.mouse_filter = Control.MOUSE_FILTER_STOP   # Labels ignore the mouse, so no tooltip otherwise
	_refresh()

func _refresh() -> void:
	var settings := NetworkManager.match_settings
	_map = MapRegistry.get_map_by_scene_path(settings.map_path)
	game_name_label.text = settings.game_name
	if _map == null:
		# The host picked a map this build doesn't have. 2.3's version check should stop this.
		map_label.text = "Unknown map (different game version?)"
		start_button.disabled = true
		return
	map_label.text = _map.display_name
	map_preview.texture = _map.thumbnail
	mode_label.text = MapInfo.MODE_NAMES.get(settings.mode, "?")
	_refresh_mode_dropdown(settings.mode)
	_refresh_match_options(settings)
	_rebuild_player_rows(settings.mode)
	_refresh_start_button()

# --- Head-to-Head options (host only) -----------------------------------------

func _refresh_match_options(settings: Dictionary) -> void:
	var head_to_head: bool = settings.mode == MapInfo.Mode.HEAD_TO_HEAD
	var show_pvp := head_to_head and _map.score_attack   # the base map is always PvP
	pvp_header.visible = show_pvp
	pvp_check_box.visible = show_pvp
	# no_signal: a refresh must not echo back into set_pvp_enabled().
	pvp_check_box.set_pressed_no_signal(settings.get("pvp_enabled", true))

	win_condition_header.visible = head_to_head
	win_condition_dropdown.visible = head_to_head
	if win_condition_dropdown.item_count == 0:
		for condition in WIN_CONDITIONS:
			win_condition_dropdown.add_item(WIN_CONDITIONS[condition].name, condition)
			var index := win_condition_dropdown.get_item_index(condition)
			win_condition_dropdown.set_item_tooltip(index, WIN_CONDITIONS[condition].tooltip)
	var selected: int = settings.get("win_condition", MatchController.WinCondition.ANNIHILATION)
	win_condition_dropdown.select(win_condition_dropdown.get_item_index(selected))
	win_condition_dropdown.tooltip_text = WIN_CONDITIONS[selected].tooltip

# --- Mode (host only) --------------------------------------------------------

func _refresh_mode_dropdown(mode: int) -> void:
	if mode_dropdown.item_count == 0:  # the map can't change in a lobby, so fill it once
		for supported in _map.supported_modes:
			mode_dropdown.add_item(MapInfo.MODE_NAMES[supported], supported)
	# select() doesn't emit item_selected, so this can't loop back into set_mode().
	mode_dropdown.select(mode_dropdown.get_item_index(mode))

func _on_mode_dropdown_item_selected(index: int) -> void:
	NetworkManager.set_mode(mode_dropdown.get_item_id(index))

# --- Player rows -------------------------------------------------------------

func _rebuild_player_rows(mode: int) -> void:
	for child in player_rows.get_children():
		# remove_child first so the old row doesn't sit next to the new one for a frame.
		player_rows.remove_child(child)
		child.queue_free()
	for network_id in _sorted_player_ids():
		player_rows.add_child(_make_row(GameManager.Players[network_id], mode))

# By slot, then network id, so Archon partners sit together and the order doesn't jump around.
func _sorted_player_ids() -> Array:
	var ids := GameManager.Players.keys()
	ids.sort_custom(func(a, b):
		var slot_a: int = GameManager.Players[a].player_id
		var slot_b: int = GameManager.Players[b].player_id
		return slot_a < slot_b or (slot_a == slot_b and a < b))
	return ids

func _make_row(info: Dictionary, mode: int) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)

	var swatch := ColorRect.new()
	swatch.custom_minimum_size = Vector2(14, 14)
	swatch.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	swatch.color = _swatch_color(info.color)
	row.add_child(swatch)

	var name_label := Label.new()
	name_label.custom_minimum_size.x = 180
	name_label.text = info.name
	if info.id == 1:
		name_label.text += " (host)"
	if info.id == multiplayer.get_unique_id():
		name_label.text += " (you)"
	row.add_child(name_label)

	var team_label := Label.new()
	team_label.custom_minimum_size.x = 70
	team_label.text = "Team %d" % (info.team + 1)
	row.add_child(team_label)

	# Archon is the only mode where the host picks anything in this step (2.2's table).
	if mode == MapInfo.Mode.ARCHON and multiplayer.is_server():
		row.add_child(_make_slot_dropdown(info))
	else:
		var slot_label := Label.new()
		slot_label.text = "Slot %d" % (info.player_id + 1)
		row.add_child(slot_label)
	return row

func _make_slot_dropdown(info: Dictionary) -> OptionButton:
	var dropdown := OptionButton.new()
	for slot in _map.max_players:
		dropdown.add_item("Slot %d" % (slot + 1), slot)
	dropdown.select(dropdown.get_item_index(info.player_id))
	var network_id: int = info.id
	# Item index == slot, because the items were added in slot order.
	dropdown.item_selected.connect(func(index: int): NetworkManager.set_player_slot(network_id, index))
	return dropdown

func _swatch_color(color_id: String) -> Color:
	var option := PlayerColorRegistry.get_option(color_id)
	if option == null:
		return Color.GRAY
	return option.material.get_shader_parameter("base_color")

# --- Buttons -----------------------------------------------------------------

func _refresh_start_button() -> void:
	var count := GameManager.Players.size()
	var needed := maxi(_map.min_players, MIN_ONLINE_PLAYERS)
	start_button.text = "Start Game (%d/%d)" % [count, _map.max_players]
	start_button.disabled = count < needed or count > _map.max_players

func _on_start_button_pressed() -> void:
	start_button.disabled = true  # load_match changes scene at the end of the frame
	# map_scene_path
	NetworkManager.start_match()

func _on_leave_button_pressed() -> void:
	# Host leaving: clients get server_disconnected -> Multiplayer Menu with "The host closed the game."
	# Client leaving: the host gets peer_disconnected -> lobby_changed -> its rows update.
	NetworkManager.leave()
	get_tree().change_scene_to_file(Screens.MULTIPLAYER_MENU)

func _on_pvp_check_box_toggled(pressed: bool) -> void:
	NetworkManager.set_pvp_enabled(pressed)

func _on_win_condition_dropdown_item_selected(index: int) -> void:
	NetworkManager.set_win_condition(win_condition_dropdown.get_item_id(index))
