# Drop a Direct Attack When the Target Leaves Vision (2026-10-25)

**Status:** Applied in `a09fa88` (`pathfinding_tweaks`). The "Opportunistic engagements" assumption in §3 was wrong; the fix is in `auto_engage_lost_target_and_walls.md` (2026-11-08).
**Phase:** Phase 6, command/input polish.
**Relates to:** `src/units/UnitStateMachine.gd`, `src/globals/GameManager.gd`, `src/player/FogOfWar.gd`, `notes/notes_multiplayer.md` (Issues 1 and 3).

---

## The problem

A direct `ATTACK` locks onto its target and ignores vision. It bypasses `vision.possible_targets` on purpose, so that targets outside the attacker's own vision range still work. As a result, a target that walks into the fog of war keeps getting chased. Your units track something you can't see, which is effectively a free maphack, and it doesn't match StarCraft.

**StarCraft behaviour:** the attack order ends once the target is no longer visible to your side. As I understand SC2, the units then carry on to the target's **last known position** and stop there, rather than freezing mid-field. That's worth confirming in-game before committing to it. This design supports both behaviours behind one constant.

---

## Key constraint: don't use `unit.visible`

`FogOfWar` hides enemies by setting `unit.visible`, but that's **per peer**. Each machine runs fog only for its own local team (`local_team`, and the update timer only runs when `should_be_visible`). On the host, your teammate's target being hidden says nothing about what *their* team sees.

So simulation code must not read `visible`. (The input-side hit-test filter in `right_click_attack_target.md` Bug 5 is fine, because it only runs on the clicking player's machine.) This needs a team-vision check that gives the same answer for any team on any machine, and a single machine that decides.

**Who decides: the host,** following the existing pattern for death (`set_dying_state`), damage (`deal_damage`/`receive_damage`), and bounty (`sync_score_bounty`): the host evaluates, then an `"authority"` RPC applies the result on every peer. Letting each peer decide alone would drop the order on different ticks on different machines, which is the same drift problem as the `randf()` calls in `notes_multiplayer.md` Issue 3.

---

## Design

### 1. Team vision check: `GameManager.is_visible_to_team(target, team)`

"Visible to a team" uses the same definition as fog: the target is within `stats.vision_range` of any living unit on that team. It's a distance check with an early exit. While the chase is going normally, the first few teammates checked (often the attackers themselves) will see the target, so the check usually stops almost immediately. A full pass over the team only happens when the target really is hidden.

Many attackers usually share one target, so the result is cached per (target, team) for one vision interval. A hundred units chasing one enemy then cost one check, not a hundred.

```gdscript
# GameManager.gd

# Matches VisionComponent.SCAN_INTERVAL: vision can't change faster than units rescan.
const TEAM_VISION_CACHE_MS := 200

# target instance id -> { team -> [is_visible: bool, checked_at_msec: int] }
# Host-only and local-only, so instance ids are fine as keys here.
var _team_vision_cache: Dictionary = {}

func is_visible_to_team(target: Node2D, team) -> bool:
	var now := Time.get_ticks_msec()
	var per_team: Dictionary = _team_vision_cache.get_or_add(target.get_instance_id(), {})
	var cached = per_team.get(team)
	if cached != null and now - cached[1] < TEAM_VISION_CACHE_MS:
		return cached[0]
	var is_visible := false
	for unit in get_tree().get_nodes_in_group("Unit"):
		if not is_instance_valid(unit) or unit.is_dying():
			continue
		if unit.unit_owner == null or unit.unit_owner.team != team:
			continue
		var vision_range: float = unit.stats.vision_range
		if unit.position.distance_squared_to(target.position) <= vision_range * vision_range:
			is_visible = true
			break
	per_team[team] = [is_visible, now]
	return is_visible
```

- **Cache growth:** entries for freed targets are never read again. Clear `_team_vision_cache` in `clear_data()`, and optionally prune ids that are no longer valid every few seconds. It's one small dictionary per target that has ever been direct-attacked, so this isn't urgent.
- **Why distance and not `units_in_vision_range`:** `FogOfWar` builds its "seen" set from every team unit's `vision.units_in_vision_range` (up to 256 entries each). Doing that per check is far too expensive. A distance check against `vision_range` approximates the same circle; the scan also counts body overlap, so the two disagree by a unit radius at the edge. The grace period below absorbs that.
- **Future:** `FogOfWar._update_enemy_unit_visibility()` could later use the same definition, so that "on screen" and "attackable" can never disagree. Not needed for this feature.

### 2. Host checks, with a grace period (`UnitStateMachine.gd`)

```gdscript
# How long a direct-attack target can be out of team vision before the order
# drops. Covers vision scans/fog updates landing on different ticks at the edge
# of vision, so units don't drop and re-acquire as a target skims the fog line.
const LOST_TARGET_GRACE := 0.5
# true: walk to where the target was last seen, then stop (SC2-like).
# false: stop where we are.
const LOST_TARGET_MOVE_TO_LAST_SEEN := true

var _target_unseen_time := 0.0
var _target_last_seen_position := Vector2.ZERO

func _check_attack_target_visibility(target, delta: float) -> void:
	# Host decides, then tells every peer. Same pattern as set_dying_state().
	if not is_multiplayer_authority() or parent.unit_owner == null:
		return
	if GameManager.is_visible_to_team(target, parent.unit_owner.team):
		_target_unseen_time = 0.0
		_target_last_seen_position = target.position
		return
	_target_unseen_time += delta
	if _target_unseen_time >= LOST_TARGET_GRACE:
		_target_unseen_time = 0.0
		lose_attack_target.rpc(_target_last_seen_position)

@rpc("authority", "call_local", "reliable")
func lose_attack_target(last_seen_position: Vector2) -> void:
	# The order may already have ended on this peer (target died, new command).
	if active_command_type != Commands.ATTACK or state == State.DYING:
		return
	parent.targeting.clear_target()
	if LOST_TARGET_MOVE_TO_LAST_SEEN:
		# Becomes a plain move; MOVING's arrival check emits command_completed,
		# so shift-queued commands continue from there.
		active_command_type = Commands.MOVE
		parent.set_movement_target(last_seen_position)
		_set_state(State.MOVING)
	else:
		# IDLE completes the ATTACK (right_click_attack_target.md Bug 2).
		_set_state(State.IDLE)
```

Hook it into `_get_transition()` in **both** `ENGAGING` and `ATTACKING`, only for `Commands.ATTACK`, after the existing null/`is_dying()` checks. `_get_transition()` doesn't receive `delta`, so pass `get_physics_process_delta_time()`:

```gdscript
			elif active_command_type == Commands.ATTACK:
				_check_attack_target_visibility(target, get_physics_process_delta_time())
				if parent.targeting.target_within_range():
					_set_state(State.ATTACKING)
```

And in `ATTACKING`:

```gdscript
		State.ATTACKING:
			var target = parent.targeting.get_target()
			if target != null and target.is_dying():
				_set_state(State.IDLE)
				parent.targeting.clear_target()
			elif target != null and active_command_type == Commands.ATTACK:
				_check_attack_target_visibility(target, get_physics_process_delta_time())
```

Also reset `_target_unseen_time = 0.0` and `_target_last_seen_position = target.position` in `_execute_command()`'s `ATTACK` case when the target is set, so a new order never inherits the previous target's countdown.

A melee unit in attack range can always see its target, so the `ATTACKING` hook only matters for future ranged units or invisibility. It's included now so the rule is "a direct attack never outlives vision", not "only while chasing".

### 3. Interaction with the other proposals

- **Own-unit targets (attack-move proposal):** your own units are always visible to your team, so this never fires for them.
- **Follow (`right_click_review_2_and_follow.md`):** not covered, and doesn't need to be yet. A default right-click only follows own or allied units, which your team always sees. That changes if the Scout is switched to following enemies (review 2's "Possible follow-up"). Then `FOLLOW` needs the same rule: run `_check_attack_target_visibility()` for `Commands.FOLLOW` in `MOVING`/`IDLE`, and have the lost-target RPC end the follow.
- **Issuing the order:** Bug 5's hit-test filter already stops orders on fogged units. This feature covers a target that *leaves* vision after the order was given.
- **Pathfinding chase (`attack_chase_pathfinding.md`):** independent. The move-to-last-seen fallback goes through `set_movement_target()`, so it already uses the navmesh.
- **Save/load:** `_target_unseen_time` isn't saved, and doesn't need to be. After a load the countdown restarts from zero, which costs at most one extra grace period.
- **Opportunistic engagements (attack-move, idle auto-acquire):** unchanged. Their targets come from the unit's own `vision.possible_targets`, which is already vision-bounded (the target drops out of the list on the next scan, and `reconsider_target()`/`best_enemy_target()` move on).
  - **Correction (2026-11-08): this was wrong.** The target does drop out of `possible_targets`, but `reconsider_target()` returns early when `best_enemy_target()` is `null` and **keeps** the current target, so the unit chases forever. Found in testing with a neutral Lizardkin. Fixed in `auto_engage_lost_target_and_walls.md` (drop when the target is no longer in the unit's own `possible_targets`).

---

## Multiplayer notes

- The RPC goes through `UnitStateMachine`'s node path, exactly like `set_dying_state`, so it relies on the same "identical node names on every peer" assumption.
- Clients keep chasing until the host's RPC arrives. That's one network latency of extra chase, then every peer drops the order on the same command.
- `is_multiplayer_authority()` on `UnitStateMachine`: the unit's nodes use the default authority (host, id 1). `set_dying_state`'s `"authority"` RPC already relies on that, so nothing new is needed.

---

## Testing checklist

- Right-click an enemy, then have it walk into the fog → after ~0.5 s the attackers stop chasing and walk to where it vanished (or stop where they are, with `LOST_TARGET_MOVE_TO_LAST_SEEN = false`).
- Target skims the edge of vision (in and out quickly) → no dropping and re-acquiring every few frames (grace period).
- Target hidden from the attackers themselves but seen by another unit on your team (e.g. a Scout's 425 vision) → the attack continues (team vision, not unit vision).
- Shift-queue attack A then move B; A walks into fog → units go to A's last-seen point, then continue to B.
- `A` + click one of your own units → never dropped.
- Multiplayer: the client right-clicks an enemy that then walks into the client's fog → the order drops on both host and client, at the same point (host decides).
- Stress test: 100+ units right-click one enemy → no frame spikes from the visibility check (one cached check per target per 200 ms).
