# Command Marker: a green X where you clicked (2027-01-01)

**Status:** Plan, not started. The code below has been checked against the source by reading only. It hasn't been run.
**Roadmap:** Phase 8, "Give feedback when players issue commands on the map, specifically with the right click (movement) command."
**Touches:** new `src/player/CommandMarker.gd`, one new node in `src/player/Player.tscn`, one function in `src/player/CommandIssuer.gd`, and a one-line bug fix in `src/player/PlayerInput.gd`.
**Replaces:** section 1a ("Order-confirmation ping") of `notes/completed/2026-09-20_input-qol/mouse_cursor_and_selection_qol.md`, which was never built. It also predates the Player refactor.

---

## What it does

You click open ground with units selected. A green point appears, opens into a small X, holds briefly, closes back into a point and disappears. The whole thing takes 0.36 seconds.

```
 point     opening      full X       closing     point    gone
                       #       #
             #   #      #     #       #   #
   #          # #        #   #         # #         #
               #          # #           #
              # #          #           # #
             #   #        # #         #   #
                         #   #
                        #     #
                       #       #
```

(The real X is 11 pixels across at full size, with a black outline.)

## When it shows

Every click that gives an order should get exactly one kind of feedback. Orders on a unit already have theirs, `Unit.flash_command_target()`. The marker covers the rest.

| Click | Feedback |
|---|---|
| Right-click on ground | **Marker** |
| Attack-Move, Move or Patrol on ground | **Marker** |
| Shift waypoint on ground | **Marker**, plus the existing line |
| Move or Patrol on top of a unit | **Marker** (these ignore the unit and use the ground under it) |
| Right-click on a rescuable unit | **Marker** (this is a plain move) |
| Right-click an enemy, or Attack-Move onto any unit | Red flash on the unit (unchanged) |
| Right-click your own or an allied unit | Green flash on the unit (unchanged) |
| Order given on the minimap | **Marker** in the world, which may be off screen |
| Hold or Stop | None (there's no click location) |
| Any click with nothing selected | None (no order is given) |

You don't need to code this table case by case. `CommandIssuer.build_click_command()` already decides it: the `ATTACK` and `FOLLOW` branches flash the unit and return, and everything that falls past them is an order on the ground.

## Design choices

- **Same pattern as the unit flash.** Both are triggered from `build_click_command()`, at click time, only on your own screen. The flash itself can't be reused, because it recolours the unit's own `Selected` circle and open ground has no unit. That's why this needs a new node.
- **Not added to `SelectDraw`.** It also draws in the world, but it sits below the fog, and its box and lines have no animation or timing.
- **Green for every ground order, including Attack-Move.** That's what you described, and it matches the cursor, which is already green over ground with Attack-Move armed. It uses the same green as the cursor.
- **Drawn in code, with no sprite sheet.** An X is two diagonal lines of pixels. The animation is a list of arm lengths, one per frame, so you retime it by editing numbers. If you later want to draw it by hand, replace the inside of `CommandMarker.gd` and keep `show_at()`. Nothing else changes.
- **Black outline.** Without it, a green X on green grass is hard to see. The cursor has one for the same reason.
- **One marker at a time.** A new click restarts it at the new spot, so spam-clicking doesn't litter the map.
- **Local only, no RPC.** `PlayerInput` only runs for the player at this computer, so in multiplayer nobody sees your clicks, including an Archon partner.
- **Drawn above the fog.** Fog is at `z_index` 20 and unexplored fog is solid black, so a marker below it would vanish when you order units into the dark. This doesn't leak anything: clicking a hidden enemy already counts as clicking the ground.

---

## Step 1: fix the double order on right-click

Do this first, because the marker would make it visible.

`_read_and_queue_command()` never checks `event.pressed`, so a right-click gives its order **twice**: once on press and again on release. Your shift-click notes (2026-09-20) found this and fixed it for shift+click, but the non-shift path still has it. What it causes:

- The marker would play on press, then restart on release.
- If you move the mouse while holding the button, the units get a second order at the release point.
- If you queue waypoints and let go of **shift before the right button**, the release counts as a plain right-click and replaces the queue you just sent.
- In multiplayer, every right-click sends two RPCs.

`src/player/PlayerInput.gd`, **before:**

```gdscript
func _read_and_queue_command(event):
	if event is InputEventKey:
		_handle_command_key(event, false)
	elif event is InputEventMouseButton:
		var event_position = camera.screen_to_world(event.position)
		_queue_command_at_world_position(event_position, event.button_index)
```

**After:**

```gdscript
func _read_and_queue_command(event):
	if event is InputEventKey:
		_handle_command_key(event, false)
	elif event is InputEventMouseButton and event.pressed:
		# Presses only. Without this check, letting go of the button gives the order again.
		var event_position = camera.screen_to_world(event.position)
		_queue_command_at_world_position(event_position, event.button_index)
```

Nothing relies on the release. Left-click releases only matter for box selection, which is handled earlier in `_unhandled_input()`.

This is worth its own commit, since it's a bug fix that stands on its own.

## Step 2: new script, `src/player/CommandMarker.gd`

```gdscript
extends Node2D

class_name CommandMarker

# A small X that pops open and shut where the player gave an order on the ground.
# Orders on a unit flash that unit instead (Unit.flash_command_target).
# This node stays at the map origin and draws at a world position, like SelectDraw.

# Same green as the mouse cursor.
const COLOR := MouseCursor.DEFAULT_COLOR
const OUTLINE_COLOR := Color.BLACK
# The animation: how far each arm reaches from the centre, in pixels, frame by frame.
# 0 is a single point.
const ARM_LENGTHS := [0, 2, 4, 5, 5, 5, 4, 2, 0]
const FRAME_DURATION := 0.04

var _marker_position := Vector2.ZERO
var _elapsed := 0.0

func _ready() -> void:
	_finish()

# Plays the marker at a world position. If it's already playing, it restarts there.
func show_at(world_position: Vector2) -> void:
	# Whole pixels, so the X stays crisp.
	_marker_position = world_position.floor()
	_elapsed = 0.0
	visible = true
	set_process(true)
	queue_redraw()

func _process(delta: float) -> void:
	_elapsed += delta
	if _current_frame() >= ARM_LENGTHS.size():
		_finish()
		return
	queue_redraw()

func _finish() -> void:
	visible = false
	set_process(false)

func _current_frame() -> int:
	return int(_elapsed / FRAME_DURATION)

func _draw() -> void:
	var frame := _current_frame()
	if frame >= ARM_LENGTHS.size():
		return
	var arm: int = ARM_LENGTHS[frame]

	# Zoomed in, the X scales with the map. Zoomed out, it keeps its size on screen,
	# otherwise it would shrink to a couple of pixels.
	var camera_zoom := get_canvas_transform().get_scale().x
	var draw_scale := maxf(1.0, 1.0 / camera_zoom)
	draw_set_transform(_marker_position, 0.0, Vector2(draw_scale, draw_scale))

	var pixels: Array[Vector2] = []
	for i in range(-arm, arm + 1):
		pixels.append(Vector2(i, i))
		pixels.append(Vector2(i, -i))

	# All of the outline first, so it never covers the green.
	for pixel in pixels:
		draw_rect(Rect2(pixel - Vector2.ONE, Vector2(3, 3)), OUTLINE_COLOR)
	for pixel in pixels:
		draw_rect(Rect2(pixel, Vector2.ONE), COLOR)
```

How it works:

- `visible` doubles as "is it playing?". `set_process(false)` means it costs nothing between clicks.
- `_draw()` only reruns when `queue_redraw()` is called, so `_process()` asks for one on each frame while the marker plays.
- The outline is a 3x3 black square behind each green pixel. The squares overlap into a clean 1 px border.

## Step 3: add the node to `Player.tscn`

In the editor:

1. Add a child **Node2D** to the `Player` root and name it exactly `CommandMarker`. Put it after `FogOfWar`. **Don't** put it under `CanvasLayer`: that's screen space, and the marker has to stay on its spot on the map when the camera moves.
2. Attach `src/player/CommandMarker.gd`.
3. Inspector → Ordering → **Z Index: 21** (one above the fog).
4. Leave its position at `(0, 0)`.

Loading a game instantiates the same `Player.tscn`, so loaded games get the marker too. There's nothing to save.

## Step 4: trigger it from `CommandIssuer.gd`

`build_click_command()` is where the unit flashes are triggered, and every order with a click location goes through it: left-click, right-click, shift waypoints and the minimap. The marker goes in the same function, so all click feedback stays in one place.

Add this under the `player` line at the top:

```gdscript
@onready var command_marker: CommandMarker = player.get_node("CommandMarker")
```

**Before:**

```gdscript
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
```

**After:**

```gdscript
func build_click_command(command_type: Command.Type, world_position: Vector2, target_unit: Unit) -> Command:
	var timestamp := Time.get_ticks_msec()
	match click_target_type(command_type, target_unit, player.team):
		Command.Type.ATTACK:
			target_unit.flash_command_target(Unit.ATTACK_FLASH_COLOR)
			return Command.new(Command.Type.ATTACK, world_position, timestamp, target_unit.get_path())
		Command.Type.FOLLOW:
			target_unit.flash_command_target(Unit.FOLLOW_FLASH_COLOR)
			return Command.new(Command.Type.FOLLOW, world_position, timestamp, target_unit.get_path())
	# Past this point the order is on the ground. Minimap clicks get here with nothing
	# selected too, and those orders go nowhere, so they don't get a marker.
	if not player.player_selection.is_empty():
		command_marker.show_at(world_position)
	if command_type == Command.Type.NONE:
		command_type = Command.Type.MOVE
	return Command.new(command_type, world_position, timestamp)
```

The marker shows where you **clicked**. With several units selected, each one walks to its own formation spot around that point.

---

## Tests: `tests/integration/test_command_marker.gd`

These cover when the marker shows, and the Step 1 fix. How it looks is for your eyes.

```gdscript
extends "res://tests/helpers/TestGame.gd"

# The marker shows for orders on the ground, and only those.

const GROUND := Vector2(250, 150)   # no unit near here on SingleplayerTestMap

func _input_node() -> PlayerInput:
	return _player().player_input

func _marker() -> CommandMarker:
	return _player().command_issuer.command_marker

func _right_button(pressed: bool) -> InputEventMouseButton:
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_RIGHT
	event.pressed = pressed
	event.position = Vector2(480, 270)
	return event

func test_hidden_until_an_order_is_given():
	_game = await _start_test_game()
	assert_false(_marker().visible)

func test_right_click_on_ground_shows_it_there():
	_game = await _start_test_game()
	_select([_game.get_node("lizardkin")])
	_input_node()._queue_command_at_world_position(GROUND, MOUSE_BUTTON_RIGHT)
	assert_true(_marker().visible)
	assert_eq(_marker()._marker_position, GROUND)

func test_attack_move_on_ground_shows_it():
	_game = await _start_test_game()
	_select([_game.get_node("lizardkin")])
	_input_node().set_pending_command_type(Command.Type.ATTACK_MOVE)
	_input_node()._queue_command_at_world_position(GROUND, MOUSE_BUTTON_LEFT)
	assert_true(_marker().visible)

func test_shift_waypoint_shows_it():
	_game = await _start_test_game()
	_select([_game.get_node("lizardkin")])
	_input_node()._queue_command_at_world_position(GROUND, MOUSE_BUTTON_RIGHT, true)
	assert_true(_marker().visible)

func test_order_on_a_unit_does_not_show_it():
	_game = await _start_test_game()
	_select([_game.get_node("lizardkin")])
	var friend = _game.get_node("lizardkin3")
	_input_node()._queue_command_at_world_position(friend.position, MOUSE_BUTTON_RIGHT)
	assert_eq(_player().command_issuer._outgoing[0].command.type, Command.Type.FOLLOW,
		"precondition: the click landed on the unit")
	assert_false(_marker().visible, "the unit flashes instead")

func test_minimap_click_with_nothing_selected_does_not_show_it():
	_game = await _start_test_game()
	_player().player_selection.clear()
	_input_node().on_minimap_right_clicked(GROUND)
	assert_false(_marker().visible)

func test_it_goes_away_by_itself():
	_game = await _start_test_game()
	_marker().show_at(GROUND)
	assert_true(await wait_until(func(): return not _marker().visible, 2.0))

# Step 1: letting go of the button used to give the order a second time.
func test_one_right_click_gives_one_order():
	_game = await _start_test_game()
	_select([_game.get_node("lizardkin")])
	_input_node()._unhandled_input(_right_button(true))
	_input_node()._unhandled_input(_right_button(false))
	assert_eq(_player().command_issuer._outgoing.size(), 1)
```

Run `test_one_right_click_gives_one_order` **before** you do Step 1. It should fail with 2, which proves the bug is real and the test catches it. (The other tests need Steps 2-4 before they'll run, so add this one to the file first.)

## Check in-game

- [ ] Right-click ground: one X, which doesn't restart when you let go of the button.
- [ ] Attack-Move (A), Move (M) and Patrol (P) on ground: same X.
- [ ] Right-click an enemy, then one of your own units: only the unit's flash, no X.
- [ ] Click rapidly in different spots: the X jumps to each new spot.
- [ ] Shift + several right-clicks: an X per waypoint. Let go of shift **before** the last right-click's button: the units still follow the whole queue.
- [ ] Order units into unexplored (black) fog: the X is visible.
- [ ] Scroll the camera right after clicking: the X stays on its spot on the map.
- [ ] Zoom all the way out, then all the way in: the X is readable at both ends.
- [ ] Look at it on grass and on the bridge. The black outline should carry it on both.
- [ ] Multiplayer, two windows: you don't see the other player's X.

## Tuning

Everything is at the top of `CommandMarker.gd`:

- **Too fast or slow:** `FRAME_DURATION`. At 0.03 it takes 0.27 s, at 0.05 it takes 0.45 s.
- **Hidden by the mouse cursor:** the arrow's tip sits on the click point, so the arrow covers part of the X's lower-right. If that's a problem, raise the peak, for example `[0, 3, 5, 7, 7, 7, 5, 3, 0]`.
- **Longer hold at full size:** add more `5`s in the middle.

## Parked

- **A blip on the minimap** for orders given there, since the world marker may be off screen. The minimap redraws every 0.15 s, so a 0.36 s animation would look choppy. It needs its own simpler version, such as a green square for half a second.
- **Red marker for Attack-Move.** It would be easy to add: give `show_at()` a colour parameter. But then the cursor should turn red over ground too, so the two agree.
- **A sound on order.** That belongs with the Phase 10 audio work, and `build_click_command()` is the place for it.
