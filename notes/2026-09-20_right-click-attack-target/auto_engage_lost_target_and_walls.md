# Auto-Engage: Lost-Target Lock-On and Wall Chasing (2026-11-08)

**Status:** Fix ready to apply, on `pathfinding_tweaks`. Builds on `a09fa88` (the applied chase and fog proposals).
**Phase:** Phase 6, command/input polish.
**Relates to:** `src/units/UnitStateMachine.gd` (only file changed), `src/components/TargetingComponent.gd`, `src/components/VisionComponent.gd`, `attack_chase_pathfinding.md`, `attack_target_lost_in_fog.md`.

---

## What testing showed

On the regular map, a Lizardkin Scout walked up to a neutral Lizardkin. The neutral acquired it and chased it, but:

1. It stayed locked onto the Scout after the Scout left its vision range.
2. It got stuck behind stone walls while chasing.

## Root cause (one cause for both)

The neutral never received an `ATTACK` command. It auto-acquired: `Commands.NONE` → IDLE → `best_enemy_target()` → ENGAGING. Everything added in `a09fa88` (the navmesh chase and the vision drop) is gated on `active_command_type == Commands.ATTACK`, so auto-engagements skip it.

This is **not neutral-specific**. The same paths run for player units on idle auto-aggro, attack-move, and patrol.

### Bug 1: auto-acquired targets are never dropped

Neutrals *do* have bounded vision: `VisionComponent` scans a `vision_range` circle and fills `possible_targets` regardless of owner. The problem is ENGAGING's non-ATTACK transition. Once the target leaves vision, `best_enemy_target()` returns `null`, and `reconsider_target()` hits `if best == null ... return` and **keeps the current target**. Nothing else clears it, so the unit chases forever.

(`attack_target_lost_in_fog.md` §3 assumed opportunistic targets "drop out of the list on the next scan, and `reconsider_target()` moves on." They drop out of the list, but the current target is never cleared. That note has been corrected.)

### Bug 2: auto-engagements steer straight into walls

`_state_logic()`'s ENGAGING only calls `chase_target()` for `ATTACK`. Everything else uses `move_to_target()`: straight-line steering plus sidestep, with no navmesh. `attack_chase_pathfinding.md` assumed auto-acquired targets are "always within `vision_range`" and therefore a short, open chase. Being in vision doesn't mean being reachable in a straight line, though, because a wall can sit between two units 100 px apart. Its "Optional extension" (use `chase_target()` for all ENGAGING) is now needed.

### Not the cause: neutrals having no team

A neutral team isn't needed for either fix. It would only matter for **team-shared** vision (`_check_attack_target_visibility()` returns early on `unit_owner == null`), and neutrals never get direct `ATTACK` orders. Revisit it if you want camp-wide aggro (one neutral spots you, the whole camp engages).

---

## The fix (`UnitStateMachine.gd`)

### 1. `_state_logic()`: every ENGAGING unit chases via `chase_target()`

Replace the ENGAGING case:

```gdscript
		State.ENGAGING:
			var target = parent.targeting.get_target()
			if target != null:
				parent.chase_target(target.position)
			else:
				_set_state(State.IDLE)
```

`chase_target()` already falls back to `move_to_target()` within `attack_range + CHASE_DIRECT_DISTANCE`, so close-range melee spreading and sidestepping behave exactly as before.

### 2. `_enter_state()`: reset the chase on every entry to ENGAGING

Auto-acquire never calls `reset_chase()`, so the first tick would follow whatever path the agent last had (e.g. the old attack-move destination). Add this block to `_enter_state()` (after the existing two `match` blocks):

```gdscript
	match new_state:
		State.ENGAGING:
			# Every way into ENGAGING (direct attack, auto-acquire, ATTACKING ->
			# ENGAGING when the target steps away) starts with a fresh chase path.
			parent.reset_chase()
```

Then **remove** the now-redundant call in `_execute_command()`'s `Command.Type.ATTACK` branch:

```gdscript
			elif target != null and target != parent:
				active_command_type = Commands.ATTACK
				parent.targeting.set_target(target)
				_set_state(State.ENGAGING)
```

Re-entering from ATTACKING is cheap. The target is normally still inside `attack_range + 96`, so `chase_target()` steers directly and doesn't issue a path query.

### 3. `_get_transition()`: drop auto-acquired targets that leave the unit's vision

In the ENGAGING case, add one `elif` between the `ATTACK` branch and the final `else`. The full case:

```gdscript
		State.ENGAGING:
			var target = parent.targeting.get_target()
			if target == null:
				_set_state(State.IDLE)
			elif target.is_dying():
				_set_state(State.IDLE)
				parent.targeting.clear_target()
			elif active_command_type == Commands.ATTACK:
				_check_attack_target_visibility(target, get_physics_process_delta_time())
				if parent.targeting.target_within_range():
					_set_state(State.ATTACKING)
			elif not parent.vision.possible_targets.has(target):
				# Auto-acquired target left our own sight. IDLE re-acquires (NONE)
				# or resumes the path (ATTACK_MOVE / PATROL).
				parent.targeting.clear_target()
				_set_state(State.IDLE)
			else:
				var enemy_in_range = parent.targeting.closest_enemy_within_range()
				if enemy_in_range != null:
					parent.targeting.set_target(enemy_in_range)
					_set_state(State.ATTACKING)
				else:
					parent.targeting.reconsider_target()
```

What happens after the drop depends on the command:
- **`NONE`** (idle aggro, neutrals): IDLE picks the next-best visible enemy, or stays idle where it is.
- **`ATTACK_MOVE` / `PATROL`**: IDLE either acquires a new enemy or calls `recalculate_path()` and goes back to MOVING, so the attack-move carries on.
- **`HOLD`**: never enters ENGAGING, so it's unaffected.
- **`ATTACK`**: unchanged. It still uses team vision with the grace period.

**Why the unit's own vision and not team vision:** that's what the target was acquired from (`best_enemy_target()` reads `possible_targets`), so acquire and drop use the same rule. Direct `ATTACK` uses team vision because the player chose the target.

**Edge flicker:** there's no grace period here. A target skimming the edge of vision can drop and get re-acquired on the next 0.2 s scan. That's harmless (one IDLE tick), so don't add a timer unless it shows up in testing.

---

## Multiplayer note

The drop reads `vision.possible_targets`, which is refreshed on a `randf()`-staggered timer (`notes_multiplayer.md` Issue 3). Acquisition already has the same per-peer timing risk, so this adds no new kind of drift. When Issue 3's stagger is made deterministic, this fix gets that for free.

---

## Not in this fix (possible follow-ups)

- **Leash/return for neutrals:** after losing a target, a neutral idles wherever it ended up. It doesn't walk back to its spawn point. Camp-style leashing would need a stored home position, plus a return when the target is dropped or the neutral strays too far.
- **Neutral team:** see above. Only needed for shared camp vision/aggro.
- **`MovementComponent` refactor:** `Unit.gd` now holds three movement modes (`move_along_path()`, `move_to_target()` with sidestep, and `chase_target()`) plus avoidance and blocked tracking. Extracting a component, built like `TargetingComponent`/`VisionComponent`, is worth doing. Do it as a separate pure-refactor commit after this is tested.

---

## Testing checklist

- **Repro from testing:** Scout walks up to a neutral Lizardkin and then out of its vision → the neutral stops chasing on the next scan and idles.
- Scout lures a neutral to the far side of a stone wall (still within vision) → the neutral paths around the wall instead of grinding against it.
- Attack-move a group toward enemies behind a wall → units path around once they acquire a target, and don't stick to the wall.
- Attack-move; the target runs out of vision → units resume the attack-move to the original destination.
- Patrol; the target runs out of vision → the unit resumes patrolling.
- Melee brawl in the open → no visible change in how units spread around targets (close-range steering is unchanged).
- Direct right-click attack → behaves as before (navmesh chase, team-vision drop with grace, move to last-seen position).
- Stress test: 100+ units attack-move into a big fight → no frame spikes from extra path queries (queries only fire beyond `attack_range + 96`).
