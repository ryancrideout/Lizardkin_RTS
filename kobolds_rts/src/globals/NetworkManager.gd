extends Node

# Owns the ENet peer, the lobby, and match start. Menus call into this; they never
# touch `multiplayer` directly. The lobby lives in GameManager.Players + match_settings, 
# keyed by network (peer) id, and only the host ever writes it.

signal lobby_changed
signal join_failed(reason: String)
signal server_lost
signal peer_left(network_id: int)

const DEFAULT_PORT := 8910
const MAX_CLIENTS := 3  # host + 3 = 4 players

const DEFAULT_MATCH_SETTINGS := {
	"game_name": "",
	"map_path": "",
	"mode": MapInfo.Mode.HEAD_TO_HEAD,
}

# Host-decided, sent to clients along with GameManager.Players.
var match_settings: Dictionary = DEFAULT_MATCH_SETTINGS.duplicate()

var _pending_name := ""
var _pending_color := ""
var _joined := false      # true once the host has us in its lobby (always true on the host)
var _message := ""        # for the next screen to show; see take_message()
var _loaded_peers: Dictionary = {}

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	multiplayer.connected_to_server.connect(_on_connected_to_server)
	multiplayer.connection_failed.connect(_on_connection_failed)
	multiplayer.server_disconnected.connect(_on_server_disconnected)

func host(player_name: String, color: String, settings: Dictionary, port := DEFAULT_PORT) -> Error:
	var peer := ENetMultiplayerPeer.new()
	var error := peer.create_server(port, MAX_CLIENTS)
	if error != OK:
		return error
	peer.get_host().compress(ENetConnection.COMPRESS_RANGE_CODER)
	multiplayer.multiplayer_peer = peer
	match_settings = settings.duplicate()
	_joined = true
	GameManager.Players.clear()
	_add_player(1, player_name, color)
	return OK

func join(ip: String, player_name: String, color: String, port := DEFAULT_PORT) -> Error:
	var peer := ENetMultiplayerPeer.new()
	var error := peer.create_client(ip, port)
	if error != OK:
		return error
	peer.get_host().compress(ENetConnection.COMPRESS_RANGE_CODER)
	multiplayer.multiplayer_peer = peer
	_pending_name = player_name
	_pending_color = color
	_joined = false
	_message = ""
	return OK

# Call this on exit to menu, after a match ends, or when the host disappears.
func leave() -> void:
	if multiplayer.multiplayer_peer != null:
		multiplayer.multiplayer_peer.close()
	multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()
	GameManager.clear_data()
	match_settings = DEFAULT_MATCH_SETTINGS.duplicate()
	_joined = false
	_loaded_peers.clear()

func is_online() -> bool:
	return not multiplayer.multiplayer_peer is OfflineMultiplayerPeer

# True once the host has added us to its lobby. Always true on the host.
func is_in_lobby() -> bool:
	return _joined

# Returns the pending message once, then clears it.
func take_message() -> String:
	var message := _message
	_message = ""
	return message

# --- Lobby -------------------------------------------------------------------

func _on_connected_to_server() -> void:
	register_player.rpc_id(1, _pending_name, _pending_color)

# Client -> host. The host trusts the sender id, not anything in the arguments.
@rpc("any_peer", "reliable")
func register_player(player_name: String, color: String) -> void:
	if not multiplayer.is_server():
		return
	# TODO 2.3: refuse here when not in LOBBY, when full, or on a version mismatch.
	# Tell the client why with an RPC that sets its _message, then
	# multiplayer.multiplayer_peer.disconnect_peer(id). Its _on_server_disconnected()
	# turns that into join_failed(reason) on Find Game.
	# TODO 2.3: duplicate colors.
	_add_player(multiplayer.get_remote_sender_id(), player_name, color)

func _add_player(network_id: int, player_name: String, color: String) -> void:
	if GameManager.Players.has(network_id):
		return
	var defaults := _mode_defaults()
	GameManager.Players[network_id] = {
		"name": player_name,
		"id": network_id,
		"player_id": defaults.player_id,  # which units this peer controls (Archon partners share one)
		"color": color,
		"team": defaults.team,
	}
	_broadcast_lobby()

# Team and slot a newly added player gets in the current mode (step2_multiplayer_menu.md 2.2).
func _mode_defaults() -> Dictionary:
	var slot := _lowest_free_slot()
	match match_settings.mode:
		MapInfo.Mode.CO_OP:
			return {"player_id": slot, "team": 0}
		MapInfo.Mode.ARCHON:
			return {"player_id": 0, "team": 0}
		_:  # HEAD_TO_HEAD
			return {"player_id": slot, "team": slot}

# Lowest player_id nobody in the lobby has. Players.size() isn't safe once someone has left.
func _lowest_free_slot() -> int:
	var used := {}
	for info in GameManager.Players.values():
		used[info.player_id] = true
	var slot := 0
	while used.has(slot):
		slot += 1
	return slot

# Host-only edits, called from lobby UI controls that only the host can see.
func set_player_team(network_id: int, team: int) -> void:
	if multiplayer.is_server() and GameManager.Players.has(network_id):
		GameManager.Players[network_id].team = team
		_broadcast_lobby()

func set_player_slot(network_id: int, player_id: int) -> void:
	if multiplayer.is_server() and GameManager.Players.has(network_id):
		GameManager.Players[network_id].player_id = player_id
		_broadcast_lobby()

# Host changes the mode in the lobby. Everyone gets the new mode's defaults, handed out
# in network id order so the host (id 1) keeps slot 0.
func set_mode(mode: int) -> void:
	if not multiplayer.is_server():
		return
	match_settings.mode = mode
	var ids := GameManager.Players.keys()
	ids.sort()
	for network_id in ids:
		GameManager.Players[network_id].player_id = -1  # free every slot for _lowest_free_slot()
	for network_id in ids:
		var defaults := _mode_defaults()
		GameManager.Players[network_id].player_id = defaults.player_id
		GameManager.Players[network_id].team = defaults.team
	_broadcast_lobby()

func _broadcast_lobby() -> void:
	sync_lobby.rpc(GameManager.Players, match_settings)
	lobby_changed.emit()

# Host -> clients. Clients replace their copy wholesale; they never work out
# teams or slots themselves.
@rpc("authority", "reliable")
func sync_lobby(players: Dictionary, settings: Dictionary) -> void:
	GameManager.Players = players
	match_settings = settings
	_joined = GameManager.Players.has(multiplayer.get_unique_id())
	lobby_changed.emit()

# --- Match start -------------------------------------------------------------

func start_match() -> void:
	if multiplayer.is_server():
		_loaded_peers.clear()
		# TODO 2.3: lobby phase = LOADING.
		load_match.rpc(match_settings.map_path)

@rpc("authority", "call_local", "reliable")
func load_match(map_scene_path: String) -> void:
	if not is_in_lobby():
		leave()
		_message = "Couldn't join the match. Try joining again."
		get_tree().change_scene_to_file(Screens.MULTIPLAYER_MENU)
		return
	GameManager.set_game_type(GameManager.MULTI_PLAYER)
	GameManager.is_loaded_game = false
	GameManager.current_map_scene_path = map_scene_path
	get_tree().change_scene_to_file(map_scene_path)

# BaseMap._ready() calls this on every peer once the map is set up.
func report_map_loaded() -> void:
	_map_loaded.rpc_id(1)

# Every peer -> host (the host reaches itself through call_local).
@rpc("any_peer", "call_local", "reliable")
func _map_loaded() -> void:
	if not multiplayer.is_server():
		return
	if _mark_loaded(multiplayer.get_remote_sender_id()):
		begin_match.rpc()

# True once every player in the lobby has reported. Checks who, not how many.
func _mark_loaded(network_id: int) -> bool:
	_loaded_peers[network_id] = true
	return GameManager.Players.keys().all(func(id): return _loaded_peers.has(id))

@rpc("authority", "call_local", "reliable")
func begin_match() -> void:
	# TODO 2.3: lobby phase = IN_MATCH.
	get_tree().paused = false

# --- Disconnects -------------------------------------------------------------

func _on_peer_disconnected(network_id: int) -> void:
	if multiplayer.is_server():
		GameManager.Players.erase(network_id)
		_broadcast_lobby()
		# TODO 2.3: if the phase is LOADING and everyone left has loaded, begin_match.rpc().
	peer_left.emit(network_id)

func _on_connection_failed() -> void:
	_fail_join("Couldn't reach that game. Check the address, and that port %d is open on the host." % DEFAULT_PORT)

func _on_server_disconnected() -> void:
	if not _joined:
		# Dropped before the host let us in: a refused join (2.3 sets _message first)
		# or the host closing while we connected. We're still on Find Game.
		var reason := _message if _message != "" else "The host closed the connection."
		_fail_join(reason)
		return
	leave()
	# BaseMap pauses the tree until every peer has loaded. Don't take that pause into the menu.
	get_tree().paused = false
	_message = "The host closed the game."
	server_lost.emit()
	get_tree().change_scene_to_file(Screens.MULTIPLAYER_MENU)

func _fail_join(reason: String) -> void:
	leave()
	_message = ""
	join_failed.emit(reason)
