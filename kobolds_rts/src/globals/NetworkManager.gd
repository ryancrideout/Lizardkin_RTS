extends Node

# Owns the ENet peer, the lobby, and match start. Menus call into this; they never
# touch `multiplayer` directly. The lobby lives in GameManager.Players + match_settings,
# keyed by network (peer) id, and only the host ever writes it.
#
# Joining goes through SceneMultiplayer's authentication step (step2_lobby_rules_code.md 1):
# the client sends {version, name, color}, the host answers {accepted} or {refused: reason}.
# A refused peer never fully connects, so it never sees an RPC.

signal lobby_changed
signal join_failed(reason: String)
signal server_lost
signal peer_left(network_id: int)
signal upnp_finished(external_address: String)  # "" if it didn't work

enum Phase { NONE, LOBBY, LOADING, IN_MATCH }

const DEFAULT_PORT := 8910
const MAX_CLIENTS := 3  # host + 3 = 4 players
const MAX_NAME_LENGTH := 16  # the host trims names; don't trust the client's UI to have done it

const DEFAULT_MATCH_SETTINGS := {
	"game_name": "",
	"map_path": "",
	"mode": MapInfo.Mode.HEAD_TO_HEAD,
	"pvp_enabled": true,
	"win_condition": MatchController.WinCondition.ANNIHILATION,
}

# Host-decided, sent to clients along with GameManager.Players.
var match_settings: Dictionary = DEFAULT_MATCH_SETTINGS.duplicate()
# Only the host's phase decides anything. Clients follow it through load_match / begin_match.
var phase: Phase = Phase.NONE
# Project Settings -> Application -> Config -> Version. Builds must match exactly to play together.
var game_version: String = ProjectSettings.get_setting("application/config/version", "")
var lan_discovery: LanDiscovery

var _port := DEFAULT_PORT
var _pending_name := ""
var _pending_color := ""
var _joining := false     # a join() that hasn't succeeded or failed yet (client only)
var _joined := false      # true once the host has us in its lobby (always true on the host)
var _message := ""        # for the next screen to show; see take_message()
var _loaded_peers: Dictionary = {}
var _pending_joins: Dictionary = {}  # host: network id -> {name, color}, between auth and peer_connected
var _upnp: UPNP = null       # set while a port mapping is open
var _upnp_thread: Thread = null


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	var scene_multiplayer := _scene_multiplayer()
	scene_multiplayer.auth_callback = _on_auth_data
	scene_multiplayer.peer_authenticating.connect(_on_peer_authenticating)
	scene_multiplayer.peer_authentication_failed.connect(_on_peer_authentication_failed)
	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	multiplayer.connection_failed.connect(_on_connection_failed)
	multiplayer.server_disconnected.connect(_on_server_disconnected)
	lan_discovery = LanDiscovery.new()
	lan_discovery.name = "LanDiscovery"
	add_child(lan_discovery)

func _scene_multiplayer() -> SceneMultiplayer:
	return multiplayer as SceneMultiplayer

func host(player_name: String, color: String, settings: Dictionary, port := DEFAULT_PORT) -> Error:
	var peer := ENetMultiplayerPeer.new()
	var error := peer.create_server(port, MAX_CLIENTS)
	if error != OK:
		return error
	peer.get_host().compress(ENetConnection.COMPRESS_RANGE_CODER)
	multiplayer.multiplayer_peer = peer
	_start_upnp(port)
	_port = port
	match_settings = DEFAULT_MATCH_SETTINGS.duplicate()
	match_settings.merge(settings, true)
	phase = Phase.LOBBY
	_joined = true
	GameManager.Players.clear()
	_add_player(1, player_name, color)  # broadcasts the lobby, which starts the LAN beacon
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
	_joining = true
	_joined = false
	_message = ""
	return OK

# Call this on exit to menu, after a match ends, or when the host disappears.
func leave() -> void:
	_stop_upnp()
	if multiplayer.multiplayer_peer != null:
		multiplayer.multiplayer_peer.close()
	multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()
	GameManager.clear_data()
	match_settings = DEFAULT_MATCH_SETTINGS.duplicate()
	phase = Phase.NONE
	_joining = false
	_joined = false
	_loaded_peers.clear()
	_pending_joins.clear()
	lan_discovery.stop_advertising()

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

# --- Joining (authentication) --------------------------------------------------

# Both sides get this when a connection opens. The client speaks first.
func _on_peer_authenticating(network_id: int) -> void:
	if multiplayer.is_server():
		return
	_send_auth(network_id, {"version": game_version, "name": _pending_name, "color": _pending_color})

func _send_auth(network_id: int, message: Dictionary) -> void:
	_scene_multiplayer().send_auth(network_id, JSON.stringify(message).to_utf8_buffer())

func _on_auth_data(network_id: int, data: PackedByteArray) -> void:
	var message = JSON.parse_string(data.get_string_from_utf8())
	if not message is Dictionary:
		_scene_multiplayer().disconnect_peer(network_id)
		return
	if multiplayer.is_server():
		_on_join_request(network_id, message)
	else:
		_on_join_answer(network_id, message)

# Host: a client asks to join.
func _on_join_request(network_id: int, request: Dictionary) -> void:
	var refusal := _join_refusal(str(request.get("version", "")))
	if refusal != "":
		# Never complete_auth: the client leaves when it reads this, or auth_timeout drops it.
		_send_auth(network_id, {"refused": refusal})
		return
	_pending_joins[network_id] = _sanitize_join(request)
	_send_auth(network_id, {"accepted": true})
	_scene_multiplayer().complete_auth(network_id)

# Client: the host's answer.
func _on_join_answer(network_id: int, answer: Dictionary) -> void:
	if answer.has("refused"):
		# Deferred: don't swap the multiplayer peer out from inside its own callback.
		_fail_join.call_deferred(str(answer.refused))
		return
	_scene_multiplayer().complete_auth(network_id)

# Why this client can't join, or "" if it can. The version goes first: a different build
# can't be trusted to understand anything else.
func _join_refusal(client_version: String) -> String:
	if client_version != game_version:
		return "That game is running version %s. You have version %s." % [game_version, client_version]
	return _lobby_refusal()

func _lobby_refusal() -> String:
	if phase != Phase.LOBBY:
		return "That game has already started."
	if GameManager.Players.size() >= _max_players():
		return "That game is full."
	return ""

func _max_players() -> int:
	var map
	map = MapRegistry.get_map_by_scene_path(match_settings.map_path)
	return map.max_players if map != null else MAX_CLIENTS + 1

# The host keeps only what it needs from the request, trimmed.
func _sanitize_join(request: Dictionary) -> Dictionary:
	var player_name := str(request.get("name", "")).strip_edges().left(MAX_NAME_LENGTH)
	return {
		"name": player_name if player_name != "" else "Player",
		"color": str(request.get("color", "")),
	}

# Host: both sides finished auth. This is where a player enters the lobby.
func _on_peer_connected(network_id: int) -> void:
	if not multiplayer.is_server():
		return
	var pending_join = _pending_joins.get(network_id)
	_pending_joins.erase(network_id)
	# Auth passed a moment ago, but the host may have pressed Start (or filled up) since.
	if pending_join == null or _lobby_refusal() != "":
		_scene_multiplayer().disconnect_peer(network_id)
		return
	_add_player(network_id, pending_join.name, pending_join.color)

func _on_peer_authentication_failed(network_id: int) -> void:
	_pending_joins.erase(network_id)
	if not multiplayer.is_server() and network_id == 1:
		# auth_timeout: the host never answered. Most likely a build from before auth existed.
		_fail_join("Couldn't join. The host may be running a different version of the game.")

func set_pvp_enabled(enabled: bool) -> void:
	if multiplayer.is_server():
		match_settings.pvp_enabled = enabled
		_broadcast_lobby()

func set_win_condition(condition: int) -> void:
	if multiplayer.is_server():
		match_settings.win_condition = condition
		_broadcast_lobby()

# --- Lobby -------------------------------------------------------------------

func _add_player(network_id: int, player_name: String, color: String) -> void:
	if GameManager.Players.has(network_id):
		return
	var defaults := _mode_defaults()
	GameManager.Players[network_id] = {
		"name": player_name,
		"id": network_id,
		"player_id": defaults.player_id,  # which units this peer controls (Archon partners share one)
		"color": _free_color(color),
		"team": defaults.team,
	}
	_broadcast_lobby()

# The wanted color if it's a real color nobody has yet, otherwise the first free one.
# Called before the new player is in GameManager.Players.
func _free_color(wanted: String) -> String:
	var taken := {}
	for info in GameManager.Players.values():
		taken[info.color] = true
	if PlayerColorRegistry.get_option(wanted) != null and not taken.has(wanted):
		return wanted
	for option in PlayerColorRegistry.options:
		if not taken.has(option.id):
			return option.id
	return wanted  # more players than colors; can't happen with 4 players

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
	_update_advertising()
	lobby_changed.emit()

# Host -> clients. Clients replace their copy wholesale; they never work out
# teams or slots themselves.
@rpc("authority", "reliable")
func sync_lobby(players: Dictionary, settings: Dictionary) -> void:
	GameManager.Players = players
	match_settings = settings
	_joined = GameManager.Players.has(multiplayer.get_unique_id())
	if _joined:
		_joining = false
	lobby_changed.emit()

# --- LAN beacon (host) -------------------------------------------------------

# Advertise while the lobby is open, and only then. Called on every lobby change,
# so the player count in the beacon stays current.
func _update_advertising() -> void:
	if is_online() and multiplayer.is_server() and phase == Phase.LOBBY:
		lan_discovery.advertise(_beacon())
	else:
		lan_discovery.stop_advertising()

# What Find Game shows. Keep the keys in sync with LanDiscovery.parse_beacon().
func _beacon() -> Dictionary:
	var map
	map = MapRegistry.get_map_by_scene_path(match_settings.map_path)
	return {
		"game_name": match_settings.game_name,
		"host": GameManager.Players[1].name if GameManager.Players.has(1) else "",
		"map": map.display_name if map != null else "?",
		"mode": match_settings.mode,
		"players": GameManager.Players.size(),
		"max_players": _max_players(),
		"port": _port,
		"version": game_version,
	}

# --- Match start -------------------------------------------------------------

func start_match() -> void:
	if multiplayer.is_server():
		_loaded_peers.clear()
		load_match.rpc(match_settings.map_path)

@rpc("authority", "call_local", "reliable")
func load_match(map_scene_path: String) -> void:
	if not is_in_lobby():
		leave()
		_message = "Couldn't join the match. Try joining again."
		get_tree().change_scene_to_file(Screens.MULTIPLAYER_MENU)
		return
	phase = Phase.LOADING
	lan_discovery.stop_advertising()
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
	if not multiplayer.is_server() or phase != Phase.LOADING:
		return
	if _mark_loaded(multiplayer.get_remote_sender_id()):
		begin_match.rpc()

# True once every player in the lobby has reported. Checks who, not how many.
func _mark_loaded(network_id: int) -> bool:
	_loaded_peers[network_id] = true
	return _all_loaded()

func _all_loaded() -> bool:
	return GameManager.Players.keys().all(func(id): return _loaded_peers.has(id))

@rpc("authority", "call_local", "reliable")
func begin_match() -> void:
	phase = Phase.IN_MATCH
	get_tree().paused = false

# --- Disconnects -------------------------------------------------------------

func _on_peer_disconnected(network_id: int) -> void:
	if multiplayer.is_server():
		GameManager.Players.erase(network_id)
		_broadcast_lobby()
		# Someone left while loading. Everyone still here may already have reported in,
		# and nobody else is going to call _map_loaded() to notice.
		if phase == Phase.LOADING and _all_loaded():
			begin_match.rpc()
	peer_left.emit(network_id)

func _on_connection_failed() -> void:
	_fail_join("Couldn't reach that game. Check the address, and that port %d is open on the host." % DEFAULT_PORT)

func _on_server_disconnected() -> void:
	if not _joined:
		# Dropped before the host let us in (the host closed while we connected, or it
		# filled up in the same moment). Refusals with a reason arrive through auth instead.
		_fail_join("The host closed the connection.")
		return
	leave()
	# BaseMap pauses the tree until every peer has loaded. Don't take that pause into the menu.
	get_tree().paused = false
	_message = "The host closed the game."
	server_lost.emit()
	get_tree().change_scene_to_file(Screens.MULTIPLAYER_MENU)

# Ends a join attempt with a reason for Find Game. Several signals can report the same
# failure (refusal, auth timeout, connection failed, server disconnected); only the first counts.
func _fail_join(reason: String) -> void:
	if not _joining:
		return
	leave()  # also clears _joining
	_message = ""
	join_failed.emit(reason)

# --- UPNP -------------------------------------------------------------

func _start_upnp(port: int) -> void:
	if _upnp_thread != null:
		return
	_upnp_thread = Thread.new()
	_upnp_thread.start(_upnp_setup.bind(port))

# Runs on the thread: discover() can block for a couple of seconds.
func _upnp_setup(port: int) -> void:
	var upnp := UPNP.new()
	var address := ""
	if upnp.discover() == UPNP.UPNP_RESULT_SUCCESS \
			and upnp.get_gateway() != null and upnp.get_gateway().is_valid_gateway() \
			and upnp.add_port_mapping(port, port, "Lizardkin RTS", "UDP") == UPNP.UPNP_RESULT_SUCCESS:
		address = upnp.query_external_address()
	_upnp_done.call_deferred(upnp, port, address)

func _upnp_done(upnp: UPNP, port: int, address: String) -> void:
	_upnp_thread.wait_to_finish()
	_upnp_thread = null
	if address == "":
		print("[UPnP] Didn't work. Port forwarding or Tailscale still do.")
	elif phase == Phase.NONE:
		# The host left while UPnP was still working. Close the port again.
		upnp.delete_port_mapping(port, "UDP")
		return
	else:
		_upnp = upnp
		print("[UPnP] Port %d open. Internet address: %s" % [port, address])
	upnp_finished.emit(address)

func _stop_upnp() -> void:
	if _upnp != null:
		_upnp.delete_port_mapping(_port, "UDP")
		_upnp = null
