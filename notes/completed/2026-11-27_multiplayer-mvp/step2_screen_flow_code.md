# Step 2.1: Screen Flow, Code Notes (2026-11-28)

**Goes with:** `step2_multiplayer_menu.md` section 2.1. These notes cover the four screens and the parts of 2.2 (modes as data), 2.3 (`match_settings`), 2.5 (messages) and 2.6 (saved name/color) the screens can't run without.
**Still separate:** LAN discovery (2.4), lobby phase, refusing peers, duplicate colors, version check (the rest of 2.3). The code below leaves a marked spot for each.
**Checked against:** `revamp_multiplayer_menu` @ `7a4611a`. `NetworkManager.gd` is still the Step 1 version, so section 3 is a full replacement that also folds in T2.1 (`_lowest_free_slot`) and T8.1 (`_mark_loaded`) from `step2_multiplayer_tests.md`.

```
Title ─► Multiplayer Menu ─┬─► Create Game ─► Lobby (host) ──► match
   ▲            ▲          └─► Find Game ───► Lobby (client) ─► match
   │            │                  │               │
   │            └──── Back / Leave / host closed ──┘
   └── Back
```

---

## 0. Decisions

Calls I made so the screens fit together. Change any of them, but these are what the code below assumes.

| Decision | Why |
|---|---|
| Screens switch with `change_scene_to_file()` only, no `instantiate()` + `add_child()`. | No screen passes data to the next one. Everything shared lives in an autoload (`NetworkManager`, `OptionsManager`, `GameManager`), so the simple call is enough. |
| All screen paths in one `Screens` constants class. | Five scripts link to each other. One typo in a path string only shows up at runtime. |
| New scenes go in `ui/multiplayer/`. | Keeps the four screens together. `TitleScreen` stays where it is. |
| Nodes use **unique names** (`%NameEdit`) instead of `$Long/Path/To/Node`. | Moving a node to another container won't break the script. Right-click the node → *Access as Unique Name*. |
| Cross-screen messages ("Host closed the game") go in `NetworkManager`, and the next screen picks them up with `take_message()`. | The scene that would show the message doesn't exist yet when the disconnect happens. |
| `host()` takes the match settings. | The host's own lobby entry is built from the mode, so the settings have to be in place before `_add_player(1, ...)` runs. |
| The lobby rebuilds every player row on each `lobby_changed`, connected **deferred**. | 2 to 4 rows, so rebuilding is cheap. Deferred because a row's own dropdown can trigger the rebuild, and freeing a node in the middle of its own signal is risky. |
| Multiplayer Menu closes any open peer in `_ready()`. | Every way back (Back, Leave, host closed, failed join) lands on a clean peer, even if one path forgets. This is what makes "host → leave → host again" safe. |

---

## 1. Build order

Each stage can be run before you start the next.

1. **Data** (section 2): `MapInfo` modes, `MapRegistry` helpers, `OptionsManager` name/color, `ColorPickerDropdown.select_color_id()`, `Screens`.
2. **`NetworkManager`** (section 3). Run GUT here; the lobby tests need one line added (section 8).
3. **Multiplayer Menu** + point `TitleScreen` at it (section 4). Check: the name and color are still there after you quit and relaunch.
4. **Create Game** (section 5) and **Lobby** (section 6). Check on one instance: Create → Lobby shows you, "Start Game (1/2)" disabled; Leave → menu; Create again works (no "port in use" error).
5. **Find Game** (section 7). Check with two instances on one machine: B joins `127.0.0.1` → both lobbies show 2 players → host starts → match runs.
6. Delete `ui/MultiplayerSetup.gd` / `.tscn` (and the `.uid`). Search the project for `MultiplayerSetup` first.

---

## 2. Data

### 2.1 `resources/MapInfo.gd`

Full file:

```gdscript
extends Resource

class_name MapInfo

enum Category { SKIRMISH, CUSTOM_SCENARIO }
enum Mode { HEAD_TO_HEAD, CO_OP, ARCHON }

const MODE_NAMES := {
	Mode.HEAD_TO_HEAD: "Head-to-Head",
	Mode.CO_OP: "Co-Op",
	Mode.ARCHON: "Archon",
}

@export var display_name: String
@export var scene_path: String
@export var category: Category = Category.CUSTOM_SCENARIO
@export var min_players: int = 1
@export var max_players: int = 1
@export var thumbnail: Texture2D = null
@export var for_multiplayer: bool = false
@export var supported_modes: Array[Mode] = [Mode.HEAD_TO_HEAD]
```

Then open `resources/map_info/MultiplayerTestMap.tres` in the inspector and set **Supported Modes** to all three: Head To Head, Co Op, Archon.

### 2.2 `src/globals/MapRegistry.gd`

Full file:

```gdscript
extends Node

@export var maps: Array[MapInfo] = []

func get_maps(category: MapInfo.Category) -> Array[MapInfo]:
	return maps.filter(func(map): return map.category == category)

# Every map flagged for_multiplayer, whatever its category.
func get_multiplayer_maps() -> Array[MapInfo]:
	return maps.filter(func(map): return map.for_multiplayer)

# The lobby only syncs the scene path (it's what load_match needs), so screens look the
# rest up here. Null means this build doesn't have that map.
func get_map_by_scene_path(scene_path: String) -> MapInfo:
	for map in maps:
		if map.scene_path == scene_path:
			return map
	return null
```

### 2.3 `src/globals/OptionsManager.gd`

Add two variables under the existing defaults:

```gdscript
var player_name: String = "Player"
var player_color: String = ""  # PlayerColorOption id. "" = whatever the dropdown picks first.
```

Replace `save_options()` and `load_options()`:

```gdscript
func save_options():
	var options_to_save: Dictionary = {
		"scroll_rate": scroll_rate,
		"window_size": window_size,
		"display_mode": display_mode,
		"player_name": player_name,
		"player_color": player_color,
	}
	# If we make any changes to the options, then we save them.
	var file =  FileAccess.open(options_save_location, FileAccess.WRITE)
	file.store_var(options_to_save.duplicate())
	file.close()

func load_options():
	# Need to load up the options on game start up.
	# If no options are present, use the default values.
	if FileAccess.file_exists(options_save_location):
		var file = FileAccess.open(options_save_location, FileAccess.READ)
		var data = file.get_var()
		file.close()

		scroll_rate = data.get("scroll_rate", 1.0)
		window_size = data.get("window_size", Vector2i(1920, 1080))
		display_mode = data.get("display_mode", Window.MODE_EXCLUSIVE_FULLSCREEN)
		player_name = data.get("player_name", "Player")
		player_color = data.get("player_color", "")

	apply_display_settings()
```

Old `Options.json` files don't have the new keys. `data.get(..., default)` covers that.

### 2.4 `ui/components/ColorPickerDropdown.gd`

Add:

```gdscript
# Selects the swatch for a color id. An unknown id ("" or a removed color) keeps the current pick.
func select_color_id(id: String) -> void:
	var index := _color_ids.find(id)
	if index != -1:
		select(index)
```

A child's `_ready()` runs before its parent's, so the dropdown is already filled by the time a screen's `_ready()` calls this.

### 2.5 `ui/multiplayer/Screens.gd` (new)

```gdscript
class_name Screens

# Every menu screen path in one place. A typo here fails once, loudly, instead of
# hiding in one button handler.
const TITLE := "res://ui/TitleScreen.tscn"
const MULTIPLAYER_MENU := "res://ui/multiplayer/MultiplayerMenu.tscn"
const CREATE_GAME := "res://ui/multiplayer/CreateGame.tscn"
const FIND_GAME := "res://ui/multiplayer/FindGame.tscn"
const LOBBY := "res://ui/multiplayer/Lobby.tscn"
```

In `ui/TitleScreen.gd`:

```gdscript
func _on_multi_player_pressed() -> void:
	get_tree().change_scene_to_file(Screens.MULTIPLAYER_MENU)
```

---

## 3. `src/globals/NetworkManager.gd`

Full replacement. What changed from Step 1:

- `match_settings`, sent with every `sync_lobby`. `host()` takes it; `start_match()` reads the map from it.
- `_add_player()` gets team/slot from the mode (`_mode_defaults()`) and the lowest free slot (T2.1).
- `set_mode()`: host changes the mode in the lobby and everyone's defaults are applied again.
- `join_failed` carries a reason string. `connection_failed` and "dropped before the host let us in" both go through `_fail_join()`.
- `is_in_lobby()`: Find Game uses it to tell when the host has accepted the join.
- `take_message()`: for messages that have to survive a scene change.
- Losing the host now goes to the Multiplayer Menu (not the title screen) and unpauses the tree. `BaseMap._ready()` pauses the tree until every peer loads, so a disconnect during loading would otherwise leave the menu paused.
- `_mark_loaded()` (T8.1).

```gdscript
extends Node

# Owns the ENet peer, the lobby, and match start. Menus call into this; they never
# touch `multiplayer` directly. The lobby lives in GameManager.Players, keyed by
# network (peer) id, plus match_settings. Only the host ever writes either.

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
```

Notes:

- **`leave()` resets `match_settings`.** If a test sets the mode to Archon and never calls `leave()`, the next test inherits it. See section 8.
- **A client quitting mid-match.** `PauseMenu` calls `leave()`, which closes the peer. If ENet also fires `server_disconnected` locally after that, `_joined` is already false, so it goes to `_fail_join()` and emits a `join_failed` nobody is listening to. No unexpected scene change.
- **`PauseMenu` "Exit to main menu"** still goes to the title screen. Leave it. Step 2's "lands on a sensible screen" is met either way. Change it to `Screens.MULTIPLAYER_MENU` later if going back to the menu after a match feels better.

---

## 4. Multiplayer Menu (`ui/multiplayer/MultiplayerMenu.tscn` + `.gd`)

### Scene

Root: `Control`, Full Rect anchors. Every other screen below starts the same way.

```
MultiplayerMenu (Control, Full Rect)                script: MultiplayerMenu.gd
├─ TitleLabel (Label)                               "Multiplayer", top center (copy MapSetup's MenuTitle)
├─ CenterContainer (Full Rect)
│  └─ VBoxContainer                                 custom_minimum_size.x = 220, separation 6
│     ├─ NameLabel (Label)                          "Name"
│     ├─ %NameEdit (LineEdit)                       placeholder "Your name"
│     ├─ ColorLabel (Label)                         "Color"
│     ├─ %ColorPickerDropdown (OptionButton)        script: ui/components/ColorPickerDropdown.gd
│     ├─ HSeparator
│     ├─ %CreateButton (Button)                     "Create Game"
│     ├─ %FindButton (Button)                       "Find Game"
│     └─ %MessageLabel (Label)                      autowrap Word, align center, empty text
└─ BackMarginContainer (bottom left, copy from MapSetup)
   └─ VBoxContainer
      └─ BackButton (Button)                        "Back"
```

Signals (Node tab → connect to the root):

| Node | Signal | Method |
|---|---|---|
| NameEdit | `text_changed` | `_on_name_edit_text_changed` |
| CreateButton | `pressed` | `_on_create_button_pressed` |
| FindButton | `pressed` | `_on_find_button_pressed` |
| BackButton | `pressed` | `_on_back_button_pressed` |

### Script

```gdscript
extends Control

const MAX_NAME_LENGTH := 16

@onready var name_edit: LineEdit = %NameEdit
@onready var color_dropdown: ColorPickerDropdown = %ColorPickerDropdown
@onready var create_button: Button = %CreateButton
@onready var find_button: Button = %FindButton
@onready var message_label: Label = %MessageLabel

func _ready() -> void:
	# Every way back here should land with the peer closed. Most paths already called
	# leave(); this catches the rest, and keeps "host -> leave -> host again" safe.
	if NetworkManager.is_online():
		NetworkManager.leave()
	name_edit.max_length = MAX_NAME_LENGTH
	name_edit.text = OptionsManager.player_name
	color_dropdown.select_color_id(OptionsManager.player_color)
	message_label.text = NetworkManager.take_message()  # e.g. "The host closed the game."
	_update_buttons()

func _on_name_edit_text_changed(_new_text: String) -> void:
	_update_buttons()

func _update_buttons() -> void:
	var has_name := not name_edit.text.strip_edges().is_empty()
	create_button.disabled = not has_name
	find_button.disabled = not has_name

# Create Game and Find Game read the name and color from OptionsManager, so this
# runs before leaving the screen.
func _save_profile() -> void:
	var player_name := name_edit.text.strip_edges()
	if not player_name.is_empty():
		OptionsManager.player_name = player_name
	OptionsManager.player_color = color_dropdown.get_selected_color_id()
	OptionsManager.save_options()

func _on_create_button_pressed() -> void:
	_save_profile()
	get_tree().change_scene_to_file(Screens.CREATE_GAME)

func _on_find_button_pressed() -> void:
	_save_profile()
	get_tree().change_scene_to_file(Screens.FIND_GAME)

func _on_back_button_pressed() -> void:
	_save_profile()
	get_tree().change_scene_to_file(Screens.TITLE)
```

---

## 5. Create Game (`ui/multiplayer/CreateGame.tscn` + `.gd`)

### Scene

Layout copied from `MapSetup` (list on the left, preview on the right). Copy the nodes, don't instance `MapSetup`.

```
CreateGame (Control, Full Rect)                     script: CreateGame.gd
├─ TitleLabel (Label)                               "Create Game", top center
├─ %MapList (ItemList)                              position (20, 50), size (310, 200)
├─ %MapPreview (TextureRect)                        position (340, 50), size (200, 200)
│                                                   expand_mode = Ignore Size, stretch_mode = Keep Aspect Centered
├─ SettingsGrid (GridContainer, columns = 2)        position (20, 260)
│  ├─ Label "Players"          ├─ %PlayersLabel (Label)
│  ├─ Label "Mode"             ├─ %ModeDropdown (OptionButton)
│  └─ Label "Game name"        └─ %GameNameEdit (LineEdit, custom_minimum_size.x = 200)
├─ %MessageLabel (Label)                            under the grid, autowrap Word, width ~500
├─ BackMarginContainer (bottom left) → BackButton   "Back"
└─ CreateMarginContainer (bottom right, copy MapSetup's StartMarginContainer) → %CreateButton  "Create"
```

| Node | Signal | Method |
|---|---|---|
| MapList | `item_selected` | `_on_map_list_item_selected` |
| CreateButton | `pressed` | `_on_create_button_pressed` |
| BackButton | `pressed` | `_on_back_button_pressed` |

### Script

```gdscript
extends Control

const MAX_GAME_NAME_LENGTH := 24

var _maps: Array[MapInfo] = []
var _selected_map: MapInfo = null

@onready var map_list: ItemList = %MapList
@onready var map_preview: TextureRect = %MapPreview
@onready var players_label: Label = %PlayersLabel
@onready var mode_dropdown: OptionButton = %ModeDropdown
@onready var game_name_edit: LineEdit = %GameNameEdit
@onready var create_button: Button = %CreateButton
@onready var message_label: Label = %MessageLabel

func _ready() -> void:
	game_name_edit.max_length = MAX_GAME_NAME_LENGTH
	game_name_edit.placeholder_text = _default_game_name()
	message_label.text = ""
	_populate_map_list()

func _default_game_name() -> String:
	return "%s's game" % OptionsManager.player_name

func _populate_map_list() -> void:
	_maps = MapRegistry.get_multiplayer_maps()
	map_list.clear()
	_selected_map = null
	if _maps.is_empty():
		map_list.add_item("No multiplayer maps yet")
		map_list.set_item_disabled(0, true)
		create_button.disabled = true
		return
	for map in _maps:
		map_list.add_item(map.display_name)
	map_list.select(0)
	_on_map_list_item_selected(0)

func _on_map_list_item_selected(index: int) -> void:
	_selected_map = _maps[index]
	map_preview.texture = _selected_map.thumbnail
	players_label.text = _players_text(_selected_map)
	_populate_modes(_selected_map)
	create_button.disabled = mode_dropdown.item_count == 0

# Only the modes this map supports. The item id is the MapInfo.Mode value, so
# get_selected_id() hands back the mode directly.
func _populate_modes(map: MapInfo) -> void:
	mode_dropdown.clear()
	for mode in map.supported_modes:
		mode_dropdown.add_item(MapInfo.MODE_NAMES[mode], mode)
	if mode_dropdown.item_count > 0:
		mode_dropdown.select(0)

func _players_text(map: MapInfo) -> String:
	if map.min_players == map.max_players:
		return "%d players" % map.max_players
	return "%d-%d players" % [map.min_players, map.max_players]

func _on_create_button_pressed() -> void:
	var game_name := game_name_edit.text.strip_edges()
	if game_name.is_empty():
		game_name = _default_game_name()
	var settings := {
		"game_name": game_name,
		"map_path": _selected_map.scene_path,
		"mode": mode_dropdown.get_selected_id(),
	}
	var error := NetworkManager.host(OptionsManager.player_name, OptionsManager.player_color, settings)
	if error != OK:
		message_label.text = "Couldn't create the game (%s). Is another copy of the game already hosting?" \
				% error_string(error)
		return
	# The scene change happens at the end of the frame. Stop a second click from hosting twice.
	create_button.disabled = true
	get_tree().change_scene_to_file(Screens.LOBBY)

func _on_back_button_pressed() -> void:
	get_tree().change_scene_to_file(Screens.MULTIPLAYER_MENU)
```

---

## 6. Lobby (`ui/multiplayer/Lobby.tscn` + `.gd`)

One scene for host and client. The host sees a mode dropdown, Start, and (Archon only) a slot dropdown per player. Clients see labels.

### Scene

```
Lobby (Control, Full Rect)                          script: Lobby.gd
├─ %GameNameLabel (Label)                           top center (where the other screens' title goes)
├─ %MapPreview (TextureRect)                        position (20, 50), size (160, 160), same expand/stretch as Create Game
├─ InfoGrid (GridContainer, columns = 2)            position (190, 50)
│  ├─ Label "Map"              ├─ %MapLabel (Label)
│  └─ Label "Mode"             └─ ModeBox (HBoxContainer)
│                                 ├─ %ModeLabel (Label)            clients
│                                 └─ %ModeDropdown (OptionButton)  host
├─ PlayersPanel (PanelContainer)                    position (20, 220), size (520, 160)
│  └─ VBoxContainer
│     ├─ Label "Players"
│     └─ %PlayerRows (VBoxContainer)                empty, rows are built in code
├─ LeaveMarginContainer (bottom left) → LeaveButton "Leave"
└─ StartMarginContainer (bottom right) → %StartButton "Start Game"
```

| Node | Signal | Method |
|---|---|---|
| ModeDropdown | `item_selected` | `_on_mode_dropdown_item_selected` |
| StartButton | `pressed` | `_on_start_button_pressed` |
| LeaveButton | `pressed` | `_on_leave_button_pressed` |

### Script

```gdscript
extends Control

var _map: MapInfo = null

@onready var game_name_label: Label = %GameNameLabel
@onready var map_preview: TextureRect = %MapPreview
@onready var map_label: Label = %MapLabel
@onready var mode_label: Label = %ModeLabel
@onready var mode_dropdown: OptionButton = %ModeDropdown
@onready var player_rows: VBoxContainer = %PlayerRows
@onready var start_button: Button = %StartButton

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
	_rebuild_player_rows(settings.mode)
	_refresh_start_button()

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
	start_button.text = "Start Game (%d/%d)" % [count, _map.max_players]
	start_button.disabled = count < _map.min_players or count > _map.max_players

func _on_start_button_pressed() -> void:
	start_button.disabled = true  # load_match changes scene at the end of the frame
	NetworkManager.start_match()

func _on_leave_button_pressed() -> void:
	# Host leaving: clients get server_disconnected -> Multiplayer Menu with "The host closed the game."
	# Client leaving: the host gets peer_disconnected -> lobby_changed -> its rows update.
	NetworkManager.leave()
	get_tree().change_scene_to_file(Screens.MULTIPLAYER_MENU)
```

Known rough edge: if the host has a slot dropdown open when someone joins, the rebuild closes it. Fine with 2 to 4 players. If it gets annoying, update rows in place instead of rebuilding them.

---

## 7. Find Game (`ui/multiplayer/FindGame.tscn` + `.gd`)

Join by IP works now. The list shows "No games found" until 2.4's `LanDiscovery` exists. The script is already written around the 2.4 contract (an `Array` of entries plus a "games changed" signal), so 2.4 only adds the connection (see the end of this section).

### Scene

```
FindGame (Control, Full Rect)                       script: FindGame.gd
├─ TitleLabel (Label)                               "Find Game", top center
├─ ListHeader (Label)                               "Games on your network", position (20, 50)
├─ %GameList (ItemList)                             position (20, 75), size (600, 200)
├─ ListButtons (HBoxContainer)                      position (20, 285)
│  ├─ %RefreshButton (Button)                       "Refresh"
│  └─ %JoinButton (Button)                          "Join"
├─ JoinByIpRow (HBoxContainer)                      position (20, 330)
│  ├─ Label                                         "Join by IP"
│  ├─ %IpEdit (LineEdit)                            text "127.0.0.1" (handy while testing), custom_minimum_size.x = 160
│  └─ %JoinIpButton (Button)                        "Join"
├─ %StatusLabel (Label)                             position (20, 370), autowrap Word, width ~600
└─ BackMarginContainer (bottom left) → BackButton   "Back"
```

| Node | Signal | Method |
|---|---|---|
| GameList | `item_selected` | `_on_game_list_item_selected` |
| GameList | `item_activated` (double-click / Enter) | `_on_game_list_item_activated` |
| RefreshButton | `pressed` | `_on_refresh_button_pressed` |
| JoinButton | `pressed` | `_on_join_button_pressed` |
| IpEdit | `text_submitted` | `_on_ip_edit_text_submitted` |
| JoinIpButton | `pressed` | `_on_join_ip_button_pressed` |
| BackButton | `pressed` | `_on_back_button_pressed` |

### Script

```gdscript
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

func _on_ip_edit_text_submitted(_text: String) -> void:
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
```

Things to know:

- **A bad IP takes a while to fail.** ENet keeps retrying before it fires `connection_failed`, which can take tens of seconds. Back cancels. If the wait is annoying in testing, `NetworkManager.join()` can shorten it after `create_client()` with `peer.get_peer(1).set_timeout(...)`. Not needed for this step.
- **What 2.4 changes here.** `LanDiscovery` emits `games_changed(games: Array)` with entries shaped like the comment at the top of the script. Add `host` (the host's player name) to 2.4's beacon; its sketch doesn't have it. Then change three lines: in `_ready()`, connect `games_changed` to `_show_games` and call `_show_games(<current list>)`; in `_on_refresh_button_pressed()`, call `_show_games(<current list>)`. Cast `port` and `mode` with `int()` when reading the JSON, as above.

---

## 8. Tests

Per the test exception, the code is written out here for you to type in.

**Required (keeps the existing T2 tests correct).** In `tests/unit/test_lobby.gd`, reset the settings in both hooks. Otherwise one test's mode leaks into the next:

```gdscript
func before_each():
	GameManager.Players = {}
	NetworkManager.match_settings = NetworkManager.DEFAULT_MATCH_SETTINGS.duplicate()

func after_each():
	GameManager.Players = {}
	NetworkManager.match_settings = NetworkManager.DEFAULT_MATCH_SETTINGS.duplicate()
	NetworkManager._loaded_peers.clear()
```

(`_loaded_peers.clear()` is the T8.2 line; it's here so both hooks are written out in full.)

**New tests for the mode defaults** (append to `tests/unit/test_lobby.gd`). On the offline peer `is_server()` is true, so `set_mode()` runs its host path:

```gdscript
func test_co_op_puts_everyone_on_team_0_with_own_slots():
	NetworkManager.match_settings.mode = MapInfo.Mode.CO_OP
	NetworkManager._add_player(1, "Host", "orange")
	NetworkManager._add_player(200, "A", "orange")
	assert_eq(GameManager.Players[1].team, 0)
	assert_eq(GameManager.Players[200].team, 0)
	assert_eq(GameManager.Players[1].player_id, 0)
	assert_eq(GameManager.Players[200].player_id, 1)

func test_archon_puts_everyone_on_slot_0_and_team_0():
	NetworkManager.match_settings.mode = MapInfo.Mode.ARCHON
	NetworkManager._add_player(1, "Host", "orange")
	NetworkManager._add_player(200, "A", "orange")
	assert_eq(GameManager.Players[200].player_id, 0, "shares the host's units")
	assert_eq(GameManager.Players[200].team, 0)

func test_set_mode_reapplies_defaults_to_everyone():
	NetworkManager._add_player(1, "Host", "orange")
	NetworkManager._add_player(200, "A", "orange")
	NetworkManager.set_mode(MapInfo.Mode.ARCHON)
	assert_eq(GameManager.Players[200].player_id, 0)
	NetworkManager.set_mode(MapInfo.Mode.HEAD_TO_HEAD)
	assert_eq(GameManager.Players[1].player_id, 0, "host keeps slot 0")
	assert_eq(GameManager.Players[200].player_id, 1)
	assert_eq(GameManager.Players[200].team, 1)

func test_set_mode_is_stored_in_match_settings():
	NetworkManager._add_player(1, "Host", "orange")
	NetworkManager.set_mode(MapInfo.Mode.CO_OP)
	assert_eq(NetworkManager.match_settings.mode, MapInfo.Mode.CO_OP)

func test_map_registry_finds_map_by_scene_path():
	var map := MapRegistry.get_map_by_scene_path("res://maps/MultiplayerTestMap/MultiplayerTestMap.tscn")
	assert_not_null(map)
	assert_true(map.for_multiplayer)
	assert_null(MapRegistry.get_map_by_scene_path("res://nope.tscn"))
```

---

## 9. Manual checks for this section

On top of Step 2's "Done when" list:

- [ ] Title → Multiplayer → Back → Multiplayer: name and color are still filled in. Same after quitting and relaunching.
- [ ] An empty or spaces-only name disables Create and Find.
- [ ] Create with an empty game name → lobby shows "<name>'s game".
- [ ] Two instances: A creates, B joins `127.0.0.1` → both lobbies list both players with the right "(host)" / "(you)" tags and colors.
- [ ] Host switches mode to Archon → both lobbies show both players on Slot 1, Team 1; the host gets slot dropdowns. Back to Head-to-Head → Slot 1/Team 1 and Slot 2/Team 2.
- [ ] B clicks Leave → A's lobby drops to 1/2 and Start disables. B can join again.
- [ ] A clicks Leave → B lands on the Multiplayer Menu with "The host closed the game."
- [ ] B joins an IP with nobody hosting → after the timeout, Find Game shows the "Couldn't reach" message and Join works again. Back during "Connecting..." also works.
- [ ] Host quits mid-match (Exit Game) → client lands on the Multiplayer Menu with the message, **not paused** (buttons respond).
- [ ] Start a match, exit to menu, Create again → no "port in use" error.
