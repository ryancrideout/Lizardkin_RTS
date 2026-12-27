# Step 2.3-2.6: Lobby Rules and LAN Discovery, Code Notes (2026-11-29)

**Goes with:** `step2_multiplayer_menu.md` sections 2.3 (the rest), 2.4, 2.5 and 2.6. Follows `step2_screen_flow_code.md`, which covered the screens.
**Checked against:** `revamp_multiplayer_menu` after the 2026-11-29 fixes (`sync_lobby` sends `match_settings`, `_add_player` uses `_mode_defaults()`, `start_match()` takes no argument, `load_match` checks `is_in_lobby()`).

---

## 0. Does this finish Step 2?

Yes, apart from two items that are better decided later. Everything in `step2_multiplayer_menu.md`:

| Section | Item | Where |
|---|---|---|
| 2.1 | Four screens | Done (`step2_screen_flow_code.md`) |
| 2.2 | Modes as data | Done |
| 2.3 | `match_settings`, mode defaults, `start_match()`, mode change | Done |
| 2.3 | Lobby phase (`LOBBY` / `LOADING` / `IN_MATCH`) | **Here**, section 3 |
| 2.3 | Refuse joins: full, already started, wrong version, with a message | **Here**, sections 2-3 |
| 2.3 | Re-check the loaded count when someone leaves during loading | **Here**, section 3 |
| 2.3 | Duplicate colors | **Here**, section 3 |
| 2.4 | LAN discovery | **Here**, sections 4-5 |
| 2.5 | Leave / host closed / join refused messages | Done, except the refusal message, which is here |
| 2.6 | Saved name and color | Done |
| 2.6 | Delete `MultiplayerSetup` | Done |
| 2.6 | UPnP (optional) | **Here**, section 6. Skip it if you like |
| 2.6 | Web build: hide Multiplayer | **Not here.** It only matters if the web build is in the MVP, and that's an open question in `step4_mercenaries_mvp.md` 4.3 (Release). Decide it there. |
| 2.7 | Desync monitor tweak | Done |
| Done when | Manual checks | Section 8, plus Step 2's own list |

`PauseMenu`'s "Exit to main menu" going to the Title screen is in `cleanup_and_extras.md`. Step 2's "lands on a sensible screen" is already met.

---

## 1. Decisions

| Decision | Why |
|---|---|
| **Joining goes through Godot's authentication step** (`SceneMultiplayer.auth_callback`), not the `register_player` RPC. | Three reasons. (1) **Version check that works across versions.** Godot finds an RPC by its position in the node's list of RPC methods, so if two builds have different RPCs in `NetworkManager`, `register_player` can land on the wrong method. Auth messages are raw bytes, so a mismatched build gets a clear refusal instead of a confusing error. (2) **A refused peer never joins the game.** It doesn't receive RPCs and never shows up in `peer_connected`. (3) **A build from before this change** has no auth step, times out after 3 seconds, and gets "different version" instead of hanging on "Connecting...". |
| The host decides; the client just asks. | Same rule as everything else in the lobby. |
| The refusal reason travels as an auth message, and the **client disconnects itself** when it gets one. | Sending an RPC and then disconnecting the peer can drop the RPC before it's sent. If the client never leaves (old build), `auth_timeout` (3 s) drops it anyway. |
| The game version comes from **Project Settings → Application → Config → Version**. | One place, and it's what the itch.io build shows. Bump the end of it (`0.7.0-dev.2`, `.3`, ...) whenever you hand a build to someone. Builds with the same version are assumed to be compatible. |
| Duplicate color: the second player is **moved to the first free color**, not refused. | Refusing over a color is annoying, and the lobby shows the new color right away. Their saved color doesn't change. |
| `phase` only matters on the host. | Clients follow along through `load_match` / `begin_match`, but nothing on a client reads it. |
| `LanDiscovery` is a child of `NetworkManager` and **doesn't know about the lobby**. `NetworkManager` gives it the beacon. | Keeps the seam from 2.4: Find Game only sees `games_changed` and a list, so the Go server can provide the same thing later. |
| `games_changed` only fires when something **visible** changes. | The beacon comes every second. Rebuilding the list every second would keep clearing the player's selection. |

---

## 2. Project setting: game version

**Project → Project Settings → Application → Config → Version:** `0.7.0-dev.1`.

Check it in `project.godot` afterwards: under `[application]` there should be `config/version="0.7.0-dev.1"`. Both instances on one machine run the same project, so they always match. That's expected.

---

## 3. `src/globals/NetworkManager.gd`

Full replacement. What changed from the current file:

- **Joining uses authentication.** `register_player` and `_on_connected_to_server` are gone. The client sends `{version, name, color}` as auth data. The host answers with `{accepted}` or `{refused: reason}`. Players are added in `_on_peer_connected`, once both sides have finished.
- `phase` (`NONE` / `LOBBY` / `LOADING` / `IN_MATCH`), set by `host()`, `load_match()`, `begin_match()` and `leave()`.
- `_join_refusal()` / `_lobby_refusal()`: wrong version, already started, full.
- `_free_color()` for duplicate colors, used by `_add_player()`.
- `_on_peer_disconnected` starts the match if everyone left has already loaded. `_all_loaded()` split out of `_mark_loaded()`.
- `_joining` makes sure a join attempt fails **once**. Several signals can report the same failure (refusal, auth timeout, connection failed, server disconnected). Only the first one counts.
- The LAN beacon: `lan_discovery`, `_beacon()`, `_update_advertising()`.
- `_on_server_disconnected`'s "not joined yet" branch no longer reads `_message`. Refusals now arrive through auth.

```gdscript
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

enum Phase { NONE, LOBBY, LOADING, IN_MATCH }

const DEFAULT_PORT := 8910
const MAX_CLIENTS := 3  # host + 3 = 4 players
const MAX_NAME_LENGTH := 16  # the host trims names; don't trust the client's UI to have done it

const DEFAULT_MATCH_SETTINGS := {
	"game_name": "",
	"map_path": "",
	"mode": MapInfo.Mode.HEAD_TO_HEAD,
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
	_port = port
	match_settings = settings.duplicate()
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
	# A JSON instance, not JSON.parse_string(), so junk from a stranger doesn't print engine errors.
	var json := JSON.new()
	var message = json.data if json.parse(data.get_string_from_utf8()) == OK else null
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
	var map := MapRegistry.get_map_by_scene_path(match_settings.map_path)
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
	var join = _pending_joins.get(network_id)
	_pending_joins.erase(network_id)
	# Auth passed a moment ago, but the host may have pressed Start (or filled up) since.
	if join == null or _lobby_refusal() != "":
		_scene_multiplayer().disconnect_peer(network_id)
		return
	_add_player(network_id, join.name, join.color)

func _on_peer_authentication_failed(network_id: int) -> void:
	_pending_joins.erase(network_id)
	if not multiplayer.is_server() and network_id == 1:
		# auth_timeout: the host never answered. Most likely a build from before auth existed.
		_fail_join("Couldn't join. The host may be running a different version of the game.")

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
	var map := MapRegistry.get_map_by_scene_path(match_settings.map_path)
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
```

Notes:

- **`_fail_join` now does nothing unless a join is in progress.** It used to run whenever it was called. Two cases where that matters:
  - **Back on Find Game** calls `leave()`, which clears `_joining`, so a failure that arrives late can't overwrite the screen.
  - **The client quitting mid-match** (the `step2_screen_flow_code.md` section 3 note): `_joining` is already false, so nothing happens. Before, a `join_failed` fired that nobody listened to.
- **The duplicate-colors fix changes existing tests a little.** `test_lobby.gd` passes `"orange"`, which isn't a real color id (the ids are `"0"`, `"1"`, ...). It now gets swapped for a real color. No existing test checks the color, so they still pass.
- **`auth_timeout`** is 3 seconds by default. Over the internet the auth round trip is two messages, which is plenty. If someone on a bad connection gets the "different version" message by mistake, raise it in `_ready()` with `_scene_multiplayer().auth_timeout = 5.0`.
- **Rare race, left alone:** two clients pass auth for the last slot at the same moment. The second is dropped in `_on_peer_connected` and sees "The host closed the connection." instead of "full". Not worth extra code with 2-4 players.
- **A refused client already on Find Game** never loads anything, never gets an RPC, and the host's lobby never changes. Watch for that in the manual checks.

---

## 4. `src/globals/LanDiscovery.gd` (new)

Not an autoload. `NetworkManager` creates it in `_ready()` (section 3). It runs while the tree is paused because it inherits `NetworkManager`'s `PROCESS_MODE_ALWAYS`.

```gdscript
extends Node

class_name LanDiscovery

# LAN game discovery (step2_multiplayer_menu.md 2.4). A host with an open lobby broadcasts a
# small JSON beacon once a second. Find Game listens and keeps a list of what it hears.
# Knows nothing about the lobby: NetworkManager hands it the beacon to send.

signal games_changed(games: Array)

const PORT := 8911               # ENet uses 8910
const BROADCAST_INTERVAL := 1.0
const TIMEOUT_MSEC := 3000       # a game not heard from in this long is gone
const MAX_PACKET_SIZE := 1024    # a beacon is ~200 bytes; anything bigger isn't ours

var _advertiser: PacketPeerUDP = null
var _beacon: Dictionary = {}
var _broadcast_time := 0.0

var _listener: PacketPeerUDP = null
var _games: Dictionary = {}      # "address:port" -> entry (see parse_beacon)
var _last_seen: Dictionary = {}  # "address:port" -> msec

func _process(delta: float) -> void:
	if _advertiser != null:
		_broadcast_time += delta
		if _broadcast_time >= BROADCAST_INTERVAL:
			_broadcast_time = 0.0
			_advertiser.put_packet(JSON.stringify(_beacon).to_utf8_buffer())
	if _listener != null:
		_poll_listener()

# --- Host side ---------------------------------------------------------------

# Starts broadcasting, or just updates what's sent if already running.
func advertise(beacon: Dictionary) -> void:
	_beacon = beacon
	if _advertiser != null:
		return
	_advertiser = PacketPeerUDP.new()
	_advertiser.set_broadcast_enabled(true)
	_advertiser.set_dest_address("255.255.255.255", PORT)
	_broadcast_time = BROADCAST_INTERVAL  # first beacon goes out on the next frame

func stop_advertising() -> void:
	if _advertiser != null:
		_advertiser.close()
		_advertiser = null

# --- Find Game side ----------------------------------------------------------

func start_listening() -> Error:
	if _listener != null:
		return OK
	_listener = PacketPeerUDP.new()
	var error := _listener.bind(PORT)
	if error != OK:
		_listener = null
	return error

func stop_listening() -> void:
	if _listener != null:
		_listener.close()
		_listener = null
	_games.clear()
	_last_seen.clear()

func get_games() -> Array:
	return _games.values()

func _poll_listener() -> void:
	var now := Time.get_ticks_msec()
	var changed := false
	while _listener.get_available_packet_count() > 0:
		var packet := _listener.get_packet()
		# get_packet_ip() is the sender of the packet just read, so it has to come after get_packet().
		var entry := parse_beacon(packet, _listener.get_packet_ip())
		if not entry.is_empty():
			changed = _record(entry, now) or changed
	changed = _prune(now) or changed
	if changed:
		games_changed.emit(get_games())

# One packet -> one Find Game entry, or {} if it isn't a valid beacon.
# JSON numbers arrive as floats, so they're cast to int here, once.
func parse_beacon(packet: PackedByteArray, address: String) -> Dictionary:
	if packet.size() > MAX_PACKET_SIZE:
		return {}
	# A JSON instance, not JSON.parse_string(): the static version prints an engine error for
	# every bad packet, and anything on the LAN can send junk to this port once a second.
	var json := JSON.new()
	if json.parse(packet.get_string_from_utf8()) != OK:
		return {}
	var data = json.data
	if not data is Dictionary:
		return {}
	for key in ["game_name", "host", "map", "mode", "players", "max_players", "port", "version"]:
		if not data.has(key):
			return {}
	return {
		"game_name": str(data.game_name),
		"host": str(data.host),
		"map": str(data.map),
		"mode": int(data.mode),
		"players": int(data.players),
		"max_players": int(data.max_players),
		"port": int(data.port),
		"version": str(data.version),
		"address": address,
	}

# Returns true if this is a new game, or something shown about it changed.
func _record(entry: Dictionary, now_msec: int) -> bool:
	var key := "%s:%d" % [entry.address, entry.port]
	var changed := not _games.has(key) or _games[key] != entry
	_games[key] = entry
	_last_seen[key] = now_msec
	return changed

# Drops games not heard from in TIMEOUT_MSEC. Returns true if any were dropped.
func _prune(now_msec: int) -> bool:
	var removed := false
	for key in _last_seen.keys():
		if now_msec - _last_seen[key] > TIMEOUT_MSEC:
			_last_seen.erase(key)
			_games.erase(key)
			removed = true
	return removed
```

Gotchas:

- **Firewall.** Windows asks the first time Find Game listens (UDP 8911) and the first time a host opens ENet (UDP 8910). Allow both on private networks. If you clicked "Cancel" once, the rule exists as *blocked*. Fix it in *Windows Defender Firewall → Allow an app*.
- **Several network adapters** (VirtualBox, Hyper-V, WSL, VPNs, Tailscale): Windows may send the broadcast out of the wrong one, and nobody hears it. Join by IP still works. If it happens on your machine, disabling the extra adapter is the quick test.
- **Guest Wi-Fi and some mesh networks block broadcasts** (`step2_multiplayer_menu.md` 2.4). Join by IP still works.
- **Two Find Game screens on one machine:** only one can listen on 8911. The second shows the "port busy" message (section 5) and can still join by IP. One host + one Find Game on the same machine is fine.
- `Dictionary != Dictionary` compares contents in Godot 4, which is what `_record` needs.

---

## 5. `ui/multiplayer/FindGame.gd` changes

Replace `_ready()`, `_show_games()` and `_on_refresh_button_pressed()`, and add `_exit_tree()` and `_game_key()`. The rest stays as it is.

```gdscript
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

func _on_refresh_button_pressed() -> void:
	# The list already updates by itself. This is for players who expect a button.
	_show_games(NetworkManager.lan_discovery.get_games())
```

`parse_beacon` already turned `mode` and `port` into ints, so the old `int(game.mode)` cast is gone. `_on_join_button_pressed`'s `int(game.port)` is still fine to leave.

The status label can say "port is busy" and then "Connecting to ..." when you join by IP. That's fine.

---

## 6. UPnP (optional)

`multiplayer_sync.md` Part 3.2, step 2. It tries to open the port on the host's router automatically, so a friend can join over the internet without port forwarding. Routers often have it turned off, so it's a bonus, not a replacement. **Skip this section if you'd rather keep port forwarding / Tailscale for the MVP.** Nothing else depends on it.

Add to `NetworkManager.gd`:

```gdscript
signal upnp_finished(external_address: String)  # "" if it didn't work

var _upnp: UPNP = null       # set while a port mapping is open
var _upnp_thread: Thread = null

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
```

Hook it up:
- In `host()`, after `multiplayer.multiplayer_peer = peer`: `_start_upnp(port)`.
- In `leave()`, at the top: `_stop_upnp()`.

Notes:
- `delete_port_mapping` talks to the router, so `leave()` may hitch for a moment. Only when UPnP worked.
- **Quitting the game from the window's X skips `leave()`**, so the mapping stays open on the router until the router drops it. Harmless (the game isn't listening any more). If it bothers you, call `_stop_upnp()` from `_notification(what)` on `NOTIFICATION_WM_CLOSE_REQUEST`.
- **Showing the address:** the host has to tell their friend the internet address. `upnp_finished` gives it to you. The smallest version is a label in the Lobby (host only) that the signal fills in. Without UPnP, the host looks it up on a "what's my IP" site.

---

## 7. Tests

Per the test exception, the code is written out here for you to type in.

### 7.1 `tests/unit/test_lobby.gd`

Replace both hooks (adds `phase` and `_pending_joins`):

```gdscript
func before_each():
	GameManager.Players = {}
	NetworkManager.match_settings = NetworkManager.DEFAULT_MATCH_SETTINGS.duplicate()
	NetworkManager.phase = NetworkManager.Phase.NONE

func after_each():
	GameManager.Players = {}
	NetworkManager.match_settings = NetworkManager.DEFAULT_MATCH_SETTINGS.duplicate()
	NetworkManager.phase = NetworkManager.Phase.NONE
	NetworkManager._loaded_peers.clear()
	NetworkManager._pending_joins.clear()
```

Append:

```gdscript
# --- Refusing joins ----------------------------------------------------------

const TEST_MAP_PATH := "res://maps/MultiplayerTestMap/MultiplayerTestMap.tscn"  # max_players = 2

func _open_lobby() -> void:
	NetworkManager.match_settings.map_path = TEST_MAP_PATH
	NetworkManager.phase = NetworkManager.Phase.LOBBY
	NetworkManager._add_player(1, "Host", "")

func test_join_is_accepted_in_an_open_lobby():
	_open_lobby()
	assert_eq(NetworkManager._join_refusal(NetworkManager.game_version), "")

func test_join_is_refused_on_a_version_mismatch():
	_open_lobby()
	assert_string_contains(NetworkManager._join_refusal("some-other-build"), "version")

func test_version_is_checked_before_anything_else():
	_open_lobby()
	NetworkManager.phase = NetworkManager.Phase.IN_MATCH
	assert_string_contains(NetworkManager._join_refusal("some-other-build"), "version",
		"a different build gets the version message, not 'already started'")

func test_join_is_refused_once_the_match_is_loading():
	_open_lobby()
	NetworkManager.phase = NetworkManager.Phase.LOADING
	assert_eq(NetworkManager._join_refusal(NetworkManager.game_version), "That game has already started.")

func test_join_is_refused_when_the_lobby_is_full():
	_open_lobby()
	NetworkManager._add_player(200, "A", "")
	assert_eq(NetworkManager._join_refusal(NetworkManager.game_version), "That game is full.")

func test_join_request_name_is_trimmed_and_defaulted():
	var long_name := NetworkManager._sanitize_join({"name": "  An Extremely Long Player Name  ", "color": "3"})
	assert_eq(long_name.name.length(), NetworkManager.MAX_NAME_LENGTH)
	assert_eq(long_name.color, "3")
	var empty := NetworkManager._sanitize_join({})
	assert_eq(empty.name, "Player")
	assert_eq(empty.color, "")

# --- Duplicate colors --------------------------------------------------------

func _color(index: int) -> String:
	return PlayerColorRegistry.options[index].id

func test_a_free_color_is_kept():
	NetworkManager._add_player(1, "Host", _color(0))
	NetworkManager._add_player(200, "A", _color(5))
	assert_eq(GameManager.Players[200].color, _color(5))

func test_a_taken_color_moves_to_the_first_free_one():
	NetworkManager._add_player(1, "Host", _color(0))
	NetworkManager._add_player(200, "A", _color(0))
	assert_eq(GameManager.Players[1].color, _color(0), "the first pick keeps it")
	assert_eq(GameManager.Players[200].color, _color(1))

func test_an_unknown_color_becomes_a_real_one():
	NetworkManager._add_player(1, "Host", "not-a-color")
	assert_eq(GameManager.Players[1].color, _color(0))

func test_a_color_frees_up_when_its_player_leaves():
	NetworkManager._add_player(1, "Host", _color(0))
	NetworkManager._add_player(200, "A", _color(1))
	NetworkManager._on_peer_disconnected(200)
	NetworkManager._add_player(300, "B", _color(1))
	assert_eq(GameManager.Players[300].color, _color(1))

# --- Leaving during loading --------------------------------------------------

func test_a_peer_leaving_during_loading_starts_the_match_for_the_rest():
	_two_player_lobby()
	NetworkManager.phase = NetworkManager.Phase.LOADING
	NetworkManager._mark_loaded(1)
	NetworkManager._on_peer_disconnected(200)  # 200 never loaded
	assert_eq(NetworkManager.phase, NetworkManager.Phase.IN_MATCH,
		"the host starts the match instead of waiting forever")

func test_a_peer_leaving_the_lobby_does_not_start_anything():
	_two_player_lobby()
	NetworkManager.phase = NetworkManager.Phase.LOBBY
	NetworkManager._on_peer_disconnected(200)
	assert_eq(NetworkManager.phase, NetworkManager.Phase.LOBBY)
```

`test_a_peer_leaving_during_loading...` calls `begin_match.rpc()` for real. On the offline peer, `call_local` runs it here, which also sets `get_tree().paused = false`. GUT runs unpaused, so that's harmless.

### 7.2 `tests/unit/test_lan_discovery.gd` (new)

No sockets. It tests parsing and the list's bookkeeping directly.

```gdscript
extends GutTest

# LanDiscovery's beacon parsing and game list, without opening any sockets.

var lan: LanDiscovery

func before_each():
	lan = LanDiscovery.new()
	add_child_autofree(lan)

func _beacon(overrides := {}) -> Dictionary:
	var beacon := {
		"game_name": "Host's game",
		"host": "Host",
		"map": "Multiplayer Test Map",
		"mode": 1,
		"players": 1,
		"max_players": 2,
		"port": 8910,
		"version": "0.7.0-dev.1",
	}
	beacon.merge(overrides, true)
	return beacon

func _packet(data) -> PackedByteArray:
	return JSON.stringify(data).to_utf8_buffer()

func _entry(overrides := {}) -> Dictionary:
	return lan.parse_beacon(_packet(_beacon(overrides)), "192.168.1.20")

# --- Parsing -----------------------------------------------------------------

func test_valid_beacon_becomes_an_entry_with_the_sender_address():
	var entry := _entry()
	assert_eq(entry.game_name, "Host's game")
	assert_eq(entry.address, "192.168.1.20")

func test_numbers_come_back_as_ints():
	var entry := _entry()
	assert_eq(typeof(entry.mode), TYPE_INT, "JSON gives floats; MODE_NAMES needs int keys")
	assert_eq(typeof(entry.port), TYPE_INT)
	assert_eq(entry.port, 8910)

func test_garbage_is_ignored():
	assert_eq(lan.parse_beacon("not json at all".to_utf8_buffer(), "1.2.3.4"), {})

func test_json_that_is_not_an_object_is_ignored():
	assert_eq(lan.parse_beacon(_packet([1, 2, 3]), "1.2.3.4"), {})

func test_beacon_missing_a_field_is_ignored():
	var beacon := _beacon()
	beacon.erase("version")
	assert_eq(lan.parse_beacon(_packet(beacon), "1.2.3.4"), {})

func test_oversized_packet_is_ignored():
	var huge := _beacon({"game_name": "x".repeat(LanDiscovery.MAX_PACKET_SIZE)})
	assert_eq(lan.parse_beacon(_packet(huge), "1.2.3.4"), {})

# --- The list ----------------------------------------------------------------

func test_new_game_counts_as_a_change():
	assert_true(lan._record(_entry(), 1000))
	assert_eq(lan.get_games().size(), 1)

func test_same_beacon_again_is_not_a_change():
	lan._record(_entry(), 1000)
	assert_false(lan._record(_entry(), 2000), "a repeat beacon must not rebuild Find Game's list")

func test_player_count_change_is_a_change():
	lan._record(_entry(), 1000)
	assert_true(lan._record(_entry({"players": 2}), 2000))
	assert_eq(lan.get_games()[0].players, 2)

func test_two_hosts_on_one_machine_are_two_games():
	lan._record(_entry(), 1000)
	lan._record(_entry({"port": 8920}), 1000)
	assert_eq(lan.get_games().size(), 2)

func test_game_is_kept_until_the_timeout():
	lan._record(_entry(), 1000)
	assert_false(lan._prune(1000 + LanDiscovery.TIMEOUT_MSEC))
	assert_eq(lan.get_games().size(), 1)

func test_game_is_dropped_after_the_timeout():
	lan._record(_entry(), 1000)
	assert_true(lan._prune(1000 + LanDiscovery.TIMEOUT_MSEC + 1))
	assert_eq(lan.get_games().size(), 0)

func test_a_fresh_beacon_resets_the_timeout():
	lan._record(_entry(), 1000)
	lan._record(_entry(), 3500)
	assert_false(lan._prune(5000), "heard from 1.5 s ago")
```

---

## 8. Manual checks

Build order: section 2 (version) → 3 (`NetworkManager`) → run GUT → 4 + 5 (LAN discovery) → run GUT → 6 (optional).

**After section 3:**
- [ ] Two instances, join by IP → both lobbies list both players. Find Game switches to the Lobby by itself.
- [ ] Both pick the same color → the joiner shows a different color in both lobbies. In the match, the units have that color.
- [ ] Lobby full (2/2 on the test map) → a third instance joining by IP gets "That game is full." on Find Game. The host's lobby never shows it.
- [ ] Host starts, a third instance tries to join → "That game has already started." The match on the other two isn't affected (no errors on the host, desync monitor quiet).
- [ ] Change the version in Project Settings, export or run a second copy, join → "That game is running version X. You have version Y."
- [ ] Join a build from before this change (or the other way around) → "Couldn't join. The host may be running a different version of the game." after ~3 s. Not stuck on "Connecting...".
- [ ] Close the joiner's window while the map is loading (hard to hit; a breakpoint in `BaseMap._ready()` on the joiner helps) → the host's match starts on its own instead of staying paused.
- [ ] Back during "Connecting..." → Multiplayer Menu, and no message appears on it later.

**After sections 4 + 5:**
- [ ] One machine: A hosts, B opens Find Game → A's game shows up within ~1 s with name, map, mode, 1/2, host name.
- [ ] B selects it and the list updates (another player joins A) → B's selection stays.
- [ ] A leaves the lobby → the game disappears from B's list within ~3 s.
- [ ] A starts the match → the game disappears from any Find Game screen within ~3 s.
- [ ] Second machine on the LAN sees and joins the game (Windows firewall prompt on the first run on each machine).
- [ ] Two Find Game screens on one machine → the second shows the "port is busy" message and Join by IP still works.
- [ ] Double-clicking a game in the list joins it.

**After section 6 (if you do it):**
- [ ] Hosting prints either "Port 8910 open. Internet address: ..." or "Didn't work". Nothing hangs while it runs.
- [ ] Leaving the lobby removes the mapping (the router's UPnP page, if it has one, shows it gone).

Then Step 2's own "Done when" list in `step2_multiplayer_menu.md`.
