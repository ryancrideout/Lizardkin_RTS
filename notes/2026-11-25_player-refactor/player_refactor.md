# Player.gd Refactor (2026-11-25)

**Status:** Steps 1-5 implemented (commit `22c5418`). The 2026-11-26 review found 6 bugs in Steps 4-5, and the fixes are in **Part 4.5**. Apply those, then add the tests in Part 6 and do the Part 5 manual check.

**Naming note:** the code uses `player.player_selection` / `player.command_issuer` where this doc's Steps 3-5 say `player.selection` / `player.commands`. Keep the code's names. Part 4.5 and Part 6 use them.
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

## Part 4.5: Review of Steps 3-5 (2026-11-26)

`CommandIssuer.gd` is correct as written: `_physics_process`, `apply_command` with `unit_paths`, the per-order movement group, and the `valid_commanders` check all match 5b. So are `Player.gd`'s `_ready()` and the `Unit.gd:251` removal. The problems are all in `PlayerInput.gd` (where the code turns paths back into units) and in `TestGame.gd`.

### The rule for paths vs. units

After Step 5, **NodePaths exist in exactly one place: the `apply_command` RPC**, because a `Unit` object can't be sent over the network but a path can. `CommandIssuer._physics_process()` turns units into paths just before the RPC, and `apply_command()` turns them back into units on each peer. Everything else (the queries, `PlayerSelection`, `PlayerInput`) uses `Unit` objects. Selection never leaves the local peer, so it never needs paths.

### Bugs

| # | Where | Bug | Symptom |
|---|---|---|---|
| 1 | `PlayerInput.gd:39` | `$MultiplayerSynchronizer` is resolved relative to `PlayerInput`, which has no such child. The lookup returns null, so the call errors. | **All** mouse and keyboard input to the world fails ("Node not found" on every event). |
| 2 | `Player.gd:35` | `command_pressed(command_type)` emits 1 argument, but `press_command(command_type, is_shift)` needs 2. | Command card buttons error and do nothing. Has been broken since Step 1, when `_on_command_card_pressed` was merged into `_press_command`. |
| 3 | `PlayerInput.gd:57` | Double-click calls `replace_with(clicked_unit)` with one `Unit`, not an array. It also never calls `_find_units_of_type_on_screen()`. | Double-click errors (it can't iterate a Unit) instead of selecting every unit of that type on screen. |
| 4 | `PlayerInput.gd:253-264` | `_query_units_in_rectangle()` still returns `Array[NodePath]`, and those paths go straight into `add_many()`. `_add_without_notify()` runs `is_instance_valid(path)`, which is false for anything that isn't an object, so every path is skipped without an error. | Box selection selects nothing, and click-on-empty-ground still clears. |
| 5 | `PlayerInput.gd` (box select, double-click, recall) | `_deselect_all` used to also disarm the pending command. The new `clear()` / `replace_with()` calls don't. | Press A, then drag-select: the new selection stays armed with Attack-Move. |
| 6 | `TestGame.gd:61` | `player.selection.units`, but `Player` names it `player_selection`. | Every test that calls `_order()` errors. |

Also **pre-existing on `main`** (not caused by the refactor): with a command armed, **shift+left-click** reaches the `else: _start_box_selection(...); return` branch, because that `else` belongs to `if event.double_click`. The comment says it should fall through to `_read_shift_command()`, but it never does. So "A, then shift+left-click 3 waypoints" starts a box drag instead of queuing them. Right-click waypoints aren't affected. The `_unhandled_input()` below fixes it by making the armed check part of the same if/elif chain.

### Fixes

**`PlayerInput.gd`: replace `_unhandled_input()`** (fixes 1, 3, 5, the pre-existing shift bug, and the leftover `player.player_selection` calls):

```gdscript
func _unhandled_input(event: InputEvent) -> void:
	# No authority check: Player._ready() turns this node off on peers that don't own this Player.
	# Left click functionality - start/finish a selection, or confirm an armed command.
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		var is_shift_held := Input.is_action_pressed("shift")
		if event.pressed:
			if pending_command_type != Command.Type.NONE:
				# Armed command. Without shift, confirm it right away. With shift, fall
				# through so _read_shift_command() below queues it as a waypoint.
				if not is_shift_held:
					var event_position = camera.screen_to_world(event.position)
					_queue_command_at_world_position(event_position, MOUSE_BUTTON_LEFT)
					return
			elif event.double_click:
				var world_position = camera.screen_to_world(event.position)
				var clicked_unit := _query_unit_at_point(world_position)
				if clicked_unit != null and clicked_unit.valid_commanders.has(player.player_id):
					selection.replace_with(_find_units_of_type_on_screen(clicked_unit.scene_file_path))
					set_pending_command_type(Command.Type.NONE)
					return
			else:
				# Nothing armed, so this press starts a selection. Whether it replaces the
				# current selection is decided on release (see _finalize_box_selection).
				_start_box_selection(event, is_shift_held)
				return
		elif is_selecting:
			# Finish on release whether or not shift is still held.
			_finalize_box_selection(event)
			return

	# If we're in the middle of a selection, make sure our selection rectangle is updated accordingly.
	if is_selecting:
		if event is InputEventMouseMotion:
			var scaled_selection_end = camera.screen_to_world(event.position)
			select_draw.update_selecting_status(selection_start, scaled_selection_end, is_selecting)

	# Handle Shift Logic here. When we first press shift, collect commands.
	if not selection.is_empty() and Input.is_action_pressed("shift"):
		_read_shift_command(event)

	# The second half of the shift logic. When we release the shift key, send off commands.
	elif not selection.is_empty() and Input.is_action_just_released("shift"):
		_queue_shift_command()

	# Handle non-shift commands.
	elif not selection.is_empty() and event is not InputEventMouseMotion and not Input.is_action_pressed("shift"):
		_read_and_queue_command(event)

	if Input.is_action_just_pressed("escape"):
		pause_menu.set_camera_position(camera.get_screen_center_position())
		pause_menu.set_zoom_level(camera.zoom)
		pause_menu.handle_pause_call()

	if event is InputEventKey and event.pressed and not event.echo:
		for slot in range(0, 9):
			if event.is_action_pressed("control_group_%d" % slot):
				if Input.is_action_pressed("ctrl"):
					selection.assign_group(slot)
				else:
					_recall_control_group(slot)
```

**`PlayerInput.gd`: replace the commented-out `_recall_control_group()`** (fix 5):

```gdscript
func _recall_control_group(slot: int) -> void:
	if not selection.control_groups.has(slot):
		return
	set_pending_command_type(Command.Type.NONE)
	if selection.recall_group(slot):
		_center_camera_on(selection.units)
```

`recall_group()` returns false both for "no group" and "single tap", so checking `control_groups.has(slot)` first is how you know whether to disarm.

**`PlayerInput.gd`: replace `_finalize_box_selection()`** (fixes 4, 5):

```gdscript
func _finalize_box_selection(event):
	is_selecting = false
	# Ending point of the rectangle selection
	var selection_end = camera.screen_to_world(event.position)
	select_draw.update_selecting_status(selection_start, selection_end, is_selecting)

	var is_click: bool = event.position.distance_to(_selection_start_screen) < CLICK_DRAG_THRESHOLD

	# Shift+click (barely moved): toggle the own unit under the cursor, if any.
	# Clicking empty ground or an enemy does nothing.
	if _selection_is_append and is_click:
		var target_unit := _query_unit_at_point(selection_end)
		if target_unit != null and target_unit.valid_commanders.has(player.player_id):
			selection.toggle(target_unit)
		return

	var units := _query_units_in_rectangle(selection_end, selection_start)

	if _selection_is_append:
		selection.add_many(units)
		return
	# Age of Empires style: a plain click always replaces the selection (so clicking
	# empty ground clears it), but a drag that catches none of your units keeps it.
	if units.is_empty() and not is_click:
		return
	selection.replace_with(units)
	set_pending_command_type(Command.Type.NONE)
```

**`PlayerInput.gd`: the two queries return units** (fixes 3, 4). Only the return type and the `append` lines change:

```gdscript
func _query_units_in_rectangle(rectangle_end, rectangle_start) -> Array:
	# Extents means distance from the middle of the rectangle.
	selection_rectangle.extents = abs(rectangle_end - rectangle_start) / 2
	# Look at our 2D world.
	var space = player.get_world_2d().direct_space_state
	# Query the world state about the physics we may be interested in.
	var query = PhysicsShapeQueryParameters2D.new()
	# Specifically look at the world in the area of our selection rectangle.
	query.set_shape(selection_rectangle)
	query.transform = Transform2D(0, (rectangle_end + rectangle_start) / 2)
	# Make it so we grab areas and not characters.
	query.collide_with_bodies = false
	query.collide_with_areas = true
	# Scope the query to MouseDetection's own dedicated layer (4, bit value 3) so
	# other overlapping shapes never compete for the same intersect_shape()
	# result buffer.
	query.collision_mask = 8
	# Any collision shapes in this area are "selected"
	var selected_areas := space.intersect_shape(query, 255)
	var units: Array = []
	for area in selected_areas:
		if area.collider.name == "MouseDetection":
			var unit = area.collider.get_parent()
			# Select unit only if the player is a valid commander.
			if unit.valid_commanders.has(player.player_id):
				units.append(unit)
	return units

func _find_units_of_type_on_screen(unit_scene_file_path: String) -> Array:
	var visible_rect := Rect2(
		camera.get_screen_center_position() - Vector2(camera.width, camera.height) / 2.0,
		Vector2(camera.width, camera.height)
	)
	var units: Array = []
	for unit in get_tree().get_nodes_in_group("Unit"):
		if not is_instance_valid(unit):
			continue
		if unit.scene_file_path != unit_scene_file_path:
			continue
		if not unit.valid_commanders.has(player.player_id):
			continue
		if visible_rect.has_point(unit.position):
			units.append(unit)
	return units
```

**`PlayerInput.gd`: add a command-card handler** (fix 2), and use the `commands` onready var:

```gdscript
# The command card's signal only carries the type. Holding shift while clicking a
# button queues it, the same as the hotkey would.
func on_command_card_pressed(command_type: Command.Type) -> void:
	press_command(command_type, Input.is_action_pressed("shift"))
```

**`Player.gd` `_ready()`:**

```gdscript
		command_card_ui.command_card.command_pressed.connect(player_input.on_command_card_pressed)
```

**`TestGame.gd`** (fix 6, plus the stale comment from 5d):

```gdscript
# Selects units the way a box-drag does. The real game always selects before it commands,
# and _order() sends whatever is selected.
func _select(units: Array) -> void:
	_player().player_selection.replace_with(units)

# Orders the current selection the same way Player does after a click. Every selected unit
# gets the same point (no formation offsets), which is all these tests need.
func _order(type: Command.Type, position: Vector2, target: Node = null, shift := false) -> void:
	var player = _player()
	var target_path := target.get_path() if target != null else NodePath()
	var command := Command.new(type, position, Time.get_ticks_msec(), target_path).to_dict()
	var units: Array = player.player_selection.units
	var unit_paths: Array[NodePath] = []
	unit_paths.assign(units.map(func(u): return u.get_path()))
	var offsets := []
	offsets.resize(units.size())
	offsets.fill(Vector2.ZERO)
	# The shift branch of apply_command() expects a list of commands.
	player.command_issuer.apply_command(unit_paths, [command] if shift else command, offsets, shift)
```

### Cleanup (no behavior change)

- `PlayerInput.gd`: replace the remaining `player.player_selection` with `selection` and `player.command_issuer` with `commands` (`_read_shift_command`, `_queue_shift_command`, `press_command`, `_queue_command_at_world_position`). In `_queue_command_at_world_position`, change `var command` + `command = ...` to `var command := commands.build_click_command(...)`.
- `Player.gd`: delete `DOUBLE_TAP_WINDOW_MS` (it lives in `PlayerSelection` now), the "Helper variables" / "Multiplayer variables" comments, and the commented-out selection RPCs.
- `Unit.gd:244-251`: delete the commented-out `movement_group = ...` line and the NOTE comments above it, which were about that line.
- `CommandIssuer.gd:48`: the comment says `_build_click_command()`. It's `build_click_command()` now.
- `CommandCard.gd:18`: "Called by Player.gd" → "Called by PlayerInput.gd".

### RPC check (2026-11-26)

After the refactor, `CommandIssuer.apply_command` is the only RPC in `src/player/`. The three selection RPCs are gone and nothing still calls them (only comments do). The call (`apply_command.rpc(...)` with `call_local`) and the node path (`<Player>/CommandIssuer`, which exists on every peer) are correct. One precaution:

- Make the RPC parameter untyped: `func apply_command(unit_paths: Array, ...)`. Single player and the GUT tests never serialize the call (`call_local` runs it in-process), so they can't show whether a typed `Array[NodePath]` keeps its type over the wire. If it arrives as a plain `Array`, the call fails on the remote peer only. The untyped version costs nothing, because the loop already treats each entry as a path. The sender side (`var unit_paths: Array[NodePath]` in `_physics_process`) can stay typed.

### Left for the multiplayer sync pass (not now)

`apply_command` is `any_peer`, so any peer can order units on behalf of any `Player`. The `valid_commanders` check uses the receiving `Player`'s `player_id`, not the sender's. In multiplayer, check `multiplayer.get_remote_sender_id() == player.network_id` (or `0` for a local call). That belongs in the multiplayer doc's validation work.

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

Small and cheap, and they lock in behavior the refactor touches. Three new files. Run them after the Part 4.5 fixes (file 3 needs the `TestGame` fix).

None of them go through `PlayerInput`: faking mouse events through `_unhandled_input` is brittle, and Part 5's manual check covers input. That's the payoff of the one-way dependencies in Part 3. `PlayerSelection` and `CommandIssuer` can be driven directly.

Map facts the tests rely on (`SingleplayerTestMap`): `lizardkin`, `lizardkin2`, `lizardkin3` and `Deathknight` belong to player 0. The capitalized `Lizardkin*` units are player 1's slot, which nobody fills in a test game, so they're ownerless and count as enemies.

### 1. `tests/unit/test_click_target_type.gd`

A pure unit test. The units are never added to the tree, since `click_target_type()` only reads `unit_owner.team`.

```gdscript
extends GutTest

# CommandIssuer.click_target_type(): what a click with a command armed does to the unit under it.
# The cursor uses the same function, so these also pin what the cursor shows.

const LIZARDKIN := "res://src/units/lizardkin/Lizardkin.tscn"
const MY_TEAM := 0

# Stands in for a Player. click_target_type() only reads .team.
class FakeOwner:
	var team := 0
	func _init(t: int) -> void:
		team = t

var own_unit: Unit
var enemy_unit: Unit
var ownerless_unit: Unit

func before_each():
	own_unit = autofree(load(LIZARDKIN).instantiate())
	own_unit.unit_owner = FakeOwner.new(MY_TEAM)
	enemy_unit = autofree(load(LIZARDKIN).instantiate())
	enemy_unit.unit_owner = FakeOwner.new(1)
	ownerless_unit = autofree(load(LIZARDKIN).instantiate())
	ownerless_unit.unit_owner = null

func _type(armed: Command.Type, target: Unit) -> Command.Type:
	return CommandIssuer.click_target_type(armed, target, MY_TEAM)

func test_no_unit_under_click_is_a_ground_click():
	assert_eq(_type(Command.Type.NONE, null), Command.Type.NONE)
	assert_eq(_type(Command.Type.ATTACK_MOVE, null), Command.Type.NONE)

func test_right_click_enemy_attacks():
	assert_eq(_type(Command.Type.NONE, enemy_unit), Command.Type.ATTACK)

func test_right_click_own_unit_follows():
	assert_eq(_type(Command.Type.NONE, own_unit), Command.Type.FOLLOW)

func test_ownerless_unit_counts_as_enemy():
	assert_eq(_type(Command.Type.NONE, ownerless_unit), Command.Type.ATTACK)

func test_attack_move_locks_onto_any_unit():
	assert_eq(_type(Command.Type.ATTACK_MOVE, enemy_unit), Command.Type.ATTACK)
	assert_eq(_type(Command.Type.ATTACK_MOVE, own_unit), Command.Type.ATTACK, "attack-move can target your own units")

func test_move_and_patrol_ignore_units():
	for armed in [Command.Type.MOVE, Command.Type.PATROL]:
		assert_eq(_type(armed, enemy_unit), Command.Type.NONE, "%s over an enemy" % armed)
		assert_eq(_type(armed, own_unit), Command.Type.NONE, "%s over your own unit" % armed)
```

### 2. `tests/integration/test_player_selection.gd`

```gdscript
extends "res://tests/helpers/TestGame.gd"

# PlayerSelection: the local selection list, control groups and movement-group snapshot.

func _selection() -> PlayerSelection:
	return _player().player_selection

func test_add_toggle_clear():
	_game = await _start_test_game()
	var sel := _selection()
	var a = _game.get_node("lizardkin")
	var b = _game.get_node("lizardkin2")

	sel.add_many([a, b, a])
	assert_eq(sel.units.size(), 2, "no duplicates")
	assert_true(a.selected, "selection ring on")
	assert_eq(a.active_commander, _player(), "active_commander set (save/load reads it)")

	sel.toggle(a)
	assert_false(sel.has(a), "toggle removes a selected unit")
	assert_false(a.selected, "and turns its ring off")
	sel.toggle(a)
	assert_true(sel.has(a), "toggle adds an unselected unit")

	sel.clear()
	assert_true(sel.is_empty())
	assert_false(b.selected)

func test_replace_with_swaps_the_selection():
	_game = await _start_test_game()
	var sel := _selection()
	var a = _game.get_node("lizardkin")
	var b = _game.get_node("lizardkin2")
	sel.add(a)
	sel.replace_with([b])
	assert_eq(sel.units.size(), 1)
	assert_true(sel.has(b))
	assert_false(a.selected, "old unit released")

func test_changed_signal_fires():
	_game = await _start_test_game()
	var sel := _selection()
	watch_signals(sel)
	sel.add(_game.get_node("lizardkin"))
	assert_signal_emitted(sel, "changed")

func test_dying_unit_leaves_the_selection():
	_game = await _start_test_game()
	var sel := _selection()
	var a = _game.get_node("lizardkin")
	var b = _game.get_node("lizardkin2")
	sel.replace_with([a, b])
	a.health_component.value = 0
	assert_true(await wait_until(func(): return not sel.has(a), 1.0), "removed when it starts dying")
	assert_true(sel.has(b), "the other unit stays")

func test_recall_group_prunes_freed_units():
	_game = await _start_test_game()
	var sel := _selection()
	var a = _game.get_node("lizardkin")
	var b = _game.get_node("lizardkin2")
	sel.replace_with([a, b])
	sel.assign_group(1)
	sel.clear()

	b.queue_free()
	await wait_frames(2)

	sel.recall_group(1)
	assert_eq(sel.units.size(), 1, "only the live unit comes back")
	assert_true(sel.has(a))
	assert_eq(sel.control_groups[1].size(), 1, "the group itself was pruned")

func test_recall_group_reports_double_tap():
	_game = await _start_test_game()
	var sel := _selection()
	sel.replace_with([_game.get_node("lizardkin")])
	sel.assign_group(2)
	assert_false(sel.recall_group(2), "first tap")
	assert_true(sel.recall_group(2), "second tap inside the window")

func test_recall_missing_group_keeps_selection():
	_game = await _start_test_game()
	var sel := _selection()
	var a = _game.get_node("lizardkin")
	sel.replace_with([a])
	assert_false(sel.recall_group(7))
	assert_true(sel.has(a))

func test_movement_group_is_cached_until_selection_changes():
	_game = await _start_test_game()
	var sel := _selection()
	var a = _game.get_node("lizardkin")
	var b = _game.get_node("lizardkin2")
	sel.replace_with([a, b])
	var group := sel.get_movement_group()
	assert_true(group.has(a.get_instance_id()) and group.has(b.get_instance_id()))
	assert_same(sel.get_movement_group(), group, "same dictionary until the selection changes")

	sel.remove(b)
	var new_group := sel.get_movement_group()
	assert_ne(new_group, group, "a fresh one after a change")
	assert_true(group.has(b.get_instance_id()), "the old snapshot is never mutated")
```

### 3. `tests/integration/test_command_issuer.gd`

This file covers what Step 5 changed: each order carries its unit paths, offsets line up by index, and the movement group is built per order.

```gdscript
extends "res://tests/helpers/TestGame.gd"

# CommandIssuer.apply_command(): the RPC every peer runs. Called directly (no .rpc),
# which is what the local peer does through call_local.

const TARGET := Vector2(150, 150)

func _issuer() -> CommandIssuer:
	return _player().command_issuer

func _paths(units: Array) -> Array[NodePath]:
	var paths: Array[NodePath] = []
	paths.assign(units.map(func(u): return u.get_path()))
	return paths

func _move() -> Dictionary:
	return Command.new(Command.Type.MOVE, TARGET, Time.get_ticks_msec()).to_dict()

func test_offsets_follow_their_unit():
	_game = await _start_test_game()
	var units = [_game.get_node("lizardkin"), _game.get_node("lizardkin2"), _game.get_node("lizardkin3")]
	var offsets = [Vector2.ZERO, Vector2(20, 0), Vector2(40, 0)]
	_issuer().apply_command(_paths(units), _move(), offsets, false)
	for i in units.size():
		assert_almost_eq(units[i].movement_target, TARGET + offsets[i], Vector2(0.1, 0.1), "unit %d" % i)

# The Part 2 #6 bug: a unit dies between the click and the RPC landing. The old code looped
# over each peer's own selection, so offsets shifted onto the wrong units.
func test_dead_unit_does_not_shift_offsets():
	_game = await _start_test_game()
	var units = [_game.get_node("lizardkin"), _game.get_node("lizardkin2"), _game.get_node("lizardkin3")]
	var paths := _paths(units)   # built before the death, like a command already in flight
	var offsets = [Vector2.ZERO, Vector2(20, 0), Vector2(40, 0)]

	units[0].health_component.value = 0
	assert_true(await wait_until(func(): return units[0].is_dying(), 1.0), "precondition: dying")

	_issuer().apply_command(paths, _move(), offsets, false)
	assert_almost_eq(units[1].movement_target, TARGET + offsets[1], Vector2(0.1, 0.1), "unit 1 keeps its own offset")
	assert_almost_eq(units[2].movement_target, TARGET + offsets[2], Vector2(0.1, 0.1), "unit 2 keeps its own offset")
	assert_eq(units[0].state_machine.state, UnitStateMachine.State.DYING, "dying unit ignored")

func test_freed_unit_path_is_skipped():
	_game = await _start_test_game()
	var gone = _game.get_node("lizardkin")
	var alive = _game.get_node("lizardkin2")
	var paths := _paths([gone, alive])
	gone.queue_free()
	await wait_frames(2)
	_issuer().apply_command(paths, _move(), [Vector2.ZERO, Vector2(20, 0)], false)
	assert_almost_eq(alive.movement_target, TARGET + Vector2(20, 0), Vector2(0.1, 0.1))

func test_cannot_order_units_you_dont_command():
	_game = await _start_test_game()
	var enemy = _game.get_node("Lizardkin")
	var before: Vector2 = enemy.movement_target
	_issuer().apply_command(_paths([enemy]), _move(), [Vector2.ZERO], false)
	assert_eq(enemy.movement_target, before, "player 0 can't move player 1's unit")

func test_works_without_a_selection():
	# Selection is local now. On other peers this Player's selection is empty,
	# so apply_command must rely only on the paths it's given.
	_game = await _start_test_game()
	var unit = _game.get_node("lizardkin")
	_player().player_selection.clear()
	_issuer().apply_command(_paths([unit]), _move(), [Vector2.ZERO], false)
	assert_almost_eq(unit.movement_target, TARGET, Vector2(0.1, 0.1))

func test_one_movement_group_per_order():
	_game = await _start_test_game()
	var a = _game.get_node("lizardkin")
	var b = _game.get_node("lizardkin2")
	var c = _game.get_node("lizardkin3")
	_issuer().apply_command(_paths([a, b]), _move(), [Vector2.ZERO, Vector2(20, 0)], false)
	assert_same(a.movement_group, b.movement_group, "units in one order share a group")
	assert_true(a.movement_group.has(b.get_instance_id()))
	assert_false(a.movement_group.has(c.get_instance_id()))

	var first_group = a.movement_group
	_issuer().apply_command(_paths([b, c]), _move(), [Vector2.ZERO, Vector2(20, 0)], false)
	assert_same(a.movement_group, first_group, "a keeps the squad it was ordered with")
	assert_false(first_group.has(c.get_instance_id()), "the old group isn't mutated")

func test_shift_order_queues_every_waypoint():
	_game = await _start_test_game()
	var unit = _game.get_node("lizardkin")
	var waypoints := [
		Command.new(Command.Type.MOVE, Vector2(150, 201), 0).to_dict(),
		Command.new(Command.Type.MOVE, Vector2(200, 160), 0).to_dict(),
	]
	_issuer().apply_command(_paths([unit]), waypoints, [Vector2.ZERO], true)
	assert_eq(unit.state_machine.command_queue.size(), 1, "first runs now, second waits")

func test_send_flushes_on_physics_tick():
	# The full local path: send() → _physics_process() → apply_command.rpc() (call_local).
	_game = await _start_test_game()
	var units = [_game.get_node("lizardkin"), _game.get_node("lizardkin2")]
	_select(units)
	_issuer().send(_move(), false)
	await wait_physics_frames(2)
	for unit in units:
		assert_eq(unit.state_machine.state, UnitStateMachine.State.MOVING, "%s moving" % unit.name)

func test_send_with_empty_selection_is_dropped():
	_game = await _start_test_game()
	_player().player_selection.clear()
	_issuer().send(_move(), false)
	await wait_physics_frames(2)
	assert_true(_issuer()._outgoing.is_empty(), "order consumed, nothing to apply it to")
```

If `test_send_flushes_on_physics_tick` reports IDLE, a unit that's already near `TARGET` may have arrived in those two frames. Move `TARGET` further away before you suspect the code.

---

## Definition of Done

- [ ] `Player.gd` is under ~100 lines: identity, wiring, `is_local()`, `load_data()`
- [ ] `PlayerSelection`, `CommandIssuer`, `PlayerInput` exist as child nodes of `Player.tscn`
- [ ] No `weakref_selected`, no duplicate screen-to-world formula, no dead vars
- [ ] Nothing outside `src/player/` touches a `_private` member of `Player` (`BaseMap`, `TestGame` use the public API)
- [ ] Selection is local; `apply_command` carries unit paths; `Unit.set_movement_target()` no longer reads `active_commander`
- [ ] GUT suite green, Part 5 checklist passes, 2-instance LAN smoke test passes
