# Command Class Refactor — Progress Review

**Status:** Steps 1–6 substantially done, Steps 7–8 started but incomplete, Step 9 and Save/Load not started.
**Reference:** `refactor_command_class.md` in this same folder.
**Branch:** `command_class_refactor`, HEAD at `210b388`.

This reviews the diff against `main` (`Command.gd`, `Player.gd`, `UnitStateMachine.gd`) and explains why shift commands don't work and where the "commands firing twice" feeling is coming from. Both turned out to be real bugs, not input jitter.

---

## TL;DR

- **Shift commands do nothing** because `UnitStateMachine.process_command()` still has the *old* recursive `while / await Signal` implementation from before the refactor. It was never replaced with the queue-based version described in Steps 7–8. The recursion never actually calls `_execute_command()` on any individual command — it just cascades into itself and stalls. This is the main fix needed.
- **The "double" feeling** is a real bug, not a sensitive mouse: `_queue_shift_command()` never clears `shift_command_queue`, so the same array (passed by reference) keeps accumulating across shift sessions and gets appended into `command_list` more than once. On top of that, `issue_units_command()` hands the *same* array object to every selected unit's state machine instead of a copy, so units sharing a shift order steal commands from each other's queue and stack position offsets cumulatively.
- Save/load is confirmed still broken (you already flagged this) — `SaveLoadManager.gd` and `Unit.gd` reference state-machine fields that don't exist anymore. Details at the bottom in case it's useful when you get to it.

---

## 1. Why shift commands don't work

### The mismatch

Two different halves of this refactor grew apart:

- `Player.gd` (Steps 2–6) was rewritten to build **one `Command` at a time** and, for shift, collect them into `shift_command_queue`, then hand the whole batch to `issue_units_command()`.
- `UnitStateMachine.gd`'s `process_command()` (Steps 7–8) was **not** rewritten to match. It still expects to receive the entire shift batch in one call and manage iteration + waiting itself — the pre-refactor design — just with `Command` objects swapped in for the old string arrays.

Current code, `UnitStateMachine.gd:52-81`:

```gdscript
func process_command(issued_command, is_shift_command: bool, processing_shift_command: bool = false):
	if state != states.dying:
		if is_shift_command:
			if not processing_shift_command:
				command_queue = issued_command
			while command_queue.size() != 0:
				var individual_command = command_queue.pop_front()
				process_command(individual_command, true, true)
				await Signal(self, "command_completed")
		else:
			_execute_command(issued_command)
```

### Walking through what actually happens

Say a shift batch of `[A, B, C]` arrives (`is_shift_command = true`, `processing_shift_command = false`):

1. `command_queue = [A, B, C]`.
2. Loop pops `A` → `command_queue = [B, C]` → calls `process_command(A, true, true)`.
3. That recursive call passes `is_shift_command = true` again, so it goes right back into the `if is_shift_command:` branch — **`individual_command` (`A`) is never passed to `_execute_command()`**. It just looks at the (shared) `command_queue`, which now has `[B, C]`, and pops `B`, calling `process_command(B, true, true)`.
4. This keeps cascading synchronously (none of these nested calls have hit `await` yet) until `command_queue` is empty. The innermost call finds an empty queue, skips the loop, and returns.
5. Control unwinds back up through each stack frame. Each frame, having returned from its inner call, now hits its own `await Signal(self, "command_completed")` line — so you end up with **three separate coroutines all suspended waiting on the same signal**.

The result: **none** of `A`, `B`, or `C` were ever passed to `_execute_command()`. Nothing sets a movement target, nothing changes state. Since the unit never starts moving, `_get_transition()` never reaches the "arrived at destination" branch that emits `command_completed` — so the suspended coroutines wait forever. The unit just... does nothing. This matches exactly what you're seeing.

(Contrast with non-shift commands: those skip straight to `_execute_command(issued_command)` and work fine — which is why regular right-click move/attack-move/patrol/hold/stop still work for you and only shift breaks.)

### The fix

Rewrite `process_command()` per the doc's Step 7/8 design — it should take **one `Command`, not a batch**, and there should be no `await` left in it at all:

```gdscript
func process_command(command: Command, is_shift: bool) -> void:
	if state == states.dying:
		return
	if not is_shift:
		command_queue.clear()
		_execute_command(command)
	else:
		command_queue.append(command)
		if active_command == null:
			_execute_command(command_queue.pop_front())
```

This requires adding `var active_command: Command = null` (currently missing entirely — see §3.3), and `_execute_command()` should set it:

```gdscript
func _execute_command(command: Command) -> void:
	active_command = command
	match command.type:
		...
```

`_on_command_completed()` should clear `active_command` when the queue drains (it currently doesn't — see the commented-out `#pass` branch at `UnitStateMachine.gd:110-113`):

```gdscript
func _on_command_completed():
	if state == states.dying:
		command_queue.clear()
		active_command = null
		return
	if command_queue.size() > 0:
		_execute_command(command_queue.pop_front())
	else:
		active_command = null
```

**On the `Player.gd` side**, `issue_units_command()` needs to change how it calls into the state machine for shift commands. Right now (`Player.gd:339-341, 361`) it hands the *entire* array to a single `process_command()` call:

```gdscript
for command in issued_command:
	if command.position != null:
		command.position += position_modifier[unit_index]
...
unit.state_machine.process_command(issued_command, is_shift_command)
```

Per Step 6, this should loop and call `process_command()` **once per command**:

```gdscript
if is_shift_command:
	for command in issued_command:
		if command.position != Vector2.ZERO:
			command.position += position_modifier[unit_index]
		if is_instance_valid(unit):
			unit.state_machine.process_command(command, true)
else:
	if issued_command.position != Vector2.ZERO:
		issued_command.position += position_modifier[unit_index]
	if is_instance_valid(unit):
		unit.state_machine.process_command(issued_command, false)
```

(Note the `!= Vector2.ZERO` check instead of `!= null` — dictionaries always have a `position` key now, so the old null-check no longer does anything; see §3.2 for why this matters for HOLD/STOP.)

---

## 2. Why commands seem to register twice

> **Update:** a follow-up pass turned up a more direct, more frequent cause of this than the aliasing bugs below — see §7.1. The aliasing bugs here are still real and still worth fixing, but §7.1 is probably what you're actually seeing day to day.

This isn't mouse jitter — there are two real aliasing bugs, both stemming from GDScript arrays/dictionaries being reference types.

### 2a. `shift_command_queue` is never cleared

`Player.gd:249-263`:

```gdscript
func _queue_shift_command():
	previous_mouse_location = null
	select_draw.clear_canvas()
	command_list.append({"command": shift_command_queue, "is_shift": true})
	command_name_list.clear()
	command_position_list.clear()
```

`shift_command_queue` itself is appended **by reference**, and it's never cleared or reset afterward (the doc's Step 4 explicitly calls for this: *"Clear `shift_command_queue` and reset `pending_command_type`"* — it got dropped). `command_name_list` / `command_position_list` are cleared instead, but those are the old vestigial fields that nothing populates anymore — clearing them does nothing.

Concretely: if you queue a shift move, release shift, then immediately start a second shift sequence, the new commands get appended into the *same array object* that's already sitting inside `command_list` from the first batch. That first `command_list` entry silently grows to include the second batch's commands too, and then the second `_queue_shift_command()` call appends *another* reference to that same now-larger array. You end up with two `command_list` entries pointing at the same array, so the same commands can get processed more than once, and a batch can end up containing more commands than you actually issued in that shift session.

**Fix:** duplicate before appending, and reset:

```gdscript
command_list.append({"command": shift_command_queue.duplicate(true), "is_shift": true})
shift_command_queue.clear()
pending_command_type = Command.Type.NONE
```

### 2b. Selected units share one `command_queue` array

`Player.gd:334-361`, inside `issue_units_command()`:

```gdscript
if is_shift_command:
	for command in issued_command:
		if command.position != null:
			command.position += position_modifier[unit_index]
...
	unit.state_machine.process_command(issued_command, is_shift_command)
```

`issued_command` (the shift array) is the same object for every iteration of `for unit in selected:`. It gets handed directly to each unit's state machine, which (today) does `command_queue = issued_command` — a reference assignment, not a copy. With more than one unit selected, every selected unit's `command_queue` ends up pointing at the *exact same array*. One unit popping a command via `pop_front()` removes it for all of them, and the position offset loop mutates each dictionary's `position` in place *cumulatively* across units (unit 0's offset gets applied, then unit 1's offset gets added on top of that same dictionary, etc.), so units drift further off from their intended formation position the more of them are selected.

**Fix:** deep-copy before handing off to each unit, matching the commented-out intent already in the code (`Player.gd:347-348`, `#command_type = command_type.duplicate()`):

```gdscript
for command in issued_command:
	var command_copy = command.duplicate()
	if command_copy.position != Vector2.ZERO:
		command_copy.position += position_modifier[unit_index]
	if is_instance_valid(unit):
		unit.state_machine.process_command(command_copy, true)
```

Once §1's fix lands (queue built up via repeated `process_command()` calls with `command_queue.append(command)`), this stops being an aliasing problem by construction, since each unit gets its own dictionary and its own `command_queue` array — but it's worth fixing the duplication explicitly rather than relying on that as the only guard, in case `issue_units_command` is ever called with the same source array twice.

---

## 3. Smaller issues worth cleaning up while you're in here

### 3.1 `_unhandled_input` double-dispatches on the shift-release event

`Player.gd:102-112`:

```gdscript
if selected != [] and Input.is_action_pressed("shift"):
	_read_shift_command(event)

if selected != [] and Input.is_action_just_released("shift"):
	_queue_shift_command()

if selected != [] and event is not InputEventMouseMotion and not Input.is_action_pressed("shift"):
	_read_and_queue_command(event)
```

On the exact input event where shift is released, `Input.is_action_pressed("shift")` is already `false`, so the third condition is also true for that same event — both `_queue_shift_command()` *and* `_read_and_queue_command(event)` fire for it. Right now this happens to be harmless because the event in question is the Shift key's key-up, which doesn't match any `KEY_A/P/H/S` or mouse-button case inside `_read_and_queue_command`. But it's fragile — worth an explicit `elif` or an early `return` after `_queue_shift_command()` so a future change (e.g. handling other modifier keys) doesn't turn this into a real double-fire.

### 3.2 `_on_MovementCommandTimer_timeout()` still checks the wrong (dead) field

`UnitStateMachine.gd:222-235`:

```gdscript
if command_type_list.size() != 0:
	command_completed.emit()
else:
	_set_state(states.idle)
	...
```

`command_type_list` (declared at line 12) is never appended to anywhere — it's a leftover from an earlier naming pass and is always empty. Per the doc's Step 8, this should check `command_queue.size() != 0`. As written, a stuck/blocked unit with a pending shift queue will always take the `else` branch, go idle, and silently drop the rest of its queued shift commands instead of advancing to the next one.

### 3.3 `active_command` doesn't exist yet

Referenced above in §1 — `UnitStateMachine.gd` has no `active_command` variable at all right now (only a commented-out reference at line 112). It's needed both for the corrected `process_command()` (to know "is something currently running, or should I execute immediately") and eventually for save/load (`SaveLoadManager` is supposed to serialize it per the doc).

### 3.4 `Command.from_dict()` is missing `static`

`src/globals/Command.gd:31`:

```gdscript
func from_dict(data: Dictionary) -> Command:
	return Command.new(data.type, data.position, data.timestamp)
```

The doc's Step 1 calls for `static func from_dict(...)`. Right now this isn't causing a crash only because nothing calls it yet — `Player.gd` and `UnitStateMachine.gd` both pass raw `Dictionary` objects around and read them with dot-access (`command.position`, `command.type`), which happens to work because GDScript lets you dot-index a `Dictionary` with string keys. The moment something calls `Command.from_dict(...)` as a class-level static call (which the doc's design assumes for `issue_units_command` and for save/load), it'll fail with "cannot call non-static function without instance." Cheap to fix now: add `static`.

Also minor: the file lives at `src/globals/Command.gd`, not `src/commands/Command.gd` as the doc specifies. Functionally fine since `class_name Command` is globally resolvable regardless of path, but flagging in case the `src/globals` folder is meant to stay reserved for singletons/autoloads.

---

## 4. Save/Load (confirmed broken, matches your last commit note)

You already flagged this needs a look — confirming what's going on so it's easy to pick up:

`SaveLoadManager.gd:233-236` and `Unit.gd:99-102` still reference:
- `unit.state_machine.command_modifier` — deleted... well, not deleted yet (Step 9 hasn't happened), but semantically dead since nothing in `Player.gd` sets it anymore.
- `unit.state_machine.command_name_list` / `command_position_list` — **these don't exist on `UnitStateMachine` at all.** The state machine now has `command_type_list` and `command_position_list` (line 12-13 — note `command_type_list`, not `command_name_list`), so `unit.state_machine.command_name_list` will throw `Invalid get index 'command_name_list'` the moment a save is attempted.

This lines up with the doc's "Save/Load Impact" section, which hasn't been started. Once §1–3 land and Step 9's renames happen (`active_command_type`, `active_command`, `command_queue`), the save/load rewrite described there should be mostly mechanical — it's just waiting on the field names to stabilize first, which is probably why you left it for last.

---

## 7. Follow-up findings (second pass)

Went back through `_unhandled_input()` and the `pending_command_type` lifecycle more closely, comparing against the pre-refactor version of `Player.gd` to see what the refactor actually changed. Found the real "double registration" mechanism, plus a few smaller loose ends.

### 7.1 The actual double-registration bug: left-click completions fire through two independent paths

`_unhandled_input()` (`Player.gd:75-93`) has a dedicated block for handling left-click press, added as part of Step 5:

```gdscript
if event.pressed:
	if pending_command_type != Command.Type.NONE:
		var event_position = ...
		command_issued = Command.new(pending_command_type, event_position, Time.get_ticks_msec())
		command_list.append({"command": command_issued.to_dict(), "is_shift": false})
		#pending_command_type = Command.Type.NONE
	if pending_command_type == Command.Type.NONE:
		_deselect_all.rpc()
		_start_box_selection(event)
```

The doc's Step 5 spec for this block explicitly says: *"Create the appropriate command, append to `command_list`, reset `pending_command_type`, **and return** — do NOT deselect and do NOT start box selection."* The "return" part never made it in — there's no early return, and no `elif`/`else` structure preventing the rest of `_unhandled_input()` from continuing to run for this same event.

Later in that same function call, this unconditionally executes for the same event:

```gdscript
if selected != [] and event is not InputEventMouseMotion and not Input.is_action_pressed("shift"):
	_read_and_queue_command(event)
```

`_read_and_queue_command()` has its own `MOUSE_BUTTON_LEFT` case (from Step 3) that does the *exact same check*:

```gdscript
MOUSE_BUTTON_LEFT:
	if pending_command_type != Command.Type.NONE:
		command_issued = Command.new(pending_command_type, event_position, Time.get_ticks_msec())
		command_list.append({"command": command_issued.to_dict(), "is_shift": false})
```

So for a single left-click that completes an attack-move or patrol order (A/P then left-click, non-shift), **two identical commands get appended to `command_list`** — one from each site. This is the concrete mechanism behind "commands register twice." It's specific to left-click command completions, which is why it reads as intermittent rather than a hard, obvious bug — a plain right-click move never hits this path, since right-click isn't special-cased in `_unhandled_input()`.

**Fix:** pick one authority. Cleanest per the doc's own wording: keep the block in `_unhandled_input()`, add the missing reset, and `return` immediately after handling it so execution never reaches `_read_and_queue_command()` for that event:

```gdscript
if event.pressed:
	if pending_command_type != Command.Type.NONE:
		var event_position = (((event.position - camera.midpoint) / camera.zoom) + camera.position)
		command_issued = Command.new(pending_command_type, event_position, Time.get_ticks_msec())
		command_list.append({"command": command_issued.to_dict(), "is_shift": false})
		pending_command_type = Command.Type.NONE
		return
	_deselect_all.rpc()
	_start_box_selection(event)
```

...and then delete the now-redundant `MOUSE_BUTTON_LEFT` case out of `_read_and_queue_command()` entirely — a left click that isn't completing a two-click command needs no command-list entry at all in non-shift mode; it's pure selection.

### 7.2 The same block also fires while shift is held, jumping the shift queue

That `_unhandled_input()` block isn't gated on shift state at all — it runs whether or not shift is currently held. So if the player holds shift and left-clicks to complete a two-click command as part of a shift sequence (e.g., queuing a patrol among other shift-queued orders), **two things happen**: the block above appends an immediate non-shift command straight to `command_list` (which executes on the very next `_physics_process` tick), *and* `_read_shift_command(event)` runs right after (since `selected != [] and Input.is_action_pressed("shift")` is also true for this event) and appends the same command into `shift_command_queue` for later. The completion ends up executing immediately, out of order, in addition to sitting in the queue for a second execution later.

Fixing 7.1 by adding the `return` doesn't fix this one on its own — you'd still be creating a non-shift, immediate command while shift is held. Worth gating that block explicitly: only take the "complete two-click command" branch when `not Input.is_action_pressed("shift")`; when shift *is* held, let `_read_shift_command()` (called further down) be the only thing that handles it.

### 7.3 `pending_command_type` is never actually reset after a left-click completion

Every reset of `pending_command_type` after a **right-click** (or H/S key) correctly happens (`Player.gd:204, 210, 243, 278, 285, 312`). But every reset after a **left-click** completion is either commented out or was never written:

- `_unhandled_input()`, line 89: `#pending_command_type = Command.Type.NONE` — commented out.
- `_read_and_queue_command()`, line 300: `#pending_command_type = Command.Type.NONE` — commented out.
- `_read_shift_command()`, `MOUSE_BUTTON_LEFT` case (~line 228-230) — no reset line at all, not even commented.

Net effect: once you complete an attack-move or patrol via left-click, `pending_command_type` stays armed. Your *next* command — even a plain right-click — gets silently reinterpreted as another attack-move/patrol instead of a move, because the right-click handlers read `pending_command_type` as still-set before they reset it. This is a "sticky mode" bug that would look like: "I pressed A, attacked, then just wanted to move somewhere else, and it attack-moved again instead." Uncomment/add the reset at all three sites.

### 7.4 `pending_command_type` isn't reset on deselect either

The doc calls this out directly as an edge case ("Reset `pending_command_type` anywhere that clears the selection entirely"), and it wasn't done. `_deselect_all()` (`Player.gd:124-131`) has no `pending_command_type` reset. Scenario: press A (arming attack-move), deselect that group without ever completing the command, select a different group of units — the armed attack-move survives and fires on whatever click comes next, against units that were never involved in the original A press.

### 7.5 Position-offset guard checks `!= null` instead of `!= Vector2.ZERO`

`issue_units_command()` (`Player.gd:340, 356`) still has:

```gdscript
if issued_command.position != null:
	issued_command.position += position_modifier[unit_index]
```

Now that commands are always dictionaries with a real `Vector2` under `"position"` (never `null` — HOLD/STOP just use `Vector2.ZERO`), this condition is unconditionally true. Flock-formation offsets get added onto HOLD and STOP commands' positions even though those commands have no real target. It's inert today only because `_execute_command()` never reads `.position` for the HOLD/STOP cases — but it's exactly the inconsistency the doc warns about ("position offset should only be applied when `cmd.position != Vector2.ZERO`"), and it'll bite the moment HOLD/STOP ever start caring about position (e.g. if HOLD later gets a "hold at this exact spot" variant). Cheap to fix now: `!= Vector2.ZERO`.

### 7.6 `_execute_command()` has no `NONE`/default case

Per the doc's edge-case list: a stray `Command.Type.NONE` reaching `_execute_command()`'s `match` statement should fail gracefully or log a warning, not silently no-op. Currently there's no `_`/default branch at all. Low severity (nothing currently constructs a `NONE` command deliberately), but cheap insurance — worth adding as you touch this function for §1's fix anyway.

### 7.7 (Pre-existing, not introduced by this refactor) `_deselect_all()` mutates the array it's iterating

```gdscript
for unit in weakref_selected:
	if unit.get_ref():
		unit.get_ref().deselect()
		selected.erase(unit.get_ref())
		weakref_selected.erase(unit.get_ref())
```

Calling `.erase()` on `weakref_selected` while iterating over `weakref_selected` in the same loop can skip elements (this pattern predates the refactor — it existed before too, just behind the now-removed modifier check, so it's not new, but it's in a method you just touched). Iterate over a copy instead: `for unit in weakref_selected.duplicate():`.

---

## 5. Suggested order of attack

1. Fix `UnitStateMachine.process_command()` + add `active_command` (§1, §3.3) — this is the actual reason shift does nothing.
2. Update `Player.issue_units_command()` to loop + call `process_command()` per-command for shift, with `.duplicate()` (§1, §2b), and fix the `!= null` → `!= Vector2.ZERO` check (§7.5).
3. Consolidate the left-click two-click-completion logic into one place with an early return, fix the shift-gating, and uncomment/add the three missing `pending_command_type` resets (§7.1–§7.4) — this is the actual fix for "double registration."
4. Clear `shift_command_queue` in `_queue_shift_command()` (§2a).
5. Fix the `command_queue` check in `_on_MovementCommandTimer_timeout()` (§3.2), add the `NONE`/default case to `_execute_command()` (§7.6).
6. Add `static` to `Command.from_dict()` (§3.4) — free, no reason not to grab it now.
7. Re-test: single unit shift-queue, multi-unit shift-queue (position drift), attack-move/patrol via left-click followed immediately by a plain right-click move (sticky-mode check), kill-mid-queue.
8. Then Step 9 cleanup (rename `command` → `active_command_type`, delete `CommandModifiers`/`command_modifier`/`command_type_list`/`command_position_list`/`current_command`) and the Save/Load rewrite — both are mechanical once 1-7 are settled, per the doc.

## 6. Definition-of-Done checklist, current state

Pulling from the doc's checklist, here's what's actually true on this branch today:

- [x] `Command.gd` exists with `class_name Command`, `Type` enum, `_init()`, `to_dict()` — (location differs, `from_dict()` missing `static`)
- [x] `pending_command_type` exists on `Player`, initialized to `NONE`
- [x] `Player.command_list` holds dictionaries via `to_dict()`
- [ ] `command_name_list`, `command_position_list`, `unit_command_modifier`, `command_issued` still declared on `Player` (dead, not deleted)
- [x] `_read_and_queue_command()` uses `pending_command_type` / builds `Command` objects
- [x] `_read_shift_command()` / `_queue_shift_command()` use `shift_command_queue` — but queue isn't cleared (§2a)
- [x] `_deselect_all()` is unconditional; gating moved to `_unhandled_input()`
- [ ] `issue_units_command()` still shares arrays/dicts by reference across units, doesn't call `Command.from_dict()`
- [ ] `UnitStateMachine.process_command()` still contains the old `await` coroutine and doesn't take a single `Command` per call
- [x] `_execute_command()` exists and matches on `Command.Type`
- [ ] `CommandModifiers`, `command_modifier`, `command_name_list`/`command_position_list` (old names), `current_command` still present on `UnitStateMachine` (Step 9 not started)
- [ ] `active_command` doesn't exist yet
- [x] `command_queue: Array` exists
- [x] `_on_command_completed()` exists and is connected in `_ready()`, but doesn't clear `active_command` (doesn't exist) and isn't reached correctly yet because of §1
- [ ] Killing a unit mid-shift-queue: can't verify yet, since shift queues don't execute at all
- [ ] Save/load: confirmed broken (§4)
- [x] Non-shift move/attack-move/patrol/hold/stop work in single-player
- [ ] Shift-queued commands: broken (§1)
- [ ] Multiplayer: not reviewed here, worth a pass once shift is fixed since `issue_units_command` changes go over RPC
