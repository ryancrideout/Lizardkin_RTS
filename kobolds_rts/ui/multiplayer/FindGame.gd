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
	NetworkManager.lan_discovery.games_changed.connect(_show_games)
	status_label.text = ""
	if NetworkManager.lan_discovery.start_listening() != OK:
		status_label.text = "Can't look for games on your network (port %d is busy). Join by IP still works." \
				% LanDiscovery.PORT
	_show_games(NetworkManager.lan_discovery.get_games())

func _exit_tree() -> void:
	NetworkManager.lan_discovery.stop_listening()

# --- Game list ---------------------------------------------------------------

func _show_games(games: Array) -> void:
	# The list is rebuilt whenever a game appears, leaves or changes. Keep the selection.
	var selected_key := _game_key(_selected_game())
	_games = games
	game_list.clear()
	if _games.is_empty():
		game_list.add_item("No games found on your network. Try Join by IP.")
		game_list.set_item_disabled(0, true)
	else:
		for index in _games.size():
			var game: Dictionary = _games[index]
			var text := "%s   |   %s   |   %s   |   %d/%d   |   host: %s" % [
				game.game_name,
				game.map,
				MapInfo.MODE_NAMES.get(game.mode, "?"),
				game.players,
				game.max_players,
				game.host,
			]
			# Still joinable, so the player gets the host's exact reason. This just warns early.
			if game.version != NetworkManager.game_version:
				text += "   (different version)"
			elif game.players >= game.max_players:
				text += "   (full)"
			game_list.add_item(text)
			if _game_key(game) == selected_key:
				game_list.select(index)
	_update_buttons()

func _game_key(game: Dictionary) -> String:
	if game.is_empty():
		return ""
	return "%s:%d" % [game.address, game.port]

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
	# The list already updates by itself. This is for players who expect a button.
	_show_games(NetworkManager.lan_discovery.get_games())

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
