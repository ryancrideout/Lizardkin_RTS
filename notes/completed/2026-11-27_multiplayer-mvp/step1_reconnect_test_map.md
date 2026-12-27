# Step 1: Get MultiplayerTestMap Working Again (2026-11-27)

**Branch:** `multiplayer_improvements` (finish here, then merge).
**Goal:** the existing Multiplayer screen (Host Game / Join Game / Start Game / color dropdown / Back) runs a 2-player match on `MultiplayerTestMap` through `NetworkManager`, so the branch's netcode can actually be tested.
**Hacky on purpose:** hardcoded IP (`127.0.0.1`), hardcoded names, lobby state printed to the console. Step 2 throws this screen away.
**Not in scope:** IP or name fields, a player list UI, team/slot pickers, map or mode selection, victory screen.

---

## Fix A: Point `MultiplayerSetup.gd` at `NetworkManager`

Full replacement for `ui/MultiplayerSetup.gd`. The scene (`MultiplayerSetup.tscn`) doesn't change: same node paths, same four `pressed` connections.

```gdscript
extends Control

# STEP 1 HACK: just enough lobby to run MultiplayerTestMap on top of NetworkManager.
# Step 2 replaces this screen. Lobby state goes to the console, not the UI.

@export var ip_address := "127.0.0.1"

const TEST_MAP_INFO: MapInfo = preload("res://resources/map_info/MultiplayerTestMap.tres")

@onready var host_button = $MainMarginContainer/MainVBoxContainer/Host_Game
@onready var join_button = $MainMarginContainer/MainVBoxContainer/Join_Game
@onready var start_button = $MainMarginContainer/MainVBoxContainer/Start_Game
@onready var color_dropdown = $MainMarginContainer/MainVBoxContainer/ColorPickerDropdown

func _ready() -> void:
	# Method connections (not lambdas), so Godot drops them when this screen is freed
	# by NetworkManager.load_match()'s change_scene_to_file().
	NetworkManager.lobby_changed.connect(_on_lobby_changed)
	NetworkManager.join_failed.connect(_on_join_failed)
	# Only the host sees Start, and only once they're hosting.
	start_button.visible = false

func _on_host_game_pressed() -> void:
	var error := NetworkManager.host("Host", color_dropdown.get_selected_color_id())
	if error != OK:
		print("Cannot host: %s" % error_string(error))
		return
	_lock_setup_controls()
	start_button.visible = true
	_on_lobby_changed()
	print("Hosting on port %d. Waiting for players..." % NetworkManager.DEFAULT_PORT)

func _on_join_game_pressed() -> void:
	var error := NetworkManager.join(ip_address, "Client", color_dropdown.get_selected_color_id())
	if error != OK:
		print("Cannot join: %s" % error_string(error))
		return
	_lock_setup_controls()
	print("Joining %s..." % ip_address)

func _on_start_game_pressed() -> void:
	NetworkManager.start_match(TEST_MAP_INFO.scene_path)

func _on_back_pressed() -> void:
	# Without this, the ENet peer stays open and the next "Host" fails (port in use).
	NetworkManager.leave()
	get_tree().change_scene_to_file("res://ui/TitleScreen.tscn")

func _on_lobby_changed() -> void:
	var count := GameManager.Players.size()
	print("Lobby (%d players): %s" % [count, GameManager.Players])
	start_button.text = "Start Game (%d/%d)" % [count, TEST_MAP_INFO.max_players]
	# MultiplayerTestMap only has units for player_id 0 and 1.
	start_button.disabled = count < TEST_MAP_INFO.min_players or count > TEST_MAP_INFO.max_players

func _on_join_failed() -> void:
	print("FAILED to connect to %s" % ip_address)
	NetworkManager.leave()
	_unlock_setup_controls()

func _lock_setup_controls() -> void:
	host_button.disabled = true
	join_button.disabled = true
	color_dropdown.disabled = true

func _unlock_setup_controls() -> void:
	host_button.disabled = false
	join_button.disabled = false
	color_dropdown.disabled = false
```

Notes:
- `NetworkManager._add_player()` hands out `player_id` and `team` by join order. The host gets 0, the first client gets 1. That matches `MultiplayerTestMap`, which has units for `player_id` 0 and 1 (24 of them are `player_id = 1`).
- A third instance can still join (`MAX_CLIENTS` is 3). It just disables Start, which is enough for a hack.
- Both players can pick the same color. Fine for now; Step 2 handles it.
- The old `ip_address` / `port` exports and the `peer` variable go away. The port lives in `NetworkManager.DEFAULT_PORT`.

---

## Fix B: Move the ready check into `NetworkManager` (likely hang)

`BaseMap._ready()` sends `_report_ready.rpc_id(1)` to the host's `/root/Game`. If a client finishes loading **before** the host does, the host doesn't have `/root/Game` yet. Godot logs "node not found" and drops the RPC (reliable only means ENet delivers the packet, not that the node exists). The host then waits for a report that never comes, and the match stays paused forever.

Autoloads exist on every peer from launch, so put the ready check there.

In `src/globals/NetworkManager.gd`, replace the `# --- Match start ---` section with:

```gdscript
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
```

And at the top of `NetworkManager._ready()`, so the autoload keeps handling RPCs while the tree is paused during loading:

```gdscript
func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	multiplayer.connected_to_server.connect(_on_connected_to_server)
	multiplayer.connection_failed.connect(func(): join_failed.emit())
	multiplayer.server_disconnected.connect(_on_server_disconnected)
```

In `maps/templates/BaseMap.gd`:
- Delete `var _ready_peers`, `_report_ready()` and `_begin_match()`.
- In `_ready()`, replace `_report_ready.rpc_id(1)` with `NetworkManager.report_map_loaded()`:

```gdscript
	if NetworkManager.is_online():
		# Stay paused until every peer has the map loaded.
		NetworkManager.report_map_loaded()
	else:
		get_tree().paused = false
```

`register_player` and `_map_loaded` are now the only two `any_peer` RPCs. Both do nothing unless they run on the host.

Known gap, fine for Step 1: if a client disconnects *while* loading, the host never re-checks the count and stays paused. Back out and restart. (Fix in Step 2: re-run the count check in `_on_peer_disconnected` while a match is loading.)

---

## Fix C: Leave the session from the pause menu

`ui/PauseMenu.gd`. Three changes.

**1. Hide Options in multiplayer.** Opening Options frees the map scene, which drops you out of the match without telling anyone. Add the `@onready` and hide it next to the others:

```gdscript
@onready var options_button = $MarginContainer/VBoxContainer/Options
@onready var restart_button = $MarginContainer/VBoxContainer/Restart
@onready var save_game_button = $MarginContainer/VBoxContainer/SaveGame
@onready var load_game_button = $MarginContainer/VBoxContainer/LoadGame
var camera_position
var zoom_level

func _ready():
	# Hide buttons that shouldn't be in the pause menu for Multiplayer.
	if GameManager.get_game_type() == GameManager.MULTI_PLAYER:
		# TODO: Move the y position of the box so it looks less weird.
		# Options frees the map scene, which would silently drop us from the match.
		options_button.visible = false
		restart_button.visible = false
		save_game_button.visible = false
		load_game_button.visible = false
	if not SaveLoadManager.has_save():
		load_game_button.disabled = true
```

**2. Exit to main menu closes the peer.** Check the game type *before* `reset_teams()`, because `leave()` → `clear_data()` sets the game type back to single player:

```gdscript
func _on_exit_to_main_menu_pressed() -> void:
	_resume()
	_hide_menu()
	var was_multiplayer = GameManager.get_game_type() == GameManager.MULTI_PLAYER
	var present_scene = get_tree().current_scene
	var TitleScreenScene = preload("res://ui/TitleScreen.tscn")
	var title_screen = TitleScreenScene.instantiate()
	get_tree().root.add_child(title_screen)
	get_tree().set_current_scene(title_screen)
	
	# Probably redundant, but I have this as a failsafe in case it's needed.
	GameManager.is_loaded_game = false
	# Free the ScoreManagers (and their combo timers) along with the old game.
	GameManager.reset_teams()
	# Close the ENet peer so the next Host/Join starts clean. Clients see
	# peer_left; if we're the host, they get server_disconnected and go to the title screen.
	if was_multiplayer:
		NetworkManager.leave()
	
	# Get rid of the previous scene.
	present_scene.queue_free()
```

**3. Exit game closes the peer**, so the others get a clean disconnect instead of a timeout:

```gdscript
func _on_exit_game_pressed() -> void:
	OptionsManager.save_options()
	if GameManager.get_game_type() == GameManager.MULTI_PLAYER:
		NetworkManager.leave()
	get_tree().quit()
```

`reset_teams()` frees the score managers and sets `Teams = {}`, so the `clear_data()` inside `leave()` has nothing left to free. No double free.

---

## Fix D (optional, 2 lines): see who won

`MatchController.end_match()` has no UI yet. To see it work on the test map, print it. In `src/globals/MatchController.gd`:

```gdscript
@rpc("authority", "call_local", "reliable")
func end_match(winning_team: int) -> void:
	_ended = true
	print("[MatchController] Match over. Team %d wins." % winning_team)
	match_ended.emit(winning_team)
	# TODO: Victory/Defeat screen per local Player (compare winning_team to player.team),
	# with a "Back to menu" button that calls NetworkManager.leave() in multiplayer.
```

---

## Optional: skip the menu clicks while testing

`multiplayer_sync.md` Part 4 has a `--host` / `--join` launch-argument hook for `TitleScreen.gd`. Not required for Step 1; worth adding if clicking Host/Join/Start in two windows gets old.

---

## Test checklist (2 instances, Debug → Customize Run Instances)

- [ ] Instance A: Host. Console shows the lobby with 1 player. Start reads "(1/2)" and is disabled.
- [ ] Instance B: Join. Both consoles print a 2-player lobby. Start on A reads "(2/2)" and is enabled. B has no Start button.
- [ ] A presses Start. Both load `MultiplayerTestMap` and unpause together (no "node not found" spam after the unpause; a few lines during loading are OK).
- [ ] A controls only `player_id` 0 units, B only `player_id` 1. Commands show up on both screens.
- [ ] A fight: health, deaths and score match on both screens. The desync monitor stays quiet or only shows small position gaps.
- [ ] A combo expires mid-fight: both screens show the same total.
- [ ] Wipe one side: Fix D's print shows on both consoles.
- [ ] B exits to main menu mid-match: A keeps playing and B's units stop. B can Join again from the menu (it gets a fresh lobby; it won't rejoin the running match).
- [ ] A exits to main menu mid-match: B is sent to the title screen.
- [ ] Back out of the lobby after hosting, then Host again: works (no "port in use").
- [ ] Single player still works (`SingleplayerTestMap`, Skirmish) and GUT stays green.

Done when every box is checked. Then merge, move `notes/notes_multiplayer.md` to `notes/completed/`, and start Step 2 from `main`.
