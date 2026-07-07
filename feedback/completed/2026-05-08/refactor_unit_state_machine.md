# Refactor: Unit State Machine

**Status:** Mostly complete — two real gaps remain, see status check below  
**Phase:** Do before Phase 5 (crash risks) — ideally after the Command Class refactor  
**Scope:** `src/units/UnitStateMachine.gd` and `src/units/Unit.gd`

---

## Status check (2026-07-05) — verified against current code, on the `unit_state_machine_refactor` branch

Checked every item in the Definition of Done against the current `UnitStateMachine.gd`, `Unit.gd`, and `AnimationController.gd`. Most of this refactor landed correctly. Two items are genuinely still open — both are real, not cosmetic — and are called out in detail below rather than just in the checklist, since one of them explains a commit already on the branch.

**Confirmed done, no action needed:**
- `has_valid_attack_target() -> bool` exists on `Unit.gd:263-270` and checks both `attack_target != null` and `is_instance_valid(attack_target.get_ref())`.
- `Unit.attack_target_within_range()` (`Unit.gd:234-241`) guards via `has_valid_attack_target()` before touching `.get_ref()`.
- `Unit.is_dying()` (`Unit.gd:281-282`) references `state_machine.State.DYING` — functionally identical to the doc's suggested `UnitStateMachine.State.DYING`, just accessed through the instance rather than the class name. Both are valid in GDScript.
- `enum State { IDLE, MOVING, ENGAGING, ATTACKING, DYING }` declared on `UnitStateMachine.gd:5`. `var states = {}` and `_add_state()` are gone entirely.
- No remaining `states.xxx` references anywhere in `UnitStateMachine.gd`, `Unit.gd`, or `AnimationController.gd` — confirmed by grep across all three.
- `_get_transition()` states.engaging: `elif` chain in the correct priority order (null/validity check, then dying check, then in-range check), and the assignment now correctly uses `closest_enemy_within_range()` to match its own condition instead of `closest_enemy()`.
- `_get_transition()` states.attacking: guards with `has_valid_attack_target()` before `.is_dying()`.
- `_state_logic()` states.engaging: guards with `has_valid_attack_target()` before touching `attack_target.get_ref()`.
- `_enter_state()` uses `match` instead of `.has()` list-membership checks.
- `AnimationController._on_state_changed()` was updated for the since-completed Animation Controller refactor's overlap with this one — single-argument signature, matches on `parent.state_machine.State.XXX`, and correctly guards `attack_target.get_ref()` access with `has_valid_attack_target()` in both the engaging and attacking cases.

**Still open — Gap 1: the ENGAGING null guard is incomplete, so the crash risk this refactor targeted isn't actually closed.**

Current code (`UnitStateMachine.gd`, `_get_transition()`, `State.ENGAGING`):

```gdscript
State.ENGAGING:
	if parent.attack_target == null:
		_set_state(State.IDLE)
	elif parent.attack_target.get_ref().is_dying():
		_set_state(State.IDLE)
		parent.attack_target = null
	elif parent.closest_enemy_within_range() != null:
		parent.attack_target = weakref(parent.closest_enemy_within_range())
		_set_state(State.ATTACKING)
```

The `elif` ordering is right, but the first condition only checks `attack_target == null` — not the full two-part check `has_valid_attack_target()` already provides elsewhere in this same file. A `WeakRef` can be non-null while the unit it points to has already been freed (e.g. another unit finished its death animation and called `queue_free()` this frame). When that happens, `attack_target == null` is false — the `WeakRef` object itself still exists — so execution falls through to `elif parent.attack_target.get_ref().is_dying()`. `.get_ref()` on a freed target returns `null`, and calling `.is_dying()` on `null` crashes. This is the exact scenario Issue 1 of this doc was written to prevent, and it isn't prevented here.

**Fix:** swap the first condition for the negation of the existing helper:

```gdscript
State.ENGAGING:
	if not parent.has_valid_attack_target():
		_set_state(State.IDLE)
	elif parent.attack_target.get_ref().is_dying():
		...
```

**Still open — Gap 2: MOVING never got its `elif`, and there's now a commit on the branch documenting a failed first attempt.**

`_get_transition()`, `State.MOVING` is still two independent `if` blocks:

```gdscript
State.MOVING:
	if (active_command_type == Commands.ATTACK_MOVE) or (active_command_type == Commands.PATROL):
		if parent.closest_enemy() != null:
			parent.attack_target = weakref(parent.closest_enemy())
			_set_state(State.ENGAGING)
	if parent.position.distance_to(parent.movement_target) < parent.target_max:
		...
```

This is Issue 2's original "clearest example" double-transition bug, still live: an attack-move/patrol unit that spots an enemy on the same frame it reaches its destination will transition to `ENGAGING` and then immediately to `IDLE` on that same frame, resetting its movement target and firing `command_completed` prematurely.

Commit `7ecde6e` ("Walked back on elif statement as it caused the unit animation to be a bit odd") shows a first attempt at this fix was tried and reverted. Worth recording why it didn't work, so a second attempt doesn't repeat it: that attempt attached `elif` to the *outer* command-type check —

```gdscript
# What was tried and reverted:
if (active_command_type == Commands.ATTACK_MOVE) or (active_command_type == Commands.PATROL):
	if parent.closest_enemy() != null:
		...
		_set_state(states.engaging)
elif parent.position.distance_to(parent.movement_target) < parent.target_max:
	...
```

— which binds `elif` to *"is this unit on an attack-move or patrol order"*, not to *"did this unit actually spot an enemy this frame."* The practical effect: any attack-move or patrol unit skips the destination-reached check on every single frame, whether or not it ever sees an enemy, because the outer condition (command type) is permanently true for the whole order regardless of the nested enemy-check's outcome. Those units would never register reaching a destination or reverse a patrol leg — which reads exactly like "unit animation is a bit odd" during playtesting. Reverting was the correct call.

**Fix:** fold the enemy-check into the same condition as the command-type check with `and`, so `elif` binds to the actual combined outcome rather than just the command type:

```gdscript
State.MOVING:
	if (active_command_type == Commands.ATTACK_MOVE or active_command_type == Commands.PATROL) and parent.closest_enemy() != null:
		parent.attack_target = weakref(parent.closest_enemy())
		_set_state(State.ENGAGING)
	elif parent.position.distance_to(parent.movement_target) < parent.target_max:
		...
```

With the two conditions combined into one `if`, `elif` only skips the destination check on frames where the unit actually transitioned to `ENGAGING`. Plain `MOVE`-commanded units, and attack-move/patrol units that haven't spotted anyone, still fall through to the destination check every frame exactly as before — this should get the intended fix without reintroducing the reverted bug. Retest the same scenario that prompted `7ecde6e` (an attack-move or patrol unit walking its full route with no enemies nearby) alongside the original target scenario (attack-move unit reaching a waypoint at the same moment an enemy comes into view) before considering this closed.

**Two minor, non-blocking items noticed while verifying, not worth a dedicated fix pass:**
- `var previous_state = null` (`UnitStateMachine.gd:7`) was never retyped to `State` per the original Step 6 instructions. Harmless — grepped the file and `previous_state` is written in `_set_state()` but never actually read anywhere, so the missing type has no behavioral effect. Fine to leave, or tidy up whenever this file is next touched.
- A leftover debug line, `print("I'm dying! Blargh!")` in `Unit.gd:249`, should probably come out before considering this refactor closed.

---

## Cross-refactor review update

Two other refactors have moved since this doc was written: the Command Class refactor is in progress (`command_class_refactor` branch, steps 1-8 done, step 9 not started), and the Animation Controller refactor is complete. Neither invalidates the core analysis below — Issues 1–4 are all still real and still unfixed in the current code — but three things changed:

**1. Line numbers throughout this doc have drifted and are corrected below.** `UnitStateMachine.gd` grew from the Command Class refactor (new `Command`-typed fields, `_execute_command()`, `command_queue`, etc. were added without the old `CommandModifiers`/`command_type_list`/`current_command` fields being removed yet — that's Step 9 of that refactor, still pending). Every citation below has been re-verified against the current file and updated in place.

**2. Collision warning: Command Class refactor Step 9 touches the same lines this doc rewrites.** `refactor_command_class.md`'s Step 9 renames `var command = Commands.NONE` to `active_command_type` and updates every reference "throughout `_get_transition()`, `_on_StopTimer_timeout()`, and `_on_MovementCommandTimer_timeout()`" — which is the exact same `_get_transition()` code this doc's Issues 2 and 3 rewrite with `elif` chains. (That rename list is also itself missing a spot — `_execute_command()`, added in that refactor's Step 7, sets `command = Commands.MOVE` etc. too, and isn't in the Step 9 list. Worth fixing when you get to that doc.)

If you do this state-machine refactor before finishing Command Class Step 9, you'll be rewriting `command == Commands.ATTACK_MOVE`-style conditions now and renaming `command` → `active_command_type` in those same conditions later — touching the same lines twice. Recommend doing the Step 9 rename first (it's a pure rename, low risk, per that doc) so the `elif` rewrite here happens against final variable names. Doc still refers to `command`/`Commands` throughout for this reason — swap to `active_command_type` as you go if Step 9 lands first.

**3. New cross-file dependency: `AnimationController.gd` now pattern-matches directly on the runtime `states` dictionary.** This doc's "What this refactor does NOT cover" section (below) delegates animation concerns to `refactor_animation_controller.md`, written before that refactor existed. It's since been implemented, and the resulting `src/units/AnimationController.gd` connects to `state_changed` and does:

```gdscript
func _on_state_changed(new_state, states) -> void:
	match new_state:
		states.idle:
			parent.animation_player.play("Idle")
		states.moving:
			...
```

It receives `states` as the signal's *second argument* — straight from `UnitStateMachine`'s actual signal, `signal state_changed(new_state, states)` — and matches against `states.idle`, `states.moving`, etc. by dictionary lookup. **Issue 4 below (replacing the `states` dictionary with `enum State`) will break this file** unless it's updated in the same pass: the second signal argument goes away entirely (there's no dictionary left to pass), and every `states.idle` → `State.IDLE` style match case in `AnimationController.gd` needs the same treatment as `UnitStateMachine.gd` and `Unit.gd` get in Step 6/7 below. Add `src/units/AnimationController.gd` to this refactor's file list and to Step 6's "affects" list, and add a Definition of Done item for it. (Separately, worth noting for whoever updates `refactor_animation_controller.md` next: that doc's Step 1 specifies a one-argument `signal state_changed(new_state)`, but the actual signal has two args — the docs already disagree with each other here, independent of Issue 4.)

---

## Overview

This refactor addresses four distinct issues in `UnitStateMachine.gd`. Two of them are bugs with real crash potential during active gameplay. The other two are design problems that will cause pain as the codebase grows.

**What this refactor covers:**
1. Missing and incomplete null guards on `attack_target` — crash risk
2. `if` instead of `elif` in `_get_transition()` — double-transition bug
3. An inconsistency in target assignment inside `_get_transition()` — quiet logic bug
4. States stored as a runtime dictionary instead of an enum — design debt and save/load fragility

**What this refactor does NOT cover** (handled elsewhere):
- `_update_sprite()` and its animation calls → `refactor_animation_controller.md`
- `_on_AnimationPlayer_animation_finished` damage logic → `refactor_animation_controller.md`
- `process_command()`, `CommandModifiers`, the coroutine, the command lists → `refactor_command_class.md`

**Recommended order:** Do the Command Class refactor first. That removes `process_command()`, `CommandModifiers`, and the command lists entirely, which shrinks the file substantially and makes this refactor's changes easier to read in isolation. The crash fixes (items 1 and 2) are genuinely pre-Phase-5 urgent and can be done before the Command refactor if needed.

---

## Issue 1 — Missing null guards on `attack_target` (crash risk)

### The problem

`attack_target` is a `weakref` — a reference to a unit that may have been freed by the time you access it. Before calling any method on a weakref, two things must be verified: the variable itself is not null, and the dereferenced object is still valid. The codebase has several places where one or both checks are missing.

**`_get_transition()` states.engaging, line 176** (was line 179 when this doc was written; corrected after the Command Class refactor grew the file — same applies to every other line number in this doc):
```gdscript
if parent.attack_target.get_ref().is_dying():
```
`attack_target` could be null (it is explicitly nulled on line 178). Calling `.get_ref()` on a null variable crashes.

**`_get_transition()` states.attacking, line 181:**
```gdscript
if parent.attack_target.get_ref().is_dying():
```
Same issue. No check that `attack_target` is non-null or that the ref is still valid.

**`_state_logic()` states.engaging, line 122:**
```gdscript
if parent.attack_target.get_ref():
```
This checks the *result* of `.get_ref()` but not whether `attack_target` itself is null before calling `.get_ref()`. If `_get_transition()` nulled `attack_target` on a previous frame and `_state_logic()` runs before the state has updated, this crashes.

**`Unit.attack_target_within_range()`, line 235 in `Unit.gd`:**
```gdscript
if attack_target.get_ref().position.distance_to(position) < attack_range:
```
No null check at all. This is called from `_on_AnimationPlayer_animation_finished` inside the attacking state. If the target was freed during the animation, this crashes.

### The fix — a shared helper method

Rather than scattering the two-part check (`attack_target != null` and `is_instance_valid(attack_target.get_ref())`) everywhere it is needed, add one method to `Unit.gd`:

`func has_valid_attack_target() -> bool`

It should return `true` only when both conditions hold: `attack_target` is not null, and `is_instance_valid(attack_target.get_ref())` is true. Every place in `UnitStateMachine` and `Unit` that currently accesses `attack_target.get_ref()` should call this first.

The full list of call sites to update:
- `_get_transition()` states.engaging (line 176)
- `_get_transition()` states.attacking (line 181)
- `_state_logic()` states.engaging (line 122)
- `Unit.attack_target_within_range()` (line 235)
- `_on_AnimationPlayer_animation_finished` states.attacking (line 242–253) — already partially guarded via `if parent.attack_target.get_ref():` but should use the helper for consistency
- `AnimationController.gd` states.engaging (line 28) and states.attacking (line 36) — unguarded `parent.attack_target.get_ref().position`, added by the since-completed Animation Controller refactor (didn't exist when this list was first written). See `refactor_animation_controller.md` status update #4 for detail — this one's a live crash risk, not just cleanup.

Also note: `Unit.is_dying()` at line 263–264 currently reads:
```gdscript
return state_machine.state == state_machine.states.dying
```
This references `states.dying` on the state machine. After the state enum refactor (Issue 4), this becomes `state_machine.state == UnitStateMachine.State.DYING`. Update this when doing Issue 4.

---

## Issue 2 — `if` instead of `elif` in `_get_transition()` (double-transition bug)

### The problem

`_get_transition()` is called every `_physics_process` tick. Calling `_set_state()` inside it does **not** stop execution — GDScript is not a state machine runtime with early-exit semantics. When two `if` conditions are both true on the same frame, two `_set_state()` calls fire back-to-back, with side effects from both executing.

**`states.moving` (lines 150–166) — the clearest example:**

```gdscript
states.moving:
    if (command == Commands.ATTACK_MOVE) or (command == Commands.PATROL):
        if parent.closest_enemy() != null:
            parent.attack_target = weakref(parent.closest_enemy())
            _set_state(states.engaging)          ← state is now engaging
    if parent.position.distance_to(parent.movement_target) < parent.target_max:
        ...
        parent.movement_target = parent.position  ← fires even though state changed
        _set_state(states.idle)                   ← second _set_state on same frame
        command = Commands.NONE
        command_completed.emit()                  ← fires even though we just engaged
```

If a unit on an attack-move order spots an enemy while also being close to its destination, it enters `engaging` and then immediately enters `idle` on the same frame. `movement_target` is reset to the unit's current position, `command_completed` fires prematurely, and the `engaging` state never actually runs. The unit stops and goes idle instead of attacking.

**`states.engaging` (lines 170–177) — null-safety compounds the problem:**

```gdscript
states.engaging:
    if parent.closest_enemy_within_range() != null:
        parent.attack_target = weakref(parent.closest_enemy())  ← sets attack_target
        _set_state(states.attacking)
    if parent.attack_target == null:                             ← still runs
        _set_state(states.idle)
    if parent.attack_target.get_ref().is_dying():               ← crash if null
        _set_state(states.idle)
        parent.attack_target = null
```

If an enemy enters range, the first condition fires and sets `attack_target`. But if `attack_target` was null *before* the first condition ran, the second condition was already true when evaluated — it just was not the first to execute. The third condition then calls `.get_ref()` on the attack_target that was just set, which may or may not be dying, but we have gotten here through a confused sequence of events regardless.

### The fix — `elif` throughout `_get_transition()`

Using `elif` between transition checks ensures only one fires per frame. The conditions within each state are already mutually exclusive in *intent* — this makes them mutually exclusive in *code* as well.

For each state, think through the priority ordering: which condition should win if multiple are simultaneously true?

**`states.moving` priority:**
1. Enemy spotted (if attack-move or patrol) → `engaging` wins over destination reached
2. Destination reached → `patrol` reversal or `idle`

Rationale: a unit on an attack-move order that spots an enemy at its waypoint should engage, not turn around.

**`states.engaging` correct priority and order:**
1. `attack_target` is null or freed → `idle` (check this first to avoid null crashes below)
2. `attack_target` is dying → null the target, go `idle`
3. Enemy is now within attack range → `attacking`

Note: the current code checks condition 3 first, which means `attack_target` is reassigned before the null check on condition 2 runs. Reversing to the order above fixes both the logic and the null-safety issue simultaneously.

**`states.attacking`:**
The single condition here just needs `has_valid_attack_target()` added. No `elif` needed — there is only one condition.

### Behavior change to be aware of

In `states.moving`, the current behavior when both "enemy spotted" and "at destination" are true simultaneously is: transition to `engaging`, then immediately transition to `idle`, reset movement target, and emit `command_completed`. After the fix, only "enemy spotted" fires, and the unit engages as intended. This is the correct behavior, but it is a change — verify patrol and attack-move work correctly at waypoints after the fix.

---

## Issue 3 — Inconsistent target assignment in `states.engaging` (logic bug)

### The problem

In `_get_transition()` states.engaging, lines 172–173:

```gdscript
if parent.closest_enemy_within_range() != null:
    parent.attack_target = weakref(parent.closest_enemy())
```

The *condition* checks `closest_enemy_within_range()` — is there an enemy close enough to attack? But the *assignment* uses `closest_enemy()` — the nearest enemy regardless of range. These can return different units. If the closest enemy overall is outside attack range but a different enemy is within range, the unit transitions to `attacking` with a target that is out of range, causing it to stand still and do nothing until the animation handler times out.

### The fix

The assignment should match the condition. Use `closest_enemy_within_range()` for both:

```gdscript
if parent.closest_enemy_within_range() != null:
    parent.attack_target = weakref(parent.closest_enemy_within_range())
```

`closest_enemy_within_range()` already calls `closest_enemy()` internally, so this does not meaningfully change how the nearest enemy is found — it just ensures the assigned target is the same one that satisfied the range check.

---

## Issue 4 — States stored as a runtime dictionary (design debt)

### The problem

States are registered dynamically in `_ready()` via `_add_state()`:

```gdscript
var states = {}

func _add_state(state_name):
    states[state_name] = states.size()
```

This produces `{ "idle": 0, "moving": 1, "engaging": 2, "attacking": 3, "dying": 4 }` at runtime.

There are two concrete problems:

**No compile-time safety.** `states.iddl` returns null rather than an error. A typo silently gives the unit a null state, and the null guard in `_physics_process` (`if state != null`) swallows it without explanation. The unit stops responding and there is no obvious error message pointing at the cause.

**Ordering fragility affects save/load.** The integer values are assigned based on insertion order. Adding a new state (say, `stunned` for Phase 5 abilities) anywhere other than the end would shift the integers for every state registered after it. Any saved game that serialized state integers would silently restore units into the wrong state. This is the same class of corruption risk as the `unit.position` save/load key.

### The fix — a GDScript enum

Replace the dictionary and `_add_state()` with a static enum declared on the class:

```
enum State { IDLE, MOVING, ENGAGING, ATTACKING, DYING }
```

Declare in this exact order. GDScript assigns `IDLE = 0, MOVING = 1, ENGAGING = 2, ATTACKING = 3, DYING = 4` — identical to the current runtime values. Existing save files that serialized state integers are unaffected as long as the declaration order is preserved. New states added in the future should always be appended at the end, before DYING if death must remain the highest value, or after DYING if order does not matter.

With the enum in place:
- `var state: State = State.IDLE` and `var previous_state: State` replace the untyped variables
- All `states.idle` references become `State.IDLE`, `states.moving` becomes `State.MOVING`, etc.
- `_add_state()` is deleted entirely
- The `_ready()` call to `_add_state` for each state is deleted

### Impact on `_enter_state()`

`_enter_state()` currently uses list membership checks:

```gdscript
if [states.idle, states.attacking].has(new_state):
    parent.set_collision_layer_value(2, true)
if [states.moving, states.engaging].has(new_state):
    parent.set_collision_layer_value(2, false)
if [states.idle, states.attacking, states.dying].has(new_state):
    parent.movement_command_timer.stop()
```

Constructing a temporary Array and calling `.has()` every frame is unnecessary. With the enum, a `match` statement is cleaner and more readable:

```
match new_state:
    State.IDLE, State.ATTACKING:
        set collision layer 2 true
    State.MOVING, State.ENGAGING:
        set collision layer 2 false

match new_state:
    State.IDLE, State.ATTACKING, State.DYING:
        stop movement command timer
```

### Impact on `Unit.gd`

`Unit.is_dying()` (line 263) currently reads:
```gdscript
return state_machine.state == state_machine.states.dying
```

After the enum, `states.dying` no longer exists. Update to:
```gdscript
return state_machine.state == UnitStateMachine.State.DYING
```

GDScript allows accessing a `class_name` class's enum from outside via `ClassName.EnumName.VALUE`, so this reference is valid from `Unit.gd` without any import.

### Impact on save/load

`SaveLoadManager.save_unit_data()` saves `unit.state_machine.state` as an integer, and `Unit.load_data()` / `UnitStateMachine._ready()` restore it via `call_deferred("_set_state", get_parent().load_state)`. Enum values in GDScript are integers, so the serialization format does not change. As long as the enum declaration order matches the current registration order (which the recommended order above guarantees), no save migration is needed.

---

## Implementation Steps

### Step 1 — Add `has_valid_attack_target()` to `Unit.gd`

Add a new method to `Unit.gd`. It should return `true` only when `attack_target` is non-null and `is_instance_valid(attack_target.get_ref())` is true.

This is the smallest possible change with the highest safety payoff. Do this before touching `_get_transition()` so the helper is available when you rewrite the conditions.

**Verify:** Temporarily call `has_valid_attack_target()` from a print statement in `_process` and confirm it returns the expected value when a unit has a target, when the target dies, and when no target is set.

---

### Step 2 — Fix null guards in `_state_logic()`

In `_state_logic()` states.engaging (line 122), update the condition from:

```gdscript
if parent.attack_target.get_ref():
```

to use `has_valid_attack_target()` as the guard. Both parts of the check — null variable and freed object — are now covered by the helper.

**Verify:** Run the game, select a unit, issue an attack-move toward enemies. Let some enemies die mid-combat and confirm no null reference errors in the output.

---

### Step 3 — Fix null guards and `elif` in `_get_transition()` states.engaging

This step combines Issue 1, Issue 2, and Issue 3 for the engaging state since they are all in the same block.

Rewrite the `states.engaging` block so that:
1. The null/validity check comes first (`elif` chain starts here)
2. The dying check comes second
3. The within-range check comes third, and uses `closest_enemy_within_range()` for **both** the condition and the assignment

The three conditions are chained with `elif` so only one fires per frame. The first condition to be true short-circuits the rest.

**Verify:** Run two groups of units against each other. Watch for units getting stuck in engaging state, units teleporting to idle during combat, or null errors in the output.

---

### Step 4 — Fix null guards and `elif` in `_get_transition()` states.moving

Rewrite the `states.moving` block so that:
1. The enemy-spotted check (attack-move/patrol only) comes first
2. The destination-reached check is `elif`

Both conditions are already written correctly in terms of logic — the only change is `elif` instead of `if` for the second one.

**Verify:** Test attack-move specifically at the edge of its destination — move an attack-move group to a point where enemies are nearby. Units should engage rather than go idle.

---

### Step 5 — Fix null guard in `_get_transition()` states.attacking

The single condition in `states.attacking`:

```gdscript
if parent.attack_target.get_ref().is_dying():
```

Update to use `has_valid_attack_target()` as a guard before `.is_dying()`. If the target is no longer valid (freed without going through the dying animation), the unit should still transition to idle cleanly.

Also update `Unit.attack_target_within_range()` in `Unit.gd` (line 235) to guard the `.get_ref()` access. This method is called from `_on_AnimationPlayer_animation_finished` and can crash if the target is freed during the attack animation.

**Verify:** Rapidly kill units mid-attack animation (e.g., deal large burst damage so units die during an attack). Confirm no crashes.

---

### Step 6 — Replace the states dictionary with `enum State`

Add the enum declaration near the top of `UnitStateMachine.gd`, after `class_name UnitStateMachine`:

```
enum State { IDLE, MOVING, ENGAGING, ATTACKING, DYING }
```

Then:
- Change `var state = null` to `var state: State = State.IDLE`
- Change `var previous_state = null` to `var previous_state: State`
- Delete `var states = {}`
- Delete `func _add_state(state_name)`
- Delete the five `_add_state(...)` calls in `_ready()`
- Delete the load-state check in `_ready()` that calls `call_deferred("_set_state", get_parent().load_state)` — update this to pass the integer directly as a `State` cast, or simplify it now that you have a typed enum. Note: `load_state` is stored as an integer in save/load; `_set_state(load_state as State)` or `_set_state(State.values()[load_state])` will reconstruct the correct enum value.

Go through the rest of the file and update every reference:
- `states.idle` → `State.IDLE`
- `states.moving` → `State.MOVING`
- `states.engaging` → `State.ENGAGING`
- `states.attacking` → `State.ATTACKING`
- `states.dying` → `State.DYING`

This affects: `_get_transition()`, `_state_logic()`, `_enter_state()`, `_set_state()`, `_on_StopTimer_timeout()`, `_on_MovementCommandTimer_timeout()`, `_on_AnimationPlayer_animation_finished()`, and `set_dying_state()`.

**Also update `src/units/AnimationController.gd`** (didn't exist when this doc was originally written — added by the since-completed Animation Controller refactor). Its `_on_state_changed(new_state, states)` receives the `states` dictionary as the signal's second argument and matches `states.idle`, `states.moving`, `states.engaging`, `states.attacking`, `states.dying` directly against it. Once `state_changed` no longer has a `states` dictionary to pass, this file needs: the signal connection signature updated to just `_on_state_changed(new_state)`, and every `states.xxx` match case changed to `State.XXX`. Skipping this file will leave animations silently broken (or erroring) after the enum lands, since `AnimationController` won't compile against a `states` parameter that no longer exists.

Update `_enter_state()` to use `match` instead of `.has()` list membership (see Issue 4 section above).

**Verify:** Open the project in the Godot editor. Any remaining `states.xxx` references will show as errors since the `states` variable no longer exists — fix any that were missed.

---

### Step 7 — Update `Unit.gd` references

Update `Unit.is_dying()` (line 263) to reference `UnitStateMachine.State.DYING` instead of `state_machine.states.dying`.

Confirm `Unit.load_state` (the variable used to restore state on load) still works. It is stored as an integer and passed to `_set_state()`. With the enum, either cast it explicitly or use the enum's integer backing value — GDScript enums are ints, so `_set_state(2)` and `_set_state(State.ENGAGING)` are equivalent as long as the declaration order is correct.

---

### Step 8 — Verify save/load

Save a game with units in various states (moving, idle, engaging, attacking if you can catch it). Reload and confirm:
- Units are in the correct visual state
- Units resume correct behavior (moving units continue moving, idle units idle)
- No state-related errors in output

---

## Common Mistakes to Avoid

**Adding a new state in the middle of the enum.** If you add `STUNNED` between `MOVING` and `ENGAGING`, the integer values of `ENGAGING`, `ATTACKING`, and `DYING` shift by one. All existing save files break silently. Always append new states at the end. If ordering matters for a reason (e.g., you want DYING to always be the highest value), explicitly assign integer values in the enum declaration: `enum State { IDLE = 0, MOVING = 1, ..., DYING = 99 }`.

**Casting `load_state` back to `State`.** When loading, the saved integer needs to become a `State` enum value. In GDScript, `x as State` does not validate range — if a corrupted save file contains an out-of-range integer, the cast silently produces an invalid enum value. Add a range check: if `load_state` is not in `[0, State.size() - 1]`, fall back to `State.IDLE` and log a warning.

**Forgetting `Unit.is_dying()` and `Unit.attack_target_within_range()`** after the enum change. These are in `Unit.gd`, not `UnitStateMachine.gd`, so they won't show as errors in a search of the state machine file. Search `Unit.gd` explicitly for `states.` after finishing the state machine.

**`_set_state()` being called from both `_state_logic()` and `_get_transition()` in the same frame.** This is intentional and safe — `_set_state()` is idempotent for the collision layer changes. But be aware that after `_state_logic()` calls `_set_state()`, the state has already changed before `_get_transition()` runs. If `_get_transition()` contains a check for the previous state, it will miss it. This is an existing behavior, not introduced by this refactor, but the `elif` changes make it more visible.

---

## Summary of Changes

| Location | Change |
|----------|--------|
| `Unit.gd` | Add `has_valid_attack_target() -> bool` method |
| `Unit.gd` | Update `is_dying()` to use `UnitStateMachine.State.DYING` |
| `Unit.gd` | Guard `attack_target_within_range()` with `has_valid_attack_target()` |
| `UnitStateMachine.gd` | Replace `var states = {}` + `_add_state()` with `enum State` |
| `UnitStateMachine.gd` | Retype `var state` and `var previous_state` to `State` |
| `UnitStateMachine.gd` | Replace all `states.xxx` references with `State.XXX` |
| `UnitStateMachine.gd` | `_get_transition()` states.engaging: reorder conditions, use `elif`, fix assignment |
| `UnitStateMachine.gd` | `_get_transition()` states.moving: add `elif` between enemy-spotted and destination-reached |
| `UnitStateMachine.gd` | `_get_transition()` states.attacking: guard with `has_valid_attack_target()` |
| `UnitStateMachine.gd` | `_state_logic()` states.engaging: guard with `has_valid_attack_target()` |
| `UnitStateMachine.gd` | `_enter_state()`: replace `.has()` list checks with `match` |
| `AnimationController.gd` | Update `_on_state_changed()` signature and `states.xxx` → `State.XXX` match cases (see Issue 4 update note) |

---

## Definition of Done

Updated 2026-07-05 against current code — see the status check near the top of this doc for full detail on the two open items.

- [x] `has_valid_attack_target() -> bool` exists on `Unit.gd` and checks both null and `is_instance_valid`
- [x] `Unit.attack_target_within_range()` guards via `has_valid_attack_target()` before accessing `.get_ref()`
- [x] `Unit.is_dying()` references `state_machine.State.DYING`, not `state_machine.states.dying`
- [x] `enum State { IDLE, MOVING, ENGAGING, ATTACKING, DYING }` declared on `UnitStateMachine`
- [x] `var states = {}` and `func _add_state()` deleted
- [x] `var state` is typed as `State` — `previous_state` is not (still `var previous_state = null`), but it's never read anywhere in the file, so this has no behavioral effect. Cosmetic-only, not blocking.
- [x] No remaining `states.xxx` references anywhere in `UnitStateMachine.gd`, `Unit.gd`, or `AnimationController.gd`
- [x] `_get_transition()` states.engaging assigns `closest_enemy_within_range()` not `closest_enemy()`
- [ ] `_get_transition()` states.engaging uses `elif` chain with null check first, dying second, in-range third — **`elif` ordering is correct, but the first condition only checks `attack_target == null`, not the full `has_valid_attack_target()`. Still a live crash risk if a `WeakRef`'s target is freed while the `WeakRef` itself is non-null. See Gap 1 above for the fix.**
- [ ] `_get_transition()` states.moving uses `elif` between enemy-spotted and destination-reached — **not done. A first attempt (commit `7ecde6e`) attached `elif` to the wrong condition and was correctly reverted. See Gap 2 above for why it failed and the corrected fix.**
- [x] `_get_transition()` states.attacking guards with `has_valid_attack_target()`
- [x] `_state_logic()` states.engaging guards with `has_valid_attack_target()`
- [x] `_enter_state()` uses `match` instead of `.has()` list checks
- [x] `AnimationController._on_state_changed()` updated to drop the `states` argument and match on `State.XXX`
- [ ] Rapid unit death during combat produces no null reference errors — **not guaranteed until Gap 1 is fixed**
- [ ] Attack-move units engage enemies at waypoints instead of going idle — **not guaranteed until Gap 2 is fixed**
- [ ] Save and load correctly restores unit states after the enum change — not re-verified this pass; no code changes touched this path since it was last checked
