extends Node

# Owns the ENet peer, the lobby, and match start. Menus call into this; they never
# touch `multiplayer` directly. The lobby lives in GameManager.Players, keyed by
# network (peer) id, and only the host ever writes it.

var _pending_name := ""
var _pending_color := ""

signal lobby_changed
signal join_failed
signal server_lost
signal peer_left(network_id: int)

const DEFAULT_PORT := 8910
const MAX_CLIENTS := 3  # host + 3 = 4 players

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	multiplayer.connected_to_server.connect(_on_connected_to_server)
	multiplayer.connection_failed.connect(func(): join_failed.emit())
	multiplayer.server_disconnected.connect(_on_server_disconnected)

func host(player_name: String, color: String, port := DEFAULT_PORT) -> Error:
	var peer := ENetMultiplayerPeer.new()
	var error := peer.create_server(port, MAX_CLIENTS)
	if error != OK:
		return error
	peer.get_host().compress(ENetConnection.COMPRESS_RANGE_CODER)
	multiplayer.multiplayer_peer = peer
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
	return OK

# Call this on exit to menu, after a match ends, or when the host disappears.
func leave() -> void:
	if multiplayer.multiplayer_peer != null:
		multiplayer.multiplayer_peer.close()
	multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()
	GameManager.clear_data()

func is_online() -> bool:
	return not multiplayer.multiplayer_peer is OfflineMultiplayerPeer

# --- Lobby -------------------------------------------------------------------

func _on_connected_to_server() -> void:
	register_player.rpc_id(1, _pending_name, _pending_color)

# Client -> host. The host trusts the sender id, not anything in the arguments.
@rpc("any_peer", "reliable")
func register_player(player_name: String, color: String) -> void:
	if not multiplayer.is_server():
		return
	_add_player(multiplayer.get_remote_sender_id(), player_name, color)

func _add_player(network_id: int, player_name: String, color: String) -> void:
	if GameManager.Players.has(network_id):
		return
	var slot := GameManager.Players.size()
	GameManager.Players[network_id] = {
		"name": player_name,
		"id": network_id,
		"player_id": slot,  # which units this peer controls (Archon partners share one)
		"color": color,
		"team": slot,       # Head-to-Head default: everyone on their own team
	}
	_broadcast_lobby()

# Host-only edits, called from lobby UI controls that only the host can see.
func set_player_team(network_id: int, team: int) -> void:
	if multiplayer.is_server() and GameManager.Players.has(network_id):
		GameManager.Players[network_id].team = team
		_broadcast_lobby()

func set_player_slot(network_id: int, player_id: int) -> void:
	if multiplayer.is_server() and GameManager.Players.has(network_id):
		GameManager.Players[network_id].player_id = player_id
		_broadcast_lobby()

func _broadcast_lobby() -> void:
	sync_lobby.rpc(GameManager.Players)
	lobby_changed.emit()

# Host -> clients. Clients replace their copy wholesale; they never work out
# teams or slots themselves.
@rpc("authority", "reliable")
func sync_lobby(players: Dictionary) -> void:
	GameManager.Players = players
	lobby_changed.emit()

# --- Match start -------------------------------------------------------------

var _loaded_peers: Dictionary = {}

func start_match(map_scene_path: String) -> void:
	if multiplayer.is_server():
		_loaded_peers.clear()
		load_match.rpc(map_scene_path)

@rpc("authority", "call_local", "reliable")
func load_match(map_scene_path: String) -> void:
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
	_loaded_peers[multiplayer.get_remote_sender_id()] = true
	if _loaded_peers.size() >= GameManager.Players.size():
		begin_match.rpc()

@rpc("authority", "call_local", "reliable")
func begin_match() -> void:
	get_tree().paused = false

# --- Disconnects -------------------------------------------------------------

func _on_peer_disconnected(network_id: int) -> void:
	if multiplayer.is_server():
		GameManager.Players.erase(network_id)
		_broadcast_lobby()
	peer_left.emit(network_id)

func _on_server_disconnected() -> void:
	leave()
	server_lost.emit()
	get_tree().change_scene_to_file("res://ui/TitleScreen.tscn")
	
