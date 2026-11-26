# Player.gd Refactor (2026-11-25)

**Status:** Plan, not started.
**Roadmap:** Phase 7, item 3. Comes before the multiplayer work (`notes/2026-11-25_multiplayer-sync/multiplayer_sync.md`).
**Goal:** split the 651-line `src/player/Player.gd` into small child nodes with one job each, the same way `Unit` was split into components (`notes/completed/2026-10-18_unit-components/`). The last step also changes one network behavior: **selection stops being networked, and every command carries the list of units it applies to.** Co-op and Archon need that change, so it is the link between this refactor and the multiplayer work.
**Safety net:** the GUT suite (`tests/`). Run it before you start and after every step. Every step below should leave the game playable and the tests green.

---

## Part 1: What Player.gd does today

One script does eight jobs:

| Job | Functions / state | Lines (approx.) |
|---|---|---|
| Identity | `player_id`, `player_color`, `network_id`, `team`, `load_data()` | 7-11, 111-117 |
| Local view wiring | `_ready()` (HUD, fog, command card, camera) | 50-65 |
| Mouse cursor | `_process()`, `_update_mouse_cursor()` | 67-109 |
| Input parsing | `_unhandled_input()`, `_read_shift_command()`, `_read_and_queue_command()`, minimap + command-card handlers | 132-211, 384-467 |
| World queries | `_query_units_in_rectangle()`, `_query_unit_at_point()`, `_find_units_of_type_on_screen()` | 290-332, 636-651 |
| Selection state | `selected`, `weakref_selected`, `_deselect_all()`, `_execute_box_selection()`, `_toggle_unit_in_selection()`, `_on_unit_died()`, `get_movement_group()`, control groups | 213-288, 334-359, 569-634 |
| Building commands | `_set_pending_command_type()`, `_queue_command_at_world_position()`, `_build_click_command()`, `_click_target_type()`, shift queue | 361-500, 528-567 |
| Network transport | `command_list`, `_physics_process()`, `issue_units_command()` RPC, formation offsets | 39-41, 119-130, 502-526 |

Other code reaches into its internals:

- `BaseMap._set_unit_selection()` appends to `commander.selected` and `commander.weakref_selected` and connects `commander._on_unit_died` (private).
- `BaseMap._set_movement_groups()` reads `weakref_selected` and calls `get_movement_group()`.
- `Unit.set_movement_target()` (`Unit.gd:251`) calls `active_commander.get_movement_group()` on **every** move, including patrol turn-arounds and lost-target moves.
- `tests/helpers/TestGame.gd` calls `_deselect_all()`, `_execute_box_selection()`, `issue_units_command()` and reads `selected`.
- `GameManager`, `SaveLoadManager` and `Minimap` only read identity fields and the HUD/camera/fog refs. They don't need to change.

---

## Part 2: Problems worth fixing (all confirmed in the code)

1. **Two parallel selection lists.** `selected` and `weakref_selected` have to be kept in sync by hand in five places (`_deselect_all`, `_execute_box_selection`, `_toggle_unit_in_selection`, `_on_unit_died`, `BaseMap._set_unit_selection`). One `Array[Unit]` plus `is_instance_valid()` is enough. The `unit_died` signal already prunes it.
2. **The screen-to-world formula is copied 8 times:** `(((pos - camera.midpoint) / camera.zoom) + camera.get_screen_center_position())`. One helper on `Camera.gd` fixes it, and if the camera math ever changes there's only one place to touch.
3. **Dead code:**
   - Lines 163-166 and 183-186 are the same `if is_selecting` block, twice.
   - The shift+click block at lines 174-180 never runs. Every non-double-click left press with nothing armed returns at line 156 (`_start_box_selection` then `return`). A double-click on your own unit returns at line 151. The only press that reaches line 174 is a double-click on an enemy or on empty ground, and the block does nothing for those. The real shift+click toggle is in `_finalize_box_selection()` (line 271). The block's comment also points at a stale line number ("Player.gd:83").
   - `unit_command_modifier`, `command_name_list` and `command_position_list` are declared and never used.
   - `command_issued` and `command_to_issue` are member variables that are only ever used as locals.
4. **Copy-paste branches:**
   - The `MOUSE_BUTTON_LEFT` and `MOUSE_BUTTON_RIGHT` branches of `_queue_command_at_world_position()` are identical except for the "nothing armed" check.
   - Hold/Stop are built in `_issue_hold_command()`/`_issue_stop_command()` and again, inline, in `_read_shift_command()`. The only difference is which queue they go into.
   - `_read_shift_command()` and `_read_and_queue_command()` repeat the same key → command mapping.
5. **`@export var command_list`** is exported for no reason. It isn't in the replication config (confirmed in `notes/notes_multiplayer.md` Issue 2), and the "Multiplayer variables" comment above it is misleading.
6. **Selection is broadcast to every peer** (`_deselect_all`, `_execute_box_selection` and `_toggle_unit_in_selection` are all `any_peer` RPCs). That causes three problems once there's more than one human per team:
   - `unit.select()` turns on the selection ring on **every** peer, so in Co-op you'd see your ally's selection rings.
   - In Archon, two people controlling the same units overwrite each other's `unit.selected` and `unit.active_commander`.
   - `issue_units_command()` sends formation offsets computed from the sender's `selected` but loops over each receiver's own `selected`. If the two lists differ (a unit died a frame earlier on one peer), offsets go to the wrong units. The `if unit_index >= position_modifier.size(): break` guard stops the crash but hides the mismatch.

   This is Step 5 below.

---

## Part 3: Target structure

```
Player (Node2D, Player.gd)          identity + wiring, ~70 lines
├── Camera2D (Camera.gd)            + screen_to_world()
├── SelectDraw
├── FogOfWar
├── PlayerSelection (Node)          NEW: selected units, control groups, movement group
├── CommandIssuer (Node)            NEW: builds commands, sends them, applies them (the RPC)
├── PlayerInput (Node)              NEW: mouse/keys, box drag, armed command, shift queue, cursor
├── MultiplayerSynchronizer         (kept for now; see the multiplayer doc, Part 1.1)
└── CanvasLayer (PauseMenu, ScoreHUD, CommandCardUI)
```

Dependencies only point one way: `PlayerInput` → `PlayerSelection` + `CommandIssuer`, and `CommandIssuer` → `PlayerSelection`. Neither of the two lower nodes knows `PlayerInput` exists, so tests can drive `PlayerSelection` and `CommandIssuer` directly with no fake input events.

Why child nodes and not `RefCounted` classes: it matches the Unit components, nodes get `_physics_process` for free (`CommandIssuer` needs it), and **RPCs have to live on a node**.

Not doing (YAGNI, per `[[feedback_architecture_scope_judgment]]`): splitting `Player` into a "player slot" data object and a separate "controller" object. Archon looks like it needs that, but `GameManager.Players` already holds the per-peer slot data. Two `Player` nodes with the same `player_id` works once selection is local (the multiplayer doc, Part 2.3, explains why).

---

## Part 4: Steps

Each step is its own commit. Run the tests and do the quick manual check (Part 5) after each one.

### Step 1: Cleanups inside Player.gd (no new files)

**1a. Camera helper.** Add to `Camera.gd`:

```gdscript
# Screen pixel -> world position, using the rendered (smoothed) camera center.
func screen_to_world(screen_position: Vector2) -> Vector2:
	return ((screen_position - midpoint) / zoom) + get_screen_center_position()
```

Then replace all 8 copies in `Player.gd` (lines 90, 142, 146, 165, 176, 185, 257, 264, 430, 466; some of these go away in 1b). For example:

```gdscript
var world_position = camera.screen_to_world(event.position)
```

**1b. Delete dead code:** the second `if is_selecting` block (lines 182-186), the shift+click block (lines 168-180), and the unused vars `unit_command_modifier`, `command_name_list`, `command_position_list`. Make `command_issued` and `command_to_issue` local variables (`var command := ...`). Change `@export var command_list: Array = []` to `var _outgoing_commands: Array = []` and rename its uses.

**1c. One key → command table.** Replaces the duplicated `if/elif` chains:

```gdscript
const KEY_COMMANDS := {
	"move": Command.Type.MOVE,
	"attack_move": Command.Type.ATTACK_MOVE,
	"patrol": Command.Type.PATROL,
	"hold": Command.Type.HOLD,
	"stop": Command.Type.STOP,
}
# HOLD and STOP apply immediately. Everything else arms and waits for a click.
const INSTANT_COMMANDS := [Command.Type.HOLD, Command.Type.STOP]

# Returns true if the key was a command key.
func _handle_command_key(event: InputEventKey, is_shift: bool) -> bool:
	for action in KEY_COMMANDS:
		if event.is_action_pressed(action):
			_press_command(KEY_COMMANDS[action], is_shift)
			return true
	return false

func _press_command(command_type: Command.Type, is_shift: bool) -> void:
	if command_type in INSTANT_COMMANDS:
		_set_pending_command_type(Command.Type.NONE)
		command_card_ui.command_card.set_armed_command(command_type)
		var command := Command.new(command_type, Vector2.ZERO, Time.get_ticks_msec())
		if is_shift:
			shift_command_queue.append(command.to_dict())
		else:
			_outgoing_commands.append({"command": command.to_dict(), "is_shift": false})
	else:
		_set_pending_command_type(command_type)
```

`_on_command_card_pressed(command_type)` becomes `_press_command(command_type, false)`. Then delete `_issue_move_command`, `_issue_attack_move_command`, `_issue_patrol_command`, `_issue_hold_command` and `_issue_stop_command`. In `_read_shift_command()` the `InputEventKey` branch becomes `_handle_command_key(event, true)`, and in `_read_and_queue_command()` it becomes `_handle_command_key(event, false)`.

**1d. Collapse the LEFT/RIGHT branches:**

```gdscript
# Returns true if a command was actually queued. A left-click with nothing armed isn't a
# command (it's selection's job), so it returns false.
func _queue_command_at_world_position(world_position: Vector2, button_index: int, is_shift_command: bool = false, can_target_units: bool = true) -> bool:
	if button_index != MOUSE_BUTTON_LEFT and button_index != MOUSE_BUTTON_RIGHT:
		return false
	if button_index == MOUSE_BUTTON_LEFT and pending_command_type == Command.Type.NONE:
		return false
	var command := _build_click_command(pending_command_type, world_position, can_target_units)
	if is_shift_command:
		shift_command_queue.append(command.to_dict())
		previous_mouse_location = world_position
	else:
		_outgoing_commands.append({"command": command.to_dict(), "is_shift": false})
	# Reset pending command type for future commands
	_set_pending_command_type(Command.Type.NONE)
	return true
```

**1e. Make `_click_target_type()` static** (it only reads its arguments and `team`):

```gdscript
static func click_target_type(command_type: Command.Type, target_unit: Unit, my_team: int) -> Command.Type:
	if target_unit == null:
		return Command.Type.NONE
	if command_type != Command.Type.ATTACK_MOVE and command_type != Command.Type.NONE:
		return Command.Type.NONE
	var is_enemy: bool = target_unit.unit_owner == null or target_unit.unit_owner.team != my_team
	if command_type == Command.Type.ATTACK_MOVE or is_enemy:
		return Command.Type.ATTACK
	return Command.Type.FOLLOW
```

Update its two callers to pass `team`. Being static makes it easy to unit test (see Part 6).

Expect Step 1 to remove roughly 100 lines with no behavior change.

### Step 2: Extract `PlayerSelection`

New file `src/player/PlayerSelection.gd`. Add a plain `Node` named `PlayerSelection` to `Player.tscn` with this script.

```gdscript
extends Node

class_name PlayerSelection

# Emitted after any change, with the current list. The selection panel listens to this.
signal changed(units: Array)

const DOUBLE_TAP_WINDOW_MS := 400

var units: Array[Unit] = []
var control_groups: Dictionary = {}  # slot -> Array of WeakRef
var _last_recall_time_by_group: Dictionary = {}
var _movement_group_snapshot = null

@onready var player: Player = get_parent()

func is_empty() -> bool:
	_prune()
	return units.is_empty()

func has(unit) -> bool:
	return units.has(unit)

func add(unit: Unit) -> void:
	_add_without_notify(unit)
	_notify()

func add_many(new_units: Array) -> void:
	for unit in new_units:
		_add_without_notify(unit)
	_notify()

func remove(unit: Unit) -> void:
	if not units.has(unit):
		return
	_release(unit)
	units.erase(unit)
	_notify()

func toggle(unit: Unit) -> void:
	if units.has(unit):
		remove(unit)
	else:
		add(unit)

func clear() -> void:
	for unit in units:
		_release(unit)
	units.clear()
	_notify()

func replace_with(new_units: Array) -> void:
	for unit in units:
		_release(unit)
	units.clear()
	add_many(new_units)

# Built once per selection and shared by every unit given the same order.
# Never mutated after it's built: selection changes swap in a fresh one, so
# units already moving keep the squad they were ordered with.
func get_movement_group() -> Dictionary:
	if _movement_group_snapshot == null:
		_movement_group_snapshot = {}
		for unit in units:
			if is_instance_valid(unit):
				_movement_group_snapshot[unit.get_instance_id()] = true
	return _movement_group_snapshot

func assign_group(slot: int) -> void:
	if is_empty():
		return
	control_groups[slot] = units.map(func(u): return weakref(u))

# Selects the group. Returns true on a double-tap, so the caller can center the camera.
func recall_group(slot: int) -> bool:
	if not control_groups.has(slot):
		return false
	var alive_units: Array = []
	for weak_unit in control_groups[slot]:
		var unit = weak_unit.get_ref()
		if is_instance_valid(unit):
			alive_units.append(unit)
	control_groups[slot] = alive_units.map(func(u): return weakref(u)) # prune while we're here
	if alive_units.is_empty():
		return false

	var now := Time.get_ticks_msec()
	var is_double_tap: bool = _last_recall_time_by_group.has(slot) \
			and (now - _last_recall_time_by_group[slot]) < DOUBLE_TAP_WINDOW_MS
	_last_recall_time_by_group[slot] = now
	replace_with(alive_units)
	return is_double_tap

func _add_without_notify(unit) -> void:
	# Skip units already selected, so a shift+drag over them doesn't add duplicates.
	if unit == null or not is_instance_valid(unit) or units.has(unit):
		return
	units.append(unit)
	if not unit.state_machine.unit_died.is_connected(_on_unit_died):
		unit.state_machine.unit_died.connect(_on_unit_died)
	unit.select()
	unit.active_commander = player

func _release(unit) -> void:
	if not is_instance_valid(unit):
		return
	unit.deselect()
	if unit.state_machine.unit_died.is_connected(_on_unit_died):
		unit.state_machine.unit_died.disconnect(_on_unit_died)

func _on_unit_died(unit) -> void:
	units.erase(unit)
	_notify()

func _prune() -> void:
	units.assign(units.filter(func(u): return is_instance_valid(u)))

func _notify() -> void:
	_movement_group_snapshot = null
	changed.emit(units)
```

In `Player.gd`, keep the three RPCs for now (they go away in Step 5), but make them thin wrappers:

```gdscript
@rpc("any_peer", "call_local", "reliable")
func _deselect_all():
	selection.clear()
	# Reset pending command type for future commands
	_set_pending_command_type(Command.Type.NONE)

@rpc("any_peer", "call_local", "reliable")
func _execute_box_selection(unit_paths: Array[NodePath]):
	selection.add_many(unit_paths.map(func(p): return get_node_or_null(p)))

@rpc("any_peer", "call_local", "reliable")
func _toggle_unit_in_selection(unit_path: NodePath) -> void:
	var unit = get_node_or_null(unit_path)
	if unit != null:
		selection.toggle(unit)
```

Also:
- Delete `selected`, `weakref_selected`, `control_groups`, `_last_recall_time_by_group`, `_movement_group_snapshot`, `get_movement_group()` and `_on_unit_died()` from `Player.gd`.
- Replace `selected != []` with `not selection.is_empty()`, and `selected` with `selection.units` everywhere else (`_physics_process`, `issue_units_command`, `_read_shift_command`'s line drawing).
- In `_ready()` (local branch): `selection.changed.connect(command_card_ui.selection_panel.update_from_selection)`. Then delete the three manual `update_from_selection` calls.
- `_assign_control_group(slot)` becomes `selection.assign_group(slot)`. `_recall_control_group(slot)` becomes:

```gdscript
func _recall_control_group(slot: int) -> void:
	# Selection is still networked until Step 5, so recall goes through the RPCs.
	if not selection.control_groups.has(slot):
		return
	var is_double_tap := selection.recall_group(slot)
	# recall_group() only changed the local selection. Mirror it to the other peers.
	var paths: Array[NodePath] = []
	paths.assign(selection.units.map(func(u): return u.get_path()))
	_deselect_all.rpc()
	_execute_box_selection.rpc(paths)
	if is_double_tap:
		_center_camera_on(selection.units)

func _center_camera_on(units: Array) -> void:
	if units.is_empty():
		return
	var centroid := Vector2.ZERO
	for unit in units:
		centroid += unit.position
	camera.position = centroid / units.size()
	camera.reset_smoothing()
```

(The double RPC is a bit clumsy, but it's temporary. Step 5 deletes it.)

**Callers outside Player.gd:**

`BaseMap._set_unit_selection()`:

```gdscript
func _set_unit_selection(unit: Unit):
	# There should be no way to be selected and not have an active commander.
	if unit.active_commander != null:
		# At this point, "unit.active_commander" should be an ID value.
		var commander = player_map[unit.active_commander]
		unit.active_commander = commander
		if unit.selected == true:
			commander.selection.add(unit)
```

`BaseMap._set_movement_groups()`:

```gdscript
func _set_movement_groups():
	for player_id in player_map:
		var group = player_map[player_id].selection.get_movement_group()
		for unit in player_map[player_id].selection.units:
			if is_instance_valid(unit):
				unit.movement_group = group
```

`Unit.set_movement_target()` line 251: `movement_group = active_commander.selection.get_movement_group()` (Step 5 removes this line).

`TestGame.gd`:

```gdscript
func _select(units: Array) -> void:
	_player().selection.replace_with(units)
```

and in `_order()`: `offsets.resize(player.selection.units.size())`. In `test_unit_commands.gd:135`: `_player().selection.has(unit)`.

### Step 3: Extract `CommandIssuer`

New file `src/player/CommandIssuer.gd`, plus a `Node` named `CommandIssuer` in `Player.tscn`. It owns the outgoing buffer, building commands from clicks, and the RPC that applies them.

```gdscript
extends Node

class_name CommandIssuer

@onready var player: Player = get_parent()

# Orders waiting to go out on the next physics tick: { "command": ..., "is_shift": bool }.
# Local to the owning peer. Never replicated.
var _outgoing: Array = []

func send(command_payload, is_shift: bool) -> void:
	_outgoing.append({"command": command_payload, "is_shift": is_shift})

func _physics_process(_delta: float) -> void:
	if _outgoing.is_empty():
		return
	var order = _outgoing.pop_front()
	var units := player.selection.units
	var offsets := []
	if not units.is_empty():
		offsets = Utility.flock_movement(units, offsets)
	apply_command.rpc(order.command, offsets, order.is_shift)

# Builds the command for a click. Like StarCraft, a click that lands on a unit's
# hitbox can target that unit:
# - Attack-move: ATTACK any unit, including your own.
# - Default right-click (nothing armed): ATTACK an enemy, FOLLOW an own/allied
#   unit, otherwise it's a plain move.
# Move/Patrol ignore hitboxes. Minimap clicks pass target_unit = null, since
# a minimap pixel covers too much ground to mean "that unit".
func build_click_command(command_type: Command.Type, world_position: Vector2, target_unit: Unit) -> Command:
	var timestamp := Time.get_ticks_msec()
	match click_target_type(command_type, target_unit, player.team):
		Command.Type.ATTACK:
			target_unit.flash_command_target(Unit.ATTACK_FLASH_COLOR)
			return Command.new(Command.Type.ATTACK, world_position, timestamp, target_unit.get_path())
		Command.Type.FOLLOW:
			target_unit.flash_command_target(Unit.FOLLOW_FLASH_COLOR)
			return Command.new(Command.Type.FOLLOW, world_position, timestamp, target_unit.get_path())
	if command_type == Command.Type.NONE:
		command_type = Command.Type.MOVE
	return Command.new(command_type, world_position, timestamp)

# (the static click_target_type() from Step 1e moves here unchanged)

@rpc("any_peer", "call_local", "reliable")
func apply_command(issued_command, position_modifier, is_shift_command: bool = false):
	# Body of Player.issue_units_command(), unchanged except `selected` -> `player.selection.units`.
	...
```

Note the signature change. `build_click_command()` takes the already-queried `target_unit` (or `null`) instead of `can_target_units`, so `CommandIssuer` never does physics queries. The input side queries the unit (or passes `null` for minimap clicks).

In `Player.gd`, every `_outgoing_commands.append({...})` becomes `commands.send(command.to_dict(), false)`. `_queue_shift_command()` becomes `commands.send(shift_command_queue.duplicate(true), true)`. Delete `_physics_process`, `issue_units_command`, `_build_click_command` and `click_target_type` from `Player.gd`.

The RPC moves from `Player` to `Player/CommandIssuer`. That's fine: every peer builds the same Player scene, so the path exists everywhere.

`TestGame._order()`: `player.commands.apply_command(...)` with the same arguments as before.

### Step 4: Extract `PlayerInput`

New file `src/player/PlayerInput.gd`, plus a `Node` named `PlayerInput` in `Player.tscn`. Everything left in `Player.gd` that reacts to the mouse or keyboard moves here **verbatim**, with these renames:

| Old (Player.gd) | New (PlayerInput.gd) |
|---|---|
| `_process`, `_update_mouse_cursor` | same names |
| `_unhandled_input` | same name; drop the outer authority `if` (Player turns this node off instead, see below) |
| `is_selecting`, `selection_start`, `selection_rectangle`, `_selection_is_append`, `_selection_start_screen`, `CLICK_DRAG_THRESHOLD` | same names |
| `pending_command_type`, `_set_pending_command_type` | `armed_command`, `_set_armed_command` |
| `shift_command_queue`, `previous_mouse_location`, `_read_shift_command`, `_queue_shift_command`, `_read_and_queue_command` | same names |
| `KEY_COMMANDS`, `INSTANT_COMMANDS`, `_handle_command_key`, `_press_command` | same names |
| `_queue_command_at_world_position` | same name; calls `player.commands.build_click_command(armed_command, world_position, _query_unit_at_point(world_position) if can_target_units else null)` |
| `_start_box_selection`, `_finalize_box_selection` | same names |
| `_query_units_in_rectangle`, `_query_unit_at_point`, `_find_units_of_type_on_screen` | same names |
| `_on_command_card_pressed`, `_on_minimap_left_clicked`, `_on_minimap_right_clicked` | `on_command_card_pressed`, `on_minimap_left_clicked`, `on_minimap_right_clicked` (public, since Player connects them) |
| `_recall_control_group`, `_center_camera_on` | same names |
| the escape / pause block | same |

At the top of `PlayerInput.gd`:

```gdscript
extends Node

class_name PlayerInput

@onready var player: Player = get_parent()
@onready var camera = player.get_node("Camera2D")
@onready var select_draw = player.get_node("SelectDraw")
@onready var selection: PlayerSelection = player.get_node("PlayerSelection")
@onready var commands: CommandIssuer = player.get_node("CommandIssuer")
@onready var pause_menu = player.get_node("CanvasLayer/PauseMenu")
@onready var command_card_ui = player.get_node("CanvasLayer/CommandCardUI")
```

The selection RPCs still live on `Player` until Step 5, so for this step call them as `player._deselect_all.rpc()` and similar. `_query_*` need `player.player_id` and `player.get_world_2d()`. `PlayerInput` is a plain `Node`, not a `CanvasItem`, so it has no `get_world_2d()` of its own.

`Player.gd` ends up like this:

```gdscript
extends Node2D

class_name Player

var player_id := 0
var player_color := "orange"
var network_id := 1
var team := 0
var starting_camera_position = null

@onready var camera = $Camera2D
@onready var select_draw = $SelectDraw
@onready var fog_of_war = $FogOfWar
@onready var selection: PlayerSelection = $PlayerSelection
@onready var commands: CommandIssuer = $CommandIssuer
@onready var player_input: PlayerInput = $PlayerInput
@onready var pause_menu = $CanvasLayer/PauseMenu
@onready var score_hud = $CanvasLayer/ScoreHUD
@onready var command_card_ui = $CanvasLayer/CommandCardUI

func _ready():
	$MultiplayerSynchronizer.set_multiplayer_authority(network_id)
	var local := is_local()
	score_hud.set_should_be_visible(local)
	command_card_ui.set_should_be_visible(local)
	fog_of_war.set_should_be_visible(local)
	if local:
		selection.changed.connect(command_card_ui.selection_panel.update_from_selection)
		command_card_ui.command_card.command_pressed.connect(player_input.on_command_card_pressed)
		command_card_ui.minimap_left_clicked.connect(player_input.on_minimap_left_clicked)
		command_card_ui.minimap_right_clicked.connect(player_input.on_minimap_right_clicked)
		camera.make_current()
	else:
		# Only the local player reads input and drives a cursor.
		player_input.set_process(false)
		player_input.set_process_unhandled_input(false)

# True on the peer that controls this Player.
func is_local() -> bool:
	return $MultiplayerSynchronizer.get_multiplayer_authority() == multiplayer.get_unique_id()

func load_data(save_data: Dictionary):
	player_id = save_data.player_id
	player_color = save_data.player_color
	network_id = save_data.network_id
	team = save_data.team
	starting_camera_position = save_data.camera_position

func _exit_tree() -> void:
	# Leaving a match (exit to menu, restart, load) mid-hover would otherwise
	# carry a red Hover or Target cursor onto the menu screen.
	Cursor.show_menu()

# Selection RPCs: deleted in Step 5.
# (_deselect_all, _execute_box_selection, _toggle_unit_in_selection from Step 2)
```

Watch out: a child's `_ready()` runs **before** its parent's. So `PlayerInput` can't check authority in its own `_ready()`, because `Player._ready()` hasn't set it yet. That's why `Player` switches `PlayerInput` off from the parent side.

### Step 5: Local selection, and commands carry their units

This is the one behavior change. After it, selection exists only on the peer that made it, and each command names its units.

**5a. Selection becomes local.** Delete the three selection RPCs from `Player.gd`. In `PlayerInput`, call `PlayerSelection` directly:

| Was | Becomes |
|---|---|
| `player._deselect_all.rpc()` then `player._execute_box_selection.rpc(paths)` | `selection.replace_with(units)` |
| `player._execute_box_selection.rpc(paths)` (append) | `selection.add_many(units)` |
| `player._toggle_unit_in_selection.rpc(path)` | `selection.toggle(unit)` |
| `_recall_control_group()` | `if selection.recall_group(slot): _center_camera_on(selection.units)` |

Wherever the old code called `_deselect_all`, also call `_set_armed_command(Command.Type.NONE)`, to keep the "clearing the selection disarms the command" behavior.

`_query_units_in_rectangle()` and `_find_units_of_type_on_screen()` should return `Array` of `Unit` instead of `Array[NodePath]`, since nothing needs paths anymore.

**5b. Commands carry unit paths.** In `CommandIssuer`:

```gdscript
func _physics_process(_delta: float) -> void:
	if _outgoing.is_empty():
		return
	var order = _outgoing.pop_front()
	var units: Array = player.selection.units.filter(func(u): return is_instance_valid(u))
	if units.is_empty():
		return
	var unit_paths: Array[NodePath] = []
	unit_paths.assign(units.map(func(u): return u.get_path()))
	var offsets = Utility.flock_movement(units, [])
	apply_command.rpc(unit_paths, order.command, offsets, order.is_shift)

# Runs on every peer. offsets[i] belongs to unit_paths[i], so peers can't mismatch them.
@rpc("any_peer", "call_local", "reliable")
func apply_command(unit_paths: Array[NodePath], issued_command, offsets: Array, is_shift_command: bool = false) -> void:
	var units: Array = []
	for path in unit_paths:
		# Keep nulls so indexes still line up with offsets.
		units.append(get_node_or_null(path))

	# One movement group per order, built on each peer from that order's units
	# (instance ids are local, so each peer builds its own).
	var movement_group := {}
	for unit in units:
		if is_instance_valid(unit):
			movement_group[unit.get_instance_id()] = true

	var command_list: Array = issued_command if is_shift_command else [issued_command]
	for i in units.size():
		var unit = units[i]
		if not is_instance_valid(unit) or unit.is_dying():
			continue
		# A peer can only order units its player may command.
		if not unit.valid_commanders.has(player.player_id):
			continue
		unit.movement_group = movement_group
		for command in command_list:
			var command_copy = command.duplicate()
			if command_copy.position != Vector2.ZERO:
				command_copy.position += offsets[i]
			unit.state_machine.process_command(command_copy, is_shift_command)
```

**5c. `Unit.set_movement_target()` stops asking the commander.** Delete line 251 (`movement_group = ...`). The group is now set once per order in `apply_command()`. This is needed, not just tidier: on other peers `unit.active_commander` is never set anymore, so that line would crash there. It also fixes a quiet bug. Patrol turn-arounds and lost-target moves used to grab the commander's *current* selection as their squad. Now they keep the squad they were ordered with, which is what `get_movement_group()`'s comment always said should happen.

`BaseMap._set_movement_groups()` (save/load, single player only) keeps working unchanged.

**5d. TestGame:**

```gdscript
func _order(type: Command.Type, position: Vector2, target: Node = null, shift := false) -> void:
	var player = _player()
	var target_path := target.get_path() if target != null else NodePath()
	var command := Command.new(type, position, Time.get_ticks_msec(), target_path).to_dict()
	var units: Array = player.selection.units
	var unit_paths: Array[NodePath] = []
	unit_paths.assign(units.map(func(u): return u.get_path()))
	var offsets := []
	offsets.resize(units.size())
	offsets.fill(Vector2.ZERO)
	# The shift branch of apply_command() expects a list of commands.
	player.commands.apply_command(unit_paths, [command] if shift else command, offsets, shift)
```

The `_select()` comment ("set_movement_target() depends on that") is no longer true after 5c. Update it.

**What doesn't change:** save/load. Saves are single-player only, and on the local peer `unit.selected` and `unit.active_commander` are still set by `PlayerSelection` exactly as before. `SaveLoadManager` keeps reading them.

---

## Part 5: Manual check after each step (single player, ~3 minutes)

- [ ] Box select, click-select, click empty ground clears, drag over nothing keeps the selection
- [ ] Shift+drag adds, shift+click toggles one unit
- [ ] Double-click selects all on-screen units of that type
- [ ] Ctrl+1 / 1 / double-tap 1 centers the camera
- [ ] Right-click ground (move), enemy (attack, red flash), own unit (follow, green flash)
- [ ] A then left-click, A then left-click on own unit (attacks it), M, P, H, S, and the same from the command card
- [ ] Shift-queue 3 waypoints and check the lines draw, then release shift and check the units walk the queue
- [ ] Minimap left-click (pans), right-click (moves), armed command + minimap click
- [ ] Cursor: red over enemies, green over own units, target cursor when armed, drag cursor when box-selecting
- [ ] Save, load, keep playing (selection restored, units still move as a group)

After Step 5, also run a 2-instance LAN game (multiplayer doc, Part 4) and confirm the **other** player's selection rings no longer show on your screen.

---

## Part 6: Tests worth adding while you're in here

Small and cheap, and they lock in behavior the refactor touches:

- `test_click_target_type.gd`: the static `CommandIssuer.click_target_type()`. Cover: null target → NONE; MOVE armed + enemy → NONE; nothing armed + enemy → ATTACK; nothing armed + ally → FOLLOW; ATTACK_MOVE + own unit → ATTACK; ownerless unit → ATTACK.
- `test_player_selection.gd`: add/toggle/clear; a unit dying leaves the selection; `recall_group` prunes dead units; `get_movement_group()` returns the same dictionary until the selection changes.
- `test_unit_commands.gd`: one test where a unit dies between `_select()` and `_order()`, to check the remaining units still get the right offsets (this is the bug Step 5 fixes).

---

## Definition of Done

- [ ] `Player.gd` is under ~100 lines: identity, wiring, `is_local()`, `load_data()`
- [ ] `PlayerSelection`, `CommandIssuer`, `PlayerInput` exist as child nodes of `Player.tscn`
- [ ] No `weakref_selected`, no duplicate screen-to-world formula, no dead vars
- [ ] Nothing outside `src/player/` touches a `_private` member of `Player` (`BaseMap`, `TestGame` use the public API)
- [ ] Selection is local; `apply_command` carries unit paths; `Unit.set_movement_target()` no longer reads `active_commander`
- [ ] GUT suite green, Part 5 checklist passes, 2-instance LAN smoke test passes
