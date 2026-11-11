# Shift-Click to Append Units to Selection (2026-09-20)

**Status:** Part 1 (single shift-click append) is applied on `append_shift_selection` (commit 3dcc737). Part 2 (2026-11-08: stray shift lines, shift+drag box append, shift-click to deselect) is applied in ffadb55, but one leftover guard blocks shift+drag. **Part 3 (2026-11-11, below) is not applied yet:** it fixes that, and makes a drag over empty ground keep the selection (Age of Empires style). Part 3 replaces the left-click block of `_unhandled_input()` and `_finalize_box_selection()` from Part 2.

**Original roadmap line:** "Append new units to an existing selection of units — I think we'll have to change Shift Click so that left click alone doesn't issue commands, but rather can append units to selection if it intersects with the unit hit box."
**Phase:** Phase 6, command/input polish.
**Relates to:** `notes/2026-09-20_right-click-attack-target/right_click_attack_target.md`. That feature added `Player._query_unit_at_point()`, now on main (PR #79); this doc reuses it.

**2026-11-02 check against the right-click/Follow merge (PR #79):** `_query_unit_at_point()` now returns `Unit` and skips fogged/dying units, and the attack-move proposal is applied (Attack-Move onto any unit is a direct `ATTACK`). A right-click on a unit with nothing armed is now `ATTACK` (enemy) or `FOLLOW` (own/ally). Updated the references and testing checklist to present tense.

**2026-10-25 check against the components refactor and right-click attack:** nothing here touches targeting or vision, so the components refactor doesn't change this design. Updated: line references, the `_query_unit_at_point()` note (it exists on the branch; the right-click doc proposes retyping it to `Unit` and skipping fogged/dying units), the append RPC (it was missing the `_movement_group_snapshot` reset), and the testing checklist (once the right-click doc's attack-move proposal lands, attack-move onto your own unit becomes an attack; also a few expectations were wrong about what a shift-left-click with nothing armed does today).

---

## Part 2 (2026-11-08): stray shift lines, shift+drag box append, shift-click to deselect

Three requests from testing Part 1 on the branch:

1. With units selected, a shift+left-click on the ground draws a shift line even though nothing gets queued. Only draw lines for commands that actually get queued.
2. Shift+drag a box to add everything inside it to the selection.
3. Shift-click a unit that's already selected to remove it from the selection (toggle instead of append-only).

### Why the stray lines happen

`_read_shift_command()`'s mouse branch (`Player.gd:327-342`) draws the line **first**, then calls `_queue_command_at_world_position()`, and never checks whether anything got queued. A left-click with nothing armed queues nothing (`Player.gd:377`), but the line is already drawn. There are three related problems in that branch:

- **`previous_mouse_location` moves anyway.** `Player.gd:386-387` sets it on every shift+left-click, even when nothing was queued. So after a stray click, the next real waypoint's line starts from the stray spot instead of from the last real waypoint.
- **Button releases are handled like presses.** The branch never checks `event.pressed`, so every shift+right-click runs twice: once on press, once on release. Each run queues a waypoint and draws a line. The release line has zero length so you can't see it, but the shift queue gets two identical waypoints for every right-click. (Plain right-click without shift has the same press+release double-issue in `_read_and_queue_command()`. It's harmless there because the second order just replaces the first with the same thing. I left it alone to keep this change focused.)
- **Any mouse button counts.** Wheel and middle-click events are also `InputEventMouseButton`, so they reach this branch too and can draw a line.

**The fix:** `_queue_command_at_world_position()` returns `true` only when it actually queued a command. `_read_shift_command()` only handles left/right **presses**, and only draws a line when the queue call returns `true`.

### How the selection changes fit together

You don't need a separate append-box function, because `_execute_box_selection()` already **appends**. Normal box-select "replaces" the selection only because `_deselect_all.rpc()` runs on mouse-down first (`Player.gd:87`). So shift-box is the same flow with that deselect skipped. It needs two supporting changes:

- **Dedupe in `_execute_box_selection()`.** If you shift-box over units that are already selected, they'd be added to `selected` a second time. Then `issue_units_command()` would hand them two orders, and `flock_movement()` would count them twice. Adding a `not selected.has(unit)` check fixes that. Normal box-select is unaffected, because `selected` is always empty by then.
- **Finalize on release whether or not shift is held.** Today the release only finalizes inside the `not shift` branch (`Player.gd:80, 89-90`). Without this change, a shift-drag would never finish.

**Click vs. drag is decided on release, not press.** Part 1 checks for a unit on press and appends immediately. That breaks shift-drag: in a clump of units you almost always start the drag on top of one, so you'd toggle that unit instead of getting a box. Instead, **every** shift+left-press with nothing armed starts a box. On release:
- **The mouse moved less than `CLICK_DRAG_THRESHOLD` screen pixels:** it's a click. Toggle the own unit under the cursor if there is one. If you clicked empty ground or an enemy, do nothing.
- **Otherwise:** it's a drag. Append everything in the box.

The threshold is measured in screen pixels (`event.position`), not world units, so it feels the same at every zoom level. The append/replace mode is also fixed at press time (`_selection_is_append`). If you let go of shift partway through a drag, the drag still finishes the way it started.

A side effect: shift+left-click on empty ground with nothing armed now never reaches `_read_shift_command()` at all. That alone removes the most common stray line. The `bool` return is still needed for the case where nothing is selected, and for the wheel/release problems above.

### Code

**New variables** (with the other selection helpers at the top of `Player.gd`):

```gdscript
# Helper variables for Player actions
var selected = []
var weakref_selected = []
var is_selecting = false
var selection_start = Vector2.ZERO
var selection_rectangle = RectangleShape2D.new()
var previous_mouse_location = null
# Shift-selection: whether the current box adds to the selection instead of replacing it,
# and where (in screen pixels) the press happened, to tell a click from a drag on release.
var _selection_is_append = false
var _selection_start_screen = Vector2.ZERO
const CLICK_DRAG_THRESHOLD := 4.0
```

**`_unhandled_input()`:** replace everything from the top of the authority check down to (but not including) the `# If we're in the middle of a selection...` block. That's the current `Player.gd:79-104`: the old non-shift left-click block **and** the Part 1 shift-click block.

```gdscript
func _unhandled_input(event: InputEvent) -> void:
	if $MultiplayerSynchronizer.get_multiplayer_authority() == multiplayer.get_unique_id():
		# Left click: start/finish a box selection, or confirm an armed command.
		if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
			var is_shift_held := Input.is_action_pressed("shift")
			if event.pressed:
				if pending_command_type != Command.Type.NONE:
					# Armed command. Without shift, confirm it right away. With shift, fall
					# through so _read_shift_command() below queues it as a waypoint.
					if not is_shift_held:
						var event_position = (((event.position - camera.midpoint) / camera.zoom) + camera.get_screen_center_position())
						_queue_command_at_world_position(event_position, MOUSE_BUTTON_LEFT)
						return
				else:
					# Nothing armed, so this click starts a selection. Without shift it
					# replaces the current selection; with shift it adds to / toggles it.
					if not is_shift_held:
						_deselect_all.rpc()
					_start_box_selection(event, is_shift_held)
					return
			elif is_selecting:
				# Finish on release whether or not shift is still held.
				_finalize_box_selection(event)
				return

		# If we're in the middle of a selection, make sure our selection rectangle is updated accordingly.
		if is_selecting:
			if event is InputEventMouseMotion:
				var scaled_selection_end = (((event.position - camera.midpoint) / camera.zoom) + camera.get_screen_center_position())
				select_draw.update_selecting_status(selection_start, scaled_selection_end, is_selecting)

		# ...unchanged from here down (shift commands, shift release, non-shift commands, escape)...
```

The new `return`s don't change normal (non-shift) behavior. Before, after a deselect+start or a finalize, the event fell through to `_read_and_queue_command()`, but there it was always a no-op: `selected` was empty on press, and a left-release with nothing armed queues nothing. The escape check is for key events, so mouse-event returns never skip it.

**`_start_box_selection()` / `_finalize_box_selection()`:**

```gdscript
# This might make more sense under the SelectDraw class
func _start_box_selection(event, append: bool = false):
	is_selecting = true
	_selection_is_append = append
	_selection_start_screen = event.position
	# Starting point of the rectangle selection
	selection_start = (((event.position - camera.midpoint) / camera.zoom) + camera.get_screen_center_position())

# This might make more sense under the SelectDraw class
# For multiplayer, we need to do the box selection cordinates and pass them along.
func _finalize_box_selection(event):
	is_selecting = false
	# Ending point of the rectangle selection
	var selection_end = (((event.position - camera.midpoint) / camera.zoom) + camera.get_screen_center_position())
	select_draw.update_selecting_status(selection_start, selection_end, is_selecting)

	# Shift+click (barely moved): toggle the own unit under the cursor, if any.
	# Clicking empty ground or an enemy does nothing.
	if _selection_is_append and event.position.distance_to(_selection_start_screen) < CLICK_DRAG_THRESHOLD:
		var target_unit := _query_unit_at_point(selection_end)
		if target_unit != null and target_unit.valid_commanders.has(player_id):
			_toggle_unit_in_selection.rpc(target_unit.get_path())
		return

	# Resolve locally on the authority only - the rectangle itself never needs to be
	# re-queried by other peers, since physics query order isn't guaranteed to match
	# across independently-simulated physics worlds.
	var unit_paths: Array[NodePath] = _query_units_in_rectangle(selection_end, selection_start)
	_execute_box_selection.rpc(unit_paths)
```

**`_execute_box_selection()`:** add the dedupe check (only the first `if` changes):

```gdscript
@rpc("any_peer", "call_local", "reliable")
func _execute_box_selection(unit_paths: Array[NodePath]):
	for path in unit_paths:
		var unit = get_node_or_null(path)
		# Skip units already selected, so a shift+drag over them doesn't add duplicates.
		if unit != null and not selected.has(unit):
			selected.append(unit)
			weakref_selected.append(weakref(unit))
			if not unit.state_machine.unit_died.is_connected(_on_unit_died):
				unit.state_machine.unit_died.connect(_on_unit_died)

	# Once we've selected the units, go through and let them "know" they're selected.
	for unit in selected:
		if unit != null:
			unit.select()
			unit.active_commander = self
	command_card_ui.selection_panel.update_from_selection(selected)
	_movement_group_snapshot = null
```

**Replace `_append_unit_to_selection()` with `_toggle_unit_in_selection()`.** Delete the Part 1 function at `Player.gd:449-464`; nothing else calls it after the `_unhandled_input()` change. Removing a unit does the same per-unit cleanup as `_deselect_all()` and `_on_unit_died()`:

```gdscript
@rpc("any_peer", "call_local", "reliable")
func _toggle_unit_in_selection(unit_path: NodePath) -> void:
	var unit = get_node_or_null(unit_path)
	if unit == null or not is_instance_valid(unit):
		return
	if selected.has(unit):
		# Already selected: remove it. Same per-unit cleanup as _deselect_all().
		unit.deselect()
		selected.erase(unit)
		if unit.state_machine.unit_died.is_connected(_on_unit_died):
			unit.state_machine.unit_died.disconnect(_on_unit_died)
		for weak_unit in weakref_selected:
			if weak_unit.get_ref() == unit:
				weakref_selected.erase(weak_unit)
				break
	else:
		selected.append(unit)
		weakref_selected.append(weakref(unit))
		if not unit.state_machine.unit_died.is_connected(_on_unit_died):
			unit.state_machine.unit_died.connect(_on_unit_died)
		unit.select()
		unit.active_commander = self
	command_card_ui.selection_panel.update_from_selection(selected)
	# Selection changed, so the next order needs a fresh movement group (see get_movement_group()).
	_movement_group_snapshot = null
```

**`_read_shift_command()`:** replace the mouse branch (`Player.gd:327-342`). The keyboard branch above it doesn't change.

```gdscript
	elif event is InputEventMouseButton and event.pressed \
			and (event.button_index == MOUSE_BUTTON_LEFT or event.button_index == MOUSE_BUTTON_RIGHT):
		# Only left/right presses can queue a command. Releases, the wheel and middle-click
		# never do, so they must not draw lines either.
		var event_position = (((event.position - camera.midpoint) / camera.zoom) + camera.get_screen_center_position())
		# Remember where this segment starts before queuing, since queuing moves
		# previous_mouse_location to event_position.
		var line_start = previous_mouse_location
		if not _queue_command_at_world_position(event_position, event.button_index, true):
			return
		if line_start == null:
			for unit in selected:
				if is_instance_valid(unit):
					select_draw.queue_shift_line(unit.position, event_position)
		else:
			select_draw.queue_shift_line(line_start, event_position)
		select_draw.draw_shift_lines()
```

(The `is_instance_valid` check takes care of the old "unit previously died" TODO in that loop. `draw_shift_lines()` also moves out of the loop. It only sets a flag and calls `queue_redraw()`, so calling it once per unit was wasted work.)

**`_queue_command_at_world_position()`:** return whether something was queued. `previous_mouse_location` now only moves when a waypoint was actually queued. The other callers (minimap, non-shift clicks) can ignore the return value.

```gdscript
# Returns true if a command was actually queued. A left-click with nothing armed isn't a
# command (it's selection's job), so it returns false.
func _queue_command_at_world_position(world_position: Vector2, button_index: int, is_shift_command: bool = false, can_target_units: bool = true) -> bool:
	match button_index:
		MOUSE_BUTTON_LEFT:
			if pending_command_type == Command.Type.NONE:
				return false
			command_issued = _build_click_command(pending_command_type, world_position, can_target_units)
			if is_shift_command:
				shift_command_queue.append(command_issued.to_dict())
				previous_mouse_location = world_position
			else:
				command_list.append({"command": command_issued.to_dict(), "is_shift": false})
			# Reset pending command type for future commands
			_set_pending_command_type(Command.Type.NONE)
			return true
		MOUSE_BUTTON_RIGHT:
			command_issued = _build_click_command(pending_command_type, world_position, can_target_units)
			if is_shift_command:
				shift_command_queue.append(command_issued.to_dict())
				previous_mouse_location = world_position
			else:
				command_list.append({"command": command_issued.to_dict(), "is_shift": false})
			# Reset pending command type for future commands
			_set_pending_command_type(Command.Type.NONE)
			return true
	return false
```

### Known edge cases (cosmetic, not fixed here)

- **Lines disappear during a shift-drag.** `SelectDraw._draw()` sets `draw_straight_line = false` after drawing the lines once (`SelectDraw.gd:21`). Any later redraw then skips them, and the box-selection rectangle redraws on every mouse move. So if you queue some shift waypoints and then shift-drag a box before letting go of shift, the waypoint lines vanish. The queued commands are still there. To fix it, keep the lines while `straight_line_coordinates` is non-empty (`clear_canvas()` already empties it) instead of using the one-shot flag. Only worth doing if it bothers you in play.
- **Changing the selection while waypoints are queued.** If you queue waypoints and then shift-click/shift-box to change the selection before letting go of shift, the whole queue goes to the **new** selection on release. Units you added get the orders even though no lines were drawn from them. That's consistent: the queue always goes to whatever is selected when shift is released.

---

## Part 3 (2026-11-11): shift+drag box blocked, Age of Empires drag-on-empty

Two findings from testing Part 2 on the branch (commit ffadb55):

1. **Bug:** shift+drag doesn't draw a box at all. A plain drag works, and shift+click on a unit works.
2. **Request:** keep the Age of Empires rule that clicking empty ground deselects everything, but make a **drag** box that catches none of your units keep the current selection. That's also what AoE does.

### Why shift+drag is blocked

When Part 2 was applied, the outer left-click guard in `_unhandled_input()` (`Player.gd:86`) kept its old `and not Input.is_action_pressed("shift")`. With shift held the whole selection block is skipped, so every `is_shift_held` branch inside it is unreachable. Then:

- **Shift+click on a unit** still works, but only because the old Part 1 shift+click block (`Player.gd:113-125`) was also left in and catches it.
- **Shift+drag** misses that block and falls into `_read_shift_command()`. With nothing armed, `_queue_command_at_world_position()` returns `false`, so nothing happens and `_start_box_selection()` is never called.

The branch also has the `if is_selecting:` mouse-motion block twice (`Player.gd:108-111` and `127-131`). It's harmless, but it's one copy too many.

### Drag on empty ground keeps the selection

Today a plain press calls `_deselect_all.rpc()` straight away, before anyone knows whether it's a click or a drag. The fix waits until release to decide. `_finalize_box_selection()` already measures click vs. drag with `CLICK_DRAG_THRESHOLD`. On release, for a non-shift selection:

- **Click** (barely moved): always deselect, then select whatever the tiny box caught. Clicking a unit selects only that unit, and clicking empty ground clears the selection.
- **Drag** that caught at least one of your units: deselect, then select them.
- **Drag** that caught none of your units: do nothing, and the current selection stays.

`_deselect_all` and `_execute_box_selection` are both reliable RPCs on the same node, so every peer runs them in that order.

### Code

**1. `_unhandled_input()`:** replace everything from the `# Left click functionality` comment down to the end of the **second** `if is_selecting:` motion block with the code below. This removes the shift guard, the deselect-on-press, the old Part 1 shift+click block and the duplicate motion block. `_finalize_box_selection()` already handles toggling on a shift+click. Leave the `# Handle Shift Logic here` section below it unchanged.

```gdscript
		# Left click functionality - start/finish a selection, or confirm an armed command.
		if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
			var is_shift_held := Input.is_action_pressed("shift")
			if event.pressed:
				if pending_command_type != Command.Type.NONE:
					# Armed command. Without shift, confirm it right away. With shift, fall
					# through so _read_shift_command() below queues it as a waypoint.
					if not is_shift_held:
						var event_position = (((event.position - camera.midpoint) / camera.zoom) + camera.get_screen_center_position())
						_queue_command_at_world_position(event_position, MOUSE_BUTTON_LEFT)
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
				var scaled_selection_end = (((event.position - camera.midpoint) / camera.zoom) + camera.get_screen_center_position())
				select_draw.update_selecting_status(selection_start, scaled_selection_end, is_selecting)
```

**2. `_finalize_box_selection()`:** full replacement.

```gdscript
# This might make more sense under the SelectDraw class
# For multiplayer, we need to do the box selection cordinates and pass them along.
func _finalize_box_selection(event):
	is_selecting = false
	# Ending point of the rectangle selection
	var selection_end = (((event.position - camera.midpoint) / camera.zoom) + camera.get_screen_center_position())
	select_draw.update_selecting_status(selection_start, selection_end, is_selecting)

	var is_click: bool = event.position.distance_to(_selection_start_screen) < CLICK_DRAG_THRESHOLD

	# Shift+click (barely moved): toggle the own unit under the cursor, if any.
	# Clicking empty ground or an enemy does nothing.
	if _selection_is_append and is_click:
		var target_unit := _query_unit_at_point(selection_end)
		if target_unit != null and target_unit.valid_commanders.has(player_id):
			_toggle_unit_in_selection.rpc(target_unit.get_path())
		return

	# Resolve locally on the authority only - the rectangle itself never needs to be
	# re-queried by other peers, since physics query order isn't guaranteed to match
	# across independently-simulated physics worlds.
	var unit_paths: Array[NodePath] = _query_units_in_rectangle(selection_end, selection_start)

	if not _selection_is_append:
		# Age of Empires style: a plain click always replaces the selection (so clicking
		# empty ground clears it), but a drag that catches none of your units keeps it.
		if unit_paths.is_empty() and not is_click:
			return
		_deselect_all.rpc()
	_execute_box_selection.rpc(unit_paths)
```

### Behavior after Part 3 (nothing armed)

| Input | Result |
|---|---|
| Click on a unit | Selects only that unit |
| Click on empty ground | Deselects everything |
| Drag over your units | Replaces the selection |
| Drag over empty ground (or only enemies) | **Keeps** the current selection |
| Shift+click on your own unit | Adds or removes it |
| Shift+click on empty ground or an enemy | Nothing |
| Shift+drag | Adds the boxed units, skipping ones already selected |

### Side effects worth knowing

- **The selection stays highlighted during a drag.** A plain press no longer clears it, so the old selection stays highlighted until you release. AoE does the same.
- **Mouse release no longer reaches `_read_and_queue_command()`.** The release branch now `return`s, while before Part 3 a non-shift release with units selected fell through to it. Nothing in there acts on a left release, so this should be a no-op. Check it if a left-release-driven command is ever added.
- **Letting go of shift mid-drag** still adds to the selection, because the mode is fixed on press (same as Part 2). The shift key release also runs `_queue_shift_command()`. With an empty queue that sends an empty command list, which `issue_units_command()` loops over harmlessly.

### Testing checklist (Part 3 additions)

The Part 1 and Part 2 checklists below still apply, with these additions:

- Shift+drag a box with units selected → a box is drawn and the boxed units are added. This is the bug fix.
- Shift+click a selected unit → it's removed. Shift+click it again → it's added back. This confirms the old Part 1 block is gone and toggling now goes through `_finalize_box_selection()`.
- Select units, then **drag** a box over empty ground → the selection is kept.
- Select units, then drag a box over only enemy units → the selection is kept, because enemies are filtered by `valid_commanders` so the box caught none of yours.
- Select units, then **click** empty ground → everything is deselected.
- Select units, then click a different single unit → only that unit is selected.
- Select units, drag a box over other units → only the new units are selected.
- Press on empty ground, drag less than 4 px, release → treated as a click, so everything is deselected.
- Arm Move, click ground → the move is confirmed and the selection is unchanged (the armed path never starts a box).
- Arm Patrol, shift+click ground → a patrol waypoint is queued, not a selection.
- Shift+right-click a few waypoints, then shift+drag a box before letting go of shift → the box works. The waypoint lines may vanish, which is the known cosmetic issue in Part 2.
- Multiplayer (host + client): on the client, drag over empty ground (selection kept), click empty ground (cleared) and shift+drag → the host sees the same selection each time.

---

# Part 1 (2026-09-20, applied in 3dcc737): original single-click design

This is kept for context. Part 2 above replaces this section's `_unhandled_input()` block and `_append_unit_to_selection()`.

## What Shift currently means, and the conflict

Today, Shift is a single, unconditional modifier in `Player._unhandled_input()` (`Player.gd:77-118`): whenever `Input.is_action_pressed("shift")` is true and something's selected, **every** input event — mouse or keyboard — routes into `_read_shift_command()`, whose entire job is queuing commands (drawing the little path-preview lines, appending to `shift_command_queue`). There's no path anywhere today where holding Shift and clicking means "select," only "queue."

That's exactly the conflict the roadmap line is calling out: the desired new meaning ("shift-click a unit to add it to my selection") only makes sense for a **left**-click that **lands on a unit's hitbox** — everything else Shift already does (queuing a move/attack-move/patrol waypoint on empty ground, shift-queuing with the keyboard hotkeys, shift-right-click) needs to keep working exactly as it does now.

---

## Design

**Only intercept the narrowest case that actually needs to change:** a Shift+left-click, on press, while nothing's explicitly armed (`pending_command_type == Command.Type.NONE`). That last condition isn't arbitrary — it's the exact same precondition normal (non-shift) left-click selection already requires before it'll start a box-selection (`Player.gd:80,83`: a click with a command armed always confirms that command, shift or not). Piggybacking on that existing boundary means:

- If a command is armed and you shift-click anywhere → unchanged, still goes through `_queue_command_at_world_position()` exactly as today. Note that a click on *any* unit (yours included) with Attack-Move armed is a direct `ATTACK` on it (`Player.gd:412, 426`). That's intended, and it's another reason this interception must stay behind the `pending_command_type == NONE` guard.
- If nothing's armed and your click **doesn't** land on a unit you own → falls through untouched to the existing `_read_shift_command()` path below it. Empty-ground shift-clicks, shift-clicks on enemies, shift+right-click, shift+keyboard hotkeys: all completely unaffected.
- If nothing's armed and your click **does** land on a unit you own → append it to the selection instead, and stop (don't also let it fall into the command-queue path).

This means it's a small, additive interception near the top of `_unhandled_input()`, not a restructuring of the existing shift-command dispatch:

```gdscript
# Player.gd

func _unhandled_input(event: InputEvent) -> void:
	if $MultiplayerSynchronizer.get_multiplayer_authority() == multiplayer.get_unique_id():
		# Left click functionality - select units if none selected.
		if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and not Input.is_action_pressed("shift"):
			if event.pressed:
				# Deselect everything before we issue a new move order.
				if pending_command_type != Command.Type.NONE:
					var event_position = (((event.position - camera.midpoint) / camera.zoom) + camera.get_screen_center_position())
					_queue_command_at_world_position(event_position, MOUSE_BUTTON_LEFT)
					return
				_deselect_all.rpc()
				_start_box_selection(event)
			elif is_selecting:
				_finalize_box_selection(event)

		# Shift+left-click directly on a unit's hitbox appends it to the current selection
		# instead of being swallowed by the shift-command dispatch below. Only applies with
		# nothing explicitly armed - matches the same precondition normal left-click
		# selection already requires (Player.gd:83 above), so an armed command's behavior
		# under shift is completely untouched. A shift+click that misses every unit (empty
		# ground, an enemy) is deliberately left alone here and falls through unchanged.
		if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed \
				and Input.is_action_pressed("shift") and pending_command_type == Command.Type.NONE:
			var world_position = (((event.position - camera.midpoint) / camera.zoom) + camera.get_screen_center_position())
			var target_unit := _query_unit_at_point(world_position)
			if target_unit != null and target_unit.valid_commanders.has(player_id):
				_append_unit_to_selection.rpc(target_unit.get_path())
				return

		# If we're in the middle of a selection, make sure our selection rectangle is updated accordingly.
		if is_selecting:
			if event is InputEventMouseMotion:
				var scaled_selection_end = (((event.position - camera.midpoint) / camera.zoom) + camera.get_screen_center_position())
				select_draw.update_selecting_status(selection_start, scaled_selection_end, is_selecting)

		# Handle Shift Logic here. When we first press shift, collect commands.
		if selected != [] and Input.is_action_pressed("shift"):
			_read_shift_command(event)

		# ...unchanged from here down (shift-release, non-shift command reading, escape)...
```

Note the check uses `target_unit.valid_commanders.has(player_id)` — the same "can I actually command this unit" test box-selection already uses (`Player.gd:201`), not the `unit_owner.team != team` test the right-click-attack design uses. That's deliberate, not an inconsistency between the two docs: selecting is a command-authority question ("is this unit mine to select"), attacking is a team question ("is this unit an enemy") — the codebase already draws exactly this distinction elsewhere (`FogOfWar` uses team for friend/foe, box-selection uses `valid_commanders` for "can I select it"), and each feature here is using the one that actually matches what it's deciding.

### The append RPC

Mirrors `_execute_box_selection()`'s per-unit bookkeeping (`Player.gd:222-238`) — connect the death-pruning signal, call `select()`, set `active_commander`, refresh the command-card's selection panel, and drop the cached movement group — just for one unit instead of a list, and skipping any unit that's already selected (append, not toggle):

```gdscript
# Player.gd

@rpc("any_peer", "call_local", "reliable")
func _append_unit_to_selection(unit_path: NodePath) -> void:
	var unit = get_node_or_null(unit_path)
	if unit == null or not is_instance_valid(unit):
		return
	if selected.has(unit):
		return
	selected.append(unit)
	weakref_selected.append(weakref(unit))
	if not unit.state_machine.unit_died.is_connected(_on_unit_died):
		unit.state_machine.unit_died.connect(_on_unit_died)
	unit.select()
	unit.active_commander = self
	command_card_ui.selection_panel.update_from_selection(selected)
	# Selection changed, so the next order needs a fresh movement group (see get_movement_group()).
	_movement_group_snapshot = null
```

Don't skip the `_movement_group_snapshot = null` line. `get_movement_group()` caches the selection the first time an order is given. Without the reset, the appended unit isn't in the cached group, so `_check_for_colliders_reaching_target()` won't treat it as a squad-mate when arriving at a move target.

---

## Scope decisions worth calling out explicitly

**Shift+drag box and toggle-deselect:** these were out of scope for Part 1 and are now designed in Part 2 above.

**Reuses `_query_unit_at_point()` — don't re-derive it.** It's in `Player.gd` on main (`Player.gd:205-220`). It returns `Unit`, so `target_unit.valid_commanders` above works as written. It also skips fogged/dying units, which is correct for selection too, since your own units are never fogged.

---

## Testing checklist

- Select a unit, shift-click a second (different) unit directly → both end up selected.
- Shift-click a unit that's already selected → no change (not removed, not duplicated).
- Shift-click empty ground with units selected and nothing armed → unchanged from today. That means a preview line is drawn but nothing is queued, because a left-click with nothing armed never queues a command.
- Shift-click an enemy unit with nothing armed → not selected; falls through to the existing shift-command path, same as empty ground. This confirms the `valid_commanders` guard is doing its job.
- Arm Patrol, then shift-click a friendly unit → a patrol waypoint is queued at that position; the unit is not appended to the selection. (This is what the `pending_command_type == Command.Type.NONE` guard exists to preserve.)
- Arm Attack-Move, then shift-click a friendly unit → not an append; queues a direct `ATTACK` on that unit.
- Shift-click to append a unit, then right-click to move → the appended unit stops with the group at the destination (tests the `_movement_group_snapshot` reset).
- Shift+right-click, and shift+keyboard hotkeys (M/A/P/H/S while shift held) → completely unaffected, still queue exactly as on main (shift+right-click: a move on ground, `ATTACK` on an enemy, `FOLLOW` on an own/allied unit).

### Part 2 additions (2026-11-08)

The Part 1 items above still apply, with one change: "shift-click a unit that's already selected" now **removes** it from the selection.

- Shift-click an already-selected unit → it's deselected. Its selection circle goes away and the selection panel updates. Right-click to move → that unit doesn't move.
- Shift-click the last selected unit → the selection is empty. Shift-click it again → it's selected again.
- Shift-drag a box over unselected units → they're added and the existing selection is kept.
- Shift-drag a box over a mix of selected and unselected units → the unselected ones are added and nothing is duplicated (the selection panel count is right). Right-click to move → everyone arrives as one group with no stragglers. This checks the dedupe and the `_movement_group_snapshot` reset.
- Start a shift-drag **on top of** one of your units → you get a box, not a toggle of that unit.
- Shift-drag with nothing selected → works like a normal box selection.
- Start a shift-drag, let go of shift partway, then release the mouse → it still adds to the selection (the mode was fixed on press).
- Normal (non-shift) click and drag selection → unchanged. It still replaces the selection, and clicking a single unit still selects only that unit.
- **Stray lines:** with units selected and nothing armed, shift-click empty ground → no line and nothing queued. Shift-click an enemy → same.
- Shift+right-click A, shift-click empty ground (nothing armed), shift+right-click B → the lines go units→A→B. The second segment starts at A, not at the empty-ground click.
- Shift+right-click a few points, release shift → each point is visited once. Before this fix every waypoint was queued twice (press + release); you can confirm by printing `shift_command_queue.size()` in `_queue_shift_command()`.
- Hold shift and scroll the mouse wheel or middle-click with units selected → no lines.
- Arm Patrol, shift-click ground → a patrol waypoint is queued and its line is drawn (armed shift-left still queues).
- Multiplayer (host + client): shift-click toggle and shift-box on the client → the host sees the same selection. Then give an order and both peers move the same units.

