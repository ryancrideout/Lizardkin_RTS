# Codebase Improvement Roadmap

General technical feedback, last updated 2026-05-08.
Priorities reflect the current roadmap — Phase 5 (Animation Update + Visual Polish) is next.

---

## Context

- The score/combo system (RE Mercenaries-inspired) is a permanent design pillar. `ScoreManager` architecture is worth getting right.
- The game is campaign-focused long-term. Save/load correctness is critical path.
- Phase 5 adds 8-directional animations, attack phases (startup/active/recovery), and the Black Knight unit. This makes several previously "Tier 2" items urgent — noted below.
- Specific refactoring tasks have their own files. This document stays high-level.

---

## Do Before Starting Phase 5

These were Tier 2 items that the Phase 5 scope has promoted to immediate priority. Going into Phase 5 without these resolved means doing creative/artistic work while fighting a structural problem at the same time.

### 1. Decouple animation from the state machine
**Problem:** `UnitStateMachine._update_sprite()` calls `animation_player.play(...)` directly with Lizardkin-specific animation names. Adding the Black Knight (a second unit type) will require either duplicating the state machine or branching inside `_update_sprite()` on unit type. Neither is acceptable.

**Fix:** Have the state machine emit a `state_changed(new_state)` signal. Each unit type gets a separate `AnimationController` node (one script per unit type) that listens to `state_changed` and plays the correct animation for its own sprite set. The state machine becomes generic and reusable across all unit types. The animation layer is per-unit-type and lives with the unit, not the state machine.

See: `refactor_animation_controller.md` when created.

---

### 2. Replace animation-end damage with AnimationPlayer method tracks
**Problem:** Damage currently fires in `_on_AnimationPlayer_animation_finished`. This works for single-phase attacks but breaks with startup/active/recovery frames — damage should land at the *active* frame, not at the end of recovery. It also can't support ranged units (Phase 10) firing a projectile at the release frame.

**Fix:** Add a `deal_damage()` method to `Unit`. In the AnimationPlayer, use a **method track** to call `deal_damage()` at the specific keyframe where the hit lands. The `_on_AnimationPlayer_animation_finished` damage logic goes away entirely. This scales naturally to:
- Multi-phase attacks (call `deal_damage()` multiple times in one animation)
- AoE/splash (call a different method at the active frame)
- Ranged units (call `spawn_projectile()` at the release frame instead)

---

### 3. Fix `AnimationHandler` direction calculator
**Problem:** `play_directional_animation()` maps SW angles (112.5°–157.5°) to `_SE` and W (157.5°–180°) to `_E`. No SW, NW, or W cases exist. Phase 5 is explicitly adding these directional sprites, so this is now blocking work.

**Fix:** Complete the direction mapping to cover the full 360°. While here, move `determine_direction()` to a shared `MathHelper` utility — it's useful outside animation (Fog of War vision cones in Phase 6 will need the same calculation).

---

## Quick Wins (Do Alongside the Above)

Small fixes, ~30 minutes total. Knock these out in the same sitting.

### 4. Save/load unit identity
**Problem:** `SaveLoadManager` uses `unit.position` (a `Vector2`) as a dictionary key to re-link attack targets and possible targets on load. Two units at the same pixel at save time = silent data corruption.

**Fix:** Add a `unit_id` field to `Unit.gd` — an autoincrementing integer assigned at spawn time. Use `unit_id` as the key in `SaveLoadManager` instead of position. Small addition to `Unit.gd`, straightforward updates to the save/load paths.

---

### 5. `ScoreManager extends Control`
**Problem:** `ScoreManager.gd` is pure game logic with no UI, but extends `Control`. No justification for a UI base class.

**Fix:** Change to `extends Node`. One-line fix.

---

### 6. `_has_reached_target()` is dead/broken code
**Problem:** Returns `movement_target == position` — a floating-point equality comparison that is essentially never true in practice. Called from `_check_for_colliders_reaching_target()` but does nothing useful.

**Fix:** Delete `_has_reached_target()` and its call site, or replace the check with a distance threshold consistent with how the rest of the movement system works (`target_max`).

---

## Before Phase 6

Phase 6 introduces control groups, a minimap, a command card, and Fog of War. Each of these interacts with systems that need cleanup first.

### 7. Shift command coroutine has no cleanup path
**Problem:** In `UnitStateMachine.process_command()`, the `await Signal(self, "command_completed")` loop has no exit if the unit dies or is interrupted mid-queue. That coroutine will hang forever and leak memory.

**Fix:** Add a guard — a `_command_queue_active` boolean that gets cleared on entering the `dying` state. Check it as the `while` condition so the coroutine exits cleanly on death.

---

### 8. Commands as typed objects, not loose arrays
**Problem:** Commands travel through the system as `["right_click", position, timestamp]`. Detecting shift commands requires `type_string(typeof(command_name)) == "Array"`, which is fragile. Adding a new command type (Phase 6 adds "Move" with hotkey M) risks silent breakage.

**Fix:** Define a lightweight `Command` class (GDScript inner class or a `Resource`) with explicit fields: `type` (enum), `position` (Vector2 or null), `is_shift` (bool). The matching logic in `process_command()` and `issue_units_command()` becomes readable and type-safe. Do this before adding more command types in Phase 6.

---

### 9. Unify unit identity
**Problem:** Units carry `unit_owner` (live node ref), `unit_owner_id` (int), `unit_color` (string), and `valid_commanders` (array) as parallel identity systems. The duplication exists because save/load can't serialize node references, so an ID system was bolted on. There is a TODO in `Unit.gd:7` acknowledging this.

**Fix:**
- Units know `player_id` (int) and `team_id` (int). That is their identity.
- `unit_owner` is a runtime convenience resolved at load time (already done in `BaseMap` — keep that pattern).
- `unit_color` is derived from `player_id` via a lookup table, not stored per-unit.
- `valid_commanders` becomes `player_id == commander.player_id`, not a stored array.

---

### 10. Design control groups before implementing them
**Problem:** The `selected` array in `Player.gd` is a flat list. Control groups (Ctrl+1 through Ctrl+9) require a group-aware structure — a dictionary of `{ group_id: [units] }` alongside the current selection. This is a meaningful `Player.gd` refactor that also interacts with the shift-command queue.

**Action:** Sketch the data model and command flow on paper before writing any code. Control groups interact with: selection, shift commands, deselect-all, and multiplayer sync.

---

### 11. Fog of War needs a design spike before any code
**Problem:** The current "vision system" is `possible_targets` populated by `_on_VisionRange_body_entered` — a basic proximity check, not real Fog of War. FoW in Godot typically uses a `SubViewport` with a render texture mask. It is a non-trivial feature that touches rendering, unit visibility, the minimap, and target acquisition all at once.

**Action:** Treat this as a dedicated design spike before Phase 6 begins. Decide on the implementation approach (SubViewport mask, shader-based, tile-based reveal) before writing a line of code. The Lizardkin Scout as a vision unit will only make sense once real FoW exists.

---

### 12. Move `_flock_movement()` out of `Player.gd`
**Problem:** `Player.gd` is an input handler. The ~80-line formation algorithm does not belong there.

**Fix:** Move to a `FormationHelper` autoload or a static utility class. Also makes it independently testable.

---

## Before Phase 10

Phase 10 introduces base building, resource gathering, and ranged/splash units. These require structural foundations that don't exist yet.

### 13. Team as a real first-class concept
**Problem:** `player_id` and `team` are set to the same index in `BaseMap._instantiate_players()`, making them effectively synonyms. Phase 10's base building, shared resources, and co-op Archon mode all require teams with multiple players.

**Fix:** Define a `Team` resource with a player list. Track units, score, and buildings against `team_id`, not `player_id`. The scaffold is already in `GameManager.Teams` — it just needs to be taken seriously as a real model.

---

### 14. Object pooling for units
**Problem:** `queue_free()` and `instantiate()` on every unit death/spawn creates frame hitches at scale. With 100+ units on screen (likely once base building and unit production exist) this becomes noticeable.

**Fix:** Add a simple free-list pool before unit counts scale up. A basic implementation is ~30 lines in GDScript. Already flagged in `notes.txt`.

---

### 15. Navigation strategy needs a plan
**Problem:** `TileMapLayer.gd` nulling navigation polygons on terrain tiles is a workaround. It functions now but will get complicated as maps, terrain types, and building footprints grow.

**Fix:** Read up on Godot 4's `NavigationRegion2D` and baked navigation meshes before adding complex map geometry. Good resources already in `notes.txt`. Buildings blocking navigation is a non-trivial problem to solve after the fact.

---

## Long-Range Architectural Notes

These are not action items now but are worth keeping in mind as the project grows.

- **Three races will need an ability/behavior system.** Right now units are differentiated only by `UnitData` stats (speed, range, damage, health, bounty). Real race differentiation — special abilities, passive traits, different attack patterns — needs a system that doesn't exist yet. Design documents for the three races (noted in the roadmap) should explicitly address this before engineering begins.

- **The `[dotnet]` section in `project.godot`** (`project/assembly_name="Kobolds_RTS"`) is a leftover from what appears to be an early C# experiment. No C# exists in the project. It's harmless but worth removing to avoid confusion.

- **Campaign save/load will need more than the current system.** The current save/load captures a single mid-game snapshot. A campaign needs: mission progress, persistent unit rosters (if carrying units between missions), and per-mission high scores/par times. Design the campaign save structure before implementing the first mission.
