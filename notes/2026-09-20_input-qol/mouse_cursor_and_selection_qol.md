# Input QoL Pass: Cursor Animations, Control Groups, Select-by-Type (2026-09-20)

**Status:** Design proposals with full code, not yet applied. Written for three Phase 6 roadmap lines: "Mouse Cursor Animations (this includes mouse wheel click)," "Control Groups," and "Select Unit by type / Double click to select unit by type." Framed with an eye toward an eventual public (itch.io) release — these are exactly the kind of thing a new player either doesn't notice (because it's polished) or bounces off of (because it's missing), more than they're things you'd hit while developing solo.
**Phase:** Phase 6, input/UX polish.
**Relates to:** `notes/2026-09-20_right-click-attack-target/right_click_attack_target.md` and `notes/2026-09-20_shift-click-append-selection/shift_click_append_selection.md`. `Player._query_unit_at_point()` is on main (merged with `right_click_attack`, PR #79) and every feature below reuses it. It already returns `Unit` and skips fogged/dying units (`Player.gd:205-220`), so the `:=` usages below work as written.

**2026-11-02 check against the right-click/Follow merge (PR #79):** `_build_click_command()` has landed (`Player.gd:417-433`). A default right-click on an own or allied unit is now `FOLLOW`, ownerless units count as enemies, and `Unit.flash_attack_target()` became `Unit.flash_command_target(color)`. Updated the ping hook and the cursor hover rules to match.

**2026-10-25 check against the components refactor and right-click attack:** nothing here touches targeting or vision, so the components refactor doesn't change this design. Updated: line references; the order-ping hook (written against the right-click doc's proposed `_build_click_command()`); the cursor hover logic (with the attack-move proposal, attack-move armed + hovering *any* unit means "attack"); and a typed-array bug in control-group recall.

---

## 1. Mouse Cursor Animations

The roadmap line is genuinely two related-but-different things, and there's already a hint of both in the code: `Player.gd:115-118` has a commented-out stub —

```gdscript
## This is how / where we could implement cursor animations.
#if event is InputEventMouseButton and event.button_index == BUTTON_RIGHT:
	#$MoveAnimation.position = event.position
	#$MoveAnimation.frame = 0
```

— which is really a **world-space order-confirmation ping** (a brief animation stamped at the point you just clicked), not a change to the mouse pointer's own appearance. Both are worth having; they solve different problems, so this doc covers both as separate, independent pieces of work.

### 1a. Order-confirmation ping (finishing what's already stubbed)

**What it's for:** immediate feedback that a click actually registered as an order, at the exact world point it was issued — the same category of feedback as the right-click-attack design's red target flash, just for move-type orders instead of attack orders. Useful the moment you're issuing a formation move across a big map and want to know your click landed where you meant it to, not just trust it silently.

**Why the old stub as written wouldn't have worked:** it positions the animation node using raw `event.position` (screen coordinates). Every other command call site in `Player.gd` deliberately converts screen coordinates to world coordinates first (`(((event.position - camera.midpoint) / camera.zoom) + camera.get_screen_center_position())`) before using them for anything gameplay-related — `Camera.pan_position`/zoom mean screen and world coordinates only match at one specific zoom/pan state. A ping meant to mark "this spot on the ground" needs to live in world space and use that same converted `world_position`, not the raw event position.

**Design:** add a child node directly to `Player` (not under its `CanvasLayer`, which is screen-space UI — this needs to pan and zoom with the map) — an `AnimatedSprite2D` named e.g. `OrderPing`, starting hidden, with a short one-shot animation (even a simple expanding-ring/fade works; doesn't need real art to start with a placeholder circle). Trigger it from `_queue_command_at_world_position()`, which already has the converted `world_position`, so no new coordinate math is needed anywhere:

```gdscript
# Player.gd
@onready var order_ping = $OrderPing

func _ready():
	order_ping.animation_finished.connect(func(): order_ping.visible = false)
	... # (existing _ready() body unchanged)

func _show_order_ping(world_position: Vector2, command_type: Command.Type) -> void:
	order_ping.global_position = world_position
	if command_type == Command.Type.ATTACK or command_type == Command.Type.ATTACK_MOVE:
		order_ping.modulate = Color(1, 0.3, 0.3)
	elif command_type == Command.Type.FOLLOW:
		order_ping.modulate = Color(0.3, 1, 0.3)
	else:
		order_ping.modulate = Color(1, 1, 1)
	order_ping.visible = true
	order_ping.play("ping")
```

Call `_show_order_ping(world_position, command_issued.type)` right after each branch in `_queue_command_at_world_position()` appends to `command_list`/`shift_command_queue`. Both branches build `command_issued` through `_build_click_command()` (`Player.gd:417-433`), so its `.type` is already the resolved type: `MOVE` for a default right-click on ground, `ATTACK` when the click landed on an enemy (or on any unit with Attack-Move armed), `FOLLOW` for a default right-click on an own or allied unit. In the `MOUSE_BUTTON_LEFT` branch, only ping inside the `if pending_command_type != NONE` block, since a left-click with nothing armed isn't an order. For `ATTACK` and `FOLLOW` you may want to skip the ground ping entirely, because the target's flash (`Unit.flash_command_target()`, red for attack and green for follow, lasting `Unit.TARGET_FLASH_DURATION`) already confirms the order on the unit itself. This is local-only, exactly like the right-click-attack flash — no RPC, purely a convenience for the clicking player, so multiplayer peers never see each other's pings.

**Not in scope here:** real animation art. This is a placeholder-friendly design (a plain shrinking circle via `AnimationPlayer` on a `Sprite2D` works fine to validate the mechanism) — swap in real frames later without touching any of the trigger logic above.

### 1b. Context-sensitive cursor shape

**What it's for:** the actual mouse pointer changing appearance based on what's under it and what mode you're in — the thing "cursor animations... includes mouse wheel click" is most directly describing, since panning (mouse-wheel-click-drag, `Camera.gd:52-59`) doesn't have a "point in the world" to stamp a ping at the way a move/attack order does; what it *does* have is a mode the pointer itself can reflect (a grab/pan icon while `Camera.panning` is true).

**Why this needs Godot's "hide the OS cursor, draw your own" approach instead of `Input.set_custom_mouse_cursor()`:** that API swaps in a single static image per call — fine for a one-off shape change, but there's no built-in way to animate it without manually re-calling it from a timer with different sub-images, which is more awkward than just drawing a sprite that already knows how to animate. Standard approach: `Input.mouse_mode = Input.MOUSE_MODE_HIDDEN` (hides the OS pointer while motion events keep flowing normally) plus your own `AnimatedSprite2D` that tracks the mouse position every frame.

**Design:** a new small script, e.g. `ui/CursorController.gd`, as a child of `Player`'s existing `$CanvasLayer` (screen-space, alongside `ScoreHUD`/`CommandCardUI` — this is a per-player UI subsystem exactly like those, so it belongs in the same place, following the same "Player tells it what it needs to know" pattern those already use rather than cramming more logic into the already-large `Player.gd`):

```gdscript
# ui/CursorController.gd
extends Node2D
class_name CursorController

@onready var sprite: AnimatedSprite2D = $AnimatedSprite2D

enum State { DEFAULT, COMMAND_ARMED, HOVER_ENEMY, HOVER_OWN_UNIT, PANNING }
var _state: State = State.DEFAULT

func _ready() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_HIDDEN

func _process(_delta: float) -> void:
	position = get_viewport().get_mouse_position()

func set_state(new_state: State) -> void:
	if new_state == _state:
		return
	_state = new_state
	match _state:
		State.DEFAULT: sprite.play("default")
		State.COMMAND_ARMED: sprite.play("command_armed")
		State.HOVER_ENEMY: sprite.play("attack")
		State.HOVER_OWN_UNIT: sprite.play("select")
		State.PANNING: sprite.play("pan")
```

`set_should_be_visible()` should also exist here (mirroring `fog_of_war`/`command_card_ui`'s existing per-player visibility pattern in `Player._ready()`) so a non-authority Player instance's `CursorController` never activates for peers who aren't you.

Deciding *which* state to show is the one place this needs real per-frame(ish) cost, and it's worth being deliberate about it given this whole project already has a documented "profile before adding per-tick cost" habit: only recompute on `InputEventMouseMotion` (naturally throttled to actual mouse activity, not a fixed 60/sec), from `Player._unhandled_input()`, which already has everything needed in scope:

```gdscript
# Player.gd, inside _unhandled_input(), added near the existing is_selecting motion handling
if event is InputEventMouseMotion:
	_update_cursor_state(event)

func _update_cursor_state(event: InputEventMouseMotion) -> void:
	if camera.panning:
		cursor_controller.set_state(CursorController.State.PANNING)
		return
	if selected.is_empty():
		cursor_controller.set_state(CursorController.State.DEFAULT)
		return
	var world_position = (((event.position - camera.midpoint) / camera.zoom) + camera.get_screen_center_position())
	var hovered_unit := _query_unit_at_point(world_position)
	if pending_command_type == Command.Type.ATTACK_MOVE and hovered_unit != null:
		# Attack-move onto any hitbox (own units too) is a direct attack.
		cursor_controller.set_state(CursorController.State.HOVER_ENEMY)
	elif pending_command_type != Command.Type.NONE:
		cursor_controller.set_state(CursorController.State.COMMAND_ARMED)
	elif hovered_unit == null:
		cursor_controller.set_state(CursorController.State.DEFAULT)
	elif hovered_unit.unit_owner == null or hovered_unit.unit_owner.team != team:
		# Ownerless units count as enemies, matching _build_click_command().
		cursor_controller.set_state(CursorController.State.HOVER_ENEMY)
	elif hovered_unit.valid_commanders.has(player_id):
		cursor_controller.set_state(CursorController.State.HOVER_OWN_UNIT)
	else:
		cursor_controller.set_state(CursorController.State.DEFAULT)
```

Note `HOVER_ENEMY` mirrors `_build_click_command()`'s rules exactly (`Player.gd:425-426`): with nothing armed it uses the same `unit_owner == null or unit_owner.team != team` test, and with Attack-Move armed any hovered unit counts. That way the cursor never promises something the click won't actually do. If those rules ever change, change both (or have both call one shared `_would_attack(unit, command_type)` helper). `HOVER_OWN_UNIT` uses `valid_commanders`, matching selection's own authority check, for the same reason. With Follow merged, `HOVER_OWN_UNIT` now means "select (left) / follow (right)" for your own units.

**Open question:** an allied unit you can't command (same team, not in `valid_commanders`) falls through to `DEFAULT` here, but a right-click on it with nothing armed issues `FOLLOW`. Whether it should get its own cursor, or share `HOVER_OWN_UNIT`, is undecided.

**Scope note:** start with just `DEFAULT`/`PANNING`/`COMMAND_ARMED` if `HOVER_ENEMY`/`HOVER_OWN_UNIT` art isn't ready yet — the per-frame hover query is only needed for those last two states; if you're not showing a distinct hover cursor yet, skip calling `_query_unit_at_point()` at all in `_update_cursor_state()` and this is a near-zero-cost feature until the art exists to justify it.

---

## 2. Control Groups

Classic `Ctrl+[1-9]` to assign, `[1-9]` to recall, and — genuinely free once the above two exist — double-tapping a slot within the same window also recenters the camera on that group, the same convenience `roadmap` memory's minimap-click-snap fix already established a pattern for (`camera.reset_smoothing()`).

**New input actions needed** (project.godot — guidance only, this is a project-file change so it's yours to make, not mine): `control_group_1` through `control_group_9`, bound to keys 1-9, plus a `ctrl` action bound to the Ctrl key — following the exact same pattern the existing `shift` action already uses (a dedicated action for a modifier key, checked via `Input.is_action_pressed(...)`), rather than reaching for `event.ctrl_pressed` inline. No existing bindings use 1-9 today, so there's no conflict to work around yet — worth keeping in mind that Phase 10's base-building work will eventually want its own hotkeys for the 10 reserved command-card build slots, and 1-9/0 is the obvious first place anyone would look, so this is worth being aware of as a future collision, not something to design around now.

**Storage:** a new `Player.gd` field, `var control_groups: Dictionary = {}` (slot int → `Array` of `WeakRef`, mirroring `weakref_selected`'s existing pattern for safely surviving unit death). Cleanup can be lazy — pruned dead references at *recall* time rather than eagerly maintained on every unit death, since a control group isn't continuously displayed anywhere the way `selected` is (via the command card's selection panel), so there's no live UI depending on it staying instantaneously accurate:

```gdscript
# Player.gd
var control_groups: Dictionary = {}
var _last_recall_time_by_group: Dictionary = {}
const DOUBLE_TAP_WINDOW_MS := 400

func _assign_control_group(slot: int) -> void:
	if selected.is_empty():
		return
	control_groups[slot] = selected.map(func(u): return weakref(u))

func _recall_control_group(slot: int) -> void:
	if not control_groups.has(slot):
		return
	var alive_units: Array = []
	for weak_unit in control_groups[slot]:
		var unit = weak_unit.get_ref()
		if is_instance_valid(unit):
			alive_units.append(unit)
	control_groups[slot] = alive_units.map(func(u): return weakref(u)) # prune while we're here
	if alive_units.is_empty():
		return

	var now := Time.get_ticks_msec()
	var is_double_tap := _last_recall_time_by_group.has(slot) and (now - _last_recall_time_by_group[slot]) < DOUBLE_TAP_WINDOW_MS
	_last_recall_time_by_group[slot] = now

	# _execute_box_selection() takes a typed Array[NodePath]; map() returns an
	# untyped Array, so copy into a typed one first.
	var paths: Array[NodePath] = []
	paths.assign(alive_units.map(func(u): return u.get_path()))
	_deselect_all.rpc()
	_execute_box_selection.rpc(paths)

	if is_double_tap:
		var centroid := Vector2.ZERO
		for unit in alive_units:
			centroid += unit.position
		camera.position = centroid / alive_units.size()
		camera.reset_smoothing()
```

Note recall deliberately reuses `_execute_box_selection()` as-is (it already does exactly "replace the current selection with these unit paths, RPC'd") rather than inventing a new RPC — control groups don't need any new selection-replication mechanism, just a different source for the path list.

Wire these into `_unhandled_input()` alongside the existing hotkey handling:

```gdscript
if event is InputEventKey and event.pressed and not event.echo:
	for slot in range(1, 10):
		if event.is_action_pressed("control_group_%d" % slot):
			if Input.is_action_pressed("ctrl"):
				_assign_control_group(slot)
			else:
				_recall_control_group(slot)
```

(`not event.echo` matters here specifically because key-repeat firing `_recall_control_group` repeatedly while a number key is held would spam the double-tap timer and the reselect RPC for no reason — worth guarding even though nothing else in the existing hotkey handling currently bothers, since this is the first hotkey here that's stateful across repeated presses.)

---

## 3. Select Unit by Type (Double-Click)

These two roadmap lines are one feature: double-click is the trigger, "select unit by type" is what it does. Godot's `InputEventMouseButton` already has a native `double_click` flag the engine sets for you — no need to hand-roll click-timing detection.

**Scope decision:** matching the genre convention (StarCraft/WC3), double-click selects all matching-type units **currently visible on screen**, not your whole army map-wide. This also naturally caps the operation's cost. `Camera.gd` already tracks the zoom-adjusted world-space view size as `width`/`height` (`_recalculate_view_limits()`, `Camera.gd:122-124`) — exactly what's needed to build the visible rect, no new camera math required:

```gdscript
# Player.gd
func _find_units_of_type_on_screen(scene_file_path: String) -> Array[NodePath]:
	var visible_rect := Rect2(
		camera.get_screen_center_position() - Vector2(camera.width, camera.height) / 2.0,
		Vector2(camera.width, camera.height)
	)
	var paths: Array[NodePath] = []
	for unit in get_tree().get_nodes_in_group("Unit"):
		if not is_instance_valid(unit):
			continue
		if unit.scene_file_path != scene_file_path:
			continue
		if not unit.valid_commanders.has(player_id):
			continue
		if visible_rect.has_point(unit.position):
			paths.append(unit.get_path())
	return paths
```

`unit.scene_file_path` is what identifies "type" here — the same field `SaveLoadManager` already uses as `unit_file_location` to know what scene to re-instantiate a saved unit from, so it's already a reliable, existing per-type identifier; no new "unit type" enum/field needed.

Hook it into the existing non-shift left-click press branch, checked before falling into the normal box-selection start (a double-click's first click already runs the normal single-unit-select path harmlessly on its own — Godot still delivers a normal press/release pair for the first click of a double-click, `double_click` is only set on the second press — so there's a brief, imperceptible single-select-then-group-select flicker, exactly like this feature works in every other RTS):

```gdscript
if event.pressed:
	if pending_command_type != Command.Type.NONE:
		var event_position = (((event.position - camera.midpoint) / camera.zoom) + camera.get_screen_center_position())
		_queue_command_at_world_position(event_position, MOUSE_BUTTON_LEFT)
		return
	if event.double_click:
		var world_position = (((event.position - camera.midpoint) / camera.zoom) + camera.get_screen_center_position())
		var clicked_unit := _query_unit_at_point(world_position)
		if clicked_unit != null and clicked_unit.valid_commanders.has(player_id):
			_deselect_all.rpc()
			_execute_box_selection.rpc(_find_units_of_type_on_screen(clicked_unit.scene_file_path))
			return
	_deselect_all.rpc()
	_start_box_selection(event)
```

**Optional, cheap extension:** map-wide select-by-type (ignoring the visible-rect check) is a one-line change once this exists — drop the `visible_rect.has_point(unit.position)` condition, perhaps gated behind holding an extra modifier (e.g. double-click+Ctrl) if you want both. Not built here since the roadmap line doesn't ask for it, but worth knowing it's nearly free later.

---

## Shared testing notes

All three features above reuse `_query_unit_at_point()` and the `valid_commanders`/`team` distinction already established in the two related docs — if you implement more than one of these in the same sitting, test the shared pieces once rather than three times: hovering/clicking your own unit vs. an enemy vs. empty ground, with and without a command armed, is the common case matrix across the cursor hover states, shift-click-append, and double-click-select-by-type alike.
