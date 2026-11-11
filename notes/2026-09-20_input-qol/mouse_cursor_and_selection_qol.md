# Input QoL Pass: Cursor Animations, Control Groups, Select-by-Type (2026-09-20)

**Status:** Design proposals with full code, not yet applied. Written for three Phase 6 roadmap lines: "Mouse Cursor Animations (this includes mouse wheel click)," "Control Groups," and "Select Unit by type / Double click to select unit by type." Framed with an eye toward an eventual public (itch.io) release — these are exactly the kind of thing a new player either doesn't notice (because it's polished) or bounces off of (because it's missing), more than they're things you'd hit while developing solo.
**Phase:** Phase 6, input/UX polish.
**Relates to:** `notes/2026-09-20_right-click-attack-target/right_click_attack_target.md` and `notes/2026-09-20_shift-click-append-selection/shift_click_append_selection.md`. `Player._query_unit_at_point()` is on main (merged with `right_click_attack`, PR #79) and every feature below reuses it. It already returns `Unit` and skips fogged/dying units (`Player.gd:205-220`), so the `:=` usages below work as written.

**2026-11-11 cursor design update:** section 1b has been rewritten around the real sprite sheet and the `MouseSprite2D` + `MouseAnimationPlayer` nodes on the `mouse_cursor_animations` branch. It now has four cursors (Idle, Hover, Drag, Target with static and flashing flavors), green/red tinting, a baked black outline, a screen-space `CursorLayer`, and a shared `_click_target_type()` helper so the cursor and `_build_click_command()` can't disagree. Sections 1a, 2 and 3 are unchanged.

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

### 1b. Context-sensitive cursor (rewritten 2026-11-11 for the sprite sheet and node setup)

This replaces the earlier `AnimatedSprite2D` / `CursorController` sketch. It's built on what's already rigged on the `mouse_cursor_animations` branch (commit 02558c1): a `MouseSprite2D` (`Sprite2D` holding `assets/ui/MouseCursor_Spritesheet.png`) and a `MouseAnimationPlayer` whose `root_node` is the sprite.

#### The four cursors

| Animation | When it shows | Color |
|---|---|---|
| **Idle** | Nothing else applies: empty ground, over the command card/minimap/menus with nothing armed, while panning, while paused | Green |
| **Hover** | Nothing armed, mouse over a unit | Red over an enemy, green otherwise |
| **Drag** | A box selection that has moved past `CLICK_DRAG_THRESHOLD` | Green |
| **Target** | A command is armed (Move/Attack-Move/Patrol, including shift waypoints). Two flavors: **static** when the click won't lock onto anything under the mouse, **flashing** when it will | Red when the click would attack, green otherwise |

**Panning (decided 2026-11-11):** no dedicated cursor for now. Panning shows Idle. A Pan cursor can be added later as a fifth state once there's a frame for it.

**When Target flashes (decided 2026-11-11):** only when the click would actually lock onto the unit under the mouse, so the cursor never promises something the click won't do. Today that's only Attack-Move armed over any unit (a direct `ATTACK`). With Move or Patrol armed, `_build_click_command()` ignores units and acts on the ground under them, so Target stays static and green even over an enemy. If a future armed command targets units (e.g. a Follow or Repair button), it flashes automatically through the shared helper below.

"Unit / object" means `Unit` for now, since `_query_unit_at_point()` is the only thing that finds interactables. It already skips fogged and dying units, so the cursor can't reveal a unit hidden in fog. When buildings or resources exist, they get picked up wherever that query is extended.

#### Sprite sheet layout

80x40 px, 8x8 cells, 10 columns x 5 rows. Set `MouseSprite2D.hframes = 10` and `vframes = 5`. Frame index = `row * 10 + column`.

| Row | Contents | Frames | Animation |
|---|---|---|---|
| 0 | Arrow with a highlight that travels along it | 0-4 | `idle` (loop) |
| 1 | Ring with a dot orbiting it | 10-19 | `hover` (loop) |
| 2 | Ring with a vertical bar through it | 20 | `drag` |
| 3 | Ring with a centre dot | 30 | `target` (static) |
| 4 | Ring with a thicker centre | 40 | `target_flash` alternates 30 and 40 (loop) |

**Hotspot.** The arrow's tip is the click point, at the top-left pixel. The rings' click point is their centre. Set `MouseSprite2D.centered = false` and key `offset` at time 0 in each animation:

- `idle`: `offset = (0, 0)` (tip at the mouse position)
- `hover`, `drag`, `target`, `target_flash`: `offset = (-4, -4)` (centre of the 8x8 cell at the mouse position)

Each animation then keys two tracks: `frame` (discrete update mode) and `offset`. Suggested timings, to tune by eye: `idle` 5 frames at ~0.1 s, with a ~1 s hold on frame 0 at the end so the glint doesn't run nonstop. `hover` 10 frames at ~0.08 s. `target_flash` 30 → 40 every ~0.15 s. Set the looping ones to loop.

**Color is not animated.** The frames are white, so tinting is just `modulate`, set from code. That keeps color independent of the animation, and "red Hover" and "green Hover" are the same animation.

#### Black outline

Bake it into the art rather than using a shader. `modulate` multiplies, so black pixels stay black under any tint: one sheet gives a green cursor with a black outline and a red one with a black outline.

The catch is space. The arrow already fills all 8 columns of its cell, so a 1 px outline needs bigger cells. Re-export at **10x10 cells** (100x50 sheet, still 10 x 5) with the 8x8 art centred, then add 1 to every hotspot: `idle` offset `(-1, -1)`, rings `(-5, -5)`. `hframes`/`vframes` and the frame indices don't change.

A shader outline would also work, but it needs the same transparent margin around each frame (a shader can't draw outside the sprite's rect), so it's more work for the same result.

#### Size

At 8x8 on the 960x540 canvas, upscaled to 1920x1080, the cursor is 16 physical pixels, about half a typical OS cursor. Try it at `scale = 1` first. If it's hard to track, use `scale = (2, 2)`, which keeps pixels crisp because it's an integer scale. The hotspot offsets scale with it, so they don't need changing.

#### Scene tree change

`MouseSprite2D` is currently a direct child of `Player`, which is a world-space `Node2D`, so it would pan and zoom with the map and draw under the command card. Move both nodes under a new `CanvasLayer` so they're screen-space and drawn on top of everything:

```
Player
├── ...existing nodes...
├── CanvasLayer            (layer 1: PauseMenu, ScoreHUD, CommandCardUI)
└── CursorLayer            (new CanvasLayer, layer = 100, process_mode = Always)
    ├── MouseSprite2D      (script: MouseCursor.gd, centered = false, hframes = 10, vframes = 5)
    └── MouseAnimationPlayer   (root_node = ../MouseSprite2D)
```

- **`layer = 100`** puts it above the command card and the pause and options menus.
- **`process_mode = Always`** matters because the pause menu sets `get_tree().paused = true`. Without it, the cursor would freeze while paused, and with the OS cursor hidden you couldn't see where you're clicking in the pause menu. `PauseMenu.tscn` and `OptionsScreen.tscn` already use `process_mode = 3` (Always) for the same reason.

#### `MouseCursor.gd` (new, on `MouseSprite2D`)

```gdscript
# src/player/MouseCursor.gd
extends Sprite2D
class_name MouseCursor

enum State { IDLE, HOVER, DRAG, TARGET, TARGET_FLASH }

const DEFAULT_COLOR := Color(0.3, 1.0, 0.3)
const ENEMY_COLOR := Color(1.0, 0.3, 0.3)

const ANIMATION_BY_STATE := {
	State.IDLE: "idle",
	State.HOVER: "hover",
	State.DRAG: "drag",
	State.TARGET: "target",
	State.TARGET_FLASH: "target_flash",
}

@onready var animation_player: AnimationPlayer = $"../MouseAnimationPlayer"

# -1 so the first show_state() call always starts an animation.
var _state: int = -1
var _hid_os_cursor := false

func _process(_delta: float) -> void:
	# floor() keeps the pixel art on whole canvas pixels; with the viewport stretch
	# mode the mouse position can land on half-pixels.
	position = get_viewport().get_mouse_position().floor()
	# Player._process() doesn't run while paused, so fall back to Idle here.
	if get_tree().paused:
		show_state(State.IDLE)

# Mirrors fog_of_war / command_card_ui: only the local player's cursor is ever shown.
func set_should_be_visible(value: bool) -> void:
	visible = value
	set_process(value)
	if value:
		Input.mouse_mode = Input.MOUSE_MODE_HIDDEN
		_hid_os_cursor = true
		show_state(State.IDLE)

func _exit_tree() -> void:
	# Bring the OS cursor back for the main menu (exit to menu, restart, load game).
	if _hid_os_cursor:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

func show_state(new_state: State, is_enemy: bool = false) -> void:
	modulate = ENEMY_COLOR if is_enemy else DEFAULT_COLOR
	if new_state == _state:
		return
	_state = new_state
	animation_player.play(ANIMATION_BY_STATE[new_state])
```

`Input.MOUSE_MODE_HIDDEN` only hides the OS pointer. Motion and click events keep flowing exactly as before, and the pointer reappears on its own outside the game window.

#### `Player.gd` changes

**1. Shared targeting helper.** Hover color and Target flash have to agree with what the click will actually do, so pull that decision out of `_build_click_command()` into one helper both use. The earlier version of this doc warned "if those rules ever change, change both"; this removes the need to remember. Full replacement for `_build_click_command()`, plus the new helper:

```gdscript
# Which command a click with `command_type` armed would issue against `target_unit`:
# ATTACK, FOLLOW, or NONE if the click ignores the unit and acts on the ground.
# Shared by _build_click_command() and the mouse cursor, so the cursor never
# promises something the click won't do.
func _click_target_type(command_type: Command.Type, target_unit: Unit) -> Command.Type:
	if target_unit == null:
		return Command.Type.NONE
	# Only a default click (nothing armed) or Attack-Move can lock onto a unit;
	# Move and Patrol act on the ground under it.
	if command_type != Command.Type.ATTACK_MOVE and command_type != Command.Type.NONE:
		return Command.Type.NONE
	# "Enemy" is a team question (unit_owner.team), not valid_commanders, which is
	# about command authority. Ownerless units (e.g. a test map's units for a
	# player slot nobody filled) count as enemies, matching VisionComponent.
	var is_enemy: bool = target_unit.unit_owner == null or target_unit.unit_owner.team != team
	if command_type == Command.Type.ATTACK_MOVE or is_enemy:
		return Command.Type.ATTACK
	return Command.Type.FOLLOW

# Builds the command for a click. Like StarCraft, a click that lands on a unit's
# hitbox can target that unit:
# - Attack-move: ATTACK any unit, including your own.
# - Default right-click (nothing armed): ATTACK an enemy, FOLLOW an own/allied unit.
func _build_click_command(command_type: Command.Type, world_position: Vector2, can_target_units: bool) -> Command:
	var timestamp := Time.get_ticks_msec()
	if can_target_units:
		var target_unit := _query_unit_at_point(world_position)
		match _click_target_type(command_type, target_unit):
			Command.Type.ATTACK:
				target_unit.flash_command_target(Unit.ATTACK_FLASH_COLOR)
				return Command.new(Command.Type.ATTACK, world_position, timestamp, target_unit.get_path())
			Command.Type.FOLLOW:
				target_unit.flash_command_target(Unit.FOLLOW_FLASH_COLOR)
				return Command.new(Command.Type.FOLLOW, world_position, timestamp, target_unit.get_path())
	if command_type == Command.Type.NONE:
		command_type = Command.Type.MOVE
	return Command.new(command_type, world_position, timestamp)
```

(Keep whatever doc comment `_build_click_command()` has now if it differs from the one above. Behavior is unchanged, except that the point query now also runs for Move and Patrol clicks before being ignored. That's one query per click, so it doesn't matter.)

**2. Node reference and visibility,** alongside the other `@onready`s and in `_ready()`:

```gdscript
@onready var mouse_cursor: MouseCursor = $CursorLayer/MouseSprite2D
```

```gdscript
func _ready():
	$MultiplayerSynchronizer.set_multiplayer_authority(network_id)
	if $MultiplayerSynchronizer.get_multiplayer_authority() == multiplayer.get_unique_id():
		score_hud.set_should_be_visible(true)
		command_card_ui.set_should_be_visible(true)
		fog_of_war.set_should_be_visible(true)
		mouse_cursor.set_should_be_visible(true)
		command_card_ui.command_card.command_pressed.connect(_on_command_card_pressed)
		command_card_ui.minimap_left_clicked.connect(_on_minimap_left_clicked)
		command_card_ui.minimap_right_clicked.connect(_on_minimap_right_clicked)
		camera.make_current()
	else:
		score_hud.set_should_be_visible(false)
		command_card_ui.set_should_be_visible(false)
		fog_of_war.set_should_be_visible(false)
		mouse_cursor.set_should_be_visible(false)
		# Only the local player drives a cursor.
		set_process(false)
```

**3. Picking the state, every frame.** This runs in `_process()` rather than on mouse motion. Edge scrolling moves the map under a still mouse, and units walk under it, so a motion-only update would leave the cursor stale. Motion also isn't delivered to `_unhandled_input()` while the mouse is over the command card. The cost is one point query per frame on the local player only, which is negligible next to everything else per frame.

```gdscript
func _process(_delta: float) -> void:
	_update_mouse_cursor()

func _update_mouse_cursor() -> void:
	var mouse_screen := get_viewport().get_mouse_position()

	# Box selection, once it has moved far enough to be a drag rather than a click
	# (same threshold _finalize_box_selection() uses), so a plain click doesn't
	# flicker to the Drag cursor for a frame.
	if is_selecting and mouse_screen.distance_to(_selection_start_screen) >= CLICK_DRAG_THRESHOLD:
		mouse_cursor.show_state(MouseCursor.State.DRAG)
		return

	# Over the command card, minimap or a menu, or while panning, nothing in the
	# world is "under" the mouse.
	var hovered_unit: Unit = null
	if get_viewport().gui_get_hovered_control() == null and not camera.panning:
		var world_position = (((mouse_screen - camera.midpoint) / camera.zoom) + camera.get_screen_center_position())
		hovered_unit = _query_unit_at_point(world_position)

	var target_type := _click_target_type(pending_command_type, hovered_unit)
	var is_attack := target_type == Command.Type.ATTACK

	if pending_command_type != Command.Type.NONE:
		# Armed: flash only when the click would lock onto the hovered unit.
		# Static Target stays up over the minimap too, since a minimap click
		# with a command armed still issues it.
		if target_type != Command.Type.NONE:
			mouse_cursor.show_state(MouseCursor.State.TARGET_FLASH, is_attack)
		else:
			mouse_cursor.show_state(MouseCursor.State.TARGET)
	elif hovered_unit != null:
		# Nothing armed: red over anything a right-click would attack (enemies and
		# ownerless units), green over your own and allied units.
		mouse_cursor.show_state(MouseCursor.State.HOVER, is_attack)
	else:
		mouse_cursor.show_state(MouseCursor.State.IDLE)
```

Notes on the above:
- `get_viewport().get_mouse_position()` is in the same 960x540 coordinate space as `event.position` in `_unhandled_input()`. The world conversion is the same formula every click site uses, so hover resolves to exactly the unit a click would.
- `gui_get_hovered_control()` returns only Controls that take the mouse (`mouse_filter` Stop or Pass). The command card's panels and buttons count. Controls set to Ignore, like most of the HUD, correctly let the world show through.
- Hover shows even with nothing selected. Clicking an enemy then selects nothing, but red Hover still tells you it's an enemy.
- The old commented-out `## This is how / where we could implement cursor animations` stub in `_unhandled_input()` is for the order ping (1a), not this, so leave it until 1a is done.

#### Known trade-offs

- **One frame of lag.** A sprite cursor is drawn in the next frame, so it trails the OS pointer slightly. That's the standard cost of an animated software cursor; at 60 fps it's hard to notice. `Input.set_custom_mouse_cursor()` has no lag, but it only takes a static image per call and has no `modulate`, so animation and tinting would need a separate pre-tinted texture per frame per color.
- **Window edge.** When the mouse leaves the window the sprite stays where it last was. If that looks wrong, hide it on `NOTIFICATION_WM_MOUSE_EXIT` and show it on `NOTIFICATION_WM_MOUSE_ENTER` in `MouseCursor._notification()`.

#### Testing checklist

- Start a match → the OS pointer is gone and the green Idle arrow follows the mouse, with the click point at the arrow's tip. Click a small unit with the very tip to check the hotspot.
- Zoom and pan the camera → the cursor stays the same size and stays on top of the map, fog and command card.
- Hover your own unit → green Hover ring. Hover an enemy → red Hover ring. Hover an ownerless test-map unit → red. Hover an enemy in fog → Idle, because fogged units aren't found.
- Leave the mouse still over empty ground and edge-scroll or let a unit walk under it → the cursor switches to Hover without moving the mouse.
- Click a unit without moving → no Drag flicker. Drag a box → Drag ring until release, then back to Idle or Hover.
- Arm Move → static green Target over ground, own units and enemies, with no flashing.
- Arm Patrol → same as Move.
- Arm Attack-Move → static green Target over ground, red flashing Target over any unit, including your own.
- Arm a command and hold shift for waypoints → Target as above. Release shift → back to Idle or Hover.
- Arm a command and move over the minimap → static Target. With nothing armed, over the command card → Idle.
- Middle-mouse pan → Idle the whole time, even when passing over units.
- Open the pause menu → the cursor keeps moving, shows Idle, and you can click Resume. Open Options from the pause menu → same.
- Exit to main menu, and use Restart/Load → the OS pointer is back on the menu. A new match hides it again.
- Multiplayer (host + client) → each window shows only its own cursor. The client's `Player` node on the host doesn't hide the host's OS pointer or draw a second cursor.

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
