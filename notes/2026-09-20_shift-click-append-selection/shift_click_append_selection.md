# Shift-Click to Append Units to Selection (2026-09-20)

**Status:** Design proposal with full code, not yet applied. Written for the Phase 6 roadmap line: "Append new units to an existing selection of units — I think we'll have to change Shift Click so that left click alone doesn't issue commands, but rather can append units to selection if it intersects with the unit hit box."
**Phase:** Phase 6, command/input polish.
**Relates to:** `notes/2026-09-20_right-click-attack-target/right_click_attack_target.md`. That feature added `Player._query_unit_at_point()`, now on main (PR #79); this doc reuses it.

**2026-11-02 check against the right-click/Follow merge (PR #79):** `_query_unit_at_point()` now returns `Unit` and skips fogged/dying units, and the attack-move proposal is applied (Attack-Move onto any unit is a direct `ATTACK`). A right-click on a unit with nothing armed is now `ATTACK` (enemy) or `FOLLOW` (own/ally). Updated the references and testing checklist to present tense.

**2026-10-25 check against the components refactor and right-click attack:** nothing here touches targeting or vision, so the components refactor doesn't change this design. Updated: line references, the `_query_unit_at_point()` note (it exists on the branch; the right-click doc proposes retyping it to `Unit` and skipping fogged/dying units), the append RPC (it was missing the `_movement_group_snapshot` reset), and the testing checklist (once the right-click doc's attack-move proposal lands, attack-move onto your own unit becomes an attack; also a few expectations were wrong about what a shift-left-click with nothing armed does today).

---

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

**This only handles a single click, not a shift+drag box.** The roadmap phrasing ("if it intersects with the unit hit box") reads as the single-click case specifically, so that's what's speced above. Extending this to "shift+drag a box to append everything inside it to the selection" — the other half of what most RTS players expect from shift-select — is a very close, low-cost follow-on: it would reuse `_query_units_in_rectangle()` and the existing box-selection start/finalize flow completely unchanged, just needs an `_execute_box_selection()` variant (or a bool parameter on the existing one) that appends instead of replacing. Not built here since it's not what was literally asked for, but worth doing in the same sitting if you find yourself wanting it — it's maybe 10 extra lines once the click case above is in and tested.

**This is append-only, not toggle.** Shift-clicking a unit that's already selected today is a no-op (the `if selected.has(unit): return` guard). Some RTS conventions instead *remove* an already-selected unit on a second shift-click. The roadmap line says "append," so that's what's built — flip that one guard into a remove-instead-of-return if you decide you want toggle behavior later; it's a one-line change, not a design change.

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
