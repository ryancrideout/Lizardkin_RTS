# Diagnosis: Formation Line Bug + Multiplayer Combo Undercounting

Written 2026-07-05, after the state machine / command class / animation controller refactors. Both issues below were reported by the author while playtesting post-refactor and confirmed by reading the current code — neither is caused by the recent refactors, both predate them.

---

## 1. Multi-unit move commands form a line instead of a square

**Confirmed bug.** Root cause is in `Player.gd:275-296`, `issue_units_command()`, specifically the non-shift-command branch:

```gdscript
@rpc("any_peer", "call_local", "reliable")
func issue_units_command(issued_command, position_modifier, is_shift_command: bool = false):
	var unit_index = 0
	for unit in selected:
		if is_shift_command:
			for command in issued_command:
				var command_copy = command.duplicate()
				if command_copy.position != Vector2.ZERO:
					command_copy.position += position_modifier[unit_index]
				if is_instance_valid(unit):
					unit.state_machine.process_command(command_copy, is_shift_command)
		else:
			if issued_command.position != Vector2.ZERO:
				issued_command.position += position_modifier[unit_index]
			if is_instance_valid(unit):
				unit.state_machine.process_command(issued_command, is_shift_command)
		unit_index += 1
```

`issued_command` is a `Dictionary` (built by `Command.to_dict()`). Dictionaries are reference types in GDScript, so the **same object** is reused across every loop iteration in the `else` branch (plain, non-shift move/attack-move/patrol commands). Each unit's offset is added on top of whatever the *previous* unit already changed it to — the offsets accumulate instead of each being applied fresh to the original click position.

The shift-command branch right above doesn't have this problem — it calls `command.duplicate()` per unit, so each offset lands on a clean copy. That's why this only shows up on plain move commands, which matches what you saw.

**The formation offsets themselves are correct.** `Utility.flock_movement()` (`src/globals/Utility.gd`) generates a proper expanding-ring pattern that varies both X and Y — for 8 units it produces `(0,0), (d,0), (-d,0), (0,d), (d,d), (-d,d), (0,-d), (d,-d), (-d,-d)`, i.e. a real square/ring, not a line. The bug is entirely in how those offsets get applied.

I traced the accumulation through for an 8-unit group (`d` = one unit diameter, `P0` = original click point). The dictionary mutation means the position actually sent to each unit is the *running sum* of all offsets applied so far, not the offset itself:

| Unit | Offset from `flock_movement` | Actual accumulated position sent |
|---|---|---|
| 0 | (0,0) | P0 |
| 1 | (d,0) | P0 + (d,0) |
| 2 | (-d,0) | P0 |
| 3 | (0,d) | P0 + (0,d) |
| 4 | (d,d) | P0 + (d,2d) |
| 5 | (-d,d) | P0 + (0,3d) |
| 6 | (0,-d) | P0 + (0,2d) |
| 7 | (d,-d) | P0 + (d,d) |

The X component stays clamped to `0` or `d` (the `+d`/`-d` pairs cancel out almost immediately), while the Y component climbs as high as `3d` before coming back down. That asymmetry is exactly a vertical line/smear rather than a square — matches what you're seeing.

**Fix direction (not applied, per your request — just documenting):** capture the base position once before the loop instead of mutating `issued_command` in place, e.g.:

```gdscript
var base_position = issued_command.position
...
if base_position != Vector2.ZERO:
	var command_copy = issued_command.duplicate()
	command_copy.position = base_position + position_modifier[unit_index]
	unit.state_machine.process_command(command_copy, is_shift_command)
```

**Minor secondary note, not the cause of this bug:** `flock_movement()` appends one extra unused offset (`position_modifier` ends up with `units.size() + 1` entries for `units.size()` units) — harmless leftover, worth trimming whenever this function gets touched.

This is unrelated to any local separation/steering forces — I didn't find a dedicated per-frame flocking/avoidance system between units; the "flocking" here is purely the one-time formation offset computed at command-issue time. So there's no second contributing steering bug — it's all this one dictionary-aliasing issue.

---

## 2. Multiplayer combo undercounts (24 expected, getting ~11-13)

**Confirmed bug, and your instinct about near-simultaneous deaths is exactly right.** The mechanism is a bit different from "the counter misses a death" — it's that **scoring and the combo timer are not networked at all**. Every peer computes score and combo independently from its own local view of the game, with no authority and no sync:

- `GameManager` (`src/globals/GameManager.gd`) and the `ScoreManager` instances it owns (`src/score_manager/ScoreManager.gd`) are plain local nodes — no `MultiplayerSynchronizer`, no RPCs anywhere in the scoring path.
- Death detection happens in `Unit._process()` → `is_alive()` (`src/units/Unit.gd:109-110, 242-254`), which runs **every frame on every peer** with no authority guard:

```gdscript
func is_alive() -> bool:
	if health_component.value <= 0:
		if not is_dying():
			state_machine.set_dying_state.rpc()
			if last_attacker_team != null and bounty_claimed != true:
				GameManager.receive_score_bounty(last_attacker_team, score_bounty)
				bounty_claimed = true
			collision_shape.disabled = true
		return false
	else:
		return true
```

`GameManager.receive_score_bounty()` → `ScoreManager.add_bounty()` (`src/score_manager/ScoreManager.gd:28-34`) is a plain local function call, not an RPC. Each peer restarts its own 10-second `combo_timer` and increments its own local `combo` counter based on *when that peer's own `_process()` loop happened to observe `health_component.value <= 0`* for each unit.

`health_component.value` itself is only kept in sync via the damage RPC (`HealthComponent.gd:9-11`, `@rpc("any_peer", "call_local", "reliable")`), fired from `Unit.deal_damage()`. RPC delivery isn't instantaneous or perfectly ordered across peers — under real network jitter, one peer might observe a batch of 24 deaths within its own `_process()` calls over a slightly longer wall-clock spread than another peer does.

Put together: if any single death's local detection lands more than 10 seconds after the previous one *on that peer's own clock*, `_on_ComboTimer_timeout()` (`ScoreManager.gd:44-48`) fires early, banks a combo bonus, and resets `combo = 0` — splitting one logical 24-kill wave into two smaller combos on that peer's screen. An 11+13 split is consistent with the timer lapsing once, roughly midway through the kill wave.

This is a genuine design gap rather than an off-by-one: the combo/score system was built as if there's a single shared, authoritative counter, but there isn't one — it's fully client-local. It likely reads correctly in singleplayer because there's only one peer and no network delivery variance to speak of, which is presumably why this hasn't come up before now.

**Related, lower-priority note for context:** `HealthComponent.receive_damage` being `@rpc("any_peer", ...)` instead of `@rpc("authority", ...)` is already flagged as open in `notes_multiplayer.md` (item 11) for security/validation reasons. That same lack of authority also means damage — and therefore death timing — isn't resolved in one canonical place, which is the underlying reason each peer's view of "when did unit X die" can drift from every other peer's view. Fixing item 11 alone wouldn't fix the combo split, but the two are the same root shape of problem: nothing about combat resolution is authoritative yet.

**Fix direction (not applied, just documenting):** the combo counter needs to live in exactly one place — most naturally the host — and be pushed to clients via RPC (or read-only from clients), rather than each peer recomputing it from local `_process()` polling. That's a more structural change than the formation bug above, and probably worth scoping as part of (or right alongside) item 11's authority fixes rather than a quick patch.

---

## Summary

| Issue | Root cause | Scope of fix |
|---|---|---|
| Formation forms a line | `issued_command` Dictionary mutated in-place and reused across the unit loop in `Player.gd:292-293`, so offsets accumulate instead of applying fresh | Small — duplicate the command dict per unit like the shift-command branch already does |
| Multiplayer combo undercounts | Score/combo has no multiplayer authority or sync at all; each peer independently times deaths off local `_process()` polling, so the shared 10s combo window can lapse early on any given peer during a fast kill wave | Larger — needs an authoritative (host-side) combo counter synced to clients, not a one-line fix |

Both are pre-existing bugs, not regressions from the state machine / command class / animation controller refactor work.

---

## Addendum (2026-07-05, after the line-fix was applied): formation shows gaps after casualties

**Reported after implementing the fix for issue 1 above.** New symptom: select a group, move them (forms a proper square — issue 1 is fixed), fight, some units die, then select the survivors and move again — the formation now looks like a square with holes in it, "as if invisible units are still filling the missing spots." This is a different, adjacent bug in the *selection* bookkeeping, not a regression of the formation-offset fix.

**Confirmed bug: dead units are never removed from `Player.selected`.**

`selected` (`Player.gd:14`) is a plain `Array` of direct unit node references. When a unit dies, `UnitStateMachine.gd:224` calls `parent.queue_free()` — nothing anywhere removes that unit from `selected` at the moment it dies. The only code that ever prunes `selected` is `_deselect_all()` (`Player.gd:118-127`):

```gdscript
@rpc("any_peer", "call_local", "reliable")
func _deselect_all():
	for unit in weakref_selected.duplicate():
		if unit.get_ref():
			unit.get_ref().deselect()
			selected.erase(unit.get_ref())
			weakref_selected.erase(unit.get_ref())
	pending_command_type = Command.Type.NONE
```

`unit.get_ref()` returns `null` once the `WeakRef`'s target has been freed. For every dead unit, `if unit.get_ref():` is false, so the cleanup block — including the `selected.erase(...)` call — is **skipped**. Dead units are the one case this function is guaranteed to never clean up; the guard that's supposed to protect against dereferencing a freed object also happens to prevent the entry from ever being pruned.

Compounding this, `_execute_box_selection()` (`Player.gd:150-171`) never clears `selected` before appending newly-detected units — it's a straight `selected.append(...)` on top of whatever's already there. So the sequence is:

1. Select a group, move them, fight. Some die. Their stale (freed) references stay in `selected` forever — `_deselect_all()` can never remove them, per above.
2. Re-select the survivors. `_execute_box_selection()` appends the living survivors on top of the still-present dead references. `selected` is now a mix of live units and permanently-stale corpse entries, in whatever order they were originally added.
3. Issue a move command. `Utility.flock_movement(selected, position_modifier)` generates one offset per entry in `selected` — including the dead ones, since `flock_movement()` doesn't validity-check anything except a one-time radius lookup. `issue_units_command()` then walks `selected` in the same order and silently no-ops (`is_instance_valid()` guard) on any dead entry — so that offset slot in the ring goes unclaimed. Living units keep whatever slot they happen to occupy in the array, interleaved with the dead entries, instead of being repacked into a tight formation. Visually: a square with holes exactly where the casualties' bookkeeping entries still sit.

**Supporting evidence this has bitten before:** a self-authored TODO at `Player.gd:200-203`, in the unrelated `_read_shift_command()` code path, already flags the same root cause: *"We need a check to see if the unit is still valid. I ran into an error where the unit previously died."*

**Relationship to already-tracked item 19** (`general_feedback.md`): item 19 is a *different* bug in the same neighborhood — `weakref_selected.erase(unit.get_ref())` compares a dereferenced `Node` against an `Array` of `WeakRef` wrappers and never matches, so `weakref_selected` leaks entries even for units that are deselected normally while still *alive*. This new bug leaks `selected` (and, incidentally, also `weakref_selected`, for the same skipped-block reason) specifically for units that **died** while selected — a distinct failure mode with the same symptom family (stale entries never pruned from the selection arrays). Fixing item 19's erase-target mismatch would not fix this one; both need addressing.

**Fix direction (not applied, just documenting):**

- In `_deselect_all()`, don't gate the erase calls on `unit.get_ref()` being non-null — a dead `WeakRef` should still be removed from both `selected` and `weakref_selected`, it just can't be `.deselect()`'d or have `.get_ref()` called on it beyond the initial check:

```gdscript
for unit in weakref_selected.duplicate():
	var ref = unit.get_ref()
	if ref:
		ref.deselect()
		selected.erase(ref)
	weakref_selected.erase(unit)
	# ^ erase the WeakRef itself, not unit.get_ref() — also fixes item 19's mismatch
```

- Separately, and probably more importantly: dead units shouldn't have to wait for the *next* `_deselect_all()` call to be pruned — a unit dying while currently selected should remove itself from whatever `Player`/`selected` state references it immediately, e.g. by having `Unit.is_alive()` or the dying-state transition notify its `active_commander` (already tracked on the unit, per `Player.gd:177`) to erase itself from `selected`/`weakref_selected` at the moment of death, rather than relying on a future deselect action to clean up. This closes the gap that let `selected` accumulate corpses across multiple select/fight/reselect cycles in the first place.
- This is a good candidate to fold into the unit identity refactor (roadmap item 10) or do standalone beforehand — it doesn't depend on that refactor, but touches the same "how do we track which units are still valid" territory.
