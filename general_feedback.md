# Codebase Improvement Roadmap

General technical feedback generated 2026-05-08. Organized by priority tier.

---

## Tier 1 — Fix regardless of direction (correctness issues / time bombs)

### 1. Save/load unit identity
**Problem:** `SaveLoadManager` uses `unit.position` (a `Vector2`) as a dictionary key to re-link attack targets and possible targets on load. If two units share the same pixel at save time, relationships are silently corrupted.

**Fix:** Add a `unit_id` field to `Unit.gd` — an autoincrementing integer assigned at spawn time. Use `unit_id` as the key in `SaveLoadManager` instead of position. Small addition to `Unit.gd`, straightforward updates to the save/load paths.

---

### 2. Shift command coroutine has no cleanup path
**Problem:** In `UnitStateMachine.process_command()`, the `await Signal(self, "command_completed")` loop inside a `while` has no exit if the unit dies or is interrupted mid-queue. That coroutine will hang forever and leak.

**Fix:** Add a guard — either a `is_alive` flag check in the while condition, or cancel on entering the `dying` state. Godot doesn't have first-class coroutine cancellation, but a boolean flag (`_command_queue_active`) that gets cleared on death works cleanly.

---

### 3. `_has_reached_target()` is dead/broken code
**Problem:** Returns `movement_target == position`, a floating-point equality comparison that is essentially never true. It's called from `_check_for_colliders_reaching_target()` but does nothing useful.

**Fix:** Either delete both `_has_reached_target()` and the call site, or fix the check to use a distance threshold consistent with the rest of the movement system (`target_max`).

---

### 4. `ScoreManager extends Control`
**Problem:** `ScoreManager.gd` contains pure game logic and no UI, but extends `Control`. No justification for a UI base class.

**Fix:** Change to `extends Node`. One-line fix.

---

## Tier 2 — Important for scaling (tackle before the codebase grows)

### 5. Decouple state machine from animation
**Problem:** `UnitStateMachine._update_sprite()` calls `animation_player.play(...)` directly. The state machine is responsible for behavior logic; animation is presentation. Every new unit type with a different animation set will require branching inside `_update_sprite()` or duplicating it.

**Fix:** Have the state machine emit a `state_changed(new_state)` signal. Each unit gets a separate `AnimationController` node (script per unit type) that listens to `state_changed` and plays the right animation for its own sprite set. The state machine stays generic and reusable. The animation layer is per-unit-type.

---

### 6. Unify unit identity
**Problem:** Units carry `unit_owner` (live node ref), `unit_owner_id` (int), `unit_color` (string), and `valid_commanders` (array) as parallel identity systems. The duplication exists because save/load can't serialize node references, so an ID system was bolted on afterward.

**Fix:**
- Units know `player_id` (int) and `team_id` (int). That's their identity.
- `unit_owner` is a runtime convenience, resolved at load time (already done in `BaseMap` — keep that).
- `unit_color` is derived from `player_id` via a lookup table, not stored per-unit.
- `valid_commanders` becomes `player_id == commander.player_id`, not a stored list.

---

### 7. Commands as typed objects, not loose arrays
**Problem:** Commands travel through the system as `["right_click", position, timestamp]`. Detecting shift commands requires `type_string(typeof(command_name)) == "Array"`, which is fragile and breaks silently when a new command type is added.

**Fix:** Define a lightweight `Command` class (GDScript inner class or a `Resource`) with explicit fields: `type` (enum), `position` (Vector2 or null), `is_shift` (bool). The matching logic in `process_command()` and `issue_units_command()` becomes readable and type-safe.

---

### 8. Move `_flock_movement()` out of `Player.gd`
**Problem:** `Player.gd` is an input handler. The ~80-line formation algorithm doesn't belong there and makes the file harder to reason about.

**Fix:** Move to a `FormationHelper` autoload or a static utility class. Also makes it independently testable.

---

## Tier 3 — Plan for these before hitting a wall

### 9. Team is not a real concept yet
**Problem:** `player_id` and `team` are set to the same index in `BaseMap._instantiate_players()`, making them effectively synonyms. An RTS almost certainly wants teams with multiple players, shared vision, and shared resources.

**Fix:** Define a `Team` resource with a player list. Track units and score against `team_id`, not `player_id`. The scaffold is already in `GameManager.Teams` — it just needs to be taken seriously.

---

### 10. Navigation strategy needs a plan
**Problem:** `TileMapLayer.gd` nulling navigation polygons on terrain tiles is a workaround that functions now but will get complicated as maps and terrain types grow.

**Fix:** Read up on Godot 4's `NavigationRegion2D` and baked navigation meshes before adding complex map geometry. Good resources are already referenced in `notes.txt`.

---

### 11. Object pooling for units
**Problem:** `queue_free()` and `instantiate()` on every unit death/spawn creates frame hitches at scale. With 100+ units on screen this becomes noticeable.

**Fix:** Add a simple free-list pool before unit counts scale up. A basic implementation is ~30 lines in GDScript. `notes.txt` already references this as a known future need.

---

## Animation-specific notes

- `AnimationHandler.play_directional_animation()` has no SW or W animation cases — those angle ranges fall through to SE and E respectively. The comment in the code calls for a proper "cardinality/direction calculator." Once dedicated SW/W animations exist, the method needs to be completed to cover the full 360°.
- The `determine_direction()` helper is general enough that it should probably live somewhere accessible to non-animation systems (e.g., a `MathHelper` utility). The comment in the code already notes this.
