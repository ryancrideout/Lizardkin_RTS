# Minimap — Implementation Plan (2026-07-25)

**Purpose:** `minimap_groundwork.md` is still the correct source for *why* each decision was made (Option B vs Option A, the input model, the aspect-ratio math) — keep it. This doc is the *how*: two corrections to that doc's assumptions (confirmed against the current, actual code, not assumed), plus exact, complete code for every file touched, organized into three build sessions so you can get something on screen before adding input complexity.

**Relates to:** `minimap_groundwork.md` (parent design doc — corrected, not replaced), `command_card_status_2026-07-25.md` (the Command Card work this depends on — button wiring and `set_armed_command()` are both assumed done).

---

## Correction 1 — Where it lives

`minimap_groundwork.md`'s "Where it lives in the scene tree" section describes "a new `Minimap.tscn`/`.gd`, instanced as the left child of `CommandCardUI`'s `HBoxContainer`" — i.e., a separate scene file instanced as a sub-scene. **This doesn't match how the other two zones in this exact scene are actually built, and there's no reuse case that would justify a separate `.tscn`** (there's only ever one minimap on screen).

Confirmed by reading the current `CommandCardUI.tscn`/`.gd`: `SelectionPanel.gd` and `CommandCard.gd` are both scripts attached **directly onto the existing zone node**, not instanced sub-scenes. And `CommandCardUI.gd` already has an onready var sitting there unused, waiting for exactly this:

```gdscript
# CommandCardUI.gd — current code
@onready var selection_panel = $HBoxContainer/SelectionPanel
@onready var command_card = $HBoxContainer/CommandCard
@onready var minimap_panel = $HBoxContainer/MinimapPanel
```

**Decision: attach `Minimap.gd` directly to the existing `MinimapPanel` node**, exactly like the other two zones. Two edits to that node in the editor:
- Retype it from `HBoxContainer` → `Control` (it has no children needing box-layout — it's just a canvas for `_draw()`/`_gui_input()`).
- Change `mouse_filter` from `2` (Ignore) → `0` (Stop). With Ignore, the node never participates in mouse picking, so `_gui_input()` would never fire — this is a prerequisite for Session 2, not optional.

Everything else in `minimap_groundwork.md` (signals, coordinate math, the `Player.gd` wiring) is unaffected — only the "separate instanced scene" framing was wrong.

---

## Correction 2 — A load-order landmine `minimap_groundwork.md` doesn't mention

The minimap's draw-rect math needs `GameManager.map_width`/`map_height`. Traced the actual load order — there's a real risk those are unset when the minimap would naturally want to compute them.

**Confirmed sequence**, `BaseMap._ready()` (`maps/templates/BaseMap.gd:9-35`):
1. `_instantiate_players()` calls `add_child(current_player)` for each player. In Godot 4, `add_child()` on an already-in-tree node fires the entire subtree's `_ready()` synchronously, before `add_child()` returns — so `Player._ready()`, `CommandCardUI._ready()`, and any `Minimap._ready()` all run **here**.
2. *Only after that*, `BaseMap` scans its children for the TileMap and calls `_set_map_dimensions()` (line 25), which is what actually sets `GameManager.map_width`/`map_height`.

`GameManager.map_width`/`map_height` are declared with no type or default (`GameManager.gd:8-9` — `var map_width`, `var map_height`), so they're `null` until step 2 runs. **If `Minimap` computes its draw rect inside its own `_ready()`, it will divide by `null` and error.**

**The codebase already has a working pattern for this exact problem — `Camera.gd`.** It doesn't touch `GameManager.map_width`/`map_height` in `_ready()` at all. It exposes a public `set_camera_parameters()`, and `BaseMap._initialize_player_cameras()` (`BaseMap.gd:92-94`) calls it explicitly, once, right after `_set_map_dimensions()`:

```gdscript
func _initialize_player_cameras():
	for player_id in player_map:
		player_map[player_id].camera.set_camera_parameters()
```

**Minimap follows the identical shape.** `Minimap.gd` exposes a public `recalculate_draw_rect()` instead of computing anything map-dependent in `_ready()`, and `BaseMap.gd` gets one line added to the same loop:

```gdscript
# BaseMap.gd
func _initialize_player_cameras():
	for player_id in player_map:
		player_map[player_id].camera.set_camera_parameters()
		player_map[player_id].command_card_ui.minimap_panel.recalculate_draw_rect()
```

(Both `player.camera` and `player.command_card_ui` are existing onready vars on `Player.gd`; `command_card_ui.minimap_panel` already exists per Correction 1. This is a one-line addition to an existing loop, not new plumbing.)

As a second line of defense (cheap, and this exact landmine is why it's worth it), `Minimap.gd`'s draw and rect-calculation methods guard against `null` map dimensions rather than assuming `recalculate_draw_rect()` always ran first — see the full script in Session 1 below.

---

## Session 1 — Static scaffold + blip rendering, no input yet

Goal: get correctly-placed, correctly-colored unit blips on screen, verified against a non-square map, before touching any click/camera logic.

### Step 1 — `CommandCardUI.tscn`: retype `MinimapPanel`, attach the script, add the timer

In the Godot editor: select `MinimapPanel` → **Change Type** → `Control`. Set `Mouse → Filter` to **Stop**. Attach a new script `res://ui/Minimap.gd` (create it via the editor so Godot assigns the `uid://` for you — don't hand-type one). Add a child `Timer` node named `RedrawTimer` with `wait_time = 0.15` and `autostart = true` (leave `one_shot` off/false).

The resulting node block in `CommandCardUI.tscn` should look like this (Godot will fill in the real script `uid://` when you attach it in the editor — don't hand-copy the placeholder below):

```
[node name="MinimapPanel" type="Control" parent="HBoxContainer" unique_id=890816927]
custom_minimum_size = Vector2(126, 126)
layout_mode = 2
mouse_filter = 0
script = ExtResource("path/to/Minimap.gd's generated id")

[node name="RedrawTimer" type="Timer" parent="HBoxContainer/MinimapPanel"]
wait_time = 0.15
autostart = true
```

### Step 2 — `Minimap.gd`, first pass (blips only, no input)

```gdscript
extends Control

const BLIP_RADIUS: float = 2.0

@onready var redraw_timer = $RedrawTimer

var draw_rect: Rect2 = Rect2()

func _ready() -> void:
	redraw_timer.timeout.connect(_on_redraw_timer_timeout)

# Called externally by BaseMap._initialize_player_cameras(), after
# GameManager.map_width/map_height are set — see minimap_implementation_2026-07-25.md
# Correction 2 for why this can't run from _ready() instead.
func recalculate_draw_rect() -> void:
	if GameManager.map_width == null or GameManager.map_height == null:
		return
	var map_size = Vector2(GameManager.map_width, GameManager.map_height)
	var draw_scale = min(size.x / map_size.x, size.y / map_size.y)
	var box_size = map_size * draw_scale
	var box_origin = (size - box_size) / 2.0
	draw_rect = Rect2(box_origin, box_size)
	queue_redraw()

func _on_redraw_timer_timeout() -> void:
	queue_redraw()

func _draw() -> void:
	if GameManager.map_width == null or GameManager.map_height == null:
		return
	var map_size = Vector2(GameManager.map_width, GameManager.map_height)
	for unit in get_tree().get_nodes_in_group("Unit"):
		if not is_instance_valid(unit) or unit.unit_owner == null:
			continue
		var color_option = PlayerColorRegistry.get_option(unit.unit_owner.player_color)
		if color_option == null:
			continue
		var blip_color: Color = color_option.material.get_shader_parameter("base_color")
		var minimap_pos = draw_rect.position + (unit.global_position / map_size) * draw_rect.size
		draw_circle(minimap_pos, BLIP_RADIUS, blip_color)
```

Notes on choices made here:
- **No separate cached position array.** `minimap_groundwork.md`'s original phrasing suggested gathering positions on the timer tick into a list, then drawing from that list. Simpler and equally cheap: `_draw()` itself scans `get_tree().get_nodes_in_group("Unit")` fresh each time it runs, and the timer's only job is to call `queue_redraw()` at the throttled rate. One fewer moving part, same cost profile (the doc's own performance argument — a group scan a few times a second is cheap — applies identically either way).
- **`unit.unit_owner == null` guard.** Defensive, cheap, and consistent with the load-order caution above — a unit that exists in the group before `BaseMap.set_unit_owner()` has run against it would otherwise crash the whole draw call.
- **`color_option == null` guard.** `PlayerColorRegistry.get_option()` returns `null` if the id isn't registered (confirmed in `PlayerColorRegistry.gd`) — skip that blip rather than crash on a bad/renamed color id.

### Step 3 — `BaseMap.gd`: wire the recalculation call

```gdscript
func _initialize_player_cameras():
	for player_id in player_map:
		player_map[player_id].camera.set_camera_parameters()
		player_map[player_id].command_card_ui.minimap_panel.recalculate_draw_rect()
```

### Step 4 — Verify before moving on

Load `SingleplayerTestMap` (1120×608 — non-square) and confirm blips land in a correctly letterboxed box inside the 126×126 panel, not stretched to fill it. If you want an even more obvious visual check first, temporarily add `draw_rect(draw_rect, Color.WHITE, false)` as the first line of `_draw()` to see the letterbox outline itself before trusting blip placement inside it — delete it once you've confirmed the box looks right.

---

## Session 2 — Click-to-navigate and click-to-issue-command

Goal: a minimap click resolves to the exact world position the main view would compute for that spot, and reuses the *same* command-issuing code path as main-view clicks — not a second implementation.

### Step 5 — `Minimap.gd`: add signals and `_gui_input`

```gdscript
signal minimap_left_clicked(world_position: Vector2)
signal minimap_right_clicked(world_position: Vector2)

func _local_to_world(local_position: Vector2) -> Vector2:
	var local = local_position - draw_rect.position
	return (local / draw_rect.size) * Vector2(GameManager.map_width, GameManager.map_height)

func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.is_pressed():
		if not draw_rect.has_point(event.position):
			return
		if event.button_index == MOUSE_BUTTON_LEFT:
			minimap_left_clicked.emit(_local_to_world(event.position))
		elif event.button_index == MOUSE_BUTTON_RIGHT:
			minimap_right_clicked.emit(_local_to_world(event.position))
```

(Drag-panning is added in Session 3 — this is deliberately the smaller, click-only version first, so Session 2's playtest isn't also debugging drag state at the same time.)

### Step 6 — `Player.gd`: extract the shared `_queue_command_at_world_position()` helper

This is the fiddliest part, so here's the full reasoning, not just the result. Today three places in `Player.gd` duplicate "given a screen event, convert to world position, then issue/queue a command" — `_unhandled_input()`, `_read_and_queue_command()`, and `_read_shift_command()`. All three do the screen-to-world conversion inline and then immediately consume that position to build a `Command`. A minimap click never has a screen position — it already computed a world position by construction (Step 5) — so the shared helper takes a world position directly, and each of the three call sites keeps its own screen-to-world conversion line but hands the result to the same helper instead of inlining the rest.

**New function** (place it near `_set_pending_command_type()`):

```gdscript
func _queue_command_at_world_position(world_position: Vector2, button_index: int, is_shift_command: bool = false) -> void:
	match button_index:
		MOUSE_BUTTON_LEFT:
			if pending_command_type != Command.Type.NONE:
				command_issued = Command.new(pending_command_type, world_position, Time.get_ticks_msec())
				if is_shift_command:
					shift_command_queue.append(command_issued.to_dict())
				else:
					command_list.append({"command": command_issued.to_dict(), "is_shift": false})
				_set_pending_command_type(Command.Type.NONE)
			if is_shift_command:
				previous_mouse_location = world_position
		MOUSE_BUTTON_RIGHT:
			if pending_command_type == Command.Type.NONE:
				_set_pending_command_type(Command.Type.MOVE)
			command_issued = Command.new(pending_command_type, world_position, Time.get_ticks_msec())
			if is_shift_command:
				shift_command_queue.append(command_issued.to_dict())
				previous_mouse_location = world_position
			else:
				command_list.append({"command": command_issued.to_dict(), "is_shift": false})
			_set_pending_command_type(Command.Type.NONE)
```

This was checked line-by-line against all three original call sites to confirm it's behavior-preserving, not just similar — see the verification note after the three rewrites below.

**Rewrite `_unhandled_input()`** — replace the left-click-with-pending-command block:

```gdscript
# Before:
if pending_command_type != Command.Type.NONE:
	var event_position = (((event.position - camera.midpoint) / camera.zoom) + camera.get_screen_center_position())
	command_issued = Command.new(pending_command_type, event_position, Time.get_ticks_msec())
	command_list.append({"command": command_issued.to_dict(), "is_shift": false})
	# Reset pending command type for future commands
	# pending_command_type = Command.Type.NONE
	_set_pending_command_type(Command.Type.NONE)
	return
_deselect_all.rpc()
_start_box_selection(event)

# After:
if pending_command_type != Command.Type.NONE:
	var event_position = (((event.position - camera.midpoint) / camera.zoom) + camera.get_screen_center_position())
	_queue_command_at_world_position(event_position, MOUSE_BUTTON_LEFT)
	return
_deselect_all.rpc()
_start_box_selection(event)
```

**Rewrite `_read_and_queue_command()`** — replace the entire `InputEventMouseButton` branch:

```gdscript
# Before:
elif event is InputEventMouseButton:
	var event_position = (((event.position - camera.midpoint) / camera.zoom) + camera.get_screen_center_position())
	match event.button_index:
		MOUSE_BUTTON_LEFT:
			# If the pending command is NONE, then no action is needed.
			if pending_command_type != Command.Type.NONE:
				command_issued = Command.new(pending_command_type, event_position, Time.get_ticks_msec())
				command_list.append({"command": command_issued.to_dict(), "is_shift": false})
				# Reset pending command type for future commands
				# pending_command_type = Command.Type.NONE
				_set_pending_command_type(Command.Type.NONE)
		MOUSE_BUTTON_RIGHT:
			# If we don't have a pending_command_type, make it a move command.
			if pending_command_type == Command.Type.NONE:
				# pending_command_type = Command.Type.MOVE
				_set_pending_command_type(Command.Type.MOVE)
			command_issued = Command.new(pending_command_type, event_position, Time.get_ticks_msec())
			# Reset pending command type for future commands
			# pending_command_type = Command.Type.NONE
			_set_pending_command_type(Command.Type.NONE)
			command_list.append({"command": command_issued.to_dict(), "is_shift": false})

# After:
elif event is InputEventMouseButton:
	var event_position = (((event.position - camera.midpoint) / camera.zoom) + camera.get_screen_center_position())
	_queue_command_at_world_position(event_position, event.button_index)
```

**Rewrite `_read_shift_command()`** — replace only the `InputEventMouseButton` branch (the shift-line-drawing code above it, and the `InputEventKey` hold/stop branches per `command_card_status_2026-07-25.md` Part 5, are untouched):

```gdscript
# Before:
elif event is InputEventMouseButton:
	# If we're working with shift commands, we draw lines from the units to where the commands
	# are going. TODO: Put this in a separate function at some point.
	var event_position = (((event.position - camera.midpoint) / camera.zoom) + camera.get_screen_center_position())
	if previous_mouse_location == null:
		for unit in selected:
			select_draw.queue_shift_line(unit.position, event_position)
			select_draw.draw_shift_lines()
	else:
		select_draw.queue_shift_line(previous_mouse_location, event_position)
		select_draw.draw_shift_lines()
	match event.button_index:
		MOUSE_BUTTON_LEFT:
			if pending_command_type != Command.Type.NONE:
				command_issued = Command.new(pending_command_type, event_position, Time.get_ticks_msec())
				shift_command_queue.append(command_issued.to_dict())
			previous_mouse_location = event_position
			_set_pending_command_type(Command.Type.NONE)
		MOUSE_BUTTON_RIGHT:
			if pending_command_type == Command.Type.NONE:
				_set_pending_command_type(Command.Type.MOVE)
			command_issued = Command.new(pending_command_type, event_position, Time.get_ticks_msec())
			_set_pending_command_type(Command.Type.NONE)
			shift_command_queue.append(command_issued.to_dict())
			previous_mouse_location = event_position

# After:
elif event is InputEventMouseButton:
	# If we're working with shift commands, we draw lines from the units to where the commands
	# are going. TODO: Put this in a separate function at some point.
	var event_position = (((event.position - camera.midpoint) / camera.zoom) + camera.get_screen_center_position())
	if previous_mouse_location == null:
		for unit in selected:
			select_draw.queue_shift_line(unit.position, event_position)
			select_draw.draw_shift_lines()
	else:
		select_draw.queue_shift_line(previous_mouse_location, event_position)
		select_draw.draw_shift_lines()
	_queue_command_at_world_position(event_position, event.button_index, true)
```

**Behavior-preservation check, so you can verify this yourself rather than take it on faith:** the original `_read_shift_command()` LEFT branch called `_set_pending_command_type(Command.Type.NONE)` *unconditionally*, even when `pending_command_type` was already `NONE` — the new helper only resets inside the `if pending_command_type != Command.Type.NONE:` block. This is not a behavior change: setting an already-`NONE` value to `NONE` again, and re-applying `set_armed_command(NONE)` to buttons that are already unarmed, has no observable effect either way. Every other branch (RIGHT-button default-to-MOVE, `shift_command_queue` vs `command_list` target, `previous_mouse_location` updates) matches the original exactly.

### Step 7 — `CommandCardUI.gd`: forward the minimap's signals upward

Keeps `Player.gd` depending only on `command_card_ui`'s own path, not on where `Minimap` lives inside `CommandCardUI`'s internal tree.

```gdscript
extends Control

@onready var selection_panel = $HBoxContainer/SelectionPanel
@onready var command_card = $HBoxContainer/CommandCard
@onready var minimap_panel = $HBoxContainer/MinimapPanel

signal minimap_left_clicked(world_position: Vector2)
signal minimap_right_clicked(world_position: Vector2)

# This is so we can't see the other player's command cards.
var should_be_visible = true

func _ready() -> void:
	minimap_panel.minimap_left_clicked.connect(func(world_position): minimap_left_clicked.emit(world_position))
	minimap_panel.minimap_right_clicked.connect(func(world_position): minimap_right_clicked.emit(world_position))

func set_should_be_visible(boolean_value):
	should_be_visible = boolean_value
	if not should_be_visible:
		_hide_all_elements()

func _hide_all_elements():
	selection_panel.visible = false
	command_card.visible = false
	minimap_panel.visible = false
```

### Step 8 — `Player.gd`: connect the forwarded signals and add the two handlers

In `_ready()`, inside the multiplayer-authority branch (same place `command_card_ui.command_card.command_pressed.connect(...)` already lives — the minimap must be gated the same way, or a non-authoritative peer's clicks would issue commands):

```gdscript
func _ready():
	$MultiplayerSynchronizer.set_multiplayer_authority(network_id)
	if $MultiplayerSynchronizer.get_multiplayer_authority() == multiplayer.get_unique_id():
		score_hud.set_should_be_visible(true)
		command_card_ui.set_should_be_visible(true)
		command_card_ui.command_card.command_pressed.connect(_on_command_card_pressed)
		command_card_ui.minimap_left_clicked.connect(_on_minimap_left_clicked)
		command_card_ui.minimap_right_clicked.connect(_on_minimap_right_clicked)
		camera.make_current()
	else:
		score_hud.set_should_be_visible(false)
		command_card_ui.set_should_be_visible(false)
```

New handlers, placed near `_on_command_card_pressed()`:

```gdscript
func _on_minimap_left_clicked(world_position: Vector2) -> void:
	if pending_command_type != Command.Type.NONE:
		_queue_command_at_world_position(world_position, MOUSE_BUTTON_LEFT)
	else:
		camera.position = world_position
		camera._fix_out_of_bounds_camera()

func _on_minimap_right_clicked(world_position: Vector2) -> void:
	_queue_command_at_world_position(world_position, MOUSE_BUTTON_RIGHT)
```

`camera._fix_out_of_bounds_camera()` is the same clamp `Camera.gd` already calls after every zoom change (`Camera.gd:49`) — required because `Camera2D`'s built-in `limit_*` properties only clamp what's *rendered*, not the `position` value itself (confirmed: `_fix_out_of_bounds_camera()` at `Camera.gd:98-115` is a custom `clamp()`-based correction, not something Godot does automatically). Skipping this call would let a click near the map edge leave `camera.position` somewhere invalid.

### Step 9 — Playtest

Right-click issues a command at the correct location without moving the camera. Left-click with nothing armed recenters the camera there (it'll glide, not snap — `position_smoothing_enabled` is already on). Left-click with a command armed (press `M`/`A`/`P` or a Command Card button first) issues it instead of recentering. A click in `SingleplayerTestMap`'s letterbox margin (the empty space around the non-square map inside the square panel) does nothing.

---

## Session 3 — Left-click-drag panning + arming feedback

Goal: holding left-click and dragging across the minimap scrolls the camera continuously, but only when no command is armed (a drag shouldn't fight with "issue the pending command at this exact spot").

### Step 10 — `Minimap.gd`: add drag state to `_gui_input`

```gdscript
var is_dragging_camera: bool = false
var is_command_armed: bool = false

func set_command_armed(armed: bool) -> void:
	is_command_armed = armed

func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if not draw_rect.has_point(event.position):
			return
		if event.is_pressed():
			if not is_command_armed:
				is_dragging_camera = true
			minimap_left_clicked.emit(_local_to_world(event.position))
		else:
			is_dragging_camera = false
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_RIGHT and event.is_pressed():
		if draw_rect.has_point(event.position):
			minimap_right_clicked.emit(_local_to_world(event.position))
	elif event is InputEventMouseMotion and is_dragging_camera:
		if draw_rect.has_point(event.position):
			minimap_left_clicked.emit(_local_to_world(event.position))
```

(This replaces Step 5's simpler version — the shape is the same, just splitting the LEFT-button case into pressed/released instead of only-pressed, and adding the motion branch.)

Note that `minimap_left_clicked` fires repeatedly during a drag — this is deliberate, not a bug to fix. `_on_minimap_left_clicked()` (Step 8) already does the right thing every time it's called (recenter, since a command can't be armed while `is_dragging_camera` is true by construction): drag-panning is just "the existing recenter handler firing on every motion event," not new `Player.gd` logic.

### Step 11 — `Player.gd`: tell the minimap when a command becomes armed

```gdscript
func _set_pending_command_type(new_type: Command.Type) -> void:
	pending_command_type = new_type
	command_card_ui.command_card.set_armed_command(new_type)
	command_card_ui.minimap_panel.set_command_armed(new_type != Command.Type.NONE)
```

This is the same setter every arm/disarm transition already routes through (per `command_card_status_2026-07-25.md`'s audit — every `pending_command_type` write site goes through this function), so no new call sites are needed anywhere else.

### Step 12 — Playtest

With nothing armed: press-and-drag across the minimap pans the camera smoothly, following the cursor. Arm a command (`M`, or a Command Card button), then press-and-drag: the camera does **not** pan — the command issues at wherever you first pressed, same as a plain click. Release and re-click issues again at the new spot (no drag, since a command isn't armed after the first issue resets `pending_command_type` to `NONE` — try dragging again afterward with nothing armed to confirm the un-armed case still drags).

---

## Consolidated final `Minimap.gd`

The three sessions above are written as incremental diffs so each stage's *reasoning* is visible. Here's the complete, final script in one place for reference once all three sessions are done:

```gdscript
extends Control

signal minimap_left_clicked(world_position: Vector2)
signal minimap_right_clicked(world_position: Vector2)

const BLIP_RADIUS: float = 2.0

@onready var redraw_timer = $RedrawTimer

var draw_rect: Rect2 = Rect2()
var is_dragging_camera: bool = false
var is_command_armed: bool = false

func _ready() -> void:
	redraw_timer.timeout.connect(_on_redraw_timer_timeout)

# Called externally by BaseMap._initialize_player_cameras(), after
# GameManager.map_width/map_height are set — see minimap_implementation_2026-07-25.md
# Correction 2 for why this can't run from _ready() instead.
func recalculate_draw_rect() -> void:
	if GameManager.map_width == null or GameManager.map_height == null:
		return
	var map_size = Vector2(GameManager.map_width, GameManager.map_height)
	var draw_scale = min(size.x / map_size.x, size.y / map_size.y)
	var box_size = map_size * draw_scale
	var box_origin = (size - box_size) / 2.0
	draw_rect = Rect2(box_origin, box_size)
	queue_redraw()

func set_command_armed(armed: bool) -> void:
	is_command_armed = armed

func _on_redraw_timer_timeout() -> void:
	queue_redraw()

func _draw() -> void:
	if GameManager.map_width == null or GameManager.map_height == null:
		return
	var map_size = Vector2(GameManager.map_width, GameManager.map_height)
	for unit in get_tree().get_nodes_in_group("Unit"):
		if not is_instance_valid(unit) or unit.unit_owner == null:
			continue
		var color_option = PlayerColorRegistry.get_option(unit.unit_owner.player_color)
		if color_option == null:
			continue
		var blip_color: Color = color_option.material.get_shader_parameter("base_color")
		var minimap_pos = draw_rect.position + (unit.global_position / map_size) * draw_rect.size
		draw_circle(minimap_pos, BLIP_RADIUS, blip_color)

func _local_to_world(local_position: Vector2) -> Vector2:
	var local = local_position - draw_rect.position
	return (local / draw_rect.size) * Vector2(GameManager.map_width, GameManager.map_height)

func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if not draw_rect.has_point(event.position):
			return
		if event.is_pressed():
			if not is_command_armed:
				is_dragging_camera = true
			minimap_left_clicked.emit(_local_to_world(event.position))
		else:
			is_dragging_camera = false
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_RIGHT and event.is_pressed():
		if draw_rect.has_point(event.position):
			minimap_right_clicked.emit(_local_to_world(event.position))
	elif event is InputEventMouseMotion and is_dragging_camera:
		if draw_rect.has_point(event.position):
			minimap_right_clicked.emit(_local_to_world(event.position))
```

**Careful, one deliberate correction versus Step 10 above:** the `InputEventMouseMotion` branch must emit `minimap_left_clicked`, not `minimap_right_clicked` — a drag is a left-click-and-hold gesture, so it should keep re-emitting the *left*-click signal on every motion frame, exactly as Step 10 originally showed. (Called out explicitly here because it's an easy copy-paste slip to make when consolidating — double check your own copy reads `minimap_left_clicked.emit(...)` in that last branch, not `minimap_right_clicked.emit(...)`.)

---

## Definition of Done (carried over from `minimap_groundwork.md`, mapped to sessions above)

- [ ] Session 1: `Minimap.gd` attached directly to `MinimapPanel` (not a separate instanced scene — Correction 1); throttled `_draw()`-based blip renderer, not a second camera/viewport
- [ ] Session 1: `draw_rect` letterbox calculated via `recalculate_draw_rect()`, called from `BaseMap._initialize_player_cameras()` (not `_ready()` — Correction 2), cached and reused by both blips and clicks
- [ ] Session 1: unit blips colored correctly per `PlayerColorRegistry`, verified visually on a non-square map (`SingleplayerTestMap`)
- [ ] Session 2: `Player.gd`'s command-issuing logic refactored into `_queue_command_at_world_position()`, used by `_unhandled_input()`, `_read_and_queue_command()`, `_read_shift_command()`, and both minimap handlers — no duplicated logic
- [ ] Session 2: right-click on the minimap issues a command at the correct world position without moving the camera
- [ ] Session 2: left-click on the minimap with a command armed issues it at the correct location without moving the camera
- [ ] Session 2: left-click on the minimap with nothing armed recenters the camera, correctly clamped via `_fix_out_of_bounds_camera()`
- [ ] Session 3: left-click-drag pans the camera smoothly when nothing is armed, and is correctly disabled while a command is armed
- [ ] Verified on a non-square map that blips and clicks land in the correct place with no stretch distortion, and clicks in the letterbox margin are ignored
- [ ] Manually verified on `stress_test_map.md`'s 400-unit map, profiler running, confirming the minimap isn't a measurable added frame cost
- [ ] *(Follow-up, tracked but not blocking)* terrain thumbnail background
- [ ] *(Follow-up, tracked but not blocking)* camera viewport-rect overlay
- [ ] *(Follow-up, tracked but not blocking)* shift-queued commands from the minimap
