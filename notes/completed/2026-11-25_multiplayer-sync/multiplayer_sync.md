# Multiplayer Sync Pass: Co-Op, Archon, Head-to-Head (2026-11-25)

**Status:** Parts 1.1-1.7 and 2.1 written on `multiplayer_improvements` (2026-11-27), mostly untested. The remaining work is split into four steps in `notes/2026-11-27_multiplayer-mvp/` (start with `00_overview.md`). This doc stays the netcode reference.
**Roadmap:** Phase 7, "Robust Multiplayer tuning to allow for Hide & Seek". Do this after the Player refactor (`notes/2026-11-25_player-refactor/player_refactor.md`) and before the Hide & Seek MVP.
**Out of scope:** the Go lobby/matchmaking server. It comes later, and this plan is set up so it can plug in (Part 3.2).
**Supersedes** the still-open items in `notes/notes_multiplayer.md` (`start_game` authority, disconnect handling, placeholder lobby, unit sync). Once this is done, move that file to `notes/completed/`.
**Goal:** 2-4 players over LAN (and over the internet via a VPN, Part 3.2) can play Head-to-Head, Co-Op and Archon without the game state drifting apart. When something does drift, you can tell whether it was a network hiccup or a real bug.

---

## Part 0: How it works today (checked against the code, 2026-11-25)

The model is **host-authoritative state sync with client-side simulation**. It isn't lockstep, and shouldn't become lockstep (see `notes/completed/2026-07-25_future-architecture-considerations/simulation_and_networking_model.md`).

| Thing | Who decides | How it reaches other peers |
|---|---|---|
| Commands | The owning peer | `Player.issue_units_command`, `any_peer` RPC. Every peer runs the command on its own copy of the selection |
| Selection | The owning peer | Three `any_peer` RPCs mirror it to every peer (the Player refactor's Step 5 removes this) |
| Unit position | Host | Per-unit `MultiplayerSynchronizer`, `.:position`, `replication_mode = 2` (ON_CHANGE, sent **reliably**), no interval set |
| Movement, pathing, targeting, state machine | **Every peer, independently** | Not synced. The host's position updates overwrite client positions |
| Damage | Host (`Unit.deal_damage()` returns early off-host) | `HealthComponent.receive_damage`, `authority` RPC |
| Death, bounty | Host | `set_dying_state`, `GameManager.sync_score_bounty`, `authority` RPCs |
| Lost attack target (fog) | Host | `lose_attack_target`, `authority` RPC |
| Combo payout | **Every peer, on its own timer** | Not synced (Part 1.5) |
| Fog of war | Each peer, per team, visual only | Not synced (doesn't need to be) |
| Lobby (names, colors, teams) | **Each peer works out `team` locally** | `send_player_information`, `any_peer`, rebroadcast by the host |
| Player slot (`player_id`) | **Each peer, from dictionary order** in `BaseMap._instantiate_players()` | Not synced |
| Match start | Any peer can call it (`start_game` is `any_peer`) | RPC. Every peer loads the map on its own schedule |
| Disconnect | Nobody | `peer_disconnected` only prints |
| Leaving a match | Nobody | Nothing ever closes the ENet peer. `multiplayer_peer` is only ever *set*, never reset (grep: only `MultiplayerSetup.gd:78,88`) |

Already fixed and fine as they are: the `randf()` stagger and sidestep are deterministic now (name hash). `AnimationPlayer` and both unit timers run on the Physics callback in all four unit scenes (`callback_mode_process = 0` / `process_callback = 0`). Damage, death and bounty are host-only.

---

## Part 1: Foundation (every mode needs this)

### 1.1 A `NetworkManager` autoload

Right now the ENet peer, its signals and the lobby state all live on the `MultiplayerSetup` screen. When the game starts that screen is just hidden (`self.hide()`), not freed, and it's the only thing listening for disconnects. Move all of it into an autoload so the menus are UI only. This is also the one place the Go server will plug into later: it hands back an address, and you call `NetworkManager.join(ip, port)`.

New file `src/globals/NetworkManager.gd`, registered as an autoload named `NetworkManager`:

```gdscript
extends Node

# Owns the ENet peer, the lobby, and match start. Menus call into this; they never
# touch `multiplayer` directly. The lobby lives in GameManager.Players, keyed by
# network (peer) id, and only the host ever writes it.

signal lobby_changed
signal join_failed
signal server_lost
signal peer_left(network_id: int)

const DEFAULT_PORT := 8910
const MAX_CLIENTS := 3  # host + 3 = 4 players

func _ready() -> void:
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	multiplayer.connected_to_server.connect(_on_connected_to_server)
	multiplayer.connection_failed.connect(func(): join_failed.emit())
	multiplayer.server_disconnected.connect(_on_server_disconnected)

var _pending_name := ""
var _pending_color := ""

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

func start_match(map_scene_path: String) -> void:
	if multiplayer.is_server():
		load_match.rpc(map_scene_path)

@rpc("authority", "call_local", "reliable")
func load_match(map_scene_path: String) -> void:
	GameManager.set_game_type(GameManager.MULTI_PLAYER)
	GameManager.is_loaded_game = false
	GameManager.current_map_scene_path = map_scene_path
	get_tree().change_scene_to_file(map_scene_path)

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
```

Notes:
- `load_match` uses `change_scene_to_file`, which **frees** the lobby screen instead of hiding it. That's the behavior you want now that nothing important lives there.
- `GameManager.Players` keys stay as they are: network id in multiplayer, `0` in single player (`MapSetup.gd`). The value shape doesn't change either.
- `MAX_CLIENTS` was `4` before (5 players). **Decided 2026-11-25: 4 players max**, so 3 clients.
- `GameManager.clear_data()` already frees the score managers. `leave()` makes sure every exit path also resets the peer.

`MultiplayerSetup.gd` then becomes UI only: an **IP `LineEdit`** (this replaces the exported `ip_address`), a name `LineEdit` (this replaces "HostMasterDarius" / "Name_Name"), the color dropdown, a player list that rebuilds on `NetworkManager.lobby_changed`, and a Start button that only the host sees, which calls `NetworkManager.start_match(...)`. Per-player team/slot dropdowns (host only) for Part 2 can come later in the same screen.

`PauseMenu._on_exit_to_main_menu_pressed()` and `_on_exit_game_pressed()`: call `NetworkManager.leave()` when `GameManager.get_game_type() == GameManager.MULTI_PLAYER`. Also check the `_on_options_pressed` TODO ("disconnect from Multiplayer, if needed?"). Opening Options mid-match frees the current scene (`PauseMenu.gd:51`). In multiplayer that drops you out of the match without telling anyone, so the simplest fix is to hide the Options button in multiplayer the same way Restart/Save/Load are already hidden.

### 1.2 Player node names and authority

Two things RPCs depend on that are only true today by luck:

1. **Node names must match on every peer.** RPCs find their target by node path. `BaseMap` adds every `Player.tscn` instance as a child without a name, so the second and later ones get auto-generated names. Commands work today, so those names must be lining up, but I'm not certain Godot guarantees that across peers. Set the names explicitly. It costs one line.
2. **Each Player node's multiplayer authority should be its owner's peer.** Today only the empty `MultiplayerSynchronizer` child gets `network_id`, and the Player node itself stays on the default (1, the host). That's why every Player RPC has to be `any_peer`. Give the whole Player node the owner's authority and those RPCs can become `authority`, which means Godot itself rejects a command sent by the wrong peer.

In `BaseMap._instantiate_players()` (full rewrite, including the Archon change from Part 2.3):

```gdscript
var player_map = {}      # player_id -> the Player node that owns that slot's units
var players: Array = []  # every Player node, one per peer (Archon partners share a player_id)

func _instantiate_players():
	GameManager.reset_teams()
	# If we have no PackedScene, load the scene manually.
	if PlayerScene == null:
		PlayerScene = preload("res://src/player/Player.tscn")

	# Map each player's chosen/assigned team value to a compact 0..n-1 team index,
	# since GameManager.Teams is keyed sequentially by instantiate_teams().
	# Sorted keys, so every peer walks the players in the same order.
	var keys = GameManager.Players.keys()
	keys.sort()
	var team_index_by_team_value = {}
	for key in keys:
		var team_value = GameManager.Players[key].team
		if not team_index_by_team_value.has(team_value):
			team_index_by_team_value[team_value] = team_index_by_team_value.size()
	GameManager.instantiate_teams(team_index_by_team_value.size())

	for key in keys:
		var info = GameManager.Players[key]
		var current_player = PlayerScene.instantiate()
		var team_index = team_index_by_team_value[info.team]
		current_player.name = "Player_%d" % info.id
		current_player.player_id = info.player_id  # host-assigned in MP, 0 in SP
		current_player.team = team_index
		current_player.player_color = info.color
		current_player.network_id = info.id
		info.team = team_index
		GameManager.Teams[team_index].players.append(current_player)
		add_child(current_player)
		players.append(current_player)
		# Archon: the first controller of a slot owns its units. The partner shares
		# the same player_id, team and color, so either one would do.
		if not player_map.has(info.player_id):
			player_map[info.player_id] = current_player
```

And `_initialize_player_cameras()` loops over `players` instead of `player_map`, so an Archon partner gets a camera, minimap and fog too:

```gdscript
func _initialize_player_cameras():
	for player in players:
		player.camera.set_camera_parameters()
		player.command_card_ui.minimap_panel.recalculate_draw_rect()
		player.command_card_ui.minimap_panel.set_camera(player.camera)
		var saved_explored_cells = GameManager.Teams[player.team].get("explored_cells", {})
		player.fog_of_war.initialize(player.team, saved_explored_cells)
		player.command_card_ui.minimap_panel.set_fog_of_war(player.fog_of_war)
```

`_instantiate_data_from_load()` (single player only) should also `players.append(child)` next to its `player_map[child.player_id] = child` line.

In `Player._ready()`, set authority on the node itself (recursive by default, so it covers `CommandIssuer` and the synchronizer). It goes here and not in `BaseMap` because the save/load path also creates Players:

```gdscript
func _ready():
	set_multiplayer_authority(network_id)
	var local := is_local()
	...

func is_local() -> bool:
	return is_multiplayer_authority()
```

You can now delete the Player's `MultiplayerSynchronizer` (its replication config is empty, so it was only there to hold the authority id). Remove the node from `Player.tscn` too.

Then tighten the RPC modes:

| RPC | Was | Becomes |
|---|---|---|
| `CommandIssuer.apply_command` | `any_peer` | `authority` (the owning peer is now the authority) |
| `MultiplayerSetup.start_game` | `any_peer` | deleted; replaced by `NetworkManager.load_match` (`authority`) |
| `MultiplayerSetup.send_player_information` | `any_peer`, trusts the `id` argument | deleted; replaced by `register_player` (uses the sender id) and `sync_lobby` (`authority`) |
| Player selection RPCs | `any_peer` | already gone after the refactor's Step 5 |

After this, the only `any_peer` RPC left is `register_player`, and it does nothing unless it's running on the host.

**Single player check:** in single player the peer is an `OfflineMultiplayerPeer` with unique id 1, and `MapSetup` gives the human `"id": 1`, so `is_multiplayer_authority()` is true exactly as before. Tests call `apply_command(...)` directly (not `.rpc`), so the RPC mode doesn't affect them.

### 1.3 A synchronized match start

`load_match` makes every peer load the map on its own schedule. The host can finish first and start sending position updates and RPCs for units a client hasn't created yet. That logs "node not found" errors at best, and loses the first commands at worst. Fix it with a ready check. `BaseMap` already pauses the tree while it sets up. In multiplayer, keep it paused until the host says go.

In `BaseMap`:

```gdscript
var _ready_peers: Dictionary = {}

func _ready():
	# Pause the game while we load everything.
	get_tree().paused = true
	# ... everything that's already here, unchanged ...
	if GameManager.is_loaded_game:
		GameManager.resume_all_combo_timers()

	if NetworkManager.is_online():
		# Stay paused until every peer has the map loaded.
		_report_ready.rpc_id(1)
	else:
		get_tree().paused = false

# Every peer -> host (including the host itself, via rpc_id(1)).
@rpc("any_peer", "call_local", "reliable")
func _report_ready() -> void:
	if not multiplayer.is_server():
		return
	_ready_peers[multiplayer.get_remote_sender_id()] = true
	if _ready_peers.size() >= GameManager.Players.size():
		_begin_match.rpc()

@rpc("authority", "call_local", "reliable")
func _begin_match() -> void:
	get_tree().paused = false
```

`BaseMap` needs `process_mode = PROCESS_MODE_ALWAYS` **only if** RPCs turn out not to arrive while the tree is paused. I believe they do (RPC delivery isn't a process callback), but check it the first time you run this: if the game never unpauses, that's the cause.

### 1.4 Disconnects

Rule: **never free a Player node mid-match.** Units hold their owner as a node reference (`unit.unit_owner`), and the minimap, fog and targeting all read `unit_owner.team` and `unit_owner.player_color`. If a peer leaves, their Player node stays, and their units stop.

In `BaseMap._ready()`: `NetworkManager.peer_left.connect(_on_peer_left)`, then:

```gdscript
func _on_peer_left(network_id: int) -> void:
	# Host decides, every peer applies, same as deaths.
	if multiplayer.is_server():
		_apply_peer_left.rpc(network_id)

@rpc("authority", "call_local", "reliable")
func _apply_peer_left(network_id: int) -> void:
	var leaving_player_id := -1
	for player in players:
		if player.network_id == network_id:
			leaving_player_id = player.player_id
	if leaving_player_id == -1:
		return
	# Archon: if a partner is still here, they keep playing the slot as normal.
	if _has_connected_controller(leaving_player_id, network_id):
		return
	var stop := Command.new(Command.Type.STOP, Vector2.ZERO, Time.get_ticks_msec()).to_dict()
	for unit in get_tree().get_nodes_in_group("Unit"):
		if is_instance_valid(unit) and unit.player_id == leaving_player_id and not unit.is_dying():
			unit.state_machine.process_command(stop, false)
	# TODO: show "<name> left the game" on each local Player's CanvasLayer (a Label + Timer is plenty).

# True if another Player node for this slot belongs to a peer that's still connected.
func _has_connected_controller(player_id: int, except_network_id: int) -> bool:
	var connected := multiplayer.get_peers()
	connected.append(multiplayer.get_unique_id())
	for player in players:
		if player.player_id == player_id and player.network_id != except_network_id \
				and connected.has(player.network_id):
			return true
	return false
```

Disconnected units keep their AI (auto-acquire, hold position), so they still defend themselves. That's the right default for Co-Op and Hide & Seek. In Head-to-Head, the match controller (Part 2.1) can also treat "every player on a team is disconnected" as that team losing.

The host leaving ends the match for everyone. `NetworkManager._on_server_disconnected()` already sends clients back to the title screen. Host migration isn't worth building.

### 1.5 Combo payout decided by the host

Every peer runs its own `ScoreManager.ComboTimer`, and `_on_ComboTimer_timeout()` pays out locally. Combo counts stay in step (they only change through the host's `sync_score_bounty` RPC), but timers on different machines don't. Suppose a kill lands just as the combo expires. On the host the timer expired first, so the combo paid out at 4 and the kill starts a new combo. On a client the kill arrived first, so the combo is 5 when it pays out. Now the two peers show different scores.

Same fix as deaths: the host decides. And the payout message carries **absolute state** (the team's new total score, with the combo back at 0), not just the bonus. Every payout then also corrects any score drift on clients, instead of adding a delta on top of a number that might already be wrong.

Three options were considered (dev's attempt-first exercise, 2026-11-25):

| Send | Pros | Cons |
|---|---|---|
| The event ("team A's combo expired"), each peer computes the bonus | Smallest message | A client whose count is off stays off, and repeats the error |
| The result (the bonus) | The host's number wins | Still a delta, so a drifted score stays drifted |
| **The result + absolute state (chosen)** | Corrects any drift on every payout | A few more bytes |

`ScoreManager.gd`:

```gdscript
func _on_ComboTimer_timeout() -> void:
	# Only the host decides when a combo pays out, the same way it decides deaths.
	# In single player, is_server() is true (OfflineMultiplayerPeer), so this always runs.
	if not multiplayer.is_server():
		return
	var combo_bonus := calculate_combo_bonus(combo)
	GameManager.sync_combo_payout.rpc(team, combo_bonus, score + combo_bonus)

# Takes the host's total instead of adding the bonus, so a drifted client snaps back.
func apply_combo_payout(new_score: int) -> void:
	score = new_score
	combo = 0
	combo_timer.stop()
```

`GameManager.gd` (replaces the old `add_score_bounty_for_players()`, which only the timeout called):

```gdscript
@rpc("authority", "call_local", "reliable")
func sync_combo_payout(team_id: int, combo_bonus: int, new_score: int) -> void:
	Teams[team_id].score_manager.apply_combo_payout(new_score)
	for player in Teams[team_id].players:
		if is_instance_valid(player):
			player.score_hud.set_actual_score(new_score)
			# combo_bonus is only for the "+370" popup; the score itself comes from new_score.
			player.score_hud.show_combo_payout(combo_bonus)
	reset_combo_timer_for_players(team_id)
```

`ScoreHUD.gd`:

```gdscript
# The host's total. display_score counts up toward it in _process(); if a correction
# ever moves the total down, drop the display with it instead of leaving it too high.
func set_actual_score(value: int) -> void:
	actual_score = value
	display_score = min(display_score, actual_score)
```

Check before deleting `add_score_bounty_for_players()`: grep for other callers. As of 2026-11-25, the combo timeout is the only one.

**Why this is correct without timestamps: ordering.** Every machine's clock is different, so "at this time" means a slightly different moment on each peer. What guarantees correctness is that reliable RPCs from one sender arrive in the order they were sent. The host's "kill, kill, payout" can't arrive at a client as "kill, payout, kill". Clients' timers still run, but now only for display.

**Optional, same idea:** `sync_score_bounty` could also send the new total instead of just the bounty. Then kills correct drift too, not only payouts. That's not needed for the MVP, since the payout already corrects it at least every 10 seconds of combo.

**Tests:** `tests/unit/test_combo.gd` runs offline, where `is_server()` is true, and `call_local` runs the RPC right away on the caller. So a test that calls `_on_ComboTimer_timeout()` and checks `score` on the same frame still passes. Update any test that calls `apply_combo_payout()` directly: it now takes the new total, not the bonus.

### 1.6 A desync monitor (debug builds)

The open question from the July investigation (`notes/completed/2026-07-17_multiplayer-movement-authority/`) was "was that a delayed packet or a real bug?" Answer it with data. The host sends a small snapshot every 2 seconds, and each client compares it with its own state and prints any mismatch. Build this **before** you change position sync (1.7), so you can measure before and after.

New file `src/globals/DesyncMonitor.gd`. `BaseMap._ready()` adds it in multiplayer debug builds:

```gdscript
if NetworkManager.is_online() and OS.is_debug_build():
	var monitor = preload("res://src/globals/DesyncMonitor.gd").new()
	monitor.name = "DesyncMonitor"
	add_child(monitor)
```

```gdscript
extends Node

# Host sends a snapshot every INTERVAL. Clients compare and print what differs.
# Debug builds only. Answers "network hiccup or real bug?"

const INTERVAL := 2.0
const POSITION_TOLERANCE := 32.0

var _time := 0.0
var _tick := 0

func _physics_process(delta: float) -> void:
	if not multiplayer.is_server() or multiplayer.get_peers().is_empty():
		return
	_time += delta
	if _time < INTERVAL:
		return
	_time = 0.0
	_tick += 1
	compare.rpc(_tick, Time.get_ticks_msec(), _snapshot())

func _snapshot() -> Dictionary:
	var snapshot := {}
	for unit in get_tree().get_nodes_in_group("Unit"):
		if is_instance_valid(unit):
			snapshot[String(unit.name)] = [
				unit.health_component.value,
				unit.state_machine.state,
				unit.position,
				unit.state_machine.active_command_type,
			]
	return snapshot

@rpc("authority", "reliable")
func compare(tick: int, host_msec: int, host_snapshot: Dictionary) -> void:
	var mine := _snapshot()
	var problems: Array[String] = []
	for unit_name in host_snapshot:
		if not mine.has(unit_name):
			problems.append("%s: exists on host only" % unit_name)
			continue
		var h = host_snapshot[unit_name]
		var m = mine[unit_name]
		if h[0] != m[0]:
			problems.append("%s: health host=%s me=%s" % [unit_name, h[0], m[0]])
		if h[1] != m[1]:
			problems.append("%s: state host=%s me=%s" % [unit_name, h[1], m[1]])
		if h[2].distance_to(m[2]) > POSITION_TOLERANCE:
			problems.append("%s: position off by %.0f px" % [unit_name, h[2].distance_to(m[2])])
		if h[3] != m[3]:
			problems.append("%s: command host=%s me=%s" % [unit_name, h[3], m[3]])
	for unit_name in mine:
		if not host_snapshot.has(unit_name):
			problems.append("%s: exists on client only" % unit_name)
	if not problems.is_empty():
		print("[Desync] tick %d (host sent at %d ms, received at %d ms local): %d issue(s)" \
				% [tick, host_msec, Time.get_ticks_msec(), problems.size()])
		for problem in problems:
			print("  ", problem)
```

How to read it:
- **Health or "exists on one side only" mismatches** are real bugs. Health only changes through host RPCs, so it should never differ.
- **State and command mismatches** are expected for a moment (the host's damage and death RPCs arrive a few ms later). They're a problem when the same unit shows up in several snapshots in a row. That's the signal for Part 3.1.
- **Position** beyond 32 px that doesn't settle means smoothing or replication isn't keeping up.
- A large gap between "host sent" and "received" (compare against your ping) means the reliable channel is backed up, which is the "delayed packet" theory.

A 400-unit snapshot every 2 s is a few KB. Fine for a debug tool.

### 1.7 Position replication: unreliable, fixed rate, smoothed

Today each unit's position syncs with **ON_CHANGE**, which is sent reliably, with no interval set, so every moving unit sends on every network frame. Two problems:

1. **Reliable floods block commands.** When a reliable packet is lost, ENet holds back the reliable packets behind it until the resend arrives. Position updates go out on the reliable path too, so one lost position packet can delay your *commands* and *deaths*. That's the most likely explanation for the July "units didn't move on the host" incident that never reproduced. I'm not certain whether syncs and RPCs share one ENet channel here, but either way, position doesn't need to be reliable. The next update replaces it.
2. **Corrections snap.** Clients simulate movement themselves, then get overwritten by whatever the host sent. That's the rubber-banding on the Phase 6 list ("Clean up movement (DONE?)").

Fix: sync a separate `net_position` at a fixed rate over the unreliable path, and have clients ease toward it.

In **each of the four unit scenes** (`Unit.tscn`, `Lizardkin.tscn`, `LizardkinScout.tscn`, `Deathknight.tscn`; each has its own `SceneReplicationConfig`, they don't inherit), open the `MultiplayerSynchronizer` → Replication panel:
- Replace `.:position` with `.:net_position`, keep "Spawn" on, set "Replicate" to **Always**
- On the `MultiplayerSynchronizer` node, set `replication_interval` to `0.05` (20 Hz)

`Unit.gd`:

```gdscript
# Host copies position here every tick; the MultiplayerSynchronizer sends it to clients.
# Clients keep simulating locally (so movement stays responsive) and ease toward it.
var net_position := Vector2.ZERO:
	set(value):
		net_position = value
		_has_net_position = true
var _has_net_position := false

# Further than this from the host's position, snap instead of easing (spawn, teleport, big hiccup).
const NET_SNAP_DISTANCE := 64.0
# Fraction of the gap closed per physics tick.
const NET_CORRECTION := 0.2

func _physics_process(_delta: float) -> void:
	if is_multiplayer_authority():
		net_position = position
	elif _has_net_position and not is_dying():
		var gap := position.distance_to(net_position)
		if gap > NET_SNAP_DISTANCE:
			position = net_position
		elif gap > 0.5:
			position = position.lerp(net_position, NET_CORRECTION)
```

(If `Unit.gd` already has a `_physics_process` by the time you do this, add the body to it. Today the per-tick movement lives in `UnitStateMachine._physics_process`.)

In single player, `is_multiplayer_authority()` is always true, so this just copies a `Vector2` once per tick.

**Bandwidth:** 20 Hz × about 20 bytes (overhead included) ≈ 400 B/s per unit per client. Hide & Seek scale (dozens of units) is nothing. The 400-unit stress map would be ~160 KB/s per client, which is fine on LAN but heavy over a home upload with 3 clients. If that ever matters: drop to 10 Hz, or skip idle units with a visibility filter. Not needed for the MVP.

**Tuning:** run the desync monitor before and after. If movement feels mushy, raise `NET_CORRECTION`. If it jitters, lower it or the interval.

---

## Part 2: The three modes

All three sit on Part 1. With the lobby host-authoritative (1.1) and selection local (Player refactor, Step 5), each mode is mostly **lobby configuration**, not new simulation code.

| Mode | `team` | `player_id` | What's new |
|---|---|---|---|
| Head-to-Head | different per player | different per player | match end (2.1) |
| Co-Op | same for allies | different per player | team picker in the lobby (2.2) |
| Archon | same for partners | **same** for partners | slot picker in the lobby, `player_map`/`players` split (2.3) |

### 2.1 Head-to-Head and match end

Head-to-Head is roughly what works today. What's missing is a host-decided **end of match**, and Hide & Seek needs the same thing with different rules. Put it in one small node now, and Hide & Seek can swap the rule function later.

New file `src/globals/MatchController.gd`. `BaseMap._ready()` adds it for every game (SP too, which gets you the Victory Screen hook from the Phase 8 polish list):

```gdscript
var match_controller = preload("res://src/globals/MatchController.gd").new()
match_controller.name = "MatchController"
add_child(match_controller)
```

```gdscript
extends Node

# Host checks the win condition and tells everyone. Same pattern as deaths.
# Hide & Seek will override _winning_team() with its own rules.

signal match_ended(winning_team: int)

const CHECK_INTERVAL := 1.0
var _time := 0.0
var _ended := false

func _physics_process(delta: float) -> void:
	if _ended or not multiplayer.is_server():
		return
	_time += delta
	if _time < CHECK_INTERVAL:
		return
	_time = 0.0
	var winner := _winning_team()
	if winner != -1:
		end_match.rpc(winner)

# Default rule: last team with living units wins. -1 = keep playing.
func _winning_team() -> int:
	var teams_alive := {}
	for unit in get_tree().get_nodes_in_group("Unit"):
		if is_instance_valid(unit) and not unit.is_dying() and unit.unit_owner != null:
			teams_alive[unit.unit_owner.team] = true
	if teams_alive.size() == 1:
		return teams_alive.keys()[0]
	return -1

@rpc("authority", "call_local", "reliable")
func end_match(winning_team: int) -> void:
	_ended = true
	match_ended.emit(winning_team)
	# TODO: Victory/Defeat screen per local Player (compare winning_team to player.team),
	# with a "Back to menu" button that calls NetworkManager.leave() in multiplayer.
```

One thing to decide: test maps have ownerless units (`unit_owner == null`, slots nobody filled). The rule above ignores them, so a 1-player test map would "win" right away. Either skip the check when only one team exists at match start, or only enable `MatchController` on maps that set a flag in `MapInfo`. I'd go with the `MapInfo` flag. It's explicit, and Hide & Seek will want its own entry there anyway.

### 2.2 Co-Op

Already works under the hood: fog is shared per team (`FogOfWar` / `GameManager.is_visible_to_team` use `unit_owner.team`), score is per team (`GameManager.Teams[team].score_manager`), the HUD updates every player on the team, and right-click on an ally gives FOLLOW, not ATTACK (`click_target_type` checks team). Each player still commands only their own units (`valid_commanders` holds the unit's own `player_id`).

To do:
- [ ] Lobby: a team dropdown per player row, host only, calling `NetworkManager.set_player_team(network_id, team)`.
- [ ] A map with units for each `player_id` you want to support. `MultiplayerTestMap` probably has units for `player_id` 0 and 1. Check, and add 2/3 if you want 4-player co-op.
- [ ] Check the minimap blip colors for allies (`Minimap.gd:65` uses `fog_of_war_ref.local_team`, so allies count as "own team", which is probably what you want).
- [ ] After the Player refactor, confirm that your ally's selection rings don't show on your screen.

Not needed: shared control of an ally's units. That's what Archon is for.

### 2.3 Archon

Two peers control the same player slot: same `player_id`, team and color, each with their own camera, selection and control groups.

Why this works without a bigger "slot vs controller" split:
- Two `Player` nodes with the same `player_id` both pass `unit.valid_commanders.has(player_id)`, so both can command the slot's units.
- After the refactor's Step 5, selection is local per `Player` node, so partners don't overwrite each other's `unit.selected` / `unit.active_commander`, and `set_movement_target()` no longer reads `active_commander`.
- `apply_command` checks `player.player_id` (shared), not the network id.
- Both Player nodes are in `GameManager.Teams[team].players`, so both HUDs get score and combo updates.
- `player_map[player_id]` points at the first partner, which is what `set_unit_owner()` uses. Team and color are identical, so it doesn't matter which one.
- If the "owning" partner disconnects, nothing breaks: Player nodes are never freed mid-match (1.4), and the remaining partner keeps playing.

To do:
- [ ] Lobby: a "slot" dropdown per player row, host only, calling `NetworkManager.set_player_slot(network_id, player_id)`. Make the partners' `team` match too (the slot picker can set both).
- [ ] The `BaseMap` `players` / `player_map` change from 1.2 (already written out there).
- [ ] Decide whether both partners' commands should show the same feedback. Today the target flash (`flash_command_target`) is local only, so you won't see your partner's clicks. That's fine for the MVP; a ping/flash RPC can come later.
- [ ] Test: both partners box-select overlapping units, issue conflicting orders, and the last order wins on every peer (the desync monitor's "command" field will show it).

`SaveLoadManager` doesn't need to handle Archon. Multiplayer has no save/load.

---

## Part 3: Decisions to make (with a recommendation)

### 3.1 How far to push host authority

| Option | What it means | Cost | When |
|---|---|---|---|
| **A. Current model + Part 1** (recommended) | Clients simulate; host decides damage/death/combo/lost-target and corrects positions with smoothing | Part 1 only | Now |
| B. Clients are puppets | Clients stop making AI decisions (target picking, state changes); host also replicates `state`, facing and target, and clients only animate | A "puppet mode" in `UnitStateMachine` plus more synced fields; touches the core sim | Only if the desync monitor shows the same units stuck with state/command mismatches over several snapshots in real games |
| C. Lockstep | Every peer runs the exact same simulation | Rewrite of movement/physics; already ruled out | Never |

Start with A. The desync monitor tells you whether B is needed, so you don't have to guess.

### 3.2 Playing over the internet (affects the itch.io MVP)

**Decided 2026-11-25. Order of operations for internet play:**

> **1. Port forwarding → 2. Godot UPnP → 3. VPN (Tailscale).**
>
> Anything past that (hole punching, relays, WebRTC) is overkill for where the project is now. Multiplayer can require some technical know-how.

Direct-IP ENet works on a LAN. For friends and family playing from **their own homes**, the host's router blocks incoming connections by default. **Only the host** has to be reachable. Clients make outgoing connections, which routers allow. So if one person's connection can't host, someone else's probably can.

#### Before anything else: the 2-minute router check (host only)

Log into the router and find its **WAN / Internet IP**. Compare it with what a "what's my IP" website shows.

| Router's WAN IP | Meaning | What to do |
|---|---|---|
| Same as the website | You have your own public IP | Port forwarding will work. Go to step 1 |
| `100.64.x.x` to `100.127.x.x` | Carrier-grade NAT (CGNAT): the ISP shares one public IP across many customers | Forwarding can't work. Someone else hosts, or skip to step 3 |
| `192.168.x.x`, `10.x.x.x`, `172.16-31.x.x` | Double NAT: an ISP modem/router with your router behind it | Forward on both devices, or put the ISP box in bridge mode |

CGNAT is most common on 5G/LTE home internet, Starlink and some cable/fiber ISPs. Normal cable, DSL and fiber plans usually have a public IP.

#### Step 1: Port forwarding (the main path)

Supported by essentially every home router, and reliable whenever the router check passes.

1. Give the host PC a fixed local IP (a "DHCP reservation" in the router), so the rule keeps pointing at the right machine.
2. In the router's port forwarding page: **UDP, port 8910 → the host PC's local IP**.
3. Allow the game through the OS firewall the first time it asks (Windows Defender Firewall / macOS).
4. Clients type the host's **public** IP (from the "what's my IP" site) into the join screen.

Gotchas: some ISP-supplied gateways hide or limit this page, and home public IPs can change now and then, so re-check before each session.

#### Step 2: UPnP from inside the game

Godot's built-in `UPNP` class asks the router to open the port automatically, with no router page needed. It only works if UPnP is turned on in the router (often off by default), and never behind CGNAT. It's free and a small addition to `NetworkManager.host()`. Since it runs on its own when the host clicks "Host", building it in costs nothing even for hosts who forward manually. Have it log whether it succeeded, so the host knows whether they still need step 1.

#### Step 3: VPN (Tailscale) when the router can't be fixed

Tailscale creates a private virtual network over the internet. Each machine that joins gets a stable address like `100.101.102.103`, and the game sees them as if they were on one LAN. **No code changes.**

Why it works where forwarding can't: every machine makes *outgoing* connections to Tailscale's coordination service. Tailscale then connects the machines directly (hole punching) or, if that's impossible, sends traffic through its own relays, which works even behind CGNAT with somewhat higher latency.

Session setup:
1. Everyone installs Tailscale and signs in. The host invites the others to their network, or shares just the host PC with them.
2. The host starts the game and reads their `100.x.x.x` address from the Tailscale app.
3. Clients type that address into the join screen.

Costs: every player installs an app and makes an account (a real hurdle for non-technical family). The free plan covers a small group, but check the current limits. ZeroTier is an equivalent alternative.

#### For the itch.io page

Copy these three steps (plus the router check) into a short "Playing online" section, with port forwarding as the main path.

#### Later, not now

A small server (the Go server) comes after the MVP. See Part 3.4.

### 3.3 Web build vs. multiplayer

**Decided 2026-11-25: the web build is single player only**, with a "Download the game for multiplayer" message where the Multiplayer button would be. ENet doesn't work in browsers (it would need WebRTC or `WebSocketMultiplayerPeer`). `NetworkManager.is_online()` / `OS.has_feature("web")` makes it easy to hide the button. Note: WebRTC (Part 3.4, option D) would make browser multiplayer possible later.

### 3.4 What the Go server could do, from cheap to robust

All of these can be run on one cheap VPS (roughly $5/month class) or a free tier. Only the relay uses meaningful bandwidth.

| Option | What the server does | Solves NAT? | Hosting cost | Work |
|---|---|---|---|---|
| A. Lobby list | Hosts register (IP, port, name); clients browse and click Join | No (still needs port forwarding or UPnP) | Tiny: a few HTTP requests per game | Small. A good first Go project |
| B. Rendezvous + hole punching | A + tells both peers each other's public address so they connect directly | Most home routers, not CGNAT or symmetric NAT | Tiny: the server only sees a few packets | Medium. Doing hole punching with ENet in Godot is fiddly |
| C. Relay fallback | Forwards game traffic when direct connection fails | Yes, always | The only real cost: all game traffic flows through it. Hide & Seek scale is small (tens of KB/s per match) | Medium |
| D. WebRTC signaling | Swaps connection offers between peers. Godot's `WebRTCMultiplayerPeer` then handles NAT with free public STUN servers, plus TURN (a relay) as fallback | Mostly; fully with TURN | Tiny without TURN | Medium-large: swaps ENet for WebRTC (only `NetworkManager` changes), desktop needs the webrtc-native extension. **Also makes browser multiplayer possible** |
| E. Steam / Epic | Platform relays (Steam Datagram Relay, EOS P2P) | Yes | Free relays; Steam has a one-time listing fee | Platform integration. Only if the game ships there |

Suggested path: MVP with the Part 3.2 order (port forwarding → UPnP → VPN). Then the Go server as A, which is cheap and a solid portfolio piece. Add B or C (or move to D) only if the game gets traction or you want the challenge.

**Parked idea (dev, 2026-11-25): a Go relay server (option C) for the experience.** Go is a natural fit: goroutines and the standard `net` package make a UDP relay a small program, and Tailscale's own relay servers (DERP) are written in Go. Not now. Revisit after the MVP if you want a networking side project.

### 3.5 Fog is visual only (fine for Hide & Seek with friends)

Every client has every unit's position. Fog only stops them from being drawn and clicked (`Player._query_unit_at_point` checks `unit.visible`). A modified client could see everything. That's the same tradeoff StarCraft made, and it's fine for friends and family. If it ever matters: `MultiplayerSynchronizer.add_visibility_filter()` / `set_visibility_for()` can stop sending enemy positions a peer's team can't see. That's real anti-maphack, and it's out of scope for now.

---

## Part 4: Testing

**Run several instances from the editor:** Debug → Customize Run Instances → enable multiple instances (e.g. 3). Give each instance launch arguments so it joins without clicking through menus:

```gdscript
# TitleScreen.gd _ready(), debug builds only.
func _auto_network_for_testing() -> void:
	if not OS.is_debug_build():
		return
	var args := OS.get_cmdline_user_args()
	if "--host" in args:
		NetworkManager.host("Host", "orange")
		# Start when enough players have joined, e.g. NetworkManager.lobby_changed
		# + GameManager.Players.size() >= expected count, then start_match(...).
	elif "--join" in args:
		NetworkManager.join("127.0.0.1", "Client", "light_blue")
```

Set instance 1's arguments to `-- --host` and the others to `-- --join`. (Everything after `--` reaches `get_cmdline_user_args()`.)

**Bad network conditions:** use Apple's Network Link Conditioner (in "Additional Tools for Xcode") to add latency and packet loss. I'm not sure it affects localhost traffic, so run the host on one machine and a client on another LAN machine for this part. Test at about 100 ms latency and 2% loss. That's a bad home connection, and exactly what exposes the reliable-channel stalls.

**Test matrix** (desync monitor on, 5 minutes each, watch the console):

| Scenario | H2H (2p) | Co-Op (2v AI units) | Archon (2 on 1 slot) | 3-4 players |
|---|---|---|---|---|
| Big fight (50+ units) | | | | |
| Shift-queued orders + patrol | | | | |
| Right-click attack into fog (lost target) | | | | |
| Combo chain that expires mid-kill | | | | |
| Client disconnects mid-fight | | | | |
| Host disconnects | | | | |
| Exit to menu, host a new game | | | | |
| 100 ms / 2% loss | | | | |

Pass = no health or "exists on one side" mismatches ever, state/command mismatches clear within one snapshot, and no "node not found" errors at match start.

There's no automated multiplayer test. The GUT suite still guards single-player behavior, which most of these changes also touch (combo payout, `BaseMap` players, `apply_command`), so keep it green.

---

## Part 5: Order of work

1. **Player refactor** (other doc), including Step 5.
2. **1.1 NetworkManager** + lobby UI (IP field, name field, host-only Start) + **1.2** names, authority and RPC modes. Exit-to-menu calls `leave()`.
3. **1.3** synchronized start, **1.4** disconnects.
4. **1.5** host-decided combo payout.
5. **1.6** desync monitor. Play a few LAN games on the *current* position sync and save the console output as a baseline.
6. **1.7** position replication + smoothing. Compare against the baseline.
7. **2.1** MatchController, **2.2** Co-Op team picker, **2.3** Archon slot picker.
8. Run the Part 4 matrix on LAN, then one real session over Tailscale with someone outside your house.

Then the Hide & Seek MVP plugs in its own `MatchController` rule and map.

---

## Definition of Done

- [ ] `NetworkManager` autoload owns peer, lobby and match start; `MultiplayerSetup` is UI only, with an IP field and a name field
- [ ] Lobby state (team, slot, color) is decided by the host and sent to clients; no peer works it out locally
- [ ] Player nodes have explicit names and owner authority; `apply_command` is an `authority` RPC; `any_peer` is used only by `register_player`
- [ ] Match starts only after every peer has loaded the map
- [ ] Leaving a match always closes the peer; client disconnects stop that player's units (unless an Archon partner remains); host disconnect returns clients to the title screen
- [ ] Combo payout decided by the host
- [ ] Desync monitor in debug builds; Part 4 matrix passes
- [ ] Unit position synced unreliably at a fixed rate, with client smoothing
- [ ] Head-to-Head ends with a winner; Co-Op and Archon configurable from the lobby
- [ ] One successful internet session over a VPN
