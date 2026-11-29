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
	var changed
	changed = not _games.has(key) or _games[key] != entry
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
