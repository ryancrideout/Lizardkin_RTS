extends Control

# Entries look like: {game_name, host, map, mode, players, max_players, address, port}.
# Find Game doesn't know where they come from (LAN today, the Go server later).
var _games: Array = []
var _connecting := false

@onready var game_list: ItemList = %GameList
@onready var refresh_button: Button = %RefreshButton
@onready var join_button: Button = %JoinButton
@onready var ip_edit: LineEdit = %IpEdit
@onready var join_ip_button: Button = %JoinIpButton
@onready var status_label: Label = %StatusLabel

func _ready() -> void:
	# Method connections (not lambdas), so Godot drops them when this screen is freed.
	NetworkManager.lobby_changed.connect(_on_lobby_changed)
	NetworkManager.join_failed.connect(_on_join_failed)
	status_label.text = ""
	_show_games([])  # 2.4: replace with the discovery list

# --- Game list ---------------------------------------------------------------

func _show_games(games: Array) -> void:
	_games = games
	game_list.clear()
	if _games.is_empty():
		game_list.add_item("No games found on your network. Try Join by IP.")
		game_list.set_item_disabled(0, true)
	else:
		for game in _games:
			game_list.add_item("%s   |   %s   |   %s   |   %d/%d   |   host: %s" % [
				game.game_name,
				game.map,
				# JSON numbers arrive as floats, and 0.0 isn't the key 0. Cast before the lookup.
				MapInfo.MODE_NAMES.get(int(game.mode), "?"),
				game.players,
				game.max_players,
				game.host,
			])
	_update_buttons()

func _selected_game() -> Dictionary:
	var selected := game_list.get_selected_items()
	if selected.is_empty() or _games.is_empty():
		return {}
	return _games[selected[0]]

func _on_game_list_item_selected(_index: int) -> void:
	_update_buttons()

func _on_game_list_item_activated(_index: int) -> void:
	_on_join_button_pressed()

func _on_refresh_button_pressed() -> void:
	_show_games([])  # 2.4: re-read the discovery list

# --- Joining -----------------------------------------------------------------

func _on_join_button_pressed() -> void:
	var game := _selected_game()
	if not game.is_empty():
		_join(game.address, int(game.port))

func _on_ip_edit_text_submitted(_new_text: String) -> void:
	_on_join_ip_button_pressed()

func _on_join_ip_button_pressed() -> void:
	var address := ip_edit.text.strip_edges()
	if address.is_empty():
		status_label.text = "Type the host's IP address first."
		return
	_join(address, NetworkManager.DEFAULT_PORT)

func _join(address: String, port: int) -> void:
	if _connecting:
		return
	var error := NetworkManager.join(address, OptionsManager.player_name, OptionsManager.player_color, port)
	if error != OK:
		status_label.text = "Couldn't connect (%s)." % error_string(error)
		return
	_connecting = true
	status_label.text = "Connecting to %s..." % address
	_update_buttons()

# The first sync_lobby that includes us means the host accepted the join.
func _on_lobby_changed() -> void:
	if _connecting and NetworkManager.is_in_lobby():
		_connecting = false
		get_tree().change_scene_to_file(Screens.LOBBY)

func _on_join_failed(reason: String) -> void:
	_connecting = false
	status_label.text = reason
	_update_buttons()

func _update_buttons() -> void:
	join_button.disabled = _connecting or _selected_game().is_empty()
	join_ip_button.disabled = _connecting
	refresh_button.disabled = _connecting
	ip_edit.editable = not _connecting

func _on_back_button_pressed() -> void:
	# Also cancels a join that's still connecting.
	NetworkManager.leave()
	get_tree().change_scene_to_file(Screens.MULTIPLAYER_MENU)
