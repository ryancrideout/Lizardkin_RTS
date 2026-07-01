# Codebase Improvement Roadmap

General technical feedback, last updated 2026-05-08.
Priorities reflect the current roadmap — Phase 5 (Animation Update + Visual Polish) is next.
Control groups and Fog of War design should not begin until items 8–10 are complete — the design decisions depend on having a clean command system and unified unit identity in place first.

---

## Status check — cross-referenced against current code

Went through every item against the current codebase. Most of the drift here has nothing to do with the Command Class refactor specifically — it turns out **seven of these items were already fixed** independently at some point (none of the files involved are touched by `command_class_refactor`, so this happened on other work). Marked each below. Items 3, 8, and 11 needed actual content corrections — item 3 turned out not to be a bug at all (per author: intentional, single-directional sprite sheet with horizontal flipping — see the retraction on item 3).

**Already fixed — confirmed in current code, no action needed:**

| Item | Evidence |
|---|---|
| 6. `ScoreManager extends Control` | `ScoreManager.gd:1` is `extends Node` |
| 7. `_has_reached_target()` dead code | `Unit.gd:167-168` now does `position.distance_to(movement_target) < target_max` — the distance-threshold fix, not the old equality check |
| 14. Move `_flock_movement()` out of `Player.gd` | Already gone — `Player.gd:69` calls `Utility.flock_movement(...)`, implemented on the `Utility` autoload |
| 18. `Unit.deselect()` z_index | `Unit.gd:129` sets `$Sprite2D.z_index = 0` |
| 20. `_process()` spamming `set_dying_state.rpc()` | `Unit.gd:243` already guards with `if not is_dying():` before the RPC |
| 21. `BaseMap._set_movement_groups()` sets property on `WeakRef` | `BaseMap.gd:114-115` already does `if unit.get_ref(): unit.get_ref().movement_group = ...` |
| 22. `ScoreHUD` overshoot | `ScoreHUD.gd:21` already does `display_score = min(display_score + 10.0, actual_score)` |

**Still open, confirmed unfixed, no correction needed to the doc's description:** items 4, 5, 9, 10, 12, 13, 15, 19.

**Retracted — not actually a bug:** item 3 (see inline note; intentional sprite-flip design, not a missing-animation gap).

**Needed an actual correction — see inline notes below:** items 8, 11, and the refactor docs table.

## Context

- The score/combo system (RE Mercenaries-inspired) is a permanent design pillar. `ScoreManager` architecture is worth getting right.
- The game is campaign-focused long-term. Save/load correctness is critical path.
- Phase 5 adds 8-directional animations, attack phases (startup/active/recovery), and the Black Knight unit. This makes several items urgent — noted below.
- Specific refactoring tasks have their own files in this folder. This document stays high-level and points to them.

---

## Do Before Starting Phase 5

Going into Phase 5 without these resolved means doing creative/artistic work while fighting structural and crash-risk problems at the same time.

### 1. Decouple animation from the state machine
**Problem:** `UnitStateMachine._update_sprite()` calls `animation_player.play(...)` directly with Lizardkin-specific animation names. Adding the Black Knight will require either duplicating the state machine or branching inside `_update_sprite()` on unit type.

**Fix:** Have the state machine emit a `state_changed(new_state)` signal. Each unit type gets a separate `AnimationController` node that listens and plays the correct animation for its own sprite set. The state machine becomes generic and reusable. The animation layer is per-unit-type.

See: `refactor_animation_controller.md` — covers this item and item 2.

---

### 2. Replace animation-end damage with AnimationPlayer method tracks
**Problem:** Damage fires in `_on_AnimationPlayer_animation_finished` — at the end of the attack animation. Phase 5 introduces startup/active/recovery frames, so damage needs to land at the *active* frame. This also blocks ranged units (Phase 10) from firing projectiles at the release frame.

**Fix:** Add a `deal_damage()` method to `Unit.gd`. Use an AnimationPlayer **method track** to call it at the exact keyframe where the hit lands. Scales naturally to multi-hit attacks, AoE, and ranged projectiles.

See: `refactor_animation_controller.md` — covers this alongside item 1.

---

### 3. ~~Fix `AnimationHandler` direction calculator~~ — not a bug, by design

**Correction (per author):** this item is retracted. The original "Problem" framing assumed SW/NW/W were supposed to be distinct animations that got missed. They're not — the sprite sheets only have East-facing animations (E, SE, S, N, NE — five directions), and `AnimationController.gd` flips the sprite horizontally (`flip_h = true` whenever `abs(direction_degree) > 90`, i.e. anything with a westward component) to mirror them for the W/SW/NW cases. So `play_directional_animation()` mapping 112.5°–157.5° to `_SE` and 157.5°–180° to `_E` is intentional: it's deliberately reusing the SE/E animation and letting the flip produce the mirrored SW/W look. Fewer sprites to draw and maintain. No fix needed here, and item 13 (Fog of War) — which was gated on this item being "complete" — is fine to treat as unblocked on this front (the `determine_direction()` calculation itself works correctly either way; nothing about the flip-based approach affects reusing it for vision cones).

Minor, non-blocking thing noticed while confirming this: the flip threshold (`abs(direction_degree) > 90`) doesn't line up exactly with the `_S` and `_N` mapping ranges (67.5°–112.5° and their negative mirrors) — a chunk of that range (90°–112.5° and the mirrored 90° to -112.5°) falls on the flip side even though it's mapped to `_S`/`_N`, so a unit walking at, say, 100° would play the South animation flipped. Probably invisible for a front-facing walk cycle, but if it ever looks like a stray horizontal pop while a unit walks close to due south/north, that boundary mismatch is why. Not raising this as an action item — just flagging in case it's ever visible and puzzling.

---

### 4. Fix null crashes and double-transitions in `UnitStateMachine`
**Problem:** Two separate bugs, both real crash risks during active combat:

- `attack_target.get_ref()` is called in multiple places without first checking that `attack_target` is non-null and the ref is still valid. In fast-paced or multiplayer combat where units die rapidly, this crashes.
- `_get_transition()` uses `if` instead of `elif` between mutually exclusive transition checks. When two conditions are simultaneously true on the same frame, `_set_state()` fires twice. The most concrete case: a unit on an attack-move order that spots an enemy while near its destination engages and then immediately goes idle on the same frame, resetting its movement target and emitting `command_completed` prematurely.

There is also a quieter logic bug: in `states.engaging`, the transition to attacking checks `closest_enemy_within_range()` as the condition but assigns `closest_enemy()` as the target. These can return different units.

**Fix:** Add `has_valid_attack_target() -> bool` to `Unit.gd` as a shared null-safety helper. Replace all `attack_target.get_ref()` accesses with this guard. Convert `if` chains in `_get_transition()` to `elif`. Fix the inconsistent target assignment.

See: `refactor_unit_state_machine.md` — Steps 1–5 cover everything in this item.

---

## Quick Wins (Do Alongside the Above)

Small fixes, ~30 minutes total. No dedicated refactor doc needed — each is a handful of lines.

### 5. Save/load unit identity
**Problem:** `SaveLoadManager` uses `unit.position` (a `Vector2`) as the dictionary key to re-link attack targets and possible targets on load. Two units at the same pixel at save time = silent data corruption on load.

**Fix:** Add a `unit_id` field to `Unit.gd` — an autoincrementing integer assigned at spawn time. Use `unit_id` as the key in `SaveLoadManager` instead of position.

---

### 6. `ScoreManager extends Control`
**Problem:** `ScoreManager.gd` is pure game logic with no UI, but extends `Control`.

**Fix:** Change to `extends Node`. One-line fix.

---

### 7. `_has_reached_target()` is dead/broken code
**Problem:** Returns `movement_target == position` — floating-point equality that is essentially never true. Called from `_check_for_colliders_reaching_target()` but does nothing useful.

**Fix:** Delete `_has_reached_target()` and its call site, or replace with a distance threshold check using `target_max`.

---

## Additional Bugs Found (May 2026)

These were identified during a full code audit. All are concrete, reproducible bugs with straightforward fixes — not refactors. Treat these as part of the "fix bugs first" pass alongside items 5–7 above.

### 18. `Unit.deselect()` copy-paste z_index error
**Problem:** `Unit.gd:125` — `deselect()` sets `$Sprite2D.z_index = 2`, the same as `select()`. The sprite's z_index is never reset when a unit is deselected. After one selection/deselection cycle, every unit renders permanently on top of all other scene objects.

**Fix:** Change the `z_index` assignment in `deselect()` from `2` to `0` (or whichever value is the scene default). One-character fix.

---

### 19. `Player._deselect_all()` never removes entries from `weakref_selected`
**Problem:** `Player.gd:122` — `weakref_selected.erase(unit.get_ref())` tries to remove a unit node from an `Array` of `WeakRef` wrappers. A `WeakRef` object is not equal to the underlying node it wraps, so the `erase()` call never finds a match and silently does nothing. `weakref_selected` only ever grows — items are added on each box selection but never removed on deselect. Over a play session this leads to stale `WeakRef` entries accumulating in `weakref_selected`, which is returned directly by `get_movement_group()` and copied into every unit's `movement_group`.

**Fix:** Change `weakref_selected.erase(unit.get_ref())` to `weakref_selected.erase(unit)`, where `unit` is already the `WeakRef` object being iterated. That correctly erases the wrapper, not its contents.

**Confirmed still broken exactly as described.** One thing worth knowing before you fix it: right now `_deselect_all()` iterates over `weakref_selected` while calling `.erase()` on that same array inside the loop — but because the erase call currently targets the wrong object (this bug), it silently never matches anything, so nothing actually mutates mid-iteration today. Once you fix the erase target per the fix above, the erase calls will start succeeding, and mutating an array while iterating over it in GDScript can skip elements. Iterate over a duplicate instead: `for unit in weakref_selected.duplicate():`. Fixing just the erase target without this would trade "never removes anything" for "sometimes skips removing every other item."

---

### 20. `Unit._process()` spams `set_dying_state.rpc()` every frame when HP hits 0
**Problem:** `Unit.gd:107-108` — `_process` calls `is_alive()` every frame. `is_alive()` checks `health_component.value <= 0` and, if true, calls `state_machine.set_dying_state.rpc()`. Once a unit's HP reaches 0, this condition stays true for every subsequent frame until `queue_free()` finally executes — up to several frames later. In singleplayer this is wasteful. In multiplayer it fires a reliable RPC on every process frame per dying unit, flooding the peer with redundant state-change messages.

**Fix:** Add a guard so `set_dying_state` only fires once. The simplest approach: check `!is_dying()` before calling the RPC, or set a local `is_dying` boolean flag the first time so `_process` short-circuits on subsequent frames.

```
# In is_alive():
if health_component.value <= 0:
    if !is_dying():  # only fire once
        state_machine.set_dying_state.rpc()
        ...
    return false
```

---

### 21. `BaseMap._set_movement_groups()` sets a property on `WeakRef` instead of the unit
**Problem:** `BaseMap.gd:113-115` — the loop variable `unit` is a `WeakRef` object (drawn from `weakref_selected`), but `unit.movement_group = ...` sets a dynamic property on the `WeakRef` wrapper itself, not on the actual unit node. GDScript silently accepts this assignment and discards it. On save/load, this means `movement_group` is never restored for any unit that was selected at save time, so those units can't form proper movement groups after a load.

**Fix:** Change `unit.movement_group = player_map[player_id].get_movement_group()` to `unit.get_ref().movement_group = player_map[player_id].get_movement_group()`. Add a null check: `if unit.get_ref(): unit.get_ref().movement_group = ...`.

---

### 22. `ScoreHUD` display counter permanently overshoots `actual_score`
**Problem:** `ScoreHUD.gd:19-22` — the display catch-up logic always adds at least 10 per frame:

```
if display_score < actual_score:
    if ((display_score + 2000) < actual_score):
        display_score += 100.0
    display_score += 10.0   # runs unconditionally
```

When the gap between `display_score` and `actual_score` is less than 10 (e.g., 5), the code adds 10 anyway. `display_score` overshoots `actual_score`, the `< actual_score` guard becomes false, and the counter stops above the real value. The displayed score is permanently a few points higher than what the player actually earned.

**Fix:** Clamp the final increment so it cannot exceed `actual_score`:

```
if display_score < actual_score:
    if ((display_score + 2000) < actual_score):
        display_score += 100.0
    display_score = min(display_score + 10.0, actual_score)
```

---

## Before Phase 6

Phase 6 introduces control groups, a minimap, a command card, Fog of War, and the "Move" hotkey (M). Each of these interacts with systems that need cleanup first.

### 8. Command class refactor
**Problem:** Commands travel through the system as loose arrays (`["right_click", position, timestamp]`). Detecting shift commands requires `type_string(typeof(command_name)) == "Array"`, which is fragile. The shift command coroutine (`await Signal(self, "command_completed")`) has no exit path if a unit dies mid-queue — the coroutine hangs forever. Phase 6 adds a new command type (Move, hotkey M), which risks silent breakage with the current string-matching approach. `CommandModifiers` is stored on the state machine when it is really player input state.

**Fix:** A single refactor covers all of this together:
- Create a typed `Command` class with a `CommandType` enum, `position`, and `timestamp` fields, plus `to_dict()` / `from_dict()` for RPC and save/load.
- Move `pending_command_type` to `Player`, eliminating `CommandModifiers` from `UnitStateMachine` entirely.
- Replace the coroutine with a `command_queue: Array[Command]` driven by a `_on_command_completed()` signal handler.

**Status:** In progress on the `command_class_refactor` branch — Steps 1–8 done, Step 9 (cleanup) and the Save/Load section not started. The `Command` class, `pending_command_type`, and `CommandModifiers` removal all landed as designed, but the queue-based coroutine replacement didn't fully take — the old `await`-based coroutine is still present alongside the new signal handler, so shift commands don't currently execute, and a couple of left-click input paths double-fire. See `command_refactor_progress_review.md` in this folder for the full bug analysis and fix order — that doc supersedes this item's description of the target state being fully realized.

See: `refactor_command_class.md` — comprehensive step-by-step guide. This is the largest single refactor before Phase 6.

---

### 9. Convert `states` dictionary to `State` enum
**Problem:** States are registered dynamically at runtime via `_add_state()` into a plain Dictionary. A typo on `states.xxx` returns null silently. Adding a state in the middle of the registration order shifts integer values for all subsequent states, silently breaking save files that serialized state integers.

**Fix:** Replace `var states = {}` and `_add_state()` with `enum State { IDLE, MOVING, ENGAGING, ATTACKING, DYING }`. Declare in the same order as the current registrations — the integer values are identical, so save files are unaffected. Type `var state` and `var previous_state` as `State`. Update `Unit.is_dying()` which currently references `state_machine.states.dying`.

**Timing:** Do this in the same sitting as the Command class refactor (item 8) — you will already have `UnitStateMachine.gd` open and heavily edited.

See: `refactor_unit_state_machine.md` — Steps 6–8 cover this item.

---

### 10. Unify unit identity
**Problem:** Units carry `unit_owner` (live node ref), `unit_owner_id` (int), `unit_color` (string), and `valid_commanders` (array) as parallel identity systems. There is a TODO in `Unit.gd:7` acknowledging this. The duplication exists because save/load can't serialize node references, so an ID system was bolted on afterward.

**Fix:**
- Units know `player_id` (int) and `team_id` (int). That is their identity.
- `unit_owner` is a runtime convenience resolved at load time (already done in `BaseMap` — keep that pattern).
- `unit_color` is derived from `player_id` via a lookup table, not stored per-unit.
- `valid_commanders` becomes `player_id == commander.player_id`, not a stored array.

See: `refactor_unit_identity.md` — step-by-step guide including save/load impact and scene file audit.

---

### 11. Multiplayer correctness fixes
**Problem:** Two RPCs use `"any_peer"` when they should not. `HealthComponent.receive_damage` can be called by any peer to damage any unit directly, bypassing all game state validation. `MultiplayerSetup.start_game` can be called by any client to start the game for everyone. There is also an open question: `command_list` on `Player` is marked as a multiplayer variable — if it is in the `MultiplayerSynchronizer` replication list, commands may execute multiple times per peer.

**Fix:**
- Change `receive_damage` to `@rpc("authority", ...)` so only the host applies damage.
- Change `start_game` to `@rpc("authority", ...)` so only the host can start the game.
- ~~Open `Player.tscn`, inspect the `MultiplayerSynchronizer` node, and confirm `command_list` is **not** in the replication list. If it is, remove it.~~ **Done** — checked `Player.tscn` directly, the replication config is empty, `command_list` is not in it. This part of the item is closed.

`receive_damage` (`HealthComponent.gd:9`) and `start_game` (`MultiplayerSetup.gd:48`) are both still `any_peer` — that part of the item is still open.

See: `notes_multiplayer.md` — full analysis with priority summary and longer-range multiplayer concerns.

---

### 12. Design control groups before implementing them
**Problem:** The `selected` array in `Player.gd` is a flat list. Control groups (Ctrl+1 through Ctrl+9) require a group-aware structure — a dictionary of `{ group_id: [units] }` alongside the current selection. This interacts with shift commands, deselect-all, and multiplayer sync.

**Action:** Do not begin design until items 8, 9, and 10 are complete. Control group commands will use the `Command` class (item 8), and the group membership check will use `player_id` (item 10). Sketching the data model before those systems are in place means designing against a moving target. Once the refactors are done, sketch the data model and command flow on paper before writing any code.

---

### 13. Fog of War needs a design spike before any code
**Problem:** The current "vision system" is `possible_targets` populated by `_on_VisionRange_body_entered` — a basic proximity check, not real Fog of War. FoW in Godot typically uses a `SubViewport` with a render texture mask. It touches rendering, unit visibility, the minimap, and target acquisition all at once.

**Action:** Do not begin design until item 3 (AnimationHandler direction fix) is complete — the `determine_direction()` utility that moves to `MathHelper` as part of that refactor is the same calculation FoW vision cones will need. Beyond that, treat FoW as a dedicated design spike before Phase 6 begins. Decide on the implementation approach (SubViewport mask, shader-based, tile-based reveal) before writing a line of code. The Lizardkin Scout as a vision unit will only make sense once real FoW exists.

---

### 14. Move `_flock_movement()` out of `Player.gd`
**Problem:** `Player.gd` is an input handler. The ~80-line formation algorithm does not belong there and makes the file harder to reason about.

**Fix:** Move to a `FormationHelper` autoload or a static utility class.

---

## Before Phase 10

Phase 10 introduces base building, resource gathering, and ranged/splash units. These require structural foundations that don't exist yet.

### 15. Team as a real first-class concept
**Problem:** `player_id` and `team` are set to the same index in `BaseMap._instantiate_players()`, making them effectively synonymous. Phase 10's base building, shared resources, and co-op Archon mode all require teams with multiple players.

**Fix:** Define a `Team` resource with a player list. Track units, score, and buildings against `team_id`, not `player_id`. The scaffold is already in `GameManager.Teams` — it just needs to be taken seriously as a real model.

---

### 16. Object pooling for units
**Problem:** `queue_free()` and `instantiate()` on every unit death/spawn creates frame hitches at scale. With 100+ units on screen this becomes noticeable.

**Fix:** Add a simple free-list pool before unit counts scale up. A basic implementation is ~30 lines in GDScript. Already flagged in `notes.txt`.

---

### 17. Navigation strategy needs a plan
**Problem:** `TileMapLayer.gd` nulling navigation polygons on terrain tiles is a workaround that will get complicated as maps, terrain types, and building footprints grow.

**Fix:** Read up on Godot 4's `NavigationRegion2D` and baked navigation meshes before adding complex map geometry. Buildings blocking navigation is a non-trivial problem to solve after the fact. Good resources already in `notes.txt`.

---

## Long-Range Architectural Notes

Not action items now — worth keeping in mind as the project grows.

- **Three races will need an ability/behavior system.** Units are currently differentiated only by `UnitData` stats. Real race differentiation — special abilities, passive traits, different attack behaviors — needs a system that does not exist yet. Design documents for the three races should explicitly address this before engineering begins.

- **The `[dotnet]` section in `project.godot`** (`project/assembly_name="Kobolds_RTS"`) is a leftover from an early C# experiment. No C# exists. Harmless but worth removing to avoid confusion.

- **Campaign save/load will need more than the current system.** The current system captures a single mid-game snapshot. A campaign needs: mission progress, persistent unit rosters (if carrying units between missions), and per-mission high scores/par times. Design the campaign save structure before implementing the first mission.

---

## Refactor Docs in This Folder

| File | Covers |
|------|--------|
| `refactor_animation_controller.md` | Items 1, 2, 3 — animation decoupling, method tracks, direction fix. **Items 1 and 2 are done** (implementation diverged from the plan in a few ways — no Lizardkin/base-class split, and one live crash-risk null guard never got added; see that doc's status update). **Item 3 is retracted, not a bug** — intentional sprite-flip design; this doc's Step 3 was never about that item anyway. |
| `refactor_unit_state_machine.md` | Item 4 (Steps 1–5) and Item 9 (Steps 6–8) — null guards, elif, State enum. Not started; also picked up two new call sites in `AnimationController.gd` since that file didn't exist when this doc was written. |
| `refactor_command_class.md` | Item 8 — typed Command class, queue-based shift commands, CommandModifiers removal. In progress, steps 1–8 done with bugs — see `command_refactor_progress_review.md`. |
| `command_refactor_progress_review.md` | Bug analysis and fix order for the in-progress Command Class refactor — shift commands not executing, duplicate command registration, and related findings. Not a plan doc like the others; a review of what's actually on the branch right now. |
| `refactor_unit_identity.md` | Item 10 — collapse unit_owner_id/unit_color/valid_commanders into player_id. Not started; confirmed independent of the Command Class refactor (no shared files). |
| `notes_multiplayer.md` | Item 11 — any_peer RPCs, command_list sync ambiguity, disconnect handling, lobby. The `command_list` sync question is resolved (confirmed not replicated); `any_peer` on `receive_damage`/`start_game` is still open. |
